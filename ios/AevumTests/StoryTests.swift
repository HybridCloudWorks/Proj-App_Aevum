import XCTest
@testable import Aevum

@MainActor
final class StoryTests: XCTestCase {
    private func open() async throws -> (DemoBackend, FamilySession) {
        let backend = DemoBackend(signedIn: true, sample: true)
        let family = try XCTUnwrap(backend.allFamilies.value.first)
        let session = FamilySession(family: family, account: Account(id: family.ownerID, displayName: "Elena"), backend: backend)
        session.start()
        await eventually("the sample is loaded") { session.items.count == 12 && session.people.count == 12 && session.hasLoadedUsage }
        return (backend, session)
    }

    func testAStoryIsNotAPhoto() async throws {
        let (_, session) = try await open()
        defer { session.stop() }
        XCTAssertEqual(session.stories.map(\.id), ["story"])
        XCTAssertFalse(session.photos.contains { $0.sound != nil })
        let arthur = try XCTUnwrap(session.graph["arthur"])
        XCTAssertEqual(session.stories(of: arthur).map(\.id), ["story"])
        let bees = try XCTUnwrap(session.photos.first { $0.id == "photo-1" })
        XCTAssertEqual(session.stories(about: bees).map(\.id), ["story"])
        XCTAssertEqual(session.stories.first?.sound?.length, "1:14")
        let found = ArchiveSearch("hives kitchen").results(in: session.graph, session.photos, session.records, session.stories)
        XCTAssertEqual(found.stories.map(\.id), ["story"])
    }

    func testANewStoryTakesItsSpace() async throws {
        let (_, session) = try await open()
        defer { session.stop() }
        let before = session.usedBytes
        let sound = Data(repeating: 1, count: 5000)
        await session.upload(PreparedFile(sound: sound), PhotoDraft(caption: "The ferry", sound: Sound(seconds: 9)))
        await eventually("it is there") { session.stories.count == 2 && session.usedBytes == before + 5000 }
        let story = try XCTUnwrap(session.stories.first { $0.caption == "The ferry" })
        XCTAssertTrue(try XCTUnwrap(story.originalPath).hasSuffix("/story.m4a"))
        let kept = try await session.backend.imageData(at: XCTUnwrap(story.originalPath))
        XCTAssertEqual(kept, sound)
    }

    func testPlaysWhatIsStored() async throws {
        let (_, session) = try await open()
        defer { session.stop() }
        let data = try await session.backend.imageData(at: XCTUnwrap(session.stories.first?.originalPath))
        let player = StoryPlayer()
        XCTAssertFalse(player.isLoaded)
        try player.load(data)
        XCTAssertEqual(player.length, 2, accuracy: 0.1)
        player.move(to: 1.5)
        XCTAssertEqual(player.position, 1.5)
        XCTAssertThrowsError(try StoryPlayer().load(Data("not a recording".utf8)))
    }
}
