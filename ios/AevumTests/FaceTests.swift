import CoreGraphics
import UIKit
import XCTest
@testable import Aevum

final class FaceTests: XCTestCase {
    private let left = CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.2)
    private let right = CGRect(x: 0.6, y: 0.2, width: 0.2, height: 0.2)

    private func photo(_ id: String = "p", _ people: [String] = [], year: Int? = nil) -> Photo {
        let taken = year.flatMap { Calendar.current.date(from: DateComponents(year: $0, month: 6, day: 12)) }
        return Photo(id: id, personIDs: people, takenAt: taken, addedAt: Date(), addedBy: "me", originalPath: "x")
    }

    private func person(_ id: String, _ birth: String? = nil, _ death: String? = nil) -> Person {
        var person = Person(id: id, name: id)
        person.birth = birth.flatMap { PartialDate($0) }
        person.death = death.flatMap { PartialDate($0) }
        return person
    }

    func testAFaceHasOneNameAndAPersonOneFace() {
        var photo = photo("p", ["theo"])
        photo.name(left, as: "elena")
        XCTAssertEqual(photo.personIDs, ["theo", "elena"])
        photo.name(right, as: "elena")
        XCTAssertEqual(photo.faces.map(\.personID), ["elena"], "She can't be there twice")
        XCTAssertNil(photo.face(at: left))
        photo.name(right.offsetBy(dx: 0.02, dy: 0.01), as: "clara")
        XCTAssertEqual(photo.personIDs, ["theo", "clara"], "It was Clara and not Elena")
        XCTAssertEqual(photo.face(at: right)?.personID, "clara")
        photo.untag("clara")
        XCTAssertEqual(photo.personIDs, ["theo"])
        XCTAssertTrue(photo.faces.isEmpty)
    }

    func testAFaceStaysInsideThePhoto() {
        let tag = FaceTag(personID: "a", area: CGRect(x: -0.1, y: 0.9, width: 0.3, height: 0.3))
        XCTAssertEqual(tag.x, 0)
        XCTAssertEqual(tag.y + tag.height, 1, accuracy: 0.0001)
        XCTAssertEqual(FaceTag(personID: "a", area: CGRect(x: 2, y: 2, width: 1, height: 1)).area, .zero)
    }

    func testAPortraitIsASquareInsideThePicture() {
        let picture = CGSize(width: 800, height: 600)
        for face in [CGRect(x: 0, y: 0, width: 100, height: 120), CGRect(x: 700, y: 500, width: 100, height: 100), CGRect(x: 0, y: 0, width: 800, height: 600)] {
            let crop = face.portraitCrop(in: picture)
            XCTAssertEqual(crop.width, crop.height)
            XCTAssertTrue(CGRect(origin: .zero, size: picture).contains(crop), "\(crop)")
        }
    }

    func testSuggestsWhoCouldHaveBeenThere() {
        var david = person("david", "1956")
        david.parentIDs = ["arthur"]
        david.spouseIDs = ["ruth"]
        let graph = FamilyGraph([
            person("arthur", "1928", "2009"), david, person("ruth", "1958"), person("noor", "2014"), person("walter", "1925", "1980"), person("sam", "1983"),
        ])
        let photos = [photo("a", ["sam"], year: 2019), photo("b", ["sam"], year: 2020), photo("c", ["david", "sam"], year: 1999)]
        let found = graph.suggestions(for: photo("now", ["david"], year: 1995), among: photos).map(\.id)
        XCTAssertEqual(Set(found), ["arthur", "ruth", "sam"], "Noor wasn't born, Walter had died and David has a name already")
        XCTAssertEqual(found.first, "sam", "Seen with David before, and in more photos")
        XCTAssertEqual(graph.suggestions(for: photo("undated"), among: []).count, 6)
    }

    /// Only that it answers: a drawn picture holds no face, and not every simulator can look.
    func testLookingForFacesEnds() async throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        let faces = await FaceFinder.faces(in: try XCTUnwrap(picture.cgImage))
        XCTAssertEqual(faces, [])
    }
}
