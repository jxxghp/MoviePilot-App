#!/usr/bin/env bash
# 从固定的 VideoLAN 源码构建 Android 32 位 ARM 和 x86_64 用的静态库。
# 开发和 CI 日常构建直接使用仓库中的归档，无需 Meson、网络或源码缓存。
# 更新归档需 Android NDK 27.2.12479018、Meson 1.13.0 和 Ninja，传入外置工作目录。
# 离线重建时用 MP_BLURAY_ARCHIVE 指向已缓存的上游 tar.xz 文件。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
work="${1:?请指定独立的构建目录}"
mkdir -p "$work"
work="$(cd "$work" && pwd)"
export TMPDIR="$work" PYTHONDONTWRITEBYTECODE=1
ndk="${ANDROID_NDK_HOME:-${ANDROID_HOME:?需要 Android SDK}/ndk/27.2.12479018}"
case "$(uname -s)" in
    Darwin) host=darwin-x86_64 ;;
    Linux) host=linux-x86_64 ;;
    *) echo "请使用 macOS 或 Linux NDK" >&2; exit 1 ;;
esac
bin="$ndk/toolchains/llvm/prebuilt/$host/bin"
test -x "$bin/llvm-ar" || { echo "找不到 Android NDK 归档工具" >&2; exit 1; }
version=1.4.0
hash=77937baf07eadda4b2b311cf3af4c50269d2ea3165041f5843d96476c4c92777
archive="${MP_BLURAY_ARCHIVE:-$work/libbluray-$version.tar.xz}"
if [[ -z "${MP_BLURAY_ARCHIVE:-}" && ! -f "$archive" ]]; then
    curl -fsSL --retry 2 "https://download.videolan.org/pub/videolan/libbluray/$version/libbluray-$version.tar.xz" -o "$archive.download"
    mv "$archive.download" "$archive"
fi
printf '%s  %s\n' "$hash" "$archive" | shasum -a 256 -c -
stage="$(mktemp -d "$work/android-bluray.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
source="$stage/src"
output="$stage/output"
mkdir -p "$source" "$output/include-$version" "$output/udfread"
tar -xf "$archive" --strip-components 1 -C "$source"

# 每个 CPU 独立交叉编译，libudfread 只使用归档中自带的 1.2.0 源码。
build_disc_libraries() {
    local abi="$1" target="$2" family="$3" cpu="$4" build="$stage/$1"
    cat > "$build.ini" <<EOF
[binaries]
c = '$bin/${target}29-clang'
ar = '$bin/llvm-ar'
strip = '$bin/llvm-strip'

[host_machine]
system = 'android'
cpu_family = '$family'
cpu = '$cpu'
endian = 'little'

[built-in options]
c_args = ['-D_FILE_OFFSET_BITS=64', '-ffile-prefix-map=$stage=.', '-ffunction-sections', '-fdata-sections']

[properties]
needs_exe_wrapper = true
EOF
    meson setup --cross-file "$build.ini" --buildtype=release --wrap-mode=forcefallback \
        -Ddefault_library=static -Db_staticpic=true -Dbdj_jar=disabled \
        -Dfontconfig=disabled -Dfreetype=disabled -Dlibxml2=disabled -Denable_tools=false \
        "$build" "$source"
    meson compile -C "$build" -j "${MP_BUILD_JOBS:-4}"
    mkdir -p "$output/$abi"
    # 普通归档必须自包含，避免薄归档引用当前机器上的临时对象文件。
    cp "$build/src/libbluray.a" "$output/$abi/"
    (cd "$build" && printf 'CREATE libudfread.a\nADDLIB contrib/libudfread/src/libudfread.a\nSAVE\nEND\n' | "$bin/llvm-ar" -M)
    cp "$build/libudfread.a" "$output/$abi/"
    for library in "$output/$abi/"*.a; do
        [[ "$(head -c 7 "$library")" == '!<arch>' ]] || { echo "无效静态归档 $library" >&2; exit 1; }
    done
}

build_disc_libraries armeabi-v7a armv7a-linux-androideabi arm armv7-a
build_disc_libraries x86_64 x86_64-linux-android x86_64 x86_64
cp "$source/src/libbluray/"{player_settings,keys}.h "$source/src/file/filesystem.h" \
    "$source/src/libbluray/decoders/overlay.h" "$source/COPYING" "$output/include-$version/"
# 消除上游头文件中的行尾空格，保持生成内容通过仓库差异检查。
sed 's/[[:blank:]]*$//' "$source/src/libbluray/bluray.h" > "$output/include-$version/bluray.h"
cp "$source/contrib/libudfread/src/"{udfread,blockinput}.h "$source/contrib/libudfread/COPYING" "$output/udfread/"
cp -R "$output/." "${MP_BLURAY_DEST:-$root/android/core-media/src/main/cpp/libbluray}/"
