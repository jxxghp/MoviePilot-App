"""从共享高级设置白名单生成三端字段描述，不包含实际配置值。"""

import json
import re
from pathlib import Path


def quoted(text: str) -> str:
    """输出可用于三个目标语言的普通字符串常量。"""
    if '$' in text:
        raise ValueError('不允许插值')
    return json.dumps(text, ensure_ascii=False)


def swift_field(values: list[str], contents: list[str]) -> str:
    """生成分行的 Swift 构造参数，数值按三位分组，避免依赖本机格式化工具。"""
    args = values[:4] + [f'{int(v):_}' for v in values[4:]] + ['[' + c + ']' for c in contents]
    lines = ['    SystemField(']
    line = '     '
    for index, arg in enumerate(args):
        part = arg + ('),' if index == len(args) - 1 else ',')
        if len(line) + len(part) + 1 > 100:
            lines.append(line)
            line = '     '
        line += ' ' + part
    return '\n'.join(lines + [line])


def sync_system_form(root: Path, check: bool = False) -> list[str]:
    """核对可编辑范围、依赖项与选项，再同步不可变表单定义。"""
    schema = json.loads((root / 'shared/forms/system.json').read_text(encoding='utf-8'))
    fields = schema['fields']
    reserved = {'DB_TYPE', 'VERSION', 'TZ', 'GITHUB_TOKEN', 'MODULE_ENABLE', 'SECRET_KEY',
                'RESOURCE_SECRET_KEY', 'VAPID_PRIVATE_KEY', 'SEARCH_SOURCE', 'SCRAP_SOURCE',
                'RECOGNIZE_SOURCE', 'MEDIASERVER_SYNC'}
    if (schema['readOnly'] != ['DB_TYPE', 'VERSION', 'TZ'] or schema['authorization'] != ['GITHUB_TOKEN']
            or schema['modules'] != 'MODULE_ENABLE'):
        raise ValueError('专用字段不得转入普通环境配置')
    seen = set(schema['readOnly'])
    header = '// 由 shared/forms/system.json 生成，请通过 tools/sync-all.py 同步。\n'
    swift = [header + '/// 管理员高级设置的可编辑字段。', 'public enum SystemForm {',
             '  public static let fields: [SystemField] = [']
    kotlin = [header + 'package com.moviepilot.rustbridge\n', '/** 管理员高级设置的可编辑字段。 */',
              'object SystemForm {', '    val fields = listOf(']
    ark = [header + "import { SystemField } from './SystemField';\n", 'export const systemFields: SystemField[] = [']
    for item in fields:
        key, kind = item['key'], item['kind']
        if key in reserved or key in seen or not re.fullmatch('[A-Z][A-Z0-9_]*', key):
            raise ValueError(key)
        if kind not in {'toggle', 'integer', 'text', 'optional', 'list', 'secret', 'decimal'}:
            raise ValueError(kind)
        deps = list(item.get('when', {}).items())
        choices = item.get('choices', [])
        if any(k not in seen for k, _ in deps) or len(set(k for k, _ in choices)) != len(choices):
            raise ValueError(key)
        seen.add(key)
        values = [quoted(item[k]) for k in ('group', 'key', 'title', 'kind')]
        values.extend([str(item.get('min', 0)), str(item.get('max', 2147483647))])
        arrays = [[x[i] for x in pairs] for pairs in (choices, deps) for i in (0, 1)]
        contents = [', '.join(map(quoted, row)) for row in arrays]
        args = ', '.join(values + ['[' + c + ']' for c in contents])
        kotlin_args = ', '.join(values + ['listOf(' + c + ')' for c in contents])
        swift.append(swift_field(values, contents))
        kotlin.append(f'        SystemField({kotlin_args}),')
        ark.append(f'  new SystemField({args}),')
    outputs = {
        'apple/Sources/MoviePilotCore/SystemForm.swift': swift + ['  ]', '}'],
        'android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/SystemForm.kt': kotlin + ['    )', '}'],
        'harmony/commons/core_rust_bridge/src/main/ets/api/SystemForm.ets': ark + ['];'],
    }
    drifted = []
    for relative, lines in outputs.items():
        path = root / relative
        content = '\n'.join(lines) + '\n'
        if not path.exists() or path.read_text(encoding='utf-8') != content:
            if check:
                drifted.append(relative)
            else:
                path.write_text(content, encoding='utf-8')
    return drifted
