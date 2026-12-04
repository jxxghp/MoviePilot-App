"""固定 RP 发布关联生成器的格式与防覆盖回归，不使用真实签名身份。"""

import argparse
import base64
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

SPEC = importlib.util.spec_from_file_location(
    "associations", Path(__file__).parents[1] / "native-passkey-associations.py")
GENERATOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(GENERATOR)


class NativePasskeyAssociationTests(unittest.TestCase):
    """使用明确的合成标识校验发布文件，禁止默认或占位信任。"""

    def args(self, **changes):
        """每个案例独立声明平台身份，不隐式信任调试证书。"""
        values = dict(apple_app_id=[], android_package=None, android_sha256=[], harmony_app_identifier=[])
        return argparse.Namespace(**(values | changes))

    def test_android_fingerprint_and_origin_share_exact_digest(self):
        """DAL 指纹和实例 Origin 必须来自同一个 32 字节证书摘要。"""
        digest = bytes(range(32))
        files = GENERATOR.documents(self.args(android_package="com.example.synthetic", android_sha256=[digest.hex()]))
        target = json.loads(files[".well-known/assetlinks.json"])[0]["target"]
        self.assertEqual(target["sha256_cert_fingerprints"], [":".join(f"{part:02X}" for part in digest)])
        origin = base64.urlsafe_b64encode(digest).decode().rstrip("=")
        self.assertIn("android:apk-key-hash:" + origin, files["native-passkey-backend.env"])
        self.assertNotIn(".well-known/apple-app-site-association", files)

    def test_requires_explicit_valid_identities(self):
        """无身份、半组 Android 身份、通配 App ID 和损坏摘要都必须失败。"""
        for args in [self.args(), self.args(android_package="com.example.synthetic"),
                     self.args(android_sha256=["00" * 32]), self.args(apple_app_id=["*.example"]),
                     self.args(android_package="com.example.synthetic", android_sha256=["00"]),
                     self.args(harmony_app_identifier=["*empty*"])]:
            with self.subTest(args=args), self.assertRaises(ValueError):
                GENERATOR.documents(args)

    def test_harmony_does_not_guess_authenticator_origin(self):
        """App Linking 标识不能自动转成未核验的 WebAuthn Origin。"""
        files = GENERATOR.documents(self.args(harmony_app_identifier=["synthetic-app-identifier"]))
        self.assertEqual(set(files), {".well-known/applinking.json"})

    def test_repeat_is_idempotent_and_different_content_is_preserved(self):
        """重复生成无漂移；既有关联不被覆盖，也不留下部分新文件。"""
        files = GENERATOR.documents(self.args(apple_app_id=["SYNTHETIC1.com.example.synthetic"]))
        with tempfile.TemporaryDirectory(prefix="native-passkey-associations-") as temporary:
            output = Path(temporary)
            GENERATOR.write_documents(output, files)
            GENERATOR.write_documents(output, files)
            existing = output / ".well-known/apple-app-site-association"
            existing.write_text("existing website association\n")
            with self.assertRaises(ValueError):
                GENERATOR.write_documents(output, {"extra.json": "{}", **files})
            self.assertFalse((output / "extra.json").exists())
            self.assertEqual(existing.read_text(), "existing website association\n")
