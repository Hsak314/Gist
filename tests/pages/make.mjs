// Made-up X and Reddit pages, shaped like the real ones:  node make.mjs <folder>
import { writeFileSync } from 'node:fs';
const out = process.argv[2];
const person = (name, handle) => ({ user_results: { result: { __typename: 'User', core: { name, screen_name: handle }, avatar: { image_url: 'https://pbs.twimg.com/profile_images/1/a_normal.jpg' } } } });
const tweet = (id, name, text, more = {}, legacy = {}) => ({ __typename: 'Tweet', rest_id: id, core: person(name, name.toLowerCase()), ...more,
  legacy: { full_text: text, created_at: 'Mon Dec 28 10:00:00 +0000 2026', favorite_count: 5, retweet_count: 0, reply_count: 0, entities: { urls: [], media: [] }, ...legacy } });
const media = [
  { type: 'photo', url: 'https://t.co/m', media_url_https: 'https://pbs.twimg.com/media/gist-test.jpg' },
  { type: 'video', url: 'https://t.co/m', media_url_https: 'https://pbs.twimg.com/v.jpg', video_info: { variants: [{ content_type: 'application/x-mpegURL', url: 'https://video.twimg.com/a.m3u8' },
    { content_type: 'video/mp4', bitrate: 256000, url: 'https://video.twimg.com/small.mp4' }, { content_type: 'video/mp4', bitrate: 2176000, url: 'https://video.twimg.com/gist-test.mp4' }] } }];
const main = tweet('1000', 'Ada', 'Cats &amp; dogs, see https://t.co/a https://t.co/m', { quoted_status_result: { result: { __typename: 'TweetWithVisibilityResults', tweet: tweet('900', 'Bob', 'The quoted one') } } },
  { favorite_count: 12345, retweet_count: 678, reply_count: 90, entities: { urls: [{ url: 'https://t.co/a', expanded_url: 'https://example.com/cats' }], media }, extended_entities: { media } });
const entry = t => ({ content: { itemContent: { tweet_results: { result: t } } } });
const replies = Array.from({ length: 25 }, (_, i) => tweet(String(2000 + i), `Reader${i + 1}`, `Reply number ${i + 1}`, {}, { in_reply_to_status_id_str: '1000' }));
writeFileSync(`${out}/TweetDetail.json`, JSON.stringify({ data: { threaded_conversation_with_injections_v2: { instructions: [{ entries: [entry(main), ...replies.slice(0, 3).map(entry), entry(tweet('5', 'Advert', 'Buy this')), ...replies.slice(3).map(entry)] }] } } }));
writeFileSync(`${out}/x.html`, `<!doctype html><meta charset=utf-8><title>X</title><body><article><a id=own href="/ada/status/1000"><time>Dec 28</time></a> <a id=other href="/ada">Ada</a></article>
<script>const x = new XMLHttpRequest(); x.open('GET', '/i/api/graphql/abc/TweetDetail'); x.onload = () => document.title = 'Ready'; x.send();</script>`);
// The same post when X's data can't be read: only what the page shows. Addresses of video files are all that is used from the data.
const button = (kind, label) => `<button data-testid="${kind}" aria-label="${label}"></button>`;
const box = (id, name, text, more = '', likes = '5 Likes. Like') => `<article data-testid="tweet"><div data-testid="Tweet-User-Avatar"><img src="https://pbs.twimg.com/profile_images/1/b_normal.jpg"></div>
  <div data-testid="User-Name"><a href="/${name.toLowerCase()}"><span>${name}</span></a><a href="/${name.toLowerCase()}"><span>@${name.toLowerCase()}</span></a><span>·</span><a href="/${name.toLowerCase()}/status/${id}"><time datetime="2026-12-28T10:00:00.000Z">Dec 28</time></a></div>
  <div data-testid="tweetText"><span>${text}</span></div>${more}${button('reply', '1,090 Replies. Reply')}${button('retweet', '678 reposts. Repost')}${button('like', likes)}</article>`;
writeFileSync(`${out}/TweetDetail-new.json`, JSON.stringify({ data: { posts: [{ films: ['https://video.twimg.com/amplify_video/77/vid/avc1/320x180/s.mp4?tag=1', 'https://video.twimg.com/amplify_video/77/vid/avc1/1280x720/l.mp4?tag=1'] }] } }));
writeFileSync(`${out}/x-new.html`, `<!doctype html><meta charset=utf-8><title>X</title><body>${box('999', 'Parent', 'What it answers')}
${box('1000', 'Ada', 'Cats <img alt="🐈" src="https://abs-0.twimg.com/cat.svg"> see <a href="https://t.co/a">https://example.com/ca<span>ts</span><span>…</span></a>', `<div data-testid="tweetPhoto"><img src="https://pbs.twimg.com/media/one?format=jpg&amp;name=small"></div>
  <video poster="https://pbs.twimg.com/amplify_video_thumb/77/img/p.jpg"></video><video poster="https://pbs.twimg.com/tweet_video_thumb/Gif1.jpg"></video>
  <div role="link"><div data-testid="User-Name"><span>Bob</span><span>@bob</span><span>·</span><time datetime="2026-12-27T10:00:00.000Z">Dec 27</time></div><div data-testid="tweetText">The quoted one</div><img src="https://pbs.twimg.com/media/two?format=png&amp;name=small"></div>`, '12,345 Likes. Like')}
<article data-testid="tweet"><div data-testid="tweetText">Buy this</div></article>
<div id=list></div><script>const x = new XMLHttpRequest(); x.open('GET', '/i/api/graphql/abc/TweetDetail'); x.onload = () => document.title = 'Ready'; x.send();
const all = ${JSON.stringify(Array.from({ length: 25 }, (_, i) => box(String(2000 + i), `Reader${i + 1}`, `Reply number ${i + 1}`)))};   // ten at a time, as X does while scrolling
window.show = n => { document.getElementById('list').innerHTML = all.slice(n, n + 10).join(''); }; if (!localStorage.few) show(0);   // few: a post with only five replies, from the start
window.few = () => { document.getElementById('list').innerHTML = all.slice(0, 5).join('') + '<div data-testid="cellInnerDiv"><h2>Discover more</h2></div>' + all.slice(10, 15).join(''); };
window.end = () => { document.getElementById('list').innerHTML = all.slice(13, 18).join(''); };</script>`);
// A post with 70 answers, twenty at a time as it scrolls down, and only those that are seen are in the page.
writeFileSync(`${out}/TweetDetail-many.json`, '{}');
writeFileSync(`${out}/x-many.html`, `<!doctype html><meta charset=utf-8><title>X</title><style>body { margin: 0 } article { height: 120px } [data-testid="cellInnerDiv"] { position: absolute; width: 100% }</style><body>
<main><div data-testid="primaryColumn" style="width: 600px"><div id=list style="position: relative"></div></div></main><script>
const all = ${JSON.stringify([box('1000', 'Ada', 'Many answers'), ...Array.from({ length: 70 }, (_, i) => box(String(2000 + i), `Reader${i + 1}`, `Reply number ${i + 1}`))])}; let have = 21, asked = false;
const draw = () => { const list = document.getElementById('list'), from = Math.max(0, Math.floor(scrollY / 130) - 2), to = Math.min(have, from + 14); list.style.minHeight = have * 130 + 'px';
  for (const row of [...list.children]) if (row.dataset.n < from || row.dataset.n >= to) row.remove();
  for (let n = from; n < to; n++) if (!list.querySelector('[data-n="' + n + '"]')) { const row = document.createElement('div'); row.dataset.testid = 'cellInnerDiv'; row.dataset.n = n; row.style.transform = 'translateY(' + n * 130 + 'px)'; row.innerHTML = all[n]; list.append(row); }
  if (to === have && have < all.length && !asked) { asked = true; setTimeout(() => { asked = false; have = Math.min(all.length, have + 20); draw(); }, 300); } };
addEventListener('scroll', draw); draw(); document.title = 'Ready';</script>`);
// X's site since late 2026, copied from the layout of a real page: no names on its parts, quoted posts are articles, adverts only known to React.
const num = 2079000000000000000n, late = i => String(num + BigInt(i));
const face = h => `<div data-post-avatar="true"><div></div></div><div><div><div data-anchor-to-hovered-child><div><a tabindex="-1" href="/${h}"><div><img alt="@${h}" src="https://pbs.twimg.com/profile_images/1/${h}_normal.jpg"></div></a></div>`;
const who = (name, h) => `<div><span><a href="/${h}"><div dir="auto">${name}</div></a><div><span role="button"><svg aria-label="Verified"></svg></span></div></span><span><a tabindex="-1" href="/${h}"><span dir="ltr">@${h}</span></a></span></div></div>`;
const act = (...labels) => `<div role="group">${labels.map(l => `<div data-engagement-action="x"><button aria-label="${l}"><span>9</span></button></div>`).join('')}</div>`;
const post3 = (id, name, text) => `<li><div><div><article role="none"><div>${face(name.toLowerCase())}${who(name, name.toLowerCase())}<span><a href="/${name.toLowerCase()}/status/${id}">9h</a></span></div></div><div dir="auto" lang="en"><span><span>${text}</span></span></div>
  <div>${act('3 Replies. Reply', '0 reposts. Repost', '7 Likes. Like')}<a href="/x/status/${id}/analytics" aria-label="1,207 views. View analytics">1.2K</a></div></div></article></div></div></li>`;
const long = 'A long post. ' + 'Many words follow here. '.repeat(20);
writeFileSync(`${out}/TweetDetail-late.json`, JSON.stringify({ data: { a: [{ t: { text: `${long}See https://t.co/real for the end &amp; more. https://t.co/pic` } }, { t: { text: `${long}See https://t.co/real for the end &amp; more. https://t.co/pic\n\nThe next post of the thread: https://t.co/pic2` } }, { url: 'https://t.co/real', expanded_url: 'https://example.com/real' }, { url: 'https://t.co/pic', expanded_url: 'https://x.com/ada_x/status/1/photo/1' }, { v: [{ url: 'https://video.twimg.com/amplify_video/88/vid/avc1/320x180/s.mp4?tag=1' }, { url: 'https://video.twimg.com/amplify_video/88/vid/avc1/1280x720/l.mp4?tag=1' }] }] } }));
writeFileSync(`${out}/x-late.html`, `<!doctype html><meta charset=utf-8><title>X</title><body><h2>To view keyboard shortcuts</h2><main><h2>Post</h2><div><ul>${post3(late(1), 'Parent', 'What it answers')}
<li><div><div><article id=main><div>${face('ada_x')}${who('Ada <img alt="🐈" src="https://abs-0.twimg.com/cat.svg">', 'ada_x')}</div></div><div dir="auto" lang="en"><span>${long.slice(0, 280)}</span></div>
<div><video src="blob:x"></video><img src="https://pbs.twimg.com/amplify_video_thumb/99/img/q.jpg"><img src="https://pbs.twimg.com/amplify_video_thumb/88/img/p.jpg"><img src="https://pbs.twimg.com/media/one?format=jpg&amp;name=small"></div>
<div><div role="link" tabindex="0" data-href="/bob/status/${late(2)}"><a aria-hidden="true" href="/bob/status/${late(2)}" tabindex="-1"></a><article><div><div><img alt="@bob" src="https://pbs.twimg.com/profile_images/1/bob_normal.jpg"><span><div dir="auto">Bob</div></span><span><span dir="ltr">@bob</span></span><span><span>9h</span></span></div>
<a href="https://help.x.com/en"><span>Made with AI</span></a><div dir="auto" lang="en"><span>The quoted one</span></div><img src="https://pbs.twimg.com/media/two?format=png&amp;name=small"></div></article></div></div>
<div><a aria-label="Last edited" href="/ada_x/status/${late(3)}/history">Last edited <time>5:59 · 29 Dec 2026</time></a><a href="/ada_x/status/${late(3)}/analytics">1,207 Views</a></div>
${act('1,090 Replies. Reply', '678 reposts. Repost', '12.3K Likes. Like', '1 Bookmark. Bookmark')}<div><textarea></textarea></div></article></div></div></li>
<li id=ad>${post3(late(4), 'Advert', 'Buy this').replace(/^<li>|<\/li>$/g, '')}</li>${Array.from({ length: 5 }, (_, i) => post3(late(10 + i), `Reader${i + 1}`, `Reply number ${i + 1}`)).join('')}
<li><h2>Discover more</h2></li>${post3(late(30), 'Other', 'Something else')}</ul></div></main><aside><h2>Relevant people</h2></aside>
<script>document.querySelector('#ad article').__reactFiber$a = { memoizedProps: {}, return: { memoizedProps: { timelineTweet: { promotedMetadata: { id: 1 } } }, return: null } };
for (const f of ['pl/Main_1.m3u8?variant_version=1&tag=21', 'pl/avc1/1280x720/v.m3u8', 'vid/avc1/0/0/1280x720/i.mp4', 'aud/mp4a/0/0/128000/i.mp4']) fetch('https://video.twimg.com/amplify_video/99/' + f).catch(() => {});
fetch('/graphql/abc/TweetDetail').then(r => r.text()).then(() => document.title = 'Ready');</script>`);
// X's data since late 2026, with the names a real answer had on 2026-12-31. 3009 isn't in it.
const user4 = (name, handle) => ({ user_results: { rest_id: '1', result: { __typename: 'User', core: { name, screen_name: handle }, avatar: { image_url: 'https://pbs.twimg.com/profile_images/1/a_normal.jpg' } } } });
const post4 = (id, name, text, likes, more = {}) => ({ __typename: 'Tweet', __isTweetResult: 'Tweet', rest_id: id, core: user4(name, name.toLowerCase()), counts: { bookmark_count: 1, favorite_count: likes, quote_count: 2, reply_count: 12, retweet_count: 5 },
  details: { created_at_ms: 1798452000000, display_text_range: [0, 20], full_text: text }, legacy: { lang: 'en', entities: { media: [], urls: [] } }, media_entities2: [], url_entities: [], ...more });
const photo4 = n => ({ __typename: 'ApiMediaEntity', expanded_url: 'https://x.com/ada_x/status/3000/photo/1', media_url_https: `https://pbs.twimg.com/media/a${n}.jpg`, original_info: { width: 800, height: 600 }, type: 'photo' });
writeFileSync(`${out}/TweetDetail-data.json`, JSON.stringify({ data: { tweet_result_by_rest_id: { rest_id: '3000', result: post4('3000', 'Ada_X', 'Three pictures &amp; https://t.co/a https://t.co/pic4', 45, { views: { count: '1207' },
  url_entities: [{ __typename: 'UrlsEntity', url: 'https://t.co/a', expanded_url: 'https://example.com/cats' }], quoted_tweet_results: { rest_id: '2999', result: post4('2999', 'Bob', 'The quoted one', 3) },
  media_entities2: [1, 2, 3].map(photo4).concat({ type: 'video', media_url_https: 'https://pbs.twimg.com/v4.jpg', video_info: { variants: [{ content_type: 'application/x-mpegURL', url: 'https://video.twimg.com/ext_tw_video/5/a.m3u8' }, { content_type: 'video/mp4', bitrate: 1, url: 'https://video.twimg.com/ext_tw_video/5/small.mp4' }, { content_type: 'video/mp4', bitrate: 9, url: 'https://video.twimg.com/ext_tw_video/5/big.mp4' }] } }) }) },
  entries: [post4('3001', 'Cy', 'First answer', 2, { reply_to_results: { rest_id: '3000' } }), post4('3002', 'Di', 'Second answer', 1, { reply_to_results: { rest_id: '3000' } }), post4('3003', 'Advert', 'Buy this', 1)] } }));
const act4 = (row, ...all) => `<div role="group" aria-label="${row}">${['reply', 'retweet', 'like'].map((n, i) => `<div data-engagement-action="${n}"><button aria-label="${n}"><span>${all[i]}</span></button></div>`).join('')}</div>`;
const box4 = (id, name, text, row) => `<li><div class="card"><article><div>${face(name.toLowerCase())}${who(name, name.toLowerCase())}</div></div><div dir="auto" lang="en"><span>${text}</span></div><a href="/${name.toLowerCase()}/status/${id}">9:00</a>${row}</article></div></li>`;
writeFileSync(`${out}/x-data.html`, `<!doctype html><meta charset=utf-8><title>X</title><style>.card { border: 1px solid red }</style><body class="light"><svg style="position:absolute" width=0 height=0><linearGradient id="warm"><stop stop-color="red"/></linearGradient><symbol id="heart" viewBox="0 0 9 9"><path fill="url(#warm)" d="M0 0h9v9z"/></symbol><symbol id="unused"><path d="M1 1"/></symbol></svg><div id=frame><nav>Menu</nav><main><h2>Post <svg><use href="#heart"></use></svg></h2><aside style="position:fixed;bottom:0">Continue to X</aside><ul>${box4('3000', 'Ada_X', 'Three pictures &amp; more<img src="https://pbs.twimg.com/media/a1?format=jpg&amp;name=small">', act4('', '', '', ''))}
<li><div onclick="x()"><div><textarea>Your words</textarea></div></div></li>${box4('3001', 'Cy', 'First answer', act4('', '', '', ''))}${box4('3009', 'Eve', 'Not in the data', act4('4 replies, 1,200 reposts, 88 likes', '', '1.2K', ''))}</ul></main><aside>Trending</aside></div>
<script>fetch('/graphql/abc/TweetDetail').then(r => r.text()).then(() => document.title = 'Ready');</script>`);
const comment = i => `<shreddit-comment author="reader${i}" score="${100 - i}" depth="0" created="2026-12-28T11:00:00.000000+0000" permalink="/r/aww/comments/abc12/comment/c${i}/"><div slot="comment"${i === 2 ? ' style="display:none"' : ''}><p>${i === 4 ? '' : `Comment ${i}`}</p></div>
  <shreddit-comment author="nested" score="1" depth="1"><div slot="comment"><p>Nested</p></div></shreddit-comment></shreddit-comment>`;
const packaged = JSON.stringify({ playbackMp4s: { permutations: [{ source: { url: 'https://packaged-media.redd.it/v/pb/m2-res_480p.mp4?m=1', dimensions: { width: 854, height: 480 } } }, { source: { url: 'https://packaged-media.redd.it/v/pb/m2-res_1080p.mp4?m=1', dimensions: { width: 1920, height: 1080 } } }] } });
writeFileSync(`${out}/reddit.html`, `<!doctype html><meta charset=utf-8><title>Ready</title><body>
<shreddit-post id="t3_abc12" permalink="/r/aww/comments/abc12/a_cat/" post-title="A cat" author="ada" score="4321" comment-count="77" subreddit-prefixed-name="r/aww" created-timestamp="2026-12-28T10:00:00.000000+0000" content-href="https://www.redgifs.com/watch/HappyCat">
<a slot="full-post-link" id=own href="/r/aww/comments/abc12/a_cat/">A cat</a><div slot="text-body"><p>Look at it.</p></div>
<gallery-carousel><img src="https://preview.redd.it/a-cat-v0-one.jpg?width=640&s=1"><img data-lazy-src="https://preview.redd.it/two.png?width=640"></gallery-carousel>
<div slot="post-media-container"><a href="/r/cats/comments/orig1/first/">Where it was first</a></div><shreddit-player poster="https://preview.redd.it/still.png?s=1" packaged-media-json='${packaged}'></shreddit-player><iframe src="https://www.redgifs.com/ifr/happycat"></iframe></shreddit-post>
${Array.from({ length: 23 }, (_, i) => comment(i + 1)).join('\n')}
<faceplate-partial src="/svc/shreddit/more-comments/aww/t3_abc12"><button>View more comments</button></faceplate-partial><script>{ let last = 23;
const all = ${JSON.stringify(Array.from({ length: 60 }, (_, i) => comment(i + 1)))}, button = document.querySelector('faceplate-partial button');
button.onclick = () => setTimeout(() => { const old = document.querySelector('faceplate-partial'), next = old.cloneNode(true); next.firstElementChild.onclick = button.onclick; old.insertAdjacentHTML('beforebegin', all.slice(last, last += 10).join('')); if (last < 60) old.replaceWith(next); else old.remove(); }, 200); }</script>`);
