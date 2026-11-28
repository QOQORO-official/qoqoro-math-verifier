## clikit — CLI-Anything for Nim. One command table drives everything an agent needs:
##   * one-shot subcommands and a REPL (the default when no command is given), same dispatcher;
##   * `--json` on every command: one JSON envelope on stdout, `{"ok":true,"command":…,"result":…}` or
##     `{"ok":false,"error":{"code","message","hint"}}`; exit 0 / 1 (failure) / 2 (usage);
##   * a session file (project state + undo/redo + history), held under an exclusive flock for the
##     whole command and written atomically; mutating commands auto-save unless `--dry-run`;
##   * introspection built in: `schema` (the table as JSON), `help`, `session status`, `version`;
##   * `skill` prints SKILL.md generated from the same table, so the docs cannot drift from the CLI.
## It replaces Click + repl_skin.py + skill_generator.py of the Python harness with one static binary.

import std/[os, json, strutils, tables, times, sequtils, posix, terminal]
import replskin
export json, replskin, tables

type
  CliError* = object of CatchableError
    code*: string        ## usage, not_found, invalid, unsolvable, backend, io
    hint*: string
  Opt* = object
    name*, help*, metavar*: string
    flag*: bool          ## takes no value
  Ctx* = ref object
    app*: App
    path*: string        ## the command being run
    pos*: seq[string]
    opts*: Table[string, string]
    json*, dryRun*, pretty*: bool
    session*: JsonNode
    sessionPath*: string
    skin*: Skin
    inRepl*: bool
  Command* = object
    path*: string        ## "element add"
    help*: string        ## one line
    details*: string     ## longer text (help <command>, SKILL.md)
    args*: seq[string]   ## positional names: "name", "[name]" optional, "name..." one or more
    opts*: seq[Opt]
    mutates*: bool       ## snapshot for undo, auto-save unless --dry-run
    run*: proc (c: Ctx): JsonNode
    human*: proc (c: Ctx; r: JsonNode)
  App* = ref object
    name*, version*, about*: string
    alias*: string                    ## short name installed next to cli-anything-<name> (e.g. qsolve)
    intro*: string                    ## SKILL.md overview
    backend*: string                  ## what "the real software" is, for SKILL.md and `version`
    agentNotes*: seq[string]
    examples*: seq[(string, string)]  ## (what it does, command line without the binary name)
    commands*: seq[Command]
    newProject*: proc (): JsonNode
    describe*: proc (c: Ctx): string  ## short state for the REPL prompt and `session status`
    skillPath*: string

const UndoCap = 50

proc fail*(code, msg: string; hint = "") {.noreturn.} =
  var e = newException(CliError, msg)
  e.code = code; e.hint = hint
  raise e

proc opt*(o: string; help: string; metavar = "VALUE"): Opt = Opt(name: o, help: help, metavar: metavar)
proc flag*(o: string; help: string): Opt = Opt(name: o, help: help, flag: true)

# ── reading arguments

proc has*(c: Ctx; name: string): bool = name in c.opts
proc get*(c: Ctx; name: string; default = ""): string = c.opts.getOrDefault(name, default)
proc arg*(c: Ctx; i: int; default = ""): string = (if i < c.pos.len: c.pos[i] else: default)

proc getFloat*(c: Ctx; name: string; default = NaN): float =
  if name notin c.opts: return default
  try: parseFloat(c.opts[name].strip)
  except ValueError: fail("usage", "--" & name & " needs a number, got '" & c.opts[name] & "'")

proc getInt*(c: Ctx; name: string; default = 0): int =
  if name notin c.opts: return default
  try: parseInt(c.opts[name].strip)
  except ValueError: fail("usage", "--" & name & " needs a whole number, got '" & c.opts[name] & "'")

proc argInt*(c: Ctx; i: int; what: string): int =
  try: parseInt(c.arg(i).strip)
  except ValueError: fail("usage", what & " must be a whole number, got '" & c.arg(i) & "'")

# ── session: project state + undo/redo + history, locked and atomic

proc c_flock(fd: cint; op: cint): cint {.importc: "flock", header: "<sys/file.h>".}
const LOCK_EX = 2.cint

var lockFd = -1.cint

proc defaultSession(app: App): string =
  let env = getEnv("CLI_ANYTHING_SESSION")
  if env.len > 0: env else: getHomeDir() / ".cli-anything" / app.name / "session.json"

proc lockSession(path: string) =
  ## exclusive lock on <session>.lock for the whole command (released when the process exits)
  if lockFd >= 0: return
  createDir(path.parentDir)
  lockFd = posix.open((path & ".lock").cstring, O_RDWR or O_CREAT, 0o644)
  if lockFd < 0: fail("io", "cannot open the session lock " & path & ".lock")
  if c_flock(lockFd, LOCK_EX) != 0: fail("io", "cannot lock the session " & path)

proc unlockSession*() =
  if lockFd >= 0:
    discard posix.close(lockFd)
    lockFd = -1

proc loadSession(c: Ctx) =
  if c.session != nil: return
  lockSession(c.sessionPath)
  if fileExists(c.sessionPath):
    try: c.session = parseFile(c.sessionPath)
    except CatchableError: fail("io", "the session file is not valid JSON: " & c.sessionPath, "delete it or run: session reset")
  else:
    c.session = %*{"project": nil, "undo": [], "redo": [], "history": []}
  if c.session{"project"} == nil or c.session["project"].kind == JNull:
    c.session["project"] = c.app.newProject()

proc saveSession(c: Ctx) =
  createDir(c.sessionPath.parentDir)
  let tmp = c.sessionPath & ".tmp" & $getCurrentProcessId()
  writeFile(tmp, $c.session)
  moveFile(tmp, c.sessionPath)

proc project*(c: Ctx): JsonNode =
  c.loadSession()
  c.session["project"]

proc setProject*(c: Ctx; p: JsonNode) =
  c.loadSession()
  c.session["project"] = p

proc remember*(c: Ctx; key: string; value: JsonNode) =
  ## keep a value in the session (e.g. the last result) without making it an undo step
  c.loadSession()
  if c.session{"memo"} == nil: c.session["memo"] = newJObject()
  c.session["memo"][key] = value

proc memo*(c: Ctx; key: string): JsonNode =
  c.loadSession()
  if c.session{"memo"} == nil: nil else: c.session["memo"]{key}

# ── finding the command

proc words(p: string): seq[string] = p.splitWhitespace

proc findCommand(app: App; toks: seq[string]): (int, int) =
  ## (command index, number of tokens it used); longest match wins
  result = (-1, 0)
  for i, cmd in app.commands:
    let w = cmd.path.words
    if w.len <= toks.len and w.len > result[1] and toks[0 ..< w.len] == w: result = (i, w.len)

proc usageLine*(app: App; cmd: Command): string =
  result = app.name & " " & cmd.path
  for a in cmd.args: result.add " <" & a & ">"
  for o in cmd.opts: result.add " [--" & o.name & (if o.flag: "" else: " " & o.metavar) & "]"

proc parseTokens(c: Ctx; cmd: Command; toks: seq[string]) =
  var i = 0
  var onlyPos = false
  while i < toks.len:
    let t = toks[i]
    if not onlyPos and t == "--": onlyPos = true; inc i; continue
    if not onlyPos and t.startsWith("--") and t.len > 2:
      var name = t[2 .. ^1]
      var val = ""
      var hasVal = false
      let eq = name.find('=')
      if eq >= 0: val = name[eq + 1 .. ^1]; name = name[0 ..< eq]; hasVal = true
      var o: Opt
      var found = false
      for x in cmd.opts:
        if x.name == name: o = x; found = true
      if not found:
        fail("usage", "unknown option --" & name & " for '" & cmd.path & "'",
             "options: " & (if cmd.opts.len == 0: "none" else: cmd.opts.mapIt("--" & it.name).join(" ")))
      if o.flag:
        c.opts[name] = (if hasVal: val else: "1")
      else:
        if not hasVal:
          if i + 1 >= toks.len: fail("usage", "--" & name & " needs a value (" & o.metavar & ")")
          inc i; val = toks[i]
        c.opts[name] = val
    else:
      c.pos.add t
    inc i
  # positional count
  var need, maxN = 0
  var variadic = false
  for a in cmd.args:
    if a.endsWith("..."): variadic = true; inc need
    elif a.startsWith("["): discard
    else: inc need
    inc maxN
  if c.pos.len < need: fail("usage", "'" & cmd.path & "' needs " & $need & " argument(s): " & cmd.args.join(" "), "usage: " & usageLine(c.app, cmd))
  if not variadic and c.pos.len > maxN: fail("usage", "too many arguments for '" & cmd.path & "': " & c.pos[maxN .. ^1].join(" "), "usage: " & usageLine(c.app, cmd))

# ── printing

proc defaultHuman(c: Ctx; r: JsonNode; indent = "") =
  case r.kind
  of JObject:
    for k, v in r:
      if v.kind in {JObject, JArray} and v.len > 0:
        echo indent & k & ":"
        defaultHuman(c, v, indent & "  ")
      else: echo indent & k & ": " & (if v.kind == JString: v.getStr else: $v)
  of JArray:
    if r.len > 0 and r[0].kind == JObject:
      var heads: seq[string]
      for k, _ in r[0]: heads.add k
      var rows: seq[seq[string]]
      for x in r:
        var row: seq[string]
        for h in heads:
          let v = x{h}
          row.add(if v == nil: "" elif v.kind == JString: v.getStr elif v.kind in {JObject, JArray}: ($v)[0 ..< min(40, ($v).len)] else: $v)
        rows.add row
      c.skin.table(heads, rows)
    else:
      for x in r: echo indent & "- " & (if x.kind == JString: x.getStr else: $x)
  of JString: echo indent & r.getStr
  of JNull: discard
  else: echo indent & $r

proc emit(c: Ctx; j: JsonNode) =
  echo(if c.pretty: j.pretty else: $j)

# ── running one command line

proc execute*(app: App; argv: seq[string]; c: Ctx): int =
  ## run one command line (already split); returns the exit code
  var toks: seq[string]
  c.json = false; c.dryRun = false; c.pretty = false
  var i = 0
  while i < argv.len:
    case argv[i]
    of "--json": c.json = true
    of "--dry-run": c.dryRun = true
    of "--pretty": c.pretty = true; c.json = true
    of "--session":
      if i + 1 < argv.len:
        if not c.inRepl: c.sessionPath = argv[i + 1]   # the REPL keeps the session it started with
        inc i
    else: toks.add argv[i]
    inc i
  c.pos.setLen 0; c.opts.clear
  c.path = ""
  try:
    if toks.len == 0: fail("usage", "no command given", "try: help")
    let (ci, used) = findCommand(app, toks)
    if ci < 0:
      var near: seq[string]
      for cmd in app.commands:
        if cmd.path.words[0] == toks[0]: near.add cmd.path
      fail("usage", "unknown command '" & toks.join(" ") & "'",
           if near.len > 0: "did you mean: " & near.join(", ") else: "run 'help' for the list")
    let cmd = app.commands[ci]
    c.path = cmd.path
    parseTokens(c, cmd, toks[used .. ^1])
    var before: JsonNode = nil
    if cmd.mutates:
      c.loadSession()
      before = c.session["project"].copy
    let r = cmd.run(c)
    if cmd.mutates and before != nil and c.dryRun:
      c.session["project"] = before        # a dry run never sticks, not even in the REPL
    elif cmd.mutates and before != nil and c.session["project"] != before:
      c.session["undo"].add before
      while c.session["undo"].len > UndoCap: c.session["undo"].elems.delete(0)
      c.session["redo"] = newJArray()
    if c.session != nil and cmd.path notin ["session history", "session status", "schema", "help", "skill", "version"]:
      c.session["history"].add %*{"at": now().format("yyyy-MM-dd'T'HH:mm:ss"), "command": cmd.path, "args": c.pos,
                                  "dry_run": c.dryRun}
      while c.session["history"].len > 200: c.session["history"].elems.delete(0)
    if c.session != nil and not c.dryRun: c.saveSession()
    if c.json:
      var env = %*{"ok": true, "command": cmd.path, "result": (if r == nil: newJNull() else: r)}
      if c.dryRun and cmd.mutates: env["dry_run"] = %true
      c.emit env
    elif cmd.human != nil: cmd.human(c, r)
    elif r != nil: defaultHuman(c, r)
    if c.dryRun and cmd.mutates and not c.json: c.skin.warning("dry run: the session was not saved")
    result = 0
  except CliError as e:
    if c.json: c.emit %*{"ok": false, "command": c.path, "error": {"code": e.code, "message": e.msg, "hint": e.hint}}
    else:
      c.skin.error(e.msg)
      if e.hint.len > 0: stderr.writeLine "  " & e.hint
    result = if e.code == "usage": 2 else: 1
  except CatchableError as e:
    if c.json: c.emit %*{"ok": false, "command": c.path, "error": {"code": "internal", "message": e.msg, "hint": ""}}
    else: c.skin.error("internal error: " & e.msg)
    result = 1

# ── built-in commands

proc helpText(app: App; only = ""): string =
  if only.len > 0:
    for cmd in app.commands:
      if cmd.path == only or cmd.path.startsWith(only & " "):
        result.add usageLine(app, cmd) & "\n  " & cmd.help & "\n"
        if cmd.details.len > 0: result.add "  " & cmd.details.replace("\n", "\n  ") & "\n"
        for o in cmd.opts: result.add "    --" & o.name & (if o.flag: "" else: " " & o.metavar) & "  " & o.help & "\n"
    if result.len == 0: fail("usage", "no command '" & only & "'", "run 'help' for the list")
    return
  result = app.name & " — " & app.about & "\n\nGlobal flags: --json (one JSON envelope on stdout), --pretty, --dry-run (do not save), --session PATH\n"
  var group = ""
  for cmd in app.commands:
    let g = cmd.path.words[0]
    if g != group:
      result.add "\n" & g & "\n"; group = g
    result.add "  " & alignLeft(cmd.path, 22) & " " & cmd.help & "\n"

proc skillMarkdown*(app: App): string =
  ## SKILL.md from the command table (the same table the dispatcher uses)
  let bin = "cli-anything-" & app.name
  result = "---\nname: \"" & bin & "\"\ndescription: \"" & app.about.replace("\"", "'") &
           " Use it to run the real engine from the shell with JSON output instead of reading or reimplementing its source.\"\n---\n\n"
  result.add "# " & bin & "\n\n" & app.intro.strip & "\n\n"
  result.add "**Backend (the real software):** " & app.backend & "\n\n"
  result.add "## Run\n\n" & (if app.alias.len > 0: "Installed as `" & bin & "` and the short alias `" & app.alias & "` (identical).\n\n" else: "") &
             "```bash\n" & bin & " --json <command> [args] [--options]   # one-shot, one JSON object on stdout\n" &
             bin & "                                    # REPL (same commands, one per line)\n" & bin & " help <command>\n```\n\n"
  result.add "Every command accepts `--json`. Success: `{\"ok\": true, \"command\": \"…\", \"result\": …}`. " &
             "Failure: `{\"ok\": false, \"error\": {\"code\": \"usage|not_found|invalid|unsolvable|backend|io|internal\", \"message\": \"…\", \"hint\": \"…\"}}` " &
             "with exit code 1 (2 for usage errors). Read `error.hint` and retry.\n\n"
  result.add "State lives in a session file (`--session PATH`, env `CLI_ANYTHING_SESSION`, default `~/.cli-anything/" & app.name &
             "/session.json`). Commands that change the project save it automatically and can be undone (`session undo`); add `--dry-run` to try a change without saving. " &
             "**Use one session file per task** (`--session /tmp/<task>.json`) so parallel work never mixes.\n\n"
  result.add "## Commands\n\n"
  var group = ""
  for cmd in app.commands:
    let g = cmd.path.words[0]
    if g != group:
      result.add "\n### " & g & "\n\n"; group = g
    result.add "- `" & usageLine(app, cmd).replace(app.name & " ", "") & "` — " & cmd.help & (if cmd.mutates: " *(changes the project)*" else: "") & "\n"
    if cmd.details.len > 0: result.add "  " & cmd.details.strip.replace("\n", "\n  ") & "\n"
    for o in cmd.opts: result.add "  - `--" & o.name & (if o.flag: "" else: " " & o.metavar) & "`: " & o.help & "\n"
  if app.examples.len > 0:
    result.add "\n## Examples\n\n```bash\n"
    for (what, line) in app.examples: result.add "# " & what & "\n" & bin & " " & line & "\n"
    result.add "```\n"
  if app.agentNotes.len > 0:
    result.add "\n## Notes for agents\n\n"
    for n in app.agentNotes: result.add "- " & n & "\n"

proc schemaJson*(app: App): JsonNode =
  result = %*{"name": app.name, "version": app.version, "about": app.about, "backend": app.backend, "commands": []}
  for cmd in app.commands:
    var o = newJArray()
    for x in cmd.opts: o.add %*{"name": x.name, "flag": x.flag, "metavar": x.metavar, "help": x.help}
    result["commands"].add %*{"path": cmd.path, "help": cmd.help, "details": cmd.details, "args": cmd.args, "options": o, "mutates": cmd.mutates}

proc addBuiltins*(app: App) =
  app.commands.add Command(path: "session status", help: "Session file, undo/redo depth and a short summary of the project",
    run: proc (c: Ctx): JsonNode =
      c.loadSession()
      %*{"session": c.sessionPath, "exists": fileExists(c.sessionPath), "undo": c.session["undo"].len, "redo": c.session["redo"].len,
         "history": c.session["history"].len, "summary": (if c.app.describe != nil: c.app.describe(c) else: "")})
  app.commands.add Command(path: "session undo", help: "Undo the last change to the project",
    run: proc (c: Ctx): JsonNode =
      c.loadSession()
      if c.session["undo"].len == 0: fail("invalid", "nothing to undo")
      c.session["redo"].add c.session["project"]
      c.session["project"] = c.session["undo"].elems.pop
      %*{"undone": true, "undo": c.session["undo"].len, "redo": c.session["redo"].len})
  app.commands.add Command(path: "session redo", help: "Redo the last undone change",
    run: proc (c: Ctx): JsonNode =
      c.loadSession()
      if c.session["redo"].len == 0: fail("invalid", "nothing to redo")
      c.session["undo"].add c.session["project"]
      c.session["project"] = c.session["redo"].elems.pop
      %*{"redone": true, "undo": c.session["undo"].len, "redo": c.session["redo"].len})
  app.commands.add Command(path: "session history", help: "The commands run in this session, newest last",
    opts: @[opt("limit", "How many to show (default 20)", "N")],
    run: proc (c: Ctx): JsonNode =
      c.loadSession()
      let h = c.session["history"]
      let n = c.getInt("limit", 20)
      result = newJArray()
      for i in max(0, h.len - n) ..< h.len: result.add h[i])
  app.commands.add Command(path: "session reset", help: "Start over with an empty project (undo history is cleared)",
    run: proc (c: Ctx): JsonNode =
      c.loadSession()
      c.session = %*{"project": c.app.newProject(), "undo": [], "redo": [], "history": []}
      %*{"reset": true})
  app.commands.add Command(path: "schema", help: "Every command with its arguments and options, as JSON (cheap introspection)",
    run: proc (c: Ctx): JsonNode = schemaJson(c.app))
  app.commands.add Command(path: "skill", help: "Print SKILL.md for this CLI (generated from the command table)",
    opts: @[opt("write", "Also write it to DIR/SKILL.md", "DIR")],
    run: proc (c: Ctx): JsonNode =
      let md = skillMarkdown(c.app)
      if c.has("write"):
        createDir(c.get("write"))
        writeFile(c.get("write") / "SKILL.md", md)
      if c.json: %*{"markdown": md, "written": (if c.has("write"): c.get("write") / "SKILL.md" else: "")}
      else: (stdout.write md; nil))
  app.commands.add Command(path: "help", help: "List the commands, or show one command's usage", args: @["[command]"],
    run: proc (c: Ctx): JsonNode =
      let t = helpText(c.app, c.pos.join(" "))
      if c.json: %*{"text": t} else: (stdout.write t; nil))
  app.commands.add Command(path: "version", help: "Version and backend",
    run: proc (c: Ctx): JsonNode = %*{"name": "cli-anything-" & c.app.name, "version": c.app.version, "backend": c.app.backend})

# ── REPL and main

proc repl*(app: App; c: Ctx) =
  c.inRepl = true
  c.skin.printBanner(@[app.about])
  while true:
    if terminal.isatty(stdin):
      stdout.write c.skin.prompt(if app.describe != nil and c.session != nil: app.describe(c) else: "")
      stdout.flushFile
    var line: string
    if not stdin.readLine(line): break
    line = line.strip
    if line.len == 0 or line.startsWith("#"): continue
    if line in ["exit", "quit", ":q"]: break
    discard app.execute(parseCmdLine(line), c)
  if terminal.isatty(stdin): c.skin.printGoodbye()

proc runMain*(app: App): int =
  ## entry point: one-shot when arguments are given, otherwise the REPL
  let argv = commandLineParams()
  var c = Ctx(app: app, sessionPath: defaultSession(app), skin: newSkin(app.name, app.version, app.skillPath))
  var plain: seq[string]
  var i = 0
  while i < argv.len:
    if argv[i] == "--session" and i + 1 < argv.len: c.sessionPath = argv[i + 1]; inc i
    elif argv[i] notin ["--json", "--pretty", "--dry-run"]: plain.add argv[i]
    inc i
  if plain.len == 0 or plain == @["repl"]:
    app.repl(c)
    return 0
  result = app.execute(argv, c)
  unlockSession()
