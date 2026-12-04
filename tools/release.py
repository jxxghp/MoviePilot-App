#!/usr/bin/env python3
"""按版本与 Build 生成独立 Release 标签，并核对显式传入的旧版或构建标签。"""

from __future__ import annotations

import argparse
import importlib.util
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("sync_version", ROOT / "tools/sync-version.py")
assert SPEC and SPEC.loader
SYNC_VERSION = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SYNC_VERSION)


def release_metadata(root: Path, requested_tag: str = "") -> dict[str, str]:
    """绑定源码版本与 Build；兼容历史纯版本标签，默认每个 Build 使用新标签。"""
    version, android_version, harmony_version, build = SYNC_VERSION.read_platform_versions(root)
    canonical_tag = f"v{version}-build{build}"
    ios_version = version if version.count(".") == 2 else version + ".0"
    tag = requested_tag or canonical_tag
    if tag not in (canonical_tag, f"v{version}"):
        raise ValueError(f"Release 标签 {tag!r} 与源码版本 {version}、Build {build} 不匹配")
    if not re.fullmatch(r"[A-Za-z0-9.-]+", tag):
        raise ValueError("Release 标签格式无效")
    return {
        "version": version,
        "android_version": android_version,
        "harmony_version": harmony_version,
        "android_version_code": str(SYNC_VERSION.version_code_from_semver(android_version, build)),
        "harmony_version_code": str(SYNC_VERSION.version_code_from_semver(harmony_version, build)),
        "build_number": str(build),
        "ios_bundle_version": ios_version,
        "release_tag": tag,
    }


def main(argv: list[str] | None = None) -> int:
    """将确定的发布身份写成 GitHub Actions 输出，不读取凭据或修改远端。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--tag", default="")
    args = parser.parse_args(argv)
    try:
        metadata = release_metadata(args.root, args.tag)
    except (ValueError, OSError) as error:
        print(error, file=sys.stderr)
        return 1
    for key, value in metadata.items():
        print(f"{key}={value}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
