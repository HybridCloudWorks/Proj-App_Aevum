import XCTest
@testable import Aevum

@MainActor
final class CommentTests: XCTestCase {
    private func open() async throws -> (DemoBackend, owner: FamilySession, ruth: FamilySession) {
        let backend = DemoBackend(signedIn: true, sample: true)
        let family = try XCTUnwrap(backend.allFamilies.value.first)
        let owner = FamilySession(family: family, account: Account(id: family.ownerID, displayName: "Elena"), backend: backend)
        let ruth = FamilySession(family: family, account: Account(id: "demo-ruth", displayName: "Ruth"), backend: backend)
        owner.start()
        ruth.start()
        await eventually("both see the sample") { owner.comments.count == 2 && ruth.comments.count == 2 && ruth.photos.count == 9 && !ruth.people.isEmpty }
        return (backend, owner, ruth)
    }

    func testRelativesTalkAboutAPhoto() async throws {
        let (_, owner, ruth) = try await open()
        defer { owner.stop(); ruth.stop() }
        let photo = Subject.item("photo-5")
        XCTAssertEqual(owner.comments(about: photo).map(\.id), ["comment-1", "comment-2"], "Oldest first")
        try await ruth.comment("It was the neighbor's cat.", about: photo)
        await eventually("everybody reads it") { owner.comments(about: photo).last?.text == "It was the neighbor's cat." }
        XCTAssertEqual(owner.name(of: "demo-ruth"), "Ruth Calder")
        XCTAssertEqual(owner.name(of: "nobody"), "Somebody who left")
    }

    func testCommentsAreAsHiddenAsTheirSubject() async throws {
        let (backend, owner, ruth) = try await open()
        defer { owner.stop(); ruth.stop() }
        var photo = try XCTUnwrap(owner.photos.first { $0.id == "photo-5" })
        photo.isHidden = true
        try await owner.update(photo)
        await eventually("Ruth sees neither") { ruth.comments.isEmpty && !ruth.photos.contains { $0.id == "photo-5" } }
        try await owner.comment("For me only", about: .item("photo-5"))
        XCTAssertTrue(backend.allComments.value.values.joined().allSatisfy(\.isHidden))
        await eventually("the owner knows it is hidden") {
            owner.photos.first { $0.id == "photo-5" }?.isHidden == true && owner.comments.count == 3
        }
        photo.isHidden = false
        try await owner.update(photo)
        await eventually("it is all back") { ruth.comments.count == 3 }

        let clara = try XCTUnwrap(owner.graph["clara"])
        try await ruth.comment("My favorite aunt", about: .person("clara"))
        await eventually("it is there") { owner.comments(about: .person("clara")).count == 1 }
        try await owner.hide(clara)
        await eventually("it went with her") { ruth.comments(about: .person("clara")).isEmpty && ruth.graph["clara"] == nil }
    }

    func testCommentsGoWithTheirSubject() async throws {
        let (backend, owner, ruth) = try await open()
        defer { owner.stop(); ruth.stop() }
        try await owner.delete(XCTUnwrap(owner.photos.first { $0.id == "photo-5" }))
        await eventually("nothing is left behind") { backend.allComments.value.values.joined().isEmpty }
    }

    func testBlockingHidesWhatTheyAddFromOnePersonOnly() async throws {
        let (backend, owner, ruth) = try await open()
        defer { owner.stop(); ruth.stop() }
        let theo = Account(id: "demo-theo", displayName: "Theo")
        try await backend.add(PreparedFile(smallPhoto()), PhotoDraft(caption: "Theo's picture"), to: owner.family, by: theo)
        await eventually("Ruth sees it") { ruth.photos.contains { $0.caption == "Theo's picture" } }
        try await ruth.backend.block("demo-theo", by: ruth.account)
        await eventually("Ruth doesn't any more") {
            !ruth.items.contains { $0.addedBy == "demo-theo" } && !ruth.comments.contains { $0.authorID == "demo-theo" }
                && !ruth.news.contains { $0.by == "demo-theo" }
        }
        XCTAssertTrue(owner.photos.contains { $0.caption == "Theo's picture" })
        XCTAssertTrue(owner.comments.contains { $0.authorID == "demo-theo" })
        try await ruth.backend.unblock("demo-theo", by: ruth.account)
        await eventually("it is all back") { ruth.comments.count == 2 }
    }

    /// An owner who blocked somebody must not leave that relative's photos in sight.
    func testHidingAPersonReachesWhatABlockedRelativeAdded() async throws {
        let (backend, owner, ruth) = try await open()
        defer { owner.stop(); ruth.stop() }
        let theo = Account(id: "demo-theo", displayName: "Theo")
        try await backend.add(PreparedFile(smallPhoto()), PhotoDraft(personIDs: ["clara"], caption: "Clara"), to: owner.family, by: theo)
        await eventually("it is there") { owner.photos.contains { $0.caption == "Clara" } }
        try await owner.backend.block("demo-theo", by: owner.account)
        await eventually("the owner blocked him") { !owner.photos.contains { $0.caption == "Clara" } }
        try await owner.hide(XCTUnwrap(owner.graph["clara"]))
        await eventually("nobody sees her") { !ruth.photos.contains { $0.caption == "Clara" } }
    }

    func testAReportReachesTheOwner() async throws {
        let (_, owner, ruth) = try await open()
        defer { owner.stop(); ruth.stop() }
        try await ruth.report(.comment("comment-2"), .untrue, "  There was no cat. ")
        await eventually("the owner sees it") { owner.reports.count == 1 }
        XCTAssertTrue(ruth.reports.isEmpty)
        let report = try XCTUnwrap(owner.reports.first)
        XCTAssertEqual(report.note, "There was no cat.")
        XCTAssertEqual(owner.title(of: report.target), "Theo Marsh: And the cat ate the ham.")
        try await owner.deleteComment(in: report)
        await eventually("it is settled") { owner.reports.isEmpty && !ruth.comments.contains { $0.id == "comment-2" } }
    }

    func testNewsIsWhatOthersDid() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        func photo(_ id: String, _ by: String, _ hours: Double) -> Photo {
            Photo(id: id, addedAt: day.addingTimeInterval(hours * 3600), addedBy: by, originalPath: "x")
        }
        var story = photo("story", "theo", 30)
        story.caption = "The ferry"
        let comment = Comment(id: "c", subject: .item("a"), text: "Hello", authorID: "ruth", addedAt: day.addingTimeInterval(60 * 3600))
        let news = News.gather(
            photos: [photo("a", "theo", 0), photo("b", "theo", 0.1), photo("c", "theo", 72), photo("mine", "me", 1)],
            records: [], stories: [story], comments: [comment], for: "me"
        )
        XCTAssertEqual(news.map(\.what), [
            .photos(["c"]), .comment("c", about: .item("a"), text: "Hello"), .story("story", title: "The ferry"), .photos(["b", "a"]),
        ])
    }

    func testCountsWhatIsNewSinceTheLastLook() async throws {
        let (backend, owner, ruth) = try await open()
        defer {
            owner.stop(); ruth.stop()
            UserDefaults.standard.removeObject(forKey: "news-\(owner.family.id)")
        }
        XCTAssertEqual(owner.unseenNews, 0, "Everything is old on a new device.")
        XCTAssertFalse(owner.news.isEmpty)
        owner.sawNews()
        try await backend.add(Comment(
            id: "new", subject: .person("arthur"), text: "Hello", authorID: "demo-theo", addedAt: Date(timeIntervalSinceNow: 1)
        ), in: owner.family)
        await eventually("one is new") { owner.unseenNews == 1 }
        XCTAssertEqual(owner.words(for: try XCTUnwrap(owner.news.first)), "Theo Marsh wrote about Arthur Marsh")
        owner.sawNews()
        XCTAssertEqual(owner.unseenNews, 0)
    }
}
