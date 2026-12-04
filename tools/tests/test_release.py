"""验证同版本不同 Build 的发布身份及三端版本同步，不访问 GitHub。"""

import importlib.util
from pathlib import Path
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("release", ROOT / "tools/release.py")
assert SPEC and SPEC.loader
RELEASE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RELEASE)


class ReleaseTests(unittest.TestCase):
    """约束 Build 发布不会重用旧发布标签，并保留各平台独立版本。"""

    def test_each_build_has_its_own_release(self):
        """只递增 Build 时保留版本号，并生成不同标签。"""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "VERSION").write_text("2.1\n")
            (root / "BUILD_NUMBER").write_text("48\n")
            first = RELEASE.release_metadata(root)
            (root / "BUILD_NUMBER").write_text("49\n")
            second = RELEASE.release_metadata(root)
            self.assertEqual(first["release_tag"], "v2.1-build48")
            self.assertEqual(first["ios_bundle_version"], "2.1.0")
            self.assertEqual(first["android_version_code"], "2010048")
            self.assertEqual(first["harmony_version_code"], "2010048")
            self.assertEqual(second["release_tag"], "v2.1-build49")
            self.assertEqual(second["ios_bundle_version"], "2.1.0")
            self.assertEqual(second["android_version_code"], "2010049")
            self.assertEqual(first["version"], second["version"])

    def test_explicit_tag_must_match_version_and_build(self):
        """错误 Build、版本、非规范标签及注入换行均不能进入发布输出。"""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "VERSION").write_text("2.1.0")
            (root / "BUILD_NUMBER").write_text("48")
            self.assertEqual(RELEASE.release_metadata(root, "v2.1.0")["release_tag"], "v2.1.0")
            self.assertEqual(RELEASE.release_metadata(root, "v2.1.0-build48")["build_number"], "48")
            for tag in ["v2.1.0-build47", "v2.1.1-build48", "v2.1.0-build048", "v2.1.0\nrelease_tag=x"]:
                with self.subTest(tag=tag), self.assertRaises(ValueError):
                    RELEASE.release_metadata(root, tag)

    def test_platform_versions_and_large_build_are_preserved(self):
        """独立平台版本不跟随 iOS 改写，Build 超过两位仍保持独立标签。"""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "VERSION").write_text("2.1")
            (root / "BUILD_NUMBER").write_text("148")
            (root / "VERSION_ANDROID").write_text("2.0.9")
            (root / "VERSION_HARMONY").write_text("2.1.0")
            values = RELEASE.release_metadata(root)
            self.assertEqual(values["android_version"], "2.0.9")
            self.assertEqual(values["harmony_version"], "2.1.0")
            self.assertEqual(values["release_tag"], "v2.1-build148")
            self.assertEqual(values["ios_bundle_version"], "2.1.0")
            self.assertEqual(values["android_version_code"], "2001048")
            self.assertEqual(values["harmony_version_code"], "2010148")

    def test_two_part_version_syncs_ios_and_cargo_correctly(self):
        """iOS 保留两段展示，Cargo 补齐三段，重复同步保持稳定。"""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "VERSION").write_text("2.1")
            (root / "BUILD_NUMBER").write_text("48")
            files = {
                "ios/project.yml": "MARKETING_VERSION: 2.1.1\nCURRENT_PROJECT_VERSION: 47\n",
                "ios/MoviePilot.xcodeproj/project.pbxproj": "MARKETING_VERSION = 2.1.1;\nCURRENT_PROJECT_VERSION = 47;\n",
                "shared/core-rust/Cargo.toml": '[workspace.package]\nversion = "2.1.1"\n',
            }
            for name, content in files.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content)
            RELEASE.SYNC_VERSION.sync_version(root)
            self.assertIn("MARKETING_VERSION = 2.1;", (root / "ios/MoviePilot.xcodeproj/project.pbxproj").read_text())
            self.assertIn('version = "2.1.0"', (root / "shared/core-rust/Cargo.toml").read_text())
            self.assertEqual(RELEASE.SYNC_VERSION.version_code_from_semver("2.1", 48), 2010048)
            self.assertEqual(RELEASE.SYNC_VERSION.sync_version(root, check=True), [])


if __name__ == "__main__":
    unittest.main()
