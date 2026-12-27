"""检查标准版与兼容版的 AetherEngine 依赖声明，区分省略 traits 与显式空数组。"""

import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

APPLE = Path(__file__).resolve().parents[2] / "apple"
STANDARD_TRAITS = {
    "TrueHDObjectAudio",
    "DTSXObjectAudio",
    "DolbyVisionFelCurves",
    "DualLayerDolbyVision",
    "DolbyVisionStillReshaping",
}


class ApplePackageTraitTests(unittest.TestCase):
    """在通用工具测试中保护覆盖规则，安装 XcodeGen 的 Mac 另验实际工程。"""

    def test_legacy_replaces_package_without_traits(self):
        """兼容版必须整体替换父包，防止数组合并或生成空 traits。"""
        spec = (APPLE / "project-legacy.yml").read_text(encoding="utf-8")
        package = re.search(r"(?m)^  AetherEngine:REPLACE:\s*\n((?:    [^\n]*\n)+)", spec)
        self.assertIsNotNone(package, "需要整体替换 AetherEngine 包定义")
        block = package.group(1)
        pin = next(
            item for item in json.loads((APPLE / "Package.legacy.resolved").read_text())["pins"]
            if item["identity"] == "aetherengine"
        )
        self.assertIn(f'url: {pin["location"]}', block)
        self.assertIn(f'exactVersion: {pin["state"]["version"]}', block)
        self.assertNotRegex(block, r"(?m)^\s*traits\s*:")

    @unittest.skipUnless(sys.platform == "darwin" and shutil.which("xcodegen"), "需要 macOS 与 XcodeGen")
    def test_generated_package_references(self):
        """读取两份生成工程，直接断言兼容版没有该键且标准版保留高级音画特性。"""
        with tempfile.TemporaryDirectory() as directory:
            for spec, name in (("project.yml", "MoviePilot"), ("project-legacy.yml", "MoviePilotLegacy")):
                with self.subTest(project=name):
                    subprocess.run(
                        ["xcodegen", "generate", "--quiet", "--spec", spec, "--project", directory],
                        cwd=APPLE, check=True,
                    )
                    path = Path(directory) / f"{name}.xcodeproj" / "project.pbxproj"
                    project = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", path]))
                    engine, = [
                        item for item in project["objects"].values()
                        if item["isa"] == "XCRemoteSwiftPackageReference"
                        and item["repositoryURL"].endswith("/AetherEngine")
                    ]
                    if name == "MoviePilotLegacy":
                        self.assertNotIn("traits", engine)
                    else:
                        self.assertEqual(set(engine["traits"]), STANDARD_TRAITS)
