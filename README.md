<img src="assets/icon.svg" width="64" height="64" alt="">

# Dinnertime

A private meal-planning app for our family, replacing Mealime. Pick dinners for the week, get one combined grocery list, and cook step by step.

**Status:** Stages 0–3 complete. The Cloudflare backend (Workers, D1, R2) is live with 2,476 recipes and 100% WebP photo coverage. The native iOS app has sign-in, offline SQLite/FTS5 search, household-shared Saved recipes/notes/ratings/cook history, Cook Mode, and iOS 26 `AlarmKit` timers with Dynamic Island Live Activities. **Next up:** Stage 4 (weekly Meal Plan & Groceries).

## Layout

| Folder | What's in it |
|---|---|
| `apps/ios/` | Native iOS app (SwiftUI, iOS 26+) + `DinnertimeTimers` Widget Extension |
| `backend/` | Cloudflare Worker API, D1 migrations, grocery combiner, seed & upload scripts ([setup](backend/README.md)) |
| `docs/` | [The plan](docs/PLAN.md) and the recipe catalogue format |
| `tools/rescue/` | Scripts that rescued and validated the Mealime recipes |
| `tools/poc/` | Early proof-of-concept sample builder |

Planned: a web app (`apps/web/`) hosted on Cloudflare. See [docs/PLAN.md](docs/PLAN.md).

## Running the iOS app

1. Copy the local config template and set your Cloudflare Worker host:
   ```bash
   cp apps/ios/Local.xcconfig.example apps/ios/Local.xcconfig
   # edit apps/ios/Local.xcconfig -> API_HOST = <your-worker>.workers.dev
   ```
   (`Local.xcconfig` is git-ignored.)
2. Open `apps/ios/Dinnertime.xcodeproj` in Xcode 26, select the **Dinnertime** scheme, and run on a simulator or iPhone.

The rescued recipe data and photos are private and are never committed.
