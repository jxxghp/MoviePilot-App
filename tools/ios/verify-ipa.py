#!/usr/bin/env python3
"""核对默认启用生产 APNs 的真机 IPA；无证书元数据仍须安装者重签。"""

import argparse
import hashlib
import json
import plistlib
import re
import struct
import zipfile
from pathlib import Path, PurePosixPath


WIDGET_GROUP = "group.org.moviepilot.app.widgets"
BUNDLE_IDENTIFIER = "org.moviepilot.app"
# 嵌入扩展白名单：目录名 -> (包名后缀, 完整的 NSExtension 声明)。
WIDGET_EXTENSION = "MoviePilotWidgets"
NOTIFICATION_EXTENSION = "MoviePilotNotificationService"
EXTENSIONS = {
    WIDGET_EXTENSION: (".widgets", {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}),
    NOTIFICATION_EXTENSION: (".notifications", {
        "NSExtensionPointIdentifier": "com.apple.usernotifications.service",
        "NSExtensionPrincipalClass": "MoviePilotNotificationService.NotificationMediaService",
    }),
}


def verify_metadata_signature(signature: bytes, *, native_push: bool = False, native_passkeys: bool = False) -> None:
    """主包允许生产推送、头像通知、共享组及显式域名；扩展仅允许共享组，均不能夹带证书。"""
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
    expected = {"com.apple.security.application-groups": [WIDGET_GROUP]}
    if native_push:
        expected["aps-environment"] = "production"
        expected["com.apple.developer.usernotifications.communication"] = True
    if native_passkeys:
        if not native_push:
            raise ValueError("域名关联只能属于主 App")
        expected["com.apple.developer.associated-domains"] = ["webcredentials:movie-pilot.org"]
    if 0 not in slots or entitlements != expected:
        raise ValueError("发布包的 APNs、头像通知或共享组声明不匹配")


def verify_device_executable(binary: bytes, *, widget_metadata: bool = False, native_push: bool = False, native_passkeys: bool = False) -> None:
    """核对 arm64 真机平台，按显式能力验证主包与扩展的无证书权限声明。"""
    if len(binary) < 32:
        raise ValueError("主程序缺少 Mach-O 头")
    magic, cpu, _, file_type, commands, commands_size, _, _ = struct.unpack_from("<8I", binary)
    if (magic, cpu, file_type) != (0xFEEDFACF, 0x0100000C, 2):
        raise ValueError("主程序必须为 arm64 Mach-O 可执行文件")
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
        if command == 0x32 and size >= 24:  # LC_BUILD_VERSION，PLATFORM_IOS = 2。
            platforms.append(struct.unpack_from("<I", binary, position + 8)[0])
        if command == 0x1D:  # LC_CODE_SIGNATURE。
            if not widget_metadata or signature is not None or size != 16:
                raise ValueError("主程序含非预期签名")
            offset, length = struct.unpack_from("<2I", binary, position + 8)
            if offset < end or length > 4 * 1024 * 1024 or offset + length > len(binary):
                raise ValueError("代码签名范围无效")
            signature = binary[offset:offset + length]
        position += size
    if position != end or platforms != [2]:
        raise ValueError("主程序不是 iOS 真机平台，不能发布模拟器产物")
    if widget_metadata:
        if signature is None:
            raise ValueError("组件包缺少用于重签的共享组元数据")
        verify_metadata_signature(signature, native_push=native_push, native_passkeys=native_passkeys)


def verify_playback_frameworks(names: list[str], app_root: str, minimum_os: str, variant: str) -> None:
    """核对最低系统、动态媒体框架及应随安装包分发的版权文本。"""
    expected_os = {"standard": "17.4", "legacy": "16.0"}[variant]
    if minimum_os != expected_os:
        raise ValueError(f"iOS 最低系统必须为 {expected_os}，实际为 {minimum_os}")
    libraries = {"avcodec", "avfilter", "avformat", "avutil", "swresample",
                 "swscale", "dav1d", "zimg", "zvbi"}
    prefix = f"{app_root}/Frameworks/"
    framework_entries = [path.removeprefix(prefix) for path in names if path.startswith(prefix)]
    binaries = {name for name in framework_entries if re.fullmatch(r"[^/]+\.framework/[^/]+", name)}
    frameworks = {f"AetherLib{name}.framework/AetherLib{name}" for name in libraries}
    if not frameworks.issubset(binaries) or any(
        re.search(r"vlc|mpv|moltenvk|libass|libbluray|libplacebo|libtruehd|smbclient", name, re.I)
        for name in binaries
    ):
        raise ValueError("iOS 媒体框架与预期的 AetherEngine 运行时不符")
    for name in ("ThirdPartyNotices.txt", "AetherEngine.txt", "LGPL-2.1.txt", "LibDovi.txt",
                 "dav1d.BSD-2-Clause.txt", "zimg.WTFPL.txt", "libzvbi-ure.MIT.txt"):
        if f"{app_root}/{name}" not in names:
            raise ValueError(f"IPA 缺少播放依赖版权文本 {name}")
    if variant == "standard" and f"{app_root}/Anime4K.txt" not in names:
        raise ValueError("标准包缺少 Anime4K 版权文本")


def verify_ipa(path: Path, version: str, build_number: str, *, native_passkeys: bool = True, variant: str | None = None) -> dict:
    """默认要求原生通行密钥，分别验证主 App 与嵌入扩展的平台、版本、权限与签名边界。"""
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
            "DTPlatformName": "iphoneos",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "MoviePilotAPNsEnvironment": "production",
        }
        for key, value in expected.items():
            if info.get(key) != value:
                raise ValueError(f"{key} 不匹配：{info.get(key)!r}，预期 {value!r}")
        configured_passkeys = info.get("MoviePilotNativePasskeysEnabled", False)
        if type(configured_passkeys) is not bool or configured_passkeys != native_passkeys:
            raise ValueError("原生通行密钥入口必须与显式选择的发布权限一致")
        executable = info["CFBundleExecutable"]
        if not isinstance(executable, str) or "/" in executable or executable in {"", ".", ".."}:
            raise ValueError("App 主程序名称无效")
        app_root = plists[0].rsplit("/", 1)[0]
        if variant is not None:
            verify_playback_frameworks(names, app_root, info.get("MinimumOSVersion"), variant)
        extensions = sorted(name for name in names if name.endswith(".appex/Info.plist"))
        widgets_enabled = info.get("MoviePilotWidgetsEnabled") is True
        widget_metadata = f"{app_root}/PlugIns/{WIDGET_EXTENSION}.appex/Info.plist" in extensions
        if widgets_enabled and not widget_metadata:
            raise ValueError("已启用小组件却没有嵌入扩展")
        embedded = [NOTIFICATION_EXTENSION] + ([WIDGET_EXTENSION] if widget_metadata else [])
        if extensions != sorted(f"{app_root}/PlugIns/{name}.appex/Info.plist" for name in embedded):
            raise ValueError("发布包必须嵌入通知扩展，此外只能嵌入 MoviePilotWidgets 扩展")
        verify_device_executable(archive.read(f"{app_root}/{executable}"), widget_metadata=True, native_push=True, native_passkeys=native_passkeys)
        if not archive.read(f"{app_root}/_CodeSignature/CodeResources"):
            raise ValueError("主包的 APNs 元数据缺少资源封装")
        for name in embedded:
            suffix, declaration = EXTENSIONS[name]
            extension_root = f"{app_root}/PlugIns/{name}.appex"
            extension = plistlib.loads(archive.read(f"{extension_root}/Info.plist"))
            for key, expected_value in {
                "CFBundleIdentifier": BUNDLE_IDENTIFIER + suffix,
                "CFBundleShortVersionString": version, "CFBundleVersion": build_number,
                "DTPlatformName": "iphoneos", "CFBundleSupportedPlatforms": ["iPhoneOS"],
                "NSExtension": declaration,
            }.items():
                if extension.get(key) != expected_value:
                    raise ValueError(f"扩展 {key} 不匹配")
            program = extension.get("CFBundleExecutable")
            if not isinstance(program, str) or "/" in program or program in {"", ".", ".."}:
                raise ValueError("扩展程序名称无效")
            verify_device_executable(archive.read(f"{extension_root}/{program}"), widget_metadata=True)
            if not archive.read(f"{extension_root}/_CodeSignature/CodeResources"):
                raise ValueError("扩展的共享组元数据缺少资源封装")
    return {
        "file": path.name,
        "version": version,
        "build": build_number,
        "platform": "iPhoneOS",
        "minimumOS": info.get("MinimumOSVersion"),
        "architecture": "arm64",
        "bundleIdentifier": BUNDLE_IDENTIFIER,
        "apnsEnvironment": "production",
        "nativePasskeys": native_passkeys,
        "signing": "ad-hoc metadata; requires re-signing",
        "widgets": widgets_enabled,
        "widgetExtension": widget_metadata,
        "notificationExtension": True,
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
    }


def main() -> None:
    """从命令行检查发布文件，失败时终止 Actions 的资产上传。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build-number", default="1")
    parser.add_argument("--variant", choices=("standard", "legacy"), help="校验播放依赖与最低系统")
    passkeys = parser.add_mutually_exclusive_group()
    passkeys.add_argument("--native-passkeys", dest="native_passkeys", action="store_true", help="验证默认启用的原生通行密钥与域名权限")
    passkeys.add_argument("--no-native-passkeys", dest="native_passkeys", action="store_false", help="仅验证显式禁用通行密钥的临时测试包")
    parser.set_defaults(native_passkeys=True)
    args = parser.parse_args()
    print(json.dumps(verify_ipa(args.ipa, args.version, args.build_number, native_passkeys=args.native_passkeys, variant=args.variant), ensure_ascii=False))


if __name__ == "__main__":
    main()
