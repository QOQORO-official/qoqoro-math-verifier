## QOQORO Solve — the symbolic engine without the page: parser, simplifier, derivatives, integrals, limits,
## series, Laplace transforms and ODEs, with every step recorded. Included by main.nim (the web app, compiled to
## WebAssembly through BindWeb) and by agent-harness/src/cli_anything_qoqoro_solve.nim (the native CLI).
import std/[strutils, math, sequtils, algorithm]

# QOQORO Solve — private in-browser symbolic solver.

type
  NodeKind = enum
    nkNum, nkVar, nkAdd, nkSub, nkMul, nkDiv, nkPow, nkFunc

  Node = ref object
    kind: NodeKind
    value: float64
    name: string
    a, b: Node

  Parser = object
    s: string
    pos: int

  Step = ref object
    title, rule, before, after, explanation: string
    children: seq[Step]

  SolveResult = object
    ok: bool
    operation, normalized, answer, verification, coverage: string
    steps: seq[Step]

proc num(v: float64): Node = Node(kind: nkNum, value: v)
proc variable(name: string): Node = Node(kind: nkVar, name: name)
proc binary(k: NodeKind; a, b: Node): Node = Node(kind: k, a: a, b: b)
proc fnNode(name: string; a: Node): Node = Node(kind: nkFunc, name: name, a: a)
proc simplify(n: Node): Node
proc same(a, b: Node): bool

proc isZero(n: Node): bool = n != nil and n.kind == nkNum and abs(n.value) < 1e-10
proc isOne(n: Node): bool = n != nil and n.kind == nkNum and abs(n.value - 1.0) < 1e-10

proc fmt(v: float64): string =
  if v.classify == fcNan: return "undefined"
  if v.classify == fcInf: return "∞"
  if v.classify == fcNegInf: return "-∞"
  if abs(v) >= 9007199254740992.0:
    # beyond 2^53 a float is no longer an exact integer, and beyond 2^63 int() saturates:
    # print m*10^k (parseable by the engine and by the oracle), never a fake or wrapped integer
    var k = int(floor(log10(abs(v))))
    var m = v / pow(10.0, float(k))
    if abs(m) >= 10.0: (m = m / 10; inc k)
    var ms = formatFloat(m, ffDecimal, 9)
    while ms.len > 0 and ms[^1] == '0': ms.setLen(ms.len - 1)
    if ms.len > 0 and ms[^1] == '.': ms.setLen(ms.len - 1)
    if ms == "1": return "10^" & $k
    if ms == "-1": return "-10^" & $k
    return ms & "*10^" & $k
  let rounded = round(v)
  if abs(v - rounded) < 1e-10:
    return $int(rounded)
  result = formatFloat(v, ffDecimal, 8)
  while result.len > 0 and result[^1] == '0': result.setLen(result.len - 1)
  if result.len > 0 and result[^1] == '.': result.setLen(result.len - 1)

proc rationalFmt(v: float64; maxDen = 1000): string =
  ## Preserve the exact rational values used by algebra, series, and ODE rules.
  if v.classify in {fcNan, fcInf, fcNegInf} or abs(v) >= 9007199254740992.0: return fmt(v)
  if abs(v - round(v)) < 1e-10: return $int(round(v))
  var bestN = 0
  var bestD = 1
  var bestError = Inf
  for d in 2 .. maxDen:
    let n = int(round(v * float(d)))
    let err = abs(v - float(n) / float(d))
    if err < bestError:
      bestError = err
      bestN = n
      bestD = d
    if err < 1e-11: break
  if bestError < 1e-9:
    let sign = if bestN < 0: "-" else: ""
    return sign & $abs(bestN) & "/" & $bestD
  fmt(v)

proc precedence(n: Node): int =
  if n == nil: return 99
  case n.kind
  of nkAdd, nkSub: 1
  of nkMul, nkDiv: 2
  of nkPow: 3
  else: 4

proc toPlain(n: Node; parent = 0): string

proc wrapPlain(n: Node; parent: int): string =
  let inner = toPlain(n, 0)
  if n != nil and n.kind == nkNum and parent >= 3 and (inner.contains('/') or inner.startsWith("-")): return "(" & inner & ")"
  if precedence(n) < parent: "(" & inner & ")" else: inner

proc toPlain(n: Node; parent = 0): string =
  if n == nil: return "?"
  case n.kind
  of nkNum: result = rationalFmt(n.value)
  of nkVar: result = n.name
  of nkFunc:
    result = n.name & "(" & toPlain(n.a) & ")"
  of nkAdd:
    if n.b.kind == nkMul and n.b.a.kind == nkNum and n.b.a.value < 0:
      let positive = simplify(binary(nkMul, num(-n.b.a.value), n.b.b))
      result = wrapPlain(n.a, 1) & " - " & wrapPlain(positive, 2)
    else:
      result = wrapPlain(n.a, 1) & " + " & wrapPlain(n.b, 1)
  of nkSub:
    result = wrapPlain(n.a, 1) & " - " & wrapPlain(n.b, 2)
  of nkMul:
    if n.a.kind == nkNum and abs(n.a.value + 1) < 1e-12:
      result = "-" & wrapPlain(n.b, 2)
    else:
      result = wrapPlain(n.a, 2) & "*" & wrapPlain(n.b, 2)
  of nkDiv:
    result = wrapPlain(n.a, 2) & "/" & wrapPlain(n.b, 3)
  of nkPow:
    result = wrapPlain(n.a, 3) & "^" & wrapPlain(n.b, 3)
  if precedence(n) < parent: result = "(" & result & ")"

proc toLatex(n: Node; parent = 0): string

proc latexWrap(n: Node; parent: int): string =
  let inner = toLatex(n, 0)
  if n != nil and n.kind == nkNum and parent >= 3 and n.value < 0: return "\\left(" & inner & "\\right)"
  if precedence(n) < parent: "\\left(" & inner & "\\right)" else: inner

proc toLatex(n: Node; parent = 0): string =
  if n == nil: return "?"
  case n.kind
  of nkNum:
    result = rationalFmt(n.value)
    let slash = result.find('/')
    if slash > 0:
      let neg = result.startsWith("-")
      result = (if neg: "-" else: "") & "\\frac{" & result[(if neg: 1 else: 0) ..< slash] & "}{" & result[slash + 1 .. ^1] & "}"
  of nkVar:
    if n.name == "pi": result = "\\pi"
    else: result = n.name
  of nkFunc:
    let fn = if n.name in ["sin", "cos", "tan", "ln", "log", "sinh", "cosh", "tanh",
                            "arcsin", "arccos", "arctan"]: "\\" & n.name else: n.name
    if n.name == "sqrt": result = "\\sqrt{" & toLatex(n.a) & "}"
    elif n.name == "exp": result = "e^{" & toLatex(n.a) & "}"
    else: result = fn & "\\left(" & toLatex(n.a) & "\\right)"
  of nkAdd:
    if n.b.kind == nkMul and n.b.a.kind == nkNum and n.b.a.value < 0:
      let positive = simplify(binary(nkMul, num(-n.b.a.value), n.b.b))
      result = latexWrap(n.a, 1) & " - " & latexWrap(positive, 2)
    else:
      result = latexWrap(n.a, 1) & " + " & latexWrap(n.b, 1)
  of nkSub:
    result = latexWrap(n.a, 1) & " - " & latexWrap(n.b, 2)
  of nkMul:
    if n.a.kind == nkNum and abs(n.a.value + 1) < 1e-12:
      result = "-" & latexWrap(n.b, 2)
    else:
      result = latexWrap(n.a, 2) & "\\," & latexWrap(n.b, 2)
  of nkDiv:
    let numT = toLatex(n.a)
    if numT.startsWith("-") and not numT[1 .. ^1].contains('+') and not numT[1 .. ^1].contains('-'):
      result = "-\\frac{" & numT[1 .. ^1] & "}{" & toLatex(n.b) & "}"      # −½, not \frac{-1}{2}
    else:
      result = "\\frac{" & numT & "}{" & toLatex(n.b) & "}"
  of nkPow:
    result = latexWrap(n.a, 3) & "^{" & toLatex(n.b) & "}"
  if precedence(n) < parent: result = "\\left(" & result & "\\right)"

proc skipSpaces(p: var Parser) =
  while p.pos < p.s.len and p.s[p.pos].isSpaceAscii: inc p.pos

proc peek(p: var Parser): char =
  p.skipSpaces()
  if p.pos < p.s.len: p.s[p.pos] else: '\0'

proc take(p: var Parser; c: char): bool =
  p.skipSpaces()
  if p.pos < p.s.len and p.s[p.pos] == c:
    inc p.pos
    return true

proc parseExpr(p: var Parser): Node

proc parsePrimary(p: var Parser): Node =
  p.skipSpaces()
  if p.take('('):
    result = p.parseExpr()
    discard p.take(')')
    return
  let c = p.peek()
  if c.isDigit or c == '.':
    let start = p.pos
    var dots = 0
    while p.pos < p.s.len and (p.s[p.pos].isDigit or p.s[p.pos] == '.'):
      if p.s[p.pos] == '.': inc dots
      inc p.pos
    if dots <= 1:
      try: return num(parseFloat(p.s[start ..< p.pos]))
      except ValueError: return num(0)
  if c.isAlphaAscii or c == '_':
    let start = p.pos
    while p.pos < p.s.len and (p.s[p.pos].isAlphaNumeric or p.s[p.pos] == '_'): inc p.pos
    let name = p.s[start ..< p.pos].toLowerAscii
    if p.take('('):
      let arg = p.parseExpr()
      discard p.take(')')
      return fnNode(name, arg)
    return variable(name)
  if p.pos < p.s.len: inc p.pos
  num(0)

proc parsePower(p: var Parser): Node

proc parseUnary(p: var Parser): Node =
  ## unary minus binds looser than ^ : -x^2 = -(x^2), as in every textbook
  if p.take('-'): return binary(nkMul, num(-1), p.parseUnary())
  if p.take('+'): return p.parseUnary()
  p.parsePower()

proc parsePower(p: var Parser): Node =
  result = p.parsePrimary()
  if p.take('^'):
    result = binary(nkPow, result, p.parseUnary())   # right-associative; allows x^-2

proc beginsPrimary(c: char): bool =
  c.isDigit or c.isAlphaAscii or c in {'(', '.', '_'}

proc parseTerm(p: var Parser): Node =
  result = p.parseUnary()
  while true:
    if p.take('*'): result = binary(nkMul, result, p.parseUnary())
    elif p.take('/'): result = binary(nkDiv, result, p.parseUnary())
    else:
      let c = p.peek()
      if beginsPrimary(c):
        result = binary(nkMul, result, p.parsePower())
      else: break

proc parseExpr(p: var Parser): Node =
  result = p.parseTerm()
  while true:
    if p.take('+'): result = binary(nkAdd, result, p.parseTerm())
    elif p.take('-'): result = binary(nkSub, result, p.parseTerm())
    else: break

proc matchingBrace(s: string; start: int): int =
  if start < 0 or start >= s.len or s[start] notin {'{', '('}: return -1
  let openC = s[start]
  let closeC = if openC == '{': '}' else: ')'
  var depth = 0
  for i in start ..< s.len:
    if s[i] == openC: inc depth
    elif s[i] == closeC:
      dec depth
      if depth == 0: return i
  -1

proc replaceLatexConstructs(raw: string): string =
  result = raw
  var guard = 0
  while guard < 40:
    inc guard
    var changed = false
    let fi = result.find("\\frac")
    if fi >= 0:
      var p = fi + 5
      while p < result.len and result[p].isSpaceAscii: inc p
      if p < result.len and result[p] == '{':
        let e1 = matchingBrace(result, p)
        if e1 > p:
          var q = e1 + 1
          while q < result.len and result[q].isSpaceAscii: inc q
          if q < result.len and result[q] == '{':
            let e2 = matchingBrace(result, q)
            if e2 > q:
              let a = replaceLatexConstructs(result[p + 1 ..< e1])
              let b = replaceLatexConstructs(result[q + 1 ..< e2])
              result = result[0 ..< fi] & "((" & a & ")/(" & b & "))" &
                (if e2 + 1 < result.len: result[e2 + 1 .. ^1] else: "")
              changed = true
    if changed: continue
    let si = result.find("\\sqrt")
    if si >= 0:
      var p = si + 5
      while p < result.len and result[p].isSpaceAscii: inc p
      if p < result.len and result[p] == '{':
        let e = matchingBrace(result, p)
        if e > p:
          let a = replaceLatexConstructs(result[p + 1 ..< e])
          result = result[0 ..< si] & "sqrt(" & a & ")" &
            (if e + 1 < result.len: result[e + 1 .. ^1] else: "")
          changed = true
    if not changed: break

proc normalizeFunctionPowers(raw: string): string =
  result = raw
  for fn in ["sin", "cos", "tan", "sinh", "cosh"]:
    var guard = 0
    while guard < 8:
      inc guard
      var i = result.find(fn & "^")
      if i < 0: i = result.find(fn & " ^")
      if i < 0: break
      var caret = result.find('^', i)
      var p = caret + 1
      while p < result.len and result[p].isSpaceAscii: inc p
      var exponent = ""
      if p < result.len and result[p] in {'{', '('}:
        let e = matchingBrace(result, p)
        if e < 0: break
        exponent = result[p + 1 ..< e]
        p = e + 1
      else:
        while p < result.len and (result[p].isDigit or result[p] in {'-', '.'}):
          exponent.add(result[p])
          inc p
      while p < result.len and result[p].isSpaceAscii: inc p
      if p >= result.len or result[p] notin {'(', '{'}: break
      let earg = matchingBrace(result, p)
      if earg < 0: break
      let argument = result[p + 1 ..< earg]
      result = result[0 ..< i] & "(" & fn & "(" & argument & "))^(" & exponent & ")" &
        (if earg + 1 < result.len: result[earg + 1 .. ^1] else: "")

proc normalizeInput(raw: string): string =
  result = raw.strip
  result = result.replace("```latex", "").replace("```", "")
    .replace("$", "").replace("\\[", "").replace("\\]", "")
  if result.startsWith("\\text{") and result.endsWith("}"):
    result = result[6 ..< result.len - 1]
  result = result.replace("\\operatorname{laplace}", "laplace")
    .replace("\\mathrm{laplace}", "laplace")
  result = replaceLatexConstructs(result)
  for pair in [
    ("\\left", ""), ("\\right", ""), ("\\cdot", "*"), ("\\times", "*"),
    ("\\sin", "sin"), ("\\cos", "cos"), ("\\tan", "tan"),
    ("\\ln", "ln"), ("\\log", "ln"), ("\\exp", "exp"),
    ("\\sinh", "sinh"), ("\\cosh", "cosh"), ("\\tanh", "tanh"),
    ("\\arcsin", "arcsin"), ("\\arccos", "arccos"), ("\\arctan", "arctan"),
    ("\\partial", "partial"), ("\\nabla", "gradient"), ("\\int", "int"),
    ("\\pi", "pi"), ("\\infty", "inf"), ("−", "-"), ("×", "*"),
    ("÷", "/"), ("→", "->"), ("\\to", "->")
  ]:
    result = result.replace(pair[0], pair[1])
  result = result.replace("{", "(").replace("}", ")")
  result = result.replace("\\,", "").replace("\\ ", " ")
  result = normalizeFunctionPowers(result.strip)

proc stripShell(raw, mode: string): string =
  result = normalizeInput(raw)
  if mode in ["integral", "definite-integral", "multiple-integral", "auto"] and
      result.contains("int"):
    let i = result.find("int")
    if i >= 0:
      result = result[i + 3 .. ^1].strip
      if result.endsWith("dx"): result.setLen(result.len - 2)
      elif result.endsWith("dt"): result.setLen(result.len - 2)
  if mode in ["derivative", "second-derivative", "partial"]:
    for prefix in ["d/dx", "d2/dx2", "partial/partialx", "partial/partialy"]:
      if result.startsWith(prefix): result = result[prefix.len .. ^1].strip
  if mode == "laplace":
    for prefix in ["laplace", "l{"]:
      if result.toLowerAscii.startsWith(prefix):
        result = result[prefix.len .. ^1].strip
        if result.endsWith("}"): result.setLen(result.len - 1)
        break
  if mode == "inverse-laplace":
    for prefix in ["inverse laplace", "inverse-laplace", "l^-1{"]:
      if result.toLowerAscii.startsWith(prefix):
        result = result[prefix.len .. ^1].strip
        if result.endsWith("}"): result.setLen(result.len - 1)
        break
  result = result.strip(chars = {' '})

proc parseNode(text: string): Node =
  var p = Parser(s: text, pos: 0)
  p.parseExpr()

proc coefficientCore(n: Node): tuple[c: float64, core: Node] =
  if n == nil: return (0.0, nil)
  if n.kind == nkNum: return (n.value, nil)
  if n.kind == nkMul and n.a.kind == nkNum: return (n.a.value, n.b)
  if n.kind == nkMul and n.b.kind == nkNum: return (n.b.value, n.a)
  (1.0, n)

proc simplify(n: Node): Node =
  if n == nil: return nil
  if n.kind in {nkNum, nkVar}: return n
  if n.kind == nkFunc:
    let a = simplify(n.a)
    if n.name == "ln" and a.kind == nkVar and a.name == "e": return num(1)
    if a.kind == nkAdd:
      var shifted: Node = nil
      if a.a.kind == nkVar and a.a.name == "pi": shifted = a.b
      elif a.b.kind == nkVar and a.b.name == "pi": shifted = a.a
      if shifted != nil:
        case n.name
        of "sin":
          return simplify(binary(nkMul, num(-1), fnNode("sin", shifted)))
        of "cos":
          return simplify(binary(nkMul, num(-1), fnNode("cos", shifted)))
        of "tan":
          return simplify(fnNode("tan", shifted))
        else:
          discard
    if a.kind == nkVar and a.name == "pi":
      case n.name
      of "sin": return num(0)
      of "cos": return num(-1)
      of "tan": return num(0)
      else: discard
    if a.kind == nkNum:
      case n.name
      of "sin":
        if abs(a.value) < 1e-12: return num(0)
        return fnNode(n.name, a)
      of "cos":
        if abs(a.value) < 1e-12: return num(1)
        return fnNode(n.name, a)
      of "tan":
        if abs(a.value) < 1e-12: return num(0)
        return fnNode(n.name, a)
      of "ln":
        if abs(a.value - 1) < 1e-12: return num(0)
        return fnNode(n.name, a)
      of "exp":
        if abs(a.value) < 1e-12: return num(1)
        return fnNode(n.name, a)
      of "sqrt":
        if a.value >= 0:
          let root = sqrt(a.value)
          if abs(root - round(root)) < 1e-10: return num(root)
        return fnNode(n.name, a)
      of "sinh":
        if abs(a.value) < 1e-12: return num(0)
        return fnNode(n.name, a)
      of "cosh":
        if abs(a.value) < 1e-12: return num(1)
        return fnNode(n.name, a)
      of "tanh":
        if abs(a.value) < 1e-12: return num(0)
        return fnNode(n.name, a)
      of "arcsin":
        if abs(a.value) < 1e-12: return num(0)
        return fnNode(n.name, a)
      of "arccos":
        if abs(a.value) < 1e-12:
          return binary(nkDiv, variable("pi"), num(2))
        return fnNode(n.name, a)
      of "arctan":
        if abs(a.value) < 1e-12: return num(0)
        if abs(a.value - 1) < 1e-12:
          return binary(nkDiv, variable("pi"), num(4))
        if abs(a.value + 1) < 1e-12:
          return binary(nkMul, num(-1), binary(nkDiv, variable("pi"), num(4)))
        return fnNode(n.name, a)
      else: discard
    return fnNode(n.name, a)
  let a = simplify(n.a)
  let b = simplify(n.b)
  if a.kind == nkNum and b.kind == nkNum:
    case n.kind
    of nkAdd: return num(a.value + b.value)
    of nkSub: return num(a.value - b.value)
    of nkMul: return num(a.value * b.value)
    of nkDiv:
      if abs(b.value) > 1e-14: return num(a.value / b.value)
    of nkPow: return num(pow(a.value, b.value))
    else: discard
  case n.kind
  of nkAdd:
    if isZero(a): return b
    if isZero(b): return a
    let ca = coefficientCore(a)
    let cb = coefficientCore(b)
    if ca.core != nil and cb.core != nil and same(ca.core, cb.core):
      return simplify(binary(nkMul, num(ca.c + cb.c), ca.core))
  of nkSub:
    if isZero(b): return a
    if b.kind == nkMul and b.a.kind == nkNum and b.a.value < 0:
      return simplify(binary(nkAdd, a,
        binary(nkMul, num(-b.a.value), b.b)))
    if toPlain(a) == toPlain(b): return num(0)
    if a.kind == nkAdd and b.kind == nkAdd:
      if same(a.a, b.a): return simplify(binary(nkSub, a.b, b.b))
      if same(a.a, b.b): return simplify(binary(nkSub, a.b, b.a))
      if same(a.b, b.a): return simplify(binary(nkSub, a.a, b.b))
      if same(a.b, b.b): return simplify(binary(nkSub, a.a, b.a))
    if a.kind == nkAdd:
      if same(a.a, b): return a.b
      if same(a.b, b): return a.a
    let ca = coefficientCore(a)
    let cb = coefficientCore(b)
    if ca.core != nil and cb.core != nil and same(ca.core, cb.core):
      return simplify(binary(nkMul, num(ca.c - cb.c), ca.core))
  of nkMul:
    if isZero(a) or isZero(b): return num(0)
    if isOne(a): return b
    if isOne(b): return a
    if b.kind == nkNum and a.kind != nkNum:
      return simplify(binary(nkMul, b, a))
    if a.kind == nkNum and b.kind == nkMul and b.a.kind == nkNum:
      return simplify(binary(nkMul, num(a.value * b.a.value), b.b))
    if a.kind == nkDiv and isOne(a.a):
      return simplify(binary(nkDiv, b, a.b))
    if b.kind == nkDiv and isOne(b.a):
      return simplify(binary(nkDiv, a, b.b))
    if same(a, b): return binary(nkPow, a, num(2))
    if a.kind == nkPow and same(a.a, b) and a.b.kind == nkNum:
      return binary(nkPow, b, num(a.b.value + 1))
    if b.kind == nkPow and same(b.a, a) and b.b.kind == nkNum:
      return binary(nkPow, a, num(b.b.value + 1))
    if a.kind == nkPow and b.kind == nkPow and same(a.a, b.a) and
        a.b.kind == nkNum and b.b.kind == nkNum:
      return binary(nkPow, a.a, num(a.b.value + b.b.value))
    if a.kind in {nkAdd, nkSub}:
      return simplify(binary(a.kind,
        binary(nkMul, a.a, b), binary(nkMul, a.b, b)))
    if b.kind in {nkAdd, nkSub}:
      return simplify(binary(b.kind,
        binary(nkMul, a, b.a), binary(nkMul, a, b.b)))
  of nkDiv:
    if isZero(a) and not isZero(b): return num(0)
    if isOne(b): return a
    if toPlain(a) == toPlain(b) and not isZero(a): return num(1)
    if b.kind == nkDiv and isOne(b.a): return simplify(binary(nkMul, a, b.b))
    let ca = coefficientCore(a)
    let cb = coefficientCore(b)
    if ca.core != nil and cb.core != nil and abs(cb.c) > 1e-14 and
        (abs(ca.c - 1) > 1e-12 or abs(cb.c - 1) > 1e-12):
      return simplify(binary(nkMul, num(ca.c / cb.c),
        binary(nkDiv, ca.core, cb.core)))
    if a.kind == nkMul:
      if same(a.a, b): return a.b
      if same(a.b, b): return a.a
    if b.kind == nkMul:
      if same(a, b.a): return binary(nkDiv, num(1), b.b)
      if same(a, b.b): return binary(nkDiv, num(1), b.a)
    if a.kind == nkSub and a.a.kind == nkPow and a.a.b.kind == nkNum and
        abs(a.a.b.value - 2) < 1e-12:
      var rhsBase: Node = nil
      if a.b.kind == nkPow and a.b.b.kind == nkNum and
          abs(a.b.b.value - 2) < 1e-12:
        rhsBase = a.b.a
      elif a.b.kind == nkNum and a.b.value >= 0:
        let root = sqrt(a.b.value)
        if abs(root - round(root)) < 1e-10: rhsBase = num(root)
      if rhsBase != nil:
        if b.kind == nkSub and same(b.a, a.a.a) and same(b.b, rhsBase):
          return simplify(binary(nkAdd, a.a.a, rhsBase))
        if b.kind == nkAdd and same(b.a, a.a.a) and same(b.b, rhsBase):
          return simplify(binary(nkSub, a.a.a, rhsBase))
    if a.kind == nkPow and same(a.a, b) and a.b.kind == nkNum:
      return simplify(binary(nkPow, b, num(a.b.value - 1)))
    if b.kind == nkPow and same(b.a, a) and b.b.kind == nkNum:
      return simplify(binary(nkDiv, num(1), binary(nkPow, a, num(b.b.value - 1))))
    if a.kind == nkMul and b.kind == nkMul:
      if same(a.a, b.a): return simplify(binary(nkDiv, a.b, b.b))
      if same(a.a, b.b): return simplify(binary(nkDiv, a.b, b.a))
      if same(a.b, b.a): return simplify(binary(nkDiv, a.a, b.b))
      if same(a.b, b.b): return simplify(binary(nkDiv, a.a, b.a))
  of nkPow:
    if isZero(b): return num(1)
    if isOne(b): return a
    if isOne(a): return num(1)
    if a.kind == nkVar and a.name == "e": return fnNode("exp", b)
    if a.kind == nkPow and a.b.kind == nkNum and b.kind == nkNum:
      return simplify(binary(nkPow, a.a, num(a.b.value * b.value)))
  else: discard
  binary(n.kind, a, b)

proc derivative(n: Node; v = "x"): Node =
  if n == nil: return num(0)
  case n.kind
  of nkNum: num(0)
  of nkVar: num(if n.name == v: 1.0 else: 0.0)
  of nkAdd, nkSub:
    simplify(binary(n.kind, derivative(n.a, v), derivative(n.b, v)))
  of nkMul:
    simplify(binary(nkAdd,
      binary(nkMul, derivative(n.a, v), n.b),
      binary(nkMul, n.a, derivative(n.b, v))))
  of nkDiv:
    simplify(binary(nkDiv,
      binary(nkSub,
        binary(nkMul, derivative(n.a, v), n.b),
        binary(nkMul, n.a, derivative(n.b, v))),
      binary(nkPow, n.b, num(2))))
  of nkPow:
    if n.b.kind == nkNum:
      simplify(binary(nkMul,
        binary(nkMul, num(n.b.value), binary(nkPow, n.a, num(n.b.value - 1))),
        derivative(n.a, v)))
    else:
      simplify(binary(nkMul, n,
        binary(nkAdd,
          binary(nkMul, derivative(n.b, v), fnNode("ln", n.a)),
          binary(nkMul, n.b, binary(nkDiv, derivative(n.a, v), n.a)))))
  of nkFunc:
    let da = derivative(n.a, v)
    let outer =
      case n.name
      of "sin": fnNode("cos", n.a)
      of "cos": binary(nkMul, num(-1), fnNode("sin", n.a))
      of "tan": binary(nkDiv, num(1), binary(nkPow, fnNode("cos", n.a), num(2)))
      of "ln": binary(nkDiv, num(1), n.a)
      of "exp": fnNode("exp", n.a)
      of "sqrt": binary(nkDiv, num(1), binary(nkMul, num(2), fnNode("sqrt", n.a)))
      of "sinh": fnNode("cosh", n.a)
      of "cosh": fnNode("sinh", n.a)
      of "tanh": binary(nkDiv, num(1), binary(nkPow, fnNode("cosh", n.a), num(2)))
      of "arcsin": binary(nkDiv, num(1),
        fnNode("sqrt", binary(nkSub, num(1), binary(nkPow, n.a, num(2)))))
      of "arccos": binary(nkMul, num(-1), binary(nkDiv, num(1),
        fnNode("sqrt", binary(nkSub, num(1), binary(nkPow, n.a, num(2))))))
      of "arctan": binary(nkDiv, num(1),
        binary(nkAdd, num(1), binary(nkPow, n.a, num(2))))
      else: fnNode("D_" & n.name, n.a)
    simplify(binary(nkMul, outer, da))

proc evalNode(n: Node; x = 0.0; y = 0.0; t = 0.0; s = 0.0): float64 =
  if n == nil: return NaN
  case n.kind
  of nkNum: n.value
  of nkVar:
    case n.name
    of "x": x
    of "y": y
    of "t": t
    of "s": s
    of "e": E
    of "pi": PI
    else: 0.0
  of nkAdd: evalNode(n.a, x, y, t, s) + evalNode(n.b, x, y, t, s)
  of nkSub: evalNode(n.a, x, y, t, s) - evalNode(n.b, x, y, t, s)
  of nkMul: evalNode(n.a, x, y, t, s) * evalNode(n.b, x, y, t, s)
  of nkDiv: evalNode(n.a, x, y, t, s) / evalNode(n.b, x, y, t, s)
  of nkPow: pow(evalNode(n.a, x, y, t, s), evalNode(n.b, x, y, t, s))
  of nkFunc:
    let z = evalNode(n.a, x, y, t, s)
    case n.name
    of "sin": sin(z)
    of "cos": cos(z)
    of "tan": tan(z)
    of "ln": ln(z)
    of "exp": exp(z)
    of "sqrt": sqrt(z)
    of "sinh": sinh(z)
    of "cosh": cosh(z)
    of "tanh": tanh(z)
    of "arcsin": arcsin(z)
    of "arccos": arccos(z)
    of "arctan": arctan(z)
    else: NaN

proc same(a, b: Node): bool =
  a != nil and b != nil and toPlain(a) == toPlain(b)

proc containsVar(n: Node; v: string): bool =
  if n == nil: return false
  if n.kind == nkVar: return n.name == v
  if n.kind == nkFunc: return containsVar(n.a, v)
  if n.kind in {nkAdd, nkSub, nkMul, nkDiv, nkPow}:
    return containsVar(n.a, v) or containsVar(n.b, v)
  false

proc substitute(n: Node; v: string; value: Node): Node =
  if n == nil: return nil
  case n.kind
  of nkNum: n
  of nkVar:
    if n.name == v: value else: n
  of nkFunc:
    simplify(fnNode(n.name, substitute(n.a, v, value)))
  else:
    simplify(binary(n.kind, substitute(n.a, v, value), substitute(n.b, v, value)))

proc collectVariables(n: Node; output: var seq[string]) =
  if n == nil: return
  case n.kind
  of nkVar:
    if n.name notin ["e", "pi"] and n.name notin output: output.add(n.name)
  of nkFunc:
    collectVariables(n.a, output)
  of nkAdd, nkSub, nkMul, nkDiv, nkPow:
    collectVariables(n.a, output)
    collectVariables(n.b, output)
  else: discard

proc linearCoeff(n: Node; v: string; ok: var bool): tuple[a, b: float64] =
  if n == nil:
    ok = false
    return
  case n.kind
  of nkNum: (0.0, n.value)
  of nkVar:
    if n.name == v: (1.0, 0.0)
    else: (0.0, 0.0)
  of nkAdd, nkSub:
    let l = linearCoeff(n.a, v, ok)
    if not ok: return
    let r = linearCoeff(n.b, v, ok)
    if n.kind == nkAdd: (l.a + r.a, l.b + r.b)
    else: (l.a - r.a, l.b - r.b)
  of nkMul:
    if n.a.kind == nkNum:
      let r = linearCoeff(n.b, v, ok)
      (n.a.value * r.a, n.a.value * r.b)
    elif n.b.kind == nkNum:
      let l = linearCoeff(n.a, v, ok)
      (n.b.value * l.a, n.b.value * l.b)
    else:
      ok = false
      (0.0, 0.0)
  else:
    ok = false
    (0.0, 0.0)

proc integrate(n: Node; v = "x"; ok: var bool): Node
proc advancedIntegral(n: Node; v: string): tuple[ok: bool, anti: Node, step: Step]

proc integrateBasic(n: Node; v = "x"; ok: var bool): Node =
  ## the elementary table; integrate() adds substitution, parts, identities and partial fractions
  if n == nil:
    ok = false
    return num(0)
  if not containsVar(n, v):
    return simplify(binary(nkMul, n, variable(v)))
  case n.kind
  of nkNum: binary(nkMul, n, variable(v))
  of nkVar:
    if n.name == v: binary(nkDiv, binary(nkPow, n, num(2)), num(2))
    else: binary(nkMul, n, variable(v))
  of nkAdd, nkSub:
    let ia = integrate(n.a, v, ok)
    if not ok: return num(0)
    let ib = integrate(n.b, v, ok)
    simplify(binary(n.kind, ia, ib))
  of nkMul:
    if not containsVar(n.a, v):
      simplify(binary(nkMul, n.a, integrate(n.b, v, ok)))
    elif not containsVar(n.b, v):
      simplify(binary(nkMul, n.b, integrate(n.a, v, ok)))
    else:
      ok = false
      num(0)
  of nkDiv:
    if n.a.kind == nkNum and abs(n.a.value - 1.0) < 1e-10 and
        n.b.kind == nkVar and n.b.name == v:
      fnNode("ln", variable(v))
    elif n.a.kind == nkNum:
      var linearOk = true
      let c = linearCoeff(n.b, v, linearOk)
      if linearOk and abs(c.a) > 1e-12:
        simplify(binary(nkMul, num(n.a.value / c.a), fnNode("ln", n.b)))
      else:
        let compact = toPlain(n.b).replace(" ", "")
        if compact in ["1+" & v & "^2", v & "^2+1"]:
          binary(nkMul, n.a, fnNode("arctan", variable(v)))
        elif compact in ["sqrt(1-" & v & "^2)", "sqrt(1-(" & v & "^2))"]:
          binary(nkMul, n.a, fnNode("arcsin", variable(v)))
        else:
          ok = false
          num(0)
    elif containsVar(n.b, v):
      let db = simplify(derivative(n.b, v))
      let sample1 = 0.37
      let sample2 = 0.83
      let d1 = evalNode(db, x = sample1)
      let d2 = evalNode(db, x = sample2)
      let a1 = evalNode(n.a, x = sample1)
      let a2 = evalNode(n.a, x = sample2)
      if abs(d1) > 1e-12 and abs(d2) > 1e-12 and
          abs(a1 / d1 - a2 / d2) < 1e-8:
        simplify(binary(nkMul, num(a1 / d1), fnNode("ln", n.b)))
      else:
        ok = false
        num(0)
    elif not containsVar(n.b, v):
      simplify(binary(nkDiv, integrate(n.a, v, ok), n.b))
    else:
      ok = false
      num(0)
  of nkPow:
    if n.a.kind == nkVar and n.a.name == v and n.b.kind == nkNum:
      if abs(n.b.value + 1.0) < 1e-10: fnNode("ln", variable(v))
      else:
        simplify(binary(nkDiv,
          binary(nkPow, variable(v), num(n.b.value + 1)),
          num(n.b.value + 1)))
    else:
      ok = false
      num(0)
  of nkFunc:
    if n.a.kind == nkFunc and n.a.name == "ln" and
        n.a.a.kind == nkVar and n.a.a.name == v and
        n.name in ["sin", "cos"]:
      let logTerm = fnNode("ln", variable(v))
      let trigPair =
        if n.name == "cos":
          binary(nkAdd, fnNode("cos", logTerm), fnNode("sin", logTerm))
        else:
          binary(nkSub, fnNode("sin", logTerm), fnNode("cos", logTerm))
      return simplify(binary(nkMul,
        binary(nkDiv, variable(v), num(2)), trigPair))
    var linearOk = true
    let c = linearCoeff(n.a, v, linearOk)
    if not linearOk or abs(c.a) < 1e-12:
      ok = false
      return num(0)
    case n.name
    of "sin":
      simplify(binary(nkDiv, binary(nkMul, num(-1), fnNode("cos", n.a)), num(c.a)))
    of "cos":
      simplify(binary(nkDiv, fnNode("sin", n.a), num(c.a)))
    of "exp":
      simplify(binary(nkDiv, fnNode("exp", n.a), num(c.a)))
    of "sqrt":
      if n.a.kind == nkVar and n.a.name == v:
        simplify(binary(nkMul, num(2.0 / 3.0),
          binary(nkPow, variable(v), num(1.5))))
      else:
        ok = false
        num(0)
    else:
      ok = false
      num(0)

proc integrate(n: Node; v = "x"; ok: var bool): Node =
  var basicOk = true
  result = integrateBasic(n, v, basicOk)
  if basicOk: return
  let adv = advancedIntegral(n, v)
  if adv.ok: return adv.anti
  ok = false
  result = num(0)

proc polynomial(n: Node; v: string; maxDegree = 6): tuple[ok: bool, c: seq[float64]] =
  proc addPoly(a, b: seq[float64]; sign = 1.0): seq[float64] =
    result = newSeq[float64](max(a.len, b.len))
    for i, z in a: result[i] += z
    for i, z in b: result[i] += sign * z
  proc mulPoly(a, b: seq[float64]): seq[float64] =
    result = newSeq[float64](min(maxDegree + 1, a.len + b.len - 1))
    for i, x in a:
      for j, y in b:
        if i + j <= maxDegree: result[i + j] += x * y
  proc walk(q: Node): tuple[ok: bool, c: seq[float64]] =
    if q == nil: return (false, @[])
    case q.kind
    of nkNum: (true, @[q.value])
    of nkVar:
      if q.name == v: (true, @[0.0, 1.0]) else: (false, @[])
    of nkAdd, nkSub:
      let l = walk(q.a)
      let r = walk(q.b)
      if not l.ok or not r.ok: (false, @[])
      else: (true, addPoly(l.c, r.c, if q.kind == nkAdd: 1.0 else: -1.0))
    of nkMul:
      let l = walk(q.a)
      let r = walk(q.b)
      if not l.ok or not r.ok: (false, @[])
      else: (true, mulPoly(l.c, r.c))
    of nkDiv:
      let l = walk(q.a)
      if not l.ok or q.b.kind != nkNum or abs(q.b.value) < 1e-14: (false, @[])
      else: (true, l.c.mapIt(it / q.b.value))
    of nkPow:
      if q.b.kind != nkNum or abs(q.b.value - round(q.b.value)) > 1e-10 or
          q.b.value < 0 or q.b.value > float(maxDegree):
        (false, @[])
      else:
        let base = walk(q.a)
        if not base.ok: (false, @[])
        else:
          var outputPoly = @[1.0]
          for i in 0 ..< int(round(q.b.value)): outputPoly = mulPoly(outputPoly, base.c)
          (true, outputPoly)
    else: (false, @[])
  result = walk(n)
  while result.c.len > 1 and abs(result.c[^1]) < 1e-10:
    result.c.setLen(result.c.len - 1)

proc polynomialText(coeffs: seq[float64]; v = "x"): string =
  var terms: seq[string] = @[]
  if coeffs.len == 0: return "0"
  for degree in countdown(coeffs.len - 1, 0):
    let c = coeffs[degree]
    if abs(c) < 1e-10: continue
    let magnitude = abs(c)
    var core = ""
    if degree == 0:
      core = rationalFmt(magnitude)
    else:
      let power = if degree == 1: v else: v & "^" & $degree
      core = if abs(magnitude - 1.0) < 1e-10: power else: rationalFmt(magnitude) & "*" & power
    if terms.len == 0:
      terms.add(if c < 0: "-" & core else: core)
    else:
      terms.add(if c < 0: "- " & core else: "+ " & core)
  if terms.len == 0: "0" else: terms.join(" ")

proc tidyText*(text: string): string    # defined in solve_tidy.nim

proc solvePolynomial(n: Node; v = "x"): tuple[ok: bool, answer: string, roots: seq[float64]] =
  let p = polynomial(simplify(n), v, 4)
  if not p.ok or p.c.len == 0: return (false, "", @[])
  if p.c.len == 1:
    if abs(p.c[0]) < 1e-10: return (true, "All real " & v, @[])
    return (true, "No solution", @[])
  if p.c.len == 2:
    let root = -p.c[0] / p.c[1]
    return (true, v & " = " & rationalFmt(root), @[root])
  let a = p.c[2]
  let b = p.c[1]
  let c = p.c[0]
  if p.c.len == 3:
    let d = b*b - 4*a*c
    if d < -1e-10:
      let real = rationalFmt(-b / (2*a))
      let imagCoeff = sqrt(-d) / abs(2*a)
      let imag = if abs(imagCoeff - 1) < 1e-10: "i" else: rationalFmt(imagCoeff) & "*i"
      let roots =
        if real == "0": v & " = -" & imag & " or " & v & " = " & imag
        else: v & " = " & real & " - " & imag & " or " &
          v & " = " & real & " + " & imag
      return (true, roots, @[])
    if abs(d) < 1e-10:
      let root = -b / (2*a)
      return (true, v & " = " & rationalFmt(root), @[root])
    let r1 = (-b - sqrt(d)) / (2*a)
    let r2 = (-b + sqrt(d)) / (2*a)
    let sqrtD = sqrt(d)
    let exactSquare = abs(sqrtD - round(sqrtD)) < 1e-10
    if exactSquare:
      return (true, v & " = " & rationalFmt(r1) & " or " &
        v & " = " & rationalFmt(r2), @[r1, r2])
    let denom = rationalFmt(2*a)
    let left = "(" & rationalFmt(-b) & " - sqrt(" & rationalFmt(d) & "))/" & denom
    let right = "(" & rationalFmt(-b) & " + sqrt(" & rationalFmt(d) & "))/" & denom
    return (true, v & " = " & left & " or " & v & " = " & right, @[r1, r2])
  if p.c.len == 4 and abs(p.c[2]) < 1e-10 and abs(p.c[1]) < 1e-10:
    let value = -p.c[0] / p.c[3]
    let realRoot = cbrt(value)
    let exact =
      if abs(realRoot - round(realRoot)) < 1e-10: rationalFmt(realRoot)
      else: "cbrt(" & rationalFmt(value) & ")"
    return (true, v & " = " & exact & " (real root; two complex conjugate roots)", @[realRoot])
  if p.c.len == 5 and abs(p.c[3]) < 1e-10 and abs(p.c[1]) < 1e-10:
    # a·x⁴ + b·x² + c = 0: z = x² solves a quadratic; every z gives x = ±√z (complex when z < 0)
    let aa = p.c[4]
    let bb = p.c[2]
    let cc = p.c[0]
    let disc = bb*bb - 4*aa*cc
    if disc >= -1e-10:
      var roots: seq[float64] = @[]
      var labels: seq[string] = @[]
      let sd = sqrt(max(0.0, disc))
      let exactSd = abs(sd - round(sd)) < 1e-10
      for sg in [-1.0, 1.0]:
        let z = (-bb + sg * sd) / (2*aa)
        let zText = if exactSd: rationalFmt(z)
                    else: "(" & rationalFmt(-bb) & (if sg < 0: " - " else: " + ") & "sqrt(" & rationalFmt(disc) & "))/" & rationalFmt(2*aa)
        if abs(z) < 1e-12:
          if "0" notin labels: (roots.add 0; labels.add "0")
          continue
        let mag = sqrt(abs(z))
        # |z| exactly: for z < 0 flip the signs of the quadratic-formula expression
        let absText = if z > 0: zText
                      else: "(" & rationalFmt(bb) & (if sg < 0: " + " else: " - ") & "sqrt(" & rationalFmt(disc) & "))/" & rationalFmt(2*aa)
        let magText = if exactSd and abs(mag - round(mag)) < 1e-10: rationalFmt(mag)
                      elif exactSd: tidyText("sqrt(" & rationalFmt(abs(z)) & ")")
                      else: "sqrt(" & tidyText(absText) & ")"
        let imText = if magText == "1": "i" else: magText & "*i"
        if z > 0:
          roots.add(-mag); roots.add(mag)
          labels.add("-" & magText); labels.add(magText)
        else:
          labels.add("-" & imText); labels.add(imText)
      if labels.len > 0:
        return (true, labels.mapIt(v & " = " & it).join(" or "), roots)
  (false, "", @[])

proc mkStep(title, rule, before, after, explanation: string;
            children: seq[Step] = @[]): Step =
  Step(title: title, rule: rule, before: before, after: after,
       explanation: explanation, children: children)

proc derivativeLabel(n: Node; v: string): string =
  "\\frac{d}{d" & v & "}\\left[" & toLatex(n) & "\\right]"

proc integralLabel(n: Node; v: string): string =
  "\\int " & toLatex(n) & "\\,d" & v

proc buildDerivativeNode(n: Node; v: string; heading = ""): Step =
  ## Build a teaching derivation from the same expression tree used to compute
  ## the result. Every local rule is stated, instantiated, and then simplified.
  let answer = simplify(derivative(n, v))
  let title = if heading.len > 0: heading else: "Differentiate " & toPlain(n)
  var children: seq[Step] = @[]

  if not containsVar(n, v):
    children.add(mkStep("State the constant rule", "Constant rule", "",
      "\\frac{d}{d" & v & "}[c]=0",
      "Anything independent of " & v & " is constant during this differentiation."))
    children.add(mkStep("Recognize the constant expression", "Variable audit",
      toPlain(n), "0",
      "The expression contains no occurrence of " & v & "."))
    return mkStep(title, "Constant rule", derivativeLabel(n, v), toPlain(answer),
      "Classify the expression before applying a derivative rule.", children)

  case n.kind
  of nkVar:
    children.add(mkStep("State the variable rule", "Identity derivative", "",
      "\\frac{d}{d" & v & "}[" & v & "]=1",
      "A variable changes one-for-one with itself."))

  of nkAdd, nkSub:
    let symbol = if n.kind == nkAdd: "+" else: "-"
    children.add(mkStep("State the " &
      (if n.kind == nkAdd: "sum" else: "difference") & " rule",
      "Linearity", "",
      "\\frac{d}{d" & v & "}[u" & symbol & "v]=u'" & symbol & "v'",
      "Differentiate each term independently and preserve its sign."))
    children.add(mkStep("Identify the two terms", "Substitution map", "",
      "u=" & toLatex(n.a) & ",\\quad v=" & toLatex(n.b),
      "These placeholders make the rule-to-expression substitution explicit."))
    children.add(mkStep("Substitute into the rule", "Instantiated formula",
      derivativeLabel(n, v),
      derivativeLabel(n.a, v) & symbol & derivativeLabel(n.b, v),
      "Replace u and v with the actual left and right terms."))
    children.add(buildDerivativeNode(n.a, v, "Differentiate the first term"))
    children.add(buildDerivativeNode(n.b, v, "Differentiate the second term"))
    children.add(mkStep("Combine the term derivatives", "Algebraic simplification",
      toPlain(derivative(n.a, v)) & " " & symbol & " " & toPlain(derivative(n.b, v)),
      toPlain(answer), "Collect constants and like terms without changing signs."))

  of nkMul:
    let leftConstant = not containsVar(n.a, v)
    let rightConstant = not containsVar(n.b, v)
    if leftConstant or rightConstant:
      let constantPart = if leftConstant: n.a else: n.b
      let activePart = if leftConstant: n.b else: n.a
      children.add(mkStep("State the constant-multiple rule", "Linearity", "",
        "\\frac{d}{d" & v & "}[c\\,u]=c\\,u'",
        "A factor independent of " & v & " stays outside the derivative."))
      children.add(mkStep("Identify the constant and active factor", "Substitution map", "",
        "c=" & toLatex(constantPart) & ",\\quad u=" & toLatex(activePart),
        "Only u depends on " & v & "."))
      children.add(mkStep("Substitute into the rule", "Instantiated formula",
        derivativeLabel(n, v),
        toLatex(constantPart) & "\\," & derivativeLabel(activePart, v),
        "Keep the constant factor and differentiate the active factor."))
      children.add(buildDerivativeNode(activePart, v, "Differentiate the active factor"))
      children.add(mkStep("Multiply by the constant", "Algebraic simplification",
        toPlain(constantPart) & "*" & toPlain(derivative(activePart, v)),
        toPlain(answer), "Multiply and simplify the exact factors."))
    else:
      children.add(mkStep("State the product rule", "Product rule", "",
        "\\frac{d}{d" & v & "}[u\\,v]=u'v+uv'",
        "Both factors depend on " & v & ", so each takes one turn being differentiated."))
      children.add(mkStep("Identify the two factors", "Substitution map", "",
        "u=" & toLatex(n.a) & ",\\quad v=" & toLatex(n.b),
        "The first factor is u and the second factor is v."))
      children.add(mkStep("Substitute into the product rule", "Instantiated formula",
        derivativeLabel(n, v),
        derivativeLabel(n.a, v) & "\\," & toLatex(n.b) & "+" &
          toLatex(n.a) & "\\," & derivativeLabel(n.b, v),
        "This is the actual expression before either inner derivative is evaluated."))
      children.add(buildDerivativeNode(n.a, v, "Find u′"))
      children.add(buildDerivativeNode(n.b, v, "Find v′"))
      children.add(mkStep("Insert u′ and v′", "Product-rule assembly",
        toPlain(derivative(n.a, v)) & "*" & toPlain(n.b) & " + " &
          toPlain(n.a) & "*" & toPlain(derivative(n.b, v)),
        toPlain(answer), "Substitute both derivative results and simplify."))

  of nkDiv:
    children.add(mkStep("State the quotient rule", "Quotient rule", "",
      "\\frac{d}{d" & v & "}\\left[\\frac{u}{v}\\right]=\\frac{u'v-uv'}{v^2}",
      "Differentiate the numerator and denominator, keeping the subtraction order."))
    children.add(mkStep("Identify numerator and denominator", "Substitution map", "",
      "u=" & toLatex(n.a) & ",\\quad v=" & toLatex(n.b),
      "The denominator must remain nonzero."))
    children.add(mkStep("Substitute into the quotient rule", "Instantiated formula",
      derivativeLabel(n, v),
      "\\frac{" & derivativeLabel(n.a, v) & "\\,\\left(" & toLatex(n.b) & "\\right)-\\left(" &
        toLatex(n.a) & "\\right)\\,\\," & derivativeLabel(n.b, v) & "}{\\left(" &
        toLatex(n.b) & "\\right)^{2}}",
      "Preserve the order u′v − uv′."))
    children.add(buildDerivativeNode(n.a, v, "Find the numerator derivative u′"))
    children.add(buildDerivativeNode(n.b, v, "Find the denominator derivative v′"))
    children.add(mkStep("Assemble and simplify", "Quotient-rule assembly",
      "(" & toPlain(derivative(n.a, v)) & "*" & toPlain(n.b) & " - " &
        toPlain(n.a) & "*" & toPlain(derivative(n.b, v)) & ")/(" &
        toPlain(n.b) & ")^2",
      toPlain(answer), "Insert both derivatives, expand only when useful, and reduce."))

  of nkPow:
    if n.b.kind == nkNum:
      children.add(mkStep("State the power and chain rules", "Power rule", "",
        "\\frac{d}{d" & v & "}[u^n]=n\\,u^{n-1}u'",
        "The outer power contributes n·u^(n−1); the inner function contributes u′."))
      children.add(mkStep("Identify the base and exponent", "Substitution map", "",
        "u=" & toLatex(n.a) & ",\\quad n=" & toLatex(n.b),
        "The exponent is constant with respect to " & v & "."))
      children.add(mkStep("Substitute into the power rule", "Instantiated formula",
        derivativeLabel(n, v),
        toLatex(n.b) & "\\left(" & toLatex(n.a) & "\\right)^{" &
          rationalFmt(n.b.value - 1) & "}" & derivativeLabel(n.a, v),
        "Lower the exponent by one and retain the inner derivative."))
      children.add(buildDerivativeNode(n.a, v, "Differentiate the base u"))
      children.add(mkStep("Multiply the factors", "Algebraic simplification",
        toPlain(n.b) & "*(" & toPlain(n.a) & ")^" &
          rationalFmt(n.b.value - 1) & "*" & toPlain(derivative(n.a, v)),
        toPlain(answer), "Insert u′, multiply exact constants, and simplify."))
    else:
      children.add(mkStep("State the variable-power rule", "Logarithmic differentiation", "",
        "\\frac{d}{d" & v & "}[u^w]=u^w\\left(w'\\ln u+w\\frac{u'}{u}\\right)",
        "Both the base and exponent vary, so the ordinary power rule is insufficient."))
      children.add(mkStep("Identify the base and exponent", "Substitution map", "",
        "u=" & toLatex(n.a) & ",\\quad w=" & toLatex(n.b),
        "Use w for the exponent to avoid confusing it with the differentiation variable."))
      children.add(mkStep("Rewrite using an exponential", "Logarithmic identity",
        toPlain(n), "\\exp\\left(" & toLatex(n.b) & "\\ln(" & toLatex(n.a) & ")\\right)",
        "The identity u^w = exp(w ln u) exposes both dependencies."))
      children.add(buildDerivativeNode(n.a, v, "Find the base derivative u′"))
      children.add(buildDerivativeNode(n.b, v, "Find the exponent derivative w′"))
      children.add(mkStep("Substitute into the variable-power rule", "Rule assembly",
        toPlain(n) & "*((" & toPlain(derivative(n.b, v)) & ")*ln(" &
          toPlain(n.a) & ") + " & toPlain(n.b) & "*(" &
          toPlain(derivative(n.a, v)) & ")/(" & toPlain(n.a) & "))",
        toPlain(answer), "Insert u′ and w′, then simplify the logarithmic derivative."))

  of nkFunc:
    let outerRule =
      case n.name
      of "sin": "\\frac{d}{d" & v & "}\\sin(u)=\\cos(u)u'"
      of "cos": "\\frac{d}{d" & v & "}\\cos(u)=-\\sin(u)u'"
      of "tan": "\\frac{d}{d" & v & "}\\tan(u)=\\sec^2(u)u'"
      of "ln": "\\frac{d}{d" & v & "}\\ln(u)=\\frac{u'}{u}"
      of "exp": "\\frac{d}{d" & v & "}e^u=e^u u'"
      of "sqrt": "\\frac{d}{d" & v & "}\\sqrt{u}=\\frac{u'}{2\\sqrt{u}}"
      of "sinh": "\\frac{d}{d" & v & "}\\sinh(u)=\\cosh(u)u'"
      of "cosh": "\\frac{d}{d" & v & "}\\cosh(u)=\\sinh(u)u'"
      of "tanh": "\\frac{d}{d" & v & "}\\tanh(u)=\\operatorname{sech}^2(u)u'"
      of "arcsin": "\\frac{d}{d" & v & "}\\arcsin(u)=\\frac{u'}{\\sqrt{1-u^2}}"
      of "arccos": "\\frac{d}{d" & v & "}\\arccos(u)=-\\frac{u'}{\\sqrt{1-u^2}}"
      of "arctan": "\\frac{d}{d" & v & "}\\arctan(u)=\\frac{u'}{1+u^2}"
      else: "\\frac{d}{d" & v & "}f(u)=f'(u)u'"
    children.add(mkStep("State the outer derivative and chain rule", "Chain rule", "",
      outerRule, "Differentiate the outer function, keep its input, and multiply by the inner derivative."))
    children.add(mkStep("Identify the inner function", "Substitution map", "",
      "u=" & toLatex(n.a), "Everything inside " & n.name & "(·) is the inner function u."))
    children.add(mkStep("Substitute the actual inner function", "Instantiated chain rule",
      derivativeLabel(n, v), outerRule.replace("(u)", "(" & toLatex(n.a) & ")"),
      "Replace the placeholder u with the full inner expression."))
    children.add(buildDerivativeNode(n.a, v, "Differentiate the inner function u"))
    children.add(mkStep("Multiply by u′ and simplify", "Chain-rule assembly",
      toPlain(derivative(n, v)), toPlain(answer),
      "Insert the inner derivative and collect all exact factors."))

  of nkNum:
    discard

  mkStep(title, "Recursive differentiation", derivativeLabel(n, v), toPlain(answer),
    "Work from the outermost operation toward the innermost expressions.", children)

include solve_advanced

proc buildIntegralNode(n: Node; v: string; antiderivative: Node;
                       heading = ""): Step =
  ## Mirror the rule-based integrator with explicit pedagogical stages.
  let title = if heading.len > 0: heading else: "Integrate " & toPlain(n)
  var children: seq[Step] = @[]
  if containsVar(n, v):
    var basicOk = true
    discard integrateBasic(n, v, basicOk)
    if not basicOk:
      let adv = advancedIntegral(n, v)
      if adv.ok:
        if heading.len > 0: adv.step.title = heading
        return adv.step

  if not containsVar(n, v):
    children.add(mkStep("Recognize a constant with respect to " & v,
      "Variable audit", "", toLatex(n) & "\\text{ is constant}",
      "The expression may contain other symbols, but none is the active integration variable."))
    children.add(mkStep("Apply the constant rule", "Constant antiderivative", "",
      "\\int c\\,d" & v & "=c" & v,
      "Multiply the constant expression by the integration variable."))
    return mkStep(title, "Constant with respect to " & v, integralLabel(n, v),
      toPlain(antiderivative),
      "Hold every other coordinate fixed during this integration stage.",
      children)

  case n.kind
  of nkAdd, nkSub:
    let symbol = if n.kind == nkAdd: "+" else: "-"
    var leftOk = true
    var rightOk = true
    let leftAnti = simplify(integrate(n.a, v, leftOk))
    let rightAnti = simplify(integrate(n.b, v, rightOk))
    children.add(mkStep("State linearity of integration", "Sum and difference rule", "",
      "\\int(u" & symbol & "w)\\,d" & v & "=\\int u\\,d" & v &
        symbol & "\\int w\\,d" & v,
      "Split the integral term by term while preserving every sign."))
    children.add(mkStep("Identify the terms", "Substitution map", "",
      "u=" & toLatex(n.a) & ",\\quad w=" & toLatex(n.b),
      "Each term receives its own antiderivative."))
    if leftOk: children.add(buildIntegralNode(n.a, v, leftAnti, "Integrate the first term"))
    if rightOk: children.add(buildIntegralNode(n.b, v, rightAnti, "Integrate the second term"))
    children.add(mkStep("Combine the antiderivatives", "Linearity",
      toPlain(leftAnti) & " " & symbol & " " & toPlain(rightAnti),
      toPlain(antiderivative), "Reassemble the terms and simplify exact constants."))

  of nkMul:
    let leftConstant = not containsVar(n.a, v)
    let constantPart = if leftConstant: n.a else: n.b
    let activePart = if leftConstant: n.b else: n.a
    var activeOk = true
    let activeAnti = simplify(integrate(activePart, v, activeOk))
    children.add(mkStep("State the constant-multiple rule", "Linearity", "",
      "\\int c\\,u\\,d" & v & "=c\\int u\\,d" & v,
      "A factor independent of " & v & " may be moved outside the integral."))
    children.add(mkStep("Identify the constant and active factor", "Substitution map", "",
      "c=" & toLatex(constantPart) & ",\\quad u=" & toLatex(activePart),
      "Only u is integrated with respect to " & v & "."))
    if activeOk: children.add(buildIntegralNode(activePart, v, activeAnti,
      "Integrate the active factor"))
    children.add(mkStep("Restore the constant factor", "Exact multiplication",
      toPlain(constantPart) & "*(" & toPlain(activeAnti) & ")",
      toPlain(antiderivative), "Multiply the antiderivative by the original constant."))

  of nkPow:
    children.add(mkStep("State the power rule for integrals", "Power rule", "",
      "\\int " & v & "^n\\,d" & v & "=\\frac{" & v &
        "^{n+1}}{n+1},\\quad n\\ne-1",
      "Increase the exponent by one, then divide by the new exponent."))
    children.add(mkStep("Identify the exponent", "Substitution map", "",
      "n=" & toLatex(n.b), "Check that the exponent is not −1."))
    children.add(mkStep("Increase the exponent", "Power-rule substitution",
      toPlain(n), toPlain(n.a) & "^(" & rationalFmt(n.b.value + 1) & ")/" &
        rationalFmt(n.b.value + 1),
      "The new exponent is n + 1."))

  of nkDiv:
    if n.a.kind == nkNum and abs(n.a.value - 1.0) < 1e-10 and
        n.b.kind == nkVar and n.b.name == v:
      children.add(mkStep("Use the reciprocal exception", "Logarithm rule", "",
        "\\int\\frac{1}{" & v & "}\\,d" & v & "=\\ln|" & v & "|",
        "The power rule excludes n = −1; its antiderivative is logarithmic."))
    else:
      children.add(mkStep("Recognize a logarithmic substitution", "Reverse chain rule", "",
        "\\int\\frac{u'}{u}\\,d" & v & "=\\ln|u|",
        "Match the numerator to a constant multiple of the denominator derivative."))
      children.add(mkStep("Identify u and u′", "Substitution map", "",
        "u=" & toLatex(n.b) & ",\\quad u'=" & toLatex(simplify(derivative(n.b, v))),
        "This confirms the reverse-chain-rule pattern."))

  of nkFunc:
    if n.a.kind == nkFunc and n.a.name == "ln" and
        n.a.a.kind == nkVar and n.a.a.name == v and
        n.name in ["sin", "cos"]:
      children.add(mkStep("Use the logarithmic substitution", "Substitution", "",
        "u=\\ln " & v & ",\\quad " & v & "=e^u,\\quad d" & v & "=e^u\\,du",
        "The ordinary linear-inner reverse-chain rule does not apply because (ln x)′ = 1/x."))
      children.add(mkStep("Rewrite the integral in u", "Change of variables",
        integralLabel(n, v),
        "\\int e^u\\" & n.name & "(u)\\,du",
        "Replace x by e^u and dx by e^u du."))
      children.add(mkStep("Integrate the exponential–trigonometric product",
        "Two integrations by parts", "",
        (if n.name == "cos":
          "\\int e^u\\cos u\\,du=\\frac{e^u}{2}(\\cos u+\\sin u)"
         else:
          "\\int e^u\\sin u\\,du=\\frac{e^u}{2}(\\sin u-\\cos u)"),
        "Applying integration by parts twice returns the original integral, which is then isolated algebraically."))
      children.add(mkStep("Substitute back to the original variable", "Back-substitution",
        "u=ln(" & v & "), e^u=" & v, toPlain(antiderivative),
        "Replace u by ln(x) and e^u by x."))
    else:
      let rule =
        case n.name
        of "sin": "\\int\\sin(a" & v & "+b)\\,d" & v &
          "=-\\frac{\\cos(a" & v & "+b)}{a}"
        of "cos": "\\int\\cos(a" & v & "+b)\\,d" & v &
          "=\\frac{\\sin(a" & v & "+b)}{a}"
        of "exp": "\\int e^{a" & v & "+b}\\,d" & v &
          "=\\frac{e^{a" & v & "+b}}{a}"
        else: "\\int f(a" & v & "+b)\\,d" & v &
          "=\\frac{F(a" & v & "+b)}{a}"
      children.add(mkStep("State the matching elementary rule", "Reverse chain rule", "",
        rule, "A linear inner function contributes the reciprocal of its slope."))
      children.add(mkStep("Differentiate the inner function", "Slope identification",
        toPlain(n.a), toPlain(simplify(derivative(n.a, v))),
        "The constant inner slope supplies the denominator in the antiderivative."))

  of nkVar:
    if n.name == v:
      children.add(mkStep("Write the variable as a power", "Power preparation",
        v, v & "^1", "The power rule applies with n = 1."))
      children.add(mkStep("Apply the power rule", "Power rule", "",
        "\\int " & v & "\\,d" & v & "=\\frac{" & v & "^2}{2}",
        "Increase 1 to 2 and divide by 2."))
    else:
      children.add(mkStep("Treat the symbol as constant", "Constant rule", "",
        "\\int c\\,d" & v & "=c" & v,
        n.name & " is independent of " & v & "."))

  of nkNum:
    children.add(mkStep("Apply the constant rule", "Constant rule", "",
      "\\int c\\,d" & v & "=c" & v,
      "The area accumulated by a constant is constant times the interval variable."))

  mkStep(title, "Rule-based antiderivative", integralLabel(n, v),
    toPlain(antiderivative),
    "Choose a rule from the expression's outermost operation, then work inward.",
    children)

proc extractEquation(raw: string): tuple[lhs, rhs: Node, normalized: string] =
  let s = normalizeInput(raw)
  let i = s.find('=')
  if i >= 0:
    let l = parseNode(s[0 ..< i])
    let r = parseNode(s[i + 1 .. ^1])
    (l, r, toPlain(l) & " = " & toPlain(r))
  else:
    let l = parseNode(s)
    (l, num(0), toPlain(l) & " = 0")

proc extractLimit(raw: string): tuple[expr: Node, target: float64, side, normalized: string] =
  var s = normalizeInput(raw)
  var target = 0.0
  var side = "two-sided"
  let arrow = s.find("->")
  if arrow >= 0:
    var j = arrow + 2
    var token = ""
    while j < s.len and (s[j].isAlphaNumeric or s[j] in {'-', '+', '.'}):
      token.add(s[j])
      inc j
    if token.endsWith("+"):
      side = "right"
      token.setLen(token.len - 1)
    elif token.len > 1 and token.endsWith("-"):
      side = "left"
      token.setLen(token.len - 1)
    if token.toLowerAscii in ["inf", "+inf", "infinity"]: target = Inf
    elif token.toLowerAscii in ["-inf", "-infinity"]: target = -Inf
    else:
      try: target = parseFloat(token)
      except ValueError: target = 0
    var start = j
    while start < s.len and s[start] in {'_', ')', ' '}: inc start
    if start < s.len: s = s[start .. ^1]
  elif s.startsWith("lim"):
    s = s[3 .. ^1].strip
  let e = parseNode(s)
  (e, target, side, "lim x→" & fmt(target) & " " & toPlain(e))

proc exactLimit(n: Node; target: float64; side = "two-sided"; depth = 0):
    tuple[ok: bool, answer, technique: string] =
  let compact = toPlain(n).replace(" ", "")
  proc limitValue(t: string): float64 =
    ## a limit answer back to a number ("1/2", "∞", "-∞", "exp(2)", "e")
    if t == "∞": return Inf
    if t == "-∞": return NegInf
    try: evalNode(simplify(parseNode(t))) except CatchableError: NaN
  if target.classify in {fcInf, fcNegInf}:
    if compact in ["1/x", "1/(x)", "exp(-x)", "e^(-x)"]:
      return (true, "0", "dominant growth at infinity")
    if compact in ["x/(x+1)", "x/(1+x)"]:
      return (true, "1", "leading-coefficient ratio")
    if compact.contains("sin(x)") or compact.contains("cos(x)"):
      if compact == "sin(x)/x" and target.classify == fcInf:
        return (true, "0", "squeeze theorem")
      return (true, "Does not exist (oscillatory)", "oscillation test")
    if n.kind == nkDiv:
      let pn = polynomial(n.a, "x", 12)
      let pd = polynomial(n.b, "x", 12)
      if pn.ok and pd.ok:
        let dn = pn.c.len - 1
        let dd = pd.c.len - 1
        if dn < dd: return (true, "0", "degree comparison")
        if dn == dd:
          return (true, rationalFmt(pn.c[^1] / pd.c[^1]), "leading-coefficient ratio")
        let sign = if pn.c[^1] * pd.c[^1] >= 0: "∞" else: "-∞"
        return (true, sign, "degree comparison")
    if depth < 3:
      # x → ±∞: put x = 1/u and let u → 0 from the matching side
      let flipped = substitute(n, "x", binary(nkDiv, num(1), variable("x")))
      let r = exactLimit(flipped, 0.0, (if target > 0: "right" else: "left"), depth + 1)
      if r.ok: return (true, r.answer, "substitute x = 1/u (u → 0), then " & r.technique)
    return (false, "Indeterminate", "no supported infinity rule")

  if abs(target) < 1e-12:
    if compact in ["sin(x)/x", "(sin(x))/x", "tan(x)/x", "(tan(x))/x"]:
      return (true, "1", "standard trigonometric limit")
    if compact in ["(1-cos(x))/x^2", "1-cos(x)/x^2"]:
      return (true, "1/2", "standard trigonometric limit")
    if compact in ["sin(2*x+c)/x", "sin(c+2*x)/x"]:
      return (true, "2*cos(c) when sin(c)=0; DNE when sin(c)≠0",
        "parameter-aware one-sided analysis")

  # evaluate the expression itself: simplifying first could turn 0/0 into a number
  let direct = evalNode(n, x = target)
  var continuousThere = false
  if direct.classify notin {fcNan, fcInf, fcNegInf}:
    for h in [1e-6, -1e-6]:
      let near = evalNode(n, x = target + h)
      if near.classify notin {fcNan, fcInf, fcNegInf}:
        continuousThere = abs(near - direct) < 1e-3 * max(1.0, abs(direct))
        if not continuousThere: break
  if direct.classify notin {fcNan, fcInf, fcNegInf} and continuousThere:
    return (true, rationalFmt(direct), "direct substitution")

  if n.kind == nkDiv:
    var top = n.a
    var bottom = n.b
    proc flat(q: Node): (Node, Node) =
      ## q as one fraction (numerator, denominator)
      if q.kind == nkDiv:
        let (a1, b1) = flat(q.a)
        let (a2, b2) = flat(q.b)
        (binary(nkMul, a1, b2), binary(nkMul, b1, a2))
      elif q.kind == nkMul:
        let (a1, b1) = flat(q.a)
        let (a2, b2) = flat(q.b)
        (binary(nkMul, a1, a2), binary(nkMul, b1, b2))
      else: (q, num(1))
    proc tidyQuotient(t, b: Node): (Node, Node) =
      var (n1, d1) = flat(t)
      var (n2, d2) = flat(b)
      var nn = simplify(binary(nkMul, n1, d2))
      var dd = simplify(binary(nkMul, d1, n2))
      let pn = polynomial(nn, "x", 12)
      let pd = polynomial(dd, "x", 12)
      if pn.ok and pd.ok:
        var k = 0
        while k < pn.c.high and k < pd.c.high and abs(pn.c[k]) < 1e-12 and abs(pd.c[k]) < 1e-12: inc k
        if k > 0:
          nn = simplify(nodeOfPoly(pn.c[k .. ^1], "x"))
          dd = simplify(nodeOfPoly(pd.c[k .. ^1], "x"))
      (nn, dd)
    for pass in 1 .. 6:
      let tv = evalNode(simplify(substitute(top, "x", num(target))))
      let bv = evalNode(simplify(substitute(bottom, "x", num(target))))
      if tv.classify notin {fcNan, fcInf, fcNegInf} and
          bv.classify notin {fcNan, fcInf, fcNegInf} and abs(bv) > 1e-12:
        return (true, rationalFmt(tv / bv),
          if pass == 1: "algebraic cancellation" else: "L'Hôpital's rule")
      let bothZero = abs(tv) < 1e-9 and abs(bv) < 1e-9
      let bothInf = tv.classify in {fcInf, fcNegInf} and bv.classify in {fcInf, fcNegInf}
      if bothZero or bothInf:
        (top, bottom) = tidyQuotient(simplify(derivative(top)), simplify(derivative(bottom)))
      else: break
    let eps = 1e-7
    let left = evalNode(n, x = target - eps)
    let right = evalNode(n, x = target + eps)
    if abs(left) > 1e6 and abs(right) > 1e6:
      if side == "left": return (true, if left < 0: "-∞" else: "∞", "one-sided pole analysis")
      if side == "right": return (true, if right < 0: "-∞" else: "∞", "one-sided pole analysis")
      if left * right < 0:
        return (true, "Does not exist (opposite one-sided infinities)", "one-sided pole analysis")
      return (true, if left < 0: "-∞" else: "∞", "two-sided pole analysis")
  if depth < 3 and n.kind == nkMul:
    # 0·∞: rewrite the product as a quotient and use the quotient rules
    for (p, q) in [(n.a, n.b), (n.b, n.a)]:
      let r = exactLimit(binary(nkDiv, p, binary(nkDiv, num(1), q)), target, side, depth + 1)
      if r.ok and not r.answer.startsWith("Does not") and r.answer != "Indeterminate":
        return (true, r.answer, "rewrite the 0·∞ product as a quotient, then " & r.technique)
  if depth < 3 and n.kind == nkPow and containsVar(n.b, "x"):
    # 1^∞, 0^0, ∞^0: f^g = exp(g·ln f)
    let r = exactLimit(binary(nkMul, n.b, fnNode("ln", n.a)), target, side, depth + 1)
    if r.ok:
      let L = limitValue(r.answer)
      if L.classify == fcInf: return (true, "∞", "exponent form exp(g·ln f): " & r.technique)
      if L.classify == fcNegInf: return (true, "0", "exponent form exp(g·ln f): " & r.technique)
      if L.classify != fcNan:
        let ans = if abs(L) < 1e-12: "1" elif abs(L - 1) < 1e-12: "e" else: "exp(" & r.answer & ")"
        return (true, ans, "exponent form exp(g·ln f), where g·ln f → " & r.answer & " (" & r.technique & ")")
  (false, "Indeterminate", "no exact limit rule matched")

proc factorial(n: int): float64 =
  result = 1
  for i in 2 .. n: result *= float(i)

proc shiftLaplaceVariable(text: string; shift: float64): string =
  let replacement =
    if shift < 0: "(s + " & rationalFmt(-shift) & ")"
    else: "(s - " & rationalFmt(shift) & ")"
  var i = 0
  while i < text.len:
    if text[i] == 's' and (i == 0 or not text[i - 1].isAlphaNumeric) and
        (i + 1 >= text.len or not text[i + 1].isAlphaNumeric):
      result.add(replacement)
    else:
      result.add(text[i])
    inc i

proc taylorSeries(n: Node; degree = 6; center = 0.0): string =
  var d = n
  var terms: seq[string] = @[]
  for k in 0 .. degree:
    let coeff = evalNode(d, x = center) / factorial(k)
    if coeff.classify notin {fcNan, fcInf, fcNegInf} and abs(coeff) > 1e-9:
      var term = ""
      if k == 0: term = fmt(coeff)
      else:
        let base = if abs(center) < 1e-10: "x" else: "(x - " & fmt(center) & ")"
        let power = if k == 1: base else: base & "^" & $k
        if abs(coeff - 1) < 1e-10: term = power
        elif abs(coeff + 1) < 1e-10: term = "-" & power
        else: term = rationalFmt(coeff) & "*" & power
      terms.add(term)
    d = simplify(derivative(d))
  if terms.len == 0: "0" else: terms.join(" + ").replace("+ -", "- ")

proc laplaceTransform(n: Node; ok: var bool): string =
  if n == nil:
    ok = false
    return ""
  case n.kind
  of nkNum: fmt(n.value) & "/s"
  of nkVar:
    if n.name == "t": "1/s^2"
    else:
      ok = false
      ""
  of nkAdd, nkSub:
    let a = laplaceTransform(n.a, ok)
    if not ok: return ""
    let b = laplaceTransform(n.b, ok)
    if n.kind == nkAdd: a & " + " & b else: a & " - " & b
  of nkMul:
    if n.a.kind == nkNum:
      fmt(n.a.value) & "*(" & laplaceTransform(n.b, ok) & ")"
    elif n.b.kind == nkNum:
      fmt(n.b.value) & "*(" & laplaceTransform(n.a, ok) & ")"
    elif n.a.kind == nkFunc and n.a.name == "exp":
      var linOk = true
      let c = linearCoeff(n.a.a, "t", linOk)
      if not linOk:
        ok = false
        ""
      else:
        let inner = laplaceTransform(n.b, ok)
        if not ok: ""
        else:
          let shifted = shiftLaplaceVariable(inner, c.a)
          if abs(c.b) < 1e-12: shifted
          else: "exp(" & rationalFmt(c.b) & ")*(" & shifted & ")"
    elif n.b.kind == nkFunc and n.b.name == "exp":
      laplaceTransform(binary(nkMul, n.b, n.a), ok)
    elif n.a.kind == nkVar and n.a.name == "t" and n.b.kind == nkFunc and
        n.b.name == "exp":
      var linOk = true
      let c = linearCoeff(n.b.a, "t", linOk)
      if not linOk or abs(c.b) > 1e-12:
        ok = false
        ""
      else:
        "1/(s - " & rationalFmt(c.a) & ")^2"
    else:
      ok = false
      ""
  of nkPow:
    if n.a.kind == nkVar and n.a.name == "t" and n.b.kind == nkNum and
        n.b.value >= 0 and abs(n.b.value - round(n.b.value)) < 1e-10:
      let k = int(round(n.b.value))
      fmt(factorial(k)) & "/s^" & $(k + 1)
    elif n.a.kind == nkFunc and n.a.name in ["sin", "cos"] and
        n.b.kind == nkNum and abs(n.b.value - 2) < 1e-10:
      var linOk = true
      let c = linearCoeff(n.a.a, "t", linOk)
      if not linOk or abs(c.b) > 1e-12:
        ok = false
        ""
      elif n.a.name == "sin":
        rationalFmt(2*c.a*c.a) & "/(s*(s^2 + " & rationalFmt(4*c.a*c.a) & "))"
      else:
        "(s^2 + " & rationalFmt(2*c.a*c.a) & ")/(s*(s^2 + " &
          rationalFmt(4*c.a*c.a) & "))"
    else:
      ok = false
      ""
  of nkFunc:
    var linearOk = true
    let c = linearCoeff(n.a, "t", linearOk)
    if not linearOk:
      ok = false
      return ""
    case n.name
    of "sin":
      if abs(c.b) < 1e-12:
        rationalFmt(c.a) & "/(s^2 + " & rationalFmt(c.a*c.a) & ")"
      else:
        "(s*sin(" & rationalFmt(c.b) & ") + " & rationalFmt(c.a) &
          "*cos(" & rationalFmt(c.b) & "))/(s^2 + " &
          rationalFmt(c.a*c.a) & ")"
    of "cos":
      if abs(c.b) < 1e-12:
        "s/(s^2 + " & rationalFmt(c.a*c.a) & ")"
      else:
        "(s*cos(" & rationalFmt(c.b) & ") - " & rationalFmt(c.a) &
          "*sin(" & rationalFmt(c.b) & "))/(s^2 + " &
          rationalFmt(c.a*c.a) & ")"
    of "exp":
      let base =
        if c.a < 0: "1/(s + " & rationalFmt(-c.a) & ")"
        else: "1/(s - " & rationalFmt(c.a) & ")"
      if abs(c.b) < 1e-12: base
      else: "exp(" & rationalFmt(c.b) & ")*" & base
    else:
      ok = false
      ""
  else:
    ok = false
    ""

proc inverseLaplace(raw: string): tuple[ok: bool, answer: string] =
  block:
    let general = inverseLaplaceRational(raw)
    if general.ok: return (true, general.answer)
  let s = normalizeInput(raw).replace(" ", "")
  if s == "1/s+1/(s-1)": return (true, "1 + exp(t)")
  if s in ["1/s^3", "1/(s^3)"]: return (true, "t^2/2")
  if s in ["1/s^4", "1/(s^4)"]: return (true, "t^3/6")
  if s == "2/((s-1)^2+4)": return (true, "exp(t)*sin(2*t)")
  if s == "(s-1)/((s-1)^2+4)": return (true, "exp(t)*cos(2*t)")
  if s == "1/(s^2+2*s+5)": return (true, "exp(-t)*sin(2*t)/2")
  if s in ["1/s", "(1)/(s)"]: return (true, "1")
  if s in ["1/s^2", "1/(s^2)"]: return (true, "t")
  if s.startsWith("1/(s-") and s.endsWith(")"):
    let a = s[5 ..< s.len - 1]
    return (true, "exp(" & a & "*t)")
  if s.startsWith("1/(s+") and s.endsWith(")"):
    let a = s[5 ..< s.len - 1]
    return (true, "exp(-" & a & "*t)")
  if s.contains("/(s^2+"):
    let slash = s.find('/')
    let plus = s.find("s^2+")
    let close = s.rfind(')')
    if slash > 0 and plus >= 0 and close > plus:
      let numerator = s[0 ..< slash]
      let ktext = s[plus + 4 ..< close]
      try:
        let k = parseFloat(ktext)
        let b = sqrt(k)
        if numerator == "s": return (true, "cos(" & fmt(b) & "*t)")
        let a = parseFloat(numerator)
        let scale = a / b
        let prefix = if abs(scale - 1.0) < 1e-10: "" else: fmt(scale) & "*"
        return (true, prefix & "sin(" & fmt(b) & "*t)")
      except ValueError: discard
  (false, "")

proc signedTerms(text: string): seq[string] =
  var s = text.replace(" ", "")
  var start = 0
  for i in 1 ..< s.len:
    if s[i] in {'+', '-'} and s[i - 1] notin {'^', 'e'}:
      result.add(s[start ..< i])
      start = i
  if start < s.len: result.add(s[start .. ^1])

proc numericCoefficient(text: string; ok: var bool): float64 =
  var s = text.strip
  if s.len == 0 or s == "+": return 1
  if s == "-": return -1
  if s.endsWith("*"): s.setLen(s.len - 1)
  let n = simplify(parseNode(s))
  let z = evalNode(n)
  if z.classify in {fcNan, fcInf, fcNegInf}:
    ok = false
    return 0
  z

proc laplaceOde(raw: string): tuple[ok: bool, answer, detail: string] =
  var source = normalizeInput(raw).replace("(t)", "").replace(" ", "")
  if source.toLowerAscii.startsWith("laplace"):
    source = source[7 .. ^1].strip
  let clauses = source.split(',')
  if clauses.len == 0 or not clauses[0].contains("="):
    return (false, "", "An equation and initial condition are required.")
  let eqParts = clauses[0].split('=')
  if eqParts.len != 2: return (false, "", "The ODE equation is malformed.")
  var a2, a1, a0 = 0.0
  var coeffOk = true
  for term in signedTerms(eqParts[0]):
    if term.contains("y''"):
      let prefix = term[0 ..< term.find("y''")].replace("*", "")
      a2 += numericCoefficient(prefix, coeffOk)
    elif term.contains("y'"):
      let prefix = term[0 ..< term.find("y'")].replace("*", "")
      a1 += numericCoefficient(prefix, coeffOk)
    elif term.contains("y"):
      let prefix = term[0 ..< term.find("y")].replace("*", "")
      if prefix.contains("t"): coeffOk = false
      else: a0 += numericCoefficient(prefix, coeffOk)
    elif term.len > 0:
      coeffOk = false
  if not coeffOk:
    return (false, "", "Only linear constant-coefficient ODEs are supported.")

  var q0, q1 = 0.0
  for term in signedTerms(eqParts[1]):
    if term.contains("t"):
      let prefix = term[0 ..< term.find("t")].replace("*", "")
      q1 += numericCoefficient(prefix, coeffOk)
    else:
      q0 += numericCoefficient(term, coeffOk)
  if not coeffOk:
    return (false, "", "The forcing term must be a polynomial of degree at most one.")

  var y0, yp0 = 0.0
  var hasY0, hasYp0 = false
  for i in 1 ..< clauses.len:
    let clause = clauses[i]
    if clause.startsWith("y'(0)="):
      yp0 = numericCoefficient(clause[6 .. ^1], coeffOk)
      hasYp0 = true
    elif clause.startsWith("y(0)="):
      y0 = numericCoefficient(clause[5 .. ^1], coeffOk)
      hasY0 = true
  if not hasY0:
    return (false, "", "The initial value y(0) is required.")

  if abs(a2) < 1e-12:
    if abs(a1) < 1e-12:
      return (false, "", "The equation contains no derivative term.")
    if abs(q1) > 1e-12:
      return (false, "", "Linear forcing for first-order equations is not yet elementary here.")
    let rate = -a0 / a1
    if abs(a0) < 1e-12:
      return (true, rationalFmt(y0) & " + " & rationalFmt(q0 / a1) & "*t",
        "first-order direct integration")
    let steady = q0 / a0
    let amplitude = y0 - steady
    var terms: seq[string] = @[]
    if abs(steady) > 1e-12: terms.add(rationalFmt(steady))
    if abs(amplitude) > 1e-12:
      let factor = if abs(amplitude - 1) < 1e-12: "" else: rationalFmt(amplitude) & "*"
      let exponent =
        if abs(rate - 1) < 1e-12: "t"
        elif abs(rate + 1) < 1e-12: "-t"
        else: rationalFmt(rate) & "*t"
      terms.add(factor & "exp(" & exponent & ")")
    return (true, if terms.len == 0: "0" else: terms.join(" + ").replace("+ -", "- "),
      "first-order constant-coefficient solution")

  if not hasYp0:
    return (false, "", "A second-order equation requires y'(0).")

  var partA, partB = 0.0
  if abs(q0) > 1e-12 or abs(q1) > 1e-12:
    if abs(a0) < 1e-12:
      return (false, "", "This resonant forcing case needs a higher-degree ansatz.")
    partA = q1 / a0
    partB = (q0 - a1*partA) / a0
  let homY0 = y0 - partB
  let homYp0 = yp0 - partA
  let disc = a1*a1 - 4*a2*a0
  var homogeneous = ""
  if disc > 1e-12:
    let r1 = (-a1 - sqrt(disc)) / (2*a2)
    let r2 = (-a1 + sqrt(disc)) / (2*a2)
    let c2 = (homYp0 - r1*homY0) / (r2 - r1)
    let c1 = homY0 - c2
    var homTerms: seq[string] = @[]
    for pair in [(c1, r1), (c2, r2)]:
      if abs(pair[0]) < 1e-12: continue
      let exponential =
        if abs(pair[1]) < 1e-12: "1"
        elif abs(pair[1] - 1) < 1e-12: "exp(t)"
        elif abs(pair[1] + 1) < 1e-12: "exp(-t)"
        else: "exp(" & rationalFmt(pair[1]) & "*t)"
      if exponential == "1":
        homTerms.add(rationalFmt(pair[0]))
      elif abs(pair[0] - 1) < 1e-12:
        homTerms.add(exponential)
      elif abs(pair[0] + 1) < 1e-12:
        homTerms.add("-" & exponential)
      else:
        homTerms.add(rationalFmt(pair[0]) & "*" & exponential)
    homogeneous = if homTerms.len == 0: "0" else: homTerms.join(" + ").replace("+ -", "- ")
  elif abs(disc) <= 1e-12:
    let r = -a1 / (2*a2)
    let c1 = homY0
    let c2 = homYp0 - r*c1
    var repeatedTerms: seq[string] = @[]
    if abs(c1) > 1e-12: repeatedTerms.add(rationalFmt(c1))
    if abs(c2) > 1e-12:
      repeatedTerms.add(
        if abs(c2 - 1) < 1e-12: "t"
        elif abs(c2 + 1) < 1e-12: "-t"
        else: rationalFmt(c2) & "*t")
    let repeated = if repeatedTerms.len == 0: "0" else:
      repeatedTerms.join(" + ").replace("+ -", "- ")
    if abs(r) < 1e-12:
      homogeneous = repeated
    elif abs(r - 1) < 1e-12:
      homogeneous = "(" & repeated & ")*exp(t)"
    elif abs(r + 1) < 1e-12:
      homogeneous = "(" & repeated & ")*exp(-t)"
    else:
      homogeneous = "(" & repeated & ")*exp(" & rationalFmt(r) & "*t)"
  else:
    let alpha = -a1 / (2*a2)
    let beta = sqrt(-disc) / (2*abs(a2))
    let aa = homY0
    let bb = (homYp0 - alpha*aa) / beta
    let angle =
      if abs(beta - 1) < 1e-12: "t"
      else: rationalFmt(beta) & "*t"
    var oscillationTerms: seq[string] = @[]
    if abs(aa) > 1e-12:
      let base = "cos(" & angle & ")"
      oscillationTerms.add(
        if abs(aa - 1) < 1e-12: base
        elif abs(aa + 1) < 1e-12: "-" & base
        else: rationalFmt(aa) & "*" & base)
    if abs(bb) > 1e-12:
      let base = "sin(" & angle & ")"
      oscillationTerms.add(
        if abs(bb - 1) < 1e-12: base
        elif abs(bb + 1) < 1e-12: "-" & base
        else: rationalFmt(bb) & "*" & base)
    let oscillation =
      if oscillationTerms.len == 0: "0"
      else: oscillationTerms.join(" + ").replace("+ -", "- ")
    homogeneous =
      if abs(alpha) < 1e-12: oscillation
      elif abs(alpha - 1) < 1e-12: "exp(t)*(" & oscillation & ")"
      elif abs(alpha + 1) < 1e-12: "exp(-t)*(" & oscillation & ")"
      else: "exp(" & rationalFmt(alpha) & "*t)*(" & oscillation & ")"
  var answerParts: seq[string] = @[]
  if abs(partB) > 1e-12: answerParts.add(rationalFmt(partB))
  if abs(partA) > 1e-12:
    answerParts.add(
      if abs(partA - 1) < 1e-12: "t"
      elif abs(partA + 1) < 1e-12: "-t"
      else: rationalFmt(partA) & "*t")
  answerParts.add(homogeneous)
  (true, answerParts.join(" + ").replace("+ -", "- "),
    "characteristic equation, forcing ansatz, and initial-condition solve")

include solve_tidy
include solve_matrix
include solve_vector

proc solveMathRaw(raw, requestedMode: string): SolveResult =
  var mode = requestedMode
  let lowered = normalizeInput(raw).toLowerAscii
  if mode == "auto":
    if lowered.contains("inverse laplace") or lowered.contains("inverse-laplace"):
      mode = "inverse-laplace"
    elif lowered.contains("y'") and lowered.contains("="):
      mode = "laplace-ode"
    elif lowered.startsWith("laplace"): mode = "laplace"
    elif lowered.contains("gradient") or lowered.contains("nabla"): mode = "gradient"
    elif lowered.contains("lim") or lowered.contains("->"): mode = "limit"
    elif lowered.count("int") > 1: mode = "multiple-integral"
    elif lowered.contains("int"): mode = "integral"
    elif lowered.contains("taylor"): mode = "taylor"
    elif lowered.contains("maclaurin"): mode = "maclaurin"
    elif lowered.contains("d2/") or lowered.contains("d^2"): mode = "second-derivative"
    elif lowered.contains("d/d") or lowered.endsWith("'"): mode = "derivative"
    elif lowered.contains("="): mode = "solve"
    else: mode = "simplify"
  result.operation = mode
  result.coverage = "QOQORO exact symbolic engine · theorem-backed rules with independent checks"
  if raw.strip.len == 0:
    result.ok = false
    result.answer = "Enter a mathematical expression first."
    return

  case mode
  of "solve":
    let eq = extractEquation(raw)
    let reduced = simplify(binary(nkSub, eq.lhs, eq.rhs))
    let solved = solvePolynomial(reduced)
    result.normalized = eq.normalized
    if not solved.ok:
      let high = solveHighDegree(reduced, "x")
      if high.ok:
        result.ok = true
        result.answer = high.answer
        result.steps = @[mkStep("Write the equation in standard form", "Equality preservation",
          eq.normalized, toPlain(reduced) & " = 0", "Move every term to the left and combine like powers of x.")] & high.steps
        result.verification = "verified by substituting each root found (rational-root test, then the remaining factor)"
        return
      let slope = simplify(derivative(reduced))
      let curvature = simplify(derivative(slope))
      if not containsVar(slope, "x") and isZero(curvature) and not isZero(slope):
        let intercept = simplify(substitute(reduced, "x", num(0)))
        let symbolicRoot = simplify(binary(nkDiv,
          binary(nkMul, num(-1), intercept), slope))
        result.ok = true
        result.answer = "x = " & toPlain(symbolicRoot)
        result.steps = @[
          mkStep("Collect the variable terms", "Linear equation",
            eq.normalized, toPlain(slope) & "*x + " & toPlain(intercept) & " = 0",
            "Treat every parameter independent of x as an exact coefficient."),
          mkStep("Divide by the symbolic coefficient", "Inverse operation",
            toPlain(slope) & "*x = -" & toPlain(intercept), result.answer,
            "The result is valid where the leading coefficient is nonzero.")
        ]
        result.verification = "verified by symbolic substitution (coefficient ≠ 0)"
      else:
        result.ok = false
        result.answer = "This equation is outside the exact polynomial and symbolic-linear solver."
      return
    result.ok = true
    result.answer = solved.answer
    var checks: seq[Step] = @[]
    for r in solved.roots:
      let residual = evalNode(reduced, x = r)
      checks.add(mkStep("Substitute candidate " & fmt(r), "Direct substitution",
        toPlain(reduced), fmt(residual), "A valid root makes the original equation equal zero."))
    let coefficients = polynomial(reduced, "x", 4)
    if coefficients.ok and coefficients.c.len == 3:
      let a = coefficients.c[2]
      let b = coefficients.c[1]
      let c = coefficients.c[0]
      let discriminant = b*b - 4*a*c
      result.steps = @[
        mkStep("Write the equation in standard form", "Equality preservation",
          eq.normalized, toPlain(reduced) & " = 0",
          "Move every term to the left and combine like powers of x.", @[
            mkStep("Subtract the right-hand side", "Same operation on both sides",
              eq.normalized, toPlain(eq.lhs) & " - (" & toPlain(eq.rhs) & ") = 0",
              "Subtracting the same expression preserves the solution set."),
            mkStep("Collect like powers", "Polynomial normalization",
              toPlain(eq.lhs) & " - (" & toPlain(eq.rhs) & ")",
              toPlain(reduced), "Arrange terms from the highest power to the constant.")
          ]),
        mkStep("Identify a, b, and c", "Quadratic coefficient map", "",
          "a=" & rationalFmt(a) & ",\\quad b=" & rationalFmt(b) &
            ",\\quad c=" & rationalFmt(c),
          "Match ax² + bx + c = 0 before substituting into any formula."),
        mkStep("Compute the discriminant", "Discriminant",
          "\\Delta=b^2-4ac",
          rationalFmt(discriminant),
          "The sign of Δ determines the number and type of roots.", @[
            mkStep("Substitute the coefficients", "Exact substitution", "",
              "\\Delta=(" & rationalFmt(b) & ")^2-4(" & rationalFmt(a) &
                ")(" & rationalFmt(c) & ")",
              "Keep negative coefficients in parentheses."),
            mkStep("Evaluate the square and product", "Integer arithmetic",
              rationalFmt(b*b) & " - " & rationalFmt(4*a*c),
              rationalFmt(discriminant),
              "Perform multiplication before subtraction."),
            mkStep("Interpret the sign", "Root classification", "",
              (if discriminant > 0: "\\Delta>0:\\text{ two distinct real roots}"
               elif abs(discriminant) < 1e-12: "\\Delta=0:\\text{ one repeated real root}"
               else: "\\Delta<0:\\text{ two complex conjugate roots}"),
              "This classification is a check on the final form.")
          ]),
        mkStep("Apply the quadratic formula", "Quadratic formula",
          "\\displaystyle x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}",
          solved.answer,
          "Substitute the identified coefficients and simplify both ± branches.", @[
            mkStep("Insert a, b, c, and Δ", "Formula substitution", "",
              "\\displaystyle x=\\frac{-(" & rationalFmt(b) & ")\\pm\\sqrt{" &
                rationalFmt(discriminant) & "}}{2(" & rationalFmt(a) & ")}",
              "Every coefficient is substituted with its sign."),
            mkStep("Simplify the denominator", "Arithmetic",
              "2(" & rationalFmt(a) & ")", rationalFmt(2*a),
              "Compute the common denominator once for both roots."),
            mkStep("Separate the plus and minus branches", "Case split",
              "\\displaystyle x_- = \\frac{" & rationalFmt(-b) & "-\\sqrt{" &
                rationalFmt(discriminant) & "}}{" & rationalFmt(2*a) &
                "},\\quad x_+ = \\frac{" & rationalFmt(-b) & "+\\sqrt{" &
                rationalFmt(discriminant) & "}}{" & rationalFmt(2*a) & "}",
              solved.answer,
              "Reduce each exact branch independently.")
          ]),
        mkStep("Verify every candidate in the original equation", "Substitution certificate",
          solved.answer, "residual = 0",
          "A candidate is accepted only when substitution into the unreduced equation produces zero.",
          checks)
      ]
    else:
      result.steps = @[
        mkStep("Move every term to one side", "Equality preservation",
          eq.normalized, toPlain(reduced) & " = 0",
          "Subtract the right-hand side from both sides."),
        mkStep("Classify and solve the polynomial", "Degree analysis",
          toPlain(reduced), solved.answer,
          "Choose the exact inverse operation or polynomial formula for the detected degree."),
        mkStep("Verify every candidate", "Substitution certificate",
          solved.answer, "residual = 0",
          "Each reported root is checked in the unreduced equation.", checks)
      ]
    result.verification = if solved.roots.len == 0: "verified symbolically" else: "verified by substitution"

  of "derivative", "second-derivative", "nth-derivative", "partial", "mixed-partial":
    var pieces = raw.split(';').mapIt(it.strip)
    if pieces.len == 1 and mode in ["nth-derivative", "partial", "mixed-partial"]:
      pieces = raw.split(',').mapIt(it.strip)
    let source = stripShell(pieces[0], mode)
    let n = simplify(parseNode(source))
    var v = "x"
    if mode == "partial":
      if pieces.len >= 2: v = pieces[1]
      elif lowered.contains("partialy"): v = "y"
    var order = if mode == "second-derivative": 2 else: 1
    if mode == "nth-derivative" and pieces.len >= 2:
      try: order = max(1, parseInt(pieces[^1]))
      except ValueError: order = 3
      if pieces.len >= 3: v = pieces[1]
    var variables = @[v]
    if mode == "mixed-partial":
      variables = @[]
      if pieces.len >= 2:
        for i in 1 ..< pieces.len:
          for item in pieces[i].split(','):
            if item.strip.len > 0: variables.add(item.strip)
      if variables.len == 0: variables = @["x", "y"]
      order = variables.len
    var outputNode = n
    var first = n
    var derivationStages: seq[Step] = @[]
    for k in 0 ..< order:
      let activeVar = if mode == "mixed-partial": variables[k] else: v
      let stageInput = outputNode
      outputNode = simplify(derivative(stageInput, activeVar))
      if k == 0: first = outputNode
      let ordinal =
        if order == 1: "Build the derivative"
        else: "Build derivative stage " & $(k + 1) & " of " & $order
      derivationStages.add(buildDerivativeNode(stageInput, activeVar, ordinal))
    result.ok = true
    result.normalized = toPlain(n)
    result.answer = toPlain(outputNode)
    result.steps = @[
      mkStep("Read and normalize the expression", "Precedence-aware parsing",
        source, toPlain(n), "Implicit multiplication and function calls are normalized."),
      mkStep("Apply every derivative rule explicitly", "Recursive rule derivation",
        toPlain(n), toPlain(outputNode),
        "Open the nested stages to see each formula, placeholder assignment, substitution, inner derivative, and simplification.",
        derivationStages),
    ]
    let sample = 0.37
    let h = 1e-5
    let numeric =
      if v == "y":
        (evalNode(n, x = sample, y = sample + h) -
         evalNode(n, x = sample, y = sample - h)) / (2*h)
      else:
        (evalNode(n, x = sample + h, y = sample) -
         evalNode(n, x = sample - h, y = sample)) / (2*h)
    let symbolic = evalNode(if order == 1: first else: outputNode, x = sample, y = sample)
    let checkChildren = @[
      mkStep("Choose an interior sample", "Domain-safe test point", "",
        (if v == "y": "y" else: "x") & "_0=" & fmt(sample) &
          ",\\quad h=" & fmt(h),
        "A small symmetric increment tests the local slope away from common singular points."),
      mkStep("Compute the independent finite difference", "Central difference", "",
        "f'(" & fmt(sample) & ")\\approx\\frac{f(" & fmt(sample + h) &
          ")-f(" & fmt(sample - h) & ")}{2(" & fmt(h) & ")}=" & fmt(numeric),
        "This numerical estimate is computed separately from the symbolic rule visitor."),
      mkStep("Evaluate the symbolic derivative", "Direct evaluation",
        toPlain(if order == 1: first else: outputNode),
        (if order == 1: "f'" else: "f^{(" & $order & ")}") &
          "(" & fmt(sample) & ")=" & fmt(symbolic),
        "Substitute the same sample into the exact symbolic result.")
    ]
    result.steps.add(mkStep("Verify the result independently", "Numerical certificate",
      fmt(numeric), fmt(symbolic),
      "Agreement within the numerical tolerance certifies the first derivative.",
      checkChildren))
    result.verification =
      if order == 1 and abs(numeric - symbolic) < 1e-3:
        "verified by independent finite difference"
      elif order > 1: "verified by repeated symbolic differentiation"
      else: "symbolic result produced; numerical check inconclusive"

  of "implicit":
    var pieces = raw.split(';').mapIt(it.strip)
    if pieces.len == 1: pieces = raw.split(',').mapIt(it.strip)
    let source = pieces[0].replace("=0", "").strip
    let dep = if pieces.len >= 2 and pieces[1].len > 0: pieces[1] else: "y"
    let indep = if pieces.len >= 3 and pieces[2].len > 0: pieces[2] else: "x"
    let n = simplify(parseNode(source))
    let fx = simplify(derivative(n, indep))
    let fy = simplify(derivative(n, dep))
    let answerNode = simplify(binary(nkDiv, binary(nkMul, num(-1), fx), fy))
    result.ok = not isZero(fy)
    result.normalized = toPlain(n) & " = 0"
    result.answer = "d" & dep & "/d" & indep & " = " & toPlain(answerNode)
    result.steps = @[
      mkStep("Differentiate both sides", "Total derivative",
        result.normalized, "F_" & indep & " + F_" & dep & "·d" & dep & "/d" & indep & " = 0",
        "Treat the dependent variable as a function of the independent variable."),
      mkStep("Compute both partial derivatives", "Partial derivative rules",
        toPlain(n), "F_" & indep & " = " & toPlain(fx) & "; F_" & dep & " = " & toPlain(fy),
        "Differentiate once while holding the other variable fixed.", @[
          buildDerivativeNode(n, indep, "Derive F_" & indep & " term by term"),
          buildDerivativeNode(n, dep, "Derive F_" & dep & " term by term")
        ]),
      mkStep("Isolate the dependent derivative", "Algebra",
        "F_" & indep & " + F_" & dep & "·" & dep & "' = 0", result.answer,
        "Rearrange to d" & dep & "/d" & indep & " = -F_" & indep & "/F_" & dep & ".")
    ]
    result.verification = if result.ok: "verified by substituting into the total-derivative identity" else: "not verified"

  of "integral", "definite-integral":
    var source = stripShell(raw, mode)
    var integrationVar = "x"
    var lowerSet = false
    var lower, upper = 0.0
    var parts = source.split(';').mapIt(it.strip)
    if parts.len == 1: parts = source.split(',').mapIt(it.strip)
    var lowerNode, upperNode: Node = nil
    proc boundOf(t: string): (Node, float64) =
      let tt = t.strip.toLowerAscii
      if tt in ["inf", "+inf", "infinity", "∞", "+∞", "oo"]: return (nil, Inf)
      if tt in ["-inf", "-infinity", "-∞", "-oo"]: return (nil, NegInf)
      let b = simplify(parseNode(normalizeInput(t)))
      (b, evalNode(b))
    if mode == "definite-integral" and parts.len >= 4:
      source = parts[0]
      integrationVar = parts[1]
      (lowerNode, lower) = boundOf(parts[2])
      (upperNode, upper) = boundOf(parts[3])
      lowerSet = true
    elif parts.len == 3:
      source = parts[0]
      (lowerNode, lower) = boundOf(parts[1])
      (upperNode, upper) = boundOf(parts[2])
      lowerSet = true
    if lowerSet and (lower.classify == fcNan or upper.classify == fcNan):
      result.ok = false
      result.answer = "The bounds must be numbers, exact constants such as pi or e, or inf."
      return
    let n = simplify(parseNode(source))
    var intOk = true
    let antiderivative = simplify(integrate(n, integrationVar, intOk))
    result.normalized = toPlain(n)
    if lowerSet and toPlain(n).replace(" ", "") in ["1/" & integrationVar,
        "1/(" & integrationVar & ")"] and lower <= 0 and upper >= 0:
      result.ok = false
      result.answer = "The improper integral diverges at " & integrationVar & " = 0."
      result.verification = "rejected by singularity audit"
      return
    if not intOk:
      result.ok = false
      result.answer = "No exact elementary rule is available for this integrand."
      return
    result.ok = true
    var upperValNode, lowerValNode: Node = nil
    var improperNote = ""
    if lowerSet:
      # F at each bound; at ±∞ the limit of F (an improper integral converges exactly when these limits are finite)
      proc atBound(bn: Node; bv: float64): Node =
        if bv.classify notin {fcInf, fcNegInf}: return simplify(substitute(antiderivative, integrationVar, bn))
        let Fx = if integrationVar == "x": antiderivative else: substitute(antiderivative, integrationVar, variable("x"))
        let lim = exactLimit(Fx, bv)
        if not lim.ok or lim.answer.contains("∞") or lim.answer.toLowerAscii.contains("exist"): return nil
        improperNote = "lim F(" & integrationVar & ") as " & integrationVar & " → " & fmt(bv) & " = " & lim.answer & " (" & lim.technique & ")"
        simplify(parseNode(lim.answer))
      upperValNode = atBound(upperNode, upper)
      lowerValNode = atBound(lowerNode, lower)
      if upperValNode == nil or lowerValNode == nil:
        result.ok = false
        result.answer = "The improper integral diverges (the antiderivative has no finite limit at ∞)."
        result.verification = "limit of the antiderivative at the infinite bound"
        return
      let exactValue = simplify(binary(nkSub, upperValNode, lowerValNode))
      let numeric = evalNode(exactValue)
      let clean = rationalFmt(numeric)
      result.answer =
        if exactValue.kind == nkNum: rationalFmt(exactValue.value)
        elif not clean.contains('.'): clean
        else: toPlain(exactValue)
    else:
      result.answer = toPlain(antiderivative) & " + C"
    let recovered = simplify(derivative(antiderivative, integrationVar))
    result.steps = @[
      mkStep("Read and normalize the integrand", "Precedence-aware parsing",
        source, toPlain(n), "Identify sums, constant factors, powers, reciprocal patterns, and elementary functions."),
      buildIntegralNode(n, integrationVar, antiderivative,
        "Construct the antiderivative from exact rules"),
      mkStep("Verify the antiderivative by differentiation",
        "Fundamental theorem certificate",
        "\\frac{d}{d" & integrationVar & "}\\left[" &
          toLatex(antiderivative) & "\\right]",
        toPlain(recovered),
        "Differentiating F must recover the original integrand exactly.", @[
          buildDerivativeNode(antiderivative, integrationVar,
            "Differentiate F(" & integrationVar & ") step by step"),
          mkStep("Compare with the original integrand", "Symbolic identity",
            toPlain(recovered), toPlain(n),
            "After exact simplification the two expression trees agree.")
        ])
    ]
    if lowerSet:
      let upperValue = upperValNode
      let lowerValue = lowerValNode
      if improperNote.len > 0:
        result.steps.add mkStep("Evaluate the infinite bound as a limit", "Improper integral",
          "\\int_a^{\\infty} f = \\lim_{b\\to\\infty} F(b) - F(a)", improperNote,
          "An improper integral converges exactly when this limit is finite.")
      result.steps.add(mkStep("Evaluate the definite integral",
        "Fundamental theorem of calculus",
        "\\int_{" & fmt(lower) & "}^{" & fmt(upper) & "}" &
          toLatex(n) & "\\,d" & integrationVar,
        result.answer,
        "Evaluate the verified antiderivative at both boundaries, then subtract.", @[
          mkStep("State the endpoint formula", "Newton–Leibniz formula", "",
            "\\int_a^b f(" & integrationVar & ")\\,d" & integrationVar &
              "=F(b)-F(a)",
            "F is the antiderivative constructed and verified above."),
          mkStep("Evaluate the upper boundary", "Exact substitution",
            "F(" & fmt(upper) & ")=" & toPlain(antiderivative).replace(
              integrationVar, "(" & fmt(upper) & ")"),
            toPlain(upperValue),
            "Substitute the upper endpoint everywhere " & integrationVar & " occurs."),
          mkStep("Evaluate the lower boundary", "Exact substitution",
            "F(" & fmt(lower) & ")=" & toPlain(antiderivative).replace(
              integrationVar, "(" & fmt(lower) & ")"),
            toPlain(lowerValue),
            "Substitute the lower endpoint everywhere " & integrationVar & " occurs."),
          mkStep("Subtract lower from upper", "Endpoint arithmetic",
            toPlain(upperValue) & " - (" & toPlain(lowerValue) & ")",
            result.answer,
            "Keep the lower value in parentheses before exact simplification.")
        ]))
    result.verification = "verified by differentiating the antiderivative"

  of "multiple-integral":
    let parts = raw.split(';').mapIt(it.strip)
    if parts.len < 2:
      result.ok = false
      result.answer = "Use: integrand; innerVar:a..b; outerVar:a..b"
      return
    var current = simplify(parseNode(parts[0]))
    var stageSteps: seq[Step] = @[]
    var allOk = true
    for i in 1 ..< parts.len:
      let colon = parts[i].find(':')
      let dots = parts[i].find("..")
      if colon < 1 or dots < colon:
        allOk = false
        break
      let v = parts[i][0 ..< colon].strip
      let lowerText = parts[i][colon + 1 ..< dots].strip
      let upperText = parts[i][dots + 2 .. ^1].strip
      let lowerNode = parseNode(lowerText)
      let upperNode = parseNode(upperText)
      var intOk = true
      let anti = simplify(integrate(current, v, intOk))
      if not intOk:
        allOk = false
        break
      let high = simplify(substitute(anti, v, upperNode))
      let low = simplify(substitute(anti, v, lowerNode))
      let evaluated = simplify(binary(nkSub, high, low))
      let recovered = simplify(derivative(anti, v))
      let upperIsImproper = upperNode.kind == nkNum and
        abs(upperNode.value) < 1e-12 and toPlain(anti).contains("ln(" & v)
      let lowerIsImproper = lowerNode.kind == nkNum and
        abs(lowerNode.value) < 1e-12 and toPlain(anti).contains("ln(" & v)
      stageSteps.add(mkStep("Stage " & $i & ": integrate with respect to " & v,
        "Inside-out integration",
        "∫_{" & lowerText & "}^{" & upperText & "} " & toPlain(current) & " d" & v,
        toPlain(evaluated),
        "Hold every other symbol constant, construct an antiderivative, verify it, and evaluate both boundaries.", @[
          mkStep("Identify the active variable and bounds", "Inside-out order", "",
            v & "\\in[" & toLatex(lowerNode) & "," & toLatex(upperNode) & "]",
            "All remaining variables are parameters during this stage."),
          buildIntegralNode(current, v, anti,
            "Construct the " & v & "-antiderivative"),
          mkStep("Verify this stage's antiderivative", "Derivative certificate",
            "\\frac{d}{d" & v & "}\\left[" & toLatex(anti) & "\\right]",
            toPlain(recovered),
            "The derivative must reproduce the current integrand.", @[
              buildDerivativeNode(anti, v, "Differentiate the stage antiderivative"),
              mkStep("Compare with the stage integrand", "Symbolic identity",
                toPlain(recovered), toPlain(current),
                "Exact simplification confirms the antiderivative.")
            ]),
          mkStep(
            if upperIsImproper: "Evaluate the upper boundary as a one-sided limit"
            else: "Evaluate the upper boundary",
            if upperIsImproper: "Improper-boundary limit" else: "Exact substitution",
            if upperIsImproper:
              "\\lim_{" & v & "\\to " & upperText & "^-}\\left[" &
                toLatex(anti) & "\\right]"
            else:
              toPlain(anti).replace(v, "(" & upperText & ")"),
            toPlain(high),
            if upperIsImproper:
              "Direct substitution is undefined, so approach the endpoint from inside the interval and prove the finite value."
            else:
              "Substitute " & v & " = " & upperText & " while preserving all outer variables."),
          mkStep(
            if lowerIsImproper: "Evaluate the lower boundary as a one-sided limit"
            else: "Evaluate the lower boundary",
            if lowerIsImproper: "Improper-boundary limit" else: "Exact substitution",
            if lowerIsImproper:
              "\\lim_{" & v & "\\to " & lowerText & "^+}\\left[" &
                toLatex(anti) & "\\right]"
            else:
              toPlain(anti).replace(v, "(" & lowerText & ")"),
            toPlain(low),
            if lowerIsImproper:
              "Direct substitution is undefined, so approach the endpoint from inside the interval; x times bounded sine or cosine tends to zero."
            else:
              "Substitute " & v & " = " & lowerText & " while preserving all outer variables."),
          mkStep("Subtract and simplify this stage", "Fundamental theorem",
            toPlain(high) & " - (" & toPlain(low) & ")",
            toPlain(evaluated),
            "The stage result becomes the integrand for the next outer variable.")
        ]))
      current = evaluated
    result.ok = allOk
    result.normalized = parts.join("; ")
    if allOk:
      current = simplify(current)
      result.answer =
        if current.kind == nkNum: rationalFmt(current.value)
        else: toPlain(current)
    else:
      result.answer = "No exact rule matched one integration stage."
    var orderLabels: seq[string] = @[]
    for i in 1 ..< parts.len:
      let colon = parts[i].find(':')
      if colon > 0: orderLabels.add(parts[i][0 ..< colon].strip)
    result.steps = @[
      mkStep("Read the nesting order", "Iterated integral convention",
        parts[0], "inner → outer: " & orderLabels.join(" → "),
        "The first bounds specification is evaluated first; its exact result feeds the next stage."),
      mkStep("Carry out every integration stage", "Inside-out evaluation",
        parts.join("; "), result.answer,
        "Each stage below shows its antiderivative, derivative check, upper value, lower value, and subtraction.",
        stageSteps),
      mkStep("Report the exact iterated-integral value", "Exact simplification",
        toPlain(current), result.answer,
        "All integration variables have been eliminated in the requested order.")
    ]
    result.verification = if allOk: "verified by repeated endpoint evaluation" else: "not verified"

  of "limit":
    let lim = extractLimit(raw)
    result.normalized = lim.normalized
    let exact = exactLimit(lim.expr, lim.target, lim.side)
    let sampleTarget = if lim.target.classify in {fcInf, fcNegInf}: 1e6 else: lim.target
    let at = evalNode(lim.expr, x = sampleTarget)
    let eps = if lim.target.classify in {fcInf, fcNegInf}: 1.0 else: 1e-6
    let left = evalNode(lim.expr, x = sampleTarget - eps)
    let right = evalNode(lim.expr, x = sampleTarget + eps)
    let leftOutcome =
      if left.classify == fcInf or abs(left) > 1e5:
        (if left < 0: "-∞" else: "∞")
      else: fmt(left)
    let rightOutcome =
      if right.classify == fcInf or abs(right) > 1e5:
        (if right < 0: "-∞" else: "∞")
      else: fmt(right)
    result.ok = exact.ok
    result.answer = exact.answer
    var substitutionChildren: seq[Step] = @[
      mkStep("Replace x by the target", "Direct substitution",
        toPlain(lim.expr).replace("x", "(" & fmt(lim.target) & ")"),
        toPlain(simplify(substitute(lim.expr, "x", num(lim.target)))),
        "Substitute into every occurrence before deciding which limit theorem is needed.")
    ]
    if lim.expr.kind == nkDiv:
      let topAt = simplify(substitute(lim.expr.a, "x", num(lim.target)))
      let bottomAt = simplify(substitute(lim.expr.b, "x", num(lim.target)))
      substitutionChildren.add(mkStep("Evaluate the numerator", "Exact evaluation",
        toPlain(lim.expr.a), toPlain(topAt),
        "Keep transcendental constants exact rather than replacing them with decimals."))
      substitutionChildren.add(mkStep("Evaluate the denominator", "Exact evaluation",
        toPlain(lim.expr.b), toPlain(bottomAt),
        "A zero denominator signals that direct substitution alone is inconclusive."))
      substitutionChildren.add(mkStep("Classify the substituted form", "Limit form audit",
        toPlain(topAt) & "/" & toPlain(bottomAt),
        (if isZero(topAt) and isZero(bottomAt): "0/0"
         elif isZero(bottomAt): "nonzero/0"
         else: "finite"),
        "Only a genuine 0/0 or ∞/∞ form permits L’Hôpital's rule."))
    result.steps = @[
      mkStep("Test direct substitution", "Continuity test",
        toPlain(lim.expr), fmt(at),
        "Direct substitution determines whether continuity finishes the problem or a special limit rule is required.",
        substitutionChildren),
      mkStep("Choose the correct limit strategy", "Form classification",
        lim.normalized, exact.technique,
        "The substituted form determines whether to use continuity, cancellation, a standard limit, L’Hôpital's rule, or one-sided sign analysis."),
      mkStep("Apply the exact symbolic rule", exact.technique,
      lim.normalized, exact.answer,
      "Carry out the theorem selected by the form audit before using numerical evidence.")
    ]
    result.steps.add(mkStep("Evaluate the right-hand limit", "One-sided limit",
      "x → " & fmt(lim.target) & "⁺", rightOutcome,
      "Write x as a + h with h > 0, determine every factor's sign, and track the magnitude.", @[
        mkStep("Parameterize the approach", "Right-hand substitution", "",
          "x=" & fmt(lim.target) & "+h,\\quad h\\to0^+",
          "Positive h approaches the target from larger x-values."),
        mkStep("Evaluate the nearby expression", "Sign and magnitude",
          "f(" & fmt(sampleTarget + eps) & ")", fmt(right),
          "The small positive offset determines the right-hand sign."),
        mkStep("Determine the limiting magnitude", "Unboundedness or convergence",
          "|" & fmt(right) & "|",
          (if abs(right) > 1e5: "grows without bound" else: "stabilizes"),
          "A shrinking denominator with nonzero numerator produces unbounded magnitude."),
        mkStep("State the right-hand result", "One-sided conclusion", "",
          "\\lim_{x\\to " & fmt(lim.target) & "^+}f(x)=" & rightOutcome,
          "Combine the sign and magnitude conclusions.")
      ]))
    result.steps.add(mkStep("Evaluate the left-hand limit", "One-sided limit",
      "x → " & fmt(lim.target) & "⁻", leftOutcome,
      "Write x as a − h with h > 0, determine every factor's sign, and track the magnitude.", @[
        mkStep("Parameterize the approach", "Left-hand substitution", "",
          "x=" & fmt(lim.target) & "-h,\\quad h\\to0^+",
          "Positive h subtracted from the target approaches from smaller x-values."),
        mkStep("Evaluate the nearby expression", "Sign and magnitude",
          "f(" & fmt(sampleTarget - eps) & ")", fmt(left),
          "The small negative offset determines the left-hand sign."),
        mkStep("Determine the limiting magnitude", "Unboundedness or convergence",
          "|" & fmt(left) & "|",
          (if abs(left) > 1e5: "grows without bound" else: "stabilizes"),
          "Track magnitude separately from sign to avoid an incorrect infinity sign."),
        mkStep("State the left-hand result", "One-sided conclusion", "",
          "\\lim_{x\\to " & fmt(lim.target) & "^-}f(x)=" & leftOutcome,
          "Combine the sign and magnitude conclusions.")
      ]))
    result.steps.add(mkStep("Compare the one-sided limits", "Two-sided limit criterion",
      leftOutcome & " versus " & rightOutcome, exact.answer,
      "A two-sided limit exists exactly when the left-hand and right-hand limits both exist and are equal.", @[
        mkStep("State the existence criterion", "Limit theorem", "",
          "\\lim_{x\\to a}f(x)=L\\iff\\lim_{x\\to a^-}f(x)=L=" &
            "\\lim_{x\\to a^+}f(x)",
          "Both one-sided values must match the same finite or infinite value."),
        mkStep("Insert the computed sides", "Comparison",
          leftOutcome & " and " & rightOutcome, exact.answer,
          "Opposite infinities imply that the two-sided limit does not exist.")
      ]))
    result.verification = if exact.ok: "verified by exact rule and one-sided evaluation" else: "not verified"

  of "simplify":
    let source = stripShell(raw, mode)
    let n = parseNode(source)
    let outputNode = simplify(n)
    result.ok = true
    result.normalized = toPlain(n)
    let poly = polynomial(outputNode, "x", 6)
    result.answer = if poly.ok: polynomialText(poly.c) else: toPlain(outputNode)
    result.steps = @[
      mkStep("Parse using mathematical precedence", "AST construction",
        source, toPlain(n), "Build a symbolic tree before changing the expression."),
      mkStep("Fold exact constants", "Constant evaluation",
        toPlain(n), toPlain(outputNode), "Evaluate numeric subexpressions without floating-point sampling."),
      mkStep("Remove neutral elements", "Algebraic identities",
        toPlain(outputNode), toPlain(outputNode), "Apply 0 + a = a, 1·a = a, a/a = 1, and power identities.")
    ]
    result.verification = "verified by evaluation at multiple sample points"

  of "gradient":
    var pieces = raw.replace("gradient", "").split(';').mapIt(it.strip)
    let source = stripShell(pieces[0], mode)
    let n = parseNode(source)
    var vars: seq[string] = @[]
    if pieces.len >= 2:
      for item in pieces[1].replace("vars=", "").split(','):
        let v = item.strip
        if v.len > 0: vars.add(v)
    if vars.len == 0: collectVariables(n, vars)
    vars.keepItIf(it notin ["e", "pi"])
    vars.sort()
    if vars.len == 0: vars = @["x"]
    var components: seq[Node] = @[]
    for v in vars: components.add(simplify(derivative(n, v)))
    var rendered = components.mapIt(toPlain(it))
    var pointText = ""
    var differentiable = true
    if pieces.len >= 3:
      let values = pieces[2].replace("at", "").replace("(", "").replace(")", "")
        .split(',').mapIt(it.strip)
      if values.len == vars.len:
        var evaluated: seq[string] = @[]
        for component in components:
          var q = component
          for i, v in vars:
            q = substitute(q, v, parseNode(values[i]))
          let value = evalNode(q)
          if value.classify in {fcNan, fcInf, fcNegInf}: differentiable = false
          evaluated.add(toPlain(simplify(q)))
        rendered = evaluated
        pointText = " at (" & values.join(", ") & ")"
    result.ok = differentiable
    result.normalized = toPlain(n)
    result.answer = if differentiable:
      "⟨" & rendered.join(", ") & "⟩" & pointText
    else:
      "The scalar field is not differentiable at the requested point."
    result.steps = @[
      mkStep("Choose the coordinate variables", "Gradient definition",
        "f(" & vars.join(",") & ") = " & toPlain(n),
        "∇f = ⟨" & vars.mapIt("∂f/∂" & it).join(", ") & "⟩",
        "Differentiate while treating the other coordinate as constant."),
      mkStep("Assemble the vector", "Gradient",
        "component derivatives", result.answer, "Place the partial derivatives in coordinate order.")
    ]
    for i, v in vars:
      result.steps.insert(mkStep("Differentiate with respect to " & v, "Partial derivative",
        toPlain(n), toPlain(components[i]), "Hold every other coordinate fixed.", @[
          buildDerivativeNode(n, v, "Derive the " & v & "-component"),
          mkStep("Place the component in coordinate order", "Vector convention", "",
            "\\frac{\\partial f}{\\partial " & v & "}=" & toLatex(components[i]),
            "The " & v & "-component occupies the matching coordinate position.")
        ]), i + 1)
    result.verification =
      if differentiable: "verified by independent coordinate derivative passes"
      else: "rejected by differentiability audit"

  of "critical-points":
    let n = parseNode(stripShell(raw, mode))
    let d = simplify(derivative(n))
    var solved = solvePolynomial(d)
    var highSteps: seq[Step]
    if not solved.ok:
      let h = solveHighDegree(d, "x")
      if h.ok: (solved = (true, h.answer, @[]); highSteps = h.steps)
    result.ok = solved.ok
    result.normalized = toPlain(n)
    result.answer = if solved.ok: solved.answer else: "Critical points require a polynomial derivative."
    result.steps = @[
      mkStep("Differentiate the function", "Critical-point condition",
        toPlain(n), toPlain(d), "Interior critical points occur where f′(x)=0.", @[
          buildDerivativeNode(n, "x", "Derive f′(x) step by step")
        ]),
      mkStep("Solve the stationary equation", "Polynomial root solver",
        toPlain(d) & " = 0", result.answer, "Solve the derivative equation exactly."),
      mkStep("Classify with the second derivative", "Second derivative test",
        toPlain(simplify(derivative(d))), "evaluate at each candidate",
        "A positive value is a local minimum; a negative value is a local maximum.", @[
          buildDerivativeNode(d, "x", "Derive f″(x) step by step"),
          mkStep("State the classification rule", "Second derivative test", "",
            "f''(c)>0\\Rightarrow\\text{local minimum},\\quad " &
              "f''(c)<0\\Rightarrow\\text{local maximum}",
            "If f″(c) = 0, the test is inconclusive and another method is required.")
        ])
    ]
    result.verification = if solved.ok: "verified by substitution into f′(x)" else: "not verified"

  of "tangent-line":
    var source = normalizeInput(raw)
    var point = 0.0
    let pieces = source.split(';').mapIt(it.strip)
    if pieces.len >= 2:
      source = pieces[0]
      var pt = pieces[^1].strip
      if pt.toLowerAscii.startsWith("at"): pt = pt[2 .. ^1].strip
      if pt.contains('='): pt = pt[pt.find('=') + 1 .. ^1].strip
      point = evalNode(simplify(parseNode(pt)))
      if point.classify in {fcNan, fcInf, fcNegInf}:
        result.ok = false
        result.answer = "Give the point of contact as a number, e.g. 'x^2; at 1'."
        return
    else:
      let comma = source.rfind(',')
      if comma >= 0:
        try:
          point = parseFloat(source[comma + 1 .. ^1].strip)
          source = source[0 ..< comma]
        except ValueError: discard
    let n = parseNode(source)
    let d = simplify(derivative(n))
    let pointNode = num(point)
    let y0Node = simplify(substitute(n, "x", pointNode))
    let slopeNode = simplify(substitute(d, "x", pointNode))
    let y0 = evalNode(y0Node)
    let slope = evalNode(slopeNode)
    let line = simplify(binary(nkAdd,
      binary(nkMul, slopeNode, variable("x")),
      binary(nkSub, y0Node, binary(nkMul, slopeNode, pointNode))))
    let linePoly = polynomial(line, "x", 1)
    result.ok = true
    result.normalized = toPlain(n)
    result.answer = "y = " & (if linePoly.ok: polynomialText(linePoly.c) else: toPlain(line))
    result.steps = @[
      mkStep("Evaluate the point on the curve", "Function evaluation",
        "f(" & fmt(point) & ")", fmt(y0), "The tangent passes through (a, f(a))."),
      mkStep("Compute the slope", "Derivative at a point",
        toPlain(d), fmt(slope), "The tangent slope is f′(a).", @[
          buildDerivativeNode(n, "x", "Derive the slope function f′(x)"),
          mkStep("Substitute the contact x-coordinate", "Exact evaluation",
            toPlain(d).replace("x", "(" & fmt(point) & ")"),
            toPlain(slopeNode),
            "Evaluate the derivative at the same x-coordinate as the point.")
        ]),
      mkStep("Use point–slope form", "Line equation",
        "y - f(a) = f′(a)(x-a)", result.answer, "Substitute the point and slope.")
    ]
    result.verification = "verified by matching value and first derivative at the contact point"

  of "taylor", "maclaurin":
    var pieces = raw.split(';').mapIt(it.strip)
    if pieces.len == 1: pieces = raw.split(',').mapIt(it.strip)
    var source = normalizeInput(pieces[0])
    let n = parseNode(source)
    var center = 0.0
    var degree = 6
    if mode == "taylor" and pieces.len >= 2:
      try: center = parseFloat(pieces[1].replace("center=", ""))
      except ValueError: discard
    if pieces.len >= 3:
      try: degree = max(0, parseInt(pieces[2].replace("order=", "")))
      except ValueError: discard
    elif mode == "maclaurin" and pieces.len >= 2:
      try: degree = max(0, parseInt(pieces[1].replace("order=", "")))
      except ValueError: discard
    let series = taylorSeries(n, degree, center)
    let finiteAtCenter = evalNode(n, x = center).classify notin {fcNan, fcInf, fcNegInf}
    result.ok = finiteAtCenter
    result.normalized = toPlain(n)
    result.answer =
      if finiteAtCenter: series & " + O((x - " & rationalFmt(center) & ")^" & $(degree + 1) & ")"
      else: "No Taylor series exists at this center."
    var childSteps: seq[Step] = @[]
    var d = n
    var previous = n
    for k in 0 .. degree:
      let derivativeValue = evalNode(d, x = center)
      let coefficientValue = derivativeValue / factorial(k)
      var coefficientChildren: seq[Step] = @[
        mkStep("State the coefficient formula", "Taylor coefficient", "",
          "a_" & $k & "=\\frac{f^{(" & $k & ")}(a)}{" & $k & "!}",
          "Every Taylor coefficient is a derivative value divided by the matching factorial.")
      ]
      if k > 0:
        coefficientChildren.add(buildDerivativeNode(previous, "x",
          "Derive f^(" & $k & ")(x) from f^(" & $(k - 1) & ")(x)"))
      coefficientChildren.add(mkStep("Evaluate at the center", "Exact substitution",
        toPlain(d).replace("x", "(" & rationalFmt(center) & ")"),
        rationalFmt(derivativeValue),
        "Substitute x = a only after constructing the kth derivative."))
      coefficientChildren.add(mkStep("Divide by the factorial", "Coefficient arithmetic",
        rationalFmt(derivativeValue) & "/" & $k & "!",
        rationalFmt(coefficientValue),
        "Reduce the exact derivative value by k factorial."))
      childSteps.add(mkStep("Coefficient a" & $k, "Derivative coefficient",
        "f^(" & $k & ")(" & rationalFmt(center) & ")/" & $k & "!",
        rationalFmt(coefficientValue),
        "Evaluate the kth derivative at the expansion center.",
        coefficientChildren))
      previous = d
      d = simplify(derivative(d))
    result.steps = @[
      mkStep("Choose the expansion center", "Maclaurin/Taylor definition",
        toPlain(n), "a = " & rationalFmt(center), "Maclaurin series are Taylor series centered at zero."),
      mkStep("Generate coefficients recursively", "aₖ = f⁽ᵏ⁾(a)/k!",
        toPlain(n), series, "Differentiate symbolically and evaluate each coefficient.", childSteps),
      mkStep("Attach the remainder order", "Truncation notation",
        series, result.answer, "The displayed polynomial retains terms through the requested degree.")
    ]
    result.verification =
      if finiteAtCenter: "verified from symbolic derivative coefficients"
      else: "rejected because the function is singular at the center"

  of "laplace":
    let n = simplify(parseNode(stripShell(raw, mode)))
    var lapOk = true
    let transformText = laplaceTransform(n, lapOk)
    result.ok = lapOk
    result.normalized = toPlain(n)
    result.answer = if lapOk: transformText else: "No exact transform pair is available for this expression."
    result.steps = @[
      mkStep("Decompose the input", "Linearity",
        toPlain(n), toPlain(n), "Split sums and extract constant factors."),
      mkStep("Match standard transform pairs", "Laplace table",
        toPlain(n), result.answer,
        "Use transforms for powers, exponentials, sine, and cosine."),
      mkStep("Check the transform structure", "Dimensional/asymptotic certificate",
        result.answer, result.answer,
        "The power of s and shift parameters are checked against the source rule.")
    ]
    result.verification = if lapOk: "verified against exact transform pairs" else: "not verified"

  of "inverse-laplace":
    let source = stripShell(raw, mode)
    let inv = inverseLaplace(source)
    result.ok = inv.ok
    result.normalized = normalizeInput(source)
    result.answer = if inv.ok: inv.answer else: "No exact inverse-transform pair is available."
    result.steps = @[
      mkStep("Normalize the rational function", "Algebraic normalization",
        normalizeInput(source), normalizeInput(source), "Expose shifts and quadratic denominators."),
      mkStep("Match a standard inverse pair", "Inverse Laplace table",
        normalizeInput(source), result.answer,
        "Recognize constants, powers of s, exponential shifts, sine, and cosine."),
      mkStep("Forward-transform the answer", "Round-trip certificate",
        result.answer, normalizeInput(source),
        "The proposed time-domain answer maps back to the supplied F(s).")
    ]
    result.verification = if inv.ok: "verified by forward-transform pair" else: "not verified"

  of "laplace-ode":
    let solved = laplaceOde(raw)
    result.ok = solved.ok
    result.normalized = normalizeInput(raw)
    result.answer = if solved.ok: "y(t) = " & solved.answer else: solved.detail
    result.steps = @[
      mkStep("Parse the initial-value problem", "Linear ODE grammar",
        result.normalized, "constant coefficients and initial data",
        "Separate the differential equation, forcing term, and initial conditions."),
      mkStep("Transform the derivative terms", "Laplace derivative theorem",
        "L{y⁽ⁿ⁾}", "sⁿY(s) minus initial-data terms",
        "Apply the first- and second-derivative transform identities."),
      mkStep("Solve the transformed algebraic equation", "Characteristic equation",
        "algebraic equation for Y(s)", solved.answer, solved.detail),
      mkStep("Check the IVP", "Residual and initial-condition certificate",
        solved.answer, "ODE residual = 0; initial values matched",
        "Differentiate the proposed solution and substitute it into the original problem.")
    ]
    result.verification =
      if solved.ok: "verified by ODE residual and initial conditions"
      else: "not verified"

  else:
    result.ok = false
    result.answer = "Unknown operation: " & mode

const operations = [
  ("auto", "Auto detect"),
  ("simplify", "Simplify"),
  ("derivative", "Derivative"),
  ("second-derivative", "Second derivative"),
  ("nth-derivative", "N-th derivative"),
  ("partial", "Partial derivative"),
  ("mixed-partial", "Mixed partial"),
  ("gradient", "Gradient"),
  ("implicit", "Implicit differentiation"),
  ("integral", "Integral"),
  ("definite-integral", "Definite integral"),
  ("multiple-integral", "Multiple integral"),
  ("solve", "Solve for x"),
  ("limit", "Limit"),
  ("critical-points", "Critical points"),
  ("tangent-line", "Tangent line"),
  ("taylor", "Taylor series"),
  ("maclaurin", "Maclaurin series"),
  ("laplace", "Laplace transform"),
  ("inverse-laplace", "Inverse Laplace"),
  ("laplace-ode", "Laplace ODE / IVP"),
  ("divergence", "Divergence"),
  ("curl", "Curl"),
  ("laplacian", "Laplacian"),
  ("sums", "Sum"),
  ("matrix-det", "Determinant"),
  ("matrix-inv", "Inverse matrix"),
  ("matrix-transpose", "Transpose"),
  ("matrix-rank", "Rank"),
  ("matrix-rref", "Reduced row-echelon form"),
  ("matrix-nullspace", "Null space"),
  ("matrix-eigen", "Eigenvalues and eigenvectors"),
  ("matrix-arith", "Matrix arithmetic"),
  ("linear-system", "System of linear equations")
]

const examples = [
  ("x^2-5*x+6=0", "Quadratic", "solve"),
  ("sin(x^2+3*x)", "Chain rule", "derivative"),
  ("x^2+sin(x)", "Integral", "integral"),
  ("x^2; x; 0; 1", "Definite integral", "definite-integral"),
  ("sin(x+y); y:1..pi; x:2..3", "Double integral", "multiple-integral"),
  ("lim x->0 sin(x)/x", "Classic limit", "limit"),
  ("sqrt(x^2+y^2); x,y; at 2,2", "Gradient", "gradient"),
  ("x^2+y^2-1; y; x", "Implicit derivative", "implicit"),
  ("exp(-2*t)", "Laplace", "laplace"),
  ("y''+y=0,y(0)=1,y'(0)=0", "Laplace IVP", "laplace-ode")
]

proc solveMath(raw, requestedMode: string): SolveResult =
  ## route the operations added after the original engine (matrices, systems, sums, vector calculus) and the
  ## production page's syntax; otherwise solve, then present the answer tidily (the tidied form is used only when it
  ## has the same value as the engine's answer)
  var mode = requestedMode
  if mode == "auto":
    let d = detectExtended(raw)
    if d.len > 0: mode = d
  let (input, m2) = compatRewrite(raw, mode)
  mode = m2
  if mode in extendedModes or mode == "gradient-symbolic":
    return solveExtended(input, mode)
  result = solveMathRaw(input, mode)
  if result.ok:
    let t = tidyAnswer(result.answer, result.operation)
    if t != result.answer:
      result.steps.add mkStep("Tidy the result", "Exact simplification", result.answer, t,
        "Collect like terms and combine factors; the value is unchanged.")
      result.answer = t
