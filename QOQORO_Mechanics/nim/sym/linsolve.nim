## Solves a set of equations that are linear in the unknowns, the way a person would on paper:
## an equation with one unknown first, otherwise express one unknown and substitute it,
## then back-substitute. Every operation is recorded as a step.

import std/[tables, strutils]
import ex
export ex

type
  Step* = ref object
    title*, rule*, note*: string
    lines*: seq[string]     ## display formulas (LaTeX)
    body*: int              ## draw this body's free-body diagram in the step (-1: none)
    marks*: seq[int]        ## drawing elements to highlight
    kids*: seq[Step]
  Eq* = object
    name*: string           ## "(1)"
    what*: string           ## "ΣF_x on block 1"
    e*: Ex                  ## the equation is e = 0
    marks*: seq[int]

proc step*(title: string; rule = ""; lines: seq[string] = @[]; note = ""; kids: seq[Step] = @[]): Step =
  Step(title: title, rule: rule, lines: lines, note: note, body: -1, kids: kids)

proc tidy*(e: Ex): Ex =
  ## clear denominators, cancel a common number and common known factors (masses are not zero)
  var n = e.n
  if n.isZero: return Ex(n: @[], d: pconst(1))
  var common: Mono = n[0].m
  for t in n:
    var g: Mono
    for f in common:
      for h in t.m:
        if h.a == f.a and not atoms[f.a].unknown and atoms[f.a].kind == akSym: g.add (f.a, min(f.e, h.e))
    common = g
  if common.len > 0:
    var o: Poly
    for t in n:
      var m: Mono
      discard monoDiv(t.m, common, m)
      o.add Term(c: t.c, m: m)
    norm(o)
    n = o
  var c = ratContent(n)
  # keep the first unknown term positive
  for t in displayOrder(n):
    var hasU = false
    for f in t.m:
      if atoms[f.a].unknown: hasU = true
    if hasU:
      if (t.c.n < 0) != (c.n < 0): c = -c
      break
  Ex(n: scaleP(n, inv(c)), d: pconst(1))

proc unknownsIn*(e: Ex): seq[int] =
  for a in atomsOf(e):
    if atoms[a].unknown: result.add a

proc texU*(u: int): string = atoms[u].tex

proc solveSystem*(eqs: seq[Eq]; unknowns: seq[int]; sol: var Table[int, Ex]; steps: var seq[Step]): string =
  ## returns "" when every unknown is found, otherwise a plain-language reason
  var cur = eqs
  var alive = newSeq[bool](cur.len)
  for i in 0 ..< cur.len:
    alive[i] = true
    cur[i].e = tidy(cur[i].e)
  var order: seq[(int, Ex, string)]
  while true:
    var best = -1
    var bestN = high(int)
    var bestLen = high(int)
    for i in 0 ..< cur.len:
      if not alive[i]: continue
      let us = unknownsIn(cur[i].e)
      if us.len == 0:
        alive[i] = false
        if not cur[i].e.isZero:
          return "Equation " & cur[i].name & " (" & cur[i].what & ") cannot be satisfied: with these forces the body " &
            "cannot stay at rest as drawn. Check that hanging ropes are vertical, that a smooth slope has something holding the body, " &
            "or make a surface rough."
        continue
      if us.len < bestN or (us.len == bestN and cur[i].e.n.len < bestLen):
        best = i; bestN = us.len; bestLen = cur[i].e.n.len
    if best < 0: break
    let e = cur[best].e
    let us = unknownsIn(e)
    # the unknown to isolate: a plain coefficient first, then one that appears in other equations
    var u = -1
    var score = high(int)
    for v in us:
      var c1, c0: Ex
      if not linear(e, v, c1, c0):
        return "Equation " & cur[best].name & " is not linear in " & atoms[v].plain &
          ": two unknowns are multiplied together. Give one of them a value."
      var s = (if c1.isConst: (if abs(c1.constVal.n) == 1 and c1.constVal.d == 1: 0 else: 10) else: 20 + c1.n.len * 3)
      var others = 0
      for j in 0 ..< cur.len:
        if alive[j] and j != best and cur[j].e.hasAtom(v): inc others
      s -= others * 2
      s += atoms[v].rank div 10
      if s < score: score = s; u = v
    var c1, c0: Ex
    discard linear(e, u, c1, c0)
    let val = -c0 / c1
    var lines = @[texEq(e)]
    if not (c1.isConst and c1.constVal.isOne) and us.len == 1:
      let ct = tex(c1)
      lines.add (if c1.n.len > 1 or not c1.d.isConst: "\\left(" & ct & "\\right)" else: ct) & "\\," & texU(u) & " = " & tex(-c0)
    let last = texU(u) & " = " & tex(val)
    if lines[^1] != last: lines.add last
    let title = if us.len == 1: "Solve " & cur[best].name & " for $" & texU(u) & "$"
                else: "Write $" & texU(u) & "$ from " & cur[best].name
    let rule = if us.len == 1: "one unknown left" else: "substitution"
    var st = step(title, rule, lines)
    st.marks = cur[best].marks
    alive[best] = false
    for j in 0 ..< cur.len:
      if alive[j] and cur[j].e.hasAtom(u):
        let before = texEq(cur[j].e)
        cur[j].e = tidy(subst(cur[j].e, u, val))
        st.kids.add step("Substitute into " & cur[j].name, "", @[before, texEq(cur[j].e)])
    steps.add st
    order.add (u, val, cur[best].name)
  # back-substitution, last found first
  for k in countdown(order.high, 0):
    let (u, v0, _) = order[k]
    var v = v0
    for (u2, _, _) in order[k+1 .. ^1]:
      if v.hasAtom(u2): v = subst(v, u2, sol[u2])
    if not (v == v0):
        steps.add step("Back-substitute for $" & texU(u) & "$", "using the values found",
                       @[texU(u) & " = " & tex(v0), texU(u) & " = " & tex(v)])
    sol[u] = v
  var missing: seq[string]
  for u in unknowns:
    if u notin sol: missing.add atoms[u].plain
  if missing.len > 0:
    return "Not enough equations: " & missing.join(", ") & " cannot be found. " &
      "Add a support or give one of them a value."
  ""
