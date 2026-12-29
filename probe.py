import json, urllib.request, urllib.error, math
UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15'
def get(url, head={}, method='GET'):
    r=urllib.request.Request(url, headers={'User-Agent':UA, **head}, method=method)
    try:
        with urllib.request.urlopen(r, timeout=15) as f: return f.status, f.headers.get('content-type'), f.read() if method=='GET' else b''
    except urllib.error.HTTPError as e: return e.code, e.headers.get('content-type'), e.read()[:300]
    except Exception as e: return 0, str(e), b''
def shape(v, d=0):
    if isinstance(v, dict): return {k: shape(x, d+1) for k, x in list(v.items())[:40]} if d<3 else '{}'
    if isinstance(v, list): return [len(v)] + ([shape(v[0], d+1)] if v else [])
    return v if isinstance(v,(int,bool)) else str(v)[:30]
def show(name, url, head={}):
    s,t,b=get(url, head); print('\n##', name, s, t, len(b))
    try: j=json.loads(b); print(json.dumps(shape(j))[:1800]); return j
    except Exception: print(b[:150]); return None
id='1460323737035677698'
def b36(x):
    digits='0123456789abcdefghijklmnopqrstuvwxyz'; n=int(x); f=x-n; s=''
    while n: s=digits[n%36]+s; n//=36
    s+='.'
    for _ in range(11): f*=36; s+=digits[int(f)]; f-=int(f)
    return s
tok=b36(int(id)/1e15*math.pi).replace('0','').replace('.','')
show('X embed data', f'https://cdn.syndication.twimg.com/tweet-result?id={id}&lang=en&token={tok}')
show('X embed data, first tweet', 'https://cdn.syndication.twimg.com/tweet-result?id=20&lang=en&token=a')
s,t,b=get(f'https://x.com/i/status/{id}'); print('\n## x.com page', s, t, len(b))
show('X oembed', 'https://publish.twitter.com/oembed?url=https://twitter.com/jack/status/20')
for h in ('www','old','api'):
    j=show(f'reddit list {h}', f'https://{h}.reddit.com/r/videos/top.json?t=year&limit=2&raw_json=1')
    if j and 'data' in j:
        p=j['data']['children'][0]['data']['permalink']; show('reddit post', f'https://{h}.reddit.com{p}.json?limit=20&depth=1&raw_json=1'); break
s,t,b=get('https://www.reddit.com/r/videos/top.rss?t=year&limit=2'); print('\n## reddit rss', s, t, len(b))
a=show('redgifs token','https://api.redgifs.com/v2/auth/temporary')
if a and a.get('token'):
    h={'Authorization':'Bearer '+a['token']}
    s,t,b=get('https://api.redgifs.com/v2/feeds/trending/popular?count=1',h); print('\n## redgifs feed',s,len(b))
    try:
        g=json.loads(b)['gifs'][0]; s,t,b=get('https://api.redgifs.com/v2/gifs/'+g['id'],h); q=json.loads(b)['gif']
        print('one', s, sorted(q), sorted(q['urls'])); print('file', get(q['urls'].get('hd') or q['urls']['sd'],method='HEAD')[:2])
    except Exception as e: print('no', e, b[:200])
