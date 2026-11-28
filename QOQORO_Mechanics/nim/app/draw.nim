# Included by mechanics.nim: SVG of the drawing, the solved forces laid over it, and free-body diagrams.

type Cam* = object
  s*, ox*, oy*: float       ## px per metre; screen position of the world origin
  w*, h*: float             ## stage size in px

var cam* = Cam(s: 70, ox: 300, oy: 380, w: 800, h: 520)

proc sp*(p: Vec): Vec = (cam.ox + p.x * cam.s, cam.oy - p.y * cam.s)
proc wp*(p: Vec): Vec = ((p.x - cam.ox) / cam.s, (cam.oy - p.y) / cam.s)

proc n1(x: float): string = formatFloat(x, ffDecimal, 1)
proc pt(p: Vec): string = n1(p.x) & "," & n1(p.y)

proc esc*(s: string): string =
  s.multiReplace(("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"))

const texWords = [("\\theta", "θ"), ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\phi", "φ"),
                  ("\\mu", "μ"), ("\\omega", "ω"), ("\\tau", "τ"), ("\\sigma", "σ"), ("\\lambda", "λ"),
                  ("\\delta", "δ"), ("\\rho", "ρ"), ("\\psi", "ψ"), ("\\eta", "η"), ("\\sin", "sin "), ("\\cos", "cos "),
                  ("\\left(", "("), ("\\right)", ")"), ("\\,", " "), ("\\cdot", "·"), ("^\\circ", "°")]

proc texSvg*(t: string): string =
  ## a short TeX name ("m_{1} g", "N_{A}") as SVG text with subscripts
  var s = t
  for (a, b) in texWords: s = s.replace(a, b)
  s = s.replace("{", "").replace("}", "")
  var i = 0
  while i < s.len:
    if s[i] == '_' and i + 1 < s.len:
      var j = i + 1
      while j < s.len and s[j] notin {' ', '_', '^', '(', ')'}: inc j
      result.add "<tspan class=\"sub\" dy=\"4\">" & esc(s[i+1 ..< j]) & "</tspan><tspan dy=\"-4\">​</tspan>"
      i = j
    elif s[i] == '^' and i + 1 < s.len:
      result.add "<tspan class=\"sub\" dy=\"-6\">" & esc($s[i+1]) & "</tspan><tspan dy=\"6\">​</tspan>"
      i += 2
    else:
      result.add esc($s[i]); inc i

proc plainSvg*(p: string): string = texSvg(symTex(p))

proc text*(p: Vec; s: string; cls = ""; anchor = "middle"; raw = false): string =
  "<text x=\"" & n1(p.x) & "\" y=\"" & n1(p.y) & "\" text-anchor=\"" & anchor & "\" class=\"" & cls & "\">" &
    (if raw: s else: esc(s)) & "</text>"

proc arrow*(tail, head: Vec; cls: string; w = 2.2): string =
  let d = unit(head - tail)
  let n = perp(d)
  let L = 11.0
  let base = head - d * L
  "<g class=\"" & cls & "\"><line x1=\"" & n1(tail.x) & "\" y1=\"" & n1(tail.y) & "\" x2=\"" & n1(base.x) & "\" y2=\"" &
    n1(base.y) & "\" stroke-width=\"" & n1(w) & "\"/><path d=\"M" & pt(head) & "L" & pt(base + n * 5) & "L" &
    pt(base - n * 5) & "Z\"/></g>"

proc hatch(a, b: Vec; side: Vec; cls = "hatch"): string =
  ## short slanted ticks along a screen line, on the given side
  let L = vlen(b - a)
  let d = unit(b - a)
  var k = 0.0
  result = "<g class=\"" & cls & "\">"
  while k <= L:
    let p = a + d * k
    result.add "<line x1=\"" & n1(p.x) & "\" y1=\"" & n1(p.y) & "\" x2=\"" & n1(p.x + side.x * 9 - d.x * 7) &
               "\" y2=\"" & n1(p.y + side.y * 9 - d.y * 7) & "\"/>"
    k += 10
  result.add "</g>"

proc screenDir(v: Vec): Vec = (v.x, -v.y)

proc qLabel(q: Q): string =
  ## "m₁ = 5 kg", "P", "? "
  let s = q.sym.strip
  let v = q.val.strip
  if s.len > 0 and v.len > 0: symPlain(s) & " = " & v
  elif s.len > 0: symPlain(s)
  else: v

# ── the drawing

proc grid(): string =
  result = "<g class=\"grid\">"
  let a = wp((0.0, cam.h))
  let b = wp((cam.w, 0.0))
  let step = if cam.s > 45: 0.5 else: 1.0
  var x = floor(a.x / step) * step
  while x <= b.x:
    let sx = sp((x, 0.0)).x
    result.add "<line class=\"" & (if abs(x - round(x)) < 1e-6: "major" else: "minor") & "\" x1=\"" & n1(sx) &
               "\" y1=\"0\" x2=\"" & n1(sx) & "\" y2=\"" & n1(cam.h) & "\"/>"
    x += step
  var y = floor(a.y / step) * step
  while y <= b.y:
    let sy = sp((0.0, y)).y
    result.add "<line class=\"" & (if abs(y - round(y)) < 1e-6: "major" else: "minor") & "\" x1=\"0\" y1=\"" & n1(sy) &
               "\" x2=\"" & n1(cam.w) & "\" y2=\"" & n1(sy) & "\"/>"
    y += step
  result.add "</g>"

proc ceilingAbove(p: Vec): float =
  result = NaN
  for e in scene.els:
    if e.kind == "ceiling" and p.x >= e.x - 0.01 and p.x <= e.x2 + 0.01 and e.y > p.y:
      if result.isNaN or e.y < result: result = e.y

proc drawEl(e: El; sel: bool): string =
  let cls = (if sel: " sel" else: "")
  let tag = "<g data-id=\"" & $e.id & "\" class=\"el k-" & e.kind & cls & "\">"
  case e.kind
  of "ground", "ceiling":
    let a = sp((e.x, e.y))
    let b = sp((e.x2, e.y))
    result = tag & hatch(a, b, (if e.kind == "ground": (0.0, 1.0) else: (0.0, -1.0))) &
             "<line class=\"surf" & (if e.rough: " rough" else: "") & "\" x1=\"" & n1(a.x) & "\" y1=\"" & n1(a.y) &
             "\" x2=\"" & n1(b.x) & "\" y2=\"" & n1(b.y) & "\"/>"
    if e.rough: result.add text(b + (-6.0, -8.0), "μ" & (if e.mu.val.len > 0: " = " & e.mu.val else: ""), "tag", "end")
    result.add "</g>"
  of "wall":
    let a = sp((e.x, e.y))
    let b = sp((e.x, e.y2))
    result = tag & hatch(b, a, (if e.flip: (1.0, 0.0) else: (-1.0, 0.0))) & "<line class=\"surf" & (if e.rough: " rough" else: "") &
             "\" x1=\"" & n1(a.x) & "\" y1=\"" & n1(a.y) & "\" x2=\"" & n1(b.x) & "\" y2=\"" & n1(b.y) & "\"/></g>"
  of "incline":
    let h = inclineH(e)
    let p0 = sp((e.x, e.y))
    let p1 = sp((e.x + e.w, e.y))
    let top = if e.flip: sp((e.x, e.y + h)) else: sp((e.x + e.w, e.y + h))
    let foot = if e.flip: p1 else: p0
    result = tag & "<path class=\"wedge\" d=\"M" & pt(p0) & "L" & pt(p1) & "L" & pt(top) & "Z\"/>" &
             "<line class=\"surf" & (if e.rough: " rough" else: "") & "\" x1=\"" & n1(foot.x) & "\" y1=\"" & n1(foot.y) &
             "\" x2=\"" & n1(top.x) & "\" y2=\"" & n1(top.y) & "\"/>"
    let a = angDeg(e.ang) * PI / 180
    let r = 34.0
    let sgn = if e.flip: -1.0 else: 1.0
    let q = foot + (sgn * r * cos(a), -r * sin(a))
    result.add "<path class=\"dim\" d=\"M" & pt(foot + (sgn * r, 0.0)) & "A" & n1(r) & "," & n1(r) & " 0 0 " &
               (if e.flip: "1" else: "0") & " " & pt(q) & "\"/>"
    let lab = if e.ang.sym.len > 0: symPlain(e.ang.sym) & (if e.ang.val.len > 0: " = " & e.ang.val else: "") else: fmtNum(angDeg(e.ang)) & "°"
    result.add text(foot + (sgn * (r + 8), -6.0), lab, "tag", (if e.flip: "end" else: "start"))
    if e.rough:
      let mid = (foot + top) * 0.5
      result.add text(mid + (sgn * -14.0, -14.0), "μ" & (if e.mu.val.len > 0: " = " & e.mu.val else: ""), "tag", "middle")
    result.add "</g>"
  of "block":
    let (c, f) = blockPose(e)
    let t = f.t * (e.w / 2)
    let n = f.n * (e.h / 2)
    let cs = [sp(c - t - n), sp(c + t - n), sp(c + t + n), sp(c - t + n)]
    result = tag & "<path class=\"body\" d=\"M" & pt(cs[0]) & "L" & pt(cs[1]) & "L" & pt(cs[2]) & "L" & pt(cs[3]) & "Z\"/>" &
             text(sp(c) + (0.0, 5.0), qLabel(Q(sym: e.mass.sym, val: "")), "blab") & "</g>"
  of "knot":
    let p = sp((e.x, e.y))
    result = tag & "<circle class=\"knot\" cx=\"" & n1(p.x) & "\" cy=\"" & n1(p.y) & "\" r=\"5\"/>" &
             text(p + (10.0, 16.0), e.name, "tag", "start")
    if e.mass.sym.len > 0 or e.mass.val.len > 0: result.add text(p + (10.0, 32.0), qLabel(e.mass), "tag", "start")
    result.add "</g>"
  of "pulley":
    let p = sp((e.x, e.y))
    let r = e.w * cam.s
    result = tag
    if e.fixed:
      let cy = ceilingAbove((e.x, e.y))
      if not cy.isNaN: result.add "<line class=\"strut\" x1=\"" & n1(p.x) & "\" y1=\"" & n1(p.y) & "\" x2=\"" & n1(p.x) & "\" y2=\"" & n1(sp((0.0, cy)).y) & "\"/>"
      else: result.add "<path class=\"mount\" d=\"M" & pt(p) & "L" & pt(p + (-r * 0.9, r * 1.6)) & "L" & pt(p + (r * 0.9, r * 1.6)) & "Z\"/>"
    result.add "<circle class=\"sheave\" cx=\"" & n1(p.x) & "\" cy=\"" & n1(p.y) & "\" r=\"" & n1(r) & "\"/>" &
               "<circle class=\"axle\" cx=\"" & n1(p.x) & "\" cy=\"" & n1(p.y) & "\" r=\"3\"/>" &
               text(p + (r + 6, -r - 2), e.name, "tag", "start") & "</g>"
  of "beam":
    let a = sp(beamA(e))
    let b = sp(beamB(e))
    result = tag & "<line class=\"beam\" x1=\"" & n1(a.x) & "\" y1=\"" & n1(a.y) & "\" x2=\"" & n1(b.x) & "\" y2=\"" & n1(b.y) & "\"/>"
    let off = perp(unit(b - a)) * 16
    if e.name.len >= 2:
      result.add text(a - unit(b - a) * 12 + off * 0.2 + (0.0, -10.0), $e.name[0], "tag")
      result.add text(b + unit(b - a) * 12 + (0.0, -10.0), $e.name[1], "tag")
    if e.mass.sym.len > 0 or e.mass.val.len > 0: result.add text((a + b) * 0.5 + (0.0, -14.0), qLabel(e.mass), "tag")
    # dimensions along a level beam
    if abs(a.y - b.y) < 0.5:
      var ss = @[0.0, beamLen(e)]
      var names = initTable[int, string]()
      for x in scene.els:
        if x.body == e.id and x.kind in ["pin", "roller", "fixed", "force", "couple", "pt"]:
          ss.add x.s
          if x.pos.sym.len > 0: names[int(round(x.s * 100))] = symPlain(x.pos.sym)
        if x.body == e.id and x.kind == "load": ss.add x.s; ss.add x.s2
      ss.sort
      var u: seq[float]
      for v in ss:
        if u.len == 0 or v - u[^1] > 0.01: u.add v
      let y = max(a.y, b.y) + 78
      result.add "<g class=\"dim\">"
      for i, v in u:
        let x = sp(onBeam(e, v)).x
        result.add "<line x1=\"" & n1(x) & "\" y1=\"" & n1(y - 6) & "\" x2=\"" & n1(x) & "\" y2=\"" & n1(y + 6) & "\"/>"
        if i > 0:
          let x0 = sp(onBeam(e, u[i-1])).x
          result.add "<line x1=\"" & n1(x0) & "\" y1=\"" & n1(y) & "\" x2=\"" & n1(x) & "\" y2=\"" & n1(y) & "\"/>"
          let k = int(round(v * 100))
          let lab = if i == 1 and k in names: names[k] else: fmtNum(v - u[i-1]) & " m"
          result.add text(((x0 + x) / 2, y - 5), lab, "dimt")
      result.add "</g>"
      if e.len.sym.len > 0: result.add text(((a.x + b.x) / 2, y + 17), symPlain(e.len.sym) & " = " & fmtNum(beamLen(e)) & " m", "dimt")
    result.add "</g>"
  of "pin", "roller", "fixed":
    let p = sp(nodePos(e.id))
    result = tag
    if e.kind == "fixed":
      let bm = el(e.body)
      let u = screenDir(beamU(bm)) * (if e.s < 0.01: -1.0 else: 1.0)
      let n = perp(u)
      result.add "<line class=\"surf\" x1=\"" & n1((p + n * 26).x) & "\" y1=\"" & n1((p + n * 26).y) & "\" x2=\"" &
                 n1((p - n * 26).x) & "\" y2=\"" & n1((p - n * 26).y) & "\"/>" & hatch(p - n * 26, p + n * 26, u)
    else:
      let a = if e.kind == "roller": angDeg(e.ang, 90) else: 90.0
      let up = screenDir(dirOf(a))
      let side = perp(up)
      let base = p - up * 20
      result.add "<path class=\"support\" d=\"M" & pt(p - up * 6) & "L" & pt(base + side * 12) & "L" & pt(base - side * 12) & "Z\"/>"
      if e.kind == "roller":
        result.add "<circle class=\"support\" cx=\"" & n1((base + side * 6 - up * 4).x) & "\" cy=\"" & n1((base + side * 6 - up * 4).y) & "\" r=\"4\"/>" &
                   "<circle class=\"support\" cx=\"" & n1((base - side * 6 - up * 4).x) & "\" cy=\"" & n1((base - side * 6 - up * 4).y) & "\" r=\"4\"/>"
        result.add hatch(base - up * 8 + side * 16, base - up * 8 - side * 16, up * -1.0)
      else: result.add hatch(base + side * 16, base - side * 16, up * -1.0)
      result.add "<circle class=\"axle\" cx=\"" & n1(p.x) & "\" cy=\"" & n1(p.y) & "\" r=\"3.5\"/>"
    result.add text(p + (14.0, -12.0), e.name, "tag", "start") & "</g>"
  of "pt":
    let p = sp(nodePos(e.id))
    var dup = false
    if e.body != 0:
      let bm = el(e.body)
      if bm.name.len >= 2 and ((e.s < 1e-6 and e.name == $bm.name[0]) or (abs(e.s - beamLen(bm)) < 1e-6 and e.name == $bm.name[1])): dup = true
    result = tag & "<circle class=\"" & (if e.body == 0: "anchor" else: "knot") & "\" cx=\"" & n1(p.x) & "\" cy=\"" & n1(p.y) & "\" r=\"4.5\"/>" &
             (if dup: "" else: text(p + (9.0, -8.0), e.name, "tag", "start")) & "</g>"
  of "rope":
    let g = ropeGeo(e)
    var d = ""
    for i, sg in g.segs:
      let a = sp(sg.a)
      let b = sp(sg.b)
      d.add "M" & pt(a) & "L" & pt(b)
    for arc in g.arcs:
      let a = sp(arc.c + (cos(arc.a0), sin(arc.a0)) * arc.r)
      let b = sp(arc.c + (cos(arc.a1), sin(arc.a1)) * arc.r)
      var sweep = arc.a1 - arc.a0
      if arc.cw: (while sweep > 0: sweep -= 2 * PI) else: (while sweep < 0: sweep += 2 * PI)
      d.add "M" & pt(a) & "A" & n1(arc.r * cam.s) & "," & n1(arc.r * cam.s) & " 0 " & (if abs(sweep) > PI: "1" else: "0") &
            " " & (if arc.cw: "1" else: "0") & " " & pt(b)
    result = tag & "<path class=\"hit\" d=\"" & d & "\"/><path class=\"rope\" d=\"" & d & "\"/>"
    if g.segs.len > 0:
      let sg = g.segs[g.segs.len div 2]
      let m = sp((sg.a + sg.b) * 0.5)
      var nRopes, mine = 0
      for x in scene.els:
        if x.kind == "rope" and x.path.len >= 2:
          inc nRopes
          if x.id == e.id: mine = nRopes
      let lab = if e.mag.sym.len > 0: symPlain(e.mag.sym) elif nRopes > 1: symPlain("T_" & $mine) else: "T"
      result.add text(m + (8.0, -6.0), lab & (if e.mag.val.len > 0: " = " & e.mag.val else: ""), "rlab", "start")
    result.add "</g>"
  of "spring":
    let g = ropeGeo(e)
    if g.segs.len == 0: return ""
    let a = sp(g.segs[0].a)
    let b = sp(g.segs[0].b)
    let L = vlen(b - a)
    let u = unit(b - a)
    let n = perp(u)
    let lead = min(14.0, L * 0.15)
    var d = "M" & pt(a) & "L" & pt(a + u * lead)
    let coils = 10
    for i in 0 ..< coils:
      let t = lead + (L - 2 * lead) * (i.float + 0.5) / coils.float
      d.add "L" & pt(a + u * t + n * (if i mod 2 == 0: 7.0 else: -7.0))
    d.add "L" & pt(b - u * lead) & "L" & pt(b)
    let lab = (if e.mag.sym.len > 0: symPlain(e.mag.sym) else: "k") & (if e.mag.val.len > 0: " = " & e.mag.val else: "")
    result = "<g data-id=\"" & $e.id & "\" class=\"el k-spring" & cls & "\"><path class=\"hit\" d=\"M" & pt(a) & "L" & pt(b) &
             "\"/><path class=\"spring\" d=\"" & d & "\"/>" & text((a + b) * 0.5 + n * 16 + (0.0, 4.0), lab, "rlab", "start") & "</g>"
  of "force":
    let tgt = el(e.body)
    let p = if tgt.kind == "beam": sp(onBeam(tgt, e.s)) else: sp(nodePos(e.body))
    let d = screenDir(dirOf(angDeg(e.ang, -90)))
    let onBeamPush = tgt.kind == "beam"
    let tail = if onBeamPush: p - d * 70 else: p + d * 18
    let head = if onBeamPush: p - d * 3 else: p + d * 88
    var lab = qLabel(e.mag)
    if e.mag.val.strip == "?" and sol.solved:
      for f in sol.forces:
        if f.kind == fkApplied and f.el == e.id and not f.value.isNaN:
          lab = symPlain(e.mag.sym) & " = " & fmtVal(f.value, "N")
    result = tag & arrow(tail, head, "load") & text((if onBeamPush: tail - d * 12 else: head + d * 14) + (0.0, 4.0),
             lab & (if e.ang.sym.len > 0: "  (" & symPlain(e.ang.sym) & ")" else: ""), "llab") & "</g>"
  of "couple":
    let tgt = el(e.body)
    let p = sp(onBeam(tgt, e.s))
    let r = 22.0
    let a0 = if e.flip: 200.0 else: -20.0
    let a1 = if e.flip: -20.0 else: 200.0
    let s0 = p + (r * cos(a0 * PI / 180), -r * sin(a0 * PI / 180))
    let s1 = p + (r * cos(a1 * PI / 180), -r * sin(a1 * PI / 180))
    let tdir = (if e.flip: (sin(a1 * PI / 180), cos(a1 * PI / 180)) else: (-sin(a1 * PI / 180), -cos(a1 * PI / 180)))
    result = tag & "<g class=\"load\"><path fill=\"none\" stroke-width=\"2.2\" d=\"M" & pt(s0) & "A22,22 0 1 " &
             (if e.flip: "1" else: "0") & " " & pt(s1) & "\"/></g>" & arrow(s1 - tdir * 6, s1 + tdir * 6, "load") &
             text(p + (0.0, -r - 10), qLabel(e.mag), "llab") & "</g>"
  of "load":
    let tgt = el(e.body)
    let w1 = readQ(e.mag.val, dLoad).value
    let w2v = readQ(e.mag2.val, dLoad)
    let w2 = if e.mag2.val.strip.len > 0: w2v.value else: w1
    let mx = max(max(abs(w1), abs(w2)), 1e-9)
    let s1 = min(e.s, e.s2)
    let s2 = max(e.s, e.s2)
    result = tag & "<g class=\"load dl\">"
    var top: seq[Vec]
    let n = max(2, int((s2 - s1) * cam.s / 22))
    for i in 0..n:
      let s = s1 + (s2 - s1) * i.float / n.float
      let w = w1 + (w2 - w1) * (s - s1) / max(s2 - s1, 1e-9)
      let p = sp(onBeam(tgt, s))
      let hgt = 12 + 34 * abs(w) / mx
      top.add p + (0.0, -hgt)
      if hgt > 14: result.add arrow(p + (0.0, -hgt), p + (0.0, -3.0), "load", 1.4)
    var d = "M" & pt(top[0])
    for p in top[1 .. ^1]: d.add "L" & pt(p)
    result.add "<path fill=\"none\" stroke-width=\"1.6\" d=\"" & d & "\"/></g>"
    result.add text(top[top.len div 2] + (0.0, -8.0), qLabel(e.mag) & (if e.mag2.val.len > 0: " → " & qLabel(e.mag2) else: "") & "/m".replace("/m/m", "/m"), "llab").replace("/m/m", "/m")
    result.add "</g>"
  else: discard

const fkClass* = [fkWeight: "fw", fkNormal: "fn", fkFriction: "ff", fkTension: "ft", fkReaction: "fr",
                  fkApplied: "fa", fkCouple: "fr", fkLoad: "fa", fkSpring: "fs"]
const fkName* = [fkWeight: "weight", fkNormal: "normal force", fkFriction: "friction", fkTension: "tension",
                 fkReaction: "support reaction", fkApplied: "applied force", fkCouple: "moment", fkLoad: "load resultant",
                 fkSpring: "spring force"]

proc forceLabel(f: Force; withValue: bool): string =
  result = texSvg(if f.kind == fkWeight: (if f.sym.len > 12: "W" else: f.sym) else: f.sym)
  if withValue:
    let v = if f.value.isNaN: NaN else: abs(f.value)
    if not v.isNaN: result.add esc(" = " & fmtVal(v, if f.kind == fkCouple: "N·m" else: "N"))

proc labelSpot(tail, head: Vec; push: bool): (Vec, string) =
  ## beside the middle of an upright or level arrow, past the free end of a slanted one
  let d = unit(head - tail)
  if abs(d.x) < 0.35: ((tail + head) * 0.5 + (10.0, 4.0), "start")
  elif abs(d.y) < 0.35: ((tail + head) * 0.5 + (0.0, -9.0), "middle")
  else:
    let e = if push: tail - d * 8 else: head + d * 8
    (e + (0.0, 4.0), (if (d.x > 0) != push: "start" else: "end"))

proc overlay*(s: Solution): string =
  ## every force on every body, in its real direction, with its size
  if not s.solved: return ""
  result = "<g class=\"overlay\">"
  var arrows: seq[(Force, Vec, Vec, bool)]
  for f in s.forces:
    if f.kind in {fkApplied, fkLoad}: continue
    let b = s.bodies[f.body]
    let e = el(b.el)
    let v = if f.value.isNaN: f.sample else: f.value
    if abs(v) < 1e-9 and f.kind != fkWeight: continue
    if f.kind == fkCouple:
      let p = sp(f.at)
      result.add "<g class=\"fr\"><circle cx=\"" & n1(p.x) & "\" cy=\"" & n1(p.y) & "\" r=\"16\" fill=\"none\" stroke-width=\"2\" stroke-dasharray=\"4 3\"/></g>" &
                 text(p + (0.0, 34.0), forceLabel(f, true), "flab fr", raw = true)
      continue
    let d = screenDir(f.dir * (if v < 0: -1.0 else: 1.0))
    let p = sp(f.at)
    let L = 58.0
    var tail, head: Vec
    var push = false
    case f.kind
    of fkWeight:
      let c = if e.kind == "block": sp(blockPose(e)[0]) else: sp(f.at)
      tail = c; head = c + d * L
    of fkNormal, fkReaction:
      if f.kind == fkReaction and el(f.el).kind in ["pin", "fixed", "pulley"]:
        tail = p - d * (L + 8); head = p - d * 8
      else:
        var q = p
        if f.kind == fkNormal and e.kind == "block": q = p + screenDir(blockPose(e)[1].t) * min(18.0, e.w * cam.s * 0.3)
        tail = q - d * (L + 2); head = q - d * 2
      push = true
    of fkFriction:
      let nrm = if e.kind == "block": screenDir(blockPose(e)[1].n) else: (0.0, 0.0)
      tail = p - nrm * 5; head = tail + d * (L * 0.9)
    of fkTension, fkSpring:
      tail = p; head = p + d * L
      if e.kind == "block":
        let (c, fr) = blockPose(e)
        let half = abs(dot(f.dir, fr.t)) * e.w / 2 + abs(dot(f.dir, fr.n)) * e.h / 2
        tail = sp(c) + d * (half * cam.s); head = tail + d * L
    else: (tail = p; head = p + d * L)
    result.add arrow(tail, head, "force " & fkClass[f.kind], 2.6)
    arrows.add (f, tail, head, push)
  # one label per force name on a body; "3 × T₁" when the same rope pulls a pulley three times
  var done: seq[(int, string)]
  var boxes: seq[(Vec, Vec)]
  proc free(lp: var Vec; anchor: string; chars: int) =
    let w = chars.float * 7.2
    for attempt in 0..4:
      let x0 = if anchor == "end": lp.x - w elif anchor == "middle": lp.x - w / 2 else: lp.x
      let a: Vec = (x0, lp.y - 12)
      let b: Vec = (x0 + w, lp.y + 3)
      var hit = false
      for (c, d) in boxes:
        if a.x < d.x and b.x > c.x and a.y < d.y and b.y > c.y: hit = true
      if not hit or attempt == 4:
        boxes.add (a, b); return
      lp.y += 16
  for (f, _, _, _) in arrows:
    if (f.body, f.sym) in done: continue
    done.add (f.body, f.sym)
    var best = -1
    var count = 0
    for i, (g, t, h, _) in arrows:
      if g.body == f.body and g.sym == f.sym:
        inc count
        if best < 0 or max(t.x, h.x) > max(arrows[best][1].x, arrows[best][2].x): best = i
    let (g, t, h, push) = arrows[best]
    var (lp, anchor) = labelSpot(t, h, push)
    let gd = unit(h - t)
    if g.kind == fkWeight and abs(gd.x) < 0.35: (lp, anchor) = ((t + h) * 0.5 + (-10.0, 4.0), "end")
    if g.kind == fkFriction:
      let e = el(s.bodies[g.body].el)
      let nrm = if e.kind == "block": screenDir(blockPose(e)[1].n) else: (0.0, -1.0)
      (lp, anchor) = ((t + h) * 0.5 - nrm * 16 + (0.0, 4.0), "middle")
    let lab = (if count > 1: $count & " × " else: "") & forceLabel(g, true)
    var visible = 0
    var inTag = false
    for ch in lab:
      if ch == '<': inTag = true
      elif ch == '>': inTag = false
      elif not inTag and (ord(ch) and 0xC0) != 0x80: inc visible
    free(lp, anchor, visible - (if "\u200b" in lab: 2 else: 0))
    result.add text(lp, lab, "flab " & fkClass[g.kind], anchor, raw = true)
  result.add "</g>"

proc stageSvg*(selected: int; marks: seq[int]; extra: string; showForces: bool): string =
  result = "<svg id=\"svg\" xmlns=\"http://www.w3.org/2000/svg\" width=\"" & n1(cam.w) & "\" height=\"" & n1(cam.h) &
           "\" viewBox=\"0 0 " & n1(cam.w) & " " & n1(cam.h) & "\">" & grid()
  let order = ["incline", "ground", "wall", "ceiling", "rope", "spring", "beam", "pin", "roller", "fixed", "pulley", "block", "knot", "pt", "load", "force", "couple"]
  for k in order:
    for e in scene.els:
      if e.kind == k: result.add drawEl(e, e.id == selected or e.id in marks)
  if showForces: result.add overlay(sol)
  result.add extra & "</svg>"

# ── free-body diagrams

proc fbdSvg*(s: Solution; bi: int): string =
  let b = s.bodies[bi]
  let e = el(b.el)
  let W = 340.0
  let H = 250.0
  let c: Vec = (W / 2, H / 2)
  result = ""
  var pts: seq[Vec] = @[c - (60.0, 40.0), c + (60.0, 40.0)]
  var place: proc (f: Force): Vec
  case e.kind
  of "block":
    let (_, fr) = blockPose(e)
    let t = screenDir(fr.t) * 44
    let n = screenDir(fr.n) * -28 * -1.0
    let nn = screenDir(fr.n)
    let cs = [c - t + nn * 28, c + t + nn * 28, c + t - nn * 28, c - t - nn * 28]
    result.add "<path class=\"body\" d=\"M" & pt(cs[0]) & "L" & pt(cs[1]) & "L" & pt(cs[2]) & "L" & pt(cs[3]) & "Z\"/>"
    discard n
    let tt = screenDir(fr.t)
    place = proc (f: Force): Vec =
      if f.kind == fkNormal: c - nn * 28 + tt * 16
      elif f.kind == fkFriction: c - nn * 28
      else: c
  of "beam":
    let u = screenDir(beamU(e))
    let L = beamLen(e)
    let len = min(min(230.0, 170 / max(abs(u.x), 1e-3)), 90 / max(abs(u.y), 1e-3))
    let a = c - u * (len / 2)
    result.add "<line class=\"beam\" x1=\"" & n1(a.x) & "\" y1=\"" & n1(a.y) & "\" x2=\"" & n1((a + u * len).x) & "\" y2=\"" & n1((a + u * len).y) & "\"/>"
    if e.name.len >= 2:
      result.add text(a - u * 14 + (-10.0, -6.0), $e.name[0], "tag") & text(a + u * (len + 14) + (10.0, -6.0), $e.name[1], "tag")
    place = proc (f: Force): Vec =
      let sAlong = dot(f.at - beamA(e), beamU(e))
      a + u * (len * sAlong / max(L, 1e-9))
  of "pulley", "axle":
    result.add "<circle class=\"sheave\" cx=\"" & n1(c.x) & "\" cy=\"" & n1(c.y) & "\" r=\"26\"/><circle class=\"axle\" cx=\"" & n1(c.x) & "\" cy=\"" & n1(c.y) & "\" r=\"3\"/>"
    let pc: Vec = (e.x, e.y)
    let k = 26 / max(e.w, 1e-6)
    place = proc (f: Force): Vec =
      let off = f.at - pc
      if vlen(off) < 1e-6: c else: c + screenDir(off) * k
  else:
    result.add "<circle class=\"knot\" cx=\"" & n1(c.x) & "\" cy=\"" & n1(c.y) & "\" r=\"6\"/>"
    place = proc (f: Force): Vec = c
  var k = 0
  for f in s.forces:
    if f.body != bi: continue
    inc k
    let p = place(f)
    if f.kind == fkCouple:
      result.add "<g class=\"fr\"><path fill=\"none\" stroke-width=\"2\" d=\"M" & pt(p + (20.0, 6.0)) & "A20,20 0 1 0 " & pt(p + (-20.0, 6.0)) & "\"/></g>" &
                 text(p + (0.0, 40.0), forceLabel(f, false), "flab fr", raw = true)
      continue
    let d = screenDir(f.assumed)
    var tail, head: Vec
    let L = 70.0
    let push = f.kind == fkNormal or f.kind == fkLoad or f.kind == fkApplied and e.kind == "beam" or
               (f.kind == fkReaction and el(f.el).kind in ["roller", "pin", "fixed"])
    if e.kind == "block" and f.kind in {fkTension, fkSpring}:
      tail = c + d * 34; head = tail + d * L
    elif e.kind == "pulley" or e.kind == "axle":
      tail = (if vlen(p - c) < 1: p + d * 28 else: p); head = tail + d * L
    elif push:
      tail = p - d * (L + 2); head = p - d * 2
    else:
      tail = p + (if e.kind == "knot": d * 6 else: (0.0, 0.0)); head = tail + d * L
    result.add arrow(tail, head, "force " & fkClass[f.kind], 2.4)
    let lp = (if push: tail - d * 12 else: head + d * 12) + (if abs(d.x) > 0.7: (0.0, -6.0) else: (8.0, 4.0))
    pts.add tail; pts.add head; pts.add lp + (24.0, 6.0); pts.add lp - (24.0, 14.0)
    result.add text(lp, forceLabel(f, false), "flab " & fkClass[f.kind], (if d.x < -0.3 and not push or d.x > 0.3 and push: "end" else: "start"), raw = true)
  if b.tilted:
    let o: Vec = (26.0, H - 26)
    result.add arrow(o, o + screenDir(b.t) * 34, "axis", 1.4) & arrow(o, o + screenDir(b.n) * 34, "axis", 1.4) &
               text(o + screenDir(b.t) * 46, "x′", "axt") & text(o + screenDir(b.n) * 46, "y′", "axt")
  var lo = pts[0]
  var hi = pts[0]
  for q in pts:
    lo = (min(lo.x, q.x), min(lo.y, q.y)); hi = (max(hi.x, q.x), max(hi.y, q.y))
  lo = lo - (16.0, 14.0); hi = hi + (16.0, 14.0)
  if b.tilted: lo.x = min(lo.x, -14); hi.y = max(hi.y, H - 4)
  result = "<svg class=\"fbd\" viewBox=\"" & n1(lo.x) & " " & n1(lo.y) & " " & n1(hi.x - lo.x) & " " & n1(hi.y - lo.y) &
           "\" style=\"max-width:" & n1(min(hi.x - lo.x, 420)) & "px\" xmlns=\"http://www.w3.org/2000/svg\">" & result & "</svg>"

# ── camera fit and SVG export (shared by the page and cli-anything-mechanics)

proc fitCam*() =
  ## frame the whole scene in the stage (cam.w × cam.h)
  var lo: Vec = (1e9, 1e9)
  var hi: Vec = (-1e9, -1e9)
  proc grow(p: Vec) =
    lo = (min(lo.x, p.x), min(lo.y, p.y)); hi = (max(hi.x, p.x), max(hi.y, p.y))
  for e in scene.els:
    case e.kind
    of "ground", "ceiling": grow((e.x, e.y)); grow((e.x2, e.y))
    of "wall": grow((e.x, e.y)); grow((e.x, e.y2))
    of "incline": grow((e.x, e.y)); grow((e.x + e.w, e.y + inclineH(e)))
    of "beam": grow(beamA(e)); grow(beamB(e))
    of "block", "knot", "pulley", "pt": (let p = nodePos(e.id); grow(p + (0.6, 0.6)); grow(p - (0.6, 0.6)))
    else: discard
  if lo.x > hi.x: lo = (-3.0, -1.0); hi = (5.0, 4.0)
  let pad = 70.0
  let s = min((cam.w - 2 * pad) / max(hi.x - lo.x, 0.5), (cam.h - 2 * pad - 30) / max(hi.y - lo.y, 0.5))
  cam.s = clamp(s, 20, 160)
  cam.ox = cam.w / 2 - (lo.x + hi.x) / 2 * cam.s
  cam.oy = cam.h / 2 + (lo.y + hi.y) / 2 * cam.s - 10

const exportCss* = "text{font:13px system-ui,sans-serif;fill:#1f2933}.grid line{stroke:#e8ecf1}.grid .major{stroke:#d5dce4}" &
  ".surf{stroke:#3a4655;stroke-width:3}.hatch line{stroke:#8a96a3;stroke-width:1}.wedge{fill:#e9edf2;stroke:#8a96a3}" &
  ".body{fill:#f4d58d;stroke:#7a5a14;stroke-width:1.5}.beam{stroke:#5b6b7d;stroke-width:9;stroke-linecap:round}" &
  ".rope{fill:none;stroke:#6d4c41;stroke-width:2}.hit{fill:none;stroke:none}.sheave{fill:#eef2f6;stroke:#3a4655;stroke-width:2}" &
  ".axle,.knot{fill:#3a4655}.anchor{fill:#fff;stroke:#3a4655;stroke-width:2}.support{fill:#eef2f6;stroke:#3a4655;stroke-width:1.5}" &
  ".strut,.mount{stroke:#3a4655;stroke-width:2;fill:#eef2f6}.dim{stroke:#8a96a3;fill:none}.dimt,.tag{font-size:12px;fill:#5a6675}" &
  ".load line,.load path{stroke:#455a64}.load path{fill:#455a64}.dl path[fill=none]{fill:none}.llab{fill:#455a64}" &
  ".force line{stroke-linecap:round}.fw line{stroke:#2e7d32}.fw path{fill:#2e7d32}.fn line{stroke:#1565c0}.fn path{fill:#1565c0}" &
  ".ff line{stroke:#d84315}.ff path{fill:#d84315}.ft line{stroke:#7b1fa2}.ft path{fill:#7b1fa2}.fr line,.fr circle{stroke:#00838f}.fr path{fill:#00838f}" &
  ".flab{font-weight:600}.flab.fw{fill:#2e7d32}.flab.fn{fill:#1565c0}.flab.ff{fill:#d84315}.flab.ft{fill:#7b1fa2}.flab.fr{fill:#00838f}" &
  ".sub{font-size:9px}.blab{font-weight:600}.rlab{fill:#6d4c41}.spring{fill:none;stroke:#3a4655;stroke-width:1.8}" &
  ".fs line{stroke:#a15c00}.fs path{fill:#a15c00}.flab.fs{fill:#a15c00}"

const exportCssClassic* = "text{font:14px KaTeX_Main,'Latin Modern Roman','CMU Serif','Times New Roman',serif;fill:#000}.grid{display:none}" &
  ".surf{stroke:#000;stroke-width:1.8}.hatch line{stroke:#000;stroke-width:.8}.wedge{fill:#fff;stroke:#000;stroke-width:1.1}" &
  ".body{fill:#fff;stroke:#000;stroke-width:1.2}.beam{stroke:#000;stroke-width:6}.rope{fill:none;stroke:#000;stroke-width:1.3}.hit{fill:none;stroke:none}" &
  ".sheave{fill:#fff;stroke:#000;stroke-width:1.5}.axle,.knot{fill:#000}.anchor{fill:#fff;stroke:#000;stroke-width:1.5}.support{fill:#fff;stroke:#000;stroke-width:1.2}" &
  ".strut,.mount{stroke:#000;stroke-width:1.5;fill:#fff}.dim{stroke:#000;fill:none}.dimt,.tag,.rlab{font-size:12.5px;fill:#000}" &
  ".load line,.load path{stroke:#000}.load path{fill:#000}.dl path[fill=none]{fill:none}.llab{fill:#000}" &
  ".force line{stroke:#000;stroke-linecap:round}.force path{fill:#000}.fr circle{stroke:#000}.flab{fill:#000;font-size:14px}" &
  ".sub{font-size:9.5px}.spring{fill:none;stroke:#000;stroke-width:1.2}"

proc exportSvg*(showForces: bool; classic = false): string =
  ## the drawing (with the solved forces) as a standalone SVG with its own styles
  result = stageSvg(0, @[], "", showForces and sol.solved)
  result = result.replace("<svg id=\"svg\" xmlns=\"http://www.w3.org/2000/svg\"", "<svg xmlns=\"http://www.w3.org/2000/svg\" style=\"background:#fff\"")
  let at = result.find('>')
  result = result[0 .. at] & "<style>" & (if classic: exportCssClassic else: exportCss) & "</style>" & result[at+1 .. ^1]
