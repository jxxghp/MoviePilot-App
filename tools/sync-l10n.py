#!/usr/bin/env python3
"""从 shared/l10n 生成三端语言资源和原生运行时的文案索引。"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ("zh-Hans", "zh-Hant", "en")
FORMAT_TOKEN = re.compile(r"%%|%[@d]")


def stable_key_id(raw_key: str, prefix: str = "mp_") -> str:
    """将任意中文/标点词条键映射为合法且稳定的标识符。"""
    ascii_part = re.sub(r"[^a-zA-Z0-9]+", "_", raw_key).strip("_").lower()[:24]
    digest = hashlib.sha1(raw_key.encode("utf-8")).hexdigest()[:8]
    return f"{prefix}{ascii_part}_{digest}" if ascii_part else f"{prefix}{digest}"


def to_android_format(text: str) -> str:
    """为格式参数生成 Android 位置编号，保留已转义的百分号。"""
    count = 0

    def replace_placeholder(match: re.Match[str]) -> str:
        """保留百分号，并依据共享定义选择字符串或整数。"""
        nonlocal count
        token = match.group()
        if token == "%%":
            return token
        count += 1
        conversion = "s" if token == "%@" else "d"
        return f"%{count}${conversion}"

    converted = FORMAT_TOKEN.sub(replace_placeholder, text)
    escaped = escape(converted, {"'": r"\'", '"': r'\"'})
    return escaped.replace("\n", r"\n")


def to_harmony_format(text: str) -> str:
    """将 Apple %@ 占位符转换为鸿蒙 %s 格式。"""
    return FORMAT_TOKEN.sub(lambda match: "%s" if match.group() == "%@" else match.group(), text)


def format_arguments(value: str) -> list[str]:
    """按调用顺序读取入参类型，已转义的百分号不占用参数。"""
    return [token for token in FORMAT_TOKEN.findall(value) if token != "%%"]


def read_catalog(path: Path) -> dict[str, dict[str, str]]:
    """每条固定文案都必须有三语译文，格式参数须与文案键一致。"""
    entries = json.loads(path.read_text(encoding="utf-8"))["entries"]
    for key, translations in entries.items():
        if set(translations) != set(LANGUAGES):
            raise ValueError(f"{path.name} 语种不全：{key}")
        expected = format_arguments(key)
        for language, value in translations.items():
            if not value.strip() or format_arguments(value) != expected:
                raise ValueError(f"{path.name} 的 {language} 译文或格式参数无效：{key}")
    return entries


def quoted(value: str) -> str:
    """保留 Unicode，并转义字符串里的引号、反斜线与换行。"""
    return json.dumps(value, ensure_ascii=False)


def quote_kotlin(value: str) -> str:
    """防止词条中的美元符号触发 Kotlin 字符串插值。"""
    return quoted(value).replace("$", r"\$")


def keyed_resources(entries: dict[str, dict[str, str]], prefix: str) -> dict[str, str]:
    """由文案键确定资源名，检测稳定键碰撞。"""
    keys = {key: stable_key_id(key, prefix) for key in entries}
    if len(set(keys.values())) != len(keys):
        raise ValueError(f"{prefix} 文案资源标识冲突")
    return keys


def harmony_preserved_entries(path: Path, default_app_name: str) -> list[dict[str, str]]:
    """保留目标 HAP 自身的 app_name 及非 mp_* 词条，避免同步覆盖应用名或自定义键。"""
    app_name = default_app_name
    extras: list[dict[str, str]] = []
    if path.exists():
        try:
            existing = json.loads(path.read_text(encoding="utf-8")).get("string", [])
        except (ValueError, AttributeError):
            existing = []
        for entry in existing:
            if not isinstance(entry, dict):
                continue
            name = entry.get("name")
            value = entry.get("value")
            if not isinstance(name, str) or not isinstance(value, str):
                continue
            if name == "app_name":
                app_name = value
            elif not name.startswith("mp_"):
                extras.append({"name": name, "value": value})
    return [{"name": "app_name", "value": app_name}, *extras]


def write_or_check(path: Path, content: str, check: bool, drifted: list[str], root: Path) -> None:
    """按模式写入生成物，或记录内容和路径的漂移。"""
    old = path.read_text(encoding="utf-8") if path.exists() else None
    if old == content:
        return
    if check:
        drifted.append(str(path.relative_to(root)))
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")


def sync_l10n(root: Path = ROOT, check: bool = False) -> list[str]:
    """生成三端同源译文，iOS 继续按原始中文键读取资源。"""
    drifted: list[str] = []
    app_data = read_catalog(root / "shared/l10n/app.strings.json")
    widget_data = read_catalog(root / "shared/l10n/widgets.strings.json")
    app_keys = keyed_resources(app_data, "mp_")
    widget_keys = keyed_resources(widget_data, "mp_widget_")
    merged = {resource: app_data[key] for key, resource in app_keys.items()}
    merged.update({resource: widget_data[key] for key, resource in widget_keys.items()})

    # 模块内的 Compose 页面和小组件共用可直接引用的 Android 资源。
    android_langs = [
        ("values", "zh-Hans"),
        ("values-zh-rCN", "zh-Hans"),
        ("values-zh-rTW", "zh-Hant"),
        ("values-en", "en"),
    ]
    for folder, lang in android_langs:
        lines = [
            '<?xml version="1.0" encoding="utf-8"?>',
            "<!-- 自动生成自 shared/l10n/*.strings.json，请勿手工修改 -->",
            "<resources>",
            '    <string name="app_name">MoviePilot</string>',
        ]
        for key_id in sorted(merged.keys()):
            val = to_android_format(merged[key_id][lang])
            lines.append(f'    <string name="{key_id}" formatted="false">{val}</string>')
        lines.append("</resources>")
        lines.append("")
        write_or_check(
            root / f"android/design-system/src/main/res/{folder}/moviepilot_strings.xml",
            "\n".join(lines),
            check,
            drifted,
            root,
        )

    # HarmonyOS entry 与 tv_entry 各自的 resources/(base|zh_CN|zh_TW|en_US)/element/string.json
    harmony_langs = [
        ("base", "zh-Hans"),
        ("zh_CN", "zh-Hans"),
        ("zh_TW", "zh-Hant"),
        ("en_US", "en"),
    ]
    harmony_modules = (
        ("harmony/entry", "MoviePilot"),
        ("harmony/tv_entry", "MoviePilot TV"),
    )
    for module_dir, default_app_name in harmony_modules:
        for folder, lang in harmony_langs:
            target = root / f"{module_dir}/src/main/resources/{folder}/element/string.json"
            items = harmony_preserved_entries(target, default_app_name)
            for key_id in sorted(merged.keys()):
                items.append({"name": key_id, "value": to_harmony_format(merged[key_id][lang])})
            payload = json.dumps({"string": items}, ensure_ascii=False, indent=2) + "\n"
            write_or_check(
                target,
                payload,
                check,
                drifted,
                root,
            )

    # 应用与 WidgetKit 保持各自资源包，扩展可独立解析现有词条。
    for folder, catalog in (
        ("apple/Sources/MoviePilotCore/Resources", app_data),
        ("apple/MoviePilotWidgets/Resources", widget_data),
    ):
        for language in LANGUAGES:
            rows = ["/* 自动生成自 shared/l10n，请勿手工修改。 */"]
            rows.extend(f"{quoted(key)} = {quoted(values[language])};" for key, values in sorted(catalog.items()))
            write_or_check(
                root / f"{folder}/{language}.lproj/Localizable.strings",
                "\n".join(rows) + "\n",
                check,
                drifted,
                root,
            )

    # 普通文案和小组件各有键空间，合并时优先使用应用文案供 App 页面复用。
    runtime_keys = {**widget_keys, **app_keys}
    kotlin_keys = [
        "package com.moviepilot.designsystem",
        "",
        "/** 共享词条到 Android 资源的映射，由 tools/sync-l10n.py 生成。 */",
        "internal val moviePilotStringResources = mapOf(",
        *(
            f"    {quote_kotlin(key)} to R.string.{resource},"
            for key, resource in sorted(runtime_keys.items())
        ),
        ")",
        "",
    ]
    write_or_check(
        root / "android/design-system/src/main/java/com/moviepilot/designsystem/GeneratedStringResources.kt",
        "\n".join(kotlin_keys), check, drifted, root,
    )
    harmony_keys = [
        "/** 共享词条到鸿蒙资源的映射，由 tools/sync-l10n.py 生成。 */",
        "export const moviePilotStringResources: Map<string, string> = new Map<string, string>([",
        *(f"  [{quoted(key)}, '{resource}']," for key, resource in sorted(runtime_keys.items())),
        "]);",
        "",
    ]
    write_or_check(
        root / "harmony/commons/design_system/src/main/ets/store/GeneratedStringResources.ets",
        "\n".join(harmony_keys), check, drifted, root,
    )
    return drifted


def main(argv: list[str] | None = None) -> int:
    """同步共享词条或为 CI 报告漂移。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="仅检查词条生成物是否同步")
    args = parser.parse_args(argv)
    drifted = sync_l10n(ROOT, check=args.check)
    if drifted:
        print("多语言资源未同步：", ", ".join(drifted), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
