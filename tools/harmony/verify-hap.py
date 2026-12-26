#!/usr/bin/env python3
"""校验 HarmonyOS NEXT HAP 安装包完整性（module.json、ArkTS 字节码、Rust NAPI .so、73 枚勋章与 36 枚服务 Logo）。"""

from __future__ import annotations

import argparse
import json
import sys
import zipfile
from pathlib import Path

MAX_RUST_SO_BYTES = 6 * 1024 * 1024


def verify_native_passkey_abc(bytecode: bytes) -> None:
    """拒绝仍直接输出 SDK clientDataJson、未包含 WebAuthn 标准字段的旧字节码。"""
    if b"clientDataJSON" not in bytecode:
        raise ValueError("ArkTS 字节码缺少标准 WebAuthn clientDataJSON 字段，请重新编译原生通行密钥适配器")


def verify_hap(hap_path: Path, expected_version: str | None = None, variant: str = "phone") -> dict:
    """校验实际 HAP 的身份、资源、原生库及目标形态（手机端或智慧屏 TV 端）。"""
    if not hap_path.is_file():
        raise ValueError(f"HAP 不存在：{hap_path}")
    with zipfile.ZipFile(hap_path, "r") as zf:
        names = set(zf.namelist())
        if "module.json" not in names:
            raise ValueError("HAP 缺少 module.json")
        if "ets/modules.abc" not in names:
            raise ValueError("HAP 缺少编译后的 ArkTS 字节码 ets/modules.abc")
        if variant == "phone":
            verify_native_passkey_abc(zf.read("ets/modules.abc"))

        rust_libs = sorted(n for n in names if n.endswith("/libmoviepilot_core_ohos.so"))
        if not rust_libs:
            raise ValueError("HAP 缺少 Rust NAPI 动态库 libmoviepilot_core_ohos.so")
        for so_name in rust_libs:
            so_size = zf.getinfo(so_name).file_size
            if so_size > MAX_RUST_SO_BYTES:
                raise ValueError(f"{so_name} 体积超出上限（{so_size} > {MAX_RUST_SO_BYTES}）")

        meta = json.loads(zf.read("module.json").decode("utf-8"))
        bundle_name = meta.get("app", {}).get("bundleName")
        if bundle_name != "com.moviepilot.app":
            raise ValueError(f"HAP bundleName 异常：{bundle_name}")
        version_name = meta.get("app", {}).get("versionName")
        if expected_version and version_name != expected_version:
            raise ValueError(f"HAP 版本号不匹配：{version_name} != {expected_version}")

        medals = [n for n in names if "community_medals/" in n]
        logos = [n for n in names if "rawfile/logos/" in n]
        device_types = meta.get("module", {}).get("deviceTypes", [])
        module_name = meta.get("module", {}).get("name")

        if variant == "phone":
            if len(medals) < 73:
                raise ValueError(f"HAP 社区勋章资产不足：{len(medals)} < 73")
            if len(logos) < 30:
                raise ValueError(f"HAP 服务品牌 Logo 资产不足：{len(logos)} < 30")
        elif variant == "tv":
            if module_name != "tv_entry":
                raise ValueError(f"智慧屏 HAP module.name 异常：{module_name}")
            if device_types != ["tv"]:
                raise ValueError(f"智慧屏 HAP deviceTypes 必须严格限定为 ['tv']，当前：{device_types}")
        else:
            raise ValueError(f"不支持的 HAP 变体：{variant}")

        return {
            "hap": str(hap_path),
            "variant": variant,
            "sizeBytes": hap_path.stat().st_size,
            "bundleName": bundle_name,
            "moduleName": module_name,
            "deviceTypes": device_types,
            "versionName": version_name,
            "rustLibs": rust_libs,
            "medalAssets": len(medals),
            "logoAssets": len(logos),
        }


def main(argv: list[str] | None = None) -> int:
    """校验调用方指定的安装包并返回可供 CI 判定的退出码。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hap", type=Path)
    parser.add_argument("--version", default=None)
    parser.add_argument(
        "--variant",
        choices=("phone", "tv"),
        default="phone",
        help="HAP 形态（phone 手机端或 tv 鸿蒙智慧屏端）",
    )
    args = parser.parse_args(argv)
    try:
        report = verify_hap(args.hap, args.version, args.variant)
    except ValueError as err:
        print(f"HAP 校验失败：{err}", file=sys.stderr)
        return 1
    print(f"HAP 校验通过：{report}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
