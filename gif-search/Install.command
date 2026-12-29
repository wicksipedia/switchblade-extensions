#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
launcher=/Applications/Switchblade.app/Contents/MacOS/switchblade
if [[ ! -x "$launcher" ]]; then
  echo "Install Switchblade in /Applications first." >&2
  exit 1
fi
app="$HOME/Applications/GIFSearch.app"
if [[ -e "$app" ]] && [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != local.switchblade.gifsearch ]]; then
  echo "Another app already uses $app." >&2
  exit 1
fi
codesign --verify --strict GIFSearch.app
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cat > "$stage/switchblade.toml" <<TOML
schema = 1
slug = "gif-search"
title = "GIF Search"
icon = "photo.fill"
tint = "accent"

[capabilities]
exec = true
network = true
clipboard_write = true

[[commands]]
name = "search"
title = "Search GIFs"
keywords = ["gif", "tenor", "reaction", "animated"]
argv = ["/usr/bin/open", "$app"]
TOML
"$launcher" ext validate "$stage"
mkdir -p "$HOME/Applications"
ditto GIFSearch.app "$app"
codesign --verify --strict "$app"
"$launcher" ext install "$stage" --yes
echo "Open Switchblade and run Search GIFs."
