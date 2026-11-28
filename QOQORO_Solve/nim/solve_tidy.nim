# Included at the end of solve_core.nim: presentation of final answers. The solver's internal trees keep their own
# form (several rules match on it); tidy() only rewrites the answer a student reads, and solveMath() keeps the tidied
# answer only when it is numerically identical to the original at sample points.
#   collect like terms · merge coefficients and powers · numerator/denominator form · cancel a common monomial
#   · functions of exact constants (sin 2π = 0, √8 = 2√2, e¹ = e) · sin²u + cos²u = 1

type
  TFactor = tuple[atom: Node, e: float64]
  TTerm = object
    c: float64
    fs: seq[TFactor]

proc tidy*(n: Node): Node
proc tidyTerms(n: Node): seq[TTerm]

proc atomKey(a: Node): string = toPlain(a)

proc addFactor(t: var TTerm; a: Node; e: float64) =
  if abs(e) < 1e-14: return
  let k = atomKey(a)
  for f in t.fs.mitems:
    if atomKey(f.atom) == k:
      f.e += e
      return
  t.fs.add (a, e)

proc squareFree(n: int): (int, int) =
  ## n = k²·m with m square-free
  var k = 1
  var m = n
  var d = 2
  while d * d <= m:
    while m mod (d * d) == 0: (m = m div (d * d); k *= d)
    inc d
  (k, m)

proc hasFreeVar(n: Node): bool =
  if n == nil: return false
  if n.kind == nkVar: return n.name notin ["pi", "e"]
  hasFreeVar(n.a) or hasFreeVar(n.b)

proc cleanNumber(v: float64): (bool, float64) =
  ## v is (to rounding) a fraction with a small denominator
  if v.classify in {fcNan, fcInf, fcNegInf}: return (false, 0)
  for d in 1 .. 24:
    let k = round(v * float(d))
    if abs(v * float(d) - k) < 1e-11 * max(1.0, abs(v)): return (true, k / float(d))
  (false, 0)

proc tidyAtom(a: Node): Node =
  ## an atom with tidied insides; folds functions of exact constants
  case a.kind
  of nkFunc:
    let arg = tidy(a.a)
    if not hasFreeVar(arg):
      let v = evalNode(fnNode(a.name, arg))
      let (ok, q) = cleanNumber(v)
      if ok and a.name != "exp": return num(q)
      if a.name == "exp" and arg.kind == nkNum and abs(arg.value - 1) < 1e-12: return variable("e")
      if a.name == "exp" and arg.kind == nkNum and abs(arg.value - round(arg.value)) < 1e-12 and abs(arg.value) <= 12:
        return binary(nkPow, variable("e"), num(arg.value))
      if a.name == "sqrt" and arg.kind == nkNum and arg.value > 0 and abs(arg.value - round(arg.value)) < 1e-12:
        let (k, m) = squareFree(int(round(arg.value)))
        if k > 1: return (if m == 1: num(float(k)) else: binary(nkMul, num(float(k)), fnNode("sqrt", num(float(m)))))
    fnNode(a.name, arg)
  of nkPow: binary(nkPow, tidy(a.a), tidy(a.b))
  else: a

proc termOf(n: Node; t: var TTerm; e = 1.0) =
  ## multiply t by n^e
  case n.kind
  of nkNum: t.c *= pow(n.value, e)
  of nkMul: (termOf(n.a, t, e); termOf(n.b, t, e))
  of nkDiv: (termOf(n.a, t, e); termOf(n.b, t, -e))
  of nkPow:
    if n.b.kind == nkNum and not hasFreeVar(n.b): termOf(n.a, t, e * n.b.value)
    else: t.addFactor(tidyAtom(n), e)
  of nkAdd, nkSub:
    let inner = tidyTerms(n)
    if inner.len == 0: t.c = 0
    elif inner.len == 1:
      t.c *= pow(inner[0].c, e)
      for f in inner[0].fs: t.addFactor(f.atom, f.e * e)
    else:
      # pull a common monomial out of the sum (so it can cancel against the rest of the term)
      var common: seq[TFactor]
      for f in inner[0].fs:
        var m = f.e
        var everywhere = m > 0
        for other in inner[1 .. ^1]:
          var found = false
          for g in other.fs:
            if atomKey(g.atom) == atomKey(f.atom) and g.e > 0: (found = true; m = min(m, g.e))
          if not found: everywhere = false
        if everywhere and abs(m - round(m)) < 1e-12: common.add (f.atom, m)
      var rest = inner
      for (atom, m) in common:
        for r in rest.mitems:
          for g in r.fs.mitems:
            if atomKey(g.atom) == atomKey(atom): g.e -= m
          r.fs = r.fs.filterIt(abs(it.e) > 1e-14)
      # a common sign and a common integer factor come out of the brackets
      var sign = 1.0
      if rest.allIt(it.c < 0): (sign = -1.0; for r in rest.mitems: r.c = -r.c)
      if rest.allIt(abs(it.c - round(it.c)) < 1e-12 and abs(it.c) < 1e9):
        var g = 0
        for r in rest: g = gcd(g, abs(int(round(r.c))))
        if g > 1:
          for r in rest.mitems: r.c /= float(g)
          sign *= float(g)
      # lead with a positive term inside the brackets
      if rest[0].c < 0:
        for i in 1 ..< rest.len:
          if rest[i].c > 0:
            let first = rest[i]
            rest.delete(i)
            rest.insert(first, 0)
            break
      for (atom, m) in common: t.addFactor(atom, m * e)
      t.c *= pow(sign, e)
      # rebuild the bracket as one atom
      var s: Node = nil
      for r in rest:
        var tt = r
        var node: Node
        block:
          var numF, denF: seq[Node]
          for f in tt.fs:
            let p = if abs(abs(f.e) - 1) < 1e-14: f.atom else: binary(nkPow, f.atom, num(abs(f.e)))
            if f.e > 0: numF.add p else: denF.add p
          let mag = abs(tt.c)
          var numN: Node = (if numF.len == 0: num(mag) elif abs(mag - 1) < 1e-14: numF.foldl(binary(nkMul, a, b)) else: binary(nkMul, num(mag), numF.foldl(binary(nkMul, a, b))))
          if denF.len > 0: numN = binary(nkDiv, numN, denF.foldl(binary(nkMul, a, b)))
          node = numN
        if s == nil: s = (if tt.c < 0: binary(nkMul, num(-1), node) else: node)
        elif tt.c < 0: s = binary(nkSub, s, node)
        else: s = binary(nkAdd, s, node)
      t.addFactor(s, e)
  of nkVar: t.addFactor(n, e)
  of nkFunc:
    let a = tidyAtom(n)
    if a.kind == nkNum: t.c *= pow(a.value, e)
    elif a.kind == nkMul: termOf(a, t, e)
    else: t.addFactor(a, e)

proc termKey(t: TTerm): string =
  var parts: seq[string]
  for f in t.fs: parts.add atomKey(f.atom) & "^" & formatFloat(f.e, ffDecimal, 9)
  parts.sort()
  parts.join("·")

proc collect(n: Node; sign: float64; acc: var seq[TTerm]) =
  case n.kind
  of nkAdd: (collect(n.a, sign, acc); collect(n.b, sign, acc))
  of nkSub: (collect(n.a, sign, acc); collect(n.b, -sign, acc))
  else:
    var t = TTerm(c: sign)
    termOf(n, t)
    t.fs = t.fs.filterIt(abs(it.e) > 1e-14)
    # a factor that is itself a constant (e.g. a folded sqrt) moves into the coefficient
    acc.add t

proc tidyTerms(n: Node): seq[TTerm] =
  var raw: seq[TTerm]
  collect(n, 1.0, raw)
  for t in raw:
    if abs(t.c) < 1e-14: continue
    let k = termKey(t)
    var merged = false
    for r in result.mitems:
      if termKey(r) == k: (r.c += t.c; merged = true; break)
    if not merged: result.add t
  result = result.filterIt(abs(it.c) > 1e-12)
  # sin²u + cos²u = 1 (same coefficient and the same other factors)
  var i = 0
  while i < result.len:
    var done = false
    for fi, f in result[i].fs:
      if f.atom.kind == nkFunc and f.atom.name == "sin" and abs(f.e - 2) < 1e-14:
        let cosKey = "cos(" & toPlain(f.atom.a) & ")"
        for j in 0 ..< result.len:
          if j == i or abs(result[j].c - result[i].c) > 1e-12: continue
          var a = result[i]
          var b = result[j]
          a.fs.delete(fi)
          var bi = -1
          for gi, g in b.fs:
            if atomKey(g.atom) == cosKey and abs(g.e - 2) < 1e-14: bi = gi
          if bi < 0: continue
          b.fs.delete(bi)
          if termKey(a) == termKey(b):
            result[i] = a
            result.delete(j)
            done = true
            break
      if done: break
    if not done: inc i

proc mainDegree(t: TTerm): float64 =
  for f in t.fs:
    if f.atom.kind == nkVar and f.atom.name notin ["pi", "e"]: result += f.e

proc factorRank(a: Node): int =
  case a.kind
  of nkNum: 0
  of nkVar: (if a.name in ["pi", "e"]: 1 else: 2)
  of nkFunc: 3
  of nkPow: 3
  else: 4

proc buildTerm(t: TTerm): Node =
  var fs = t.fs
  fs.sort(proc (a, b: TFactor): int =
    let r = cmp(factorRank(a.atom), factorRank(b.atom))
    if r != 0: r else: cmp(atomKey(a.atom), atomKey(b.atom)))
  var numF, denF: seq[Node]
  for f in fs:
    let p = if abs(abs(f.e) - 1) < 1e-14: f.atom else: binary(nkPow, f.atom, num(abs(f.e)))
    if f.e > 0: numF.add p else: denF.add p
  # coefficient p/q: p joins the numerator, q the denominator
  let mag = abs(t.c)
  var p = mag
  var q = 1.0
  let txt = rationalFmt(mag)
  let slash = txt.find('/')
  if slash > 0 and numF.len + denF.len > 0:
    p = parseFloat(txt[0 ..< slash]); q = parseFloat(txt[slash + 1 .. ^1])
  var numN: Node
  if numF.len == 0: numN = num(p)
  else:
    numN = numF.foldl(binary(nkMul, a, b))
    if abs(p - 1) > 1e-14: numN = binary(nkMul, num(p), numN)
  var den: Node = nil
  if denF.len > 0: den = denF.foldl(binary(nkMul, a, b))
  if abs(q - 1) > 1e-14: den = (if den == nil: num(q) else: binary(nkMul, num(q), den))
  result = if den == nil: numN else: binary(nkDiv, numN, den)

proc tidy*(n: Node): Node =
  if n == nil: return n
  var terms = tidyTerms(n)
  if terms.len == 0: return num(0)
  # order: plain polynomials by falling degree; otherwise as found, but lead with a positive term
  if terms.allIt(it.fs.allIt(it.atom.kind == nkVar)):
    terms.sort(proc (a, b: TTerm): int = cmp(mainDegree(b), mainDegree(a)))
  if terms[0].c < 0:
    for i in 1 ..< terms.len:
      if terms[i].c > 0:
        let t = terms[i]
        terms.delete(i)
        terms.insert(t, 0)
        break
  for i, t in terms:
    let node = buildTerm(TTerm(c: abs(t.c), fs: t.fs))
    if i == 0: result = (if t.c < 0: binary(nkMul, num(-1), node) else: node)
    elif t.c < 0: result = binary(nkSub, result, node)
    else: result = binary(nkAdd, result, node)

proc sameValue(a, b: Node): bool =
  ## numerically identical at sample points (both undefined counts as agreeing)
  var n = 0
  for (x, y) in [(0.37, 1.21), (1.43, -0.62), (-0.81, 0.47), (2.17, 1.79), (0.13, 2.9)]:
    let va = evalNode(a, x = x, y = y, t = x, s = x + 3)
    let vb = evalNode(b, x = x, y = y, t = x, s = x + 3)
    if va.classify in {fcNan, fcInf, fcNegInf} or vb.classify in {fcNan, fcInf, fcNegInf}:
      if (va.classify == fcNan) != (vb.classify == fcNan): return false
      continue
    if abs(va - vb) > 1e-9 * max(1.0, abs(va)): return false
    inc n
  n >= 2 or not hasFreeVar(a)

proc tidyText*(text: string): string =
  ## tidy one expression given as text; unchanged when it does not parse or the values would change
  let t = text.strip
  if t.len == 0 or t.contains("O(") or t.toLowerAscii.contains("exist"): return text
  for ch in t:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', ' ', '+', '-', '*', '/', '^', '(', ')', '.', '_'}: return text   # ≈ ⟨ ∞ = …: not a pure expression
  var a: Node
  try: a = parseNode(t)
  except CatchableError: return text
  if a == nil or containsVar(a, "i"): return text      # complex numbers stay as the engine wrote them
  let b = tidy(a)
  let shown = toPlain(b)
  if shown.len == 0 or not sameValue(a, b): return text
  # never return something the engine cannot read back the same way
  try:
    if not sameValue(parseNode(shown), a): return text
  except CatchableError: return text
  shown

proc tidyAnswer*(answer, op: string): string =
  ## tidy the expression parts of an answer, keeping its frame ("x = … or x = …", "y = …", "… + C", "⟨…⟩ at …")
  let a = answer.strip
  if a.contains("O("): return a.replace("(x - 0)", "x")
  if a.len == 0: return answer
  if a.startsWith("⟨"):
    let close = a.find("⟩")
    if close < 0: return answer
    let comps = a[a.find("⟨") + "⟨".len ..< close].split(',').mapIt(tidyText(it.strip))
    return "⟨" & comps.join(", ") & a[close .. ^1]
  if a.endsWith("+ C"): return tidyText(a[0 ..< a.len - 3].strip) & " + C"
  if op in ["solve", "critical-points"] and a.contains(" = "):
    var parts: seq[(float64, string)]
    for p in a.split(" or "):
      let k = p.find(" = ")
      if k < 0: return answer
      let rhs = if p.contains("≈"): p[k + 3 .. ^1] else: tidyText(p[k + 3 .. ^1])
      var key = NaN
      try:
        let nd = parseNode(rhs.replace("≈", "").strip)
        if nd != nil and not containsVar(nd, "i"): key = evalNode(nd)
      except CatchableError: discard
      parts.add (key, p[0 ..< k] & (if p.contains("≈"): " " else: " = ") & rhs)
    if parts.allIt(not it[0].isNaN): parts.sort(proc (x, y: (float64, string)): int = cmp(x[0], y[0]))
    return parts.mapIt(it[1]).join(" or ")
  let k = a.find(" = ")
  if k > 0 and k < 12: return a[0 ..< k] & " = " & tidyText(a[k + 3 .. ^1])
  tidyText(a)
