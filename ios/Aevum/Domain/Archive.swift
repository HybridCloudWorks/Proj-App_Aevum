import Foundation

/// The signed-in person. Never the same thing as somebody in the family tree.
struct Account: Identifiable, Hashable, Sendable {
    let id: String
    var displayName: String
}

enum Role: String, Sendable, CaseIterable {
    case owner, editor, viewer

    var canEdit: Bool { self != .viewer }

    var title: String {
        switch self {
        case .owner: "Owner"
        case .editor: "Can add and edit"
        case .viewer: "Can look"
        }
    }
}

struct Family: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var ownerID: String
    var ownerName: String
    var memberIDs: [String]
}

/// Somebody who can open the family's archive.
struct Member: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var role: Role
}

struct Person: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var birth: PartialDate?
    var death: PartialDate?
    var isDeceased = false
    var biography = ""
    var birthPlace: Place?
    var deathPlace: Place?
    var events: [LifeEvent] = []
    var parentIDs: [String] = []
    var spouseIDs: [String] = []
    var photoID: String?
    /// Only the owner of the archive can see this person.
    var isHidden = false

    init(id: String = UUID().uuidString.lowercased(), name: String) {
        self.id = id
        self.name = name
    }

    var hasDied: Bool { isDeceased || death != nil }

    /// "1931 to 2004", "Born 1931", "Died 2004" or nothing.
    var lifeSpan: String? {
        switch (birth, death) {
        case let (birth?, death?): "\(birth.year) to \(death.year)"
        case let (birth?, nil): "Born \(birth.year)"
        case let (nil, death?): "Died \(death.year)"
        case (nil, nil): nil
        }
    }

    var initials: String {
        let words = name.split(whereSeparator: \.isWhitespace)
        let letters = [words.first?.first, words.count > 1 ? words.last?.first : nil]
        return String(letters.compactMap { $0 }).uppercased()
    }

    /// Oldest first, then by name, with a stable last resort.
    static func inFamilyOrder(_ left: Person, _ right: Person) -> Bool {
        if left.birth != right.birth {
            guard let leftBirth = left.birth else { return false }
            guard let rightBirth = right.birth else { return true }
            return leftBirth < rightBirth
        }
        let names = left.name.localizedStandardCompare(right.name)
        return names == .orderedSame ? left.id < right.id : names == .orderedAscending
    }
}

struct Photo: Identifiable, Hashable, Sendable {
    enum Status: String, Sendable {
        case uploading, uploaded, processing, processed
        case uploadFailed = "upload_failed"
        case processingFailed = "processing_failed"
    }

    let id: String
    var caption = ""
    var story = ""
    var personIDs: [String] = []
    var faces: [FaceTag] = []
    var takenAt: Date?
    var place: Place?
    /// Set when this is a page of a document and not a photo.
    var record: RecordPage?
    /// Set when this is a recording and not a picture.
    var sound: Sound?
    /// Set when this is a repaired copy of another photo. It shows with that one only.
    var repairOf: String?
    /// Only the owner of the archive can see this.
    var isHidden = false
    var addedAt: Date
    var addedBy: String
    var status: Status = .uploaded
    /// What the original takes up. Zero for photos from before anything was counted.
    var bytes = 0
    var originalPath: String?
    var displayPath: String?
    var thumbnailPath: String?

    /// The original is safe as soon as it is uploaded, whatever happens later.
    var isVisible: Bool {
        originalPath != nil && status != .uploading && status != .uploadFailed
    }

    var date: Date { takenAt ?? addedAt }
    var gridPath: String? { thumbnailPath ?? displayPath ?? originalPath }
    var screenPath: String? { displayPath ?? originalPath }
}

struct Invitation: Identifiable, Hashable, Sendable {
    let code: InvitationCode
    var familyID: String
    var familyName: String
    var role: Role
    var createdBy: String
    var expiresAt: Date

    var id: String { code.rawValue }
}
