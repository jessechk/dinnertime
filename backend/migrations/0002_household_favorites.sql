-- Make favorites shared per household instead of per person
DROP TABLE IF EXISTS favorites;

CREATE TABLE favorites (
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
  added_by TEXT REFERENCES members(id) ON DELETE SET NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  PRIMARY KEY (household_id, recipe_id)
);
CREATE INDEX idx_favorites_updated ON favorites(household_id, updated_at);
