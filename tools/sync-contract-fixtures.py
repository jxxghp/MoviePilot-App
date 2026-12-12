#!/usr/bin/env python3
"""将共享黄金夹具确定性复制到 SwiftPM / Android 测试资源，不打入正式应用。"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TARGETS = (
    "ios/Tests/MoviePilotCoreTests/Fixtures/Contracts",
    "android/core-rust-bridge/src/test/resources/contracts",
    "android/core-plugin-host/src/test/resources/contracts",
)


def sync_contract_fixtures(root: Path = ROOT, check: bool = False) -> list[str]:
    """只管理固定 Contracts 子目录；缺失、内容漂移和旧夹具均由 --check 拦截。"""
    source = root / "shared/fixtures/contracts"
    expected = {path.name: path.read_bytes() for path in sorted(source.glob("*.json"))}
    if not expected:
        raise ValueError("共享黄金夹具为空，拒绝同步空目录")
    drifted: list[str] = []
    for target in TARGETS:
        destination = root / target
        existing = {path.name: path for path in destination.glob("*.json")}
        for name in sorted(expected.keys() | existing.keys()):
            path = destination / name
            content = expected.get(name)
            if content is not None and path.is_file() and path.read_bytes() == content:
                continue
            if check:
                drifted.append(path.relative_to(root).as_posix())
            elif content is None:
                path.unlink()
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(content)
    return drifted


def main(argv: list[str] | None = None) -> int:
    """供本地资源生成及 CI 只读校验复用相同路径和漂移判定。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    drifted = sync_contract_fixtures(check=args.check)
    if drifted:
        print(f"合同夹具未同步：{drifted}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
