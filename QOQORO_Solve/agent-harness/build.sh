#!/usr/bin/env bash
# Build cli-anything-qoqoro-solve: the engine (../nim/solve_core.nim) + the independent oracle, one native binary.
set -euo pipefail
cd "$(dirname "$0")"
NIM=${NIM:-/opt/nim-2.0.14/bin/nim}
KIT=${CLI_ANYTHING_NIM:-/root/cli-anything-nim/src}
mkdir -p bin .build
"$NIM" c --hints:off --warnings:off -d:release --opt:speed --path:"$KIT" --nimcache:.build/cli \
  -o:bin/cli-anything-qoqoro-solve src/cli_anything_qoqoro_solve.nim
echo "bin/cli-anything-qoqoro-solve $(stat -c %s bin/cli-anything-qoqoro-solve) bytes"
# the production page + headless driver, where the browser user can read them (for --engine web / crosscheck)
install -d -m 755 /opt/qoqoro-solve /opt/qoqoro-solve/solver
cp -r ../public/solver/. /opt/qoqoro-solve/solver/
install -m 644 scripts/web_backend.mjs /opt/qoqoro-solve/web_backend.mjs
chmod -R a+rX /opt/qoqoro-solve
echo "web backend: /opt/qoqoro-solve"
install -m 755 bin/cli-anything-qoqoro-solve /usr/local/bin/cli-anything-qoqoro-solve && ln -sf cli-anything-qoqoro-solve /usr/local/bin/qsolve
echo "installed: /usr/local/bin/cli-anything-qoqoro-solve (qsolve)"
