# QOQORO Solve

Browser-based symbolic mathematics with rendered math input, a scientific keyboard, detailed teaching steps, matrix operations, and a WebAssembly calculation engine.

## Run locally

The simplest preview serves the production-ready static app:

```bash
python3 -m http.server 8000 --directory public/solver
```

Then open `http://localhost:8000`.

## GitHub Pages

This archive includes `.github/workflows/pages.yml`. Push the extracted files to a GitHub repository, enable **Settings → Pages → Source: GitHub Actions**, and push to `main`. The workflow publishes `public/solver`.

## Project layout

- `public/solver/index.html` — current QOQORO interface, math editor bridge, keyboard, examples, rendering, and detailed-result presentation.
- `public/solver/assets/app.js` — browser/WASM runtime bridge.
- `public/solver/main.wasm` — current matrix-enabled production solver used by the live demo.
- `nim/main.nim` — retained full Nim symbolic-engine source from the detailed-derivation build.
- `scripts/nim-syntax-check.cjs` — Nim-to-C compilation helper for the bindweb toolchain.
- `scripts/link-wasm-local.mjs` — C-to-WebAssembly linker and artifact sanitizer.
- `app/`, `worker/`, `vite.config.ts` — optional Vinext/Cloudflare wrapper used by the hosted build.

## Full wrapper build

Requires Node.js 22.13 or newer:

```bash
npm ci
npm test
```

The static app in `public/solver` does not require this wrapper build to run.

## Engine rebuild note

The deployed matrix-enabled binary is included verbatim. The retained Nim source predates the final matrix extension because that final source file was not stored in the deployment repository; see `ENGINE_SOURCE_STATUS.md`. The downloadable app itself includes and runs the complete current solver.

## Revisions packaged

- Live app revision: `a45cf59d10f1e4739d052bc4492fe1318e5a4b19`
- Retained Nim engine revision: `98e44346234db522b97520367c94989f7ebe6ba4`
