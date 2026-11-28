import std/[strutils, math, sequtils, algorithm]
import bindweb, bindwebtypes, bindwebevents
import apis/handles, apis/dom, apis/system

# QOQORO Solve — private in-browser symbolic solver. The engine lives in solve_core.nim.
include solve_core

proc esc(s: string): string =
  s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
   .replace("\"", "&quot;").replace("'", "&#39;")

proc mathSpan(plain: string): string =
  if plain.contains("\\"):
    return "<span class=\"math\" data-latex=\"" & esc(plain) & "\">" &
      esc(plain) & "</span>"
  let proseLike =
    plain.contains(" = ") or plain.contains(" or ") or plain.startsWith("lim ") or
    plain.startsWith("Does ") or plain.startsWith("No ") or plain.startsWith("All ") or
    plain.contains("residual") or plain.contains("versus") or plain.contains("evaluate") or
    plain.contains("→") or plain.contains("⟨") or plain.contains("+ C") or plain.contains("O(")
  if proseLike:
    return "<span class=\"math math-text\">" & esc(plain) & "</span>"
  let latex =
    if plain.contains("\\"): plain
    else:
      let parsed = parseNode(normalizeInput(plain))
      if parsed != nil: toLatex(parsed) else: plain
  "<span class=\"math\" data-latex=\"" & esc(latex) & "\">" & esc(plain) & "</span>"

proc renderStep(step: Step; number: string; depth: int; count: var int): string =
  inc count
  let openAttr = if depth <= 1: " open" else: ""
  result = "<details class=\"step depth-" & $min(depth, 4) & "\"" & openAttr & ">"
  result.add("<summary><span class=\"step-no\">" & esc(number) & "</span><span><b>" &
    esc(step.title) & "</b><small>" & esc(step.rule) & "</small></span></summary>")
  result.add("<div class=\"step-body\">")
  if step.explanation.len > 0: result.add("<p>" & esc(step.explanation) & "</p>")
  if step.before.len > 0 or step.after.len > 0:
    if step.before.len == 0:
      result.add("<div class=\"equation single\"><div><label>Rule or result</label>" &
        mathSpan(step.after) & "</div></div>")
    elif step.after.len == 0:
      result.add("<div class=\"equation single\"><div><label>Expression</label>" &
        mathSpan(step.before) & "</div></div>")
    else:
      result.add("<div class=\"equation\"><div><label>Before</label>" &
        mathSpan(step.before) & "</div><span class=\"arrow\">→</span><div><label>After</label>" &
        mathSpan(step.after) & "</div></div>")
  for i, child in step.children:
    result.add(renderStep(child, number & "." & $(i + 1), depth + 1, count))
  result.add("</div></details>")

proc renderResult(r: SolveResult): string =
  if not r.ok:
    return "<section class=\"result error-card\"><span class=\"eyebrow\">Could not solve</span><h2>" &
      esc(r.answer) & "</h2><p>Try one of the included examples or choose a more specific operation.</p></section>"
  var total = 0
  var stepsHtml = ""
  for i, step in r.steps:
    stepsHtml.add(renderStep(step, $(i + 1), 0, total))
  result = """
  <section class="result">
    <div class="result-head">
      <div><span class="eyebrow">""" & esc(r.operation) & """ · Detailed derivation</span>
        <h2>""" & mathSpan(r.answer) & """</h2></div>
      <span class="verified">✓ """ & esc(r.verification) & """</span>
    </div>
    <div class="problem-line"><span>Normalized problem</span>""" & mathSpan(r.normalized) & """</div>
    <div class="controls">
      <button id="expand-btn" class="ghost">Expand all</button>
      <button id="collapse-btn" class="ghost">Collapse all</button>
      <span>""" & $r.steps.len & """ strategies · """ & $total & """ reasoning nodes</span>
    </div>
    <div class="steps">""" & stepsHtml & """</div>
    <footer class="certificate"><b>Verification certificate</b><span>""" &
      esc(r.verification) & """</span><small>""" & esc(r.coverage) & """</small></footer>
  </section>"""

proc appMarkup(): string =
  var options = ""
  for pair in operations:
    options.add("<option value=\"" & pair[0] & "\">" & pair[1] & "</option>")
  var ex = ""
  for i, pair in examples:
    ex.add("<button id=\"ex-" & $i & "\" class=\"example\" type=\"button\">" &
      esc(pair[1]) & "<small>" & esc(pair[0]) & "</small></button>")
  """
  <div class="app-shell">
    <header class="topbar">
      <a class="brand" href="#"><span class="mark">Q</span><span><b>QOQORO Solve</b><small>Exact symbolic mathematics</small></span></a>
      <span class="privacy-badge"><i></i> Calculations stay on this device</span>
    </header>
    <main>
      <section class="hero">
        <span class="eyebrow">Verified hierarchical CAS</span>
        <h1>Every derivation,<br><em>properly explained.</em></h1>
        <p>Exact symbolic rules, recursive teaching steps, and independent verification—computed privately in your browser.</p>
      </section>
      <section class="solver-card">
        <div class="operation-row"><label for="mode-select">Interpret as</label>
          <select id="mode-select">""" & options & """</select></div>
        <div class="input-row">
          <input id="math-input" type="text" spellcheck="false" autocomplete="off"
            value="x^2-5*x+6=0" aria-label="Mathematical expression">
          <button id="solve-btn" class="primary" type="button">Solve <span>→</span></button>
        </div>
        <div class="syntax">Use <code>*</code> for multiplication, <code>^</code> for powers, and functions such as <code>sin(x)</code>, <code>ln(x)</code>, or <code>exp(x)</code>.</div>
        <details class="format-guide">
          <summary>Input formats for all operations</summary>
          <div class="format-grid">
            <span><b>N-th derivative</b><code>x^5; x; 3</code></span>
            <span><b>Partial / mixed</b><code>x^2*y; x; y</code></span>
            <span><b>Gradient</b><code>f; x,y; at 2,2</code></span>
            <span><b>Implicit</b><code>F(x,y); y; x</code></span>
            <span><b>Definite integral</b><code>f; x; 0; 1</code></span>
            <span><b>Multiple integral</b><code>f; y:0..1; x:0..1</code></span>
            <span><b>Limit</b><code>lim x-&gt;0 sin(x)/x</code></span>
            <span><b>Tangent line</b><code>f; x; point</code></span>
            <span><b>Taylor</b><code>f; center; order</code></span>
            <span><b>Maclaurin</b><code>f; order</code></span>
            <span><b>Laplace / inverse</b><code>f(t)</code> or <code>F(s)</code></span>
            <span><b>Laplace ODE</b><code>y''+y=0,y(0)=1,y'(0)=0</code></span>
          </div>
        </details>
        <div class="examples"><span>Try an example</span>""" & ex & """</div>
      </section>
      <div id="result-root" class="empty-state">
        <span>↳</span><div><b>Ready to solve</b><p>Choose an operation or let QOQORO detect it automatically.</p></div>
      </div>
      <section class="coverage">
        <span class="eyebrow">Converted math coverage</span>
        <h2>20 mathematical operations, one browser-native engine.</h2>
        <div class="coverage-grid">
          <div><b>Algebra</b><span>Simplification · equations · verification</span></div>
          <div><b>Calculus</b><span>Higher derivatives · integrals · limits · tangent lines</span></div>
          <div><b>Multivariable</b><span>Mixed partials · gradients · multiple integrals</span></div>
          <div><b>Transforms & series</b><span>Taylor · Maclaurin · Laplace · ODE initial-value problems</span></div>
        </div>
      </section>
    </main>
    <footer class="page-footer"><span>QOQORO exact engine</span><span>Private calculation · no problem data leaves this page</span></footer>
  </div>
  """

const stylesheet = """
:root{--ink:#14201d;--muted:#66736f;--paper:#f4f3ed;--card:#fffef9;--line:#d9ded8;--mint:#dff4e8;--green:#176348;--deep:#0d3d2f;--amber:#e7b85c}
*{box-sizing:border-box}html{scroll-behavior:smooth}body{margin:0;background:var(--paper);color:var(--ink);font-family:Inter,ui-sans-serif,system-ui,-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
button,input,select{font:inherit}.app-shell{min-height:100vh;background:radial-gradient(circle at 72% 4%,rgba(223,244,232,.9),transparent 28%),linear-gradient(#f8f7f2,#f0f0e8)}
.topbar{height:78px;border-bottom:1px solid rgba(20,32,29,.12);display:flex;align-items:center;justify-content:space-between;padding:0 max(24px,calc((100vw - 1180px)/2));background:rgba(248,247,242,.78);backdrop-filter:blur(16px);position:sticky;top:0;z-index:10}
.brand{display:flex;align-items:center;gap:12px;color:inherit;text-decoration:none}.brand .mark{width:42px;height:42px;border-radius:13px;background:var(--deep);color:#fff;display:grid;place-items:center;font:700 24px Georgia,serif;box-shadow:inset 0 0 0 1px rgba(255,255,255,.18)}
.brand b{display:block;font-family:Georgia,serif;font-size:19px;letter-spacing:-.02em}.brand small{display:block;color:var(--muted);font-size:11px;margin-top:2px;letter-spacing:.04em}.privacy-badge{display:flex;align-items:center;gap:9px;font-size:12px;color:var(--deep);border:1px solid #b9d9ca;background:rgba(255,255,255,.7);padding:9px 13px;border-radius:999px}.privacy-badge i{width:8px;height:8px;border-radius:50%;background:#28a16f;box-shadow:0 0 0 5px rgba(40,161,111,.13)}
main{width:min(1180px,calc(100% - 40px));margin:0 auto}.hero{padding:82px 0 44px;max-width:820px}.eyebrow{text-transform:uppercase;letter-spacing:.16em;font-weight:750;font-size:11px;color:var(--green)}.hero h1{font:500 clamp(48px,7vw,86px)/.94 Georgia,"Times New Roman",serif;letter-spacing:-.055em;margin:19px 0 24px}.hero h1 em{color:var(--green);font-weight:500}.hero p{font-size:18px;line-height:1.65;color:var(--muted);max-width:690px;margin:0}
.solver-card{background:var(--card);border:1px solid #ccd4cf;border-radius:24px;padding:22px;box-shadow:0 22px 70px rgba(35,57,49,.09),0 2px 0 rgba(255,255,255,.8) inset}.operation-row{display:flex;align-items:center;gap:14px;margin-bottom:14px}.operation-row label{font-size:12px;text-transform:uppercase;letter-spacing:.12em;color:var(--muted);font-weight:750}.operation-row select{border:1px solid var(--line);background:#f7f8f4;color:var(--ink);border-radius:9px;padding:8px 34px 8px 11px;font-size:13px}
.input-row{display:flex;gap:12px}.input-row input{flex:1;min-width:0;border:1.5px solid #b9c6c0;background:#fff;border-radius:14px;padding:20px 22px;font:500 20px/1.4 "SFMono-Regular",Consolas,monospace;outline:none;box-shadow:0 2px 7px rgba(20,32,29,.04) inset}.input-row input:focus{border-color:#318161;box-shadow:0 0 0 4px rgba(49,129,97,.12)}.primary{border:0;border-radius:14px;background:var(--deep);color:white;font-weight:750;padding:0 28px;cursor:pointer;display:flex;align-items:center;gap:18px;box-shadow:0 9px 22px rgba(13,61,47,.18)}.primary:hover{background:#14553f}.primary span{font-size:22px}
.syntax{font-size:12px;color:var(--muted);margin:11px 3px 10px}.syntax code,.format-guide code{background:#edf0eb;padding:2px 5px;border-radius:4px;color:#38453f}.format-guide{border:1px solid #e0e5df;background:#fafbf8;border-radius:11px;margin:0 0 16px}.format-guide summary{cursor:pointer;padding:10px 12px;font-size:12px;color:var(--green);font-weight:700}.format-grid{border-top:1px solid #e0e5df;padding:12px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:9px 14px}.format-grid span{min-width:0}.format-grid b{display:block;font-size:10px;text-transform:uppercase;letter-spacing:.06em;color:var(--muted);margin-bottom:4px}.format-grid code{display:inline-block;max-width:100%;overflow:auto;white-space:nowrap;font-size:10px}.examples{border-top:1px solid #e4e7e2;padding-top:14px;display:flex;align-items:stretch;gap:9px;flex-wrap:wrap}.examples>span{align-self:center;font-size:12px;color:var(--muted);margin-right:3px}.example{background:#f7f8f4;border:1px solid #dce1dc;border-radius:10px;padding:8px 11px;text-align:left;cursor:pointer;color:var(--ink);font-size:12px}.example:hover{border-color:#89b5a2;background:#f0f8f3}.example small{display:block;color:var(--muted);font:10px/1.2 monospace;margin-top:3px}
.empty-state{margin:30px 0 0;border:1px dashed #bdc8c2;border-radius:18px;padding:28px;display:flex;gap:18px;align-items:center;color:var(--muted);background:rgba(255,255,255,.35)}.empty-state>span{font-size:32px;color:var(--green)}.empty-state b{display:block;color:var(--ink)}.empty-state p{margin:4px 0 0;font-size:13px}
.result{margin-top:30px;background:var(--card);border:1px solid #ccd4cf;border-radius:24px;overflow:hidden;box-shadow:0 18px 58px rgba(35,57,49,.08)}.result-head{padding:28px 30px;display:flex;justify-content:space-between;gap:24px;align-items:flex-start;background:linear-gradient(115deg,#fffef9 50%,#eef8f1)}.result-head h2{font:500 clamp(28px,4vw,46px)/1.15 Georgia,serif;margin:12px 0 0;letter-spacing:-.03em}.verified{flex:0 0 auto;border:1px solid #a9d1bd;color:var(--green);background:#effaf4;padding:9px 12px;border-radius:999px;font-size:11px;font-weight:700;max-width:260px}.problem-line{border-top:1px solid #e0e5df;border-bottom:1px solid #e0e5df;background:#f7f8f4;padding:14px 30px;display:flex;gap:18px;align-items:center}.problem-line>span:first-child{font-size:10px;text-transform:uppercase;letter-spacing:.13em;color:var(--muted);font-weight:700}.problem-line .math{font-size:17px}
.controls{padding:17px 30px;display:flex;gap:8px;align-items:center}.controls>span{margin-left:auto;color:var(--muted);font-size:12px}.ghost{border:1px solid #d4dad5;background:white;border-radius:9px;padding:8px 11px;font-size:12px;color:var(--ink);cursor:pointer}.ghost:hover{background:#eff5f0}.steps{padding:0 30px 30px}.step{border:1px solid #dce2dd;border-radius:15px;margin-top:12px;background:#fff;overflow:hidden}.step summary{cursor:pointer;list-style:none;display:flex;gap:14px;align-items:center;padding:17px}.step summary::-webkit-details-marker{display:none}.step-no{width:31px;height:31px;border-radius:10px;background:var(--deep);color:#fff;display:grid;place-items:center;font-size:11px;font-weight:800;flex:0 0 auto}.step summary b{display:block;font-family:Georgia,serif;font-size:17px}.step summary small{display:block;color:var(--muted);font-size:10px;text-transform:uppercase;letter-spacing:.08em;margin-top:3px}.step-body{border-top:1px solid #edf0ec;padding:17px 17px 17px 62px;background:#fbfcf9}.step-body>p{font-size:13px;line-height:1.6;color:var(--muted);margin:0 0 14px}.step .step{margin-left:10px;background:#f8faf7}.step.depth-2 .step-no,.step.depth-3 .step-no{background:#6c877b}.equation{display:grid;grid-template-columns:minmax(0,1fr) auto minmax(0,1fr);gap:14px;align-items:center}.equation.single{grid-template-columns:1fr}.equation>div{border:1px solid #e1e5e0;background:white;border-radius:11px;padding:13px;overflow:auto;min-height:66px;display:flex;flex-direction:column;justify-content:center}.equation label{display:block;font-size:9px;text-transform:uppercase;letter-spacing:.12em;color:#88928e;margin-bottom:6px}.equation .math{font-size:17px}.arrow{color:var(--green);font-size:21px}.certificate{border-top:1px solid #dce2dd;background:#edf7f1;padding:18px 30px;display:grid;grid-template-columns:auto 1fr;gap:4px 18px;font-size:12px;color:var(--green)}.certificate small{grid-column:2;color:var(--muted)}.error-card{padding:28px}.error-card h2{font-family:Georgia,serif}.error-card p{color:var(--muted)}
.coverage{padding:78px 0}.coverage h2{font:500 38px/1.1 Georgia,serif;letter-spacing:-.035em;margin:14px 0 26px}.coverage-grid{display:grid;grid-template-columns:repeat(4,1fr);gap:12px}.coverage-grid>div{border-top:2px solid var(--green);padding:16px 4px}.coverage-grid b{display:block;font-family:Georgia,serif;margin-bottom:7px}.coverage-grid span{font-size:12px;line-height:1.5;color:var(--muted)}.page-footer{border-top:1px solid rgba(20,32,29,.13);width:min(1180px,calc(100% - 40px));margin:0 auto;padding:22px 0 36px;display:flex;justify-content:space-between;color:var(--muted);font-size:11px}
@media(max-width:760px){.topbar{height:68px}.privacy-badge{display:none}main{width:min(100% - 24px,1180px)}.hero{padding:54px 4px 32px}.hero h1{font-size:48px}.input-row{flex-direction:column}.primary{height:54px;justify-content:center}.format-grid{grid-template-columns:1fr 1fr}.examples{display:grid;grid-template-columns:1fr 1fr}.examples>span{grid-column:1/-1}.result-head{flex-direction:column}.verified{max-width:100%}.problem-line{display:block}.problem-line>span:first-child{display:block;margin-bottom:7px}.controls{flex-wrap:wrap}.controls>span{width:100%;margin:5px 0 0}.steps{padding:0 12px 18px}.step-body{padding:14px}.equation{grid-template-columns:1fr}.arrow{transform:rotate(90deg);justify-self:center}.coverage-grid{grid-template-columns:1fr 1fr}.page-footer{display:block}.page-footer span{display:block;margin-top:5px}}
"""

proc renderKatex() =
  injectScript("""
(function(){
  var run=function(){
    document.querySelectorAll('[data-latex]').forEach(function(el){
      if(window.katex){try{katex.render(el.getAttribute('data-latex')||'',el,{throwOnError:false,displayMode:false});}catch(e){el.textContent=el.getAttribute('data-latex')||'';}}
    });
  };
  if(window.katex){run();}else{setTimeout(run,350);}
})();""")

proc main() =
  let body = getBody()
  setInnerHtml(body, "<style>" & stylesheet & "</style>" & appMarkup())
  setTitle("QOQORO Solve")
  injectScript("""
(function(){
  if(!document.getElementById('qoqoro-katex-css')){
    var l=document.createElement('link');l.id='qoqoro-katex-css';l.rel='stylesheet';l.href='https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.css';document.head.appendChild(l);
    var s=document.createElement('script');s.src='https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.js';s.defer=true;document.head.appendChild(s);
  }
})();""")
  flush()

  let inputEl = getElementById("math-input")
  let modeEl = getElementById("mode-select")
  let solveEl = getElementById("solve-btn")
  let resultEl = getElementById("result-root")
  addInputListener(inputEl)
  addChangeListener(modeEl)
  addClickListener(solveEl)
  var exampleHandles: seq[DOMElementHandle] = @[]
  for i in 0 ..< examples.len:
    let h = getElementById("ex-" & $i)
    exampleHandles.add(h)
    addClickListener(h)
  flush()

  var currentInput = examples[0][0]
  var currentMode = "auto"
  var expandHandle = DOMElementHandle(0)
  var collapseHandle = DOMElementHandle(0)

  proc doSolve() =
    let solved = solveMath(currentInput, currentMode)
    setInnerHtml(resultEl, renderResult(solved))
    flush()
    if solved.ok:
      expandHandle = getElementById("expand-btn")
      collapseHandle = getElementById("collapse-btn")
      addClickListener(expandHandle)
      addClickListener(collapseHandle)
      flush()
      renderKatex()
    scrollToTop()
    flush()

  let app = newWebApp()
  app.onInput = proc(ev: InputEvent) =
    if ev.handle == inputEl:
      currentInput = ev.value
  app.onChange = proc(ev: ChangeEvent) =
    if ev.handle == modeEl:
      currentMode = ev.value
  app.onClick = proc(ev: ClickEvent) =
    if ev.handle == solveEl:
      doSolve()
    elif expandHandle.int32 != 0 and ev.handle == expandHandle:
      injectScript("document.querySelectorAll('.step').forEach(function(x){x.open=true;});")
      flush()
    elif collapseHandle.int32 != 0 and ev.handle == collapseHandle:
      injectScript("document.querySelectorAll('.step').forEach(function(x){x.open=false;});")
      flush()
    else:
      for i, h in exampleHandles:
        if ev.handle == h:
          currentInput = examples[i][0]
          setProperty(inputEl, "value", currentInput)
          currentMode = examples[i][2]
          setProperty(modeEl, "value", currentMode)
          flush()
          doSolve()
          break
  app.run()

proc countReasoningNodes(steps: seq[Step]): int =
  for step in steps:
    inc result
    result += countReasoningNodes(step.children)

proc containsStepTitle(steps: seq[Step]; expected: string): bool =
  for step in steps:
    if step.title == expected: return true
    if containsStepTitle(step.children, expected): return true

when defined(qoqoroSelfTest):
  proc qoqoro_self_test(): cint {.exportc: "qoqoro_self_test", dynlib.} =
    var passed = 0

    let chain = solveMath("sin(x^2+3*x)", "derivative")
    if chain.ok and chain.answer.contains("cos") and
        countReasoningNodes(chain.steps) >= 18 and
        containsStepTitle(chain.steps, "State the sum rule") and
        containsStepTitle(chain.steps, "State the power and chain rules"):
      passed = passed or 1

    let product = solveMath("x*sin(x)", "derivative")
    if product.ok and containsStepTitle(product.steps, "State the product rule") and
        countReasoningNodes(product.steps) >= 14:
      passed = passed or 2

    let variablePower = solveMath("x^x", "derivative")
    if variablePower.ok and variablePower.answer.contains("ln") and
        containsStepTitle(variablePower.steps, "State the variable-power rule"):
      passed = passed or 4

    let integral = solveMath("x^2+sin(x)", "integral")
    if integral.ok and countReasoningNodes(integral.steps) >= 18 and
        containsStepTitle(integral.steps, "State linearity of integration") and
        containsStepTitle(integral.steps, "Verify the antiderivative by differentiation"):
      passed = passed or 8

    let multiple = solveMath("sin(x+y); y:1..pi; x:2..3", "multiple-integral")
    if multiple.ok and multiple.answer == "sin(4) - sin(2)" and
        countReasoningNodes(multiple.steps) >= 19 and
        containsStepTitle(multiple.steps, "Evaluate the upper boundary") and
        containsStepTitle(multiple.steps, "Evaluate the lower boundary"):
      passed = passed or 16

    let definite = solveMath("x^2; x; 0; 1", "definite-integral")
    if definite.ok and definite.answer == "1/3" and
        containsStepTitle(definite.steps, "Subtract lower from upper"):
      passed = passed or 32

    let logarithmicEndpoint = solveMath(
      "cos(ln(x)); y:0..3; x:0..2*pi", "multiple-integral")
    if logarithmicEndpoint.ok and logarithmicEndpoint.answer != "undefined" and
        containsStepTitle(logarithmicEndpoint.steps,
          "Evaluate the lower boundary as a one-sided limit"):
      passed = passed or 64

    cint(passed)
else:
  main()
