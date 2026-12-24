#!/bin/bash
# Builds the Release app and signs it, in build/release.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild -project BowAndArrow.xcodeproj -scheme BowAndArrow -configuration Release -derivedDataPath build/release -quiet build
APP="build/release/Build/Products/Release/Bow and Arrow.app"
# Debug symbols contain the folder names of the computer that built the app.
strip -S -x "$APP/Contents/MacOS/Bow and Arrow" 2>/dev/null
# A fixed signing requirement keeps the camera permission when a new version is installed.
codesign --force --sign - --options runtime --entitlements Scripts/BowAndArrow.entitlements \
  -r='designated => identifier "app.bowandarrow.game"' "$APP"
codesign --verify --strict "$APP"
if LC_ALL=C grep -rqa "$HOME" "$APP"; then echo "The app contains a personal folder name" >&2; exit 1; fi
