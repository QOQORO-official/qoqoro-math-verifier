## clikit behaviour through the toy binary, as an agent sees it (subprocess, JSON envelope, exit codes, session).
import std/[unittest, osproc, json, os, strutils]
let bin = currentSourcePath().parentDir / "toy.bin"
let sess = getTempDir() / ("clikit-test-" & $getCurrentProcessId() & ".json")
proc run(args: string; input = ""): (JsonNode, int) =
  let (o, code) = execCmdEx(bin & " --session " & sess & " " & args, input = input)
  let line = o.strip.splitLines[^1]
  var j: JsonNode
  try: j = parseJson(line)
  except CatchableError: j = %*{"raw": o}
  (j, code)
suite "clikit":
  setup: removeFile(sess)
  test "envelope and mutation":
    let (r, code) = run("--json count add 3")
    check code == 0 and r["ok"].getBool and r["result"]["count"].getInt == 3
    check run("--json count show")[0]["result"]["count"].getInt == 3
  test "flags and options":
    discard run("--json count add 2")
    check run("--json count show --double")[0]["result"]["count"].getInt == 4
  test "dry run does not stick":
    discard run("--json count add 2")
    let (r, _) = run("--json --dry-run count add 5")
    check r["dry_run"].getBool and r["result"]["count"].getInt == 7
    check run("--json count show")[0]["result"]["count"].getInt == 2
  test "undo and redo":
    discard run("--json count add 1"); discard run("--json count add 1")
    discard run("--json session undo")
    check run("--json count show")[0]["result"]["count"].getInt == 1
    discard run("--json session redo")
    check run("--json count show")[0]["result"]["count"].getInt == 2
  test "errors: usage = 2 with hint, failure = 1":
    let (u, cu) = run("--json count frob")
    check cu == 2 and not u["ok"].getBool and u["error"]["code"].getStr == "usage" and "count" in u["error"]["hint"].getStr
    let (b, cb) = run("--json boom")
    check cb == 1 and b["error"]["code"].getStr == "invalid" and b["error"]["hint"].getStr == "try count add"
    let (o, co) = run("--json count show --nope")
    check co == 2 and "--double" in o["error"]["hint"].getStr
  test "schema and skill come from the table":
    let (s, _) = run("--json schema")
    var paths: seq[string]
    for cmd in s["result"]["commands"]: paths.add cmd["path"].getStr
    check "count add" in paths and "session undo" in paths
    let (k, _) = run("--json skill")
    check "## Commands" in k["result"]["markdown"].getStr and "`count add <n>`" in k["result"]["markdown"].getStr
  test "REPL runs the same commands from stdin":
    let (o, code) = execCmdEx(bin & " --session " & sess, input = "count add 4\n--json count show\nexit\n")
    check code == 0 and "\"count\":4" in o
  test "history records commands":
    discard run("--json count add 1")
    let (h, _) = run("--json session history")
    check h["result"].len >= 1 and h["result"][^1]["command"].getStr == "count add"
