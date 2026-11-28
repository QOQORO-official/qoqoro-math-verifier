# CLI-Anything for Nim — Agent Harness SOP (Nim edition)

This is the Nim edition of [HKUDS/CLI-Anything](https://github.com/HKUDS/CLI-Anything)'s `HARNESS.md`
(reference copy: `/srv/qoqoro/recent/src_code/cli-anything-ref/CLI-Anything/cli-anything-plugin/HARNESS.md`).
The goal is the same — let AI agents operate software built for humans through a structured, stateful CLI —
but the harness is a **single native Nim binary** built on `clikit` (this repository), and it adds two rules
that matter for mathematical software: **call the engine in-process when the software is Nim**, and
**judge every result with an independent oracle**.

Use this SOP for Nim software (including Nim compiled to WebAssembly) and for any software where a
dependency-free static binary is preferable to a Python package.

## What changes from the Python harness

| Python CLI-Anything | Nim edition | Why |
|---|---|---|
| Click command groups | `clikit.Command` table (`path`, `args`, `opts`, `mutates`, `run`) | one table drives dispatch, help, `schema` and SKILL.md |
| `repl_skin.py` | `cli_anything_nim/replskin.nim` | same banner/✓✗⚠●/table/progress look; colour only on a TTY, never with `NO_COLOR` |
| `skill_generator.py` + Jinja template | built-in `skill` command | SKILL.md is generated from the live command table, so it cannot drift |
| `--json` per command | global `--json`, one envelope: `{"ok","command","result"}` / `{"ok":false,"error":{code,message,hint}}` | agents parse one shape; exit 1 = failure, 2 = usage error |
| JSON session + `_locked_save_json` | built-in session: exclusive `flock` for the whole command, atomic rename, undo/redo, history | concurrent agent calls cannot corrupt state |
| auto-save + `--dry-run` guide | built in: `mutates: true` commands snapshot for undo and auto-save; `--dry-run` never sticks, even in the REPL | |
| PyPI namespace package | static binary + symlink alias in `/usr/local/bin`; `nimble` optional | no interpreter, starts in milliseconds |
| `subprocess` to the real app | **in-process engine** when the software is Nim; subprocess/headless backend for deployed artifacts | the harness runs the same source the product compiles |

## Phases

### Phase 0 — Source acquisition
Local path or Git URL. Record the commit (or archive date) in `<SOFTWARE>.md`.

### Phase 1 — Codebase analysis
1. **Find the engine/UI split.** Nim apps usually `include` host/UI files around a core. Locate the pure core
   (no DOM, no host imports). If the core and UI live in one file, *split them* with an `include` so the product
   still compiles byte-for-byte the same code (e.g. `main.nim` → `include solve_core`).
2. **Map GUI actions to core calls** (tool → `add El(...)`, button → `solveMath(raw, mode)`).
3. **Data model:** what the Save/Open format is (reuse it as the session's project).
4. **Deployed artifacts:** is the live product built from this source? If not (e.g. a production `.wasm` whose
   final source was lost), plan a second backend that drives the artifact, and a `crosscheck` command.

### Phase 2 — CLI design
* Command groups by domain (`project`, `element`, `example`, `solve`, `export`, …) plus the built-ins
  (`session status|undo|redo|history|reset`, `schema`, `skill`, `help`, `version`, REPL).
* Mark every state-changing command `mutates: true`.
* Inputs an LLM can write: short plain strings (`m=5 kg`, `x^2; x; 0; 1`), ids returned by the previous command,
  or a whole project as JSON (`project load FILE|-`).
* Outputs: JSON results with exact values *and* human text; never print partial JSON.

### Phase 3 — Implementation
```
<software>/agent-harness/
├── <SOFTWARE>.md               # analysis + SOP for this software
├── build.sh                    # nim c ... --path:<kit>/src -o:bin/cli-anything-<software>
├── src/cli_anything_<software>.nim   # buildApp(): App, then quit buildApp().runMain()
├── src/oracle.nim              # (math/physics) independent checker — no imports from the engine
├── scripts/                    # artifact backends (e.g. headless browser driver)
├── skills/cli-anything-<software>/SKILL.md   # generated: bin/cli-anything-<software> skill --write …
└── tests/
    ├── TEST.md                 # plan first, results appended
    ├── test_cli.nim            # subprocess E2E tests against the built/installed binary
    └── battery.json            # (math) regression cases
```
Minimal app:
```nim
import cli_anything_nim/clikit
import ../../nim/core            # the real engine, in-process

proc buildApp(): App =
  let app = App(name: "<software>", version: "1.0.0", about: "…", backend: "…")
  app.newProject = proc (): JsonNode = %*{}
  app.commands.add Command(path: "project new", help: "…", mutates: true,
    opts: @[opt("title", "problem title", "TEXT")],
    run: proc (c: Ctx): JsonNode =
      c.setProject(%*{"title": c.get("title")})
      %*{"title": c.get("title")})
  app.addBuiltins()
  app
quit buildApp().runMain()
```
Rules: `fail(code, message, hint)` for every error an agent can fix (the hint says how);
`c.project` / `c.setProject` for state; `c.remember` for non-undoable memos.

### Phase 4 — Test plan (TEST.md part 1), before writing tests
Unit/E2E inventory, realistic workflows (what a student/teacher/agent would do), and — for mathematical
engines — the **oracle plan**: what each operation is checked against.

### Phase 5 — Tests
1. **E2E subprocess tests** (`tests/test_cli.nim`) run the binary like an agent: `--json`, exit codes, the
   envelope, a multi-step workflow, `--dry-run`, undo, errors with hints, REPL piping, exported files validated
   (SVG parses as XML, Markdown contains the answer…). Resolve the binary from `PATH` (`CLI_ANYTHING_FORCE_INSTALLED=1`
   requires it) or fall back to `bin/`.
2. **Truth tests**: the engine's own known-answer set (`example check`), and a **battery** judged by the oracle.
3. **Oracle sensitivity**: mutate correct answers (scale, sign, +1, swapped functions, dropped roots) and require the
   oracle to reject them (`tests/mutation.py`). An oracle that passes everything is worthless.
4. **Artifact cross-check** when a deployed build differs from the source (`--engine web`, `crosscheck`).

### Phase 6 — Test documentation (TEST.md part 2)
Append the actual outputs (counts, failures, mutation scores) and what is *not* covered.

### Phase 6.5 — SKILL.md
`bin/cli-anything-<software> skill --write skills/cli-anything-<software>` — generated from the table, with the
backend, the JSON envelope, session semantics, every command and option, examples and agent notes. Install copies
where agents look: Claude Code (`$CLAUDE_CONFIG_DIR/skills/`), NanoClaude (`~/.nano_claude/skills/<alias>/`).

### Phase 7 — Install
`install -m 755 bin/cli-anything-<software> /usr/local/bin/` and a short alias symlink. No runtime dependencies
except those of artifact backends (node + a browser for headless WebAssembly).

## Principles (in addition to the Python harness's)

* **The real engine, in-process.** For Nim software, import/include the engine source: the CLI computes exactly
  what the product computes. Never reimplement the math in the harness.
* **Independent judgement.** An engine's self-verification is not evidence. Mathematical harnesses ship an oracle
  that shares no code with the engine and say, per answer, `pass | fail | skip` with the comparison made.
  Agents must only publish `pass` results.
* **Fail loudly with a hint**: `{"code":"unsolvable","message":"…","hint":"give a value to one of: …"}`.
* **Determinism**: same input, same output; sessions are files the agent names (`--session`), one per task.
* **Cheap introspection**: `schema`, `session status`, `example list`, `element list` cost a few hundred tokens.
* **Truthful previews**: exported figures come from the product's own renderer (e.g. `draw.nim`), not a re-drawing.
