# Dinnertime: Plan

A private family replacement for Mealime: pick dinners for the week, get one combined grocery list, and cook step by step. Native iOS first, then web, both in this repo (no Android app).

---

## 1. Current Status & Roadmap

| Stage | Status | Scope | Done when |
|---|---|---|---|
| **0. Rescue** | **Done** | Rescued **2,476 dinners** (Mealime `Dinner` + `Simple` categories) and **100% photo coverage** (4,952 WebP hero + thumb files, 464 MB) | Clean JSON catalogue + full photo set in `archive/` (git-ignored) |
| **1. iOS PoC** | **Done** | Recipe screen + Cook Mode in the Apple News+ look with dynamic photo palettes | Matched reference look on iPhone |
| **2. Backend** | **Done** | Cloudflare Worker API, D1 schema & migrations, auth + family invite codes, R2 private photos + gzipped catalogue bundle, unit-tested grocery combiner | Live API, seeded D1 + R2, unauthenticated requests blocked (`401`) |
| **3. iOS: Recipes** | **Done** | Offline-first SQLite + FTS5 search, 1.69 MB gzipped catalogue sync, two-tier WebP photo cache, household Saved/notes/ratings/history, Cook Mode, native iOS 26 `AlarmKit` + Dynamic Island timers | Browse, search, save, and cook offline on iPhone |
| **4. iOS: Week & Groceries** | **Next** | Weekly Mon–Sun Meal Plan calendar, "Build a Plan" picker, combined aisle-grouped Grocery List with offline checkmarks & custom items, tab count badges | Plan a real week and shop from it in airplane mode |
| **5. iOS: Cooking & Polish** | Planned | Add/edit household recipes with photos, repeat from history, final polish | Family uses it for a full week without another app |
| **6. Web** | Planned | React + TypeScript + Vite app on Cloudflare Pages/Static Assets sharing the same API | Plan on a laptop and see it immediately on iPhone |
| **7. Import** | Planned | Import a recipe from any web URL into the household catalogue | Imported recipe syncs to all devices |

---

## 2. Core Features (Version 1)

- **Catalogue:** 2,476 dinners stored at Mealime's US 4-serving base (scaled in-app for 2/4/6+ servings, US or metric toggle). Instant offline search by name or ingredient, with Category, Time, and Cuisine filters.
- **Household sharing:** Saved recipes, notes (attributed to author), ratings, cook history, weekly meal plans, and grocery lists are all shared per household.
- **Weekly Meal Plan:** Mon–Sun calendar + unscheduled meals, per-meal serving counts, and a guided "Build a Plan" flow.
- **Grocery List:** Combined across the week's plan (adding compatible units, rounding to buyable amounts, omitting amounts for pantry staples), grouped by aisle, plus custom items. Editing the plan preserves existing checkmarks unless you now need more of an item.
- **Cook Mode & Timers:** Step-by-step full-screen view with each step's scaled ingredients directly underneath, screen kept awake, compact inline timer chips, floating `Step N` timer pills, native bottom-sheet duration picker, and iOS 26 `AlarmKit` / Dynamic Island Live Activities.
- **Left out:** ads, subscriptions, public sign-up, grocery delivery.

---

## 3. Design Direction

- **Look:** Apple News+ recipes (dark by default, iOS 26 Liquid Glass floating tab bar and buttons).
- **Structure:** Mealime's 4-tab layout — **Meal Plan, Groceries, Saved, Settings** (count badges on the first two).
- **Dynamic colour from photos:** Each recipe extracts a dark background tint, card fill, and high-contrast accent (WCAG AA) from its photo.
  - On recipe pages and Cook Mode, the photo accent is used for **`STEP N` headers** and hero metadata; ingredient amounts stay neutral white.
  - Non-recipe tabs use a toned-down Mealime green (`#92C275` dark / `#2D5A14` light).
- **One key improvement over Apple News:** Every step lists the ingredients it uses (with scaled amounts) directly under the step text, so you never have to scroll back up while cooking.

---

## 4. Architecture & Tech Stack

| Layer | Choice | Notes |
|---|---|---|
| **iOS** | Swift + SwiftUI (iOS 26+) | Native Liquid Glass UI, SQLite + FTS5 local cache, `AlarmKit` + `DinnertimeTimers` Widget Extension |
| **Web** | React, TypeScript, Vite | Planned; static site hosted on Cloudflare |
| **Backend** | Cloudflare Workers + D1 + R2 | $0 free tier, never pauses. Worker serves REST API + authenticated R2 photos |
| **Grocery Logic** | TypeScript in Worker (`backend/src/grocery.ts`) | Unit-tested once on the server so iOS and web stay identical |

### Data & Sync

- **D1 (`dinnertime`):** `households`, `members`, `sessions`, `invites`, `recipes` (with `ingredients_json` and `steps_json` inline so initial seed stays well within D1's free write quota and delta sync is a single query), `ingredient_departments`, `favorites` (per household), `ratings`, `notes`, `cook_history`, `planned_meals`, `grocery_items`. Every household query is scoped by authenticated `household_id`.
- **R2 (`dinnertime-photos`):** Private bucket holding 4,952 WebP photos (`hero/` 1290px + `thumb/` 480px, ~464 MB) and `catalogue/catalogue-v1.json.gz` (1.69 MB gzipped) for fast first-login sync.
- **Offline-first:** iOS downloads the gzipped catalogue once into local SQLite, then delta-syncs via `/api/sync`. Mutations apply optimistically and queue locally when offline.

---

## 5. Costs & Key Decisions

- **Cloudflare:** **$0/month** on the free tier (464 MB / 10 GB R2 with $0 egress; ~20 MB / 5 GB D1; 100K Worker requests/day). Workers Paid ($5/mo) only if ever exceeded.
- **Apple Developer Program:** $99/year once ready to distribute to family via TestFlight (without it, Xcode builds expire every 7 days).
- **Privacy & copyright:** Rescued Mealime recipes and photos stay out of git (`archive/`, `build/`) and behind household authentication. Keep a separate backup of `archive/`.
- **Fixed decisions:** iOS + Web only (no Android); Cloudflare backend; dinners only (`Dinner` + `Simple`); US units default with metric toggle; household-shared Saved recipes & notes; no AI-generated recipe photos.
