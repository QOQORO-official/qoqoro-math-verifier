# cli-anything-nim

The Nim edition of [CLI-Anything](https://github.com/HKUDS/CLI-Anything): a tiny library (`src/cli_anything_nim/clikit.nim`,
`replskin.nim`) and an SOP (`HARNESS-NIM.md`) for turning software into **agent-native command-line tools** — one
static binary per app, `--json` on every command, a REPL by default, locked sessions with undo/redo and auto-save,
`schema` for introspection and a SKILL.md generated from the command table.

Harnesses built with it:

| CLI | Alias | Software | Source |
|---|---|---|---|
| `cli-anything-mechanics` | `qmech` | QOQORO Mechanics (exact symbolic statics) | `/root/QOQORO_Mechanics/agent-harness` |
| `cli-anything-qoqoro-solve` | `qsolve` | QOQORO Solve (step-by-step calculus) + independent oracle | `/root/QOQORO_Solve/agent-harness` |

Build a harness: `nim c -d:release --path:/root/cli-anything-nim/src src/cli_anything_<name>.nim`.
Run the kit's own tests: `bash tests/run.sh`.
Start a new harness: `bash scripts/new-harness.sh <name> <dir>`, then follow HARNESS-NIM.md.
