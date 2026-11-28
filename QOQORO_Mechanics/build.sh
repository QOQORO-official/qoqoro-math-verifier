#!/usr/bin/env bash
# Build QOQORO Mechanics: the Nim app to web/mechanics.wasm, the single-file page web/index.html
# (the module, KaTeX and its fonts are inlined), then the server, which embeds the page.
# Usage: bash build.sh [--page-only]   (--page-only skips the server)
set -euo pipefail
cd "$(dirname "$0")"
bash nim/build-wasm.sh
KATEX=${KATEX:-/srv/qoqoro/recent/src_code/Qoslide/public/wasm/vendor/katex}
python3 - "$KATEX" > web/.katex.css <<'PY'
import base64, re, sys, os
d = sys.argv[1]
css = open(os.path.join(d, 'katex.min.css')).read()
def font(m):
    path = os.path.join(d, m.group(1))
    return 'src:url(data:font/woff2;base64,' + base64.b64encode(open(path, 'rb').read()).decode() + ') format("woff2")'
print(re.sub(r'src:url\((fonts/[^)]+\.woff2)\) format\("woff2"\)[^;}]*', font, css))
PY
out=web/index.html
{
  echo '<title>QOQORO Mechanics</title>'
  echo '<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=IBM+Plex+Sans:wght@400;500;600;700&family=IBM+Plex+Mono:wght@400;500&display=swap">'
  echo '<style>'; cat web/.katex.css; echo '</style>'
  echo '<style>'; cat web/src/app.css; echo '</style>'
  cat web/src/shell.html
  echo '<script>'; cat "$KATEX/katex.min.js"; echo '</script>'
  printf '<script id="mechanics-wasm" type="application/octet-stream">'; base64 -w0 web/mechanics.wasm; echo '</script>'
  echo '<script>'; cat web/host.js; echo '</script>'
} > "$out"
rm -f web/.katex.css
echo "page: $(wc -c < "$out") bytes"
[ "${1:-}" = "--page-only" ] && exit 0
/opt/nim-2.0.14/bin/nim c --hints:off -d:release -d:ssl --threads:off -o:bin/qoqoro-mechanics src/server.nim
echo "server: bin/qoqoro-mechanics"
