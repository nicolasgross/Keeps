#!/bin/bash
# Builds Keeps and packs it into build/Keeps-<version>.dmg for a GitHub release.
# Also writes the version and checksum of the DMG into the Homebrew cask.
#
# Releases are signed with the certificate "Keeps", which GitHub passes in
# SIGNING_CERTIFICATE (a base64 .p12 file) and SIGNING_PASSWORD. Without it, the
# app gets an ad-hoc signature. Either way, it is not notarized, and it does not
# contain the email address that an "Apple Development" certificate would add.
set -euo pipefail
cd "$(dirname "$0")/.."

# Fingerprint of the certificate, valid until December 25, 2031. macOS knows the
# app by it: with another one, users have to grant all permissions again.
signer=D0F06B91CA8839D0B40B11C1B80364AED9075B02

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
if [[ -n "${SIGNING_CERTIFICATE:-}" ]]; then
    # A keychain of its own, which is deleted with the other temporary files.
    keychain="$work/signing.keychain-db"
    keychain_password=$(uuidgen)
    base64 --decode <<< "$SIGNING_CERTIFICATE" > "$work/signing.p12"
    security create-keychain -p "$keychain_password" "$keychain"
    security unlock-keychain -p "$keychain_password" "$keychain"
    security import "$work/signing.p12" -k "$keychain" -P "$SIGNING_PASSWORD" -T /usr/bin/codesign > /dev/null
    # Lets codesign use the key without asking.
    security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" > /dev/null
    codesign --force --sign "$signer" --keychain "$keychain" --timestamp=none \
        --options runtime --preserve-metadata=identifier,entitlements "$app"
    echo "Signed with the certificate"
fi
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

# Homebrew refuses a DMG whose checksum differs, and every build has a new one.
checksum=$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)
sed -i '' -E \
    -e "s/^( *version ).*/\1\"$version\"/" \
    -e "s/^( *sha256 ).*/\1\"$checksum\"/" Casks/keeps.rb
echo "Updated Casks/keeps.rb"
