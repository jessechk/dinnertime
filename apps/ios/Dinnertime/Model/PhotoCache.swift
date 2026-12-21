import Foundation
import ImageIO
import UIKit

/// Two-tier (memory + disk) WebP photo cache for thumbnails (480px) and heroes (1290px).
actor PhotoCache {
    static let shared = PhotoCache()

    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let baseDir: URL

    init() {
        memory.countLimit = 250
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        baseDir = caches.appendingPathComponent("photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir.appendingPathComponent("thumb"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: baseDir.appendingPathComponent("hero"), withIntermediateDirectories: true)
    }

    private func fileURL(variant: APIClient.PhotoVariant, recipeId: String) -> URL {
        baseDir.appendingPathComponent(variant.rawValue).appendingPathComponent("\(recipeId).webp")
    }

    private func cacheKey(_ variant: APIClient.PhotoVariant, _ recipeId: String) -> String {
        "\(variant.rawValue)/\(recipeId)"
    }

    /// Eagerly decodes WebP off the main thread via ImageIO without triggering UIImage.preparingForDisplay()'s -17102 WebP warning.
    private static func decodeWebP(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }

    func cachedImage(variant: APIClient.PhotoVariant, recipeId: String) -> UIImage? {
        let key = cacheKey(variant, recipeId)
        if let img = memory.object(forKey: key as NSString) { return img }
        let url = fileURL(variant: variant, recipeId: recipeId)
        guard let data = try? Data(contentsOf: url), let img = Self.decodeWebP(data) else { return nil }
        memory.setObject(img, forKey: key as NSString)
        return img
    }

    func image(variant: APIClient.PhotoVariant, recipeId: String, client: APIClient) async -> UIImage? {
        if let existing = cachedImage(variant: variant, recipeId: recipeId) { return existing }
        let key = cacheKey(variant, recipeId)
        if let running = inFlight[key] { return await running.value }

        let dest = fileURL(variant: variant, recipeId: recipeId)
        let task = Task<UIImage?, Never> {
            guard let data = try? await client.fetchPhotoData(variant: variant, recipeId: recipeId),
                  let img = Self.decodeWebP(data) else { return nil }
            try? data.write(to: dest, options: .atomic)
            return img
        }
        inFlight[key] = task
        let img = await task.value
        inFlight[key] = nil
        if let img { memory.setObject(img, forKey: key as NSString) }
        return img
    }

    func clearAll() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: baseDir)
        try? FileManager.default.createDirectory(at: baseDir.appendingPathComponent("thumb"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: baseDir.appendingPathComponent("hero"), withIntermediateDirectories: true)
    }
}
