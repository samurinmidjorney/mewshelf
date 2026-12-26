#!/bin/sh
# Builds a universal Release app and packs it into build/Polka-<version>.dmg.
set -e
cd "$(dirname "$0")/.."
xcodegen generate -q
out=$(mktemp -d)
xcodebuild -project Polka.xcodeproj -scheme Polka -destination 'generic/platform=macOS' -configuration Release \
  -derivedDataPath build/universal CONFIGURATION_BUILD_DIR="$out/app" ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all COPY_PHASE_STRIP=YES DSTROOT="$out/root" \
  OTHER_SWIFT_FLAGS="-file-prefix-map \"$PWD\"=." build 2>&1 \
  | grep -E '^/.*(error|warning):|\*\* BUILD' || true
codesign --verify --deep --strict "$out/app/Polka.app"
# The app must not carry the paths of the computer it was built on.
if grep -rqF "$HOME" "$out/app/Polka.app"; then echo "Local paths left in the app"; exit 1; fi
version=$(plutil -extract CFBundleShortVersionString raw "$out/app/Polka.app/Contents/Info.plist")
mkdir "$out/dmg"
ditto "$out/app/Polka.app" "$out/dmg/Polka.app"
ln -s /Applications "$out/dmg/Applications"
rm -f "build/Polka-$version.dmg"
hdiutil create -quiet -volname "Polka $version" -srcfolder "$out/dmg" -format ULFO "build/Polka-$version.dmg"
rm -r "$out"
echo "build/Polka-$version.dmg"
shasum -a 256 "build/Polka-$version.dmg"
