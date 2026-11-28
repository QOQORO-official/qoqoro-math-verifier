# Included by mechanics.nim: the scene (what is drawn), quantities with units, and the geometry
# shared by the solver and the drawing: surface frames, block poses, points on beams, rope paths.

type
  Q* = object                 ## a quantity: an optional letter and an optional value ("5 kg", "?" = find it)
    sym*, val*: string
  El* = object
    id*: int
    kind*: string             ## ground wall ceiling incline block knot pulley beam pt pin roller fixed rope force couple load
    x*, y*, x2*, y2*, w*, h*, s*, s2*: float
    flip*, rough*, fixed*, axle*: bool
    body*: int                ## block: the surface it rests on; supports, points, loads: their body (0 = fixed)
    path*: seq[int]           ## rope: the nodes it runs through
    name*: string
    mass*, ang*, mu*, mag*, mag2*, len*, pos*: Q
  Scene* = object
    title*: string
    els*: seq[El]
    nextId*: int
    g*: string
  Vec* = tuple[x, y: float]

var scene*: Scene

proc `+`*(a, b: Vec): Vec = (a.x + b.x, a.y + b.y)
proc `-`*(a, b: Vec): Vec = (a.x - b.x, a.y - b.y)
proc `*`*(a: Vec; k: float): Vec = (a.x * k, a.y * k)
proc dot*(a, b: Vec): float = a.x * b.x + a.y * b.y
proc cross*(a, b: Vec): float = a.x * b.y - a.y * b.x
proc vlen*(a: Vec): float = sqrt(a.x * a.x + a.y * a.y)
proc unit*(a: Vec): Vec = (let l = vlen(a); if l < 1e-12: (1.0, 0.0) else: (a.x / l, a.y / l))
proc perp*(a: Vec): Vec = (-a.y, a.x)
proc dirOf*(deg: float): Vec = (cos(deg * PI / 180), sin(deg * PI / 180))
proc degOf*(v: Vec): float = arctan2(v.y, v.x) * 180 / PI
proc snap*(v: float; step = 0.1): float = round(v / step) * step

proc idx*(id: int): int =
  for i, e in scene.els:
    if e.id == id: return i
  -1
proc has*(id: int): bool = idx(id) >= 0
proc el*(id: int): El =
  let i = idx(id)
  if i >= 0: scene.els[i] else: El(kind: "none")

# ── quantities

const greek = [("theta", "\\theta", "θ"), ("alpha", "\\alpha", "α"), ("beta", "\\beta", "β"), ("gamma", "\\gamma", "γ"),
               ("phi", "\\phi", "φ"), ("mu", "\\mu", "μ"), ("omega", "\\omega", "ω"), ("tau", "\\tau", "τ"),
               ("sigma", "\\sigma", "σ"), ("lambda", "\\lambda", "λ"), ("delta", "\\delta", "δ"), ("rho", "\\rho", "ρ"),
               ("psi", "\\psi", "ψ"), ("eta", "\\eta", "η")]

proc splitSym(s: string): (string, string) =
  var t = s.strip
  let us = t.find('_')
  if us > 0: return (t[0 ..< us], t[us+1 .. ^1].replace("{", "").replace("}", ""))
  var i = t.len
  while i > 1 and t[i-1] in Digits: dec i
  if i < t.len: return (t[0 ..< i], t[i .. ^1])
  (t, "")

proc symTex*(s: string): string =
  var (b, sub) = splitSym(s)
  var base = b
  var isGreek = false
  for (n, tx, u) in greek:
    if b == n or b == u: base = tx; isGreek = true
  if not isGreek and b.len > 1 and b.allCharsInSet({'\x00'..'\x7f'}):
    sub = b[1 .. ^1] & sub; base = b[0 .. 0]
  if sub.len > 0: base & "_{" & sub & "}" else: base

proc symPlain*(s: string): string =
  var (b, sub) = splitSym(s)
  for (n, _, u) in greek:
    if b == n: b = u
  const subs = ["₀", "₁", "₂", "₃", "₄", "₅", "₆", "₇", "₈", "₉"]
  if sub.len > 0 and sub.allCharsInSet(Digits):
    for c in sub: b.add subs[ord(c) - ord('0')]
  elif sub.len > 0: b.add "_" & sub
  b

type QVal* = object
  unknown*, given*: bool      ## "?" / a number was given
  value*: float               ## SI
  exact*: Rat
  dim*: array[3, int]
  bad*: string                ## why the value could not be read

const dMass* = [1, 0, 0]
const dForce* = [1, 1, -2]
const dLen* = [0, 1, 0]
const dMoment* = [1, 2, -2]
const dLoad* = [1, 0, -2]
const dNone* = [0, 0, 0]

proc readQ*(v: string; expect: array[3, int]): QVal =
  ## "5 kg", "2.5 kN", "30°", "0.3", "400 N/m", "50 N·m", "?" → SI value and dimension
  var t = v.strip.replace("·", " ").replace("*", " ")
  if t.len == 0: return
  if t == "?": result.unknown = true; return
  var i = 0
  while i < t.len and t[i] in {'0'..'9', '.', '-', '+', 'e', 'E', '/'}:
    if t[i] in {'e', 'E'} and (i + 1 >= t.len or t[i+1] notin {'0'..'9', '-', '+'}): break
    inc i
  let num = t[0 ..< i]
  let u = t[i .. ^1].strip.replace(" ", "").toLowerAscii
  try: result.exact = parseRat(num)
  except CatchableError:
    result.bad = "“" & v & "” is not a number"; return
  var f = rat(1)
  case u
  of "": result.dim = expect
  of "kg": result.dim = dMass
  of "g": result.dim = dMass; f = rat(1, 1000)
  of "n": result.dim = dForce
  of "kn": result.dim = dForce; f = rat(1000)
  of "mn": result.dim = dForce; f = rat(1000000)
  of "m": result.dim = dLen
  of "cm": result.dim = dLen; f = rat(1, 100)
  of "mm": result.dim = dLen; f = rat(1, 1000)
  of "°", "deg", "º": result.dim = dNone
  of "n/m": result.dim = dLoad
  of "kn/m": result.dim = dLoad; f = rat(1000)
  of "nm", "n.m": result.dim = dMoment
  of "knm", "kn.m": result.dim = dMoment; f = rat(1000)
  else: result.bad = "unknown unit “" & u & "”"; return
  result.exact = result.exact * f
  result.value = result.exact.toF
  result.given = true

proc angDeg*(q: Q; def = 30.0): float =
  let r = readQ(q.val, dNone)
  if r.given: r.value else: def

proc fmtVal*(x: float; unit: string): string =
  ## a result for the page: three significant figures, kN above 10 kN
  var v = x
  var u = unit
  if unit == "N" and abs(x) >= 1e4: v = x / 1000; u = "kN"
  if unit == "N·m" and abs(x) >= 1e4: v = x / 1000; u = "kN·m"
  fmtNum(v).replace("\\times 10^{", "e").replace("}", "") & (if u.len > 0: " " & u else: "")

# ── geometry

type Frame* = object
  o*, t*, n*: Vec            ## origin, tangent (+x or up the slope), outward normal
  len*: float

proc inclineH*(e: El): float = e.w * tan(angDeg(e.ang) * PI / 180)

proc blockPose*(b: El): (Vec, Frame)

proc frameOf*(e: El): Frame =
  case e.kind
  of "ground": Frame(o: (e.x, e.y), t: (1.0, 0.0), n: (0.0, 1.0), len: e.x2 - e.x)
  of "ceiling": Frame(o: (e.x, e.y), t: (1.0, 0.0), n: (0.0, -1.0), len: e.x2 - e.x)
  of "wall": Frame(o: (e.x, e.y), t: (0.0, 1.0), n: (if e.flip: (-1.0, 0.0) else: (1.0, 0.0)), len: e.y2 - e.y)
  of "incline":
    let a = angDeg(e.ang) * PI / 180
    if e.flip: Frame(o: (e.x + e.w, e.y), t: (-cos(a), sin(a)), n: (sin(a), cos(a)), len: e.w / cos(a))
    else: Frame(o: (e.x, e.y), t: (cos(a), sin(a)), n: (-sin(a), cos(a)), len: e.w / cos(a))
  of "block":
    let (c, f) = blockPose(e)
    Frame(o: c + f.n * (e.h / 2), t: f.t, n: f.n, len: e.w)
  else: Frame(o: (e.x, e.y), t: (1.0, 0.0), n: (0.0, 1.0))

var poseDepth = 0
proc blockPose*(b: El): (Vec, Frame) =
  let sup = el(b.body)
  if b.body == 0 or sup.kind == "none" or poseDepth > 8:
    return ((b.x, b.y), Frame(t: (1.0, 0.0), n: (0.0, 1.0)))
  inc poseDepth
  let f = frameOf(sup)
  dec poseDepth
  let p = f.o + f.t * b.s
  (p + f.n * (b.h / 2), f)

proc beamA*(b: El): Vec = (b.x, b.y)
proc beamB*(b: El): Vec = (b.x2, b.y2)
proc beamLen*(b: El): float = vlen(beamB(b) - beamA(b))
proc beamU*(b: El): Vec = unit(beamB(b) - beamA(b))
proc onBeam*(b: El; s: float): Vec = beamA(b) + beamU(b) * s

proc nodePos*(id: int): Vec =
  let e = el(id)
  case e.kind
  of "block": blockPose(e)[0]
  of "pt", "pin", "roller", "fixed":
    if e.body != 0 and el(e.body).kind == "beam": onBeam(el(e.body), e.s) else: (e.x, e.y)
  else: (e.x, e.y)

proc isBody*(e: El): bool = e.kind in ["block", "knot", "beam"] or (e.kind == "pulley" and not e.fixed)

# rope paths: straight segments between tangent points, arcs around the pulleys they wrap

type
  Seg* = object
    a*, b*: Vec
    na*, nb*: int
  Arc* = object
    c*: Vec
    r*, a0*, a1*: float      ## from angle a0 to a1 (radians), turning the rope's way
    cw*: bool
  RopeGeo* = object
    segs*: seq[Seg]
    arcs*: seq[Arc]

proc rotW(d: Vec; w: float): Vec = (if w < 0: (-d.y, d.x) else: (d.y, -d.x))

proc ropeGeo*(r: El): RopeGeo =
  let n = r.path.len
  if n < 2: return
  var pos = newSeq[Vec](n)
  var rad = newSeq[float](n)
  var wrap = newSeq[float](n)
  for i, id in r.path:
    pos[i] = nodePos(id)
    let e = el(id)
    if e.kind == "pulley" and i > 0 and i < n - 1:
      rad[i] = e.w
      let c = cross(pos[i] - nodePos(r.path[i-1]), nodePos(r.path[i+1]) - pos[i])
      wrap[i] = if c > 0: 1.0 else: -1.0
  var tin = newSeq[Vec](n)
  var tout = newSeq[Vec](n)
  for i in 0 ..< n - 1:
    let v = pos[i+1] - pos[i]
    let D = vlen(v)
    let phi = arctan2(v.y, v.x)
    let k = (wrap[i+1] * rad[i+1] - wrap[i] * rad[i]) / max(D, 1e-9)
    let psi = phi - arcsin(clamp(k, -1.0, 1.0))
    let d: Vec = (cos(psi), sin(psi))
    let a = pos[i] + rotW(d, wrap[i]) * rad[i]
    let b = pos[i+1] + rotW(d, wrap[i+1]) * rad[i+1]
    tout[i] = a; tin[i+1] = b
    result.segs.add Seg(a: a, b: b, na: r.path[i], nb: r.path[i+1])
  for i in 1 ..< n - 1:
    if rad[i] > 0:
      let a0 = arctan2(tin[i].y - pos[i].y, tin[i].x - pos[i].x)
      let a1 = arctan2(tout[i].y - pos[i].y, tout[i].x - pos[i].x)
      result.arcs.add Arc(c: pos[i], r: rad[i], a0: a0, a1: a1, cw: wrap[i] < 0)

# ── editing helpers

proc add*(e: El): int =
  var x = e
  inc scene.nextId
  x.id = scene.nextId
  scene.els.add x
  x.id

proc nextName*(): string =
  ## the next free point letter: A, B, C, …
  var used: seq[string]
  for e in scene.els: used.add e.name
  for c in 'A'..'Z':
    if $c notin used: return $c
  "P"

proc nextSym*(base: string): string =
  ## m, then m_2, m_3 … when the letter is taken
  var used: seq[string]
  for e in scene.els:
    for q in [e.mass, e.mag, e.mag2, e.mu, e.ang]: used.add q.sym
  if base notin used: return base
  for k in 2..30:
    if base & "_" & $k notin used: return base & "_" & $k
  base

proc toJsonStr*(s: Scene): string = $toJson(s)
proc fromJsonStr*(t: string): Scene =
  fromJson(result, parseJson(t), Joptions(allowMissingKeys: true, allowExtraKeys: true))

proc removeEl*(id: int) =
  ## delete an element and everything that depends on it (ropes through it, its supports and loads);
  ## blocks resting on it stay where they are, hanging free
  var gone = @[id]
  var changed = true
  while changed:
    changed = false
    for e in scene.els:
      if e.id in gone: continue
      let dep = (e.body in gone and e.kind != "block") or (e.kind in ["rope", "spring"] and e.path.anyIt(it in gone))
      if dep: gone.add e.id; changed = true
  for e in scene.els.mitems:
    if e.kind == "block" and e.body in gone and e.id notin gone:
      let c = blockPose(e)[0]
      e.body = 0; e.x = c.x; e.y = c.y
  scene.els = scene.els.filterIt(it.id notin gone)
