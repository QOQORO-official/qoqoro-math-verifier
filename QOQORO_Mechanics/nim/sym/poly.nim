## Exact rationals, atoms (symbols, sin/cos, square roots) and multivariate polynomials.
## Polynomials are kept reduced: square roots combine into one √r per term, and sin²x is
## rewritten as 1 − cos²x, so equal values have equal forms.

import std/[algorithm, tables, math, strutils]

type MathError* = object of CatchableError

proc fail*(msg: string) {.noreturn.} = raise newException(MathError, msg)

proc mulC(a, b: int64): int64 =
  if a == 0 or b == 0: return 0
  if abs(a) > high(int64) div abs(b): fail "a number grew too large for exact arithmetic"
  a * b

proc addC(a, b: int64): int64 =
  if (b > 0 and a > high(int64) - b) or (b < 0 and a < low(int64) + 1 - b):
    fail "a number grew too large for exact arithmetic"
  a + b

# ── rationals

type Rat* = object
  n*, d*: int64

proc igcd*(a, b: int64): int64 =
  var x = abs(a)
  var y = abs(b)
  while y != 0:
    let t = x mod y
    x = y
    y = t
  x

proc rat*(n: int64; d: int64 = 1): Rat =
  if d == 0: fail "division by zero"
  var g = igcd(n, d)
  if g == 0: g = 1
  result = Rat(n: n div g, d: d div g)
  if result.d < 0:
    result.n = -result.n
    result.d = -result.d

proc `+`*(a, b: Rat): Rat =
  let g = igcd(a.d, b.d)
  rat(addC(mulC(a.n, b.d div g), mulC(b.n, a.d div g)), mulC(a.d div g, b.d))
proc `-`*(a: Rat): Rat = Rat(n: -a.n, d: a.d)
proc `-`*(a, b: Rat): Rat = a + (-b)
proc `*`*(a, b: Rat): Rat =
  let g1 = igcd(a.n, b.d)
  let g2 = igcd(b.n, a.d)
  rat(mulC(a.n div g1, b.n div g2), mulC(a.d div g2, b.d div g1))
proc inv*(a: Rat): Rat = rat(a.d, a.n)
proc `/`*(a, b: Rat): Rat = a * inv(b)
proc `==`*(a, b: Rat): bool = a.n == b.n and a.d == b.d
proc isZero*(a: Rat): bool = a.n == 0
proc isOne*(a: Rat): bool = a.n == 1 and a.d == 1
proc isInt*(a: Rat): bool = a.d == 1
proc toF*(a: Rat): float = a.n.float / a.d.float
proc `<`*(a, b: Rat): bool = (a - b).n < 0
proc `$`*(a: Rat): string = (if a.d == 1: $a.n else: $a.n & "/" & $a.d)

proc parseRat*(s: string): Rat =
  ## "12", "-2.5", "1/3", "2e3", "1.5e-2"
  let t = s.strip
  if t.len == 0: fail "empty number"
  let slash = t.find('/')
  if slash > 0: return parseRat(t[0 ..< slash]) / parseRat(t[slash+1 .. ^1])
  var mant = t
  var exp10 = 0
  let e = t.toLowerAscii.find('e')
  if e > 0:
    mant = t[0 ..< e]
    exp10 = parseInt(t[e+1 .. ^1])
  var neg = false
  if mant.startsWith("-"): neg = true; mant = mant[1 .. ^1]
  elif mant.startsWith("+"): mant = mant[1 .. ^1]
  let dot = mant.find('.')
  var digits = mant
  if dot >= 0:
    digits = mant[0 ..< dot] & mant[dot+1 .. ^1]
    exp10 -= mant.len - dot - 1
  if digits.len == 0 or digits.len > 15 or not digits.allCharsInSet(Digits): fail "not a number: " & s
  var r = rat(parseBiggestInt(digits))
  if neg: r = -r
  if abs(exp10) > 15: fail "number out of range: " & s
  let p = rat(10'i64 ^ abs(exp10))
  if exp10 >= 0: r * p else: r / p

proc ratOf*(x: float; den = 1000'i64): Rat =
  ## nearest rational with the given denominator (drawing coordinates are snapped, so this is exact)
  rat(int64(round(x * den.float)), den)

# ── atoms

type
  AtomKind* = enum akSym, akSin, akCos, akSqrt
  Atom* = object
    kind*: AtomKind
    tex*, plain*, key*: string
    rank*: int          ## display order inside a product: √ first, then μ, masses, g, the rest, trig last
    base*: int          ## sin/cos: the angle symbol, or -1 for a numeric angle
    deg*: Rat           ## sin/cos of a numeric angle (0 < deg < 90)
    rad*: int64         ## √rad
    value*: float       ## numeric value (NaN when not given); angle symbols hold degrees
    dim*: array[3, int] ## exponents of kg, m, s
    unit*: string       ## unit of a result ("N", "m/s²", "kg", "")
    unknown*: bool
    angle*: bool        ## an angle symbol

var atoms*: seq[Atom]
var atomKeys: Table[string, int]

proc resetAtoms*() =
  atoms.setLen 0
  atomKeys.clear()

proc addAtom(a: Atom): int =
  if a.key in atomKeys: return atomKeys[a.key]
  result = atoms.len
  atoms.add a
  atomKeys[a.key] = result

proc findAtom*(key: string): int = atomKeys.getOrDefault(key, -1)

proc symAtom*(tex, plain: string; rank = 50; value = NaN; dim = [0, 0, 0]; unit = "";
              unknown = false; angle = false): int =
  addAtom(Atom(kind: akSym, tex: tex, plain: plain, key: "s:" & tex, rank: rank, base: -1,
               value: value, dim: dim, unit: unit, unknown: unknown, angle: angle))

proc sqrtAtom*(r: int64): int =
  addAtom(Atom(kind: akSqrt, tex: "\\sqrt{" & $r & "}", plain: "√" & $r, key: "r:" & $r, rank: 0,
               base: -1, rad: r, value: sqrt(r.float)))

proc degText*(d: Rat): string =
  if d.isInt: $d.n else: formatFloat(d.toF, ffDecimal, 2).strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'})

proc trigAtom*(isSin: bool; base: int; deg: Rat): int =
  let fn = if isSin: "sin" else: "cos"
  let arg = if base >= 0: atoms[base].tex else: degText(deg) & "^\\circ"
  let parg = if base >= 0: atoms[base].plain else: degText(deg) & "°"
  let v = if base >= 0: NaN elif isSin: sin(deg.toF * PI / 180) else: cos(deg.toF * PI / 180)
  addAtom(Atom(kind: (if isSin: akSin else: akCos), tex: "\\" & fn & (if base >= 0: "" else: " ") & arg,
               plain: fn & " " & parg, key: fn & ":" & $base & ":" & $deg, rank: (if isSin: 90 else: 91),
               base: base, deg: deg, value: v))

proc cosOf(sinAtomIdx: int): int =
  let a = atoms[sinAtomIdx]
  trigAtom(false, a.base, a.deg)

proc atomValue*(i: int): float =
  let a = atoms[i]
  case a.kind
  of akSym, akSqrt: a.value
  of akSin, akCos:
    if a.base < 0: a.value
    else:
      let d = atoms[a.base].value * PI / 180
      if a.kind == akSin: sin(d) else: cos(d)

# ── monomials and polynomials

type
  Fac* = tuple[a, e: int]
  Mono* = seq[Fac]          ## sorted by atom
  Term* = object
    c*: Rat
    m*: Mono
  Poly* = seq[Term]         ## sorted, leading term first (lex order, later atoms most significant)

proc `==`*(x, y: Term): bool = x.c == y.c and x.m == y.m

proc cmpMono*(x, y: Mono): int =
  var i = x.high
  var j = y.high
  while i >= 0 and j >= 0:
    if x[i].a != y[j].a: return (if x[i].a > y[j].a: 1 else: -1)
    if x[i].e != y[j].e: return (if x[i].e > y[j].e: 1 else: -1)
    dec i
    dec j
  if i >= 0: return 1
  if j >= 0: return -1
  0

proc norm*(p: var Poly) =
  p.sort(proc (x, y: Term): int = cmpMono(y.m, x.m))
  var o: Poly
  for t in p:
    if o.len > 0 and cmpMono(o[^1].m, t.m) == 0: o[^1].c = o[^1].c + t.c
    else: o.add t
  p.setLen 0
  for t in o:
    if not t.c.isZero: p.add t

proc mulMono*(x, y: Mono): Mono =
  var i = 0
  var j = 0
  while i < x.len or j < y.len:
    if j >= y.len or (i < x.len and x[i].a < y[j].a):
      result.add x[i]; inc i
    elif i >= x.len or y[j].a < x[i].a:
      result.add y[j]; inc j
    else:
      result.add (x[i].a, x[i].e + y[j].e); inc i; inc j

proc pconst*(r: Rat): Poly = (if r.isZero: @[] else: @[Term(c: r, m: @[])])
proc pconst*(i: int): Poly = pconst(rat(i))
proc patom*(a: int; e = 1): Poly = @[Term(c: rat(1), m: @[(a, e)])]

proc isZero*(p: Poly): bool = p.len == 0
proc isConst*(p: Poly): bool = p.len == 0 or (p.len == 1 and p[0].m.len == 0)
proc constVal*(p: Poly): Rat = (if p.len == 0: rat(0) else: p[0].c)

proc addP*(a, b: Poly): Poly =
  result = a & b
  norm(result)
proc negP*(a: Poly): Poly =
  result = a
  for t in result.mitems: t.c = -t.c
proc subP*(a, b: Poly): Poly = addP(a, negP(b))
proc scaleP*(a: Poly; r: Rat): Poly =
  if r.isZero: return @[]
  result = a
  for t in result.mitems: t.c = t.c * r

proc mulRaw*(a, b: Poly): Poly =
  for x in a:
    for y in b: result.add Term(c: x.c * y.c, m: mulMono(x.m, y.m))
  norm(result)

proc ipow(b: int64; e: int): int64 =
  result = 1
  for _ in 1..e: result = mulC(result, b)

proc squareSplit*(n: int64): (int64, int64) =
  ## n = s²·r with r square-free
  var s = 1'i64
  var r = n
  var f = 2'i64
  while f * f <= r:
    while r mod (f * f) == 0:
      r = r div (f * f)
      s = s * f
    inc f
  (s, r)

proc reduce*(p: Poly): Poly =
  var stack = p
  var res: Poly
  while stack.len > 0:
    let t = stack.pop()
    var c = t.c
    var m: Mono
    var radProd = 1'i64
    for f in t.m:
      let at = atoms[f.a]
      if at.kind == akSqrt:
        if f.e div 2 > 0: c = c * rat(ipow(at.rad, f.e div 2))
        if f.e mod 2 == 1: radProd = mulC(radProd, at.rad)
      else: m.add f
    if radProd > 1:
      let (s, r) = squareSplit(radProd)
      c = c * rat(s)
      if r > 1: m = mulMono(m, @[(sqrtAtom(r), 1)])
    var hit = -1
    for k, f in m:
      if atoms[f.a].kind == akSin and f.e >= 2:
        hit = k
        break
    if hit >= 0:
      let s = m[hit]
      let ci = cosOf(s.a)
      var m1 = m
      if s.e == 2: m1.delete(hit) else: m1[hit].e -= 2
      stack.add Term(c: c, m: m1)
      stack.add Term(c: -c, m: mulMono(m1, @[(ci, 2)]))
    else: res.add Term(c: c, m: m)
  norm(res)
  res

proc mulP*(a, b: Poly): Poly = reduce(mulRaw(a, b))

proc mainVar*(p: Poly): int =
  result = -1
  for t in p:
    if t.m.len > 0: result = max(result, t.m[^1].a)

proc degIn*(p: Poly; v: int): int =
  for t in p:
    for f in t.m:
      if f.a == v: result = max(result, f.e)

proc hasAtom*(p: Poly; v: int): bool =
  for t in p:
    for f in t.m:
      if f.a == v: return true

proc coeffIn*(p: Poly; v, k: int): Poly =
  for t in p:
    var e = 0
    var rest: Mono
    for f in t.m:
      if f.a == v: e = f.e else: rest.add f
    if e == k: result.add Term(c: t.c, m: rest)
  norm(result)

proc vpow(v, d: int): Poly = (if d == 0: pconst(1) else: patom(v, d))

proc monoDiv*(x, y: Mono; q: var Mono): bool =
  q.setLen 0
  var j = 0
  for f in x:
    if j < y.len and y[j].a == f.a:
      if y[j].e > f.e: return false
      if f.e > y[j].e: q.add (f.a, f.e - y[j].e)
      inc j
    elif j < y.len and y[j].a < f.a: return false
    else: q.add f
  j == y.len

proc divExact*(a, b: Poly; q: var Poly): bool =
  ## a / b in the free polynomial ring; false when b does not divide a
  q.setLen 0
  if b.isZero: fail "division by zero"
  var r = a
  let lb = b[0]
  var guard = 0
  while r.len > 0:
    inc guard
    if guard > 20000: return false
    var m: Mono
    if not monoDiv(r[0].m, lb.m, m): return false
    let t = Term(c: r[0].c / lb.c, m: m)
    q.add t
    r = subP(r, mulRaw(@[t], b))
  norm(q)
  true

proc divE(a, b: Poly): Poly =
  if not divExact(a, b, result): fail "internal: inexact division"

proc ratContent*(p: Poly): Rat =
  ## gcd of numerators / lcm of denominators, signed like the leading term
  if p.len == 0: return rat(1)
  var g = 0'i64
  var l = 1'i64
  for t in p:
    g = igcd(g, t.c.n)
    l = mulC(l div igcd(l, t.c.d), t.c.d)
  result = rat(g, l)
  if p[0].c.n < 0: result = -result

proc primRat*(p: Poly): Poly = scaleP(p, inv(ratContent(p)))

proc gcdP*(a, b: Poly): Poly

proc contentIn(p: Poly; v: int): Poly =
  result = @[]
  for k in 0 .. degIn(p, v):
    let c = coeffIn(p, v, k)
    if not c.isZero:
      result = gcdP(result, c)
      if result.isConst: return pconst(1)

proc prem(p, q: Poly; v: int): Poly =
  let dq = degIn(q, v)
  let lq = coeffIn(q, v, dq)
  result = p
  var guard = 0
  while not result.isZero and degIn(result, v) >= dq:
    inc guard
    if guard > 200: fail "expression too complex"
    let d = degIn(result, v) - dq
    let lr = coeffIn(result, v, degIn(result, v))
    result = subP(mulRaw(lq, result), mulRaw(mulRaw(lr, vpow(v, d)), q))

proc gcdP*(a, b: Poly): Poly =
  if a.isZero: return (if b.isZero: pconst(1) else: primRat(b))
  if b.isZero: return primRat(a)
  if a.isConst or b.isConst: return pconst(1)
  let v = max(mainVar(a), mainVar(b))
  if degIn(a, v) == 0: return gcdP(a, contentIn(b, v))
  if degIn(b, v) == 0: return gcdP(contentIn(a, v), b)
  let ca = contentIn(a, v)
  let cb = contentIn(b, v)
  var p = primRat(divE(a, ca))
  var q = primRat(divE(b, cb))
  let c = gcdP(ca, cb)
  if degIn(p, v) < degIn(q, v): swap(p, q)
  while true:
    let r = prem(p, q, v)
    if r.isZero: break
    if degIn(r, v) == 0:
      q = pconst(1)
      break
    p = q
    q = primRat(divE(r, contentIn(r, v)))   # drop the number that each pseudo-remainder multiplies in
  let g = if q.isConst: pconst(1) else: divE(q, contentIn(q, v))
  primRat(mulRaw(c, g))
