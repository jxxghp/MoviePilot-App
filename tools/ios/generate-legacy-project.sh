#!/bin/bash
# 生成兼容包工程，使用独立锁文件固定 AetherEngine 6.x 的二进制依赖。
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../apple"
xcodegen generate --spec project-legacy.yml
lock_dir=MoviePilotLegacy.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$lock_dir"
cp Package.legacy.resolved "$lock_dir/Package.resolved"
