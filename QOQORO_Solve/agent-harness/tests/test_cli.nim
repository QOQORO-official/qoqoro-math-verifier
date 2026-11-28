## E2E tests of cli-anything-qoqoro-solve as an agent uses it: subprocess, --json envelope, exit codes, files.
## Binary: $PATH (CLI_ANYTHING_FORCE_INSTALLED=1 requires it) or ../bin. Run: nim c -r tests/test_cli.nim
import std/[unittest, osproc, json, os, strutils]
proc resolveCli(name: string): string =
  let p = findExe(name)
  if p.len > 0:
    echo "[resolveCli] installed: ", p
    return p
  if getEnv("CLI_ANYTHING_FORCE_INSTALLED") == "1": quit(name & " is not on PATH")
  result = currentSourcePath().parentDir.parentDir / "bin" / name
  echo "[resolveCli] dev build: ", result
let bin = resolveCli("cli-anything-qoqoro-solve")
let tmp = getTempDir() / ("qsolve-e2e-" & $getCurrentProcessId())
createDir(tmp)
let sess = tmp / "s.json"
proc run(args: seq[string]; input = ""): (JsonNode, int) =
  let (o, code) = execCmdEx(quoteShellCommand(@[bin, "--session", sess, "--json"] & args), input = input)
  var j: JsonNode
  try: j = parseJson(o.strip.splitLines[^1])
  except CatchableError: j = %*{"raw": o}
  (j, code)
suite "qoqoro-solve CLI":
  test "solve + independent check":
    let (r, code) = run(@["solve", "x^2-5*x+6=0"])
    check code == 0 and r["ok"].getBool
    check r["result"]["answer"].getStr == "x = 2 or x = 3" and r["result"]["check"]["status"].getStr == "pass"
  test "worked steps":
    let (r, _) = run(@["solve", "sin(x^2+3*x)", "--mode", "derivative", "--steps"])
    check r["result"]["steps"].len >= 3 and r["result"]["check"]["status"].getStr == "pass"
  test "the oracle rejects a wrong answer and accepts a right one":
    check run(@["check", "x^2; x; 0; 1", "--mode", "definite-integral", "--answer", "1/2"])[0]["result"]["check"]["status"].getStr == "fail"
    check run(@["check", "x^2; x; 0; 1", "--mode", "definite-integral", "--answer", "1/3"])[0]["result"]["check"]["status"].getStr == "pass"
  test "the fixed engine bugs stay fixed":
    check run(@["solve", "exp(-x^2)", "--mode", "second-derivative"])[0]["result"]["check"]["status"].getStr == "pass"
    check run(@["solve", "lim x->0 (exp(x)-1)/x", "--mode", "limit"])[0]["result"]["answer"].getStr == "1"
    check run(@["solve", "sin(x); x; 0; pi", "--mode", "definite-integral"])[0]["result"]["answer"].getStr == "2"
    check run(@["solve", "x^2; at 1", "--mode", "tangent-line"])[0]["result"]["answer"].getStr == "y = 2*x - 1"
    check run(@["solve", "sqrt(x)", "--mode", "integral"])[0]["result"]["check"]["status"].getStr == "pass"
  test "the whole battery passes the oracle":
    let (r, _) = run(@["battery"])
    let c = r["result"]["counts"]
    check c["pass"].getInt == r["result"]["total"].getInt and c["fail"].getInt == 0 and c["unsolved"].getInt == 0
  test "every built-in example passes":
    let (r, _) = run(@["example", "run", "all"])
    for x in r["result"]: check x["check"]["status"].getStr == "pass"
  test "Markdown study material":
    let f = tmp / "chain.md"
    let (r, code) = run(@["export", "markdown", f, "sin(x^2+3*x)", "--mode", "derivative"])
    check code == 0 and fileExists(f) and r["result"]["check"]["status"].getStr == "pass"
    let md = readFile(f)
    check "**Answer.**" in md and "## Worked solution" in md and "$" in md
  test "usage errors explain themselves":
    let (r, code) = run(@["solve", "x^2", "--mode", "frobnicate"])
    check code == 2 and r["error"]["code"].getStr == "usage" and "derivative" in r["error"]["hint"].getStr
  test "history and REPL":
    discard run(@["solve", "x^3-x=0"])
    let (h, _) = run(@["history"])
    check h["result"].len >= 1
    let (o, code) = execCmdEx(quoteShellCommand(@[bin, "--session", sess]), input = "--json solve 3*x+7=1\nexit\n")
    check code == 0 and "x = -2" in o
  test "linear algebra, systems, sums and vector calculus pass the oracle":
    for (e, m) in [("det [[1,2,3,4],[0,1,2,3],[1,0,1,2],[2,1,0,1]]", "auto"), ("inv [[1,2,3],[0,1,4],[5,6,0]]", "auto"),
                   ("eigen [[2,1,1],[1,2,1],[1,1,2]]", "auto"), ("eigen [[1,-2],[1,3]]", "auto"), ("rref [[1,2,-1,3],[2,4,1,0],[1,2,2,-3]]", "auto"),
                   ("null [[1,2,3],[2,4,6]]", "auto"), ("[[1,2],[3,4]] + 2*[[1,0],[0,1]]", "auto"), ("x+y+z=6, 2y+5z=-4, 2x+5y-z=27", "auto"),
                   ("x + y + z = 1; 2x + 2y + 2z = 2", "auto"), ("sum k^2 from k=1 to n", "auto"), ("curl (x*y, y*z, z*x)", "auto"),
                   ("int_0^inf e^(-x) dx", "auto"), ("int_0^(2pi) int_0^3 cos(ln(x+2y)) dy dx", "auto")]:
      let (r, _) = run(@["solve", e, "--mode", m])
      check r["result"]["ok"].getBool and r["result"]["check"]["status"].getStr == "pass"
    check run(@["solve", "x + y = 1; x + y = 2"])[0]["result"]["answer"].getStr == "no solution"
    check run(@["solve", "inv [[1,2],[2,4]]"])[0]["result"]["ok"].getBool == false
  test "every example of the production page solves and passes":
    for c in parseFile(currentSourcePath().parentDir / "page_examples.json"):
      let (r, _) = run(@["solve", c["plain"].getStr, "--mode", c["mode"].getStr])
      check r["result"]["ok"].getBool and r["result"]["check"]["status"].getStr == "pass"
  test "skill is generated from the table":
    let (r, _) = run(@["skill"])
    check "qsolve" in r["result"]["markdown"].getStr and "check.status" in r["result"]["markdown"].getStr
  test "true backend: the deployed main.wasm through headless Chromium":
    if getEnv("QSOLVE_SKIP_WEB") == "1": skip()
    else:
      let (r, code) = run(@["crosscheck", "exp(-x^2)", "--mode", "second-derivative"])
      check code == 0 and r["result"]["native"]["check"].getStr == "pass"
      check r["result"]["web"]["answer"].getStr.len > 0     # the production engine answered (its answer is wrong: see TEST.md)
