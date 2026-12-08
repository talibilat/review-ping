#!/bin/bash
# Build ReviewPing from this checkout, install it to /Applications and open it.
#
# The app is signed ad hoc (no Apple developer certificate). macOS ties the
# Accessibility permission to the exact build, so after each install you may
# need to switch ReviewPing off and on again in System Settings > Privacy &
# Security > Accessibility.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
target="/Applications/ReviewPing.app"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

"$repo/scripts/build-app.sh"

echo "Removing the old PRBar app if it's there..."
osascript -e 'quit app id "com.talibilat.PRBar"' >/dev/null 2>&1 || true
if [[ -d /Applications/PRBar.app ]]; then
  "$lsregister" -u /Applications/PRBar.app >/dev/null 2>&1 || true
  rm -rf /Applications/PRBar.app
fi

echo "Stopping ReviewPing if it's running..."
osascript -e 'quit app id "com.talibilat.ReviewPing"' >/dev/null 2>&1 || true
sleep 1
pkill -f "/ReviewPing.app/Contents/MacOS/ReviewPing" >/dev/null 2>&1 || true

echo "Installing to $target..."
# Update the app in place rather than deleting it and copying it again.
# Spotlight keeps its entry for an app it already knows, so ReviewPing stays
# findable after an update even on Macs where Spotlight is slow to add new items.
mkdir -p "$target"
rsync -a --delete "$repo/dist/ReviewPing.app/" "$target/"
xattr -dr com.apple.quarantine "$target" 2>/dev/null || true

# Tell Launch Services and Spotlight about the new copy, so it opens from
# Spotlight. Forget the build copy in dist/, so Spotlight only offers the
# installed one.
"$lsregister" -u "$repo/dist/ReviewPing.app" >/dev/null 2>&1 || true
"$lsregister" -f -R -trusted "$target" >/dev/null 2>&1 || true
mdimport "$target" >/dev/null 2>&1 || true

open "$target"
echo "ReviewPing is running. Its dropdown is open under the icon in the menu bar."
