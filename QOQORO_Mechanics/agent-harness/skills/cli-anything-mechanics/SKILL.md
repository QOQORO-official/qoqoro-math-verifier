---
name: "cli-anything-mechanics"
description: "QOQORO Mechanics: exact symbolic statics (blocks, slopes, friction, ropes, pulleys, springs, beams, supports, loads) with worked, verified solutions. Use it to run the real engine from the shell with JSON output instead of reading or reimplementing its source."
---

# cli-anything-mechanics

Use this to solve **statics** problems exactly and to produce worked solutions for study material. You describe the
problem as a scene (surfaces, bodies, ropes, supports, loads); the solver draws free-body diagrams, writes the
equilibrium equations, solves them **in letters first, then numbers**, and checks every answer by substitution.
Never compute the answers yourself: build the scene, run `solve`, and copy the engine's results.

Coordinates are metres with y up. Angles are degrees counter-clockwise from +x (so a force at "-90°" points down).
Quantities are `letter=value` with a unit (`m=5 kg`, `W=100 N`, `P=12 kN`, `w=2 kN/m`, `theta=30°`, `mu=0.3`),
a letter only (kept symbolic), or `?` for the thing to find (`P=?`, `mu=?`). Rope tensions are found automatically.

Fastest start: `example list`, `example load N`, `element list`, then change values with `element set`.
For a new problem write the scene as JSON (the format of `project json`) and `project load FILE`, or add elements
one by one; every `element add` returns the new element's `id` for the next command.

**Backend (the real software):** the QOQORO Mechanics solver itself (nim/app/core: exact rational arithmetic, symbolic linear systems, answers checked by substitution) linked into this binary, plus its own SVG renderer (nim/app/draw) — the same source the web app compiles to WebAssembly.

## Run

Installed as `cli-anything-mechanics` and the short alias `qmech` (identical).

```bash
cli-anything-mechanics --json <command> [args] [--options]   # one-shot, one JSON object on stdout
cli-anything-mechanics                                    # REPL (same commands, one per line)
cli-anything-mechanics help <command>
```

Every command accepts `--json`. Success: `{"ok": true, "command": "…", "result": …}`. Failure: `{"ok": false, "error": {"code": "usage|not_found|invalid|unsolvable|backend|io|internal", "message": "…", "hint": "…"}}` with exit code 1 (2 for usage errors). Read `error.hint` and retry.

State lives in a session file (`--session PATH`, env `CLI_ANYTHING_SESSION`, default `~/.cli-anything/mechanics/session.json`). Commands that change the project save it automatically and can be undone (`session undo`); add `--dry-run` to try a change without saving. **Use one session file per task** (`--session /tmp/<task>.json`) so parallel work never mixes.

## Commands


### project

- `project new [--title TEXT] [--g M/S2]` — Start a new empty problem *(changes the project)*
  - `--title TEXT`: problem title
  - `--g M/S2`: gravity (default 9.81)
- `project load <file>` — Load a scene from a JSON file (the web app's Save format), or - for stdin *(changes the project)*
- `project save <file>` — Write the scene as JSON (opens in the web app with Open)
- `project json` — Print the scene JSON (the format project load accepts)
- `project info` — Title, g, element counts and whether it solves
- `project set [--title TEXT] [--g M/S2]` — Change the title or g *(changes the project)*
  - `--title TEXT`: problem title
  - `--g M/S2`: gravity

### example

- `example list` — The built-in textbook problems (each has a known answer)
- `example load <n-or-title>` — Load an example by number or title words *(changes the project)*
- `example check` — Solve every example and compare with its textbook answer (regression test of the engine)

### element

- `element kinds` — Every element kind and the options it uses
- `element list [--kind KIND]` — The elements of the scene with their ids
  - `--kind KIND`: only this kind
- `element show <id>` — One element
- `element add <kind> [--x M] [--y M] [--x2 M] [--y2 M] [--w M] [--h M] [--s M] [--s2 M] [--off M] [--on ID] [--along ID] [--path ID,ID,...] [--name TEXT] [--mass Q] [--ang Q] [--mu Q] [--mag Q] [--mag2 Q] [--len Q] [--pos Q] [--rough] [--smooth] [--flip] [--fixed] [--axle]` — Add an element; returns it with its new id *(changes the project)*
  Kinds: ground, wall, ceiling, incline, block, knot, pulley, beam, pt, pin, roller, fixed, rope, spring, force, couple, load. Run `element kinds` for what each one needs.
  - `--x M`: x position (m)
  - `--y M`: y position (m)
  - `--x2 M`: second x (m)
  - `--y2 M`: second y (m)
  - `--w M`: width / base width / pulley radius (m)
  - `--h M`: height (m)
  - `--s M`: distance along the body it sits on (m)
  - `--s2 M`: end of a distributed load (m)
  - `--off M`: with --along: height above the surface (m)
  - `--on ID`: the body/surface/beam it belongs to
  - `--along ID`: place a point along this surface
  - `--path ID,ID,...`: rope/spring nodes, comma separated
  - `--name TEXT`: label (points: one letter; beams: two)
  - `--mass Q`: mass or weight, e.g. "m=5 kg", "W=100 N"
  - `--ang Q`: angle, e.g. "theta=30°" or "-90°"
  - `--mu Q`: friction coefficient, e.g. "mu=0.3" or "mu=?"
  - `--mag Q`: magnitude: "P=12 kN", "T=?", "k=200 N/m"
  - `--mag2 Q`: far-end intensity of a linear load
  - `--len Q`: length letter/value (beams)
  - `--pos Q`: position letter (loads on beams)
  - `--rough`: surface has friction (give --mu)
  - `--smooth`: surface has no friction
  - `--flip`: mirror / clockwise
  - `--fixed`: pulley is fixed (not movable)
  - `--axle`: rope hooks onto the pulley's axle
- `element set <id> [--x M] [--y M] [--x2 M] [--y2 M] [--w M] [--h M] [--s M] [--s2 M] [--off M] [--on ID] [--along ID] [--path ID,ID,...] [--name TEXT] [--mass Q] [--ang Q] [--mu Q] [--mag Q] [--mag2 Q] [--len Q] [--pos Q] [--rough] [--smooth] [--flip] [--fixed] [--axle]` — Change an element's options *(changes the project)*
  - `--x M`: x position (m)
  - `--y M`: y position (m)
  - `--x2 M`: second x (m)
  - `--y2 M`: second y (m)
  - `--w M`: width / base width / pulley radius (m)
  - `--h M`: height (m)
  - `--s M`: distance along the body it sits on (m)
  - `--s2 M`: end of a distributed load (m)
  - `--off M`: with --along: height above the surface (m)
  - `--on ID`: the body/surface/beam it belongs to
  - `--along ID`: place a point along this surface
  - `--path ID,ID,...`: rope/spring nodes, comma separated
  - `--name TEXT`: label (points: one letter; beams: two)
  - `--mass Q`: mass or weight, e.g. "m=5 kg", "W=100 N"
  - `--ang Q`: angle, e.g. "theta=30°" or "-90°"
  - `--mu Q`: friction coefficient, e.g. "mu=0.3" or "mu=?"
  - `--mag Q`: magnitude: "P=12 kN", "T=?", "k=200 N/m"
  - `--mag2 Q`: far-end intensity of a linear load
  - `--len Q`: length letter/value (beams)
  - `--pos Q`: position letter (loads on beams)
  - `--rough`: surface has friction (give --mu)
  - `--smooth`: surface has no friction
  - `--flip`: mirror / clockwise
  - `--fixed`: pulley is fixed (not movable)
  - `--axle`: rope hooks onto the pulley's axle
- `element remove <id>` — Remove an element (and ropes/supports/loads that depend on it) *(changes the project)*

### solve

- `solve [--steps]` — Solve the scene: answers (exact formula + number), verdict; --steps for the worked solution
  - `--steps`: include every step (free-body diagrams, equations, elimination, numbers, check)
- `solve forces` — Every force on every body with its solved value (SI) and direction

### export

- `export svg <file> [--classic] [--no-forces] [--width PX] [--height PX]` — The drawing with the solved forces as SVG (the web app's renderer)
  - `--classic`: black-and-white textbook style (Computer Modern)
  - `--no-forces`: drawing only
  - `--width PX`: pixels (default 900)
  - `--height PX`: pixels (default 620)
- `export markdown <file> [--figure SVG-FILE] [--classic]` — Worked solution as Markdown with LaTeX ($…$), ready for study material
  - `--figure SVG-FILE`: also write the figure as SVG here and link it
  - `--classic`: black-and-white figure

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
# see the built-in textbook problems
cli-anything-mechanics --json example list
# load one and solve it with the worked steps
cli-anything-mechanics --json example load 1 && cli-anything-mechanics --json solve --steps
# block of 5 kg on a smooth 30° slope, held by a rope parallel to the slope
cli-anything-mechanics --json project new --title "Block on a slope"
# …the surfaces
cli-anything-mechanics --json element add ground --x -1 --x2 5.5 --y 0  &&  cli-anything-mechanics --json element add incline --x 0 --y 0 --w 4 --ang "theta=30°"
# …the block on the incline (id 2) and an anchor up the slope
cli-anything-mechanics --json element add block --on 2 --s 2 --mass "m=5 kg"  &&  cli-anything-mechanics --json element add pt --along 2 --s 4.2 --off 0.25 --name A
# …the rope from the block (id 3) to the anchor (id 4), then solve
cli-anything-mechanics --json element add rope --path 3,4 && cli-anything-mechanics --json solve
# worked solution as Markdown + the figure as SVG (black-and-white textbook style)
cli-anything-mechanics --json export markdown sol.md --figure fig.svg --classic
```

## Notes for agents

- Always pass --json and read `result`; on failure read `error.hint` (e.g. which value to give) and fix the scene.
- `solve` → answers with exact formulas (`tex`) and numbers (`value`); `solve --steps` adds the full worked solution; `export markdown` writes study material.
- If `solve` says not solvable, `result.give_a_value_to_one_of` lists the unknowns to fix — give one of them a value with `element set ID --mass/--mag/...`.
- Order of building: surfaces first (ground/incline/wall/ceiling), then bodies (block/knot/pulley/beam), then ropes (--path through node ids), supports, loads, forces.
- Check the scene with `element list` (each node shows its position `at`) before solving; `example load` gives working templates for every kind.
- `--dry-run` tries a change without saving it; `session undo` reverts the last change.
