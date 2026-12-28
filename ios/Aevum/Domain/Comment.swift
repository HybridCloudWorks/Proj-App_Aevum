import Foundation

/// Something in the archive that people can talk about or report. A record is meant
/// by its first page.
enum Subject: Hashable, Sendable {
    case item(Photo.ID)
    case person(Person.ID)
}

struct Comment: Identifiable, Hashable, Sendable {
    let id: String
    let subject: Subject
    let text: String
    let authorID: Account.ID
    let addedAt: Date
    var isHidden = false

    static let maximumLength = 2000
}

/// Something a relative wants the owner to look at.
struct Report: Identifiable, Hashable, Sendable {
    enum Reason: String, CaseIterable, Identifiable, Sendable {
        case hurtful, `private`, untrue, other

        var id: String { rawValue }

        var title: String {
            switch self {
            case .hurtful: "It's hurtful or offensive"
            case .private: "It's too private"
            case .untrue: "It isn't true"
            case .other: "Something else"
            }
        }
    }

    enum Target: Hashable, Sendable {
        case item(Photo.ID)
        case person(Person.ID)
        case comment(Comment.ID)
    }

    let id: String
    let target: Target
    let reason: Reason
    let note: String
    let reporterID: Account.ID
    let addedAt: Date

    static let maximumLength = 500
}

/// What relatives did lately, newest first. It is worked out from what is there, so
/// nothing about anybody's visits is kept.
struct News: Identifiable, Hashable {
    enum What: Hashable {
        /// Photos somebody added on one day.
        case photos([Photo.ID])
        case record(FamilyRecord.ID, title: String)
        case story(Photo.ID, title: String)
        case comment(Comment.ID, about: Subject, text: String)
    }

    let what: What
    let by: Account.ID
    let at: Date

    var id: What { what }

    /// Leaves out what this person did.
    static func gather(photos: [Photo], records: [FamilyRecord], stories: [Photo], comments: [Comment], for me: Account.ID) -> [News] {
        let days = Dictionary(grouping: photos.filter { $0.addedBy != me }) {
            [$0.addedBy, ArchiveSnapshot.day($0.addedAt)]
        }
        var news = days.values.map { photos in
            let photos = photos.sorted { ($0.addedAt, $0.id) > ($1.addedAt, $1.id) }
            return News(what: .photos(photos.map(\.id)), by: photos[0].addedBy, at: photos[0].addedAt)
        }
        news += records.compactMap { record in
            record.pages.first.map { News(what: .record(record.id, title: record.title), by: $0.addedBy, at: $0.addedAt) }
        }
        news += stories.map { News(what: .story($0.id, title: $0.caption), by: $0.addedBy, at: $0.addedAt) }
        news += comments.map { News(what: .comment($0.id, about: $0.subject, text: $0.text), by: $0.authorID, at: $0.addedAt) }
        return news.filter { $0.by != me }.sorted { $0.at > $1.at }
    }
}
