const token = id => ((Number(id) / 1e15) * Math.PI).toString(36).replace(/(0+|\.)/g, '');
for (const id of ['1460323737035677698','1683920951807971329','1577827940087365632','1866564081654960566','1801350427246633122','1349129669258448897','560070183650213889','1291024229502361602']) {
  for (const t of [token(id), 'a']) {
  const r = await fetch(`https://cdn.syndication.twimg.com/tweet-result?id=${id}&lang=en&token=${t}`), text = await r.text(); let d = {}; try { d = JSON.parse(text); } catch {}
  console.log('https: ' + id, t, r.status, text.length, d.__typename, JSON.stringify((d.mediaDetails ?? []).map(m => [m.type, m.media_url_https, m.video_info?.variants?.map(v => [v.bitrate, v.url])])).slice(0, 700));
  }
}
