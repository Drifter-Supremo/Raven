#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
if pgrep -x SmartClipboard >/dev/null; then
    echo 'Quit Raven from its menu bar icon before rebuilding.' >&2
    exit 1
fi
CONFIGURATION="${1:-debug}"
if [[ "$CONFIGURATION" != debug && "$CONFIGURATION" != release ]]; then
    echo 'Usage: scripts/build.sh [debug|release]' >&2
    exit 1
fi
swift build -c "$CONFIGURATION"
BIN_PATH="$(swift build -c "$CONFIGURATION" --show-bin-path)"
# The .noindex suffix keeps Spotlight from listing this development copy beside /Applications/Raven.app.
APP_PATH="$PROJECT_ROOT/build.noindex/Raven.app"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BIN_PATH/SmartClipboard" "$APP_PATH/Contents/MacOS/SmartClipboard"
cp Resources/Info.plist "$APP_PATH/Contents/Info.plist"
cp Resources/Raven.icns "$APP_PATH/Contents/Resources/Raven.icns"
# SwiftPM resolves dependency resources in the application's Resources directory.
for bundle in "$BIN_PATH"/*.bundle; do
    [[ -d "$bundle" ]] || continue
    ditto "$bundle" "$APP_PATH/Contents/Resources/$(basename "$bundle")"
done
python3 scripts/sign-app.py
echo "Built: $APP_PATH"
