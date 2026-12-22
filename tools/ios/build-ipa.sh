#!/bin/bash
# 构建默认启用生产 APNs 与原生通行密钥的真机 IPA；不读取 Apple 签名身份。
set -euo pipefail

# 正式发行默认启用原生通行密钥；临时兼容测试才显式选择 0。
native_passkeys="${MOVIEPILOT_IOS_NATIVE_PASSKEYS:-1}"
if [[ "$native_passkeys" != 0 && "$native_passkeys" != 1 ]]; then
  echo 'MOVIEPILOT_IOS_NATIVE_PASSKEYS must be 0 or 1.' >&2
  exit 1
fi

release_version="${1:?Usage: bash tools/ios/build-ipa.sh VERSION [OUTPUT_DIRECTORY]}"
if [[ ! "$release_version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*))?$ ]]; then
  echo 'Version must use MAJOR.MINOR or MAJOR.MINOR.PATCH.' >&2
  exit 1
fi
source_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
variant="${MOVIEPILOT_IOS_VARIANT:-standard}"
case "$variant" in
  standard)
    project=MoviePilot.xcodeproj
    filename_suffix=ios-unsigned.ipa
    ;;
  legacy)
    bash "$source_root/tools/ios/generate-legacy-project.sh"
    project=MoviePilotLegacy.xcodeproj
    filename_suffix=ios-legacy-unsigned.ipa
    ;;
  *)
    echo 'MOVIEPILOT_IOS_VARIANT must be standard or legacy.' >&2
    exit 1
    ;;
esac

build_number="1"
if [[ -f "$source_root/BUILD_NUMBER" ]]; then
  raw_build="$(tr -d '[:space:]' < "$source_root/BUILD_NUMBER")"
  if [[ "$raw_build" =~ ^[1-9][0-9]*$ ]]; then
    build_number="$raw_build"
  fi
fi
apple_marketing_version="$release_version"
if [[ "$apple_marketing_version" != *.*.* ]]; then
  apple_marketing_version="$apple_marketing_version.0"
fi

output_dir="${2:-$source_root/artifacts}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"

if [[ -d "/Volumes/DISK/TmpBuild" ]]; then
  build_dir="$(mktemp -d "/Volumes/DISK/TmpBuild/.ipa-build.XXXXXX")"
else
  build_dir="$(mktemp -d "$output_dir/.ipa-build.XXXXXX")"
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
# 使用真机 SDK；保留待正式重签的推送、共享组与域名声明，不注入个人团队。
xcodebuild archive \
  -onlyUsePackageVersionsFromResolvedFile \
  -project "$source_root/ios/$project" \
  -scheme MoviePilot \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -sdk iphoneos \
  -archivePath "$build_dir/MoviePilot.xcarchive" \
  -resultBundlePath "$build_dir/Archive.xcresult" \
  -derivedDataPath "$build_dir/DerivedData" \
  -clonedSourcePackagesDirPath "$source_packages_dir" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$apple_marketing_version" CURRENT_PROJECT_VERSION="$build_number" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM='' \
  MOVIEPILOT_APNS_ENVIRONMENT=production \
  | tee "$output_dir/build-ios.log"

app_path="$build_dir/MoviePilot.xcarchive/Products/Applications/MoviePilot.app"
test -d "$app_path"
mkdir -p "$build_dir/staging/Payload"
ditto --norsrc --noextattr "$app_path" "$build_dir/staging/Payload/MoviePilot.app"
staged_app="$build_dir/staging/Payload/MoviePilot.app"
# 构建变量需在元数据签名前展开；主包保留 APNs 与头像通知，扩展仅保留共享组。
cp "$source_root/ios/MoviePilot/Resources/APNs.entitlements" "$build_dir/app.entitlements"
/usr/libexec/PlistBuddy -c 'Set :aps-environment production' "$build_dir/app.entitlements"
if [[ "$native_passkeys" == 1 ]]; then
  /usr/libexec/PlistBuddy -c 'Set :MoviePilotNativePasskeysEnabled true' "$staged_app/Info.plist"
else
  /usr/libexec/PlistBuddy -c 'Set :MoviePilotNativePasskeysEnabled false' "$staged_app/Info.plist"
  /usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.associated-domains' "$build_dir/app.entitlements"
fi
# 小组件与通知扩展共用同一份只含共享组的声明；通知扩展靠它定位共享目录里的站点图标。
for extension in MoviePilotWidgets MoviePilotNotificationService; do
  if [[ -d "$staged_app/PlugIns/$extension.appex" ]]; then
    codesign --force --sign - --timestamp=none --generate-entitlement-der \
      --entitlements "$source_root/ios/MoviePilotWidgets/Widgets.entitlements" \
      "$staged_app/PlugIns/$extension.appex"
  fi
done
# AetherEngine 的 FFmpeg 为动态框架，每个框架使用独立的无证书签名。
for framework in "$staged_app"/Frameworks/AetherLib*.framework; do
  test -d "$framework"
  codesign --force --sign - --timestamp=none "$framework"
done
codesign --force --sign - --timestamp=none --generate-entitlement-der \
  --entitlements "$build_dir/app.entitlements" "$staged_app"
codesign --verify --deep --strict "$staged_app"
ipa_path="$output_dir/MoviePilot-$release_version-build$build_number-$filename_suffix"
ditto -c -k --norsrc --noextattr --keepParent "$build_dir/staging/Payload" "$ipa_path"
rm -f "$output_dir/build-ios.log"
verify_args=("$ipa_path" --version "$apple_marketing_version" --build-number "$build_number" --variant "$variant")
if [[ "$native_passkeys" == 0 ]]; then verify_args+=(--no-native-passkeys); fi
python3 "$source_root/tools/ios/verify-ipa.py" "${verify_args[@]}"
echo "iOS IPA 构建与校验通过：$ipa_path"
