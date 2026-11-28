## replskin — the unified REPL look of CLI-Anything, in Nim (port of cli-anything-plugin/repl_skin.py).
## Banner, prompt, ✓ ✗ ⚠ ● messages, key-value status lines, tables and a progress bar.
## Colour only on a terminal and never when NO_COLOR is set, so piped output stays plain for agents.

import std/[os, strutils, terminal]

type Skin* = object
  name*, version*, skillPath*: string
  color*: bool

proc newSkin*(name, version: string; skillPath = ""): Skin =
  Skin(name: name, version: version, skillPath: skillPath,
       color: getEnv("NO_COLOR").len == 0 and isatty(stdout))

proc paint(s: Skin; code, text: string): string =
  if s.color: "\e[" & code & "m" & text & "\e[0m" else: text

proc visibleLen(t: string): int =
  ## printed width: skip ANSI escapes, count UTF-8 code points
  var i = 0
  while i < t.len:
    if t[i] == '\e':
      while i < t.len and t[i] != 'm': inc i
      inc i
      continue
    if (ord(t[i]) and 0xC0) != 0x80: inc result
    inc i

proc printBanner*(s: Skin; lines: seq[string] = @[]) =
  var body = @[s.paint("1;36", "cli-anything-" & s.name) & "  " & s.paint("2", "v" & s.version)]
  if s.skillPath.len > 0: body.add s.paint("2", "skill: " & s.skillPath)
  body.add lines
  body.add s.paint("2", "Type 'help' for commands, 'exit' to leave. Add --json to any command.")
  var w = 0
  for l in body: w = max(w, visibleLen(l))
  echo "╭" & "─".repeat(w + 2) & "╮"
  for l in body: echo "│ " & l & " ".repeat(w - visibleLen(l)) & " │"
  echo "╰" & "─".repeat(w + 2) & "╯"

proc prompt*(s: Skin; context = ""; modified = false): string =
  s.paint("1;36", s.name) & (if context.len > 0: s.paint("2", "[" & context & (if modified: "*" else: "") & "]") else: "") & "> "

proc success*(s: Skin; msg: string) = echo s.paint("32", "✓ ") & msg
proc error*(s: Skin; msg: string) = stderr.writeLine s.paint("31", "✗ ") & msg
proc warning*(s: Skin; msg: string) = echo s.paint("33", "⚠ ") & msg
proc info*(s: Skin; msg: string) = echo s.paint("34", "● ") & msg
proc status*(s: Skin; key, value: string) = echo "  " & s.paint("2", key & ":") & " " & value

proc table*(s: Skin; headers: seq[string]; rows: seq[seq[string]]) =
  var w = newSeq[int](headers.len)
  for i, h in headers: w[i] = visibleLen(h)
  for r in rows:
    for i, c in r:
      if i < w.len: w[i] = max(w[i], visibleLen(c))
  proc line(cells: seq[string]; bold = false): string =
    for i in 0 ..< w.len:
      let c = if i < cells.len: cells[i] else: ""
      result.add (if bold: s.paint("1", c) else: c) & " ".repeat(w[i] - visibleLen(c)) & (if i < w.len - 1: "  " else: "")
  echo line(headers, true)
  var rule = ""
  for i in 0 ..< w.len: rule.add "─".repeat(w[i]) & (if i < w.len - 1: "  " else: "")
  echo s.paint("2", rule)
  for r in rows: echo line(r)

proc progress*(s: Skin; done, total: int; label = "") =
  let width = 24
  let k = if total <= 0: width else: min(width, done * width div total)
  echo "[" & s.paint("36", "█".repeat(k)) & "░".repeat(width - k) & "] " & $done & "/" & $total & (if label.len > 0: " " & label else: "")

proc printGoodbye*(s: Skin) = echo s.paint("2", "bye")
