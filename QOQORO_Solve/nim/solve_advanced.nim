# Included by solve_core.nim (after mkStep): integration techniques beyond the elementary table, each returning the
# antiderivative together with the teaching steps that justify it. integrate() falls back to advancedIntegral() only
# when the elementary rules do not apply, so earlier answers are unchanged.
#   · linear substitution for powers and roots of (ax+b)
#   · u-substitution u = g(x) when the rest of the integrand is a constant multiple of g′(x)
#   · integration by parts: polynomial × exp/sin/cos (tabular), ln, x^n·ln x, arctan, arcsin
#   · trigonometric identities: sin², cos², tan, sec²
#   · e^{ax}·sin(bx), e^{ax}·cos(bx) (parts twice, solved for the integral)
#   · partial fractions: distinct real roots, or an irreducible quadratic denominator
#   · polynomial equations of degree ≥ 3: rational-root test, synthetic division, then the quadratic formula

import std/complex

proc nodeOfPoly(c: seq[float64]; v: string): Node =
  ## Σ c[k]·v^k (c ascending), highest power first
  var terms: seq[Node]
  for k in countdown(c.high, 0):
    if abs(c[k]) < 1e-12: continue
    let p = if k == 0: num(1) elif k == 1: variable(v) else: binary(nkPow, variable(v), num(float(k)))
    terms.add(if k == 0: num(c[k]) elif abs(c[k] - 1) < 1e-12: p
              elif abs(c[k] + 1) < 1e-12: binary(nkMul, num(-1), p) else: binary(nkMul, num(c[k]), p))
  if terms.len == 0: return num(0)
  result = terms[0]
  for t in terms[1 .. ^1]: result = binary(nkAdd, result, t)

proc polyDerivC(c: seq[float64]): seq[float64] =
  for k in 1 .. c.high: result.add c[k] * float(k)
  if result.len == 0: result = @[0.0]

proc polyEvalC(c: seq[float64]; x: float64): float64 =
  for k in countdown(c.high, 0): result = result * x + c[k]

proc polyDivC(p, q: seq[float64]): (seq[float64], seq[float64]) =
  ## p = quot·q + rem (ascending coefficients)
  var r = p
  let dq = q.high
  if r.high < dq: return (@[0.0], r)
  var quot = newSeq[float64](r.high - dq + 1)
  for k in countdown(r.high - dq, 0):
    let c = r[k + dq] / q[dq]
    quot[k] = c
    for j in 0 .. dq: r[k + j] -= c * q[j]
  var rem = r[0 ..< dq]
  if rem.len == 0: rem = @[0.0]
  (quot, rem)

proc polyRootsC(c: seq[float64]): seq[Complex64] =
  ## all roots (Durand–Kerner), c ascending, degree ≥ 1
  let n = c.high
  let lead = c[n]
  var z = newSeq[Complex64](n)
  for k in 0 ..< n: z[k] = pow(complex64(0.4, 0.9), float(k))
  for _ in 0 ..< 800:
    var moved = 0.0
    for i in 0 ..< n:
      var num = complex64(0, 0)
      for k in countdown(n, 0): num = num * z[i] + complex64(c[k] / lead, 0)
      var den = complex64(1, 0)
      for j in 0 ..< n:
        if j != i: den = den * (z[i] - z[j])
      let step = num / den
      z[i] = z[i] - step
      moved = max(moved, abs(step))
    if moved < 1e-15: break
  z

proc linearShift(v: string; r: float64): Node =
  ## v − r, written x + 1 rather than x - -1
  if abs(r) < 1e-14: variable(v)
  elif r < 0: binary(nkAdd, variable(v), num(-r))
  else: binary(nkSub, variable(v), num(r))

proc isLinearIn(n: Node; v: string; slope: var float64): bool =
  if not containsVar(n, v): return false
  var ok = true
  let c = linearCoeff(n, v, ok)
  slope = c.a
  ok and abs(c.a) > 1e-12

proc constRatio(p, q: Node; v: string): tuple[ok: bool, c: float64] =
  ## p / q is the same constant at several sample points
  var vals: seq[float64]
  for x in [0.37, 0.83, 1.29, 1.91]:
    let a = evalNode(p, x = x, y = x, t = x, s = x)
    let b = evalNode(q, x = x, y = x, t = x, s = x)
    if a.classify in {fcNan, fcInf, fcNegInf} or b.classify in {fcNan, fcInf, fcNegInf} or abs(b) < 1e-12: continue
    vals.add a / b
  if vals.len < 3: return (false, 0)
  for w in vals:
    if abs(w - vals[0]) > 1e-9 * max(1.0, abs(vals[0])): return (false, 0)
  (true, vals[0])

proc kthAnti(name: string; u: Node; a: float64; k: int): Node =
  ## the k-th repeated antiderivative of F(u), u = a·x + b, F ∈ {exp, sin, cos}
  let scale = num(1 / pow(a, float(k)))
  case name
  of "exp": binary(nkMul, scale, fnNode("exp", u))
  of "sin":
    case k mod 4
    of 1: binary(nkMul, num(-1 / pow(a, float(k))), fnNode("cos", u))
    of 2: binary(nkMul, num(-1 / pow(a, float(k))), fnNode("sin", u))
    of 3: binary(nkMul, scale, fnNode("cos", u))
    else: binary(nkMul, scale, fnNode("sin", u))
  else:
    case k mod 4
    of 1: binary(nkMul, scale, fnNode("sin", u))
    of 2: binary(nkMul, num(-1 / pow(a, float(k))), fnNode("cos", u))
    of 3: binary(nkMul, num(-1 / pow(a, float(k))), fnNode("sin", u))
    else: binary(nkMul, scale, fnNode("cos", u))

type AdvResult = tuple[ok: bool, anti: Node, step: Step]

proc noAdv(): AdvResult = (false, num(0), nil)

proc advStep(n: Node; v, rule, explanation: string; anti: Node; children: seq[Step]): Step =
  mkStep("Integrate " & toPlain(n), rule, integralLabel(n, v), toPlain(anti), explanation, children)

proc splitProduct(n: Node): seq[Node] =
  ## the factors of a product; a quotient by something constant counts as a constant factor 1/c
  if n.kind == nkMul: splitProduct(n.a) & splitProduct(n.b)
  elif n.kind == nkDiv and n.b.kind == nkNum and abs(n.b.value) > 1e-300: splitProduct(n.a) & @[num(1 / n.b.value)]
  else: @[n]

proc productOf(fs: seq[Node]): Node =
  if fs.len == 0: return num(1)
  result = fs[0]
  for f in fs[1 .. ^1]: result = binary(nkMul, result, f)

proc advancedIntegral(n: Node; v: string): AdvResult =
  if n == nil or not containsVar(n, v): return noAdv()
  var slope = 0.0

  # ── any polynomial (products, powers of sums): expand, then the power rule term by term
  block:
    let p = polynomial(simplify(n), v, 12)
    if p.ok and p.c.len >= 2:
      var ac: seq[float64] = @[0.0]
      for k, c in p.c: ac.add c / float(k + 1)
      let anti = simplify(nodeOfPoly(ac, v))
      return (true, anti, advStep(n, v, "Expand, then the power rule", "Multiply out to a sum of powers, then integrate each power.", anti, @[
        mkStep("Expand the integrand", "Polynomial expansion", toPlain(n), polynomialText(p.c, v), "Collect like powers of " & v & "."),
        mkStep("Integrate term by term", "Power rule", "", toLatex(anti), "Each a·" & v & "^k becomes a·" & v & "^(k+1)/(k+1).")]))

  # ── powers and roots of a linear expression: (ax+b)^k, sqrt(ax+b), c/(ax+b)^k
  block:
    var base: Node = nil
    var k = 0.0
    var c = 1.0
    if n.kind == nkPow and n.b.kind == nkNum: (base = n.a; k = n.b.value)
    elif n.kind == nkFunc and n.name == "sqrt": (base = n.a; k = 0.5)
    elif n.kind == nkDiv and not containsVar(n.a, v) and n.a.kind == nkNum:
      if n.b.kind == nkPow and n.b.b.kind == nkNum: (base = n.b.a; k = -n.b.b.value; c = n.a.value)
      elif n.b.kind == nkFunc and n.b.name == "sqrt": (base = n.b.a; k = -0.5; c = n.a.value)
    if base != nil and isLinearIn(base, v, slope):
      let anti = if abs(k + 1) < 1e-12: simplify(binary(nkMul, num(c / slope), fnNode("ln", base)))
                 else: simplify(binary(nkMul, num(c / (slope * (k + 1))), binary(nkPow, base, num(k + 1))))
      return (true, anti, advStep(n, v, "Linear substitution", "A power of a linear expression integrates like a power of u, divided by the slope.", anti, @[
        mkStep("Substitute the linear inner expression", "u-substitution", "",
          "u=" & toLatex(base) & ",\\quad du=" & rationalFmt(slope) & "\\,d" & v,
          "The inner expression is linear, so du is a constant multiple of d" & v & "."),
        mkStep("Integrate the power of u", (if abs(k + 1) < 1e-12: "Logarithm rule" else: "Power rule"), "",
          (if abs(k + 1) < 1e-12: "\\int u^{-1}\\,du=\\ln|u|" else: "\\int u^{" & rationalFmt(k) & "}\\,du=\\frac{u^{" & rationalFmt(k + 1) & "}}{" & rationalFmt(k + 1) & "}"),
          "Apply the rule to u, then divide by the slope " & rationalFmt(slope) & "."),
        mkStep("Substitute back", "Back-substitution", "", toLatex(anti), "Replace u by " & toPlain(base) & ".")]))

  # ── trigonometric identities on a linear argument: sin², cos², tan, sec², 1/cos²
  block:
    var name = ""
    var u: Node = nil
    var power = 1.0
    if n.kind == nkPow and n.a.kind == nkFunc and n.b.kind == nkNum: (name = n.a.name; u = n.a.a; power = n.b.value)
    elif n.kind == nkFunc: (name = n.name; u = n.a)
    elif n.kind == nkDiv and n.a.kind == nkNum and abs(n.a.value - 1) < 1e-12 and n.b.kind == nkPow and n.b.a.kind == nkFunc and
         n.b.b.kind == nkNum and abs(n.b.b.value - 2) < 1e-12 and n.b.a.name == "cos":
      (name = "sec"; u = n.b.a.a; power = 2)
    if u != nil and isLinearIn(u, v, slope):
      var anti: Node = nil
      var identity, rule: string
      if name == "sin" and abs(power - 2) < 1e-12:
        anti = simplify(binary(nkSub, binary(nkDiv, variable(v), num(2)), binary(nkMul, num(1 / (4 * slope)), fnNode("sin", simplify(binary(nkMul, num(2), u))))))
        identity = "\\sin^2 u=\\frac{1-\\cos 2u}{2}"; rule = "Power-reduction identity"
      elif name == "cos" and abs(power - 2) < 1e-12:
        anti = simplify(binary(nkAdd, binary(nkDiv, variable(v), num(2)), binary(nkMul, num(1 / (4 * slope)), fnNode("sin", simplify(binary(nkMul, num(2), u))))))
        identity = "\\cos^2 u=\\frac{1+\\cos 2u}{2}"; rule = "Power-reduction identity"
      elif name == "tan" and abs(power - 1) < 1e-12:
        anti = simplify(binary(nkMul, num(-1 / slope), fnNode("ln", fnNode("cos", u))))
        identity = "\\tan u=\\frac{\\sin u}{\\cos u}=-\\frac{(\\cos u)'}{\\cos u}"; rule = "Logarithmic substitution"
      elif (name == "sec" and abs(power - 2) < 1e-12) or (name == "cos" and abs(power + 2) < 1e-12):
        anti = simplify(binary(nkMul, num(1 / slope), fnNode("tan", u)))
        identity = "\\frac{d}{du}\\tan u=\\sec^2 u"; rule = "Reverse derivative of tan"
      if anti != nil:
        return (true, anti, advStep(n, v, rule, "Rewrite with a trigonometric identity, then integrate term by term.", anti, @[
          mkStep("Use the identity", rule, "", identity, "This turns the integrand into terms with elementary antiderivatives."),
          mkStep("Integrate and divide by the inner slope", "Linear substitution", "", toLatex(anti),
            "The argument " & toPlain(u) & " has slope " & rationalFmt(slope) & ".")]))

  # ── P(v)·sin(ln u), P(v)·cos(ln u) with u = a·v + b and P a polynomial (constant factors allowed):
  #    write P in powers of u, then ∫uᵏ cos(ln u) = u^{k+1}[(k+1)cos(ln u)+sin(ln u)]/((k+1)²+1) (and the sin twin)
  block:
    let fs = splitProduct(n)
    var ti = -1
    var a = 0.0
    for i, f in fs:
      if f.kind == nkFunc and f.name in ["sin", "cos"] and f.a.kind == nkFunc and f.a.name == "ln" and isLinearIn(f.a.a, v, a): ti = i
    if ti >= 0:
      let u = fs[ti].a.a
      var consts: seq[Node]
      var rest: seq[Node]
      for i, f in fs:
        if i == ti: continue
        if containsVar(f, v): rest.add f else: consts.add f
      let P = polynomial(simplify(productOf(rest)), v, 8)
      var uVars: seq[string]
      collectVariables(u, uVars)
      let otherInU = uVars.anyIt(it != v)
      if P.ok and not (otherInU and P.c.len > 1):
        var okc = true
        let lc = linearCoeff(u, v, okc)
        let b = lc.b
        # q(u) = P((u − b)/a)
        var q = newSeq[float64](P.c.len)
        for j, pj in P.c:
          if abs(pj) < 1e-15: continue
          # ((u − b)/a)^j = a^(−j) Σ_k C(j,k) u^k (−b)^(j−k)
          var binom = 1.0
          for k in 0 .. j:
            q[k] += pj * binom * pow(-b, float(j - k)) / pow(a, float(j))
            binom = binom * float(j - k) / float(k + 1)
        let lnU = fnNode("ln", u)
        let isCos = fs[ti].name == "cos"
        var anti: Node = num(0)
        for k, qk in q:
          if abs(qk) < 1e-15: continue
          let m = float(k + 1)
          let inner = if isCos: binary(nkAdd, binary(nkMul, num(m), fnNode("cos", lnU)), fnNode("sin", lnU))
                      else: binary(nkSub, binary(nkMul, num(m), fnNode("sin", lnU)), fnNode("cos", lnU))
          anti = binary(nkAdd, anti, binary(nkMul, num(qk / (a * (m * m + 1))), binary(nkMul, binary(nkPow, u, num(m)), inner)))
        for c in consts: anti = binary(nkMul, c, anti)
        anti = simplify(anti)
        return (true, anti, advStep(n, v, "Integration by parts (twice)", "With u = " & toPlain(u) & " every power of u returns to the same integral after two integrations by parts; solve for it.", anti, @[
          mkStep("Substitute the logarithm's argument", "u-substitution", "", "u=" & toLatex(u) & ",\\quad du=" & rationalFmt(a) & "\\,d" & v,
            "The argument of the logarithm is linear, so du is a constant multiple of d" & v & (if P.c.len > 1: "; the polynomial factor is rewritten in powers of u." else: ".")),
          mkStep("Integrate by parts twice", "Integration by parts", "",
            (if isCos: "\\int u^{k}\\cos(\\ln u)\\,du=\\frac{u^{k+1}\\left[(k+1)\\cos(\\ln u)+\\sin(\\ln u)\\right]}{(k+1)^2+1}"
             else: "\\int u^{k}\\sin(\\ln u)\\,du=\\frac{u^{k+1}\\left[(k+1)\\sin(\\ln u)-\\cos(\\ln u)\\right]}{(k+1)^2+1}"),
            "Take the power of u as dv each time; the original integral reappears and is collected on one side."),
          mkStep("Substitute back", "Back-substitution", "", toLatex(anti), "Replace u by " & toPlain(u) & " and divide by its slope.")]))

  # ── e^{ax+b}·sin(cx+d), e^{ax+b}·cos(cx+d): integrate by parts twice and solve for the integral
  if n.kind == nkMul:
    var e, t: Node = nil
    for (p, q) in [(n.a, n.b), (n.b, n.a)]:
      if p.kind == nkFunc and p.name == "exp" and q.kind == nkFunc and q.name in ["sin", "cos"]: (e = p; t = q)
    var a, b = 0.0
    if e != nil and isLinearIn(e.a, v, a) and isLinearIn(t.a, v, b):
      let denom = a * a + b * b
      let inner = if t.name == "sin": binary(nkSub, binary(nkMul, num(a), fnNode("sin", t.a)), binary(nkMul, num(b), fnNode("cos", t.a)))
                  else: binary(nkAdd, binary(nkMul, num(a), fnNode("cos", t.a)), binary(nkMul, num(b), fnNode("sin", t.a)))
      let anti = simplify(binary(nkMul, binary(nkDiv, e, num(denom)), inner))
      return (true, anti, advStep(n, v, "Integration by parts (twice)", "Two integrations by parts bring back the original integral; solve the resulting equation for it.", anti, @[
        mkStep("Name the integral", "Setup", "", "I=\\int " & toLatex(n) & "\\,d" & v, "Keep I as an unknown."),
        mkStep("Integrate by parts twice", "Integration by parts", "", "\\int u\\,dv=uv-\\int v\\,du",
          "Differentiate the trigonometric factor both times; after two steps the same integral I appears with factor −b²/a²."),
        mkStep("Solve for I", "Linear equation in I", "", "I=\\frac{e^{" & toLatex(e.a) & "}}{" & rationalFmt(denom) & "}\\left(" & toLatex(inner) & "\\right)",
          "Collect both copies of I on one side and divide by 1 + b²/a² (here a = " & rationalFmt(a) & ", b = " & rationalFmt(b) & ").")]))

  # ── by parts: polynomial × exp/sin/cos of a linear argument (tabular method)
  block:
    let fs = splitProduct(n)
    var fIdx = -1
    for i, f in fs:
      if f.kind == nkFunc and f.name in ["exp", "sin", "cos"] and isLinearIn(f.a, v, slope): fIdx = i
    if fIdx >= 0:
      var rest: seq[Node]
      for i, f in fs:
        if i != fIdx: rest.add f
      let pn = productOf(rest)
      let p = polynomial(simplify(pn), v, 8)
      if p.ok and p.c.len >= 2:
        let f = fs[fIdx]
        var terms: seq[Node]
        var rows: seq[Step]
        var d = p.c
        var k = 0
        while true:
          let dn = simplify(nodeOfPoly(d, v))
          if isZero(dn): break
          let term = binary(nkMul, num(if k mod 2 == 0: 1.0 else: -1.0), binary(nkMul, dn, kthAnti(f.name, f.a, slope, k + 1)))
          terms.add term
          rows.add mkStep("Row " & $(k + 1), "Tabular integration", toPlain(dn), toPlain(simplify(kthAnti(f.name, f.a, slope, k + 1))),
            "Sign " & (if k mod 2 == 0: "+" else: "−") & ": the " & $k & "-th derivative of the polynomial times the " & $(k + 1) & "-th antiderivative of " & toPlain(f) & ".")
          d = polyDerivC(d)
          inc k
          if k > 9: break
        var anti = terms[0]
        for t in terms[1 .. ^1]: anti = binary(nkAdd, anti, t)
        anti = simplify(anti)
        return (true, anti, advStep(n, v, "Integration by parts (tabular)", "Differentiate the polynomial until it vanishes and integrate the other factor repeatedly; alternate the signs.", anti, @[
          mkStep("Choose u and dv", "LIATE", "", "u=" & toLatex(simplify(pn)) & ",\\quad dv=" & toLatex(f) & "\\,d" & v,
            "The polynomial becomes zero after finitely many derivatives, so it is u."),
          mkStep("State integration by parts", "Integration by parts", "", "\\int u\\,dv=uv-\\int v\\,du", "Repeated application gives the tabular method."),
          mkStep("Build the table", "Tabular method", "", "\\sum_k (-1)^k u^{(k)}\\,v_{k+1}", "One row per derivative of u.", rows)]))

  # ── by parts with a logarithm or inverse trig function: ln(ax+b), x^n·ln(x), arctan(x), arcsin(x)
  block:
    var lnArg: Node = nil
    var powerK = 0.0
    var coef = 1.0
    if n.kind == nkFunc and n.name == "ln" and isLinearIn(n.a, v, slope): lnArg = n.a
    elif n.kind == nkMul:
      for (p, q) in [(n.a, n.b), (n.b, n.a)]:
        if q.kind == nkFunc and q.name == "ln" and q.a.kind == nkVar and q.a.name == v:
          if p.kind == nkVar and p.name == v: (lnArg = q.a; powerK = 1)
          elif p.kind == nkPow and p.a.kind == nkVar and p.a.name == v and p.b.kind == nkNum: (lnArg = q.a; powerK = p.b.value)
          elif p.kind == nkNum: (lnArg = q.a; coef = p.value)
    elif n.kind == nkDiv and n.a.kind == nkFunc and n.a.name == "ln" and n.a.a.kind == nkVar and n.a.a.name == v and
         n.b.kind == nkPow and n.b.a.kind == nkVar and n.b.a.name == v and n.b.b.kind == nkNum:
      (lnArg = n.a.a; powerK = -n.b.b.value)
    if lnArg != nil and abs(powerK + 1) > 1e-12:
      var anti: Node
      if powerK == 0 and lnArg.kind != nkVar:
        anti = simplify(binary(nkMul, num(coef / slope), binary(nkSub, binary(nkMul, lnArg, fnNode("ln", lnArg)), lnArg)))
      else:
        let m = powerK + 1
        anti = simplify(binary(nkMul, num(coef), binary(nkSub,
          binary(nkMul, binary(nkDiv, binary(nkPow, variable(v), num(m)), num(m)), fnNode("ln", variable(v))),
          binary(nkDiv, binary(nkPow, variable(v), num(m)), num(m * m)))))
      return (true, anti, advStep(n, v, "Integration by parts", "Differentiate the logarithm (it becomes algebraic) and integrate the power.", anti, @[
        mkStep("Choose u and dv", "LIATE", "", "u=\\ln(" & toLatex(lnArg) & "),\\quad dv=" & (if powerK == 0: "d" & v else: v & "^{" & rationalFmt(powerK) & "}\\,d" & v),
          "Logarithms come first in LIATE: their derivative is simpler."),
        mkStep("Apply integration by parts", "Integration by parts", "", "\\int u\\,dv=uv-\\int v\\,du", "The remaining integral is a plain power."),
        mkStep("Integrate the remaining power", "Power rule", "", toLatex(anti), "Collect the terms.")]))
    if n.kind == nkFunc and n.name in ["arctan", "arcsin"] and n.a.kind == nkVar and n.a.name == v:
      let x = variable(v)
      let anti = if n.name == "arctan":
                   simplify(binary(nkSub, binary(nkMul, x, n), binary(nkDiv, fnNode("ln", binary(nkAdd, num(1), binary(nkPow, x, num(2)))), num(2))))
                 else:
                   simplify(binary(nkAdd, binary(nkMul, x, n), fnNode("sqrt", binary(nkSub, num(1), binary(nkPow, x, num(2))))))
      return (true, anti, advStep(n, v, "Integration by parts", "Take u = the inverse function and dv = dx; the leftover integral is a substitution.", anti, @[
        mkStep("Choose u and dv", "LIATE", "", "u=" & toLatex(n) & ",\\quad dv=d" & v, "Inverse trigonometric functions come early in LIATE."),
        mkStep("Integrate the leftover by substitution", "u-substitution", "",
          (if n.name == "arctan": "\\int\\frac{x}{1+x^2}dx=\\tfrac12\\ln(1+x^2)" else: "\\int\\frac{x}{\\sqrt{1-x^2}}dx=-\\sqrt{1-x^2}"),
          "Let w = " & (if n.name == "arctan": "1+x²" else: "1−x²") & "; dw = ±2x dx.")]))

  # ── u-substitution: c·g′(x)·F(g(x)) with F ∈ {exp, sin, cos, sqrt, ( )^k}, g not linear
  block:
    proc tryOuter(outer, rest: Node): AdvResult =
      var g: Node = nil
      var kind = ""
      var k = 0.0
      if outer.kind == nkFunc and outer.name in ["exp", "sin", "cos", "sqrt"]: (g = outer.a; kind = outer.name)
      elif outer.kind == nkPow and outer.b.kind == nkNum and containsVar(outer.a, v) and not containsVar(outer.b, v): (g = outer.a; kind = "pow"; k = outer.b.value)
      if g == nil or g.kind == nkVar: return noAdv()
      var sl = 0.0
      if isLinearIn(g, v, sl): return noAdv()
      let dg = simplify(derivative(g, v))
      let r = constRatio(rest, dg, v)
      if not r.ok: return noAdv()
      var G: Node
      case kind
      of "exp": G = fnNode("exp", g)
      of "sin": G = binary(nkMul, num(-1), fnNode("cos", g))
      of "cos": G = fnNode("sin", g)
      of "sqrt": G = binary(nkMul, num(2.0 / 3.0), binary(nkPow, g, num(1.5)))
      else: G = (if abs(k + 1) < 1e-12: fnNode("ln", g) else: binary(nkDiv, binary(nkPow, g, num(k + 1)), num(k + 1)))
      let anti = simplify(binary(nkMul, num(r.c), G))
      let uForm = if kind == "exp": "e^u" elif kind == "sin": "\\sin u" elif kind == "cos": "\\cos u"
                  elif kind == "sqrt": "\\sqrt{u}" else: "u^{" & rationalFmt(k) & "}"
      (true, anti, advStep(n, v, "u-substitution", "The factor outside is a constant multiple of the inner derivative, so the whole integrand is F′(u)·u′.", anti, @[
        mkStep("Choose u", "Substitution", "", "u=" & toLatex(g) & ",\\quad du=" & toLatex(dg) & "\\,d" & v,
          "The remaining factor " & toPlain(rest) & " equals " & rationalFmt(r.c) & "·u′."),
        mkStep("Rewrite in u and integrate", "Elementary rule", "",
          "\\int " & (if r.c != 1: rationalFmt(r.c) & "\\," else: "") & uForm & "\\,du",
          "Integrate with respect to u."),
        mkStep("Substitute back", "Back-substitution", "", toLatex(anti), "Replace u by " & toPlain(g) & ".")]))
    if n.kind == nkMul:
      let fs = splitProduct(n)
      for i, f in fs:
        var rest: seq[Node]
        for j, h in fs:
          if j != i: rest.add h
        let r = tryOuter(f, productOf(rest))
        if r.ok: return r
    if n.kind == nkDiv and not (n.a.kind == nkNum):
      # p / g^k  →  p · g^(−k)
      if n.b.kind == nkPow and n.b.b.kind == nkNum:
        let r = tryOuter(binary(nkPow, n.b.a, num(-n.b.b.value)), n.a)
        if r.ok: return r
      if n.b.kind == nkFunc and n.b.name == "sqrt":
        let r = tryOuter(binary(nkPow, n.b.a, num(-0.5)), n.a)
        if r.ok: return r

  # ── partial fractions: P(x)/Q(x)
  if n.kind == nkDiv:
    let P = polynomial(simplify(n.a), v, 8)
    let Q = polynomial(simplify(n.b), v, 8)
    if P.ok and Q.ok and Q.c.len >= 3:
      var (quot, rem) = polyDivC(P.c, Q.c)
      var polyPart: Node = num(0)
      var steps: seq[Step]
      if P.c.high >= Q.c.high:
        var qa: seq[float64] = @[0.0]
        for k, c in quot: qa.add c / float(k + 1)
        polyPart = simplify(nodeOfPoly(qa, v))
        steps.add mkStep("Divide the polynomials", "Polynomial long division", toPlain(n),
          polynomialText(quot, v) & " + (" & polynomialText(rem, v) & ")/(" & polynomialText(Q.c, v) & ")",
          "The numerator's degree is not below the denominator's, so divide first.")
      let roots = polyRootsC(Q.c)
      var allReal = true
      for z in roots:
        if abs(z.im) > 1e-8: allReal = false
      var allDistinct = true
      for i in 0 ..< roots.len:
        for j in i + 1 ..< roots.len:
          if abs(roots[i] - roots[j]) < 1e-6: allDistinct = false
      let dQ = polyDerivC(Q.c)
      if allReal and allDistinct:
        var anti = polyPart
        var coefRows: seq[Step]
        var formParts: seq[string]
        for z in roots:
          let r = round(z.re * 1e9) / 1e9
          let A = polyEvalC(rem, r) / polyEvalC(dQ, r)
          if abs(A) < 1e-12: continue
          let lin = linearShift(v, r)
          anti = binary(nkAdd, anti, binary(nkMul, num(A), fnNode("ln", lin)))
          formParts.add "\\frac{" & rationalFmt(A) & "}{" & toLatex(lin) & "}"
          coefRows.add mkStep("Coefficient at " & v & " = " & rationalFmt(r), "Cover-up rule",
            "R(" & rationalFmt(r) & ")/Q′(" & rationalFmt(r) & ")", rationalFmt(A), "For a simple root r, A = R(r)/Q′(r).")
        anti = simplify(anti)
        steps.add mkStep("Factor the denominator", "Real roots", toPlain(n.b),
          roots.mapIt("(" & toPlain(linearShift(v, round(it.re * 1e9) / 1e9)) & ")").join("·"),
          "Every root is real and simple, so each gives one linear factor.")
        steps.add mkStep("Find the partial-fraction coefficients", "Cover-up rule", "", formParts.join("+"), "One coefficient per factor.", coefRows)
        steps.add mkStep("Integrate each term", "Logarithm rule", "", toLatex(anti), "∫ A/(x − r) dx = A·ln|x − r|.")
        return (true, anti, advStep(n, v, "Partial fractions", "Split the rational function into simple fractions and integrate each one.", anti, steps))
      if Q.c.len == 3 and rem.len <= 2:
        # irreducible quadratic: (p x + q)/(a x² + b x + c)
        let a = Q.c[2]
        let b = Q.c[1]
        let c = Q.c[0]
        let disc = 4 * a * c - b * b
        if disc > 1e-12:
          let p = (if rem.len >= 2: rem[1] else: 0.0)
          let q = rem[0]
          let w = sqrt(disc)
          let anti = simplify(binary(nkAdd, polyPart, binary(nkAdd,
            binary(nkMul, num(p / (2 * a)), fnNode("ln", n.b)),
            binary(nkMul, num((2 * q - p * b / a) / w), fnNode("arctan", binary(nkDiv, binary(nkAdd, binary(nkMul, num(2 * a), variable(v)), num(b)), num(w)))))))
          steps.add mkStep("Split off the derivative of the denominator", "Linear numerator over a quadratic", "",
            "px+q=\\frac{p}{2a}(2ax+b)+\\left(q-\\frac{pb}{2a}\\right)", "The first part integrates to a logarithm.")
          steps.add mkStep("Complete the square", "Arctangent rule", "",
            "ax^2+bx+c=\\frac{(2ax+b)^2+(4ac-b^2)}{4a}", "With 4ac − b² = " & rationalFmt(disc) & " > 0 the remainder is an arctangent.")
          return (true, anti, advStep(n, v, "Partial fractions (irreducible quadratic)", "A quadratic with no real roots gives a logarithm plus an arctangent.", anti, steps))
  noAdv()

# ── polynomial equations of degree ≥ 3

proc rationalRoots(c: seq[float64]): seq[float64] =
  ## the rational roots of a polynomial with (scaled) integer coefficients, with multiplicity removed
  var scale = 1.0
  for d in 1 .. 60:
    var ok = true
    for x in c:
      if abs(x * float(d) - round(x * float(d))) > 1e-9: ok = false
    if ok: (scale = float(d); break)
  var ic = c.mapIt(round(it * scale))
  var lo = 0
  while lo < ic.high and abs(ic[lo]) < 0.5: inc lo        # factor out x^lo
  if lo > 0: result.add 0.0
  let a0 = abs(ic[lo])
  let an = abs(ic[^1])
  if a0 > 1e6 or an > 1e6: return
  proc divisors(m: float64): seq[float64] =
    for d in 1 .. int(m):
      if int(m) mod d == 0: result.add float(d)
  for p in divisors(a0):
    for q in divisors(an):
      for r in [p / q, -p / q]:
        if abs(polyEvalC(c, r)) < 1e-9 * max(1.0, abs(c[^1])) and result.allIt(abs(it - r) > 1e-12): result.add r

proc solveHighDegree(n: Node; v: string): tuple[ok: bool, answer: string, steps: seq[Step]] =
  let p = polynomial(simplify(n), v, 8)
  if not p.ok or p.c.high < 3: return (false, "", @[])
  var c = p.c
  let found = rationalRoots(c)
  var steps: seq[Step]
  var labels: seq[(float64, string)]
  var divRows: seq[Step]
  for r in found:
    while c.high >= 1 and abs(polyEvalC(c, r)) < 1e-9 * max(1.0, abs(c[^1])):
      let (q, _) = polyDivC(c, @[-r, 1.0])
      divRows.add mkStep("Divide by (" & toPlain(linearShift(v, r)) & ")", "Synthetic division", polynomialText(c, v), polynomialText(q, v),
        v & " = " & rationalFmt(r) & " is a root, so this factor divides exactly.")
      c = q
    labels.add (r, v & " = " & rationalFmt(r))
  steps.add mkStep("Test the rational candidates", "Rational root theorem", polynomialText(p.c, v) & " = 0",
    (if found.len > 0: found.mapIt(rationalFmt(it)).join(", ") else: "none"),
    "Any rational root p/q has p dividing the constant term and q dividing the leading coefficient.")
  if divRows.len > 0:
    steps.add mkStep("Factor out each rational root", "Factor theorem", polynomialText(p.c, v), polynomialText(c, v), "Deflate the polynomial one root at a time.", divRows)
  if c.high >= 1:
    if c.high <= 2 or (c.high == 4 and abs(c[3]) < 1e-12 and abs(c[1]) < 1e-12):
      let rest = solvePolynomial(nodeOfPoly(c, v), v)
      if not rest.ok: return (false, "", @[])
      steps.add mkStep("Solve the remaining factor", (if c.high == 2: "Quadratic formula" else: "Direct solution"),
        polynomialText(c, v) & " = 0", rest.answer, "The remaining factor has degree " & $c.high & ".")
      for part in rest.answer.split(" or "):
        let t = part.strip
        labels.add (1e300, t)
    else:
      # no rational roots left: report the real roots numerically, clearly marked
      let zs = polyRootsC(c)
      var reals: seq[float64]
      var pairs: seq[Complex64]
      for z in zs:
        if abs(z.im) < 1e-9: reals.add z.re
        elif z.im > 0: pairs.add z
      reals.sort()
      for r in reals: labels.add (r, v & " ≈ " & formatFloat(r, ffDecimal, 6))
      for z in pairs:
        let re = formatFloat(z.re, ffDecimal, 6)
        let im = formatFloat(z.im, ffDecimal, 6)
        labels.add (1e299, v & " ≈ " & re & " - " & im & "*i")
        labels.add (1e300, v & " ≈ " & re & " + " & im & "*i")
      steps.add mkStep("Approximate the remaining roots", "Numerical root finding", polynomialText(c, v) & " = 0",
        (reals.mapIt(formatFloat(it, ffDecimal, 6)) & pairs.mapIt(formatFloat(it.re, ffDecimal, 6) & " ± " & formatFloat(it.im, ffDecimal, 6) & "i")).join(", "),
        "No rational roots remain; the values shown are rounded to 6 decimals (complex roots come in conjugate pairs).")
  labels.sort(proc (a, b: (float64, string)): int = cmp(a[0], b[0]))
  var seen: seq[string]
  for (_, l) in labels:
    if l notin seen: seen.add l
  (true, seen.join(" or "), steps)


# ── inverse Laplace transform of a rational function by partial fractions (residues)

proc taylorAt(c: seq[float64]; r: float64; order: int): seq[float64] =
  ## coefficients of p(r + h) in powers of h, up to h^order
  var d = c
  var fact = 1.0
  for k in 0 .. order:
    result.add polyEvalC(d, r) / fact
    d = polyDerivC(d)
    fact *= float(k + 1)

proc seriesDiv(a, b: seq[float64]; order: int): seq[float64] =
  ## power series a/b up to h^order (b[0] ≠ 0)
  for k in 0 .. order:
    var t = (if k < a.len: a[k] else: 0.0)
    for j in 1 .. k:
      if j < b.len: t -= b[j] * result[k - j]
    result.add t / b[0]

proc inverseLaplaceRational(text: string): tuple[ok: bool, answer: string, detail: string] =
  var node: Node
  try: node = simplify(parseNode(normalizeInput(text)))
  except CatchableError: return (false, "", "")
  if node.kind != nkDiv: return (false, "", "")
  let P = polynomial(simplify(node.a), "s", 10)
  let Q = polynomial(simplify(node.b), "s", 10)
  if not P.ok or not Q.ok or Q.c.high < 1 or P.c.high >= Q.c.high: return (false, "", "")
  # cluster the roots of Q (repeated roots come back as near-equal values)
  let zs = polyRootsC(Q.c)
  var clusters: seq[(Complex64, int)]
  for z in zs:
    var found = false
    for c in clusters.mitems:
      if abs(c[0] - z) < 1e-4: (c[1] += 1; found = true)
    if not found: clusters.add (z, 1)
  var terms: seq[string]
  var used: seq[int]
  proc fr(x: float64): string = rationalFmt(x)
  proc coefTimes(c: float64; body: string): string =
    if abs(c - 1) < 1e-12: body elif abs(c + 1) < 1e-12: "-" & body else: fr(c) & "*" & body
  proc expPart(a: float64): string =
    if abs(a) < 1e-12: "" else: "exp(" & fr(a) & "*t)"
  for i, (z0, m) in clusters:
    if i in used: continue
    if abs(z0.im) < 1e-7:
      let r = round(z0.re * 1e8) / 1e8
      # (s − r)^m F(s) = P(s) / R(s), R = Q / (s − r)^m;  A_k from its Taylor series at r
      var R = Q.c
      for _ in 0 ..< m: R = polyDivC(R, @[-r, 1.0])[0]
      let ser = seriesDiv(taylorAt(P.c, r, m), taylorAt(R, r, m), m - 1)
      for k in 1 .. m:
        let A = ser[m - k]                    # coefficient of 1/(s − r)^k
        if abs(A) < 1e-12: continue
        var fact = 1.0
        for j in 1 ..< k: fact *= float(j)
        let tpow = if k == 1: "" elif k == 2: "t" else: "t^" & $(k - 1)
        var body = @[tpow, expPart(r)].filterIt(it.len > 0).join("*")
        if body.len == 0: body = "1"
        terms.add coefTimes(A / fact, body)
    else:
      if m > 1: return (false, "", "")       # repeated complex roots: not handled
      # pair z, z̄: residue c at z gives 2e^{αt}(Re c·cos βt − Im c·sin βt)
      for j, (w, _) in clusters:
        if j != i and abs(w - conjugate(z0)) < 1e-6: used.add j
      let z = complex64(round(z0.re * 1e8) / 1e8, round(abs(z0.im) * 1e8) / 1e8)
      var num = complex64(0, 0)
      for k in countdown(P.c.high, 0): num = num * z + complex64(P.c[k], 0)
      var den = complex64(0, 0)
      let dq = polyDerivC(Q.c)
      for k in countdown(dq.high, 0): den = den * z + complex64(dq[k], 0)
      let c = num / den
      let a = z.re
      let b = z.im
      let e = expPart(a)
      let cosT = "cos(" & (if abs(b - 1) < 1e-12: "" else: fr(b) & "*") & "t)"
      let sinT = "sin(" & (if abs(b - 1) < 1e-12: "" else: fr(b) & "*") & "t)"
      if abs(2 * c.re) > 1e-12: terms.add coefTimes(2 * c.re, @[e, cosT].filterIt(it.len > 0).join("*"))
      if abs(2 * c.im) > 1e-12: terms.add coefTimes(-2 * c.im, @[e, sinT].filterIt(it.len > 0).join("*"))
  if terms.len == 0: return (false, "", "")
  var answer = terms[0]
  for t in terms[1 .. ^1]: answer.add(if t.startsWith("-"): " - " & t[1 .. ^1] else: " + " & t)
  (true, answer, "partial fractions over the roots of " & polynomialText(Q.c, "s") & ", then L⁻¹{1/(s−r)^k} = t^(k−1)e^(rt)/(k−1)!")
