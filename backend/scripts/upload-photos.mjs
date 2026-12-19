#!/usr/bin/env node
/**
 * Upload optimized WebP photos (hero + thumb) to Cloudflare R2 bucket `dinnertime-photos`.
 * Uses `wrangler r2 object put` with concurrency and a local manifest so runs are resumable.
 *
 * Usage:
 *   npm run seed:photos                 (uploads to remote R2)
 *   npm run seed:photos -- --local      (uploads to local wrangler R2 emulator)
 */
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';

const execFileAsync = promisify(execFile);
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..', '..');
const PHOTOS_WEB = path.join(ROOT, 'build', 'catalogue', 'photos-web');
const BUCKET = 'dinnertime-photos';
const IS_LOCAL = process.argv.includes('--local');
const STATE_PATH = path.join(PHOTOS_WEB, IS_LOCAL ? '.uploaded-local.json' : '.uploaded-remote.json');
const CONCURRENCY = 4;
const MAX_RETRIES = 4;
const WRANGLER_BIN = path.join(ROOT, 'backend', 'node_modules', '.bin', 'wrangler');

const uploaded = new Set(fs.existsSync(STATE_PATH) ? JSON.parse(fs.readFileSync(STATE_PATH, 'utf8')) : []);

const files = [];
for (const variant of ['hero', 'thumb']) {
  const dir = path.join(PHOTOS_WEB, variant);
  if (!fs.existsSync(dir)) {
    console.error(`Missing ${dir}. Run \`npm run optimize-photos\` first.`);
    process.exit(1);
  }
  for (const name of fs.readdirSync(dir)) {
    if (!name.endsWith('.webp')) continue;
    const key = `${variant}/${name}`;
    if (!uploaded.has(key)) {
      files.push({ key, filePath: path.join(dir, name) });
    }
  }
}

console.log(`Uploading ${files.length} files to R2 (${BUCKET}, ${IS_LOCAL ? 'local' : 'remote'})... (${uploaded.size} already uploaded)`);

let done = 0;
let failed = 0;
let idx = 0;

function saveState() {
  fs.writeFileSync(STATE_PATH, JSON.stringify(Array.from(uploaded)), 'utf8');
}

async function putWithRetry(item) {
  const args = [
    'r2',
    'object',
    'put',
    `${BUCKET}/${item.key}`,
    '--file',
    item.filePath,
    '--content-type',
    'image/webp',
    IS_LOCAL ? '--local' : '--remote',
  ];
  for (let attempt = 1; attempt <= MAX_RETRIES; attempt++) {
    try {
      await execFileAsync(WRANGLER_BIN, args, { cwd: path.join(ROOT, 'backend') });
      return;
    } catch (err) {
      if (attempt === MAX_RETRIES) throw err;
      await new Promise((r) => setTimeout(r, 1500 * attempt));
    }
  }
}

async function worker() {
  while (idx < files.length) {
    const item = files[idx++];
    try {
      await putWithRetry(item);
      uploaded.add(item.key);
    } catch (err) {
      failed++;
      console.error(`Failed ${item.key}: ${err.message}`);
    } finally {
      done++;
      if (done % 100 === 0 || done === files.length) {
        saveState();
        console.log(`Progress: ${done}/${files.length} (failed: ${failed})`);
      }
    }
  }
}

await Promise.all(Array.from({ length: CONCURRENCY }, () => worker()));
saveState();
console.log(`Done. Uploaded: ${done - failed}, Failed: ${failed}`);
if (failed > 0) process.exit(1);
