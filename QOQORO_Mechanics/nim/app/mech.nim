# Included by mechanics.nim: turns the scene into free-body diagrams and equilibrium equations,
# solves them in letters with every step recorded, decides which way friction acts, then puts in numbers.

type
  FKind* = enum fkWeight, fkNormal, fkFriction, fkTension, fkReaction, fkApplied, fkCouple, fkLoad, fkSpring
  Force* = object
    body*: int
    kind*: FKind
    mag*: Ex                ## signed size along (ux, uy)
    ux*, uy*: Ex
    at*: Vec                ## where it acts (drawing)
    rx*, ry*: Ex            ## where it acts, exactly, from the beam's end A (moments)
    sym*, plain*, what*: string
    el*: int
    unk*: int
    value*: float           ## signed numeric value after solving (NaN when letters only)
    sample*: float          ## the same with sample numbers for letters (sets the drawn direction)
    dir*: Vec               ## numeric direction of (ux, uy)
    assumed*: Vec           ## the direction drawn before solving
    span*: (float, float)   ## distributed load, along the beam
    w12*: (float, float)
  Body* = object
    el*: int
    kind*, name*: string
    t*, n*: Vec
    ex*, ey*: (Ex, Ex)
    tilted*: bool
  Contact = object
    body, other, el, nF, fF: int
    rough, muUnknown, muGiven: bool
    mu: Ex
    words: (string, string)  ## friction along +t, along −t
  Answer* = object
    tex*, num*, note*: string
  Solution* = object
    ok*: bool
    msg*: string
    understood*, warnings*: seq[string]
    bodies*: seq[Body]
    forces*: seq[Force]
    steps*: seq[Step]
    answers*: seq[Answer]
    unknowns*, eqs*: int
    verdict*: string
    solved*: bool           ## forces carry solved values
    values*: seq[(string, float)]  ## each unknown's value in SI units (NaN with letters only)
    missing*: int                  ## unknowns minus equations, when there are too few equations
    fixable*: seq[(string, int)]   ## unknowns that, once given a value, make it solvable: (TeX, element to edit)

var sol*: Solution

const sampleOf = [(dMass, 2.0), (dForce, 10.0), (dLen, 1.5), (dLoad, 4.0), (dMoment, 6.0)]

proc sampleVals(): seq[float] =
  result = atomValues()
  for i in 0 ..< atoms.len:
    if result[i].isNaN and atoms[i].kind == akSym and not atoms[i].unknown:
      result[i] = if atoms[i].angle: 30.0 elif atoms[i].tex.startsWith("\\mu"): 0.3 else: 1.0
      for (d, v) in sampleOf:
        if atoms[i].dim == d: result[i] = v + 0.37 * i.float
  for i in 0 ..< atoms.len:
    if atoms[i].kind in {akSin, akCos} and atoms[i].base >= 0:
      let d = result[atoms[i].base] * PI / 180
      result[i] = if atoms[i].kind == akSin: sin(d) else: cos(d)

proc angEx(a: Angle): (Ex, Ex) = (cosA(a), sinA(a))

# ── quantities to expressions

type QR = object
  e: Ex
  present, weight: bool
  unk: int

var warnings: seq[string]

proc qex(q: Q; defSym: string; dim: array[3, int]; rank: int; unit: string; what: string): QR =
  result.unk = -1
  let r = readQ(q.val, dim)
  if r.bad.len > 0: warnings.add what & ": " & r.bad
  var sym = q.sym.strip
  if r.unknown:
    if sym.len == 0: sym = defSym
    result.unk = symAtom(symTex(sym), symPlain(sym), 50, NaN, dim, unit, unknown = true)
    result.e = atomEx(result.unk); result.present = true
    return
  var d = dim
  if r.given and r.dim != dim:
    if dim == dMass and r.dim == dForce: result.weight = true; d = dForce
    else: warnings.add what & ": “" & q.val & "” has the wrong unit"
  if sym.len > 0:
    let tx = symTex(sym)
    let before = findAtom("s:" & tx)
    let a = symAtom(tx, symPlain(sym), rank, (if r.given: r.value else: NaN), d, unit, angle = dim == dNone and unit == "°")
    if before >= 0 and r.given and not atoms[a].value.isNaN and abs(atoms[a].value - r.value) > 1e-9:
      warnings.add symPlain(sym) & " is given two different values; using the first"
    if before >= 0 and atoms[a].value.isNaN and r.given: atoms[a].value = r.value
    if sym.startsWith("W") and dim == dMass and not r.given: result.weight = true; atoms[a].dim = dForce
    result.e = atomEx(a); result.present = true
  elif r.given:
    result.e = ex(r.exact); result.present = true

proc angleOf(q: Q; def: float; what: string): Angle =
  ## a direction or slope angle: a letter (its value from the field or the drawing) or a number in degrees
  let r = readQ(q.val, dNone)
  let v = if r.given: r.value else: def
  if q.sym.strip.len > 0:
    let a = symAtom(symTex(q.sym), symPlain(q.sym), 70, v, dNone, "°", angle = true)
    if atoms[a].value.isNaN: atoms[a].value = v
    return symAngle(a)
  numAngle(if r.given: r.exact else: ratOf(def, 10))

# ── exact directions of rope segments and beams

proc onGrid(p: Vec): bool = abs(p.x * 20 - round(p.x * 20)) < 1e-6 and abs(p.y * 20 - round(p.y * 20)) < 1e-6

proc exactDir(v: Vec; grid: bool; slopes: seq[Angle]): (Ex, Ex) =
  let u = unit(v)
  for k in 0..3:
    if dot(u, dirOf(k.float * 90)) > cos(0.3 * PI / 180): return angEx(numAngle(rat(k * 90)))
  for a in slopes:
    for flipA in [a, Angle(sym: a.sym, k: a.k, deg: a.deg + rat(180))]:
      if dot(u, dirOf(angleValue(flipA))) > cos(1.5 * PI / 180): return angEx(flipA)
  if grid:
    let dx = ratOf(v.x, 20)
    let dy = ratOf(v.y, 20)
    let l2 = dx * dx + dy * dy
    let (s, r) = squareSplit(l2.n * l2.d)
    let root = Ex(n: (if r > 1: scaleP(patom(sqrtAtom(r)), rat(s) / rat(l2.d)) else: pconst(rat(s) / rat(l2.d))), d: pconst(1))
    return (ex(dx) / root, ex(dy) / root)
  angEx(numAngle(rat(int(round(degOf(u))))))

proc slopeAngles(sup: El): (Angle, Angle) =
  ## exact tangent and outward-normal angles of a surface
  case sup.kind
  of "ground": (numAngle(rat(0)), numAngle(rat(90)))
  of "ceiling": (numAngle(rat(0)), numAngle(rat(-90)))
  of "wall": (numAngle(rat(90)), numAngle(rat(if sup.flip: 180 else: 0)))
  of "incline":
    let a = angleOf(sup.ang, 30, "incline angle")
    if sup.flip: (Angle(sym: a.sym, k: -a.k, deg: rat(180) - a.deg), Angle(sym: a.sym, k: -a.k, deg: rat(90) - a.deg))
    else: (a, Angle(sym: a.sym, k: a.k, deg: a.deg + rat(90)))
  of "block":
    if sup.body != 0: slopeAngles(el(sup.body)) else: (numAngle(rat(0)), numAngle(rat(90)))
  else: (numAngle(rat(0)), numAngle(rat(90)))

proc words(t: Vec; incline: bool): (string, string) =
  if incline: ("up the slope", "down the slope")
  elif abs(t.x) > 0.9: (if t.x > 0: ("to the right", "to the left") else: ("to the left", "to the right"))
  else: (if t.y > 0: ("upward", "downward") else: ("downward", "upward"))

# ── building the model

type Model = object
  bodies: seq[Body]
  forces: seq[Force]
  contacts: seq[Contact]
  bodyOf: Table[int, int]
  quests: seq[int]          ## "?" quantities
  understood: seq[string]
  beamL: Table[int, Ex]
  beamU: Table[int, (Ex, Ex)]

proc addForce(m: var Model; f: Force) =
  var x = f
  x.value = NaN
  m.forces.add x

proc beamS(m: Model; b: El; s: float; q: Q): Ex =
  if q.sym.strip.len > 0:
    return atomEx(symAtom(symTex(q.sym), symPlain(q.sym), 45, s, dLen, "m"))
  let L = beamLen(b)
  if abs(s) < 1e-6: return ex(0)
  if abs(s - L) < 1e-6: return m.beamL[b.id]
  if abs(s - L / 2) < 1e-6: return m.beamL[b.id] * rat(1, 2)
  ex(ratOf(s, 100))

proc beamPoint(m: Model; b: El; s: Ex): (Ex, Ex) =
  let (ux, uy) = m.beamU[b.id]
  (s * ux, s * uy)

proc nameOf(e: El; def: string): string = (if e.name.len > 0: e.name else: def)

proc bodyName(e: El; k: int): string =
  case e.kind
  of "block": "block " & (if e.mass.sym.len > 0: symPlain(e.mass.sym) else: $k)
  of "knot": "knot " & nameOf(e, $k)
  of "pulley": "pulley " & nameOf(e, $k)
  of "beam": "beam " & nameOf(e, "AB")
  else: e.kind

proc unknownForce(name: string; dim = dForce; unit = "N"): int =
  symAtom(symTex(name), symPlain(name), 50, NaN, dim, unit, unknown = true)

proc reaction(name: string; given: Q): (Ex, int) =
  ## a support reaction: found, unless the drawing gives its value
  let r = readQ(given.val, dForce)
  if r.given:
    let a = symAtom(symTex(name), symPlain(name), 40, r.value, dForce, "N")
    (atomEx(a), -1)
  else:
    let u = unknownForce(name)
    (atomEx(u), u)

proc build(flips: seq[bool]; m: var Model) =
  let g = atomEx(symAtom("g", "g", 30, (try: parseFloat(scene.g) except CatchableError: 9.81), [0, 1, -2], "m/s²"))
  # bodies
  var k = 0
  for e in scene.els:
    if not isBody(e): continue
    inc k
    var b = Body(el: e.id, kind: e.kind, name: bodyName(e, k), t: (1.0, 0.0), n: (0.0, 1.0))
    b.ex = angEx(numAngle(rat(0))); b.ey = angEx(numAngle(rat(90)))
    if e.kind == "block" and e.body != 0 and el(e.body).kind != "none":
      let (ta, na) = slopeAngles(el(e.body))
      let f = blockPose(e)[1]
      b.t = f.t; b.n = f.n
      b.ex = angEx(ta); b.ey = angEx(na)
      b.tilted = abs(f.t.y) > 1e-6
    m.bodyOf[e.id] = m.bodies.len
    m.bodies.add b
  for e in scene.els:
    if e.kind == "pulley" and e.fixed and e.axle:
      m.bodyOf[e.id] = m.bodies.len
      m.bodies.add Body(el: e.id, kind: "axle", name: "pulley " & nameOf(e, "P") & " (axle)",
                        t: (1.0, 0.0), n: (0.0, 1.0), ex: angEx(numAngle(rat(0))), ey: angEx(numAngle(rat(90))))
  # beams: exact length and direction
  for e in scene.els:
    if e.kind != "beam": continue
    let L = beamLen(e)
    let lex = if e.len.sym.strip.len > 0: atomEx(symAtom(symTex(e.len.sym), symPlain(e.len.sym), 45, L, dLen, "m"))
              else:
                let v = beamB(e) - beamA(e)
                if abs(v.x) < 1e-9 or abs(v.y) < 1e-9: ex(ratOf(L, 100))
                else:
                  let (cx, _) = exactDir(v, onGrid(beamA(e)) and onGrid(beamB(e)), @[])
                  ex(ratOf(v.x, 20)) / cx
    m.beamL[e.id] = lex
    if e.ang.sym.strip.len > 0:
      let d = degOf(beamB(e) - beamA(e))
      let beta = if d >= 0 and d <= 90: d elif d > 90: 180 - d elif d >= -90: -d else: 180 + d
      let a = symAtom(symTex(e.ang.sym), symPlain(e.ang.sym), 70, angDeg(e.ang, round(beta * 10) / 10), dNone, "°", angle = true)
      let ang = if d >= 0 and d <= 90: symAngle(a) elif d > 90: Angle(sym: a, k: -1, deg: rat(180))
                elif d >= -90: Angle(sym: a, k: -1, deg: rat(0)) else: Angle(sym: a, k: 1, deg: rat(-180))
      m.beamU[e.id] = angEx(ang)
    else:
      m.beamU[e.id] = exactDir(beamB(e) - beamA(e), onGrid(beamA(e)) and onGrid(beamB(e)), @[])
  # weights
  for bi, b in m.bodies:
    let e = el(b.el)
    if b.kind == "axle": continue
    let q = qex(e.mass, "m", dMass, 20, "kg", b.name & " mass")
    if not q.present: continue
    if q.unk >= 0: m.quests.add q.unk
    let W = if q.weight: q.e else: q.e * g
    var f = Force(body: bi, kind: fkWeight, mag: W, ux: ex(0), uy: ex(-1), unk: -1, el: e.id,
                  sym: tex(W), plain: "W", what: "weight, straight down")
    if e.kind == "beam":
      f.at = onBeam(e, beamLen(e) / 2)
      (f.rx, f.ry) = m.beamPoint(e, m.beamL[e.id] * rat(1, 2))
    else: f.at = nodePos(e.id)
    m.addForce f
  # contacts: blocks on surfaces
  var nContacts = 0
  for e in scene.els:
    if e.kind == "block" and e.body != 0 and el(e.body).kind != "none": inc nContacts
  for e in scene.els:
    if e.kind != "beam": continue
    for s in [0.0, beamLen(e)]:
      let p = onBeam(e, s)
      var held = false
      for x in scene.els:
        if x.kind in ["pin", "roller", "fixed", "pt"] and x.body == e.id and abs(x.s - s) < 0.05: held = true
      if held: continue
      for sf in scene.els:
        if sf.kind == "ground" and abs(p.y - sf.y) < 0.06 and p.x >= sf.x - 0.01 and p.x <= sf.x2 + 0.01: inc nContacts
        if sf.kind == "wall" and abs(p.x - sf.x) < 0.06 and p.y >= sf.y - 0.01 and p.y <= sf.y2 + 0.01: inc nContacts
  var ci = 0
  proc contactNames(ci: int; point: string): (string, string) =
    if point.len > 0: ("N_" & point, "f_" & point)
    elif nContacts <= 1: ("N", "f") else: ("N_" & $ci, "f_" & $ci)
  proc addContact(m: var Model; bi, other: int; surf: El; muEl: El; t, n: (Ex, Ex); tv, nv: Vec;
                  at: Vec; rxy: (Ex, Ex); point: string; flipT: bool) =
    inc ci
    let (nn, fn) = contactNames(ci, point)
    let incl = surf.kind == "incline" or (surf.kind == "block" and abs(tv.y) > 1e-6)
    var c = Contact(body: bi, other: other, el: surf.id, rough: muEl.rough, fF: -1)
    c.words = words(tv, incl)
    let N = unknownForce(nn)
    let surfName = if surf.kind == "block": "the block below" else: "the " & surf.kind
    c.nF = m.forces.len
    m.addForce Force(body: bi, kind: fkNormal, mag: atomEx(N), ux: n[0], uy: n[1], at: at, rx: rxy[0], ry: rxy[1],
                     sym: symTex(nn), plain: symPlain(nn), what: "normal force from " & surfName & ", perpendicular to it",
                     el: surf.id, unk: N)
    if other >= 0:
      m.addForce Force(body: other, kind: fkNormal, mag: -atomEx(N), ux: n[0], uy: n[1], at: at, sym: symTex(nn),
                       plain: symPlain(nn), what: "normal force from the block on top (reaction)", el: surf.id, unk: N)
    if muEl.rough:
      let mq = readQ(muEl.mu.val, dNone)
      c.muUnknown = mq.unknown
      if not mq.unknown:
        let r = qex(muEl.mu, "", dNone, 10, "", "friction coefficient")
        c.muGiven = r.present
        if r.present: c.mu = r.e
      let F = unknownForce(fn)
      let sgn = if flipT: rat(-1) else: rat(1)
      let w = if flipT: c.words[1] else: c.words[0]
      c.fF = m.forces.len
      m.addForce Force(body: bi, kind: fkFriction, mag: atomEx(F), ux: t[0] * sgn, uy: t[1] * sgn, at: at,
                       rx: rxy[0], ry: rxy[1], sym: symTex(fn), plain: symPlain(fn),
                       what: "friction from " & surfName & ", along it (taken " & w & ")", el: surf.id, unk: F)
      if other >= 0:
        m.addForce Force(body: other, kind: fkFriction, mag: -atomEx(F), ux: t[0] * sgn, uy: t[1] * sgn, at: at,
                         sym: symTex(fn), plain: symPlain(fn), what: "friction from the block on top (reaction)",
                         el: surf.id, unk: F)
    m.contacts.add c
  for e in scene.els:
    if e.kind == "block" and e.body != 0 and el(e.body).kind != "none":
      let sup = el(e.body)
      let bi = m.bodyOf[e.id]
      let other = if sup.kind == "block": m.bodyOf[sup.id] else: -1
      let (ta, na) = slopeAngles(sup)
      let (c, f) = blockPose(e)
      m.addContact(bi, other, sup, sup, angEx(ta), angEx(na), f.t, f.n, c - f.n * (e.h / 2), (ex(0), ex(0)), "",
                   flips.len > m.contacts.len and flips[m.contacts.len])
  for e in scene.els:
    if e.kind != "beam": continue
    for (s, endName) in [(0.0, 0), (beamLen(e), 1)]:
      let p = onBeam(e, s)
      var held = false
      for x in scene.els:
        if x.kind in ["pin", "roller", "fixed", "pt"] and x.body == e.id and abs(x.s - s) < 0.05: held = true
      if held: continue
      let nm = if e.name.len >= 2: $e.name[endName] else: (if endName == 0: "A" else: "B")
      let rxy = m.beamPoint(e, m.beamS(e, s, Q()))
      for sf in scene.els:
        let touch = (sf.kind == "ground" and abs(p.y - sf.y) < 0.06 and p.x >= sf.x - 0.01 and p.x <= sf.x2 + 0.01) or
                    (sf.kind == "wall" and abs(p.x - sf.x) < 0.06 and p.y >= sf.y - 0.01 and p.y <= sf.y2 + 0.01)
        if touch:
          let (ta, na) = slopeAngles(sf)
          let fr = frameOf(sf)
          m.addContact(m.bodyOf[e.id], -1, sf, sf, angEx(ta), angEx(na), fr.t, fr.n, p, rxy, nm,
                       flips.len > m.contacts.len and flips[m.contacts.len])
  # ropes
  var ropes: seq[El]
  for e in scene.els:
    if e.kind == "rope" and e.path.len >= 2: ropes.add e
  var ri = 0
  for rk in 0 ..< ropes.len:
    let r = ropes[rk]
    inc ri
    let geo = ropeGeo(r)
    let defT = if ropes.len == 1: "T" else: "T_" & $ri
    var tq = r.mag
    if tq.sym.strip.len == 0: tq.sym = defT
    let given = readQ(tq.val, dForce)
    var T: Ex
    var tu = -1
    if given.given: T = qex(tq, defT, dForce, 40, "N", "rope tension").e
    else:
      tu = unknownForce(tq.sym)
      T = atomEx(tu)
    if given.unknown: m.quests.add tu
    var slopes: seq[Angle]
    for id in r.path:
      let x = el(id)
      if x.kind == "block" and x.body != 0: slopes.add slopeAngles(el(x.body))[0]
    var dirs: seq[(Ex, Ex)]
    for i, sg in geo.segs:
      let wrapA = i > 0
      let wrapB = i < geo.segs.high
      let gridOk = not wrapA and not wrapB and onGrid(sg.a) and onGrid(sg.b) and
                   el(sg.na).kind != "block" and el(sg.nb).kind != "block"
      var d = exactDir(sg.b - sg.a, gridOk, slopes)
      if geo.segs.len == 1 and r.ang.sym.strip.len > 0:
        let v = sg.b - sg.a
        let beta = arctan2(abs(v.y), abs(v.x)) * 180 / PI
        let a = symAtom(symTex(r.ang.sym), symPlain(r.ang.sym), 70, angDeg(r.ang, round(beta * 10) / 10), dNone, "°", angle = true)
        d = (cosA(symAngle(a)) * rat(if v.x < 0: -1 else: 1), sinA(symAngle(a)) * rat(if v.y < 0: -1 else: 1))
      dirs.add d
    proc pull(m: var Model; nodeId: int; d: (Ex, Ex); at: Vec; sgn: Rat) =
      let x = el(nodeId)
      var target = nodeId
      var rxy = (ex(0), ex(0))
      if x.kind == "pt":
        if x.body == 0 or el(x.body).kind != "beam": return
        target = x.body
        rxy = m.beamPoint(el(x.body), m.beamS(el(x.body), x.s, x.pos))
      if target notin m.bodyOf: return
      m.addForce Force(body: m.bodyOf[target], kind: fkTension, mag: T, ux: d[0] * sgn, uy: d[1] * sgn, at: at,
                       rx: rxy[0], ry: rxy[1], sym: tex(T), plain: symPlain(tq.sym), what: "rope tension, along the rope",
                       el: r.id, unk: tu)
    for i, sg in geo.segs:
      m.pull(sg.na, dirs[i], sg.a, rat(1))
      m.pull(sg.nb, dirs[i], sg.b, rat(-1))
    var names: seq[string]
    for id in r.path:
      let x = el(id)
      if x.kind == "pt": names.add (if x.body == 0: "a fixed point" else: "point " & x.name)
      elif x.isBody or x.kind == "pulley": names.add bodyName(x, 0).replace(" 0", "")
      else: names.add x.kind
    m.understood.add "Rope " & symPlain(tq.sym) & " runs from " & names[0] &
      (if names.len > 2: " over " & names[1 .. ^2].join(" and ") else: "") & " to " & names[^1] & "."
  # springs: a straight connector pulling with k·x (x is the extension; negative means compressed)
  var nSprings = 0
  for e in scene.els:
    if e.kind == "spring" and e.path.len == 2: inc nSprings
  var si = 0
  for e in scene.els:
    if e.kind != "spring" or e.path.len != 2: continue
    inc si
    let suffix = if nSprings == 1: "" else: "_" & $si
    let kr = qex(e.mag, "k" & suffix, dLoad, 25, "N/m", "spring constant")
    if not kr.present:
      warnings.add "A spring needs a spring constant: a value, a letter, or ? to find it."; continue
    if kr.unk >= 0: m.quests.add kr.unk
    let xname = if e.mag2.sym.strip.len > 0: e.mag2.sym.strip else: "x" & suffix
    let xr = readQ(e.mag2.val, dLen)
    var X: Ex
    var xu = -1
    if xr.given: X = qex(Q(sym: e.mag2.sym, val: e.mag2.val), xname, dLen, 45, "m", "spring extension").e
    else:
      xu = symAtom(symTex(xname), symPlain(xname), 55, NaN, dLen, "m", unknown = true)
      X = atomEx(xu)
    let F = kr.e * X
    let geo = ropeGeo(e)
    let sg = geo.segs[0]
    var slopes: seq[Angle]
    for id in e.path:
      let x = el(id)
      if x.kind == "block" and x.body != 0: slopes.add slopeAngles(el(x.body))[0]
    let d = exactDir(sg.b - sg.a, onGrid(sg.a) and onGrid(sg.b) and el(sg.na).kind != "block" and el(sg.nb).kind != "block", slopes)
    for (nodeId, at, sgn) in [(sg.na, sg.a, rat(1)), (sg.nb, sg.b, rat(-1))]:
      let x = el(nodeId)
      var target = nodeId
      var rxy = (ex(0), ex(0))
      if x.kind == "pt":
        if x.body == 0 or el(x.body).kind != "beam": continue
        target = x.body
        rxy = m.beamPoint(el(x.body), m.beamS(el(x.body), x.s, x.pos))
      if target notin m.bodyOf: continue
      m.addForce Force(body: m.bodyOf[target], kind: fkSpring, mag: F, ux: d[0] * sgn, uy: d[1] * sgn, at: at,
                       rx: rxy[0], ry: rxy[1], sym: tex(F), plain: symPlain("k" & suffix) & symPlain(xname),
                       what: "spring force, along the spring (it pulls while stretched)", el: e.id,
                       unk: (if xu >= 0: xu else: kr.unk))
    var ends: seq[string]
    for id in e.path:
      let x = el(id)
      ends.add (if x.kind == "pt": (if x.body == 0: "a fixed point" else: "point " & x.name) else: bodyName(x, 0).replace(" 0", ""))
    m.understood.add "Spring " & symPlain(if e.mag.sym.len > 0: e.mag.sym else: "k" & suffix) &
      (if e.mag.val.len > 0: " = " & e.mag.val else: "") & " joins " & ends[0] & " and " & ends[1] &
      (if xu >= 0: "; its extension " & symPlain(xname) & " is to find" else: "") & "."
  # supports on beams
  for e in scene.els:
    if e.kind notin ["pin", "roller", "fixed"] or e.body notin m.bodyOf: continue
    let b = el(e.body)
    let bi = m.bodyOf[b.id]
    let p = nodePos(e.id)
    let rxy = m.beamPoint(b, m.beamS(b, e.s, e.pos))
    let nm = nameOf(e, "A")
    if e.kind == "roller":
      let a = angleOf(e.ang, 90, "roller direction")
      let dv = dirOf(angleValue(a))
      let rn = if abs(dv.x) < 1e-6: nm & "_y" elif abs(dv.y) < 1e-6: nm & "_x" else: "R_" & nm
      let (mg, u) = reaction(rn, e.mag)
      m.addForce Force(body: bi, kind: fkReaction, mag: mg, ux: cosA(a), uy: sinA(a), at: p, rx: rxy[0], ry: rxy[1],
                       sym: symTex(rn), plain: symPlain(rn), what: "roller reaction, perpendicular to its surface" &
                       (if u < 0: " (given)" else: ""), el: e.id, unk: u)
    else:
      for (suffix, dx, dy, w) in [("_x", 1, 0, "horizontal"), ("_y", 0, 1, "vertical")]:
        let (mg, u) = reaction(nm & suffix, if dx == 1: e.mag else: e.mag2)
        m.addForce Force(body: bi, kind: fkReaction, mag: mg, ux: ex(dx), uy: ex(dy), at: p, rx: rxy[0], ry: rxy[1],
                         sym: symTex(nm & suffix), plain: symPlain(nm & suffix),
                         what: w & " " & e.kind & " reaction " & (if u < 0: "(given, positive " else: "(taken positive ") &
                               (if dx == 1: "to the right" else: "upward") & ")",
                         el: e.id, unk: u)
      if e.kind == "fixed":
        let u = unknownForce("M_" & nm, dMoment, "N·m")
        m.addForce Force(body: bi, kind: fkCouple, mag: atomEx(u), ux: ex(0), uy: ex(0), at: p, rx: rxy[0], ry: rxy[1],
                         sym: symTex("M_" & nm), plain: symPlain("M_" & nm), what: "fixed-end moment (taken counterclockwise)",
                         el: e.id, unk: u)
  # axle of a fixed pulley
  for e in scene.els:
    if e.kind == "pulley" and e.fixed and e.axle:
      let nm = nameOf(e, "P")
      for (suffix, dx, dy) in [("_x", 1, 0), ("_y", 0, 1)]:
        let u = unknownForce(nm & suffix)
        m.addForce Force(body: m.bodyOf[e.id], kind: fkReaction, mag: atomEx(u), ux: ex(dx), uy: ex(dy), at: (e.x, e.y),
                         sym: symTex(nm & suffix), plain: symPlain(nm & suffix), what: "axle support force", el: e.id, unk: u)
  # applied forces, couples, distributed loads
  var fi = 0
  for e in scene.els:
    if e.kind notin ["force", "couple", "load"] or e.body notin m.bodyOf: continue
    let target = el(e.body)
    let bi = m.bodyOf[target.id]
    inc fi
    var rxy = (ex(0), ex(0))
    var at = nodePos(target.id)
    if target.kind == "beam":
      at = onBeam(target, e.s)
      rxy = m.beamPoint(target, m.beamS(target, e.s, e.pos))
    case e.kind
    of "force":
      let q = qex(e.mag, "P", dForce, 40, "N", "force")
      if not q.present: warnings.add "A force has no size: give it a value, a letter, or ? to find it."; continue
      if q.unk >= 0: m.quests.add q.unk
      let a = angleOf(e.ang, -90, "force direction")
      m.addForce Force(body: bi, kind: fkApplied, mag: q.e, ux: cosA(a), uy: sinA(a), at: at, rx: rxy[0], ry: rxy[1],
                       sym: tex(q.e), plain: symPlain(e.mag.sym), what: "applied force", el: e.id, unk: q.unk)
    of "couple":
      let q = qex(e.mag, "M", dMoment, 40, "N·m", "couple")
      if not q.present: continue
      if q.unk >= 0: m.quests.add q.unk
      m.addForce Force(body: bi, kind: fkCouple, mag: (if e.flip: -q.e else: q.e), ux: ex(0), uy: ex(0), at: at,
                       rx: rxy[0], ry: rxy[1], sym: tex(q.e), plain: symPlain(e.mag.sym),
                       what: "applied couple, " & (if e.flip: "clockwise" else: "counterclockwise"), el: e.id, unk: q.unk)
    of "load":
      if target.kind != "beam": continue
      let w1 = qex(e.mag, "w", dLoad, 40, "N/m", "distributed load")
      if not w1.present: continue
      let w2 = if e.mag2.val.strip.len > 0 or e.mag2.sym.strip.len > 0: qex(e.mag2, "w_2", dLoad, 40, "N/m", "distributed load") else: w1
      let s1 = m.beamS(target, min(e.s, e.s2), Q())
      let s2 = m.beamS(target, max(e.s, e.s2), Q())
      let len = s2 - s1
      let R = (w1.e + w2.e) * len * rat(1, 2)
      let xbar = if w1.e == w2.e: len * rat(1, 2) else: len * (w1.e + w2.e * rat(2)) / ((w1.e + w2.e) * rat(3))
      let sR = s1 + xbar
      let (rx, ry) = m.beamPoint(target, sR)
      var f = Force(body: bi, kind: fkLoad, mag: R, ux: ex(0), uy: ex(-1), at: onBeam(target, (e.s + e.s2) / 2),
                    rx: rx, ry: ry, sym: "R_{" & $fi & "}", plain: "R" & $fi,
                    what: "resultant of the distributed load: its area, at its centroid", el: e.id, unk: -1)
      f.span = (min(e.s, e.s2), max(e.s, e.s2))
      f.at = onBeam(target, eval(sR, sampleVals()))
      m.addForce f
    else: discard

# ── equations

proc compTex(parts: seq[Ex]): string =
  for p in parts:
    if p.isZero: continue
    let t = tex(p)
    if result.len == 0: result = t
    elif t.startsWith("-"): result.add " - " & t[1 .. ^1]
    else: result.add " + " & t
  if result.len == 0: result = "0"

proc equations(m: Model; eqs: var seq[Eq]; shown: var seq[seq[string]]; extra: var seq[Eq]) =
  var n = 0
  shown.setLen m.bodies.len
  for bi, b in m.bodies:
    var mine: seq[Force]
    for f in m.forces:
      if f.body == bi: mine.add f
    let marks = @[b.el]
    let xs = if b.tilted: "x'" else: "x"
    let ys = if b.tilted: "y'" else: "y"
    for (axis, e) in [(xs, b.ex), (ys, b.ey)]:
      var parts: seq[Ex]
      var total = ex(0)
      for f in mine:
        if f.kind == fkCouple: continue
        let c = f.mag * (f.ux * e[0] + f.uy * e[1])
        parts.add c
        total = total + c
      if total.isZero and parts.allIt(it.isZero): continue
      inc n
      let name = "(" & $n & ")"
      shown[bi].add "\\textstyle\\sum F_{" & axis & "} = " & compTex(parts) & " = 0 \\quad " & name
      eqs.add Eq(name: name, what: "ΣF" & axis & " on " & b.name, e: total, marks: marks)
    if b.kind == "beam":
      # moments about the point with the most unknown forces; on a tie, a support (the hinge), as in a textbook
      let be = el(b.el)
      proc pointName(f: Force): string =
        for x in scene.els:
          if x.body == be.id and x.kind in ["pin", "roller", "fixed", "pt"] and x.name.len > 0 and vlen(nodePos(x.id) - f.at) < 1e-6:
            return x.name
        if be.name.len >= 2:
          if vlen(f.at - beamA(be)) < 1e-6: return $be.name[0]
          if vlen(f.at - beamB(be)) < 1e-6: return $be.name[1]
        "O"
      var best = -1
      var bestScore = 0
      for i, f in mine:
        if f.unk < 0 or f.kind == fkCouple: continue
        var c = 0
        var support = false
        for g in mine:
          if g.unk >= 0 and g.rx == f.rx and g.ry == f.ry:
            inc c
            if g.kind == fkReaction: support = true
        let score = c * 2 + (if support: 1 else: 0)
        if score > bestScore: bestScore = score; best = i
      var pts: seq[(Ex, Ex, string)]
      if best >= 0: pts.add (mine[best].rx, mine[best].ry, pointName(mine[best]))
      else: pts.add (ex(0), ex(0), (if be.name.len > 0: $be.name[0] else: "A"))
      # a second point for the check: another place where unknowns act
      for f in mine:
        if f.unk >= 0 and f.kind != fkCouple and not (f.rx == pts[0][0] and f.ry == pts[0][1]):
          pts.add (f.rx, f.ry, pointName(f)); break
      for k, (px, py, pname) in pts:
        var parts: seq[Ex]
        var total = ex(0)
        for f in mine:
          let c = if f.kind == fkCouple: f.mag else: (f.rx - px) * f.mag * f.uy - (f.ry - py) * f.mag * f.ux
          parts.add c
          total = total + c
        if k == 0:
          inc n
          let name = "(" & $n & ")"
          shown[bi].add "\\textstyle\\sum M_{" & pname & "} = " & compTex(parts) & " = 0 \\quad " & name
          eqs.add Eq(name: name, what: "ΣM about " & pname & " on " & b.name, e: total, marks: marks)
        else:
          extra.add Eq(name: "ΣM_" & pname, what: "\\textstyle\\sum M_{" & pname & "} = " & compTex(parts) & " = 0", e: total)

# ── solving

proc dirWord(f: Force; v: float): string =
  let d = f.dir * (if v < 0: -1.0 else: 1.0)
  if abs(d.x) > 0.97: (if d.x > 0: "to the right" else: "to the left")
  elif abs(d.y) > 0.97: (if d.y > 0: "upward" else: "downward")
  else: "at " & fmtNum(degOf(d), 3) & "°"

proc unitOf(u: int): string = (if atoms[u].unit.len > 0: atoms[u].unit else: "")

proc solveScene*(): Solution =
  resetAtoms()
  warnings.setLen 0
  var m: Model
  var flips: seq[bool]
  var res: Table[int, Ex]
  var solveSteps: seq[Step]
  var eqs, extra: seq[Eq]
  var shown: seq[seq[string]]
  var impending = false
  var cases: seq[(string, Table[int, Ex], seq[Step])]
  var unknowns: seq[int]
  var msg = ""
  for attempt in 0..2:
    resetAtoms(); warnings.setLen 0
    m = Model()
    build(flips, m)
    eqs.setLen 0; extra.setLen 0; shown.setLen 0
    equations(m, eqs, shown, extra)
    unknowns.setLen 0
    for f in m.forces:
      if f.unk >= 0 and f.unk notin unknowns: unknowns.add f.unk
    for q in m.quests:
      if q >= 0 and q notin unknowns: unknowns.add q
    var live = 0
    for e in eqs:
      if not e.e.isZero: inc live
    result.unknowns = unknowns.len
    result.eqs = live
    if m.bodies.len == 0:
      return Solution(msg: "Draw a body to start: a block, a knot, a pulley or a beam.")
    # one rough contact and one more unknown than equations: the body is about to slip, two cases
    var roughGiven: seq[int]
    for i, c in m.contacts:
      if c.rough and c.muGiven and c.fF >= 0: roughGiven.add i
    impending = unknowns.len == live + 1 and roughGiven.len == 1 and m.quests.len > 0
    res.clear; solveSteps.setLen 0; cases.setLen 0
    if impending:
      let c = m.contacts[roughGiven[0]]
      let f = m.forces[c.fF]
      let N = m.forces[c.nF]
      for (sgn, word) in [(1, c.words[0]), (-1, c.words[1])]:
        var e2 = eqs
        let val = c.mu * N.mag * rat(sgn)
        for e in e2.mitems: e.e = subst(e.e, f.unk, val)
        var r: Table[int, Ex]
        var st: seq[Step]
        var us = unknowns
        us.delete(us.find(f.unk))
        msg = solveSystem(e2, us, r, st)
        if msg.len > 0: break
        r[f.unk] = subst(val, N.unk, r[N.unk])
        let motion = if sgn > 0: c.words[1] else: c.words[0]
        cases.add ("About to slide " & motion.replace("to the ", "") & ": friction at its limit, acting " & word, r, st)
      # the case where the quantities asked for come out positive first (pulling, not pushing)
      if cases.len == 2:
        let sv0 = sampleVals()
        var neg = 0
        for qu in m.quests:
          if qu in cases[0][1] and eval(cases[0][1][qu], sv0) < 0: inc neg
        if neg > 0: swap(cases[0], cases[1])
      break
    msg = solveSystem(eqs, unknowns, res, solveSteps)
    if msg.len > 0: break
    # friction drawn the way it really acts: redo with the friction flipped where it came out negative
    let sv = sampleVals()
    var vals = sv
    for u, v in res: vals[u] = eval(v, sv)
    var again = false
    flips.setLen m.contacts.len
    for i, c in m.contacts:
      if c.fF >= 0 and vals[m.forces[c.fF].unk] < -1e-9:
        flips[i] = not flips[i]; again = true
    if not again: break
  result.understood = m.understood
  for w in warnings: result.warnings.add w
  result.bodies = m.bodies
  result.forces = m.forces
  # what the drawing shows
  for b in m.bodies:
    let e = el(b.el)
    var s = b.name.capitalizeAscii
    case e.kind
    of "block":
      if e.body != 0:
        let sup = el(e.body)
        s.add " rests on " & (if sup.kind == "block": "another block" else: "the " & sup.kind)
        s.add (if sup.rough: " (rough" & (if sup.mu.val.strip == "?": ", μ to find)" elif sup.mu.sym.len > 0 or sup.mu.val.len > 0: ", μ" & (if sup.mu.val.strip.len > 0: " = " & sup.mu.val.strip else: "") & ")" else: ")") else: " (smooth)")
      else: s.add " hangs free"
    of "beam": s.add ", " & fmtNum(beamLen(e)) & " m long"
    of "pulley": s.add (if e.fixed: " turns on a fixed axle" else: " is movable")
    else: discard
    let ms = e.mass
    if b.kind != "axle":
      s.add if ms.sym.len > 0 or ms.val.len > 0: "; mass " & symPlain(ms.sym) & (if ms.val.len > 0: (if ms.sym.len > 0: " = " else: "") & ms.val else: "") else: "; massless"
    result.understood.add s & "."
  var toFind: seq[string]
  for u in unknowns: toFind.add atoms[u].plain
  var findTex: seq[string]
  for u in unknowns: findTex.add "$" & atoms[u].tex & "$"
  if toFind.len > 0: result.understood.add "To find: " & findTex.join(", ") & "."
  if msg.len > 0:
    result.msg = msg
    let missing = unknowns.len - result.eqs
    if missing > 0 and not impending:
      # which unknowns, once given a value, leave a system that solves: try each (and each pair when two are missing)
      result.missing = missing
      proc solvesWith(given: seq[int]): bool =
        var rest: seq[int]
        for u in unknowns:
          if u notin given: rest.add u
        for u in given: atoms[u].unknown = false
        var r: Table[int, Ex]
        var st: seq[Step]
        try: result = solveSystem(eqs, rest, r, st) == ""
        except MathError: result = false
        for u in given: atoms[u].unknown = true
      proc elementOf(u: int): int =
        for f in m.forces:
          if f.mag.hasAtom(u): return f.el
        0
      var good: seq[int]
      if missing == 1:
        for u in unknowns:
          if solvesWith(@[u]): good.add u
      elif missing == 2 and unknowns.len <= 12:
        for i in 0 ..< unknowns.len:
          for j in i + 1 ..< unknowns.len:
            if solvesWith(@[unknowns[i], unknowns[j]]):
              for u in [unknowns[i], unknowns[j]]:
                if u notin good: good.add u
      for u in good: result.fixable.add (atoms[u].tex, elementOf(u))
      var names: seq[string]
      for u in good: names.add "$" & atoms[u].tex & "$"
      let need = if missing == 1: "one more value" else: $missing & " more values"
      result.msg = "There are " & $unknowns.len & " unknowns but only " & $result.eqs & " equations, so the drawing needs " & need & ". " &
        (if good.len > 0: "Give a value to " & (if missing == 1: "one" else: $missing) & " of these to proceed: " & names.join(", ") & "."
         else: "Give some of the unknowns a value, or add a support.")
      result.understood[^1].add " Please add a value to " & (if missing == 1: "1" else: $missing) & " of " &
        (if good.len > 0: "these: " & names.join(", ") else: "them") & " to proceed."
    return
  # ── the worked solution
  var steps: seq[Step]
  for bi, b in m.bodies:
    var lines: seq[string]
    var words: seq[string]
    for f in m.forces:
      if f.body == bi:
        let w = "$" & f.sym & "$: " & f.what
        if w notin words: words.add w
    var st = step("Free-body diagram of the " & b.name, "isolate the body; draw every force on it",
                  shown[bi], words.join("; ") & ".")
    st.body = bi
    st.marks = @[b.el]
    if b.tilted: st.note.add " Axes: x′ along the slope, y′ perpendicular to it, so the unknown contact forces each sit on one axis."
    steps.add st
  steps.add step("Count the unknowns", "statically determinate?", @[],
                 $unknowns.len & " unknown" & (if unknowns.len == 1: "" else: "s") & " (" & toFind.join(", ") & ") and " &
                 $result.eqs & " independent equations" &
                 (if impending: ": one short, so the friction is set at its limit μN (the body is about to slip) and both directions are tried."
                  else: ": the equations fix every unknown."))
  var final = res
  if impending:
    for (title, r, st) in cases:
      steps.add step(title, "f = μN at the point of slipping", @[], "", st)
    final = cases[0][1]
  else:
    steps.add step("Solve the equations", "one unknown at a time", @[], "", solveSteps)
  # numbers and directions
  let base = atomValues()
  let sv = sampleVals()
  proc valuesOf(r: Table[int, Ex]; v0: seq[float]): seq[float] =
    result = v0
    for u, x in r: result[u] = eval(x, v0)
  let vals = valuesOf(final, base)
  let svals = valuesOf(final, sv)
  var lettersOnly = false
  for u in unknowns:
    if vals[u].isNaN: lettersOnly = true
  # the drawn direction before solving: unknowns taken positive
  var ones = svals
  for u in unknowns: ones[u] = 1.0
  for f in result.forces.mitems:
    let d: Vec = (eval(f.ux, sv), eval(f.uy, sv))
    f.dir = d
    f.value = eval(f.mag, vals)
    f.sample = eval(f.mag, svals)
    f.assumed = d * (if eval(f.mag, ones) < 0: -1.0 else: 1.0)
  for u in unknowns: result.values.add (atoms[u].plain, vals[u])
  for f in result.forces:
    if f.kind == fkSpring and f.unk >= 0 and atoms[f.unk].dim == dLen and vals[f.unk] < -1e-9 and
       result.warnings.allIt(not it.startsWith("$" & atoms[f.unk].tex)):
      result.warnings.add "$" & atoms[f.unk].tex & "$ is negative: the spring is compressed, pushing instead of pulling."
  var numLines: seq[string]
  for (title, r, _) in (if impending: cases else: @[("", final, newSeq[Step]())]):
    let vv = valuesOf(r, base)
    if impending: result.answers.add Answer(tex: "", num: "", note: title)
    for u in unknowns:
      let x = r[u]
      var a = Answer(tex: atoms[u].tex & " = " & tex(x))
      if not vv[u].isNaN:
        a.num = fmtVal(vv[u], unitOf(u))
        if not x.isConst: numLines.add atoms[u].tex & " = " & tex(x, true) & " = " & fmtNum(vv[u]) & "\\ \\text{" & unitOf(u).replace("²", "^2") & "}"
      result.answers.add a
  # notes: friction direction, negative reactions, the friction check
  for c in m.contacts:
    let N = result.forces[c.nF]
    let nv = if lettersOnly: N.sample else: N.value
    if nv < -1e-9:
      result.warnings.add "$" & N.sym & "$ comes out negative: the body would lose contact here."
    if c.fF < 0 or impending: continue
    let f = result.forces[c.fF]
    let fv = if lettersOnly: f.sample else: f.value
    let real = f.dir * (if fv < 0: -1.0 else: 1.0)
    let way = if m.bodies[f.body].tilted: (if dot(real, m.bodies[f.body].t) > 0: c.words[0] else: c.words[1])
              else: dirWord(f, fv)
    let note = "Friction $" & f.sym & "$ acts " & way & "."
    if c.muUnknown:
      let mu = final[f.unk] / final[N.unk]
      let muv = abs(f.value / N.value)
      result.answers.add Answer(tex: "\\mu_{\\min} = \\frac{" & f.sym & "}{" & N.sym & "} = " & tex(mu),
                                num: (if muv.isNaN: "" else: fmtNum(muv)), note: "smallest friction coefficient that holds it")
      steps.add step("Smallest friction coefficient", "|f| ≤ μN", @["\\mu \\ge \\frac{" & f.sym & "}{" & N.sym & "} = " & tex(mu)], note)
    elif c.muGiven and not lettersOnly:
      let lim = abs(eval(c.mu, base) * N.value)
      let holds = abs(f.value) <= lim + 1e-9
      steps.add step("Can friction hold it?", "|f| ≤ μN", @["|" & f.sym & "| = " & fmtNum(abs(f.value)) &
                     (if holds: " \\le " else: " > ") & "\\mu " & N.sym & " = " & fmtNum(lim)],
                     note & (if holds: " It is within the limit, so the body stays at rest." else:
                       " That is more than friction can supply: the body slips, so it is not in equilibrium (a dynamics problem)."))
      if not holds: result.warnings.add "Friction cannot hold: the needed " & fmtNum(abs(f.value)) & " N is above μN = " & fmtNum(lim) & " N."
    else:
      result.answers.add Answer(note: note)
  for f in result.forces:
    if f.kind == fkReaction and f.unk >= 0 and f.value < -1e-9:
      result.answers.add Answer(note: "$" & f.sym & "$ is negative: it acts " & dirWord(f, f.value) & ", opposite to the direction assumed.")
  if numLines.len > 0: steps.add step("Put in the numbers", "letters first, numbers last", numLines,
                                      "g = " & fmtNum(atoms[findAtom("s:g")].value, 4) & " m/s².")
  # check: substitute back, and an equation not used
  var okAll = true
  var chk: seq[string]
  for e in eqs:
    var x = e.e
    for u, v in final: x = subst(x, u, v)
    if not x.isZero: okAll = false
  chk.add "\\text{all " & $eqs.len & " equations hold exactly with the answers}"
  for e in extra:
    var x = e.e
    for u, v in final: x = subst(x, u, v)
    chk.add e.what & (if x.isZero: "\\ \\checkmark" else: "\\ \\text{fails}")
    if not x.isZero: okAll = false
  var unitsGood = true
  for e in eqs:
    if not unitsOk(e.e): unitsGood = false
  steps.add step("Check", "substitute the answers back", chk,
                 (if extra.len > 0: "The moment equation about a second point was not used to solve, so it is an independent check. " else: "") &
                 (if unitsGood: "Every term of every equation has the same units." else: "Warning: some terms have different units."))
  result.steps = steps
  result.ok = okAll
  result.solved = true
  result.verdict = if okAll: "Verified: the answers satisfy every equation exactly" & (if extra.len > 0: ", including an independent moment check" else: "") & "."
                   else: "The check failed: the answers do not satisfy every equation."
