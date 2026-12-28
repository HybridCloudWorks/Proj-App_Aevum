import Foundation

/// Who gets the archive when its owner has not opened it for a long time.
///
/// The owner names one relative. After that silence the relative may ask, and
/// after thirty more days without the owner the archive is theirs. Opening the app
/// is all it takes to stop it. The server keeps to these times, not the phone.
struct Succession: Hashable, Sendable {
    /// In days, the same numbers as in firestore.rules.
    enum Silence: Int, CaseIterable, Identifiable, Sendable {
        case halfYear = 180, year = 365, twoYears = 730

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .halfYear: "6 months"
            case .year: "1 year"
            case .twoYears: "2 years"
            }
        }
    }

    static let noticeDays = 30

    var heirID: Account.ID
    var silence: Silence
    var lastSeen: Date
    var askedAt: Date?

    /// From then on the relative can ask.
    var opensAt: Date { Self.days(silence.rawValue, after: lastSeen) }
    /// From then on the relative can take the archive over.
    var passesAt: Date? { askedAt.map { Self.days(Self.noticeDays, after: $0) } }

    func canAsk(at now: Date = Date()) -> Bool { askedAt == nil && now > opensAt }
    func canTakeOver(at now: Date = Date()) -> Bool { passesAt.map { now > $0 } ?? false }

    /// Once a day is enough to tell that the owner is around.
    func needsSign(at now: Date = Date()) -> Bool { askedAt != nil || now.timeIntervalSince(lastSeen) > 24 * 60 * 60 }

    /// When to remind an owner who stays away, before a relative can ask and again
    /// when they can.
    var reminders: [Date] { [Self.days(-Self.noticeDays, after: opensAt), Self.days(-7, after: opensAt), opensAt] }

    private static func days(_ count: Int, after date: Date) -> Date {
        date.addingTimeInterval(TimeInterval(count) * 24 * 60 * 60)
    }
}
