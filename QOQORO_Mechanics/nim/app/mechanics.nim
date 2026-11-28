## QOQORO Mechanics — draw a statics problem, get the worked symbolic solution.
## One module: the solver (core), the page bridge (host), the drawing (draw) and the editor (ui).

import std/[json, math, strutils, tables, sequtils, algorithm]
import core
include host, draw, ui

when defined(mechWasm):
  proc NimMain() {.importc, cdecl.}

proc start() {.exportc.} =
  when defined(mechWasm): NimMain()
  guard: startUi()

# automation for the browser tests: Mechanics.api(cmd, arg)
proc apiCall(cmd: string; arg: JsonNode): JsonNode =
  case cmd
  of "examples":
    result = newJArray()
    for e in examples: result.add %e.title
  of "open":
    setField("example", $arg.getInt)
    result = %true
  of "solution":
    var forces = newJArray()
    for f in sol.forces:
      forces.add %*{"kind": $f.kind, "sym": f.sym, "value": f.value, "body": sol.bodies[f.body].name,
                    "dir": [f.dir.x, f.dir.y]}
    var answers = newJArray()
    for a in sol.answers: answers.add %*{"tex": a.tex, "num": a.num, "note": a.note}
    result = %*{"ok": sol.ok, "msg": sol.msg, "verdict": sol.verdict, "answers": answers, "forces": forces,
                "understood": sol.understood, "warnings": sol.warnings, "steps": sol.steps.len,
                "unknowns": sol.unknowns, "eqs": sol.eqs}
  of "scene": result = parseJson(toJsonStr(scene))
  of "load":
    setField("example", "-1")
    loadScene(fromJsonStr($arg)); resolve(); renderAll()
    result = %true
  of "world2screen":
    let p = sp((arg[0].getFloat, arg[1].getFloat))
    result = %[p.x, p.y]
  of "select":
    selected = arg.getInt; renderAll(); result = %true
  of "tool": setTool(arg.getStr); result = %true
  of "tab": tab = arg.getStr; renderSide(); result = %true
  else: result = %*{"error": "unknown command " & cmd}

proc api(n: cint): cint {.exportc.} =
  let req = if n > 0: inStr[0 ..< n] else: "[]"
  var res: JsonNode
  try:
    let a = parseJson(req)
    res = apiCall(a[0].getStr, a[1])
  except CatchableError as e:
    res = %*{"error": e.msg}
  outStr = $res
  outStr.len.cint
