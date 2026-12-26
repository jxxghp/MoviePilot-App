"""将站点系统设置及可选值生成到三端，避免同步分钟和刷新小时混用。"""

import json
from pathlib import Path


def sync_site_form(root: Path, check: bool = False) -> list[str]:
    """只生成可编辑字段与显示选项，读写和权限校验由各端完成。"""
    form = json.loads((root / 'shared/forms/site.json').read_text(encoding='utf-8'))
    types = {'hours', 'minutes', 'browser', 'toggle', 'pages', 'text', 'secret'}
    if any(kind not in types for _, _, kind in form['fields']):
        raise ValueError('未支持的站点设置类型')
    newline = chr(10)
    header = '// 由 shared/forms/site.json 生成，请通过 tools/sync-all.py 同步。' + newline
    swift = header + '/// 站点系统设置的字段、单位和可选项。' + newline + 'public enum SiteFormOptions {' + newline
    kotlin = header + 'package com.moviepilot.rustbridge' + newline * 2 + '/** 站点系统设置的字段、单位和可选项。 */' + newline + 'object SiteFormOptions {' + newline
    ark = header
    for field, items in form.items():
        is_field = field == 'fields'
        if len({item[0] for item in items}) != len(items):
            raise ValueError('重复的站点设置项')
        labels = 'key: String, title: String, kind: String' if is_field else 'key: String, title: String'
        swift += f'  public static let {field}: [({labels})] = [' + newline
        kotlin += f'    val {field} = listOf(' + newline
        ark += f'export const site{field.capitalize()}: string[][] = [' + newline
        for row in items:
            values = ', '.join(json.dumps(value, ensure_ascii=False) for value in row)
            swift += f'    ({values}),' + newline
            kotlin += '        ' + ('Triple' if is_field else 'Pair') + f'({values}),' + newline
            ark += f'  [{values}],' + newline
        swift += '  ]' + newline
        kotlin += '    )' + newline
        ark += '];' + newline
    outputs = {
        'apple/Sources/MoviePilotCore/SiteFormOptions.swift': swift + '}' + newline,
        'android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/SiteFormOptions.kt': kotlin + '}' + newline,
        'harmony/commons/core_rust_bridge/src/main/ets/api/SiteFormOptions.ets': ark,
    }
    drifted = []
    for relative, content in outputs.items():
        path = root / relative
        if not path.exists() or path.read_text(encoding='utf-8') != content:
            if check:
                drifted.append(relative)
            else:
                path.write_text(content, encoding='utf-8')
    return drifted
