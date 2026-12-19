-- Dinnertime D1 (SQLite) initial schema
-- Optimized for Cloudflare D1 free tier + offline-first iOS/Web delta sync.

CREATE TABLE IF NOT EXISTS households (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS members (
  id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  email TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  password_hash TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('owner', 'member')),
  unit_system TEXT NOT NULL DEFAULT 'US' CHECK (unit_system IN ('US', 'metric')),
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_members_household ON members(household_id);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  member_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  device_name TEXT,
  created_at TEXT NOT NULL,
  last_used_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_sessions_member ON sessions(member_id);

CREATE TABLE IF NOT EXISTS invite_codes (
  code TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  created_by TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  used_by TEXT REFERENCES members(id),
  used_at TEXT
);

-- Canonical ingredient -> grocery aisle mapping (from catalogue)
CREATE TABLE IF NOT EXISTS ingredients (
  name TEXT PRIMARY KEY,
  department TEXT NOT NULL,
  location TEXT
);

-- Household-specific aisle overrides ("move an item; the fix is remembered")
CREATE TABLE IF NOT EXISTS household_ingredient_aisles (
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  ingredient_name TEXT NOT NULL,
  department TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (household_id, ingredient_name)
);

-- Recipes: household_id IS NULL for shared Mealime catalogue; set for household-owned/imported recipes.
-- ingredients_json and steps_json live on the recipe row so seeding is ~2.5K rows and sync is 1 query/page.
CREATE TABLE IF NOT EXISTS recipes (
  id TEXT PRIMARY KEY,
  household_id TEXT REFERENCES households(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  category TEXT NOT NULL DEFAULT 'Dinner',
  description TEXT,
  cuisine TEXT,
  keywords_json TEXT NOT NULL DEFAULT '[]',
  dietary_json TEXT,
  base_servings INTEGER NOT NULL DEFAULT 4,
  unit_system TEXT NOT NULL DEFAULT 'US',
  amounts_quality TEXT NOT NULL DEFAULT 'original',
  time_minutes INTEGER,
  ingredients_json TEXT NOT NULL DEFAULT '[]',
  steps_json TEXT NOT NULL DEFAULT '[]',
  cookware_json TEXT NOT NULL DEFAULT '[]',
  nutrition_json TEXT,
  photo_key TEXT,
  photo_palette_json TEXT,
  source TEXT NOT NULL DEFAULT 'custom',
  updated_at TEXT NOT NULL,
  deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_recipes_household ON recipes(household_id);
CREATE INDEX IF NOT EXISTS idx_recipes_updated ON recipes(updated_at);

-- Per-person favorites (soft-deleted via deleted_at for offline delta sync)
CREATE TABLE IF NOT EXISTS favorites (
  member_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  PRIMARY KEY (member_id, recipe_id)
);
CREATE INDEX IF NOT EXISTS idx_favorites_updated ON favorites(member_id, updated_at);

-- Per-person recipe ratings (1-5)
CREATE TABLE IF NOT EXISTS ratings (
  member_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
  rating INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 5),
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  PRIMARY KEY (member_id, recipe_id)
);
CREATE INDEX IF NOT EXISTS idx_ratings_updated ON ratings(member_id, updated_at);

-- Shared household notes (shows who wrote each note)
CREATE TABLE IF NOT EXISTS notes (
  id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
  author_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_notes_household_recipe ON notes(household_id, recipe_id);
CREATE INDEX IF NOT EXISTS idx_notes_household_updated ON notes(household_id, updated_at);

-- Cooking history ("Mark as Cooked" for planned or unplanned recipes, powers "Repeat")
CREATE TABLE IF NOT EXISTS cook_history (
  id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
  cooked_by TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  servings INTEGER NOT NULL DEFAULT 4,
  cooked_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_cook_history_household ON cook_history(household_id, cooked_at DESC);

-- Weekly meal plan (scheduled_date is YYYY-MM-DD or NULL for unscheduled in that week)
CREATE TABLE IF NOT EXISTS planned_meals (
  id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  week_start TEXT NOT NULL,
  scheduled_date TEXT,
  position INTEGER NOT NULL DEFAULT 0,
  recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
  servings INTEGER NOT NULL DEFAULT 4,
  cooked_at TEXT,
  updated_at TEXT NOT NULL,
  deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_planned_meals_week ON planned_meals(household_id, week_start);
CREATE INDEX IF NOT EXISTS idx_planned_meals_updated ON planned_meals(household_id, updated_at);

-- Weekly grocery list (combined items + custom items; preserves checkmarks across plan edits)
CREATE TABLE IF NOT EXISTS grocery_items (
  id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  week_start TEXT NOT NULL,
  item_key TEXT NOT NULL,
  ingredient_name TEXT NOT NULL,
  department TEXT NOT NULL DEFAULT 'Other',
  display_amount TEXT,
  quantity REAL,
  unit TEXT,
  is_staple INTEGER NOT NULL DEFAULT 0,
  is_custom INTEGER NOT NULL DEFAULT 0,
  checked INTEGER NOT NULL DEFAULT 0,
  checked_quantity REAL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  UNIQUE (household_id, week_start, item_key)
);
CREATE INDEX IF NOT EXISTS idx_grocery_items_week ON grocery_items(household_id, week_start);
CREATE INDEX IF NOT EXISTS idx_grocery_items_updated ON grocery_items(household_id, updated_at);
