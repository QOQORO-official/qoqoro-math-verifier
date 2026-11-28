#!/usr/bin/env bash
# Build cli-anything-mechanics (static-ish native binary linking the real solver) and its tests.
set -euo pipefail
cd "$(dirname "$0")"
NIM=${NIM:-/opt/nim-2.0.14/bin/nim}
KIT=${CLI_ANYTHING_NIM:-/root/cli-anything-nim/src}
mkdir -p bin .build
"$NIM" c --hints:off --warnings:off -d:release --opt:speed -d:nimPreviewFloatRoundtrip --path:"$KIT" \
  --nimcache:.build/cli -o:bin/cli-anything-mechanics src/cli_anything_mechanics.nim
echo "bin/cli-anything-mechanics $(stat -c %s bin/cli-anything-mechanics) bytes"
