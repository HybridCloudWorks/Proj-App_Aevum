import CryptoKit
import ImageIO
import Observation
import UIKit

/// Loads photos once, keeps them on the phone, and hands screens a picture no
/// larger than they need.
@MainActor
@Observable
final class ImageStore {
    @ObservationIgnored private let backend: any ArchiveBackend
    @ObservationIgnored private let pictures = NSCache<NSString, UIImage>()
    @ObservationIgnored private var downloads: [String: Task<Data, Error>] = [:]
    @ObservationIgnored private let files: ImageFiles

    init(backend: any ArchiveBackend, folder: URL? = nil) {
        self.backend = backend
        files = ImageFiles(folder: folder ?? URL.cachesDirectory.appending(path: "photos", directoryHint: .isDirectory))
        pictures.totalCostLimit = 150 * 1024 * 1024
    }

    func image(at path: String, maximumPixels: Int) async throws -> UIImage {
        let key = "\(maximumPixels)|\(path)" as NSString
        if let picture = pictures.object(forKey: key) { return picture }
        let data = try await data(at: path)
        guard let picture = await Self.decode(data, maximumPixels: maximumPixels) else { throw AevumError.unreadableImage }
        pictures.setObject(picture, forKey: key, cost: Int(picture.size.width * picture.size.height * picture.scale * picture.scale * 4))
        return picture
    }

    func data(at path: String) async throws -> Data {
        if let saved = await files.read(path) { return saved }
        if let running = downloads[path] { return try await running.value }
        let download = Task { try await backend.imageData(at: path) }
        downloads[path] = download
        defer { downloads[path] = nil }
        let data = try await download.value
        await files.write(data, path)
        return data
    }

    func forgetEverything() {
        pictures.removeAllObjects()
        downloads.values.forEach { $0.cancel() }
        downloads = [:]
        try? FileManager.default.removeItem(at: Self.exports)
        Task { await files.removeAll() }
    }

    /// Copies made for the share sheet. They go when the person signs out.
    static let exports = URL.temporaryDirectory.appending(path: "exports", directoryHint: .isDirectory)

    /// The untouched original, under a readable name, for sharing, saving or a closer look.
    func file(of photo: Photo) async -> URL? {
        guard let path = photo.originalPath, let data = try? await data(at: path) else { return nil }
        let folder = Self.exports.appending(path: photo.id, directoryHint: .isDirectory)
        let safeName = photo.caption.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: " ")
        let file = folder
            .appending(path: safeName.isEmpty ? "Photo" : String(safeName.prefix(80)))
            .appendingPathExtension((path as NSString).pathExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            return file
        } catch {
            return nil
        }
    }

    private nonisolated static func decode(_ data: Data, maximumPixels: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
            ]
            guard
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { return nil }
            return UIImage(cgImage: image)
        }.value
    }
}

/// Downloaded photos in the caches folder. iOS may empty it at any time, and
/// the files can only be read while the phone is unlocked.
actor ImageFiles {
    private let folder: URL

    init(folder: URL) { self.folder = folder }

    private func file(_ path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8))
        return folder.appending(path: digest.map { String(format: "%02x", $0) }.joined())
    }

    func read(_ path: String) -> Data? { try? Data(contentsOf: file(path)) }

    func write(_ data: Data, _ path: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(path), options: [.atomic, .completeFileProtection])
    }

    func removeAll() { try? FileManager.default.removeItem(at: folder) }
}
