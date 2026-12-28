import Foundation

/// Everything that goes into an export, and the name each file gets. The same
/// archive always gets the same names, so an export that was cut off can go on.
struct ArchiveSnapshot: Sendable {
    struct Item: Identifiable, Sendable {
        let photo: Photo
        /// Where the original goes, from the top of the exported folder.
        let file: String
        /// A small JPEG for the page, because no browser likes thousands of originals
        /// and few can show HEIC.
        let preview: String
        /// "1962", "Undated", "Records" or "Voice stories".
        let group: String

        var id: String { photo.id }
    }

    let familyName: String
    let madeBy: String
    let madeOn: Date
    let graph: FamilyGraph
    let items: [Item]

    init(family: Family, madeBy account: Account, people: [Person], photos: [Photo], madeOn: Date = Date()) {
        familyName = family.name
        madeBy = account.displayName
        self.madeOn = madeOn
        graph = FamilyGraph(people)

        let records = FamilyRecord.gather(photos).sorted {
            ($0.date ?? .distantFuture, $0.title, $0.id) < ($1.date ?? .distantFuture, $1.title, $1.id)
        }
        let stories = photos.filter { $0.sound != nil }.sorted { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) }
        let ordered = photos.filter { $0.record == nil && $0.sound == nil }.sorted {
            ($0.takenAt ?? .distantFuture, $0.addedAt, $0.id) < ($1.takenAt ?? .distantFuture, $1.addedAt, $1.id)
        } + records.flatMap(\.pages) + stories
        var taken: Set<String> = []
        items = ordered.enumerated().map { index, photo in
            let day = photo.takenAt.map(Self.day)
            let group = photo.sound != nil ? "Voice stories" : photo.record != nil ? "Records" : day.map { String($0.prefix(4)) } ?? "Undated"
            let title = photo.caption.isEmpty ? photo.record?.kind.title ?? (photo.sound == nil ? "" : "Story") : photo.caption
            let page = photo.record.map { "page \($0.number)" }
            let copy = photo.repairOf == nil ? nil : "(repaired)"
            let words = [day, Self.fileName(title), page, copy].compactMap { $0 }.filter { !$0.isEmpty }
            let name = words.isEmpty ? "Photo" : words.joined(separator: " ")
            let kind = photo.originalPath.map { ($0 as NSString).pathExtension } ?? ""
            let folder = photo.record == nil && photo.sound == nil ? "Photos/\(group)" : group
            var file = "\(folder)/\(name).\(kind)"
            var number = 2
            // Windows and most Macs see "Lake.jpg" and "lake.jpg" as one file.
            while !taken.insert(file.lowercased()).inserted {
                file = "\(folder)/\(name) \(number).\(kind)"
                number += 1
            }
            return Item(
                photo: photo, file: file, preview: String(format: "Pictures for the page/%05d.jpg", index + 1), group: group
            )
        }
    }

    var folderName: String {
        ["Aevum", Self.fileName(familyName), Self.day(madeOn)].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func photos(of person: Person) -> [Item] {
        items.filter { $0.photo.personIDs.contains(person.id) }
    }

    /// 1962-06-12, so that files sort by date everywhere.
    static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Leaves out what a file name can't hold on a Mac, on Windows or on a USB drive.
    static func fileName(_ text: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var name = text.components(separatedBy: forbidden).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while name.utf8.count > 160 { name.removeLast() }
        return name.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    }
}
