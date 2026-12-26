#!/bin/sh
# Redraws the app icon and the Chrome extension icons.
set -e
cd "$(dirname "$0")/.."
out=$(mktemp -d)
cp Tools/make-icons.swift "$out/main.swift"
swiftc -swift-version 6 -default-isolation MainActor App/Core/MascotMotion.swift "$out/main.swift" -o "$out/icons"
"$out/icons" App/AppIcon.icon ChromeExtension
rm -r "$out"
