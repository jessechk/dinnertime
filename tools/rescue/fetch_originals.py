#!/usr/bin/env python3
"""Download full-size original photos (about 2188x2188) from Mealime's image server.

The catalogue's photos are Mealime's 600x600 "presentation_" versions. Removing that prefix from the
URL gives the original upload. Reads build/catalogue/recipes.jsonl, saves to archive/photos-original/<id>.jpg.
1 request per second, resumable (skips files already saved), stops after 10 failures in a row.
"""
import json, os, sys, time, urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
OUT = f'{ROOT}/archive/photos-original'
os.makedirs(OUT, exist_ok=True)

todo = []
for r in map(json.loads, open(f'{ROOT}/build/catalogue/recipes.jsonl', encoding='utf-8')):
    url = (r.get('photo') or {}).get('source_url') or ''
    if 'presentation_' in url and not os.path.exists(f"{OUT}/{r['id']}.jpg"):
        todo.append((r['id'], url.replace('presentation_', '', 1)))

print('photos to fetch:', len(todo), flush=True)
fails = done = 0
for rid, url in todo:
    try:
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 (personal recipe archive)'})
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = resp.read()
        if len(data) > 5000:
            tmp = f'{OUT}/{rid}.jpg.part'
            open(tmp, 'wb').write(data)
            os.replace(tmp, f'{OUT}/{rid}.jpg')
            fails = 0
            done += 1
        else:
            print('too small', rid, len(data), flush=True)
    except Exception as e:
        fails += 1
        print('fail', rid, e, flush=True)
    if fails >= 10:
        sys.exit('stopping: too many failures in a row')
    if done and done % 100 == 0:
        print('saved', done, flush=True)
    time.sleep(1)
print('done, saved', done)
