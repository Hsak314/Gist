// A handle on every page that saves the page itself. Runs apart from the page's own scripts. It sends nothing anywhere and asks the site
// for nothing: when you drag the handle, it describes what the page shows, and the drag takes that along. Read by Sources/Page.swift.
// Decides what belongs to the page (its texts, pictures, videos, the pages behind a comic's miniatures) and what stays a link.
(() => {
  const TYPE = 'application/x-gist-page', MOST_PAGES = 600, MOST_MEDIA = 1000;
  if (window !== window.top || !document.contentType.includes('html')) return;

  const web = value => { if (!value) return null; try { const u = new URL(value, document.baseURI); return /^https?:$/.test(u.protocol) ? u.href : null; } catch { return null; } };
  const isPicture = url => { try { const u = new URL(url); return /\.(jpe?g|png|webp|gif|avif)$/i.test(u.pathname) && !/\/wiki\/|:/.test(u.pathname); } catch { return false; } };
  const kids = e => (e.shadowRoot ? e.shadowRoot.childNodes : e.localName === 'slot' && e.assignedNodes().length ? e.assignedNodes() : e.childNodes);
  const tidy = text => text.replace(/\s+/g, ' ').trim();
  const meta = (...names) => names.map(n => document.querySelector(`meta[property="${n}"], meta[name="${n}"]`)?.content?.trim()).find(Boolean) ?? null;

  // ---- Pictures ----
  // The best address of a picture, also one the page only loads when it scrolls into view.
  const address = img => {
    const sets = [img, ...(img.parentElement?.localName === 'picture' ? img.parentElement.querySelectorAll('source') : [])]
      .flatMap(e => ['srcset', 'data-srcset', 'data-lazy-srcset'].map(n => e.getAttribute(n))).filter(Boolean);
    const sizes = sets.flatMap(set => [...set.matchAll(/([^\s,]\S*[^\s,])\s+(\d+(?:\.\d+)?)([wx])/g)].map(([, url, n, unit]) => ({ url: web(url), size: unit === 'x' ? n * 1000 : Number(n) }))).filter(s => s.url);
    const largest = sizes.sort((a, b) => b.size - a.size)[0]?.url;
    const lazy = ['data-src', 'data-original', 'data-lazy-src', 'data-url', 'data-full', 'data-image', 'data-lazy', 'data-original-src'].map(n => img.getAttribute(n)).filter(v => v && /[/.]/.test(v)).map(v => web(v.trim())).find(Boolean);
    const now = web(img.currentSrc || img.getAttribute('src') || '');
    return largest ?? lazy ?? (img.getAttribute('src') || img.currentSrc ? now : null);
  };
  const size = img => {
    const box = img.getBoundingClientRect(), number = n => Number(img.getAttribute(n)) || 0;
    return { w: Math.max(img.naturalWidth || 0, box.width, number('width')), h: Math.max(img.naturalHeight || 0, box.height, number('height')) };
  };
  const isLazy = img => ['data-src', 'data-original', 'data-lazy-src', 'data-srcset', 'data-url'].some(n => img.hasAttribute(n)) || img.loading === 'lazy';
  const isLarge = img => { const { w, h } = size(img); return (w >= 200 && h >= 120) || (w >= 120 && h >= 200) || (isLazy(img) && !(w > 1 && h > 1 && w < 100 && h < 100 && img.complete && img.naturalWidth > 1)); };

  // ---- What is part of the page ----
  const NEVER = new Set(['script', 'style', 'template', 'svg', 'canvas', 'button', 'input', 'select', 'textarea', 'form', 'dialog', 'object', 'embed', 'link', 'meta', 'nav', 'menu']);
  const ASIDE = 'header, footer, aside, [role="navigation"], [role="banner"], [role="contentinfo"], [role="complementary"], [role="dialog"], [role="alertdialog"], [role="search"], [aria-modal="true"]';
  const JUNK = /(^|[-_\s])(ads?|adverts?|advertisements?|adsense|adslot|sponsored|promo|cookies?|consent|gdpr|newsletter|subscribe|paywall|share|sharing|social|related|recommended|recommendations?|recirculation|sidebar|popup|modal|overlay|breadcrumbs?|navbar|navigation|toolbar|menu|outbrain|taboola|disqus)($|[-_\s])/i;
  const ELSEWHERE = /^(you (may|might) (also )?(like|enjoy)|related|recommended|more (from|like|stories|articles)|most (read|popular|viewed)|read (next|more)|up next|trending|discover more|popular (now|posts)|also on)\b/i;
  const weights = new Map();
  // Some sites put the whole page in a form.
  const never = e => NEVER.has(e.localName) && !(e.localName === 'form' && e.querySelector('h1, article, main'));
  const weigh = element => {   // how much there is to read or see
    let sum = 0;
    for (const node of kids(element)) {
      if (node.nodeType === Node.TEXT_NODE) sum += element.localName === 'a' ? tidy(node.data).length / 4 : tidy(node.data).length;
      else if (node.nodeType === Node.ELEMENT_NODE && !never(node)) sum += node.localName === 'img' ? (isLarge(node) ? 300 : 0) : node.localName === 'video' ? 600 : weigh(node);
    }
    weights.set(element, sum);
    return sum;
  };
  let whole = 1, turned = new Set(), beside = new Map();   // turned: hidden pages of a reader, and everything in them
  const shows = e => {
    if (e.checkVisibility?.({ visibilityProperty: true }) ?? true) return true;
    if (turned.has(e.parentElement)) { turned.add(e); return true; }
    if (e.localName === 'slot' || getComputedStyle(e).display === 'contents') return true;
    // A reader that shows one page at a time keeps the others hidden beside it.
    if (!e.parentElement || !(e.localName === 'img' || e.querySelector('img'))) return false;
    if (!beside.has(e.parentElement)) beside.set(e.parentElement, [...e.parentElement.children].filter(o => (o.localName === 'img' ? o : o.querySelector('img')) && !tidy(o.textContent)));
    const pages = beside.get(e.parentElement);
    if (pages.length < 3 || !pages.includes(e) || ![...e.parentElement.querySelectorAll('img')].some(i => i.checkVisibility() && isLarge(i))) return false;
    turned.add(e);
    return true;
  };
  let takesAll = false;
  const isAside = e => {   // never what most of the page consists of
    if (takesAll) return e.matches('nav, footer, [role="dialog"]');
    if ((weights.get(e) ?? 0) > whole * 0.4) return false;
    if (e.matches(ASIDE)) return !(e.localName === 'header' && e.closest('article, main')) && !(e.localName === 'footer' && e.closest('blockquote, figure'));
    const heading = e.querySelector(':scope > h2, :scope > h3, :scope > h4, :scope > :first-child > h2, :scope > :first-child > h3');
    if (heading && ELSEWHERE.test(tidy(heading.textContent)) && !e.querySelector('h1')) return true;
    const names = `${e.id} ${e.getAttribute('class') ?? ''}`.replace(/(^|[-_\s])(overlay|modal|popup)(?=$|[-_\s])/gi, /fixed|absolute/.test(getComputedStyle(e).position) ? '$&' : ' ');   // what is called so, but stands in its place
    return JUNK.test(names);
  };
  const skips = e => never(e) || e === handle || e.getAttribute('aria-hidden') === 'true' && !e.querySelector('img, picture') && !((weights.get(e) ?? 0) > whole * 0.4) || !shows(e) || isAside(e);

  // A chapter: large pictures below each other, that lead nowhere, with hardly a word between them.
  const strip = () => {
    const boxes = new Map();
    for (const img of document.querySelectorAll('img')) {
      const { w, h } = size(img), parent = img.closest('picture')?.parentElement ?? img.parentElement, link = img.closest('a[href]');
      if (!parent || !address(img) || !(isLazy(img) && !(w > 1 && h > 1) || w >= 450 && h >= 200) || link && !isPicture(link.href)) continue;
      for (const box of [parent, parent.parentElement, parent.parentElement?.parentElement]) if (box && box !== document.body && box !== document.documentElement) boxes.set(box, (boxes.get(box) ?? 0) + 1);
    }
    const [best, count] = [...boxes].sort((a, b) => b[1] - a[1] || (a[0].contains(b[0]) ? 1 : -1))[0] ?? [];   // of equals the innermost
    const shown = best ? [...best.querySelectorAll('img')].map(i => i.getBoundingClientRect()).filter(r => r.width > 1 && r.height > 1) : [];
    // Beside each other, or a small part of the page: pictures to leaf through. A chapter can have more words in its comments than it has pictures, but it's long.
    if (new Set(shown.map(r => Math.round(r.top))).size < shown.length) return null;
    if ((weights.get(best) ?? 0) < whole * 0.4 && shown.reduce((sum, r) => sum + r.height, 0) < innerHeight * 3) return null;
    return count >= 4 && tidy(best.innerText).length < 60 * count && best.querySelectorAll('img').length < count * 1.5 ? best : null;
  };

  // What people say below a chapter, which is outside its pictures. How sites mark that: Webtoon, WordPress.
  const TALK = [
    { all: '.comment_area', one: '.wcc_CommentItem__root', by: '.wcc_CommentHeader__name', when: 'time', text: '.wcc_TextContent__content > span:not([class*="badges"])', likes: '.wcc_CommentReaction__action', count: '#commentCount' },
    { all: '#comments, .comments-area', one: 'li.comment', by: '.fn', when: 'time, .comment-meta a', text: '.comment-content, .comment-text', likes: null, count: null },
  ];
  const talk = add => {
    for (const site of TALK) {
      const place = document.querySelector(site.all);
      if (!place) continue;
      const list = [...place.querySelectorAll(site.one)].slice(0, MOST_COMMENTS).flatMap(e => {
        // Not what is in an answer inside it.
        const own = selector => [...e.querySelectorAll(selector)].filter(n => n.closest(site.one) === e), by = tidy(own(site.by)[0]?.textContent ?? ''), when = tidy(own(site.when)[0]?.textContent ?? '');
        const lines = own(site.text).map(n => n.innerText.trim()).filter(Boolean).join('\n').split('\n'), likes = site.likes ? tidy(own(site.likes)[0]?.textContent ?? '') : '';
        const pictures = own(`${site.text}, .wcc_CommentItem__inside`).flatMap(n => [...n.querySelectorAll('img')]).filter((n, i, all) => all.indexOf(n) === i && isLarge(n)).map(n => add('photo', address(n))).filter(m => m !== null);
        if (!by || !lines[0] && !pictures.length) return [];
        return [{ t: 'div', s: 'person', c: [{ t: 'div', s: 'name', c: [{ t: 'strong', c: [by] }, ...(when ? [{ t: 'span', s: 'small', c: [` ${when}`] }] : [])] },
          ...(lines[0] ? [{ t: 'p', c: lines.flatMap((l, i) => [...(i ? [{ t: 'br' }] : []), l]) }] : []), ...pictures.map(m => ({ t: 'media', m })),
          ...(/^\d+$/.test(likes) && likes !== '0' ? [{ t: 'div', s: 'small', c: [`${Number(likes).toLocaleString('en')} ${likes === '1' ? 'like' : 'likes'}`] }] : [])] }];
      });
      const count = site.count && tidy(document.querySelector(site.count)?.textContent ?? '');
      if (list.length) return [{ t: 'div', c: [{ t: 'h2', c: [count ? `${count} comments` : 'Comments'] }, ...list] }];   // together, as a page that starts with a person is a film
    }
    return [];
  };

  const rootOf = () => {
    weights.clear(); turned = new Set(); beside = new Map();
    whole = Math.max(1, weigh(document.body));
    const chapter = strip();
    if (chapter) return chapter;
    const main = [...document.querySelectorAll('article, main, [role="main"], [itemprop="articleBody"]')]
      .map(e => [e, weights.get(e) ?? 0]).filter(([, w]) => w >= whole * 0.6).sort((a, b) => a[1] - b[1])[0];
    let root = main?.[0] ?? document.body;
    for (let next = root; next;) {   // as deep as everything still is
      root = next;
      const parts = [...kids(root)].filter(n => n.nodeType === Node.ELEMENT_NODE && !never(n) && !isAside(n));
      const sum = parts.reduce((s, p) => s + (weights.get(p) ?? 0), 0);
      next = parts.find(p => weights.has(p) && weights.get(p) === sum && weights.get(p) > 0 && !['p', 'table', 'ul', 'ol', 'a', 'picture', 'figure'].includes(p.localName)) ?? null;
    }
    return root;
  };

  // ---- Miniatures ----
  // Pictures that lead to the pages of this same thing: straight to larger pictures, or to addresses that count 1, 2, 3… Pictures that lead
  // to other works don't count like that. Chapters do, but each is a thing of its own.
  const CHAPTER = /(chapters?|chap|ch|episodes?|ep|volumes?|vol|seasons?|issues?|cap[ií]tulos?|cap)[-_/.=\s]*(no[-_=]?)?\d+(?!.*\d)/i;
  const miniature = a => {
    const img = a.querySelector('img');
    if (img) return address(img);
    if (tidy(a.textContent).length > 6) return null;
    const behind = [a, ...[...a.querySelectorAll('*')].slice(0, 4)].map(e => getComputedStyle(e).backgroundImage.match(/^url\("(.+?)"\)/)?.[1]).find(Boolean);
    return behind ? web(behind) : null;
  };
  // The other pages of the miniatures, where there are too many for one: links to this same address with another page number.
  const otherPages = () => {
    const here = new URL(location.href);
    here.hash = '';
    const NAMED = /^(p|page|pg|pagina|seite|thumbs?_?page)$/i, paged = /\/(?:page|p)[-/]?(\d+)\/?$/i;
    const bare = url => { const u = new URL(url); u.hash = ''; u.pathname = u.pathname.replace(paged, '/'); for (const n of [...u.searchParams.keys()]) if (NAMED.test(n)) u.searchParams.delete(n); return u.href.replace(/\/(?=\?|$)/, ''); };
    const found = new Map();   // number -> address
    let sample = null;
    for (const a of document.querySelectorAll('a[href]')) {
      const href = web(a.getAttribute('href'));
      if (!href || new URL(href).origin !== here.origin || bare(href) !== bare(here.href)) continue;
      const u = new URL(href), name = [...u.searchParams.keys()].find(n => NAMED.test(n)), n = Number(name ? u.searchParams.get(name) : u.pathname.match(paged)?.[1] ?? NaN);
      if (!Number.isInteger(n)) continue;
      u.hash = '';
      found.set(n, u.href);
      if (!sample || n > sample.n) sample = { n, name, href: u.href };
    }
    if (!sample || sample.n > 200) return [];
    for (let n = 1; n < sample.n; n++) {   // long lists of pages leave some out: 1 2 3 … 9
      if (found.has(n)) continue;
      const u = new URL(sample.href);
      if (sample.name) u.searchParams.set(sample.name, n); else u.pathname = u.pathname.replace(/(\d+)(\/?)$/, `${n}$2`);
      found.set(n, u.href);
    }
    const current = Number([...here.searchParams].find(([n]) => NAMED.test(n))?.[1] ?? here.pathname.match(paged)?.[1] ?? NaN);
    const others = [...found].filter(([n]) => n !== current).sort((a, b) => a[0] - b[0]).map(([, url]) => url);
    return others;   // the first too, even when it's probably this one: some sites count from 0. Gist keeps no page twice.
  };
  const miniatures = () => {
    const links = [...document.querySelectorAll('a[href]')].filter(a => web(a.getAttribute('href')) && !a.closest('nav, header, footer, aside') && miniature(a));
    const direct = links.filter(a => isPicture(a.href));
    const others = [...document.querySelectorAll('img')].filter(i => isLarge(i) && !direct.some(a => a.contains(i))).length;
    if (new Set(direct.map(a => a.href)).size >= Math.max(3, others)) return { links: direct, direct: true };
    const groups = new Map();
    for (const a of links) {
      const url = new URL(a.href), path = url.pathname + url.search, last = [...path.matchAll(/\d+/g)].at(-1);
      if (url.origin !== location.origin || !last || CHAPTER.test(path) || CHAPTER.test(tidy(a.textContent))) continue;
      // The part before the last number is the same for all, except on sites that give every page a code.
      const before = path.slice(0, last.index).split('/').slice(0, 2).join('/'), shape = `${before}|${path.slice(last.index + last[0].length)}|${path.split('/').length}`;
      const group = groups.get(shape) ?? groups.set(shape, []).get(shape);
      if (!group.some(g => g.a.href === a.href)) group.push({ a, n: Number(last[0]) });
    }
    const counts = group => group.slice(1).filter((g, i) => g.n === group[i].n + 1).length;
    const best = [...groups.values()].filter(g => g.length >= 4 && counts(g) >= (g.length - 1) * 0.9 && (g[0].n <= 1 || otherPages().length)).sort((x, y) => y.length - x.length)[0];
    return best ? { links: best.map(g => g.a), direct: false } : null;
  };

  // ---- Describing it ----
  const KEEP = new Set(['p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', 'blockquote', 'pre', 'code', 'em', 'strong', 'hr', 'br', 'table', 'thead', 'tbody', 'tr', 'td', 'th', 'figure', 'figcaption', 'sub', 'sup', 'dl', 'dt', 'dd']);
  const SAME = { b: 'strong', i: 'em', cite: 'em', kbd: 'code', samp: 'code', tt: 'code', tfoot: 'tbody', center: 'div' };
  const PLAYERS = /(^|\.)(youtube(-nocookie)?\.com|vimeo\.com|dailymotion\.com|twitch\.tv|soundcloud\.com|spotify\.com|bandcamp\.com|streamable\.com)$/;

  // YouTube: its films can't be had, and around them are only other films. What is known of one is in the page's own data.
  const filmID = () => (/(^|\.)youtube\.com$/.test(location.hostname) && location.pathname.match(/^\/(?:shorts|live)\/([\w-]+)/)?.[1])
    || (/(^|\.)youtube\.com$/.test(location.hostname) && location.pathname === '/watch' && new URLSearchParams(location.search).get('v')) || null;
  const films = new Map(), MOST_COMMENTS = 20;   // as many as answers to a post
  const readFilm = (text, id) => {
    for (const start of text.matchAll(/ytInitialPlayerResponse\s*=\s*(?=\{)/g)) {
      const from = start.index + start[0].length;
      let depth = 0, quoted = false, at = from;
      for (; at < text.length; at++) {   // to the brace that closes the first one
        const c = text[at];
        if (quoted) { if (c === '\\') at++; else if (c === '"') quoted = false; continue; }
        if (c === '"') quoted = true; else if (c === '{') depth++; else if (c === '}' && --depth === 0) break;
      }
      try {
        const data = JSON.parse(text.slice(from, at + 1));
        if (data.videoDetails?.videoId === id) { films.set(id, { ...data.microformat?.playerMicroformatRenderer, ...data.videoDetails }); return; }
      } catch { /* the next one */ }
    }
  };
  const filmFacts = id => {
    if (!films.has(id)) for (const s of document.scripts) if (s.textContent.includes('ytInitialPlayerResponse')) readFilm(s.textContent, id);
    const known = films.get(id) ?? {}, all = q => [...document.querySelectorAll(q)], seen = (q, e = document) => tidy(e.querySelector(q)?.textContent ?? '') || null;
    // "1,234 views • Dec 1, 2026", in the language of the page
    const [views, date] = (seen('ytd-watch-info-text tp-yt-paper-tooltip') ?? '').split(' • ');
    // What is shown is cut off. The whole is elsewhere, but so may be that of the film before.
    const short = document.querySelector('ytd-watch-metadata #attributed-snippet-text')?.textContent.trim() ?? '', start = tidy(short).replace(/\s*(…|\.\.\.)$/, '').slice(0, 30);
    const whole = all('ytd-structured-description-content-renderer #attributed-snippet-text').map(e => e.textContent.trim()).find(t => start && tidy(t).startsWith(start) && t.length > short.length);
    const picture = document.querySelector('ytd-watch-metadata ytd-video-owner-renderer img')?.src, owner = document.querySelector('ytd-watch-metadata ytd-channel-name a')?.href;
    const comments = all('ytd-comment-thread-renderer').slice(0, MOST_COMMENTS).map(thread => {
      const text = thread.querySelector('#content-text')?.cloneNode(true);
      text?.querySelectorAll('img').forEach(img => img.replaceWith(img.alt));   // emoji
      return { by: seen('#author-text', thread), when: seen('#published-time-text', thread), likes: seen('#vote-count-middle', thread), picture: web(thread.querySelector('#author-thumbnail img')?.src ?? ''), text: text?.textContent.trim() };
    }).filter(c => c.by && c.text);
    return { title: known.title || seen('ytd-watch-metadata h1') || tidy(document.title).replace(/^\(\d+\) /, '').replace(/ - YouTube$/, ''),
             channel: known.author || seen('ytd-watch-metadata ytd-channel-name a'), published: known.publishDate || (Date.parse(date) ? date : null),
             picture: web(picture ?? ''), owner: web(owner ?? ''), subscribers: seen('ytd-watch-metadata #owner-sub-count'),
             seconds: Number(known.lengthSeconds) || 0, views: Number(known.viewCount) ? `${Number(known.viewCount).toLocaleString('en')} views` : views, likes: Number(known.likeCount) || 0,
             words: known.shortDescription || whole || short, comments, count: seen('ytd-comments-header-renderer #count') };
  };
  const filmContent = (id, facts, add) => {
    const film = `https://www.youtube.com/watch?v=${id}`, two = n => String(n).padStart(2, '0');
    const { seconds: s } = facts, length = s ? (s >= 3600 ? `${Math.floor(s / 3600)}:${two(Math.floor(s / 60) % 60)}` : Math.floor(s / 60)) + `:${two(s % 60)}` : null;
    const date = facts.published && new Date(facts.published).toLocaleDateString(undefined, { dateStyle: 'medium' });
    const numbers = [facts.views, date, facts.likes && `${facts.likes.toLocaleString('en')} likes`, length].filter(Boolean).join(' · ');
    // Addresses and times (2:45) in the description can be clicked, as there.
    const line = text => text.split(/(https?:\/\/[^\s<>"]*[^\s<>".,;:!?)\]]|(?<![\d:])(?:\d{1,2}:)?\d{1,2}:\d{2}(?![\d:]))/).filter(Boolean).map(part => {
      if (/^https?:/.test(part)) return web(part) ? { t: 'a', h: web(part), c: [part] } : part;
      if (/^[\d:]+$/.test(part) && part.includes(':')) return { t: 'a', h: `${film}&t=${part.split(':').reduce((sum, n) => sum * 60 + Number(n), 0)}s`, c: [part] };
      return part;
    });
    const written = text => text.trim().split(/\n\s*\n/).filter(p => p.trim()).map(p => ({ t: 'p', c: p.split('\n').flatMap((l, i) => [...(i ? [{ t: 'br' }] : []), ...line(l)]) }));
    const m = add('photo', `https://i.ytimg.com/vi/${id}/maxresdefault.jpg`, { still: `https://i.ytimg.com/vi/${id}/hqdefault.jpg` });
    // `s`: how the app shows a part, see Page.styles.
    const part = (s, ...c) => ({ t: 'div', s, c }), face = url => (url ? [{ t: 'media', m: add('photo', url, { width: 88, height: 88 }) }] : []), words = written(facts.words);
    return [{ t: 'a', h: film, c: [{ t: 'media', m, a: facts.title }] }, { t: 'h1', c: [facts.title] },
      part('person', ...face(facts.picture), part('name', { t: 'strong', c: [facts.owner ? { t: 'a', h: facts.owner, c: [facts.channel ?? 'YouTube'] } : facts.channel ?? 'YouTube'] },
        ...(facts.subscribers ? [part('small', facts.subscribers)] : [])), part('button', { t: 'a', h: film, c: ['Watch on YouTube'] })),
      ...(numbers || words.length ? [part('box', ...(numbers ? [{ t: 'p', c: [{ t: 'strong', c: [numbers] }] }] : []), ...words)] : []),
      ...(facts.comments.length ? [{ t: 'h2', c: [facts.count ?? 'Comments'] }] : []),
      ...facts.comments.map(c => part('person', ...face(c.picture), part('name', { t: 'strong', c: [c.by] }, ...(c.when ? [{ t: 'span', s: 'small', c: [` ${c.when}`] }] : []), ...written(c.text), ...(c.likes ? [part('small', `${c.likes} likes`)] : []))))];
  };

  const describe = () => {
    const root = rootOf(), media = [], known = new Map(), group = miniatures();
    const inside = group && group.links.length >= 3 ? new Set(group.links) : new Set();
    let unread = 0, galleryPlaced = false;
    const add = (kind, url, more = {}) => {
      if (!url || media.length >= MOST_MEDIA) return null;
      if (!known.has(url)) { known.set(url, media.length); media.push({ kind, url, ...more }); }
      return known.get(url);
    };
    const picture = img => {
      if (!isLarge(img)) return /\p{Extended_Pictographic}/u.test(img.alt) ? [img.alt] : [];
      const url = address(img), parent = img.closest('a[href]'), { w, h } = size(img);
      if (!url) { unread++; return []; }
      const full = parent && isPicture(parent.href) ? parent.href : null;   // a click shows it larger
      const m = add('photo', full ?? url, { still: full ? url : null, width: Math.round(w) || null, height: Math.round(h) || null });
      return m === null ? [] : [{ t: 'media', m, ...(tidy(img.alt) ? { a: tidy(img.alt).slice(0, 500) } : {}) }];
    };
    const clip = e => {
      const kind = e.localName === 'audio' ? 'audio' : 'video';
      let url = [e.currentSrc, e.getAttribute('src'), ...[...e.querySelectorAll('source')].map(s => s.getAttribute('src'))].filter(Boolean).map(web).find(Boolean);
      if (!url && document.querySelectorAll('video').length === 1) {   // the player puts it together itself; the browser lists what it asked for
        url = performance.getEntriesByType('resource').map(r => r.name).find(n => /\.m3u8(\?|$)/.test(n)) ?? null;
      }
      const m = add(kind, url, { still: web(e.getAttribute('poster') ?? '') });
      return m === null || m === undefined ? [{ t: 'p', c: [{ t: 'a', h: location.href, c: [kind === 'audio' ? 'Listen on the site' : 'Watch the video on the site'] }] }] : [{ t: 'media', m }];
    };
    const gallery = () => {
      if (galleryPlaced) return [];
      galleryPlaced = true;
      const seen = new Set(), items = [];
      for (const a of group.links) {
        if (seen.has(a.href) || items.length >= MOST_PAGES) continue;
        seen.add(a.href);
        items.push({ page: a.href, small: miniature(a) });
      }
      return [{ t: 'gallery', direct: group.direct, items, more: otherPages() }];
    };
    const list = (nodes, depth, pre) => {
      const out = [];
      for (const node of nodes) {
        for (const one of describeNode(node, depth, pre)) {
          if (typeof one === 'string' && typeof out.at(-1) === 'string') out[out.length - 1] += one; else out.push(one);
        }
      }
      return out;
    };
    const describeNode = (node, depth, pre) => {
      if (node.localName === 'a' && /^(skip|jump) to /i.test(tidy(node.textContent))) return [];
      if (node.nodeType === Node.TEXT_NODE) return node.data ? [pre ? node.data : node.data.replace(/\s+/g, ' ')] : [];
      if (node.nodeType !== Node.ELEMENT_NODE) return [];
      const name = node.localName;
      if (inside.has(node)) return gallery();
      if (name === 'img') return shows(node) ? picture(node) : [];
      if (name === 'video' || name === 'audio') return shows(node) || name === 'audio' && node.controls ? clip(node) : [];
      if (name === 'iframe') {
        const url = web(node.src);
        return url && PLAYERS.test(new URL(url).hostname) ? [{ t: 'p', c: [{ t: 'a', h: url.replace(/youtube(-nocookie)?\.com\/embed\/([\w-]+).*/, 'youtube.com/watch?v=$2'), c: [tidy(node.title) || 'Watch the video on the site'] }] }] : [];
      }
      if (name === 'noscript') {   // the picture for browsers without scripts, where the page has none for the others
        if (node.parentElement?.querySelector('img') && [...node.parentElement.querySelectorAll('img')].some(i => address(i))) return [];
        const img = new DOMParser().parseFromString(node.textContent, 'text/html').querySelector('img');
        const m = img ? add('photo', address(img)) : null;
        return m === null || m === undefined ? [] : [{ t: 'media', m }];
      }
      if (name === 'br' || name === 'hr') return [{ t: name }];
      if (skips(node)) return [];
      if (name === 'pre' && !node.querySelector('img')) {   // the browser knows best how lines and words come out; its copy button isn't one of them
        const code = node.innerText.split('\n').filter(line => !/^\s*(copy|copied!?|copy code)\s*$/i.test(line)).join('\n');
        return code.trim() ? [{ t: 'pre', c: [code] }] : [];
      }
      const c = list(kids(node), depth + 1, pre || name === 'pre');
      if (!c.some(one => typeof one !== 'string' || one.trim())) return c.length && !pre ? [' '] : c;
      if (depth > 80) return c;
      if (name === 'a') {
        const h = web(node.getAttribute('href') ?? '');
        return h && !(c.every(one => one.t === 'media')) ? [{ t: 'a', h, c }] : c;
      }
      const t = SAME[name] ?? (KEEP.has(name) ? name : null);
      if (t) return [{ t, c }];
      if (/^(inline|contents|ruby)/.test(getComputedStyle(node).display)) return c;
      return c.length === 1 && typeof c[0] === 'object' && !['a', 'em', 'strong', 'code'].includes(c[0].t) ? c : [{ t: 'div', c }];
    };
    const film = filmID();
    const facts = film ? filmFacts(film) : null;
    const content = film ? filmContent(film, facts, add): list([root], 0, false);
    const length = nodes => nodes.reduce((sum, n) => sum + (typeof n === 'string' ? tidy(n).length : n.t === 'media' ? 300 : length(n.c ?? n.items ?? [])), 0);
    if (!film && !takesAll && !group && whole > 60 && length(content) < Math.min(whole * 0.1, 1500)) {   // hardly anything left: then rather too much
      takesAll = true;
      try { return describe(); } finally { takesAll = false; }
    }
    if (!film && root === strip()) content.push(...talk(add));
    // Miniatures outside what was taken for the page.
    if (inside.size && !galleryPlaced) content.push(...gallery());
    const headings = [...document.querySelectorAll('h1')].filter(h => shows(h) && tidy(h.textContent));
    const title = facts?.title || ((headings.length === 1 ? tidy(headings[0].textContent) : null) ?? [meta('og:title', 'twitter:title')].find(t => t && tidy(document.title).includes(tidy(t))) ?? (tidy(document.title) || location.hostname));
    const published = film ? facts.published : meta('article:published_time', 'date') ?? document.querySelector('article time[datetime], main time[datetime]')?.dateTime ?? null;
    return { version: 1, url: location.href, title: title.slice(0, 300), site: (meta('og:site_name') ?? location.hostname.replace(/^www\./, '')).slice(0, 100),
             author: (facts?.channel ?? meta('author', 'article:author') ?? '').replace(/^https?:.*/, '').slice(0, 200) || null, published: published && Date.parse(published) || null,
             picture: web(meta('og:image', 'og:image:url') ?? ''), language: document.documentElement.lang || null,
             rightToLeft: getComputedStyle(document.body).direction === 'rtl', titleInside: Boolean(film) || headings.length === 1 && root.contains(headings[0]) && !isAside(headings[0].parentElement), content, media, unread };
  };

  // ---- Its own look ----
  // The page as the site draws it: its parts without anything that runs, and which style sheets it uses. The app downloads those.
  // `gist:3` stands for the fourth of `files`.
  const original = () => {
    const files = [], places = new Map(), sprites = [], MOST = 400;
    const file = url => {
      if (!url) return null;
      if (/^data:image\//.test(url)) return url.length < 200_000 ? url : null;
      const u = web(url);
      if (!u || !places.has(u) && files.length >= MOST) return null;
      if (!places.has(u)) { places.set(u, files.length); files.push(u); }
      return `gist:${places.get(u)}`;
    };
    const escape = text => String(text).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    const GONE = new Set(['script', 'noscript', 'template', 'link', 'meta', 'base', 'title', 'object', 'embed', 'style', 'audio', 'source', 'track', 'dialog']);
    const EMPTY = new Set(['area', 'br', 'col', 'hr', 'img', 'input', 'wbr']);
    const styled = css => css.replace(/url\(\s*(?:"([^"]*)"|'([^']*)'|([^)]*?))\s*\)/g, (_, a, b, c) => `url("${file((a ?? b ?? c).trim()) ?? 'data:,'}")`);
    const attributes = e => [...e.attributes].filter(({ name, value }) => !/^on|^(nonce|integrity|src|srcset|sizes|loading|action|formaction|ping|target|poster|autofocus|srcdoc|checked|selected|http-equiv|download|contenteditable|tabindex)$/i.test(name) && /^[\w:.-]+$/.test(name) && !(/^data-/.test(name) && value.length > 120))
      .flatMap(({ name, value }) => {
        if (name === 'style') return [[name, styled(value)]];
        if (name === 'background') return file(value) ? [[name, file(value)]] : [];
        if (/(^|:)href$/i.test(name)) return value.startsWith('#') ? [[name, value]] : e.localName === 'a' ? (web(value) ? [['href', web(value)]] : []) : [];
        return [[name, value]];
      });
    // Chromium says nothing where a rule sets several things at once from a variable and then one of them again (`font: var(--a); font-size: 1em`).
    // What the page shows there says it.
    const EMPTIED = /([\w-]+): ;/g;
    const said = (rule, root) => {
      const text = rule.cssText;
      if (!text.includes(': ;')) return text;
      if (!rule.selectorText) return rule.cssRules ? `${text.slice(0, text.indexOf('{'))}{${[...rule.cssRules].map(r => said(r, root)).join('\n')}}` : text;
      let now = null;
      try {
        const [first] = rule.selectorText.split(/,(?![^(]*\))/), part = first.match(/::[\w-]+/)?.[0];
        const e = root.querySelector(first.replace(/::?(hover|focus|active|focus-visible|focus-within|visited|before|after|placeholder|marker|selection)\b/g, '') || '*');
        now = e && getComputedStyle(e, part);
      } catch { /* a selector only for a part of its own */ }
      return text.replace(EMPTIED, (_, name) => { const value = now?.getPropertyValue(name); return value ? `${name}: ${value};` : ''; });
    };
    const sheet = (s, root) => {   // its address, or what is written in it
      try {
        if (s.disabled || s.media?.mediaText && !matchMedia(s.media.mediaText).matches) return [];
        if (s.href) return [{ url: s.href }];
        const written = s.ownerNode?.textContent ?? '';
        // Scripts can change it without a trace in what is written; as in Chromium, what is written counts only when it's still so.
        const now = [...s.cssRules];
        let isSame = false;
        if (written.trim()) try {
          const fresh = new CSSStyleSheet(); fresh.replaceSync(written);
          isSame = /@import/i.test(written) || fresh.cssRules.length === now.length;
        } catch { isSame = true; }
        return [{ css: isSame ? written : now.map(r => said(r, root)).join('\n') }];
      } catch { return []; }
    };
    const sheets = root => [...root.styleSheets, ...(root.adoptedStyleSheets ?? [])].flatMap(s => sheet(s, root));
    const box = (e, more = '') => { const { width, height } = e.getBoundingClientRect(); return `display:inline-block;width:${Math.round(width)}px;height:${Math.round(height)}px;max-width:100%;${more}`; };
    const shadows = [];
    // What lies over the page can't be closed without scripts. The rule for the middle of the window is Chromium's.
    const inTheWay = e => {
      const s = getComputedStyle(e);
      if (s.position !== 'fixed' || s.display === 'none' || e.querySelector('main, article')) return false;
      const r = e.getBoundingClientRect(), x = innerWidth / 2, y = innerHeight / 2;
      return Number(s.zIndex) >= 50 && r.left <= x && r.right >= x && r.top <= y && r.bottom >= y
        || /cookie|consent|gdpr|onetrust|didomi|paywall|backdrop(?!-)/i.test(`${e.id} ${e.getAttribute('class') ?? ''}`) && !e.querySelector('nav');
    };
    const shadowOf = e => { try { return chrome.dom.openOrClosedShadowRoot(e); } catch { return e.shadowRoot; } };
    const film = filmID();
    const source = img => (img.complete && img.naturalWidth > 1 && !isLarge(img) ? img.currentSrc || img.src : address(img));
    const write = (node, depth) => {
      if (node.nodeType === Node.TEXT_NODE) return escape(node.data);
      if (node.nodeType !== Node.ELEMENT_NODE || node === handle || depth > 200) return '';
      const name = node.localName;
      if (GONE.has(name) || node.hidden === true && getComputedStyle(node).display === 'none' || !/^[a-z][\w.-]*$/i.test(name)) return '';
      if (node.id === 'movie_player' && film) return `<img src="${file(`https://i.ytimg.com/vi/${film}/maxresdefault.jpg`)}" alt="" style="width:100%;height:100%;object-fit:cover">`;
      if (name === 'iframe') {
        const url = web(node.getAttribute('src') ?? '');
        return url && PLAYERS.test(new URL(url).hostname) ? `<a href="${escape(url)}" style="${box(node, 'background:#222;color:#fff;text-align:center;padding-top:20px;box-sizing:border-box')}">Watch on ${escape(new URL(url).hostname.replace(/^www\./, ''))}</a>` : '';
      }
      if (name === 'video' || name === 'canvas') {
        let still = name === 'video' ? file(node.getAttribute('poster')) : null;
        if (name === 'video' && !still && node.videoWidth) try {   // what it shows now, if the site lets that be read
          const c = document.createElement('canvas'), scale = Math.min(1, 1280 / node.videoWidth);
          c.width = node.videoWidth * scale; c.height = node.videoHeight * scale;
          c.getContext('2d').drawImage(node, 0, 0, c.width, c.height);
          still = c.toDataURL('image/jpeg', 0.8);
        } catch { /* another site's */ }
        if (name === 'canvas') try { const data = node.width * node.height < 4e6 ? node.toDataURL('image/webp', 0.8) : ''; still = data.length < 400_000 ? data : null; } catch { /* another site's */ }
        return `<${still ? 'img' : 'span'} class="${escape(node.getAttribute('class') ?? '')}" style="${box(node, `object-fit:cover;${name === 'video' ? 'background:#222' : ''}`)}"${still ? ` src="${still}" alt=""` : ''}>${still ? '' : '</span>'}`;
      }
      if (name === 'use') {   // an icon out of a file with many
        const [url, id] = (node.getAttribute('href') ?? node.getAttribute('xlink:href') ?? '').split('#');
        if (url && id && web(url)) {
          if (!sprites.includes(web(url))) sprites.push(web(url));
          return `<g class="${escape(node.getAttribute('class') ?? '')}">gist-use:${sprites.indexOf(web(url))}#${escape(encodeURIComponent(id))};</g>`;
        }
      }
      if (inTheWay(node)) return '';
      const own = attributes(node);
      if (name === 'img') { const src = file(source(node)); if (src) own.push(['src', src]);
        // A sharper file than the one shown would take more room.
        const { width, height } = node.getBoundingClientRect();
        if (src && width && !node.hasAttribute('width') && !node.hasAttribute('height') && node.hasAttribute('srcset')) own.push(['width', Math.round(width)], ['height', Math.round(height)]); }
      if (name === 'input') { if (node.type === 'password' || node.type === 'hidden') return ''; own.push(['value', node.value], ['disabled', '']); if (node.checked) own.push(['checked', '']); }
      if (name === 'option' && node.selected) own.push(['selected', '']);
      if (name === 'details' && node.open && !node.hasAttribute('open')) own.push(['open', '']);
      const start = `<${name}${own.map(([n, v]) => ` ${n}="${escape(v)}"`).join('')}>`;
      if (EMPTY.has(name)) return start;
      let inside = '';
      const shadow = shadowOf(node);
      if (shadow) {
        inside = `<template shadowrootmode="open"><style>gist-sheets:${shadows.push(sheets(shadow)) - 1}</style>${[...shadow.childNodes].map(n => write(n, depth + 1)).join('')}</template>`;
      }
      if (name === 'textarea') return `${start}${escape(node.value)}</${name}>`;
      return `${start}${inside}${[...node.childNodes].map(n => write(n, depth + 1)).join('')}</${name}>`;
    };
    // The largest first, for pages with more pictures than are taken: hundreds of tiny ones can come before a comic.
    const room = i => { const r = i.getBoundingClientRect(); return r.width * r.height; };
    for (const [i] of [...document.images].map(i => [i, room(i)]).filter(([, r]) => r > 0).sort((a, b) => b[1] - a[1])) file(source(i));
    const html = [...document.body.childNodes].map(n => write(n, 0)).join('');
    if (html.length > 6_000_000) return null;
    const all = performance.getEntriesByType('resource');   // browsers stop at 250: then all of them, so that the app sees the list isn't whole
    const loaded = all.filter(r => all.length >= 240 || /^(css|link|img|other|early-hints)$/.test(r.initiatorType)).map(r => r.name.slice(0, 2000));
    // Browsers don't say which fonts another site's style sheet loaded, but do say which are in use.
    const fonts = [...document.fonts].filter(f => f.status === 'loaded').map(f => ({ family: f.family, weight: f.weight, style: f.style, range: f.unicodeRange }));
    return { html, root: attributes(document.documentElement), body: attributes(document.body), sheets: sheets(document), shadows, files, sprites, fonts, loaded, width: innerWidth, quirks: document.compatMode === 'BackCompat' };
  };

  // ---- The handle ----
  const handle = document.createElement('div');
  const style = { all: 'initial', position: 'fixed', right: '0', top: '50%', transform: 'translateY(-50%)', 'z-index': '2147483647', padding: '10px 6px',
    'writing-mode': 'vertical-rl', font: '600 12px -apple-system, sans-serif', color: '#fff', background: 'rgba(60, 60, 67, .85)', 'border-radius': '8px 0 0 8px', cursor: 'grab', 'user-select': 'none',
    '-webkit-user-drag': 'element', 'max-height': '80vh' };
  for (const [name, value] of Object.entries(style)) handle.style.setProperty(name, value, 'important');
  handle.draggable = true;
  handle.title = 'Drag this into Gist to save the page';
  const say = text => { handle.textContent = text; };
  say('Drag to Gist');
  let calm;
  const tell = text => { say(text); clearTimeout(calm); calm = setTimeout(() => say('Drag to Gist'), 8000); };
  // YouTube gets the comments once they are on the screen. For a moment they are, though no one sees it.
  const getComments = () => {
    const comments = document.querySelector('ytd-comments#comments, ytd-comments');
    if (!filmID() || !comments || document.querySelector('ytd-comment-thread-renderer')) return;
    const was = comments.getAttribute('style'), end = Date.now() + 3000;
    comments.style.cssText = 'position: fixed; top: 0; left: 0; width: 400px; height: 600px; overflow: hidden; opacity: 0; pointer-events: none; z-index: -1';
    const check = setInterval(() => {
      if (Date.now() < end && !document.querySelector('ytd-comment-thread-renderer #content-text')) return;
      clearInterval(check);
      if (was === null) comments.removeAttribute('style'); else comments.setAttribute('style', was);
    }, 100);
  };
  handle.addEventListener('pointerenter', getComments);
  // YouTube keeps the data of the film it was opened with. For later ones, it's asked for when the pointer comes to the handle.
  const getFacts = async () => {
    const id = filmID();
    if (!id) return;
    filmFacts(id);
    if (!films.has(id)) try { readFilm(await (await fetch(`/watch?v=${id}`)).text(), id); } catch { /* what the page shows will do */ }
  };
  handle.addEventListener('pointerenter', getFacts);
  const give = set => {
    try {
      const page = describe();
      try { page.original = original(); } catch (error) { console.warn('Gist: without its own look.', error); }
      let json = JSON.stringify(page);
      if (json.length > 12_000_000) { delete page.original; json = JSON.stringify(page); }
      if (!page.content.length && !page.original || json.length > 12_000_000) tell('Only the link');
      else {
        set(TYPE, json);
        if (filmID() && !document.querySelector('ytd-comment-thread-renderer')) tell('Without comments: they weren’t loaded yet');
        if (document.querySelector('#comment_module') && !document.querySelector('.wcc_CommentItem__root')) tell('Without comments: they weren’t loaded yet');
        if (page.unread) tell(`${page.unread} pictures aren’t loaded: scroll to the end first`);
      }
    } catch (error) { console.warn('Gist: only the link comes along.', error); tell('Only the link'); }
    set('text/uri-list', location.href);
    set('text/plain', location.href);
  };
  handle.addEventListener('dragstart', event => {
    event.stopImmediatePropagation();
    give((type, value) => event.dataTransfer.setData(type, value));
    event.dataTransfer.effectAllowed = 'copyLink';
  }, true);
  gistAsk(() => { const pairs = [['application/x-gist-title', document.title]]; give((...pair) => pairs.push(pair)); return pairs; }, async () => {
    if (!filmID()) return;
    getComments();
    await getFacts();
    const comments = document.querySelector('ytd-comments#comments, ytd-comments');
    for (let n = 0; n < 30 && comments && !document.querySelector('ytd-comment-thread-renderer #content-text'); n++) await new Promise(next => setTimeout(next, 100));
  });
  const place = () => { if (!handle.isConnected && innerWidth >= 480) document.documentElement.append(handle); };
  place();
  window.navigation?.addEventListener('navigatesuccess', place);
})();
