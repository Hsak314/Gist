import { createRequire } from 'node:module'; const { chromium } = createRequire(import.meta.url)('playwright');
const b = await chromium.launch({ channel: 'chrome' }), p = await (await b.newContext({ viewport: { width: 1280, height: 560 } })).newPage();
await p.goto('https://www.youtube.com/watch?v=jNQXAC9IVRw', { waitUntil: 'domcontentloaded' }); await p.waitForTimeout(6000);
console.log('https: at ' + p.url().slice(0, 60), await p.evaluate(() => { const c = document.querySelector('ytd-comments'), r = c?.getBoundingClientRect(); return JSON.stringify({ threads: document.querySelectorAll('ytd-comment-thread-renderer').length, n: document.querySelectorAll('ytd-comments').length, hidden: c?.hidden, r, cont: document.querySelectorAll('ytd-comments ytd-continuation-item-renderer').length, html: c?.outerHTML.replace(/<!--.*?-->/gs, '').slice(0, 10) }); }));
const count = () => p.locator('ytd-comment-thread-renderer').count();
const how = {
  fixed: () => p.evaluate(async () => { const c = document.querySelector('ytd-comments'); const w = c.getAttribute('style'); c.style.cssText = 'position:fixed;top:0;left:0;width:400px;height:600px;opacity:0;pointer-events:none;z-index:-1'; await new Promise(r => setTimeout(r, 800)); c.setAttribute('style', w ?? ''); }),
  blink: () => p.evaluate(async () => { const y = scrollY, c = document.querySelector('ytd-comments'); scrollTo(0, y + c.getBoundingClientRect().top - 200); for (let i = 0; i < 4; i++) await new Promise(requestAnimationFrame); scrollTo(0, y); }),
  look: () => p.evaluate(async () => { const y = scrollY, c = document.querySelector('ytd-comments'); scrollTo(0, y + c.getBoundingClientRect().top - 200); await new Promise(r => setTimeout(r, 600)); scrollTo(0, y); }),
};
for (const [name, go] of Object.entries(how)) { await go(); await p.waitForTimeout(2000); console.log('https: ' + name, await count()); if (await count()) break; }
await b.close();
