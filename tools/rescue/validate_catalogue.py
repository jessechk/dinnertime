#!/usr/bin/env python3
"""Check every line of build/catalogue/recipes.jsonl against docs/catalogue.schema.json (a small stdlib validator: type, enum, const, required, properties, additionalProperties, items, minItems, pattern), plus cross-checks."""
import json, re, os, sys, collections
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
S = json.load(open(f'{ROOT}/docs/catalogue.schema.json')); errs = []
TY = {'string': str, 'number': (int, float), 'integer': int, 'boolean': bool, 'object': dict, 'array': list, 'null': type(None)}
def ok_type(v, t):
    ts = t if isinstance(t, list) else [t]
    return any(isinstance(v, TY[x]) and not (x in ('number', 'integer') and isinstance(v, bool)) for x in ts)
def chk(v, sc, path):
    if 'const' in sc and v != sc['const']: errs.append(f'{path}: {v!r} != {sc["const"]!r}')
    if 'enum' in sc and v not in sc['enum']: errs.append(f'{path}: {v!r} not in {sc["enum"]}')
    if 'type' in sc and not ok_type(v, sc['type']): errs.append(f'{path}: type {type(v).__name__} not {sc["type"]}'); return
    if 'pattern' in sc and isinstance(v, str) and not re.search(sc['pattern'], v): errs.append(f'{path}: {v!r} !~ {sc["pattern"]}')
    if isinstance(v, dict):
        for k in sc.get('required', []):
            if k not in v: errs.append(f'{path}: missing {k}')
        props = sc.get('properties', {})
        for k, x in v.items():
            if k in props: chk(x, props[k], f'{path}.{k}')
            elif sc.get('additionalProperties') is False: errs.append(f'{path}: unexpected {k}')
    if isinstance(v, list):
        if len(v) < sc.get('minItems', 0): errs.append(f'{path}: too few items')
        if 'items' in sc:
            for i, x in enumerate(v[:200]): chk(x, sc['items'], f'{path}[{i}]')
n = 0; ids = collections.Counter(); problems = []
for line in open(f'{ROOT}/build/catalogue/recipes.jsonl', encoding='utf-8'):
    r = json.loads(line); n += 1
    if r['source'] in ('limeaid', 'recipe_keeper_export') and 'scaled_from_2' not in r['flags']: errs.append(f"{r['id']}: 2-serving source not flagged scaled_from_2")
    ids[r['id']] += 1; before = len(errs); chk(r, S, r['id'])
    if r['photo']['file'] and not os.path.exists(f"{ROOT}/build/catalogue/{r['photo']['file']}"): errs.append(f"{r['id']}: photo file missing")
    for st in r['steps']:
        for u in st['uses']:
            if u['ingredient'] is not None and not (0 <= u['ingredient'] < len(r['ingredients'])): errs.append(f"{r['id']}: step uses bad ingredient index")
    for i in r['ingredients']:
        if i['quantity'] is not None and (i['quantity'] <= 0 or i['quantity'] > 1000): errs.append(f"{r['id']}: odd quantity {i['quantity']} {i['name']}")
        if i['staple'] != (i['quantity'] is None): errs.append(f"{r['id']}: staple flag mismatch {i['name']}")
dup = [k for k, c in ids.items() if c > 1]
print(f'{n} recipes checked | duplicate ids: {len(dup)} | problems: {len(errs)}')
for e in errs[:25]: print(' ', e)
sys.exit(1 if errs or dup else 0)
