"""使用合成公开元数据验证重签边界，不读取本机证书、私钥或描述文件。"""

from datetime import datetime, timezone
import importlib.util
from pathlib import Path
import unittest


SPEC = importlib.util.spec_from_file_location('passkey_signing', Path(__file__).parents[1]
                                            / 'ios/verify-native-passkey-signing.py')
VERIFY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VERIFY)


class NativePasskeySigningTests(unittest.TestCase):
    """公开发行包允许重签，但域名关联只能由获授权的正式身份继承。"""

    def test_requires_actual_authorized_identity_and_profile(self):
        """接受精确正式身份，逐项拒绝个人团队、缺权限、过期及错误证书。"""
        info = {'CFBundleIdentifier': 'com.moviepilot.app', 'MoviePilotNativePasskeysEnabled': True}
        entitlements = {'application-identifier': VERIFY.APP_ID,
                        'com.apple.developer.team-identifier': 'ZJTN8M3KZB',
                        'com.apple.developer.associated-domains': [VERIFY.DOMAIN]}
        profile = {'Entitlements': dict(entitlements), 'TeamIdentifier': ['ZJTN8M3KZB'],
                   'ExpirationDate': datetime(2030, 1, 1), 'DeveloperCertificates': [b'synthetic-certificate']}
        now = datetime(2026, 12, 1, tzinfo=timezone.utc)
        self.assertTrue(VERIFY.verify_metadata(info, entitlements, profile, b'synthetic-certificate', now)['nativePasskeys'])
        for changed, changed_profile, certificate in [
            (dict(entitlements, **{'application-identifier': 'PERSONAL.com.moviepilot.app'}), profile, b'synthetic-certificate'),
            (dict(entitlements, **{'com.apple.developer.associated-domains': []}), profile, b'synthetic-certificate'),
            (entitlements, dict(profile, Entitlements={}), b'synthetic-certificate'),
            (entitlements, dict(profile, ExpirationDate=datetime(2020, 1, 1)), b'synthetic-certificate'),
            (entitlements, profile, b'other-certificate'),
        ]:
            with self.subTest(certificate=certificate), self.assertRaises(ValueError):
                VERIFY.verify_metadata(info, changed, changed_profile, certificate, now)
