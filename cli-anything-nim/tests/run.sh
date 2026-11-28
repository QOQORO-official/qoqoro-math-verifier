#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
NIM=${NIM:-/opt/nim-2.0.14/bin/nim}
"$NIM" c --hints:off --warnings:off -d:release --path:../src --nimcache:/tmp/clikit-toy -o:toy.bin toy.nim
"$NIM" c --hints:off --warnings:off --nimcache:/tmp/clikit-test -r -o:/tmp/clikit-test.bin test_clikit.nim
