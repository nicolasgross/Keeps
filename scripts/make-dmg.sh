#!/bin/bash
# Builds Keeps and packs it into build/Keeps-<version>.dmg for a GitHub release.
#
# The app gets an ad-hoc signature: it is not notarized, and it does not contain
# the email address that an "Apple Development" certificate would add.
set -euo pipefail
cd "$(dirname "$0")/.."

# The command line tools alone cannot build an app.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == */CommandLineTools ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Building Keeps…"
if ! xcodebuild build \
    -project Keeps.xcodeproj -scheme Keeps -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/derived" \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO > "$work/build.log" 2>&1; then
    grep -E 'error:' "$work/build.log" || tail -20 "$work/build.log"
    exit 1
fi

app="$work/derived/Build/Products/Release/Keeps.app"
codesign --verify --deep --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")

# The link lets people drag the app onto Applications in the same window.
mkdir "$work/dmg"
ditto "$app" "$work/dmg/Keeps.app"
ln -s /Applications "$work/dmg/Applications"

mkdir -p build
dmg="build/Keeps-$version.dmg"
hdiutil create -quiet -volname Keeps -srcfolder "$work/dmg" -format UDZO -ov "$dmg"
echo "Created $dmg"
