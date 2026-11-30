#!/usr/bin/env bash
# Builds TopStats.app with SwiftPM only (Command Line Tools are enough).
#
#   scripts/build-app.sh            # native architecture, build/TopStats.app
#   UNIVERSAL=1 scripts/build-app.sh  # arm64 + x86_64 (needs full Xcode)
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="${VERSION:-1.0.0}"
APP="build/TopStats.app"

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/TopStats"
else
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/TopStats"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TopStats"
sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# Ad-hoc signature: enough to run locally and to register as a login item.
codesign --force --deep --sign - "$APP" >/dev/null
echo "Built $APP ($VERSION)"
