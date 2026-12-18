#!/usr/bin/env python3
"""Download photos from Mealime's image server for catalogue recipes that have none (the export lacked them).
Reads build/catalogue/recipes.jsonl; saves to archive/photos-extra/<id>.jpg; the next build picks them up. 1 request/second, resumable."""
import json, os, sys, time, urllib.request, urllib.error
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..')); OUT = f'{ROOT}/archive/photos-extra'; os.makedirs(OUT, exist_ok=True)
todo = [r for r in map(json.loads, open(f'{ROOT}/build/catalogue/recipes.jsonl', encoding='utf-8')) if not r['photo']['file'] and r['photo']['source_url'] and not os.path.exists(f"{OUT}/{r['id']}.jpg")]
print('photos to fetch:', len(todo), flush=True); fails = 0
for r in todo:
    try:
        with urllib.request.urlopen(urllib.request.Request(r['photo']['source_url'], headers={'User-Agent': 'Mozilla/5.0 (personal recipe archive)'}), timeout=45) as resp: data = resp.read()
        if len(data) > 5000: open(f"{OUT}/{r['id']}.jpg", 'wb').write(data); fails = 0
    except Exception as e: fails += 1; print('fail', r['id'], e, flush=True)
    if fails >= 10: sys.exit('stopping: too many failures')
    time.sleep(1)
print('done')
