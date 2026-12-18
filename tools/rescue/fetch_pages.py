#!/usr/bin/env python3
"""Phase 1: save the live mealime.com page for one base variant of every recipe on the public list.

Resumable (skips pages already saved), rate limited, stops if the site starts failing.
Pages are stored exactly as served (gzip-compressed), in archive/mealime-live/pages/<variantId>.html.gz.
Usage: python3 -I tools/rescue/fetch_pages.py [--dry-run] [--limit N]
"""
import sys, re, json, gzip, time, os, urllib.request, urllib.error
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
A = f'{ROOT}/archive'; OUT = f'{A}/mealime-live'; PAGES = f'{OUT}/pages'
DELAY = 1.0; MAX_CONSEC_FAIL = 15
UA = 'Mozilla/5.0 (personal recipe archive; single-threaded, 1 request/second)'

def get(url, timeout=45):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r: return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, b''
    except Exception: return 0, b''

def next_data(html):
    m = re.search(r'id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    return json.loads(m[1])['props']['pageProps'] if m else None

def build_targets():
    idx = open(f'{A}/index/mealime-catalogue-2026-10-05.html', encoding='utf-8').read()
    variants = next_data(idx)['reducedVariants']
    sm = f'{OUT}/sitemap.xml'
    if not os.path.exists(sm):
        st, b = get('https://www.mealime.com/sitemap.xml')
        if st != 200: sys.exit(f'sitemap fetch failed: {st}')
        open(sm, 'wb').write(b)
    slug = {}
    for m in re.finditer(r'/recipes/([^/<\s]+)/(\d+)', open(sm, encoding='utf-8').read()): slug[int(m[2])] = m[1]
    for l in open(f'{A}/index/wayback-recipe-urls.txt'):
        m = re.search(r'/recipes/([^/?\s]+)/(\d+)', l)
        if m: slug.setdefault(int(m[2]), m[1])
    by = {}
    for v in variants: by.setdefault(v['recipeId'], []).append(v)
    rank = {'Default': 0, 'Classic': 1}
    targets, nourl = [], []
    for rid, vs in sorted(by.items()):
        vs = sorted(vs, key=lambda v: (rank.get(v['group_label'], 9), v['id']))
        pick = next((v for v in vs if v['id'] in slug), None)
        (targets if pick else nourl).append((rid, pick['id'], slug[pick['id']]) if pick else (rid, vs[0]['id'], vs[0]['name']))
    return targets, nourl

def main():
    dry = '--dry-run' in sys.argv
    limit = int(sys.argv[sys.argv.index('--limit') + 1]) if '--limit' in sys.argv else None
    os.makedirs(PAGES, exist_ok=True)
    targets, nourl = build_targets()
    todo = [t for t in targets if not os.path.exists(f'{PAGES}/{t[1]}.html.gz')]
    print(f'recipes on public list: {len(targets)+len(nourl)} | with a known page address: {len(targets)} | no address: {len(nourl)} | already saved: {len(targets)-len(todo)} | to fetch: {len(todo)}', flush=True)
    if dry: return
    log = open(f'{OUT}/log.jsonl', 'a'); fails = 0; done = 0
    for rid, vid, slug in todo[:limit]:
        url = f'https://www.mealime.com/recipes/{slug}/{vid}'
        st, body = get(url); ok = False; why = st
        if st == 200:
            pp = next_data(body.decode('utf-8', 'replace'))
            pr = (pp or {}).get('publishedRecipe')
            if pr and pr.get('id') == vid:
                with gzip.open(f'{PAGES}/{vid}.html.gz', 'wb') as f: f.write(body)
                ok = True
            else: why = 'no_recipe_data'
        log.write(json.dumps({'t': int(time.time()), 'recipe_id': rid, 'variant_id': vid, 'url': url, 'ok': ok, 'status': why}) + '\n'); log.flush()
        fails = 0 if ok else (fails + 1 if st in (0, 429) or st >= 500 else fails)
        done += 1
        if done % 25 == 0: print(f'{done}/{len(todo[:limit])} fetched', flush=True)
        if fails >= MAX_CONSEC_FAIL: sys.exit(f'STOPPING: {fails} failures in a row (last status {why}). Re-run to resume.')
        time.sleep(DELAY if st != 429 else 30)
    print('finished', flush=True)
main()
