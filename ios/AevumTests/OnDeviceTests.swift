import CoreImage
import UIKit
import XCTest
@testable import Aevum

@MainActor
final class OnDeviceTests: XCTestCase {
    // MARK: Stories

    private func facts(hiding: Bool = false, about id: String = "arthur") -> LifeFacts {
        var arthur = Person(id: "arthur", name: "Arthur Marsh")
        arthur.birth = PartialDate("1928-03-14")
        arthur.birthPlace = Place(name: "Whitby")
        arthur.spouseIDs = ["ines"]
        arthur.biography = "Kept bees.\nLoved the sea."
        let ines = Person(id: "ines", name: "Ines Marsh")
        var clara = Person(id: "clara", name: "Clara Marsh")
        clara.birth = PartialDate("1959")
        clara.parentIDs = ["arthur"]
        clara.isHidden = hiding
        let graph = FamilyGraph([arthur, ines, clara])
        func item(_ id: String, _ caption: String, hidden: Bool = false) -> Photo {
            Photo(id: id, caption: caption, personIDs: ["arthur", "clara"], isHidden: hidden, addedAt: Date(), addedBy: "me", originalPath: "x")
        }
        return LifeFacts(of: graph[id]!, in: graph, [item("a", "With the hives"), item("b", "The quarrel", hidden: true), item("c", "")])
    }

    func testFactsAreWhatTheArchiveKnows() {
        let list = facts().list
        XCTAssertTrue(list.hasPrefix("1. Born, "), list)
        for part in ["1928", "Whitby", "Partner: Ines Marsh", "Children: Clara Marsh", "Kept bees. Loved the sea.", "A photo: With the hives"] {
            XCTAssertTrue(list.contains(part), "\(part) is missing in \(list)")
        }
        XCTAssertTrue(facts().isEnough)
        XCTAssertFalse(LifeFacts(of: Person(name: "Nobody"), in: FamilyGraph([]), []).isEnough)
    }

    func testAStoryForEverybodyKeepsHiddenThingsOut() {
        XCTAssertFalse(facts().list.contains("quarrel"))
        XCTAssertFalse(facts(hiding: true).list.contains("Clara"))
        XCTAssertTrue(facts(hiding: true, about: "clara").list.contains("quarrel"), "Only the owner reads a story about somebody hidden.")
    }

    func testSentencesTheArchiveDoesNotSupportAreLeftOut() {
        let facts = facts()
        XCTAssertTrue(facts.isSupported("Arthur Marsh was born in Whitby in 1928.", by: [1]))
        XCTAssertFalse(facts.isSupported("Arthur Marsh was born in Whitby in 1928.", by: []))
        XCTAssertFalse(facts.isSupported("Arthur Marsh was born in Whitby in 1928.", by: [99]))
        XCTAssertFalse(facts.isSupported("Arthur Marsh was born in Whitby in 1931.", by: [1]))
        XCTAssertFalse(facts.isSupported("He was one of 7 children.", by: [1]))
        XCTAssertFalse(facts.isSupported("In 1928 Arthur Marsh met Winston Churchill in London.", by: [1]))
        XCTAssertFalse(facts.isSupported("Arthur was a friend of Gwendolyn.", by: [1]))
        XCTAssertTrue(facts.isSupported("With Ines Marsh, Arthur had Clara, and she was Arthur’s only child.", by: [2, 3]))
    }

    func testFactsStayShort() {
        var person = Person(name: "Ann")
        person.events = (0..<500).map { LifeEvent(id: "\($0)", title: String(repeating: "word ", count: 20)) }
        let facts = LifeFacts(of: person, in: FamilyGraph([person]), [])
        XCTAssertLessThanOrEqual(facts.facts.map(\.count).reduce(0, +), LifeFacts.maximumLength)
        XCTAssertFalse(facts.facts.isEmpty)
    }

    func testWhatTheFamilyWroteStays() {
        var person = Person(name: "Ann")
        person.addToStory("Written by the phone.")
        XCTAssertEqual(person.biography, "Written by the phone.")
        person.biography = "Our own words."
        person.addToStory("Written by the phone.\n")
        XCTAssertEqual(person.biography, "Our own words.\n\nWritten by the phone.")
    }

    // MARK: Repairs

    /// A flat, yellowed picture: a gray step chart printed with little contrast.
    private func faded() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 120), format: format).image { context in
            for step in 0..<8 {
                let light = 0.45 + 0.02 * CGFloat(step)
                UIColor(red: light * 1.15, green: light, blue: light * 0.7, alpha: 1).setFill()
                context.fill(CGRect(x: step * 20, y: 0, width: 20, height: 120))
            }
        }
        return try XCTUnwrap(image.pngData())
    }

    private func color(of image: UIImage, atX x: Int) throws -> (red: Double, green: Double, blue: Double) {
        let picture = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(picture, in: CGRect(x: -x, y: -picture.height / 2, width: picture.width, height: picture.height))
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    func testTakesOutTheYellow() async throws {
        let data = try faded()
        var repair = PhotoRepair()
        repair.restoresFading = false
        repair.sharpens = false
        repair.dust = 0
        let same = await repair.image(from: data)
        let before = try color(of: XCTUnwrap(same), atX: 90)
        XCTAssertGreaterThan(before.red - before.blue, 0.15)
        repair.removesYellow = true
        let changed = await repair.image(from: data)
        let after = try color(of: XCTUnwrap(changed), atX: 90)
        XCTAssertLessThan(abs(after.red - after.blue), 0.05)
    }

    func testARepairKeepsTheSizeAndCanBeStored() async throws {
        let repaired = try await PhotoRepair().file(from: faded())
        XCTAssertEqual(repaired.width, 160)
        XCTAssertEqual(repaired.height, 120)
        XCTAssertEqual(repaired.contentType, "image/jpeg")
        do {
            _ = try await PhotoRepair().file(from: Data("no picture".utf8))
            XCTFail("There is nothing to repair.")
        } catch { XCTAssertEqual(error as? AevumError, .unreadableImage) }
    }

    func testARepairedCopyStaysWithItsPhoto() async throws {
        let backend = DemoBackend(signedIn: true, sample: true)
        let family = try XCTUnwrap(backend.allFamilies.value.first)
        let session = FamilySession(family: family, account: Account(id: family.ownerID, displayName: "Elena"), backend: backend)
        session.start()
        defer { session.stop() }
        await eventually("the sample is loaded") { session.photos.count == 9 && session.hasLoadedUsage && session.hasLoadedPlan }
        let photo = try XCTUnwrap(session.photos.first { $0.id == "photo-5" })
        let original = try await backend.imageData(at: XCTUnwrap(photo.originalPath))

        try await session.keep(smallPhoto(), asRepairOf: photo)
        await eventually("the copy is there") { session.repair(of: photo) != nil }
        XCTAssertEqual(session.photos.count, 9, "It isn't a photo of its own.")
        let first = session.repair(of: photo)?.id
        try await session.keep(smallPhoto(), asRepairOf: photo)
        await eventually("a new copy takes its place") { session.repair(of: photo).map { $0.id != first } ?? false && session.items.count == 13 }
        let kept = try await backend.imageData(at: XCTUnwrap(photo.originalPath))
        XCTAssertEqual(kept, original, "The original never changes.")

        let files = ArchiveSnapshot(family: family, madeBy: session.account, people: session.people, photos: session.items).items
        XCTAssertEqual(files.filter { $0.file.contains("(repaired)") }.count, 1)

        var hidden = photo
        hidden.isHidden = true
        try await session.update(hidden)
        await eventually("both are hidden") { session.repair(of: photo)?.isHidden == true }
        try await session.delete(photo)
        await eventually("both are gone") { session.items.count == 11 }
    }
}
