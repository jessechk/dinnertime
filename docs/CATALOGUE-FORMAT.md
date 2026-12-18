# Recipe catalogue format (version 1)

The cleaned recipe catalogue that the apps and backend will consume. Built from the raw files in `archive/` by `tools/rescue/build_catalogue.py`. Output goes to `build/catalogue/` (git-ignored, because the recipes are Mealime's work). Everything needed to rebuild is in `archive/`; everything needed to use the result is in `build/catalogue/`.

## Files in `build/catalogue/`

| File | What it is |
|---|---|
| `recipes.jsonl` | One recipe per line, UTF-8 JSON. The canonical data. |
| `photos/<id>.jpg` | One photo per recipe where we have one (`photo.file` says which). |
| `ingredient-departments.csv` | Ingredient name to store department, from limeaid (third party). For grocery aisles. |
| `needs_review.csv` | Every recipe with a quality flag, so nothing is silently approximate. |
| `manifest.json` | Counts by source, category and quality; checksum of `recipes.jsonl`; build time. |

`docs/catalogue.schema.json` is the JSON Schema for one line of `recipes.jsonl`.

## Rules every recipe follows

- **Base is US units, 4 servings.** Amounts are numbers. Other serving sizes are scaled in the app.
- **`id`** is a lowercase slug, unique and stable. It is also the photo file name.
- **Amounts quality** (`amounts_quality`) says how trustworthy the amounts are:
  - `original`: Mealime's own US 4-serving data.
  - `scaled_from_2`: Mealime's 2-serving US data doubled by us. Package-size rounding may be off.
  - `approximate`: from the Recipe Keeper export, which had 2-serving amounts, metric units and odd fractions (for example "⅑ cup", "5/11 kg"). The builder doubles them, converts g/ml to oz/lb/cups and rounds to ⅛ or ⅓, so they are clean-looking but only approximately right. Also flagged `scaled_from_2`.
- **Category** (`category`) is `Dinner` or `Simple`, with `category_source` saying how we know: `mealime` (from Mealime's own data), `limeaid` (limeaid only keeps Dinner), or `inferred` (guessed, see below).
- **Nutrition** is per serving. `nutrition.summary` has the same nine keys for every recipe; `nutrition.full` has Mealime's ~66 fields where available. Sodium excludes added salt.
- **Staples** (salt, oil, spices) have `quantity: null` and `staple: true`, as in Mealime.
- **Inferred category:** recipes found only in the export have no Mealime category. They are kept if their course is Main Dish, Salad or Soup/Stew and calories are at least 450 per serving (confirmed Snacks never exceed 354; Dinner and Simple start at about 490). The export also files desserts and breakfasts under Main Dish or Salad, so recipes whose names look like a dessert, snack or egg-on-toast breakfast are dropped too, as are probable duplicates of recipes we already have (name similarity of 0.90 or more). Everything dropped is listed with its reason in `dropped_export_only.csv`. This is a heuristic, so these recipes are flagged `category_inferred` and listed in `needs_review.csv`.

## Provenance

`source` is one of `mealime_page` (live mealime.com page), `mealime_cdn` (Mealime's recipe server), `limeaid` (limeaid's file, scaled), `recipe_keeper_export` (approximate). The `mealime` block keeps every Mealime ID we know, so anything can be re-fetched later.

## Not included (known gaps)

- Photo colours (`photo.palette`): planned, worked out from each photo at build time for the recipe screens' dynamic colours. See `PLAN.md`, section 3.
- Diet variants (vegan, keto and so on). Their IDs are in `mealime.variants` for later fetching.
- Breakfasts, snacks, desserts and drinks (out of scope by decision).
- Personal data: favorites, notes and ratings belong to the family and live in the app, not here.


## Known display limitation
Scaled recipes (`scaled_from_2`) can have singular nouns after doubling, for example "2 shallot" or "2 egg". The numbers are right; only the wording is off.
