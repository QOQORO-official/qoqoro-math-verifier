# cli-anything-mechanics (`qmech`)

QOQORO Mechanics as an agent-native CLI (Nim edition of CLI-Anything, see `/root/cli-anything-nim/HARNESS-NIM.md`).
The solver and the SVG renderer are the app's own (`../nim/app/core`, `../nim/app/draw`) linked in-process.

```bash
bash build.sh                      # → bin/cli-anything-mechanics
qmech --json example list          # textbook problems
qmech --json example load 1 && qmech --json solve --steps
qmech --json export markdown sol.md --figure fig.svg --classic
nim c -r tests/test_cli.nim        # E2E tests (TEST.md)
```
Skill: `skills/cli-anything-mechanics/SKILL.md` (generated: `qmech skill --write skills/cli-anything-mechanics`).
