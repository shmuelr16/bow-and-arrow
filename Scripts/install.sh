#!/bin/bash
# Builds the Release app, signs it for this Mac and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild -project BowAndArrow.xcodeproj -scheme BowAndArrow -configuration Release -derivedDataPath build/release -quiet build
APP="build/release/Build/Products/Release/Bow and Arrow.app"
# A fixed signing requirement keeps the camera permission when a new version is installed.
codesign --force --sign - --options runtime --entitlements Scripts/BowAndArrow.entitlements \
  -r='designated => identifier "app.bowandarrow.game"' "$APP"
codesign --verify --strict "$APP"
rm -rf "/Applications/Bow and Arrow.app"
ditto "$APP" "/Applications/Bow and Arrow.app"
echo "Installed /Applications/Bow and Arrow.app"
