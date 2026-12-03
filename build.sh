#!/bin/bash
# Builds a universal (Intel + Apple silicon) "EDP Mail Translator.app" for macOS 14+ into ./build,
# and a zip of it into ./dist (for GitHub Releases).
set -euo pipefail
cd "$(dirname "$0")"
NAME="EDP Mail Translator"
APP="build/$NAME.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" Sources/*.swift -o "$TMP/MailTranslator-$ARCH"
done
lipo -create "$TMP/MailTranslator-arm64" "$TMP/MailTranslator-x86_64" -output "$APP/Contents/MacOS/MailTranslator"
mkdir -p "$APP/Contents/Resources"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Info.plist "$APP/Contents/Info.plist"
# Ad-hoc signature with a stable identity so macOS keeps the "control Mail" permission across rebuilds.
codesign --force --sign - -r='designated => identifier "com.sizzlereal.mailtranslator"' "$APP"

mkdir -p dist
rm -f dist/EDP-Mail-Translator.zip
ditto -c -k --keepParent "$APP" dist/EDP-Mail-Translator.zip
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/MailTranslator"))"
