# Dinnertime: plan

A private family replacement for Mealime: pick recipes for the week, get one combined grocery list, cook step by step. Native iOS first, then web, both in this repo. No Android app.

## 1. Rescue the recipes first

This is the only urgent part. Mealime closed on 21 October 2026 and its website is now switched off. Checked on 15 December 2026:

| What | Status |
|---|---|
| Recipe pages on mealime.com | **Unstable.** Switched off on 15 December (`DEPLOYMENT_DISABLED`), serving full pages again on 17 December, including Pro recipes and a stale "will shut down October 21" banner. Could go off again at any time |
| Recipe pages in the Wayback Machine | About 19,200 captured |
| Public catalogue index (5 October 2026) | Saved in `archive/index/`: lists 1,676 recipes and 3,291 dietary variants. **Not the full total**, see below |
| Listed recipes with at least one listed variant captured | 1,616 of 1,676 (96%); up to 33 more look recoverable from neighbouring page IDs |
| Captured recipes missing from the index | Some, number unknown. 683 of the 3,435 captured recipe addresses don't match a listed variant; some will be other versions of listed recipes |
| Photos on Mealime's image server | The one tested still loads, but **could disappear any day** |
| Photos in the Wayback Machine | Many captured; a fallback |

The captured pages sampled hold structured data, so no text scraping is needed:

- Name, photo, cooking time, cuisine, category, dietary restrictions, rating
- Separate versions for 2, 4 and 6 servings, in US and metric units
- Ingredients with IDs and **numeric amounts**, which makes adding up groceries reliable
- Instructions, with the ingredients used **in each step**, which cook mode needs
- Cookware and full nutrition

**Not available:** grocery aisle for each ingredient (we assign these ourselves), and your old account's favorites, notes and personal recipes unless you exported them.

**Ingredient amounts: US units, 4 servings is the base.** Every recipe is stored once, at Mealime's own US 4-serving version, with amounts as numbers (for example 1.5 lb, not "1 ½ lb"). Other serving sizes are scaled from it in the app, and Mealime's own 2 and 6 serving versions are kept only to check the scaling. In the two recipes I tested, scaling 4 servings to 2 or 6 matched Mealime's own versions on 29 of 31 ingredient lines (the other two were package-size rounding). The 4-serving version was also cleaner than the 2-serving one, which had a "30 ml" slip in a US recipe.

**Scope: dinners only.** Mealime's categories are Dinner, Simple, Breakfast, Snack, Dessert and drinks. We keep **Dinner and Simple** (Simple is ordinary quick weeknight dinners, such as Thai green curry chicken) and skip the rest. The Recipe Keeper export's "course" labels are unreliable for this, because it files some snacks and breakfasts under Main Dish. Use Mealime's own category from the page data.

Where the clean amounts come from, best first:

1. **Mealime's recipe server** (`cdn-recipes.mealime.com`, no login) and **the live recipe pages** on mealime.com: both online when tested on 17 December 2026, and every serving size and unit has its own entry. We get the entry IDs from the archived pages.
2. **Wayback Machine copies of the recipe pages:** the same data, as a fallback if the server goes offline.
3. **[limeaid's dinner file](https://github.com/hadley/limeaid)** for app-only dinners that have no web page or ID (about half of a 10-recipe sample). It has clean amounts at 2 servings US, so double them for the 4-serving base, flagged "scaled". It has no nutrition, so take the 9 per-serving values from the export. It also leaves out the "Simple" category, so app-only Simple dinners are the one gap, and the export is their only source (approximate amounts).

The **Recipe Keeper export** is used for photos, not recipe text.

Steps:

1. Download the 2,428 listed photos (roughly 350 MB) from the image server, using the Wayback Machine for any that fail. Unlisted recipes' photo addresses are only on their pages, so fetch those photos as step 2 finds them.
2. Read one archived page per recipe to get the IDs of all its versions, then fetch the US 4-serving version (and the others, for checking) from Mealime's recipe server. Use the archived copy of the page when the server has no entry. Requests go one every 1-2 seconds and the script must be resumable, because the Wayback Machine had brief outages during this research. Time estimate to be confirmed once we know the real recipe count.
3. Keep the raw pages untouched. Parse them into clean JSON as a separate, repeatable step.
4. Count distinct recipe IDs to get the real total, and report what is missing by name, so you can decide whether any are worth re-entering.

The recipes and photos are still Mealime's copyrighted work. They stay in `archive/`, which git ignores, and behind the family login. Back up `archive/` separately, since git will not.

## 2. Features

**Version 1**

- **Catalogue:** browse by category, search by name or ingredient, filter by diet, time and cuisine
- **Recipe page:** photo, time, servings, cookware, ingredients, instructions, nutrition
- **Favorites and notes:** both are shared across the household; notes show who wrote them
- **Weekly plan:** put recipes on specific days, move them between days, set servings per meal, or leave a meal unscheduled
- **Grocery list:** built from the week's plan, combined across recipes, grouped by aisle, plus your own items
- **Cook mode:** one large step at a time with that step's ingredients and amounts under it; tappable timers; "Mark as Cooked"; screen stays awake
- **Your own recipes:** add and edit, with a photo
- **Family sharing:** everyone sees the same plan and list, updated live

**Soon after version 1:** import a recipe from a web link into your household's recipes (one reason recipes live on the server, see section 4).

**Later:** history with "Repeat", hands-free cook mode, pantry staples, widgets.

**Left out:** ads, subscriptions, public sign-up, grocery delivery.

### Improving on Mealime

- **Days of the week.** Mealime's plan was a set of meals; ours has a calendar.
- **Edits don't wipe the grocery list.** Reviewers complained that changing a plan reset everything they had checked off. Ours keeps check marks, and unchecks an item only if you now need more of it.

## 3. Design

**Look: Apple News+ recipes.** We anchor heavily on the recipe screens in Apple News+ (screenshots in `archive/reference-screens/apple-news/`, numbered in the order you meet them, plus `13-scroll-recording.mp4` showing the scrolling). **Structure: Mealime.** Mealime's tabs, weekly plan and grocery list stay (its screenshots are in `archive/reference-screens/`), restyled in the Apple News look. We use our own name, icon and logo.

**One deliberate change from Apple News:** every step lists the ingredients it uses, with amounts, directly under the step, as Mealime did. Apple News only bolds the ingredient names in the step text, so you have to flip back to the ingredient list to find "how much vinegar?". The catalogue already has this (each step's `uses`), scaled to the chosen servings.

```
STEP 5
Add shallot to bacon drippings in skillet, and cook over
medium-low until softened, about [⏱ 2 minutes]. Whisk in vinegar.

  1 shallot · 3½ tbsp red wine vinegar
```

| Element | Treatment (screenshot) |
|---|---|
| Overall | Dark by default, with system light mode too. Floating translucent "glass" buttons and tab bar (iOS 26 Liquid Glass) |
| Colour | **Dynamic, from the photo.** Each recipe screen takes its colours from its own photo, so every recipe looks different: the background the hero fades into, the cook-mode gradient, the button fills and the coloured text (the yellow "FOOD & WINE" line). See "Colour from photos" below (01, 08) |
| Type | System font. Very large bold titles; cook mode text is huge, about 34 pt (01, 08) |
| Hero | The photo fills the top ~56% of the screen and **stays fixed while the page scrolls over it**. Behind the title it fades into a blurred, tinted copy of itself, not a flat colour. Title about 28 pt, then small "Total Time" and "Servings", then three round-cornered buttons: **Cook**, **Save** (our favorite), **Share**. The ingredients section is opaque black and slides up over everything (01, 02, recording 13) |
| Sticky header | Once the title scrolls away: back button, the title in two centred lines, "•••" menu, and Ingredients / Directions / More tabs that jump to each section, all on the blurred photo (03, 05, recording 13) |
| Ingredients | Each line in its own rounded card; section headings such as "Salad" as their own row; **Scale** button beside the heading (03, 04) |
| Directions | "STEP 1" labels, ingredient names in bold, times shown as tappable **timer chips** that open a timer picker (05, 06) |
| End of recipe | Full-width buttons: **Start Cooking**, **Mark as Cooked**, **Add Notes** (07) |
| Cook mode | Full-screen on the tint. Ingredients / Directions switch and a close button at the top. Current step large, next step dimmed below, scroll to advance. **Mark as Cooked** at the end (08, 09, 10) |
| "•••" menu | Share, Save, Scale, Units, Mark as Cooked, Rate, Add Notes, Add to Grocery List (11) |
| Notes | A full-screen sheet with cancel and done buttons (12) |

**Colour from photos.** As in Apple News, the recipe screens have no fixed colour scheme:

- **What we take from each photo:** a dark background tint (the dominant colour, darkened), a lighter version for buttons and cards, and an accent for small text on those photo-coloured areas (source line, time and servings labels, cook mode). *Decided:* the photo accent is used for **all** accent text on a recipe, including on the black page background (step amounts, card headings). It is full brightness, so it reads well on black. (We briefly tried a fixed green there and went back to the photo colour.)
- **Readability:** each colour is adjusted until text on it meets contrast guidelines (WCAG AA), so a pale or very dark photo still gives readable screens.
- **When it's worked out:** for the catalogue, once when the catalogue is built, and stored with each recipe (`photo.palette`), so screens open with the right colours instantly and look the same on iOS and web. For your own recipes, on the device when the photo is added. A recipe with no photo gets a neutral warm default.
- **Light mode:** the same colours, lightened.

Screens that aren't about one recipe (Meal Plan, Groceries, Settings) need a fixed accent colour for links and selected states. *Decided:* **Mealime green, toned down.** Meal Plan cards can still use each recipe's own colours.

| Mode | Green | Use |
|---|---|---|
| Dark | `#92C275` | Mealime's green toned down, then blended 30% towards white text so it sits close to the text. Text, icons and selected states (10.2:1 on black, 8.3:1 on cards). Filled buttons use **dark** text on it |
| Light | `#2D5A14` | `#347510` blended 30% towards the near-black text. Text, icons and filled buttons with white text (8.1:1 on white) |

**Tabs:** Meal Plan, Groceries, Favorites, Settings, with count badges on the first two, as in Mealime, in a floating glass tab bar.

**Key screens**

1. **Meal Plan:** a week switcher, then Monday to Sunday with photo cards and a "+" on each day.
2. **Build a plan:** rows of recipes with "See All", a "+" on each photo, and a bottom tray of chosen meals with a **Build plan** button. New step: assign days, pre-filled in order.
3. **Recipe:** as in the table above: hero, sticky tabs, ingredient cards, steps with their ingredients and timer chips, then notes.
4. **Groceries:** "Add something…" at the top, aisle headings, round checkboxes, quantities on the right. "Add to Grocery List" on a recipe adds to our list, not Apple Reminders.
5. **Cook mode:** as in the table above, with each step's ingredients and amounts under it, and the screen kept awake.

## 4. Technology

| Part | Choice | Why |
|---|---|---|
| iOS | Swift and SwiftUI, iOS 26+ | Native, as requested. iOS 26 is needed for the Liquid Glass look |
| Web | React, TypeScript and Vite | Static site, simple to host |
| Backend | Cloudflare (Workers, D1 SQLite, R2 photo storage, Durable Objects for live sync) | One backend for both iOS and web; generous free tier (10 GB R2 with $0 egress, 5 GB D1), and never pauses |
| Recipes | Stored in D1 and tied to your household account, then **cached on each phone** (a local SQLite database plus photos) | Imported and your own recipes appear on every device and on the web. The cache keeps search instant and makes recipes work offline |
| Import tools | Python | Run only when needed |

**Why not iCloud for sync?** It is simpler for iPhone only, but its web support is limited and awkward, and the web app needs the same data.

**Sharing logic without sharing app code.** The two apps are separate codebases. The fiddly part, combining groceries, lives once in the Cloudflare Worker (TypeScript, unit-tested). The apps show the result and check things off. Colors and spacing come from one shared file.

**Recipes on the server, cached on the phone.** The rescued Mealime catalogue is loaded into D1 once, and optimized WebP photos (hero + thumbnail) are uploaded to a private R2 bucket served behind auth. Imported and hand-made recipes are added there too, owned by the household. On first sign-in the app downloads all recipes (about 20 MB of text) and keeps them in a local database; after that it fetches only what changed. Photos download as they are needed, with the week's planned recipes fetched ahead. The web app caches the same way in the browser.

**Offline.** Grocery stores have bad signal. Recipes, the plan, the grocery list and the photos for planned recipes are all on the phone, and check marks sync when the connection returns.

### Repo layout

```
dinnertime/
  apps/ios/  apps/web/
  backend/            database schema, grocery logic, tests
  tools/rescue/       download and clean Mealime data, optimize photos, build the catalogue loaded into Cloudflare
  design/             shared colors and spacing
  docs/
  archive/            rescued content (not in git)
```

### Main data

- `households`, `members`
- `recipes` (source: Mealime, imported from a link, or your own; Mealime recipes are shared by the whole installation, the others belong to a household), `recipe_ingredients`, `recipe_steps`, `step_ingredients`, plus the photo and its colours
- `ingredients` (with aisle)
- `favorites` (per household), `notes` (per household)
- `planned_meals` (date or unscheduled, recipe variant, servings)
- `grocery_items` (week, ingredient or custom text, amount, checked)

Every family table is scoped to the authenticated member's `household_id` in the Worker API (enforced on every query).

### Grocery rules

1. Add up the same ingredient when units are compatible; otherwise show both amounts on one line.
2. Scale every recipe from its US 4-serving base (see section 1).
3. Round up to something you can buy, such as whole cans.
4. List staples like salt and oil without an amount, as Mealime did.
5. When the plan changes, keep custom items and check marks as described above.

## 5. Build order

Each stage ends with something you can check.

| Stage | Work | Done when |
|---|---|---|
| **0. Rescue** | Download pages and photos, parse, report gaps. *Mostly done:* 2,477 dinners built and validated. Left: the 20-recipe check, ingredient aisle aliases, plural fixes ("4 cup"), photo colours | Every captured recipe is in clean JSON, and 20 random ones match their original pages |
| **1. iOS proof of concept** | One recipe screen and cook mode, in the Apple News look with photo colours and each step's ingredients, reading about 30 sample recipes bundled in the app. No server | It looks right on your phone next to the Apple News screenshots |
| **2. Backend** | Cloudflare Worker API, D1 schema, auth & household invite codes, R2 photo upload, aisles, grocery logic | Recipes and optimized photos are loaded, grocery tests pass, and an outside account sees nothing |
| **3. iOS: recipes** | Recipes from the server with the local cache, search, favorites, notes | You can find and favorite a recipe on your phone, also in airplane mode |
| **4. iOS: week** | Day planner, plan builder, groceries | You plan a real week and shop from it in airplane mode |
| **5. iOS: cooking** | Cook mode finished, your own recipes, polish | The family uses it for a week without needing another app |
| **6. Web** | Same features, with a wider planning view | You plan on a laptop and it appears on your phone |
| **7. Import** | Add a recipe from a web link | An imported recipe shows up on every device |

## 6. Costs

- **Apple Developer Program:** $99 a year. Without it, apps installed from Xcode expire after 7 days. With it, TestFlight is the easy way to share; each build lasts 90 days.
- **Cloudflare:** the free plan fits with room to spare and **never pauses**. Optimized WebP photos (1290 px hero + 480 px thumbnail) take well under 1 GB of R2's 10 GB free storage (with $0 egress); recipe text is about 20 MB of D1's 5 GB free database; Workers allows 100K requests/day free. If ever needed, Workers Paid is $5/month.
- **Web hosting:** Cloudflare Workers Static Assets / Pages (free tier, same domain as the API).

## 7. Risks

| Risk | Response |
|---|---|
| Photos vanish before we copy them | Do stage 0 now |
| Some captured pages are broken or incomplete | Use another serving size of the same recipe; report the rest |
| Wrong aisle for some ingredients | Let anyone move an item; the fix is remembered |
| The two apps drift apart | Finish iOS before starting web; keep logic in the backend |

## 8. Decisions for you

1. **Platforms:** *Decided:* iOS and web only, no Android app.
2. **Backend:** *Decided:* Cloudflare (Workers + D1 + R2 + Pages/Static Assets).
3. **Which recipes?** *Decided:* dinners only, meaning Mealime's Dinner and Simple categories. No breakfasts, snacks, desserts or drinks.
4. **Units:** *Decided:* US by default, with a toggle for metric.
5. **Old Mealime favorites:** *Decided:* none to restore.
6. **Recipes:** *Decided:* stored on the server and tied to the account, cached on each device, so imported recipes work everywhere.
7. **Apple Developer Program ($99 a year):** not needed for the proof of concept; needed before the family uses the app (stage 3 or 4).
8. **App name and icon:** "Dinnertime" for now.
