import XCTest
@testable import Aevum

final class HomeAndSearchTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    private func day(_ text: String) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
    }

    private func photo(_ id: String, _ caption: String = "", on date: String? = nil, of people: [String] = [], story: String = "") -> Photo {
        Photo(
            id: id, caption: caption, story: story, personIDs: people, takenAt: date.map(day),
            addedAt: day("2026-12-01"), addedBy: "me", originalPath: "families/f/media/\(id)/original/photo.jpg"
        )
    }

    private func person(_ id: String, _ name: String, _ birth: String? = nil, _ death: String? = nil, story: String = "") -> Person {
        var person = Person(id: id, name: name)
        person.birth = birth.flatMap { PartialDate($0) }
        person.death = death.flatMap { PartialDate($0) }
        person.biography = story
        return person
    }

    // MARK: The memory of the day

    func testAPhotoFromThisDayComesFirst() {
        let photos = [photo("a", on: "1991-12-12"), photo("b", on: "1991-12-28"), photo("c", on: "1974-03-28"), photo("d")]
        let memory = Memory.of(day("2026-12-28"), in: photos, calendar: calendar)
        XCTAssertEqual(memory?.photo.id, "b")
        XCTAssertEqual(memory?.reason, .thisDay(yearsAgo: 35))
    }

    func testThenOneFromTheSameMonthAndThenAnyPhoto() {
        let photos = [photo("a", on: "1991-12-12"), photo("c", on: "1974-03-28")]
        XCTAssertEqual(Memory.of(day("2026-12-28"), in: photos, calendar: calendar)?.reason, .thisMonth)
        XCTAssertEqual(Memory.of(day("2026-06-01"), in: photos, calendar: calendar)?.reason, .anyDay)
        XCTAssertEqual(Memory.of(day("2026-06-01"), in: [photo("d")], calendar: calendar)?.reason, .anyDay)
        XCTAssertNil(Memory.of(day("2026-06-01"), in: [], calendar: calendar))
    }

    func testAPhotoFromTodayIsNotAMemoryYet() {
        let memory = Memory.of(day("2026-12-28"), in: [photo("a", on: "2026-12-28")], calendar: calendar)
        XCTAssertEqual(memory?.reason, .anyDay)
    }

    func testEveryDayTurnsToTheNextPhotoWhateverTheirOrder() {
        let photos = [photo("a"), photo("b"), photo("c")]
        let ids = ["2026-06-01", "2026-06-02", "2026-06-03"].map { date in
            Memory.of(day(date), in: photos.shuffled(), calendar: calendar)?.photo.id
        }
        XCTAssertEqual(Set(ids), ["a", "b", "c"])
        XCTAssertEqual(
            Memory.of(day("2026-06-01"), in: photos, calendar: calendar),
            Memory.of(day("2026-06-01"), in: photos.reversed(), calendar: calendar)
        )
    }

    // MARK: Search

    private var graph: FamilyGraph {
        FamilyGraph([
            person("arthur", "Arthur Marsh", "1928-03-14", "2009", story: "Kept bees behind the house."),
            person("ines", "Inés Marsh", "1931", "2015-11-02"),
            person("noor", "Noor Okoye", "2014"),
        ])
    }

    private var photos: [Photo] {
        [
            photo("bees", "By the hives", on: "1962-06-12", of: ["arthur"]),
            photo("station", "At the station", on: "1951-09-01", of: ["ines"]),
            photo("shell", "A shell", on: "2019-08-12", of: ["noor"], story: "Found near Tarifa."),
            photo("undated", "The old kitchen"),
        ]
    }

    private func found(_ text: String, in decade: ArchiveSearch.Decade? = nil) -> [String] {
        let results = ArchiveSearch(text, in: decade, calendar: calendar).results(in: graph, photos)
        return results.people.map(\.id) + results.photos.map(\.id)
    }

    func testFindsNamesStoriesAndCaptionsWithoutCareForAccents() {
        XCTAssertEqual(found("ines"), ["ines", "station"])
        XCTAssertEqual(found("BEES"), ["arthur"])
        XCTAssertEqual(found("tarifa"), ["shell"])
        XCTAssertEqual(found("kitchen"), ["undated"])
        XCTAssertEqual(found("nobody"), [])
    }

    func testEveryWordHasToMatch() {
        XCTAssertEqual(found("marsh bees"), ["arthur"])
        XCTAssertEqual(found("arthur, june 1962"), ["bees"])
        XCTAssertEqual(found("arthur 1951"), [])
    }

    func testFindsYearsMonthsAndDecades() {
        XCTAssertEqual(found("1962"), ["bees"])
        XCTAssertEqual(found("1960s"), ["bees"])
        XCTAssertEqual(found("march"), ["arthur"])
        XCTAssertEqual(Set(found("", in: .init(year: 2014))), ["ines", "noor", "shell"])
        XCTAssertEqual(found("marsh", in: .init(year: 1951)), ["station"])
    }

    func testNothingAskedFindsNothing() {
        XCTAssertTrue(ArchiveSearch("  ").isBlank)
        XCTAssertEqual(found(" "), [])
        XCTAssertNil(ArchiveSearch.Decade("1965s"))
        XCTAssertNil(ArchiveSearch.Decade("1960"))
    }

    func testListsTheDecadesThereIsSomethingFrom() {
        XCTAssertEqual(
            ArchiveSearch.decades(in: graph, photos, calendar: calendar).map(\.title),
            ["1920s", "1930s", "1950s", "1960s", "2000s", "2010s"]
        )
    }
}
