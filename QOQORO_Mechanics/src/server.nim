## QOQORO Mechanics — HTTPS server for the single-page mechanics solver.
## The page is embedded at compile time and served only to visitors who hold a
## Maintenance session (same sign-in as https://et-rekod.web.id/maintenance/login).
## The session is checked by asking the Maintenance service on loopback; its own
## login page is relayed under /maintenance/mechanics/ so the cookie it sets
## (Path=/maintenance/) also reaches this port.
## ENV: MECH_HOST (0.0.0.0), MECH_PORT (8448), MECH_TLS_CERT, MECH_TLS_KEY,
##      MECH_AUTH (http://127.0.0.1:5001/maintenance)

import std/[asyncdispatch, asyncnet, net, os, strutils, times, tables, httpclient]

const
  Base = "/maintenance/mechanics"
  # index.html is written without a document skeleton (it is also published as an artifact); add one.
  # The solver is a WebAssembly module inlined in the page, hence 'wasm-unsafe-eval'.
  Page = "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">" &
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1,viewport-fit=cover\">" &
    staticRead("../web/index.html")
  PageCsp = "default-src 'self'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'; " &
    "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; font-src https://fonts.gstatic.com data:; " &
    "img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'self'; base-uri 'none'"
  LoginCsp = "default-src 'self'; script-src 'self'; style-src 'self'; frame-ancestors 'self'; base-uri 'none'"

let
  host = getEnv("MECH_HOST", "0.0.0.0")
  port = parseInt(getEnv("MECH_PORT", "8448"))
  cert = getEnv("MECH_TLS_CERT", "/etc/letsencrypt/live/et-rekod.web.id/fullchain.pem")
  key  = getEnv("MECH_TLS_KEY", "/etc/letsencrypt/live/et-rekod.web.id/privkey.pem")
  auth = getEnv("MECH_AUTH", "http://127.0.0.1:5001/maintenance")

type Req = object
  meth, path: string
  headers: Table[string, string]
  body: string

proc log(msg: string) = echo now().format("HH:mm:ss"), "  ", msg

proc readRequest(c: AsyncSocket): Future[Req] {.async.} =
  let first = (await c.recvLine(maxLength = 8192)).split(' ')
  if first.len < 2: return
  result.meth = first[0]
  result.path = first[1].split('?')[0]
  result.headers = initTable[string, string]()
  for i in 0 ..< 100:
    let line = await c.recvLine(maxLength = 16384)
    if line.len <= 2: break   # \r\n or \n
    let colon = line.find(':')
    if colon > 0: result.headers[line[0 ..< colon].toLowerAscii] = line[colon+1 .. ^1].strip
  let length = try: parseInt(result.headers.getOrDefault("content-length", "0")) except ValueError: 0
  if length > 8192: result.meth = ""   # nothing here takes a large body
  elif length > 0: result.body = await c.recv(length)

proc send(c: AsyncSocket; status, contentType, body: string; extra: seq[string] = @[]; head = false) {.async.} =
  var resp = "HTTP/1.1 " & status & "\r\n"
  if contentType.len > 0: resp.add "Content-Type: " & contentType & "\r\n"
  resp.add "Content-Length: " & $body.len & "\r\n"
  resp.add "Cache-Control: no-store\r\n"
  resp.add "Strict-Transport-Security: max-age=31536000\r\n"
  resp.add "X-Content-Type-Options: nosniff\r\n"
  for line in extra: resp.add line & "\r\n"
  resp.add "Connection: close\r\n\r\n"
  if not head: resp.add body
  await c.send(resp)

type Upstream = tuple[code: int, contentType, setCookie, body: string]

## One request to the Maintenance service, carrying the visitor's cookie.
## X-Real-IP is the socket peer, so its per-address login throttle still applies.
proc maintenance(meth: HttpMethod; path: string; req: Req; ip: string): Future[Upstream] {.async.} =
  let client = newAsyncHttpClient(maxRedirects = 0)
  defer: client.close()
  var headers = newHttpHeaders({"X-Forwarded-Proto": "https", "X-Real-IP": ip})
  for name in ["cookie", "content-type", "origin", "host"]:
    if req.headers.hasKey(name): headers[name] = req.headers[name]
  client.headers = headers
  let pending = client.request(auth & path, meth, req.body)
  if not await withTimeout(pending, 5000): raise newException(IOError, "Maintenance sign-in is unavailable")
  let response = pending.read
  result.code = response.code.int
  result.contentType = response.headers.getOrDefault("content-type")
  result.setCookie = response.headers.getOrDefault("set-cookie")
  result.body = await response.body

proc handle(c: AsyncSocket; ip: string) {.async.} =
  let req = await readRequest(c)
  if req.meth.len == 0: return
  let head = req.meth == "HEAD"
  if not req.path.startsWith(Base & "/"):
    await c.send("302 Found", "", "", @["Location: " & Base & "/"]); return
  let path = req.path[Base.len .. ^1]
  if req.meth == "POST" and path == "/api/standalone/login":
    let r = await maintenance(HttpPost, path, req, ip)
    await c.send($r.code & " Login", r.contentType, r.body,
      if r.setCookie.len > 0: @["Set-Cookie: " & r.setCookie] else: newSeq[string]())
    return
  if req.meth notin ["GET", "HEAD"]:
    await c.send("405 Method Not Allowed", "text/plain", "Method not allowed"); return
  if path in ["/login", "/login.js", "/style.css"]:
    let r = await maintenance(HttpGet, path, req, ip)
    await c.send($r.code & " Relay", r.contentType, r.body, @["Content-Security-Policy: " & LoginCsp], head)
    return
  if path != "/":
    await c.send("404 Not Found", "text/plain", "Not found"); return
  # HEAD on the Maintenance front page: 200 signed in, 403 signed in without admin, else 302.
  let session = await maintenance(HttpHead, "/", Req(headers: req.headers), ip)
  if session.code == 403:
    await c.send("403 Forbidden", "text/plain", "Administrator access is required"); return
  if session.code != 200:
    await c.send("302 Found", "", "", @["Location: " & Base & "/login"]); return
  await c.send("200 OK", "text/html; charset=utf-8", Page, @["Content-Security-Policy: " & PageCsp], head)

proc handleClient(c: AsyncSocket; ip: string) {.async.} =
  var failed = false
  try:
    if not await withTimeout(handle(c, ip), 20000): log "timeout " & ip
  except CatchableError:
    failed = true
  if failed and not c.isClosed:
    try: await c.send("502 Bad Gateway", "text/plain", "Sign-in service unavailable")
    except CatchableError: discard
  if not c.isClosed: c.close()

proc serve() {.async.} =
  # CVerifyNone: never ask the browser for a client certificate.
  let ctx = newContext(verifyMode = CVerifyNone, certFile = cert, keyFile = key)
  let server = newAsyncSocket()
  server.setSockOpt(OptReuseAddr, true)
  server.bindAddr(Port(port), host)
  server.listen()
  log "QOQORO Mechanics listening on https://" & host & ":" & $port & Base & "/"
  while true:
    try:
      let (ip, client) = await server.acceptAddr()
      try: wrapConnectedSocket(ctx, client, handshakeAsServer)
      except CatchableError:
        client.close(); continue
      asyncCheck handleClient(client, ip)
    except CatchableError as e:
      log "accept: " & e.msg
      await sleepAsync(200)

waitFor serve()
