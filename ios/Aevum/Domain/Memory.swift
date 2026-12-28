import Foundation

/// The photo the home screen opens with.
///
/// Every relative sees the same one all day. The best is a photo taken on this
/// day in an earlier year, then one from the same month, then any photo at all.
struct Memory: Equatable {
    enum Reason: Equatable {
        case thisDay(yearsAgo: Int)
        case thisMonth
        case anyDay
    }

    let photo: Photo
    let reason: Reason

    static func of(_ day: Date, in photos: [Photo], calendar: Calendar = .current) -> Memory? {
        let today = calendar.dateComponents([.year, .month, .day], from: day)
        var thisDay: [Photo] = []
        var thisMonth: [Photo] = []
        for photo in photos {
            guard let taken = photo.takenAt.map({ calendar.dateComponents([.year, .month, .day], from: $0) }) else { continue }
            guard let year = taken.year, let thisYear = today.year, year < thisYear, taken.month == today.month else { continue }
            thisMonth.append(photo)
            if taken.day == today.day { thisDay.append(photo) }
        }
        // The number changes once a day, so each day turns to the next photo.
        let turn = calendar.ordinality(of: .day, in: .era, for: day) ?? 0
        func pick(_ choices: [Photo]) -> Photo? {
            choices.isEmpty ? nil : choices.sorted { $0.id < $1.id }[turn % choices.count]
        }
        if let photo = pick(thisDay), let taken = photo.takenAt {
            let years = (today.year ?? 0) - calendar.component(.year, from: taken)
            return Memory(photo: photo, reason: .thisDay(yearsAgo: years))
        }
        if let photo = pick(thisMonth) { return Memory(photo: photo, reason: .thisMonth) }
        return pick(photos).map { Memory(photo: $0, reason: .anyDay) }
    }
}
