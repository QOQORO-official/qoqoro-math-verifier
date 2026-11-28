# Included by mechanics.nim: the editor. Tools, selection, dragging, the properties panel,
# the solution panel, undo, save and open.

type Drag = object
  active, moved: bool
  kind, handle: string     ## "move", "handle", "pan"
  id: int
  press: Vec               ## world point at press
  pressPx: Vec
  orig: El
  cam0: Cam
  before: string

var tool = "select"
var selected = 0
var marks: seq[int]
var drag: Drag
var ropePath: seq[int]
var beamA0: Vec
var beamPending = false
var mouse: Vec
var undoStack, redoStack: seq[string]
var showForces = true
var tab = "problem"
const SaveKey = "qoqoro-mechanics-scene"

proc snapV(p: Vec; free: bool): Vec = (if free: p else: (snap(p.x), snap(p.y)))

# ── solving and drawing

proc resolve() =
  try: sol = solveScene()
  except CatchableError as e: sol = Solution(msg: "The solver stopped: " & e.msg)

proc handlesOf(e: El): seq[(string, Vec)] =
  case e.kind
  of "ground", "ceiling": @[("a", (e.x, e.y)), ("b", (e.x2, e.y))]
  of "wall": @[("a", (e.x, e.y)), ("b", (e.x, e.y2))]
  of "beam": @[("a", beamA(e)), ("b", beamB(e))]
  of "incline": @[("w", (if e.flip: (e.x, e.y) else: (e.x + e.w, e.y)))]
  of "load": @[("s1", onBeam(el(e.body), e.s)), ("s2", onBeam(el(e.body), e.s2))]
  of "force":
    let tgt = el(e.body)
    let d = dirOf(angDeg(e.ang, -90))
    if tgt.kind == "beam": @[("tip", onBeam(tgt, e.s) - d * (70 / cam.s))]
    else: @[("tip", nodePos(tgt.id) + d * (88 / cam.s))]
  else: @[]

proc renderStage() =
  var extra = ""
  if selected > 0 and has(selected):
    for (_, p) in handlesOf(el(selected)):
      let s = sp(p)
      extra.add "<rect class=\"handle\" x=\"" & n1(s.x - 5) & "\" y=\"" & n1(s.y - 5) & "\" width=\"10\" height=\"10\" rx=\"2\"/>"
  if tool in ["rope", "spring"] and ropePath.len > 0:
    var d = "M" & pt(sp(nodePos(ropePath[0])))
    for id in ropePath[1 .. ^1]: d.add "L" & pt(sp(nodePos(id)))
    d.add "L" & pt(sp(mouse))
    extra.add "<path class=\"preview\" d=\"" & d & "\"/>"
  if tool == "beam" and beamPending:
    extra.add "<line class=\"preview\" x1=\"" & n1(sp(beamA0).x) & "\" y1=\"" & n1(sp(beamA0).y) & "\" x2=\"" & n1(sp(mouse).x) & "\" y2=\"" & n1(sp(mouse).y) & "\"/>"
  setHtml("stage", stageSvg(selected, marks, extra, showForces and sol.solved))

proc mathText(s: string): string =
  ## plain text with $…$ pieces of TeX
  var inMath = false
  for part in s.split('$'):
    if inMath: result.add "<span class=\"tex\">" & esc(part) & "</span>"
    else: result.add esc(part)
    inMath = not inMath

proc stepHtml(st: Step; num: string; depth: int): string =
  var mk: seq[string]
  for m in st.marks: mk.add $m
  result = "<details class=\"step d" & $min(depth, 3) & "\"" & (if depth == 0 or st.body >= 0: " open" else: "") &
           "><summary data-act=\"hl\" data-arg=\"" & mk.join(",") & "\"><span class=\"no\">" & num & "</span><span class=\"tt\">" &
           mathText(st.title) & (if st.rule.len > 0: "<small>" & esc(st.rule) & "</small>" else: "") & "</span></summary><div class=\"sb\">"
  if st.body >= 0 and st.body < sol.bodies.len: result.add "<div class=\"fbdwrap\">" & fbdSvg(sol, st.body) & "</div>"
  if st.note.len > 0: result.add "<p>" & mathText(st.note) & "</p>"
  for l in st.lines: result.add "<div class=\"texd\">" & esc(l) & "</div>"
  for i, k in st.kids: result.add stepHtml(k, num & "." & $(i + 1), depth + 1)
  result.add "</div></details>"

proc legend(): string =
  result = "<div class=\"legend\">"
  for k in [fkWeight, fkNormal, fkFriction, fkTension, fkReaction, fkApplied]:
    result.add "<span class=\"lg " & fkClass[k] & "\"><i></i>" & fkName[k] & "</span>"
  result.add "</div>"

proc fixChips(): string =
  ## the unknowns that would make the problem solvable, each a button to the element where its value goes
  if sol.fixable.len == 0: return ""
  result = "<div class=\"fix\"><span>Give a value to " & (if sol.missing == 1: "one" else: $sol.missing) & ":</span>"
  for (t, id) in sol.fixable:
    result.add "<button data-act=\"pick\" data-arg=\"" & $id & "\" title=\"Open the element to give it a value\"><span class=\"tex\">" & esc(t) & "</span></button>"
  result.add "</div>"

proc solutionHtml(): string =
  if sol.msg.len > 0:
    result = "<div class=\"card bad\"><b>Not solvable yet</b><p>" & mathText(sol.msg) & "</p>" & fixChips() & "</div>"
    if sol.understood.len > 0:
      result.add "<h3>What I understood</h3><ul class=\"und\">"
      for u in sol.understood: result.add "<li>" & mathText(u) & "</li>"
      result.add "</ul>"
    return
  result = "<div class=\"answers\">"
  for a in sol.answers:
    if a.tex.len == 0:
      result.add "<p class=\"anote" & (if a.num.len == 0 and a.note.startsWith("About"): " case" else: "") & "\">" & mathText(a.note) & "</p>"
    else:
      result.add "<div class=\"ans\"><span class=\"tex\">" & esc(a.tex) & "</span>" &
                 (if a.num.len > 0: "<b>" & esc(a.num) & "</b>" else: "") & "</div>"
      if a.note.len > 0: result.add "<p class=\"anote\">" & mathText(a.note) & "</p>"
  result.add "</div><div class=\"verdict" & (if sol.ok: "" else: " bad") & "\">" & (if sol.ok: "✓ " else: "✗ ") & esc(sol.verdict) & "</div>"
  for w in sol.warnings: result.add "<div class=\"warn\">" & mathText(w) & "</div>"
  result.add "<div class=\"stepbar\"><button data-act=\"expand\">Expand all</button><button data-act=\"collapse\">Collapse all</button></div><div class=\"steps\">"
  for i, st in sol.steps: result.add stepHtml(st, $(i + 1), 0)
  result.add "</div>"

proc qRow(label, key: string; q: Q; hint: string; symPh = "letter"; valPh = "value"): string =
  "<div class=\"qrow\"><label>" & esc(label) & "</label><div class=\"qin\"><input class=\"sym\" data-field=\"" & key &
    ".sym\" value=\"" & esc(q.sym) & "\" placeholder=\"" & symPh & "\" spellcheck=\"false\"><span>=</span><input data-field=\"" & key &
    ".val\" value=\"" & esc(q.val) & "\" placeholder=\"" & valPh & "\" spellcheck=\"false\"></div><small>" & esc(hint) & "</small></div>"

proc check(label, key: string; on: bool): string =
  "<label class=\"chk\"><input type=\"checkbox\" data-field=\"" & key & "\"" & (if on: " checked" else: "") & "> " & esc(label) & "</label>"

proc valRow(label, key, val, hint: string): string =
  "<div class=\"qrow\"><label>" & esc(label) & "</label><div class=\"qin\"><input data-field=\"" & key & ".val\" value=\"" &
    esc(val) & "\" placeholder=\"to find\" spellcheck=\"false\"></div><small>" & esc(hint) & "</small></div>"

proc textRow(label, key, val: string; ph = ""): string =
  "<div class=\"qrow\"><label>" & esc(label) & "</label><div class=\"qin\"><input data-field=\"" & key & "\" value=\"" & esc(val) &
    "\" placeholder=\"" & ph & "\" spellcheck=\"false\"></div></div>"

const kindNames = {"ground": "Ground", "wall": "Wall", "ceiling": "Ceiling", "incline": "Incline", "block": "Block",
                   "knot": "Knot", "pulley": "Pulley", "beam": "Beam", "pt": "Point", "pin": "Pin support",
                   "roller": "Roller support", "fixed": "Fixed support", "rope": "Rope", "force": "Force",
                   "couple": "Couple", "load": "Distributed load", "spring": "Spring"}.toTable

proc propsHtml(): string =
  if selected == 0 or not has(selected):
    result = "<h3>What I understood</h3>"
    if sol.understood.len == 0: result.add "<p class=\"muted\">Nothing yet. Pick a tool on the left, or open an example.</p>"
    else:
      result.add "<ul class=\"und\">"
      for u in sol.understood: result.add "<li>" & mathText(u) & "</li>"
      result.add "</ul>"
    result.add fixChips()
    if sol.bodies.len > 0:
      let ok = sol.msg.len == 0
      result.add "<div class=\"count" & (if ok: "" else: " bad") & "\"><b>" & $sol.unknowns & "</b> unknowns · <b>" & $sol.eqs &
                 "</b> equations<span>" & (if ok: "solved ✓" else: "see Solution") & "</span></div>"
    for w in sol.warnings: result.add "<div class=\"warn\">" & mathText(w) & "</div>"
    result.add "<h3>Problem</h3>" & textRow("Title", "title", scene.title, "Untitled problem") &
               textRow("g (m/s²)", "g", scene.g, "9.81")
    result.add "<p class=\"muted tip\">Every value field takes a number with a unit (<code>5 kg</code>, <code>12 kN</code>, <code>30°</code>), " &
               "a letter only (kept as a letter in the answer), or <code>?</code> for the quantity to find. Rope tensions are found unless you give a number.</p>"
    return
  let e = el(selected)
  result = "<div class=\"phead\"><h3>" & esc(kindNames.getOrDefault(e.kind, e.kind)) & (if e.name.len > 0: " " & esc(e.name) else: "") &
           "</h3><button class=\"danger\" data-act=\"delete\">Delete</button></div>"
  case e.kind
  of "ground", "wall", "ceiling", "incline":
    if e.kind == "incline":
      result.add qRow("Angle", "ang", e.ang, "slope angle, e.g. 30°", "θ", "30°")
      result.add check("Rises to the left", "flip", e.flip)
    if e.kind == "wall": result.add check("Faces left", "flip", e.flip)
    if e.kind != "ceiling":
      result.add check("Rough (friction)", "rough", e.rough)
      if e.rough: result.add qRow("Friction coefficient", "mu", e.mu, "a number, a letter, or ? for the smallest μ that holds", "μ", "0.3")
  of "block":
    result.add qRow("Mass or weight", "mass", e.mass, "5 kg, or a weight such as 49 N; ? to find it", "m", "5 kg")
    result.add check("Top surface rough (for a block on top)", "rough", e.rough)
    if e.rough: result.add qRow("Friction coefficient on top", "mu", e.mu, "", "μ", "0.3")
    result.add "<p class=\"muted\">" & (if e.body != 0: "Resting on the " & el(e.body).kind & ". Drag it along the surface, or far away to lift it off." else: "Hanging free. Drag it onto a surface to rest it there.") & "</p>"
  of "knot":
    result.add textRow("Name", "name", e.name)
    result.add qRow("Weight hanging on it", "mass", e.mass, "leave empty for a massless knot", "W", "100 N")
  of "pulley":
    result.add textRow("Name", "name", e.name)
    result.add check("Fixed axle", "fixed", e.fixed)
    if e.fixed: result.add check("Also find the axle force", "axle", e.axle)
    else: result.add qRow("Mass", "mass", e.mass, "leave empty for a massless pulley", "m_p", "")
    result.add textRow("Radius (m)", "radius", fmtNum(e.w))
  of "beam":
    result.add textRow("End names", "name", e.name, "AB")
    result.add qRow("Mass or weight", "mass", e.mass, "leave empty for a massless beam", "m", "")
    result.add qRow("Length", "len", Q(sym: e.len.sym, val: fmtNum(beamLen(e)) & " m"), "a letter keeps it symbolic; the number comes from the drawing", "L", "")
    result.add qRow("Angle with the horizontal", "ang", Q(sym: e.ang.sym, val: e.ang.val), "for a tilted beam, e.g. a ladder", "θ", "")
  of "pin", "roller", "fixed", "pt":
    result.add textRow("Name", "name", e.name)
    if e.body != 0: result.add qRow("Distance from end " & (if el(e.body).name.len > 0: $el(e.body).name[0] else: "A"), "pos",
                                     Q(sym: e.pos.sym, val: fmtNum(e.s) & " m"), "a letter keeps it symbolic", "a", "")
    if e.kind == "roller": result.add qRow("Reaction direction", "ang", e.ang, "90° pushes straight up", "", "90°")
    if e.kind in ["pin", "roller", "fixed"]:
      let nm = if e.name.len > 0: e.name else: "A"
      let given = "leave empty to find it; a value makes it known (then mark something else ? to find)"
      if e.kind == "roller":
        result.add valRow("Reaction, if known", "mag", e.mag.val, given)
      else:
        result.add valRow("Horizontal reaction " & symPlain(nm & "_x") & ", if known", "mag", e.mag.val, given & ". Positive is to the right.")
        result.add valRow("Vertical reaction " & symPlain(nm & "_y") & ", if known", "mag2", e.mag2.val, "positive is upward")
  of "spring":
    result.add qRow("Spring constant", "mag", e.mag, "e.g. 98 N/m, a letter, or ? to find it", "k", "100 N/m")
    result.add qRow("Extension", "mag2", e.mag2, "leave the value empty to find it; negative means compressed", "x", "")
  of "rope":
    result.add qRow("Tension", "mag", e.mag, "leave the value empty to find it", "T", "")
    if e.path.len == 2: result.add qRow("Angle with the horizontal", "ang", Q(sym: e.ang.sym, val: e.ang.val), "a letter keeps it symbolic", "α", "")
  of "force":
    result.add qRow("Size", "mag", e.mag, "100 N, a letter, or ? to find it", "P", "100 N")
    result.add qRow("Direction", "ang", e.ang, "degrees from +x: 0° right, 90° up, -90° down. Or drag the arrow's handle.", "", "-90°")
    if el(e.body).kind == "beam": result.add qRow("Distance from end A", "pos", Q(sym: e.pos.sym, val: fmtNum(e.s) & " m"), "", "a", "")
  of "couple":
    result.add qRow("Moment", "mag", e.mag, "e.g. 50 N·m", "M", "50 N·m")
    result.add check("Clockwise", "flip", e.flip)
  of "load":
    result.add qRow("Intensity at the start", "mag", e.mag, "e.g. 2 kN/m", "w", "2 kN/m")
    result.add qRow("Intensity at the end", "mag2", e.mag2, "empty for a uniform load", "", "")
  else: discard

proc renderSide() =
  let tabs = "<div class=\"tabs\"><button data-act=\"tab\" data-arg=\"problem\" class=\"" & (if tab == "problem": "on" else: "") &
             "\">Problem</button><button data-act=\"tab\" data-arg=\"solution\" class=\"" & (if tab == "solution": "on" else: "") &
             "\">Solution" & (if sol.msg.len > 0 and sol.bodies.len > 0: " <i class=\"dot bad\"></i>" elif sol.solved: " <i class=\"dot\"></i>" else: "") & "</button></div>"
  setHtml("side", tabs & "<div class=\"pane\">" & (if tab == "problem": propsHtml() else: solutionHtml()) & "</div>")

const toolList = [("select", "Select", "Select and move"), ("|", "Surfaces", ""), ("ground", "Ground", "Horizontal surface"),
  ("incline", "Incline", "Slope"), ("wall", "Wall", "Vertical surface"), ("ceiling", "Ceiling", "For hanging things"),
  ("|", "Bodies", ""), ("block", "Block", "Click on a surface to rest it there"), ("knot", "Knot", "Where ropes meet"),
  ("pulleyF", "Fixed pulley", ""), ("pulleyM", "Movable pulley", ""), ("beam", "Beam", "Click both ends"),
  ("|", "Connect", ""), ("rope", "Rope", "Click start, pulleys, then end"), ("spring", "Spring", "Click both ends"), ("pt", "Anchor point", "A fixed point or a point on a beam"),
  ("|", "Supports", ""), ("pin", "Pin", "Click on a beam"), ("roller", "Roller", "Click on a beam"), ("fixed", "Fixed end", "Click on a beam end"),
  ("|", "Loads", ""), ("force", "Force", "Click on a body"), ("couple", "Couple", "Click on a beam"), ("load", "Distributed", "Click on a beam")]

proc icon(t: string): string =
  let body = case t
    of "select": "<path d=\"M6 3l12 9-5 1 3 6-2 1-3-6-4 4z\"/>"
    of "ground": "<path d=\"M2 12h20M5 12l-3 5M10 12l-3 5M15 12l-3 5M20 12l-3 5\"/>"
    of "incline": "<path d=\"M3 19h18V6z\"/>"
    of "wall": "<path d=\"M12 2v20M12 5l-5-3M12 10l-5-3M12 15l-5-3M12 20l-5-3\"/>"
    of "ceiling": "<path d=\"M2 8h20M5 8l-3-5M10 8l-3-5M15 8l-3-5M20 8l-3-5M12 8v8\"/><circle cx=\"12\" cy=\"18\" r=\"2\"/>"
    of "block": "<rect x=\"5\" y=\"8\" width=\"14\" height=\"10\" rx=\"1\"/><path d=\"M2 18h20\"/>"
    of "knot": "<path d=\"M12 12L4 4M12 12l8-8M12 12v9\"/><circle cx=\"12\" cy=\"12\" r=\"2.5\"/>"
    of "pulleyF": "<path d=\"M12 2v8\"/><circle cx=\"12\" cy=\"13\" r=\"5\"/><path d=\"M7 13v9M17 13v9\"/>"
    of "pulleyM": "<circle cx=\"12\" cy=\"9\" r=\"5\"/><path d=\"M7 9V2M17 9V2M12 14v5\"/><rect x=\"9\" y=\"19\" width=\"6\" height=\"4\"/>"
    of "beam": "<path d=\"M3 11h18\" stroke-width=\"4\"/><path d=\"M5 14l-2 5h4zM19 14l-2 5h4z\"/>"
    of "rope": "<path d=\"M4 21V9a4 4 0 0 1 8 0v12\"/><circle cx=\"8\" cy=\"9\" r=\"4\"/>"
    of "spring": "<path d=\"M12 2v3l5 2-10 3 10 3-10 3 10 3-5 2v3\"/>"
    of "pt": "<circle cx=\"12\" cy=\"12\" r=\"4\"/><path d=\"M12 2v5M12 17v5M2 12h5M17 12h5\"/>"
    of "pin": "<path d=\"M12 7l-6 10h12zM4 20h16\"/><circle cx=\"12\" cy=\"7\" r=\"2\"/>"
    of "roller": "<path d=\"M12 5l-6 9h12z\"/><circle cx=\"8\" cy=\"17\" r=\"2\"/><circle cx=\"16\" cy=\"17\" r=\"2\"/><path d=\"M4 21h16\"/>"
    of "fixed": "<path d=\"M6 3v18M6 6l-3-3M6 11l-3-3M6 16l-3-3M6 12h15\" />"
    of "force": "<path d=\"M4 20L18 6M18 6h-7M18 6v7\"/>"
    of "couple": "<path d=\"M18 12a6 6 0 1 1-3-5.2M15 3v4h4\"/>"
    of "load": "<path d=\"M3 6h18M6 6v9M12 6v9M18 6v9M4 13l2 3 2-3M10 13l2 3 2-3M16 13l2 3 2-3M3 20h18\"/>"
    else: ""
  "<svg viewBox=\"0 0 24 24\" aria-hidden=\"true\">" & body & "</svg>"

proc renderPalette() =
  var h = ""
  for (t, label, tip) in toolList:
    if t == "|": h.add "<div class=\"grp\">" & label & "</div>"
    else: h.add "<button class=\"tool" & (if tool == t: " on" else: "") & "\" data-act=\"tool\" data-arg=\"" & t & "\" title=\"" &
                esc(if tip.len > 0: tip else: label) & "\">" & icon(t) & "<span>" & label & "</span></button>"
  setHtml("palette", h)

proc hintText(): string =
  case tool
  of "spring": (if ropePath.len == 0: "Spring: click where it starts (a body, a beam point, or anywhere for a fixed anchor)." else: "Click where it ends. Esc cancels.")
  of "rope": (if ropePath.len == 0: "Rope: click where it starts (a body, a beam point, or anywhere for a fixed anchor)."
              else: "Click each pulley it passes over, then where it ends. Click the same pulley twice to hook the rope to its axle. Esc cancels.")
  of "beam": (if beamPending: "Click where end B goes." else: "Beam: click where end A goes.")
  of "select": (if selected > 0: "Drag to move. Drag the small squares to resize or turn. Delete removes it." else: "Pick a tool, or click something to edit it. Drag the background to pan, scroll to zoom.")
  of "block": "Click on a surface to rest the block on it, or in the air to hang it."
  of "pin", "roller", "fixed", "couple", "load": "Click on a beam."
  of "force": "Click on a block, knot, pulley or beam."
  else: "Click to place."

proc renderHint() = setHtml("hint", esc(hintText()))

proc renderAll() =
  renderPalette(); renderStage(); renderSide(); renderHint()

# ── changes

proc snapshot(): string = toJsonStr(scene)

proc commit(before: string) =
  let now = snapshot()
  if now == before: return
  undoStack.add before
  if undoStack.len > 200: undoStack.delete(0)
  redoStack.setLen 0
  save(SaveKey, now)
  resolve()

proc fit() = fitCam()

proc loadScene(s: Scene) =
  scene = s
  if scene.g.len == 0: scene.g = "9.81"
  for e in scene.els: scene.nextId = max(scene.nextId, e.id)
  selected = 0; marks.setLen 0; ropePath.setLen 0; beamPending = false
  fit()

proc deleteEl(id: int) = removeEl(id)

# ── hit testing

proc distSeg(p, a, b: Vec): float =
  let ab = b - a
  let t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-12), 0, 1)
  vlen(p - (a + ab * t))

proc hitEl(p: Vec; kinds: openArray[string] = []): int =
  let tol = 9 / cam.s
  var best = 0
  var bestD = 1e9
  var bestRank = 99
  for e in scene.els:
    if kinds.len > 0 and e.kind notin kinds: continue
    var d = 1e9
    var rank = 5
    case e.kind
    of "force", "couple", "load":
      rank = 0
      for (_, h) in handlesOf(e): d = min(d, vlen(p - h) - tol)
      if e.kind == "force":
        let tgt = el(e.body)
        let dd = dirOf(angDeg(e.ang, -90))
        let a = if tgt.kind == "beam": onBeam(tgt, e.s) else: nodePos(tgt.id)
        let b = if tgt.kind == "beam": a - dd * (70 / cam.s) else: a + dd * (88 / cam.s)
        d = min(d, distSeg(p, a, b))
      elif e.kind == "couple": d = min(d, abs(vlen(p - onBeam(el(e.body), e.s)) - 22 / cam.s))
      else: d = min(d, distSeg(p, onBeam(el(e.body), e.s) + (0.0, 30 / cam.s), onBeam(el(e.body), e.s2) + (0.0, 30 / cam.s)) - 12 / cam.s)
    of "knot", "pt", "pin", "roller", "fixed":
      rank = 1; d = vlen(p - nodePos(e.id)) - 4 / cam.s
    of "pulley":
      rank = 2; d = max(0.0, vlen(p - (e.x, e.y)) - e.w)
    of "block":
      rank = 2
      let (c, f) = blockPose(e)
      let q = p - c
      let u = abs(dot(q, f.t)) - e.w / 2
      let v = abs(dot(q, f.n)) - e.h / 2
      d = max(max(u, v), 0.0)
    of "beam": rank = 3; d = distSeg(p, beamA(e), beamB(e)) - 4 / cam.s
    of "rope", "spring":
      rank = 3
      for sg in ropeGeo(e).segs: d = min(d, distSeg(p, sg.a, sg.b))
    of "incline":
      rank = 4
      let f = frameOf(e)
      let along = dot(p - f.o, f.t)
      let above = dot(p - f.o, f.n)
      d = if along >= 0 and along <= f.len and above <= 0 and p.y >= e.y: 0.0 else: abs(above)
    of "ground", "ceiling": rank = 4; d = distSeg(p, (e.x, e.y), (e.x2, e.y))
    of "wall": rank = 4; d = distSeg(p, (e.x, e.y), (e.x, e.y2))
    else: discard
    if d <= tol and (rank < bestRank or (rank == bestRank and d < bestD)):
      best = e.id; bestD = d; bestRank = rank
  best

proc nearBeam(p: Vec; s: var float): int =
  let tol = 14 / cam.s
  for e in scene.els:
    if e.kind != "beam": continue
    if distSeg(p, beamA(e), beamB(e)) <= tol:
      let L = beamLen(e)
      s = clamp(snap(dot(p - beamA(e), beamU(e))), 0, L)
      if s < 0.25: s = 0
      if L - s < 0.25: s = L
      return e.id
  0

proc restOn(p: Vec; h: float; sup: var int; s: var float): bool =
  ## the surface a block placed at p would rest on
  var best = 0.7
  for e in scene.els:
    if e.kind notin ["ground", "incline", "block"]: continue
    let f = frameOf(e)
    let along = dot(p - f.o, f.t)
    let lim = if e.kind == "block": e.w / 2 else: f.len
    let lo = if e.kind == "block": -lim else: 0.0
    if along < lo or along > lim: continue
    let above = dot(p - f.o, f.n) - h / 2
    if above > -0.3 and above < best:
      best = above; sup = e.id; s = snap(along, 0.05)
  sup != 0

proc alignHanging(id: int) =
  ## a free block on the end of a rope hangs straight below the pulley or point it hangs from
  let i = idx(id)
  if i < 0 or scene.els[i].kind != "block" or scene.els[i].body != 0: return
  for r in scene.els:
    if r.kind notin ["rope", "spring"] or r.path.len < 2: continue
    for (endI, nbI) in [(0, 1), (r.path.high, r.path.high - 1)]:
      if r.path[endI] != id: continue
      let nb = el(r.path[nbI])
      let b = scene.els[i]
      let at = nodePos(nb.id)
      var x = at.x
      if nb.kind == "pulley": x = nb.x + (if b.x >= nb.x: nb.w else: -nb.w)
      elif nb.kind notin ["pt", "knot"]: continue
      if abs(b.x - x) < 0.6 and b.y < at.y: scene.els[i].x = x

# ── tools

proc place(p: Vec; free: bool) =
  let before = snapshot()
  let q = snapV(p, free)
  var made = 0
  case tool
  of "ground": made = add El(kind: "ground", x: q.x - 3, x2: q.x + 3, y: q.y, mu: Q(sym: "mu", val: "0.3"))
  of "ceiling": made = add El(kind: "ceiling", x: q.x - 2, x2: q.x + 2, y: q.y)
  of "wall": made = add El(kind: "wall", x: q.x, y: q.y, y2: q.y + 3, mu: Q(sym: "mu", val: "0.3"))
  of "incline": made = add El(kind: "incline", x: q.x, y: q.y, w: 4, ang: Q(sym: "theta", val: "30°"), mu: Q(sym: "mu", val: "0.3"))
  of "block":
    var sup = 0
    var s = 0.0
    let m = Q(sym: nextSym("m"), val: "5 kg")
    if restOn(p, 0.5, sup, s): made = add El(kind: "block", body: sup, s: s, w: 0.8, h: 0.5, mass: m)
    else: made = add El(kind: "block", x: q.x, y: q.y, w: 0.6, h: 0.5, mass: m)
  of "knot": made = add El(kind: "knot", x: q.x, y: q.y, name: nextName())
  of "pulleyF", "pulleyM": made = add El(kind: "pulley", x: q.x, y: q.y, w: 0.25, fixed: tool == "pulleyF", name: nextName())
  of "pt":
    var s = 0.0
    let bm = nearBeam(p, s)
    made = if bm != 0: add El(kind: "pt", body: bm, s: s, name: nextName()) else: add El(kind: "pt", x: q.x, y: q.y, name: nextName())
  of "pin", "roller", "fixed", "couple", "load":
    var s = 0.0
    let bm = nearBeam(p, s)
    if bm == 0: return
    let L = beamLen(el(bm))
    case tool
    of "couple": made = add El(kind: "couple", body: bm, s: s, mag: Q(sym: nextSym("M"), val: "50 N·m"))
    of "load": made = add El(kind: "load", body: bm, s: max(0.0, s - L / 4), s2: min(L, s + L / 4), mag: Q(sym: "w", val: "2 kN/m"))
    else: made = add El(kind: tool, body: bm, s: s, name: nextName(), ang: Q(val: (if tool == "roller": "90°" else: "")))
  of "force":
    let id = hitEl(p, ["block", "knot", "pulley", "beam"])
    if id == 0: return
    let tgt = el(id)
    var s = 0.0
    if tgt.kind == "beam": discard nearBeam(p, s)
    made = add El(kind: "force", body: id, s: s, mag: Q(sym: nextSym("P"), val: "100 N"),
                  ang: Q(val: (if tgt.kind == "beam": "-90°" else: "0°")))
  of "beam":
    if not beamPending:
      beamA0 = q; beamPending = true; renderHint(); return
    beamPending = false
    if vlen(q - beamA0) < 0.2: return
    let n1c = nextName()
    let tmp = add El(kind: "pt", name: n1c)
    let n2c = nextName()
    scene.els = scene.els.filterIt(it.id != tmp)
    made = add El(kind: "beam", x: beamA0.x, y: beamA0.y, x2: q.x, y2: q.y, name: n1c & n2c)
  else: return
  if made != 0:
    selected = made
    tool = "select"
    commit(before)
    renderAll()

proc ropeClick(p: Vec; free: bool) =
  var id = hitEl(p, ["block", "knot", "pulley", "pt"])
  if id == 0:
    var s = 0.0
    let bm = nearBeam(p, s)
    let before = snapshot()
    discard before
    let q = snapV(p, free)
    id = if bm != 0: add El(kind: "pt", body: bm, s: s, name: nextName()) else: add El(kind: "pt", x: q.x, y: q.y, name: nextName())
  let e = el(id)
  if tool == "spring" and ropePath.len == 1 and id != ropePath[0]:
    let before = snapshot()
    let s = add El(kind: "spring", path: @[ropePath[0], id], mag: Q(sym: nextSym("k"), val: "100 N/m"), mag2: Q(sym: nextSym("x"), val: ""))
    for n in [ropePath[0], id]: alignHanging(n)
    ropePath.setLen 0
    selected = s
    tool = "select"
    commit(before)
    renderAll()
    return
  if ropePath.len == 0:
    ropePath.add id
  elif e.kind == "pulley" and id != ropePath[^1]:
    ropePath.add id
  else:
    if id != ropePath[^1] or e.kind == "pulley":
      if id != ropePath[^1]: ropePath.add id
    if ropePath.len >= 2:
      let before = snapshot()
      var t = Q(sym: nextSym("T"), val: "")
      if t.sym == "T" : t.sym = ""
      let r = add El(kind: "rope", path: ropePath)
      if t.sym.len > 0:
        for x in scene.els.mitems:
          if x.id == r: x.mag = t
      for id in ropePath: alignHanging(id)
      ropePath.setLen 0
      selected = r
      tool = "select"
      commit(before)
      renderAll()
      return
  renderStage(); renderHint()

proc setTool(t: string) =
  tool = t
  ropePath.setLen 0; beamPending = false
  if t != "select": selected = 0
  renderAll()

# ── dragging

proc applyDrag(p: Vec; free: bool) =
  let i = idx(drag.id)
  if i < 0: return
  let o = drag.orig
  let dlt = p - drag.press
  let dq: Vec = if free: dlt else: (snap(dlt.x), snap(dlt.y))
  var e = o
  if drag.kind == "handle":
    let q = snapV(p, free)
    case e.kind
    of "ground", "ceiling": (if drag.handle == "a": e.x = min(q.x, e.x2 - 0.5) else: e.x2 = max(q.x, e.x + 0.5))
    of "wall": (if drag.handle == "a": e.y = min(q.y, e.y2 - 0.5) else: e.y2 = max(q.y, e.y + 0.5))
    of "beam":
      if drag.handle == "a": (e.x = q.x; e.y = q.y) else: (e.x2 = q.x; e.y2 = q.y)
      let L = beamLen(e)
      for x in scene.els.mitems:
        if x.body == e.id and x.kind != "block": x.s = min(x.s, L); x.s2 = min(x.s2, L)
    of "incline":
      if e.flip: (let right = o.x + o.w; e.x = min(q.x, right - 0.5); e.w = right - e.x) else: e.w = max(0.5, q.x - e.x)
    of "load":
      let bm = el(e.body)
      let s = clamp(snap(dot(p - beamA(bm), beamU(bm))), 0, beamLen(bm))
      if drag.handle == "s1": e.s = s else: e.s2 = s
    of "force":
      let tgt = el(e.body)
      let a = if tgt.kind == "beam": onBeam(tgt, e.s) else: nodePos(tgt.id)
      var deg = if tgt.kind == "beam": degOf(a - p) else: degOf(p - a)
      if not free: deg = round(deg / 5) * 5
      e.ang.val = fmtNum(deg, 4) & "°"
    else: discard
  else:
    case e.kind
    of "ground", "ceiling": e.x = o.x + dq.x; e.x2 = o.x2 + dq.x; e.y = o.y + dq.y
    of "wall": e.x = o.x + dq.x; e.y = o.y + dq.y; e.y2 = o.y2 + dq.y
    of "incline", "knot", "pulley": e.x = o.x + dq.x; e.y = o.y + dq.y
    of "pt":
      if e.body == 0: e.x = o.x + dq.x; e.y = o.y + dq.y
      else: (let bm = el(e.body); e.s = clamp(snap(dot(p - beamA(bm), beamU(bm))), 0, beamLen(bm)))
    of "pin", "roller", "fixed", "force", "couple":
      let bm = el(e.body)
      if bm.kind == "beam": e.s = clamp(snap(dot(p - beamA(bm), beamU(bm))), 0, beamLen(bm))
    of "load":
      let bm = el(e.body)
      let shift = snap(dot(dlt, beamU(bm)))
      let lo = min(o.s, o.s2)
      let hi = max(o.s, o.s2)
      let k = clamp(shift, -lo, beamLen(bm) - hi)
      e.s = o.s + k; e.s2 = o.s2 + k
    of "beam": e.x = o.x + dq.x; e.y = o.y + dq.y; e.x2 = o.x2 + dq.x; e.y2 = o.y2 + dq.y
    of "block":
      let target = (let c0 = (if o.body != 0: blockPose(o)[0] else: (o.x, o.y)); c0 + dlt)
      var sup = 0
      var s = 0.0
      scene.els[i].body = 0
      if restOn(target, o.h, sup, s) and sup != o.id:
        e.body = sup; e.s = s; e.w = (if e.w < 0.7 and el(sup).kind != "block": 0.8 else: e.w)
      else:
        e.body = 0
        let q = snapV(target, free)
        e.x = q.x; e.y = q.y
    else: discard
  scene.els[i] = e
  if e.kind == "block" and not free: alignHanging(e.id)

proc pointer(kind: int) =
  let px: Vec = (evData[0], evData[1])
  let free = (int(evData[8]) and 1) != 0
  let p = wp(px)
  mouse = snapV(p, free)
  case kind
  of 3:   # down
    let button = int(evData[4])
    if button == 1 or button == 2:
      drag = Drag(active: true, kind: "pan", pressPx: px, cam0: cam); return
    case tool
    of "select":
      if selected > 0 and has(selected):
        for (h, hp) in handlesOf(el(selected)):
          if vlen(px - sp(hp)) <= 9:
            drag = Drag(active: true, kind: "handle", handle: h, id: selected, press: p, orig: el(selected), before: snapshot())
            return
      let id = hitEl(p)
      if id != 0:
        let changed = id != selected
        selected = id; marks.setLen 0
        drag = Drag(active: true, kind: (if el(id).kind == "rope": "none" else: "move"), id: id, press: p, orig: el(id), before: snapshot())
        if changed: renderSide(); renderStage(); renderHint()
      else:
        if selected != 0 or marks.len > 0:
          selected = 0; marks.setLen 0; renderSide(); renderStage(); renderHint()
        drag = Drag(active: true, kind: "pan", pressPx: px, cam0: cam)
    of "rope", "spring": ropeClick(p, free)
    else: place(p, free)
  of 4:   # move
    if drag.active:
      if drag.kind == "pan":
        cam.ox = drag.cam0.ox + px.x - drag.pressPx.x
        cam.oy = drag.cam0.oy + px.y - drag.pressPx.y
        renderStage()
      elif drag.kind in ["move", "handle"]:
        if not drag.moved and vlen(p - drag.press) * cam.s < 3: return
        drag.moved = true
        applyDrag(p, free)
        resolve()
        renderStage()
    elif tool in ["rope", "spring", "beam"] and (ropePath.len > 0 or beamPending): renderStage()
  of 5:   # up
    if drag.active and drag.moved and drag.kind in ["move", "handle"]:
      commit(drag.before)
      renderSide(); renderStage()
    drag.active = false
  else: discard

proc zoomAt(px: Vec; factor: float) =
  let w = wp(px)
  cam.s = clamp(cam.s * factor, 15, 260)
  cam.ox = px.x - w.x * cam.s
  cam.oy = px.y + w.y * cam.s
  renderStage()

# ── fields and actions

proc setField(name, value: string) =
  let before = snapshot()
  if name == "title": scene.title = value; commit(before); renderSide(); return
  if name == "g": scene.g = (if value.strip.len == 0: "9.81" else: value.strip); commit(before); renderAll(); return
  if name == "example":
    let k = try: parseInt(value) except ValueError: -1
    if k >= 0 and k < examples.len:
      examples[k].make()
      loadScene(scene)
      undoStack.add before; redoStack.setLen 0
      save(SaveKey, snapshot())
      resolve()
      tab = "solution"
      renderAll()
    return
  let i = idx(selected)
  if i < 0: return
  var e = scene.els[i]
  let on = value == "1" or value == "true"
  let parts = name.split('.')
  proc setQ(q: var Q) =
    if parts.len == 2 and parts[1] == "sym": q.sym = value.strip
    elif parts.len == 2: q.val = value.strip
  case parts[0]
  of "mass": setQ(e.mass)
  of "mu": setQ(e.mu)
  of "mag": setQ(e.mag)
  of "mag2": setQ(e.mag2)
  of "ang":
    setQ(e.ang)
    # a rope at a given angle: move its fixed end onto that line
    if e.kind == "rope" and parts.len == 2 and parts[1] == "val" and e.path.len == 2:
      let r = readQ(value, dNone)
      if r.given:
        for (a, b) in [(e.path[0], e.path[1]), (e.path[1], e.path[0])]:
          let k = idx(b)
          if k >= 0 and scene.els[k].kind == "pt" and scene.els[k].body == 0:
            let pa = nodePos(a)
            let v = nodePos(b) - pa
            let L = vlen(v)
            let ang = r.value * PI / 180
            scene.els[k].x = pa.x + (if v.x < 0: -1.0 else: 1.0) * L * cos(ang)
            scene.els[k].y = pa.y + (if v.y < 0: -1.0 else: 1.0) * L * sin(ang)
            break
    if e.kind == "beam" and parts.len == 2 and parts[1] == "val":
      let r = readQ(value, dNone)
      if r.given:
        let L = beamLen(e)
        let v = beamB(e) - beamA(e)
        e.x2 = e.x + (if v.x < 0: -1.0 else: 1.0) * L * cos(r.value * PI / 180)
        e.y2 = e.y + (if v.y < 0: -1.0 else: 1.0) * L * sin(r.value * PI / 180)
  of "len":
    if parts.len == 2 and parts[1] == "sym": e.len.sym = value.strip
    else:
      let r = readQ(value, dLen)
      if r.given and r.value > 0.1:
        let u = beamU(e)
        e.x2 = e.x + u.x * r.value; e.y2 = e.y + u.y * r.value
  of "pos":
    if parts.len == 2 and parts[1] == "sym": e.pos.sym = value.strip
    else:
      let r = readQ(value, dLen)
      if r.given and e.body != 0: e.s = clamp(r.value, 0, beamLen(el(e.body)))
  of "name": e.name = value.strip
  of "radius": (try: e.w = clamp(parseFloat(value), 0.05, 2) except ValueError: discard)
  of "rough": e.rough = on
  of "fixed": e.fixed = on
  of "axle": e.axle = on
  of "flip": e.flip = on
  else: discard
  scene.els[i] = e
  commit(before)
  renderAll()

proc undo() =
  if undoStack.len == 0: return
  redoStack.add snapshot()
  scene = fromJsonStr(undoStack.pop())
  selected = 0
  save(SaveKey, snapshot()); resolve(); renderAll()

proc redo() =
  if redoStack.len == 0: return
  undoStack.add snapshot()
  scene = fromJsonStr(redoStack.pop())
  selected = 0
  save(SaveKey, snapshot()); resolve(); renderAll()

proc act(name, arg: string) =
  case name
  of "tool": setTool(arg)
  of "tab": tab = arg; renderSide()
  of "pick":
    let id = try: parseInt(arg) except ValueError: 0
    if id != 0 and has(id): selected = id; tab = "problem"; marks.setLen 0; renderAll()
  of "delete":
    if selected != 0:
      let before = snapshot()
      deleteEl(selected); selected = 0
      commit(before); renderAll()
  of "undo": undo()
  of "redo": redo()
  of "new":
    let before = snapshot()
    loadScene(Scene(title: "", g: "9.81"))
    commit(before); tab = "problem"; renderAll()
  of "fit": fit(); renderStage()
  of "zoomin": zoomAt((cam.w / 2, cam.h / 2), 1.25)
  of "zoomout": zoomAt((cam.w / 2, cam.h / 2), 0.8)
  of "forces": showForces = not showForces; setAttr("forcesBtn", "aria-pressed", $showForces); renderStage()
  of "hl":
    marks.setLen 0
    for s in arg.split(','):
      try: marks.add parseInt(s) except ValueError: discard
    renderStage()
  of "save": download((if scene.title.len > 0: scene.title else: "mechanics-problem") & ".json", "application/json", snapshot())
  of "open": pickFile()
  of "export":
    let svg = exportSvg(showForces, arg == "classic")
    download((if scene.title.len > 0: scene.title else: "mechanics-drawing") & ".svg", "image/svg+xml", svg)
  else: discard

proc key(k: string; ctrl, shift: bool): bool =
  ## true: the page should not handle the key itself
  if ctrl and (k == "z" or k == "Z"):
    if shift: redo() else: undo()
    return true
  if ctrl and (k == "y" or k == "Y"): redo(); return true
  case k
  of "Delete", "Backspace":
    if selected != 0: act("delete", ""); return true
  of "Escape":
    ropePath.setLen 0; beamPending = false
    if tool != "select": setTool("select") else: (selected = 0; marks.setLen 0; renderAll())
    return true
  else: discard
  false

proc startUi() =
  initExamples()
  var h = "<option value=\"\">Examples…</option>"
  for i, ex in examples: h.add "<option value=\"" & $i & "\">" & esc(ex.title) & "</option>"
  setHtml("examples", h)
  let saved = load(SaveKey)
  var ok = false
  if saved.len > 0:
    try:
      loadScene(fromJsonStr(saved)); ok = scene.els.len > 0
    except CatchableError: ok = false
  if not ok:
    examples[11].make(); loadScene(scene)
  resolve()
  tab = if sol.solved: "solution" else: "problem"
  renderAll()

proc on_event(kind, n: cint): cint {.exportc.} =
  let s = if n > 0: inStr[0 ..< n] else: ""
  guard:
    case kind
    of 1:
      let k = s.find('\x1f')
      if k >= 0: act(s[0 ..< k], s[k+1 .. ^1]) else: act(s, "")
    of 2:
      let k = s.find('\x1f')
      if k >= 0: setField(s[0 ..< k], s[k+1 .. ^1])
    of 3, 4, 5: pointer(kind)
    of 6:
      if key(s, evData[0] != 0, evData[1] != 0): return 1
    of 7: zoomAt((evData[0], evData[1]), (if evData[2] > 0: 0.9 else: 1.1))
    of 8:
      let first = cam.w == 800 and cam.h == 520
      cam.w = max(evData[0], 200); cam.h = max(evData[1], 200)
      if first: fit()
      renderStage()
    of 9:
      let before = snapshot()
      try:
        loadScene(fromJsonStr(s)); commit(before); tab = "solution"; renderAll()
      except CatchableError: setHtml("hint", "That file is not a QOQORO Mechanics problem.")
    else: discard
  0
