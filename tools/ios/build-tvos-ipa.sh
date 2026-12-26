#!/bin/bash
# 构建 Apple TV（tvOS）真机未签名 IPA；保留共享组元数据供安装者重签，不读取 Apple 签名身份。
set -euo pipefail

release_version="${1:?Usage: bash tools/ios/build-tvos-ipa.sh VERSION [OUTPUT_DIRECTORY]}"
if [[ ! "$release_version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo 'Version must use MAJOR.MINOR.PATCH.' >&2
  exit 1
fi

source_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

build_number="1"
if [[ -f "$source_root/BUILD_NUMBER" ]]; then
  raw_build="$(tr -d '[:space:]' < "$source_root/BUILD_NUMBER")"
  if [[ "$raw_build" =~ ^[1-9][0-9]*$ ]]; then
    build_number="$raw_build"
  fi
fi

output_dir="${2:-$source_root/artifacts}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"

if [[ -d "/Volumes/DISK/TmpBuild" ]]; then
  build_dir="$(mktemp -d "/Volumes/DISK/TmpBuild/.tvos-ipa-build.XXXXXX")"
else
  build_dir="$(mktemp -d "$output_dir/.tvos-ipa-build.XXXXXX")"
fi
trap 'rm -rf "$build_dir"' EXIT

if [[ -n "${CLONED_SOURCE_PACKAGES_DIR:-}" ]]; then
  source_packages_dir="$CLONED_SOURCE_PACKAGES_DIR"
elif [[ -d "/Volumes/DISK/Xcode/SourcePackages" ]]; then
  source_packages_dir="/Volumes/DISK/Xcode/SourcePackages"
else
  source_packages_dir="$build_dir/SourcePackages"
fi
mkdir -p "$source_packages_dir"

xcodebuild -version
xcodebuild archive \
  -onlyUsePackageVersionsFromResolvedFile \
  -project "$source_root/apple/MoviePilot.xcodeproj" \
  -scheme MoviePilotTV \
  -configuration Release \
  -destination 'generic/platform=tvOS' \
  -sdk appletvos \
  -archivePath "$build_dir/MoviePilotTV.xcarchive" \
  -resultBundlePath "$build_dir/Archive.xcresult" \
  -derivedDataPath "$build_dir/DerivedData" \
  -clonedSourcePackagesDirPath "$source_packages_dir" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$release_version" CURRENT_PROJECT_VERSION="$build_number" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM='' \
  | tee "$output_dir/build-tvos.log"

app_path="$build_dir/MoviePilotTV.xcarchive/Products/Applications/MoviePilotTV.app"
test -d "$app_path"
mkdir -p "$build_dir/staging/Payload"
ditto --norsrc --noextattr "$app_path" "$build_dir/staging/Payload/MoviePilotTV.app"
staged_app="$build_dir/staging/Payload/MoviePilotTV.app"

if [[ -d "$staged_app/PlugIns/MoviePilotTVTopShelf.appex" ]]; then
  codesign --force --sign - --timestamp=none --generate-entitlement-der \
    --entitlements "$source_root/apple/MoviePilotTVTopShelf/MoviePilotTVTopShelf.entitlements" \
    "$staged_app/PlugIns/MoviePilotTVTopShelf.appex"
fi

if [[ -d "$staged_app/Frameworks" ]]; then
  for framework in "$staged_app"/Frameworks/*.framework; do
    [[ -d "$framework" ]] || continue
    codesign --force --sign - --timestamp=none "$framework"
  done
fi

codesign --force --sign - --timestamp=none --generate-entitlement-der \
  --entitlements "$source_root/apple/MoviePilotTV/Resources/MoviePilotTV.entitlements" \
  "$staged_app"
codesign --verify --deep --strict "$staged_app"

ipa_path="$output_dir/MoviePilot-$release_version-tvos-unsigned.ipa"
ditto -c -k --norsrc --noextattr --keepParent "$build_dir/staging/Payload" "$ipa_path"
rm -f "$output_dir/build-tvos.log"
python3 "$source_root/tools/ios/verify-tvos-ipa.py" "$ipa_path" \
  --version "$release_version" \
  --build-number "$build_number"
echo "tvOS IPA 构建与校验通过：$ipa_path"
