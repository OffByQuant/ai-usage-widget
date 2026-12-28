#!/bin/sh
# Builds and signs build/UsageWidget.app with Command Line Tools only.
# make-dmg.sh sets SIGN_ID and SIGN_KEYCHAIN. Otherwise the signature is a local one with no certificate.
set -eu
cd "$(dirname "$0")/.."
APP=build/UsageWidget.app
[ "$(uname -m)" = arm64 ] || { echo "This needs a Mac with Apple silicon."; exit 1; }
FLAGS="-O -swift-version 6 -target arm64-apple-macos15.0 -parse-as-library"
rm -rf build
APPEX="$APP/Contents/PlugIns/UsageWidgetExtension.appex"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APPEX/Contents/MacOS"

swiftc $FLAGS -emit-library -static -emit-module -module-name UsageCore \
  -emit-module-path build/UsageCore.swiftmodule -o build/libUsageCore.a Sources/UsageCore/*.swift
swiftc $FLAGS -I build -L build -lUsageCore -o "$APP/Contents/MacOS/UsageWidget" Sources/App/*.swift
swiftc $FLAGS -application-extension -I build -L build -lUsageCore -Xlinker -e -Xlinker _NSExtensionMain \
  -o "$APPEX/Contents/MacOS/UsageWidgetExtension" Sources/Widget/*.swift
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp Resources/App-Info.plist "$APP/Contents/Info.plist"
cp Resources/Widget-Info.plist "$APPEX/Contents/Info.plist"

# A new number each time, so macOS doesn't keep showing an older build of the widget.
NUMBER=$(date +%Y%m%d.%H%M%S)
plutil -replace CFBundleVersion -string "$NUMBER" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$NUMBER" "$APPEX/Contents/Info.plist"

set -- -f -s "${SIGN_ID:--}"
[ -z "${SIGN_KEYCHAIN:-}" ] || set -- "$@" --keychain "$SIGN_KEYCHAIN"
codesign "$@" --entitlements Resources/Widget.entitlements "$APPEX"
codesign "$@" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
