## QOQORO Solve — the web engine for public/solver (v2 page). Built with build-web.sh as a standalone WebAssembly module
## (no BindWeb runtime): public/solver/assets/app.js loads it and implements the page contract
## (#mf, #mode, #go-btn, #output, #detected, #engine-overlay, window.__engineReady, window.renderMath).
## The page markup produced here is the production engine's (result card, step tree, certificate), so the page's own
## CSS and i18n apply unchanged.

include solve_core
import std/json

var inBuf: string
var outBuf: string

proc htmlEsc(s: string): string =
  s.multiReplace(("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"))

proc plainToLatex(t: string): string =
  ## a step or answer field as LaTeX: LaTeX passes through; a pure expression becomes the engine's LaTeX; text → \text
  let s = t.strip
  if s.len == 0: return ""
  if s.contains('\\') or s.contains('{'): return s
  var pure = true
  for ch in s:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', ' ', '+', '-', '*', '/', '^', '(', ')', '.', '_', ','}: pure = false
  if pure and not s.contains(','):
    try:
      let n = parseNode(s)
      if n != nil and toPlain(n).replace(" ", "") == s.replace(" ", ""): return toLatex(parseNode(tidyText(s)))
    except CatchableError: discard
  # formula-like text (a = 0, f^(0)(0)/0!, u=1 + x): typeset in math mode, each side of "=" separately
  var words = 0
  for w in s.split({' ', '(', ')', ',', '=', '+', '-', '*', '/'}):
    if w.len >= 4 and w.allIt(it in {'a'..'z', 'A'..'Z'}) and w notin ["sqrt", "sinh", "cosh", "tanh", "arcsin", "arccos", "arctan"]: inc words
  if words == 0:
    if s.contains('=') and not s.contains("=="):
      return s.split('=').mapIt(plainToLatex(it)).join("=")
    var m = s.multiReplace(("*", "\\cdot "), ("%", "\\%"), ("#", "\\#"), ("&", "\\&"), ("$", "\\$"))
    # x^(…) → x^{(…)} so the whole group is the exponent
    var outS = ""
    var i = 0
    while i < m.len:
      if m[i] == '^' and i + 1 < m.len and m[i + 1] == '(':
        var depth = 0
        var j = i + 1
        while j < m.len:
          if m[j] == '(': inc depth
          elif m[j] == ')':
            dec depth
            if depth == 0: break
          inc j
        outS.add "^{" & m[i + 2 ..< min(j, m.len)] & "}"
        i = j + 1
      else:
        outS.add m[i]
        inc i
    return outS
  "\\text{" & s.multiReplace(("\\", ""), ("{", "("), ("}", ")"), ("_", " "), ("^", " to the power "), ("&", "and"), ("%", " percent"), ("#", "no. "), ("$", ""), ("·", "×")) & "}"

proc exprTex(t: string): string =
  ## an expression that may contain i, sqrt(..), ≈
  var s = t.strip.replace("≈", "\\approx ")
  if s.contains("*i") or s.endsWith(" i") or s == "i" or s == "-i" or s.contains("i ") and s.len < 4:
    return textTex(s.replace("*i", "\\,i"))
  let p = plainToLatex(s)
  if p.startsWith("\\text{"): textTex(s) else: p

proc matrixTex(t: string): string =
  ## "[[1, 2], [3, 4]]" or "[1, 2]" → pmatrix (entries as LaTeX)
  var ok = false
  let ents = literalEntries(t, ok)
  if not ok: return exprTex(t)
  if ents.len == 1 and not t.strip.startsWith("[["):
    return "\\begin{pmatrix}" & ents[0].mapIt(exprTex(it)).join(" \\\\ ") & "\\end{pmatrix}"
  "\\begin{pmatrix}" & ents.mapIt(it.mapIt(exprTex(it)).join(" & ")).join(" \\\\ ") & "\\end{pmatrix}"

proc answerTex(ans, op: string): string =
  let a = ans.strip
  if a.len == 0: return ""
  if op.startsWith("matrix-") or op == "matrix-arith":
    if a.startsWith("["): return matrixTex(a)
    if a.startsWith("det(A) = "): return "\\det(A)=" & exprTex(a[9 .. ^1])
    if a.startsWith("rank(A) = "): return "\\operatorname{rank}(A)=" & a[10 .. ^1]
    if a.startsWith("null(A) = "):
      let r = a[10 .. ^1]
      if r.startsWith("span{"):
        return "\\operatorname{null}(A)=\\operatorname{span}\\left\\{" & splitTop(r[5 ..< r.len - 1]).mapIt(matrixTex(it)).join(",\\ ") & "\\right\\}"
      return "\\operatorname{null}(A)=\\{\\mathbf{0}\\}"
    if a.startsWith("λ"):
      var parts: seq[string]
      for q in a.split(';'):
        let t = q.strip
        let colon = t.find(": v =")
        var lt = t[t.find('=') + 1 ..< (if colon >= 0: colon else: t.len)].strip
        var mult = ""
        let mp = lt.find("(multiplicity")
        if mp >= 0:
          mult = "\\ (\\times " & lt[mp + 13 ..< lt.find(')', mp)].strip & ")"
          lt = lt[0 ..< mp].strip
        var vec = ""
        if colon >= 0: vec = ":\\ v=" & splitTop(t[colon + 5 .. ^1].strip).mapIt(matrixTex(it)).join(",\\ ")
        parts.add "\\lambda=" & exprTex(lt) & mult & vec
      return parts.join(",\\quad ")
    return exprTex(a)
  if op == "linear-system":
    if a == "no solution": return "\\text{no solution}"
    var main = a
    var tail = ""
    let k = a.find(" (")
    if k >= 0: (main = a[0 ..< k]; tail = "\\quad\\text{" & a[k + 2 ..< a.len - 1] & "}")
    return splitTop(main).mapIt((let e = it.find('='); it[0 ..< e].strip & "=" & exprTex(it[e + 1 .. ^1]))).join(",\\quad ") & tail
  if a.startsWith("⟨") or a.startsWith("∇f = ⟨"):
    let o = a.find("⟨")
    let c = a.find("⟩")
    let comps = a[o + "⟨".len ..< c].split(", ").mapIt(exprTex(it))
    let pre = if a.startsWith("∇"): "\\nabla f=" else: ""
    let at = a[c + "⟩".len .. ^1].strip
    return pre & "\\left\\langle " & comps.join(",\\ ") & "\\right\\rangle" & (if at.len > 0: "\\ \\text{" & at & "}" else: "")
  if op == "curl" and a.startsWith("("):
    return "\\nabla\\times F=\\left(" & splitTop(a[1 ..< a.len - 1]).mapIt(exprTex(it)).join(",\\ ") & "\\right)"
  if a.contains(" or "):
    var parts: seq[string]
    for it in a.split(" or "):
      let t = it.strip
      let sep = if t.contains(" ≈ "): " ≈ " else: " = "
      let e = t.find(sep)
      parts.add(if e > 0: t[0 ..< e] & (if sep == " ≈ ": "\\approx " else: "=") & exprTex(t[e + sep.len .. ^1]) else: exprTex(t))
    return parts.join("\\quad\\text{or}\\quad ")
  if a.contains("O("):
    let k = a.find("+ O(")
    return (if k > 0: plainToLatex(a[0 ..< k]) & "+O\\left(" & plainToLatex(a[k + 4 ..< a.len - 1]) & "\\right)" else: plainToLatex(a))
  if a.endsWith("+ C"): return plainToLatex(a[0 ..< a.len - 3]) & "+C"
  let e = a.find(" = ")
  if e > 0 and e < 12: return a[0 ..< e].replace("dy/dx", "\\frac{dy}{dx}") & "=" & exprTex(a[e + 3 .. ^1])
  exprTex(a)

proc mathSpan(tex: string): string =
  "<span class=\"math\" data-latex=\"" & htmlEsc(tex) & "\">\\(" & htmlEsc(tex) & "\\)</span>"

proc countNodes(steps: seq[Step]): int =
  for s in steps: result += 1 + countNodes(s.children)

var budget = 0          ## step nodes still allowed in this result (very large trees are folded)

proc stepHtml(s: Step; num: string; depth: int): string =
  dec budget
  result = "<details class=\"step depth-" & $min(depth, 3) & "\"" & (if depth < 2: " open" else: "") & "><summary><span class=\"step-no\">" &
           num & "</span><span><b>" & htmlEsc(s.title) & "</b><small>" & htmlEsc(s.rule) & "</small></span></summary><div class=\"step-body\">"
  if s.explanation.len > 0: result.add "<p>" & htmlEsc(s.explanation) & "</p>"
  let b = plainToLatex(s.before)
  let a = plainToLatex(s.after)
  if b.len > 0 and a.len > 0:
    result.add "<div class=\"equation\"><div><label>Before</label>" & mathSpan(b) & "</div><span class=\"arrow\">→</span><div><label>After</label>" & mathSpan(a) & "</div></div>"
  elif b.len > 0 or a.len > 0:
    result.add "<div class=\"equation single\"><div><label>Rule or result</label>" & mathSpan(if a.len > 0: a else: b) & "</div></div>"
  if s.children.len > 0 and (budget <= 0 or depth >= 5):
    result.add "<p class=\"note\">+ " & $countNodes(s.children) & " more detailed sub-steps (the full derivation is in the command-line report).</p>"
  else:
    for i, k in s.children:
      if budget <= 0:
        result.add "<p class=\"note\">+ " & $countNodes(s.children[i .. ^1]) & " more sub-steps.</p>"
        break
      result.add stepHtml(k, num & "." & $(i + 1), depth + 1)
  result.add "</div></details>"

proc resultHtml(r: SolveResult): string =
  if not r.ok:
    return "<section class=\"result error-card\"><span class=\"eyebrow\">Could not solve</span><h2>" & htmlEsc(r.answer) &
           "</h2><p>Try one of the included examples or choose a more specific operation.</p></section>"
  let ver = if r.verification.len > 0: r.verification else: "exact rules"
  # eigenproblems: eigenvalues in the headline, eigenvectors on their own line below
  var headline = r.answer
  var vectorsLine = ""
  if r.operation == "matrix-eigen" and r.answer.contains(": v ="):
    var vals: seq[string]
    var vecs: seq[string]
    for q in r.answer.split(';'):
      let t = q.strip
      let colon = t.find(": v =")
      vals.add(if colon >= 0: t[0 ..< colon] else: t)
      if colon >= 0: vecs.add "v_{" & $vecs.len.succ & "}=" & splitTop(t[colon + 5 .. ^1].strip).mapIt(matrixTex(it)).join(",\\ ")
    headline = vals.join("; ")
    vectorsLine = vecs.join(",\\quad ")
  result = "\n  <section class=\"result\">\n    <div class=\"result-head\">\n      <div><span class=\"eyebrow\">" & htmlEsc(r.operation) &
           " · Detailed derivation</span>\n        <h2>" & mathSpan(answerTex(headline, r.operation)) & "</h2></div>\n      <span class=\"verified\">✓ " &
           htmlEsc(ver) & "</span>\n    </div>\n"
  if vectorsLine.len > 0:
    result.add "    <div class=\"problem-line\"><span>Eigenvectors</span>" & mathSpan(vectorsLine) & "</div>\n"
  if r.normalized.len > 0:
    let nt = if r.normalized.startsWith("A = "): "A=" & matrixTex(r.normalized[4 .. ^1]) else: plainToLatex(r.normalized)
    result.add "    <div class=\"problem-line\"><span>Normalized problem</span>" & mathSpan(nt) & "</div>\n"
  result.add "    <div class=\"controls\">\n      <button id=\"expand-btn\" class=\"ghost\">Expand all</button>\n      <button id=\"collapse-btn\" class=\"ghost\">Collapse all</button>\n      <span>" &
             $r.steps.len & " strategies · " & $countNodes(r.steps) & " reasoning nodes</span>\n    </div>\n    <div class=\"steps\">"
  budget = 400
  for i, s in r.steps: result.add stepHtml(s, $(i + 1), 0)
  result.add "</div>\n    <footer class=\"certificate\"><b>Verification certificate</b><span>" & htmlEsc(ver) & "</span><small>" &
             htmlEsc(if r.coverage.len > 0: r.coverage else: "QOQORO exact symbolic engine · theorem-backed rules with independent checks") &
             "</small></footer>\n  </section>"

# ── exports for the host

proc NimMain() {.importc, cdecl.}
var started = false
proc qs_init() {.exportc.} =
  ## run the module's top-level initialisation once (globals, constant tables)
  if not started:
    started = true
    when not defined(qsNative): NimMain()

proc str_buf(n: cint): pointer {.exportc.} =
  inBuf.setLen(max(n, 1))
  addr inBuf[0]

proc out_ptr(): pointer {.exportc.} = (if outBuf.len > 0: addr outBuf[0] else: nil)

proc qs_solve(n: cint): cint {.exportc.} =
  ## input: mode \x1f expression; output: {"ok", "operation", "html", "detected", "answer"}
  let req = if n > 0: inBuf[0 ..< n] else: ""
  let k = req.find('\x1f')
  let mode = if k >= 0: req[0 ..< k] else: "auto"
  let expr = if k >= 0: req[k + 1 .. ^1] else: req
  var r: SolveResult
  try: r = solveMath(expr, if mode.len > 0: mode else: "auto")
  except CatchableError as e: r = SolveResult(ok: false, operation: mode, answer: "The engine stopped: " & e.msg)
  except Defect as e: r = SolveResult(ok: false, operation: mode, answer: "The engine stopped: " & e.msg)
  let detected = if r.ok: "Interpreted as <b>" & htmlEsc(r.operation) & "</b>" else: ""
  outBuf = $(%*{"ok": r.ok, "operation": r.operation, "answer": r.answer, "html": resultHtml(r), "detected": detected})
  outBuf.len.cint

proc qs_version(): cint {.exportc.} =
  outBuf = "QOQORO Solve engine 2026-11-28 · native rebuild with exact linear algebra"
  outBuf.len.cint

when defined(qsNative):
  # native smoke test: nim c -d:qsNative -r web_main.nim "det [[1,2],[3,4]]"
  import std/os
  let e = if paramCount() >= 1: paramStr(1) else: "x^2-5*x+6=0"
  let m = if paramCount() >= 2: paramStr(2) else: "auto"
  let req = m & "\x1f" & e
  discard str_buf(req.len.cint)
  for i, ch in req: inBuf[i] = ch
  let n = qs_solve(req.len.cint)
  echo outBuf[0 ..< n]
