# Engine source status

This package preserves the exact current frontend and production WebAssembly solver from the deployed QOQORO Solve site.

The deployment repository retained the matrix-enabled `main.wasm` but did not retain the corresponding final `main.nim`. The included `nim/main.nim` is the latest recoverable full source revision of the detailed symbolic engine. It covers the main calculus, algebra, transforms, ODE, vector-calculus, explanation, and verification paths; the production binary additionally contains the later matrix layer.

Therefore:

- Running or publishing `public/solver` reproduces the current live app and all current features.
- Recompiling the included `nim/main.nim` reproduces the retained detailed symbolic core, but not the later matrix additions unless those are reimplemented.
- The packaged `public/solver/main.wasm` is the canonical current engine artifact.
