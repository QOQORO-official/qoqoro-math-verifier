## oracle — an independent numeric referee for QOQORO Solve answers. It shares no code with the engine: its own
## parser and evaluator, and plain numerics (finite differences, adaptive Simpson, root scans, numeric Laplace
## integrals, ODE residuals). It cannot prove an answer right, but it catches wrong ones: an answer passes only if it
## agrees with the problem at many sample points. Every check reports what it compared and the largest error.

import std/[math, strutils, tables, sequtils, json, complex, algorithm]

type
  OKind = enum okNum, okVar, okNeg, okAdd, okSub, okMul, okDiv, okPow, okCall
  ONode* = ref object
    kind: OKind
    v: float
    name: string
    a, b: ONode
  OracleError* = object of CatchableError
  Verdict* = object
    status*: string       ## pass, fail, skip
    detail*: string
    maxErr*: float
    samples*: int

proc oerr(msg: string) {.noreturn.} = raise newException(OracleError, msg)

# ── parsing (accepts the engine's output style and ordinary math)

type Lex = object
  s: string
  i: int

proc normalize(t: string): string =
  result = t.multiReplace(("π", "pi"), ("∞", "inf"), ("·", "*"), ("×", "*"), ("−", "-"), ("√", "sqrt"), ("**", "^"))

proc peekc(l: var Lex): char =
  while l.i < l.s.len and l.s[l.i] in {' ', '\t'}: inc l.i
  if l.i < l.s.len: l.s[l.i] else: '\0'

proc parseSum(l: var Lex): ONode

proc parseAtom(l: var Lex): ONode =
  let c = l.peekc
  if c == '(':
    inc l.i
    result = parseSum(l)
    if l.peekc != ')': oerr("missing )")
    inc l.i
  elif c in {'0'..'9', '.'}:
    let st = l.i
    while l.i < l.s.len and l.s[l.i] in {'0'..'9', '.'}: inc l.i
    if l.i < l.s.len and l.s[l.i] in {'e', 'E'} and l.i + 1 < l.s.len and l.s[l.i+1] in {'0'..'9', '-', '+'} and
       not (l.i + 1 < l.s.len and l.s[l.i+1] in {'x'..'z'}):
      inc l.i
      if l.s[l.i] in {'-', '+'}: inc l.i
      while l.i < l.s.len and l.s[l.i] in {'0'..'9'}: inc l.i
    result = ONode(kind: okNum, v: parseFloat(l.s[st ..< l.i]))
  elif c in {'a'..'z', 'A'..'Z', '_'}:
    let st = l.i
    while l.i < l.s.len and l.s[l.i] in {'a'..'z', 'A'..'Z', '_', '0'..'9'}: inc l.i
    let name = l.s[st ..< l.i]
    if l.peekc == '(' and name notin ["x", "y", "z", "t", "s", "e", "pi"]:
      inc l.i
      let arg = parseSum(l)
      if l.peekc != ')': oerr("missing ) after " & name)
      inc l.i
      result = ONode(kind: okCall, name: name.toLowerAscii, a: arg)
    else:
      result = ONode(kind: okVar, name: name)
  else: oerr("unexpected '" & $c & "'")

proc parsePow(l: var Lex): ONode =
  result = parseAtom(l)
  if l.peekc == '^':
    inc l.i
    var expo: ONode
    if l.peekc == '-': (inc l.i; expo = ONode(kind: okNeg, a: parsePow(l)))
    else: expo = parsePow(l)
    result = ONode(kind: okPow, a: result, b: expo)

proc parseUnary(l: var Lex): ONode =
  let c = l.peekc
  if c == '-': (inc l.i; ONode(kind: okNeg, a: parseUnary(l)))
  elif c == '+': (inc l.i; parseUnary(l))
  else: parsePow(l)

proc parseProd(l: var Lex): ONode =
  result = parseUnary(l)
  while true:
    let c = l.peekc
    if c == '*': (inc l.i; result = ONode(kind: okMul, a: result, b: parseUnary(l)))
    elif c == '/': (inc l.i; result = ONode(kind: okDiv, a: result, b: parseUnary(l)))
    elif c in {'(', 'a'..'z', 'A'..'Z', '0'..'9'}: result = ONode(kind: okMul, a: result, b: parseUnary(l))   # implicit ×
    else: break

proc parseSum(l: var Lex): ONode =
  result = parseProd(l)
  while true:
    let c = l.peekc
    if c == '+': (inc l.i; result = ONode(kind: okAdd, a: result, b: parseProd(l)))
    elif c == '-': (inc l.i; result = ONode(kind: okSub, a: result, b: parseProd(l)))
    else: break

proc oparse*(text: string): ONode =
  var l = Lex(s: normalize(text))
  result = parseSum(l)
  if l.peekc != '\0': oerr("cannot read '" & l.s[l.i .. ^1] & "'")

# ── evaluation

type Env* = Table[string, float]

proc ev*(n: ONode; env: Env): float =
  case n.kind
  of okNum: n.v
  of okVar:
    if n.name in env: env[n.name]
    elif n.name == "pi": PI
    elif n.name == "e": E
    elif n.name == "inf": Inf
    elif n.name == "i": oerr("complex value")
    else: oerr("unknown symbol " & n.name)
  of okNeg: -ev(n.a, env)
  of okAdd: ev(n.a, env) + ev(n.b, env)
  of okSub: ev(n.a, env) - ev(n.b, env)
  of okMul: ev(n.a, env) * ev(n.b, env)
  of okDiv: ev(n.a, env) / ev(n.b, env)
  of okPow:
    let a = ev(n.a, env)
    let b = ev(n.b, env)
    if a < 0 and abs(b - round(b)) > 1e-12:
      # real odd roots: (-8)^(1/3) = -2
      let q = 1 / b
      if abs(q - round(q)) < 1e-9 and int(round(q)) mod 2 != 0: -pow(-a, b) else: NaN
    else: pow(a, b)
  of okCall:
    let x = ev(n.a, env)
    case n.name
    of "sin": sin(x)
    of "cos": cos(x)
    of "tan": tan(x)
    of "sec": 1 / cos(x)
    of "csc": 1 / sin(x)
    of "cot": 1 / tan(x)
    of "exp": exp(x)
    of "ln": (if x > 0: ln(x) else: NaN)
    of "log": (if x > 0: ln(x) else: NaN)
    of "log10": (if x > 0: log10(x) else: NaN)
    of "sqrt": (if x >= 0: sqrt(x) else: NaN)
    of "abs": abs(x)
    of "arcsin", "asin": arcsin(x)
    of "arccos", "acos": arccos(x)
    of "arctan", "atan": arctan(x)
    of "sinh": sinh(x)
    of "cosh": cosh(x)
    of "tanh": tanh(x)
    of "arcsinh", "asinh": arcsinh(x)
    of "arccosh", "acosh": arccosh(x)
    of "arctanh", "atanh": arctanh(x)
    of "sign", "sgn": float(sgn(x))
    of "heaviside", "u": (if x >= 0: 1.0 else: 0.0)
    else: oerr("unknown function " & n.name)

proc evC(n: ONode; v: string; z: Complex64): Complex64 =
  ## complex value of an expression built from + − × ÷, integer powers, numbers, pi, e, i and the variable
  case n.kind
  of okNum: complex64(n.v, 0)
  of okVar:
    if n.name == v: z
    elif n.name == "i": complex64(0, 1)
    elif n.name == "pi": complex64(PI, 0)
    elif n.name == "e": complex64(E, 0)
    else: oerr("unknown symbol " & n.name)
  of okNeg: -evC(n.a, v, z)
  of okAdd: evC(n.a, v, z) + evC(n.b, v, z)
  of okSub: evC(n.a, v, z) - evC(n.b, v, z)
  of okMul: evC(n.a, v, z) * evC(n.b, v, z)
  of okDiv: evC(n.a, v, z) / evC(n.b, v, z)
  of okPow:
    let b = evC(n.b, v, z)
    if abs(b.im) > 1e-12: oerr("complex exponent")
    let k = b.re
    if abs(k - round(k)) < 1e-12: pow(evC(n.a, v, z), k)
    elif abs(k - 0.5) < 1e-12: sqrt(evC(n.a, v, z))
    else: oerr("non-integer power")
  of okCall:
    if n.name == "sqrt": sqrt(evC(n.a, v, z)) else: oerr("function in a complex check")

proc f1(n: ONode; v: string; x: float; base: Env = initTable[string, float]()): float =
  var e = base
  e[v] = x
  try: ev(n, e) except OracleError: NaN

proc vars*(n: ONode; acc: var seq[string]) =
  if n == nil: return
  if n.kind == okVar and n.name notin ["pi", "e", "inf", "i"] and n.name notin acc: acc.add n.name
  vars(n.a, acc); vars(n.b, acc)

# ── numerics

proc close(a, b: float; rel = 1e-6; absTol = 1e-9): bool =
  if a.isNaN or b.isNaN: return false
  if a.classify in {fcInf, fcNegInf} or b.classify in {fcInf, fcNegInf}: return a == b
  abs(a - b) <= absTol + rel * max(abs(a), abs(b))

proc dnum(f: proc (x: float): float; x: float; order = 1; stepScale = 1.0): float =
  ## Richardson-extrapolated central differences
  case order
  of 1:
    proc d(h: float): float = (f(x + h) - f(x - h)) / (2 * h)
    let h = 1e-3 * stepScale * max(0.1, abs(x))
    (4 * d(h / 2) - d(h)) / 3
  of 2:
    proc d(h: float): float = (f(x + h) - 2 * f(x) + f(x - h)) / (h * h)
    let h = 1e-2 * stepScale * max(0.1, abs(x))
    (4 * d(h / 2) - d(h)) / 3
  of 3:
    proc d(h: float): float = (f(x + 2*h) - 2*f(x + h) + 2*f(x - h) - f(x - 2*h)) / (2 * h * h * h)
    let h = 2e-2 * stepScale * max(0.1, abs(x))
    (4 * d(h / 2) - d(h)) / 3
  else:
    proc d(h: float): float = (f(x + 2*h) - 4*f(x + h) + 6*f(x) - 4*f(x - h) + f(x - 2*h)) / pow(h, 4)
    let h = 5e-2 * stepScale * max(0.1, abs(x))
    (4 * d(h / 2) - d(h)) / 3

proc simpson(f: proc (x: float): float; a, b: float; depth = 0): float =
  proc s(a, b, fa, fm, fb: float): float = (b - a) / 6 * (fa + 4 * fm + fb)
  proc rec(a, b, fa, fm, fb, whole: float; d: int): float =
    let m = (a + b) / 2
    let lm = (a + m) / 2
    let rm = (m + b) / 2
    let flm = f(lm)
    let frm = f(rm)
    let left = s(a, m, fa, flm, fm)
    let right = s(m, b, fm, frm, fb)
    if d > 18 or abs(left + right - whole) < 1e-11 * max(1.0, abs(left + right)): left + right + (left + right - whole) / 15
    else: rec(a, m, fa, flm, fm, left, d + 1) + rec(m, b, fm, frm, fb, right, d + 1)
  if a == b: return 0
  # avoid endpoint singularities (e.g. ln at 0): nudge in by a hair
  let eps = 1e-12 * max(1.0, abs(b - a))
  var fa = f(a)
  var aa = a
  if fa.isNaN or fa.classify in {fcInf, fcNegInf}: aa = a + eps; fa = f(aa)
  var fb = f(b)
  var bb = b
  if fb.isNaN or fb.classify in {fcInf, fcNegInf}: bb = b - eps; fb = f(bb)
  const panels = 64
  for k in 0 ..< panels:
    let p0 = aa + (bb - aa) * k.float / panels
    let p1 = aa + (bb - aa) * (k + 1).float / panels
    let f0 = if k == 0: fa else: f(p0)
    let f1 = if k == panels - 1: fb else: f(p1)
    let fm = f((p0 + p1) / 2)
    result += rec(p0, p1, f0, fm, f1, s(p0, p1, f0, fm, f1), 0)

const samplePts = [0.37, 0.81, 1.23, 1.77, 2.41, -0.63, -1.37, 3.1, 0.13, -0.21, 0.29, -0.07]

proc verdict(status, detail: string; err = 0.0; n = 0): Verdict = Verdict(status: status, detail: detail, maxErr: err, samples: n)

proc compareFun(lhs, rhs: proc (x: float): float; what: string; rel = 1e-6; pts: openArray[float] = samplePts;
                spread: proc (x: float): float = nil): Verdict =
  var worst = 0.0
  var n = 0
  for x in pts:
    let a = lhs(x)
    let b = rhs(x)
    if a.isNaN or b.isNaN or a.classify in {fcInf, fcNegInf} or b.classify in {fcInf, fcNegInf}: continue
    inc n
    let err = abs(a - b) / max(1.0, abs(b))
    worst = max(worst, err)
    let slack = if spread == nil: 0.0 else: 20 * spread(x)
    if not close(a, b, rel, 1e-7 + slack):
      return verdict("fail", what & " differ at x = " & $x & ": answer gives " & $a & ", reference " & $b, err, n)
  if n < 3: return verdict("skip", "fewer than 3 points where both sides are defined", worst, n)
  verdict("pass", what & " agree at " & $n & " points", worst, n)

proc partialOf(inner: proc (e: Env): float; w: string): proc (e: Env): float =
  ## ∂/∂w of a function of several variables (a fresh closure per call: loop variables are not shared)
  result = proc (e: Env): float =
    dnum(proc (t: float): float =
      var e2 = e
      e2[w] = t
      inner(e2), e[w], 1)

# ── answer text helpers

proc stripC(s: string): string =
  result = s.strip
  for tail in [" + C", "+C", "+ C"]:
    if result.endsWith(tail): result = result[0 ..< result.len - tail.len].strip

proc afterEq(s: string): string =
  let k = s.find('=')
  if k >= 0: s[k + 1 .. ^1].strip else: s.strip

proc pieces(s: string): seq[string] = s.split(';').mapIt(it.strip).filterIt(it.len > 0)

proc mainVar(n: ONode; prefer = "x"): string =
  var vs: seq[string]
  vars(n, vs)
  if prefer in vs or vs.len == 0: prefer else: vs[0]

proc numVal(t: string): float =
  try: ev(oparse(t), initTable[string, float]()) except CatchableError: NaN

# ── per-operation checks


# ── linear algebra, sums and vector calculus (independent float/complex implementations)

type FM = seq[seq[float]]
type CM = seq[seq[Complex64]]

proc splitTopO(s: string): seq[string] =
  var depth = 0
  var cur = ""
  for ch in s:
    if ch in {'(', '['}: inc depth
    elif ch in {')', ']'}: dec depth
    if ch == ',' and depth == 0: (result.add cur.strip; cur = "")
    else: cur.add ch
  if cur.strip.len > 0: result.add cur.strip

proc literalO(t: string): seq[seq[string]] =
  var s = t.strip
  if not (s.startsWith("[") and s.endsWith("]")): oerr("not a matrix")
  s = s[1 ..< s.len - 1].strip
  if s.startsWith("["):
    for r in splitTopO(s):
      let rr = r.strip
      result.add splitTopO(rr[1 ..< rr.len - 1])
  else: result.add splitTopO(s)

proc evalMat(ents: seq[seq[string]]; env: Env): FM =
  for r in ents: result.add r.mapIt(ev(oparse(it), env))

proc letters(ents: seq[seq[string]]): seq[string] =
  for r in ents:
    for e in r: vars(oparse(e), result)

proc randomEnv(names: seq[string]; k: int): Env =
  result = initTable[string, float]()
  for j, n in names: result[n] = [0.37, 1.23, -0.81, 2.17, -1.49, 0.66, 1.91][(j + 3 * k) mod 7] + 0.11 * k.float

proc cdet(a: CM): Complex64 =
  var m = a
  let n = m.len
  result = complex64(1, 0)
  for c in 0 ..< n:
    var best = c
    for i in c ..< n:
      if abs(m[i][c]) > abs(m[best][c]): best = i
    if abs(m[best][c]) < 1e-300: return complex64(0, 0)
    if best != c: (swap(m[best], m[c]); result = -result)
    result = result * m[c][c]
    for i in c + 1 ..< n:
      let f = m[i][c] / m[c][c]
      for j in c ..< n: m[i][j] = m[i][j] - f * m[c][j]

proc toC(a: FM): CM = a.mapIt(it.mapIt(complex64(it, 0)))
proc fdet(a: FM): float = cdet(toC(a)).re

proc fmul(a, b: FM): FM =
  if a[0].len != b.len: oerr("shape mismatch")
  result = newSeq[seq[float]](a.len)
  for i in 0 ..< a.len:
    result[i] = newSeq[float](b[0].len)
    for j in 0 ..< b[0].len:
      for k in 0 ..< b.len: result[i][j] += a[i][k] * b[k][j]

proc frref(a: FM; tol = 1e-9): (FM, int) =
  var m = a
  var r = 0
  for c in 0 ..< m[0].len:
    if r >= m.len: break
    var best = r
    for i in r ..< m.len:
      if abs(m[i][c]) > abs(m[best][c]): best = i
    if abs(m[best][c]) < tol: continue
    swap(m[best], m[r])
    let p = m[r][c]
    for j in 0 ..< m[0].len: m[r][j] /= p
    for i in 0 ..< m.len:
      if i != r:
        let f = m[i][c]
        for j in 0 ..< m[0].len: m[i][j] -= f * m[r][j]
    inc r
  (m, r)

proc maxDiff(a, b: FM): float =
  if a.len != b.len or a[0].len != b[0].len: return Inf
  for i in 0 ..< a.len:
    for j in 0 ..< a[0].len: result = max(result, abs(a[i][j] - b[i][j]) / max(1.0, abs(b[i][j])))

proc stripKw(input: string): string =
  result = input.strip
  let low = result.toLowerAscii
  for w in ["determinant", "det", "inverse", "inv", "transpose", "eigenvalues", "eigenvectors", "eigen", "rank", "rref",
            "nullspace", "null", "kernel"]:
    if low.startsWith(w):
      var rest = result[w.len .. ^1].strip
      if rest.startsWith("(") and rest.endsWith(")"): rest = rest[1 ..< rest.len - 1].strip
      if rest.startsWith("["): return rest

proc polyRootsO(c: seq[Complex64]): seq[Complex64] =
  ## roots of Σ c[k] z^k (ascending), Durand–Kerner
  let n = c.high
  var z = newSeq[Complex64](n)
  for k in 0 ..< n: z[k] = pow(complex64(0.4, 0.9), float(k))
  for _ in 0 ..< 2000:
    for i in 0 ..< n:
      var num = complex64(0, 0)
      for k in countdown(n, 0): num = num * z[i] + c[k] / c[n]
      var den = complex64(1, 0)
      for j in 0 ..< n:
        if j != i: den = den * (z[i] - z[j])
      z[i] = z[i] - num / den
  z

# matrix expressions, evaluated independently (numbers, letters through env, + − ×, ^n, ^T, det/tr/inv/transpose/rank)
type OVal = object
  isMat: bool
  m: FM
  x: float

type OP = object
  s: string
  i: int
  env: Env

proc opeek(p: var OP): char =
  while p.i < p.s.len and p.s[p.i] == ' ': inc p.i
  if p.i < p.s.len: p.s[p.i] else: '\0'

proc oexpr(p: var OP): OVal

proc finv(a: FM): FM =
  let n = a.len
  var aug = newSeq[seq[float]](n)
  for i in 0 ..< n:
    aug[i] = a[i]
    for j in 0 ..< n: aug[i].add(if i == j: 1.0 else: 0.0)
  let (r, rk) = frref(aug)
  if rk < n or abs(fdet(a)) < 1e-12: oerr("singular")
  for i in 0 ..< n: result.add r[i][n .. ^1]

proc oatom(p: var OP): OVal =
  let c = p.opeek
  if c == '(':
    inc p.i
    result = p.oexpr
    inc p.i
  elif c == '[':
    var depth = 0
    let st = p.i
    while p.i < p.s.len:
      if p.s[p.i] == '[': inc depth
      elif p.s[p.i] == ']':
        dec depth
        if depth == 0: (inc p.i; break)
      inc p.i
    result = OVal(isMat: true, m: evalMat(literalO(p.s[st ..< p.i]), p.env))
  elif c in {'a'..'z', 'A'..'Z'}:
    let st = p.i
    while p.i < p.s.len and p.s[p.i] in {'a'..'z', 'A'..'Z'}: inc p.i
    let name = p.s[st ..< p.i].toLowerAscii
    if p.opeek == '(' and name in ["det", "tr", "trace", "inv", "transpose", "rank"]:
      inc p.i
      let v = p.oexpr
      inc p.i
      case name
      of "det": result = OVal(x: fdet(v.m))
      of "tr", "trace": (var t = 0.0; (for k in 0 ..< min(v.m.len, v.m[0].len): t += v.m[k][k]); result = OVal(x: t))
      of "inv": result = OVal(isMat: true, m: finv(v.m))
      of "transpose": (var t: FM; (for j in 0 ..< v.m[0].len: t.add v.m.mapIt(it[j])); result = OVal(isMat: true, m: t))
      else: result = OVal(x: float(frref(v.m)[1]))
    else:
      result = OVal(x: ev(oparse(name), p.env))
  else:
    var j = p.i
    while j < p.s.len and p.s[j] in {'0'..'9', '.', '/'}: inc j
    result = OVal(x: ev(oparse(p.s[p.i ..< j]), p.env))
    p.i = j

proc opow(p: var OP): OVal =
  result = p.oatom
  while p.opeek == '^':
    inc p.i
    if p.opeek in {'T', 't'}:
      inc p.i
      var t: FM
      for j in 0 ..< result.m[0].len: t.add result.m.mapIt(it[j])
      result = OVal(isMat: true, m: t)
    else:
      var j = p.i
      if p.s[j] == '(': inc j
      let st = j
      if p.s[j] == '-': inc j
      while j < p.s.len and p.s[j] in {'0'..'9'}: inc j
      let k = parseInt(p.s[st ..< j])
      if j < p.s.len and p.s[j] == ')': inc j
      p.i = j
      if result.isMat:
        var base = if k < 0: finv(result.m) else: result.m
        var acc: FM
        for a in 0 ..< base.len: acc.add (0 ..< base.len).toSeq.mapIt(if it == a: 1.0 else: 0.0)
        for _ in 1 .. abs(k): acc = fmul(acc, base)
        result = OVal(isMat: true, m: acc)
      else: result = OVal(x: pow(result.x, float(k)))

proc omul(a, b: OVal): OVal =
  if a.isMat and b.isMat: OVal(isMat: true, m: fmul(a.m, b.m))
  elif a.isMat: OVal(isMat: true, m: a.m.mapIt(it.mapIt(it * b.x)))
  elif b.isMat: OVal(isMat: true, m: b.m.mapIt(it.mapIt(it * a.x)))
  else: OVal(x: a.x * b.x)

proc ounary(p: var OP): OVal =
  if p.opeek == '-':
    inc p.i
    return omul(OVal(x: -1), p.ounary)
  p.opow

proc oterm(p: var OP): OVal =
  result = p.ounary
  while true:
    let c = p.opeek
    if c == '*': (inc p.i; result = omul(result, p.ounary))
    elif c in {'[', '('}: result = omul(result, p.ounary)
    else: break

proc oexpr(p: var OP): OVal =
  result = p.oterm
  while true:
    let c = p.opeek
    if c in {'+', '-'}:
      inc p.i
      let b = p.oterm
      let sg = if c == '+': 1.0 else: -1.0
      if result.isMat != b.isMat: oerr("matrix plus number")
      if result.isMat:
        if result.m.len != b.m.len or result.m[0].len != b.m[0].len: oerr("shape mismatch")
        for i in 0 ..< result.m.len:
          for j in 0 ..< result.m[0].len: result.m[i][j] += sg * b.m[i][j]
      else: result.x += sg * b.x
    else: break

proc answerMatrix(ans: string; env: Env): FM =
  var t = ans.strip
  let k = t.find('=')
  if k >= 0 and not t.startsWith("["): t = t[k + 1 .. ^1].strip
  evalMat(literalO(t), env)

proc partialAt(f: ONode; v: string; env: Env; order = 1): float =
  dnum(proc (t: float): float =
    var e = env
    e[v] = t
    (try: ev(f, e) except OracleError: NaN), env[v], order)

proc fromPageForm(s: string): string =
  ## Answers read off a rendered page (the old production build) come in its LaTeX form:
  ## \begin{pmatrix}1 & -1 \\ -1 & 2\end{pmatrix} and \lambda_1=1,\quad\lambda_2=3. Only the notation is
  ## rewritten into the plain form ([[1, -1], [-1, 2]]; λ = 1; λ = 3); the values are left untouched.
  var t = s.multiReplace(("\\begin{pmatrix}", "\\begin(pmatrix)"), ("\\end{pmatrix}", "\\end(pmatrix)"))
  while true:
    let a = t.find("\\begin(pmatrix)")
    if a < 0: break
    let b = t.find("\\end(pmatrix)", a)
    if b < 0: break
    var rows: seq[string]
    for r in t[a + 15 ..< b].replace("\\\\", "\\*").split("\\*"):
      if r.strip.len > 0: rows.add "[" & r.split('&').mapIt(it.strip).join(", ") & "]"
    t = t[0 ..< a] & "[" & rows.join(", ") & "]" & t[b + 13 .. ^1]
  if t.contains("\\lambda"):
    var parts: seq[string]
    for p in t.split("\\lambda"):
      var q = p.replace("\\quad", "").strip
      if q.len == 0: continue
      let e = q.find('=')
      if e < 0: continue
      q = q[e + 1 .. ^1].strip
      while q.endsWith(","): q = q[0 ..< q.len - 1].strip
      parts.add "λ = " & q
    t = parts.join("; ")
  t

proc checkExtended*(mode, input, answer: string): Verdict =
  let ans = fromPageForm(answer.strip)
  case mode
  of "matrix-det", "matrix-inv", "matrix-transpose", "matrix-rank", "matrix-rref", "matrix-nullspace", "matrix-eigen":
    let ents = literalO(stripKw(input))
    let names = letters(ents)
    let trials = if names.len > 0: 4 else: 1
    var worst = 0.0
    for k in 0 ..< trials:
      let env = randomEnv(names, k)
      let A = evalMat(ents, env)
      let n = A.len
      case mode
      of "matrix-det":
        let want = fdet(A)
        let got = ev(oparse(afterEq(ans)), env)
        let err = abs(got - want) / max(1.0, abs(want))
        worst = max(worst, err)
        if err > 1e-9: return verdict("fail", "LU with partial pivoting gives det = " & $want & ", the answer gives " & $got, err, k + 1)
      of "matrix-inv":
        let B = answerMatrix(ans, env)
        var I: FM
        for a in 0 ..< n: I.add (0 ..< n).toSeq.mapIt(if it == a: 1.0 else: 0.0)
        let e1 = maxDiff(fmul(A, B), I)
        let e2 = maxDiff(fmul(B, A), I)
        worst = max(worst, max(e1, e2))
        if max(e1, e2) > 1e-9: return verdict("fail", "A·B is not the identity (largest deviation " & $max(e1, e2) & ")", max(e1, e2), k + 1)
      of "matrix-transpose":
        let B = answerMatrix(ans, env)
        var T: FM
        for j in 0 ..< A[0].len: T.add A.mapIt(it[j])
        let e = maxDiff(B, T)
        worst = max(worst, e)
        if e > 1e-12: return verdict("fail", "the answer is not Aᵀ", e, k + 1)
      of "matrix-rank":
        let want = frref(A)[1]
        let got = int(round(ev(oparse(afterEq(ans)), env)))
        if got != want: return verdict("fail", "rank by tolerant elimination is " & $want & ", the answer says " & $got, 1, 1)
      of "matrix-rref":
        let B = answerMatrix(ans, env)
        let (R, _) = frref(A)
        let e = maxDiff(B, R)
        worst = max(worst, e)
        if e > 1e-9: return verdict("fail", "differs from the reduced row-echelon form computed independently", e, 1)
      of "matrix-nullspace":
        let rk = frref(A)[1]
        var vecs: FM
        if not ans.contains("span") and not ans.replace(" ", "").contains("{0}"): return verdict("fail", "the answer is neither {0} nor a span of vectors", 1, 1)
        if ans.contains("span"):
          let a0 = ans.find('{')
          let a1 = ans.rfind('}')
          for v in splitTopO(ans[a0 + 1 ..< a1]): vecs.add evalMat(literalO(v), env)[0]
        if vecs.len != A[0].len - rk: return verdict("fail", "the null space has dimension " & $(A[0].len - rk) & " but the answer gives " & $vecs.len & " vector(s)", 1, 1)
        for v in vecs:
          let Av = fmul(A, v.mapIt(@[it]))
          for r in Av:
            if abs(r[0]) > 1e-9: return verdict("fail", "A·v ≠ 0 for v = " & $v, abs(r[0]), 1)
        if vecs.len > 1 and frref(vecs)[1] < vecs.len: return verdict("fail", "the basis vectors are not independent", 1, 1)
      of "matrix-eigen":
        # answer: "λ = e1 (multiplicity k): v = [..], [..]; λ = e2: v = [..]"
        var lams: seq[Complex64]
        var withVec: seq[(Complex64, seq[seq[Complex64]])]
        for part in ans.split(';'):
          let q = part.strip
          if not q.startsWith("λ"): continue
          let colon = q.find(": v =")
          var lt = q[q.find('=') + 1 ..< (if colon >= 0: colon else: q.len)].strip
          var mult = 1
          let mp = lt.find("(multiplicity")
          if mp >= 0:
            mult = parseInt(lt[mp + 13 ..< lt.find(')', mp)].strip)
            lt = lt[0 ..< mp].strip
          let lam = evC(oparse(lt), "", complex64(0, 0))
          for _ in 1 .. mult: lams.add lam
          var vs: seq[seq[Complex64]]
          if colon >= 0:
            for v in splitTopO(q[colon + 5 .. ^1].strip):
              vs.add literalO(v)[0].mapIt(evC(oparse(it), "", complex64(0, 0)))
          withVec.add (lam, vs)
        if lams.len != n: return verdict("fail", "an " & $n & "×" & $n & " matrix has " & $n & " eigenvalues counted with multiplicity; the answer lists " & $lams.len, 1, 1)
        # reference: characteristic polynomial by interpolating det(zI − A) at n+1 points, then its roots
        var xs: seq[Complex64]
        var ys: seq[Complex64]
        for j in 0 .. n:
          let z = complex64(float(j) - float(n) / 2, 0)
          var M = toC(A)
          for i in 0 ..< n:
            for c in 0 ..< n: M[i][c] = (if i == c: z else: complex64(0, 0)) - M[i][c]
          xs.add z
          ys.add cdet(M)
        var coef = ys
        for j in 1 .. n:
          for i in countdown(n, j): coef[i] = (coef[i] - coef[i - 1]) / (xs[i] - xs[i - j])
        var mono = @[coef[n]]
        for i in countdown(n - 1, 0):
          var nxt = newSeq[Complex64](mono.len + 1)
          for k2, c in mono:
            nxt[k2 + 1] = nxt[k2 + 1] + c
            nxt[k2] = nxt[k2] - c * xs[i]
          nxt[0] = nxt[0] + coef[i]
          mono = nxt
        var refRoots = polyRootsO(mono)
        var scale = 1.0
        for r in A:
          for x in r: scale = max(scale, abs(x))
        for lam in lams:
          let m = lams.countIt(abs(it - lam) < 1e-9)
          var M = toC(A)
          for i in 0 ..< n:
            for c in 0 ..< n: M[i][c] = (if i == c: lam else: complex64(0, 0)) - M[i][c]
          let dv = abs(cdet(M))
          if dv > 1e-7 * pow(scale + abs(lam), float(n)): return verdict("fail", "det(λI − A) = " & $dv & " ≠ 0 for λ = " & $lam, dv, 1)
          var bi = -1
          for i, r in refRoots:
            if bi < 0 or abs(r - lam) < abs(refRoots[bi] - lam): bi = i
          let err = abs(refRoots[bi] - lam) / max(1.0, abs(lam))
          worst = max(worst, err)
          # a root of multiplicity m is only found to about ε^(1/m) numerically
          if err > max(1e-5, 30 * pow(1e-15, 1 / m.float)): return verdict("fail", "eigenvalue " & $lam & " does not match the roots of det(λI − A) (nearest " & $refRoots[bi] & ")", err, 1)
          refRoots.delete(bi)
        for (lam, vs) in withVec:
          for v in vs:
            if v.allIt(abs(it) < 1e-12): return verdict("fail", "zero eigenvector", 1, 1)
            for i in 0 ..< n:
              var s = complex64(0, 0)
              for j in 0 ..< n: s = s + complex64(A[i][j], 0) * v[j]
              let r = abs(s - lam * v[i]) / max(1.0, abs(lam * v[i]))
              worst = max(worst, r)
              if r > 1e-3: return verdict("fail", "A·v ≠ λv for λ = " & $lam, r, 1)
      else: discard
    verdict("pass", (case mode
      of "matrix-det": "matches an LU determinant" & (if names.len > 0: " at 4 random values of the letters" else: "")
      of "matrix-inv": "A·B = B·A = I"
      of "matrix-transpose": "equals Aᵀ"
      of "matrix-rank": "equals the rank by independent elimination"
      of "matrix-rref": "equals the independently computed RREF"
      of "matrix-nullspace": "basis vectors are in the null space, independent, and of the right number"
      elif ans.contains(": v ="): "eigenvalues match the roots of det(λI − A); eigenvectors satisfy Av = λv"
      else: "eigenvalues match the roots of det(λI − A) (no eigenvectors given)"), worst, 1)
  of "matrix-arith":
    let names = block:
      var acc: seq[string]
      var t = input
      for w in ["det", "trace", "tr", "inv", "transpose", "rank"]: t = t.replace(w & "(", "(")
      try: vars(oparse(t.replace("[", "(").replace("]", ")").replace("^T", "").replace(",", "+")), acc)
      except CatchableError: discard
      acc.filterIt(it != "T")
    var worst = 0.0
    for k in 0 ..< (if names.len > 0: 3 else: 1):
      let env = randomEnv(names, k)
      var p = OP(s: input.replace("·", "*").replace("×", "*").replace("−", "-"), env: env)
      let want = p.oexpr
      if want.isMat:
        let got = answerMatrix(ans, env)
        let e = maxDiff(got, want.m)
        worst = max(worst, e)
        if e > 1e-9: return verdict("fail", "independent evaluation gives " & $want.m & ", the answer differs", e, k + 1)
      else:
        let got = ev(oparse(afterEq(ans)), env)
        let e = abs(got - want.x) / max(1.0, abs(want.x))
        worst = max(worst, e)
        if e > 1e-9: return verdict("fail", "independent evaluation gives " & $want.x & ", the answer gives " & $got, e, k + 1)
    verdict("pass", "independent evaluation of the matrix expression agrees", worst, 1)
  of "linear-system":
    var eqs: seq[(ONode, ONode)]
    for part in input.replace("\n", ";").split(';'):
      for q in splitTopO(part):
        if q.contains('='):
          let k = q.find('=')
          eqs.add (oparse(q[0 ..< k]), oparse(q[k + 1 .. ^1]))
    var names: seq[string]
    for (l, r) in eqs: (vars(l, names); vars(r, names))
    # coefficient matrix numerically (for rank and inconsistency)
    var A, Ab: FM
    for (l, r) in eqs:
      var zero = initTable[string, float]()
      for n2 in names: zero[n2] = 0
      let c0 = ev(l, zero) - ev(r, zero)
      var row: seq[float]
      for n2 in names:
        var e = zero
        e[n2] = 1
        row.add ev(l, e) - ev(r, e) - c0
      A.add row
      Ab.add row & @[-c0]
    let rA = frref(A)[1]
    let rAb = frref(Ab)[1]
    if ans.toLowerAscii.contains("no solution"):
      if rAb > rA: return verdict("pass", "rank(A) = " & $rA & " < rank([A|b]) = " & $rAb & ": inconsistent, as the answer says", 0, 1)
      return verdict("fail", "the system is consistent (rank(A) = rank([A|b]) = " & $rA & ") but the answer says no solution", 1, 1)
    if rAb > rA: return verdict("fail", "the system is inconsistent (rank(A) < rank([A|b])) but the answer gives a solution", 1, 1)
    var assigns: seq[(string, ONode)]
    var main = ans
    let paren = main.find(" (")
    if paren >= 0: main = main[0 ..< paren]
    for a in splitTopO(main):
      let k = a.find('=')
      if k < 0: continue
      assigns.add (a[0 ..< k].strip, oparse(a[k + 1 .. ^1]))
    var params: seq[string]
    for (_, e) in assigns: vars(e, params)
    let free = params.filterIt(it in ["t", "s", "r", "u", "p", "q", "k", "m"] and it notin names)
    if free.len != names.len - rA: return verdict("fail", "the solution set has " & $(names.len - rA) & " free parameter(s); the answer has " & $free.len, 1, 1)
    var worst = 0.0
    for trial in 0 ..< 3:
      var penv = initTable[string, float]()
      for j, f in free: penv[f] = [0.0, 1.0, -2.5][trial] + 0.7 * j.float
      var env = initTable[string, float]()
      for (v, e) in assigns: env[v] = ev(e, penv)
      for (l, r) in eqs:
        let res = abs(ev(l, env) - ev(r, env))
        worst = max(worst, res)
        if res > 1e-9: return verdict("fail", "an equation is not satisfied (residual " & $res & ")", res, trial + 1)
    verdict("pass", "every equation holds for 3 parameter values; " & $free.len & " free parameter(s) = n − rank", worst, 3)
  of "sums":
    var s = input.strip.replace("Σ", "sum ").replace("∑", "sum ")
    if s.toLowerAscii.startsWith("sum"): s = s[3 .. ^1].strip
    let k = s.toLowerAscii.find(" from ")
    if k < 0: return verdict("skip", "sum not in 'f from k=a to b' form")
    let body = oparse(s[0 ..< k])
    let rng = s[k + 6 .. ^1]
    let eq = rng.find('=')
    let to = rng.toLowerAscii.find(" to ")
    let idx = rng[0 ..< eq].strip
    let lo = int(round(numVal(rng[eq + 1 ..< to])))
    let hiT = rng[to + 4 .. ^1].strip
    let hi = numVal(hiT)
    if not hi.isNaN:
      var tot = 0.0
      for j in lo .. int(round(hi)): tot += f1(body, idx, float(j))
      let got = numVal(afterEq(ans))
      let e = abs(got - tot) / max(1.0, abs(tot))
      if e < 1e-9: return verdict("pass", "direct summation gives " & $tot, e, 1)
      return verdict("fail", "direct summation gives " & $tot & ", the answer " & $got, e, 1)
    let closed = oparse(afterEq(ans))
    var tot = 0.0
    var worst = 0.0
    for j in lo .. lo + 9:
      tot += f1(body, idx, float(j))
      let v = f1(closed, hiT, float(j))
      let e = abs(v - tot) / max(1.0, abs(tot))
      worst = max(worst, e)
      if e > 1e-9: return verdict("fail", "at " & hiT & " = " & $j & " the closed form gives " & $v & " but the sum is " & $tot, e, j - lo + 1)
    verdict("pass", "closed form equals the partial sums for " & hiT & " = " & $lo & " … " & $(lo + 9), worst, 10)
  of "divergence", "curl", "laplacian", "gradient":
    var t = input.strip
    for kw in ["divergence", "div", "curl", "laplacian", "gradient", "grad"]:
      if t.toLowerAscii.startsWith(kw): (t = t[kw.len .. ^1].strip; break)
    var atPt: seq[float]
    let atK = t.toLowerAscii.find(" at ")
    if atK >= 0:
      var pt = t[atK + 4 .. ^1].strip
      if pt.startsWith("(") and pt.endsWith(")"): pt = pt[1 ..< pt.len - 1]
      atPt = pt.split(',').mapIt(numVal(it))
      t = t[0 ..< atK].strip
    var comps: seq[ONode]
    if t.startsWith("(") and t.endsWith(")") and mode in ["divergence", "curl"]:
      for c in splitTopO(t[1 ..< t.len - 1]): comps.add oparse(c)
    else: comps.add oparse(t)
    var answerParts: seq[ONode]
    var a = ans
    if a.contains("=") and not a.startsWith("("): a = afterEq(a)
    let o0 = a.find("⟨")
    if o0 >= 0: a = "(" & a[o0 + "⟨".len ..< a.find("⟩")] & ")"
    if a.startsWith("(") and a.endsWith(")") and splitTopO(a[1 ..< a.len - 1]).len > 1:
      for c in splitTopO(a[1 ..< a.len - 1]): answerParts.add oparse(c)
    else: answerParts.add oparse(a)
    var worst = 0.0
    for k in 0 ..< 5:
      var env = {"x": [0.37, 1.21, -0.66, 2.03, -1.4][k], "y": [1.13, -0.52, 0.81, 0.29, 1.77][k], "z": [0.71, 1.9, -1.1, 0.47, -0.33][k]}.toTable
      if atPt.len > 0 and k == 0:
        for j, v in atPt: env[["x", "y", "z"][j]] = v
      var want: seq[float]
      case mode
      of "divergence":
        var s2 = 0.0
        for j, c in comps: s2 += partialAt(c, ["x", "y", "z"][j], env)
        want = @[s2]
      of "curl":
        if comps.len == 2: want = @[partialAt(comps[1], "x", env) - partialAt(comps[0], "y", env)]
        else: want = @[partialAt(comps[2], "y", env) - partialAt(comps[1], "z", env),
                       partialAt(comps[0], "z", env) - partialAt(comps[2], "x", env),
                       partialAt(comps[1], "x", env) - partialAt(comps[0], "y", env)]
      of "laplacian":
        var vs: seq[string]
        vars(comps[0], vs)
        var s2 = 0.0
        for v in (if "z" in vs: @["x", "y", "z"] else: @["x", "y"]): s2 += partialAt(comps[0], v, env, 2)
        want = @[s2]
      else:
        var vs: seq[string]
        vars(comps[0], vs)
        want = ["x", "y", "z"].toSeq.filterIt(it in vs).mapIt(partialAt(comps[0], it, env))
      if want.len != answerParts.len: return verdict("fail", "expected " & $want.len & " component(s), the answer has " & $answerParts.len, 1, 1)
      for j, w in want:
        let g = (try: ev(answerParts[j], env) except OracleError: NaN)
        if g.isNaN or w.isNaN: continue
        let e = abs(g - w) / max(1.0, abs(w))
        worst = max(worst, e)
        if e > (if mode == "laplacian": 1e-4 else: 1e-6): return verdict("fail", "component " & $(j + 1) & ": numeric " & $w & ", answer " & $g, e, k + 1)
      if atPt.len > 0: break
    verdict("pass", "matches numeric partial derivatives at " & (if atPt.len > 0: "the given point" else: "5 points"), worst, 5)
  else: verdict("skip", "no independent check for '" & mode & "' yet")

proc checkAnswer*(mode, input, answer: string): Verdict =
  ## judge `answer` for `input` under `mode`; never raises
  try:
    let ans = answer.strip
    if ans.len == 0: return verdict("skip", "no answer")
    case mode
    of "simplify":
      let f = oparse(input)
      let g = oparse(ans)
      let v = mainVar(f)
      var vs: seq[string]
      vars(f, vs); vars(g, vs)
      if vs.len > 1:
        var worst = 0.0
        for k, x in samplePts:
          var env = initTable[string, float]()
          for j, name in vs: env[name] = samplePts[(k + j * 3) mod samplePts.len]
          let a = (try: ev(g, env) except OracleError: NaN)
          let b = (try: ev(f, env) except OracleError: NaN)
          if a.isNaN or b.isNaN: continue
          worst = max(worst, abs(a - b) / max(1.0, abs(b)))
          if not close(a, b): return verdict("fail", "simplified form differs from the input", worst, k)
        return verdict("pass", "simplified form equals the input at sample points", worst)
      compareFun(proc (x: float): float = f1(g, v, x), proc (x: float): float = f1(f, v, x), "simplified form and input")
    of "derivative", "second-derivative", "nth-derivative":
      let ps = pieces(input)
      var src = ps[0]
      var order = if mode == "second-derivative": 2 else: 1
      if mode == "nth-derivative" and ps.len >= 2: order = parseInt(ps[1])
      src = src.replace("d/dx", "").replace("d2/dx2", "").strip
      if src.endsWith("'"): src = src.strip(chars = {'\''})
      let f = oparse(src)
      let g = oparse(afterEq(ans))
      let v = mainVar(f)
      if order > 4: return verdict("skip", "orders above 4 are not checked numerically")
      let fx = proc (t: float): float = f1(f, v, t)
      compareFun(proc (x: float): float = f1(g, v, x),
                 proc (x: float): float = dnum(fx, x, order),
                 "answer and numeric derivative", rel = [1e-6, 1e-6, 1e-5, 1e-4, 1e-3][min(order, 4)],
                 spread = proc (x: float): float = abs(dnum(fx, x, order) - dnum(fx, x, order, 0.5)))
    of "integral":
      let f = oparse(input.replace("dx", "").replace("int", "").strip)
      let g = oparse(stripC(ans))
      let v = mainVar(f)
      compareFun(proc (x: float): float = dnum(proc (t: float): float = f1(g, v, t), x, 1),
                 proc (x: float): float = f1(f, v, x), "derivative of the answer and the integrand", rel = 1e-6)
    of "definite-integral":
      let ps = pieces(input)
      if ps.len < 4: return verdict("skip", "expected 'f; x; a; b'")
      let f = oparse(ps[0])
      let v = ps[1]
      let a = numVal(ps[2])
      let b = numVal(ps[3])
      var want: float
      if b.classify == fcInf and a.classify notin {fcInf, fcNegInf}:
        want = simpson(proc (t: float): float = f1(f, v, a + t / (1 - t)) / ((1 - t) * (1 - t)), 0, 1 - 1e-9)
      elif a.classify == fcNegInf and b.classify notin {fcInf, fcNegInf}:
        want = simpson(proc (t: float): float = f1(f, v, b - t / (1 - t)) / ((1 - t) * (1 - t)), 0, 1 - 1e-9)
      else:
        want = simpson(proc (x: float): float = f1(f, v, x), a, b)
      let got = numVal(stripC(afterEq(ans)))
      let err = abs(got - want) / max(1.0, abs(want))
      if close(got, want, 1e-7, 1e-8): verdict("pass", "matches adaptive Simpson: " & $want, err, 1)
      else: verdict("fail", "answer " & $got & " but numeric integral is " & $want, err, 1)
    of "multiple-integral":
      let ps = pieces(input)
      let f = oparse(ps[0])
      type Lim = tuple[v: string; lo, hi: ONode]
      var lims: seq[Lim]
      for p in ps[1 .. ^1]:
        let k = p.find(':')
        let r = p.find("..")
        if k < 0 or r < 0: return verdict("skip", "bounds not in 'v:a..b' form")
        lims.add (p[0 ..< k].strip, oparse(p[k + 1 ..< r]), oparse(p[r + 2 .. ^1]))
      # the first bound listed is innermost
      proc integ(level: int; env: Env): float =
        let L = lims[level]
        let lo = ev(L.lo, env)
        let hi = ev(L.hi, env)
        simpson(proc (x: float): float =
          var e2 = env
          e2[L.v] = x
          if level == 0: (try: ev(f, e2) except OracleError: NaN) else: integ(level - 1, e2), lo, hi)
      let want = integ(lims.len - 1, initTable[string, float]())
      let got = numVal(afterEq(ans))
      let err = abs(got - want) / max(1.0, abs(want))
      if close(got, want, 1e-6, 1e-8): verdict("pass", "matches nested Simpson: " & $want, err, 1)
      else: verdict("fail", "answer " & $got & " but numeric integral is " & $want, err, 1)
    of "solve", "critical-points":
      if ans.contains("no real") or ans.contains("No real"): discard
      var src = input
      var f: ONode
      if mode == "solve":
        let k = src.find('=')
        f = if k >= 0: ONode(kind: okSub, a: oparse(src[0 ..< k]), b: oparse(src[k + 1 .. ^1])) else: oparse(src)
      else:
        f = oparse(pieces(src)[0])
      let v = mainVar(f)
      let target = if mode == "solve": (proc (x: float): float = f1(f, v, x))
                   else: (proc (x: float): float = dnum(proc (t: float): float = f1(f, v, t), x, 1))
      var roots: seq[float]
      var complexRoots = 0
      var approxTol = 0.0
      for part in ans.replace(" and ", " or ").replace(",", " or ").split(" or "):
        var pp = part
        if pp.contains("≈"): (pp = pp.replace("≈", "="); approxTol = 1e-5)   # rounded root: judge to its 6 decimals
        let t = afterEq(pp)
        if t.len == 0: continue
        var isComplex = false
        try: discard ev(oparse(t), initTable[string, float]())
        except OracleError as e: isComplex = e.msg == "complex value"
        if isComplex: inc complexRoots; continue
        let r = numVal(t)
        if r.isNaN: return verdict("skip", "could not read root '" & t & "'")
        roots.add r
      var worst = 0.0
      for r in roots:
        let y = target(r)
        let scale = max(1.0, abs(dnum(target, r, 1)) * 1e-6 * max(1.0, abs(r)))
        worst = max(worst, abs(y))
        let tolY = if approxTol > 0: approxTol * max(1.0, abs(dnum(target, r, 1))) else: 1e-6 * scale
        if abs(y) > tolY and abs(y) > 1e-7: return verdict("fail", "x = " & $r & " leaves " & $y & " (not a root)", abs(y), roots.len)
      # look for real roots the answer missed: sign changes / near-zeros on [-50, 50]
      var missed: seq[float]
      var prevX = -50.0
      var prevY = target(prevX)
      var x = -50.0
      while x < 50:
        x += 0.01
        let y = target(x)
        if not prevY.isNaN and not y.isNaN and prevY * y < 0 and abs(prevY) < 1e3 and abs(y) < 1e3:
          var lo = prevX
          var hi = x
          for _ in 0..60:
            let m = (lo + hi) / 2
            if target(lo) * target(m) <= 0: hi = m else: lo = m
          let r = (lo + hi) / 2
          if abs(target(r)) < 1e-6 and roots.allIt(abs(it - r) > max(1e-5, 10 * approxTol) * max(1.0, abs(r))): missed.add r
        prevX = x; prevY = y
      if missed.len > 0: return verdict("fail", "missing real root(s) near " & missed.mapIt(formatFloat(it, ffDecimal, 6)).join(", "), worst, roots.len)
      # complex roots: substitute them, and when f is a polynomial compare the whole root set with its degree
      var croots: seq[Complex64]
      for part in ans.replace(" and ", " or ").replace(",", " or ").split(" or "):
        let t = afterEq(part.replace("≈", "="))
        if t.len == 0: continue
        try: croots.add evC(oparse(t), "", complex64(0, 0))
        except CatchableError: discard
      let fz = proc (z: Complex64): Complex64 =
        (if mode == "solve": evC(f, v, z) else: complex64(NaN, NaN))
      if mode == "solve":
        var polyOk = true
        try: discard fz(complex64(0.3, 0.2)) except CatchableError: polyOk = false
        if polyOk:
          for z in croots:
            let ztol = (if approxTol > 0: 1e-4 else: 1e-6) * max(1.0, pow(abs(z), 3.0))
            if abs(z.im) > 1e-12 and abs(fz(z)) > ztol: return verdict("fail", "complex root " & $z & " does not satisfy the equation", abs(fz(z)), croots.len)
          # degree by divided differences on 12 points: the polynomial has as many roots (with multiplicity) as its degree
          var xs, ys: seq[float]
          for k in 0 ..< 12: (xs.add(-1.5 + 0.27 * k.float); ys.add f1(f, v, xs[^1]))
          var dd = ys
          var degree = -1
          for order in 0 ..< 11:
            if dd.allIt(abs(it) < 1e-7 * max(1.0, abs(ys.foldl(max(a, abs(b)), 0.0)))):
              degree = order - 1
              break
            var nxt: seq[float]
            for k in 0 ..< dd.len - 1: nxt.add (dd[k + 1] - dd[k]) / (xs[k + order + 1] - xs[k])
            dd = nxt
          var distinctRoots: seq[Complex64]
          for z in croots:
            if distinctRoots.allIt(abs(it - z) > max(1e-8, 10 * approxTol)): distinctRoots.add z
          if degree >= 1 and distinctRoots.len < degree:
            # fewer distinct roots than the degree is fine only for repeated roots: f′ must vanish at one of them
            var repeated = false
            for z in distinctRoots:
              let h = 1e-5
              if abs(z.im) < 1e-12 and abs(f1(f, v, z.re + h) - f1(f, v, z.re - h)) / (2 * h) < 1e-4: repeated = true
              if abs(z.im) > 1e-12 and abs((fz(z + complex64(h, 0)) - fz(z - complex64(h, 0))) / complex64(2 * h, 0)) < 1e-4: repeated = true
            if not repeated:
              return verdict("fail", "the polynomial has degree " & $degree & " but the answer lists only " & $distinctRoots.len & " root(s)", 0, croots.len)
      if roots.len == 0 and complexRoots == 0: return verdict("skip", "no roots stated")
      verdict("pass", $roots.len & " real root(s) substituted back" & (if complexRoots > 0: ", " & $complexRoots & " complex not checked" else: "") &
              "; none missing on [-50, 50]", worst, roots.len)
    of "limit":
      var src = input.strip
      if src.startsWith("lim"): src = src[3 .. ^1].strip
      let arrow = src.find("->")
      if arrow < 0: return verdict("skip", "expected 'lim x->a f(x)'")
      let v = src[0 ..< arrow].strip
      var rest = src[arrow + 2 .. ^1].strip
      var k = 0
      while k < rest.len and rest[k] notin {' '}: inc k
      let targetTxt = rest[0 ..< k]
      let f = oparse(rest[k .. ^1])
      var side = 0
      var tt = targetTxt
      if tt.endsWith("+"): side = 1; tt = tt[0 ..< tt.len - 1]
      elif tt.endsWith("-") and tt.len > 1: side = -1; tt = tt[0 ..< tt.len - 1]
      let a = numVal(tt)
      let got = if ans.toLowerAscii.contains("does not exist") or ans.toLowerAscii.contains("dne"): NaN else: numVal(afterEq(ans))
      var est: seq[float]
      proc rich(g: proc (h: float): float; h0: float): float =
        ## g(h) → L as h → 0 with g = L + c1·h + c2·h² + …: two Richardson rounds
        let a1 = g(h0)
        let a2 = g(h0 / 2)
        let a3 = g(h0 / 4)
        let b1 = 2 * a2 - a1
        let b2 = 2 * a3 - a2
        (4 * b2 - b1) / 3
      if a.classify in {fcInf, fcNegInf}:
        let sg = if a > 0: 1.0 else: -1.0
        est.add rich(proc (h: float): float = f1(f, v, sg / h), 1e-3)
        est.add f1(f, v, sg * 1e6)
      else:
        if side >= 0: est.add rich(proc (h: float): float = f1(f, v, a + h), 2e-3)
        if side <= 0: est.add rich(proc (h: float): float = f1(f, v, a - h), 2e-3)
      est = est.filterIt(not it.isNaN)
      if est.len == 0: return verdict("skip", "the function is undefined near the point on both sides")
      if est.len == 2 and est[0].classify notin {fcInf, fcNegInf} and abs(est[0] - est[1]) > 1e-3 * max(1.0, abs(est[0])) and
         a.classify notin {fcInf, fcNegInf}:
        if not ans.toLowerAscii.contains("not exist"):
          return verdict("fail", "the one-sided limits differ (" & $est[0] & " and " & $est[1] & "), so the two-sided limit does not exist", Inf, 2)
        return verdict("pass", "the one-sided limits differ, as the answer says", 0, 2)
      let best = est[0]
      if got.isNaN:
        return verdict("skip", "answer is not a number (" & ans & "); numeric estimate " & $best)
      if got.classify in {fcInf, fcNegInf}:
        if abs(best) > 1e3 and (best > 0) == (got > 0): return verdict("pass", "values grow without bound", 0, est.len)
        return verdict("fail", "answer is infinite but values approach " & $best, Inf, est.len)
      let err = abs(best - got) / max(1.0, abs(got))
      # convergence that is not a power series in h (x·ln x, …) defeats extrapolation: accept a raw sequence that
      # keeps closing in on the answer
      var raw: seq[float]
      for h in [1e-4, 1e-6, 1e-8]:
        let x = if a.classify in {fcInf, fcNegInf}: (if a > 0: 1 / h else: -1 / h) elif side < 0: a - h else: a + h
        raw.add abs(f1(f, v, x) - got) / max(1.0, abs(got))
      let closing = raw.allIt(not it.isNaN) and raw[1] <= raw[0] and raw[2] <= raw[1] and raw[2] < 1e-5
      if err < 1e-5: verdict("pass", "values near the point approach " & $best, err, est.len)
      elif closing: verdict("pass", "values at distance 1e-4, 1e-6, 1e-8 close in on the answer (" & formatFloat(raw[2], ffScientific, 1) & ")", raw[2], 3)
      else: verdict("fail", "answer " & $got & " but values near the point approach " & $best, err, est.len)
    of "taylor", "maclaurin":
      # input: "f; center; degree" (taylor) or "f; degree" (maclaurin); answer: polynomial + O((x - c)^k)
      let ps = pieces(input)
      let f = oparse(ps[0])
      let v = mainVar(f)
      var center = 0.0
      if mode == "taylor" and ps.len >= 2: center = numVal(ps[1].replace("center=", ""))
      if center.isNaN: center = 0.0
      var poly = ans
      var k = -1
      let o = poly.find("O(")
      if o >= 0:
        let tail = poly[o .. ^1]
        let caret = tail.rfind('^')
        if caret >= 0:
          var j = caret + 1
          var digits = ""
          while j < tail.len and tail[j] in {'0'..'9'}: (digits.add tail[j]; inc j)
          if digits.len > 0: k = parseInt(digits)
        poly = poly[0 ..< o].strip
        if poly.endsWith("+"): poly = poly[0 ..< poly.len - 1].strip
      let g = oparse(poly)
      proc err(h: float): float = max(abs(f1(g, v, center + h) - f1(f, v, center + h)), abs(f1(g, v, center - h) - f1(f, v, center - h)))
      let e1 = err(0.08)
      let e2 = err(0.04)
      let e0 = abs(f1(g, v, center) - f1(f, v, center))
      if e0 > 1e-9: return verdict("fail", "the polynomial misses f at the centre by " & $e0, e0, 1)
      if e2 < 1e-12: return verdict("pass", "polynomial matches the function to rounding near the centre", e2, 2)
      let ratio = e1 / e2
      let need = if k > 0: pow(2.0, float(k)) * 0.6 else: 4.0
      if ratio >= need: verdict("pass", "error shrinks like h^" & formatFloat(log2(ratio), ffDecimal, 1) & " (stated order " & (if k > 0: $k else: "?") & ")", e2, 2)
      else: verdict("fail", "error shrinks only like h^" & formatFloat(log2(max(ratio, 1e-9)), ffDecimal, 1) & ", the stated order is " & $k & " — a coefficient is wrong", e2, 2)
    of "partial", "mixed-partial":
      let ps = pieces(input)
      let f = oparse(ps[0])
      let wrt = if ps.len > 1: ps[1 .. ^1] else: @["x"]
      let g = oparse(afterEq(ans))
      var vs: seq[string]
      vars(f, vs)
      var worst = 0.0
      var n = 0
      for k in 0 ..< 6:
        var env = initTable[string, float]()
        for j, name in vs: env[name] = samplePts[(k + 2 * j) mod samplePts.len]
        var fn: proc (e: Env): float = proc (e: Env): float = (try: ev(f, e) except OracleError: NaN)
        for w in wrt: fn = partialOf(fn, w)
        let want = fn(env)
        let got = (try: ev(g, env) except OracleError: NaN)
        if want.isNaN or got.isNaN: continue
        inc n
        let err = abs(got - want) / max(1.0, abs(want))
        worst = max(worst, err)
        if err > (if wrt.len > 1: 1e-4 else: 1e-6): return verdict("fail", "partial derivative differs: " & $got & " vs numeric " & $want, err, n)
      if n < 3: return verdict("skip", "too few sample points", worst, n)
      verdict("pass", "matches numeric partial derivatives at " & $n & " points", worst, n)
    of "tangent-line":
      let ps = pieces(input)
      let f = oparse(ps[0])
      let v = mainVar(f)
      var a = NaN
      if ps.len >= 2: a = numVal(afterEq(ps[^1].replace("at", "").strip))
      if a.isNaN: return verdict("skip", "no contact point in the input")
      let g = oparse(afterEq(ans))
      let y0 = f1(f, v, a)
      let yl = f1(g, v, a)
      let s0 = dnum(proc (t: float): float = f1(f, v, t), a, 1)
      let sl = dnum(proc (t: float): float = f1(g, v, t), a, 1)
      let err = max(abs(y0 - yl), abs(s0 - sl))
      if close(y0, yl, 1e-6, 1e-8) and close(s0, sl, 1e-5, 1e-7): verdict("pass", "line touches the curve at x = " & $a & " with the same slope", err, 2)
      else: verdict("fail", "at x = " & $a & ": curve " & $y0 & " slope " & $s0 & ", line " & $yl & " slope " & $sl, err, 2)
    of "laplace", "inverse-laplace":
      var ft, fs: ONode
      if mode == "laplace": (ft = oparse(input.replace("laplace", "").strip); fs = oparse(afterEq(ans)))
      else: (fs = oparse(input.replace("inverse laplace", "").replace("inverse-laplace", "").strip); ft = oparse(afterEq(ans)))
      var worst = 0.0
      var grow = 0.0
      block:
        let a1 = abs(f1(ft, "t", 10.0))
        let a2 = abs(f1(ft, "t", 20.0))
        if a1 > 1e-300 and a2 > 1e-300: grow = max(0.0, ln(a2 / a1) / 10.0)
      for s0 in [2.5, 3.0, 4.0, 6.0]:
        let s = s0 + grow
        let num = simpson(proc (t: float): float = exp(-s * t) * f1(ft, "t", t), 0, 40) + simpson(proc (t: float): float = exp(-s * t) * f1(ft, "t", t), 40, 200)
        let want = f1(fs, "s", s)
        let err = abs(num - want) / max(1e-3, abs(want))
        worst = max(worst, err)
        if err > 1e-5: return verdict("fail", "at s = " & $s & ": numeric transform " & $num & ", answer side " & $want, err, 4)
      verdict("pass", "numeric Laplace integral matches at s = 2.5, 3, 4, 6", worst, 4)
    of "laplace-ode":
      let parts = input.split(',').mapIt(it.strip)
      let eq = parts[0]
      let k = eq.find('=')
      let y = oparse(afterEq(ans))
      let lhsTxt = eq[0 ..< k].replace("y''", "Y2").replace("y'", "Y1").replace("y", "Y0")
      let rhsTxt = eq[k + 1 .. ^1].replace("y''", "Y2").replace("y'", "Y1").replace("y", "Y0")
      let L = oparse(lhsTxt)
      let R = oparse(rhsTxt)
      let yf = proc (t: float): float = f1(y, "t", t)
      var worst = 0.0
      for t in [0.3, 0.9, 1.7, 2.6]:
        var env = {"t": t, "Y0": yf(t), "Y1": dnum(yf, t, 1), "Y2": dnum(yf, t, 2)}.toTable
        let r = (try: ev(L, env) - ev(R, env) except OracleError: NaN)
        worst = max(worst, abs(r))
        if r.isNaN or abs(r) > 1e-4 * max(1.0, abs(env["Y0"])): return verdict("fail", "ODE residual " & $r & " at t = " & $t, abs(r), 4)
      for c in parts[1 .. ^1]:
        let kk = c.find('=')
        if kk < 0: continue
        let lhs = c[0 ..< kk].strip
        let want = numVal(c[kk + 1 .. ^1])
        let at = numVal(lhs[lhs.find('(') + 1 ..< lhs.find(')')])
        let got = if lhs.startsWith("y''"): dnum(yf, at, 2) elif lhs.startsWith("y'"): dnum(yf, at, 1) else: yf(at)
        if abs(got - want) > 1e-5 * max(1.0, abs(want)): return verdict("fail", "initial condition " & c & " gives " & $got, abs(got - want), 4)
      verdict("pass", "satisfies the ODE at 4 points and every initial condition", worst, 4)
    of "implicit":
      let ps = pieces(input)
      let F = oparse(ps[0])
      let g = oparse(afterEq(ans))
      var worst = 0.0
      var n = 0
      for (x, y) in [(0.3, 0.7), (1.2, -0.4), (-0.8, 1.5), (2.1, 0.9)]:
        let fx = dnum(proc (t: float): float = (try: ev(F, {"x": t, "y": y}.toTable) except OracleError: NaN), x, 1)
        let fy = dnum(proc (t: float): float = (try: ev(F, {"x": x, "y": t}.toTable) except OracleError: NaN), y, 1)
        if abs(fy) < 1e-6: continue
        let want = -fx / fy
        let got = (try: ev(g, {"x": x, "y": y}.toTable) except OracleError: NaN)
        if got.isNaN: continue
        inc n
        let err = abs(got - want) / max(1.0, abs(want))
        worst = max(worst, err)
        if err > 1e-6: return verdict("fail", "dy/dx should be " & $want & " at (" & $x & ", " & $y & "), answer gives " & $got, err, n)
      verdict("pass", "dy/dx = −F_x/F_y at " & $n & " points", worst, n)
    of "matrix-det", "matrix-inv", "matrix-transpose", "matrix-rank", "matrix-rref", "matrix-nullspace", "matrix-eigen",
       "matrix-arith", "linear-system", "sums", "divergence", "curl", "laplacian":
      return checkExtended(mode, input, ans)
    of "gradient":
      if not input.contains(';'): return checkExtended("gradient", input, ans)
      let ps = pieces(input)
      let f = oparse(ps[0])
      let names = ps[1].split(',').mapIt(it.strip)
      var at: seq[float]
      for p in ps[2 .. ^1]:
        if p.startsWith("at"): at = p[2 .. ^1].split(',').mapIt(numVal(it))
      let a0 = ans.find("⟨")
      let a1 = ans.find("⟩")
      if a0 < 0 or a1 < 0 or at.len != names.len: return verdict("skip", "gradient answer or point not in the expected form")
      let comps = ans[a0 + "⟨".len ..< a1].split(',').mapIt(numVal(it))
      var env = initTable[string, float]()
      for j, nm in names: env[nm] = at[j]
      var worst = 0.0
      for j, nm in names:
        let want = dnum(proc (t: float): float =
          var e2 = env
          e2[nm] = t
          (try: ev(f, e2) except OracleError: NaN), at[j], 1)
        let err = abs(comps[j] - want) / max(1.0, abs(want))
        worst = max(worst, err)
        if err > 1e-6: return verdict("fail", "∂f/∂" & nm & " should be " & $want & ", answer " & $comps[j], err, j + 1)
      verdict("pass", "each component matches the numeric partial derivative", worst, names.len)
    else:
      verdict("skip", "no independent check for '" & mode & "' yet")
  except CatchableError as e:
    verdict("skip", "could not check: " & e.msg)
  except Defect as e:
    verdict("skip", "could not check: " & e.msg)

proc toJson*(v: Verdict): JsonNode =
  %*{"status": v.status, "detail": v.detail, "max_error": (if v.maxErr.isNaN or v.maxErr.classify == fcInf: newJNull() else: %v.maxErr),
     "samples": v.samples}
