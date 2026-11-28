'use strict';
// QOQORO Solve page host: loads main.wasm (the Nim engine, standalone WebAssembly) and implements the page contract —
// hidden #mf (plain-text problem) and #mode, #go-btn, #output, #detected, #engine-overlay, window.__engineReady and
// window.renderMath (KaTeX auto-render with \( \) delimiters). The engine returns the finished result markup.
(async () => {
  const enc = new TextEncoder(), dec = new TextDecoder();
  let X = null;
  const mem = () => new Uint8Array(X.memory.buffer);
  const wasi = new Proxy({}, { get: (_, name) => {
    if (name === 'fd_write') return (fd, iov, cnt, out) => {
      const v = new DataView(X.memory.buffer); let len = 0, s = '';
      for (let i = 0; i < cnt; i++) { const p = v.getUint32(iov + i * 8, true), l = v.getUint32(iov + i * 8 + 4, true); s += dec.decode(mem().subarray(p, p + l)); len += l; }
      v.setUint32(out, len, true); if (s.trim()) console.log('[qoqoro-solve]', s.trimEnd()); return 0;
    };
    if (name === 'proc_exit') return code => { throw new Error('engine exited with ' + code); };
    if (name === 'clock_time_get') return (id, prec, out) => { new DataView(X.memory.buffer).setBigUint64(out, BigInt(Date.now()) * 1000000n, true); return 0; };
    if (name === 'random_get') return (p, n) => { crypto.getRandomValues(mem().subarray(p, p + n)); return 0; };
    return () => 0;
  }});
  const url = window.__APP_WASM_URL__ || 'main.wasm';
  const bytes = await (await fetch(url, { cache: 'no-cache' })).arrayBuffer();
  const mod = await WebAssembly.compile(bytes);
  const imports = {};
  for (const imp of WebAssembly.Module.imports(mod)) {
    imports[imp.module] = imports[imp.module] || (imp.module === 'wasi_snapshot_preview1' ? wasi : {});
    if (imp.module !== 'wasi_snapshot_preview1' && imp.kind === 'function') imports[imp.module][imp.name] = () => 0;
  }
  X = (await WebAssembly.instantiate(mod, imports)).exports;
  if (X._initialize) X._initialize();
  X.qs_init();
  const call = (fn, text) => {
    const b = enc.encode(text), p = X.str_buf(b.length);
    mem().set(b, p);
    const n = X[fn](b.length);
    return dec.decode(mem().slice(X.out_ptr(), X.out_ptr() + n));
  };
  const $ = id => document.getElementById(id);
  const mf = $('mf'), modeEl = $('mode'), go = $('go-btn'), output = $('output'), detected = $('detected');
  function solve() {
    const text = (mf && mf.value || '').trim();
    if (!text) return;
    let res;
    try { res = JSON.parse(call('qs_solve', (modeEl && modeEl.value || 'auto') + '\x1f' + text)); }
    catch (e) { res = { ok: false, html: '<section class="result error-card"><span class="eyebrow">Could not solve</span><h2>The engine stopped unexpectedly.</h2><p>' + String(e.message || e).replace(/</g, '&lt;') + '</p></section>', detected: '' }; }
    output.innerHTML = res.html;
    if (detected) detected.innerHTML = res.detected || '';
    try { window.renderMath && window.renderMath(); } catch (_) {}
  }
  go && go.addEventListener('click', solve);
  output && output.addEventListener('click', ev => {
    const id = ev.target && ev.target.id;
    if (id === 'expand-btn' || id === 'collapse-btn') output.querySelectorAll('details.step').forEach(d => { d.open = id === 'expand-btn'; });
  });
  window.QOQOROSolve = { solve: (expr, mode) => JSON.parse(call('qs_solve', (mode || 'auto') + '\x1f' + expr)), version: () => {
    const n = X.qs_version(); return dec.decode(mem().slice(X.out_ptr(), X.out_ptr() + n)); } };
  if (typeof window.__engineReady === 'function') window.__engineReady();
})().catch(e => {
  console.error(e);
  const o = document.getElementById('output');
  if (o) o.innerHTML = '<section class="result error-card"><span class="eyebrow">Engine not loaded</span><h2>' + String(e.message || e).replace(/</g, '&lt;') + '</h2></section>';
});
