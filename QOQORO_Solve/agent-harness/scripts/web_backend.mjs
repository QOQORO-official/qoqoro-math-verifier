// QOQORO Solve web backend for cli-anything-qoqoro-solve: runs the deployed production page (public/solver,
// main.wasm) in headless Chromium and answers a batch of {expr, mode} through the page's own contract:
// hidden #mf (plain-text input) + #mode, click #go-btn, read #output. Prints one JSON array on the last line.
// Usage: node web_backend.mjs requests.json      (env SOLVER_DIR to point at another build)
import {readFileSync} from 'node:fs';
import {createServer} from 'node:http';
import {extname, join, normalize} from 'node:path';
import {chromium} from '/srv/qoqoro/recent/src_code/Nim Pptx/node_modules/playwright-core/index.mjs';

const dir = process.env.SOLVER_DIR || new URL('../../public/solver/', import.meta.url).pathname;
const reqs = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const types = {'.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.css': 'text/css', '.svg': 'image/svg+xml'};
const server = createServer((q, r) => {
  const p = normalize(join(dir, decodeURIComponent(q.url.split('?')[0]) === '/' ? 'index.html' : decodeURIComponent(q.url.split('?')[0])));
  if (!p.startsWith(normalize(dir))) { r.writeHead(403); return r.end(); }
  try { const b = readFileSync(p); r.writeHead(200, {'Content-Type': types[extname(p)] || 'application/octet-stream'}); r.end(b); }
  catch { r.writeHead(404); r.end(); }
});
await new Promise(ok => server.listen(0, '127.0.0.1', ok));
const browser = await chromium.launch({executablePath: '/usr/bin/chromium', headless: true});
const page = await (await browser.newContext()).newPage();
await page.goto(`http://127.0.0.1:${server.address().port}/index.html`);
await page.waitForFunction(() => !document.getElementById('go-btn').disabled, null, {timeout: 60000});
const out = [];
for (const {expr, mode} of reqs) {
  const res = await page.evaluate(async ({expr, mode}) => {
    if (window.QOQOROSolve) {
      // the rebuilt engine exposes its own result (plain answer): no need to scrape the rendered LaTeX
      const r = window.QOQOROSolve.solve(expr, mode);
      return {text: '', answer: r.ok ? r.answer : '', verification: '', op: r.operation, direct: true};
    }
    const mf = document.getElementById('mf'), modeEl = document.getElementById('mode'), output = document.getElementById('output');
    modeEl.value = mode; modeEl.dispatchEvent(new Event('input', {bubbles: true}));
    mf.value = expr; mf.dispatchEvent(new Event('input', {bubbles: true}));
    output.innerHTML = '';
    document.getElementById('go-btn').click();
    for (let i = 0; i < 200 && !output.textContent.trim(); i++) await new Promise(r => setTimeout(r, 25));
    await new Promise(r => setTimeout(r, 60));
    // LaTeX (KaTeX data-latex) → the plain syntax the CLI and the oracle read
    const latexToPlain = tex => {
      let t = tex.replace(/\\left|\\right/g, '').replace(/\\[,;!: ]|\\cdot|\\times/g, '*').replace(/\\pi/g, 'pi')
                 .replace(/\\(sin|cos|tan|ln|log|sinh|cosh|tanh|arcsin|arccos|arctan|exp)/g, '$1').replace(/\\operatorname\{([a-z]+)\}/g, '$1');
      const group = (s, i) => { let d = 0; for (let j = i; j < s.length; j++) { if (s[j] === '{') d++; else if (s[j] === '}' && --d === 0) return j; } return s.length - 1; };
      for (let guard = 0; guard < 50; guard++) {
        let k = t.indexOf('\\frac{');
        if (k >= 0) { const e1 = group(t, k + 5), e2 = group(t, e1 + 1);
          t = t.slice(0, k) + '((' + t.slice(k + 6, e1) + ')/(' + t.slice(e1 + 2, e2) + '))' + t.slice(e2 + 1); continue; }
        k = t.indexOf('\\sqrt{');
        if (k >= 0) { const e = group(t, k + 5); t = t.slice(0, k) + 'sqrt(' + t.slice(k + 6, e) + ')' + t.slice(e + 1); continue; }
        break;
      }
      return t.replace(/e\^\{/g, 'exp{').replace(/\{/g, '(').replace(/\}/g, ')').replace(/\s+/g, ' ').trim();
    };
    const h = output.querySelector('.result-head h2 .math');
    let ans = '';
    if (h) ans = h.classList.contains('math-text') ? h.textContent.trim() : latexToPlain(h.getAttribute('data-latex') || h.textContent);
    const verified = (output.querySelector('.result-head .verified') || {}).textContent || '';
    return {text: output.textContent.trim().slice(0, 4000), answer: ans, verification: verified.trim(), op: ((output.querySelector('.eyebrow') || {}).textContent || '').split('·')[0].trim()};
  }, {expr, mode});
  out.push({expr, mode, operation: res.op || mode, ok: !!res.answer && !/no exact|outside|not available|enter a|indeterminate/i.test(res.answer), answer: res.answer, verification: res.verification, text: res.text});
}
await browser.close(); server.close();
console.log(JSON.stringify(out));
