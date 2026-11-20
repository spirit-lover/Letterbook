#!/usr/bin/env bash
# Packages device machine code. The Windows signing step requires this Release .app.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "需要在安装 Xcode 和 Flutter 的 macOS 上编译 iPhone 应用。" >&2
  exit 1
fi
flutter build ios --release --no-codesign
app="$PWD/build/ios/iphoneos/Runner.app"
test -x "$app/Runner"
test -f "$app/Frameworks/App.framework/App"
test -f "$app/Frameworks/Flutter.framework/Flutter"
out="$PWD/build/ios/ipa"
mkdir -p "$out"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/Runner.app"
(cd "$stage" && /usr/bin/ditto -c -k --keepParent Payload "$stage/Letterbook-unsigned.ipa")
/usr/bin/unzip -tq "$stage/Letterbook-unsigned.ipa"
mv "$stage/Letterbook-unsigned.ipa" "$out/Letterbook-unsigned.ipa"
echo "$out/Letterbook-unsigned.ipa"
