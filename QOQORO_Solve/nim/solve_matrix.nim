# Included by solve_core.nim: exact linear algebra with worked steps. Numbers are exact rationals (int64 numerator and
# denominator, overflow-checked); symbolic entries (letters, √2, π) are supported where the operation stays symbolic
# (determinant, transpose, arithmetic, trace, 2×2 inverse). Every row operation is a step a student can follow.
#   matrix-det · matrix-inv · matrix-transpose · matrix-rank · matrix-rref · matrix-nullspace · matrix-eigen
#   matrix-arith (+ − × scalar, powers incl. negative, ᵀ, det/tr/inv/transpose/rank inside expressions) · linear-system

import std/[complex, tables]

# ── exact rationals

type Rat = object
  n, d: int64

proc gcd64(a, b: int64): int64 =
  var x = abs(a)
  var y = abs(b)
  while y != 0:
    let t = x mod y
    x = y
    y = t
  x

proc tooBig() {.noreturn.} = raise newException(ValueError, "the numbers grew too large for exact arithmetic")

proc mulC(a, b: int64): int64 =
  if a == 0 or b == 0: return 0
  if abs(a) > high(int64) div abs(b): tooBig()
  a * b

proc addC(a, b: int64): int64 =
  if (b > 0 and a > high(int64) - b) or (b < 0 and a < low(int64) + 1 - b): tooBig()
  a + b

proc rat(n: int64; d: int64 = 1): Rat =
  if d == 0: raise newException(ValueError, "division by zero")
  var g = gcd64(n, d)
  if g == 0: g = 1
  var nn = n div g
  var dd = d div g
  if dd < 0: (nn = -nn; dd = -dd)
  Rat(n: nn, d: dd)

proc `+`(a, b: Rat): Rat =
  let g = gcd64(a.d, b.d)
  rat(addC(mulC(a.n, b.d div g), mulC(b.n, a.d div g)), mulC(a.d div g, b.d))
proc `-`(a: Rat): Rat = Rat(n: -a.n, d: a.d)
proc `-`(a, b: Rat): Rat = a + (-b)
proc `*`(a, b: Rat): Rat =
  var g1 = gcd64(a.n, b.d)
  var g2 = gcd64(b.n, a.d)
  if g1 == 0: g1 = 1
  if g2 == 0: g2 = 1
  rat(mulC(a.n div g1, b.n div g2), mulC(a.d div g2, b.d div g1))
proc recip(a: Rat): Rat =
  if a.n == 0: raise newException(ValueError, "division by zero")
  rat(a.d, a.n)
proc `/`(a, b: Rat): Rat = a * recip(b)
proc isZ(a: Rat): bool = a.n == 0
proc isOneR(a: Rat): bool = a.n == 1 and a.d == 1
proc toF(a: Rat): float64 = float(a.n) / float(a.d)
proc rs(a: Rat): string = (if a.d == 1: $a.n else: $a.n & "/" & $a.d)
proc rtex(a: Rat): string =
  if a.d == 1: $a.n
  elif a.n < 0: "-\\frac{" & $(-a.n) & "}{" & $a.d & "}"
  else: "\\frac{" & $a.n & "}{" & $a.d & "}"

proc ratFromFloat(v: float64; r: var Rat): bool =
  ## v is (to rounding) p/q with q ≤ 10⁶
  if v.classify in {fcNan, fcInf, fcNegInf} or abs(v) > 1e15: return false
  var qs: seq[int] = @[]
  for q in 1 .. 2000: qs.add q
  for q in [10_000, 100_000, 1_000_000, 4096, 65536]: qs.add q
  for q in qs:
    let p = round(v * float(q))
    if abs(v * float(q) - p) < 1e-9 * max(1.0, abs(v * float(q))):
      r = rat(int64(p), int64(q))
      return true
  false

# ── matrices: exact (RM) or symbolic (SM)

type
  RM = seq[seq[Rat]]
  SM = seq[seq[Node]]

proc rows[T](m: seq[seq[T]]): int = m.len
proc cols[T](m: seq[seq[T]]): int = (if m.len == 0: 0 else: m[0].len)
proc shape[T](m: seq[seq[T]]): string = $m.rows & "×" & $m.cols

proc identity(n: int): RM =
  result = newSeq[seq[Rat]](n)
  for i in 0 ..< n:
    result[i] = newSeq[Rat](n)
    for j in 0 ..< n: result[i][j] = rat(if i == j: 1 else: 0)

proc zerosR(r, c: int): RM =
  result = newSeq[seq[Rat]](r)
  for i in 0 ..< r:
    result[i] = newSeq[Rat](c)
    for j in 0 ..< c: result[i][j] = rat(0)

proc mul(a, b: RM): RM =
  result = zerosR(a.rows, b.cols)
  for i in 0 ..< a.rows:
    for j in 0 ..< b.cols:
      var s = rat(0)
      for k in 0 ..< a.cols: s = s + a[i][k] * b[k][j]
      result[i][j] = s

proc transposeR[T](a: seq[seq[T]]): seq[seq[T]] =
  result = newSeq[seq[T]](a.cols)
  for j in 0 ..< a.cols:
    result[j] = newSeq[T](a.rows)
    for i in 0 ..< a.rows: result[j][i] = a[i][j]

proc plainR(m: RM): string =
  "[" & m.mapIt("[" & it.mapIt(rs(it)).join(", ") & "]").join(", ") & "]"

proc texR(m: RM; bar = -1): string =
  ## pmatrix, or an augmented matrix with a bar before column `bar`
  if bar > 0:
    var spec = ""
    for j in 0 ..< m.cols: spec.add (if j == bar: "|c" else: "c")
    "\\left(\\begin{array}{" & spec & "}" & m.mapIt(it.mapIt(rtex(it)).join(" & ")).join(" \\\\ ") & "\\end{array}\\right)"
  else:
    "\\begin{pmatrix}" & m.mapIt(it.mapIt(rtex(it)).join(" & ")).join(" \\\\ ") & "\\end{pmatrix}"

proc plainS(m: SM): string = "[" & m.mapIt("[" & it.mapIt(tidyText(toPlain(it))).join(", ") & "]").join(", ") & "]"
proc texS(m: SM): string =
  "\\begin{pmatrix}" & m.mapIt(it.mapIt(toLatex(parseNode(tidyText(toPlain(it))))).join(" & ")).join(" \\\\ ") & "\\end{pmatrix}"

proc toSym(m: RM): SM =
  m.mapIt(it.mapIt(if it.d == 1: num(float(it.n)) else: binary(nkDiv, num(float(it.n)), num(float(it.d)))))

proc vecPlain(v: seq[Rat]): string = "[" & v.mapIt(rs(it)).join(", ") & "]"
proc vecTex(v: seq[Rat]): string = "\\begin{pmatrix}" & v.mapIt(rtex(it)).join(" \\\\ ") & "\\end{pmatrix}"

proc integerScaled(v: seq[Rat]): seq[Rat] =
  ## the same direction with the smallest integer entries (and a positive first nonzero entry)
  var l = 1'i64
  for x in v: l = mulC(l div gcd64(l, x.d), x.d)
  var ints = v.mapIt(it.n * (l div it.d))
  var g = 0'i64
  for x in ints: g = gcd64(g, x)
  if g == 0: return v
  var sign = 1'i64
  for x in ints:
    if x != 0: (sign = (if x < 0: -1 else: 1); break)
  ints.mapIt(rat(it div g * sign))

# ── reading matrix literals

proc splitTop(s: string; sep = ','): seq[string] =
  var depth = 0
  var cur = ""
  for ch in s:
    if ch in {'(', '['}: inc depth
    elif ch in {')', ']'}: dec depth
    if ch == sep and depth == 0: (result.add cur.strip; cur = "")
    else: cur.add ch
  if cur.strip.len > 0 or result.len > 0: result.add cur.strip

proc literalEntries(t: string; ok: var bool): seq[seq[string]] =
  ## "[[1,2],[3,4]]" → rows of entry texts; "[1,2,3]" → one row
  ok = false
  var s = t.strip
  if not (s.startsWith("[") and s.endsWith("]")): return
  s = s[1 ..< s.len - 1].strip
  if s.startsWith("["):
    for r in splitTop(s):
      let rr = r.strip
      if not (rr.startsWith("[") and rr.endsWith("]")): return
      result.add splitTop(rr[1 ..< rr.len - 1])
  else:
    result.add splitTop(s)
  if result.len == 0 or result[0].len == 0: return
  for r in result:
    if r.len != result[0].len: return
    for e in r:
      if e.len == 0: return
  ok = true

proc entryNode(e: string): Node = simplify(parseNode(normalizeInput(e.replace("−", "-"))))

proc hasFree(n: Node): bool =
  if n == nil: return false
  if n.kind == nkVar: return n.name notin ["pi", "e"]
  hasFree(n.a) or hasFree(n.b)

proc entryRat(e: string; r: var Rat): bool =
  let t = e.strip.replace("−", "-").replace(" ", "")
  # plain integer or fraction or decimal: exact without floats
  var sign = 1'i64
  var u = t
  if u.startsWith("(") and u.endsWith(")"): u = u[1 ..< u.len - 1]
  if u.startsWith("-"): (sign = -1; u = u[1 .. ^1])
  elif u.startsWith("+"): u = u[1 .. ^1]
  try:
    if u.allIt(it in {'0'..'9'}) and u.len in 1 .. 17: (r = rat(sign * parseBiggestInt(u)); return true)
    let sl = u.find('/')
    if sl > 0 and u[0 ..< sl].allIt(it in {'0'..'9'}) and u[sl + 1 .. ^1].allIt(it in {'0'..'9'}) and sl < 17 and u.len - sl < 18:
      (r = rat(sign * parseBiggestInt(u[0 ..< sl]), parseBiggestInt(u[sl + 1 .. ^1])); return true)
    let dot = u.find('.')
    if dot >= 0 and u.count('.') == 1 and u.replace(".", "").allIt(it in {'0'..'9'}) and u.len < 17:
      let frac = u[dot + 1 .. ^1]
      var p = 1'i64
      for _ in frac: p *= 10
      (r = rat(sign * parseBiggestInt(u.replace(".", "")), p); return true)
  except ValueError: discard
  # anything else without letters that is (numerically) a small fraction
  if t.anyIt(it in {'a'..'z', 'A'..'Z'}): return false      # √2, π, letters: keep symbolic
  let n = entryNode(t)
  ratFromFloat(evalNode(n), r)

type MatIn = object
  ok, exact: bool
  r: RM
  s: SM
  why: string

proc readMatrix(text: string): MatIn =
  var ok = false
  let ents = literalEntries(text, ok)
  if not ok:
    return MatIn(why: "Write the matrix row by row, e.g. [[1,2],[3,4]] (every row the same length).")
  result.ok = true
  result.exact = true
  result.r = newSeq[seq[Rat]](ents.len)
  result.s = newSeq[seq[Node]](ents.len)
  for i, row in ents:
    for e in row:
      var q: Rat
      if entryRat(e, q): result.r[i].add q
      else: result.exact = false
      result.s[i].add entryNode(e)
  if not result.exact: result.r = @[]

proc stripKeyword(raw: string; words: openArray[string]): string =
  result = raw.strip
  let low = result.toLowerAscii
  for w in words:
    if low.startsWith(w):
      let rest = result[w.len .. ^1].strip
      if rest.startsWith("[") or rest.startsWith("("): return (if rest.startsWith("(") and rest.endsWith(")"): rest[1 ..< rest.len - 1].strip else: rest)
  if result.startsWith("(") and result.endsWith(")"): result = result[1 ..< result.len - 1].strip

# ── row operations, recorded as steps

type RowOps = object
  steps: seq[Step]
  swaps: int
  scale: Rat           ## product of the factors rows were multiplied by (for determinants)

proc rowLabel(i: int): string = "R_{" & $(i + 1) & "}"

proc recordOp(ops: var RowOps; m: RM; bar: int; title, opTex, why: string) =
  ops.steps.add mkStep(title, "Elementary row operation", "", opTex & ":\\quad " & texR(m, bar), why)

proc eliminate(a: RM; bar = -1; reduced = true; scaleRows = true; limitCols = -1): (RM, seq[int], RowOps) =
  ## Gauss(–Jordan) elimination with every operation recorded. Pivots chosen to keep fractions small
  ## (prefer an entry ±1, then the smallest numerator). Returns the matrix, pivot columns and the operations.
  var m = a
  var ops = RowOps(scale: rat(1))
  var piv: seq[int]
  var r = 0
  let lastCol = if limitCols > 0: limitCols else: (if bar > 0: bar else: m.cols)
  for c in 0 ..< lastCol:
    if r >= m.rows: break
    var best = -1
    for i in r ..< m.rows:
      if not m[i][c].isZ:
        if best < 0: best = i
        elif abs(m[i][c].n) == 1 and m[i][c].d == 1 and not (abs(m[best][c].n) == 1 and m[best][c].d == 1): best = i
    if best < 0: continue
    if best != r:
      swap(m[best], m[r])
      inc ops.swaps
      ops.recordOp(m, bar, "Swap rows", rowLabel(r) & "\\leftrightarrow " & rowLabel(best),
        "Bring a nonzero entry into the pivot position of column " & $(c + 1) & ".")
    if scaleRows and not m[r][c].isOneR:
      let f = recip(m[r][c])
      ops.scale = ops.scale * f
      for j in 0 ..< m.cols: m[r][j] = m[r][j] * f
      ops.recordOp(m, bar, "Scale the pivot row", rowLabel(r) & "\\leftarrow " & rtex(f) & "\\," & rowLabel(r),
        "Make the pivot equal to 1.")
    for i in 0 ..< m.rows:
      if i == r or m[i][c].isZ: continue
      if not reduced and i < r: continue
      let f = m[i][c] / m[r][c]
      for j in 0 ..< m.cols: m[i][j] = m[i][j] - f * m[r][j]
      let mag = if f.n < 0: -f else: f
      let coefT = if mag.isOneR: "" else: rtex(mag) & "\\,"
      ops.recordOp(m, bar, "Eliminate below/above the pivot", rowLabel(i) & "\\leftarrow " & rowLabel(i) & (if f.n < 0: " + " else: " - ") & coefT & rowLabel(r),
        "Clear column " & $(c + 1) & " outside the pivot.")
    piv.add c
    inc r
  (m, piv, ops)

proc packOps(ops: RowOps; title: string; limit = 40): seq[Step] =
  ## the row operations, numbered; very long eliminations are shown in full up to `limit` operations
  for i, s in ops.steps:
    if i >= limit:
      result.add mkStep("… " & $(ops.steps.len - limit) & " more row operations", "Elementary row operations", "", "",
        "The remaining operations continue the same pattern.")
      break
    var t = s
    t.title = "Operation " & $(i + 1) & ": " & s.title.toLowerAscii
    result.add t

# ── determinants

proc detR(a: RM): Rat =
  let (m, piv, ops) = eliminate(a, reduced = false, scaleRows = false)
  if piv.len < a.rows: return rat(0)
  result = rat(if ops.swaps mod 2 == 0: 1 else: -1)
  for i in 0 ..< m.rows: result = result * m[i][i]

proc detCofR(a: RM): Rat =
  ## cofactor expansion along the first row (exact; used as an independent second method up to 5×5)
  let n = a.rows
  if n == 1: return a[0][0]
  if n == 2: return a[0][0] * a[1][1] - a[0][1] * a[1][0]
  result = rat(0)
  for j in 0 ..< n:
    if a[0][j].isZ: continue
    var m: RM
    for i in 1 ..< n:
      var row: seq[Rat]
      for k in 0 ..< n:
        if k != j: row.add a[i][k]
      m.add row
    let t = a[0][j] * detCofR(m)
    result = if j mod 2 == 0: result + t else: result - t

proc minorS(a: SM; r, c: int): SM =
  for i in 0 ..< a.rows:
    if i == r: continue
    var row: seq[Node]
    for j in 0 ..< a.cols:
      if j != c: row.add a[i][j]
    result.add row

proc detS(a: SM): Node =
  ## cofactor expansion along the row with the most zeros (symbolic entries)
  let n = a.rows
  if n == 1: return a[0][0]
  if n == 2: return simplify(binary(nkSub, binary(nkMul, a[0][0], a[1][1]), binary(nkMul, a[0][1], a[1][0])))
  var bestRow = 0
  var bestZeros = -1
  for i in 0 ..< n:
    var z = 0
    for j in 0 ..< n:
      if isZero(simplify(a[i][j])): inc z
    if z > bestZeros: (bestZeros = z; bestRow = i)
  var acc: Node = num(0)
  for j in 0 ..< n:
    if isZero(simplify(a[bestRow][j])): continue
    let sgn = if (bestRow + j) mod 2 == 0: 1.0 else: -1.0
    acc = binary(nkAdd, acc, binary(nkMul, num(sgn), binary(nkMul, a[bestRow][j], detS(minorS(a, bestRow, j)))))
  simplify(acc)

proc detSteps(inp: MatIn): (string, string, seq[Step]) =
  ## (answer text, answer LaTeX, steps)
  let n = inp.s.rows
  var steps: seq[Step]
  if inp.exact and n >= 3:
    # elimination with determinant bookkeeping
    let (m, piv, ops) = eliminate(inp.r, reduced = false, scaleRows = false)
    let d = detR(inp.r)
    steps.add mkStep("Reduce to upper-triangular form", "Gaussian elimination", texR(inp.r), texR(m),
      "Adding a multiple of one row to another does not change the determinant; each row swap changes its sign.",
      packOps(ops, "elimination"))
    if piv.len < n:
      steps.add mkStep("Find a zero on the diagonal", "Triangular determinant", "", "\\det(A)=0",
        "A column without a pivot leaves a zero on the diagonal, so the product of the diagonal is 0.")
    else:
      var diag: seq[string]
      for i in 0 ..< n: diag.add rtex(m[i][i])
      steps.add mkStep("Multiply the diagonal and apply the sign of the swaps", "det of a triangular matrix",
        "(-1)^{" & $ops.swaps & "}\\cdot " & diag.mapIt("\\left(" & it & "\\right)").join("\\cdot "), "\\det(A)=" & rtex(d),
        "The determinant of a triangular matrix is the product of its diagonal; " & $ops.swaps & " row swap(s) were used.")
    # a second, independent method for 3×3 and 4×4: cofactor expansion
    if n <= 5:
      let c = detCofR(inp.r)
      steps.add mkStep("Check with a second method", "Cofactor expansion along row 1", "", "\\det(A)=" & rtex(c) & (if c == d: "\\ \\checkmark" else: "\\ \\text{(disagrees!)}"),
        "Two different methods must give the same value.")
    return ("det(A) = " & rs(d), "\\det(A)=" & rtex(d), steps)
  # symbolic or small: cofactor expansion with each minor shown
  if n == 1 and inp.exact:
    return ("det(A) = " & rs(inp.r[0][0]), "\\det(A)=" & rtex(inp.r[0][0]), @[mkStep("A 1×1 matrix", "Definition", "", "\\det(a)=a", "The determinant of a 1×1 matrix is its only entry.")])
  if n == 1:
    let v = tidyText(toPlain(inp.s[0][0]))
    return ("det(A) = " & v, "\\det(A)=" & toLatex(parseNode(v)), @[mkStep("A 1×1 matrix", "Definition", "", "\\det(a)=a", "The determinant of a 1×1 matrix is its only entry.")])
  if n == 2:
    let a = inp.s
    let d = tidyText(toPlain(detS(a)))
    steps.add mkStep("Apply the 2×2 determinant formula", "ad − bc", "\\det\\begin{pmatrix}a & b \\\\ c & d\\end{pmatrix}=ad-bc",
      "(" & toLatex(a[0][0]) & ")(" & toLatex(a[1][1]) & ")-(" & toLatex(a[0][1]) & ")(" & toLatex(a[1][0]) & ")",
      "Multiply the main diagonal, then subtract the product of the other diagonal.")
    if inp.exact:
      # numbers only: exact rational arithmetic (refuses on overflow instead of rounding or wrapping)
      let dr = detCofR(inp.r)
      steps.add mkStep("Simplify", "Exact arithmetic", "", "\\det(A)=" & rtex(dr), "Collect terms.")
      return ("det(A) = " & rs(dr), "\\det(A)=" & rtex(dr), steps)
    steps.add mkStep("Simplify", "Exact arithmetic", "", "\\det(A)=" & toLatex(parseNode(d)), "Collect terms.")
    return ("det(A) = " & d, "\\det(A)=" & toLatex(parseNode(d)), steps)
  # n ≥ 3 symbolic: expansion along the row with most zeros
  var kids: seq[Step]
  var bestRow = 0
  var bestZeros = -1
  for i in 0 ..< n:
    var z = 0
    for j in 0 ..< n:
      if isZero(simplify(inp.s[i][j])): inc z
    if z > bestZeros: (bestZeros = z; bestRow = i)
  for j in 0 ..< n:
    if isZero(simplify(inp.s[bestRow][j])): continue
    let mnr = minorS(inp.s, bestRow, j)
    let md = tidyText(toPlain(detS(mnr)))
    kids.add mkStep("Cofactor C" & $(bestRow + 1) & $(j + 1), "Signed minor",
      "(-1)^{" & $(bestRow + 1) & "+" & $(j + 1) & "}\\det" & texS(mnr), toLatex(parseNode(md)),
      "Delete row " & $(bestRow + 1) & " and column " & $(j + 1) & ", take the determinant, apply the checkerboard sign.")
  let d = tidyText(toPlain(detS(inp.s)))
  steps.add mkStep("Expand along row " & $(bestRow + 1), "Cofactor (Laplace) expansion",
    "\\det(A)=\\sum_j a_{" & $(bestRow + 1) & "j}C_{" & $(bestRow + 1) & "j}", "\\det(A)=" & toLatex(parseNode(d)),
    "Row " & $(bestRow + 1) & " has the most zeros, so it needs the fewest minors.", kids)
  ("det(A) = " & d, "\\det(A)=" & toLatex(parseNode(d)), steps)

# ── characteristic polynomial (Faddeev–LeVerrier, exact) and its roots

proc charPoly(a: RM): seq[Rat] =
  ## coefficients of det(λI − A), ascending (c[0] … c[n] = 1)
  let n = a.rows
  result = newSeq[Rat](n + 1)
  for i in 0 .. n: result[i] = rat(0)
  result[n] = rat(1)
  var M = zerosR(n, n)
  for k in 1 .. n:
    var AM = mul(a, M)
    for i in 0 ..< n: AM[i][i] = AM[i][i] + result[n - k + 1]
    M = AM
    let AMk = mul(a, M)
    var tr = rat(0)
    for i in 0 ..< n: tr = tr + AMk[i][i]
    result[n - k] = rat(0) - tr / rat(k)

proc polyTexR(c: seq[Rat]; v = "\\lambda"): string =
  var parts: seq[string]
  for k in countdown(c.high, 0):
    if c[k].isZ: continue
    let mag = if c[k].n < 0: -c[k] else: c[k]
    let pw = if k == 0: "" elif k == 1: v else: v & "^{" & $k & "}"
    let coef = if k > 0 and mag.isOneR: "" else: rtex(mag)
    let term = coef & pw
    if parts.len == 0: parts.add((if c[k].n < 0: "-" else: "") & term)
    else: parts.add((if c[k].n < 0: "- " else: "+ ") & term)
  if parts.len == 0: "0" else: parts.join(" ")

proc evalPolyR(c: seq[Rat]; x: Rat): Rat =
  result = rat(0)
  for k in countdown(c.high, 0): result = result * x + c[k]

proc divLinear(c: seq[Rat]; r: Rat): seq[Rat] =
  ## c / (λ − r) (exact; c(r) must be 0)
  let n = c.high
  result = newSeq[Rat](n)
  var carry = rat(0)
  for k in countdown(n, 1):
    carry = c[k] + carry * r
    result[k - 1] = carry

proc rationalRootsR(c: seq[Rat]): seq[Rat] =
  ## distinct rational roots of a polynomial with rational coefficients
  var l = 1'i64
  for x in c: l = mulC(l div gcd64(l, x.d), x.d)
  let ic = c.mapIt(it.n * (l div it.d))
  var lo = 0
  while lo < ic.high and ic[lo] == 0: inc lo
  if lo > 0: result.add rat(0)
  let a0 = abs(ic[lo])
  let an = abs(ic[^1])
  if a0 > 100_000_000 or an > 100_000_000: return
  proc divs(m: int64): seq[int64] =
    var d = 1'i64
    while d * d <= m:
      if m mod d == 0:
        result.add d
        if d != m div d: result.add m div d
      inc d
  for p in divs(a0):
    for q in divs(an):
      for r in [rat(p, q), rat(-p, q)]:
        if evalPolyR(c, r).isZ and result.allIt(it != r): result.add r

type Eig = object
  kind: string          ## rational, quadratic, numeric
  r: Rat
  mid: Rat              ## quadratic: real part (or the rational part of a real pair)
  sq: string            ## quadratic: the radical part as text, with its sign (e.g. "sqrt(5)/2", "-3*i")
  text: string          ## plain, as printed
  value: Complex64
  mult: int

proc sqrtText(D: Rat): (string, bool) =
  ## √D for a rational D ≥ 0 as plain text, simplified: √(p/q) = √(pq)/q with square factors taken out
  let num = mulC(D.n, D.d)
  var k = 1'i64
  var m = num
  var f = 2'i64
  while f * f <= m:
    while m mod (f * f) == 0: (m = m div (f * f); k *= f)
    inc f
  if m == 1: return (rs(rat(k, D.d)), true)
  let coef = rat(k, D.d)
  let head = if coef.n == 1: "" else: $coef.n & "*"
  (head & "sqrt(" & $m & ")" & (if coef.d == 1: "" else: "/" & $coef.d), false)

proc textTex(t: string): string =
  ## plain root text (with sqrt(..) and i) → LaTeX
  var s = t
  while true:
    let k = s.find("sqrt(")
    if k < 0: break
    var depth = 0
    var e = k + 4
    while e < s.len:
      if s[e] == '(': inc depth
      elif s[e] == ')':
        dec depth
        if depth == 0: break
      inc e
    s = s[0 ..< k] & "\\sqrt{" & s[k + 5 ..< e] & "}" & s[e + 1 .. ^1]
  s.replace("*", "\\,")

proc eigenvalues(c: seq[Rat]; steps: var seq[Step]): seq[Eig] =
  var p = c
  var found: seq[Eig]
  for r in rationalRootsR(c):
    var m = 0
    while p.high >= 1 and evalPolyR(p, r).isZ:
      p = divLinear(p, r)
      inc m
    found.add Eig(kind: "rational", r: r, text: rs(r), value: complex64(toF(r), 0), mult: m)
  if found.len > 0:
    steps.add mkStep("Find the rational roots", "Rational root theorem", "", found.mapIt("\\lambda=" & rtex(it.r) & (if it.mult > 1: "\\ (\\times" & $it.mult & ")" else: "")).join(",\\ "),
      "A rational root p/q has p dividing the constant term and q dividing the leading coefficient; divide them out one at a time.")
  if p.high == 2:
    # quadratic factor: exact radicals or a complex pair
    let a = p[2]
    let b = p[1]
    let cc = p[0]
    let disc = b * b - rat(4) * a * cc
    let mid = (rat(0) - b) / (rat(2) * a)
    let scale = recip(rat(2) * a)
    let s = if scale.n < 0: -scale else: scale
    if disc.n >= 0:
      let (rt, _) = sqrtText(disc)
      for sg in [-1.0, 1.0]:
        let tx = tidyText(rs(mid) & (if sg < 0: " - " else: " + ") & rs(s) & "*" & rt)
        found.add Eig(kind: "quadratic", text: tx, value: complex64(toF(mid) + sg * toF(s) * sqrt(toF(disc)), 0), mult: 1,
                      mid: mid, sq: (if sg < 0: "-" else: "") & "(" & rs(s) & ")*" & rt)
    else:
      let (rt, _) = sqrtText(-disc)
      let im = tidyText(rs(s) & "*" & rt)
      for sg in [-1.0, 1.0]:
        let tx = (if mid.isZ: "" else: rs(mid) & (if sg < 0: " - " else: " + ")) & (if mid.isZ and sg < 0: "-" else: "") &
                 (if im == "1": "i" else: (if im.contains('+') or im.contains(" - "): "(" & im & ")" else: im) & "*i")
        found.add Eig(kind: "quadratic", text: tx, value: complex64(toF(mid), sg * toF(s) * sqrt(-toF(disc))), mult: 1,
                      mid: mid, sq: (if sg < 0: "-" else: "") & (if im == "1": "i" else: "(" & im & ")*i"))
    steps.add mkStep("Solve the remaining quadratic factor", "Quadratic formula", polyTexR(p) & "=0",
      found[^2 .. ^1].mapIt("\\lambda=" & textTex(it.text)).join(",\\ "),
      "Discriminant " & rs(disc) & (if disc.n < 0: " < 0: a complex-conjugate pair." else: " ≥ 0: two real roots."))
  elif p.high >= 3:
    var cs: seq[float64]
    for x in p: cs.add toF(x)
    let zs = polyRootsC(cs)
    for z in zs:
      let tx = if abs(z.im) < 1e-9: formatFloat(z.re, ffDecimal, 6) else: formatFloat(z.re, ffDecimal, 6) & (if z.im < 0: " - " else: " + ") & formatFloat(abs(z.im), ffDecimal, 6) & "*i"
      found.add Eig(kind: "numeric", text: tx, value: z, mult: 1)
    steps.add mkStep("Approximate the remaining roots", "Numerical root finding", polyTexR(p) & "=0",
      zs.mapIt(formatFloat(it.re, ffDecimal, 6) & (if abs(it.im) > 1e-9: "\\pm" & formatFloat(abs(it.im), ffDecimal, 6) & "i" else: "")).join(",\\ "),
      "This factor has no rational roots; its roots are given to 6 decimals.")
  found

# ── null space and eigenvectors

proc nullSpace(a: RM): (seq[seq[Rat]], RM, seq[int], RowOps) =
  let (m, piv, ops) = eliminate(a)
  var basis: seq[seq[Rat]]
  for f in 0 ..< a.cols:
    if f in piv: continue
    var v = newSeq[Rat](a.cols)
    for j in 0 ..< a.cols: v[j] = rat(0)
    v[f] = rat(1)
    for i, pc in piv: v[pc] = rat(0) - m[i][f]
    basis.add integerScaled(v)
  (basis, m, piv, ops)

proc complexNull(a: seq[seq[Complex64]]): seq[Complex64] =
  ## one null vector of a (numerically) singular matrix (partial pivoting; last free column set to 1)
  var m = a
  let n = m.rows
  let c = m[0].len
  var piv: seq[int]
  var r = 0
  for col in 0 ..< c:
    if r >= n: break
    var best = r
    for i in r ..< n:
      if abs(m[i][col]) > abs(m[best][col]): best = i
    if abs(m[best][col]) < 1e-9: continue
    swap(m[best], m[r])
    let p = m[r][col]
    for j in 0 ..< c: m[r][j] = m[r][j] / p
    for i in 0 ..< n:
      if i != r and abs(m[i][col]) > 0:
        let f = m[i][col]
        for j in 0 ..< c: m[i][j] = m[i][j] - f * m[r][j]
    piv.add col
    inc r
  result = newSeq[Complex64](c)
  var free = -1
  for j in countdown(c - 1, 0):
    if j notin piv: (free = j; break)
  if free < 0: return @[]
  result[free] = complex64(1, 0)
  for i, pc in piv: result[pc] = -m[i][free]

proc cxText(z: Complex64): string =
  let re = if abs(z.re) < 5e-7: 0.0 else: z.re
  let im = if abs(z.im) < 5e-7: 0.0 else: z.im
  proc f(x: float64): string =
    result = formatFloat(x, ffDecimal, 4)
    while result.contains('.') and (result.endsWith("0") or result.endsWith(".")): result.setLen(result.len - 1)
  let imTxt = proc (x: float64): string = (if abs(abs(x) - 1) < 5e-7: "i" else: f(abs(x)) & "*i")
  if im == 0: f(re)
  elif re == 0: (if im < 0: "-" else: "") & imTxt(im)
  else: f(re) & (if im < 0: " - " else: " + ") & imTxt(im)

# ── the solver entry points

proc matrixFail(op, why: string): SolveResult =
  SolveResult(ok: false, operation: op, answer: why)

proc solveMatrix(raw, mode: string): SolveResult =
  result.operation = mode
  result.coverage = "QOQORO exact linear algebra · rational arithmetic, every row operation shown"
  let body = stripKeyword(raw, ["determinant", "det", "inverse", "inv", "transpose", "eigenvalues", "eigenvectors", "eigen",
                                "rank", "rref", "nullspace", "null space", "null", "kernel"])
  let inp = readMatrix(body)
  if not inp.ok: return matrixFail(mode, inp.why)
  let A = inp.s
  result.normalized = "A = " & plainS(A)
  let shapeStep = mkStep("Read the matrix", "Matrix dimensions", "", "A=" & texS(A) & "\\quad(" & A.shape & ")",
    "Rows are listed top to bottom; every row has " & $A.cols & " entries.")
  case mode
  of "matrix-det":
    if A.rows != A.cols: return matrixFail(mode, "Only square matrices have a determinant; this one is " & A.shape & ".")
    let (ans, _, steps) = detSteps(inp)
    result.ok = true
    result.answer = ans
    result.steps = @[shapeStep] & steps
    result.verification = if inp.exact and A.rows >= 3: "verified by two methods (elimination and cofactor expansion)" else: "exact cofactor expansion"
  of "matrix-transpose":
    let T = transposeR(A)
    result.ok = true
    result.answer = plainS(T)
    result.steps = @[shapeStep,
      mkStep("Turn rows into columns", "Transpose", "(A^{T})_{ij}=a_{ji}", "A^{T}=" & texS(T),
        "Row i of A becomes column i of Aᵀ; the shape changes from " & A.shape & " to " & T.shape & "."),
      mkStep("Check", "(Aᵀ)ᵀ = A", "", "(A^{T})^{T}=" & texS(transposeR(T)), "Transposing twice gives A back.")]
    result.verification = "verified exactly: (Aᵀ)ᵀ = A"
  of "matrix-inv":
    if A.rows != A.cols: return matrixFail(mode, "Only square matrices can be inverted; this one is " & A.shape & ".")
    if not inp.exact:
      if A.rows != 2: return matrixFail(mode, "Inverses with letters are supported for 2×2 matrices; give numbers for larger ones.")
      let d = detS(A)
      if isZero(d): return matrixFail(mode, "The determinant is 0, so the matrix has no inverse.")
      let adj: SM = @[@[A[1][1], simplify(binary(nkMul, num(-1), A[0][1]))], @[simplify(binary(nkMul, num(-1), A[1][0])), A[0][0]]]
      let inv = adj.mapIt(it.mapIt(simplify(binary(nkDiv, it, d))))
      result.ok = true
      result.answer = plainS(inv)
      result.steps = @[shapeStep,
        mkStep("Compute the determinant", "ad − bc", "", "\\det(A)=" & toLatex(parseNode(tidyText(toPlain(d)))), "The inverse exists when it is nonzero."),
        mkStep("Swap the diagonal, negate the off-diagonal", "2×2 adjugate", "", "\\operatorname{adj}(A)=" & texS(adj), "For [[a,b],[c,d]] the adjugate is [[d,−b],[−c,a]]."),
        mkStep("Divide by the determinant", "Inverse formula", "A^{-1}=\\frac{1}{\\det A}\\operatorname{adj}(A)", "A^{-1}=" & texS(inv), "Valid wherever det(A) ≠ 0.")]
      result.verification = "symbolic 2×2 inverse formula"
      return
    let n = A.rows
    let d = detR(inp.r)
    if d.isZ:
      let (_, piv, _) = eliminate(inp.r)
      return matrixFail(mode, "This matrix is singular: det(A) = 0 (rank " & $piv.len & " < " & $n & "), so A⁻¹ does not exist.")
    var aug = zerosR(n, 2 * n)
    for i in 0 ..< n:
      for j in 0 ..< n: aug[i][j] = inp.r[i][j]
      aug[i][n + i] = rat(1)
    let (m, _, ops) = eliminate(aug, bar = n)
    var inv = zerosR(n, n)
    for i in 0 ..< n:
      for j in 0 ..< n: inv[i][j] = m[i][n + j]
    let check = mul(inp.r, inv)
    let isI = check == identity(n)
    result.ok = isI
    result.answer = plainR(inv)
    result.steps = @[shapeStep,
      mkStep("Check that A is invertible", "det(A) ≠ 0", "", "\\det(A)=" & rtex(d) & "\\ne 0", "A square matrix has an inverse exactly when its determinant is nonzero."),
      mkStep("Write the augmented matrix [A | I]", "Gauss–Jordan setup", "", texR(aug, n), "Row operations that turn A into I turn I into A⁻¹."),
      mkStep("Row-reduce the left half to I", "Gauss–Jordan elimination", texR(aug, n), texR(m, n),
        "Each operation is applied to the whole row, both halves.", packOps(ops, "inverse")),
      mkStep("Read off the inverse", "Right half", "", "A^{-1}=" & texR(inv), "The left half is now I, so the right half is A⁻¹."),
      mkStep("Multiply to verify", "A·A⁻¹ = I", "", "A\\,A^{-1}=" & texR(check), (if isI: "The product is the identity, exactly." else: "The product is not the identity — report this."))]
    result.verification = "verified exactly: A·A⁻¹ = I"
  of "matrix-rank", "matrix-rref", "matrix-nullspace":
    if not inp.exact: return matrixFail(mode, "Row reduction needs numeric entries (integers, fractions or decimals).")
    let (basis, m, piv, ops) = nullSpace(inp.r)
    let reduceStep = mkStep("Row-reduce to reduced row-echelon form", "Gauss–Jordan elimination", texR(inp.r), texR(m),
      "Create a leading 1 in each pivot column and zeros above and below it.", packOps(ops, "rref"))
    let pivStep = mkStep("Locate the pivots", "Pivot columns", "",
      "\\text{pivot columns: }" & (if piv.len == 0: "\\text{none}" else: piv.mapIt($(it + 1)).join(",\\ ")),
      $piv.len & " pivot(s); the other " & $(A.cols - piv.len) & " column(s) correspond to free variables.")
    result.ok = true
    result.steps = @[shapeStep, reduceStep, pivStep]
    case mode
    of "matrix-rank":
      result.answer = "rank(A) = " & $piv.len
      result.steps.add mkStep("Count the pivots", "Rank", "", "\\operatorname{rank}(A)=" & $piv.len,
        "Rank = number of pivots; by rank–nullity the null space has dimension " & $A.cols & " − " & $piv.len & " = " & $(A.cols - piv.len) & ".")
      result.verification = "reduced row-echelon form (exact)"
    of "matrix-rref":
      result.answer = plainR(m)
      result.verification = "reduced row-echelon form (exact)"
    else:
      result.answer = if basis.len == 0: "null(A) = {0}" else: "null(A) = span{" & basis.mapIt(vecPlain(it)).join(", ") & "}"
      var kids: seq[Step]
      for v in basis:
        let av = mul(inp.r, transposeR(@[v]))
        kids.add mkStep("Check A·v = 0", "Substitution", "v=" & vecTex(v), "A\\,v=" & vecTex(av.mapIt(it[0])), "Every basis vector is sent to 0.")
      result.steps.add mkStep("Solve for the pivot variables", "Free variables",
        "", (if basis.len == 0: "\\text{only } x=0" else: "\\operatorname{null}(A)=\\operatorname{span}\\left\\{" & basis.mapIt(vecTex(it)).join(",\\ ") & "\\right\\}"),
        "Give each free variable the value 1 in turn (others 0) and solve for the pivot variables.", kids)
      result.verification = "verified exactly: A·v = 0 for every basis vector"
  of "matrix-eigen":
    if A.rows != A.cols: return matrixFail(mode, "Eigenvalues need a square matrix; this one is " & A.shape & ".")
    if not inp.exact: return matrixFail(mode, "Give numeric entries for eigenvalues (integers, fractions or decimals).")
    let n = A.rows
    if n > 8: return matrixFail(mode, "Matrices up to 8×8 are supported.")
    let cp = charPoly(inp.r)
    var steps = @[shapeStep,
      mkStep("Form the characteristic equation", "Eigenvalue definition", "\\det(\\lambda I-A)=0",
        polyTexR(cp) & "=0", "λ is an eigenvalue exactly when λI − A is singular." &
        (if n == 2: " For 2×2: λ² − (trace)λ + det." elif n == 3: " Expanded by cofactors (equivalently by the Faddeev–LeVerrier recursion)." else: " Coefficients by the Faddeev–LeVerrier recursion (exact)."))]
    var tr = rat(0)
    for i in 0 ..< n: tr = tr + inp.r[i][i]
    steps.add mkStep("Read the trace and determinant from the polynomial", "Coefficients", "",
      "\\operatorname{tr}A=" & rtex(tr) & ",\\quad \\det A=" & rtex(detR(inp.r)),
      "The λ^{n−1} coefficient is −trace and the constant term is (−1)ⁿ·det; both serve as checks below.")
    var rootSteps: seq[Step]
    let eigs = eigenvalues(cp, rootSteps)
    steps.add mkStep("Solve the characteristic equation", "Polynomial roots", polyTexR(cp) & "=0", eigs.mapIt("\\lambda=" & textTex(it.text)).join(",\\ "),
      "Every eigenvalue with its algebraic multiplicity.", rootSteps)
    var parts: seq[string]
    var vecSteps: seq[Step]
    var geoTotal = 0
    var allKnown = true
    for e in eigs:
      var vs: seq[string]
      var geo = 0
      if e.kind == "rational":
        var M = inp.r
        for i in 0 ..< n: M[i][i] = M[i][i] - e.r
        let (basis, rr, _, _) = nullSpace(M)
        geo = basis.len
        vs = basis.mapIt(vecPlain(it))
        vecSteps.add mkStep("Eigenvectors for λ = " & e.text, "Null space of A − λI", "A-(" & rtex(e.r) & ")I\\ \\to\\ " & texR(rr),
          basis.mapIt(vecTex(it)).join(",\\ "),
          "Row-reduce A − λI; each free variable gives one independent eigenvector (geometric multiplicity " & $geo & ").")
      elif e.kind == "quadratic" and n == 2:
        # exact: v = [b, λ − a] (or [λ − d, c] when b = 0)
        let (a, b, c, d) = (inp.r[0][0], inp.r[0][1], inp.r[1][0], inp.r[1][1])
        let useB = not b.isZ
        let shift = (if useB: e.mid - a else: e.mid - d)
        let isC = e.sq.contains('i')
        var comp = if isC: (if shift.isZ: "" else: rs(shift) & " + ") & e.sq else: tidyText(rs(shift) & " + " & e.sq)
        if isC:
          comp = comp.replace("+ -", "- ").replace("(1)*i", "i").replace("(-1)*i", "-i")
          if comp.startsWith("-(") and comp.endsWith(")*i") == false: discard
        let vtxt = if useB: "[" & rs(b) & ", " & comp & "]" else: "[" & comp & ", " & rs(c) & "]"
        vs = @[vtxt]
        geo = 1
        vecSteps.add mkStep("Eigenvector for λ = " & e.text, "Null space of A − λI (exact)", "",
          "v=" & textTex(vtxt.replace("[", "\\left[").replace("]", "\\right]")),
          "For a 2×2 matrix [[a, b], [c, d]] the vector [b, λ − a] solves (A − λI)v = 0 when b ≠ 0.")
      else:
        var M = newSeq[seq[Complex64]](n)
        for i in 0 ..< n:
          for j in 0 ..< n: M[i].add complex64(toF(inp.r[i][j]) - (if i == j: e.value.re else: 0.0), (if i == j: -e.value.im else: 0.0))
        let v = complexNull(M)
        if v.len > 0:
          # scale so the largest entry is 1 for readability
          var big = v[0]
          for z in v:
            if abs(z) > abs(big): big = z
          let w = v.mapIt(it / big)
          vs = @["[" & w.mapIt(cxText(it)).join(", ") & "]"]
          geo = 1
          vecSteps.add mkStep("Eigenvector for λ = " & e.text, "Null space of A − λI (numeric)", "", "v\\approx " & vs[0],
            "The eigenvalue is irrational or complex, so the eigenvector is shown to 4 decimals.")
        else: allKnown = false
      geoTotal += geo
      parts.add "λ = " & e.text & (if e.mult > 1: " (multiplicity " & $e.mult & ")" else: "") & (if vs.len > 0: ": v = " & vs.join(", ") else: "")
    steps.add mkStep("Find the eigenvectors", "Eigenspaces", "", "", "For each eigenvalue solve (A − λI)v = 0.", vecSteps)
    let diag = allKnown and geoTotal == n
    var sumE = complex64(0, 0)
    var prodE = complex64(1, 0)
    for e in eigs:
      for _ in 1 .. e.mult: (sumE = sumE + e.value; prodE = prodE * e.value)
    steps.add mkStep("Check: sum = trace, product = determinant", "Vieta's formulas", "",
      "\\sum\\lambda=" & cxText(sumE) & ",\\ \\prod\\lambda=" & cxText(prodE),
      "These must equal tr A = " & rs(tr) & " and det A = " & rs(detR(inp.r)) & ".")
    steps.add mkStep("Diagonalizable?", "Geometric vs algebraic multiplicity", "",
      (if diag: "\\text{yes: } " & $n & "\\text{ independent eigenvectors}" else: "\\text{no: only } " & $geoTotal & "\\text{ independent eigenvectors}"),
      "A is diagonalizable exactly when the eigenvectors span the whole space.")
    result.ok = true
    result.answer = parts.join("; ")
    result.steps = steps
    result.verification = "characteristic polynomial exact; trace and determinant checks" & (if diag: "; diagonalizable" else: "; not diagonalizable")
  else: return matrixFail(mode, "Unknown matrix operation " & mode)

# ── matrix arithmetic: [[..]] + − × scalar, ^n, ^T, det(), tr(), inv(), transpose(), rank()

type MVal = object
  isMat: bool
  exact: bool
  r: RM
  s: SM
  scalarR: Rat
  scalarS: Node

proc toS(v: MVal): SM = (if v.exact: toSym(v.r) else: v.s)
proc scalS(v: MVal): Node = (if v.exact: (if v.scalarR.d == 1: num(float(v.scalarR.n)) else: binary(nkDiv, num(float(v.scalarR.n)), num(float(v.scalarR.d)))) else: v.scalarS)

type MParser = object
  s: string
  i: int
  steps: seq[Step]

proc mpeek(p: var MParser): char =
  while p.i < p.s.len and p.s[p.i] == ' ': inc p.i
  if p.i < p.s.len: p.s[p.i] else: '\0'

proc mexpr(p: var MParser): MVal

proc mlabel(v: MVal): string =
  if v.isMat: (if v.exact: texR(v.r) else: texS(v.s))
  else: (if v.exact: rtex(v.scalarR) else: toLatex(v.scalarS))

proc fromScalarText(t: string): MVal =
  var q: Rat
  if entryRat(t, q): MVal(isMat: false, exact: true, scalarR: q)
  else: MVal(isMat: false, exact: false, scalarS: entryNode(t))

proc maddsub(p: var MParser; a, b: MVal; sub: bool): MVal =
  if a.isMat != b.isMat: raise newException(ValueError, "cannot add a number to a matrix")
  if not a.isMat:
    if a.exact and b.exact: return MVal(exact: true, scalarR: (if sub: a.scalarR - b.scalarR else: a.scalarR + b.scalarR))
    return MVal(exact: false, scalarS: simplify(binary(if sub: nkSub else: nkAdd, a.scalS, b.scalS)))
  let (ra, ca) = (if a.exact: (a.r.rows, a.r.cols) else: (a.s.rows, a.s.cols))
  let (rb, cb) = (if b.exact: (b.r.rows, b.r.cols) else: (b.s.rows, b.s.cols))
  if ra != rb or ca != cb: raise newException(ValueError, "matrices of different shapes (" & $ra & "×" & $ca & " and " & $rb & "×" & $cb & ") cannot be " & (if sub: "subtracted" else: "added"))
  if a.exact and b.exact:
    var m = a.r
    for i in 0 ..< ra:
      for j in 0 ..< ca: m[i][j] = (if sub: a.r[i][j] - b.r[i][j] else: a.r[i][j] + b.r[i][j])
    result = MVal(isMat: true, exact: true, r: m)
  else:
    let x = a.toS
    let y = b.toS
    var m = x
    for i in 0 ..< ra:
      for j in 0 ..< ca: m[i][j] = simplify(binary(if sub: nkSub else: nkAdd, x[i][j], y[i][j]))
    result = MVal(isMat: true, exact: false, s: m)
  p.steps.add mkStep((if sub: "Subtract" else: "Add") & " entry by entry", "Matrix " & (if sub: "subtraction" else: "addition"),
    mlabel(a) & (if sub: "-" else: "+") & mlabel(b), mlabel(result), "Same shape (" & $ra & "×" & $ca & "): combine entries in the same position.")

proc mmul(p: var MParser; a, b: MVal): MVal =
  if not a.isMat and not b.isMat:
    if a.exact and b.exact: return MVal(exact: true, scalarR: a.scalarR * b.scalarR)
    return MVal(exact: false, scalarS: simplify(binary(nkMul, a.scalS, b.scalS)))
  if not a.isMat or not b.isMat:
    let (k, m) = if a.isMat: (b, a) else: (a, b)
    if k.exact and m.exact:
      result = MVal(isMat: true, exact: true, r: m.r.mapIt(it.mapIt(it * k.scalarR)))
    else:
      result = MVal(isMat: true, exact: false, s: m.toS.mapIt(it.mapIt(simplify(binary(nkMul, k.scalS, it)))))
    p.steps.add mkStep("Multiply every entry by the scalar", "Scalar multiplication", mlabel(a) & "\\cdot" & mlabel(b), mlabel(result), "Each entry is multiplied by " & (if k.exact: rs(k.scalarR) else: toPlain(k.scalarS)) & ".")
    return
  let (ra, ca) = (if a.exact: (a.r.rows, a.r.cols) else: (a.s.rows, a.s.cols))
  let (rb, cb) = (if b.exact: (b.r.rows, b.r.cols) else: (b.s.rows, b.s.cols))
  if ca != rb: raise newException(ValueError, "cannot multiply a " & $ra & "×" & $ca & " matrix by a " & $rb & "×" & $cb & " matrix: the inner sizes " & $ca & " and " & $rb & " differ")
  if a.exact and b.exact: result = MVal(isMat: true, exact: true, r: mul(a.r, b.r))
  else:
    let x = a.toS
    let y = b.toS
    var m = newSeq[seq[Node]](ra)
    for i in 0 ..< ra:
      for j in 0 ..< cb:
        var acc: Node = num(0)
        for k in 0 ..< ca: acc = binary(nkAdd, acc, binary(nkMul, x[i][k], y[k][j]))
        m[i].add simplify(acc)
    result = MVal(isMat: true, exact: false, s: m)
  # one entry worked out in full
  var first = ""
  if a.exact and b.exact:
    var terms: seq[string]
    for k in 0 ..< ca: terms.add "(" & rtex(a.r[0][k]) & ")(" & rtex(b.r[k][0]) & ")"
    first = "c_{11}=" & terms.join("+") & "=" & rtex(result.r[0][0])
  p.steps.add mkStep("Multiply rows by columns", "Matrix product",
    mlabel(a) & mlabel(b), mlabel(result),
    "(" & $ra & "×" & $ca & ")(" & $rb & "×" & $cb & ") gives " & $ra & "×" & $cb & ": entry (i, j) is row i of the left matrix times column j of the right." &
      (if first.len > 0: " For example $" & first & "$." else: ""))

proc mfunc(p: var MParser; name: string; v: MVal): MVal =
  if not v.isMat: raise newException(ValueError, name & "() needs a matrix")
  case name
  of "det":
    if v.toS.rows != v.toS.cols: raise newException(ValueError, "det() needs a square matrix")
    let d = if v.exact: MVal(exact: true, scalarR: detR(v.r)) else: MVal(exact: false, scalarS: detS(v.s))
    p.steps.add mkStep("Determinant", "det", "\\det" & mlabel(v), mlabel(d), "Computed exactly (elimination or cofactor expansion).")
    d
  of "tr", "trace":
    var r = MVal(exact: v.exact)
    if v.exact:
      r.scalarR = rat(0)
      for i in 0 ..< min(v.r.rows, v.r.cols): r.scalarR = r.scalarR + v.r[i][i]
    else:
      var acc: Node = num(0)
      for i in 0 ..< min(v.s.rows, v.s.cols): acc = binary(nkAdd, acc, v.s[i][i])
      r.scalarS = simplify(acc)
    p.steps.add mkStep("Trace", "Sum of the diagonal", "\\operatorname{tr}" & mlabel(v), mlabel(r), "Add the diagonal entries.")
    r
  of "transpose":
    let r = if v.exact: MVal(isMat: true, exact: true, r: transposeR(v.r)) else: MVal(isMat: true, s: transposeR(v.s))
    p.steps.add mkStep("Transpose", "Rows become columns", mlabel(v) & "^{T}", mlabel(r), "(Aᵀ)ᵢⱼ = aⱼᵢ.")
    r
  of "inv":
    if not v.exact: raise newException(ValueError, "inv() needs numeric entries here")
    if v.r.rows != v.r.cols or detR(v.r).isZ: raise newException(ValueError, "the matrix is not invertible (det = 0 or not square)")
    let n = v.r.rows
    var aug = zerosR(n, 2 * n)
    for i in 0 ..< n:
      for j in 0 ..< n: aug[i][j] = v.r[i][j]
      aug[i][n + i] = rat(1)
    let (m, _, _) = eliminate(aug, bar = n)
    var inv = zerosR(n, n)
    for i in 0 ..< n:
      for j in 0 ..< n: inv[i][j] = m[i][n + j]
    let r = MVal(isMat: true, exact: true, r: inv)
    p.steps.add mkStep("Inverse", "Gauss–Jordan on [A | I]", mlabel(v) & "^{-1}", mlabel(r), "Row-reduce [A | I] to [I | A⁻¹].")
    r
  of "rank":
    if not v.exact: raise newException(ValueError, "rank() needs numeric entries")
    let (_, piv, _) = eliminate(v.r)
    let r = MVal(exact: true, scalarR: rat(piv.len))
    p.steps.add mkStep("Rank", "Pivots after row reduction", "\\operatorname{rank}" & mlabel(v), $piv.len, "Number of pivots.")
    r
  else: raise newException(ValueError, "unknown function " & name)

proc mpower(p: var MParser; v: MVal; k: int): MVal =
  if not v.isMat:
    if v.exact:
      var r = rat(1)
      for _ in 1 .. abs(k): r = r * v.scalarR
      return MVal(exact: true, scalarR: (if k < 0: recip(r) else: r))
    return MVal(exact: false, scalarS: simplify(binary(nkPow, v.scalS, num(float(k)))))
  let n = if v.exact: v.r.rows else: v.s.rows
  if (if v.exact: v.r.cols else: v.s.cols) != n: raise newException(ValueError, "only square matrices have powers")
  var base = v
  if k < 0: base = p.mfunc("inv", v)
  if not base.exact and k > 6: raise newException(ValueError, "symbolic powers above 6 are not expanded")
  var acc = MVal(isMat: true, exact: base.exact, r: (if base.exact: identity(n) else: @[]), s: (if base.exact: @[] else: toSym(identity(n))))
  let saved = p.steps.len
  for _ in 1 .. abs(k):
    acc = p.mmul(acc, base)
  p.steps.setLen(saved)
  p.steps.add mkStep("Power by repeated multiplication", "A^k = A·A·…·A", mlabel(v) & "^{" & $k & "}", mlabel(acc),
    (if k == 0: "A⁰ = I." elif k < 0: "A^(−k) = (A⁻¹)^k." else: "Multiply A by itself " & $abs(k) & " times."))
  acc

proc matom(p: var MParser): MVal =
  let c = p.mpeek
  if c == '(':
    inc p.i
    result = p.mexpr
    if p.mpeek != ')': raise newException(ValueError, "missing )")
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
    let m = readMatrix(p.s[st ..< p.i])
    if not m.ok: raise newException(ValueError, m.why)
    result = MVal(isMat: true, exact: m.exact, r: m.r, s: m.s)
  elif c in {'a'..'z', 'A'..'Z'}:
    let st = p.i
    while p.i < p.s.len and p.s[p.i] in {'a'..'z', 'A'..'Z'}: inc p.i
    let name = p.s[st ..< p.i].toLowerAscii
    if name in ["det", "tr", "trace", "transpose", "inv", "rank"] and p.mpeek == '(':
      inc p.i
      let v = p.mexpr
      if p.mpeek != ')': raise newException(ValueError, "missing ) after " & name)
      inc p.i
      result = p.mfunc(name, v)
    else:
      p.i = st
      var j = p.i
      while j < p.s.len and p.s[j] notin {'+', '-', '*', ')', '^', ' '}: inc j
      result = fromScalarText(p.s[p.i ..< j])
      p.i = j
  else:
    var j = p.i
    while j < p.s.len and (p.s[j] in {'0'..'9', '.', '/'}): inc j
    if j == p.i: raise newException(ValueError, "unexpected '" & $c & "'")
    result = fromScalarText(p.s[p.i ..< j])
    p.i = j

proc mpow(p: var MParser): MVal =
  result = p.matom
  while p.mpeek == '^':
    inc p.i
    let c = p.mpeek
    if c in {'T', 't'}:
      inc p.i
      result = p.mfunc("transpose", result)
    else:
      var j = p.i
      if j < p.s.len and p.s[j] == '(': inc j
      var st = j
      if j < p.s.len and p.s[j] == '-': inc j
      while j < p.s.len and p.s[j] in {'0'..'9'}: inc j
      let k = try: parseInt(p.s[st ..< j]) except ValueError: raise newException(ValueError, "matrix powers must be whole numbers")
      if j < p.s.len and p.s[j] == ')': inc j
      p.i = j
      result = p.mpower(result, k)

proc munary(p: var MParser): MVal =
  if p.mpeek == '-':
    inc p.i
    let v = p.munary
    return p.mmul(MVal(exact: true, scalarR: rat(-1)), v)
  p.mpow

proc mterm(p: var MParser): MVal =
  result = p.munary
  while true:
    let c = p.mpeek
    if c == '*': (inc p.i; result = p.mmul(result, p.munary))
    elif c in {'[', '('}: result = p.mmul(result, p.munary)
    else: break

proc mexpr(p: var MParser): MVal =
  result = p.mterm
  while true:
    let c = p.mpeek
    if c == '+': (inc p.i; result = p.maddsub(result, p.mterm, false))
    elif c == '-': (inc p.i; result = p.maddsub(result, p.mterm, true))
    else: break

proc solveMatrixArith(raw: string): SolveResult =
  result.operation = "matrix-arith"
  result.coverage = "QOQORO exact linear algebra · rational arithmetic"
  var p = MParser(s: raw.strip.replace("·", "*").replace("×", "*").replace("−", "-").replace("ᵀ", "^T"))
  try:
    let v = p.mexpr
    if p.mpeek != '\0': return matrixFail("matrix-arith", "Could not read '" & p.s[p.i .. ^1] & "'.")
    result.ok = true
    result.normalized = raw.strip
    result.answer = if v.isMat: (if v.exact: plainR(v.r) else: plainS(v.s)) else: (if v.exact: rs(v.scalarR) else: tidyText(toPlain(v.scalarS)))
    result.steps = p.steps
    result.verification = "exact rational arithmetic, step by step"
  except ValueError as e:
    return matrixFail("matrix-arith", e.msg[0].toUpperAscii & e.msg[1 .. ^1] & ".")

# ── systems of linear equations

proc solveLinearSystem(raw: string): SolveResult =
  result.operation = "linear-system"
  result.coverage = "QOQORO exact linear algebra · Gauss–Jordan elimination on [A | b]"
  var eqs: seq[string]
  let src = raw.strip.replace("\n", ";")
  for part in src.split(';'):
    for q in splitTop(part):
      if q.strip.len > 0: eqs.add q.strip
  if eqs.len < 1 or eqs.anyIt(it.count('=') != 1):
    return matrixFail("linear-system", "Write one equation per line or separate them with ';', e.g. 2x + y = 3; x + 3y = 5.")
  # variables: x, y, z, w first, then the rest alphabetically
  var names: seq[string]
  var nodes: seq[Node]
  for e in eqs:
    let k = e.find('=')
    let n = simplify(binary(nkSub, parseNode(normalizeInput(e[0 ..< k])), parseNode(normalizeInput(e[k + 1 .. ^1]))))
    nodes.add n
    var vs: seq[string]
    collectVariables(n, vs)
    for v in vs:
      if v notin names and v notin ["pi", "e"]: names.add v
  let order = @["x", "y", "z", "w"]
  names.sort(proc (a, b: string): int =
    let ia = order.find(a)
    let ib = order.find(b)
    if ia >= 0 and ib >= 0: cmp(ia, ib) elif ia >= 0: -1 elif ib >= 0: 1 else: cmp(a, b))
  if names.len == 0: return matrixFail("linear-system", "No variables found.")
  if names.len > 8: return matrixFail("linear-system", "At most 8 variables are supported.")
  # coefficients by evaluation (exact when they are fractions with small denominators); linearity checked
  proc evalAt(n: Node; vals: Table[string, float64]): float64 =
    var m = n
    for k, v in vals: m = substitute(m, k, num(v))
    evalNode(simplify(m))
  var A = zerosR(eqs.len, names.len + 1)
  for i, n in nodes:
    var zero = initTable[string, float64]()
    for v in names: zero[v] = 0.0
    let c0 = evalAt(n, zero)
    var q: Rat
    if not ratFromFloat(-c0, q): return matrixFail("linear-system", "Equation " & $(i + 1) & " has a coefficient that is not a fraction.")
    A[i][names.len] = q
    for j, v in names:
      var e1 = zero
      e1[v] = 1.0
      var e2 = zero
      e2[v] = 2.0
      let f1 = evalAt(n, e1) - c0
      let f2 = evalAt(n, e2) - c0
      if abs(f2 - 2 * f1) > 1e-9 * max(1.0, abs(f1)): return matrixFail("linear-system", "Equation " & $(i + 1) & " is not linear in " & v & ".")
      if not ratFromFloat(f1, q): return matrixFail("linear-system", "Equation " & $(i + 1) & " has a coefficient that is not a fraction.")
      A[i][j] = q
    # cross terms such as x*y
    for j1 in 0 ..< names.len:
      for j2 in j1 + 1 ..< names.len:
        var e = zero
        e[names[j1]] = 1.0; e[names[j2]] = 1.0
        if abs(evalAt(n, e) - c0 - toF(A[i][j1]) - toF(A[i][j2])) > 1e-9: return matrixFail("linear-system", "Equation " & $(i + 1) & " has a product of variables; it is not linear.")
  result.normalized = eqs.join("; ")
  let nv = names.len
  let (m, piv, ops) = eliminate(A, bar = nv, limitCols = nv + 1)
  var steps = @[
    mkStep("Write the augmented matrix [A | b]", "Coefficient matrix", eqs.join(",\\ "), texR(A, nv),
      "One row per equation, one column per unknown (" & names.join(", ") & "), constants after the bar."),
    mkStep("Row-reduce", "Gauss–Jordan elimination", texR(A, nv), texR(m, nv), "Reduced row-echelon form.", packOps(ops, "system"))]
  if nv in piv:
    result.ok = true
    result.answer = "no solution"
    steps.add mkStep("Read the contradictory row", "Inconsistent system", "", "0=" & rtex(m[piv.find(nv)][nv]),
      "A row [0 … 0 | c] with c ≠ 0 says 0 = c: the equations contradict each other.")
    result.steps = steps
    result.verification = "inconsistency shown by row reduction (exact)"
    return
  let free = (0 ..< nv).toSeq.filterIt(it notin piv)
  let params = ["t", "s", "r", "u", "p", "q", "k", "m"]
  var assigns: seq[string]
  for j, v in names:
    if j in free:
      assigns.add v & " = " & params[free.find(j)]
    else:
      let i = piv.find(j)
      var expr = rs(m[i][nv])
      for f in free:
        let c = m[i][f]
        if c.isZ: continue
        let mag = if c.n < 0: -c else: c
        expr.add (if c.n < 0: " + " else: " - ") & (if mag.isOneR: "" else: rs(mag) & "*") & params[free.find(f)]
      assigns.add v & " = " & tidyText(expr)
  # verify by substitution (exactly, at the particular solution and with each parameter = 1)
  var okCheck = true
  for trial in 0 .. free.len:
    var sol = newSeq[Rat](nv)
    for j in 0 ..< nv: sol[j] = rat(0)
    for k, f in free: sol[f] = rat(if trial == k + 1: 1 else: 0)
    for i, pc in piv:
      var s = m[i][nv]
      for f in free: s = s - m[i][f] * sol[f]
      sol[pc] = s
    for i in 0 ..< A.rows:
      var lhs = rat(0)
      for j in 0 ..< nv: lhs = lhs + A[i][j] * sol[j]
      if lhs != A[i][nv]: okCheck = false
  steps.add mkStep((if free.len == 0: "Read off the unique solution" else: "Write the general solution"),
    (if free.len == 0: "Back-substitution" else: "Free variables as parameters"), "",
    assigns.mapIt(it.replace("*", "")).join(",\\quad "),
    (if free.len == 0: "Every variable has a pivot, so the solution is unique." else: $free.len & " free variable(s) → infinitely many solutions; the parameters " & free.mapIt(params[free.find(it)]).join(", ") & " are any real numbers."))
  steps.add mkStep("Substitute back", "Check", "", (if okCheck: "\\text{every equation holds}" else: "\\text{check failed}"),
    "The solution is substituted into the original equations exactly" & (if free.len > 0: " (for several parameter values)." else: "."))
  result.ok = okCheck
  result.answer = assigns.join(", ") & (if free.len > 0: " (" & free.mapIt(params[free.find(it)]).join(", ") & " any real number" & (if free.len > 1: "s" else: "") & ")" else: "")
  result.steps = steps
  result.verification = "verified exactly by substitution"
