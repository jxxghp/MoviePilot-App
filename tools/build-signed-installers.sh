#!/bin/bash
# 从远端分支构建本地签名包，保留现有工作区。
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
for python in "$root/.venv/bin/python" "$root/venv/bin/python" "$root/../.venv/bin/python"; do
  if [[ -x "$python" ]]; then
    exec "$python" "$root/tools/build-signed-installers.py" "$@"
  fi
done
exec python3 "$root/tools/build-signed-installers.py" "$@"
