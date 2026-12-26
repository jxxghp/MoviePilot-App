"""验证 Apple TV（tvOS）未签名 IPA 校验器边界：真机平台、Top Shelf 扩展、共享组与无证书元数据。"""

import importlib.util
import plistlib
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path


SPEC = importlib.util.spec_from_file_location(
    "verify_tvos_ipa", Path(__file__).parents[1] / "ios/verify-tvos-ipa.py"
)
VERIFY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VERIFY)

AETHER_LIBS = (
    "avcodec",
    "avfilter",
    "avformat",
    "avutil",
    "swresample",
    "swscale",
    "dav1d",
    "zimg",
    "zvbi",
)


def metadata(*, flags=2, cms=b"", group=VERIFY.APP_GROUP):
    """构造无真实证书的合成 ad-hoc 签名元数据。"""
    xml = plistlib.dumps({"com.apple.security.application-groups": [group]})
    members = [
        (0, struct.pack(">11I", 0xFADE0C02, 44, 0x20001, flags, 0, 0, 0, 0, 0, 0, 0)),
        (5, struct.pack(">2I", 0xFADE7171, len(xml) + 8) + xml),
    ]
    if cms:
        members.append((0x10000, struct.pack(">2I", 0xFADE0B01, len(cms) + 8) + cms))
    offset = 12 + 8 * len(members)
    table = bytearray()
    body = bytearray()
    for slot, member in members:
        table += struct.pack(">2I", slot, offset)
        body += member
        offset += len(member)
    return struct.pack(">3I", 0xFADE0CC0, offset, len(members)) + table + body


def executable(*, platform=VERIFY.PLATFORM_TVOS, signature=None):
    """合成仅含平台与签名加载命令的 arm64 Mach-O 文件。"""
    commands = struct.pack("<6I", 0x32, 24, platform, 0, 0, 0)
    count = 1
    if signature is not None:
        count += 1
        commands += struct.pack("<4I", 0x1D, 16, 32 + 24 + 16, len(signature))
    return struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2, count, len(commands), 0, 0) + commands + (signature or b"")


def build_ipa(
    path: Path,
    *,
    version="2.2.0",
    build="53",
    platform=VERIFY.PLATFORM_TVOS,
    include_topshelf=True,
    group=VERIFY.APP_GROUP,
    cms=b"",
):
    info = {
        "CFBundleIdentifier": VERIFY.BUNDLE_IDENTIFIER,
        "CFBundleExecutable": "MoviePilotTV",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "DTPlatformName": "appletvos",
        "CFBundleSupportedPlatforms": ["AppleTVOS"],
        "MinimumOSVersion": "17.4",
    }
    ext_info = {
        "CFBundleIdentifier": VERIFY.TOPSHELF_BUNDLE_ID,
        "CFBundleExecutable": "MoviePilotTVTopShelf",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "DTPlatformName": "appletvos",
        "CFBundleSupportedPlatforms": ["AppleTVOS"],
    }
    sig = metadata(group=group, cms=cms)
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("Payload/MoviePilotTV.app/Info.plist", plistlib.dumps(info))
        archive.writestr(
            "Payload/MoviePilotTV.app/MoviePilotTV",
            executable(platform=platform, signature=sig),
        )
        for lib in AETHER_LIBS:
            archive.writestr(
                f"Payload/MoviePilotTV.app/Frameworks/AetherLib{lib}.framework/AetherLib{lib}",
                b"fw",
            )
        if include_topshelf:
            archive.writestr(
                "Payload/MoviePilotTV.app/PlugIns/MoviePilotTVTopShelf.appex/Info.plist",
                plistlib.dumps(ext_info),
            )
            archive.writestr(
                "Payload/MoviePilotTV.app/PlugIns/MoviePilotTVTopShelf.appex/MoviePilotTVTopShelf",
                executable(platform=VERIFY.PLATFORM_TVOS, signature=metadata()),
            )


class VerifyTVOSIPATests(unittest.TestCase):
    def test_accepts_valid_unsigned_tvos_ipa(self):
        with tempfile.TemporaryDirectory() as tmp:
            ipa = Path(tmp) / "MoviePilot-2.2.0-tvos-unsigned.ipa"
            build_ipa(ipa)
            summary = VERIFY.verify_tvos_ipa(ipa, "2.2.0", "53")
            self.assertEqual(summary["bundle_id"], "com.moviepilot.app.tv")
            self.assertEqual(summary["platform"], "appletvos")
            self.assertEqual(summary["extensions"], ["com.moviepilot.app.tv.topshelf"])

    def test_rejects_simulator_binary_and_cms_and_missing_topshelf(self):
        with tempfile.TemporaryDirectory() as tmp:
            sim_ipa = Path(tmp) / "sim.ipa"
            build_ipa(sim_ipa, platform=8)  # PLATFORM_TVOSSIMULATOR
            with self.assertRaises(ValueError):
                VERIFY.verify_tvos_ipa(sim_ipa, "2.2.0", "53")

            cms_ipa = Path(tmp) / "cms.ipa"
            build_ipa(cms_ipa, cms=b"cert")
            with self.assertRaises(ValueError):
                VERIFY.verify_tvos_ipa(cms_ipa, "2.2.0", "53")

            no_ext = Path(tmp) / "no_ext.ipa"
            build_ipa(no_ext, include_topshelf=False)
            with self.assertRaises(ValueError):
                VERIFY.verify_tvos_ipa(no_ext, "2.2.0", "53")


if __name__ == "__main__":
    unittest.main()
