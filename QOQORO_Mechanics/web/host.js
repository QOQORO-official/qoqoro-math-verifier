'use strict';
// QOQORO Mechanics host: the solver, the drawing and the panels are Nim compiled to WebAssembly
// (mechanics.wasm). This file only moves HTML into the page, typesets formulas with KaTeX and
// forwards clicks, edits, pointer and key events.
(async () => {
  const enc = new TextEncoder(), dec = new TextDecoder();
  let X = null;
  const mem = () => new Uint8Array(X.memory.buffer);
  const str = (p, n) => n > 0 ? dec.decode(mem().subarray(p, p + n)) : '';
  const give = s => { const b = enc.encode(s), p = X.str_buf(b.length); mem().set(b, p); return b.length; };
  const f64 = () => new Float64Array(X.memory.buffer, X.ev_buf(), 16);
  const typeset = root => {
    if (!window.katex) return;
    for (const el of root.querySelectorAll('.tex,.texd')) {
      try { katex.render(el.textContent, el, { displayMode: el.classList.contains('texd'), throwOnError: false }); } catch (e) {}
    }
  };
  // Settings → theme: auto / light / dark / classic (black-and-white LaTeX look); kept in this browser
  const ThemeKey = 'qoqoro-mechanics-theme';
  const themeNow = () => document.documentElement.dataset.theme || 'auto';
  const applyTheme = t => {
    if (!['light', 'dark', 'classic'].includes(t)) t = 'auto';
    if (t === 'auto') delete document.documentElement.dataset.theme; else document.documentElement.dataset.theme = t;
    for (const r of document.querySelectorAll('input[name="theme"]')) r.checked = r.value === t;
  };
  try { applyTheme(localStorage.getItem(ThemeKey) || 'auto'); } catch (e) { applyTheme('auto'); }
  const setBtn = document.getElementById('setBtn'), setMenu = document.getElementById('settings');
  const showMenu = on => { setMenu.hidden = !on; setBtn.setAttribute('aria-expanded', String(on)); };
  setBtn.addEventListener('click', ev => { ev.stopPropagation(); showMenu(setMenu.hidden); });
  document.addEventListener('pointerdown', ev => { if (!setMenu.hidden && !setMenu.contains(ev.target) && !setBtn.contains(ev.target)) showMenu(false); });
  document.addEventListener('keydown', ev => { if (ev.key === 'Escape' && !setMenu.hidden) { showMenu(false); setBtn.focus(); } }, true);
  setMenu.addEventListener('change', ev => {
    if (ev.target.name !== 'theme') return;
    applyTheme(ev.target.value);
    try { localStorage.setItem(ThemeKey, ev.target.value); } catch (e) {}
  });
  const fileInput = document.getElementById('file');
  const stage = document.getElementById('stage');

  const env = {
    h_html: (ip, il, hp, hl) => {
      const e = document.getElementById(str(ip, il)); if (!e) return;
      // keep the field being edited focused across a re-render
      const a = document.activeElement, field = a && a.dataset && a.dataset.field, pos = a && a.selectionStart;
      const open = e.id === 'side' ? [...e.querySelectorAll('details')].map(d => d.open) : null;
      const scroll = e.querySelector('.pane') ? e.querySelector('.pane').scrollTop : 0;
      e.innerHTML = str(hp, hl);
      if (e.id !== 'stage') typeset(e);
      if (open) { const ds = e.querySelectorAll('details'); if (ds.length === open.length) ds.forEach((d, i) => d.open = open[i]); }
      const pane = e.querySelector('.pane'); if (pane) pane.scrollTop = scroll;
      if (field && e.contains(document.body) === false) {
        const n = e.querySelector(`[data-field="${field}"]`);
        if (n && a !== n && !a.isConnected) { n.focus(); try { n.setSelectionRange(pos, pos); } catch (err) {} }
      }
    },
    h_attr: (ip, il, kp, kl, vp, vl) => { const e = document.getElementById(str(ip, il)); if (e) e.setAttribute(str(kp, kl), str(vp, vl)); },
    h_save: (kp, kl, vp, vl) => { try { localStorage.setItem(str(kp, kl), str(vp, vl)); } catch (e) {} },
    h_load: (kp, kl) => { try { const v = localStorage.getItem(str(kp, kl)); return v == null ? -1 : give(v); } catch (e) { return -1; } },
    h_download: (np, nl, mp, ml, dp, dl) => {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(new Blob([str(dp, dl)], { type: str(mp, ml) })); a.download = str(np, nl);
      document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 2000);
    },
    h_pick: () => fileInput.click(),
    h_log: (p, n) => console.log('[mechanics] ' + str(p, n)),
  };

  const bin = Uint8Array.from(atob(document.getElementById('mechanics-wasm').textContent.trim()), c => c.charCodeAt(0));
  const mod = await WebAssembly.compile(bin), imports = {};
  for (const imp of WebAssembly.Module.imports(mod)) {
    const m = imports[imp.module] = imports[imp.module] || {};
    if (imp.module === 'env' && env[imp.name]) m[imp.name] = env[imp.name];
    else if (imp.kind === 'function') m[imp.name] = imp.name === 'fd_write' ? (fd, iov, cnt, out) => {
      const v = new DataView(X.memory.buffer); let len = 0, s = '';
      for (let i = 0; i < cnt; i++) { const p = v.getUint32(iov + i * 8, true), l = v.getUint32(iov + i * 8 + 4, true); s += str(p, l); len += l; }
      v.setUint32(out, len, true); if (s.trim()) console.log(s.trimEnd()); return 0;
    } : imp.name === 'proc_exit' ? code => { throw new Error('exited with ' + code); } : () => 0;
  }
  X = (await WebAssembly.instantiate(mod, imports)).exports;
  if (X._initialize) X._initialize();
  const send = (kind, s) => X.on_event(kind, give(s || ''));

  document.addEventListener('click', ev => {
    const t = ev.target.closest('[data-act]'); if (!t) return;
    const act = t.dataset.act;
    if (act === 'expand' || act === 'collapse') {
      for (const d of document.querySelectorAll('#side .steps details')) d.open = act === 'expand';
      return;
    }
    send(1, act + '\x1f' + (act === 'export' ? (themeNow() === 'classic' ? 'classic' : '') : (t.dataset.arg || '')));
  });
  document.addEventListener('change', ev => {
    const t = ev.target; if (!t.dataset || !t.dataset.field) return;
    const v = t.type === 'checkbox' ? (t.checked ? '1' : '0') : t.value, f = t.dataset.field;
    if (t.tagName === 'SELECT' && f === 'example') t.value = '';
    setTimeout(() => send(2, f + '\x1f' + v), 0);    // let focus move first, so the next field stays focused
  });
  document.addEventListener('keydown', ev => {
    if (ev.key === 'Enter' && ev.target.dataset && ev.target.dataset.field) { ev.target.blur(); return; }
    const typing = /^(INPUT|TEXTAREA|SELECT)$/.test(ev.target.tagName || '');
    if (typing) return;
    const b = f64(); b[0] = ev.ctrlKey || ev.metaKey ? 1 : 0; b[1] = ev.shiftKey ? 1 : 0;
    if (X.on_event(6, give(ev.key)) & 1) ev.preventDefault();
  });
  const pointer = kind => ev => {
    const r = stage.getBoundingClientRect(), b = f64();
    b[0] = ev.clientX - r.left; b[1] = ev.clientY - r.top; b[4] = ev.button ?? 0; b[8] = ev.shiftKey ? 1 : 0;
    if (kind === 3) { try { stage.setPointerCapture(ev.pointerId); } catch (e) {} ev.preventDefault(); }
    send(kind);
  };
  stage.addEventListener('pointerdown', pointer(3));
  stage.addEventListener('pointermove', pointer(4));
  stage.addEventListener('pointerup', pointer(5));
  stage.addEventListener('pointercancel', pointer(5));
  stage.addEventListener('contextmenu', ev => ev.preventDefault());
  stage.addEventListener('wheel', ev => {
    ev.preventDefault();
    const r = stage.getBoundingClientRect(), b = f64();
    b[0] = ev.clientX - r.left; b[1] = ev.clientY - r.top; b[2] = ev.deltaY; send(7);
  }, { passive: false });
  fileInput.addEventListener('change', () => {
    const f = fileInput.files && fileInput.files[0]; if (!f) return;
    const rd = new FileReader(); rd.onload = () => { send(9, String(rd.result)); fileInput.value = ''; }; rd.readAsText(f);
  });
  const resize = () => { const r = stage.getBoundingClientRect(), b = f64(); b[0] = r.width; b[1] = r.height; send(8); };
  window.Mechanics = { api: (cmd, arg) => { const n = X.api(give(JSON.stringify([cmd, arg ?? null]))); return JSON.parse(dec.decode(mem().slice(X.out_ptr(), X.out_ptr() + n))); } };
  X.start();
  resize();
  new ResizeObserver(resize).observe(stage);
})().catch(e => { console.error(e); document.body.insertAdjacentHTML('beforeend', '<p style="position:fixed;inset:auto 0 0 0;padding:12px;background:#b42318;color:#fff;font:14px system-ui">QOQORO Mechanics could not start: ' + String(e.message || e).replace(/</g, '&lt;') + '</p>'); });
