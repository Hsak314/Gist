import { createRequire } from 'node:module'; const { chromium } = createRequire(import.meta.url)('playwright');
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
const ext = new URL('../extension', import.meta.url).pathname;
const c = await chromium.launchPersistentContext(mkdtempSync(tmpdir() + '/p'), { channel: 'chromium', headless: true, viewport: { width: 1200, height: 900 },
  args: [`--disable-extensions-except=${ext}`, `--load-extension=${ext}`] });
const shape = (v, d = 0) => v === null ? 'null' : Array.isArray(v) ? `[${v.length}${v.length && d < 9 ? ' ' + shape(v[0], d + 1) : ''}]` : typeof v === 'object' ? (d > 8 ? '{..}' : `{${Object.keys(v).map(k => `${k}:${shape(v[k], d + 1)}`).join(',')}}`) : typeof v;
for (const url of process.argv.slice(2)) {
  console.log('\n=====', url);
  const page = await c.newPage();
  page.on('console', m => /gist/i.test(m.text()) && console.log('console', m.text()));
  page.on('pageerror', e => console.log('pageerror', String(e).slice(0, 200)));
  page.on('response', async r => { if (/graphql/.test(r.url())) { const t = await r.text().catch(() => ''); console.log('graphql', r.status(), r.request().resourceType(), r.url().split('/graphql/')[1].split('?')[0], t.length);
    if (/Tweet/.test(r.url())) try { console.log('SHAPE', shape(JSON.parse(t)).slice(0, 6000)); } catch {} } });
  const a = await page.goto(url, { waitUntil: 'domcontentloaded' }).catch(e => console.log(String(e).slice(0, 200)));
  console.log('status', a?.status(), page.url()); await page.waitForTimeout(9000);
  console.log('title', await page.title(), '| handle', await page.getByText('Drag to Gist').count(), '| articles', await page.locator('article').count(), '| shreddit', await page.locator('shreddit-post').count(), await page.locator('shreddit-comment').count());
  console.log('body', (await page.evaluate(() => document.body?.innerText ?? '')).slice(0, 300).replace(/\n+/g, ' / '));
  console.log('patched', await page.evaluate(() => [XMLHttpRequest.prototype.open.toString().slice(0, 60), window.fetch.toString().slice(0, 60)]));
  console.log('PAYLOAD', await page.evaluate(() => { const h = [...document.documentElement.children].find(e => e.textContent === 'Drag to Gist'); if (!h) return 'no handle';
    const d = new DataTransfer(); h.dispatchEvent(new DragEvent('dragstart', { dataTransfer: d, bubbles: true })); return JSON.stringify([...d.types]) + ' ' + d.getData('application/x-gist-post').slice(0, 1500); }));
}
await c.close();
