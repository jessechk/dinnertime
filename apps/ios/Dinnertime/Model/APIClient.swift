import Foundation
import UIKit

enum APIError: LocalizedError {
    case unauthorized
    case server(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Your session expired. Please sign in again."
        case .server(let msg): msg
        case .invalidResponse: "Unexpected response from server."
        }
    }
}

struct APIClient: Sendable {
    static let defaultBaseURL: URL = {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "APIHost") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let urlString: String
        if raw.isEmpty {
            urlString = "http://localhost:8787"
        } else if raw.contains("://") {
            urlString = raw
        } else {
            urlString = "https://\(raw)"
        }
        return URL(string: urlString)!
    }()

    let baseURL: URL
    let token: String?

    init(baseURL: URL = APIClient.defaultBaseURL, token: String? = nil) {
        self.baseURL = baseURL
        self.token = token
    }

    private func makeRequest(_ path: String, method: String = "GET", body: (any Encodable)? = nil) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.invalidResponse }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        return req
    }

    private func send<T: Decodable>(_ path: String, method: String = "GET", body: (any Encodable)? = nil, decoder: JSONDecoder = APIClient.decoder) async throws -> T {
        let req = try makeRequest(path, method: method, body: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONDecoder().decode(ErrorBody.self, from: data).error) ?? "Server error (\(http.statusCode))"
            throw APIError.server(msg)
        }
        return try decoder.decode(T.self, from: data)
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    // MARK: Auth

    struct LoginResponse: Decodable {
        let token: String
        let expiresAt: String
    }

    func login(email: String, password: String, deviceName: String) async throws -> LoginResponse {
        struct Body: Encodable { let email, password, deviceName: String }
        return try await send("/api/auth/login", method: "POST", body: Body(email: email, password: password, deviceName: deviceName))
    }

    func register(inviteCode: String, email: String, displayName: String, password: String, deviceName: String) async throws -> LoginResponse {
        struct Body: Encodable { let inviteCode, email, displayName, password, deviceName: String }
        return try await send("/api/auth/register", method: "POST", body: Body(inviteCode: inviteCode, email: email, displayName: displayName, password: password, deviceName: deviceName))
    }

    func logout() async {
        struct Empty: Decodable {}
        _ = try? await send("/api/auth/logout", method: "POST") as Empty
    }

    struct MeResponse: Decodable {
        let user: UserProfile
        let householdMembers: [HouseholdMember]
    }

    func fetchMe() async throws -> MeResponse {
        try await send("/api/me")
    }

    func updateUnitSystem(_ unitSystem: String) async throws {
        struct Body: Encodable { let unitSystem: String }
        struct Ok: Decodable { let ok: Bool }
        let _: Ok = try await send("/api/me", method: "PATCH", body: Body(unitSystem: unitSystem))
    }

    struct InviteResponse: Decodable {
        let code: String
        let expiresAt: String
    }

    func createInvite() async throws -> InviteResponse {
        try await send("/api/auth/invites", method: "POST")
    }

    // MARK: Catalogue & Sync

    struct CatalogueBundle: Decodable {
        let schemaVersion: Int
        let builtAt: String
        let recipes: [Recipe]
    }

    func downloadCatalogueBundle() async throws -> CatalogueBundle {
        // URLSession automatically decompresses Content-Encoding: gzip responses.
        try await send("/api/catalogue.json.gz")
    }

    struct SyncResponse: Decodable {
        let serverTime: String
        let favorites: [SyncFavorite]
        let ratings: [SyncRating]
        let notes: [SyncNote]
        let cookHistory: [SyncCookHistory]
    }

    struct SyncFavorite: Decodable {
        let recipeId: String
        let updatedAt: String
        let deletedAt: String?
    }

    struct SyncRating: Decodable {
        let recipeId: String
        let rating: Int
        let updatedAt: String
        let deletedAt: String?
    }

    struct SyncNote: Decodable {
        let id: String
        let recipeId: String
        let authorName: String
        let body: String
        let createdAt: String
        let updatedAt: String
        let deletedAt: String?
    }

    struct SyncCookHistory: Decodable {
        let id: String
        let recipeId: String
        let servings: Int
        let cookedAt: String
        let deletedAt: String?
    }

    func sync(since: String) async throws -> SyncResponse {
        let encoded = since.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? since
        return try await send("/api/sync?since=\(encoded)")
    }

    // MARK: Photos

    enum PhotoVariant: String { case thumb, hero }

    func fetchPhotoData(variant: PhotoVariant, recipeId: String) async throws -> Data {
        let req = try makeRequest("/api/photos/\(variant.rawValue)/\(recipeId)")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw APIError.server("Photo HTTP \(http.statusCode)") }
        return data
    }

    // MARK: Mutations

    func setFavorite(recipeId: String, saved: Bool) async throws {
        struct Ok: Decodable { let ok: Bool }
        let _: Ok = try await send("/api/favorites/\(recipeId)", method: saved ? "PUT" : "DELETE")
    }

    func setRating(recipeId: String, rating: Int?) async throws {
        struct Body: Encodable { let rating: Int }
        struct Ok: Decodable { let ok: Bool }
        if let rating {
            let _: Ok = try await send("/api/ratings/\(recipeId)", method: "PUT", body: Body(rating: rating))
        } else {
            let _: Ok = try await send("/api/ratings/\(recipeId)", method: "DELETE")
        }
    }

    struct NoteCreated: Decodable {
        let id: String
        let recipeId: String
        let body: String
        let authorName: String
        let updatedAt: String
    }

    func addNote(recipeId: String, body: String) async throws -> NoteCreated {
        struct Body: Encodable { let body: String }
        return try await send("/api/notes/\(recipeId)", method: "POST", body: Body(body: body))
    }

    struct HistoryCreated: Decodable {
        let id: String
        let cookedAt: String
    }

    func markCooked(recipeId: String, servings: Int) async throws -> HistoryCreated {
        struct Body: Encodable { let recipeId: String; let servings: Int }
        return try await send("/api/history", method: "POST", body: Body(recipeId: recipeId, servings: servings))
    }
}

private struct ErrorBody: Decodable { let error: String }

private struct AnyEncodable: Encodable {
    private let _encode: (Encoder) throws -> Void
    init(_ value: any Encodable) { self._encode = value.encode(to:) }
    func encode(to encoder: Encoder) throws { try _encode(encoder) }
}
