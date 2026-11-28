---
name: "cli-anything-qoqoro-solve"
description: "QOQORO Solve: exact step-by-step calculus (derivatives, integrals, limits, series, equations, partial derivatives, gradients, Laplace transforms and ODEs) with an independent numeric check of every answer. Use it to run the real engine from the shell with JSON output instead of reading or reimplementing its source."
---

# cli-anything-qoqoro-solve

Use this for **calculus and algebra with worked steps**. The engine solves exactly and records every rule it applies;
then an independent numeric oracle (finite differences, adaptive quadrature, root scans, numeric Laplace integrals,
ODE residuals) judges the answer. **Only use answers whose `check.status` is `pass`.** If it is `fail`, the engine is
wrong for that input: do not publish it. If it is `skip`, say the answer is unchecked.

Write expressions in plain text: `x^2-5*x+6=0`, `sin(x^2+3*x)`, `exp(-2*t)`, `sqrt(x)`, `ln(x)`, `pi`.
Inputs with extra parts use `;`: `f; x; a; b` (definite integral), `f; y:0..1; x:0..2` (inner bound first),
`f; x,y; at 2,2` (gradient), `f; x` (partial), `f; x; y` (mixed partial), `f; n` (n-th derivative),
`F; y; x` (implicit dy/dx), `f; at 1` (tangent line), `y''+y=0,y(0)=1,y'(0)=0` (Laplace IVP).
Textbook notation works too: `int_0^pi sin(x) dx`, `int_0^inf e^(-x) dx`, `int_0^3 int_0^2 x*y dy dx`, `d/dy (x^2*y)`,
`tangent x^3 at 2`, `gradient x^2*y at (1,2)`.

**Linear algebra (exact fractions, every row operation shown):** matrices are written row by row, `[[1,2],[3,4]]`.
`det [[..]]` · `inv [[..]]` · `transpose [[..]]` · `rank [[..]]` · `rref [[..]]` · `null [[..]]` (null space) ·
`eigen [[..]]` (eigenvalues with multiplicity, eigenvectors, diagonalizable?) · arithmetic such as
`[[1,2],[3,4]] * [[5,6],[7,8]]`, `2*A - B`, `[[..]]^3`, `[[..]]^-1`, `[[..]]^T`, `det(..)`, `tr(..)`.
Letters are allowed in det, transpose, arithmetic and 2×2 inverses. **Systems:** `2x + y = 3; x + 3y = 5` (unique,
infinitely many with parameters t, s, …, or no solution). **Sums:** `sum k^2 from k=1 to n` (closed form) or `… to 10`.
**Vector calculus:** `div (P, Q, R)`, `curl (P, Q, R)` or `curl (P, Q)`, `laplacian f`.
Without `--mode` the engine guesses the operation; give `--mode` for anything ambiguous.

**Backend (the real software):** the QOQORO Solve engine (nim/solve_core.nim, the source of the web app's WebAssembly) linked into this binary; `--engine web` runs the deployed production page (main.wasm) in headless Chromium instead.

## Run

Installed as `cli-anything-qoqoro-solve` and the short alias `qsolve` (identical).

```bash
cli-anything-qoqoro-solve --json <command> [args] [--options]   # one-shot, one JSON object on stdout
cli-anything-qoqoro-solve                                    # REPL (same commands, one per line)
cli-anything-qoqoro-solve help <command>
```

Every command accepts `--json`. Success: `{"ok": true, "command": "…", "result": …}`. Failure: `{"ok": false, "error": {"code": "usage|not_found|invalid|unsolvable|backend|io|internal", "message": "…", "hint": "…"}}` with exit code 1 (2 for usage errors). Read `error.hint` and retry.

State lives in a session file (`--session PATH`, env `CLI_ANYTHING_SESSION`, default `~/.cli-anything/qoqoro-solve/session.json`). Commands that change the project save it automatically and can be undone (`session undo`); add `--dry-run` to try a change without saving. **Use one session file per task** (`--session /tmp/<task>.json`) so parallel work never mixes.

## Commands


### solve

- `solve <expression...> [--mode MODE] [--steps] [--depth N] [--engine ENGINE] [--no-check]` — Solve one problem: answer + independent check (+ --steps for the worked solution)
  - `--mode MODE`: operation (default auto); see `modes`
  - `--steps`: include the rule-by-rule steps
  - `--depth N`: with --steps: keep only N levels of sub-steps (2 is plenty for an outline; deeper trees can be large)
  - `--engine ENGINE`: native (default) or web (the deployed main.wasm)
  - `--no-check`: skip the independent check

### check

- `check <expression> [--mode MODE] [--answer TEXT]` — Judge a given answer (yours or anyone's) with the independent numeric oracle
  - `--mode MODE`: operation
  - `--answer TEXT`: the answer to judge (default: the engine's)

### modes

- `modes` — The operations the engine knows, with input formats

### example

- `example list` — The engine's built-in examples
- `example run <n-or-all>` — Solve and check one example (or all)

### battery

- `battery [--file FILE] [--only MODE] [--failures] [--engine ENGINE]` — Run the regression battery (tests/battery.json) through the engine and the oracle
  - `--file FILE`: another battery JSON file
  - `--only MODE`: only this mode
  - `--failures`: list only failing cases
  - `--engine ENGINE`: native or web

### crosscheck

- `crosscheck <expression...> [--mode MODE]` — Compare the native engine with the deployed web engine on one input
  - `--mode MODE`: operation

### export

- `export markdown <file> <expression...> [--mode MODE] [--title TEXT]` — Worked solution as Markdown + LaTeX for study material
  - `--mode MODE`: operation
  - `--title TEXT`: heading

### history

- `history [--limit N]` — Problems solved in this session (newest last)
  - `--limit N`: how many

### session

- `session status` — Session file, undo/redo depth and a short summary of the project
- `session undo` — Undo the last change to the project
- `session redo` — Redo the last undone change
- `session history [--limit N]` — The commands run in this session, newest last
  - `--limit N`: How many to show (default 20)
- `session reset` — Start over with an empty project (undo history is cleared)

### schema

- `schema` — Every command with its arguments and options, as JSON (cheap introspection)

### skill

- `skill [--write DIR]` — Print SKILL.md for this CLI (generated from the command table)
  - `--write DIR`: Also write it to DIR/SKILL.md

### help

- `help <[command]>` — List the commands, or show one command's usage

### version

- `version` — Version and backend

## Examples

```bash
# solve an equation
cli-anything-qoqoro-solve --json solve "x^2-5*x+6=0"
# derivative with every step
cli-anything-qoqoro-solve --json solve "sin(x^2+3*x)" --mode derivative --steps
# definite integral of x^2 from 0 to 1
cli-anything-qoqoro-solve --json solve "x^2; x; 0; 1" --mode definite-integral
# double integral (inner y from 1 to pi, outer x from 2 to 3)
cli-anything-qoqoro-solve --json solve "sin(x+y); y:1..pi; x:2..3" --mode multiple-integral
# Laplace initial value problem
cli-anything-qoqoro-solve --json solve "y''+y=0,y(0)=1,y'(0)=0" --mode laplace-ode
# study material: worked solution as Markdown
cli-anything-qoqoro-solve --json export markdown chain.md "sin(x^2+3*x)" --mode derivative
# run the regression battery
cli-anything-qoqoro-solve --json battery
```

## Notes for agents

- Always use --json. Copy `answer` exactly; never re-derive it yourself.
- `check.status`: pass = confirmed numerically; fail = the engine is wrong here (report it, do not use it); skip = not checkable.
- `ok: false` means the engine has no exact method for that input (it says which); rephrase (e.g. expand, split the integral) or report it as unsupported.
- `--steps --depth 2` returns the outline of the worked solution (title, rule, before → after, explanation); full trees can be very long, so for study material prefer `export markdown FILE …` and read the file.
- `battery` re-runs the regression set and lists failures — run it after engine changes.
- `--engine web` uses the deployed site (slower, ~1 s per batch; has matrix operations the native build lacks).
