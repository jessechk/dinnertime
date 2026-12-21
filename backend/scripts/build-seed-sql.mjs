#!/usr/bin/env node
/**
 * Generate D1 SQL seed files AND a gzipped R2 catalogue snapshot from:
 *   build/catalogue/recipes.jsonl
 *   build/catalogue/ingredient-departments.csv
 *
 * Output (git-ignored):
 *   build/catalogue/seed-d1/000-departments.sql
 *   build/catalogue/seed-d1/001-recipes.sql, ...
 *   build/catalogue/photos-web/catalogue/catalogue-v1.json.gz
 */
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..', '..');
const RECIPES_PATH = path.join(ROOT, 'build', 'catalogue', 'recipes.jsonl');
const DEPTS_PATH = path.join(ROOT, 'build', 'catalogue', 'ingredient-departments.csv');
const OUT_DIR = path.join(ROOT, 'build', 'catalogue', 'seed-d1');
const BUNDLE_OUT = path.join(ROOT, 'build', 'catalogue', 'photos-web', 'catalogue', 'catalogue-v1.json.gz');

const PLURAL = {
  cup: 'cups', can: 'cans', clove: 'cloves', pkg: 'pkgs', jar: 'jars', bag: 'bags',
  slice: 'slices', stick: 'sticks', head: 'heads', bunch: 'bunches', block: 'blocks',
  piece: 'pieces', pint: 'pints', bottle: 'bottles', box: 'boxes', container: 'containers',
  sprig: 'sprigs', stalk: 'stalks', fillet: 'fillets', link: 'links', loaf: 'loaves',
};
const SINGULAR = Object.fromEntries(Object.entries(PLURAL).map(([k, v]) => [v, k]));
const FRAC_VAL = { '¼': 0.25, '½': 0.5, '¾': 0.75, '⅓': 1 / 3, '⅔': 2 / 3, '⅛': 0.125, '⅜': 0.375, '⅝': 0.625, '⅞': 0.875 };
const AMOUNT_RE = /^(\d+(?:\s*[¼½¾⅓⅔⅛⅜⅝⅞])?|[¼½¾⅓⅔⅛⅜⅝⅞])\s+(?:(small|medium|large)\s+)?([a-z]+)\b/;

function fixPlural(display) {
  const m = AMOUNT_RE.exec(display);
  if (!m) return display;
  const amount = m[1];
  const unit = m[3];
  const wholeMatch = /^\d+/.exec(amount);
  let val = wholeMatch ? Number(wholeMatch[0]) : 0;
  for (const ch of amount) val += FRAC_VAL[ch] ?? 0;
  const next = val > 1 ? (PLURAL[unit] ?? unit) : (SINGULAR[unit] ?? unit);
  if (next === unit) return display;
  const idx = m[0].lastIndexOf(unit);
  return display.slice(0, idx) + next + display.slice(idx + unit.length);
}

function sqlStr(v) {
  if (v === null || v === undefined) return 'NULL';
  return `'${String(v).replace(/'/g, "''")}'`;
}

function sqlNum(v) {
  if (v === null || v === undefined || Number.isNaN(Number(v))) return 'NULL';
  return String(Number(v));
}

fs.rmSync(OUT_DIR, { recursive: true, force: true });
fs.mkdirSync(OUT_DIR, { recursive: true });
fs.mkdirSync(path.dirname(BUNDLE_OUT), { recursive: true });

// 1. Departments CSV
const deptLines = fs.readFileSync(DEPTS_PATH, 'utf8').trim().split('\n').slice(1);
const deptSql = [];
const departments = [];
for (const line of deptLines) {
  const match = line.match(/^"([^"]*)","([^"]*)","([^"]*)"$/);
  if (!match) continue;
  const [, name, department, location] = match;
  departments.push({ name, department, location: location || null });
  deptSql.push(
    `INSERT OR REPLACE INTO ingredients (name, department, location) VALUES (${sqlStr(name)}, ${sqlStr(department)}, ${sqlStr(location || null)});`
  );
}
fs.writeFileSync(path.join(OUT_DIR, '000-departments.sql'), deptSql.join('\n') + '\n');

// 2. Recipes in chunks of 250 (now only 1 row per recipe!)
const recipes = fs
  .readFileSync(RECIPES_PATH, 'utf8')
  .trim()
  .split('\n')
  .map((l) => JSON.parse(l));

const builtAt = new Date().toISOString();
const CHUNK_SIZE = 250;
let chunkNum = 1;
let pluralFixes = 0;
const bundleRecipes = [];

for (let i = 0; i < recipes.length; i += CHUNK_SIZE) {
  const chunk = recipes.slice(i, i + CHUNK_SIZE);
  const stmts = [];

  for (const r of chunk) {
    const cleanName = (r.name ?? '').trim();
    const cleanDesc = r.description ? r.description.trim() : null;
    const heroWebp = path.join(ROOT, 'build', 'catalogue', 'photos-web', 'hero', `${r.id}.webp`);
    const photoKey = r.photo?.file || fs.existsSync(heroWebp) ? r.id : null;
    const nutrition = r.nutrition ? { summary: r.nutrition.summary ?? null } : null;
    const mealime = r.mealime ?? {};
    const dietary =
      mealime.allowed_type_ids || mealime.violated_restriction_ids
        ? {
            allowed_type_ids: mealime.allowed_type_ids ?? [],
            violated_restriction_ids: mealime.violated_restriction_ids ?? [],
          }
        : null;

    const ingredients = (r.ingredients ?? []).map((ing) => {
      const disp = fixPlural(ing.display);
      if (disp !== ing.display) pluralFixes++;
      return {
        name: ing.name,
        quantity: ing.quantity,
        unit: ing.unit ?? null,
        package_size: ing.package_size ?? null,
        display: disp,
        staple: Boolean(ing.staple),
      };
    });

    const steps = (r.steps ?? []).map((step) => ({
      text: step.text,
      uses: (step.uses ?? []).map((use) => {
        const disp = fixPlural(use.display);
        if (disp !== use.display) pluralFixes++;
        return {
          ingredient: use.ingredient,
          quantity: use.quantity,
          unit: use.unit ?? null,
          display: disp,
        };
      }),
    }));

    bundleRecipes.push({
      id: r.id,
      name: cleanName,
      category: r.category,
      description: cleanDesc,
      cuisine: r.cuisine ?? null,
      keywords: r.keywords ?? [],
      dietary,
      base_servings: r.base_servings ?? 4,
      unit_system: r.unit_system ?? 'US',
      amounts_quality: r.amounts_quality ?? 'original',
      time_minutes: r.time_minutes ?? null,
      ingredients,
      steps,
      cookware: r.cookware ?? [],
      nutrition,
      photo_key: photoKey,
      photo_palette: null,
      source: r.source ?? 'mealime_page',
      updated_at: builtAt,
    });

    stmts.push(
      `INSERT OR REPLACE INTO recipes (id, household_id, name, category, description, cuisine, keywords_json, dietary_json, base_servings, unit_system, amounts_quality, time_minutes, ingredients_json, steps_json, cookware_json, nutrition_json, photo_key, photo_palette_json, source, updated_at, deleted_at) VALUES (${[
        sqlStr(r.id),
        'NULL',
        sqlStr(cleanName),
        sqlStr(r.category),
        sqlStr(cleanDesc),
        sqlStr(r.cuisine ?? null),
        sqlStr(JSON.stringify(r.keywords ?? [])),
        sqlStr(dietary ? JSON.stringify(dietary) : null),
        sqlNum(r.base_servings ?? 4),
        sqlStr(r.unit_system ?? 'US'),
        sqlStr(r.amounts_quality ?? 'original'),
        sqlNum(r.time_minutes ?? null),
        sqlStr(JSON.stringify(ingredients)),
        sqlStr(JSON.stringify(steps)),
        sqlStr(JSON.stringify(r.cookware ?? [])),
        sqlStr(nutrition ? JSON.stringify(nutrition) : null),
        sqlStr(photoKey),
        'NULL',
        sqlStr(r.source ?? 'mealime_page'),
        sqlStr(builtAt),
        'NULL',
      ].join(', ')});`
    );
  }

  const fileName = `${String(chunkNum++).padStart(3, '0')}-recipes.sql`;
  fs.writeFileSync(path.join(OUT_DIR, fileName), stmts.join('\n') + '\n');
}

const bundlePayload = JSON.stringify({
  schema_version: 1,
  built_at: builtAt,
  departments,
  recipes: bundleRecipes,
});
const gzipped = zlib.gzipSync(bundlePayload, { level: 9 });
fs.writeFileSync(BUNDLE_OUT, gzipped);

console.log(
  `Generated ${chunkNum} SQL files in ${OUT_DIR} (${recipes.length} recipes + ${departments.length} departments = ${recipes.length + departments.length} total INSERT rows, ${pluralFixes} plural fixes).`
);
console.log(
  `Generated R2 catalogue bundle: ${BUNDLE_OUT} (${(bundlePayload.length / (1024 * 1024)).toFixed(2)} MB raw -> ${(gzipped.length / (1024 * 1024)).toFixed(2)} MB gzipped).`
);
