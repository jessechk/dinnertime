#!/usr/bin/env node
/**
 * Optimize rescued recipe photos into WebP hero (1290px) and thumbnail (480px) variants.
 *
 * Reads:
 *   build/catalogue/recipes.jsonl
 *   archive/photos-original/<id>.jpg   (preferred: full-res originals)
 *   build/catalogue/photos/<id>.jpg    (fallback: Mealime web-sized photos)
 *
 * Writes (git-ignored):
 *   build/catalogue/photos-web/hero/<id>.webp   (max 1290px, WebP q=80)
 *   build/catalogue/photos-web/thumb/<id>.webp  (max 480px, WebP q=76)
 *
 * Resumable: skips files that already exist unless --force is passed.
 */
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..', '..');
const RECIPES_PATH = path.join(ROOT, 'build', 'catalogue', 'recipes.jsonl');
const ORIGINALS_DIR = path.join(ROOT, 'archive', 'photos-original');
const FALLBACK_DIR = path.join(ROOT, 'build', 'catalogue', 'photos');
const OUT_HERO = path.join(ROOT, 'build', 'catalogue', 'photos-web', 'hero');
const OUT_THUMB = path.join(ROOT, 'build', 'catalogue', 'photos-web', 'thumb');

const FORCE = process.argv.includes('--force');
const CONCURRENCY = Math.max(2, Math.min(os.cpus().length, 8));

fs.mkdirSync(OUT_HERO, { recursive: true });
fs.mkdirSync(OUT_THUMB, { recursive: true });

const lines = fs.readFileSync(RECIPES_PATH, 'utf8').trim().split('\n');
const recipes = lines.map((line) => JSON.parse(line));

const tasks = [];
let missing = 0;
let fromOriginal = 0;
let fromFallback = 0;

for (const r of recipes) {
  const orig = path.join(ORIGINALS_DIR, `${r.id}.jpg`);
  const fallback = r.photo?.file ? path.join(ROOT, 'build', 'catalogue', r.photo.file) : path.join(FALLBACK_DIR, `${r.id}.jpg`);
  let src = null;
  if (fs.existsSync(orig)) {
    src = orig;
    fromOriginal++;
  } else if (fs.existsSync(fallback)) {
    src = fallback;
    fromFallback++;
  } else {
    missing++;
    continue;
  }
  tasks.push({ id: r.id, src });
}

let completed = 0;
let skipped = 0;
let failed = 0;
let heroBytes = 0;
let thumbBytes = 0;
let srcBytes = 0;

async function processOne({ id, src }) {
  const heroPath = path.join(OUT_HERO, `${id}.webp`);
  const thumbPath = path.join(OUT_THUMB, `${id}.webp`);

  srcBytes += fs.statSync(src).size;

  if (!FORCE && fs.existsSync(heroPath) && fs.existsSync(thumbPath)) {
    heroBytes += fs.statSync(heroPath).size;
    thumbBytes += fs.statSync(thumbPath).size;
    skipped++;
    completed++;
    return;
  }

  try {
    const input = sharp(src, { failOn: 'none' }).rotate();

    const [heroInfo, thumbInfo] = await Promise.all([
      input
        .clone()
        .resize({ width: 1290, height: 1290, fit: 'inside', withoutEnlargement: true })
        .webp({ quality: 80, effort: 4 })
        .toFile(heroPath),
      input
        .clone()
        .resize({ width: 480, height: 480, fit: 'inside', withoutEnlargement: true })
        .webp({ quality: 76, effort: 4 })
        .toFile(thumbPath),
    ]);

    heroBytes += heroInfo.size;
    thumbBytes += thumbInfo.size;
  } catch (err) {
    failed++;
    console.error(`Failed ${id}: ${err.message}`);
  } finally {
    completed++;
    if (completed % 250 === 0 || completed === tasks.length) {
      const pct = ((completed / tasks.length) * 100).toFixed(0);
      console.log(`Progress: ${completed}/${tasks.length} (${pct}%)`);
    }
  }
}

const started = Date.now();
console.log(
  `Optimizing ${tasks.length} photos (${fromOriginal} full-size originals, ${fromFallback} fallback, ${missing} without photo) using ${CONCURRENCY} workers...`
);

let index = 0;
async function worker() {
  while (index < tasks.length) {
    const i = index++;
    await processOne(tasks[i]);
  }
}

await Promise.all(Array.from({ length: CONCURRENCY }, () => worker()));

const elapsed = ((Date.now() - started) / 1000).toFixed(1);
const mb = (b) => `${(b / (1024 * 1024)).toFixed(1)} MB`;
const totalOut = heroBytes + thumbBytes;
const savings = srcBytes > 0 ? (((srcBytes - totalOut) / srcBytes) * 100).toFixed(1) : '0';

console.log('\nDone in ' + elapsed + 's');
console.log(`  Source input : ${mb(srcBytes)}`);
console.log(`  Hero (1290px): ${mb(heroBytes)} (${tasks.length - failed} files)`);
console.log(`  Thumb (480px): ${mb(thumbBytes)} (${tasks.length - failed} files)`);
console.log(`  Combined out : ${mb(totalOut)} (${savings}% smaller than source, ${((totalOut / (10 * 1024 ** 3)) * 100).toFixed(1)}% of R2 10 GB free tier)`);
if (skipped > 0) console.log(`  Skipped      : ${skipped} (already built; pass --force to rebuild)`);
if (failed > 0) {
  console.error(`  Failed       : ${failed}`);
  process.exit(1);
}
