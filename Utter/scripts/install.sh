#!/bin/zsh
# Builds an optimized (Release) Utter and installs it to /Applications, replacing any running copy.
# Usage: scripts/install.sh
set -euo pipefail

cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
xcodebuild -project Utter.xcodeproj -scheme Utter -configuration Release \
  -derivedDataPath build.noindex/DerivedData build | grep -E 'error:|BUILD (SUCCEEDED|FAILED)' || true

APP=build.noindex/DerivedData/Build/Products/Release/Utter.app
[[ -d $APP ]] || { echo "Build failed: $APP not found" >&2; exit 1; }

# Quit any running Utter (Debug or installed) before replacing it.
pkill -f 'Utter.app/Contents/MacOS/Utter' 2>/dev/null || true
sleep 1

rm -rf /Applications/Utter.app
ditto "$APP" /Applications/Utter.app
open /Applications/Utter.app
echo "Installed /Applications/Utter.app"
