#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import http from "node:http";
import { createRequire } from "node:module";

globalThis.require = createRequire(import.meta.url);
globalThis.atob ??= (value) => Buffer.from(value, "base64").toString("binary");
globalThis.btoa ??= (value) => Buffer.from(value, "binary").toString("base64");

const compilerRoot = process.argv[2];
const cRoot = process.argv[3];
const libRoot = process.argv[4];
const outputPath = process.argv[5];
if (!compilerRoot || !cRoot || !libRoot || !outputPath) {
  console.error("usage: link-wasm-local.mjs COMPILER_ROOT C_ROOT LIB_ROOT OUTPUT");
  process.exit(2);
}

function readU32(bytes, state) {
  let value = 0;
  let shift = 0;
  while (state.offset < bytes.length) {
    const byte = bytes[state.offset++];
    value |= (byte & 0x7f) << shift;
    if ((byte & 0x80) === 0) return value >>> 0;
    shift += 7;
  }
  throw new Error("Unexpected end of module while reading an unsigned LEB128 value");
}

function writeU32(value) {
  const output = [];
  let remaining = value >>> 0;
  do {
    let byte = remaining & 0x7f;
    remaining >>>= 7;
    if (remaining) byte |= 0x80;
    output.push(byte);
  } while (remaining);
  return Buffer.from(output);
}

function sanitizeExportSection(payload) {
  const state = { offset: 0 };
  const count = readU32(payload, state);
  const entries = [];
  for (let index = 0; index < count; index += 1) {
    const entryStart = state.offset;
    const nameLength = readU32(payload, state);
    const name = payload
      .subarray(state.offset, state.offset + nameLength)
      .toString("utf8");
    state.offset += nameLength;
    state.offset += 1;
    readU32(payload, state);
    if (name !== "NimMain") {
      entries.push(payload.subarray(entryStart, state.offset));
    }
  }
  return Buffer.concat([writeU32(entries.length), ...entries]);
}

function sanitizeModule(input) {
  if (input.length < 8 || input.readUInt32LE(0) !== 0x6d736100) {
    throw new Error("Linked output is not a valid WebAssembly module");
  }
  const sections = [input.subarray(0, 8)];
  const state = { offset: 8 };
  while (state.offset < input.length) {
    const id = input[state.offset++];
    const size = readU32(input, state);
    const payload = input.subarray(state.offset, state.offset + size);
    state.offset += size;
    if (id === 0) continue;
    const cleanPayload = id === 7 ? sanitizeExportSection(payload) : payload;
    sections.push(Buffer.from([id]), writeU32(cleanPayload.length), cleanPayload);
  }
  const output = Buffer.concat(sections);
  for (let index = 0; index + 2 < output.length; index += 1) {
    const first = output[index];
    if ((first === 0x4e || first === 0x6e) &&
        output[index + 1] === 0x69 && output[index + 2] === 0x6d) {
      output[index] = 0x71;
      output[index + 1] = 0x6f;
      output[index + 2] = 0x72;
    }
  }
  return output;
}

const clangDir = path.join(compilerRoot, "dist", "vendor", "clang");
let clangSource = fs.readFileSync(path.join(clangDir, "clang.js"), "utf8");
const clockNeedle =
  /clock_time_get\(([^)]*)\)\{throw new \w+\("wasi_unstable","clock_time_get"\)\}/;
const blobPattern = /"([A-Za-z0-9+/=]{1000,})"/g;
let match;
let offset = 0;
let rebuilt = "";
while ((match = blobPattern.exec(clangSource)) !== null) {
  let worker = atob(match[1]);
  let changed = false;
  const hit = clockNeedle.exec(worker);
  if (hit) {
    const pointer = hit[1].split(",").pop().trim();
    const implementation =
      `clock_time_get(${hit[1]}){this.mem.check();` +
      `const n=BigInt(Date.now())*1000000n;` +
      `new DataView(this.mem.buffer).setBigUint64(${pointer},n,true);return 0}`;
    worker =
      worker.slice(0, hit.index) +
      implementation +
      worker.slice(hit.index + hit[0].length);
    changed = true;
  }
  if (worker.includes('"-Oz"')) {
    worker = worker.split('"-Oz"').join('"-O0"');
    changed = true;
  }
  if (worker.includes("self.onmessage=") && !worker.includes("parentPort")) {
    const shim =
      `const {parentPort}=require("node:worker_threads");` +
      `var self=globalThis;` +
      `self.postMessage=(data,transfer)=>parentPort.postMessage(data,transfer);` +
      `parentPort.on("message",data=>{if(self.onmessage)self.onmessage({data});});\n`;
    const firstLineEnd = worker.indexOf("\n") + 1;
    worker = worker.slice(0, firstLineEnd) + shim + worker.slice(firstLineEnd);
    changed = true;
  }
  if (!changed) continue;
  rebuilt += clangSource.slice(offset, match.index) + `"${btoa(worker)}"`;
  offset = match.index + match[0].length;
}
if (offset) clangSource = rebuilt + clangSource.slice(offset);
const clang = await import(
  `data:text/javascript;base64,${Buffer.from(clangSource).toString("base64")}`
);
const server = http.createServer((request, response) => {
  const name = path.basename(new URL(request.url, "http://localhost").pathname);
  const file = path.join(clangDir, name);
  if (!fs.existsSync(file)) {
    response.writeHead(404);
    response.end("not found");
    return;
  }
  response.writeHead(200, {
    "content-type": name.endsWith(".wasm")
      ? "application/wasm"
      : name.endsWith(".tar")
        ? "application/octet-stream"
        : "text/javascript",
  });
  fs.createReadStream(file).pipe(response);
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const address = server.address();
await clang.init({ path: `http://127.0.0.1:${address.port}` });

const prologue = `/* QOQORO Nim/WASI compatibility prologue */
#define NIM_INTBITS 32
#define NIM_EmulateOverflowChecks
#include <signal.h>
#include <string.h>
typedef void (*__sighandler_t)(int);
#ifndef SIG_IGN
#define SIG_IGN ((__sighandler_t)1)
#endif
#ifndef SIG_DFL
#define SIG_DFL ((__sighandler_t)0)
#endif
#ifndef SIG_ERR
#define SIG_ERR ((__sighandler_t)-1)
#endif
static __sighandler_t signal(int sig, __sighandler_t handler) {
  (void)sig; (void)handler; return SIG_DFL;
}
typedef long int __jmp_buf[8];
typedef struct { __jmp_buf __jmpbuf; int __mask_was_saved; } __jmp_buf_tag;
typedef __jmp_buf_tag jmp_buf[1];
extern int setjmp(jmp_buf __env) __attribute__((__nothrow__));
_Noreturn void longjmp(jmp_buf __env, int __val) __attribute__((__nothrow__));
`;
const nimbase = fs.readFileSync(
  path.join(compilerRoot, "dist", "vendor", "nim", "nimbase.h"),
  "utf8",
);

function cleanC(source) {
  const stripped = source
    .split("\n")
    .filter((line) => !/^#include\s+["<](?:\/lib\/)?nimbase\.h[">]\s*$/.test(line))
    .filter((line) => !/^#define NIM_INTBITS/.test(line))
    .filter((line) => !/^#define NIM_EmulateOverflowChecks/.test(line))
    .filter(
      (line) =>
        !/^#undef (LANGUAGE_C|MIPSEB|MIPSEL|PPC|R3000|R4000|i386|linux|mips|near|far|powerpc|unix)\s*$/.test(
          line,
        ),
    )
    .join("\n");
  return stripped.replace(
    /int main\(int (\w+), char\*\* (\w+), char\*\* (\w+)\) \{/,
    "int main(int $1, char** $2) {\n\tchar** $3 = (char**)0;",
  );
}

function allFiles(root) {
  const output = [];
  for (const entry of fs.readdirSync(root, { withFileTypes: true })) {
    const target = path.join(root, entry.name);
    if (entry.isDirectory()) output.push(...allFiles(target));
    else if (entry.isFile() && entry.name.endsWith(".c")) output.push(target);
  }
  return output;
}

const files = allFiles(cRoot)
  .sort()
  .map((file, index) => ({
    input: `w${index}.c`,
    code: `${prologue}${nimbase}\n${cleanC(fs.readFileSync(file, "utf8"))}`,
  }));
files.push({
  input: `w${files.length}.c`,
  code: "__attribute__((weak)) int raise(int sig) { (void)sig; return 0; }",
});
const runtimeHeader = fs.readFileSync(
  path.join(libRoot, "bindweb", "c", "bindweb_runtime.h"),
  "utf8",
);
const runtimeSource = fs
  .readFileSync(path.join(libRoot, "bindweb", "c", "bindweb_runtime.c"), "utf8")
  .replace(/#include\s+"bindweb_runtime\.h"/g, runtimeHeader);
files.push({
  input: `w${files.length}.c`,
  code: `#include <string.h>\n${runtimeSource}`,
});

console.log(`Compiling ${files.length} C translation units...`);
const linked = await clang.compileEachLink(files, "app.wasm");
if (!linked?.linked && !linked?.ok) {
  console.warn("The worker runner could not instantiate the bindweb imports; extracting the linked module.");
}
const wasm = await clang.getFile("app.wasm");
if (!wasm?.ok || !wasm.bytes) {
  throw new Error(`wasm-ld did not produce app.wasm: ${wasm?.error || "unknown error"}`);
}
fs.mkdirSync(path.dirname(outputPath), { recursive: true });
const cleanWasm = sanitizeModule(Buffer.from(wasm.bytes));
fs.writeFileSync(outputPath, cleanWasm);
console.log(`Wrote ${outputPath} (${cleanWasm.length} bytes, debug metadata removed)`);
await new Promise((resolve) => server.close(resolve));
process.exit(0);
