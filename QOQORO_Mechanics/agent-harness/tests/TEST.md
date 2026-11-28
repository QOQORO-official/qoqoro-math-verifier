# cli-anything-mechanics — test plan and results

## Part 1 — plan
- `tests/test_cli.nim` — 7 E2E subprocess tests: the textbook set through `example check`, a problem built from scratch
  with `element add` and solved, worked steps + the app's own SVG renderer (parsed as XML) + Markdown, save→load
  round trip in the web app's file format, `--dry-run` and undo, errors with hints and exit codes, the REPL.
- Engine truth: `example check` (14 examples with textbook answers) and the engine's own suites (nim/tests: symbolic
  engine with 60 generated systems checked by exact substitution; 28 worked problems).
- The engine verifies every answer by exact rational substitution into the equilibrium equations (plus an
  independent moment check where it applies), so the harness reports `verdict` rather than a numeric oracle.

## Part 2 — results (2026-11-28)
```
[Suite] mechanics CLI
  [OK] every textbook example matches its answer
  [OK] build a problem from scratch and solve it (block on a smooth 30 degree slope)
  [OK] worked steps, SVG figure (the app's renderer) and Markdown
  [OK] save then load round trip (the web app's file format)
  [OK] dry run and undo
  [OK] errors carry hints and exit codes
  [OK] REPL
```
Engine suites: `ok   Mass found from a known pin reaction: m=5.002 T₁=61.333 T₂=49.067
ok   one value short: suggests T_{1}, T_{2}, A_{x}, m
problem set: all 28 problems solved and verified`

Not covered: dynamics (out of scope of the engine), trusses/frames; the LLM's translation of a word problem into a
scene is not checkable by the engine (it solves the scene it is given) — see the paper's limitations.
