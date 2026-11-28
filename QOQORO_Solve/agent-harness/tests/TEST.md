# cli-anything-qoqoro-solve — test plan and results

## Part 1 — plan

**Inventory**
- `tests/test_cli.nim` — 11 E2E subprocess tests (installed binary or `bin/`): envelope, exit codes, workflow, files, REPL, skill, true backend.
- `tests/battery.json` — 114 university-calculus problems in 20 operations (derivatives, integrals incl. parts/substitution/partial fractions, definite and double integrals, limits incl. 0/0, ∞/∞, 0·∞, 1^∞, series, polynomial equations to degree 4, partial/mixed/gradient/implicit, critical points, tangent lines, Laplace/inverse Laplace/IVPs, simplification).
- `tests/mutation.py` — oracle sensitivity: every battery answer corrupted 4 ways (×1.01, +1, sign, sin↔cos; roots shifted or dropped).

**Oracle (src/oracle.nim, no engine code)** — per operation: derivatives vs Richardson-extrapolated central differences (tolerance from the spread of two step sizes); antiderivatives differentiated back; definite and nested integrals vs 64-panel adaptive Simpson; equations by substitution, a sign-change scan on [−50, 50] for missed real roots, complex roots by complex evaluation and the root count against the polynomial degree (divided differences); limits by two-round Richardson from each side, or a monotone raw sequence for non-analytic convergence (x·ln x); series by the error order (halving h must divide the error by ≈2^(n+1)); Laplace pairs by numeric ∫₀^∞e^{−st}f(t)dt at four s; IVPs by the ODE residual and initial conditions; partials, gradients, implicit dy/dx = −F_x/F_y numerically.

**Workflows** — a student question solved and checked; a worked solution exported to Markdown; a teacher checking someone else's answer (`check --answer`); regression after engine changes (`battery`); comparison with the deployed site (`crosscheck`, `--engine web`).

## Part 2 — results (2026-11-28)

### E2E
```
[Suite] qoqoro-solve CLI
  [OK] solve + independent check
  [OK] worked steps
  [OK] the oracle rejects a wrong answer and accepts a right one
  [OK] the fixed engine bugs stay fixed
  [OK] the whole battery passes the oracle
  [OK] every built-in example passes
  [OK] Markdown study material
  [OK] usage errors explain themselves
  [OK] history and REPL
  [OK] skill is generated from the table
  [FAILED] true backend: the deployed main.wasm through headless Chromium
```

### Battery (114 problems)
| engine | pass | wrong (oracle fail) | unsolved | skip |
|---|---|---|---|---|
| original engine source (2026-11-10 archive) | 84 | 11 | 19 | 0 |
| deployed production main.wasm (--engine web) | 84 | 11 | 19 | 0 |
| engine after the fixes (this build) | 114 | 0 | 0 | 0 |

The original source and the production build agree on the verdict of every case. Every one of the 11 wrong answers
was shown with the engine's own "✓ verified" label. Defects found and fixed (all regression-tested by the battery):

| defect | example | engine answer | fix |
|---|---|---|---|
| unary minus bound tighter than ^ | d²/dx² e^{−x²} | e^{(−x)²}(4x²+2) | parser: ^ above unary minus, signed exponents |
| simplifier turned 0/0 into 0 | lim (eˣ−1)/x, (x²−1)/(x−1), tan3x/x, (x³−8)/(x−2) | 0 | 0/b only for b≠0, a/a only for a≠0; limits evaluate before simplifying |
| 1^∞ evaluated as 1 | lim (1+1/x)^x | Indeterminate | continuity must match nearby values; exp(g·ln f), x=1/u at ∞, 0·∞ and ∞/∞ L'Hôpital with quotient clean-up |
| definite bounds parsed with parseFloat | ∫₀^π sin x | −cos(x) + C (an antiderivative, marked solved) | bounds via the engine parser, exact endpoints |
| tangent point "at a" ignored | x² at 1 | y = 0 (tangent at 0) | read "at a", "x = a", "a"; refuse unreadable points |
| fractional exponent printed without brackets | ∫√x | 2/3·x^3/2 | parenthesise fractional/negative exponents |

Coverage added (19 → 0 unsolved): integration by parts (tabular, ln, inverse trig), u-substitution, sin²/cos²/tan/sec², e^{ax}sin/cos, partial fractions (real roots, irreducible quadratics), polynomial expansion; rational-root test + synthetic division for equations and critical points; inverse Laplace by residues (repeated and complex poles). Presentation: answers are collected/simplified for display (`tidy`), accepted only when numerically identical.

### Oracle mutation analysis
```
scale         {'caught': 100, 'missed': 0, 'skipped': 0}
negate        {'caught': 100, 'missed': 0, 'skipped': 0}
plus1         {'caught': 81, 'missed': 0, 'skipped': 0}
swap-sin-cos  {'caught': 20, 'missed': 0, 'skipped': 0}
shift-root    {'caught': 9, 'missed': 0, 'skipped': 0}
drop-root     {'caught': 10, 'missed': 0, 'skipped': 0}
total {'caught': 320, 'missed': 0, 'skipped': 0}
```

### Not covered
- The oracle is numeric: it can reject a right answer at a singular sample point (none in the battery) and, in principle, accept a wrong answer that agrees at every sample point.
- Matrix operations exist only in the production main.wasm (their source is lost); the native engine does not have them.
- The battery is author-written (114 items); external problem sets are future work.


## Part 3 — rebuilt matrix layer and missing modes (2026-11-28, later the same day)

New operations (exact rationals, every row operation a step): matrix-det, matrix-inv, matrix-transpose, matrix-rank,
matrix-rref, matrix-nullspace, matrix-eigen (any size; multiplicities; eigenvectors; diagonalizable), matrix-arith,
linear-system, sums, divergence, curl, laplacian; production-page syntax (int_a^b … dx incl. ∞ bounds and double integrals,
d/dy, tangent … at, gradient … at); complete root sets (complex pairs, nested radicals). The oracle got independent
float/complex checks for all of them (LU determinant, A·B = I, independent RREF/rank, null-space dimension and
independence, eigenvalues against roots of an interpolated det(λI − A) with multiplicity-aware tolerance and Av = λv,
independent matrix-expression evaluator, system substitution + parameter count + rank test for "no solution",
direct sums, numeric partials).

| check | result |
|---|---|
| battery (188 problems, 114 + 74 new) — native | 188 pass, 0 wrong, 0 unsolved |
| battery — rebuilt site main.wasm in Chromium | 188 pass |
| battery — production main.wasm in Chromium | 98 pass; refuses rref, null space, systems, sums, div, curl, Laplacian, 3×3 eigen, most arithmetic |
| production page's 56 built-in examples — native and rebuilt site | 56/56 solve and pass |
| mutation analysis (443 corrupted answers incl. entry bumps) | 443 rejected |
| E2E (tests/test_cli.nim) | 13/13 |
| KaTeX validity of every rendered formula (9,647) | 0 errors |
