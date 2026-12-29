import Foundation
import ImageIO
import Observation
import UIKit
import UniformTypeIdentifiers

/// Copies the whole archive into a folder somebody picked: every original byte for
/// byte, a page to look through, and the family tree. It only reads the archive.
@MainActor
@Observable
final class ArchiveExporter {
    enum Phase: Equatable {
        case ready, writing, stopped(AevumError), done
    }

    private(set) var phase: Phase = .ready
    private(set) var copied = 0
    private(set) var total = 0
    /// Photos the server didn't hand over whole. The page marks them.
    private(set) var missing: Set<String> = []
    private(set) var folder: URL?

    private let session: FamilySession
    private var place: URL?
    private var snapshot: ArchiveSnapshot?
    private var work: Task<Void, Never>?

    init(session: FamilySession) { self.session = session }

    func start(in place: URL) {
        self.place = place
        snapshot = ArchiveSnapshot(
            family: session.family, madeBy: session.account, people: session.people, photos: session.items
        )
        resume()
    }

    /// Goes on where it stopped: whatever is in the folder already stays.
    func resume() {
        guard phase != .writing, let place, let snapshot else { return }
        phase = .writing
        copied = 0
        total = snapshot.items.count
        missing = []
        work = Task { await write(snapshot, in: place) }
    }

    func stop() { work?.cancel() }

    /// Four at a time keeps a fast connection busy and at most 40 MB in memory.
    private static let atOnce = 4

    private func write(_ snapshot: ArchiveSnapshot, in place: URL) async {
        // The screen going dark would suspend the app and the export with it.
        UIApplication.shared.isIdleTimerDisabled = true
        let isBorrowed = place.startAccessingSecurityScopedResource()
        defer {
            if isBorrowed { place.stopAccessingSecurityScopedResource() }
            UIApplication.shared.isIdleTimerDisabled = false
        }

        let root = place.appending(path: snapshot.folderName, directoryHint: .isDirectory)
        folder = root
        let files = ExportFolder(root: root)
        do {
            try await files.prepare(for: snapshot.items)
            try await withThrowingTaskGroup(of: String?.self) { group in
                var waiting = snapshot.items.makeIterator()
                func addNext() {
                    guard let item = waiting.next() else { return }
                    group.addTask { try await self.copy(item, to: files) }
                }
                for _ in 0..<Self.atOnce { addNext() }
                while let lost = try await group.next() {
                    copied += 1
                    if let lost { missing.insert(lost) }
                    addNext()
                }
            }
            try Task.checkCancellation()
            try await files.write(
                Data(FamilyTreeFile(snapshot, without: missing).text.utf8), to: "Family tree.ged"
            )
            try await files.write(
                Data(ArchivePage(snapshot: snapshot, missing: missing).html.utf8), to: "Start here.html"
            )
            phase = .done
        } catch {
            // Whichever way a stop shows, it isn't something that went wrong.
            phase = Task.isCancelled ? .ready : .stopped(error as? AevumError ?? .exportNotWritten)
        }
    }

    /// Returns the photo's ID when it couldn't be had. Throws when going on is no use.
    private func copy(_ item: ArchiveSnapshot.Item, to files: ExportFolder) async throws -> String? {
        if await files.holds(item) { return nil }
        guard let path = item.photo.originalPath else { return item.id }
        do {
            let data = try await session.backend.imageData(at: path)
            try Task.checkCancellation()
            guard item.photo.bytes == 0 || data.count == item.photo.bytes else { return item.id }
            try await files.write(data, to: item.file)
            if item.photo.sound == nil { await files.writePreview(of: data, to: item.preview) }
            return nil
        } catch AevumError.unavailable {
            return item.id
        }
    }
}

/// The folder on disk. An actor, so that writing never holds up the screen.
actor ExportFolder {
    private let root: URL

    init(root: URL) { self.root = root }

    /// Checks the space first. A copy that stops at the last photo helps nobody.
    func prepare(for items: [ArchiveSnapshot.Item]) throws {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch { throw Self.translate(error) }
        let needed = items.filter { !holds($0) }.reduce(0) { $0 + Int64($1.photo.bytes) }
        let free = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        // A USB drive may not say, which reads as zero.
        if let free, free > 0, needed > free { throw AevumError.exportNeedsSpace }
    }

    /// True when an earlier try finished this photo.
    func holds(_ item: ArchiveSnapshot.Item) -> Bool {
        guard item.photo.bytes > 0 else { return false }
        // A recording has no picture for the page.
        guard item.photo.sound != nil || FileManager.default.fileExists(atPath: url(item.preview).path) else { return false }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url(item.file).path)
        return attributes?[.size] as? Int == item.photo.bytes
    }

    func write(_ data: Data, to file: String) throws {
        do {
            let url = url(file)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch { throw Self.translate(error) }
    }

    /// The page can do without one, so this never stops an export.
    func writePreview(of data: Data, to file: String) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1000,
        ]
        let output = NSMutableData()
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return }
        try? write(output as Data, to: file)
    }

    private func url(_ file: String) -> URL { root.appending(path: file) }

    private static func translate(_ error: Error) -> AevumError {
        (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .exportNeedsSpace : .exportNotWritten
    }
}
