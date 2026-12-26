#!/usr/bin/env python3
"""核对 Apple TV（tvOS）真机未签名 IPA；无证书元数据仍须安装者重签。"""

import argparse
import hashlib
import json
import plistlib
import re
import struct
import zipfile
from pathlib import Path, PurePosixPath


APP_GROUP = "group.com.moviepilot.app.tv"
BUNDLE_IDENTIFIER = "com.moviepilot.app.tv"
TOPSHELF_EXTENSION = "MoviePilotTVTopShelf"
TOPSHELF_BUNDLE_ID = "com.moviepilot.app.tv.topshelf"
PLATFORM_TVOS = 3


def verify_metadata_signature(signature: bytes) -> None:
    """主包与 Top Shelf 扩展仅保留共享组 ad-hoc 元数据，不能夹带证书签名。"""
    if len(signature) < 12:
        raise ValueError("代码签名被截断")
    magic, length, count = struct.unpack_from(">3I", signature)
    if magic != 0xFADE0CC0 or not 12 + count * 8 <= length <= len(signature) or count > 32:
        raise ValueError("代码签名索引无效")
    slots = set()
    ranges = []
    entitlements = None
    for index in range(count):
        slot, offset = struct.unpack_from(">2I", signature, 12 + index * 8)
        if slot in slots or offset < 12 + count * 8 or offset + 8 > length:
            raise ValueError("代码签名成员无效")
        slots.add(slot)
        member_magic, size = struct.unpack_from(">2I", signature, offset)
        if size < 8 or offset + size > length or any(offset < end and start < offset + size for start, end in ranges):
            raise ValueError("代码签名成员重叠或截断")
        ranges.append((offset, offset + size))
        if slot == 0 or 0x1000 <= slot <= 0x1005:
            if member_magic != 0xFADE0C02 or size < 44 or struct.unpack_from(">I", signature, offset + 12)[0] & 2 == 0:
                raise ValueError("仅允许 ad-hoc 元数据签名")
        elif slot == 5:
            if member_magic != 0xFADE7171 or size > 65536:
                raise ValueError("共享组声明无效")
            entitlements = plistlib.loads(signature[offset + 8:offset + size])
        elif slot == 0x10000 and size != 8:
            raise ValueError("发布包不能包含 CMS 证书签名")
    expected = {"com.apple.security.application-groups": [APP_GROUP]}
    if 0 not in slots or entitlements != expected:
        raise ValueError(f"发布包的共享组声明不匹配：{entitlements!r}，预期 {expected!r}")


def verify_device_executable(binary: bytes) -> None:
    """核对 arm64 tvOS 真机平台及 ad-hoc 共享组签名。"""
    if len(binary) < 32:
        raise ValueError("可执行文件缺少 Mach-O 头")
    magic, cpu, _, file_type, commands, commands_size, _, _ = struct.unpack_from("<8I", binary)
    if (magic, cpu, file_type) != (0xFEEDFACF, 0x0100000C, 2):
        raise ValueError("可执行文件必须为 arm64 Mach-O 二进制")
    end = 32 + commands_size
    if commands > 4096 or commands_size > 1024 * 1024 or end > len(binary):
        raise ValueError("Mach-O 加载命令被截断")
    position = 32
    platforms = []
    signature = None
    for _ in range(commands):
        if position + 8 > end:
            raise ValueError("Mach-O 加载命令无效")
        command, size = struct.unpack_from("<2I", binary, position)
        if size < 8 or position + size > end:
            raise ValueError("Mach-O 加载命令长度无效")
        if command == 0x32 and size >= 24:  # LC_BUILD_VERSION，PLATFORM_TVOS = 3
            platforms.append(struct.unpack_from("<I", binary, position + 8)[0])
        if command == 0x1D:  # LC_CODE_SIGNATURE
            if signature is not None or size != 16:
                raise ValueError("可执行文件含非预期签名")
            offset, length = struct.unpack_from("<2I", binary, position + 8)
            if offset < end or length > 4 * 1024 * 1024 or offset + length > len(binary):
                raise ValueError("代码签名范围无效")
            signature = binary[offset:offset + length]
        position += size
    if position != end or platforms != [PLATFORM_TVOS]:
        raise ValueError(f"可执行文件不是 tvOS 真机平台（实际 platforms={platforms!r}），不能发布模拟器产物")
    if signature is None:
        raise ValueError("安装包缺少用于重签的共享组元数据")
    verify_metadata_signature(signature)


def verify_tvos_ipa(path: Path, version: str, build_number: str) -> dict:
    """校验 Apple TV 未签名 IPA 的结构、版本、平台、Top Shelf 扩展与 AetherEngine 动态库。"""
    with zipfile.ZipFile(path) as archive:
        corrupt = archive.testzip()
        if corrupt:
            raise ValueError(f"ZIP 校验失败：{corrupt}")
        names = archive.namelist()
        if len(names) != len(set(names)):
            raise ValueError("ZIP 含重名条目")
        for name in names:
            parts = PurePosixPath(name).parts
            if not parts or parts[0] != "Payload" or ".." in parts:
                raise ValueError("ZIP 必须仅包含 Payload 安装目录")
            if parts[-1] == "embedded.mobileprovision":
                raise ValueError("IPA 不应包含描述文件")
        plists = [name for name in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        if len(plists) != 1:
            raise ValueError("IPA 必须包含且仅包含一个 App")
        info = plistlib.loads(archive.read(plists[0]))
        expected = {
            "CFBundleIdentifier": BUNDLE_IDENTIFIER,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build_number,
            "DTPlatformName": "appletvos",
            "CFBundleSupportedPlatforms": ["AppleTVOS"],
            "MinimumOSVersion": "17.4",
        }
        for key, value in expected.items():
            if info.get(key) != value:
                raise ValueError(f"{key} 不匹配：{info.get(key)!r}，预期 {value!r}")

        app_root = PurePosixPath(plists[0]).parent.as_posix()
        executable = info.get("CFBundleExecutable")
        if not executable or f"{app_root}/{executable}" not in names:
            raise ValueError("IPA 缺少主可执行文件")
        verify_device_executable(archive.read(f"{app_root}/{executable}"))

        # 校验 AetherEngine 动态框架完整嵌入
        libraries = {"avcodec", "avfilter", "avformat", "avutil", "swresample",
                     "swscale", "dav1d", "zimg", "zvbi"}
        fw_prefix = f"{app_root}/Frameworks/"
        fw_entries = [p.removeprefix(fw_prefix) for p in names if p.startswith(fw_prefix)]
        binaries = {n for n in fw_entries if re.fullmatch(r"[^/]+\.framework/[^/]+", n)}
        expected_fws = {f"AetherLib{lib}.framework/AetherLib{lib}" for lib in libraries}
        if not expected_fws.issubset(binaries):
            missing = sorted(expected_fws - binaries)
            raise ValueError(f"tvOS 缺少预期的 AetherEngine 媒体框架：{missing}")

        # 校验 Top Shelf 扩展
        ext_plists = [
            name for name in names
            if re.fullmatch(rf"{re.escape(app_root)}/PlugIns/[^/]+\.appex/Info\.plist", name)
        ]
        if len(ext_plists) != 1 or not ext_plists[0].endswith(f"/{TOPSHELF_EXTENSION}.appex/Info.plist"):
            raise ValueError(f"tvOS 必须包含且仅包含 {TOPSHELF_EXTENSION}.appex，实际：{ext_plists!r}")
        ext_info = plistlib.loads(archive.read(ext_plists[0]))
        ext_expected = {
            "CFBundleIdentifier": TOPSHELF_BUNDLE_ID,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build_number,
            "DTPlatformName": "appletvos",
            "CFBundleSupportedPlatforms": ["AppleTVOS"],
        }
        for key, value in ext_expected.items():
            if ext_info.get(key) != value:
                raise ValueError(f"Top Shelf 扩展 {key} 不匹配：{ext_info.get(key)!r}，预期 {value!r}")
        ext_root = PurePosixPath(ext_plists[0]).parent.as_posix()
        ext_exec = ext_info.get("CFBundleExecutable")
        if not ext_exec or f"{ext_root}/{ext_exec}" not in names:
            raise ValueError("Top Shelf 扩展缺少可执行文件")
        verify_device_executable(archive.read(f"{ext_root}/{ext_exec}"))

    sha256 = hashlib.sha256(path.read_bytes()).hexdigest()
    return {
        "file": path.name,
        "bundle_id": info["CFBundleIdentifier"],
        "version": info["CFBundleShortVersionString"],
        "build": info["CFBundleVersion"],
        "platform": info["DTPlatformName"],
        "minimum_os": info["MinimumOSVersion"],
        "extensions": [TOPSHELF_BUNDLE_ID],
        "size": path.stat().st_size,
        "sha256": sha256,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify an unsigned tvOS IPA release artifact.")
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build-number", required=True)
    args = parser.parse_args()
    summary = verify_tvos_ipa(args.ipa, args.version, args.build_number)
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
