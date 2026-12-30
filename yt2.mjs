import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright');
const b = await chromium.launch({ channel: 'chrome' }), c = await b.newContext({ viewport: { width: 1280, height: 900 } });
for (const u of ['watch?v=dQw4w9WgXcQ', 'watch?v=jNQXAC9IVRw']) {
  const p = await c.newPage(); await p.goto('https://www.youtube.com/' + u, { waitUntil: 'domcontentloaded' }); await p.waitForTimeout(5000);
  for (let i = 0; i < 5; i++) { await p.mouse.wheel(0, 700); await p.waitForTimeout(1200); }
  console.log('https: ' + u + '\n' + JSON.stringify(await p.evaluate(() => {
    const seen = q => [...document.querySelectorAll(q)].slice(0, 3).map(e => (e.innerText || '~' + e.textContent).trim().replace(/\s+/g, ' ').slice(0, 170));
    const o = {}; for (const q of ['ytd-watch-metadata h1', 'ytd-watch-metadata ytd-channel-name a', '#owner-sub-count', 'ytd-watch-metadata #description', '#attributed-snippet-text', '#plain-snippet-text', 'ytd-text-inline-expander #expanded', 'ytd-structured-description-content-renderer', 'ytd-watch-info-text', 'ytd-watch-info-text tp-yt-paper-tooltip', 'like-button-view-model', 'ytd-comments', 'ytd-comments-header-renderer #count', 'ytd-comment-thread-renderer', 'ytd-comment-thread-renderer #author-text', 'ytd-comment-thread-renderer #content-text', '#published-time-text', '#vote-count-middle', 'ytd-comment-view-model', 'ytd-watch-metadata ytd-video-owner-renderer']) o[q] = [document.querySelectorAll(q).length, ...seen(q)];
    const e = document.querySelector('ytd-comment-thread-renderer'); o.html = e?.querySelector('#main, #body')?.outerHTML.replace(/<svg.*?<\/svg>/gs, '').slice(0, 5000);
    o.own = document.querySelector('ytd-watch-metadata ytd-video-owner-renderer img')?.src; return o; }), null, 1));
  await p.close();
}
await b.close();
