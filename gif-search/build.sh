#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$1/GIFSearch.app"
version="${2:-0.0.0}"
mkdir -p "$app/Contents/MacOS"
swiftc -O -target arm64-apple-macosx15.0 Picker.swift -o "$app/Contents/MacOS/GIFSearch"
cp Info.plist "$app/Contents/"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
plutil -insert CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
