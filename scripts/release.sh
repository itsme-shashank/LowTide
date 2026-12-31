#!/bin/bash
# Makes build/LowTide.dmg, the download, from the last commit.
#
# If your keychain has a "Developer ID Application" certificate, the app is signed with it and sent to Apple to be
# notarized. For that, save your access to Apple once: xcrun notarytool store-credentials LowTide
# Without the certificate the app works too, but macOS stops it the first time, and people have to allow it.

set -euo pipefail
export TZ=UTC   # otherwise the disk image gives away your time zone
cd "$(dirname "$0")/.."
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first, so that the download matches the code."; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/code" "$work/disk" build
app="$work/disk/LowTide.app"
dmg="build/LowTide.dmg"
certificate="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"

echo "Building..."
git archive HEAD | tar -x -C "$work/code"
xcodebuild -quiet -project "$work/code/LowTide.xcodeproj" -scheme LowTide -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO build
ditto "$work/build/Build/Products/Release/LowTide.app" "$app"
# Xcode writes down which macOS this Mac runs.
/usr/libexec/PlistBuddy -c "Delete :BuildMachineOSBuild" "$app/Contents/Info.plist"

echo "Signing..."
sign=(codesign --force --options runtime --entitlements Config/LowTide.entitlements)
if [ -n "$certificate" ]; then "${sign[@]}" --timestamp --sign "$certificate" "$app"; else "${sign[@]}" --sign - "$app"; fi
codesign --verify --strict "$app"

echo "Packing..."
ln -s /Applications "$work/disk/Applications"
cp scripts/disk-image/layout "$work/disk/.DS_Store"
cp "scripts/disk-image/background$([ -n "$certificate" ] || echo -allow).tiff" "$work/disk/.background.tiff"
scripts/check-private-info.sh --build "$work/disk"
hdiutil create -quiet -ov -volname LowTide -srcfolder "$work/disk" -fs HFS+ -format ULMO "$dmg"

if [ -n "$certificate" ]; then
    codesign --timestamp --sign "$certificate" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile LowTide --wait
    xcrun stapler staple "$dmg"
fi

version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")"
echo "Made $dmg, version $version, $([ -n "$certificate" ] && echo "notarized by Apple" || echo "not notarized")."
echo "To publish it: gh release create v$version $dmg --title \"LowTide $version\""
