#!/bin/sh
# Builds a universal Release app and packs it into build/Mewshelf-<version>.dmg.
set -e
cd "$(dirname "$0")/.."
sh Tools/tinyasr.sh
xcodegen generate -q
out=$(mktemp -d)
xcodebuild -project Mewshelf.xcodeproj -scheme Mewshelf -destination 'generic/platform=macOS' -configuration Release \
  -derivedDataPath build/universal CONFIGURATION_BUILD_DIR="$out/app" ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all COPY_PHASE_STRIP=YES DSTROOT="$out/root" \
  OTHER_SWIFT_FLAGS="-file-prefix-map \"$PWD\"=." build 2>&1 \
  | grep -E '^/.*(error|warning):|\*\* BUILD' || true
codesign --verify --deep --strict "$out/app/Mewshelf.app"
# The app must not carry the paths of the computer it was built on.
if grep -rqF "$HOME" "$out/app/Mewshelf.app"; then echo "Local paths left in the app"; exit 1; fi
version=$(plutil -extract CFBundleShortVersionString raw "$out/app/Mewshelf.app/Contents/Info.plist")
mkdir "$out/dmg"
ditto "$out/app/Mewshelf.app" "$out/dmg/Mewshelf.app"
ln -s /Applications "$out/dmg/Applications"
rm -f "build/Mewshelf-$version.dmg"
hdiutil create -quiet -volname "Mewshelf $version" -srcfolder "$out/dmg" -format ULFO "build/Mewshelf-$version.dmg"
rm -r "$out"
echo "build/Mewshelf-$version.dmg"
shasum -a 256 "build/Mewshelf-$version.dmg"
