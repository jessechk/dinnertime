#!/usr/bin/env python3
"""Phase 2: fetch dinners that are not on Mealime's public list, using the page addresses in limeaid's file.

For each limeaid recipe we do not already hold:
  1. try the live page (works for hidden/Pro recipes that still have a website page; app-only recipes 404)
  2. from that page, find the US 4-serving version and fetch it from Mealime's recipe server (cdn-recipes)
Everything is saved exactly as served. Resumable; 1 request/second; stops if the site starts failing.
Usage: python3 -I tools/rescue/fetch_hidden.py [--limit N]
"""
import sys, re, json, gzip, time, os, html, glob, urllib.request, urllib.error
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
A = f'{ROOT}/archive'; OUT = f'{A}/mealime-live'; PAGES = f'{OUT}/pages'; CDN = f'{OUT}/cdn'
UA = 'Mozilla/5.0 (personal recipe archive; single-threaded, 1 request/second)'
norm = lambda s: re.sub(r'[^a-z0-9]', '', html.unescape(s).lower())

def get(url, timeout=45):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': UA}), timeout=timeout) as r: return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, b''
    except Exception: return 0, b''

def next_data(h):
    m = re.search(r'id="__NEXT_DATA__"[^>]*>(.*?)</script>', h, re.S)
    return json.loads(m[1])['props']['pageProps'] if m else None

def main():
    limit = int(sys.argv[sys.argv.index('--limit') + 1]) if '--limit' in sys.argv else None
    os.makedirs(CDN, exist_ok=True)
    have_names, have_ids = set(), set()
    for f in glob.glob(f'{PAGES}/*.gz'):
        p = next_data(gzip.open(f, 'rt', encoding='utf-8').read())
        have_names.add(norm(p['publishedRecipe']['name'])); have_ids.update(a['id'] for a in p['altVariants'])
    rows = [json.loads(l) for l in open(f'{A}/sources/limeaid/recipes.jsonl')]
    todo = [r for r in rows if norm(r['name']) not in have_names and int(r['mealime_id']) not in have_ids]
    log = open(f'{OUT}/log_hidden.jsonl', 'a'); done_ids = set()
    for l in open(f'{OUT}/log_hidden.jsonl'):
        d = json.loads(l); 
        if d.get('final'): done_ids.add(d['limeaid_id'])
    todo = [r for r in todo if int(r['mealime_id']) not in done_ids]
    print(f'limeaid recipes: {len(rows)} | still to try: {len(todo)}', flush=True)
    fails = 0; n = 0
    for r in todo[:limit]:
        lid = int(r['mealime_id']); rec = {'t': int(time.time()), 'limeaid_id': lid, 'slug': r['slug'], 'url': r['source_url']}
        st, body = get(r['source_url']); time.sleep(1)
        fails = fails + 1 if (st in (0, 402, 403, 429) or st >= 500) else 0
        if st == 200:
            h = body.decode('utf-8', 'replace'); p = next_data(h); pr = (p or {}).get('publishedRecipe')
            if pr and pr['id'] == lid:
                with gzip.open(f'{PAGES}/{lid}.html.gz', 'wb') as f: f.write(body)
                rec['page'] = 'saved'
                v4 = next((a for a in p['altVariants'] if a['serving_count'] == 4 and a['unit_family_id'] == 2), None)
                if v4 and not os.path.exists(f"{CDN}/{v4['id']}.json"):
                    s2, b2 = get(f"https://cdn-recipes.mealime.com/{v4['published_recipe_uuid']}.json"); time.sleep(1)
                    if s2 == 200 and json.loads(b2).get('id') == v4['id']:
                        open(f"{CDN}/{v4['id']}.json", 'wb').write(b2); rec['cdn'] = f"saved {v4['id']}"; rec['final'] = True
                    else: rec['cdn'] = f'fail {s2}'; fails += 1 if s2 in (0, 402, 403, 429) or s2 >= 500 else 0
                elif v4: rec['cdn'] = 'already'; rec['final'] = True
                else: rec['cdn'] = 'no_4_us_variant'; rec['final'] = True
            else: rec['page'] = 'no_recipe_data'
        elif st == 404: rec['page'] = 'app_only_404'; rec['final'] = True
        else: rec['page'] = f'error {st}'
        log.write(json.dumps(rec) + '\n'); log.flush(); n += 1
        if n % 25 == 0: print(f'{n}/{len(todo[:limit])}', flush=True)
        if fails >= 15: sys.exit(f'STOPPING: {fails} failures in a row. Re-run to resume.')
    print('finished', flush=True)
main()
