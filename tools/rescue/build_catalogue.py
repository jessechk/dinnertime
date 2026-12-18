#!/usr/bin/env python3
"""Build build/catalogue/ from the raw files in archive/. Deterministic; safe to re-run. See docs/CATALOGUE-FORMAT.md."""
import sys, os, re, json, gzip, glob, html, csv, shutil, hashlib, time, collections
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
A = f'{ROOT}/archive'; LIVE = f'{A}/mealime-live'; OUT = f'{ROOT}/build/catalogue'
EXPORT = f'{ROOT}/RecipeKeeper_20261007_113505'
norm = lambda s: re.sub(r'[^a-z0-9]', '', html.unescape(s).lower())

FR = {'⅛':1/8,'¼':1/4,'⅓':1/3,'⅜':3/8,'½':1/2,'⅝':5/8,'⅔':2/3,'¾':3/4,'⅞':7/8,'⅙':1/6,'⅚':5/6,'⅐':1/7,'⅑':1/9,'⅒':1/10,'⅕':1/5,'⅖':2/5,'⅗':3/5,'⅘':4/5}
G = ''.join(FR)
NUM = re.compile(rf'^\s*(about\s+)?(?:(\d+)\s+(\d+)/(\d+)|(\d+)/(\d+)|(\d+(?:\.\d+)?)\s*([{G}])?|([{G}]))')
def parse_qty(s):
    """-> (value|None, rest_of_string, prefix_text) ; value is a float"""
    m = NUM.match(s)
    if not m: return None, s, ''
    if m[2]: v = int(m[2]) + int(m[3]) / int(m[4])
    elif m[5]: v = int(m[5]) / int(m[6])
    elif m[7]: v = float(m[7]) + (FR[m[8]] if m[8] else 0)
    else: v = FR[m[9]]
    return v, s[m.end():], (m[1] or '')
GL = {1/8:'⅛',1/4:'¼',1/3:'⅓',3/8:'⅜',1/2:'½',5/8:'⅝',2/3:'⅔',3/4:'¾',7/8:'⅞',1/6:'⅙',5/6:'⅚'}
def fmt(v):
    if v is None: return ''
    whole = int(v + 1e-9); frac = v - whole
    if abs(frac) < 0.012: return str(whole)
    for f, g in GL.items():
        if abs(frac - f) < 0.012: return (f'{whole} ' if whole else '') + g
    if abs(frac - 1) < 0.012: return str(whole + 1)
    return f'{v:.2f}'.rstrip('0').rstrip('.')
PLUR = {'pkg':'pkgs','cup':'cups','clove':'cloves','head':'heads','bunch':'bunches','can':'cans','slice':'slices','stick':'sticks','stalk':'stalks','sprig':'sprigs','jar':'jars','bag':'bags','piece':'pieces','container':'containers','bottle':'bottles','fillet':'fillets','sheet':'sheets'}
UNITS = ('fl oz','tsp','tbsp','cups','cup','oz','lb','kg','ml','g','l','pkgs','pkg','cans','can','cloves','clove','heads','head','bunches','bunch','slices','slice','sticks','stick','stalks','stalk','sprigs','sprig','jars','jar','bags','bag','pieces','piece','pinch','dash','small','medium','large')

UW = ('fl oz','tsp','tbsp','cups','cup','oz','lbs','lb','kg','ml','g','l','pkgs','pkg','cans','can','cloves','clove','heads','head','bunches','bunch','slices','slice','sticks','stick','stalks','stalk','sprigs','sprig','jars','jar','bags','bag','pieces','piece','pinch','dash','fillets','fillet','sheets','sheet','containers','container','bottles','bottle','block','blocks','box','carton','tub','packet','loaf')
UNIT_RE = re.compile(r'^(?:((?:small|medium|large)\s+)?(' + '|'.join(sorted(UW, key=len, reverse=True)) + r')\b|(small|medium|large)\b)\s*(.*)$', re.I | re.S)
def split_unit(rest):
    """text after the number -> (package_size|None, unit|None, name_rest). Mealime writes '(5 oz) pkg baby spinach', 'small bunch X', 'lb Y', 'tomatoes'."""
    rest = rest.strip(); pkg = None
    m = re.match(r'^\(([^)]*)\)\s*(.*)$', rest, re.S)
    if m: pkg, rest = m[1], m[2]
    m = UNIT_RE.match(rest)
    if m: return pkg, ((m[1] or '') + (m[2] or m[3])).strip(), m[4].strip()
    return pkg, None, rest.strip()
def plural_unit(u, q):
    if not u or q is None or q <= 1: return u
    parts = u.split(' '); parts[-1] = PLUR.get(parts[-1], parts[-1]); return ' '.join(parts)
def make_display(q, pkg, unit, name):
    return ' '.join(x for x in [fmt(q), f'({pkg})' if pkg else '', unit or '', name] if x)

def scale_num(text, k):
    """Scale the number at the start of text, keeping the whitespace that followed it."""
    m = NUM.match(text)
    if not m: return None
    v, rest, pre = parse_qty(text); had = text[m.end() - 1:m.end()].isspace()
    return v, pre + fmt(v * k) + (' ' if had else '') + rest
def scale_line(line, k):
    """Scale the amount at the start of a step-ingredient line, and an equivalence like '8 fl oz (1 cup)'. A '(5 oz)' package size straight after the number is kept."""
    r = scale_num(line, k)
    if r is None: return line
    v, out = r
    m0 = NUM.match(line); after = line[m0.end():].lstrip()
    if after.startswith('('): return out
    nv = v * k; head = out[:len(out) - len(line[m0.end():])] if False else None
    mm = re.match(r'^(.*?)([A-Za-z][A-Za-z ]*?)\s?\(([^)]*)\)(.*)$', out, re.S)
    if mm and '=' not in mm[3] and NUM.match(mm[3]) and not mm[1].strip().endswith('('):
        inner = scale_num(mm[3], k)
        if inner: out = f'{mm[1]}{mm[2]} ({inner[1]}){mm[4]}'
    # pluralise a following unit word ('2 clove garlic' -> '2 cloves garlic')
    pm = re.match(r'^(.*?\d[^A-Za-z]*(?:small |medium |large )?)(clove|head|bunch|can|slice|stick|stalk|sprig|jar|bag|piece|fillet|cup)\b(.*)$', out, re.S)
    if pm and nv > 1 and '(' not in pm.group(1): out = pm.group(1) + PLUR[pm.group(2)] + pm.group(3)
    return out


# ---- export-only recipes: 2-serving, metric-ish, odd fractions -> 4-serving US
GRID = [i / 8 for i in range(1, 17)] + [1/3, 2/3]
def snap(v, step=None):
    """Round to a cooking-friendly fraction (eighths, thirds) or to a multiple of step."""
    if step: return max(step, round(v / step) * step)
    if v >= 4: return float(round(v))
    whole = int(v); frac = v - whole
    best = min([0, 1] + [g for g in GRID if g < 1], key=lambda g: abs(g - frac)); out = whole + best
    return out if out > 0 else 1/8
def _singular(u):
    if not u: return u
    inv = {v: k for k, v in PLUR.items()}; inv.update({'pkgs': 'pkg', 'lbs': 'lb'})
    parts = u.split(' '); parts[-1] = inv.get(parts[-1], parts[-1]); return ' '.join(parts)
def metric_to_us(v, unit):
    """(value, 'g'|'kg'|'ml'|'l') -> (value, US unit); other units returned unchanged."""
    u = (unit or '').lower()
    if u in ('kg', 'l'): v, u = v * 1000, {'kg': 'g', 'l': 'ml'}[u]
    if u == 'g':
        oz = v / 28.3495
        if oz >= 14: return snap(oz / 16, 0.25), 'lb'
        return snap(oz, 0.25 if oz < 2 else 0.5), 'oz'
    if u == 'ml':
        if v < 14: return snap(v / 4.929), 'tsp'
        if v < 55: return snap(v / 14.787), 'tbsp'
        return snap(v / 236.59), 'cup'
    return v, unit
def pkg_to_us(pkg):
    if not pkg: return pkg
    m = re.match(r'^\s*([\d.]+)\s*(g|kg|ml|l)\s*$', pkg, re.I)
    if not m: return pkg
    v, u = metric_to_us(float(m[1]), m[2]); return f"{fmt(v)} {'fl oz' if u == 'cup' and False else u}"
def clean_export(line, k=2.0):
    """Export line (2 servings, metric/odd fractions) -> (quantity, package_size, unit, name, display) for 4 servings in US units. None if no amount."""
    v, rest, _ = parse_qty(line)
    if v is None: return None
    pkg, unit, name = split_unit(rest); pkg = pkg_to_us(pkg)
    v = v * k
    if (unit or '').lower() in ('g', 'kg', 'ml', 'l'): v, unit = metric_to_us(v, unit)
    else: v = snap(v)
    unit = plural_unit(_singular(unit), v) if unit else unit
    return round(v, 4), pkg, unit, name, make_display(v, pkg, unit, name)

def nutrition_summary(d, src):
    if src == 'mealime':
        mp = dict(calories='energy', protein_g='protein', carbs_g='carbs', fat_g='fat', saturated_fat_g='saturated', fiber_g='fiber', sugars_g='sugars', sodium_mg='sodium', cholesterol_mg='cholesterol')
        return {k: (round(float(d[v]), 1) if d.get(v) is not None else None) for k, v in mp.items()}
    mp = dict(calories='Calories', protein_g='Protein', carbs_g='TotalCarbohydrate', fat_g='TotalFat', saturated_fat_g='SaturatedFat', fiber_g='DietaryFiber', sugars_g='Sugars', sodium_mg='Sodium', cholesterol_mg='Cholesterol')
    def f(x):
        try: return float(re.sub(r'[^0-9.]', '', x)) if x not in (None, '') else None
        except ValueError: return None
    return {k: f(d.get(v)) for k, v in mp.items()}

def next_data(h):
    m = re.search(r'id="__NEXT_DATA__"[^>]*>(.*?)</script>', h, re.S)
    return json.loads(m[1])['props']['pageProps'] if m else None

def ingredients_from_mealime(items, k=1.0):
    out = []
    for li in items:
        q = li['quantity'].strip(); name = li['ingredient_name'].strip()
        if not q: out.append(dict(name=name, quantity=None, unit=None, package_size=None, display=name, staple=True)); continue
        v, rest, _ = parse_qty(q)
        if v is None: out.append(dict(name=name, quantity=None, unit=None, package_size=None, display=f'{q} {name}', staple=False)); continue
        pkg, unit, _ = split_unit(rest); v *= k
        out.append(dict(name=name, quantity=round(v, 4), unit=unit, package_size=pkg, display=make_display(v, pkg, unit, name), staple=False))
    return out

def steps_from(texts_and_lines, ingredients, k=1.0, fix=None):
    steps = []
    names = sorted(((i, ing['name'].lower()) for i, ing in enumerate(ingredients)), key=lambda t: -len(t[1]))
    for text, lines in texts_and_lines:
        uses = []
        for line in lines:
            line = line.replace('\r', '').strip()
            if not line: continue
            if fix: line = (lambda c: c[4] if c else line)(fix(line))
            elif k != 1.0: line = scale_line(line, k)
            v, rest, _ = parse_qty(line); low = line.lower(); idx = None; unit = None
            for i, nm in names:
                if nm in low:
                    idx = i; before = low[:low.rfind(nm)]; _, r2, _ = parse_qty(line[:len(before)]) if v is not None else (None, '', '')
                    unit = split_unit(r2)[1] if v is not None else None; break
            uses.append(dict(ingredient=idx, quantity=None if v is None else round(v, 4), unit=unit, display=line))
        steps.append(dict(text=text.replace('\r', '').strip(), uses=uses))
    return steps

import unicodedata, difflib
def stem_name(name):
    n = unicodedata.normalize('NFKD', html.unescape(name).replace('n╠â', 'ñ')); n = ''.join(c for c in n if not unicodedata.combining(c)).lower()
    toks = [t[:-1] if len(t) > 3 and t.endswith('s') and not t.endswith('ss') else t for t in re.findall(r'[a-z0-9]+', n.replace('&', ' '))]
    return ' '.join(toks)
NOT_DINNER = re.compile(r'\b(crisp|cobbler|cake|cupcakes?|cookies?|brownies?|pie|pudding|ice cream|sundae|parfait|crumble|mousse|cheesecake|fudge|truffles?|pancakes?|waffles?|oatmeal|porridge|granola|smoothie|french toast|breakfast|muffins?|scones?|biscotti|popsicles?|dessert|fool|crostata|whipped (?:cream|honey)|caramel|baked (?:apples|pears)|fruit salad|strawberries|apple wedges|yogurt bowl|cinnamon-sugar|goat cheese (?:plate|balls)|toasts?|huevos|fried egg|scrambled egg)\b', re.I)

def slugify(name):
    s = html.unescape(name).lower().replace('&', ' ').replace("'", '').replace('’', '')
    s = re.sub(r'\b(with|a|an|and|of)\b', ' ', s)
    s = re.sub(r'[^a-z0-9]+', '-', s).strip('-')
    return s

def main():
    t0 = time.time(); os.makedirs(f'{OUT}/photos', exist_ok=True)
    for f in glob.glob(f'{OUT}/photos/*'): os.remove(f)
    # ---- load Mealime pages and recipe-server files
    pages = collections.defaultdict(dict)   # recipe_id -> {(servings,units): (page, recipe)}
    for f in sorted(glob.glob(f'{LIVE}/pages/*.gz')):
        p = next_data(gzip.open(f, 'rt', encoding='utf-8').read()); r = p['publishedRecipe']
        pages[r['recipe_id']][(r['serving_count'], r['units'])] = (p, r)
    cdn = {}
    for f in glob.glob(f'{LIVE}/cdn/*.json'):
        d = json.load(open(f, encoding='utf-8')); cdn[d['id']] = d
    app_only = set(); unfetched = []
    if os.path.exists(f'{LIVE}/log_hidden.jsonl'):
        for l in open(f'{LIVE}/log_hidden.jsonl'):
            d = json.loads(l)
            if d.get('page') == 'app_only_404': app_only.add(d['limeaid_id'])
    # ---- export (photos, nutrition, last-resort recipes)
    ex = {}
    for b in open(f'{EXPORT}/recipes.html', encoding='utf-8', errors='replace').read().split('<div class="recipe-details">')[1:]:
        name = html.unescape(re.search(r'itemprop="name">(.*?)</h2>', b, re.S)[1]).strip()
        meta = lambda k: (lambda m: html.unescape(m[1]) if m else None)(re.search(r'<meta content="([^"]*)" itemprop="%s"' % k, b))
        ing = [html.unescape(x).strip() for x in re.findall(r'<p>(.*?)</p>', re.search(r'recipeIngredients">(.*?)</div>', b, re.S)[1], re.S)]
        d = re.search(r'recipeDirections">(.*?)</div>', b, re.S)[1]
        steps, cur = [], None
        for p in re.findall(r'<p>(.*?)</p>', d, re.S):
            p = html.unescape(p).replace('\xa0', ' ').strip()
            if re.match(r'Step \d+:', p): cur = [re.sub(r'^Step \d+:\s*', '', p), []]; steps.append(cur)
            elif p and p != 'Ingredients:' and cur: cur[1].append(p)
        pt = re.search(r'content="PT(?:(\d+)H)?(?:(\d+)M)?[^"]*" itemprop="prepTime"', b)
        ex[norm(name)] = dict(name=name, course=(re.search(r'recipeCourse">(.*?)</span>', b) or [0, ''])[1], img=(re.search(r'<img src="(images/[^"]+)"', b) or [0, None])[1],
            ing=ing, steps=steps, minutes=(int(pt[1] or 0) * 60 + int(pt[2] or 0)) if pt else None,
            nut={k: meta('recipeNut' + k) for k in ('Calories', 'Protein', 'TotalFat', 'TotalCarbohydrate', 'Sodium', 'DietaryFiber', 'SaturatedFat', 'Sugars', 'Cholesterol')})
    # ---- build records
    recs, used_ids, known_names, excluded_names, excluded_display = [], set(), set(), set(), []
    def uid(base):
        s, n = base, 2
        while s in used_ids: s = f'{base}-{n}'; n += 1
        used_ids.add(s); return s
    def base_rec(**kw):
        d = dict(schema_version=1, base_servings=4, unit_system='US', scaled_from_servings=None, flags=[]); d.update(kw); return d
    for rid in sorted(pages):
        g = pages[rid]; meta_page, meta_r = next(iter(g.values()))
        cat = meta_page['schemaMetadata']['category']; known_names.add(norm(meta_r['name']))
        if cat not in ('Dinner', 'Simple'): excluded_names.add(norm(meta_r['name'])); excluded_display.append(html.unescape(meta_r['name'])); continue
        alt = {a['id']: a for a in meta_page['altVariants']}
        if (4, 'US') in g: page, r = g[(4, 'US')]; src, k, content, scaled = 'mealime_page', 1.0, r, None
        else:
            v4 = next((a for a in meta_page['altVariants'] if a['serving_count'] == 4 and a['unit_family_id'] == 2), None)
            if v4 and v4['id'] in cdn: r = cdn[v4['id']]; src, k, scaled = 'mealime_cdn', 1.0, None
            elif (2, 'US') in g: r = g[(2, 'US')][1]; src, k, scaled = 'mealime_page', 2.0, 2
            else: unfetched.append(meta_r['name']); continue
            content = r
        va = alt.get(r['id']) or alt.get(meta_r['id']) or {}
        ings = ingredients_from_mealime(content['line_items'], k)
        steps = steps_from([(s['primary_message'], (s['secondary_message'] or '').split('\n')) for s in content['instructions']], ings, k)
        nut = content.get('nutrition') or {}
        rec = base_rec(id=uid(slugify(meta_r['slug'].replace('-', ' ')) if False else meta_r['slug']), name=html.unescape(meta_r['name']), category=cat, category_source='mealime',
            description=meta_page['schemaMetadata'].get('description') or None, cuisine=meta_page['schemaMetadata'].get('cuisine') or None, keywords=meta_page['schemaMetadata'].get('keywords') or [],
            amounts_quality='original' if k == 1.0 else 'scaled_from_2', time_minutes=content.get('cooking_minutes'),
            ingredients=ings, steps=steps, cookware=[c['name'] for c in content.get('cookwares', [])],
            nutrition=dict(source='mealime', per='serving', summary=nutrition_summary(nut, 'mealime'), full=nut) if nut else None,
            photo=dict(file=None, source_url=content.get('presentation_image_url')), source=src,
            mealime=dict(recipe_id=rid, variant_id=r['id'], limeaid_variant_id=None, slug=meta_r['slug'], is_pro=va.get('is_pro'), ruleset=va.get('ruleset'), rating=va.get('average_rating'), rating_count=va.get('rating_count'),
                allowed_type_ids=va.get('allowed_type_ids', []), violated_restriction_ids=va.get('violated_restriction_ids', []),
                variants=[dict(id=a['id'], group=a['group_label'], servings=a['serving_count'], unit_family_id=a['unit_family_id'], is_pro=a['is_pro'], uuid=a['published_recipe_uuid']) for a in meta_page['altVariants']]))
        if scaled: rec['scaled_from_servings'] = scaled; rec['flags'].append('scaled_from_2')
        recs.append(rec)
    # ---- limeaid-only (app-only dinners)
    for l in open(f'{A}/sources/limeaid/recipes.jsonl', encoding='utf-8'):
        row = json.loads(l); lid = int(row['mealime_id'])
        if lid not in app_only or norm(row['name']) in known_names: continue
        ings = []
        for i in row['ingredients']:
            if i['quantity'] is None: ings.append(dict(name=i['display'], quantity=None, unit=None, package_size=None, display=i['display'], staple=True)); continue
            v0, rest, _ = parse_qty(i['display']); pkg, u2, name = split_unit(rest)
            lu = (re.match(r'^(.*?)\s*(?:\(.*\))?$', i['unit'] or '')[1] or '').strip()
            if u2 is None and lu and lu != 'each' and name.lower().startswith(lu.lower() + ' '): u2, name = lu, name[len(lu) + 1:]
            if pkg is None:
                mp = re.search(r'\((.*)\)$', i['unit'] or ''); pkg = mp[1] if mp else None
            q = i['quantity'] * 2; u2 = plural_unit(u2, q)
            ings.append(dict(name=name, quantity=round(q, 4), unit=u2, package_size=pkg, display=make_display(q, pkg, u2, name), staple=False))
        steps = steps_from([(s['text'], s['amounts'] or []) for s in row['instructions']], ings, 2.0)
        e = ex.get(norm(row['name'])); known_names.add(norm(row['name']))
        rec = base_rec(id=uid(row['slug']), name=row['name'], category='Dinner', category_source='limeaid', description=None, cuisine=None, keywords=[],
            amounts_quality='scaled_from_2', time_minutes=int(row['total_time_minutes']) if row.get('total_time_minutes') else None, ingredients=ings, steps=steps, cookware=[],
            nutrition=dict(source='recipe_keeper_export', per='serving', summary=nutrition_summary(e['nut'], 'export'), full=None) if e else None,
            photo=dict(file=None, source_url=None), source='limeaid',
            mealime=dict(recipe_id=None, variant_id=None, limeaid_variant_id=lid, slug=row['slug'], is_pro=None, ruleset=None, rating=row.get('community_rating'), rating_count=row.get('community_rating_count'), variants=[], allowed_type_ids=[], violated_restriction_ids=[]))
        rec['scaled_from_servings'] = 2; rec['flags'] += ['scaled_from_2', 'no_cookware'] + ([] if e else ['no_nutrition'])
        if e: rec['flags'].append('nutrition_from_export')
        recs.append(rec)
    # ---- export-only recipes (approximate amounts, inferred category)
    dropped = []
    others = [(stem_name(r['name']), r['name'], 'in catalogue') for r in recs] + [(stem_name(n), n, 'known non-dinner') for n in excluded_display]
    tokidx = collections.defaultdict(set)
    for i, (st, _, _) in enumerate(others):
        for t in set(st.split()): tokidx[t].add(i)
    for key, e in sorted(ex.items()):
        if key in known_names or key in excluded_names: continue
        e['name'] = e['name'].replace('n╠â', 'ñ')
        cal = nutrition_summary(e['nut'], 'export')['calories']
        reason = None
        if e['course'] not in ('Main Dish', 'Salad', 'Soup / Stew'): reason = f"course is {e['course']}"
        elif cal is None or cal < 450: reason = f'under 450 calories ({cal}); looks like a snack or side'
        elif NOT_DINNER.search(e['name']): reason = 'name looks like dessert or breakfast'
        else:
            st = stem_name(e['name']); cand = collections.Counter(i for t in set(st.split()) for i in tokidx[t])
            best = max(((difflib.SequenceMatcher(None, st, others[i][0]).ratio(), i) for i, c in cand.most_common(40) if c >= 3), default=(0, None))
            if best[0] >= 0.90: reason = f'probable duplicate of "{others[best[1]][1]}" ({others[best[1]][2]}, similarity {best[0]:.2f})'
        if reason: dropped.append((e['name'], e['course'], cal, reason)); continue
        ings = []
        for line in e['ing']:
            c = clean_export(line)
            if c is None: ings.append(dict(name=line, quantity=None, unit=None, package_size=None, display=line, staple=True)); continue
            ings.append(dict(name=c[3], quantity=c[0], unit=c[2], package_size=c[1], display=c[4], staple=False))
        steps = steps_from([(t, ls) for t, ls in e['steps']], ings, 2.0, fix=clean_export)
        rec = base_rec(id=uid(slugify(e['name'])), name=e['name'], category='Dinner', category_source='inferred', description=None, cuisine=None, keywords=[],
            amounts_quality='approximate', time_minutes=e['minutes'], ingredients=ings, steps=steps, cookware=[],
            nutrition=dict(source='recipe_keeper_export', per='serving', summary=nutrition_summary(e['nut'], 'export'), full=None),
            photo=dict(file=None, source_url=None), source='recipe_keeper_export',
            mealime=dict(recipe_id=None, variant_id=None, limeaid_variant_id=None, slug=None, is_pro=None, ruleset=None, rating=None, rating_count=None, variants=[], allowed_type_ids=[], violated_restriction_ids=[]))
        rec['scaled_from_servings'] = 2; rec['flags'] += ['scaled_from_2', 'category_inferred', 'approximate_amounts', 'no_cookware', 'nutrition_from_export']; recs.append(rec)
    # ---- photos (from the export, by name) and flags
    for rec in sorted(recs, key=lambda r: r['id']):
        e = ex.get(norm(rec['name']))
        if e and e['img'] and os.path.exists(f"{EXPORT}/{e['img']}"):
            shutil.copyfile(f"{EXPORT}/{e['img']}", f"{OUT}/photos/{rec['id']}.jpg"); rec['photo']['file'] = f"photos/{rec['id']}.jpg"
        elif os.path.exists(f"{A}/photos-extra/{rec['id']}.jpg"):
            shutil.copyfile(f"{A}/photos-extra/{rec['id']}.jpg", f"{OUT}/photos/{rec['id']}.jpg"); rec['photo']['file'] = f"photos/{rec['id']}.jpg"
        else: rec['flags'].append('no_photo')
    recs.sort(key=lambda r: r['id'])
    # ---- validate
    bad = []
    for r in recs:
        if not r['ingredients'] or not r['steps']: bad.append((r['id'], 'empty ingredients/steps'))
        if len(r['name']) == 0: bad.append((r['id'], 'no name'))
    with open(f'{OUT}/recipes.jsonl', 'w', encoding='utf-8') as f:
        for r in recs: f.write(json.dumps(r, ensure_ascii=False) + '\n')
    with open(f'{OUT}/dropped_export_only.csv', 'w', newline='', encoding='utf-8') as f:
        w = csv.writer(f); w.writerow(['name', 'export_course', 'calories', 'why_dropped']); [w.writerow(x) for x in dropped]
    shutil.copyfile(f'{A}/sources/limeaid/ingredient-classifications.csv', f'{OUT}/ingredient-departments.csv')
    with open(f'{OUT}/needs_review.csv', 'w', newline='', encoding='utf-8') as f:
        w = csv.writer(f); w.writerow(['id', 'name', 'category', 'source', 'amounts_quality', 'category_source', 'flags'])
        for r in recs:
            if r['flags'] or r['amounts_quality'] != 'original': w.writerow([r['id'], r['name'], r['category'], r['source'], r['amounts_quality'], r['category_source'], ' '.join(r['flags'])])
    C = collections.Counter
    man = dict(schema_version=1, built_at=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), recipes=len(recs), by_category=C(r['category'] for r in recs), by_source=C(r['source'] for r in recs),
        by_amounts_quality=C(r['amounts_quality'] for r in recs), by_category_source=C(r['category_source'] for r in recs), with_photo=sum(bool(r['photo']['file']) for r in recs),
        with_nutrition=sum(bool(r['nutrition']) for r in recs), with_full_nutrition=sum(bool(r['nutrition'] and r['nutrition']['full']) for r in recs), flags=C(x for r in recs for x in r['flags']),
        pro=sum(r['mealime']['is_pro'] is True for r in recs), excluded_other_categories=len(excluded_names), dropped_export_only=len(dropped), dropped_reasons=C(re.sub(r'["(].*','',d[3]).strip() for d in dropped), unfetched_or_incomplete=unfetched, validation_problems=bad,
        recipes_sha256=hashlib.sha256(open(f'{OUT}/recipes.jsonl', 'rb').read()).hexdigest(),
        inputs=dict(live_pages=len(glob.glob(f'{LIVE}/pages/*.gz')), cdn_files=len(cdn), limeaid_rows=sum(1 for _ in open(f'{A}/sources/limeaid/recipes.jsonl')), export_recipes=len(ex)))
    json.dump(man, open(f'{OUT}/manifest.json', 'w'), indent=1)
    print(json.dumps(man, indent=1)[:2500])
main()
