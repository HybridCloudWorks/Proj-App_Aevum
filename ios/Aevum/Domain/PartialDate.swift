import Foundation

/// A date a family may only half remember: a year, a month in a year, or a full day.
/// Stored as `YYYY`, `YYYY-MM` or `YYYY-MM-DD` (docs/data-contract.md).
struct PartialDate: Hashable, Sendable, Comparable {
    let year: Int
    let month: Int?
    let day: Int?

    /// Returns nil for anything that is not a real date, such as 30 February.
    init?(year: Int, month: Int? = nil, day: Int? = nil) {
        guard (1...9999).contains(year) else { return nil }
        if let month {
            guard (1...12).contains(month) else { return nil }
        } else if day != nil {
            return nil
        }
        if let month, let day {
            guard day >= 1, day <= Self.days(inMonth: month, year: year) else { return nil }
        }
        self.year = year
        self.month = month
        self.day = day
    }

    init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts[0].count == 4 else { return nil }
        guard parts.dropFirst().allSatisfy({ $0.count == 2 }) else { return nil }
        let numbers = parts.compactMap { part in
            part.allSatisfy(\.isASCIIDigit) ? Int(part) : nil
        }
        guard numbers.count == parts.count else { return nil }
        self.init(
            year: numbers[0],
            month: numbers.count > 1 ? numbers[1] : nil,
            day: numbers.count > 2 ? numbers[2] : nil
        )
    }

    var storageText: String {
        var text = String(format: "%04d", year)
        if let month { text += String(format: "-%02d", month) }
        if let day { text += String(format: "-%02d", day) }
        return text
    }

    /// "1931", "May 1931" or "May 12, 1931", in the reader's own language.
    var displayText: String {
        guard let month else { return String(year) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day ?? 1)) else {
            return storageText
        }
        var style = Date.FormatStyle(calendar: calendar, timeZone: .gmt).year().month(.wide)
        if day != nil { style = style.day() }
        return date.formatted(style)
    }

    /// An unknown month or day sorts before the known ones in the same year.
    static func < (left: PartialDate, right: PartialDate) -> Bool {
        (left.year, left.month ?? 0, left.day ?? 0) < (right.year, right.month ?? 0, right.day ?? 0)
    }

    static func days(inMonth month: Int, year: Int) -> Int {
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return isLeap ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
