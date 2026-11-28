## The whole app natively against the stub page: every example renders and solves; a problem drawn with the tools.
include ../app/mechanics

var fails = 0
proc check(name: string; ok: bool; info = "") =
  if not ok: inc fails; echo "FAIL ", name, " ", info

start()
check "boot stage", pages.getOrDefault("stage").len > 500
check "boot palette", "data-act=\"tool\"" in pages.getOrDefault("palette")
for i in 0 ..< examples.len:
  setField("example", $i)
  let side = pages["side"]
  check examples[i].title & " solves", sol.msg.len == 0 and sol.ok, sol.msg
  check examples[i].title & " steps", "Free-body diagram" in side and "<svg class=\"fbd\"" in side
  check examples[i].title & " overlay", "class=\"overlay\"" in pages["stage"]
  for f in sol.forces:
    check examples[i].title & " force value " & f.sym, not f.value.isNaN or f.kind == fkCouple
proc click(x, y: float; kind = 3) =
  let s = sp((x, y))
  evData[0] = s.x; evData[1] = s.y; evData[4] = 0; evData[8] = 0
  pointer(kind.int)
  if kind == 3: pointer(5)
# draw: ground, a block on it, a rope to a pulley, a hanging block
act("new", "")
act("tool", "ground"); click(0, 0)
act("tool", "block"); click(-1, 0.3)
check "block rests on ground", scene.els.anyIt(it.kind == "block" and it.body != 0)
act("tool", "pulleyF"); click(3.2, 0.05)
act("tool", "block"); click(3.45, -1.5)
let blocks = scene.els.filterIt(it.kind == "block")
let pul = scene.els.filterIt(it.kind == "pulley")[0]
act("tool", "rope")
click(nodePos(blocks[0].id).x, nodePos(blocks[0].id).y)
click(pul.x, pul.y)
click(nodePos(blocks[1].id).x, nodePos(blocks[1].id).y)
check "rope made", scene.els.anyIt(it.kind == "rope" and it.path.len == 3)
check "smooth table cannot hold", sol.msg.len > 0, sol.msg
# make the ground rough: friction should now hold it (μ = 0.3 · 5 kg ≥ 5 kg? no) → slips warning
selected = scene.els.filterIt(it.kind == "ground")[0].id
setField("rough", "1")
check "rough table solves", sol.msg.len == 0, sol.msg
check "friction found", sol.forces.anyIt(it.kind == fkFriction)
undo(); check "undo", not scene.els.filterIt(it.kind == "ground")[0].rough
redo(); check "redo", scene.els.filterIt(it.kind == "ground")[0].rough
echo if fails == 0: "ui test: all passed" else: "ui test: " & $fails & " failed"
quit(if fails == 0: 0 else: 1)
