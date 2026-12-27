import UIKit
import XCTest
@testable import Aevum

/// Waits until something the app does in the background has happened.
@MainActor
func eventually(
    _ what: String,
    within seconds: TimeInterval = 5,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () -> Bool
) async {
    let deadline = Date(timeIntervalSinceNow: seconds)
    while Date() < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("Never happened: \(what)", file: file, line: line)
}

func smallPhoto() throws -> PreparedImage {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
        UIColor.brown.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    }
    return try PreparedImage(data: XCTUnwrap(image.jpegData(compressionQuality: 0.8)))
}

@MainActor
final class SessionTests: XCTestCase {
    private var backend: DemoBackend!
    private var model: AppModel!
    private var running: Task<Void, Never>!

    override func setUp() async throws {
        backend = DemoBackend()
        model = AppModel(backend: backend)
        running = Task { [model] in await model!.run() }
    }

    override func tearDown() async throws { running.cancel() }

    private var session: FamilySession? {
        if case let .family(session) = model.phase { session } else { nil }
    }

    private func signIn(_ id: String) async throws {
        try await backend.signIn(with: AppleCredential(identityToken: id))
    }

    private func startFamily(as id: String = "elena") async throws -> FamilySession {
        try await signIn(id)
        await eventually("no family yet") { if case .noFamily = self.model.phase { true } else { false } }
        try await backend.createFamily(named: "Marsh", by: Account(id: id, displayName: id))
        await eventually("the family opens") { self.session != nil }
        return try XCTUnwrap(session)
    }

    func testFromSignInToAnArchive() async throws {
        await eventually("signed out") { if case .signedOut = self.model.phase { true } else { false } }
        let session = try await startFamily()
        XCTAssertTrue(session.isOwner)
        try await backend.signOut()
        await eventually("signed out again") { if case .signedOut = self.model.phase { true } else { false } }
    }

    func testBuildingATree() async throws {
        let session = try await startFamily()
        let elena = Person(name: "Elena")
        try await session.save(elena)
        await eventually("Elena is in the tree") { session.graph[elena.id] != nil }

        let ruth = Person(name: "Ruth")
        try await session.link(ruth, as: .parent, of: elena)
        await eventually("Ruth is her parent") { session.graph[elena.id]?.parentIDs == [ruth.id] }
        XCTAssertEqual(session.layout.rows, 2)

        try await session.delete(XCTUnwrap(session.graph[ruth.id]))
        await eventually("the link went with her") { session.graph[elena.id]?.parentIDs.isEmpty == true }
        XCTAssertNil(session.graph[ruth.id])
    }

    func testAFailedUploadStaysAndCanBeRetried() async throws {
        let session = try await startFamily()
        backend.nextFailure = .offline
        await session.upload(try smallPhoto())
        XCTAssertEqual(session.uploads.first?.failure, .offline)
        XCTAssertTrue(session.photos.isEmpty)

        await session.retry(try XCTUnwrap(session.uploads.first))
        await eventually("the photo arrives") { session.photos.count == 1 }
        XCTAssertTrue(session.uploads.isEmpty)

        let photo = try XCTUnwrap(session.photos.first)
        let picture = try await model.images.image(at: XCTUnwrap(photo.gridPath), maximumPixels: 100)
        XCTAssertGreaterThan(picture.size.width, 0)
    }

    func testInvitationsGiveTheChosenRoleOnce() async throws {
        let owner = try await startFamily()
        let invitation = try await backend.createInvitation(to: owner.family, role: .viewer, by: owner.account)
        try await signIn("theo")
        await eventually("Theo has no family") { if case .noFamily = self.model.phase { true } else { false } }
        try await backend.accept(invitation, as: Account(id: "theo", displayName: "Theo"))
        await eventually("Theo sees the family") { self.session?.collaborators.isEmpty == false }
        XCTAssertEqual(session?.role, .viewer)
        XCTAssertEqual(session?.canEdit, false)
        do {
            try await backend.accept(invitation, as: Account(id: "third", displayName: "Third"))
            XCTFail("A code must work once")
        } catch { XCTAssertEqual(error as? AevumError, .invitationNotValid) }
    }

    func testAnOwnerCannotLeaveRelativesWithoutAnArchiveByAccident() async throws {
        let session = try await startFamily()
        let invitation = try await backend.createInvitation(to: session.family, role: .viewer, by: session.account)
        try await backend.accept(invitation, as: Account(id: "theo", displayName: "Theo"))
        await eventually("Theo joined") { session.members.count == 2 }

        let credential = AppleCredential(identityToken: "elena")
        do {
            try await backend.deleteAccount(confirmedBy: credential, includingSharedArchives: false)
            XCTFail("Must refuse")
        } catch { XCTAssertEqual(error as? AevumError, .ownsSharedArchive) }

        try await backend.handOver(session.family, to: XCTUnwrap(session.members.last), by: session.account)
        await eventually("Theo owns it") { session.family.ownerID == "theo" && session.role == .editor }
        try await backend.deleteAccount(confirmedBy: credential, includingSharedArchives: false)
        await eventually("signed out") { if case .signedOut = self.model.phase { true } else { false } }
        XCTAssertEqual(backend.allFamilies.value.map(\.memberIDs), [["theo"]])
    }

    func testTheSampleFamilyDraws() async throws {
        let sample = DemoBackend(signedIn: true, sample: true)
        let family = try XCTUnwrap(sample.allFamilies.value.first)
        let layout = TreeLayout(FamilyGraph(sample.allPeople.value[family.id] ?? []))
        XCTAssertEqual(layout.positions.count, 12)
        XCTAssertEqual(layout.rows, 4)
    }
}
