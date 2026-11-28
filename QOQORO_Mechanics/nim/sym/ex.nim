## Exact expressions: a reduced polynomial over a polynomial, with exact trigonometry of angles,
## substitution, evaluation, unit checks and LaTeX output.

import std/[algorithm, math, strutils, sets]
import poly
export poly

type Ex* = object
  n*, d*: Poly

proc rationalize(n, d: var Poly) =
  ## clear square roots from a numeric denominator: (a + b√r) → multiply by (a − b√r).
  ## A denominator with letters keeps its roots, as in a textbook: m₁ + √3 m₂.
  for t in d:
    for f in t.m:
      if atoms[f.a].kind != akSqrt: return
  for _ in 1..4:
    var s = -1
    for t in d:
      for f in t.m:
        if atoms[f.a].kind == akSqrt: s = f.a
    if s < 0: return
    let a = coeffIn(d, s, 0)
    let b = coeffIn(d, s, 1)
    let conj = subP(a, mulRaw(b, patom(s)))
    n = mulP(n, conj)
    d = mulP(d, conj)

const MaxTerms* = 400   ## beyond this an expression is too large to show or to solve quickly

proc mk*(n0, d0: Poly): Ex =
  var n = n0
  var d = d0
  if n.len + d.len > MaxTerms: fail "the expressions grew too large; give some quantities numbers instead of letters"
  if d.isZero: fail "division by zero"
  if n.isZero: return Ex(n: @[], d: pconst(1))
  rationalize(n, d)
  if d.isZero: fail "division by zero"
  if not d.isConst:
    # cancel the common factor; if finding it outgrows 64-bit numbers the fraction stays as it is (still exact)
    var g = pconst(1)
    try: g = gcdP(n, d)
    except MathError: discard
    if not g.isConst:
      var q: Poly
      if divExact(n, g, q): n = q
      if divExact(d, g, q): d = q
  if d.isConst:
    n = scaleP(n, inv(d.constVal))
    d = pconst(1)
  else:
    let c = ratContent(d)
    n = scaleP(n, inv(c))
    d = scaleP(d, inv(c))
  Ex(n: n, d: d)

proc ex*(r: Rat): Ex = Ex(n: pconst(r), d: pconst(1))
proc ex*(i: int): Ex = ex(rat(i))
proc atomEx*(a: int): Ex = Ex(n: patom(a), d: pconst(1))
proc isZero*(e: Ex): bool = e.n.isZero
proc isConst*(e: Ex): bool = e.n.isConst and e.d.isConst
proc constVal*(e: Ex): Rat = e.n.constVal

proc `+`*(a, b: Ex): Ex =
  if a.d == b.d: mk(addP(a.n, b.n), a.d)
  else: mk(addP(mulP(a.n, b.d), mulP(b.n, a.d)), mulP(a.d, b.d))
proc `-`*(a: Ex): Ex = Ex(n: negP(a.n), d: a.d)
proc `-`*(a, b: Ex): Ex = a + (-b)
proc `*`*(a, b: Ex): Ex = mk(mulP(a.n, b.n), mulP(a.d, b.d))
proc `/`*(a, b: Ex): Ex =
  if b.isZero: fail "division by zero"
  mk(mulP(a.n, b.d), mulP(a.d, b.n))
proc `*`*(a: Ex; r: Rat): Ex = mk(scaleP(a.n, r), a.d)
proc `*`*(r: Rat; a: Ex): Ex = a * r
proc `==`*(a, b: Ex): bool = (a - b).isZero

proc hasAtom*(e: Ex; a: int): bool = e.n.hasAtom(a) or e.d.hasAtom(a)

proc atomsOf*(e: Ex): seq[int] =
  var s: HashSet[int]
  for p in [e.n, e.d]:
    for t in p:
      for f in t.m:
        s.incl f.a
        let at = atoms[f.a]
        if at.kind in {akSin, akCos} and at.base >= 0: s.incl at.base
  for a in s: result.add a
  result.sort

# ── angles

type Angle* = object
  sym*: int     ## angle symbol atom, or -1
  k*: int       ## coefficient of the symbol (-1, 0, 1)
  deg*: Rat     ## numeric part in degrees

proc numAngle*(d: Rat): Angle = Angle(sym: -1, k: 0, deg: d)
proc symAngle*(s: int; k = 1; d = rat(0)): Angle = Angle(sym: s, k: k, deg: d)

proc exactTrig*(deg: Rat): tuple[s, c: Ex] =
  ## sin and cos of a numeric angle: exact at multiples of 30° and 45°, otherwise atoms of the reference angle
  var d = deg
  let full = rat(360)
  while d < rat(0): d = d + full
  while not (d < full): d = d - full
  var q = 0
  var r = d
  while not (r < rat(90)):
    r = r - rat(90)
    inc q
  var s0, c0: Ex          # sin and cos of r, 0 ≤ r < 90
  if r.isZero: s0 = ex(0); c0 = ex(1)
  elif r == rat(30): s0 = ex(rat(1, 2)); c0 = mk(scaleP(patom(sqrtAtom(3)), rat(1, 2)), pconst(1))
  elif r == rat(45):
    s0 = mk(scaleP(patom(sqrtAtom(2)), rat(1, 2)), pconst(1)); c0 = s0
  elif r == rat(60): s0 = mk(scaleP(patom(sqrtAtom(3)), rat(1, 2)), pconst(1)); c0 = ex(rat(1, 2))
  else:
    s0 = atomEx(trigAtom(true, -1, r)); c0 = atomEx(trigAtom(false, -1, r))
  case q
  of 0: (s0, c0)
  of 1: (c0, -s0)
  of 2: (-s0, -c0)
  else: (-c0, s0)

proc sinA*(a: Angle): Ex
proc cosA*(a: Angle): Ex =
  if a.sym < 0 or a.k == 0: return exactTrig(a.deg).c
  let (sd, cd) = exactTrig(a.deg)
  let st = atomEx(trigAtom(true, a.sym, rat(0))) * rat(a.k)
  let ct = atomEx(trigAtom(false, a.sym, rat(0)))
  ct * cd - st * sd
proc sinA*(a: Angle): Ex =
  if a.sym < 0 or a.k == 0: return exactTrig(a.deg).s
  let (sd, cd) = exactTrig(a.deg)
  let st = atomEx(trigAtom(true, a.sym, rat(0))) * rat(a.k)
  let ct = atomEx(trigAtom(false, a.sym, rat(0)))
  st * cd + ct * sd

proc angleValue*(a: Angle): float =
  a.deg.toF + (if a.sym >= 0: a.k.float * atoms[a.sym].value else: 0.0)

# ── linear structure, substitution, evaluation

proc linear*(e: Ex; u: int; c1, c0: var Ex): bool =
  ## e = c1·u + c0 with c1, c0 free of u
  if e.d.hasAtom(u) or degIn(e.n, u) > 1: return false
  c1 = mk(coeffIn(e.n, u, 1), e.d)
  c0 = mk(coeffIn(e.n, u, 0), e.d)
  true

proc substP(p: Poly; u: int; v: Ex): Ex =
  result = ex(0)
  for t in p:
    var e = 0
    var rest: Mono
    for f in t.m:
      if f.a == u: e = f.e else: rest.add f
    var term = Ex(n: @[Term(c: t.c, m: rest)], d: pconst(1))
    for _ in 1..e: term = term * v
    result = result + term

proc subst*(e: Ex; u: int; v: Ex): Ex =
  if not e.hasAtom(u): return e
  substP(e.n, u, v) / substP(e.d, u, v)

proc evalP(p: Poly; vals: openArray[float]): float =
  for t in p:
    var x = t.c.toF
    for f in t.m: x *= pow(vals[f.a], f.e.float)
    result += x

proc atomValues*(): seq[float] =
  for i in 0 ..< atoms.len: result.add atomValue(i)

proc eval*(e: Ex; vals: openArray[float]): float = evalP(e.n, vals) / evalP(e.d, vals)
proc eval*(e: Ex): float = eval(e, atomValues())

# ── units

proc dimOf(m: Mono): array[3, int] =
  for f in m:
    for k in 0..2: result[k] += atoms[f.a].dim[k] * f.e

proc unitsOk*(e: Ex): bool =
  for p in [e.n, e.d]:
    for i in 1 ..< p.len:
      if dimOf(p[i].m) != dimOf(p[0].m): return false
  true

# ── LaTeX

proc texRat*(r: Rat): string =
  if r.d == 1: $r.n
  else: (if r.n < 0: "-" else: "") & "\\tfrac{" & $abs(r.n) & "}{" & $r.d & "}"

proc fmtNum*(x: float; sig = 3): string =
  ## a value to `sig` significant figures, without trailing zeros
  if x.isNaN: return "?"
  if x == 0: return "0"
  let ax = abs(x)
  if ax >= 1e6 or ax < 1e-3:
    let e = int(floor(log10(ax)))
    return fmtNum(x / pow(10.0, e.float), sig) & "\\times 10^{" & $e & "}"
  let digits = max(0, sig - 1 - int(floor(log10(ax))))
  result = formatFloat(x, ffDecimal, digits)
  if '.' in result: result = result.strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'})
  if result == "-0": result = "0"

proc texAtom(i, e: int; numbers: bool): string =
  let a = atoms[i]
  if numbers:
    case a.kind
    of akSym:
      let v = a.value
      if not v.isNaN:
        let s = fmtNum(v, 4) & (if a.angle: "^\\circ" else: "")
        return (if v < 0 or e != 1: "(" & s & ")" else: s) & (if e != 1: "^{" & $e & "}" else: "")
    of akSin, akCos:
      if a.base >= 0 and not atoms[a.base].value.isNaN:
        let fn = if a.kind == akSin: "\\sin" else: "\\cos"
        return fn & (if e != 1: "^{" & $e & "}" else: "") & " " & fmtNum(atoms[a.base].value, 4) & "^\\circ"
    of akSqrt: discard
  case a.kind
  of akSym: (if e == 1: a.tex else: "{" & a.tex & "}^{" & $e & "}")
  of akSin, akCos:
    if e == 1: a.tex
    else:
      let fn = if a.kind == akSin: "\\sin" else: "\\cos"
      fn & "^{" & $e & "}" & a.tex[fn.len .. ^1]
  of akSqrt: a.tex

proc texMono(c: Rat; m: Mono; numbers: bool): string =
  ## c ≥ 0 expected (the sign is written by the caller)
  var fs = m
  proc key(f: Fac): (int, int, int) =
    let valued = numbers and atoms[f.a].kind == akSym and not atoms[f.a].value.isNaN
    ((if valued: 0 else: 1), atoms[f.a].rank, f.a)
  fs.sort(proc (x, y: Fac): int = cmp(key(x), key(y)))
  var parts: seq[string]
  if not c.isOne or fs.len == 0: parts.add texRat(c)
  for f in fs: parts.add texAtom(f.a, f.e, numbers)
  if numbers: return parts.join(" \\cdot ")
  else:
    result = parts.join(" ")
    result = result.replace("} \\sqrt", "}\\sqrt")

proc unknownFirst(t: Term): int =
  for f in t.m:
    if atoms[f.a].unknown: return 0
  1

proc displayOrder*(p: Poly): Poly =
  result = p
  result.sort(proc (x, y: Term): int =
    result = cmp(unknownFirst(x), unknownFirst(y))
    if result != 0: return
    var kx, ky: seq[(int, int, int)]
    for f in x.m: kx.add (atoms[f.a].rank, f.a, -f.e)
    for f in y.m: ky.add (atoms[f.a].rank, f.a, -f.e)
    kx.sort; ky.sort
    for i in 0 ..< min(kx.len, ky.len):
      if kx[i] != ky[i]: return cmp(kx[i], ky[i])
    result = cmp(ky.len, kx.len))
  # lead with a positive term when the sum has one
  if result.len > 1 and result[0].c.n < 0:
    for i in 1 ..< result.len:
      if result[i].c.n > 0 and unknownFirst(result[i]) == unknownFirst(result[0]):
        let t = result[i]
        result.delete(i)
        result.insert(t, 0)
        break

proc texSum*(p: Poly; numbers = false): string =
  if p.len == 0: return "0"
  for i, t in displayOrder(p):
    let neg = t.c.n < 0
    let body = texMono(if neg: -t.c else: t.c, t.m, numbers)
    if i == 0: result = (if neg: "-" else: "") & body
    else: result.add (if neg: " - " else: " + ") & body

proc monoGcd(p: Poly): Mono =
  if p.len == 0: return
  result = p[0].m
  for t in p[1 .. ^1]:
    var g: Mono
    for f in result:
      for h in t.m:
        if h.a == f.a: g.add (f.a, min(f.e, h.e))
    result = g

proc texFactored(p: Poly; numbers: bool): string =
  ## integer-coefficient polynomial: pull out a common number and monomial, "m g(\sin\theta - \mu\cos\theta)"
  if p.len <= 1: return texSum(p, numbers)
  var k = 0'i64
  for t in p: k = igcd(k, t.c.n)
  let g = monoGcd(p)
  if k <= 1 and g.len == 0: return texSum(p, numbers)
  var inner: Poly
  for t in p:
    var m: Mono
    discard monoDiv(t.m, g, m)
    inner.add Term(c: t.c / rat(k), m: m)
  norm(inner)
  var lead = ""
  if k > 1: lead = $k
  if g.len > 0: lead = (if lead.len > 0: lead & (if numbers: " \\cdot " else: " ") else: "") & texMono(rat(1), g, numbers)
  lead & "\\left(" & texSum(inner, numbers) & "\\right)"

proc tex*(e: Ex; numbers = false): string =
  if e.n.isZero: return "0"
  var L = 1'i64
  for p in [e.n, e.d]:
    for t in p: L = L div igcd(L, t.c.d) * t.c.d
  let n = scaleP(e.n, rat(L))
  let d = scaleP(e.d, rat(L))
  var allNeg = true
  for t in n:
    if t.c.n > 0: allNeg = false
  if d.isConst and d.constVal.isOne: return texFactored(n, numbers)
  let nn = if allNeg and n.len > 0: negP(n) else: n
  let top = texFactored(nn, numbers)
  let bot = texFactored(d, numbers)
  (if allNeg: "-" else: "") & "\\frac{" & top & "}{" & bot & "}"

proc texEq*(e: Ex): string =
  ## an expression equal to zero, written as (terms with unknowns) = (the rest)
  var lhs, rhs: Poly
  for t in e.n:
    if unknownFirst(t) == 0: lhs.add t else: rhs.add negP(@[t])[0]
  norm(lhs); norm(rhs)
  if lhs.len == 0: return texSum(negP(rhs)) & " = 0"
  var allNeg = true
  for t in lhs:
    if t.c.n > 0: allNeg = false
  if allNeg:
    lhs = negP(lhs); rhs = negP(rhs)
  texSum(lhs) & " = " & texSum(rhs)
