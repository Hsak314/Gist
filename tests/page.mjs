// The extension's handle on made-up websites: an article, comics of three kinds, a list of works. Works on Linux too:  node tests/page.mjs
// With addresses, says instead what it would take from those real pages:  node tests/page.mjs https://…
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(import.meta.url)('playwright');
const script = ['ask', 'look', 'page'].map(n => readFileSync(new URL(`../extension/${n}.js`, import.meta.url), 'utf8')).join('\n');
const { press, copies, want } = await import('./keys.mjs');
let failed = 0;
const check = (ok, what) => { console.log(`${ok ? 'ok    ' : 'FAIL  '}${what}`); if (!ok) failed++; };
const drag = async page => {   // a real drag; what the page put in it
  await page.evaluate(script);
  await page.evaluate(() => { window.got = null; addEventListener('dragend', () => {}, { once: true });
    const set = DataTransfer.prototype.setData; window.got = {}; DataTransfer.prototype.setData = function (t, v) { window.got[t] = v; return set.call(this, t, v); }; });
  const box = await page.locator('html > div').last().boundingBox();
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2); await page.mouse.down();
  await page.mouse.move(box.x - 40, box.y + 60, { steps: 5 }); await page.mouse.up();
  const got = await page.evaluate(() => window.got);
  return { ...got, page: got['application/x-gist-page'] && JSON.parse(got['application/x-gist-page']) };
};
const flat = nodes => nodes.flatMap(n => (typeof n === 'string' ? [n] : [n, ...flat(n.c ?? [])]));
const BLOCKS = /^(p|h\d|div|li|pre|figcaption|td)$/;
const read = nodes => nodes.map(n => (typeof n === 'string' ? n : BLOCKS.test(n.t) ? ` ${read(n.c ?? [])} ` : read(n.c ?? []))).join('');
const text = p => read(p.content).replace(/\s+/g, ' ').trim();
const kinds = (p, t) => flat(p.content).filter(n => n.t === t);

const browser = await chromium.launch(), context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
if (process.argv.length > 2) {
  for (const url of process.argv.slice(2)) {
    const page = await context.newPage();
    try {
      await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 30000 }); await page.waitForTimeout(3000);
      const started = Date.now(), { page: p } = await drag(page), t = p ? text(p) : '';
      console.log(`\n${url}\n  ${p ? `"${p.title}" · ${t.length} characters, ${p.media.length} media, ${kinds(p, 'gallery').map(g => `${g.items.length} miniatures (${g.direct ? 'direct' : 'pages'})`)} unread ${p.unread}, ${JSON.stringify(p).length >> 10} KB, ${Date.now() - started} ms` : 'ONLY THE LINK'}`);
      if (p) console.log(`  begins: ${t.slice(0, 160)}\n  ends: ${t.slice(-160)}\n  media: ${p.media.slice(0, 4).map(m => `${m.kind} ${m.url.slice(0, 110)} ${m.width}x${m.height}`).join('\n         ')}\n  gallery: ${JSON.stringify(kinds(p, 'gallery')[0]?.items.slice(0, 2) ?? null)}`);
    } catch (error) { console.log(`\n${url}\n  ${error.message.split('\n')[0]}`); }
    await page.close();
  }
  await browser.close(); process.exit(0);
}

const image = (w, h) => `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><rect width="100%" height="100%" fill="teal"/></svg>`;
const around = (title, body) => `<!doctype html><html lang=en><meta charset=utf-8><title>${title} | Site</title><meta property="og:site_name" content="The Site"><body>
  <header><nav><a href="/">Home</a><a href="/about">About us</a></nav></header>${body}<div class="cookie-banner">We use cookies.</div><footer>© The Site</footer>`;
const words = 'Many words follow here, and they say something about it. '.repeat(12);
const sites = {
  '/article': around('A walk', `<div class=page><main><article><h1>A walk</h1><p>First <b>bold</b> words, <a href="/other">another page</a>.</p><p>${words}</p>
    <div class="ad-slot">Buy this!</div><figure><img src="/i/800x500/small.jpg" srcset="/i/800x500/small.jpg 400w,/i/1600x1000/large.jpg 1600w" alt="A tree"><figcaption>The tree</figcaption></figure>
    <p style="display:none">Hidden words</p><ul><li>One</li><li>Two</li></ul><pre>a
  b</pre><img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" data-src="/i/900x600/late.jpg" width=900 height=600><video src="/film.mp4" poster="/i/400x300/still.jpg"></video>
    <iframe src="https://www.youtube.com/embed/abc123?x=1" title="A film"></iframe><img src="/i/20x20/icon.png"><script>1</script></article></main><aside>Most read</aside><section><h2>You may also like</h2><p>Read this as well</p></section><div class="related-posts"><p>Read this too</p></div></div>`),
  '/comic/chapter-3': around('Comic, chapter 3', `<div class=reader>${[1, 2, 3, 4, 5, 6].map(n => (n < 3 ? `<img src="/i/800x1200/p${n}.jpg">` : `<img class=lazy src="/i/1x1/blank.gif" data-src="/i/800x1200/p${n}.jpg">`)).join('')}</div><div class=others>${Array.from({ length: 20 }, (_, n) => `<a href="/work-${n}x"><img src="/i/500x500/other${n}.jpg"><span>Another comic</span></a>`).join('')}</div><div><a href="/comic/chapter-2">Previous</a><a href="/comic/chapter-4">Next</a></div>`),
  '/g/55/': around('Gallery', `<div id=info><h1>The whole comic</h1><p>By Ada</p></div><div class=thumbs>${Array.from({ length: 12 }, (_, i) => `<div class=thumb><a href="/g/55/${i + 1}/"><img data-src="/i/200x300/${i + 1}t.jpg" src="/i/200x300/x.jpg" width=200 height=300></a></div>`).join('')}</div>
    <div class="related">${[7, 8, 9, 10, 11].map(n => `<a href="/g/${n}/"><img src="/i/200x300/c${n}.jpg"></a>`).join('')}</div>`),
  '/photos': around('Photos', `<main><h1>Photos</h1><div>${[1, 2, 3, 4].map(n => `<a href="/i/3000x2000/big${n}.jpg"><img src="/i/300x200/${n}.jpg"></a>`).join('')}</div></main>`),
  '/s/aa/9-1': around('Codes', `<main>${[1, 2, 3, 4, 5].map(n => `<a href="/s/${'abcde'[n - 1]}${n}f/9-${n}"><div style="display:inline-block;width:100px;height:140px;background:url(/i/100x140/s${n}.jpg)"></div></a>`).join('')}</main>`),
  '/long/7/': around('Long comic', `<main><h1>Long</h1>${[1, 2, 3, 4, 5].map(n => `<a href="/v/7/${n}"><img src="/i/200x300/l${n}.jpg"></a>`).join('')}<div><b>1</b><a href="/long/7/?p=2">2</a><a href="/long/7/?p=3">3</a>…<a href="/long/7/?p=6">6</a><a href="/long/8/?p=2">Other</a></div></main>`),
  '/works': around('All comics', `<main><h1>All comics</h1>${[31, 77, 12, 90, 5].map(n => `<div><a href="/g/${n}/"><img src="/i/200x300/w${n}.jpg"></a><a href="/g/${n}/">Comic ${n}</a></div>`).join('')}</main>`),
  '/comic/': around('Chapters', `<main><h1>A comic</h1>${[1, 2, 3, 4, 5].map(n => `<div><a href="/comic/chapter-${n}"><img src="/i/200x120/ch${n}.jpg"><span>Chapter ${n}</span></a></div>`).join('')}</main>`),
  '/one-by-one': around('Reader', `<div id=reader>${[1, 2, 3, 4].map(n => `<div style="${n > 1 ? 'display:none' : ''}"><img src="/i/800x1200/r${n}.jpg"></div>`).join('')}</div>`),
  '/unloaded': around('Reader', `<div id=reader><img src="/i/800x1200/r1.jpg"><img style="width:800px;height:1200px"><img style="width:800px;height:1200px"></div>`),
};
await context.route('**/*', route => {
  const url = new URL(route.request().url()), picture = url.pathname.match(/^\/i\/(\d+)x(\d+)\//);
  if (picture) return route.fulfill({ contentType: 'image/svg+xml', body: image(picture[1], picture[2]) });
  return sites[url.pathname] ? route.fulfill({ contentType: 'text/html', body: sites[url.pathname] }) : route.abort();
});
const page = await context.newPage(), at = 'https://site.example';
const take = async path => { await page.goto(at + path); await page.waitForTimeout(150); return drag(page); };
const names = p => p.media.map(m => m.url.split('/').pop());

let got = await take('/article'), p = got.page;
check(got['text/uri-list'] === `${at}/article`, 'article: the link is still there');
check(p?.title === 'A walk' && p.site === 'The Site' && p.titleInside, 'article: title and site');
check(text(p).startsWith('A walk First bold words, another page. Many') && !/Home|cookies|Buy|Most read|Read this|also like|Hidden|©/.test(text(p)), 'article: its words, without menus, adverts, hidden parts and what else to read');
check(JSON.stringify(names(p)) === '["large.jpg","late.jpg","film.mp4"]', `article: the largest version of a picture, one not loaded yet, the video; no icon (${names(p)})`);
check(kinds(p, 'a').map(a => a.h).join(' ') === `${at}/other https://www.youtube.com/watch?v=abc123`, 'article: links stay links, a YouTube video becomes one');
check(kinds(p, 'li').length === 2 && kinds(p, 'strong').length === 1 && kinds(p, 'pre')[0].c[0] === 'a\n  b' && kinds(p, 'figcaption').length === 1, 'article: lists, bold words, code, captions');


// The keys, and then the copy that Gist makes
check((await copies(page))[0] === null, 'the keys: without them, copying is left alone');
await press(page, ['MetaLeft', 'MetaRight', 'AltLeft']);
check((await copies(page))[0] === null, 'the keys: three of them are not enough');
await press(page);
let copied = await copies(page), pages = copied.at(-1)?.['application/x-gist-page'];
check(copied[0]?.['application/x-gist-wait'] && copied[0]['text/plain'] === `${at}/article` && copied[0]['application/x-gist-title'] === 'A walk | Site', 'the keys: at once the link, and to wait');
check(pages && JSON.stringify({ ...JSON.parse(pages), original: 0 }) === JSON.stringify({ ...p, original: 0 }), 'the keys: then the page, the same as dragged');
check((await copies(page))[0] === null, 'the keys: once');
{ // What is kept for later: the page's source, and which parts of the two looks belong together
  const source = JSON.parse(copied.at(-1)['application/x-gist-raw'] ?? '{}')['Page source.txt'] ?? '', numbers = flat(p.content).map(n => n.k).filter(Boolean);
  check(source.includes('<h1') && !/<script(?![^>]*json)|type="password"|Drag to Gist/i.test(source), `the page's source comes along, without scripts (${source.length})`);
  check(numbers.length > 3 && new Set(numbers).size === numbers.length && numbers.every(n => p.original.html.includes(`data-gist="${n}"`)), `every part has the same number in both looks (${numbers.length}; not ${flat(p.content).filter(n => n.k && !p.original.html.includes(`data-gist="${n.k}"`)).map(n => n.t)})`);
}
await page.evaluate(() => getSelection().selectAllChildren(document.querySelector('h1'))); await press(page);
check((await copies(page))[0] === null, 'the keys: selected words are copied as always');
await page.evaluate(() => { getSelection().removeAllRanges(); const box = document.createElement('input'); box.value = 'words'; document.body.append(box); box.focus(); }); await press(page);
check((await copies(page))[0]?.['text/plain'] === `${at}/article`, 'the keys: in a box with nothing selected, the page');
await page.evaluate(() => document.querySelector('input').select()); await press(page);
check((await copies(page))[0] === null, 'the keys: words selected in a box are copied as always');

p = (await take('/comic/chapter-3')).page;
check(names(p).join() === 'p1.jpg,p2.jpg,p3.jpg,p4.jpg,p5.jpg,p6.jpg' && !p.unread, `chapter: all its pages in order, also those not loaded yet, and no other comics (${names(p)})`);
p = (await take('/g/55/')).page;
let g = kinds(p, 'gallery');
check(g.length === 1 && g[0].items.length === 12 && !g[0].direct && g[0].items[11].page === `${at}/g/55/12/` && g[0].items[11].small === `${at}/i/200x300/12t.jpg`, 'miniatures: each with its page, none of other comics');
check(p.title === 'The whole comic' && text(p).includes('By Ada') && !p.media.length, 'miniatures: title and facts');
g = kinds((await take('/photos')).page, 'gallery');
check(g[0]?.direct && g[0].items.length === 4 && g[0].items[0].page === `${at}/i/3000x2000/big1.jpg`, 'miniatures that lead straight to pictures');
g = kinds((await take('/s/aa/9-1')).page, 'gallery');
check(g[0]?.items.length === 5 && g[0].items[4].small === `${at}/i/100x140/s5.jpg`, 'miniatures drawn as backgrounds, on a site with a code per page');
g = kinds((await take('/long/7/')).page, 'gallery');
check(JSON.stringify(g[0]?.more) === JSON.stringify([1, 2, 3, 4, 5, 6].map(n => `${at}/long/7/?p=${n}`)), `miniatures on several pages: all those pages, also the ones not linked (${g[0]?.more})`);
g = kinds((await take('/long/7/?p=2')).page, 'gallery');
check(g[0]?.more.includes(`${at}/long/7/?p=1`) && !g[0].more.includes(`${at}/long/7/?p=2`), `miniatures on several pages, opened at the second: the first one too (${g[0]?.more})`);
p = (await take('/works')).page;
check(!kinds(p, 'gallery').length && p.media.length === 5 && kinds(p, 'a').some(a => a.h === `${at}/g/31/`), 'a list of works: pictures and links, not every work');
p = (await take('/comic/')).page;
check(!kinds(p, 'gallery').length && kinds(p, 'a').length === 5, 'a list of chapters: links, not every chapter');
p = (await take('/one-by-one')).page; check(names(p).length === 4, 'a reader that shows one page at a time: all of them');
p = (await take('/unloaded')).page;
check(p.unread === 2 && await page.getByText('2 pictures aren’t loaded').count() === 1, 'pictures the page hasn’t loaded: says so');

// YouTube: opened with one film, then gone on to another without loading a page
const film = (id, words) => `<title>(3) Film ${id} - YouTube</title><script>var ytInitialPlayerResponse = null;</script><script>var ytInitialPlayerResponse = ${JSON.stringify({ videoDetails: { videoId: id, title: `Film ${id}`, author: 'The Channel', lengthSeconds: '3725', viewCount: '1234567', shortDescription: words }, microformat: { playerMicroformatRenderer: { publishDate: '2026-12-01T00:00:00-08:00' } } })};var a = {};</script><h1>Film</h1><ytd-watch-metadata><ytd-video-owner-renderer><img src="/i/48x48/me.jpg"><ytd-channel-name><a href="/@channel">The Channel</a></ytd-channel-name><span id="owner-sub-count">5 subscribers</span></ytd-video-owner-renderer><span id="attributed-snippet-text">Cut off …</span></ytd-watch-metadata>${Array.from({ length: 25 }, (_, n) => `<ytd-comment-thread-renderer><a id="author-text"> @p${n} </a><span id="published-time-text">1 day ago</span><yt-attributed-string id="content-text">Nice <img alt="😀"> ${n}</yt-attributed-string><span id="vote-count-middle">${n}K</span></ytd-comment-thread-renderer>`).join('')}`;
await context.route('https://www.youtube.com/**', route => { const id = new URL(route.request().url()).searchParams.get('v');
  if (!id || id === 'three') return route.abort();
  return route.fulfill({ contentType: 'text/html; charset=utf-8', body: film(id, `First "line" {\nsee https://a.example/x?b=1.\n\n0:00 Start\n1:02:03 End of ${id}`) }); });
await page.goto('https://www.youtube.com/watch?v=one'); p = (await drag(page)).page;
check(p.title === 'Film one' && p.author === 'The Channel' && p.titleInside && p.published === Date.parse('2026-12-01T08:00:00Z'), 'YouTube: title, channel, date');
check(/1,234,567 views · [^·]*2026[^·]* · 1:02:05/.test(text(p)) && text(p).includes('First "line" {see https://a.example/x?b=1.') && text(p).includes('End of one') && !kinds(p, 'pre').length, 'YouTube: length, views, the whole description');
check(kinds(p, 'a').map(a => a.h.replace('https://www.youtube.com/watch?v=one', '-')).join(' ') === '- https://www.youtube.com/@channel - https://a.example/x?b=1 -&t=0s -&t=3723s', 'YouTube: links and times can be clicked');
check(p.content[0].c[0].t === 'media' && p.media[0].url.endsWith('/one/maxresdefault.jpg') && p.content[1].t === 'h1', 'YouTube: the miniature where the film was');
check(kinds(p, 'div').filter(d => d.s === 'person').length === 21 && /@p19 1 day ago Nice 😀 19 19K likes$/.test(text(p)), 'YouTube: up to 20 comments');
await page.goto('https://www.youtube.com/watch?v=one'); await page.evaluate(script);
const asked = page.waitForResponse(/watch\?v=two$/);
await page.evaluate(() => history.pushState({}, '', '/watch?v=two'));
let isAsked = false; asked.then(() => { isAsked = true; }, () => {});
for (let n = 0; n < 40 && !isAsked; n++) { await page.mouse.move(600, 300); await page.locator('html > div').last().hover(); await page.waitForTimeout(200); }   // a busy Mac misses one
await (await asked).finished(); await page.waitForTimeout(300);
await page.evaluate(() => { window.got = {}; const set = DataTransfer.prototype.setData; DataTransfer.prototype.setData = function (t, v) { window.got[t] = v; return set.call(this, t, v); }; });
await page.mouse.down(); await page.mouse.move(600, 300, { steps: 5 }); await page.mouse.up();
p = JSON.parse(await page.evaluate(() => window.got['application/x-gist-page']));
check(p.title === 'Film two' && text(p).includes('End of two'), 'YouTube: the film that is open, not the one it was opened with');
await page.setContent('<ytd-watch-metadata><h1>Three</h1><span id="attributed-snippet-text">About three, a film that is…</span></ytd-watch-metadata><ytd-structured-description-content-renderer><span id="attributed-snippet-text">About two, the film before this one, and more</span></ytd-structured-description-content-renderer><ytd-structured-description-content-renderer><span id="attributed-snippet-text">About three, a film that is long\n\nand has more</span></ytd-structured-description-content-renderer>');
await page.evaluate(() => history.pushState({}, '', '/watch?v=three')); p = (await drag(page)).page;
check(p.title === 'Three' && text(p).endsWith('About three, a film that is long and has more'), `YouTube without its data: the whole description, and of this film (${text(p)})`);
// Its own look
await context.route('https://look.example/**', route => { const at = new URL(route.request().url()).pathname;
  if (at === '/style.css') return route.fulfill({ contentType: 'text/css', body: 'h1 { color: rgb(1, 2, 3) }' });
  if (at !== '/') return route.fulfill({ contentType: 'image/svg+xml', body: image(300, 200) });
  return route.fulfill({ contentType: 'text/html; charset=utf-8', body: `<!doctype html><html class=dark onclick="alert(1)"><title>Look</title><link rel=stylesheet href=/style.css><style id=mine>h2 { color: red }</style><body style="background:url(/back.png)">
    <h1 onclick="alert(1)">Look &amp; feel</h1><script>1</script><noscript>No scripts</noscript><p hidden>Hidden</p><img src="/i.png" srcset="/i.png 1x, /i2.png 2x" onerror="alert(1)"><a href="javascript:alert(1)">bad</a><a href="/on">on</a>
    <svg><use href="/icons.svg#cat"></use></svg><x-box></x-box><input type=password value=secret><input value=typed><div class=ask style="position:fixed;inset:0;z-index:99">Subscribe!</div>
    <p>${words}</p></body><script>mine.sheet.insertRule('h3 { color: blue }'); const r = document.querySelector('x-box').attachShadow({ mode: 'open' }); r.innerHTML = '<style>b { color: green }</style><b>Inside</b>';</script>` }); });
await page.goto('https://look.example/'); p = (await drag(page)).page;
const look = { ...p.original, html: p.original.html.replace(/ data-gist="\d+"/g, '') };   // the numbers have a check of their own
check(look.sheets[0].url === 'https://look.example/style.css' && /h2[^]*h3|h3[^]*h2/.test(look.sheets[1].css), 'own look: its style sheets, also what scripts added');
check(!/script|alert|Hidden|Subscribe|secret|gist-handle/i.test(look.html + JSON.stringify([look.root, look.body])), `own look: nothing that runs, is hidden, lies over it, or is a password`);
check(look.html.includes('Look &amp; feel') && look.html.includes('value="typed"') && look.html.includes('<a href="https://look.example/on">') && look.html.includes('gist-use:0#cat;') && look.sprites[0] === 'https://look.example/icons.svg', 'own look: words, links, icons');
check(/<img[^>]*src="gist:\d" width="300" height="200">/.test(look.html) && look.files.includes('https://look.example/i2.png') && look.body.join().includes('url("gist:'), 'own look: the sharpest pictures, at the size shown');
check(look.html.includes('<x-box><template shadowrootmode="open"><style>gist-sheets:0</style>') && look.shadows[0][0].css.includes('green'), 'own look: parts with styles of their own');

// An email open in Gmail, marked up as there
await context.route('https://mail.google.com/**', route => route.fulfill({ contentType: 'text/html; charset=utf-8', body: `<!doctype html><title>Plums - me@example.com - Gmail</title><style>div { letter-spacing: 1px }</style><body>
  <div role=navigation>Inbox 7<button>Compose</button></div><div role=main style="display:none"><h2 class=hP>Another one</h2><div class=a3s>Hidden mail</div></div>
  <div role=main><div role=toolbar>Archive</div><h2 class=hP data-thread-perm-id=1>Plums on Friday</h2><div role=list><div role=listitem><span class=gD email=bob@example.com>Bob</span> folded words</div>
  <div role=listitem class=adn data-message-id=2><span class=gD email=ada@example.com>Ada</span><span class=g3 title="Jan 1, 2027, 10:00 AM">10:00</span>
  <div class="a3s aiL"><style>.m_1promo { color: rgb(9, 8, 7) }</style><div class=m_1promo><p>Hello <b>Bob</b>, the plums are ripe.</p><img src="https://site.example/i/600x300/plums.jpg" width=600 height=300></div><p>Ada</p></div>
  <span download_url="application/pdf:The%20plan.pdf:https://mail.google.com/mail/u/0?attid=1">PDF</span></div></div><button>Reply</button></div>` }));
await page.goto('https://mail.google.com/mail/u/0/#inbox/abc'); let letter = await drag(page); p = letter.page;
check(p.title === 'Plums on Friday' && p.site === 'Gmail' && p.author === 'Ada' && p.titleInside && p.url.endsWith('#inbox/abc') && p.published === Date.parse('Jan 1, 2027 10:00 AM'), `Gmail: the open email (${p.title}, ${p.author}, ${p.published})`);
check(/^Plums on Friday Ada ada@example.com Jan 1, 2027, 10:00 AM Hello Bob, the plums are ripe\. Ada Attachment: The plan\.pdf One message/.test(text(p)) && !/Inbox|Archive|Reply|Hidden|folded words/.test(text(p)) && names(p).join() === 'plums.jpg', `Gmail: its words, pictures and attachments, without the mailbox around them (${text(p)})`);
check(/Plums on Friday<\/h1>.*Ada<\/b>.*plums are ripe/s.test(p.original.html) && !/Inbox|Archive|Reply|Hidden mail/.test(p.original.html) && p.original.sheets.length === 2 && p.original.sheets[1].css.includes('m_1promo'), 'Gmail: the email’s own look, with its own styles only');
check(!/Inbox/.test(JSON.parse(letter['application/x-gist-raw'])['Page source.txt']), 'Gmail: what is kept besides has no other emails in it');

// What real sites did wrong once (tests/sites)
const show = async (address, body) => { await context.route(`${address}**`, route => route.fulfill(new URL(route.request().url()).pathname === '/' ? { contentType: 'text/html; charset=utf-8', body: `<!doctype html>${body}` } : { contentType: 'image/svg+xml', body: route.request().url().includes('/small') ? image(60, 60) : image(600, 400) }));
  await page.goto(address); return (await drag(page)).page; };
p = await show('https://sites.example/', `<title>Sites</title><style>:root { --all: italic 20px serif } .mine { font: var(--all); font-weight: 700 } [hidden].stays { display: block }</style>
  <div class="bar backdrop-blur" style="position:fixed;top:0"><nav>Top menu</nav></div><div class=stays hidden>Still here</div><input type=checkbox id=c><script>c.checked = true</script>
  <main aria-hidden=true data-v-1a2b data-light-theme=light><h1>Title</h1><p class=mine>${words}</p><div class=x_overlay><p>Named oddly. ${words}</p></div>
  <pre><span class=line>let <button>server</button> = 1</span>
<span class=line>run()</span></pre><button>Copy</button><p>${words}</p></main><table background="/back.png"><tr><td>x</table>`);
check(/data-v-1a2b/.test(p.original.html) && /data-light-theme="light"/.test(p.original.html), 'own look: marks that styles hang on');
check(p.original.html.includes('Top menu') && p.original.html.includes('Still here') && /<input[^>]*checked/.test(p.original.html) && /<table background="gist:/.test(p.original.html), 'own look: blurred menu bars, shown though hidden, ticked, old backgrounds');
check(/font-style: italic/.test(p.original.sheets[0].css) && !/: ;/.test(p.original.sheets[0].css) || p.original.sheets[0].css.includes('font: var(--all)'), 'own look: fonts set through variables');
check(text(p).includes('Named oddly') && text(p).includes('Title') && JSON.stringify(p.content).includes('let server = 1\\nrun()'), `a page marked hidden behind a question, and code with buttons in it (${JSON.stringify(p.content).slice(0, 300)})`);
p = await show('https://form.example/', `<title>Form</title><form><h1>In a form</h1><p>${words}</p><p>${words}</p></form><div id=slides>${[1, 2, 3, 4, 5].map(n => `<img src="/${n}.png" width=600 height=400 style="display:inline-block">`).join('')}</div><p>${words.repeat(12)}</p>`);
check(text(p).includes('In a form') && text(p).length > 200, 'a page in a form, with pictures to leaf through');

// A chapter with many comments below it, marked up as on Webtoon
const said = (name, words, likes) => `<li class="wcc_CommentItem__root"><div class="wcc_CommentItem__inside"><div class="wcc_CommentHeader__root"><span class="wcc_CommentHeader__name">${name}</span><time>Nov 07, 2014</time></div><div class="wcc_CommentBody__root"><p class="wcc_TextContent__content"><span class="wcc_CommentBody__badges">TOP</span><span>${words}</span></p></div><button>Replies 152</button><button class="wcc_CommentReaction__action"><span>${likes}</span></button><button class="wcc_CommentReaction__action"><span>335</span></button></div></li>`;
p = await show('https://toon.example/', `<title>Ep. 1</title><div class=episodes>${Array.from({ length: 450 }, (_, i) => `<img src="/small${i}.png" width=30 height=30>`).join('')}</div><div class=viewer><div id=_imageList>${[1, 2, 3, 4, 5].map(n => `<img src="/${n}.png" width=700 height=1000 style="display:block">`).join('')}</div></div><div>Share this series</div>
  <div class=comment_area><h2>COMMENTS</h2><span id=commentCount>8,147</span><div id=comment_module><ul>${said('Ada', 'A legend.<br>Second line', 72396)}${Array.from({ length: 30 }, (_, i) => said(`Bob ${i}`, words, 0)).join('')}</ul></div></div>`);
const talk = p.content.at(-1).c, ada = JSON.stringify(talk[1]);
check(p.media.length === 5 && !text(p).includes('Share this'), 'a chapter with more comments than pictures: its pictures, without what surrounds it');
check([1, 2, 3, 4, 5].every(n => p.original.files.includes(`https://toon.example/${n}.png`)) && p.original.files.length === 400, 'own look: with too many pictures, the largest ones');
check(talk[0].c[0] === '8,147 comments' && talk.length === 21 && ada.includes('"Ada"') && ada.includes('"A legend.",{"t":"br"},"Second line"') && ada.includes('72,396 likes') && !/TOP|Replies|335/.test(ada) && !p.content.some(n => n.s === 'person'), `and the first 20 comments, as people (${ada})`);

// More of them than are loaded: a button on Webtoon, pages on WordPress, scrolling on YouTube
const again = async count => { await want(page, count); return JSON.parse((await copies(page)).at(-1)['application/x-gist-page'] ?? '{}'); };
await page.evaluate(said => { const list = document.querySelector('#comment_module ul'), more = document.createElement('div'); more.className = 'wcc_CommentMore__root'; more.innerHTML = '<button>More</button>';
  more.firstChild.onclick = () => setTimeout(() => { for (let n = 0; n < 20; n++) list.insertAdjacentHTML('beforeend', said); }, 200); list.after(more); }, said('Cleo', 'Later', 1));
await press(page); await copies(page);
p = await again(60);
check(p.replies?.count === 60 && p.replies.all === 8147 && p.content.at(-1).c.length === 61, `Webtoon: 60 comments, with the button below them (${JSON.stringify(p.replies)})`);
p = await again(0);
check(p.replies?.count === 0 && p.media.length === 5 && !JSON.stringify(p.content).includes('comments') && !p.original.html.includes('A legend'), `Webtoon: no comments, if none are wanted (${JSON.stringify(p.replies)})`);

const post = n => `<li class="comment" id="comment-${n}"><b class=fn>Reader ${n}</b><time>May 1</time><div class="comment-content"><p>Comment number ${n}</p></div></li>`;
const blog = (from, to, links) => `<!doctype html><title>A walk</title><main><article><h1>A walk</h1><p>${words}</p><p>${words}</p></article></main><section id=comments><h2>Comments</h2><ol class="comment-list">${Array.from({ length: to - from + 1 }, (_, i) => post(from + i)).join('')}</ol>${links.map(n => `<a href="/walk/comment-page-${n}/#comments">${n}</a>`).join('')}</section>`;
await context.route('https://blog.example/**', route => { const n = Number(route.request().url().match(/comment-page-(\d)/)?.[1] ?? 1); return route.fulfill({ contentType: 'text/html', body: blog(n * 10 - 9, n * 10, [1, 2, 3].filter(o => o !== n)) }); });
await page.goto('https://blog.example/walk/'); await page.evaluate(script);
await press(page); p = JSON.parse((await copies(page)).at(-1)['application/x-gist-page'] ?? '{}');
check(p.replies?.count === 10 && text(p).includes('Comment number 10'), `an article on WordPress: the comments below it (${JSON.stringify(p.replies)})`);
p = await again(25);
check(p.replies?.count === 25 && text(p).includes('Comment number 25') && !text(p).includes('Comment number 26') && p.original?.html.includes('Comment number 25'), `WordPress: 25 comments, from its next pages (${JSON.stringify(p.replies)})`);
p = await again(0);
check(p.replies?.count === 0 && !text(p).includes('Comment number') && text(p).length > 100 && !p.original?.html.includes('Comment number'), `WordPress: no comments, if none are wanted (${JSON.stringify(p.replies)})`);
p = await again(4);
check(p.replies?.count === 4, `WordPress: and then some again (${JSON.stringify(p.replies)})`);

await page.goto('https://www.youtube.com/watch?v=one'); await page.evaluate(script);
await page.evaluate(() => { const all = document.createElement('ytd-comments'); all.id = 'comments'; all.style.display = 'block';
  const more = () => { for (let n = 0; n < 20; n++) { const one = document.createElement('ytd-comment-thread-renderer'); one.style.cssText = 'display: block; height: 90px'; one.innerHTML = `<a id=author-text>@reader</a><span id=published-time-text>1 day ago</span><div id=content-text>Words ${all.children.length + 1}</div>`; all.append(one); } };
  document.querySelectorAll('ytd-comments, ytd-comment-thread-renderer').forEach(e => e.remove()); document.body.append(all); more(); let busy = false;
  all.addEventListener('scroll', () => { if (!busy && all.scrollTop + all.clientHeight > all.scrollHeight - 50) { busy = true; setTimeout(() => { busy = false; more(); }, 200); } }); });
await press(page); await copies(page);
p = await again(50);
check(p.replies?.count === 50 && text(p).includes('Words 50') && !text(p).includes('Words 51'), `YouTube: 50 comments (${JSON.stringify(p.replies)})`);
check(await page.evaluate(() => document.querySelector('ytd-comments').style.cssText === 'display: block;'), 'YouTube: the page is as it was afterwards');
p = await again(0);
check(p.replies?.count === 0 && !text(p).includes('Words 1') && !p.original?.html.includes('Words 1'), `YouTube: no comments, if none are wanted (${JSON.stringify(p.replies)})`);

await browser.close();
console.log(failed ? `${failed} FAILED` : 'ALL PASS'); process.exit(failed ? 1 : 0);
