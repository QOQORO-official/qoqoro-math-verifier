# Included by mechanics.nim: the example problems. Each one is also a test with its textbook answer.

proc q*(sym, val: string): Q = Q(sym: sym, val: val)

proc fresh*(title: string) =
  scene = Scene(title: title, g: "9.81")

proc anchorAt*(x, y: float; name = ""): int = add El(kind: "pt", x: x, y: y, name: name)
proc rope*(path: seq[int]; t = Q(sym: "", val: "")): int = add El(kind: "rope", path: path, mag: t)
proc pulley*(x, y, r: float; fixed: bool; name: string): int =
  add El(kind: "pulley", x: x, y: y, w: r, fixed: fixed, name: name)
proc blockOn*(sup: int; s: float; mass: Q; w = 0.8; h = 0.5): int =
  add El(kind: "block", body: sup, s: s, w: w, h: h, mass: mass)
proc blockAt*(x, y: float; mass: Q; w = 0.6; h = 0.5): int =
  add El(kind: "block", x: x, y: y, w: w, h: h, mass: mass)

type Example* = object
  title*, blurb*: string
  make*: proc ()
  expect*: seq[(string, float)]   ## plain unknown name → value in SI

var examples*: seq[Example]

proc initExamples*() =
  examples = @[
    Example(title: "Weight on two strings", blurb: "A 100 N weight hangs from two strings at 30° and 45°.",
      expect: @[("T₁", 73.2051), ("T₂", 89.6575)],
      make: proc () =
        fresh("Weight on two strings")
        discard add El(kind: "ceiling", x: -3.2, x2: 2.2, y: 1.414)
        let k = add El(kind: "knot", x: 0, y: 0, name: "C", mass: q("W", "100 N"))
        let a = anchorAt(-2.449, 1.414, "A")
        let b = anchorAt(1.414, 1.414, "B")
        discard rope(@[k, a], q("T_1", ""))
        discard rope(@[k, b], q("T_2", ""))),
    Example(title: "Block held on a smooth slope", blurb: "A rope parallel to a smooth 30° slope holds a 5 kg block.",
      expect: @[("T", 24.525), ("N", 42.4785)],
      make: proc () =
        fresh("Block held on a smooth slope")
        discard add El(kind: "ground", x: -1, x2: 5.5, y: 0)
        let inc = add El(kind: "incline", x: 0, y: 0, w: 4, ang: q("theta", "30°"))
        let b = blockOn(inc, 2.0, q("m", "5 kg"))
        let f = frameOf(el(inc))
        let p = f.o + f.t * 4.2 + f.n * 0.25
        let a = anchorAt(p.x, p.y, "A")
        discard rope(@[b, a])),
    Example(title: "Friction holds a block on a slope", blurb: "A 10 kg block rests on a rough 30° slope with μ = 0.7.",
      expect: @[("f", 49.05), ("N", 84.957)],
      make: proc () =
        fresh("Friction holds a block on a slope")
        discard add El(kind: "ground", x: -1, x2: 5.5, y: 0)
        let inc = add El(kind: "incline", x: 0, y: 0, w: 4, ang: q("theta", "30°"), rough: true, mu: q("mu", "0.7"))
        discard blockOn(inc, 2.0, q("m", "10 kg"))),
    Example(title: "Force to start a crate sliding", blurb: "Pull a 20 kg crate at 30° on a floor with μ = 0.4. How hard?",
      expect: @[("P", 73.6235)],
      make: proc () =
        fresh("Force to start a crate sliding")
        let gnd = add El(kind: "ground", x: -1, x2: 5, y: 0, rough: true, mu: q("mu", "0.4"))
        let b = blockOn(gnd, 2.0, q("m", "20 kg"), 1.0, 0.6)
        discard add El(kind: "force", body: b, mag: q("P", "?"), ang: q("alpha", "30°"))),
    Example(title: "Simply supported beam", blurb: "A point load P on a beam with a pin at A and a roller at B.",
      expect: @[("B_y", 4000), ("A_y", 8000), ("A_x", 0)],
      make: proc () =
        fresh("Simply supported beam")
        let bm = add El(kind: "beam", x: 0, y: 1, x2: 6, y2: 1, name: "AB", len: q("L", ""))
        discard add El(kind: "pin", body: bm, s: 0, name: "A")
        discard add El(kind: "roller", body: bm, s: 6, name: "B")
        discard add El(kind: "force", body: bm, s: 2, mag: q("P", "12 kN"), ang: q("", "-90°"), pos: q("a", ""))),
    Example(title: "Cantilever with a uniform load", blurb: "A fixed end, 2 kN/m along the beam and 5 kN at the tip.",
      expect: @[("A_y", 13000), ("M_A", 36000), ("A_x", 0)],
      make: proc () =
        fresh("Cantilever with a uniform load")
        discard add El(kind: "wall", x: 0, y: 0, y2: 2.5, flip: false)
        let bm = add El(kind: "beam", x: 0, y: 1.5, x2: 4, y2: 1.5, name: "AB")
        discard add El(kind: "fixed", body: bm, s: 0, name: "A")
        discard add El(kind: "load", body: bm, s: 0, s2: 4, mag: q("w", "2 kN/m"))
        discard add El(kind: "force", body: bm, s: 4, mag: q("P", "5 kN"), ang: q("", "-90°"))),
    Example(title: "Ladder against a smooth wall", blurb: "How rough must the floor be to hold a 20 kg ladder at 60°?",
      expect: @[("N_A", 196.2), ("N_B", 56.6381), ("f_A", 56.6381)],
      make: proc () =
        fresh("Ladder against a smooth wall")
        discard add El(kind: "ground", x: -0.5, x2: 4, y: 0, rough: true, mu: q("mu", "?"))
        discard add El(kind: "wall", x: 0, y: 0, y2: 4.2)
        discard add El(kind: "beam", x: 2, y: 0, x2: 0, y2: 3.4641, name: "AB", mass: q("m", "20 kg"),
                       len: q("L", ""), ang: q("theta", ""))),
    Example(title: "Boom held by a cable", blurb: "A pinned boom carries 2 kN at its tip; a cable runs to the wall.",
      expect: @[("T", 2500), ("A_x", 1500), ("A_y", 0)],
      make: proc () =
        fresh("Boom held by a cable")
        discard add El(kind: "wall", x: 0, y: 0, y2: 6.5)
        let bm = add El(kind: "beam", x: 0, y: 2, x2: 3, y2: 2, name: "AB")
        discard add El(kind: "pin", body: bm, s: 0, name: "A")
        let p = add El(kind: "pt", body: bm, s: 3, name: "B")
        let c = anchorAt(0, 6, "C")
        discard rope(@[p, c])
        discard add El(kind: "force", body: bm, s: 3, mag: q("W", "2 kN"), ang: q("", "-90°"))),
    Example(title: "Movable pulley", blurb: "One movable pulley: the pull is half the load.",
      expect: @[("T₁", 49.05), ("T₂", 98.1)],
      make: proc () =
        fresh("Movable pulley")
        discard add El(kind: "ceiling", x: -1, x2: 1.6, y: 4)
        let a = anchorAt(-0.25, 4, "A")
        let mp = pulley(0, 1.5, 0.25, false, "M")
        let fp = pulley(0.5, 3.5, 0.25, true, "F")
        let h = anchorAt(0.75, 0.6, "H")
        discard rope(@[a, mp, fp, h], q("T_1", ""))
        let b = blockAt(0, 0.4, q("m", "10 kg"))
        discard rope(@[mp, b], q("T_2", ""))),
    Example(title: "Block and tackle", blurb: "Three rope strands hold the movable block: the pull is a third of the load.",
      expect: @[("T₁", 98.1), ("T₂", 294.3)],
      make: proc () =
        fresh("Block and tackle")
        discard add El(kind: "ceiling", x: -1.2, x2: 0.9, y: 3.5)
        let mp = pulley(0, 1, 0.3, false, "M")
        let pa = pulley(0.15, 3, 0.15, true, "A")
        let pb = pulley(-0.45, 3, 0.15, true, "B")
        let h = anchorAt(-0.6, 0.3, "H")
        discard rope(@[mp, pa, mp, pb, h], q("T_1", ""))
        let b = blockAt(0, -0.2, q("m", "30 kg"))
        discard rope(@[mp, b], q("T_2", ""))),
    Example(title: "Will the table hold it?", blurb: "A hanging 1.5 kg mass pulls a 4 kg block over a pulley; μ = 0.5.",
      expect: @[("T", 14.715), ("f", 14.715), ("N", 39.24)],
      make: proc () =
        fresh("Will the table hold it?")
        let tbl = add El(kind: "ground", x: 0, x2: 3, y: 1, rough: true, mu: q("mu", "0.5"))
        let b1 = blockOn(tbl, 1.5, q("m_1", "4 kg"))
        let p = pulley(3.2, 1.05, 0.2, true, "P")
        let b2 = blockAt(3.4, 0.2, q("m_2", "1.5 kg"), 0.5, 0.5)
        discard rope(@[b1, p, b2])),
    Example(title: "Which way does friction act?", blurb: "A hanging 4 kg mass and a 5 kg block on a rough 30° slope.",
      expect: @[("T", 39.24), ("f", 14.715), ("N", 42.4785)],
      make: proc () =
        fresh("Which way does friction act?")
        discard add El(kind: "ground", x: -1, x2: 5.5, y: 0)
        let inc = add El(kind: "incline", x: 0, y: 0, w: 4, ang: q("theta", "30°"), rough: true, mu: q("mu", "0.4"))
        let b1 = blockOn(inc, 2.2, q("m_1", "5 kg"))
        let p = pulley(4, 4 * tan(PI / 6), 0.25, true, "P")
        let b2 = blockAt(4.25, 0.9, q("m_2", "4 kg"), 0.5, 0.5)
        discard rope(@[b1, p, b2])),
    Example(title: "Rod hinged to a wall (entrance-exam style)",
      blurb: "A uniform rod of mass M is hinged to a wall at A and held level by a string at θ = 30°; a weight m hangs from its end B. g = 9.8 m/s².",
      expect: @[("T₁", 78.4), ("A_x", 67.8964), ("A_y", 19.6), ("T₂", 19.6)],
      make: proc () =
        fresh("Rod hinged to a wall (entrance-exam style)")
        scene.g = "9.8"
        discard add El(kind: "wall", x: 0, y: 0, y2: 4.6)
        let bm = add El(kind: "beam", x: 0, y: 2, x2: 3, y2: 2, name: "AB", mass: q("M", "4 kg"), len: q("L", ""))
        discard add El(kind: "pin", body: bm, s: 0, name: "A")
        let tip = add El(kind: "pt", body: bm, s: 3, name: "B")
        let c = anchorAt(0, 2 + 3 * tan(PI / 6), "C")
        discard add El(kind: "rope", path: @[tip, c], mag: q("T_1", ""), ang: q("theta", "30°"))
        let w = blockAt(3, 0.7, q("m", "2 kg"), 0.5, 0.5)
        discard rope(@[w, tip], q("T_2", ""))),
    Example(title: "Spring, pulley and a block on a slope (entrance-exam style)",
      blurb: "A 2 kg block on a smooth 30° slope is tied over a pulley to a spring (k = 98 N/m) fixed to the floor. How far does the spring stretch? g = 9.8 m/s².",
      expect: @[("x", 0.1), ("T", 9.8)],
      make: proc () =
        fresh("Spring, pulley and a block on a slope (entrance-exam style)")
        scene.g = "9.8"
        discard add El(kind: "ground", x: -1, x2: 5.5, y: 0)
        let inc = add El(kind: "incline", x: 0, y: 0, w: 4, ang: q("theta", "30°"))
        let b = blockOn(inc, 2.0, q("m", "2 kg"))
        let p = pulley(4, 4 * tan(PI / 6), 0.25, true, "P")
        let k = add El(kind: "knot", x: 4.25, y: 1.2, name: "K")
        discard rope(@[b, p, k])
        let f = anchorAt(4.25, 0, "F")
        discard add El(kind: "spring", path: @[k, f], mag: q("k", "98 N/m"), mag2: q("x", "")))]
