#!/usr/bin/env python3
"""同步 VERSION/Design Tokens/L10n/Assets 与合同测试夹具，支持 --check 门禁。"""

from __future__ import annotations

import argparse
import importlib.util
import sys
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
ROOT = TOOLS_DIR.parent


def _load(name: str, filename: str):
    """加载单一事实源同步器，供统一入口复用。"""
    spec = importlib.util.spec_from_file_location(name, TOOLS_DIR / filename)
    module = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(module)
    return module


def sync_all(root: Path = ROOT, check: bool = False) -> list[str]:
    """依次同步共享资源与版本，并统一收集未同步的产物路径。"""
    drifted: list[str] = []
    drifted.extend(_load("sync_tokens", "sync-tokens.py").sync_tokens(root, check=check))
    drifted.extend(_load("sync_l10n", "sync-l10n.py").sync_l10n(root, check=check))
    drifted.extend(_load("sync_assets", "sync-assets.py").sync_assets(root, check=check))
    drifted.extend(
        _load("sync_plugin_shell", "sync-plugin-shell.py").sync_plugin_shell(root, check=check)
    )
    drifted.extend(_load("sync_version", "sync-version.py").sync_version(root, check=check))
    drifted.extend(
        _load("sync_contract_fixtures", "sync-contract-fixtures.py")
        .sync_contract_fixtures(root, check=check)
    )
    drifted.extend(_load("sync_scraping_form", "sync-scraping-form.py").sync_scraping_form(root, check=check))
    drifted.extend(_load("sync_system_form", "sync-system-form.py").sync_system_form(root, check=check))
    drifted.extend(_load("sync_site_form", "sync-site-form.py").sync_site_form(root, check=check))
    drifted.extend(_load("sync_user_form", "sync-user-form.py").sync_user_form(root, check=check))
    return drifted


def main(argv: list[str] | None = None) -> int:
    """解析同步或只读校验模式，并返回 CI 可判定的退出码。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="仅检查所有 SSOT 产物是否同步")
    args = parser.parse_args(argv)
    drifted = sync_all(ROOT, check=args.check)
    if drifted:
        print(f"检测到 {len(drifted)} 处未同步产物：", ", ".join(drifted[:10]), file=sys.stderr)
        return 1
    print("SSOT 同步校验全部通过。" if args.check else "SSOT 已同步至三端。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
