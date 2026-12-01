#!/usr/bin/env python3
"""独立校验重签后的真机 .app；公开 unsigned IPA 的结构校验不能替代此项。"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

APP_ID = 'ZJTN8M3KZB.com.moviepilot.app'
DOMAIN = 'webcredentials:movie-pilot.org'


def verify_metadata(info: dict, entitlements: dict, profile: dict, certificate: bytes,
                    now: datetime | None = None) -> dict:
    """核对最终签名与描述文件的公开身份、权限、有效期及签名证书归属。"""
    team, bundle = APP_ID.split('.', 1)
    grants = profile.get('Entitlements', {})
    if info.get('CFBundleIdentifier') != bundle or info.get('MoviePilotNativePasskeysEnabled') is not True:
        raise ValueError('安装包身份不匹配或原生通行密钥未开启')
    if entitlements.get('application-identifier') != APP_ID or grants.get('application-identifier') != APP_ID:
        raise ValueError('最终 App ID 与官方 AASA 关联身份不匹配')
    if entitlements.get('com.apple.developer.team-identifier') != team or team not in profile.get('TeamIdentifier', []):
        raise ValueError('最终签名团队与官方 AASA 关联团队不匹配')
    if DOMAIN not in entitlements.get('com.apple.developer.associated-domains', []):
        raise ValueError('最终签名缺少固定 RP 的 webcredentials 权限')
    allowed = grants.get('com.apple.developer.associated-domains', [])
    if DOMAIN not in allowed and '*' not in allowed:
        raise ValueError('描述文件未授权 Associated Domains')
    expires = profile.get('ExpirationDate')
    if not isinstance(expires, datetime):
        raise ValueError('描述文件缺少有效期')
    if expires.replace(tzinfo=timezone.utc) <= (now or datetime.now(timezone.utc)):
        raise ValueError('描述文件已过期')
    if certificate not in profile.get('DeveloperCertificates', []):
        raise ValueError('实际签名证书不在描述文件授权范围内')
    return {'applicationIdentifier': APP_ID, 'associatedDomain': DOMAIN,
            'certificateSha256': hashlib.sha256(certificate).hexdigest(),
            'profileExpires': expires.isoformat(), 'nativePasskeys': True}


def verify_app(app: Path) -> dict:
    """调用系统工具验证真实签名，仅输出公开标识，临时证书文件及时清理。"""
    profile_file = app / 'embedded.mobileprovision'
    if not app.is_dir() or not profile_file.is_file():
        raise ValueError('必须指定带有效描述文件且已正式重签的真机 .app')
    try:
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)],
                       check=True, capture_output=True)
        signed = subprocess.check_output(['codesign', '--display', '--entitlements', ':-', str(app)],
                                         stderr=subprocess.DEVNULL)
        decoded = subprocess.check_output(['security', 'cms', '-D', '-i', str(profile_file)],
                                          stderr=subprocess.DEVNULL)
        temporary_base = Path(os.environ.get('RUNNER_TEMP') or os.environ.get('TMPDIR')
                              or '/Volumes/DISK/TmpBuild')
        with tempfile.TemporaryDirectory(prefix='passkey-signing-', dir=temporary_base) as directory:
            prefix = Path(directory) / 'certificate'
            subprocess.run(['codesign', '--display', '--extract-certificates', str(prefix), str(app)],
                           check=True, capture_output=True)
            certificate = prefix.with_name(prefix.name + '0').read_bytes()
        return verify_metadata(plistlib.loads((app / 'Info.plist').read_bytes()),
                               plistlib.loads(signed), plistlib.loads(decoded), certificate)
    except (subprocess.CalledProcessError, OSError, plistlib.InvalidFileException) as error:
        raise ValueError('系统签名、描述文件或证书验证失败；原始签名材料不会输出') from error


def main() -> int:
    """提供正式安装前的独立命令行检查，不把未签名发行包报告为真机可用。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(verify_app(args.app), ensure_ascii=False))
    except ValueError as error:
        parser.exit(1, f'iOS 原生通行密钥签名校验失败：{error}\n')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
