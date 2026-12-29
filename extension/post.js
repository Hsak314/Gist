// Puts the post you drag into the drag itself, next to its link. Runs in the page, so it sees what you see, signed in as you are.
// It sends nothing anywhere and asks the site for nothing: it reads what the page has already loaded, and only a drag takes it along.
// Read by Sources/Post.swift. Anything missing means Gist gets the plain link.
(() => {
  const TYPE = 'application/x-gist-post', MOST_REPLIES = 20;
  const onX = /(^|\.)(x|twitter)\.com$/.test(location.hostname);
  const number = v => { const n = Number(v); return v === null || v === undefined || v === '' || !Number.isFinite(n) ? null : n; };

  // ---- X: the page asks for posts as JSON; remember what it got ----
  const seen = new Map();   // id -> post as X describes it, in the order X ranked them
  const remember = value => {
    if (!value || typeof value !== 'object') return;
    if (value.rest_id && typeof value.legacy?.full_text === 'string') {
      seen.delete(value.rest_id);
      seen.set(value.rest_id, value);
      if (seen.size > 3000) seen.delete(seen.keys().next().value);
    }
    for (const inner of Object.values(value)) remember(inner);
  };
  const isData = url => /\/graphql\//.test(String(url));
  const read = text => { try { remember(JSON.parse(text)); } catch { /* not a post */ } };
  if (onX) {
    const { open } = XMLHttpRequest.prototype;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) {
      if (isData(url)) this.addEventListener('load', () => {
        if (this.responseType === '' || this.responseType === 'text') read(this.responseText);
        else if (this.responseType === 'json') remember(this.response);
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
  const xMedia = post => (post.legacy.extended_entities?.media ?? post.legacy.entities?.media ?? []).map(m => {
    const films = (m.video_info?.variants ?? []).filter(v => v.content_type === 'video/mp4').sort((a, b) => (b.bitrate ?? 0) - (a.bitrate ?? 0));
    return films.length ? { kind: 'video', url: films[0].url } : { kind: 'photo', url: `${m.media_url_https}?name=orig` };
  });
  const xEntry = post => {
    const user = post.core?.user_results?.result, long = post.note_tweet?.note_tweet_results?.result;
    let text = long?.text ?? post.legacy.full_text;
    for (const u of [...(long?.entity_set?.urls ?? []), ...(post.legacy.entities?.urls ?? [])]) if (u.expanded_url) text = text.replaceAll(u.url, u.expanded_url);
    for (const m of post.legacy.entities?.media ?? []) text = text.replaceAll(m.url, '');
    return {
      author: { name: user?.core?.name ?? user?.legacy?.name ?? '', handle: `@${user?.core?.screen_name ?? user?.legacy?.screen_name ?? ''}`,
                picture: user?.avatar?.image_url ?? user?.legacy?.profile_image_url_https ?? null },
      text: plain(text).trim(), created: Date.parse(post.legacy.created_at) || null, likes: number(post.legacy.favorite_count), media: xMedia(post),
    };
  };
  const xPost = id => {
    const post = seen.get(id);
    if (!post) return null;
    const quoted = post.quoted_status_result?.result, quote = quoted?.tweet ?? quoted;
    const replies = [...seen.values()].filter(p => p.legacy.in_reply_to_status_id_str === id).slice(0, MOST_REPLIES);
    const main = xEntry(post);
    return { site: 'x', url: `https://x.com/${main.author.handle.slice(1) || 'i'}/status/${id}`, main, reposts: number(post.legacy.retweet_count),
             replyCount: number(post.legacy.reply_count), quote: quote?.legacy ? xEntry(quote) : null, replies: replies.map(xEntry) };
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
    const target = attribute(post, 'content-href') ?? '', films = [];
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
    return [...new Set(photos)].map(url => ({ kind: 'photo', url })).concat([...new Set(films)].map(url => ({ kind: 'video', url })));
  };
  const redditEntry = (element, slot, created, media) => ({
    author: { name: `u/${attribute(element, 'author') ?? '[deleted]'}`, handle: '', picture: null },
    text: (element.querySelector(`[slot="${slot}"]`)?.innerText ?? '').trim(),
    created: Date.parse(attribute(element, created)) || null, likes: number(attribute(element, 'score')), media,
  });
  const redditPost = id => {
    const post = document.getElementById(`t3_${id}`) ?? document.querySelector(`shreddit-post[permalink*="/comments/${id}/"]`);
    if (!post?.hasAttribute('post-title')) return null;
    const open = pageID() === id;
    const comments = open ? [...document.querySelectorAll('shreddit-comment[depth="0"]')].slice(0, MOST_REPLIES) : [];
    return { site: 'reddit', url: new URL(attribute(post, 'permalink'), 'https://www.reddit.com').href, title: attribute(post, 'post-title'),
             place: attribute(post, 'subreddit-prefixed-name'), main: redditEntry(post, 'text-body', 'created-timestamp', redditMedia(post)),
             reposts: null, replyCount: number(attribute(post, 'comment-count')), quote: null,
             replies: comments.map(c => redditEntry(c, 'comment', 'created', pictures(c.querySelector('[slot="comment"]'), 'img').map(url => ({ kind: 'photo', url })))) };
  };

  // ---- Dragging ----
  const linkID = path => (onX ? path.match(/^\/(?:i\/web|[^/]+)\/status\/(\d+)\/?$/) : path.match(/^\/(?:r|user)\/[^/]+\/comments\/([a-z0-9]+)(?:\/[^/]*)?\/?$/))?.[1];
  const pageID = () => location.pathname.match(onX ? /\/status\/(\d+)/ : /\/comments\/([a-z0-9]+)/)?.[1];
  const add = (transfer, id) => {
    try {
      const post = onX ? xPost(id) : redditPost(id);
      if (post) transfer.setData(TYPE, JSON.stringify(post));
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
  handle.addEventListener('dragstart', event => {
    const url = add(event.dataTransfer, pageID())?.url ?? location.href;
    event.dataTransfer.setData('text/uri-list', url);
    event.dataTransfer.setData('text/plain', url);
    event.dataTransfer.effectAllowed = 'copyLink';
  });
  const place = () => { if (pageID()) document.documentElement.append(handle); else handle.remove(); };
  window.navigation?.addEventListener('navigatesuccess', place);
  document.addEventListener('DOMContentLoaded', place);
})();
