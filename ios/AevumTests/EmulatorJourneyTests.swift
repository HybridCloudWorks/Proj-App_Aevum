import XCTest
@testable import Aevum

/// The real Firebase code against the real security rules, in Google's
/// emulators. Two people build one archive, and everything they must not be
/// able to do is refused by the server and not only hidden on screen.
///
/// Runs only when AEVUM_EMULATOR is set (see .github/workflows/ios.yml), and
/// uses the project "demo-aevum", which cannot reach a real one.
@MainActor
final class EmulatorJourneyTests: XCTestCase {
    private static var shared: FirebaseBackend?

    private func backend() throws -> FirebaseBackend {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AEVUM_EMULATOR"] == "1", "Needs the Firebase emulators")
        if let shared = Self.shared { return shared }
        let backend = FirebaseBackend(emulator: .init())
        Self.shared = backend
        return backend
    }

    /// The emulator accepts an unsigned Apple token, which is plain JSON.
    private func apple(_ name: String) -> AppleCredential {
        let person = "\(name)-\(Self.run)"
        return AppleCredential(identityToken: #"{"sub":"\#(person)","email":"\#(person)@example.test","email_verified":true}"#)
    }

    private static let run = String(UUID().uuidString.prefix(8)).lowercased()

    private func signIn(_ name: String, to backend: FirebaseBackend) async throws -> Account {
        try? await backend.signOut()
        try await backend.signIn(with: apple(name))
        for await account in backend.accounts() {
            if let account { return Account(id: account.id, displayName: name) }
        }
        throw AevumError.unavailable
    }

    /// The first value that satisfies the condition, or a failure after a while.
    private func first<Value: Sendable>(
        _ what: String,
        in stream: AsyncThrowingStream<Value, Error>,
        where condition: @escaping @Sendable (Value) -> Bool = { _ in true }
    ) async throws -> Value {
        try await withThrowingTaskGroup(of: Value?.self) { group in
            group.addTask {
                for try await value in stream where condition(value) { return value }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                return nil
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() ?? nil else {
                XCTFail("Never happened: \(what)")
                throw AevumError.unavailable
            }
            return value
        }
    }

    private func assertRefused(
        _ expected: AevumError = .notAllowed,
        _ what: String,
        line: UInt = #line,
        _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("The server allowed it: \(what)", line: line)
        } catch {
            XCTAssertEqual(error as? AevumError, expected, what, line: line)
        }
    }

    func testTwoPeopleShareAnArchive() async throws {
        let backend = try backend()

        // Elena starts an archive, a small tree and a photo.
        let elena = try await signIn("elena", to: backend)
        try await backend.createFamily(named: "Marsh", by: elena)
        var family = try await first("the new family", in: backend.families(for: elena)) { !$0.isEmpty }[0]
        XCTAssertEqual(family.ownerName, "elena")

        var arthur = Person(name: "Arthur")
        arthur.birth = PartialDate("1928-03")
        arthur.isDeceased = true
        try await backend.save([arthur], new: [arthur.id], in: family, by: elena)
        let david = Person(name: "David")
        let graph = FamilyGraph([arthur])
        try await backend.save(graph.linking(david, as: .child, of: arthur), new: [david.id], in: family, by: elena)
        let people = try await first("two people", in: backend.people(in: family)) { $0.count == 2 }
        XCTAssertEqual(people.first { $0.id == arthur.id }, arthur)
        XCTAssertEqual(people.first { $0.id == david.id }?.parentIDs, [arthur.id])

        let image = try smallPhoto()
        try await backend.add(image, of: [arthur.id], to: family, by: elena)
        var photo = try await first("the photo", in: backend.photos(in: family)) { $0.first?.isVisible == true }[0]
        XCTAssertEqual(photo.personIDs, [arthur.id])
        let stored = try await backend.imageData(at: XCTUnwrap(photo.originalPath))
        XCTAssertEqual(stored, image.data, "The original is kept byte for byte")
        photo.caption = "With the bees"
        photo.takenAt = Date(timeIntervalSince1970: 0)
        try await backend.update(photo)
        let captioned = try await first("the caption", in: backend.photos(in: family)) { $0.first?.caption == "With the bees" }
        XCTAssertEqual(captioned.first?.takenAt, photo.takenAt)

        let invitation = try await backend.createInvitation(to: family, role: .viewer, by: elena)
        let withdrawn = try await backend.createInvitation(to: family, role: .editor, by: elena)
        try await backend.withdraw(withdrawn)
        let open = try await first("open invitations", in: backend.invitations(to: family)) { $0.count == 1 }
        XCTAssertEqual(open.first?.code, invitation.code)

        // Theo cannot see anything until he uses the code, and then only look.
        let theo = try await signIn("theo", to: backend)
        await assertRefused(.notAllowed, "reading a stranger's tree") {
            for try await _ in backend.people(in: family) { return }
        }
        await assertRefused(.notAllowed, "opening a stranger's photo") {
            _ = try await backend.imageData(at: photo.originalPath!)
        }
        await assertRefused(.invitationNotValid, "a withdrawn code") {
            _ = try await backend.invitation(for: withdrawn.code)
        }
        await assertRefused(.invitationNotValid, "a code nobody made") {
            _ = try await backend.invitation(for: .random())
        }
        let found = try await backend.invitation(for: invitation.code)
        XCTAssertEqual(found.familyName, "Marsh")
        try await backend.accept(found, as: theo)

        family = try await first("Theo's family", in: backend.families(for: theo)) { !$0.isEmpty }[0]
        let members = try await first("members", in: backend.members(of: family)) { !$0.isEmpty }
        XCTAssertEqual(members, [Member(id: theo.id, name: "theo", role: .viewer)])
        let seen = try await backend.imageData(at: XCTUnwrap(photo.originalPath))
        XCTAssertEqual(seen, image.data)
        await assertRefused(.notAllowed, "a viewer adding a photo") {
            try await backend.add(image, of: [], to: family, by: theo)
        }
        await assertRefused(.notAllowed, "a viewer deleting a photo") { try await backend.delete(photo) }
        await assertRefused(.notAllowed, "a viewer inviting") {
            _ = try await backend.createInvitation(to: family, role: .editor, by: theo)
        }

        // The code is spent.
        let third = try await signIn("third", to: backend)
        await assertRefused(.invitationNotValid, "a used code") { try await backend.accept(found, as: third) }

        // Elena owns an archive Theo uses, so her account cannot simply vanish.
        _ = try await signIn("elena", to: backend)
        await assertRefused(.accountMismatch, "confirming with another Apple Account") {
            try await backend.deleteAccount(confirmedBy: self.apple("theo"), includingSharedArchives: true)
        }
        await assertRefused(.ownsSharedArchive, "leaving Theo without an archive") {
            try await backend.deleteAccount(confirmedBy: self.apple("elena"), includingSharedArchives: false)
        }
        try await backend.handOver(family, to: members[0], by: elena)
        try await backend.deleteAccount(confirmedBy: apple("elena"), includingSharedArchives: false)

        // Theo has everything, is the only one left, and can delete it all.
        let owner = try await signIn("theo", to: backend)
        XCTAssertEqual(owner.id, theo.id)
        family = try await first("Theo owns it", in: backend.families(for: owner)) { $0.first?.memberIDs.count == 1 }[0]
        XCTAssertEqual(family.ownerID, theo.id)
        XCTAssertEqual(family.ownerName, "theo")
        let kept = try await first("the photo is still there", in: backend.photos(in: family)) { !$0.isEmpty }
        XCTAssertEqual(kept.first?.caption, "With the bees")

        try await backend.save(
            FamilyGraph(people).recordsChangedByRemoving(arthur.id), new: [], in: family, by: owner
        )
        try await backend.delete(photo)
        let none = try await first("no photos", in: backend.photos(in: family)) { $0.isEmpty }
        XCTAssertTrue(none.isEmpty)
        try await backend.deleteAccount(confirmedBy: apple("theo"), includingSharedArchives: false)

        // The same Apple Account starts from nothing.
        let returned = try await signIn("theo", to: backend)
        XCTAssertNotEqual(returned.id, theo.id)
        let left = try await first("nothing left", in: backend.families(for: returned))
        XCTAssertTrue(left.isEmpty)
    }
}
