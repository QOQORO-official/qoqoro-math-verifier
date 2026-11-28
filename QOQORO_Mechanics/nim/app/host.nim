# Included by mechanics.nim: the page behind web/host.js. Nim writes HTML and SVG into elements by id;
# the page sends back actions, field edits and pointer events. Natively (tests) a stub keeps the HTML.

when defined(mechWasm):
  {.push importc, cdecl.}
  proc h_html(ip: cstring; il: cint; hp: cstring; hl: cint)
  proc h_attr(ip: cstring; il: cint; kp: cstring; kl: cint; vp: cstring; vl: cint)
  proc h_save(kp: cstring; kl: cint; vp: cstring; vl: cint)
  proc h_load(kp: cstring; kl: cint): cint
  proc h_download(np: cstring; nl: cint; mp: cstring; ml: cint; dp: cstring; dl: cint)
  proc h_pick()
  proc h_log(p: cstring; l: cint)
  {.pop.}

var inStr: string               ## strings from the page land here
var outStr: string              ## api() results
var evData: array[16, float64]  ## numbers of the current event
var pages* = initTable[string, string]()   ## native stub: element id → last HTML
var store = initTable[string, string]()

proc setHtml*(id, html: string) =
  when defined(mechWasm): h_html(id.cstring, id.len.cint, html.cstring, html.len.cint)
  else: pages[id] = html

proc setAttr*(id, key, val: string) =
  when defined(mechWasm): h_attr(id.cstring, id.len.cint, key.cstring, key.len.cint, val.cstring, val.len.cint)
  else: discard

proc save*(key, val: string) =
  when defined(mechWasm): h_save(key.cstring, key.len.cint, val.cstring, val.len.cint)
  else: store[key] = val

proc load*(key: string): string =
  when defined(mechWasm):
    let n = h_load(key.cstring, key.len.cint)
    if n < 0: "" else: inStr[0 ..< n]
  else: store.getOrDefault(key)

proc download*(name, mime, data: string) =
  when defined(mechWasm): h_download(name.cstring, name.len.cint, mime.cstring, mime.len.cint, data.cstring, data.len.cint)
  else: pages["download:" & name] = data

proc pickFile*() =
  when defined(mechWasm): h_pick()

proc log*(s: string) =
  when defined(mechWasm): h_log(s.cstring, s.len.cint)
  else: echo s

template guard*(body: untyped) =
  try: body
  except CatchableError as e: log("error: " & e.msg)

proc str_buf(n: cint): pointer {.exportc.} =
  inStr.setLen(max(n, 1))
  addr inStr[0]
proc ev_buf(): pointer {.exportc.} = addr evData[0]
proc out_ptr(): pointer {.exportc.} = (if outStr.len > 0: addr outStr[0] else: nil)
