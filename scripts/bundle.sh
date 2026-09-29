#!/bin/bash
# Copyright © 2026 Harinarayanan R. All rights reserved.
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
IDENTITY="${SIGN_IDENTITY:--}"
APP="build/AudioScope.app"

swift build -c "$CONFIG" --arch arm64
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AudioScope" "$APP/Contents/MacOS/AudioScope"
cp Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
if [[ -d Resources/AppIcon.iconset ]]; then
    iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign "$IDENTITY" --entitlements Resources/AudioScope.entitlements "$APP"
codesign --verify --verbose=1 "$APP"

echo "Built $APP ($CONFIG, signed with identity '$IDENTITY')"

if [[ "${1:-}" == "--open" ]]; then
    open "$APP"
fi
