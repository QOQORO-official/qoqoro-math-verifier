---
name: cli-anything-nim
description: "Build an agent-native CLI for a piece of software in Nim (the Nim edition of HKUDS CLI-Anything): one static binary with --json on every command, REPL, locked sessions with undo/auto-save, schema and a generated SKILL.md; for math/physics engines also an independent oracle. Use when asked to make software usable by agents from the shell, especially Nim/WebAssembly apps."
---

# CLI-Anything for Nim

1. Read `/root/cli-anything-nim/HARNESS-NIM.md` (the SOP) before starting; the Python original is at
   `/srv/qoqoro/recent/src_code/cli-anything-ref/CLI-Anything/cli-anything-plugin/HARNESS.md`.
2. Scaffold: `bash /root/cli-anything-nim/scripts/new-harness.sh <name> <software-dir>`.
3. Library: `/root/cli-anything-nim/src/cli_anything_nim/clikit.nim` (`App`, `Command`, `opt`, `flag`, `fail`,
   `c.project`/`c.setProject`, `addBuiltins`, `runMain`) and `replskin.nim`. Build with `--path:/root/cli-anything-nim/src`.
4. Worked examples to copy from: `/root/QOQORO_Mechanics/agent-harness` (in-process engine + its SVG renderer) and
   `/root/QOQORO_Solve/agent-harness` (in-process engine, headless production backend, independent oracle, battery,
   mutation test).
5. Finish with tests (`tests/test_cli.nim`, TEST.md), `bin/cli-anything-<name> skill --write skills/cli-anything-<name>`,
   install to `/usr/local/bin` (+ alias).
