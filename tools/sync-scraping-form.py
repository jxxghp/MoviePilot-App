"""同步三端刮削策略的分组、可选操作及默认值。"""

import json
from pathlib import Path


def sync_scraping_form(root: Path, check: bool = False) -> list[str]:
    """按服务端的媒体和元数据组合生成原生表单，只有歌词支持质量升级。"""
    spec = json.loads((root / 'shared/forms/scraping.json').read_text(encoding='utf-8'))
    header = '// 由 shared/forms/scraping.json 生成，请通过 tools/sync-all.py 同步。\n'
    swift = [header + '/// 按媒体分组排序的刮削设置。', 'public enum ScrapingForm {',
             '  public static let fields: [ScrapingField] = [']
    kotlin = [header + 'package com.moviepilot.rustbridge\n', '/** 按媒体分组排序的刮削设置。 */',
              'object ScrapingForm {', '    val fields = listOf(']
    ark = [header + "import { ScrapingField } from './ScrapingField';\n",
           'export const scrapingFields: ScrapingField[] = [']
    seen = set()
    for prefix, (group, *types) in spec['groups'].items():
        for kind in types:
            key = f'{prefix}_{kind}'
            if key in seen:
                raise ValueError(key)
            seen.add(key)
            lyrics = key == 'music_lyrics'
            initial = 'upgrade' if lyrics else 'missingOnly'
            options = {k: v for k, v in spec['options'].items() if lyrics or k != 'upgrade'}
            items = [group, key, spec['labels'][kind], initial]
            if initial not in options or any('$' in item for item in [*items, *options, *options.values()]):
                raise ValueError(key)
            args = json.dumps(items, ensure_ascii=False)[1:-1]
            ids = json.dumps(list(options), ensure_ascii=False)
            labels = json.dumps(list(options.values()), ensure_ascii=False)
            swift.extend(['    ScrapingField(', f'      {args},', f'      {ids},', f'      {labels}),'])
            kotlin.append(f'        ScrapingField({args}, listOf({ids[1:-1]}), listOf({labels[1:-1]})),')
            ark.append(f'  new ScrapingField({args}, {ids}, {labels}),')
    outputs = {
        'apple/Sources/MoviePilotCore/ScrapingForm.swift': swift + ['  ]', '}'],
        'android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/ScrapingForm.kt': kotlin + ['    )', '}'],
        'harmony/commons/core_rust_bridge/src/main/ets/api/ScrapingForm.ets': ark + ['];'],
    }
    drifted = []
    for relative, lines in outputs.items():
        path = root / relative
        content = '\n'.join(lines) + '\n'
        if not path.exists() or path.read_text(encoding='utf-8') != content:
            drifted.append(relative)
            if not check:
                path.write_text(content, encoding='utf-8')
    return drifted
