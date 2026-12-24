#!/bin/bash
# Builds the app and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh
rm -rf "/Applications/Bow and Arrow.app"
ditto "build/release/Build/Products/Release/Bow and Arrow.app" "/Applications/Bow and Arrow.app"
echo "Installed /Applications/Bow and Arrow.app"
