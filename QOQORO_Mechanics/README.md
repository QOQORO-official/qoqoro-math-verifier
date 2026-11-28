# QOQORO Mechanics

Draw a statics problem; get the worked symbolic solution. Free-body diagrams, equilibrium
equations, every algebra step in letters, then numbers, then an independent check. No animation:
motion over time stays in SimPHY Web.

Everything is Nim compiled to WebAssembly. `web/host.js` only moves HTML into the page, typesets
formulas with KaTeX and forwards events.

## Layout

- `nim/sym/` — the exact symbolic engine (its own library, no interface code):
  `poly.nim` rationals, atoms (letters, sin/cos, √) and polynomials with GCD;
  `ex.nim` exact expressions, exact trig of angles, substitution, units, LaTeX;
  `linsolve.nim` solves linear systems the way a person would and records each step.
- `nim/app/` — `model.nim` the drawing and its geometry (surfaces, blocks, beams, ropes over pulleys);
  `mech.nim` free-body diagrams, equations, friction direction and impending slip, numbers, checks;
  `examples.nim` the 12 examples; `draw.nim` SVG of the drawing, the solved forces and the FBDs;
  `ui.nim` the editor; `host.nim` the page bridge; `mechanics.nim` the WebAssembly module;
  `core.nim` the solver without the page (used by the tests).
- `nim/tests/` — `sym_test` (engine, plus 60 generated systems checked by exact substitution),
  `app_test` (25 worked problems with textbook answers), `ui_test` (the whole app against a stub page).
- `src/server.nim` — HTTPS server behind the Maintenance sign-in, same as SimPHY Web.
- `deploy/qoqoro-mechanics.service` — systemd unit (not installed until deploy).

## Build

    bash build.sh            # tests, mechanics.wasm, web/index.html (one file), bin/qoqoro-mechanics
    bash build.sh --page-only

## Deploy (only when asked)

    cp deploy/qoqoro-mechanics.service /etc/systemd/system/ && systemctl daemon-reload
    systemctl enable --now qoqoro-mechanics      # https://et-rekod.web.id:8448/maintenance/mechanics/

## Limits

Statics only (Phase 2). Exact arithmetic is 64-bit: very large all-letter systems are reported as
too complex rather than solved. Trusses, frames, shear/moment diagrams (Phase 3) and dynamics
(Phase 4) are not built yet.
