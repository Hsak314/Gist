// The extension on made-up pages, in a browser. Works on Linux too. Needs Playwright:  node tests/extension.mjs
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
const { chromium } = createRequire(import.meta.url)('playwright');
const here = new URL('.', import.meta.url).pathname, made = mkdtempSync(`${tmpdir()}/gist-`);
execFileSync('node', [`${here}pages/make.mjs`, made]);
let failed = 0, changed = '';   // changed: which of X's sites, the ones whose data the extension can't read
const check = (ok, what) => { console.log(`${ok ? 'ok    ' : 'FAIL  '}${what}`); if (!ok) failed++; };
const browser = await chromium.launch(), context = await browser.newContext();
await context.addInitScript(['ask', 'look', 'post'].map(n => readFileSync(`${here}../extension/${n}.js`, 'utf8')).join('\n'));
await context.route('**/*', route => {
  const url = route.request().url(), file = url.includes('/graphql/') ? `TweetDetail${changed}.json` : changed && url.includes('x.com') ? `x${changed}.html` : url.includes('reddit.com') ? 'reddit.html' : 'x.html';
  if (route.request().resourceType() !== 'document' && !url.includes('/graphql/')) return route.abort();
  return route.fulfill({ contentType: file.endsWith('json') ? 'application/json' : 'text/html', body: readFileSync(`${made}/${file}`, 'utf8') });
});
const page = await context.newPage();
const drag = async selector => {   // a real drag; what the page put in it
  await page.evaluate(() => { window.got = null; addEventListener('dragstart', e => { window.got = Object.fromEntries([...e.dataTransfer.types].map(t => [t, e.dataTransfer.getData(t)])); }, { once: true }); });
  const box = await (typeof selector === 'string' ? page.locator(selector) : selector).boundingBox();
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2); await page.mouse.down();
  await page.mouse.move(box.x - 40, box.y + 60, { steps: 5 }); await page.mouse.up();
  const got = await page.evaluate(() => window.got) ?? {};
  return { ...got, post: got['application/x-gist-post'] && JSON.parse(got['application/x-gist-post']) };
};
const handle = () => page.getByText('Drag to Gist');
const { press, copies, want } = await import('./keys.mjs');

await page.goto('https://x.com/ada/status/1000'); await page.waitForFunction(() => document.title === 'Ready');
for (const [how, target] of [['link', '#own'], ['handle', handle()]]) {
  const got = await drag(target), p = got.post;
  check(got['text/uri-list'] === 'https://x.com/ada/status/1000', `X, ${how}: the link is still there`);
  check(p?.main.text === 'Cats & dogs, see https://example.com/cats' && p.main.author.handle === '@ada', `X, ${how}: text and author`);
  check(p?.main.likes === 12345 && p.reposts === 678 && p.replyCount === 90, `X, ${how}: likes, retweets, number of replies`);
  check(p?.replies.length === 20 && p.replies[3].text === 'Reply number 4', `X, ${how}: the first 20 replies, no advert`);
  check(JSON.stringify(p?.main.media.map(m => m.url)) === '["https://pbs.twimg.com/media/gist-test.jpg?name=orig","https://video.twimg.com/gist-test.mp4"]', `X, ${how}: photo in full size, best video`);
  check(p?.quote?.text === 'The quoted one', `X, ${how}: quoted post`);
}
check(!(await drag('#other')).post, 'X: a link to a profile stays a link');
await page.goto('https://x.com/home'); await page.waitForFunction(() => document.title === 'Ready');
check(await handle().count() === 0, 'X: no handle on the timeline');
check((await drag('#own')).post?.replies.length === 20, 'X: a post in the timeline works too');
await page.mouse.move(790, 590); await press(page);
let copied = (await copies(page)).at(-1);
check(!copied['application/x-gist-post'] && copied['text/plain'] === 'https://x.com/home', 'X, the keys: on a timeline, the link');
await page.locator('#own').hover(); await press(page);
copied = (await copies(page)).at(-1);
check(JSON.parse(copied['application/x-gist-post'] ?? '{}').replies?.length === 20 && copied['text/plain'] === 'https://x.com/ada/status/1000', 'X, the keys: on a timeline, the post under the pointer');
{ const kept = JSON.parse(JSON.parse(copied['application/x-gist-raw'] ?? '{}')['Post data.json'] ?? '{}');
  check(kept.data?.[0]?.rest_id === '1000' && kept.data.length > 20, `X: all its data is kept, with every answer the page had (${kept.data?.length})`); }
await page.evaluate(() => history.pushState({}, '', '/bob/status/7')); await handle().waitFor();
const unknown = await drag(handle());
check(!unknown.post && unknown['text/uri-list'] === 'https://x.com/bob/status/7', 'X: a post the page never loaded is just its link');

changed = '-new';
await page.goto('https://x.com/ada/status/1000'); await page.waitForFunction(() => document.title === 'Ready');
for (const n of [0, 10, 15]) { await page.evaluate(n => show(n), n); await page.waitForTimeout(700); }
const p2 = (await drag(handle())).post;
check(p2?.main.text === 'Cats 🐈 see https://example.com/cats' && p2.main.author.name === 'Ada' && p2.main.author.handle === '@ada' && p2.url === 'https://x.com/ada/status/1000', 'X with new data: text and author, from the page');
check(p2?.main.likes === 12345 && p2.reposts === 678 && p2.replyCount === 1090 && p2.main.created === Date.UTC(2026, 11, 28, 10), 'X with new data: date, likes, retweets, number of replies');
check(JSON.stringify(p2?.main.media.map(m => m.url)) === JSON.stringify(['https://pbs.twimg.com/media/one?format=jpg&name=orig', 'https://video.twimg.com/amplify_video/77/vid/avc1/1280x720/l.mp4?tag=1', 'https://video.twimg.com/tweet_video/Gif1.mp4']), 'X with new data: photo in full size, best video, GIF');
check(p2?.quote?.text === 'The quoted one' && p2.quote.author.handle === '@bob' && p2.quote.media.length === 1, 'X with new data: quoted post with its picture');
check(p2?.replies.length === 20 && p2.replies.every((r, i) => r.text === `Reply number ${i + 1}`), 'X with new data: the first 20 replies though they scrolled away; no advert, not the post it answers');
await page.evaluate(() => { localStorage.few = 1; });
await page.goto('https://x.com/ada/status/1000'); await page.waitForFunction(() => document.title === 'Ready');
for (const step of ['few', 'end']) { await page.evaluate(s => window[s](), step); await page.waitForTimeout(1500); }
const few = (await drag(handle())).post?.replies.map(r => r.text);
check(JSON.stringify(few) === JSON.stringify([1, 2, 3, 4, 5].map(n => `Reply number ${n}`)), `X with new data: posts under "Discover more" are not replies (${few?.join(', ') ?? 'no post'})`);
await page.evaluate(() => { delete localStorage.few; });
changed = '-late';
const id3 = '2079000000000000003';
await page.goto(`https://x.com/ada_x/status/${id3}`); await page.waitForFunction(() => document.title === 'Ready'); await page.waitForTimeout(600);
const p3 = (await drag(handle())).post;
check(p3?.main.author.name === 'Ada 🐈' && p3.main.author.handle === '@ada_x' && p3.main.author.picture === 'https://pbs.twimg.com/profile_images/1/ada_x_normal.jpg' && p3.url === `https://x.com/ada_x/status/${id3}`, 'X since late 2026: author, picture, address');
check(p3?.main.text.startsWith('A long post. Many') && p3.main.text.endsWith('here. See https://example.com/real for the end & more.') && !p3.main.text.includes('next post'), 'X since late 2026: a long post in full, without its hidden links or the next post of the thread');
await page.evaluate(() => { document.querySelector('#main [lang]').innerHTML = `<span>${'A long post. ' + 'Many words follow here. '.repeat(20)}See <a href="https://t.co/real">example.com/real</a> for the end &amp; more.</span>`; }); await page.waitForTimeout(700);
check((await drag(handle())).post?.main.text.endsWith('here. See example.com/real for the end & more.'), 'X since late 2026: a long post that the page shows in full stays as shown');
check(p3?.main.likes === 12300 && p3.reposts === 678 && p3.replyCount === 1090 && new Date(p3.main.created).getUTCFullYear() === 2026, 'X since late 2026: date, likes, retweets, number of replies');
check(JSON.stringify(p3?.main.media.map(m => m.url)) === JSON.stringify(['https://pbs.twimg.com/media/one?format=jpg&name=orig', 'https://video.twimg.com/amplify_video/99/pl/Main_1.m3u8?variant_version=1&tag=21', 'https://video.twimg.com/amplify_video/88/vid/avc1/1280x720/l.mp4?tag=1']), 'X since late 2026: photo in full size, best video, once; a stream by its index');
check(p3?.main.media[1].still === 'https://pbs.twimg.com/amplify_video_thumb/99/img/q.jpg', 'X since late 2026: a still picture of a video');
check(p3?.replies[0].replyCount === 3 && p3.replies[0].reposts === 0 && p3.replies[0].views === 1207 && p3.replies[0].url === 'https://x.com/reader1/status/2079000000000000010', 'X since late 2026: a reply has its own address, replies, retweets, views');
check(p3?.quote?.url === 'https://x.com/bob/status/2079000000000000002', 'X since late 2026: the address of the quoted post');
check(p3?.quote?.text === 'The quoted one' && p3.quote.author.name === 'Bob' && p3.quote.author.handle === '@bob' && p3.quote.created && p3.quote.media.length === 1, 'X since late 2026: quoted post with its picture');
check(p3?.original?.html.includes('Reply number 5') && !/Discover more|Something else/.test(p3.original.html), "X's own look: the replies, without what is under “Discover more”");
check(JSON.stringify(p3?.replies.map(r => r.text)) === JSON.stringify([1, 2, 3, 4, 5].map(i => `Reply number ${i}`)) && p3.replies[0].likes === 7 && p3.replies[0].author.handle === '@reader1', 'X since late 2026: the replies; no advert, no "Discover more"');
await page.evaluate(() => {   // videos that never played: one that React knows, one in the page's own script
  const add = (id, react) => { const v = document.createElement('div'), i = document.createElement('img'); i.src = `https://pbs.twimg.com/amplify_video_thumb/${id}/img/z.jpg`; v.append(i); document.querySelector('#main').append(v);
    if (react) v.__reactFiber$a = { memoizedProps: { children: [] }, return: { memoizedProps: { player: { media: { variants: [{ src: `https://video.twimg.com/amplify_video/${id}/vid/avc1/640x360/s.mp4?tag=9` }, { src: `https://video.twimg.com/amplify_video/${id}/vid/avc1/1920x1080/b.mp4?tag=9` }] } } }, return: null } }; };
  add('501', true); add('502', false);
  const s = document.createElement('script'); s.type = 'text/plain'; s.textContent = JSON.stringify({ a: 'https://video.twimg.com/ext_tw_video/502/pu/pl/m.m3u8?tag=1&v=2' }).replaceAll('/', '\\u002F').replace('&', '\\u0026'); document.body.append(s);
  const views = document.querySelector('#main a[href$="/analytics"]'); views.removeAttribute('aria-label'); views.innerHTML = '<span>21M</span><span>Views</span>';
});
const silent = (await drag(handle())).post;
check(silent?.main.media.some(m => m.url.endsWith('/501/vid/avc1/1920x1080/b.mp4?tag=9')), 'X since late 2026: a video that never played, from what draws it');
check(silent?.main.media.some(m => m.url === 'https://video.twimg.com/ext_tw_video/502/pu/pl/m.m3u8?tag=1&v=2'), 'X since late 2026: a video that never played, from the page itself');
check(silent?.main.views === 21e6, `X since late 2026: 21M views are 21 million (${silent?.main.views})`);
await page.evaluate(() => history.pushState({}, '', '/bob/status/7')); await handle().waitFor(); await drag(handle());
check(await page.getByText('Only the link').count() === 1, 'the handle says so when only the link came along');

changed = '-data';   // X's data since late 2026, and a page whose buttons don't say how many
await page.goto('https://x.com/ada_x/status/3000'); await page.waitForFunction(() => document.title === 'Ready'); await page.waitForTimeout(600);
const p4 = (await drag(handle())).post;
check(p4?.main.likes === 45 && p4.main.reposts === 7 && p4.reposts === 7 && p4.replyCount === 12 && p4.main.views === 1207 && p4.main.created === 1798452000000, `X's new data: likes, reposts with quotes, replies, views, date (${JSON.stringify([p4?.main.likes, p4?.reposts, p4?.replyCount, p4?.main.views])})`);
check(p4?.main.text === 'Three pictures & https://example.com/cats' && p4.main.media.length === 4 && p4.main.media[0].url === 'https://pbs.twimg.com/media/a1.jpg?name=orig' && p4.main.media[3].url === 'https://video.twimg.com/ext_tw_video/5/big.mp4', "X's new data: text, all pictures in full size, the best video");
check(p4?.quote?.text === 'The quoted one' && p4.quote.likes === 3, "X's new data: the quoted post");
check(p4?.replies.map(r => `${r.text} ${r.likes}`).join() === 'First answer 2,Second answer 1', "X's new data: its replies, and no other post");
const look = p4?.original;
check(look?.html.includes('Three pictures') && look.html.includes('First answer') && look.html.includes('gist:') && look.sheets.some(s => s.css?.includes('.card')) && look.body.some(([n]) => n === 'class'), "X's own look: the post, its replies and its styles");
check(look && !/Menu|Trending|Your words|Drag to Gist|Continue to X|<script|onclick/.test(look.html), "X's own look: no menus, suggestions, answer box, bar over it, or scripts");
check(look && /<symbol id="heart".*<linearGradient id="warm"/s.test(look.html) && !look.html.includes('id="unused"'), "X's own look: its icons and their colours, kept elsewhere in the page");
await page.evaluate(() => { document.querySelector('[data-engagement-action="like"] button').setAttribute('aria-label', 'Like'); document.querySelector('[data-engagement-action="like"] button').textContent = ''; });
await page.evaluate(() => history.pushState({}, '', '/eve/status/3009')); await page.waitForTimeout(700);
const p5 = (await drag(handle())).post;
check(p5?.main.likes === 88 && p5.reposts === 1200 && p5.replyCount === 4, `X without its data: the numbers beside the symbols, or on their row (${JSON.stringify([p5?.main.likes, p5?.reposts, p5?.replyCount])})`);
await page.evaluate(() => [...document.documentElement.children].find(e => e.textContent === 'Drag to Gist').remove()); await page.evaluate(() => document.body.append('x')); await page.waitForTimeout(700);
check(await handle().count() === 1, 'the handle comes back when X draws its page anew');

changed = '-many';   // more answers than the page has loaded
await page.goto('https://x.com/ada/status/1000'); await page.waitForFunction(() => document.title === 'Ready'); await page.waitForTimeout(600);
await press(page); copied = (await copies(page)).at(-1);
check(copied['application/x-gist-more'] === '1' && JSON.parse(copied['application/x-gist-post']).replies.length < 21, 'X: an open post says that there can be more answers');
await page.evaluate(() => scrollTo(0, 300));
await want(page, 50);
let asks = await copies(page), many = JSON.parse(asks.at(-1)['application/x-gist-post'] ?? '{}');
check(many.replies?.length === 50 && many.replies.every((r, i) => r.text === `Reply number ${i + 1}`), `X: 50 answers, in their order (${many.replies?.length})`);
check(asks.some(a => Number(a['application/x-gist-count']) > 10 && Number(a['application/x-gist-count']) < 50), 'X: how many are there so far is said meanwhile');
const drawn = [...(many.original?.html ?? '').matchAll(/Reply number (\d+)</g)].map(m => Number(m[1]));
check(drawn.length === 50 && drawn.every((n, i) => n === i + 1) && many.original.html.includes('Many answers'), `X's own look: the same 50, though X takes them out of the page again (${drawn.length})`);
const tall = [...many.original.html.matchAll(/translateY\((\d+)px\)/g)].map(m => Number(m[1]));
check(tall.length === 51 && tall.every((y, i) => i === 0 || y > tall[i - 1] + 100), "X's own look: each below the one before");
await page.waitForTimeout(300);
check(await page.evaluate(() => scrollY === 300 && [...document.querySelectorAll('#list > *')].every(e => e.style.transform === `translateY(${e.dataset.n * 130}px)`)), 'X: the page is as it was afterwards');
await want(page, 5); many = JSON.parse((await copies(page)).at(-1)['application/x-gist-post'] ?? '{}');
check(many.replies?.length === 5 && !many.original?.html.includes('Reply number 6<'), `X: fewer answers, in both looks (${many.replies?.length})`);
await want(page, 500); asks = await copies(page); many = JSON.parse(asks.at(-1)['application/x-gist-post'] ?? '{}');
check(many.replies?.length === 70, `X: all there are, if that's less (${many.replies?.length})`);
await want(page, 0); many = JSON.parse((await copies(page)).at(-1)['application/x-gist-post'] ?? '{}');
const height = Number(many.original?.html.match(/id="?list[^>]*min-height:\s*(\d+)px/)?.[1] ?? 0);
check(many.replies?.length === 0 && many.main?.text === 'Many answers' && many.original?.html.includes('Many answers') && !many.original.html.includes('Reply number') && height < 400, `X: none, if that's what is wanted, in both looks (${many.replies?.length}, ${height} high)`);
check(await page.evaluate(() => parseInt(document.getElementById('list').style.minHeight) > 2000), 'X: and the page is as it was');
await want(page, 3); many = JSON.parse((await copies(page)).at(-1)['application/x-gist-post'] ?? '{}');
check(many.replies?.length === 3, `X: and then some again (${many.replies?.length})`);

// A post opened from a profile: for a moment its address is there already, and the profile's other posts still are too.
changed = '-many';
for (const [said, real] of [['0 Replies. Reply', []], ['1 Reply. Reply', ['An answer']], ['', ['An answer']]]) {
  await page.goto('https://x.com/ada'); await page.waitForFunction(() => document.title === 'Ready'); await page.waitForTimeout(600);
  const draw = posts => page.evaluate(([posts, said]) => {
    const one = all[1], main = document.querySelector('[data-testid="primaryColumn"]');
    main.innerHTML = '<div>' + posts.map(([id, text]) => '<div data-testid="cellInnerDiv" style="position: static">' + one.replaceAll('/status/2000', '/status/' + id).replace('Reply number 1', text).replace('1,090 Replies. Reply', said) + '</div>').join('') + '</div>';
  }, [posts, said]);
  await page.evaluate(() => removeEventListener('scroll', draw));
  await draw([['9000', 'Pinned'], ['5000', 'The one'], ['8000', 'Newer, put below it'], ['4000', 'Older'], ['3000', 'Oldest']]);
  await page.mouse.click(5, 5);
  await page.evaluate(() => history.pushState({}, '', '/ada/status/5000')); await page.evaluate(() => document.body.append('x')); await page.waitForTimeout(700);
  await draw([['5000', 'The one'], ...real.map(text => ['7000', text])]); await page.waitForTimeout(700);
  await press(page); const post = JSON.parse((await copies(page)).at(-1)['application/x-gist-post'] ?? '{}');
  check(post.main?.text === 'The one' && JSON.stringify(post.replies?.map(r => r.text)) === JSON.stringify(real), `X, opened from a profile, "${said}": its answers and no other posts (${post.replies?.map(r => r.text)})`);
}

await page.goto('https://www.reddit.com/r/aww/comments/abc12/a_cat/');
await press(page);
copied = (await copies(page)).at(-1);
await want(page, 40); many = JSON.parse((await copies(page)).at(-1)['application/x-gist-post'] ?? '{}');
check(copied['application/x-gist-more'] === '1' && many.replies?.length === 40 && many.replies[39].text === 'Comment 41', `Reddit: 40 comments, with the button below them (${many.replies?.length}, ${many.replies?.at(-1)?.text})`);
await want(page, 0); many = JSON.parse((await copies(page)).at(-1)['application/x-gist-post'] ?? '{}');
check(many.replies?.length === 0 && many.title === 'A cat', `Reddit: no comments, if none are wanted (${many.replies?.length})`);
await page.goto('https://www.reddit.com/r/aww/comments/abc12/a_cat/');
check(JSON.parse(copied['application/x-gist-post'] ?? '{}').title === 'A cat' && copied['text/plain'] === 'https://www.reddit.com/r/aww/comments/abc12/a_cat/', 'Reddit, the keys: the open post');
check(JSON.parse(copied['application/x-gist-raw'] ?? '{}')['Post source.txt']?.includes('shreddit-comment'), 'Reddit: the source of the post and its comments is kept');
for (const [how, target] of [['link', '#own'], ['handle', handle()]]) {
  const p = (await drag(target)).post;
  check(p?.title === 'A cat' && p.place === 'r/aww' && p.main.text === 'Look at it.' && p.main.author.name === 'u/ada', `Reddit, ${how}: title, place, text, author`);
  check(p?.main.likes === 4321 && p.replyCount === 77, `Reddit, ${how}: votes, number of comments`);
  check(p?.replies.length === 20 && p.replies[1].text === 'Comment 2' && p.replies[1].likes === 98 && p.replies[1].url === 'https://www.reddit.com/r/aww/comments/abc12/comment/c2/', `Reddit, ${how}: the first 20 comments, a folded-up one too, with their addresses`);
  check(p?.replies[3].text === 'Comment 5', `Reddit, ${how}: no comments without words`);
  check(p?.quote?.url === 'https://www.reddit.com/r/cats/comments/orig1/first/' && p.quote.author.name === 'r/cats' && p.quote.text === 'Where it was first', `Reddit, ${how}: the post it passes on`);
  check(JSON.stringify(p?.main.media.map(m => m.url)) === JSON.stringify(['https://i.redd.it/one.jpg', 'https://i.redd.it/two.png', 'https://packaged-media.redd.it/v/pb/m2-res_1080p.mp4?m=1', 'https://www.redgifs.com/watch/happycat']),
    `Reddit, ${how}: gallery, best video, Redgifs once`);
}
await browser.close();
console.log(failed ? `${failed} FAILED` : 'ALL PASS'); process.exit(failed ? 1 : 0);
