import XCTest
@testable import Aevum

@MainActor
final class PrivacyTests: XCTestCase {
    private func open(_ backend: DemoBackend, as id: String? = nil) async throws -> FamilySession {
        let family = try XCTUnwrap(backend.allFamilies.value.first)
        let session = FamilySession(family: family, account: Account(id: id ?? family.ownerID, displayName: ""), backend: backend)
        session.start()
        await eventually("the archive is loaded") { session.hasLoadedPeople && session.hasLoadedPhotos }
        return session
    }

    func testHidingSomebodyTakesWhatIsAboutThemAlong() async throws {
        let backend = DemoBackend(signedIn: true, sample: true)
        let owner = try await open(backend)
        defer { owner.stop() }
        let relative = try await open(backend, as: "a relative")
        defer { relative.stop() }
        let arthur = try XCTUnwrap(owner.graph["arthur"])
        let goes = Set(owner.itemsToHide(with: arthur).map(\.id))
        XCTAssertTrue(goes.contains("story"))
        XCTAssertTrue(relative.items.contains { $0.id == "story" })

        try await owner.hide(arthur)
        await eventually("a relative no longer finds them") {
            relative.graph["arthur"] == nil && !relative.items.contains { goes.contains($0.id) }
        }
        XCTAssertEqual(relative.items.count, owner.items.count - goes.count)
        XCTAssertEqual(owner.hiddenCount, goes.count + 1)
        XCTAssertTrue(try XCTUnwrap(owner.graph["arthur"]).isHidden)
        // Ines still has "Married Arthur" on her page, because that is her life and the family's words.
        let found = ArchiveSearch("Arthur").results(in: relative.graph, relative.photos, relative.records, relative.stories)
        XCTAssertEqual(found.people.map(\.id), ["ines"])
        // Everybody related to them is still there.
        XCTAssertEqual(relative.people.count, owner.people.count - 1)
    }

    func testAPhotoWithSomebodyElseInItStays() {
        let ann = Person(id: "ann", name: "Ann"), bob = Person(id: "bob", name: "Bob")
        var secret = Person(id: "cas", name: "Cas")
        secret.isHidden = true
        let graph = FamilyGraph([ann, bob, secret])
        func photo(_ id: String, _ people: [String], sound: Sound? = nil) -> Photo {
            var photo = Photo(id: id, addedAt: Date(), addedBy: "me", originalPath: "x")
            photo.personIDs = people
            photo.sound = sound
            return photo
        }
        let items = [
            photo("alone", ["ann"]), photo("both", ["ann", "bob"]), photo("with somebody hidden", ["ann", "cas"]),
            photo("told", ["ann", "bob"], sound: Sound(seconds: 3)), photo("nobody", []), photo("other", ["bob"]),
        ]
        XCTAssertEqual(graph.itemsToHide(with: ann, among: items).map(\.id), ["alone", "with somebody hidden", "told"])
    }

    func testANewOwnerSeesWhatWasHidden() async throws {
        let backend = DemoBackend(signedIn: true, sample: true)
        let owner = try await open(backend)
        try await owner.hide(XCTUnwrap(owner.graph["arthur"]))
        owner.stop()
        let relative = try await open(backend, as: "a relative")
        defer { relative.stop() }
        XCTAssertNil(relative.graph["arthur"])
        relative.family.ownerID = "a relative"
        await eventually("they see it now") { relative.graph["arthur"] != nil }
    }

    func testLocksAMinuteAfterLeaving() async {
        var answer = false
        var asked = 0
        let lock = ArchiveLock(setting: LockSetting(isOn: true)) { _ in asked += 1; return answer }
        let start = Date()
        lock.moved(to: .active, at: start)
        XCTAssertTrue(lock.coversArchive)
        await lock.unlock()
        XCTAssertTrue(lock.coversArchive, "It opened for somebody else.")
        answer = true
        await lock.unlock()
        XCTAssertFalse(lock.coversArchive)
        XCTAssertEqual(asked, 2)

        lock.moved(to: .background, at: start)
        XCTAssertTrue(lock.coversArchive, "It shows in the app switcher.")
        lock.moved(to: .active, at: start.addingTimeInterval(30))
        XCTAssertFalse(lock.coversArchive)
        lock.moved(to: .background, at: start)
        lock.moved(to: .inactive, at: start.addingTimeInterval(61))
        lock.moved(to: .active, at: start.addingTimeInterval(61))
        XCTAssertTrue(lock.coversArchive)
        XCTAssertTrue(lock.needsUnlocking)
    }

    func testNeverCoversUnlessTurnedOn() async {
        let lock = ArchiveLock(setting: LockSetting(isOn: false)) { _ in XCTFail("It asked."); return false }
        lock.moved(to: .background)
        XCTAssertFalse(lock.coversArchive)
        await lock.unlock()
    }

    func testOnlyTheDevicesOwnerTurnsItOff() async {
        defer { UserDefaults.standard.removeObject(forKey: LockSetting.key) }
        let setting = LockSetting(isOn: true)
        let otherWindow = ArchiveLock(setting: setting) { _ in false }
        var answer = false
        let lock = ArchiveLock(setting: setting) { _ in answer }
        await lock.turn(on: false)
        XCTAssertTrue(lock.isOn)
        answer = true
        await lock.turn(on: false)
        XCTAssertFalse(lock.isOn)
        await lock.turn(on: true)
        XCTAssertFalse(lock.coversArchive, "Whoever turned it on is still here.")
        XCTAssertTrue(otherWindow.coversArchive, "Another window has to ask for itself.")
    }
}
