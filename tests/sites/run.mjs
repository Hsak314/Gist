// Saves real websites as the app does, opens the copies without network or scripts, and compares them with the real pages.
//   node tests/sites/run.mjs folder [address…]     folder/save comes from build.sh. Without addresses: sites.txt, or SHARD=2/6 of it.
// Real sites change and some turn servers away, so this is a report to read, not a gate.
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync, rmSync, mkdirSync } from 'node:fs';
import { execFile, execFileSync } from 'node:child_process';
const { chromium } = createRequire(import.meta.url)('playwright');
const here = new URL('.', import.meta.url), LEAVES = "if (inTheWay(node)) return '';", asItIs = ['ask', 'look', 'page'].map(n => readFileSync(new URL(`../../extension/${n}.js`, here), 'utf8')).join('\n');
// Notes what it leaves out because it lies over the page: a cookie question missing in the copy is as it should be.
const script = asItIs.replace(LEAVES, "if (inTheWay(node)) { (globalThis.leftOut ??= []).push(node); return ''; }");
if (script === asItIs) throw new Error('extension/look.js changed: see LEAVES');
const [folder, ...chosen] = process.argv.slice(2), out = `${folder}/pages`;
const [shard, shards] = (process.env.SHARD ?? '1/1').split('/').map(Number);
const list = chosen.length ? chosen.map(url => ({ kind: 'chosen', url }))
  : readFileSync(new URL('sites.txt', here), 'utf8').split('\n').filter(l => l && !l.startsWith('#')).map(l => ({ kind: l.split(' ')[0], url: l.slice(l.indexOf(' ') + 1) })).filter((_, i) => i % shards === shard - 1);
rmSync(out, { recursive: true, force: true }); mkdirSync(out, { recursive: true });

const view = { width: 1280, height: 900 };
const browser = await chromium.launch(process.env.HTTPS_PROXY ? { proxy: { server: process.env.HTTPS_PROXY } } : {});
const judge = await (await browser.newContext()).newPage();
const words = text => (text.toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? []);
/** How much of `a` is also in `b`. */
const share = (a, b) => { if (!a.length) return 1; const left = new Map(); for (const w of b) left.set(w, (left.get(w) ?? 0) + 1);
  let found = 0; for (const w of a) { const n = left.get(w) ?? 0; if (n) { left.set(w, n - 1); found++; } } return found / a.length; };

// What a person sees of a page.
const look = () => {
  const seen = e => { const r = e.getBoundingClientRect(); return r.width > 1 && r.height > 1 && (e.checkVisibility?.({ visibilityProperty: true, opacityProperty: true }) ?? true); };
  const deep = (root, found = []) => { for (const e of root.querySelectorAll('*')) { found.push(e); if (e.shadowRoot) deep(e.shadowRoot, found); } return found; };
  const all = deep(document), main = document.querySelector('article, main, [role="main"]') ?? document.body;
  const titles = new Set([...document.querySelectorAll('h1, h2, h3, h4, dt')].map(h => h.innerText.replace(/[¶#]/g, '').trim()));   // a table of contents repeats those
  const way = e => { const list = []; for (let up = e; up && list.length < 6; up = up.parentElement ?? up.getRootNode().host) list.push(`${up.localName}${up.id ? `#${up.id}` : ''}${up.getAttribute('class') ? `.${up.getAttribute('class').slice(0, 30)}` : ''}${up.getAttribute('aria-hidden') ? '[aria-hidden]' : ''}`); return list.join(' < '); };
  return { fonts: [...new Set([...document.fonts].filter(f => f.status === 'loaded').map(f => `${f.family.replace(/["' ]/g, '')} ${f.weight} ${f.style}`))],
    text: document.body.innerText + all.filter(e => e.shadowRoot).map(e => [...e.shadowRoot.children].filter(c => c.localName !== 'style').map(c => c.innerText ?? '').join(' ')).join(' '),
    images: all.filter(e => e.localName === 'img' && seen(e) && e.complete && e.naturalWidth > 1 && e.getBoundingClientRect().width >= 24).length, height: document.documentElement.scrollHeight,
    paragraphs: [...main.querySelectorAll('p')].filter(p => seen(p) && p.innerText.trim().length > 80 && !p.closest('nav, footer, aside, [role="dialog"]')).slice(0, 60).map(p => p.innerText), places: [...main.querySelectorAll('p')].filter(p => seen(p) && p.innerText.trim().length > 80 && !p.closest('nav, footer, aside, [role="dialog"]')).slice(0, 60).map(way),
    menu: [...document.querySelectorAll('nav a, footer a')].filter(seen).map(a => a.innerText.trim()).filter(t => t.length > 3 && !titles.has(t)).slice(0, 60) };
};
/** The words of some html, that of parts with their own included. */
const plain = html => judge.evaluate(html => new DOMParser().parseFromString(html.replace(/<(\/?)template/g, '<$1div'), 'text/html').documentElement.textContent, html);
/** How alike two pictures are, 0 to 1: brightness and shapes in small, so that a line moved by a pixel doesn't count. */
const alike = (a, b) => judge.evaluate(async ([a, b]) => {
  const read = async data => { const i = new Image(); i.src = `data:image/png;base64,${data}`; await i.decode(); const c = document.createElement('canvas'); [c.width, c.height] = [160, 112];
    const x = c.getContext('2d'); x.imageSmoothingQuality = 'high'; x.drawImage(i, 0, 0, 160, 112); const d = x.getImageData(0, 0, 160, 112).data; return Array.from({ length: 160 * 112 }, (_, n) => 0.3 * d[4 * n] + 0.59 * d[4 * n + 1] + 0.11 * d[4 * n + 2]); };
  const [p, q] = [await read(a), await read(b)]; let sum = 0, count = 0;
  for (let y = 0; y < 112; y += 8) for (let x = 0; x < 160; x += 8) {
    let mp = 0, mq = 0, pp = 0, qq = 0, pq = 0;
    for (let j = 0; j < 8; j++) for (let i = 0; i < 8; i++) { const n = (y + j) * 160 + x + i; mp += p[n]; mq += q[n]; pp += p[n] ** 2; qq += q[n] ** 2; pq += p[n] * q[n]; }
    mp /= 64; mq /= 64; pp = pp / 64 - mp * mp; qq = qq / 64 - mq * mq; pq = pq / 64 - mp * mq;
    sum += ((2 * mp * mq + 40) * (2 * pq + 200)) / ((mp * mp + mq * mq + 40) * (pp + qq + 200)); count++; }
  return sum / count; }, [a.toString('base64'), b.toString('base64')]);
const limit = (promise, seconds, what) => Promise.race([promise, new Promise((_, no) => setTimeout(() => no(new Error(`${what} took over ${seconds} s`)), seconds * 1000))]);

const visit = async ({ kind, url }, index) => {
  const id = `${String(index).padStart(2, '0')}-${new URL(url).hostname.replace(/^www\./, '')}`, r = { kind, url, id, bad: [] }, place = `${out}/${id}`;
  const context = await browser.newContext({ viewport: view, locale: 'en-US' }), page = await context.newPage();
  const quiet = await browser.newContext({ viewport: view, javaScriptEnabled: false, offline: true });
  const flag = (bad, what) => { if (bad) r.bad.push(what); };
  try {
    const answer = await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 30000 });
    await page.waitForLoadState('load', { timeout: 12000 }).catch(() => {}); await page.waitForTimeout(2500);
    await page.waitForLoadState('domcontentloaded');   // some send the browser on first
    const title = await page.title(), start = (await page.evaluate(() => document.body?.innerText ?? '')).slice(0, 600);
    if ((answer?.status() ?? 0) >= 400 || /just a moment|are you (a )?(human|robot)|verify (that )?you|access (to this page )?(has been )?denied|captcha|unusual traffic|request (was )?blocked|pardon our interruption/i.test(`${title} ${start.length < 500 ? start : ''}`)) { r.away = `${answer?.status()} ${title}`.slice(0, 80); return r; }
    // Down the page once, as a reader does, so that it loads its pictures.
    await page.evaluate(async () => { for (let y = 0; y < Math.min(document.documentElement.scrollHeight, 12000); y += 700) { scrollTo({ top: y, behavior: 'instant' }); await new Promise(f => setTimeout(f, 120)); } scrollTo({ top: 0, behavior: 'instant' }); });
    await page.waitForTimeout(700);
    const problems = []; page.on('console', m => { if (m.text().includes('Gist:')) problems.push(m.text().slice(0, 200)); });
    // The browser's own drag, without a mouse: some pages catch the mouse.
    const got = await limit(page.evaluate(script => { const f = new Function(script); f(); const handle = document.documentElement.lastElementChild, data = new DataTransfer(), t = performance.now();
      handle.dispatchEvent(new DragEvent('dragstart', { dataTransfer: data, bubbles: true, cancelable: true })); return { json: data.getData('application/x-gist-page'), ms: Math.round(performance.now() - t), says: handle.textContent }; }, script), 40, 'the drag');
    r.ms = got.ms; r.says = got.says === 'Drag to Gist' ? undefined : got.says; r.problems = problems.length ? problems : undefined;
    r.lost = got.json ? await page.evaluate(kept => { const way = e => { const list = []; for (let up = e; up && list.length < 6; up = up.parentElement ?? up.getRootNode().host) list.push(`${up.localName}${up.id ? `#${up.id}` : ''}${up.getAttribute('class') ? `.${up.getAttribute('class').slice(0, 30)}` : ''}${up.getAttribute('aria-hidden') ? '[aria-hidden]' : ''}`); return list.join(' < '); }; const lost = [];
      const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      while (walk.nextNode() && lost.length < 4) { const t = walk.currentNode, e = t.parentElement, text = t.data.trim();
        if (text.length > 4 && !kept.includes(text) && e.checkVisibility({ visibilityProperty: true }) && !(globalThis.leftOut ?? []).some(l => l.contains(e)) && !e.closest('dialog, noscript, script, style')) {
          lost.push(`"${text.slice(0, 30)}" in ${way(e)}`); } }
      return lost; }, await plain(JSON.parse(got.json).original?.html ?? '')) : [];
    // Ads and what lay over the page aren't in the copy.
    await page.evaluate(() => { for (const e of [...(globalThis.leftOut ?? []), ...document.querySelectorAll('dialog'), document.documentElement.lastElementChild, ...[...document.querySelectorAll('iframe')].filter(f => !/youtube|vimeo/.test(f.src))]) e.style?.setProperty('display', 'none', 'important');
      for (const e of [document.documentElement, document.body]) e.style.setProperty('overflow', 'visible', 'important'); });
    await page.waitForTimeout(300);
    const real = await limit(page.evaluate(look), 20, 'looking'), top = await page.screenshot({ timeout: 20000 });
    await page.evaluate(() => scrollTo({ top: 1400, behavior: 'instant' })); await page.waitForTimeout(400); const below = await page.screenshot({ timeout: 20000 }); await page.evaluate(() => scrollTo({ top: 0, behavior: 'instant' }));
    if (!got.json) { r.bad.push('nothing saved'); return r; }
    r.mb = Math.round(got.json.length / 1e5) / 10;
    writeFileSync(`${place}.json`, got.json);
    const reader = JSON.parse(await new Promise((ok, no) => execFile(`${folder}/save`, [`${place}.json`, place], { maxBuffer: 1e8, timeout: 60000 }, (e, o, said) => e ? no(new Error(`saving: ${e.killed ? 'over 60 s' : `${e.signal ?? e.code} ${String(said).trim().slice(0, 300)}`}`)) : ok(o))));
    r.missed = reader.missed.length ? reader.missed : undefined; r.slow = reader.slow.length ? reader.slow : undefined;

    flag(!JSON.parse(got.json).original, 'no original look');
    if (JSON.parse(got.json).original) {
      const copy = await quiet.newPage(), outside = [];
      copy.on('request', q => { if (!/^(file|data|about):/.test(q.url())) outside.push(q.url()); });
      await copy.goto(`file://${place}/Original.html`, { waitUntil: 'load', timeout: 30000 }); await copy.waitForTimeout(400);
      const saved = await copy.evaluate(look), copyTop = await copy.screenshot({ timeout: 20000 });
      await copy.evaluate(() => scrollTo({ top: 1400, behavior: 'instant' })); await copy.waitForTimeout(200); const copyBelow = await copy.screenshot({ timeout: 20000 });
      r.words = share(words(real.text), words(saved.text)); r.images = real.images ? Math.min(1, saved.images / real.images) : 1; r.height = saved.height / real.height;
      r.top = await alike(top, copyTop); r.below = await alike(below, copyBelow); r.outside = outside.length;
      flag(outside.length, `asks for ${outside[0]?.slice(0, 80)}`); flag(r.words < 0.93, 'words missing'); flag(r.images < 0.85, `pictures ${saved.images} of ${real.images}`);
      flag(r.height < 0.8 || r.height > 1.25, 'another height'); flag(r.top < 0.8, 'top looks different'); flag(r.below < 0.7, 'below looks different');
      const has = new Set(saved.fonts.map(f => f.split(' ')[0])), gone = [...new Set(real.fonts.map(f => f.split(' ')[0]))].filter(f => !has.has(f));
      flag(gone.length, `fonts missing: ${gone.slice(0, 5).join(', ')}`);
      const have = new Set(words(saved.text)); r.without = r.words < 0.95 ? [...new Set(words(real.text))].filter(w => !have.has(w)).slice(0, 14) : undefined;
      writeFileSync(`${place}-real.png`, top); writeFileSync(`${place}-copy.png`, copyTop); writeFileSync(`${place}-real2.png`, below); writeFileSync(`${place}-copy2.png`, copyBelow);
    }
    const lines = new Set(reader.text.toLowerCase().split('\n').map(l => l.trim())), shown = reader.text.replace(/\s+/g, ' ').toLowerCase(), isKept = p => share(words(p), words(shown)) > 0.95 && shown.includes(p.replace(/\s+/g, ' ').trim().slice(0, 30).toLowerCase()), kept = real.paragraphs.filter(isKept).length;
    const gap = real.paragraphs.findIndex(p => !isKept(p)); r.gap = gap >= 0 ? `"${real.paragraphs[gap].slice(0, 40)}" in ${real.places[gap]}` : undefined;
    r.reader = real.paragraphs.length ? kept / real.paragraphs.length : null; r.readerWords = words(shown).length; r.kinds = reader.kinds; r.photos = `${reader.photos - reader.missing}/${reader.photos}`; r.pages = reader.pages || undefined;
    r.menu = real.menu.length > 5 ? real.menu.filter(m => lines.has(m.toLowerCase())).length / real.menu.length : null;
    flag(r.reader !== null && r.reader < 0.9 && real.paragraphs.length - kept > 2, `Reader lacks ${real.paragraphs.length - kept} of ${real.paragraphs.length} paragraphs`);
    flag(r.menu !== null && r.menu > 0.5, 'Reader has the menus'); flag(reader.photos + words(shown).length < 20 && real.text.length > 1500, 'Reader is empty'); flag(!reader.title, 'Reader has no title'); flag(reader.codeInARow > 8, 'Reader: code in pieces');
    flag(reader.photos > 3 && reader.missing / reader.photos > 0.2, `Reader: pictures not downloaded ${reader.missing} of ${reader.photos}`); flag(got.ms > 1500, 'slow to pick up');
  } catch (error) { r.bad.push(error.message.split('\n')[0].slice(0, 160)); } finally { await context.close().catch(() => {}); await quiet.close().catch(() => {}); }
  return r;
};
const results = [], queue = list.map((site, index) => [site, index * shards + shard]);
const say = r => { const n = v => (v === undefined || v === null ? '  –' : v.toFixed(2)); 
  console.log(r.away ? `away  ${r.kind.padEnd(10)} ${r.url.slice(0, 90)}  (${r.away})`
    : `${r.bad.length ? 'LOOK  ' : 'ok    '}${r.kind.padEnd(10)} words ${n(r.words)} pics ${n(r.images)} height ${n(r.height)} top ${n(r.top)} below ${n(r.below)} | reader ${n(r.reader)} menu ${n(r.menu)} ${String(r.readerWords ?? '–').padStart(6)} w ${r.photos ?? ''} | ${r.ms ?? '–'} ms ${r.mb ?? '–'} MB  ${r.url.slice(0, 90)}${r.bad.length ? `\n         ${r.bad.join('; ')}` : ''}${r.says ? `\n         says: ${r.says}` : ''}${r.lost?.length && r.words < 0.98 ? `\n         lost: ${r.lost.join(' ; ')}` : ''}${r.without ? `\n         without: ${r.without.join(' ')}` : ''}${r.gap && r.bad.length ? `\n         not in Reader: ${r.gap.replace(/\s+/g, ' ')}` : ''}${r.missed && r.bad.length ? `\n         missed: ${r.missed.slice(0, 6).join(' ')}` : ''}${r.slow ? `\n         slow: ${r.slow.slice(0, 4).join(' ')}` : ''}${r.problems ? `\n         ${r.problems.join('; ')}` : ''}`); };
await Promise.all([1, 2, 3].map(async () => { while (queue.length) { const [site, index] = queue.shift(); const r = await limit(visit(site, index), 260, 'all of it').catch(e => ({ ...site, id: String(index), bad: [e.message] })); results.push(r); say(r); } }));
writeFileSync(`${folder}/results-${shard}.json`, JSON.stringify(results));
const seen = results.filter(r => !r.away);
console.log(`\n${seen.filter(r => !r.bad.length).length} of ${seen.length} as they should be; ${results.length - seen.length} sites turned the server away`);
// Small pictures for whoever reads the log: the real page, then the copy (base64, as in tests/mouse.swift).
if (process.env.SHOTS) for (const r of seen.filter(r => r.top !== undefined && (process.env.SHOTS === 'all' || r.bad.length))) {
  const shots = ['real', 'copy', 'real2', 'copy2'].map(n => readFileSync(`${out}/${r.id}-${n}.png`).toString('base64'));
  const jpg = await judge.evaluate(async shots => { const c = document.createElement('canvas'); [c.width, c.height] = [1420, 250]; const x = c.getContext('2d'); x.fillStyle = '#f0f'; x.fillRect(0, 0, 1420, 250); x.imageSmoothingQuality = 'high';
    for (const [n, d] of shots.entries()) { const i = new Image(); i.src = `data:image/png;base64,${d}`; await i.decode(); x.drawImage(i, n * 355, 0, 350, 246); } return c.toDataURL('image/jpeg', 0.6).split(',')[1]; }, shots);
  console.log(`SHOT ${r.id}\n${jpg}\nENDSHOT`);
}
// What was dragged, for trying a page again elsewhere:  save page.json folder
if (process.env.DUMP) for (const r of seen.filter(r => r.bad.length && r.mb)) console.log(`DUMP ${r.id}\n${execFileSync('sh', ['-c', `gzip -9c '${out}/${r.id}.json' | base64 -w 0`], { maxBuffer: 1e8 })}\nENDDUMP`);
await browser.close(); process.exit(0);
