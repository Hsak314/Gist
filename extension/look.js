// The page as the site draws it: its parts without anything that runs, and which style sheets it uses. The app downloads those.
// `gist:3` stands for the fourth of `files`. Used by page.js, and by post.js for a post on X. Read by Sources/Original.swift.
// `source`: a picture's address. `skip`: what isn't part of the page. `only`: nothing but this, in the boxes it's in. `width`: of the window to show it in.
// `most`: of its pictures.
// `alone`: nothing but what lies `within` this, without the site's own styles: `html` puts it together, `css` is what it gets instead.
// Every part of a page has a number here, the same in both looks, so that Gist knows which belong together.
var gistNumber = (() => { const all = new WeakMap(); let last = 0; return e => all.get(e) ?? (all.set(e, ++last), last); })();
// The page as it is, for what may be read from it one day: nothing that runs, and nothing typed in or secret. Null if it's larger than `most`.
var gistSource = (root, most) => {
  const copy = document.implementation.createHTMLDocument('').importNode(root, true);   // there, nothing in it starts or loads
  for (const e of copy.querySelectorAll('script:not([type*="json"]), input[type="password"], meta[name*="csrf" i], meta[name*="token" i], [title^="Drag this into Gist to save"]')) e.remove();
  for (const e of copy.querySelectorAll('input[type="hidden"], [nonce]')) { e.removeAttribute('nonce'); if (e.localName === 'input') e.removeAttribute('value'); }
  const html = copy.outerHTML;
  return html.length > most ? null : `<!-- ${location.href.replaceAll('--', '%2D%2D')} ${new Date().toISOString()} -->\n${html}`;
};
var gistLook = ({ web, source, skip, film = null, players = null, only = null, alone = null, width = innerWidth, most = 400 }) => {
  const files = [], places = new Map(), sprites = [];
  const file = url => {
    if (!url) return null;
    if (/^data:image\//.test(url)) return url.length < 200_000 ? url : null;
    const u = web(url);
    if (!u || !places.has(u) && files.length >= most) return null;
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
  const write = (node, depth) => {
    if (node.nodeType === Node.TEXT_NODE) return escape(node.data);
    if (node.nodeType !== Node.ELEMENT_NODE || skip(node) || depth > 200) return '';
    const name = node.localName, number = `data-gist="${gistNumber(node)}"`;
    if (GONE.has(name) || node.hidden === true && getComputedStyle(node).display === 'none' || !/^[a-z][\w.-]*$/i.test(name)) return '';
    if (node.id === 'movie_player' && film) return `<img ${number} src="${file(`https://i.ytimg.com/vi/${film}/maxresdefault.jpg`)}" alt="" style="width:100%;height:100%;object-fit:cover">`;
    if (name === 'iframe') {
      const url = web(node.getAttribute('src') ?? '');
      return url && players?.test(new URL(url).hostname) ? `<a ${number} href="${escape(url)}" style="${box(node, 'background:#222;color:#fff;text-align:center;padding-top:20px;box-sizing:border-box')}">Watch on ${escape(new URL(url).hostname.replace(/^www\./, ''))}</a>` : '';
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
      return `<${still ? 'img' : 'span'} ${number} class="${escape(node.getAttribute('class') ?? '')}" style="${box(node, `object-fit:cover;${name === 'video' ? 'background:#222' : ''}`)}"${still ? ` src="${still}" alt=""` : ''}>${still ? '' : '</span>'}`;
    }
    if (name === 'use') {   // an icon out of a file with many
      const [url, id] = (node.getAttribute('href') ?? node.getAttribute('xlink:href') ?? '').split('#');
      if (url && id && web(url)) {
        if (!sprites.includes(web(url))) sprites.push(web(url));
        return `<g class="${escape(node.getAttribute('class') ?? '')}">gist-use:${sprites.indexOf(web(url))}#${escape(encodeURIComponent(id))};</g>`;
      }
    }
    if (only && node !== only && node.contains(only)) return `<${name}${attributes(node).map(([n, v]) => ` ${n}="${escape(v)}"`).join('')} ${number}>${write([...node.children].find(n => n.contains(only)), depth + 1)}</${name}>`;
    if (inTheWay(node)) return '';
    const own = attributes(node);
    if (name === 'img') { const src = file(source(node)); if (src) own.push(['src', src]);
      // A sharper file than the one shown would take more room.
      const { width, height } = node.getBoundingClientRect();
      if (src && width && !node.hasAttribute('width') && !node.hasAttribute('height') && node.hasAttribute('srcset')) own.push(['width', Math.round(width)], ['height', Math.round(height)]); }
    if (name === 'input') { if (node.type === 'password' || node.type === 'hidden') return ''; own.push(['value', node.value], ['disabled', '']); if (node.checked) own.push(['checked', '']); }
    if (name === 'option' && node.selected) own.push(['selected', '']);
    if (name === 'details' && node.open && !node.hasAttribute('open')) own.push(['open', '']);
    const start = `<${name}${own.map(([n, v]) => ` ${n}="${escape(v)}"`).join('')} ${number}>`;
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
  for (const [i] of [...(only ?? alone?.within ?? document).querySelectorAll('img')].map(i => [i, room(i)]).filter(([, r]) => r > 0).sort((a, b) => b[1] - a[1])) file(source(i));
  let html = alone ? alone.html(node => write(node, 0), escape) : (only ? [...document.body.children].filter(n => n.contains(only)) : [...document.body.childNodes]).map(n => write(n, 0)).join('');
  if (only) {   // icons and their colours that are kept elsewhere in the page
    const taken = new Set();
    let drawn = '';
    for (let more = true; more && taken.size < 500;) {
      more = false;
      for (const [, id] of [...(html + drawn).matchAll(/(?:href="|url\((?:&quot;|["'])?)#([\w:.-]+)/g)]) {
        if (taken.has(id)) continue;
        taken.add(id);
        const e = document.getElementById(id);
        if (e instanceof SVGElement && !only.contains(e)) { drawn += write(e, 0); more = true; }
      }
    }
    if (drawn) html += `<svg width="0" height="0" aria-hidden="true" style="position:absolute">${drawn}</svg>`;
  }
  if (html.length > 6_000_000) return null;
  const all = performance.getEntriesByType('resource');   // browsers stop at 250: then all of them, so that the app sees the list isn't whole
  const loaded = all.filter(r => all.length >= 240 || /^(css|link|img|other|early-hints)$/.test(r.initiatorType)).map(r => r.name.slice(0, 2000));
  // Browsers don't say which fonts another site's style sheet loaded, but do say which are in use.
  const fonts = [...document.fonts].filter(f => f.status === 'loaded').map(f => ({ family: f.family, weight: f.weight, style: f.style, range: f.unicodeRange }));
  if (alone) return { html, root: [], body: [], sheets: [{ css: alone.css }, ...[...document.styleSheets].filter(s => alone.within.contains(s.ownerNode)).flatMap(s => sheet(s, document))], shadows, files, sprites, fonts: [], loaded, width };
  return { html, root: attributes(document.documentElement), body: attributes(document.body), sheets: sheets(document), shadows, files, sprites, fonts, loaded, width, quirks: document.compatMode === 'BackCompat' };
};
