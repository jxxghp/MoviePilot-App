"""从用户编辑表单清单生成三端原生选项，权限判定仍由共享内核处理。"""

import json
from pathlib import Path


def sync_user_form(root: Path, check: bool = False) -> list[str]:
    """同步渠道、分类和功能名称，校验模式只返回差异路径。"""
    form = json.loads((root / 'shared/forms/user.json').read_text(encoding='utf-8'))
    if any(key.partition('.')[0] not in form['categories'] for key in form['features']):
        raise ValueError('用户功能缺少对应分类')
    header = '// 由 shared/forms/user.json 生成，请通过 tools/sync-all.py 同步。\n'
    swift = header + '/// 三端用户资料和功能权限选项。\npublic enum UserFormOptions {\n'
    kotlin = header + 'package com.moviepilot.rustbridge\n\n/** 三端用户资料和功能权限选项。 */\nobject UserFormOptions {\n'
    ark = header
    for field in ('channels', 'categories', 'features'):
        swift += f'  public static let {field}: [(key: String, title: String)] = [\n'
        kotlin += f'    val {field}: Map<String, String> = mapOf(\n'
        ark += f'export const user{field.capitalize()}: string[][] = [\n'
        for key, title in form[field].items():
            swift += f'    ("{key}", "{title}"),\n'
            kotlin += f'        "{key}" to "{title}",\n'
            ark += f"  ['{key}', '{title}'],\n"
        swift += '  ]\n'
        kotlin += '    )\n'
        ark += '];\n'
    outputs = {
        'apple/Sources/MoviePilotCore/UserFormOptions.swift': swift + '}\n',
        'android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/UserFormOptions.kt': kotlin + '}\n',
        'harmony/commons/core_rust_bridge/src/main/ets/api/UserFormOptions.ets': ark,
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
