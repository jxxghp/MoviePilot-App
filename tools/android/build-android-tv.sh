#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-$ROOT/artifacts}"
mkdir -p "$OUT"
VERSION_FILE="$ROOT/VERSION_ANDROID"
if [[ ! -f "$VERSION_FILE" ]]; then VERSION_FILE="$ROOT/VERSION"; fi
VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
cd "$ROOT/android"
./gradlew :tv:assembleRelease \
  -PMOVIEPILOT_ABI_FILTERS="arm64-v8a,armeabi-v7a,x86_64" \
  -PMOVIEPILOT_VERSION_NAME="$VERSION" \
  -PMOVIEPILOT_VERSION_CODE="2020154" \
  --no-daemon
cp tv/build/outputs/apk/release/*.apk "$OUT/"
