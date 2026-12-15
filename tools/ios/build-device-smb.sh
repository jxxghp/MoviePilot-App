#!/bin/bash
# 为当前 iOS 构建配置生成 App 专用的设备共享静态库。
set -euo pipefail

source_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
if ! command -v cargo >/dev/null; then
  echo "安装 Rust 工具链后重新构建 MoviePilot。" >&2
  exit 1
fi

output="${SCRIPT_OUTPUT_FILE_0:?Xcode 未提供库输出路径}"
export CARGO_TARGET_DIR="${MP_DEVICE_SMB_TARGET_DIR:-${PROJECT_TEMP_DIR:?}/device-smb-rust}"
if [[ -z "${MP_DEVICE_SMB_TARGET_DIR:-}" && -d /Volumes/DISK/TmpBuild ]]; then
  export CARGO_TARGET_DIR=/Volumes/DISK/TmpBuild/moviepilot-device-smb-rust
fi
# Xcode 的工具链环境可为不同 SDK 导出 C 链接标志，Rust 目标三元组自带 SDK 选择。
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET
libs=()
for arch in ${ARCHS:?}; do
  case "${PLATFORM_NAME:?}:$arch" in
    iphoneos:arm64) target=aarch64-apple-ios ;;
    iphonesimulator:arm64) target=aarch64-apple-ios-sim ;;
    iphonesimulator:x86_64) target=x86_64-apple-ios ;;
    *) echo "Unsupported iOS build architecture: $PLATFORM_NAME/$arch" >&2; exit 1 ;;
  esac
  if command -v rustup >/dev/null && ! rustup target list --installed | grep -Fxq "$target"; then
    rustup target add "$target"
  fi
  cargo build --locked --release --manifest-path "$source_root/shared/core-rust/Cargo.toml" \
    -p mp-device-smb --target "$target"
  libs+=("$CARGO_TARGET_DIR/$target/release/libmp_device_smb.a")
done

mkdir -p "$(dirname "$output")"
if [[ ${#libs[@]} -eq 1 ]]; then
  cp "${libs[0]}" "$output"
else
  xcrun lipo -create "${libs[@]}" -output "$output"
fi
