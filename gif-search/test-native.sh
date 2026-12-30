#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="${SWITCHBLADE_SOURCE:-$(cd ../../switchblade && pwd)}"
python3 native-tests/setup.py
source "$ROOT/scripts/toolchain.sh"
ensure_std_store
bash "$ROOT/scripts/build-plugin.sh" native
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/libs"
cp -R "$ROOT"/libs/{plugin,plugin-host,bwasm} native-tests "$stage/libs/"
cp native/plugin.wasm "$stage/"
cd "$stage"
echo 'Workspace { members: ["libs/*"] }' > workspace.blood
"$BLOOD" --db "$stage/.blood/store" --format=tty test libs/native-tests/plugin_tests.blood
