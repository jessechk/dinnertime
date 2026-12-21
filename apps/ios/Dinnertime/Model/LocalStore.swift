import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Local offline SQLite cache (with FTS5 full-text search across recipe names & ingredients).
final class LocalStore {
    private var db: OpaquePointer?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let path = appSupport.appendingPathComponent("dinnertime.sqlite").path
        if sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK {
            createSchema()
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func exec(_ sql: String) {
        guard let db else { return }
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func createSchema() {
        exec("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS recipes (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                category TEXT NOT NULL,
                cuisine TEXT,
                time_minutes INTEGER,
                keywords_text TEXT NOT NULL DEFAULT '',
                ingredients_text TEXT NOT NULL DEFAULT '',
                json_blob BLOB NOT NULL
            );
            CREATE VIRTUAL TABLE IF NOT EXISTS recipes_fts USING fts5(
                id UNINDEXED,
                name,
                cuisine,
                keywords_text,
                ingredients_text
            );
            CREATE TABLE IF NOT EXISTS favorites (
                recipe_id TEXT PRIMARY KEY,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS ratings (
                recipe_id TEXT PRIMARY KEY,
                rating INTEGER NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS notes (
                id TEXT PRIMARY KEY,
                recipe_id TEXT NOT NULL,
                author_name TEXT NOT NULL,
                body TEXT NOT NULL,
                created_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_notes_recipe ON notes(recipe_id, created_at DESC);
            CREATE TABLE IF NOT EXISTS cook_history (
                id TEXT PRIMARY KEY,
                recipe_id TEXT NOT NULL,
                cooked_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_history_recipe ON cook_history(recipe_id, cooked_at DESC);
            CREATE TABLE IF NOT EXISTS pending_ops (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                kind TEXT NOT NULL,
                recipe_id TEXT NOT NULL,
                payload TEXT NOT NULL,
                created_at TEXT NOT NULL
            );
        """)
    }

    // MARK: Meta

    func getMeta(_ key: String) -> String? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key = ?", -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: ptr)
    }

    func setMeta(_ key: String, _ value: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, value, -1, SQLITE_TRANSIENT)
        sqlite3_step(stmt)
    }

    // MARK: Recipes

    func replaceAllRecipes(_ recipes: [Recipe]) {
        guard let db else { return }
        let encoder = JSONEncoder()
        exec("BEGIN IMMEDIATE;")
        exec("DELETE FROM recipes; DELETE FROM recipes_fts;")

        var insRecipe: OpaquePointer?
        var insFts: OpaquePointer?
        defer {
            sqlite3_finalize(insRecipe)
            sqlite3_finalize(insFts)
        }

        sqlite3_prepare_v2(
            db,
            "INSERT INTO recipes (id, name, category, cuisine, time_minutes, keywords_text, ingredients_text, json_blob) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            -1, &insRecipe, nil
        )
        sqlite3_prepare_v2(
            db,
            "INSERT INTO recipes_fts (id, name, cuisine, keywords_text, ingredients_text) VALUES (?, ?, ?, ?, ?)",
            -1, &insFts, nil
        )

        for r in recipes {
            guard let blob = try? encoder.encode(r) else { continue }
            let keywordsText = (r.keywords ?? []).joined(separator: " ")
            let ingredientsText = r.ingredients.map(\.name).joined(separator: " ")

            sqlite3_reset(insRecipe)
            sqlite3_bind_text(insRecipe, 1, r.id, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(insRecipe, 2, r.displayName, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(insRecipe, 3, r.category, -1, SQLITE_TRANSIENT)
            if let cuisine = r.cuisine { sqlite3_bind_text(insRecipe, 4, cuisine, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(insRecipe, 4) }
            if let mins = r.timeMinutes { sqlite3_bind_int(insRecipe, 5, Int32(mins)) } else { sqlite3_bind_null(insRecipe, 5) }
            sqlite3_bind_text(insRecipe, 6, keywordsText, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(insRecipe, 7, ingredientsText, -1, SQLITE_TRANSIENT)
            blob.withUnsafeBytes { raw in
                sqlite3_bind_blob(insRecipe, 8, raw.baseAddress, Int32(blob.count), SQLITE_TRANSIENT)
            }
            sqlite3_step(insRecipe)

            sqlite3_reset(insFts)
            sqlite3_bind_text(insFts, 1, r.id, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(insFts, 2, r.displayName, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(insFts, 3, r.cuisine ?? "", -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(insFts, 4, keywordsText, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(insFts, 5, ingredientsText, -1, SQLITE_TRANSIENT)
            sqlite3_step(insFts)
        }
        exec("COMMIT;")
    }

    func recipeCount() -> Int {
        guard let db else { return 0 }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM recipes", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    func distinctCuisines() -> [String] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT DISTINCT cuisine FROM recipes WHERE cuisine IS NOT NULL AND cuisine != '' ORDER BY cuisine", -1, &stmt, nil) == SQLITE_OK else { return [] }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(stmt, 0) { out.append(String(cString: ptr)) }
        }
        return out
    }

    func queryRecipes(
        search: String,
        category: String?,
        maxMinutes: Int?,
        cuisine: String?,
        favoritesOnly: Bool,
        limit: Int = 200
    ) -> [Recipe] {
        guard let db else { return [] }
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var joins: [String] = []
        var wheres: [String] = []
        var bindings: [(Int32, Any)] = []
        var idx: Int32 = 1

        if !trimmed.isEmpty {
            let tokens = trimmed
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .map { "\($0)*" }
            if !tokens.isEmpty {
                joins.append("JOIN recipes_fts fts ON fts.id = r.id")
                wheres.append("recipes_fts MATCH ?")
                bindings.append((idx, tokens.joined(separator: " "))); idx += 1
            }
        }
        if favoritesOnly {
            joins.append("JOIN favorites f ON f.recipe_id = r.id")
        }
        if let category {
            wheres.append("r.category = ?")
            bindings.append((idx, category)); idx += 1
        }
        if let maxMinutes {
            wheres.append("r.time_minutes IS NOT NULL AND r.time_minutes <= ?")
            bindings.append((idx, maxMinutes)); idx += 1
        }
        if let cuisine {
            wheres.append("r.cuisine = ?")
            bindings.append((idx, cuisine)); idx += 1
        }

        let sql = """
            SELECT r.json_blob FROM recipes r
            \(joins.joined(separator: " "))
            \(wheres.isEmpty ? "" : "WHERE " + wheres.joined(separator: " AND "))
            ORDER BY LTRIM(r.name, ' "“') COLLATE NOCASE
            LIMIT \(limit)
        """

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

        for (pos, value) in bindings {
            if let s = value as? String {
                sqlite3_bind_text(stmt, pos, s, -1, SQLITE_TRANSIENT)
            } else if let n = value as? Int {
                sqlite3_bind_int(stmt, pos, Int32(n))
            }
        }

        let decoder = JSONDecoder()
        var out: [Recipe] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let bytes = sqlite3_column_blob(stmt, 0) {
                let len = Int(sqlite3_column_bytes(stmt, 0))
                let data = Data(bytes: bytes, count: len)
                if let r = try? decoder.decode(Recipe.self, from: data) { out.append(r) }
            }
        }
        return out
    }

    // MARK: Favorites, Ratings, Notes, History

    func loadFavoriteIds() -> Set<String> {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT recipe_id FROM favorites", -1, &stmt, nil) == SQLITE_OK else { return [] }
        var ids = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(stmt, 0) { ids.insert(String(cString: ptr)) }
        }
        return ids
    }

    func setFavorite(recipeId: String, saved: Bool, updatedAt: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        if saved {
            sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO favorites (recipe_id, updated_at) VALUES (?, ?)", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, recipeId, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, updatedAt, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_prepare_v2(db, "DELETE FROM favorites WHERE recipe_id = ?", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, recipeId, -1, SQLITE_TRANSIENT)
        }
        sqlite3_step(stmt)
    }

    func loadRatings() -> [String: Int] {
        guard let db else { return [:] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT recipe_id, rating FROM ratings", -1, &stmt, nil) == SQLITE_OK else { return [:] }
        var map: [String: Int] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(stmt, 0) {
                map[String(cString: ptr)] = Int(sqlite3_column_int(stmt, 1))
            }
        }
        return map
    }

    func setRating(recipeId: String, rating: Int?, updatedAt: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        if let rating {
            sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO ratings (recipe_id, rating, updated_at) VALUES (?, ?, ?)", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, recipeId, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int(stmt, 2, Int32(rating))
            sqlite3_bind_text(stmt, 3, updatedAt, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_prepare_v2(db, "DELETE FROM ratings WHERE recipe_id = ?", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, recipeId, -1, SQLITE_TRANSIENT)
        }
        sqlite3_step(stmt)
    }

    func loadNotes(for recipeId: String) -> [RecipeNote] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT id, recipe_id, author_name, body, created_at FROM notes WHERE recipe_id = ? ORDER BY created_at DESC", -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_text(stmt, 1, recipeId, -1, SQLITE_TRANSIENT)
        var out: [RecipeNote] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(RecipeNote(
                id: String(cString: sqlite3_column_text(stmt, 0)),
                recipeId: String(cString: sqlite3_column_text(stmt, 1)),
                authorName: String(cString: sqlite3_column_text(stmt, 2)),
                body: String(cString: sqlite3_column_text(stmt, 3)),
                createdAt: String(cString: sqlite3_column_text(stmt, 4))
            ))
        }
        return out
    }

    func upsertNote(_ note: RecipeNote) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO notes (id, recipe_id, author_name, body, created_at) VALUES (?, ?, ?, ?, ?)", -1, &stmt, nil)
        sqlite3_bind_text(stmt, 1, note.id, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, note.recipeId, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 3, note.authorName, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 4, note.body, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 5, note.createdAt, -1, SQLITE_TRANSIENT)
        sqlite3_step(stmt)
    }

    func deleteNote(id: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        sqlite3_prepare_v2(db, "DELETE FROM notes WHERE id = ?", -1, &stmt, nil)
        sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT)
        sqlite3_step(stmt)
    }

    func recordCook(id: String, recipeId: String, cookedAt: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO cook_history (id, recipe_id, cooked_at) VALUES (?, ?, ?)", -1, &stmt, nil)
        sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, recipeId, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 3, cookedAt, -1, SQLITE_TRANSIENT)
        sqlite3_step(stmt)
    }

    func lastCookedAt(for recipeId: String) -> String? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT cooked_at FROM cook_history WHERE recipe_id = ? ORDER BY cooked_at DESC LIMIT 1", -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(stmt, 1, recipeId, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: ptr)
    }

    // MARK: Offline Pending Mutations Queue

    struct PendingOp {
        let id: Int64
        let kind: String
        let recipeId: String
        let payload: String
    }

    func enqueueOp(kind: String, recipeId: String, payload: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        sqlite3_prepare_v2(db, "INSERT INTO pending_ops (kind, recipe_id, payload, created_at) VALUES (?, ?, ?, ?)", -1, &stmt, nil)
        sqlite3_bind_text(stmt, 1, kind, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, recipeId, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 3, payload, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 4, ISO8601DateFormatter().string(from: .now), -1, SQLITE_TRANSIENT)
        sqlite3_step(stmt)
    }

    func loadPendingOps() -> [PendingOp] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT id, kind, recipe_id, payload FROM pending_ops ORDER BY id", -1, &stmt, nil) == SQLITE_OK else { return [] }
        var ops: [PendingOp] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            ops.append(PendingOp(
                id: sqlite3_column_int64(stmt, 0),
                kind: String(cString: sqlite3_column_text(stmt, 1)),
                recipeId: String(cString: sqlite3_column_text(stmt, 2)),
                payload: String(cString: sqlite3_column_text(stmt, 3))
            ))
        }
        return ops
    }

    func deletePendingOp(id: Int64) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        sqlite3_prepare_v2(db, "DELETE FROM pending_ops WHERE id = ?", -1, &stmt, nil)
        sqlite3_bind_int64(stmt, 1, id)
        sqlite3_step(stmt)
    }

    func clearUserData() {
        exec("DELETE FROM favorites; DELETE FROM ratings; DELETE FROM notes; DELETE FROM cook_history; DELETE FROM pending_ops; DELETE FROM meta WHERE key = 'last_sync_at';")
    }
}
