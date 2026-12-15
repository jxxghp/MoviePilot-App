#!/usr/bin/env bash
# 以固定上游源码和鸿蒙目标工具链构建光盘读取库。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
target="${1:?需要鸿蒙 Rust 目标}"
ndk="${OHOS_NDK_HOME:?需要 HarmonyOS SDK native 目录}/llvm/bin"
cache="${CARGO_TARGET_DIR:?需要外置构建目录}/bluray"
output="$cache/$target/lib"
mkdir -p "$output"

case "$target" in
  aarch64-unknown-linux-ohos) cpu_family=aarch64; cpu=armv8-a ;;
  x86_64-unknown-linux-ohos) cpu_family=x86_64; cpu=x86_64 ;;
  *) echo "不支持的鸿蒙光盘构建目标：$target" >&2; exit 1 ;;
esac

if ! command -v meson >/dev/null || ! command -v ninja >/dev/null; then
  echo "鸿蒙光盘库需要 Meson 和 Ninja，请先安装这两个构建工具。" >&2
  exit 1
fi

# 只使用能与当前源码归档摘要对应的解压目录。
prepare_source() {
  local url="$1" archive="$2" hash="$3" extracted="$4"
  if [[ -d "$extracted" && -f "$extracted/.moviepilot-sha256" ]] &&
     [[ "$(cat "$extracted/.moviepilot-sha256")" == "$hash" ]]; then
    return
  fi
  if [[ ! -f "$archive" ]] || ! printf '%s  %s\n' "$hash" "$archive" | shasum -a 256 -c - >&2; then
    curl -fsSL --retry 2 "$url" -o "$archive.download"
    printf '%s  %s\n' "$hash" "$archive.download" | shasum -a 256 -c - >&2
    mv -f "$archive.download" "$archive"
  fi
  mkdir -p "$extracted"
  tar -xf "$archive" --strip-components 1 -C "$extracted"
  printf '%s\n' "$hash" > "$extracted/.moviepilot-sha256"
}

bluray_hash=77937baf07eadda4b2b311cf3af4c50269d2ea3165041f5843d96476c4c92777
source="$cache/source-1.4.0-$bluray_hash"
prepare_source https://download.videolan.org/pub/videolan/libbluray/1.4.0/libbluray-1.4.0.tar.xz \
  "$cache/libbluray-1.4.0.tar.xz" "$bluray_hash" "$source"

cross="$cache/$target/cross.ini"
cat > "$cross" <<EOF
[binaries]
c = '$ndk/$target-clang'
ar = '$ndk/llvm-ar'
strip = '$ndk/llvm-strip'

[host_machine]
system = 'linux'
cpu_family = '$cpu_family'
cpu = '$cpu'
endian = 'little'

[properties]
needs_exe_wrapper = true
EOF

build="$cache/$target/build"
setup=(meson setup --cross-file "$cross" --buildtype=release --wrap-mode=forcefallback
  -Ddefault_library=static -Db_staticpic=true -Dbdj_jar=disabled
  -Dfontconfig=disabled -Dfreetype=disabled -Dlibxml2=disabled -Denable_tools=false)
if [[ -f "$build/build.ninja" ]]; then setup+=(--reconfigure); fi
"${setup[@]}" "$build" "$source" >&2
meson compile -C "$build" >&2
cp "$build/src/libbluray.a" "$output"
# Meson 的 UDF 薄归档引用构建目录中的对象，Rust 需要可独立读取的普通归档。
printf 'CREATE %s\nADDLIB %s\nSAVE\nEND\n' \
  "$output/libudfread.a" "$build/contrib/libudfread/src/libudfread.a" | "$ndk/llvm-ar" -M

"$ndk/$target-clang" -std=c99 -D_POSIX_C_SOURCE=200809L -D_FILE_OFFSET_BITS=64 \
  -Werror -Wall -Wextra -fPIC -O2 -I "$build/src/libbluray" \
  -c "$root/shared/core-rust/crates/mp-device-smb/src/bluray.c" -o "$output/bluray.o"
"$ndk/llvm-ar" rcs "$output/libmoviepilot_bluray.a" "$output/bluray.o"
printf '%s\n' "$output"
