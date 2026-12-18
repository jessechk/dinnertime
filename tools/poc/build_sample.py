#!/usr/bin/env python3
"""Build the proof-of-concept sample: about 30 varied recipes plus photos, bundled into the iOS app.

Reads build/catalogue/recipes.jsonl. Writes apps/ios/Dinnertime/SampleData/ (git-ignored: Mealime's content):
  recipes.json      list of recipes in the catalogue format, with plural fixes applied to display text
  photos/<id>.jpg   about 1290 px wide (iPhone full width at 3x), from the full-size originals when possible

Photo colours are worked out in the app (Swift), so one implementation serves the catalogue and your own photos.
"""
import json, os, random, re, subprocess, sys, urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
OUT = f'{ROOT}/apps/ios/Dinnertime/SampleData'
ORIGINALS = f'{ROOT}/archive/photos-original'
COUNT_MEALIME, COUNT_LIMEAID = 27, 3

# Singular unit -> plural, used when the amount is more than 1. Temporary: belongs in build_catalogue.py.
PLURAL = {'cup': 'cups', 'can': 'cans', 'clove': 'cloves', 'pkg': 'pkgs', 'jar': 'jars', 'bag': 'bags',
          'slice': 'slices', 'stick': 'sticks', 'head': 'heads', 'bunch': 'bunches', 'block': 'blocks',
          'piece': 'pieces', 'pint': 'pints', 'bottle': 'bottles', 'box': 'boxes', 'container': 'containers',
          'sprig': 'sprigs', 'stalk': 'stalks', 'fillet': 'fillets', 'link': 'links', 'loaf': 'loaves'}
SINGULAR = {v: k for k, v in PLURAL.items()}
FRACTIONS = '¼½¾⅓⅔⅛⅜⅝⅞'
AMOUNT = re.compile(rf'^(\d+(?:\s*[{FRACTIONS}])?|[{FRACTIONS}])\s+(?:(small|medium|large)\s+)?([a-z]+)\b')


def amount_value(text):
    whole = re.match(r'\d+', text)
    value = int(whole.group()) if whole else 0
    frac = {'¼': .25, '½': .5, '¾': .75, '⅓': 1 / 3, '⅔': 2 / 3, '⅛': .125, '⅜': .375, '⅝': .625, '⅞': .875}
    for ch in text:
        value += frac.get(ch, 0)
    return value


def fix_plural(display):
    """'4 cup squash' -> '4 cups squash'; '½ cups' -> '½ cup'. Leaves anything it doesn't recognise alone."""
    m = AMOUNT.match(display)
    if not m:
        return display
    amount, size, unit = m.group(1), m.group(2), m.group(3)
    many = amount_value(amount) > 1
    new = PLURAL.get(unit, unit) if many else SINGULAR.get(unit, unit)
    if new == unit:
        return display
    start = m.start(3)
    return display[:start] + new + display[m.end(3):]


def pick(recipes):
    rng = random.Random(7)
    mealime = [r for r in recipes if r['amounts_quality'] == 'original' and r['photo'].get('file')
               and 'presentation_' in (r['photo'].get('source_url') or '') and 6 <= len(r['steps']) <= 16]
    by_cuisine = {}
    for r in sorted(mealime, key=lambda r: r['id']):
        by_cuisine.setdefault(r['cuisine'] or 'Other', []).append(r)
    for group in by_cuisine.values():
        rng.shuffle(group)
    chosen, groups = [], sorted(by_cuisine.values(), key=len, reverse=True)
    while len(chosen) < COUNT_MEALIME:  # round robin across cuisines for variety of food and colour
        for group in groups:
            if group and len(chosen) < COUNT_MEALIME:
                chosen.append(group.pop())
    limeaid = sorted([r for r in recipes if r['source'] == 'limeaid' and r['photo'].get('file')], key=lambda r: r['id'])
    rng.shuffle(limeaid)
    return chosen + limeaid[:COUNT_LIMEAID]


def original_photo(r):
    path = f"{ORIGINALS}/{r['id']}.jpg"
    if os.path.exists(path):
        return path
    url = (r['photo'].get('source_url') or '')
    if 'presentation_' not in url:
        return None
    os.makedirs(ORIGINALS, exist_ok=True)
    req = urllib.request.Request(url.replace('presentation_', '', 1), headers={'User-Agent': 'Mozilla/5.0 (personal recipe archive)'})
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = resp.read()
    except Exception as e:
        print('original failed', r['id'], e)
        return None
    open(path + '.part', 'wb').write(data)
    os.replace(path + '.part', path)
    return path


def main():
    recipes = [json.loads(l) for l in open(f'{ROOT}/build/catalogue/recipes.jsonl', encoding='utf-8')]
    chosen = pick(recipes)
    os.makedirs(f'{OUT}/photos', exist_ok=True)
    fixes = 0
    for r in chosen:
        for i in r['ingredients']:
            new = fix_plural(i['display']); fixes += new != i['display']; i['display'] = new
        for s in r['steps']:
            for u in s['uses']:
                new = fix_plural(u['display']); fixes += new != u['display']; u['display'] = new
        r.pop('mealime', None)
        r['nutrition'] = {'summary': (r.get('nutrition') or {}).get('summary')}
        src = original_photo(r) or f"{ROOT}/build/catalogue/{r['photo']['file']}"
        dest = f"{OUT}/photos/{r['id']}.jpg"
        subprocess.run(['sips', '-Z', '1290', '-s', 'format', 'jpeg', '-s', 'formatOptions', '80', src, '--out', dest],
                       check=True, capture_output=True)
        r['photo'] = {'file': f"photos/{r['id']}.jpg", 'full_size': src.startswith(ORIGINALS)}
    json.dump(chosen, open(f'{OUT}/recipes.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    print(f"{len(chosen)} recipes, {sum(r['photo']['full_size'] for r in chosen)} full-size photos, {fixes} plural fixes")
    for r in chosen:
        print(f"  {r['source']:13} {(r['cuisine'] or '-'):18} {r['name']}")


if __name__ == '__main__':
    sys.exit(main())
