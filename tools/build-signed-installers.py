#!/usr/bin/env python3
"""从 origin/v2 构建本地签名的 iOS、tvOS 与 HarmonyOS 安装包。"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import fcntl
from fnmatch import fnmatchcase
from hashlib import file_digest, sha1
import importlib.util
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
EXTERNAL = Path('/Volumes/DISK/TmpBuild')
CACHE = EXTERNAL / 'moviepilot-store-cache'
APPLE_PACKAGES = '/Volumes/DISK/Xcode/SourcePackages'
SIGNING_DIR = Path.home() / 'Documents/MoviePilot-Signing'
APPLE_BUNDLE = 'org.moviepilot.app'
GROUP = 'com.apple.security.application-groups'
DOMAINS = 'com.apple.developer.associated-domains'
COMMUNICATION = 'com.apple.developer.usernotifications.communication'
GROUPS = {'ios': 'group.org.moviepilot.app.widgets', 'tvos': 'group.org.moviepilot.app.tv'}
APPLE_TARGETS = {
    'ios': {'MoviePilot': '', 'MoviePilotWidgets': '.widgets',
            'MoviePilotNotificationService': '.notifications'},
    'tvos': {'MoviePilotTV': '', 'MoviePilotTVTopShelf': '.topshelf'},
}
HUAWEI_KEYS = SIGNING_DIR / 'HarmonyOS'
HUAWEI_CLI = Path('/Volumes/DevVMs/Harmony/SDK/command-line-tools')
HARMONY_DEVICES = {
    'all': {'entry': ['phone', 'tablet'], 'tv_entry': ['tv']},
    'mobile': {'entry': ['phone', 'tablet']},
}


def run(*args, cwd=None, env=None, capture=False, log=None):
    """执行本地工具，长构建只在失败时显示日志尾部。"""
    if log is None:
        return subprocess.run(args, cwd=cwd, env=env, check=True, capture_output=capture).stdout
    print(f'构建中 → {log.name}', flush=True)
    with log.open('wb') as output:
        status = subprocess.run(args, cwd=cwd, env=env, stdout=output, stderr=subprocess.STDOUT)
    if status.returncode:
        with log.open('rb') as output:
            output.seek(max(0, log.stat().st_size - 15000))
            print(output.read().decode(errors='replace'), file=sys.stderr)
        raise ValueError(f'{log.name} 失败，退出码 {status.returncode}')


def load_helper(path):
    """加载仓库中已有的版本同步或签名辅助模块。"""
    spec = importlib.util.spec_from_file_location(path.stem, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def read_plist(path):
    """读取 XML 或二进制属性列表。"""
    return plistlib.loads(path.read_bytes())


def read_profile(path):
    """解码 Apple 描述文件元数据，供平台、权限及证书匹配使用。"""
    return plistlib.loads(run('security', 'cms', '-D', '-i', path, capture=True))


def apple_team(override):
    """读取本机 Team ID，也允许临时指定其他团队。"""
    local = SIGNING_DIR / 'Apple/team-id'
    team = override.strip() if override else local.read_text().strip() if local.is_file() else ''
    if not re.fullmatch(r'[A-Z0-9]{10}', team):
        raise ValueError('请在文稿签名目录的 Apple/team-id 中配置 Team ID，或使用 --apple-team')
    return team


def select_signing(platform, profiles, identities, team):
    """为主包与扩展选择同一钥匙串证书及仍有效的商店描述文件。"""
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    label = {'ios': 'iOS', 'tvos': 'tvOS'}[platform]
    for cert, name in identities:
        if not name.endswith(f'({team})'):
            continue
        matches = {}
        for target, suffix in APPLE_TARGETS[platform].items():
            bundle = APPLE_BUNDLE + suffix
            valid = []
            for path, profile in profiles:
                ent = profile['Entitlements']
                if (label in profile['Platform'] and profile['ExpirationDate'] > now
                        and team in profile['TeamIdentifier']
                        and ent.get('application-identifier') == f'{team}.{bundle}'
                        and ent.get('get-task-allow') is False and ent.get('beta-reports-active') is True
                        and not profile.get('ProvisionedDevices') and not profile.get('ProvisionsAllDevices')
                        and GROUPS[platform] in ent.get(GROUP, [])
                        and (target != 'MoviePilot' or (ent.get('aps-environment') == 'production'
                             and ent.get(COMMUNICATION) is True and ent.get(DOMAINS)))
                        and cert in {sha1(data).hexdigest().upper() for data in profile['DeveloperCertificates']}):
                    valid.append((path, profile))
            if valid:
                matches[target] = max(valid, key=lambda item: (item[1]['ExpirationDate'], item[1]['UUID']))
        if matches.keys() == APPLE_TARGETS[platform].keys():
            return cert, name, matches
    raise ValueError(f'{label} 缺少 Team {team} 的有效 Apple Distribution 证书或商店描述文件（主 App 与全部扩展）')


def apple_signing(platforms, team):
    """从 Xcode 安装目录和钥匙串查找 Apple 商店签名材料。"""
    dirs = [Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles',
            Path.home() / 'Library/MobileDevice/Provisioning Profiles']
    profiles = []
    for directory in dirs:
        for path in directory.glob('*.mobileprovision'):
            try:
                profiles.append((path, read_profile(path)))
            except (subprocess.CalledProcessError, plistlib.InvalidFileException):
                continue
    identities = re.findall(r'\b([0-9A-F]{40}) "(Apple Distribution: [^"\n]+)"',
                            run('security', 'find-identity', '-v', '-p', 'codesigning', capture=True).decode())
    return {p: select_signing(p, profiles, identities, team) for p in platforms if p in APPLE_TARGETS}


def prepare_apple(source, platform):
    """仅改隔离源码的 Release 包名、共享组、以及应用和扩展读取共享组的位置。"""
    apple = source / 'apple'
    project = apple / 'MoviePilot.xcodeproj/project.pbxproj'
    data = project.read_text()
    objects = json.loads(run('plutil', '-convert', 'json', '-o', '-', project, capture=True))['objects']
    for target, suffix in APPLE_TARGETS[platform].items():
        native, = (obj for obj in objects.values() if obj.get('isa') == 'PBXNativeTarget' and obj['name'] == target)
        config, = (key for key in objects[native['buildConfigurationList']]['buildConfigurations']
                   if objects[key]['name'] == 'Release')
        block = re.compile(rf'(\b{config} /\* Release \*/ = \{{.*?\n\t\t\}};)', re.S)
        old = block.search(data)
        if not old:
            raise ValueError(f'无法定位 {target} Release 配置')
        replacement, count = re.subn(r'PRODUCT_BUNDLE_IDENTIFIER = [^;]+;',
                                      f'PRODUCT_BUNDLE_IDENTIFIER = {APPLE_BUNDLE}{suffix};', old[0])
        if count != 1:
            raise ValueError(f'{target} 缺少唯一的包名设置')
        data = data[:old.start()] + replacement + data[old.end():]
    project.write_text(data)
    run('plutil', '-lint', project)
    old_group, files = {
        'ios': ('group.org.moviepilot.widgets', [
            'MoviePilot/Resources/APNs.entitlements', 'MoviePilot/Resources/Widgets.entitlements',
            'MoviePilotWidgets/Widgets.entitlements', 'Sources/MoviePilotCore/WidgetAppGroup.swift']),
        'tvos': ('group.com.moviepilot.app.tv', [
            'MoviePilotTV/Resources/MoviePilotTV.entitlements', 'MoviePilotTV/TVTopShelfStore.swift',
            'MoviePilotTVTopShelf/MoviePilotTVTopShelf.entitlements', 'MoviePilotTVTopShelf/ContentProvider.swift']),
    }[platform]
    for relative in files:
        path = apple / relative
        content = path.read_text()
        if old_group not in content and GROUPS[platform] not in content:
            raise ValueError(f'无法确认 {relative} 的共享组')
        path.write_text(content.replace(old_group, GROUPS[platform]))


def bundle_paths(app, platform):
    """返回扩展在前、主包在后的签名顺序，并核对预期扩展集合。"""
    targets = list(APPLE_TARGETS[platform])
    paths = {name: app / 'PlugIns' / f'{name}.appex' for name in targets[1:]}
    if set((app / 'PlugIns').glob('*.appex')) != set(paths.values()):
        raise ValueError(f'{platform} 扩展列表与签名配置不符')
    return {**paths, targets[0]: app}


def store_entitlements(source, target, profile):
    """保留源码声明并补齐商店身份，对照描述文件检查实际申请的权限。"""
    files = {
        'MoviePilot': 'MoviePilot/Resources/APNs.entitlements',
        'MoviePilotWidgets': 'MoviePilotWidgets/Widgets.entitlements',
        'MoviePilotNotificationService': 'MoviePilotWidgets/Widgets.entitlements',
        'MoviePilotTV': 'MoviePilotTV/Resources/MoviePilotTV.entitlements',
        'MoviePilotTVTopShelf': 'MoviePilotTVTopShelf/MoviePilotTVTopShelf.entitlements',
    }
    declared = read_plist(source / 'apple' / files[target])
    if declared.get('aps-environment') == '$(MOVIEPILOT_APNS_ENVIRONMENT)':
        declared['aps-environment'] = 'production'
    allowed = profile['Entitlements']
    for key, value in declared.items():
        authorization = allowed.get(key)
        if isinstance(value, list):
            if isinstance(authorization, str):
                authorization = [authorization]
            valid = isinstance(authorization, list) and all(
                any(fnmatchcase(item, pattern) for pattern in authorization) for item in value)
        else:
            valid = value == authorization
        if not valid:
            raise ValueError(f'{target} 描述文件未授权 {key}')
    for key in ('application-identifier', 'com.apple.developer.team-identifier', 'get-task-allow', 'beta-reports-active'):
        declared[key] = allowed[key]
    return declared


def verify_apple(app, platform, signing, entitlements, version, build):
    """核对主包及扩展的实际签名、商店描述文件、权限与版本。"""
    run('codesign', '--verify', '--deep', '--strict', app)
    for name, path in bundle_paths(app, platform).items():
        info = read_plist(path / 'Info.plist')
        bundle = APPLE_BUNDLE + APPLE_TARGETS[platform][name]
        if (info['CFBundleIdentifier'], info['CFBundleShortVersionString'], info['CFBundleVersion']) != (bundle, version, str(build)):
            raise ValueError(f'{name} 包名或版本不匹配')
        try:
            actual = plistlib.loads(run('codesign', '-d', '--xml', '--entitlements', '-', path, capture=True))
        except plistlib.InvalidFileException as err:
            raise ValueError(f'{name} 无法读取签名权限') from err
        if any(actual.get(key) != value for key, value in entitlements[name].items()):
            raise ValueError(f'{name} 签名权限不匹配')
        profile = read_profile(path / 'embedded.mobileprovision')
        if profile['UUID'] != signing[name][1]['UUID']:
            raise ValueError(f'{name} 描述文件与所选的商店描述文件不匹配')
    if platform == 'tvos':
        info = read_plist(app / 'Info.plist')
        if not info.get('TVTopShelfImage', {}).get('TVTopShelfPrimaryImageWide'):
            raise ValueError('tvOS 缺少宽幅 Top Shelf 资源')


def build_apple(source, staging, output, platform, team, signing, version, build):
    """归档后逐层进行证书签名，再由 Xcode 导出 IPA。"""
    scheme = next(iter(APPLE_TARGETS[platform]))
    sdk, label = {'ios': ('iphoneos', 'iOS'), 'tvos': ('appletvos', 'tvOS')}[platform]
    prepare_apple(source, platform)
    prefix = f'MoviePilot-{version}-{build}-{platform}'
    archive = staging / f'{prefix}.xcarchive'
    run('xcodebuild', 'archive', '-project', source / 'apple/MoviePilot.xcodeproj', '-scheme', scheme,
        '-configuration', 'Release', '-destination', f'generic/platform={label}', '-sdk', sdk,
        '-onlyUsePackageVersionsFromResolvedFile', '-clonedSourcePackagesDirPath', APPLE_PACKAGES,
        '-derivedDataPath', CACHE / f'DerivedData-{platform}', '-resultBundlePath', staging / f'{platform}.xcresult',
        '-archivePath', archive, '-jobs', '5', 'ARCHS=arm64', 'ONLY_ACTIVE_ARCH=NO',
        'CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO', 'MOVIEPILOT_APNS_ENVIRONMENT=production',
        f'MARKETING_VERSION={version}', f'CURRENT_PROJECT_VERSION={build}', cwd=source, log=staging / f'{platform}-archive.log')
    return export_apple(source, staging, output, archive, platform, team, signing, version, build)


def export_apple(source, staging, output, archive, platform, team, signing, version, build):
    """为归档补齐团队、证书和各目标权限，再导出并复核实际 IPA。"""
    cert, identity, profiles = signing
    expected = {name: store_entitlements(source, name, profile) for name, (_, profile) in profiles.items()}
    metadata = read_plist(archive / 'Info.plist')
    props = metadata['ApplicationProperties']
    app = archive / 'Products' / props['ApplicationPath']
    for name, path in bundle_paths(app, platform).items():
        for child in sorted((path / 'Frameworks').glob('*')):
            if child.suffix in ('.framework', '.dylib'):
                run('codesign', '--force', '--sign', cert, '--timestamp=none', child)
        shutil.copyfile(profiles[name][0], path / 'embedded.mobileprovision')
        entitlement = staging / f'{name}.entitlements'
        entitlement.write_bytes(plistlib.dumps(expected[name]))
        run('codesign', '--force', '--sign', cert, '--timestamp=none', '--generate-entitlement-der',
            '--entitlements', entitlement, path)
    props.update(Team=team, SigningIdentity=identity)
    (archive / 'Info.plist').write_bytes(plistlib.dumps(metadata))
    verify_apple(app, platform, profiles, expected, version, build)
    options = staging / f'{platform}-ExportOptions.plist'
    managed = [profile.get('IsXcodeManaged', False) for _, profile in profiles.values()]
    options_data = {
        'method': 'app-store-connect', 'destination': 'export',
        'teamID': team, 'signingCertificate': cert, 'manageAppVersionAndBuildNumber': False,
        'testFlightInternalTestingOnly': False, 'uploadSymbols': False,
    }
    if any(managed):
        options_data['signingStyle'] = 'automatic'
    else:
        options_data['signingStyle'] = 'manual'
        options_data['provisioningProfiles'] = {APPLE_BUNDLE + suffix: profiles[name][1]['UUID']
                                                for name, suffix in APPLE_TARGETS[platform].items()}
    options.write_bytes(plistlib.dumps(options_data))
    exported = staging / f'export-{platform}'
    run('xcodebuild', '-exportArchive', '-archivePath', archive, '-exportOptionsPlist', options,
        '-exportPath', exported, log=staging / f'{platform}-export.log')
    ipa, = exported.glob('*.ipa')
    unpacked = staging / f'verify-{platform}'
    run('ditto', '-x', '-k', ipa, unpacked)
    verify_apple(unpacked / 'Payload' / app.name, platform, profiles, expected, version, build)
    shutil.move(archive, output / archive.name)
    return shutil.move(ipa, output / f'MoviePilot-{version}-{build}-{platform}.ipa')


def apple_upload_key():
    """可选的团队 API 密钥只交给 Apple 工具，未配置时使用 Xcode 账户。"""
    path = os.environ.get('MOVIEPILOT_ASC_KEY_PATH')
    issuer = os.environ.get('MOVIEPILOT_ASC_ISSUER_ID')
    if not path and not issuer:
        return None
    if not path or not issuer:
        raise ValueError('请同时配置 MOVIEPILOT_ASC_KEY_PATH 和 MOVIEPILOT_ASC_ISSUER_ID')
    key = Path(path).expanduser().resolve()
    match = re.fullmatch(r'AuthKey_([A-Z0-9]+)[.]p8', key.name)
    if not match or key.is_relative_to(ROOT) or not key.is_file():
        raise ValueError('请指定仓库外的 AuthKey_<Key ID>.p8 文件')
    return key, match[1], issuer


def upload_apple(staging, platform, ipa, key):
    """用 Xcode 分发已验签的归档，或通过团队 API 密钥直接传送已验签的 IPA。"""
    print(f'正在上传 {ipa.name}', flush=True)
    if key:
        path, key_id, issuer = key
        command = ['xcrun', 'altool', '--upload-package', ipa, '--api-key', key_id,
                   '--api-issuer', issuer, '--p8-file-path', path, '-CDTempDir', staging]
    else:
        options = read_plist(staging / f'{platform}-ExportOptions.plist')
        options.update(destination='upload', manageAppVersionAndBuildNumber=False)
        upload_options = staging / f'{platform}-UploadOptions.plist'
        upload_options.write_bytes(plistlib.dumps(options))
        command = ['xcodebuild', '-exportArchive', '-archivePath', ipa.with_suffix('.xcarchive'),
                   '-exportOptionsPlist', upload_options, '-exportPath', staging / f'upload-{platform}']
    # 直接显示 Apple 工具的进度，不保存带有账户信息的额外日志，也不自动重传。
    if subprocess.run(command, cwd=staging).returncode:
        auth = '团队 API 密钥' if key else 'Xcode 的 Apple 账户登录状态及团队权限'
        raise RuntimeError(f'{ipa.name} 上传未确认，请检查{auth}和构建号。重试前先核对 App Store Connect。'
                           f'本地文件已保留在 {ipa.parent}')
    print(f'上传完成 → {ipa.name}，后续处理状态请在 App Store Connect 查看。', flush=True)


def harmony_environment():
    """定位正式版 HarmonyOS SDK 与 CLI，复用外置盘的 Rust 和构建工具缓存。"""
    env = os.environ.copy()
    cli = Path(env.get('HARMONY_CLI_HOME', HUAWEI_CLI)).expanduser().resolve()
    sdk = Path(env.get('DEVECO_SDK_HOME') or env.get('HOS_SDK_HOME') or cli / 'sdk').expanduser().resolve()
    info = json.loads((sdk / 'default/sdk-pkg.json').read_text())['data']
    if info.get('releaseType', '').lower() != 'release':
        raise ValueError('HarmonyOS 商店包需要正式版 SDK')
    java = Path(env.get('JAVA_HOME') or cli / 'tool/jre.app/Contents/Home') / 'bin/java'
    jar = sdk / 'default/openharmony/toolchains/lib/hap-sign-tool.jar'
    env.update(DEVECO_SDK_HOME=str(sdk), HOS_SDK_HOME=str(sdk), DEVECO_NODE_HOME=str(cli / 'tool/node'),
               JAVA_HOME=str(java.parent.parent), OHOS_NDK_HOME=str(sdk / 'default/openharmony/native'),
               CARGO_TARGET_DIR=str(EXTERNAL / 'moviepilot-rust-target'), OHOS_TARGETS='aarch64-unknown-linux-ohos',
               HVIGOR_USER_HOME=str(CACHE / 'hvigor'), npm_config_cache=str(CACHE / 'npm'),
               DYLD_LIBRARY_PATH=f'{sdk}/default/openharmony/previewer/common/bin:{sdk}/default/hms/toolchains/lib')
    paths = [cli / 'bin', cli / 'tool/node/bin', CACHE / 'harmony-tools/bin', Path.home() / '.cargo/bin']
    env['PATH'] = os.pathsep.join([*map(str, paths), env['PATH']])
    if not all(shutil.which(tool, path=env['PATH']) for tool in ('hvigorw', 'ohpm', 'cargo', 'rustup', 'node')):
        raise ValueError('缺少 HarmonyOS 命令行工具或 Rust 工具链')
    if not all(shutil.which(tool, path=env['PATH']) for tool in ('meson', 'ninja')):
        venv = CACHE / 'harmony-tools'
        run('uv', 'venv', '--python', sys.executable, venv)
        run('uv', 'pip', 'install', '--python', venv / 'bin/python', 'meson==1.13.1', 'ninja==1.13.0')
    if not java.is_file() or not jar.is_file():
        raise ValueError('缺少 HarmonyOS Java 或签名工具')
    return env, sdk, info['platformVersion'], java, jar


def harmony_keys(directory):
    """确认签名文件来自仓库外，并读取仅当前用户有权访问的私钥与口令。"""
    directory = directory.expanduser().resolve()
    files = {ext: (directory / f'moviepilot-client-release.{ext}').resolve() for ext in ('p12', 'cer', 'p7b')}
    password = (directory / '.storepass').resolve()
    for path in (*files.values(), password):
        if path.is_relative_to(ROOT) or not path.is_file():
            raise ValueError(f'缺少仓库外的鸿蒙签名材料 {path.name}')
    for path in (files['p12'], password):
        if path.stat().st_mode & 0o077:
            raise ValueError(f'请先将 {path.name} 设置为仅当前用户可读写（chmod 600）')
    helper = load_helper(ROOT / 'tools/harmony/build-appgallery.py')
    helper.verify_push_profile(files['p7b'])
    return files, password


def prepare_harmony(harmony, sdk_version, bundle, version, code, variant):
    """配置设备范围和权限用途说明，排除模拟器入口。"""
    manifest = harmony / 'AppScope/app.json5'
    app = json.loads(manifest.read_text())
    app['app'].update(bundleName=bundle, versionName=version, versionCode=code)
    manifest.write_text(json.dumps(app, indent=2, ensure_ascii=False) + '\n')
    profile_path = harmony / 'build-profile.json5'
    profile = json.loads(profile_path.read_text())
    for product in profile['app']['products']:
        product['targetSdkVersion'] = sdk_version
    tv, = (module for module in profile['modules'] if module['name'] == 'tv_entry')
    default, = (target for target in tv['targets'] if target['name'] == 'default')
    tv['targets'] = [{**default, 'applyToProducts': [
        'default' if 'tv_entry' in HARMONY_DEVICES[variant] else 'tv',
    ]}]
    profile_path.write_text(json.dumps(profile, indent=2, ensure_ascii=False) + '\n')
    entry = harmony / 'entry/src/main'
    module_path = entry / 'module.json5'
    module = json.loads(module_path.read_text())
    translations = {
        'camera': ('用于扫描二维码连接实例或配对电视。', 'Scan a QR code to connect an instance or pair a TV.',
                   '用於掃描 QR 碼連線執行個體或配對電視。'),
        'microphone': ('用于录制用户主动发送的语音消息。', 'Record voice messages when you choose to send one.',
                        '用於錄製使用者主動傳送的語音訊息。'),
    }
    names = set()
    for permission in module['module']['requestPermissions']:
        key = permission['name'].rsplit('.', 1)[-1].lower()
        if key in translations and permission.get('reason') == '$string:app_name':
            names.add(key)
            permission['reason'] = f'$string:mp_permission_{key}'
    module_path.write_text(json.dumps(module, indent=2, ensure_ascii=False) + '\n')
    for locale, index in [('base', 0), ('zh_CN', 0), ('en_US', 1), ('zh_TW', 2)]:
        path = entry / 'resources' / locale / 'element/string.json'
        strings = json.loads(path.read_text())
        existing = {item['name'] for item in strings['string']}
        for key in sorted(names):
            name = f'mp_permission_{key}'
            if name not in existing:
                strings['string'].append({'name': name, 'value': translations[key][index]})
        path.write_text(json.dumps(strings, indent=2, ensure_ascii=False) + '\n')


def verify_harmony(package, helper, variant, version, code):
    """验证 APP 与各入口 HAP 的包名、版本和设备声明，以及 Rust 内核。"""
    expected = HARMONY_DEVICES[variant]
    with zipfile.ZipFile(package) as archive:
        summary = json.loads(archive.read('pack.info'))['summary']
        app = summary['app']
        if app['bundleName'] != helper.BUNDLE or app['version'] != {'name': version, 'code': code}:
            raise ValueError('HarmonyOS APP 的包名或版本不匹配')
        modules = summary['modules']
        if (len(modules) != len(expected)
                or {module['distro']['moduleName']: sorted(module['deviceType']) for module in modules} != expected):
            raise ValueError('HarmonyOS APP 的入口和设备声明不匹配')
        haps = sorted(name for name in archive.namelist() if name.endswith('.hap'))
        if haps != sorted(f'{name}-default.hap' for name in expected):
            raise ValueError('HarmonyOS APP 的 HAP 列表不匹配')
        for name, devices in expected.items():
            with zipfile.ZipFile(io.BytesIO(archive.read(f'{name}-default.hap'))) as hap:
                meta = json.loads(hap.read('module.json'))
                app, module = meta['app'], meta['module']
                if (app['bundleName'], app['versionName'], app['versionCode']) != (helper.BUNDLE, version, code):
                    raise ValueError(f'HarmonyOS {name} 的包名或版本不匹配')
                if (module['name'] != name or module['type'] != 'entry'
                        or sorted(module['deviceTypes']) != devices):
                    raise ValueError(f'HarmonyOS {name} 的入口或设备声明不匹配')
                if 'libs/arm64-v8a/libmoviepilot_core_ohos.so' not in hap.namelist():
                    raise ValueError(f'HarmonyOS {name} 缺少 ARM64 Rust 内核')
                if name == 'entry':
                    helper.verify_mobile_entry(hap, meta)


def build_harmony(source, staging, output, tools, keys, alias, version, code, variant):
    """从同一提交编译 Rust 和 ArkTS，签名并验证指定设备范围的 APP。"""
    env, sdk, sdk_version, java, jar = tools
    files, password_path = keys
    helper = load_helper(ROOT / 'tools/harmony/build-appgallery.py')
    harmony = source / 'harmony'
    (harmony / 'local.properties').write_text(f'sdk.dir={sdk}\n')
    for key in ('TMPDIR', 'TMP', 'TEMP'):
        env[key] = str(staging)
    run('bash', source / 'tools/rust/build-harmony.sh', cwd=source, env=env, log=staging / 'harmony-rust.log')
    prepare_harmony(harmony, sdk_version, helper.BUNDLE, version, code, variant)
    run('ohpm', 'install', '--all', '--cache', CACHE / 'ohpm', cwd=harmony, env=env, log=staging / 'harmony-ohpm.log')
    run('hvigorw', 'assembleApp', '--mode', 'project', '-p', 'product=default',
        '-p', 'buildMode=release', '--no-daemon', cwd=harmony, env=env, log=staging / 'harmony-assemble.log')
    unsigned = harmony / 'build/outputs/default/harmony-default-unsigned.app'
    devices = 'phone-tablet-tv' if variant == 'all' else 'phone-tablet'
    name = f'MoviePilot-{version}-{code}-harmony-{devices}.app'
    signed = staging / name
    with tempfile.TemporaryDirectory(prefix='huawei-sign-', dir=staging) as directory:
        private = Path(directory)
        for ext, path in files.items():
            (private / f'release.{ext}').symlink_to(path)
        secret = password_path.read_bytes().strip()
        if not secret:
            raise ValueError('鸿蒙签名口令文件为空')
        helper.sign_app(str(java), jar, unsigned, signed, private, key_alias=alias, password=secret)
        chain, profile = private / 'verified.cer', private / 'verified.p7b'
        verified = run(java, '-jar', jar, 'verify-app', '-inFile', signed,
                       '-outCertChain', chain, '-outProfile', profile, env=env, capture=True)
        cert = re.search(rb'-----BEGIN CERTIFICATE-----\s*(.*?)\s*-----END CERTIFICATE-----',
                         files['cer'].read_bytes(), re.S)
        if not cert or re.sub(rb'\s+', b'', cert[1]) not in re.sub(rb'\s+', b'', chain.read_bytes()):
            raise ValueError('鸿蒙 APP 签名证书不匹配')
        if b'verify-app success' not in verified or profile.read_bytes() != files['p7b'].read_bytes():
            raise ValueError('鸿蒙 APP 签名或发布描述文件校验失败')
    verify_harmony(signed, helper, variant, version, code)
    return shutil.move(signed, output / name)


@contextmanager
def build_source(staging):
    """拉取最新 v2 并新建分离工作树，不要求主仓干净，也不移动当前分支。"""
    run('git', 'fetch', '--no-tags', 'origin', 'refs/heads/v2', cwd=ROOT)
    revision = run('git', 'rev-parse', 'FETCH_HEAD', cwd=ROOT, capture=True).decode().strip()
    source = staging / 'source'
    run('git', 'worktree', 'add', '--quiet', '--detach', source, revision, cwd=ROOT)
    try:
        yield source, revision
    finally:
        run('git', 'worktree', 'remove', '--force', source, cwd=ROOT)


def break_on_signal(number, _frame):
    """通过正常异常退出清理隔离工作树和临时签名目录。"""
    raise SystemExit(128 + number)


def main():
    """解析版本与平台，串行构建并保留完成的安装包及校验和。"""
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--build-number', type=int, help='覆盖构建号，默认使用远端 BUILD_NUMBER')
    parser.add_argument('--version', help='三端均使用指定的 MAJOR.MINOR.PATCH 版本，默认使用远端平台版本')
    parser.add_argument('--platform', action='append', choices=(*APPLE_TARGETS, 'harmony'), help='可重复指定，默认构建全部')
    parser.add_argument('--upload-apple', action='store_true',
                        help='校验后上传至 App Store Connect，默认只构建 iOS 和 tvOS。使用 Xcode 账户，'
                             '或配置 MOVIEPILOT_ASC_KEY_PATH 和 MOVIEPILOT_ASC_ISSUER_ID')
    parser.add_argument('--apple-team', default=os.environ.get('MOVIEPILOT_APPLE_TEAM'), help='覆盖本机 Apple Team ID')
    parser.add_argument('--harmony-signing-dir', type=Path,
                        default=Path(os.environ.get('MOVIEPILOT_HARMONY_SIGNING_DIR', HUAWEI_KEYS)))
    parser.add_argument('--harmony-key-alias', default=os.environ.get('MOVIEPILOT_HARMONY_KEY_ALIAS', 'moviepilot-release'))
    parser.add_argument('--harmony-devices', choices=HARMONY_DEVICES, default='all',
                        help='all 包含手机、平板、智慧屏，mobile 仅含手机和平板（默认 all）')
    args = parser.parse_args()
    defaults = list(APPLE_TARGETS) if args.upload_apple else [*APPLE_TARGETS, 'harmony']
    platforms = list(dict.fromkeys(args.platform or defaults))
    if args.upload_apple and not any(p in APPLE_TARGETS for p in platforms):
        parser.error('--upload-apple 需要选择 ios 或 tvos')
    if args.build_number is not None and args.build_number < 1:
        parser.error('--build-number 必须为正整数')
    if args.version and not re.fullmatch(r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)', args.version):
        parser.error('--version 必须为 MAJOR.MINOR.PATCH')
    if not EXTERNAL.is_dir() or not EXTERNAL.resolve().is_relative_to('/Volumes/DISK'):
        raise ValueError('请挂载外置盘 /Volumes/DISK 并确认 TmpBuild 可用')
    os.umask(0o077)
    signal.signal(signal.SIGTERM, break_on_signal)
    CACHE.mkdir(exist_ok=True)
    with (CACHE / 'build.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError('已有商店打包任务正在运行') from None
        with tempfile.TemporaryDirectory(prefix='.moviepilot-store-', dir=EXTERNAL) as directory:
            staging = Path(directory)
            os.environ.update({name: str(staging) for name in ('TMPDIR', 'TMP', 'TEMP')})
            team = apple_team(args.apple_team) if any(p in APPLE_TARGETS for p in platforms) else None
            upload_key = apple_upload_key() if args.upload_apple else None
            signing = apple_signing(platforms, team) if team else {}
            if 'harmony' in platforms:
                huawei_keys = harmony_keys(args.harmony_signing_dir)
                huawei_tools = harmony_environment()
            pending = []
            with build_source(staging) as (source, revision):
                versioner = load_helper(source / 'tools/sync-version.py')
                apple, _, harmony, build = versioner.read_platform_versions(source)
                apple = args.version or apple
                harmony = args.version or harmony
                build = args.build_number or build
                code = versioner.version_code_from_semver(harmony, build)
                print(f'源码 {revision[:12]} · Apple {apple} ({build}) · HarmonyOS {harmony} ({code})', flush=True)
                stamp = datetime.now().strftime('%Y%m%d-%H%M%S')
                output = EXTERNAL / 'MoviePilot-Packages' / f'{stamp}-{revision[:8]}-{build}'
                output.mkdir(parents=True)
                (output / 'source.txt').write_text(f'origin/v2 {revision}\nApple {apple} ({build})\nHarmonyOS {harmony} ({code})\n')
                print(f'输出目录 {output}', flush=True)
                for platform in platforms:
                    if platform in APPLE_TARGETS:
                        artifact = build_apple(source, staging, output, platform, team, signing[platform], apple, build)
                    else:
                        artifact = build_harmony(source, staging, output, huawei_tools, huawei_keys, args.harmony_key_alias,
                                                 harmony, code, args.harmony_devices)
                    with artifact.open('rb') as file, (output / 'SHA256SUMS').open('a') as sums:
                        sums.write(f'{file_digest(file, "sha256").hexdigest()}  {artifact.name}\n')
                    print(f'签名校验通过 → {artifact}', flush=True)
                    if args.upload_apple and platform in APPLE_TARGETS:
                        pending.append((platform, artifact))
            # 所选平台全部打包成功、校验和落盘后再执行外部操作。
            for platform, artifact in pending:
                upload_apple(staging, platform, artifact, upload_key)
    print('打包完成。')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError, zipfile.BadZipFile) as err:
        sys.exit(f'执行失败：{err}')
