#!/bin/sh
# Builds Degauss.app and Degauss.zip in build/, for Apple silicon and Intel.
set -eu
cd "$(dirname "$0")"

swift build -c release --arch arm64 --arch x86_64
bin="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

app=build/Degauss.app
rm -rf build
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Degauss" "$app/Contents/MacOS/Degauss"
cp Resources/Info.plist "$app/Contents/Info.plist"
iconutil -c icns Resources/Degauss.iconset -o "$app/Contents/Resources/Degauss.icns"

# Ad hoc, so it runs here and on teammates' Macs after they clear quarantine.
# SIGN_IDENTITY keeps the Screen Recording grant across rebuilds.
codesign --force --sign "${SIGN_IDENTITY:--}" ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} "$app"
ditto -c -k --keepParent "$app" build/Degauss.zip
echo "$app"
