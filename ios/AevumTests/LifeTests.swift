import CoreLocation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Aevum

final class LifeTests: XCTestCase {
    private let whitby = Place(name: "Whitby, England", latitude: 54.486, longitude: -0.613)
    private let hull = Place(name: "Hull", latitude: 53.744, longitude: -0.333)

    private func person(_ id: String, _ birth: String? = nil, _ death: String? = nil) -> Person {
        var person = Person(id: id, name: id.capitalized)
        person.birth = birth.flatMap { PartialDate($0) }
        person.death = death.flatMap { PartialDate($0) }
        return person
    }

    private func photo(_ id: String, at place: Place?, of people: [String] = []) -> Photo {
        Photo(id: id, personIDs: people, place: place, addedAt: Date(), addedBy: "me", originalPath: "x")
    }

    func testALifeIsInOrder() {
        var arthur = person("arthur", "1928", "2009")
        arthur.events = [
            LifeEvent(id: "nobody-knows", title: "Won a race"),
            LifeEvent(id: "work", title: "Started work", date: PartialDate("1944-06")),
            LifeEvent(id: "school", title: "Started school", date: PartialDate("1933")),
        ]
        var david = person("david", "1956-08-21")
        david.parentIDs = ["arthur"]
        var clara = person("clara")
        clara.parentIDs = ["arthur"]
        let graph = FamilyGraph([arthur, david, clara])
        XCTAssertEqual(
            graph.life(of: arthur).map(\.kind),
            [.birth, .event("school"), .event("work"), .child("david"), .event("nobody-knows"), .death]
        )
        XCTAssertEqual(graph.life(of: clara), [], "Nothing is known, so nothing is said")
    }

    func testAPlaceAloneIsWorthALine() {
        var ines = person("ines")
        ines.birthPlace = whitby
        ines.deathPlace = hull
        XCTAssertEqual(FamilyGraph([ines]).life(of: ines).map(\.kind), [.birth], "She may still be alive")
        ines.isDeceased = true
        XCTAssertEqual(FamilyGraph([ines]).life(of: ines).map(\.kind), [.birth, .death])
    }

    func testThingsInOnePlaceShareAPin() {
        var arthur = person("arthur")
        arthur.birthPlace = whitby
        arthur.events = [LifeEvent(id: "e", title: "Moved", place: hull), LifeEvent(id: "f", title: "Fished", place: Place(name: "The old pier"))]
        var ines = person("ines")
        ines.birthPlace = Place(name: "Whitby harbor", latitude: 54.4862, longitude: -0.6129)
        let photos = [photo("a", at: whitby, of: ["ines"]), photo("b", at: nil), photo("c", at: Place(name: "Nowhere", latitude: 120, longitude: 0))]
        let map = FamilyMap(FamilyGraph([arthur, ines]), photos)
        XCTAssertEqual(map.stops.map(\.name), ["Whitby", "Hull"])
        XCTAssertEqual(map.stops.first?.items, [.birth("arthur"), .birth("ines"), .photo("a")])
        XCTAssertEqual(map.stops.last?.items, [.event("arthur", "e")])
        let hers = FamilyMap(FamilyGraph([arthur, ines]), photos, of: "ines")
        XCTAssertEqual(hers.stops.map(\.items), [[.birth("ines"), .photo("a")]])
        XCTAssertNil(FamilyMap(FamilyGraph([]), []).extent)
        XCTAssertEqual(try XCTUnwrap(map.extent?.height), 0.742, accuracy: 0.001)
    }

    func testSearchFindsPlacesAndEvents() {
        var ines = person("ines", "1931")
        ines.birthPlace = whitby
        ines.events = [LifeEvent(id: "e", title: "Took the train north", date: PartialDate("1951-09"))]
        let graph = FamilyGraph([ines])
        for words in ["whitby", "train", "september", "1950s"] {
            XCTAssertEqual(ArchiveSearch(words).results(in: graph, []).people.map(\.id), ["ines"], words)
        }
        XCTAssertEqual(ArchiveSearch("whitby").results(in: graph, [photo("a", at: whitby)]).photos.map(\.id), ["a"])
    }

    func testReadsWhereAPhotoWasTaken() throws {
        func file(_ gps: [CFString: Any]?) throws -> Data {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
            let properties = gps.map { [kCGImagePropertyGPSDictionary: $0] as CFDictionary }
            CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), properties)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return data as Data
        }
        let point = PlaceFinder.coordinate(inPhoto: try file([
            kCGImagePropertyGPSLatitude: 33.5, kCGImagePropertyGPSLatitudeRef: "S",
            kCGImagePropertyGPSLongitude: 70.25, kCGImagePropertyGPSLongitudeRef: "W",
        ]))
        XCTAssertEqual(try XCTUnwrap(point?.latitude), -33.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(point?.longitude), -70.25, accuracy: 0.001)
        XCTAssertNil(PlaceFinder.coordinate(inPhoto: try file(nil)))
        XCTAssertNil(PlaceFinder.coordinate(inPhoto: Data("not a photo".utf8)))
    }
}
