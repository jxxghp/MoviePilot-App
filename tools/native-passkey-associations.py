#!/usr/bin/env python3
"""由显式提供的发布身份生成固定 RP 域名关联文件，不访问密钥或部署网站。"""

import argparse
import base64
import json
from pathlib import Path
import re

RP_ID = "movie-pilot.org"


def certificate(value: str) -> tuple[str, str]:
    """校验证书 SHA-256，返回 DAL 十六进制指纹与 WebAuthn Android Origin。"""
    if not re.fullmatch(r"(?:[0-9a-fA-F]{64}|(?:[0-9a-fA-F]{2}:){31}[0-9a-fA-F]{2})", value):
        raise ValueError("Android 证书必须是 32 字节 SHA-256 十六进制指纹")
    digest = bytes.fromhex(value.replace(":", ""))
    fingerprint = ":".join(f"{part:02X}" for part in digest)
    origin = "android:apk-key-hash:" + base64.urlsafe_b64encode(digest).decode("ascii").rstrip("=")
    return fingerprint, origin


def documents(args: argparse.Namespace) -> dict[str, str]:
    """仅生成已提供身份的平台；未知身份不输出占位关联或启用配置。"""
    if not (args.apple_app_id or args.android_sha256 or args.harmony_app_identifier):
        raise ValueError("至少显式提供一个平台的最终发布身份")
    if bool(args.android_package) != bool(args.android_sha256):
        raise ValueError("Android 包名与最终签名证书指纹必须同时提供")
    result = {}
    if args.apple_app_id:
        for app_id in args.apple_app_id:
            if not re.fullmatch(r"[A-Z0-9]{10}\.[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", app_id):
                raise ValueError("Apple App ID 必须是有效 App ID Prefix.Bundle ID，不支持通配符")
        result[".well-known/apple-app-site-association"] = {
            "webcredentials": {"apps": sorted(set(args.apple_app_id))},
        }
    if args.android_sha256:
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+", args.android_package):
            raise ValueError("Android 包名无效，不支持通配符")
        identities = sorted(set(certificate(value) for value in args.android_sha256))
        result[".well-known/assetlinks.json"] = [{
            "relation": ["delegate_permission/common.get_login_creds"],
            "target": {"namespace": "android_app", "package_name": args.android_package,
                       "sha256_cert_fingerprints": [item[0] for item in identities]},
        }]
        result["native-passkey-backend.env"] = (
            "# 仅信任经独立核验的最终安装包签名；这不是私钥。\n"
            "PASSKEY_NATIVE_ANDROID_ORIGIN=" + ",".join(item[1] for item in identities) + "\n"
        )
    if args.harmony_app_identifier:
        for app_id in args.harmony_app_identifier:
            if not re.fullmatch(r"[A-Za-z0-9_+/.=-]{1,1024}", app_id):
                raise ValueError("HarmonyOS appIdentifier 无效；应从正式签名与开发者控制台核对")
        result[".well-known/applinking.json"] = {
            "applinking": {"apps": [{"appIdentifier": item}
                                     for item in sorted(set(args.harmony_app_identifier))]},
        }
        # 无法从 appIdentifier 推导 WebAuthn Origin，不为 HarmonyOS 生成启用配置。
    return {name: value if isinstance(value, str) else json.dumps(value, ensure_ascii=False, indent=2) + "\n"
            for name, value in result.items()}


def write_documents(output: Path, files: dict[str, str]) -> None:
    """写入前检查所有目标，不覆盖现有不同内容；便于人工合并既有网站关联。"""
    for name, content in files.items():
        target = output / name
        if target.exists() and target.read_text(encoding="utf-8") != content:
            raise ValueError(f"目标已有不同内容，请保留并人工合并：{target}")
    for name, content in files.items():
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")


def main() -> int:
    """解析公开发布身份并生成待审文件；不读取证书私钥、不自动部署或启用平台。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--apple-app-id", action="append", default=[])
    parser.add_argument("--android-package")
    parser.add_argument("--android-sha256", action="append", default=[])
    parser.add_argument("--harmony-app-identifier", action="append", default=[])
    args = parser.parse_args()
    try:
        files = documents(args)
        write_documents(args.output, files)
    except (ValueError, OSError) as error:
        parser.error(str(error))
    print(f"已在 {args.output.resolve()} 生成 {len(files)} 份待审核文件，RP={RP_ID}；尚未部署或验证域名关联。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
