import SwiftUI
import UIKit

/// Central offline-first store backed by SQLite (FTS5 search), PhotoCache (WebP), and the Cloudflare Worker API.
@MainActor
@Observable
final class Catalogue {
    var isSignedIn: Bool
    var currentUser: UserProfile?
    var householdMembers: [HouseholdMember] = []
    var recipeCount: Int = 0
    var cuisines: [String] = []
    var favoriteIds: Set<String> = []
    var ratings: [String: Int] = [:]
    var isSyncing: Bool = false
    var syncStatus: String?
    var loadError: String?
    /// Incremented whenever local data changes so views observing it refresh.
    var dataVersion: Int = 0

    @ObservationIgnored private let store = LocalStore()
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var palettes: [String: RecipePalette] = [:]
    @ObservationIgnored private var inMemoryImages: [String: UIImage] = [:]

    private var client: APIClient { APIClient(token: token) }

    init() {
        let savedToken = KeychainStore.loadToken()
        self.token = savedToken
        self.isSignedIn = savedToken != nil
        reloadLocalMetadata()
    }

    private func reloadLocalMetadata() {
        recipeCount = store.recipeCount()
        cuisines = store.distinctCuisines()
        favoriteIds = store.loadFavoriteIds()
        ratings = store.loadRatings()
        dataVersion &+= 1
    }

    // MARK: Auth

    func signIn(email: String, password: String) async throws {
        let resp = try await APIClient().login(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            deviceName: UIDevice.current.name
        )
        KeychainStore.saveToken(resp.token)
        token = resp.token
        isSignedIn = true
        await syncAll()
    }

    func register(inviteCode: String, email: String, displayName: String, password: String) async throws {
        let resp = try await APIClient().register(
            inviteCode: inviteCode.trimmingCharacters(in: .whitespacesAndNewlines),
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            deviceName: UIDevice.current.name
        )
        KeychainStore.saveToken(resp.token)
        token = resp.token
        isSignedIn = true
        await syncAll()
    }

    func signOut() async {
        await client.logout()
        KeychainStore.deleteToken()
        token = nil
        isSignedIn = false
        currentUser = nil
        householdMembers = []
        store.clearUserData()
        reloadLocalMetadata()
    }

    func createInvite() async throws -> String {
        try await client.createInvite().code
    }

    func setUnitSystem(_ system: String) async {
        guard let user = currentUser else { return }
        currentUser = UserProfile(
            memberId: user.memberId,
            householdId: user.householdId,
            email: user.email,
            displayName: user.displayName,
            role: user.role,
            unitSystem: system
        )
        try? await client.updateUnitSystem(system)
    }

    // MARK: Sync

    func syncAll() async {
        guard isSignedIn, !isSyncing else { return }
        isSyncing = true
        loadError = nil
        defer { isSyncing = false }

        do {
            // 1. Refresh profile & household members
            let me = try await client.fetchMe()
            currentUser = me.user
            householdMembers = me.householdMembers

            // 2. Download full gzipped catalogue bundle (1.69 MB) once on first sign-in
            if store.recipeCount() == 0 {
                syncStatus = "Downloading 2,476 recipes…"
                let bundle = try await client.downloadCatalogueBundle()
                syncStatus = "Indexing recipes for offline search…"
                let storeRef = store
                await Task.detached(priority: .userInitiated) {
                    storeRef.replaceAllRecipes(bundle.recipes)
                    storeRef.setMeta("catalogue_built_at", bundle.builtAt)
                }.value
            }

            // 3. Flush any offline mutations made while in airplane mode
            await flushPendingOps()

            // 4. Delta sync household favorites, ratings, and notes
            syncStatus = "Syncing household data…"
            let since = store.getMeta("last_sync_at") ?? "1970-01-01T00:00:00.000Z"
            let delta = try await client.sync(since: since)
            for fav in delta.favorites {
                store.setFavorite(recipeId: fav.recipeId, saved: fav.deletedAt == nil, updatedAt: fav.updatedAt)
            }
            for r in delta.ratings {
                store.setRating(recipeId: r.recipeId, rating: r.deletedAt == nil ? r.rating : nil, updatedAt: r.updatedAt)
            }
            // Keep only the latest note per recipe (cross-household single note).
            let latestNotes = Dictionary(grouping: delta.notes, by: \.recipeId)
                .compactMapValues { group in group.max(by: { $0.updatedAt < $1.updatedAt }) }
            for (recipeId, n) in latestNotes {
                store.setNote(n.deletedAt == nil ? n.body : nil, for: recipeId, updatedAt: n.updatedAt)
            }
            store.setMeta("last_sync_at", delta.serverTime)
            syncStatus = nil
            reloadLocalMetadata()
        } catch APIError.unauthorized {
            syncStatus = nil
            await signOut()
        } catch {
            // Offline is normal: keep using local SQLite cache silently unless we have 0 recipes.
            syncStatus = nil
            if store.recipeCount() == 0 {
                loadError = error.localizedDescription
            }
        }
    }

    private func flushPendingOps() async {
        let ops = store.loadPendingOps()
        for op in ops {
            do {
                switch op.kind {
                case "favorite":
                    try await client.setFavorite(recipeId: op.recipeId, saved: op.payload == "1")
                case "rating":
                    try await client.setRating(recipeId: op.recipeId, rating: Int(op.payload))
                case "note":
                    if op.payload.isEmpty {
                        try await client.deleteNote(recipeId: op.recipeId)
                    } else {
                        let saved = try await client.saveNote(recipeId: op.recipeId, body: op.payload)
                        store.setNote(saved.body, for: saved.recipeId, updatedAt: saved.updatedAt)
                    }
                default:
                    break
                }
                store.deletePendingOp(id: op.id)
            } catch {
                break // Still offline; retry next foreground
            }
        }
    }

    // MARK: Queries (Async off-main-thread SQLite + FTS5)

    func queryRecipesAsync(
        search: String = "",
        category: String? = nil,
        maxMinutes: Int? = nil,
        cuisine: String? = nil,
        favoritesOnly: Bool = false
    ) async -> [Recipe] {
        let storeRef = store
        return await Task.detached(priority: .userInitiated) {
            storeRef.queryRecipes(
                search: search,
                category: category,
                maxMinutes: maxMinutes,
                cuisine: cuisine,
                favoritesOnly: favoritesOnly
            )
        }.value
    }

    // MARK: Photos & Dynamic Palettes

    func image(for recipe: Recipe, variant: APIClient.PhotoVariant = .hero) -> UIImage? {
        let key = "\(variant.rawValue)/\(recipe.id)"
        if let img = inMemoryImages[key] { return img }
        // Fallback to thumb if hero isn't loaded yet
        if variant == .hero, let thumb = inMemoryImages["thumb/\(recipe.id)"] { return thumb }
        return nil
    }

    func loadImage(for recipe: Recipe, variant: APIClient.PhotoVariant, extractPalette: Bool = false) async -> UIImage? {
        guard let photoId = recipe.resolvedPhotoId else { return nil }
        let key = "\(variant.rawValue)/\(recipe.id)"
        let img: UIImage?
        if let cached = inMemoryImages[key] {
            img = cached
        } else {
            img = await PhotoCache.shared.image(variant: variant, recipeId: photoId, client: client)
            if let img { inMemoryImages[key] = img }
        }
        if extractPalette, let img, palettes[recipe.id] == nil {
            let computed = await Task.detached(priority: .userInitiated) {
                PaletteExtractor.palette(for: img)
            }.value
            palettes[recipe.id] = computed
        }
        return img
    }

    func palette(for recipe: Recipe) -> RecipePalette {
        palettes[recipe.id] ?? .fallback
    }

    // MARK: Household Favorites, Ratings, Notes & Cook History (Optimistic + Offline Queue)

    func isFavorite(_ recipeId: String) -> Bool {
        favoriteIds.contains(recipeId)
    }

    func toggleFavorite(_ recipeId: String) {
        let next = !favoriteIds.contains(recipeId)
        let now = ISO8601DateFormatter().string(from: .now)
        if next { favoriteIds.insert(recipeId) } else { favoriteIds.remove(recipeId) }
        store.setFavorite(recipeId: recipeId, saved: next, updatedAt: now)
        dataVersion &+= 1

        Task {
            do {
                try await client.setFavorite(recipeId: recipeId, saved: next)
            } catch {
                store.enqueueOp(kind: "favorite", recipeId: recipeId, payload: next ? "1" : "0")
            }
        }
    }

    func rating(for recipeId: String) -> Int? {
        ratings[recipeId]
    }

    func setRating(_ rating: Int?, for recipeId: String) {
        let now = ISO8601DateFormatter().string(from: .now)
        ratings[recipeId] = rating
        store.setRating(recipeId: recipeId, rating: rating, updatedAt: now)
        dataVersion &+= 1

        Task {
            do {
                try await client.setRating(recipeId: recipeId, rating: rating)
            } catch {
                store.enqueueOp(kind: "rating", recipeId: recipeId, payload: rating.map(String.init) ?? "")
            }
        }
    }

    func note(for recipeId: String) -> String? {
        _ = dataVersion
        return store.loadNote(for: recipeId)
    }

    func saveNote(_ text: String, for recipeId: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = ISO8601DateFormatter().string(from: .now)
        store.setNote(trimmed.isEmpty ? nil : trimmed, for: recipeId, updatedAt: now)
        dataVersion &+= 1

        Task {
            do {
                if trimmed.isEmpty {
                    try await client.deleteNote(recipeId: recipeId)
                } else {
                    let saved = try await client.saveNote(recipeId: recipeId, body: trimmed)
                    store.setNote(saved.body, for: saved.recipeId, updatedAt: saved.updatedAt)
                    dataVersion &+= 1
                }
            } catch {
                store.enqueueOp(kind: "note", recipeId: recipeId, payload: trimmed)
            }
        }
    }
}
