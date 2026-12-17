#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$PROJECT_ROOT/build.noindex/Raven.app"
DESTINATION="/Applications/Raven.app"
if pgrep -x SmartClipboard >/dev/null; then
    echo 'Quit Raven from its menu before installing.' >&2
    exit 1
fi
/usr/bin/codesign --verify --deep --strict "$SOURCE"
if [[ -e "$DESTINATION" ]]; then
    EXISTING_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DESTINATION/Contents/Info.plist")
    if [[ "$EXISTING_ID" != com.senceretucker.smartclipboard ]]; then
        echo 'The existing /Applications/Raven.app belongs to a different app. Installation stopped.' >&2
        exit 1
    fi
fi
/usr/bin/ditto "$SOURCE" "$DESTINATION"
/usr/bin/codesign --verify --deep --strict "$DESTINATION"
# Prefer the installed copy in Open With, app search, and subsequent launches.
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# A copy inside build.noindex is usually never registered, so there may be nothing to remove.
"$LSREGISTER" -u "$SOURCE" 2>/dev/null || true
# Finder caches an icon until the enclosing bundle changes after an in-place install.
/usr/bin/touch "$DESTINATION"
"$LSREGISTER" -f "$DESTINATION"
echo "Installed: $DESTINATION"
