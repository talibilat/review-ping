#!/bin/bash
# Build ReviewPing.app, ReviewPing.dmg and ReviewPing.zip into dist/ with Swift Package
# Manager. Needs only the Xcode Command Line Tools (xcode-select --install),
# not the Xcode app.
#
#   scripts/build-app.sh            # version 0.1.0
#   VERSION=0.2.0 scripts/build-app.sh
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
version="${VERSION:-0.1.0}"
build_number="${BUILD_NUMBER:-1}"
dist="$repo/dist"
app="$dist/ReviewPing.app"

cd "$repo"
echo "Building ReviewPing $version (release)..."
swift build -c release --product ReviewPing
binary="$(swift build -c release --product ReviewPing --show-bin-path)/ReviewPing"

rm -rf "$dist"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/ReviewPing"
sed -e "s/VERSION_PLACEHOLDER/$version/" -e "s/BUILD_PLACEHOLDER/$build_number/" \
  Resources/Info.plist > "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"

# On a Mac, sign with the fixed local certificate so macOS keeps
# Accessibility access across updates. In CI, or if that fails, sign ad hoc.
if [[ -z "${CI:-}" ]] && keychain="$("$repo/scripts/setup-signing.sh")"; then
  codesign --force --options runtime --keychain "$keychain" --sign "ReviewPing Local Signing" "$app"
else
  echo "Signing ad hoc. Accessibility access must be allowed again after each update." >&2
  codesign --force --options runtime --sign - "$app"
fi

echo "Packing ReviewPing.dmg..."
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
cp -R "$app" "$staging/"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname ReviewPing -srcfolder "$staging" -fs HFS+ -format UDZO "$dist/ReviewPing.dmg"

(cd "$dist" && ditto -c -k --keepParent ReviewPing.app ReviewPing.zip)
(cd "$dist" && shasum -a 256 ReviewPing.dmg ReviewPing.zip > SHA256SUMS)

echo "Done:"
ls -1 "$dist"
