#!/bin/bash
# Builds the app and packs it for a release, in build/BowAndArrow-Mac.zip.
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh
rm -f build/BowAndArrow-Mac.zip
ditto -c -k --norsrc --keepParent "build/release/Build/Products/Release/Bow and Arrow.app" build/BowAndArrow-Mac.zip
shasum -a 256 build/BowAndArrow-Mac.zip
