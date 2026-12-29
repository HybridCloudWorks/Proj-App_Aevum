import Foundation

/// Looks through everything the family wrote down: names, stories, captions,
/// who is in a photo, places, months and years. Every word has to be found somewhere.
struct ArchiveSearch {
    struct Results: Equatable {
        var people: [Person] = []
        var photos: [Photo] = []
        var records: [FamilyRecord] = []
        var stories: [Photo] = []
        var isEmpty: Bool { people.isEmpty && photos.isEmpty && records.isEmpty && stories.isEmpty }
    }

    /// Ten years, such as the 1960s.
    struct Decade: Hashable, Identifiable, Comparable {
        let start: Int
        var id: Int { start }
        var title: String { "\(String(start))s" }

        init(year: Int) { start = year - year % 10 }

        /// "1960s", and nothing else.
        init?(_ word: String) {
            guard word.count == 5, word.last?.lowercased() == "s", let year = Int(word.dropLast()), year % 10 == 0 else { return nil }
            start = year
        }

        func contains(_ year: Int) -> Bool { year - year % 10 == start }

        static func < (left: Decade, right: Decade) -> Bool { left.start < right.start }
    }

    private let words: [String]
    private let decade: Decade?
    private let calendar: Calendar

    init(_ text: String, in decade: Decade? = nil, calendar: Calendar = .current) {
        words = text.split { $0.isWhitespace || $0 == "," }.map(String.init)
        self.decade = decade
        self.calendar = calendar
    }

    /// Nothing was asked, which is not the same as nothing being found.
    var isBlank: Bool { words.isEmpty && decade == nil }

    func results(in graph: FamilyGraph, _ photos: [Photo], _ records: [FamilyRecord] = [], _ stories: [Photo] = []) -> Results {
        guard !isBlank else { return Results() }
        return Results(
            people: graph.people.filter { matches($0) },
            photos: photos.filter { matches($0, graph) }.sorted { $0.date > $1.date },
            // Its first page holds everything that was written about it.
            records: records.filter { matches($0.pages[0], graph, also: $0.title + " " + $0.kind.title) },
            stories: stories.filter { matches($0, graph) }
        )
    }

    /// The decades there is something from, oldest first.
    static func decades(in graph: FamilyGraph, _ photos: [Photo], calendar: Calendar = .current) -> [Decade] {
        let photoYears = photos.compactMap { $0.takenAt.map { calendar.component(.year, from: $0) } }
        let peopleYears = graph.people.flatMap { years(of: $0) }
        return Set((photoYears + peopleYears).map(Decade.init(year:))).sorted()
    }

    private static func dates(of person: Person) -> [PartialDate] {
        ([person.birth, person.death] + person.events.map(\.date)).compactMap { $0 }
    }

    private static func years(of person: Person) -> [Int] { dates(of: person).map(\.year) }

    private func matches(_ person: Person) -> Bool {
        let years = Self.years(of: person)
        if let decade, !years.contains(where: decade.contains) { return false }
        let places = ([person.birthPlace, person.deathPlace] + person.events.map(\.place)).compactMap { $0?.name }
        return finds(
            [person.name, person.biography] + places + person.events.map(\.title),
            years: years, months: Self.dates(of: person).compactMap(\.month)
        )
    }

    private func matches(_ photo: Photo, _ graph: FamilyGraph, also words: String = "") -> Bool {
        let taken = photo.takenAt.map { calendar.dateComponents([.year, .month], from: $0) }
        let years = [taken?.year].compactMap { $0 }
        if let decade, !years.contains(where: decade.contains) { return false }
        let names = photo.personIDs.compactMap { graph[$0]?.name }
        let place = [photo.place?.name].compactMap { $0 }
        return finds([photo.caption, photo.story, words] + names + place, years: years, months: [taken?.month].compactMap { $0 })
    }

    private func finds(_ texts: [String], years: [Int], months: [Int]) -> Bool {
        let dates = years.map(String.init) + months.map { calendar.monthSymbols[$0 - 1] }
        return words.allSatisfy { word in
            if let decade = Decade(word), years.contains(where: decade.contains) { return true }
            return (texts + dates).contains { $0.localizedStandardContains(word) }
        }
    }
}
