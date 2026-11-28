## cli-anything-qoqoro-solve (alias: qsolve) — QOQORO Solve as an agent-native CLI.
## Backends: `native` = the engine source (nim/solve_core.nim, the same code main.nim compiles to WebAssembly)
## linked into this binary; `web` = the deployed production page (public/solver/main.wasm, which also has the
## matrix layer) driven headlessly through its #mf/#mode/#go-btn/#output contract. Every answer is then judged by
## an independent numeric oracle (src/oracle.nim) that shares no code with the engine.

import std/[os, osproc, json, strutils, sequtils, tables, times, math, algorithm]
import cli_anything_nim/clikit
import oracle
from std/posix import getuid
include ../../nim/solve_core

const Version = "1.0.0"
let harnessDir = currentSourcePath().parentDir.parentDir

# ── running the engine

proc countSteps(steps: seq[Step]): int

proc stepJson(s: Step; depth = 1; maxDepth = 99): JsonNode =
  result = %*{"title": s.title, "rule": s.rule, "before": s.before, "after": s.after, "explanation": s.explanation}
  if s.children.len > 0:
    if depth >= maxDepth:
      result["hidden_substeps"] = %countSteps(s.children)
    else:
      result["steps"] = newJArray()
      for k in s.children: result["steps"].add stepJson(k, depth + 1, maxDepth)

proc countSteps(steps: seq[Step]): int =
  for s in steps: result += 1 + countSteps(s.children)

proc webSolve(items: seq[(string, string)]): seq[JsonNode] =
  ## the production page in headless Chromium (scripts/web_backend.mjs); one browser for the whole batch
  let home = getEnv("QSOLVE_WEB_HOME", "/opt/qoqoro-solve")      # readable by the browser user (build.sh installs it)
  let script = home / "web_backend.mjs"
  if not fileExists(script): fail("backend", "web backend missing: " & script, "run agent-harness/build.sh (it installs the production page there)")
  var req = newJArray()
  for (e, m) in items: req.add %*{"expr": e, "mode": m}
  let tmp = getTempDir() / ("qsolve-web-" & $getCurrentProcessId() & ".json")
  writeFile(tmp, $req)
  setFilePermissions(tmp, {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead})
  var cmd = "env SOLVER_DIR=" & quoteShell(home / "solver" & "/") & " node " & quoteShell(script) & " " & quoteShell(tmp)
  if getEnv("USER") == "root" or getuid() == 0:
    # Chromium will not run as root here; run the browser as the service user
    # Chromium needs a group/world-readable profile: run under umask 022 whatever the caller's umask is
    cmd = "/usr/sbin/runuser -u " & getEnv("QSOLVE_WEB_USER", "qoqoro") & " -- sh -c " & quoteShell("umask 022; exec env HOME=/tmp/nft/q TMPDIR=/tmp/nft/q " & cmd)
  else:
    cmd = "sh -c " & quoteShell("umask 022; exec " & cmd)
  let (output, code) = execCmdEx(cmd)
  removeFile(tmp)
  if code != 0: fail("backend", "the web backend failed (exit " & $code & "): " & output.strip.splitLines[^1], "needs node, playwright-core and /usr/bin/chromium")
  let line = output.strip.splitLines[^1]
  try:
    for x in parseJson(line): result.add x
  except CatchableError: fail("backend", "unexpected web backend output: " & line[0 ..< min(200, line.len)])

proc canonical(expr, op: string): string =
  ## the problem in the engine's own syntax (int_a^b … dx, d/dy, tangent … at …, gradient … at …), for the checker
  compatRewrite(expr, op)[0]

proc runOne(expr, mode, engine: string; withSteps, withCheck: bool; maxDepth = 99): JsonNode =
  var r: JsonNode
  if engine == "web":
    let w = webSolve(@[(expr, mode)])[0]
    r = %*{"engine": "web", "ok": w{"ok"}.getBool, "operation": (if w{"operation"}.getStr.len > 0 and w{"operation"}.getStr != "auto": w{"operation"}.getStr else: mode), "input": expr,
           "normalized": "", "answer": w{"answer"}.getStr, "engine_verification": w{"verification"}.getStr, "text": w{"text"}.getStr}
  else:
    let res = solveMath(expr, mode)
    r = %*{"engine": "native", "ok": res.ok, "operation": res.operation, "input": expr, "normalized": res.normalized,
           "answer": res.answer, "engine_verification": res.verification, "step_count": countSteps(res.steps)}
    if withSteps:
      r["steps"] = newJArray()
      for s in res.steps: r["steps"].add stepJson(s, 1, maxDepth)
  if withCheck:
    r["check"] = if r["ok"].getBool: checkAnswer(r["operation"].getStr, canonical(expr, r["operation"].getStr), r["answer"].getStr).toJson
                 else: %*{"status": "skip", "detail": "the engine gave no answer", "max_error": nil, "samples": 0}
  r

# ── Markdown study material

proc mathTex(text: string): string =
  ## a step field as Markdown math: LaTeX passes through; plain text becomes the engine's own LaTeX only when it
  ## reads back unchanged (the engine's parser is permissive, so a parse alone proves nothing); anything else is code
  let t = text.strip
  if t.len == 0: return ""
  if t.contains('\\') or t.contains('{'): return "$" & t & "$"
  try:
    let n = parseNode(t)
    if n != nil and toPlain(n).replace(" ", "") == t.replace(" ", ""):
      let shown = tidyText(t)                 # same value, textbook form (numerically checked inside tidyText)
      return "$" & toLatex(parseNode(shown)) & "$"
  except CatchableError: discard
  "`" & t & "`"

proc stepMd(s: Step; num: string; depth: int): string =
  result = (if depth == 0: "### " else: "**") & num & (if depth == 0: ". " else: " ") & s.title & (if depth == 0: "\n\n" else: "**\n\n")
  if s.rule.len > 0: result.add "*" & s.rule & "*\n\n"
  if s.before.len > 0 and s.after.len > 0:
    result.add mathTex(s.before) & " $\\;\\Rightarrow\\;$ " & mathTex(s.after) & "\n\n"
  elif s.after.len > 0: result.add mathTex(s.after) & "\n\n"
  elif s.before.len > 0: result.add mathTex(s.before) & "\n\n"
  if s.explanation.len > 0: result.add s.explanation & "\n\n"
  for i, k in s.children: result.add stepMd(k, num & "." & $(i + 1), depth + 1)

proc markdownFor(expr, mode: string; title = ""): (string, JsonNode) =
  let res = solveMath(expr, mode)
  let chk = if res.ok: checkAnswer(res.operation, canonical(expr, res.operation), res.answer) else: Verdict(status: "skip", detail: "no answer")
  var md = "# " & (if title.len > 0: title else: res.operation.capitalizeAscii & ": " & expr) & "\n\n"
  md.add "**Problem.** `" & expr & "` (" & res.operation & ")\n\n"
  if not res.ok:
    md.add "> The engine could not solve this exactly: " & res.answer & "\n"
    return (md, %*{"ok": false, "check": chk.toJson})
  md.add "**Answer.** " & mathTex(res.answer.replace(" + C", "")) & (if res.answer.endsWith("+ C"): " $+\\,C$" else: "") &
         "  \n<sub>engine: " & res.verification & " · independent check: " & chk.status & " (" & chk.detail & ")</sub>\n\n"
  md.add "## Worked solution\n\n"
  for i, s in res.steps: md.add stepMd(s, $(i + 1), 0)
  (md, %*{"ok": true, "answer": res.answer, "check": chk.toJson, "steps": countSteps(res.steps)})

# ── the regression battery

proc batteryCases(file: string): JsonNode =
  let f = if file.len > 0: file else: harnessDir / "tests" / "battery.json"
  if not fileExists(f): fail("not_found", "no battery file " & f)
  parseFile(f)

proc modeList(): seq[string] = operations.mapIt(it[0])

proc checkMode(m: string): string =
  if m notin modeList(): fail("usage", "unknown mode '" & m & "'", "modes: " & modeList().join(", "))
  m

# ── commands

proc buildApp(): App =
  let app = App(name: "qoqoro-solve", version: Version,
    about: "QOQORO Solve: exact step-by-step calculus (derivatives, integrals, limits, series, equations, partial derivatives, gradients, Laplace transforms and ODEs) with an independent numeric check of every answer.",
    backend: "the QOQORO Solve engine (nim/solve_core.nim, the source of the web app's WebAssembly) linked into this binary; `--engine web` runs the deployed production page (main.wasm) in headless Chromium instead.",
    alias: "qsolve",
    skillPath: "/root/.claude-switch/accounts/iwannaaoe/skills/cli-anything-qoqoro-solve/SKILL.md")
  app.intro = """
Use this for **calculus and algebra with worked steps**. The engine solves exactly and records every rule it applies;
then an independent numeric oracle (finite differences, adaptive quadrature, root scans, numeric Laplace integrals,
ODE residuals) judges the answer. **Only use answers whose `check.status` is `pass`.** If it is `fail`, the engine is
wrong for that input: do not publish it. If it is `skip`, say the answer is unchecked.

Write expressions in plain text: `x^2-5*x+6=0`, `sin(x^2+3*x)`, `exp(-2*t)`, `sqrt(x)`, `ln(x)`, `pi`.
Inputs with extra parts use `;`: `f; x; a; b` (definite integral), `f; y:0..1; x:0..2` (inner bound first),
`f; x,y; at 2,2` (gradient), `f; x` (partial), `f; x; y` (mixed partial), `f; n` (n-th derivative),
`F; y; x` (implicit dy/dx), `f; at 1` (tangent line), `y''+y=0,y(0)=1,y'(0)=0` (Laplace IVP).
Textbook notation works too: `int_0^pi sin(x) dx`, `int_0^inf e^(-x) dx`, `int_0^3 int_0^2 x*y dy dx`, `d/dy (x^2*y)`,
`tangent x^3 at 2`, `gradient x^2*y at (1,2)`.

**Linear algebra (exact fractions, every row operation shown):** matrices are written row by row, `[[1,2],[3,4]]`.
`det [[..]]` · `inv [[..]]` · `transpose [[..]]` · `rank [[..]]` · `rref [[..]]` · `null [[..]]` (null space) ·
`eigen [[..]]` (eigenvalues with multiplicity, eigenvectors, diagonalizable?) · arithmetic such as
`[[1,2],[3,4]] * [[5,6],[7,8]]`, `2*A - B`, `[[..]]^3`, `[[..]]^-1`, `[[..]]^T`, `det(..)`, `tr(..)`.
Letters are allowed in det, transpose, arithmetic and 2×2 inverses. **Systems:** `2x + y = 3; x + 3y = 5` (unique,
infinitely many with parameters t, s, …, or no solution). **Sums:** `sum k^2 from k=1 to n` (closed form) or `… to 10`.
**Vector calculus:** `div (P, Q, R)`, `curl (P, Q, R)` or `curl (P, Q)`, `laplacian f`.
Without `--mode` the engine guesses the operation; give `--mode` for anything ambiguous."""
  app.agentNotes = @[
    "Always use --json. Copy `answer` exactly; never re-derive it yourself.",
    "`check.status`: pass = confirmed numerically; fail = the engine is wrong here (report it, do not use it); skip = not checkable.",
    "`ok: false` means the engine has no exact method for that input (it says which); rephrase (e.g. expand, split the integral) or report it as unsupported.",
    "`--steps --depth 2` returns the outline of the worked solution (title, rule, before → after, explanation); full trees can be very long, so for study material prefer `export markdown FILE …` and read the file.",
    "`battery` re-runs the regression set and lists failures — run it after engine changes.",
    "`--engine web` uses the deployed site (slower, ~1 s per batch; has matrix operations the native build lacks)."]
  app.examples = @[
    ("solve an equation", "--json solve \"x^2-5*x+6=0\""),
    ("derivative with every step", "--json solve \"sin(x^2+3*x)\" --mode derivative --steps"),
    ("definite integral of x^2 from 0 to 1", "--json solve \"x^2; x; 0; 1\" --mode definite-integral"),
    ("double integral (inner y from 1 to pi, outer x from 2 to 3)", "--json solve \"sin(x+y); y:1..pi; x:2..3\" --mode multiple-integral"),
    ("Laplace initial value problem", "--json solve \"y''+y=0,y(0)=1,y'(0)=0\" --mode laplace-ode"),
    ("study material: worked solution as Markdown", "--json export markdown chain.md \"sin(x^2+3*x)\" --mode derivative"),
    ("run the regression battery", "--json battery")]
  app.newProject = proc (): JsonNode = %*{"solved": []}
  app.describe = proc (c: Ctx): string = $c.project{"solved"}.len & " solved"

  app.commands.add Command(path: "solve", help: "Solve one problem: answer + independent check (+ --steps for the worked solution)",
    args: @["expression..."],
    opts: @[opt("mode", "operation (default auto); see `modes`", "MODE"), flag("steps", "include the rule-by-rule steps"),
            opt("depth", "with --steps: keep only N levels of sub-steps (2 is plenty for an outline; deeper trees can be large)", "N"),
            opt("engine", "native (default) or web (the deployed main.wasm)", "ENGINE"), flag("no-check", "skip the independent check")],
    run: proc (c: Ctx): JsonNode =
      let expr = c.pos.join(" ")
      let mode = checkMode(c.get("mode", "auto"))
      let engine = c.get("engine", "native")
      if engine notin ["native", "web"]: fail("usage", "--engine is native or web")
      result = runOne(expr, mode, engine, c.has("steps"), not c.has("no-check"), c.getInt("depth", 99))
      var p = c.project
      p["solved"].add %*{"input": expr, "mode": result["operation"], "answer": result["answer"], "ok": result["ok"],
                         "check": (if result{"check"} != nil: result["check"]["status"] else: %"skip")}
      while p["solved"].len > 100: p["solved"].elems.delete(0)
      c.setProject(p),
    human: proc (c: Ctx; r: JsonNode) =
      if not r["ok"].getBool: (c.skin.warning(r["answer"].getStr); return)
      c.skin.success(r["operation"].getStr & ": " & r["answer"].getStr)
      if r{"check"} != nil:
        let st = r["check"]["status"].getStr
        let msg = "independent check " & st & ": " & r["check"]["detail"].getStr
        if st == "pass": c.skin.info(msg) elif st == "fail": c.skin.error(msg) else: c.skin.warning(msg)
      if r{"steps"} != nil:
        proc show(s: JsonNode; num, indent: string) =
          echo indent & num & " " & s["title"].getStr & (if s["rule"].getStr.len > 0: "  [" & s["rule"].getStr & "]" else: "")
          if s["before"].getStr.len > 0: echo indent & "   " & s["before"].getStr & "  →  " & s["after"].getStr
          if s{"steps"} != nil:
            for i, k in s["steps"].elems: show(k, num & "." & $(i + 1), indent & "  ")
        for i, s in r["steps"].elems: show(s, $(i + 1), ""))
  app.commands.add Command(path: "check", help: "Judge a given answer (yours or anyone's) with the independent numeric oracle",
    args: @["expression"], opts: @[opt("mode", "operation", "MODE"), opt("answer", "the answer to judge (default: the engine's)", "TEXT")],
    run: proc (c: Ctx): JsonNode =
      let expr = c.arg(0)
      var mode = checkMode(c.get("mode", "auto"))
      var ans = c.get("answer")
      if ans.len == 0 or mode == "auto":
        let r = solveMath(expr, mode)
        mode = r.operation
        if ans.len == 0: ans = r.answer
      %*{"input": expr, "mode": mode, "answer": ans, "check": checkAnswer(mode, canonical(expr, mode), ans).toJson})
  app.commands.add Command(path: "modes", help: "The operations the engine knows, with input formats",
    run: proc (c: Ctx): JsonNode =
      result = newJArray()
      for (m, label) in operations: result.add %*{"mode": m, "label": label})
  app.commands.add Command(path: "example list", help: "The engine's built-in examples",
    run: proc (c: Ctx): JsonNode =
      result = newJArray()
      for i, (e, t, m) in examples: result.add %*{"n": i, "title": t, "input": e, "mode": m})
  app.commands.add Command(path: "example run", help: "Solve and check one example (or all)", args: @["n-or-all"],
    run: proc (c: Ctx): JsonNode =
      result = newJArray()
      for i, (e, t, m) in examples:
        if c.arg(0) == "all" or c.arg(0) == $i:
          var r = runOne(e, m, "native", false, true)
          r["title"] = %t
          result.add r
      if result.len == 0: fail("not_found", "no example " & c.arg(0), "run: example list"))
  app.commands.add Command(path: "battery", help: "Run the regression battery (tests/battery.json) through the engine and the oracle",
    opts: @[opt("file", "another battery JSON file", "FILE"), opt("only", "only this mode", "MODE"), flag("failures", "list only failing cases"),
            opt("engine", "native or web", "ENGINE")],
    run: proc (c: Ctx): JsonNode =
      let cases = batteryCases(c.get("file"))
      let engine = c.get("engine", "native")
      var todo: seq[JsonNode]
      for k in cases:
        if not c.has("only") or k["mode"].getStr == c.get("only"): todo.add k
      var web: seq[JsonNode]
      if engine == "web": web = webSolve(todo.mapIt((it["input"].getStr, it["mode"].getStr)))
      var counts = %*{"pass": 0, "fail": 0, "skip": 0, "unsolved": 0, "wrong_expected": 0}
      var rows = newJArray()
      for i, k in todo:
        let expr = k["input"].getStr
        let mode = k["mode"].getStr
        var ok: bool
        var answer, op: string
        if engine == "web":
          ok = web[i]{"ok"}.getBool; answer = web[i]{"answer"}.getStr; op = mode
        else:
          let r = solveMath(expr, mode)
          ok = r.ok; answer = r.answer; op = r.operation
        var status: string
        var detail = ""
        if not ok: status = "unsolved"; detail = answer
        else:
          let v = checkAnswer(op, canonical(expr, op), answer)
          status = v.status; detail = v.detail
          # a stated expected answer must also agree numerically (catches answers the oracle cannot judge)
          if k{"expect"} != nil and status != "fail":
            let e = checkAnswer(op, expr, k["expect"].getStr)
            if e.status == "fail": (status = "wrong_expected"; detail = "the battery's expected answer fails the oracle: " & e.detail)
        counts[status] = %(counts[status].getInt + 1)
        if not c.has("failures") or status in ["fail", "unsolved"]:
          rows.add %*{"id": k{"id"}.getStr($i), "mode": mode, "input": expr, "answer": answer, "status": status, "detail": detail,
                      "topic": k{"topic"}.getStr}
      %*{"engine": engine, "total": todo.len, "counts": counts, "cases": rows},
    human: proc (c: Ctx; r: JsonNode) =
      c.skin.info($r["total"].getInt & " cases on the " & r["engine"].getStr & " engine")
      for k, v in r["counts"]: c.skin.status(k, $v.getInt)
      for x in r["cases"]:
        let st = x["status"].getStr
        let line = x["id"].getStr & " [" & x["mode"].getStr & "] " & x["input"].getStr & " → " & x["answer"].getStr & "  (" & x["detail"].getStr & ")"
        if st == "pass": c.skin.success(line) elif st in ["fail", "wrong_expected"]: c.skin.error(line) else: c.skin.warning(line))
  app.commands.add Command(path: "crosscheck", help: "Compare the native engine with the deployed web engine on one input",
    args: @["expression..."], opts: @[opt("mode", "operation", "MODE")],
    run: proc (c: Ctx): JsonNode =
      let expr = c.pos.join(" ")
      let mode = checkMode(c.get("mode", "auto"))
      let n = runOne(expr, mode, "native", false, true)
      let w = runOne(expr, mode, "web", false, true)
      %*{"input": expr, "mode": mode, "native": {"answer": n["answer"], "check": n["check"]["status"]},
         "web": {"answer": w["answer"], "check": w["check"]["status"]}, "same_answer": n["answer"].getStr == w["answer"].getStr})
  app.commands.add Command(path: "export markdown", help: "Worked solution as Markdown + LaTeX for study material", args: @["file", "expression..."],
    opts: @[opt("mode", "operation", "MODE"), opt("title", "heading", "TEXT")],
    run: proc (c: Ctx): JsonNode =
      let expr = c.pos[1 .. ^1].join(" ")
      let (md, info) = markdownFor(expr, checkMode(c.get("mode", "auto")), c.get("title"))
      writeFile(c.arg(0), md)
      result = info
      result["file"] = %c.arg(0).absolutePath)
  app.commands.add Command(path: "history", help: "Problems solved in this session (newest last)", opts: @[opt("limit", "how many", "N")],
    run: proc (c: Ctx): JsonNode =
      let s = c.project["solved"]
      let n = c.getInt("limit", 20)
      result = newJArray()
      for i in max(0, s.len - n) ..< s.len: result.add s[i])
  app.addBuiltins()
  app

when isMainModule:
  quit buildApp().runMain()
