#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
core="${SWITCHBLADE_SOURCE:-$(cd ../../../switchblade && pwd)}"
export SWITCHBLADE_HOME="$HOME/.switchblade-gif-plugin"
export SWITCHBLADE_CONTROL_SOCK="$SWITCHBLADE_HOME/control.sock"
bin="$core/.build/Switchblade Dev.app/Contents/MacOS/switchblade-dev"
if [[ "${1:-}" == --setup ]]; then
    if [[ -S "$SWITCHBLADE_CONTROL_SOCK" ]]; then
        echo "Quit Switchblade Dev before setting up Search GIFs." >&2
        exit 1
    fi
    mkdir -p "$SWITCHBLADE_HOME"/{config,share,cache}
    if [[ ! -f "$SWITCHBLADE_HOME/config/overrides.tsv" ]]; then
        "$bin" config set appearance system
        "$bin" config set accent copper
        "$bin" config set glass.preset dusk
    fi
    "$bin" ext validate "$PWD"
    "$bin" ext install "$PWD" --yes
    helper="$HOME/Applications/GIFSearch.app"
    overrides="$SWITCHBLADE_HOME/config/overrides.tsv"
    if [[ $(plutil -extract CFBundleIdentifier raw "$helper/Contents/Info.plist" 2>/dev/null || true) == local.switchblade.gifsearch ]]; then
        hidden=$'X\t'"app:$helper"
        if ! grep -Fqx "$hidden" "$overrides"; then
            printf '%s\n' "$hidden" >> "$overrides"
        fi
    fi
    if ! awk -F '\t' '$1 == "A" {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2)
        if (tolower($2) == "gif" || $3 == "ext:gif-search/search") found=1
    } END { exit !found }' "$overrides"; then
        printf 'A\tgif\text:gif-search/search\n' >> "$overrides"
    fi
    "$bin" ext list | grep gif-search
    exit 0
fi
exec "$bin" --dev --hotkey ctrl+opt+space --show 'switchblade-dev://search?q=Search%20GIFs'
