// Puts the post you drag into the drag itself, next to its link. Runs in the page, so it sees what you see, signed in as you are.
// It sends nothing anywhere and asks the site for nothing: it reads what the page has already loaded, and only a drag takes it along.
// When Gist's panel wants more answers, it scrolls the page down, and the page loads them itself.
// Read by Sources/Post.swift. Anything missing means Gist gets the plain link.
(() => {
  const TYPE = 'application/x-gist-post';
  const onX = /(^|\.)(x|twitter)\.com$/.test(location.hostname);
  const number = v => { const n = Number(v); return v === null || v === undefined || v === '' || !Number.isFinite(n) ? null : n; };

  // ---- X: the page asks for posts as JSON; remember what it got ----
  const seen = new Map();   // id -> post as X describes it, in the order X ranked them
  const targets = new Map();   // X's short links -> where they go
  // Since late 2026 X's data has other names. The same post with the names it had before.
  const asBefore = post => {
    if (typeof post.details?.full_text !== 'string') return post;
    const { details, counts = {} } = post, media = post.media_entities2 ?? post.media_entities ?? [];
    return { ...post, legacy: { ...post.legacy, full_text: details.full_text, created_at: details.created_at_ms, favorite_count: counts.favorite_count, reply_count: counts.reply_count,
      retweet_count: counts.retweet_count === undefined ? undefined : counts.retweet_count + (counts.quote_count ?? 0),   // as X shows it
      in_reply_to_status_id_str: post.reply_to_results?.rest_id, entities: { urls: post.url_entities ?? [], media }, extended_entities: { media } } };
  };
  const remember = value => {
    if (!value || typeof value !== 'object') return;
    if (typeof value.expanded_url === 'string' && /^https:\/\/t\.co\//.test(value.url)) targets.set(value.url, value.expanded_url);
    if (value.rest_id && typeof (value.details ?? value.legacy)?.full_text === 'string') {
      seen.delete(value.rest_id);
      seen.set(value.rest_id, asBefore(value));
      if (seen.size > 3000) seen.delete(seen.keys().next().value);
    }
    for (const inner of Object.values(value)) remember(inner);
  };
  const films = new Map();   // a video's own number -> its files; found by their address, whatever the rest looks like
  const filmID = url => url.match(/\/(?:amplify_video|ext_tw_video|tweet_video)(?:_thumb)?\/([\w-]+)/)?.[1];
  // Not the first bytes of a stream, which are an .mp4 too; of a stream only its index, from which Gist gets the pieces.
  const isFilm = url => /\.mp4(\?|$)/.test(url) ? !/\/\d+\/\d+\/\d+x\d+\/|\/aud\//.test(url) : /\/pl\/[^/]+\.m3u8/.test(url);
  const addFilm = url => { const id = filmID(url); if (id && isFilm(url)) films.set(id, (films.get(id) ?? new Set()).add(url)); };
  const addFilms = text => {   // addresses are written in several ways: https:\/\/, https:\u002F\u002F
    for (const [url] of text.replace(/\\u002f/gi, '/').replaceAll('\\/', '/').replaceAll('\\u0026', '&').matchAll(/https:\/\/video\.twimg\.com\/[^"'<>\\\s]+?\.(?:mp4|m3u8)[^"'<>\\\s]*/g)) addFilm(url);
  };
  // A video that hasn't played: the page knows its files all the same, in the notes of React, which draws it, or in its own scripts.
  const lookForFilm = (element, id) => {
    let left = 20000;
    const been = new Set(), look = (value, depth) => {
      if (typeof value === 'string') { if (value.includes('video.twimg.com')) addFilms(value); return; }
      if (!value || typeof value !== 'object' || depth > 9 || left-- < 0 || been.has(value) || value instanceof Node || value === window) return;
      been.add(value);
      let parts = [];
      try { parts = value instanceof Map || value instanceof Set ? [...value.values()] : Object.keys(value).filter(k => !/^(return|child|sibling|alternate|stateNode|_owner)$/.test(k)).map(k => value[k]); } catch { /* not for reading */ }
      for (const part of parts) look(part, depth + 1);
    };
    for (let e = element, up = 0; e && up < 6; e = e.parentElement, up++) {
      const key = Object.keys(e).find(k => k.startsWith('__reactFiber$'));
      if (!key) continue;
      for (let part = e[key], n = 0; part && n < 40 && !films.has(id); part = part.return, n++) { look(part.memoizedProps, 0); look(part.memoizedState, 0); }
      break;
    }
    if (!films.has(id)) for (const { name } of performance.getEntriesByType('resource')) if (name.includes(id)) addFilm(name);
    if (!films.has(id)) for (const script of document.scripts) if (script.textContent.includes(id)) addFilms(script.textContent);
    if (!films.has(id)) console.warn(`Gist: no file known for the video ${id}.`, { looked: 20000 - left, react: been.size > 0, posts: seen.size, videos: films.size });
  };
  const isData = url => /\/graphql\/|\/i\/api\/|^https:\/\/api\.(x|twitter)\.com\//.test(String(url));
  const longTexts = new Set();   // the page cuts long posts short; the data has them whole
  const read = text => {
    for (const [, raw] of text.matchAll(/"((?:[^"\\]|\\.){200,})"/g)) try { longTexts.add(JSON.parse(`"${raw}"`)); } catch { /* not text */ }
    if (longTexts.size > 2000) longTexts.clear();
    addFilms(text);
    try { remember(JSON.parse(text)); } catch { /* not a post */ }
  };
  if (onX) {
    // The player asks for its files by itself; the browser keeps a list of what a page asked for.
    new PerformanceObserver(list => { for (const { name } of list.getEntries()) if (name.startsWith('https://video.twimg.com/')) addFilm(name); })
      .observe({ type: 'resource', buffered: true });
    const { open } = XMLHttpRequest.prototype;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) {
      if (isData(url)) this.addEventListener('load', () => {
        if (this.responseType === '' || this.responseType === 'text') read(this.responseText);
        else if (this.responseType === 'json') read(JSON.stringify(this.response) ?? '');
        else if (this.responseType === 'arraybuffer') read(new TextDecoder().decode(this.response));
        else if (this.responseType === 'blob') this.response?.text().then(read, () => {});
      });
      return open.call(this, method, url, ...rest);
    };
    const { fetch } = window;
    window.fetch = function (...args) {
      const answer = fetch.apply(this, args);
      if (isData(args[0]?.url ?? args[0])) answer.then(r => r.clone().text()).then(read, () => {});
      return answer;
    };
  }

  const plain = text => text.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
  // The data's texts have short links, also for the post's own pictures and the post it quotes. The page never shows those.
  const withLinks = text => {
    const own = /\/status\/\d+(\/(photo|video)\/\d+)?\/?$/;
    let rest = text.trimEnd();
    for (let last; (last = rest.match(/\s*(https:\/\/t\.co\/\w+)$/)) && (!targets.has(last[1]) || own.test(targets.get(last[1])));) rest = rest.slice(0, last.index);
    return rest.replace(/https:\/\/t\.co\/\w+/g, link => targets.get(link) ?? link);
  };
  const xMedia = post => (post.legacy.extended_entities?.media ?? post.legacy.entities?.media ?? []).map(m => {
    const films = (m.video_info?.variants ?? []).filter(v => v.content_type === 'video/mp4').sort((a, b) => (b.bitrate ?? 0) - (a.bitrate ?? 0));
    return films.length ? { kind: 'video', url: films[0].url, still: m.media_url_https } : { kind: 'photo', url: `${m.media_url_https}?name=orig` };
  });
  const xAddress = (who, id) => (id ? `https://x.com/${who || 'i'}/status/${id}` : null);
  const xEntry = post => {
    const user = post.core?.user_results?.result, long = post.note_tweet?.note_tweet_results?.result;
    let text = long?.text ?? post.legacy.full_text;
    for (const u of [...(long?.entity_set?.urls ?? []), ...(post.legacy.entities?.urls ?? [])]) if (u.expanded_url) targets.set(u.url, u.expanded_url);
    for (const m of post.legacy.entities?.media ?? []) if (m.url) text = text.replaceAll(m.url, '');
    return {
      author: { name: user?.core?.name ?? user?.legacy?.name ?? '', handle: `@${user?.core?.screen_name ?? user?.legacy?.screen_name ?? ''}`,
                picture: user?.avatar?.image_url ?? user?.legacy?.profile_image_url_https ?? null },
      text: withLinks(plain(text)).trim(), created: number(post.legacy.created_at) ?? (Date.parse(post.legacy.created_at) || null), likes: number(post.legacy.favorite_count), media: xMedia(post),
      reposts: number(post.legacy.retweet_count), replyCount: number(post.legacy.reply_count), views: number(post.views?.count),
      url: xAddress(user?.core?.screen_name ?? user?.legacy?.screen_name, post.rest_id),
    };
  };
  const xData = id => {
    const post = seen.get(id);
    if (!post) return null;
    const quoted = post[Object.keys(post).find(k => /^quoted_.*results?$/.test(k) && post[k]?.result)]?.result, quote = quoted && asBefore(quoted.tweet ?? quoted);
    const replies = [...seen.values()].filter(p => p.legacy.in_reply_to_status_id_str === id).slice(0, gistWants);
    const main = xEntry(post);
    return { site: 'x', url: `https://x.com/${main.author.handle.slice(1) || 'i'}/status/${id}`, main, reposts: number(post.legacy.retweet_count),
             replyCount: number(post.legacy.reply_count), quote: quote?.legacy?.full_text !== undefined ? xEntry(quote) : null, replies: replies.map(xEntry) };
  };

  // X changes its data now and then. What it shows on the page is the second source, for whatever the first doesn't give.
  // X takes posts out of the page again when they scroll away, so they are noted as they appear.
  // When a post is opened from a profile, the address changes first, and for a moment the profile is still there: what follows the post on it
  // isn't an answer. So each is noted with the page on which it was first seen, and a click notes them before it changes anything.
  const firstOn = new WeakMap();   // article -> the open post at that time
  const see = () => { const on = pageID() ?? null; for (const a of document.querySelectorAll('article')) if (!firstOn.has(a)) firstOn.set(a, on); };
  const shown = new Map();   // id -> { entry, reposts, replyCount, quote, on: the open post at the time, below: a reply to it, beyond: after the replies }
  const words = element => {   // the text; X shows emoji as pictures
    if (!element) return '';
    let text = '';
    for (const node of element.childNodes) {
      if (node.nodeType === Node.TEXT_NODE) text += node.data;
      else if (node.nodeName === 'IMG') text += node.alt;
      else if (node.nodeName === 'BR') text += '\n';
      else text += node.nodeName === 'A' ? words(node).replace(/…$/, '') : words(node);
    }
    return text;
  };
  let thorough = false;   // only for a drag
  const film = video => {
    const id = filmID(video.poster ?? ''), size = url => { const [, w, h] = url.match(/\/(\d+)x(\d+)\//) ?? [0, 0, 0]; return w * h; };
    if (!id) return null;
    if (/tweet_video_thumb/.test(video.poster)) return `https://video.twimg.com/tweet_video/${id}.mp4`;
    if (thorough && !films.has(id)) lookForFilm(video.element ?? video, id);
    return [...films.get(id) ?? []].sort((a, b) => size(b) - size(a))[0] ?? `https://video.twimg.com/${id}`;   // Gist then says how to get it
  };
  // X's site has two shapes: the older one names its parts (data-testid), the one since late 2026 doesn't.
  // There a quoted post is an article of its own, in a box that acts as a link.
  const QUOTE = '[role="link"][data-href*="/status/"]', STATUS = /^\/[^/]+\/status\/(\d+)/;
  const quoteOf = article => article.querySelector(QUOTE) ?? [...article.querySelectorAll('[role="link"]')].find(b => b.querySelector('[data-testid="User-Name"]')) ?? null;
  const statusID = box => {   // of the link on its date
    const quote = quoteOf(box);
    return [...box.querySelectorAll('a[href*="/status/"]')].filter(a => !quote?.contains(a)).map(a => a.pathname.match(STATUS)?.[1]).find(Boolean);
  };
  const dateOf = id => id && Number(id) > 1e12 ? Number(BigInt(id) >> 22n) + 1288834974657 : null;   // X's numbers contain the moment
  // The page's own text, unless it is cut short; then the data's, the shortest that goes on from there: the data also has texts that
  // run on into the next post of a thread. Compared without links, which look different in the two.
  const whole = (element, text) => {
    const links = [...element?.querySelectorAll('a[href^="https://t.co/"]') ?? []];
    const bare = t => t.replace(/https?:\/\/\S+/g, '').replace(/[\s…]+/g, '');
    const start = bare(text).slice(0, 80), known = bare(links.reduce((t, a) => t.replace(words(a), ''), text)).length;
    if (text.length < 230 || text.length > 350) return text;   // X cuts at about 280
    const same = [...longTexts].map(plain).filter(t => bare(t).startsWith(start) && bare(t).length > known - 3).sort((a, b) => a.length - b.length)[0];
    return same && bare(same).length > known + 3 ? withLinks(same) : text;
  };
  const shownEntry = (box, id, inside = () => true) => {
    const all = selector => [...box.querySelectorAll(selector)].filter(inside), one = selector => all(selector)[0];
    const textBox = one('[data-testid="tweetText"], [dir="auto"][lang]');
    const old = words(one('[data-testid="User-Name"]')).match(/^([^]*)@(\w{1,15})(?:·[^]*)?$/);
    const at = all('[dir="ltr"]').find(e => /^@\w{1,15}$/.test(e.textContent.trim()));
    const name = old?.[1] ?? words(all('[dir="auto"]:not([lang])').find(e => at && e.compareDocumentPosition(at) & Node.DOCUMENT_POSITION_FOLLOWING));
    const handle = old ? `@${old[2]}` : at?.textContent.trim() ?? '';
    const images = all('img').filter(i => i.src).map(i => Object.assign(new URL(i.src), { element: i })).filter(u => u.hostname === 'pbs.twimg.com');
    const photos = images.filter(u => u.pathname.startsWith('/media/')), stills = images.filter(u => /_video_thumb\//.test(u.pathname)).map(u => ({ poster: u.href, element: u.element }));
    const clips = new Map();   // file -> its still picture
    for (const v of [...all('video'), ...stills]) { const file = film(v); if (file && !clips.has(file)) clips.set(file, v.poster); }
    for (const u of photos) u.searchParams.set('name', 'orig');
    return {
      author: { name: name.trim(), handle, picture: images.find(u => u.pathname.startsWith('/profile_images/'))?.href ?? null },
      text: whole(textBox, words(textBox).trim()), created: dateOf(id) ?? (Date.parse(one('time[datetime]')?.dateTime) || null), likes: null, url: xAddress(handle.slice(1), id),
      media: [...[...new Set(photos.map(String))].map(url => ({ kind: 'photo', url })),
              ...[...clips].map(([url, still]) => ({ kind: 'video', url, still }))],
    };
  };
  const count = label => {
    const [, digits, times] = label.match(/^\s*(\d[\d.,\s\u00a0\u202f’']*)([KMB](?![a-z]))?/) ?? [];
    if (!digits) return null;
    return times ? Math.round(parseFloat(digits.replace(',', '.')) * { K: 1e3, M: 1e6, B: 1e9 }[times]) : Number(digits.replace(/\D/g, ''));
  };
  // Replies, reposts and likes are the first three buttons under a post. Their labels have the numbers: "1,234 Likes. Like".
  const amount = (article, index, ...names) => {
    const quote = quoteOf(article), actions = [...article.querySelectorAll('[data-engagement-action]')].filter(e => !quote?.contains(e));
    const button = names.map(n => article.querySelector(`[data-testid="${n}"]`)).find(Boolean) ?? actions[index]?.querySelector('button') ?? actions[index];
    // Or only the number beside the symbol, or the words on the whole row: "12 replies, 3 reposts, 45 likes, 1,207 views".
    const row = [...article.querySelectorAll('[role="group"][aria-label]')].find(e => !quote?.contains(e))?.getAttribute('aria-label') ?? '';
    const said = row.match(new RegExp(`(\\d[\\d.,]*) (?:${['repl(?:y|ies)', 'reposts?', 'likes?'][index]})`, 'i'))?.[1];
    return count(button?.getAttribute('aria-label') ?? '') ?? count(button?.textContent ?? '') ?? count(said ?? '');
  };
  const isAdvert = article => {   // only the page's own notes on the post say so in every language
    try {
      const key = Object.keys(article).find(k => k.startsWith('__reactFiber$'));
      for (let part = article[key], n = 0; part && n < 60; part = part.return, n++) {
        const notes = part.memoizedProps;
        if (notes?.timelineTweet) return Boolean(notes.timelineTweet.promotedMetadata);
        if (notes?.promotion) return true;
      }
    } catch { /* no notes */ }
    return false;
  };
  const headingAfter = (list, main) => [...list.querySelectorAll('h2, h3, [role="heading"]')].find(h => !h.closest('article')
    && (list !== document || h.closest('[data-testid="cellInnerDiv"]')) && h.textContent.trim() && (!main || after(main, h)));
  const after = (a, b) => Boolean(a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING);
  const note = () => {
    const on = pageID();
    see();
    const articles = [...document.querySelectorAll('article')].filter(a => !a.parentElement.closest('article') && !isAdvert(a)).map(a => [statusID(a), a]).filter(([id]) => id);
    const top = articles.findIndex(([id]) => id === on);
    // Under the replies comes a heading ("Discover more") with posts that aren't replies.
    const list = (articles[top] ?? articles[0])?.[1].closest('ul') ?? document;
    const heading = headingAfter(list, articles[top]?.[1]);
    let beyond = false;
    articles.forEach(([id, article], index) => {
      try {
        const known = shown.get(id);
        beyond ||= Boolean(heading && after(heading, article)) || Boolean(known?.on === on && known.beyond);
        const quote = quoteOf(article), entry = shownEntry(article, id, e => !quote?.contains(e));
        if (!entry.author.handle || !(entry.text || entry.media.length || quote)) return;   // not a post as we know it
        entry.likes = amount(article, 2, 'like', 'unlike');
        entry.reposts = amount(article, 1, 'retweet', 'unretweet');
        entry.replyCount = amount(article, 0, 'reply');
        const views = [...article.querySelectorAll('a[href$="/analytics"]')].find(a => !quote?.contains(a));
        entry.views = views ? count(views.getAttribute('aria-label') ?? '') ?? count(views.textContent) : null;
        shown.set(id, { entry, reposts: entry.reposts, replyCount: entry.replyCount,
                        quote: quote ? shownEntry(quote, quote.dataset.href?.match(STATUS)?.[1]) : null, on, beyond, below: index > top && !beyond && firstOn.get(article) === (on ?? null) });
      } catch (error) { console.warn('Gist: a post on this page looks unfamiliar.', error); }
    });
  };
  if (onX) {
    let waiting;
    const soon = () => { waiting ??= setTimeout(() => { waiting = null; note(); if (pageID() && !handle.isConnected) place(); }, 400); };   // X draws its page anew and takes the handle out
    for (const type of ['pointerdown', 'keydown']) window.addEventListener(type, see, true);
    document.addEventListener('DOMContentLoaded', () => { new MutationObserver(soon).observe(document.body, { childList: true, subtree: true }); soon(); });
  }
  // The posts on the page that answer it. None is older than it (X's numbers rise), and there are none if X counts none.
  const below = id => {
    const counts = [number(seen.get(id)?.legacy.reply_count), shown.get(id)?.replyCount].filter(n => Number.isFinite(n));
    if (counts.length && counts.every(n => n === 0)) return [];
    return [...shown].filter(([other, p]) => other !== id && p.on === id && p.below && BigInt(other) > BigInt(id));
  };
  const xPost = id => {
    let post = null;
    try { post = xData(id); if (post && !(post.main.author.handle.length > 1 && (post.main.text || post.main.media.length || post.quote))) post = null; } catch (error) { console.warn('Gist: X describes posts in a new way.', error); }
    thorough = true;
    try { note(); } finally { thorough = false; }
    const page = shown.get(id);
    if (!page) return post;
    if (post) {   // what one doesn't say, the other may
      const both = (data, shown) => { for (const key of ['likes', 'reposts', 'replyCount', 'views']) data[key] ??= shown[key]; };
      both(post.main, page.entry); both(post, page);
      for (const reply of post.replies) { const on = shown.get(reply.url?.match(/\d+$/)?.[0]); if (on) both(reply, on.entry); }
      if (!post.main.media.length) post.main.media = page.entry.media;
      if (!post.main.text) post.main.text = page.entry.text;
      post.quote ??= page.quote;
    }
    post ??= { site: 'x', url: `https://x.com/${page.entry.author.handle.slice(1) || 'i'}/status/${id}`, main: page.entry, reposts: page.reposts,
               replyCount: page.replyCount, quote: page.quote, replies: [] };
    if (!post.replies.length) post.replies = below(id).slice(0, gistWants).map(([, p]) => p.entry);
    return post;
  };

  // ---- Reddit: the page itself carries it ----
  const attribute = (element, name) => element.getAttribute(name);
  const picture = src => {   // the original behind a preview
    const url = new URL(src, location.href), name = url.pathname.split('/').pop().replace(/^.*-v0-/, '');
    if (url.hostname === 'preview.redd.it') return `https://i.redd.it/${name}`;
    return /^(i|external-preview)\.redd\.it$/.test(url.hostname) ? url.href : null;
  };
  const pictures = (element, selector) => [...(element?.querySelectorAll(selector) ?? [])]
    .map(i => i.getAttribute('src') || i.getAttribute('data-lazy-src')).filter(Boolean).map(picture).filter(Boolean);
  const redditMedia = post => {
    const target = attribute(post, 'content-href') ?? '', films = [], still = post.querySelector('shreddit-player[poster], shreddit-player-2[poster]')?.getAttribute('poster') ?? null;
    for (const player of post.querySelectorAll('[packaged-media-json]')) {
      try {
        const sizes = JSON.parse(attribute(player, 'packaged-media-json')).playbackMp4s.permutations.map(p => p.source);
        films.push(sizes.sort((a, b) => b.dimensions.height - a.dimensions.height)[0].url);
      } catch { /* another kind of player */ }
    }
    if (!films.length && /^https:\/\/v\.redd\.it\//.test(target)) films.push(target);   // Gist then says it couldn't get it
    for (const [, id] of `${target} ${post.outerHTML}`.matchAll(/redgifs\.com\/(?:watch|ifr)\/([a-z0-9]+)/gi)) films.push(`https://www.redgifs.com/watch/${id.toLowerCase()}`);
    const photos = pictures(post, 'gallery-carousel img, [slot="text-body"] img');
    if (/^https:\/\/i\.redd\.it\//.test(target)) photos.unshift(target);
    return [...new Set(photos)].map(url => ({ kind: 'photo', url })).concat([...new Set(films)].map(url => ({ kind: 'video', url, still })));
  };
  const address = path => (path ? new URL(path, 'https://www.reddit.com').href : null);
  const written = part => ((part?.innerText.trim() || part?.textContent) ?? '').trim();   // folded-up comments have no innerText
  // A post that passes on another one, from another subreddit, links to it.
  const redditSource = (post, id) => {
    const path = [attribute(post, 'content-href'), ...[...post.querySelectorAll('a[href*="/comments/"]')].filter(a => !a.closest('[slot="text-body"]')).map(a => a.href)]
      .filter(Boolean).map(h => new URL(h, location.href)).filter(u => /(^|\.)reddit\.com$/.test(u.hostname)).map(u => u.pathname).find(p => linkID(p) && linkID(p) !== id);
    if (!path) return null;
    const title = [...post.querySelectorAll(`a[href*="/comments/${linkID(path)}"]`)].map(a => a.textContent.trim()).sort((a, b) => b.length - a.length)[0] ?? '';
    return { author: { name: path.split('/').slice(1, 3).join('/'), handle: '', picture: null }, text: title, created: null, likes: null, media: [], url: address(path) };
  };
  const redditEntry = (element, slot, created, media) => ({
    author: { name: `u/${attribute(element, 'author') ?? '[deleted]'}`, handle: '', picture: null },
    text: written(element.querySelector(`[slot="${slot}"]`)), url: address(attribute(element, 'permalink')),
    created: Date.parse(attribute(element, created)) || null, likes: number(attribute(element, 'score')), media,
  });
  const redditPost = id => {
    const post = document.getElementById(`t3_${id}`) ?? document.querySelector(`shreddit-post[permalink*="/comments/${id}/"]`);
    if (!post?.hasAttribute('post-title')) return null;
    const open = pageID() === id;
    const comments = open ? [...document.querySelectorAll('shreddit-comment[depth="0"]')].slice(0, 3 * gistWants) : [];
    return { site: 'reddit', url: new URL(attribute(post, 'permalink'), 'https://www.reddit.com').href, title: attribute(post, 'post-title'),
             place: attribute(post, 'subreddit-prefixed-name'), main: redditEntry(post, 'text-body', 'created-timestamp', redditMedia(post)),
             reposts: null, replyCount: number(attribute(post, 'comment-count')), quote: redditSource(post, id),
             replies: comments.map(c => redditEntry(c, 'comment', 'created', pictures(c.querySelector('[slot="comment"]'), 'img').map(url => ({ kind: 'photo', url })))).filter(c => c.text || c.media.length).slice(0, gistWants) };
  };

  // ---- More answers ----
  const pause = ms => new Promise(next => setTimeout(next, ms));
  const jump = (box, top) => box.scrollTo({ top, behavior: 'instant' });
  const scrollerOf = e => { for (let b = e?.parentElement; b && b !== document.body; b = b.parentElement) if (b.scrollHeight > b.clientHeight + 10 && /auto|scroll/.test(getComputedStyle(b).overflowY)) return b; return document.scrollingElement; };
  const tops = () => [...document.querySelectorAll('article')].filter(a => !a.parentElement.closest('article')).map(a => [statusID(a), a]).filter(([id]) => id);
  const answersTo = id => {   // as xPost chooses them
    const known = seen.has(id) ? [...seen.values()].filter(p => p.legacy.in_reply_to_status_id_str === id).map(p => p.rest_id) : [];
    return known.length ? known : below(id).map(([other]) => other);
  };
  // For its own look: copies of the rows that X takes out of the page again.
  const rows = new Map();
  const listOf = id => {   // what has the post's answers below each other in it
    const all = tops(), [a, b] = all.slice(all.findIndex(([one]) => one === id) + 1).map(([, article]) => article);
    for (let list = b && a.parentElement; list; list = list.parentElement) if (list.contains(b)) return list;
    return null;
  };
  const keepRows = id => {
    const list = listOf(id);
    if (!list) return;
    for (const row of list.children) for (const article of row.querySelectorAll('article')) {
      const one = statusID(article);
      if (one && one !== id && !article.parentElement.closest('article') && !rows.has(one)) rows.set(one, row.cloneNode(true));
    }
  };
  const moreOnX = async (id, count, going, tell) => {
    rows.clear();
    if (!count) return;
    const main = tops().find(([one]) => one === id)?.[1], box = scrollerOf(main), was = box.scrollTop, high = Math.max(300, Math.min(box.clientHeight, innerHeight));
    const start = main ? Math.max(0, was + main.getBoundingClientRect().top - 120) : 0, pressed = new Set();
    for (let calm = Date.now(), before = ''; going();) {
      note(); keepRows(id);
      const answers = answersTo(id);
      tell(Math.min(count, answers.length));
      if (answers.length >= count && answers.slice(0, count).every(one => rows.has(one))) break;
      if ([...shown.values()].some(p => p.on === id && p.beyond)) break;   // there are only other posts below
      const now = `${answers.length} ${rows.size} ${Math.round(box.scrollTop)} ${box.scrollHeight}`;
      if (now !== before) calm = Date.now(); else if (Date.now() - calm > 5000) break;
      else if (Date.now() - calm > 800) {   // "Show more replies" is a row without a post
        const button = [...document.querySelectorAll('[data-testid="cellInnerDiv"], main li')].filter(c => !c.querySelector('article, a[href]')).at(-1)?.querySelector('button, [role="button"]');
        if (button && !pressed.has(button)) { pressed.add(button); button.click(); calm = Date.now(); }
      }
      before = now;
      jump(box, box.scrollTop + high * 0.8);
      await pause(160);
    }
    jump(box, start);
    for (let n = 0; n < 15 && !tops().some(([one]) => one === id); n++) await pause(100);
    return () => jump(box, was);
  };
  const moreOnReddit = async (count, going, tell) => {
    const was = scrollY, pressed = new Set(), have = () => [...document.querySelectorAll('shreddit-comment[depth="0"]')].filter(c => written(c.querySelector('[slot="comment"]'))).length;
    for (let calm = Date.now(), before = -1; going();) {
      const now = have();
      tell(Math.min(count, now));
      if (now >= count) break;
      if (now !== before) calm = Date.now(); else if (Date.now() - calm > 6000) break;
      before = now;
      // The button below all comments; those inside a comment bring answers to it.
      const button = [...document.querySelectorAll('faceplate-partial[src*="more-comments"] button, shreddit-comment-tree > faceplate-partial button, #top-level-more-comments-partial button')].find(b => !b.closest('shreddit-comment') && !pressed.has(b));
      if (button) { pressed.add(button); button.click(); }
      else { const tree = document.querySelector('shreddit-comment-tree'); (tree?.lastElementChild ?? tree)?.scrollIntoView({ block: 'end', behavior: 'instant' }); if (!tree) jump(document.scrollingElement, document.documentElement.scrollHeight); }
      await pause(250);
    }
    return () => jump(document.scrollingElement, was);
  };
  // What follows the post in its column and isn't an answer to it: from the heading "Discover more" on, or all of it if no answers are wanted.
  const others = id => {
    const main = tops().find(([one]) => one === id)?.[1], column = pageID() === id && main?.closest('main, [data-testid="primaryColumn"]'), gone = new Set();
    if (!column) return gone;
    const heading = headingAfter(main.closest('ul') ?? document, main);
    for (let part = main; part && part !== column; part = part.parentElement) for (let next = part.nextElementSibling; next; next = next.nextElementSibling)
      if (!gistWants || heading && (next.contains(heading) || after(heading, next))) gone.add(next);
    return gone;
  };
  // With the copied rows back in their place, only until it's drawn: nothing of the page gets to run meanwhile.
  const withRows = (id, chosen, draw) => {
    const list = gistWants && rows.size && listOf(id);
    if (!list) {
      const gone = others(id), tall = gone.size && tops().find(([one]) => one === id)?.[1].closest('[style*="min-height"]'), was = tall && tall.getAttribute('style');
      // X gives its list the height of everything in it: without the rest there would be an empty space.
      if (tall) tall.style.minHeight = `${Math.ceil(Math.max(...[...tall.children].filter(row => !gone.has(row)).map(row => row.getBoundingClientRect().bottom)) - tall.getBoundingClientRect().top)}px`;
      try { return draw(gone); } finally { if (tall) tall.setAttribute('style', was); }
    }
    const there = [...list.children], written = [list, ...there].map(e => [e, e.getAttribute('style')]), added = [], gone = new Set();
    const main = there.findIndex(row => [...row.querySelectorAll('article')].some(a => statusID(a) === id));
    try {
      there.slice(main + 1).forEach(row => { gone.add(row); row.style.display = 'none'; });
      for (const one of chosen) { const row = rows.get(one); if (row && !added.includes(row)) { added.push(row); list.append(row); } }
      let y = 0;   // X says of each row how far down it is
      for (const row of [...there.slice(0, main + 1), ...added]) if (getComputedStyle(row).position === 'absolute') { row.style.transform = `translateY(${y}px)`; y += row.offsetHeight; }
      if (y) list.style.minHeight = `${y}px`;
      return draw(gone);
    } finally {
      for (const row of added) row.remove();
      for (const [e, style] of written) if (style === null) e.removeAttribute('style'); else e.setAttribute('style', style);
    }
  };

  // ---- X's own look (look.js) ----
  // Only the column with the post and its replies, or on a timeline only the post: nothing of the menus, of you, or of what else X suggests.
  const own = (id, gone = new Set()) => {
    const article = [...document.querySelectorAll('article')].find(a => statusID(a) === id);
    if (!article) return null;
    const only = (pageID() === id && article.closest('main, [data-testid="primaryColumn"]')) || article;
    const web = value => { try { const u = new URL(value, document.baseURI); return /^https?:$/.test(u.protocol) ? u.href : null; } catch { return null; } };
    const look = gistLook({ web, only, width: Math.max(680, Math.round(only.getBoundingClientRect().width) + 40), source: img => img.currentSrc || img.src, most: Math.min(1900, 400 + 3 * gistWants),
      // The box to answer in has your picture. What stays in place while the page moves would lie over the replies.
      skip: node => node === handle || gone.has(node) || getComputedStyle(node).position === 'fixed' && !node.querySelector('article') || node.matches('form, [data-testid="inline_reply_offscreen"]') || node.matches('div') && node.querySelector('textarea, [contenteditable="true"]') && !node.querySelector('article, [lang], time, a[href*="/status/"], [data-engagement-action]') });
    return look && look.html.length < 5_500_000 ? look : null;
  };

  // ---- Dragging ----
  const linkID = path => (onX ? path.match(/^\/(?:i\/web|[^/]+)\/status\/(\d+)\/?$/) : path.match(/^\/(?:r|user)\/[^/]+\/comments\/([a-z0-9]+)(?:\/[^/]*)?\/?$/))?.[1];
  const pageID = () => location.pathname.match(onX ? /\/status\/(\d+)/ : /\/comments\/([a-z0-9]+)/)?.[1];
  // All that the page knows of it, also the answers that Gist doesn't show.
  const source = (id, most) => {
    if (!onX) {
      const parts = [document.getElementById(`t3_${id}`) ?? document.querySelector(`shreddit-post[permalink*="/comments/${id}/"]`), ...(pageID() === id ? document.querySelectorAll('shreddit-comment[depth="0"]') : [])].filter(Boolean);
      let all = '';
      for (const part of parts) { const html = gistSource(part, most - all.length); if (html) all += `${html}\n`; }
      return all && { 'Post source.txt': all };
    }
    const data = [...seen.values()].filter(p => p.rest_id === id || p.legacy.in_reply_to_status_id_str === id || p.legacy.conversation_id_str === id);
    const page = [...shown].filter(([other, p]) => other === id || p.on === id && p.below && BigInt(other) > BigInt(id)).map(([other, p]) => ({ id: other, ...p }));
    for (let n = data.length; n >= 0; n = n > 1 ? Math.floor(n / 2) : n - 1) {   // the post itself comes first
      const text = JSON.stringify({ data: data.sort((a, b) => (b.rest_id === id) - (a.rest_id === id)).slice(0, n), page });
      if (text.length <= most) return { 'Post data.json': text };
    }
    return null;
  };
  const add = (transfer, id, most = 1_500_000) => {
    try {
      const post = onX ? xPost(id) : redditPost(id);
      const answers = post?.replies.map(r => r.url?.match(/\d+$/)?.[0]) ?? [];
      if (post && onX) try {   // as many as there is room for
        for (let n = answers.length; !post.original && n >= 0; n = rows.size && n > 8 ? Math.floor(n / 2) : -1) post.original = withRows(id, answers.slice(0, n), gone => own(id, gone));
      } catch (error) { console.warn('Gist: without its own look.', error); }
      if (post) transfer.setData(TYPE, JSON.stringify(post));
      if (post) try { const raw = source(id, most); if (raw) transfer.setData('application/x-gist-raw', JSON.stringify(raw)); } catch (error) { console.warn('Gist: without its data.', error); }
      return post;
    } catch (error) { console.warn('Gist: only the link comes along.', error); return null; }
  };
  // A link to a post. A picture or selected text in a post stays just that.
  window.addEventListener('dragstart', event => {
    const link = event.target;
    if (!(link instanceof HTMLAnchorElement) || new URL(link.href).hostname !== location.hostname) return;
    const id = linkID(new URL(link.href).pathname);
    if (id) add(event.dataTransfer, id);
  }, true);

  // An open post has no link to itself on Reddit, and the address bar's can't be reached from here: so a handle.
  const handle = document.createElement('div');
  handle.textContent = 'Drag to Gist';
  handle.draggable = true;
  handle.title = 'Drag this into Gist to save the post';
  Object.assign(handle.style, { position: 'fixed', right: '0', top: '50%', transform: 'translateY(-50%)', zIndex: '2147483647', padding: '10px 6px',
    writingMode: 'vertical-rl', font: '600 12px -apple-system, sans-serif', color: '#fff', background: 'rgba(60, 60, 67, .85)',
    borderRadius: '8px 0 0 8px', cursor: 'grab', userSelect: 'none' });
  // The last resort for a video that no one knows the file of: let it start, without sound. Then the browser asks for the file.
  const wake = async id => {
    if (!onX) return;
    thorough = true;
    try { note(); } finally { thorough = false; }
    const article = [...document.querySelectorAll('article')].find(a => statusID(a) === id);
    await Promise.all([...article?.querySelectorAll('video') ?? []].map(async video => {
      const film = filmID(video.poster ?? '');
      if (!film || films.has(film) || !video.paused || /tweet_video_thumb/.test(video.poster)) return;
      const { muted } = video, end = Date.now() + 4000;
      video.muted = true;
      video.play().catch(() => {});
      while (!films.has(film) && Date.now() < end) await new Promise(next => setTimeout(next, 100));
      video.pause(); video.muted = muted;
    }));
  };
  handle.addEventListener('pointerenter', () => wake(pageID()));
  handle.addEventListener('dragstart', event => {
    const post = add(event.dataTransfer, pageID()), url = post?.url ?? location.href;
    if (!post) { handle.textContent = 'Only the link'; setTimeout(() => { handle.textContent = 'Drag to Gist'; }, 5000); }
    event.dataTransfer.setData('text/uri-list', url);
    event.dataTransfer.setData('text/plain', url);
    event.dataTransfer.effectAllowed = 'copyLink';
  });
  // Gist's shortcut (ask.js): the open post, or on a timeline the one under the pointer.
  const wanted = () => {
    const under = [...document.querySelectorAll(':hover')].at(-1);
    if (pageID() || !under) return pageID();
    if (!onX) return linkID(under.closest('shreddit-post')?.getAttribute('permalink') ?? '');
    let article = under.closest('article');
    while (article?.parentElement.closest('article')) article = article.parentElement.closest('article');   // not the quoted one
    return article ? statusID(article) : undefined;
  };
  let picked;
  gistAsk(() => {
    const pairs = [['application/x-gist-title', document.title]], post = picked && add({ setData: (...pair) => pairs.push(pair) }, picked, 15_000_000);
    rows.clear();
    if (post && pageID() === picked) pairs.push(['application/x-gist-more', '1']);   // of a post on a timeline, the page has no answers
    return [...pairs, ['text/plain', post?.url ?? location.href]];
  }, () => { picked = wanted(); rows.clear(); return picked && wake(picked); },
  async (count, going, tell) => (pageID() !== picked ? null : onX ? moreOnX(picked, count, going, tell) : moreOnReddit(count, going, tell)));
  const place = () => { if (pageID()) document.documentElement.append(handle); else handle.remove(); };
  window.navigation?.addEventListener('navigatesuccess', place);
  document.addEventListener('DOMContentLoaded', place);
})();
