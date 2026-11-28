# cli-anything-qoqoro-solve (`qsolve`)

QOQORO Solve as an agent-native CLI (Nim edition of CLI-Anything, see `/root/cli-anything-nim/HARNESS-NIM.md`).
Engine: `../nim/solve_core.nim` (+ `solve_advanced.nim`, `solve_tidy.nim`), linked in-process; `--engine web` drives the
deployed `public/solver/main.wasm` headlessly. Every answer is judged by `src/oracle.nim` (independent of the engine).

```bash
bash build.sh                                   # → bin/, and the web backend into /opt/qoqoro-solve
qsolve --json solve "x^3-6*x^2+11*x-6=0"
qsolve --json solve "x*exp(x)" --mode integral --steps --depth 2
qsolve --json export markdown parts.md "x*sin(x)" --mode integral
qsolve --json battery                           # 114-problem regression set through the oracle
python3 tests/mutation.py                       # oracle sensitivity
nim c -r tests/test_cli.nim                     # E2E tests (TEST.md)
```
