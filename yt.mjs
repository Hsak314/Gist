import { createRequire } from 'node:module'; import { readFileSync } from 'node:fs';
const { chromium } = createRequire(import.meta.url)('playwright'), script = readFileSync('extension/page.js','utf8');
const b = await chromium.launch({ channel: 'chrome' }), c = await b.newContext({ viewport: { width: 1280, height: 900 } });
await Promise.all(['watch?v=jNQXAC9IVRw','watch?v=aqz-KE-bpKQ','watch?v=dQw4w9WgXcQ','spa'].map(async u => {
  const p = await c.newPage();
  try {
  await p.goto('https://www.youtube.com/' + (u === 'spa' ? 'watch?v=aqz-KE-bpKQ' : u), { waitUntil: 'domcontentloaded' }); await p.waitForTimeout(6000);
  if (u === 'spa') { await p.locator('#related a[href*="/watch?v="], ytd-watch-next-secondary-results-renderer a[href*="/watch?v="]').first().click(); await p.waitForTimeout(6000); }
  await p.evaluate(script); await p.evaluate(() => { window.got = {}; const s = DataTransfer.prototype.setData; DataTransfer.prototype.setData = function (t, v) { window.got[t] = v; return s.call(this, t, v); }; });
  const box = await p.locator('html > div').last().boundingBox(); await p.mouse.move(box.x + 5, box.y + 20); await p.waitForTimeout(700); const at7 = await p.locator('ytd-comment-thread-renderer').count(); await p.waitForTimeout(1500); console.log('https: comments after 0.7 s', at7, 'after 2.2', await p.locator('ytd-comment-thread-renderer').count()); await p.mouse.down(); await p.mouse.move(600, 300, { steps: 5 }); await p.mouse.up();
  if (u.endsWith('XcQ')) await p.screenshot({ path: 'a.png' });
  if (u.endsWith('IVRw')) console.log('SHOT ' + (await (await c.request.get('https://i.ytimg.com/vi/jNQXAC9IVRw/hqdefault.jpg')).body()).toString('base64'));
  console.log('https: ' + u + ' ' + p.url() + '\nJSON ' + Buffer.from(await p.evaluate(() => window.got['application/x-gist-page'] ?? 'none')).toString('base64'));
  } catch (e) { console.log('https: ' + u + ' ' + e.message.split('\n')[0]); }
}));
await b.close();
