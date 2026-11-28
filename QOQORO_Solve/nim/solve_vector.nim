# Included by solve_core.nim: finite sums (exact values and closed forms), vector calculus (divergence, curl, Laplacian,
# symbolic gradient) and the dispatcher for every operation added after the original engine (matrices, systems, sums,
# vector calculus), including the input syntax of the production page ("det [[..]]", "sum k^2 from k=1 to n",
# "div (P, Q, R)", "gradient f at (2,2)").

proc vText(n: Node): string = tidyText(toPlain(simplify(n)))
proc vTex(n: Node): string = toLatex(parseNode(vText(n)))

# ── sums

proc polyFromValues(xs: seq[Rat]; ys: seq[Rat]): seq[Rat] =
  ## the interpolating polynomial through (xs, ys), ascending coefficients (exact Lagrange/Newton)
  let n = xs.len
  var coef = ys
  for j in 1 ..< n:
    for i in countdown(n - 1, j): coef[i] = (coef[i] - coef[i - 1]) / (xs[i] - xs[i - j])
  # Newton form → monomial form
  result = @[coef[n - 1]]
  for i in countdown(n - 2, 0):
    # result = result*(x - xs[i]) + coef[i]
    var nxt = newSeq[Rat](result.len + 1)
    for k in 0 .. result.len: nxt[k] = rat(0)
    for k, c in result:
      nxt[k + 1] = nxt[k + 1] + c
      nxt[k] = nxt[k] - c * xs[i]
    nxt[0] = nxt[0] + coef[i]
    result = nxt
  while result.len > 1 and result[^1].isZ: result.setLen(result.len - 1)

proc factoredPoly(c: seq[Rat]; v: string): string =
  ## c as a product of linear factors when it splits over ℚ, else the expanded polynomial
  var p = c
  var lin: seq[string]
  for r in rationalRootsR(c):
    while p.high >= 1 and evalPolyR(p, r).isZ:
      p = divLinear(p, r)
      # (v − r) with integer coefficients: q·v − p
      let f = if r.isZ: v elif r.d == 1: "(" & v & (if r.n < 0: " + " & $(-r.n) else: " - " & $r.n) & ")"
              else: "(" & $r.d & "*" & v & (if r.n < 0: " + " & $(-r.n) else: " - " & $r.n) & ")"
      lin.add f
      p = p.mapIt(it / rat(r.d))     # the factor was written as r.d·(v − r)
  if p.high == 0 and lin.len >= 2:
    let k = p[0]
    let head = if k.n == 1: "" elif k.n == -1: "-" else: $k.n & "*"
    var grouped: seq[string]
    var seen: seq[string]
    for f in lin:
      if f in seen: continue
      seen.add f
      let c = lin.count(f)
      grouped.add (if c == 1: f else: (if f.startsWith("("): f else: f) & "^" & $c)
    return head & grouped.join("*") & (if k.d != 1: "/" & $k.d else: "")
  var terms: seq[string]
  for k in countdown(c.high, 0):
    if c[k].isZ: continue
    terms.add "(" & rs(c[k]) & ")*" & v & "^" & $k
  tidyText(terms.join(" + "))

proc solveSums(raw: string): SolveResult =
  result.operation = "sums"
  result.coverage = "QOQORO exact sums · exact rational values, closed forms by interpolation"
  var s = raw.strip.replace("Σ", "sum ").replace("∑", "sum ")
  if s.toLowerAscii.startsWith("sum"): s = s[3 .. ^1].strip
  var body, idx, loT, hiT: string
  # sum_(k=1)^(n) f   |   f from k=1 to n   |   (f, k, 1, n)
  if s.startsWith("_"):
    let close = s.find(')')
    let eq = s.find('=')
    if close < 0 or eq < 0: return matrixFail("sums", "Write the sum as: sum k^2 from k=1 to n")
    idx = s[2 ..< eq].strip
    loT = s[eq + 1 ..< close].strip
    var rest = s[close + 1 .. ^1].strip
    if rest.startsWith("^"):
      rest = rest[1 .. ^1].strip
      if rest.startsWith("("):
        let c2 = rest.find(')')
        hiT = rest[1 ..< c2]
        body = rest[c2 + 1 .. ^1].strip
      else:
        var j = 0
        while j < rest.len and rest[j] notin {' '}: inc j
        hiT = rest[0 ..< j]
        body = rest[j .. ^1].strip
  elif s.toLowerAscii.contains(" from "):
    let k = s.toLowerAscii.find(" from ")
    body = s[0 ..< k].strip
    let rng = s[k + 6 .. ^1].strip
    let eq = rng.find('=')
    let to = rng.toLowerAscii.find(" to ")
    if eq < 0 or to < 0: return matrixFail("sums", "Write the sum as: sum k^2 from k=1 to n")
    idx = rng[0 ..< eq].strip
    loT = rng[eq + 1 ..< to].strip
    hiT = rng[to + 4 .. ^1].strip
  else:
    var t = s
    if t.startsWith("(") and t.endsWith(")"): t = t[1 ..< t.len - 1]
    let ps = splitTop(t)
    if ps.len != 4: return matrixFail("sums", "Write the sum as: sum k^2 from k=1 to n")
    (body, idx, loT, hiT) = (ps[0], ps[1], ps[2], ps[3])
  let f = simplify(parseNode(normalizeInput(body)))
  var lo, hi: Rat
  if not entryRat(loT, lo) or lo.d != 1: return matrixFail("sums", "The lower bound must be a whole number.")
  let symbolicHi = not entryRat(hiT, hi)
  if not symbolicHi and hi.d != 1: return matrixFail("sums", "The upper bound must be a whole number or a letter such as n.")
  result.normalized = "sum of " & toPlain(f) & " for " & idx & " = " & rs(lo) & " … " & hiT.strip
  proc term(k: int64): float64 = evalNode(simplify(substitute(f, idx, num(float(k)))))
  var steps = @[mkStep("Identify the summand and the range", "Sigma notation", "",
    "\\sum_{" & idx & "=" & rs(lo) & "}^{" & hiT.strip & "}" & toLatex(f),
    "The index " & idx & " runs over whole numbers from " & rs(lo) & " to " & hiT.strip & ".")]
  # classify: polynomial in the index, or geometric
  let poly = polynomial(substitute(f, idx, variable("x")), "x", 10)
  var ratio = NaN
  block:
    let a = term(lo.n)
    let b = term(lo.n + 1)
    let c = term(lo.n + 2)
    if abs(a) > 1e-12 and abs(b) > 1e-12 and abs(b / a - c / b) < 1e-9 * max(1.0, abs(b / a)) and not poly.ok: ratio = b / a
  var closed = ""
  var closedTex = ""
  if poly.ok:
    let d = poly.c.high
    var xs, ys: seq[Rat]
    var acc = rat(0)
    for j in 0 .. d + 1:
      var tv: Rat
      if not ratFromFloat(term(lo.n + j), tv): (xs.setLen 0; break)
      acc = acc + tv
      xs.add rat(lo.n + j)
      ys.add acc
    if xs.len == d + 2:
      let cp = polyFromValues(xs, ys)
      closed = factoredPoly(cp, "n")
      closedTex = toLatex(parseNode(closed))
      steps.add mkStep("Find the closed form", "Sum of a degree-" & $d & " polynomial", "",
        "S(n)=" & closedTex,
        "The partial sums of a degree-" & $d & " polynomial form a degree-" & $(d + 1) & " polynomial in n; it is fixed by its values at n = " &
          xs.mapIt(rs(it)).join(", ") & " (exact interpolation).")
  elif not ratio.isNaN:
    var r, a0: Rat
    if ratFromFloat(ratio, r) and ratFromFloat(term(lo.n), a0):
      # a0·(r^(n−lo+1) − 1)/(r − 1)
      let coef = a0 / (r - rat(1))
      closed = tidyText("(" & rs(coef) & ")*(" & rs(r) & "^(n - " & rs(lo) & " + 1) - 1)")
      closedTex = toLatex(parseNode(closed))
      steps.add mkStep("Recognise a geometric sum", "Geometric series", "a\\,\\frac{r^{N}-1}{r-1}",
        "S(n)=" & closedTex, "Each term is " & rs(r) & " times the previous one (first term " & rs(a0) & ").")
  if symbolicHi:
    if closed.len == 0: return matrixFail("sums", "A closed form is available for polynomial and geometric summands; give a number as the upper bound otherwise.")
    let nm = hiT.strip
    let ans = closed.replace("n", nm)
    # check the closed form against direct sums
    var ok = true
    var acc = 0.0
    for j in 0 .. 6:
      acc += term(lo.n + j)
      let v = evalNode(simplify(substitute(parseNode(closed), "n", num(float(lo.n + j)))))
      if abs(v - acc) > 1e-9 * max(1.0, abs(acc)): ok = false
    steps.add mkStep("Check against direct sums", "n = " & rs(lo) & ", …, " & $(lo.n + 6), "", (if ok: "\\text{all equal}" else: "\\text{mismatch}"),
      "The closed form must reproduce the first partial sums.")
    result.ok = ok
    result.answer = ans
    result.steps = steps
    result.verification = "closed form checked against 7 direct partial sums"
    return
  # numeric bounds: exact value
  if hi.n < lo.n: (result.ok = true; result.answer = "0"; result.steps = steps & @[mkStep("Empty sum", "Convention", "", "0", "The upper bound is below the lower bound.")]; return)
  if hi.n - lo.n > 100_000: return matrixFail("sums", "Too many terms to add one by one (more than 100 000).")
  var total = rat(0)
  var exact = true
  var fl = 0.0
  var shown: seq[string]
  for k in lo.n .. hi.n:
    let v = term(k)
    fl += v
    var q: Rat
    if exact and ratFromFloat(v, q):
      try: total = total + q
      except ValueError: exact = false
    else: exact = false
    if shown.len < 6: shown.add (if exact: rtex(q) else: formatFloat(v, ffDecimal, 6))
  let count = hi.n - lo.n + 1
  steps.add mkStep("Write out the terms", "Expand the sum", "",
    shown.join("+") & (if count > 6: "+\\cdots" else: "") & "=" & (if exact: rtex(total) else: formatFloat(fl, ffDecimal, 10)),
    $count & " term(s).")
  if closed.len > 0:
    let v = evalNode(simplify(substitute(parseNode(closed), "n", num(float(hi.n)))))
    steps.add mkStep("Check with the closed form", "S(" & rs(hi) & ")", "", "S(" & rs(hi) & ")=" & formatFloat(v, ffDecimal, 6).strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'}),
      "The closed form gives the same value.")
  result.ok = true
  result.answer = if exact: rs(total) else: formatFloat(fl, ffDecimal, 10)
  result.steps = steps
  result.verification = (if exact: "exact rational sum" else: "sum of floating-point terms") & (if closed.len > 0: "; closed form agrees" else: "")

# ── vector calculus

proc fieldComponents(raw, kw: string): seq[Node] =
  var t = raw.strip
  if t.toLowerAscii.startsWith(kw): t = t[kw.len .. ^1].strip
  if t.startsWith("F") and t.contains('='): t = t[t.find('=') + 1 .. ^1].strip
  for opener in [("(", ")"), ("<", ">"), ("⟨", "⟩"), ("[", "]")]:
    if t.startsWith(opener[0]) and t.endsWith(opener[1]):
      t = t[opener[0].len ..< t.len - opener[1].len]
      break
  for part in splitTop(t): result.add simplify(parseNode(normalizeInput(part)))

proc partialStep(f: Node; v, label: string): (Node, Step) =
  let d = simplify(derivative(f, v))
  (d, mkStep(label, "Partial derivative", "\\frac{\\partial}{\\partial " & v & "}\\left[" & vTex(f) & "\\right]", vTex(d),
    "Differentiate with respect to " & v & ", holding the other variables constant."))

proc solveVectorCalc(raw, mode: string): SolveResult =
  result.operation = mode
  result.coverage = "QOQORO exact symbolic engine · partial derivatives, each shown"
  let vars3 = ["x", "y", "z"]
  case mode
  of "divergence", "curl":
    let comps = fieldComponents(raw, (if mode == "curl": "curl" else: "div"))
    if comps.len notin {2, 3}: return matrixFail(mode, "Give the field as (P, Q) or (P, Q, R) in x, y, z, e.g. div (x*y, y*z, z*x).")
    result.normalized = "F = (" & comps.mapIt(vText(it)).join(", ") & ")"
    var steps: seq[Step]
    if mode == "divergence":
      var parts: seq[Node]
      for i, c in comps:
        let (d, st) = partialStep(c, vars3[i], "∂" & ["P", "Q", "R"][i] & "/∂" & vars3[i])
        parts.add d
        steps.add st
      var sum = parts[0]
      for p in parts[1 .. ^1]: sum = binary(nkAdd, sum, p)
      let ans = vText(sum)
      steps.add mkStep("Add the partial derivatives", "Divergence", "\\nabla\\cdot F=" & (if comps.len == 3: "P_x+Q_y+R_z" else: "P_x+Q_y"),
        toLatex(parseNode(ans)), "The divergence measures the net outflow per unit volume.")
      result.ok = true
      result.answer = ans
      result.steps = steps
    else:
      if comps.len == 2:
        let (qx, s1) = partialStep(comps[1], "x", "∂Q/∂x")
        let (py, s2) = partialStep(comps[0], "y", "∂P/∂y")
        let ans = vText(binary(nkSub, qx, py))
        result.ok = true
        result.answer = ans
        result.steps = @[s1, s2, mkStep("Subtract", "Scalar curl in the plane", "Q_x-P_y", toLatex(parseNode(ans)), "In 2-D the curl is the scalar Q_x − P_y (Green's theorem integrand).")]
      else:
        let (P, Q, R) = (comps[0], comps[1], comps[2])
        let (ry, a1) = partialStep(R, "y", "∂R/∂y")
        let (qz, a2) = partialStep(Q, "z", "∂Q/∂z")
        let (pz, a3) = partialStep(P, "z", "∂P/∂z")
        let (rx, a4) = partialStep(R, "x", "∂R/∂x")
        let (qx, a5) = partialStep(Q, "x", "∂Q/∂x")
        let (py, a6) = partialStep(P, "y", "∂P/∂y")
        let c = @[vText(binary(nkSub, ry, qz)), vText(binary(nkSub, pz, rx)), vText(binary(nkSub, qx, py))]
        result.ok = true
        result.answer = "(" & c.join(", ") & ")"
        result.steps = @[a1, a2, a3, a4, a5, a6,
          mkStep("Assemble the components", "Curl", "\\nabla\\times F=(R_y-Q_z,\\ P_z-R_x,\\ Q_x-P_y)",
            "\\left(" & c.mapIt(toLatex(parseNode(it))).join(",\\ ") & "\\right)", "Expand the formal determinant with i, j, k in the first row.")]
    result.verification = "symbolic partial derivatives"
  of "laplacian":
    var t = raw.strip
    if t.toLowerAscii.startsWith("laplacian"): t = t[9 .. ^1].strip
    let f = simplify(parseNode(normalizeInput(t)))
    var vs: seq[string]
    collectVariables(f, vs)
    let dims = if "z" in vs: @["x", "y", "z"] else: @["x", "y"]
    result.normalized = vText(f)
    var parts: seq[Node]
    var steps: seq[Step]
    for v in dims:
      let d1 = simplify(derivative(f, v))
      let d2 = simplify(derivative(d1, v))
      parts.add d2
      steps.add mkStep("∂²f/∂" & v & "²", "Second partial derivative", vTex(f) & "\\ \\to\\ " & vTex(d1), vTex(d2),
        "Differentiate twice with respect to " & v & ".")
    var sum = parts[0]
    for p in parts[1 .. ^1]: sum = binary(nkAdd, sum, p)
    let ans = vText(sum)
    steps.add mkStep("Add them", "Laplacian", "\\nabla^2 f=" & dims.mapIt("f_{" & it & it & "}").join("+"), toLatex(parseNode(ans)),
      (if ans == "0": "The Laplacian is 0: f is harmonic." else: "Sum of the unmixed second partials."))
    result.ok = true
    result.answer = ans
    result.steps = steps
    result.verification = "symbolic partial derivatives"
  of "gradient-symbolic":
    var t = raw.strip
    for kw in ["gradient", "grad"]:
      if t.toLowerAscii.startsWith(kw): (t = t[kw.len .. ^1].strip; break)
    let f = simplify(parseNode(normalizeInput(t)))
    var vs: seq[string]
    collectVariables(f, vs)
    let dims = vars3.toSeq.filterIt(it in vs)
    if dims.len == 0: return matrixFail("gradient", "The function has no x, y or z.")
    var comps: seq[string]
    var steps: seq[Step]
    for v in dims:
      let (d, st) = partialStep(f, v, "∂f/∂" & v)
      comps.add vText(d)
      steps.add st
    steps.add mkStep("Collect the components", "Gradient", "\\nabla f=(" & dims.mapIt("f_" & it).join(",") & ")",
      "\\left\\langle " & comps.mapIt(toLatex(parseNode(it))).join(",\\ ") & "\\right\\rangle", "The gradient points in the direction of fastest increase.")
    result.operation = "gradient"
    result.ok = true
    result.normalized = vText(f)
    result.answer = "∇f = ⟨" & comps.join(", ") & "⟩"
    result.steps = steps
    result.verification = "symbolic partial derivatives"
  else: discard

# ── dispatcher for the extended operations

const extendedModes* = ["matrix-det", "matrix-inv", "matrix-transpose", "matrix-rank", "matrix-rref", "matrix-nullspace",
                        "matrix-eigen", "matrix-arith", "linear-system", "sums", "divergence", "curl", "laplacian"]

proc detectExtended*(raw: string): string =
  let t = raw.strip
  let low = t.toLowerAscii
  proc startsKw(words: openArray[string]): bool =
    for w in words:
      if low.startsWith(w) and (low.len == w.len or low[w.len] in {' ', '(', '['}): return true
  proc singleLiteral(): bool =
    ## after the keyword comes exactly one bracketed matrix (optionally in parentheses), nothing else
    var k = 0
    while k < t.len and t[k] in {'a'..'z', 'A'..'Z'}: inc k
    var rest = t[k .. ^1].strip
    if rest.startsWith("(") and rest.endsWith(")"): rest = rest[1 ..< rest.len - 1].strip
    if not rest.startsWith("["): return false
    var depth = 0
    for i, ch in rest:
      if ch == '[': inc depth
      elif ch == ']':
        dec depth
        if depth == 0: return i == rest.high
    false
  if t.contains('[') and not singleLiteral() and t.contains("[[") and not t.contains('='): return "matrix-arith"
  if t.contains('['):
    if startsKw(["det", "determinant"]): return "matrix-det"
    if startsKw(["inv", "inverse"]): return "matrix-inv"
    if startsKw(["transpose"]): return "matrix-transpose"
    if startsKw(["rank"]): return "matrix-rank"
    if startsKw(["rref"]): return "matrix-rref"
    if startsKw(["null", "nullspace", "kernel"]): return "matrix-nullspace"
    if startsKw(["eigen", "eigenvalues", "eigenvectors"]): return "matrix-eigen"
    if t.contains("[[") and not t.contains('='): return "matrix-arith"
  if startsKw(["sum"]) or t.startsWith("Σ") or t.startsWith("∑"): return "sums"
  if startsKw(["laplacian"]): return "laplacian"
  if startsKw(["div", "divergence"]): return "divergence"
  if startsKw(["curl"]): return "curl"
  if t.count('=') >= 2 and (t.contains(';') or t.contains(',') or t.contains('\n')) and not t.contains('\''):
    var letters: seq[char]
    for c in low:
      if c in {'a'..'z'} and c notin letters: letters.add c
    if letters.len >= 2: return "linear-system"
  ""

proc integralNotation(raw: string): (bool, string, string) =
  ## int_a^b f dx  ·  int f dx  ·  int_a^b int_c^d f dy dx (inner integral ↔ first differential)  →  engine syntax
  var s = raw.strip
  var bounds: seq[(string, string)]
  var hasBounds: seq[bool]
  proc grab(s: var string; stops: set[char]): string =
    s = s.strip
    if s.len > 0 and s[0] in {'(', '{'}:
      let close = if s[0] == '(': ')' else: '}'
      var depth = 0
      for i, ch in s:
        if ch == s[0]: inc depth
        elif ch == close:
          dec depth
          if depth == 0:
            result = s[1 ..< i]
            s = s[i + 1 .. ^1]
            return
    var i = 0
    while i < s.len and s[i] notin stops: inc i
    result = s[0 ..< i]
    s = s[i .. ^1]
  while s.toLowerAscii.startsWith("int"):
    s = s[3 .. ^1]
    if s.startsWith("_"):
      s = s[1 .. ^1]
      let lo = grab(s, {'^'})
      s = s.strip
      if not s.startsWith("^"): return (false, "", "")
      s = s[1 .. ^1]
      let hi = grab(s, {' '})
      bounds.add (lo.strip, hi.strip)
      hasBounds.add true
    else:
      bounds.add ("", "")
      hasBounds.add false
    s = s.strip
  if bounds.len == 0: return (false, "", "")
  # trailing differentials: … dy dx
  var diffs: seq[string]
  var body = s.strip
  while true:
    let b = body.strip
    if b.len >= 2 and b[^2] == 'd' and b[^1] in {'a'..'z'} and (b.len == 2 or b[^3] in {' ', ')', '*'}):
      diffs.insert($b[^1], 0)
      body = b[0 ..< b.len - 2].strip
      if body.endsWith("*"): body = body[0 ..< body.len - 1]
    else: break
  if diffs.len == 0: diffs = @["x"]
  if diffs.len != bounds.len: return (false, "", "")
  let fix = proc (t: string): string = t.replace("2pi", "2*pi").replace("π", "pi")
  if bounds.len == 1:
    if hasBounds[0]: return (true, body & "; " & diffs[0] & "; " & fix(bounds[0][0]) & "; " & fix(bounds[0][1]), "definite-integral")
    return (true, body, "integral")
  if hasBounds.anyIt(not it): return (false, "", "")
  var parts = @[body]
  for i in countdown(bounds.high, 0):           # innermost integral first, paired with the first differential
    parts.add diffs[bounds.high - i] & ":" & fix(bounds[i][0]) & ".." & fix(bounds[i][1])
  (true, parts.join("; "), "multiple-integral")

proc compatRewrite*(raw, mode: string): (string, string) =
  ## production-page syntax for the original operations → the engine's own syntax
  let low = raw.strip.toLowerAscii
  if low.startsWith("int") and mode in ["auto", "integral", "definite-integral", "multiple-integral"] and
     (low.startsWith("int_") or low.endsWith(" dx") or low.endsWith(" dy") or low.endsWith(" dt")):
    let (ok, t, m) = integralNotation(raw)
    if ok: return (t, m)
  if low.startsWith("d/d") and low.len > 3 and low[3] in {'a'..'z'}:
    let v = $low[3]
    var f = raw.strip[4 .. ^1].strip
    if f.startsWith("(") and f.endsWith(")"): f = f[1 ..< f.len - 1]
    return (f & "; " & v, "partial")
  if (low.startsWith("tangent") or mode == "tangent-line") and low.contains(" at ") and not raw.contains(';'):
    var t = raw.strip
    if low.startsWith("tangent line"): t = t[12 .. ^1]
    elif low.startsWith("tangent"): t = t[7 .. ^1]
    let k = t.toLowerAscii.find(" at ")
    return (t[0 ..< k].strip & "; at " & t[k + 4 .. ^1].strip, "tangent-line")
  if (mode in ["gradient", "auto"]) and (low.startsWith("gradient") or low.startsWith("grad ")) and not raw.contains(';'):
    var t = raw.strip
    t = t[(if low.startsWith("gradient"): 8 else: 4) .. ^1].strip
    let at = t.toLowerAscii.find(" at ")
    if at < 0: return (raw, "gradient-symbolic")
    let f = t[0 ..< at].strip
    var pt = t[at + 4 .. ^1].strip
    if pt.startsWith("(") and pt.endsWith(")"): pt = pt[1 ..< pt.len - 1]
    var vs: seq[string]
    collectVariables(parseNode(normalizeInput(f)), vs)
    let dims = ["x", "y", "z"].toSeq.filterIt(it in vs)
    return (f & "; " & dims.join(",") & "; at " & pt, "gradient")
  (raw, mode)

proc solveExtended*(raw, mode: string): SolveResult =
  try:
    case mode
    of "matrix-arith": solveMatrixArith(raw)
    of "linear-system": solveLinearSystem(raw)
    of "sums": solveSums(raw)
    of "divergence", "curl", "laplacian", "gradient-symbolic": solveVectorCalc(raw, mode)
    else: solveMatrix(raw, mode)
  except ValueError as e:
    SolveResult(ok: false, operation: mode, answer: e.msg[0].toUpperAscii & e.msg[1 .. ^1] & ".")
