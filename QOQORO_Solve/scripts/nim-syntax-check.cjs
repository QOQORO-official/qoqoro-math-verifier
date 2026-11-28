#!/usr/bin/env node
/* eslint-disable @typescript-eslint/no-require-imports */
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const compilerRoot = process.argv[2];
const sourcePath = process.argv[3];
const unpackedRoot = process.argv[4];
const outputRoot = process.argv[5] || null;
if (!compilerRoot || !sourcePath || !unpackedRoot) {
  console.error("usage: nim-syntax-check.cjs COMPILER_ROOT SOURCE UNPACKED_LIBPACKS");
  process.exit(2);
}

const vendorDir = path.join(compilerRoot, "dist", "vendor", "nim");
const gluePath = path.join(vendorDir, "nim-bundle.js");
const context = vm.createContext({
  console,
  process,
  require,
  Buffer,
  URL,
  TextDecoder,
  TextEncoder,
  setTimeout,
  clearTimeout,
  WebAssembly,
  atob: (value) => Buffer.from(value, "base64").toString("binary"),
  btoa: (value) => Buffer.from(value, "binary").toString("base64"),
  __dirname: vendorDir,
  __filename: gluePath,
});
context.globalThis = context;
context.Nim = {
  noInitialRun: true,
  locateFile(name) {
    return path.join(vendorDir, name);
  },
};

vm.runInContext(fs.readFileSync(gluePath, "utf8"), context, {
  filename: gluePath,
});

function waitUntilReady() {
  return new Promise((resolve, reject) => {
    const started = Date.now();
    const timer = setInterval(() => {
      if (context.Nim && context.Nim.calledRun && context.FS && context.callMain) {
        clearInterval(timer);
        resolve();
      } else if (Date.now() - started > 120000) {
        clearInterval(timer);
        reject(new Error("Nim WASM compiler initialization timed out"));
      }
    }, 50);
  });
}

function mkdirp(target) {
  const pieces = target.split("/").filter(Boolean);
  let current = "";
  for (const piece of pieces) {
    current += `/${piece}`;
    try {
      context.FS.mkdir(current);
    } catch {}
  }
}

function mountTree(hostRoot, virtualRoot) {
  mkdirp(virtualRoot);
  for (const entry of fs.readdirSync(hostRoot, { withFileTypes: true })) {
    const hostPath = path.join(hostRoot, entry.name);
    const virtualPath = `${virtualRoot}/${entry.name}`;
    if (entry.isDirectory()) {
      mountTree(hostPath, virtualPath);
    } else if (entry.isFile()) {
      mkdirp(path.posix.dirname(virtualPath));
      context.FS.writeFile(virtualPath, fs.readFileSync(hostPath));
    }
  }
}

function exportCFiles(virtualRoot, hostRoot) {
  fs.mkdirSync(hostRoot, { recursive: true });
  for (const name of context.FS.readdir(virtualRoot)) {
    if (name === "." || name === "..") continue;
    const virtualPath = `${virtualRoot}/${name}`;
    const stat = context.FS.stat(virtualPath);
    const hostPath = path.join(hostRoot, name);
    if (context.FS.isDir(stat.mode)) {
      exportCFiles(virtualPath, hostPath);
    } else if (name.endsWith(".c")) {
      fs.writeFileSync(hostPath, Buffer.from(context.FS.readFile(virtualPath)));
    }
  }
}

(async () => {
  await waitUntilReady();
  mkdirp("/project/cache");
  mountTree(path.join(unpackedRoot, "nim-stdlib"), "/nim/lib");
  mountTree(path.join(unpackedRoot, "nim-config"), "/nim/config");
  mountTree(path.join(unpackedRoot, "bindweb"), "/bindweb");
  context.FS.writeFile("/project/main.nim", fs.readFileSync(sourcePath));
  const extraFlags = (process.env.QOQORO_NIM_FLAGS || "")
    .split(/\s+/)
    .filter(Boolean);
  const args = [
    "c",
    "--hints:off",
    "--os:linux",
    "--cpu:wasm32",
    "--mm:arc",
    "--panics:on",
    "-d:useMalloc",
    "-d:wasm",
    "--threads:off",
    "--assertions:off",
    "--stackTrace:off",
    "--lineTrace:off",
    "--noLinking:on",
    "--compileOnly:on",
    "--nimcache:/project/cache",
    "--path:/bindweb",
    "--path:/nim/lib",
    "--path:/nim/lib/pure",
    "--path:/nim/lib/core",
    "--path:/nim/lib/pure/collections",
    "-d:release",
    ...extraFlags,
    "-o:main.wasm",
    "/project/main.nim",
  ];
  let rc = 0;
  try {
    rc = context.callMain(args);
  } catch (error) {
    if (typeof error?.status === "number") rc = error.status;
    else throw error;
  }
  if (!rc && outputRoot) {
    fs.rmSync(outputRoot, { recursive: true, force: true });
    exportCFiles("/project/cache", outputRoot);
  }
  process.exitCode = rc || 0;
})().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
