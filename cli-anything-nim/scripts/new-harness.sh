#!/usr/bin/env bash
# Scaffold a Nim CLI-Anything harness: new-harness.sh <name> <software-dir>
set -euo pipefail
name=$1; dir=$2/agent-harness
mkdir -p "$dir"/{src,tests,scripts,skills}
cat > "$dir/src/cli_anything_${name//-/_}.nim" <<NIM
## cli-anything-$name — see /root/cli-anything-nim/HARNESS-NIM.md
import cli_anything_nim/clikit
# import ../../<engine>          # the real engine, in-process

proc buildApp(): App =
  let app = App(name: "$name", version: "0.1.0", about: "TODO: one sentence.", backend: "TODO: what really computes")
  app.newProject = proc (): JsonNode = %*{}
  app.commands.add Command(path: "project info", help: "What is in the session",
    run: proc (c: Ctx): JsonNode = c.project.copy)
  app.addBuiltins()
  app

when isMainModule:
  quit buildApp().runMain()
NIM
cat > "$dir/build.sh" <<SH
#!/usr/bin/env bash
set -euo pipefail
cd "\$(dirname "\$0")"
mkdir -p bin .build
/opt/nim-2.0.14/bin/nim c --hints:off -d:release --path:/root/cli-anything-nim/src --nimcache:.build/cli -o:bin/cli-anything-$name src/cli_anything_${name//-/_}.nim
SH
chmod 755 "$dir/build.sh"
printf '# Test plan (TEST.md part 1)\n\n## Inventory\n\n## Workflows\n\n## Oracle\n\n# Results (part 2)\n' > "$dir/tests/TEST.md"
echo "scaffolded $dir"
