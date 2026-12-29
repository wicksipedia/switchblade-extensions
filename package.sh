#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version=${1:-}
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Usage: ./package.sh X.Y.Z" >&2
  exit 2
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
name="gif-search-v$version-macos-arm64"
mkdir -p dist "$stage/$name"
./gif-search/build.sh "$stage/$name" "$version"
cp gif-search/Install.command "$stage/$name/"
ditto -c -k --keepParent --norsrc "$stage/$name" "dist/$name.zip"
ditto -x -k "dist/$name.zip" "$stage/test"
bundle="$stage/test/$name"
test -x "$bundle/Install.command"
bash -n "$bundle/Install.command"
codesign --verify --strict "$bundle/GIFSearch.app"
test "$(plutil -extract CFBundleShortVersionString raw "$bundle/GIFSearch.app/Contents/Info.plist")" = "$version"
status=0
"$bundle/GIFSearch.app/Contents/MacOS/GIFSearch" --check > "$stage/output" || status=$?
test "$status" = 2
grep -q 'Usage: Picker --check' "$stage/output"
cd dist
shasum -a 256 "$name.zip" > "$name.zip.sha256"
