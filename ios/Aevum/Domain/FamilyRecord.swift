import Foundation

/// What kind of paper somebody kept.
enum RecordKind: String, Sendable, CaseIterable, Identifiable {
    case birth, marriage, death, census, military, travel, letter, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .birth: "Birth certificate"
        case .marriage: "Marriage certificate"
        case .death: "Death certificate"
        case .census: "Census page"
        case .military: "Military record"
        case .travel: "Travel or immigration record"
        case .letter: "Letter"
        case .other: "Other document"
        }
    }
}

/// Says that a stored picture is one page of a document and not a photo.
struct RecordPage: Hashable, Sendable {
    /// The same for every page of one document.
    var recordID: String
    var kind: RecordKind
    /// Counts from 1.
    var number: Int
}

/// What is known about a picture when it is added.
struct PhotoDraft: Hashable, Sendable {
    var personIDs: [Person.ID] = []
    var caption = ""
    var story = ""
    /// When nil, the date in the file counts.
    var takenAt: Date?
    var place: Place?
    var record: RecordPage?
    var sound: Sound?
    var repairOf: Photo.ID?
    var isHidden = false
}

/// A document of one or more pages. Each page is stored like a photo. The title,
/// date, place and people are the same on every page, and the text is on the first.
struct FamilyRecord: Identifiable, Hashable, Sendable {
    let id: String
    let kind: RecordKind
    let pages: [Photo]

    private var first: Photo { pages[0] }
    var title: String { first.caption.isEmpty ? kind.title : first.caption }
    var text: String { first.story }
    var date: Date? { first.takenAt }
    var place: Place? { first.place }
    var personIDs: [Person.ID] { first.personIDs }
    var isHidden: Bool { pages.contains(where: \.isHidden) }

    /// Puts pages together, newest document first.
    static func gather(_ items: [Photo]) -> [FamilyRecord] {
        Dictionary(grouping: items.filter { $0.record != nil }) { $0.record!.recordID }
            .map { id, pages in
                let pages = pages.sorted { ($0.record!.number, $0.id) < ($1.record!.number, $1.id) }
                return FamilyRecord(id: id, kind: pages[0].record!.kind, pages: pages)
            }
            .sorted { ($0.pages[0].addedAt, $0.id) > ($1.pages[0].addedAt, $1.id) }
    }

    /// The pages after an edit. Only those that changed have to be saved.
    func changed(to draft: PhotoDraft, kind: RecordKind) -> [Photo] {
        pages.enumerated().compactMap { index, page in
            var edited = page
            edited.caption = draft.caption
            edited.story = index == 0 ? draft.story : page.story
            edited.takenAt = draft.takenAt
            edited.place = draft.place
            edited.personIDs = draft.personIDs
            edited.record?.kind = kind
            edited.isHidden = draft.isHidden
            return edited == page ? nil : edited
        }
    }
}
