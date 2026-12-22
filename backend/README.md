# Dinnertime Backend (Cloudflare Workers + D1 + R2)

## Local development

```bash
cd backend
npm install
npm run db:migrate:local
npm test
npm run typecheck
npm run dev
```

## First-time Cloudflare setup

1. Authenticate Wrangler:
   ```bash
   npx wrangler login
   ```
2. Create the D1 database and paste the returned `database_id` into `wrangler.toml`:
   ```bash
   npx wrangler d1 create dinnertime
   ```
3. Create the private R2 bucket for recipe photos:
   ```bash
   npx wrangler r2 bucket create dinnertime-photos
   ```
4. Apply the schema migration remotely:
   ```bash
   npm run db:migrate:remote
   ```
5. Build and load the recipe catalogue into D1, and upload the gzipped bundle to R2 for fast iOS initial sync:
   ```bash
   npm run seed:sql
   for f in ../build/catalogue/seed-d1/*.sql; do
     npx wrangler d1 execute dinnertime --remote --file="$f"
   done
   npx wrangler r2 object put dinnertime-photos/catalogue/catalogue-v1.json.gz \
     --file=../build/catalogue/catalogue-v1.json.gz \
     --content-type=application/gzip --remote
   ```
6. Optimize and upload the recipe photos to R2:
   ```bash
   npm run optimize-photos
   npm run seed:photos
   ```
7. Deploy the Worker:
   ```bash
   npm run deploy
   ```
8. Bootstrap your family household (once):
   ```bash
   curl -X POST https://<your-worker>.workers.dev/api/auth/bootstrap \
     -H 'Content-Type: application/json' \
     -d '{"householdName":"Our Family","email":"you@example.com","displayName":"Jesse","password":"your-strong-password"}'
   ```
