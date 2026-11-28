#!/usr/bin/env bash
# Compile the Nim app to web/mechanics.wasm (Nim → C → clang/wasm-ld through emcc, standalone: no Emscripten JS),
# after the native tests: the symbolic engine, the problem set, and the whole app against a stub page.
set -euo pipefail
cd "$(dirname "$0")"
NIM=${NIM:-/opt/nim-2.0.14/bin/nim}
EMCC=${EMCC:-/opt/emsdk/upstream/emscripten/emcc}
export EM_CONFIG=${EM_CONFIG:-/opt/emsdk/.emscripten}
mkdir -p .build
for t in sym_test app_test ui_test; do
  "$NIM" c --hints:off --warnings:off -d:release -d:nimPreviewFloatRoundtrip --nimcache:.build/cache_$t -o:.build/$t tests/$t.nim
  .build/$t | tail -1
done
EXPORTS=_start,_on_event,_str_buf,_ev_buf,_out_ptr,_api
"$NIM" c --hints:off --warnings:off --cc:clang --clang.exe:"$EMCC" --clang.linkerexe:"$EMCC" --cpu:wasm32 --os:linux \
  --mm:arc -d:nimPreviewFloatRoundtrip -d:useMalloc --noMain:on --threads:off -d:release --opt:speed -d:noSignalHandler -d:mechWasm \
  --nimcache:.build/wasm \
  --passL:"-sSTANDALONE_WASM --no-entry -sEXPORTED_FUNCTIONS=$EXPORTS -sERROR_ON_UNDEFINED_SYMBOLS=0 -sALLOW_MEMORY_GROWTH -sSTACK_SIZE=1048576 -O2" \
  -o:../web/mechanics.wasm app/mechanics.nim
echo "web/mechanics.wasm $(stat -c %s ../web/mechanics.wasm) bytes"
