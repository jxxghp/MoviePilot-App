#!/usr/bin/env python3
"""从同源 HAP 复用 Rust，编译独立商店包并通过 PTY 完成签名。"""
from __future__ import annotations

import argparse
import base64
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import subprocess
import tempfile
import time
import zipfile

BUNDLE = 'com.moviepilot.client'


def verify_push_profile(path: Path) -> None:
    """预检商店 Profile 的签名内容、包名与推送能力，最终验签仍由 SDK 完成。"""
    try:
        result = subprocess.run(['openssl', 'smime', '-verify', '-inform', 'DER', '-noverify', '-in', str(path)],
                                check=True, capture_output=True)
        profile = json.loads(result.stdout)
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        raise ValueError('无法读取鸿蒙发布 Profile，请检查 OpenSSL 和签名文件') from error
    if (not isinstance(profile, dict) or profile.get('type') != 'release'
            or not isinstance(profile.get('bundle-info'), dict)
            or profile['bundle-info'].get('bundle-name') != BUNDLE):
        raise ValueError(f'请使用 {BUNDLE} 的发布 Profile')
    services = profile.get('app-services-capabilities')
    if not isinstance(services, dict) or 'com.huawei.service.push.base_service' not in services:
        raise ValueError('鸿蒙发布 Profile 缺少 Push Kit，请在开通推送后重新生成并替换 Profile')


def verify_market_payload(package: Path, version: str) -> None:
    """在签名前校验商店 HAP 的手机/折叠屏/平板范围、身份、App Linking 与 WebAuthn 字节码。"""
    with zipfile.ZipFile(package) as archive:
        haps = [name for name in archive.namelist() if name.endswith('.hap')]
        if len(haps) != 1:
            raise ValueError('商店 APP 必须包含唯一入口 HAP')
        with zipfile.ZipFile(io.BytesIO(archive.read(haps[0]))) as hap:
            meta = json.loads(hap.read('module.json'))
            if meta['app']['bundleName'] != BUNDLE or meta['app']['versionName'] != version:
                raise ValueError('商店入口 HAP 身份或版本不匹配')
            if sorted(meta['module'].get('deviceTypes', [])) != ['phone', 'tablet']:
                raise ValueError('商店入口 HAP 必须仅声明手机与平板设备（phone、tablet）')
            verify_mobile_entry(hap, meta)


def verify_mobile_entry(hap: zipfile.ZipFile, meta: dict) -> None:
    """检查手机入口 HAP 的 App Linking 和 WebAuthn 字节码。"""
    spec = importlib.util.spec_from_file_location('verify_hap', Path(__file__).with_name('verify-hap.py'))
    verifier = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(verifier)
    skills = [skill for ability in meta['module'].get('abilities', []) for skill in ability.get('skills', [])]
    if not any(skill.get('domainVerify') is True
               and any(uri.get('scheme') == 'https' and uri.get('host') == 'movie-pilot.org'
                       for uri in skill.get('uris', [])) for skill in skills):
        raise ValueError('商店入口 HAP 缺少固定 RP 的域名验证声明')
    verifier.verify_native_passkey_abc(hap.read('ets/modules.abc'))


def verify_release_hap(hap: Path, checksums: Path, version: str) -> bytes:
    """验证 Release 校验和、包名、版本及 Rust 架构后才复用原生内核。"""
    matches = [line.split()[0] for line in checksums.read_text().splitlines()
               if len(line.split()) == 2 and line.split()[1].lstrip('*') == hap.name]
    if len(matches) != 1 or hashlib.sha256(hap.read_bytes()).hexdigest() != matches[0]:
        raise ValueError('Release HAP 校验和不匹配')
    with zipfile.ZipFile(hap) as archive:
        app = json.loads(archive.read('module.json'))['app']
        if app['bundleName'] != 'com.moviepilot.app' or app['versionName'] != version:
            raise ValueError('Release HAP 身份或版本不匹配')
        return archive.read('libs/arm64-v8a/libmoviepilot_core_ohos.so')


def sign_app(java: str, jar: Path, source: Path, output: Path, private: Path, *,
             key_alias: str | None = None, password: bytes | None = None) -> None:
    """只通过关闭回显的签名工具交互输入密码，原始工具日志不进入 CI 输出。"""
    secret = password if password is not None else os.environ['HARMONY_RELEASE_STORE_PASSWORD'].encode()
    output.unlink(missing_ok=True)
    args = [java, '-jar', str(jar), 'sign-app', '-mode', 'localSign',
            '-keyAlias', key_alias if key_alias is not None else os.environ['HARMONY_RELEASE_KEY_ALIAS'],
            '-keystoreFile', str(private/'release.p12'), '-appCertFile', str(private/'release.cer'),
            '-profileFile', str(private/'release.p7b'), '-profileSigned', '1',
            '-inFile', str(source), '-outFile', str(output), '-signAlg', 'SHA256withECDSA',
            '-compatibleVersion', '12', '-pwdInputMode', '1']
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp(java, args)
    transcript = b''
    scan = 0
    prompts = 0
    status = None
    deadline = time.monotonic() + 120
    try:
        while time.monotonic() < deadline:
            if select.select([fd], [], [], 0.3)[0]:
                try:
                    chunk = os.read(fd, 65536)
                except OSError:
                    chunk = b''
                if not chunk:
                    break
                transcript += chunk
                if re.search(rb'(?:password|pwd)[^\r\n]*[:>]', transcript[scan:], re.I) and prompts < 3:
                    os.write(fd, secret + b'\n')
                    scan = len(transcript)
                    prompts += 1
            ended, code = os.waitpid(pid, os.WNOHANG)
            if ended:
                status = code
                break
    finally:
        if status is None:
            ended, code = os.waitpid(pid, os.WNOHANG)
            if not ended:
                os.kill(pid, signal.SIGTERM)
                _, code = os.waitpid(pid, 0)
            status = code
        os.close(fd)
    if os.waitstatus_to_exitcode(status) != 0 or not output.is_file():
        raise RuntimeError('正式签名失败；签名日志已抑制以保护密钥口令')


def main() -> None:
    """在隔离源码目录构建商店变体，始终恢复清单并清理临时签名材料。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--hap', type=Path, required=True)
    parser.add_argument('--checksums', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    root = args.source.resolve()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    version_file = root/'VERSION_HARMONY'
    version = (version_file if version_file.exists() else root/'VERSION').read_text().strip()
    rust = verify_release_hap(args.hap.resolve(), args.checksums.resolve(), version)
    sdk = Path(os.environ.get('DEVECO_SDK_HOME') or os.environ['HOS_SDK_HOME'])
    sdk_info = json.loads((sdk/'default/sdk-pkg.json').read_text())['data']
    if sdk_info.get('releaseType', '').lower() != 'release':
        raise ValueError('商店构建必须使用正式版 SDK')
    java = str(Path(os.environ['JAVA_HOME'])/'bin/java') if os.environ.get('JAVA_HOME') else 'java'
    jar = sdk/'default/openharmony/toolchains/lib/hap-sign-tool.jar'
    app_manifest = root/'harmony/AppScope/app.json5'
    build_profile = root/'harmony/build-profile.json5'
    saved = {path: path.read_bytes() for path in (app_manifest, build_profile)}
    subprocess.run(['python3', str(root/'tools/sync-all.py'), '--check'], cwd=root, check=True)
    try:
        app = json.loads(app_manifest.read_text())
        app['app']['bundleName'] = BUNDLE
        app_manifest.write_text(json.dumps(app, ensure_ascii=False, indent=2)+'\n')
        profile = json.loads(build_profile.read_text())
        for product in profile['app']['products']:
            product['targetSdkVersion'] = sdk_info['platformVersion']
        build_profile.write_text(json.dumps(profile, ensure_ascii=False, indent=2)+'\n')
        lib = root/'harmony/commons/core_rust_bridge/libs/arm64-v8a/libmoviepilot_core_ohos.so'
        lib.parent.mkdir(parents=True, exist_ok=True)
        lib.write_bytes(rust)
        subprocess.run(['ohpm', 'install', '--all'], cwd=root/'harmony', check=True)
        subprocess.run(['hvigorw', 'assembleApp', '--mode', 'project', '-p', 'product=default',
                        '-p', 'buildMode=release', '--no-daemon'], cwd=root/'harmony', check=True)
        unsigned = root/'harmony/build/outputs/default/harmony-default-unsigned.app'
        if not unsigned.is_file():
            raise ValueError('未生成预期的商店 APP')
        with zipfile.ZipFile(unsigned) as archive:
            info = json.loads(archive.read('pack.info'))['summary']['app']
            if info['bundleName'] != BUNDLE or info['version']['name'] != version:
                raise ValueError('商店 APP 身份或版本不匹配')
        verify_market_payload(unsigned, version)
        output = out/f'MoviePilot-{version}-harmony-appgallery.app'
        # 临时文件必须放在调用方的外置盘或 CI runner.temp 中，绝不使用系统 /tmp。
        private_base = Path(os.environ.get('RUNNER_TEMP') or os.environ.get('TMPDIR') or out)
        with tempfile.TemporaryDirectory(prefix='huawei-sign-', dir=private_base) as temporary:
            private = Path(temporary)
            for name, env in [('release.p12', 'HARMONY_RELEASE_KEYSTORE_BASE64'),
                              ('release.cer', 'HARMONY_RELEASE_CERTIFICATE_BASE64'),
                              ('release.p7b', 'HARMONY_RELEASE_PROFILE_BASE64')]:
                path = private/name
                path.write_bytes(base64.b64decode(os.environ[env], validate=True))
                path.chmod(0o600)
            verify_push_profile(private/'release.p7b')
            sign_app(java, jar, unsigned, output, private)
            verified = subprocess.run([java, '-jar', str(jar), 'verify-app', '-inFile', str(output),
                                       '-outCertChain', str(private/'verified.cer'),
                                       '-outProfile', str(private/'verified.p7b')], capture_output=True)
            if verified.returncode != 0 or b'verify-app success' not in verified.stdout + verified.stderr:
                raise RuntimeError('商店 APP 签名验证失败')
        digest = hashlib.sha256(output.read_bytes()).hexdigest()
        (out/'SHA256SUMS-HARMONY-APPGALLERY').write_text(f'{digest}  {output.name}\n')
        report = {'bundleName': BUNDLE, 'version': version, 'sha256': digest,
                  'sourceSha': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip(),
                  'rustSha256': hashlib.sha256(rust).hexdigest(), 'signed': True}
        (out/f'MoviePilot-{version}-harmony-appgallery.json').write_text(json.dumps(report, indent=2)+'\n')
        print('商店 APP 编译、签名及校验通过：'+output.name)
    finally:
        for path, content in saved.items():
            path.write_bytes(content)


if __name__ == '__main__':
    main()
