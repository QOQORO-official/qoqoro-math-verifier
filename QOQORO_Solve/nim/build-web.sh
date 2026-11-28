#!/usr/bin/env bash
# Build the QOQORO Solve web engine: nim/web_main.nim → public/solver/main.wasm (standalone WebAssembly, no BindWeb
# runtime) + public/solver/assets/app.js (the host that implements the page contract). The production files they
# replace are kept once as *.prod-20261110.
set -euo pipefail
cd "$(dirname "$0")"
NIM=${NIM:-/opt/nim-2.0.14/bin/nim}
EMCC=${EMCC:-/opt/emsdk/upstream/emscripten/emcc}
export EM_CONFIG=${EM_CONFIG:-/opt/emsdk/.emscripten}
OUT=../public/solver
[ -f $OUT/main.wasm.prod-20261110 ] || cp $OUT/main.wasm $OUT/main.wasm.prod-20261110
[ -f $OUT/assets/app.js.prod-20261110 ] || cp $OUT/assets/app.js $OUT/assets/app.js.prod-20261110
"$NIM" c --hints:off --warnings:off --cc:clang --clang.exe:"$EMCC" --clang.linkerexe:"$EMCC" --cpu:wasm32 --os:linux \
  --mm:arc -d:useMalloc --noMain:on --threads:off -d:release --opt:size -d:noSignalHandler \
  --nimcache:/tmp/qsolve-web-cache \
  --passL:"-sSTANDALONE_WASM --no-entry -sEXPORTED_FUNCTIONS=_qs_init,_qs_solve,_qs_version,_str_buf,_out_ptr -sERROR_ON_UNDEFINED_SYMBOLS=0 -sALLOW_MEMORY_GROWTH -sSTACK_SIZE=4194304 -O2" \
  -o:$OUT/main.wasm web_main.nim
install -m 644 web_host.js $OUT/assets/app.js
echo "main.wasm $(stat -c %s $OUT/main.wasm) bytes; assets/app.js $(stat -c %s $OUT/assets/app.js) bytes"
