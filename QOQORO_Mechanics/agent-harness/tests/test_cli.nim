## E2E tests of cli-anything-mechanics as an agent uses it. Run: nim c -r tests/test_cli.nim
import std/[unittest, osproc, json, os, strutils, xmlparser, xmltree]
proc resolveCli(name: string): string =
  let p = findExe(name)
  if p.len > 0:
    echo "[resolveCli] installed: ", p
    return p
  if getEnv("CLI_ANYTHING_FORCE_INSTALLED") == "1": quit(name & " is not on PATH")
  result = currentSourcePath().parentDir.parentDir / "bin" / name
  echo "[resolveCli] dev build: ", result
let bin = resolveCli("cli-anything-mechanics")
let tmp = getTempDir() / ("qmech-e2e-" & $getCurrentProcessId())
createDir(tmp)
let sess = tmp / "s.json"
proc run(args: seq[string]; input = ""): (JsonNode, int) =
  let (o, code) = execCmdEx(quoteShellCommand(@[bin, "--session", sess, "--json"] & args), input = input)
  var j: JsonNode
  try: j = parseJson(o.strip.splitLines[^1])
  except CatchableError: j = %*{"raw": o}
  (j, code)
proc answers(r: JsonNode): seq[string] =
  for a in r["result"]["answers"]:
    if a{"value"} != nil: result.add a["value"].getStr
suite "mechanics CLI":
  test "every textbook example matches its answer":
    let (r, _) = run(@["example", "check"])
    check r["result"]["failed"].getInt == 0 and r["result"]["passed"].getInt >= 14
  test "build a problem from scratch and solve it (block on a smooth 30 degree slope)":
    discard run(@["project", "new", "--title", "Block on a slope"])
    check run(@["element", "add", "ground", "--x", "-1", "--x2", "5.5", "--y", "0"])[0]["result"]["id"].getInt == 1
    check run(@["element", "add", "incline", "--x", "0", "--y", "0", "--w", "4", "--ang", "theta=30°"])[0]["result"]["id"].getInt == 2
    check run(@["element", "add", "block", "--on", "2", "--s", "2", "--mass", "m=5 kg"])[0]["result"]["id"].getInt == 3
    check run(@["element", "add", "pt", "--along", "2", "--s", "4.2", "--off", "0.25", "--name", "A"])[0]["result"]["id"].getInt == 4
    check run(@["element", "add", "rope", "--path", "3,4"])[0]["ok"].getBool
    let (s, _) = run(@["solve"])
    check s["result"]["solved"].getBool and s["result"]["ok"].getBool
    check answers(s) == @["42.5 N", "24.5 N"]
  test "worked steps, SVG figure (the app's renderer) and Markdown":
    let (s, _) = run(@["solve", "--steps"])
    check s["result"]["steps"].len >= 4
    let svg = tmp / "fig.svg"
    let md = tmp / "sol.md"
    check run(@["export", "markdown", md, "--figure", svg, "--classic"])[0]["result"]["solved"].getBool
    let x = loadXml(svg)
    check x.tag == "svg"
    check "class=\"force" in readFile(svg) and "## Answers" in readFile(md) and "![Figure](" in readFile(md)
  test "save then load round trip (the web app's file format)":
    let f = tmp / "scene.json"
    discard run(@["project", "save", f])
    discard run(@["session", "reset"])
    discard run(@["project", "load", f])
    check answers(run(@["solve"])[0]) == @["42.5 N", "24.5 N"]
  test "dry run and undo":
    discard run(@["--dry-run", "element", "set", "3", "--mass", "m=10 kg"])
    check run(@["element", "show", "3"])[0]["result"]["mass"]["val"].getStr == "5 kg"
    discard run(@["element", "set", "3", "--mass", "m=10 kg"])
    check answers(run(@["solve"])[0]) == @["85 N", "49 N"]
    discard run(@["session", "undo"])
    check run(@["element", "show", "3"])[0]["result"]["mass"]["val"].getStr == "5 kg"
  test "errors carry hints and exit codes":
    let (r, code) = run(@["element", "add", "rope", "--path", "3"])
    check code == 2 and r["error"]["hint"].getStr.len > 0
    let (n, c2) = run(@["element", "show", "999"])
    check c2 == 1 and n["error"]["code"].getStr == "not_found"
  test "REPL":
    let (o, code) = execCmdEx(quoteShellCommand(@[bin, "--session", sess]), input = "example load 0\n--json solve\nexit\n")
    check code == 0 and "73.2 N" in o
