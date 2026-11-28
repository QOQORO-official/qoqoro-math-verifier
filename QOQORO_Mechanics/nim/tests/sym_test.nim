import std/[tables, math, strutils, random]
import ../sym/linsolve

var fails = 0
proc check(name: string; ok: bool; info = "") =
  if not ok:
    inc fails
    echo "FAIL ", name, " ", info

proc near(a, b: float; tol = 1e-9): bool = abs(a - b) <= tol * max(1.0, abs(b))

resetAtoms()
let m1 = symAtom("m_{1}", "m₁", 20, 3, [1, 0, 0])
let m2 = symAtom("m_{2}", "m₂", 20, 5, [1, 0, 0])
let g = symAtom("g", "g", 30, 9.81, [0, 1, -2])
let T = symAtom("T", "T", 50, unknown = true, dim = [1, 1, -2])
let a = symAtom("a", "a", 60, unknown = true, dim = [0, 1, -2])
let M1 = atomEx(m1); let M2 = atomEx(m2); let G = atomEx(g)
var eqs = @[Eq(name: "(1)", e: atomEx(T) - M1 * G - M1 * atomEx(a)),
            Eq(name: "(2)", e: M2 * G - atomEx(T) - M2 * atomEx(a))]
var sol: Table[int, Ex]
var st: seq[Step]
let msg = solveSystem(eqs, @[T, a], sol, st)
check "atwood solves", msg == "", msg
echo "a = ", tex(sol[a]), "   T = ", tex(sol[T])
check "atwood a", near(eval(sol[a]), (5.0 - 3) * 9.81 / 8), $eval(sol[a])
check "atwood T", near(eval(sol[T]), 2 * 3.0 * 5 * 9.81 / 8)
check "units", unitsOk(eqs[0].e) and unitsOk(sol[a])
for s in st:
  echo "  ", s.title, " | ", s.lines.join("  ⟹  ")
  for k in s.kids: echo "     ", k.title, " | ", k.lines.join("  ⟹  ")

# gcd and roots
let q = (M1 * M1 - M2 * M2) / (M1 + M2)
check "cancel", q == M1 - M2, tex(q)
let r = ex(1) / (ex(1) + exactTrig(rat(30)).c)
echo "1/(1+cos30) = ", tex(r)
check "rationalize", near(eval(r), 1 / (1 + cos(PI / 6)))
let th = symAtom("\\theta", "θ", 70, 30, angle = true)
let s2c2 = sinA(symAngle(th)) * sinA(symAngle(th)) + cosA(symAngle(th)) * cosA(symAngle(th))
check "sin²+cos²", s2c2 == ex(1), tex(s2c2)
let c120 = cosA(symAngle(th, 1, rat(90)))
check "cos(θ+90)", c120 == -sinA(symAngle(th)), tex(c120)
check "sin 37", near(eval(sinA(numAngle(rat(143)))), sin(143 * PI / 180))

# two strings at 30° and 45° holding W
let W = symAtom("W", "W", 40, 100, [1, 1, -2])
let T1 = symAtom("T_{1}", "T₁", 50, unknown = true)
let T2 = symAtom("T_{2}", "T₂", 50, unknown = true)
let (s30, c30) = exactTrig(rat(30))
let (s45, c45) = exactTrig(rat(45))
var eq2 = @[Eq(name: "(1)", e: atomEx(T2) * c45 - atomEx(T1) * c30),
            Eq(name: "(2)", e: atomEx(T1) * s30 + atomEx(T2) * s45 - atomEx(W))]
sol.clear; st.setLen 0
check "strings solve", solveSystem(eq2, @[T1, T2], sol, st) == ""
echo "T1 = ", tex(sol[T1]), "   T2 = ", tex(sol[T2])
check "T1", near(eval(sol[T1]), 100 * cos(PI/4) / sin(PI * 75 / 180)), $eval(sol[T1])
echo "numbers: ", tex(sol[T1], true)
# 60 generated systems with letters and exact trig in the coefficients, each checked by exact substitution
var rng = initRand(20261111)
let pA = symAtom("k", "k", 45, 1.3, [0, 1, 0])
let pB = symAtom("h", "h", 45, 2.1, [0, 1, 0])
let phi = symAtom("\\varphi", "φ", 70, 40, angle = true)
var solvedSets = 0
var tries = 0
var overflowBySize: array[7, int]
var reasons = initTable[string, int]()
var solvedBySize: array[7, int]
while solvedSets < 60 and tries < 200:
  inc tries
  # dense 2×2 and 3×3, and sparse chains up to 6×6 like several connected bodies
  let n = [2, 2, 3, 3, 4, 5, 6][rng.rand(6)]
  let sparse = n >= 4
  var us: seq[int]
  for k in 0 ..< n: us.add symAtom("u_{" & $k & "}", "u" & $k, 50, unknown = true)
  proc coef(): Ex =
    case rng.rand(5)
    of 0: ex(rng.rand(1..5))
    of 1: ex(-rng.rand(1..4))
    of 2: atomEx(pA) * ex(rng.rand(1..3))
    of 3: sinA(symAngle(phi))
    of 4: exactTrig(rat(30 * rng.rand(1..5))).c + ex(1)
    else: atomEx(pB) - ex(rng.rand(0..2))
  var es: seq[Eq]
  for r in 0 ..< n:
    var e = atomEx(pA) * ex(rng.rand(-3..3)) + atomEx(pB)
    for k in 0 ..< n:
      let near = abs(k - r) <= 1
      if (if sparse: near and (k == r or rng.rand(3) > 0) else: rng.rand(3) > 0 or k == r): e = e + coef() * atomEx(us[k])
    es.add Eq(name: "(" & $(r + 1) & ")", e: e)
  var sl: Table[int, Ex]
  var stp: seq[Step]
  var r = ""
  try: r = solveSystem(es, us, sl, stp)
  except MathError:
    inc overflowBySize[n]; continue
  if r != "":
    reasons.mgetOrPut(r[0 ..< min(40, r.len)], 0) += 1
    continue   # a singular draw
  var good = true
  try:
    for e in es:
      var x = e.e
      for u, v in sl: x = subst(x, u, v)
      if not x.isZero: good = false
  except MathError:
    inc overflowBySize[n]; continue
  check "generated system " & $solvedSets, good
  inc solvedSets
  inc solvedBySize[n]
check "60 generated systems", solvedSets == 60, $solvedSets
echo "generated systems: ", solvedSets, " solved and verified exactly (by size 2–6: ", solvedBySize[2 .. 6], "); too large: ", overflowBySize[2 .. 6]
for k, v in reasons: echo "  rejected: ", v, " × ", k
echo if fails == 0: "sym tests: all passed" else: "sym tests: " & $fails & " failed"
quit(if fails == 0: 0 else: 1)
