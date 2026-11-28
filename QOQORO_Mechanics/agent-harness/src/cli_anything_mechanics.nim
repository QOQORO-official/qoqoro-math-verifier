## cli-anything-mechanics (alias: qmech) — QOQORO Mechanics as an agent-native CLI.
## The backend is the real solver: nim/app/core (exact symbolic statics, every step recorded, answers checked by
## substitution) and nim/app/draw (the same SVG drawing the web app shows). Nothing is reimplemented here: this
## file only maps commands onto the scene model, the solver and the drawing.

import std/[os, json, math, strutils, tables, sequtils, algorithm]
import cli_anything_nim/clikit
import ../../nim/app/core
include ../../nim/app/draw

const Version = "1.0.0"

# ── the session's project ⇄ the solver's scene

proc emptyScene(): JsonNode = parseJson(toJsonStr(Scene(title: "", g: "9.81")))

proc loadScene(c: Ctx) =
  try: scene = fromJsonStr($c.project)
  except CatchableError as e: fail("invalid", "the session project is not a Mechanics scene: " & e.msg, "run: session reset")
  if scene.g.len == 0: scene.g = "9.81"
  for e in scene.els: scene.nextId = max(scene.nextId, e.id)

proc storeScene(c: Ctx) = c.setProject(parseJson(toJsonStr(scene)))

proc resolveNow(): Solution =
  try: solveScene()
  except CatchableError as e: Solution(msg: "The solver stopped: " & e.msg)

# ── quantities: "m=5 kg" (letter and value), "=5 kg" or "5 kg" (value), "m" (letter), "P=?" (find it)

proc parseQ(s: string): Q =
  let t = s.strip
  let k = t.find('=')
  if k >= 0: return Q(sym: t[0 ..< k].strip, val: t[k + 1 .. ^1].strip)
  if t.len > 0 and (t[0] in {'0'..'9', '-', '+', '.', '?'}): Q(val: t) else: Q(sym: t)

proc qJson(q: Q): JsonNode = %*{"sym": q.sym, "val": q.val}

const kinds = ["ground", "wall", "ceiling", "incline", "block", "knot", "pulley", "beam", "pt", "pin", "roller", "fixed",
               "rope", "spring", "force", "couple", "load"]

const kindHelp = {
  "ground": "horizontal surface from --x to --x2 at height --y (--rough --mu)",
  "ceiling": "horizontal surface to hang things from: --x --x2 --y",
  "wall": "vertical surface at --x from --y to --y2 (--flip: solid side on the right; --rough --mu)",
  "incline": "wedge with its foot at (--x, --y), base width --w, angle --ang (\"theta=30°\"), --flip to face left, --rough --mu",
  "block": "a body: --on SURFACE --s DISTANCE-ALONG-IT, or free at --x --y; --mass, size --w --h",
  "knot": "a point where ropes meet, at --x --y; optional --mass (weight hanging there), --name",
  "pulley": "sheave at --x --y radius --w; --fixed for a fixed pulley; --name",
  "beam": "rigid beam from (--x,--y) to (--x2,--y2), --name two letters (\"AB\"), optional --mass, --len",
  "pt": "anchor point: fixed at --x --y, or on a beam with --on BEAM --s DISTANCE; or along a surface with --along SURFACE --s D --off H",
  "pin": "pin support on beam --on at --s", "roller": "roller on beam --on at --s (--ang: direction of the reaction)",
  "fixed": "fixed (built-in) end on beam --on at --s (0 or the beam length)",
  "rope": "rope through the nodes --path ID,ID,... (blocks, knots, pulleys, points); optional --mag \"T=\" letter/value",
  "spring": "spring between two nodes --path ID,ID; --mag \"k=200 N/m\"",
  "force": "applied force on --on BODY (on a beam also --s); --mag \"P=12 kN\" or \"P=?\", --ang direction (\"-90°\" = down)",
  "couple": "couple on beam --on at --s; --mag \"M=50 N·m\", --flip for clockwise",
  "load": "distributed load on beam --on from --s to --s2; --mag \"w=2 kN/m\" (--mag2 for the far end of a linear load)"}.toTable

let elOpts = @[
  opt("x", "x position (m)", "M"), opt("y", "y position (m)", "M"), opt("x2", "second x (m)", "M"), opt("y2", "second y (m)", "M"),
  opt("w", "width / base width / pulley radius (m)", "M"), opt("h", "height (m)", "M"),
  opt("s", "distance along the body it sits on (m)", "M"), opt("s2", "end of a distributed load (m)", "M"),
  opt("off", "with --along: height above the surface (m)", "M"),
  opt("on", "the body/surface/beam it belongs to", "ID"), opt("along", "place a point along this surface", "ID"),
  opt("path", "rope/spring nodes, comma separated", "ID,ID,..."), opt("name", "label (points: one letter; beams: two)", "TEXT"),
  opt("mass", "mass or weight, e.g. \"m=5 kg\", \"W=100 N\"", "Q"), opt("ang", "angle, e.g. \"theta=30°\" or \"-90°\"", "Q"),
  opt("mu", "friction coefficient, e.g. \"mu=0.3\" or \"mu=?\"", "Q"), opt("mag", "magnitude: \"P=12 kN\", \"T=?\", \"k=200 N/m\"", "Q"),
  opt("mag2", "far-end intensity of a linear load", "Q"), opt("len", "length letter/value (beams)", "Q"), opt("pos", "position letter (loads on beams)", "Q"),
  flag("rough", "surface has friction (give --mu)"), flag("smooth", "surface has no friction"), flag("flip", "mirror / clockwise"),
  flag("fixed", "pulley is fixed (not movable)"), flag("axle", "rope hooks onto the pulley's axle")]

proc applyOpts(c: Ctx; e: var El) =
  for (name, field) in [("x", addr e.x), ("y", addr e.y), ("x2", addr e.x2), ("y2", addr e.y2), ("w", addr e.w),
                        ("h", addr e.h), ("s", addr e.s), ("s2", addr e.s2)]:
    if c.has(name): field[] = c.getFloat(name)
  if c.has("on"):
    let b = c.getInt("on")
    if not has(b): fail("not_found", "no element " & $b & " (for --on)", "run: element list")
    e.body = b
  if c.has("path"):
    e.path = @[]
    for p in c.get("path").split(','):
      let id = try: parseInt(p.strip) except ValueError: fail("usage", "--path takes element ids like 3,1,5")
      if not has(id): fail("not_found", "no element " & $id & " in --path", "run: element list")
      e.path.add id
  if c.has("name"): e.name = c.get("name")
  for (name, field) in [("mass", addr e.mass), ("ang", addr e.ang), ("mu", addr e.mu), ("mag", addr e.mag),
                        ("mag2", addr e.mag2), ("len", addr e.len), ("pos", addr e.pos)]:
    if c.has(name): field[] = parseQ(c.get(name))
  if c.has("rough"): e.rough = true
  if c.has("smooth"): e.rough = false
  if c.has("flip"): e.flip = c.get("flip") != "0"
  if c.has("fixed"): e.fixed = c.get("fixed") != "0"
  if c.has("axle"): e.axle = c.get("axle") != "0"
  if c.has("mu") and not c.has("smooth"): e.rough = true

proc elJson(e: El): JsonNode =
  result = %*{"id": e.id, "kind": e.kind}
  for (k, v) in [("x", e.x), ("y", e.y), ("x2", e.x2), ("y2", e.y2), ("w", e.w), ("h", e.h), ("s", e.s), ("s2", e.s2)]:
    if v != 0: result[k] = %v
  if e.body != 0: result["on"] = %e.body
  if e.path.len > 0: result["path"] = %e.path
  if e.name.len > 0: result["name"] = %e.name
  for (k, q) in [("mass", e.mass), ("ang", e.ang), ("mu", e.mu), ("mag", e.mag), ("mag2", e.mag2), ("len", e.len), ("pos", e.pos)]:
    if q.sym.len > 0 or q.val.len > 0: result[k] = qJson(q)
  for (k, b) in [("rough", e.rough), ("flip", e.flip), ("fixed", e.fixed), ("axle", e.axle)]:
    if b: result[k] = %true
  if e.kind in ["block", "knot", "pulley", "pt", "pin", "roller", "fixed"]:
    try:
      let p = nodePos(e.id)
      result["at"] = %[round(p.x * 1000) / 1000, round(p.y * 1000) / 1000]
    except CatchableError: discard

# ── solution as JSON / Markdown

proc stepJson(st: Step): JsonNode =
  result = %*{"title": st.title, "rule": st.rule, "note": st.note, "lines": st.lines}
  if st.body >= 0 and st.body < sol.bodies.len: result["body"] = %sol.bodies[st.body].name
  if st.kids.len > 0:
    result["steps"] = newJArray()
    for k in st.kids: result["steps"].add stepJson(k)

proc solutionJson(s: Solution; withSteps: bool): JsonNode =
  result = %*{"solved": s.msg.len == 0 and s.solved, "ok": s.ok, "message": s.msg, "verdict": s.verdict,
              "unknowns": s.unknowns, "equations": s.eqs, "understood": s.understood, "warnings": s.warnings,
              "answers": [], "forces": []}
  for a in s.answers:
    if a.tex.len > 0: result["answers"].add %*{"tex": a.tex, "value": a.num, "note": a.note}
    elif a.note.len > 0: result["answers"].add %*{"note": a.note}
  for f in s.forces:
    result["forces"].add %*{"kind": ($f.kind)[2 .. ^1].toLowerAscii, "sym": f.sym, "on": s.bodies[f.body].name,
                           "value_si": (if f.value.isNaN: newJNull() else: %(round(f.value * 1e6) / 1e6)),
                           "dir": [round(f.dir.x * 1e4) / 1e4, round(f.dir.y * 1e4) / 1e4]}
  if s.fixable.len > 0:
    result["give_a_value_to_one_of"] = newJArray()
    for (t, id) in s.fixable: result["give_a_value_to_one_of"].add %*{"tex": t, "element": id}
  if withSteps:
    result["steps"] = newJArray()
    for st in s.steps: result["steps"].add stepJson(st)

proc stepMd(st: Step; num: string; depth: int): string =
  let h = if depth == 0: "### " else: "**"
  result = h & num & " " & st.title & (if depth == 0: "\n\n" else: "**\n\n")
  if st.rule.len > 0: result.add "*" & st.rule & "*\n\n"
  if st.note.len > 0: result.add st.note & "\n\n"
  for l in st.lines: result.add "$$" & l & "$$\n\n"
  for i, k in st.kids: result.add stepMd(k, num & "." & $(i + 1), depth + 1)

proc solutionMarkdown(s: Solution; figure: string): string =
  result = "# " & (if scene.title.len > 0: scene.title else: "Statics problem") & "\n\n"
  if figure.len > 0: result.add "![Figure](" & figure & ")\n\n"
  if s.understood.len > 0:
    result.add "## Given\n\n"
    for u in s.understood: result.add "- " & u & "\n"
    result.add "\n"
  if s.msg.len > 0:
    result.add "## Not solvable yet\n\n" & s.msg & "\n"
    return
  result.add "## Answers\n\n"
  for a in s.answers:
    if a.tex.len > 0: result.add "- $" & a.tex & "$" & (if a.num.len > 0: " = **" & a.num & "**" else: "") & (if a.note.len > 0: " — " & a.note else: "") & "\n"
    elif a.note.len > 0: result.add "- " & a.note & "\n"
  result.add "\n> " & s.verdict & "\n\n## Worked solution\n\n"
  for i, st in s.steps: result.add stepMd(st, $(i + 1) & ".", 0)

proc svgFor(classic, forces: bool; w = 900.0; h = 620.0): string =
  cam.w = w; cam.h = h
  fitCam()
  exportSvg(forces, classic)

proc findExample(key: string): int =
  if examples.len == 0: initExamples()
  try:
    let k = parseInt(key)
    if k >= 0 and k < examples.len: return k
  except ValueError: discard
  for i, e in examples:
    if e.title.toLowerAscii.contains(key.toLowerAscii): return i
  fail("not_found", "no example '" & key & "'", "run: example list")

# ── the command table

proc buildApp(): App =
  let app = App(name: "mechanics", version: Version,
    about: "QOQORO Mechanics: exact symbolic statics (blocks, slopes, friction, ropes, pulleys, springs, beams, supports, loads) with worked, verified solutions.",
    backend: "the QOQORO Mechanics solver itself (nim/app/core: exact rational arithmetic, symbolic linear systems, answers checked by substitution) linked into this binary, plus its own SVG renderer (nim/app/draw) — the same source the web app compiles to WebAssembly.",
    alias: "qmech",
    skillPath: "/root/.claude-switch/accounts/iwannaaoe/skills/cli-anything-mechanics/SKILL.md")
  app.intro = """
Use this to solve **statics** problems exactly and to produce worked solutions for study material. You describe the
problem as a scene (surfaces, bodies, ropes, supports, loads); the solver draws free-body diagrams, writes the
equilibrium equations, solves them **in letters first, then numbers**, and checks every answer by substitution.
Never compute the answers yourself: build the scene, run `solve`, and copy the engine's results.

Coordinates are metres with y up. Angles are degrees counter-clockwise from +x (so a force at "-90°" points down).
Quantities are `letter=value` with a unit (`m=5 kg`, `W=100 N`, `P=12 kN`, `w=2 kN/m`, `theta=30°`, `mu=0.3`),
a letter only (kept symbolic), or `?` for the thing to find (`P=?`, `mu=?`). Rope tensions are found automatically.

Fastest start: `example list`, `example load N`, `element list`, then change values with `element set`.
For a new problem write the scene as JSON (the format of `project json`) and `project load FILE`, or add elements
one by one; every `element add` returns the new element's `id` for the next command."""
  app.agentNotes = @[
    "Always pass --json and read `result`; on failure read `error.hint` (e.g. which value to give) and fix the scene.",
    "`solve` → answers with exact formulas (`tex`) and numbers (`value`); `solve --steps` adds the full worked solution; `export markdown` writes study material.",
    "If `solve` says not solvable, `result.give_a_value_to_one_of` lists the unknowns to fix — give one of them a value with `element set ID --mass/--mag/...`.",
    "Order of building: surfaces first (ground/incline/wall/ceiling), then bodies (block/knot/pulley/beam), then ropes (--path through node ids), supports, loads, forces.",
    "Check the scene with `element list` (each node shows its position `at`) before solving; `example load` gives working templates for every kind.",
    "`--dry-run` tries a change without saving it; `session undo` reverts the last change."]
  app.examples = @[
    ("see the built-in textbook problems", "--json example list"),
    ("load one and solve it with the worked steps", "--json example load 1 && cli-anything-mechanics --json solve --steps"),
    ("block of 5 kg on a smooth 30° slope, held by a rope parallel to the slope", "--json project new --title \"Block on a slope\""),
    ("…the surfaces", "--json element add ground --x -1 --x2 5.5 --y 0  &&  cli-anything-mechanics --json element add incline --x 0 --y 0 --w 4 --ang \"theta=30°\""),
    ("…the block on the incline (id 2) and an anchor up the slope", "--json element add block --on 2 --s 2 --mass \"m=5 kg\"  &&  cli-anything-mechanics --json element add pt --along 2 --s 4.2 --off 0.25 --name A"),
    ("…the rope from the block (id 3) to the anchor (id 4), then solve", "--json element add rope --path 3,4 && cli-anything-mechanics --json solve"),
    ("worked solution as Markdown + the figure as SVG (black-and-white textbook style)", "--json export markdown sol.md --figure fig.svg --classic")]
  app.newProject = emptyScene
  app.describe = proc (c: Ctx): string =
    let p = c.project
    let t = p{"title"}.getStr
    (if t.len > 0: t else: "untitled") & " · " & $p{"els"}.len & " elements"

  # project
  app.commands.add Command(path: "project new", help: "Start a new empty problem", mutates: true,
    opts: @[opt("title", "problem title", "TEXT"), opt("g", "gravity (default 9.81)", "M/S2")],
    run: proc (c: Ctx): JsonNode =
      scene = Scene(title: c.get("title"), g: c.get("g", "9.81"))
      c.storeScene()
      %*{"title": scene.title, "g": scene.g})
  app.commands.add Command(path: "project load", help: "Load a scene from a JSON file (the web app's Save format), or - for stdin", args: @["file"], mutates: true,
    run: proc (c: Ctx): JsonNode =
      let f = c.arg(0)
      let txt = if f == "-": stdin.readAll else: (if fileExists(f): readFile(f) else: fail("not_found", "no file " & f))
      try: scene = fromJsonStr(txt)
      except CatchableError as e: fail("invalid", "not a Mechanics scene: " & e.msg, "the format is what `project json` prints")
      if scene.g.len == 0: scene.g = "9.81"
      for e in scene.els: scene.nextId = max(scene.nextId, e.id)
      c.storeScene()
      %*{"title": scene.title, "elements": scene.els.len})
  app.commands.add Command(path: "project save", help: "Write the scene as JSON (opens in the web app with Open)", args: @["file"],
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      writeFile(c.arg(0), toJsonStr(scene))
      %*{"file": c.arg(0).absolutePath, "bytes": getFileSize(c.arg(0))})
  app.commands.add Command(path: "project json", help: "Print the scene JSON (the format project load accepts)",
    run: proc (c: Ctx): JsonNode = c.project.copy)
  app.commands.add Command(path: "project info", help: "Title, g, element counts and whether it solves",
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      let s = resolveNow()
      var counts = newJObject()
      for e in scene.els: counts[e.kind] = %(counts{e.kind}.getInt + 1)
      %*{"title": scene.title, "g": scene.g, "elements": scene.els.len, "kinds": counts,
         "solvable": s.msg.len == 0 and s.solved, "unknowns": s.unknowns, "equations": s.eqs, "message": s.msg})
  app.commands.add Command(path: "project set", help: "Change the title or g", mutates: true,
    opts: @[opt("title", "problem title", "TEXT"), opt("g", "gravity", "M/S2")],
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      if c.has("title"): scene.title = c.get("title")
      if c.has("g"): scene.g = c.get("g")
      c.storeScene()
      %*{"title": scene.title, "g": scene.g})

  # examples
  app.commands.add Command(path: "example list", help: "The built-in textbook problems (each has a known answer)",
    run: proc (c: Ctx): JsonNode =
      if examples.len == 0: initExamples()
      result = newJArray()
      for i, e in examples: result.add %*{"n": i, "title": e.title, "about": e.blurb})
  app.commands.add Command(path: "example load", help: "Load an example by number or title words", args: @["n-or-title"], mutates: true,
    run: proc (c: Ctx): JsonNode =
      let k = findExample(c.pos.join(" "))
      examples[k].make()
      c.storeScene()
      %*{"n": k, "title": examples[k].title, "about": examples[k].blurb, "elements": scene.els.len})
  app.commands.add Command(path: "example check", help: "Solve every example and compare with its textbook answer (regression test of the engine)",
    run: proc (c: Ctx): JsonNode =
      if examples.len == 0: initExamples()
      result = %*{"passed": 0, "failed": 0, "cases": []}
      for i, ex in examples:
        ex.make()
        let s = resolveNow()
        var bad: seq[string]
        if s.msg.len > 0 or not s.ok: bad.add "not solved: " & s.msg
        for (name, want) in ex.expect:       # the same rule as nim/tests/app_test.nim
          var got = NaN
          for (u, v) in s.values:
            if u == name: got = abs(v)
          if got.isNaN:
            for f in s.forces:
              if f.kind == fkApplied and f.plain == name: got = abs(f.value)
          if got.isNaN or abs(got - abs(want)) > 2e-3 * max(1.0, abs(want)): bad.add name & " = " & $got & " (want " & $want & ")"
        result["cases"].add %*{"n": i, "title": ex.title, "ok": bad.len == 0, "problems": bad}
        if bad.len == 0: result["passed"] = %(result["passed"].getInt + 1) else: result["failed"] = %(result["failed"].getInt + 1))

  # elements
  app.commands.add Command(path: "element kinds", help: "Every element kind and the options it uses",
    run: proc (c: Ctx): JsonNode =
      result = newJArray()
      for k in kinds: result.add %*{"kind": k, "how": kindHelp.getOrDefault(k)})
  app.commands.add Command(path: "element list", help: "The elements of the scene with their ids", opts: @[opt("kind", "only this kind", "KIND")],
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      result = newJArray()
      for e in scene.els:
        if not c.has("kind") or e.kind == c.get("kind"): result.add elJson(e))
  app.commands.add Command(path: "element show", help: "One element", args: @["id"],
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      let id = c.argInt(0, "id")
      if not has(id): fail("not_found", "no element " & $id, "run: element list")
      elJson(el(id)))
  app.commands.add Command(path: "element add", help: "Add an element; returns it with its new id", args: @["kind"], mutates: true,
    details: "Kinds: " & kinds.join(", ") & ". Run `element kinds` for what each one needs.", opts: elOpts,
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      let k = c.arg(0)
      if k notin kinds: fail("usage", "unknown kind '" & k & "'", "kinds: " & kinds.join(", "))
      var e = El(kind: k)
      # sensible defaults, as the web app's tools use
      case k
      of "incline": e.w = 4; e.ang = Q(sym: "theta", val: "30°")
      of "block": e.w = 0.8; e.h = 0.5; e.mass = Q(sym: nextSym("m"), val: "")
      of "pulley": e.w = 0.25; e.name = nextName()
      of "knot", "pin", "roller", "fixed": e.name = nextName()
      of "pt": e.name = nextName()
      of "spring": e.mag = Q(sym: "k", val: "")
      else: discard
      c.applyOpts(e)
      if k == "pt" and c.has("along"):
        let sid = c.getInt("along")
        if not has(sid): fail("not_found", "no element " & $sid & " (for --along)")
        let f = frameOf(el(sid))
        let p = f.o + f.t * c.getFloat("s", 0) + f.n * c.getFloat("off", 0)
        e.x = p.x; e.y = p.y; e.body = 0; e.s = 0
      if k in ["block"] and e.body != 0 and el(e.body).kind notin ["ground", "incline", "wall", "ceiling", "beam"]:
        fail("invalid", "a block can rest on ground, incline, wall, ceiling or beam (got " & el(e.body).kind & ")")
      if k in ["rope", "spring"] and e.path.len < 2: fail("usage", k & " needs --path with at least two node ids", "e.g. --path 3,5")
      if k in ["pin", "roller", "fixed", "couple", "load"] and (e.body == 0 or el(e.body).kind != "beam"):
        fail("usage", k & " goes on a beam: --on BEAM-ID --s DISTANCE")
      if k == "force" and e.body == 0: fail("usage", "a force needs --on BODY-ID (block, knot, pulley or beam)")
      if k == "force" and e.ang.sym.len == 0 and e.ang.val.len == 0: e.ang = Q(val: "-90°")
      if k == "force" and e.mag.sym.len == 0 and e.mag.val.len == 0: e.mag = Q(sym: nextSym("F"), val: "?")
      let id = add e
      c.storeScene()
      elJson(el(id)))
  app.commands.add Command(path: "element set", help: "Change an element's options", args: @["id"], mutates: true, opts: elOpts,
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      let id = c.argInt(0, "id")
      let i = idx(id)
      if i < 0: fail("not_found", "no element " & $id, "run: element list")
      var e = scene.els[i]
      c.applyOpts(e)
      scene.els[i] = e
      c.storeScene()
      elJson(e))
  app.commands.add Command(path: "element remove", help: "Remove an element (and ropes/supports/loads that depend on it)", args: @["id"], mutates: true,
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      let id = c.argInt(0, "id")
      if not has(id): fail("not_found", "no element " & $id)
      let before = scene.els.mapIt(it.id)
      removeEl(id)
      c.storeScene()
      %*{"removed": before.filterIt(not has(it))})

  # solving
  app.commands.add Command(path: "solve", help: "Solve the scene: answers (exact formula + number), verdict; --steps for the worked solution",
    opts: @[flag("steps", "include every step (free-body diagrams, equations, elimination, numbers, check)")],
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      sol = resolveNow()
      if sol.msg.len > 0 and sol.bodies.len == 0 and scene.els.len == 0:
        fail("unsolvable", "the scene is empty", "load an example or add elements")
      result = solutionJson(sol, c.has("steps"))
      c.remember("last_solve", %*{"solved": result["solved"], "answers": result["answers"]}),
    human: proc (c: Ctx; r: JsonNode) =
      if not r["solved"].getBool:
        c.skin.warning("not solvable yet: " & r["message"].getStr)
        return
      for a in r["answers"]:
        if a{"tex"} != nil: c.skin.success(a["tex"].getStr & "   = " & a["value"].getStr)
        else: c.skin.info(a["note"].getStr)
      c.skin.info(r["verdict"].getStr))
  app.commands.add Command(path: "solve forces", help: "Every force on every body with its solved value (SI) and direction",
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      sol = resolveNow()
      solutionJson(sol, false)["forces"])

  # export
  app.commands.add Command(path: "export svg", help: "The drawing with the solved forces as SVG (the web app's renderer)", args: @["file"],
    opts: @[flag("classic", "black-and-white textbook style (Computer Modern)"), flag("no-forces", "drawing only"),
            opt("width", "pixels (default 900)", "PX"), opt("height", "pixels (default 620)", "PX")],
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      sol = resolveNow()
      let svg = svgFor(c.has("classic"), not c.has("no-forces"), c.getFloat("width", 900), c.getFloat("height", 620))
      writeFile(c.arg(0), svg)
      %*{"file": c.arg(0).absolutePath, "bytes": svg.len, "forces_drawn": sol.solved and not c.has("no-forces")})
  app.commands.add Command(path: "export markdown", help: "Worked solution as Markdown with LaTeX ($…$), ready for study material", args: @["file"],
    opts: @[opt("figure", "also write the figure as SVG here and link it", "SVG-FILE"), flag("classic", "black-and-white figure")],
    run: proc (c: Ctx): JsonNode =
      c.loadScene()
      sol = resolveNow()
      var fig = ""
      if c.has("figure"):
        fig = c.get("figure")
        writeFile(fig, svgFor(c.has("classic"), true))
      let rel = if fig.len > 0: relativePath(fig.absolutePath, c.arg(0).absolutePath.parentDir) else: ""
      let md = solutionMarkdown(sol, rel)
      writeFile(c.arg(0), md)
      %*{"file": c.arg(0).absolutePath, "figure": (if fig.len > 0: fig.absolutePath else: ""), "solved": sol.msg.len == 0 and sol.solved})
  app.addBuiltins()
  app

when isMainModule:
  quit buildApp().runMain()
