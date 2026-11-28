import std/[math, strutils, tables]
import ../app/core

var fails = 0
initExamples()
for ex in examples:
  ex.make()
  let s = solveScene()
  if s.msg.len > 0:
    inc fails; echo "FAIL ", ex.title, ": ", s.msg; continue
  var found = initTable[string, float]()
  for (name, v) in s.values: found[name] = abs(v)
  # answers carry the "?" quantities
  for a in s.answers:
    discard
  var line = ex.title & ":"
  for (name, want) in ex.expect:
    var got = found.getOrDefault(name, NaN)
    if got.isNaN:
      for f in s.forces:
        if f.kind == fkApplied and f.plain == name: got = abs(f.value)
    let ok = not got.isNaN and abs(got - abs(want)) <= 2e-3 * max(1.0, abs(want))
    line.add " " & name & "=" & (if got.isNaN: "?" else: formatFloat(got, ffDecimal, 3)) & (if ok: "" else: "(want " & $want & ")")
    if not ok: inc fails
  echo (if s.ok: "ok   " else: "BAD  "), line
  if not s.ok: inc fails
  for w in s.warnings: echo "     warning: ", w

# the rest of the Phase 2 problem set: worked problems that are tests only
proc bm(x1, y1, x2, y2: float; mass = Q()): int =
  add El(kind: "beam", x: x1, y: y1, x2: x2, y2: y2, name: "AB", mass: mass)
proc sup(kind: string; beam: int; s: float; name: string): int = add El(kind: kind, body: beam, s: s, name: name)
proc force(body: int; s: float; mag: Q; deg: string): int = add El(kind: "force", body: body, s: s, mag: mag, ang: q("", deg))
type Extra = object
  title: string
  make: proc ()
  expect: seq[(string, float)]
let extraSet = @[
  Extra(title: "Couple on a simply supported beam", expect: @[("B_y", 5.0), ("A_y", 5.0)], make: proc () =
    fresh("couple"); let b = bm(0, 0, 4, 0); discard sup("pin", b, 0, "A"); discard sup("roller", b, 4, "B")
    discard add El(kind: "couple", body: b, s: 1, mag: q("M", "20 N·m"))),
  Extra(title: "Triangular load", expect: @[("B_y", 6000.0), ("A_y", 3000.0)], make: proc () =
    fresh("tri"); let b = bm(0, 0, 6, 0); discard sup("pin", b, 0, "A"); discard sup("roller", b, 6, "B")
    discard add El(kind: "load", body: b, s: 0, s2: 6, mag: q("", "0 kN/m"), mag2: q("", "3 kN/m"))),
  Extra(title: "Overhanging beam", expect: @[("C_y", 15000.0), ("A_y", 5000.0)], make: proc () =
    fresh("overhang"); let b = bm(0, 0, 6, 0); discard sup("pin", b, 0, "A"); discard sup("roller", b, 4, "C")
    discard force(b, 6, q("P", "10 kN"), "-90°")),
  Extra(title: "Weight on two 3-4-5 strings", expect: @[("T₁", 125.0), ("T₂", 125.0)], make: proc () =
    fresh("345"); let k = add El(kind: "knot", x: 0, y: 0, name: "K", mass: q("W", "200 N"))
    discard rope(@[k, anchorAt(-3, 4)], q("T_1", "")); discard rope(@[k, anchorAt(3, 4)], q("T_2", ""))),
  Extra(title: "Horizontal force holds a block on a smooth slope", expect: @[("P", 56.6381), ("N", 113.2761)], make: proc () =
    fresh("hz"); let inc = add El(kind: "incline", x: 0, y: 0, w: 4, ang: q("theta", "30°"))
    let bl = blockOn(inc, 2, q("m", "10 kg")); discard force(bl, 0, q("P", "?"), "0°")),
  Extra(title: "Stacked blocks", expect: @[("N₁", 68.67), ("N₂", 19.62)], make: proc () =
    fresh("stack"); let g = add El(kind: "ground", x: -2, x2: 2, y: 0)
    let lower = blockOn(g, 0, q("m_1", "5 kg"), 1.2, 0.6); discard blockOn(lower, 0, q("m_2", "2 kg"), 0.6, 0.4)),
  Extra(title: "Axle force of a fixed pulley", expect: @[("T", 29.43), ("P_y", 58.86), ("P_x", 0.0)], make: proc () =
    fresh("axle"); let p = add El(kind: "pulley", x: 0, y: 3, w: 0.25, fixed: true, axle: true, name: "P")
    let bl = blockAt(-0.25, 1, q("m", "3 kg")); discard rope(@[bl, p, anchorAt(0.25, 0)])),
  Extra(title: "Tilted boom with a level cable", expect: @[("T", 750.0), ("A_x", 750.0), ("A_y", 1000.0)], make: proc () =
    fresh("tilt"); let b = bm(0, 0, 3, 4); discard sup("pin", b, 0, "A")
    let tip = add El(kind: "pt", body: b, s: 5, name: "B"); discard rope(@[tip, anchorAt(0, 4)])
    discard force(b, 5, q("W", "1000 N"), "-90°")),
  Extra(title: "Friction holds a pulled crate", expect: @[("f", 30.0), ("N", 98.1)], make: proc () =
    fresh("pull"); let g = add El(kind: "ground", x: -2, x2: 3, y: 0, rough: true, mu: q("mu", "0.5"))
    let bl = blockOn(g, 1, q("m", "10 kg")); discard force(bl, 0, q("P", "30 N"), "0°")),
  Extra(title: "Sign held by a cable", expect: @[("T", 81.75), ("A_x", 65.4), ("A_y", 49.05)], make: proc () =
    fresh("sign"); let b = bm(0, 0, 2, 0, q("m", "10 kg")); discard sup("pin", b, 0, "A")
    let tip = add El(kind: "pt", body: b, s: 2, name: "B"); discard rope(@[tip, anchorAt(0, 1.5)])),
  Extra(title: "Mass needed to hold a block on a smooth slope", expect: @[("m₂", 3.0), ("T", 29.43)], make: proc () =
    fresh("m2"); let inc = add El(kind: "incline", x: 0, y: 0, w: 4, ang: q("theta", "30°"))
    let b1 = blockOn(inc, 2.2, q("m_1", "6 kg")); let p = pulley(4, 4 * tan(PI / 6), 0.25, true, "P")
    let b2 = blockAt(4.25, 0.9, q("m_2", "?"), 0.5, 0.5); discard rope(@[b1, p, b2])),
  Extra(title: "Ladder with a person on it", expect: @[("N_B", 359.75), ("f_A", 359.75), ("N_A", 896.2)], make: proc () =
    fresh("ladder2"); discard add El(kind: "ground", x: -0.5, x2: 4, y: 0, rough: true, mu: q("mu", "0.6"))
    discard add El(kind: "wall", x: 0, y: 0, y2: 4.2)
    let b = bm(2, 0, 0, 3.4641, q("m", "20 kg")); discard force(b, 3, q("W", "700 N"), "-90°")),
  Extra(title: "Cantilever with a clockwise couple", expect: @[("M_A", 1300.0), ("A_y", 400.0)], make: proc () =
    fresh("cc"); let b = bm(0, 0, 3, 0); discard sup("fixed", b, 0, "A"); discard force(b, 3, q("P", "400 N"), "-90°")
    discard add El(kind: "couple", body: b, s: 1.5, mag: q("C", "100 N·m"), flip: true)),
  Extra(title: "Mass found from a known pin reaction", expect: @[("m", 5.0), ("T₁", 61.333), ("T₂", 49.067)], make: proc () =
    fresh("given"); discard add El(kind: "wall", x: 0, y: 0, y2: 6.5)
    let b = bm(0, 2, 3, 2); discard add El(kind: "pin", body: b, s: 0, name: "A", mag: q("", "36.8 N"))
    let tip = add El(kind: "pt", body: b, s: 3, name: "B"); discard rope(@[tip, anchorAt(0, 6)])
    discard rope(@[blockAt(3, 0, q("m", "?")), tip]))]
var extraOk = 0
for x in extraSet:
  x.make()
  let s = solveScene()
  if s.msg.len > 0:
    inc fails; echo "FAIL ", x.title, ": ", s.msg; continue
  var found = initTable[string, float]()
  for (name, v) in s.values: found[name] = abs(v)
  var line = x.title & ":"
  var good = s.ok
  for (name, want) in x.expect:
    let got = found.getOrDefault(name, NaN)
    let ok = not got.isNaN and abs(got - want) <= 2e-3 * max(1.0, want)
    line.add " " & name & "=" & (if got.isNaN: "?" else: formatFloat(got, ffDecimal, 3)) & (if ok: "" else: "(want " & $want & ")")
    if not ok: good = false
  if good: inc extraOk else: inc fails
  echo (if good: "ok   " else: "BAD  "), line
# one value short: the solver names the unknowns that would complete it (A_y cannot: it must be 0)
block:
  fresh("short"); discard add El(kind: "wall", x: 0, y: 0, y2: 6.5)
  let b = bm(0, 2, 3, 2); discard add El(kind: "pin", body: b, s: 0, name: "A")
  let tip = add El(kind: "pt", body: b, s: 3, name: "B"); discard rope(@[tip, anchorAt(0, 6)])
  discard rope(@[blockAt(3, 0, q("m", "?")), tip])
  let s = solveScene()
  var names: seq[string]
  for (t, _) in s.fixable: names.add t
  let ok = s.missing == 1 and names == @["T_{1}", "T_{2}", "A_{x}", "m"] and "Please add a value to 1 of these" in s.understood[^1]
  echo (if ok: "ok   " else: "BAD  "), "one value short: suggests ", names.join(", ")
  if not ok: inc fails
echo if fails == 0: "problem set: all " & $(examples.len + extraSet.len) & " problems solved and verified" else: "problem set: " & $fails & " failures"
quit(if fails == 0: 0 else: 1)
