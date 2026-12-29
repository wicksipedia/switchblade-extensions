#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
./gif-search/build.sh "$PWD/.build"
cp gif-search/Install.command .build/
exec .build/Install.command
