#!/usr/bin/env bash
# 编译 React Native (Expo) Release iOS 原生应用并封装为未签名 IPA，供本机个人 Apple 账号签名安装。
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "需要在安装 Xcode 和 CocoaPods 的 macOS 上编译 iPhone 应用。" >&2
  exit 1
fi

npx expo prebuild --platform ios --clean --no-install
(cd ios && pod install)

workspace="$(find ios -maxdepth 1 -name '*.xcworkspace' | head -n 1)"
scheme="$(basename "$workspace" .xcworkspace)"
derived="$PWD/build/ios/derived"

xcodebuild \
  -workspace "$workspace" \
  -scheme "$scheme" \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

app="$(find "$derived/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' | head -n 1)"
test -d "$app"

out="$PWD/build/ios/ipa"
mkdir -p "$out"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/$(basename "$app")"
(cd "$stage" && /usr/bin/ditto -c -k --keepParent Payload "$stage/Letterbook-unsigned.ipa")
/usr/bin/unzip -tq "$stage/Letterbook-unsigned.ipa"
mv "$stage/Letterbook-unsigned.ipa" "$out/Letterbook-unsigned.ipa"
echo "$out/Letterbook-unsigned.ipa"
