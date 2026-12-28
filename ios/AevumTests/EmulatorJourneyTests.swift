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

    /// An error from the server names no line, so the log says how far this got.
    private func step(_ what: String) {
        print("STEP \(Date().formatted(date: .omitted, time: .standard)) \(what)")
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

    /// What this device already knows can show first, so this waits for the server's own answer.
    private func assertRefusedReading<Value>(
        _ what: String, _ values: AsyncThrowingStream<Value, Error>, line: UInt = #line
    ) async {
        let reading = Task { for try await _ in values {} }
        let patience = Task {
            try await Task.sleep(for: .seconds(15))
            reading.cancel()
        }
        await assertRefused(.notAllowed, what, line: line) { try await reading.value }
        patience.cancel()
    }

    /// Reads or writes as the server would. The word "owner" gets past the rules in
    /// Google's emulator, and only there.
    private func ask(_ method: String, _ path: String, _ fields: [String: Any]? = nil) async throws -> [String: Any] {
        let documents = "http://127.0.0.1:8080/v1/projects/demo-aevum/databases/(default)/documents"
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(documents)/\(path)")))
        request.httpMethod = method
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
        if let fields {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, String(decoding: data, as: UTF8.self))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// Nobody wants to add a gigabyte to see what happens at the limit.
    private func pretend(_ family: Family, uses bytes: Int) async throws {
        _ = try await ask("PATCH", "family_usage/\(family.id)?updateMask.fieldPaths=bytes", [
            "bytes": ["integerValue": String(bytes)],
        ])
    }

    /// Nor to wait for a year.
    private func pretend(_ family: Family, lastSeen days: Double, asked: Double?) async throws {
        func ago(_ days: Double) -> [String: Any] {
            ["timestampValue": Date(timeIntervalSinceNow: -days * 24 * 60 * 60).ISO8601Format()]
        }
        _ = try await ask(
            "PATCH", "family_successions/\(family.id)?updateMask.fieldPaths=lastSeenAt&updateMask.fieldPaths=askedAt",
            ["lastSeenAt": ago(days), "askedAt": asked.map(ago) ?? ["nullValue": NSNull()]]
        )
    }

    /// Plays the server: answers the purchases that the app hands in.
    private func answerNextClaim(_ status: String, reason: String? = nil, plan family: Family? = nil) async throws {
        for _ in 0..<100 {
            let claims = try await ask("GET", "purchase_claims")["documents"] as? [[String: Any]] ?? []
            guard let name = claims.first?["name"] as? String, let id = name.split(separator: "/").last else {
                try await Task.sleep(for: .milliseconds(100))
                continue
            }
            let given = claims.first?["fields"] as? [String: [String: Any]] ?? [:]
            XCTAssertEqual(given["signedTransaction"]?["stringValue"] as? String, "signed.by.apple")
            if let family {
                _ = try await ask("PATCH", "family_entitlements/\(family.id)", [
                    "plan": ["stringValue": "family"],
                    "payerId": given["payerId"] ?? [:],
                    "renews": ["booleanValue": true],
                    "expiresAt": ["timestampValue": "2099-01-01T00:00:00Z"],
                ])
            }
            var fields: [String: Any] = ["status": ["stringValue": status]]
            var mask = "updateMask.fieldPaths=status"
            if let reason {
                fields["reason"] = ["stringValue": reason]
                mask += "&updateMask.fieldPaths=reason"
            }
            _ = try await ask("PATCH", "purchase_claims/\(id)?\(mask)", fields)
            return
        }
        XCTFail("No purchase was handed in")
    }

    func testTwoPeopleShareAnArchive() async throws {
        let backend = try backend()

        // Elena starts an archive, a small tree and a photo.
        step("Elena starts an archive")
        let elena = try await signIn("elena", to: backend)
        try await backend.createFamily(named: "Marsh", by: elena)
        var family = try await first("the new family", in: backend.families(for: elena)) { !$0.isEmpty }[0]
        XCTAssertEqual(family.ownerName, "elena")

        var arthur = Person(name: "Arthur")
        arthur.birth = PartialDate("1928-03")
        arthur.isDeceased = true
        arthur.birthPlace = Place(name: "Whitby", latitude: 54.486, longitude: -0.613)
        arthur.deathPlace = Place(name: "The old farm")
        arthur.events = [
            LifeEvent(id: "bees", title: "Got his first bees", date: PartialDate("1950"), place: Place(name: "Hull", latitude: 53, longitude: 0)),
            LifeEvent(id: "race", title: "Won a race"),
        ]
        try await backend.save([arthur], new: [arthur.id], in: family, by: elena)
        let david = Person(name: "David")
        let graph = FamilyGraph([arthur])
        try await backend.save(graph.linking(david, as: .child, of: arthur), new: [david.id], in: family, by: elena)
        let people = try await first("two people", in: backend.people(in: family, for: elena)) { $0.count == 2 }
        XCTAssertEqual(people.first { $0.id == arthur.id }, arthur)
        XCTAssertEqual(people.first { $0.id == david.id }?.parentIDs, [arthur.id])

        let image = try smallPhoto()
        try await backend.add(image, of: [arthur.id], to: family, by: elena)
        var photo = try await first("the photo", in: backend.photos(in: family, for: elena)) { $0.first?.isVisible == true }[0]
        XCTAssertEqual(photo.personIDs, [arthur.id])
        let stored = try await backend.imageData(at: XCTUnwrap(photo.originalPath))
        XCTAssertEqual(stored, image.data, "The original is kept byte for byte")
        photo.caption = "With the bees"
        photo.takenAt = Date(timeIntervalSince1970: 0)
        photo.place = arthur.birthPlace
        photo.name(CGRect(x: 0.25, y: 0, width: 0.5, height: 1), as: arthur.id)
        try await backend.update(photo)
        let captioned = try await first("the caption", in: backend.photos(in: family, for: elena)) { $0.first?.caption == "With the bees" }
        XCTAssertEqual(captioned.first?.takenAt, photo.takenAt)
        XCTAssertEqual(captioned.first?.place, photo.place)
        XCTAssertEqual(captioned.first?.faces, photo.faces)

        // A free archive that is full takes nothing more.
        step("Elena fills the free space")
        let size = image.data.count
        _ = try await first("the photo is counted", in: backend.usedBytes(in: family)) { $0 == size }
        try await pretend(family, uses: StorageAllowance.free)
        await assertRefused(.notAllowed, "a photo over the free limit") {
            try await backend.add(image, of: [], to: family, by: elena)
        }
        let untouched = try await first("only the first photo", in: backend.photos(in: family, for: elena)) { $0.count == 1 }
        XCTAssertEqual(untouched.first?.id, photo.id)

        let invitation = try await backend.createInvitation(to: family, role: .viewer, by: elena)
        let withdrawn = try await backend.createInvitation(to: family, role: .editor, by: elena)
        try await backend.withdraw(withdrawn)
        let open = try await first("open invitations", in: backend.invitations(to: family)) { $0.count == 1 }
        XCTAssertEqual(open.first?.code, invitation.code)

        // Elena pays. The app only hands the purchase over, and the server decides.
        step("Elena pays")
        let before = try await first("no plan yet", in: backend.plan(of: family))
        XCTAssertNil(before)
        async let refusal: Void = answerNextClaim("refused", reason: "other_family")
        await assertRefused(.planUsedElsewhere, "a plan that pays for another archive") {
            try await backend.claim("signed.by.apple", for: family, by: elena)
        }
        try await refusal
        step("Elena pays, and it counts")
        let paidFor = family
        async let approval: Void = answerNextClaim("recorded", plan: paidFor)
        try await backend.claim("signed.by.apple", for: family, by: elena)
        try await approval
        let plan = try await first("the plan", in: backend.plan(of: family)) { $0 != nil }
        XCTAssertEqual(plan?.payerID, elena.id)
        XCTAssertEqual(plan?.isActive(), true)

        step("The plan makes room")
        let page = RecordPage(recordID: "letter", kind: .letter, number: 2)
        let draft = PhotoDraft(personIDs: [arthur.id], caption: "A letter", story: "Dear Mother", place: arthur.birthPlace, record: page)
        try await backend.add(PreparedFile(image), draft, to: family, by: elena)
        _ = try await first("both are counted", in: backend.usedBytes(in: family)) { $0 == StorageAllowance.free + size }
        let two = try await first("two photos", in: backend.photos(in: family, for: elena)) { $0.filter(\.isVisible).count == 2 }
        var letter = try XCTUnwrap(two.first { $0.id != photo.id })
        XCTAssertEqual(letter.record, page)
        XCTAssertEqual([letter.caption, letter.story, letter.place?.name], ["A letter", "Dear Mother", "Whitby"])
        XCTAssertNil(letter.takenAt, "The day it was scanned is not the day it was written")
        letter.record?.kind = .other
        try await backend.update(letter)
        _ = try await first("another kind", in: backend.photos(in: family, for: elena)) { $0.contains { $0.record?.kind == .other } }
        try await backend.delete(letter, from: family)
        _ = try await first("its space is back", in: backend.usedBytes(in: family)) { $0 == StorageAllowance.free }
        try await pretend(family, uses: size)

        step("Elena records a story")
        let sound = PreparedFile(sound: Data("not really a recording".utf8))
        try await backend.add(sound, PhotoDraft(personIDs: [arthur.id], caption: "The bees", sound: Sound(seconds: 74, photoID: photo.id)), to: family, by: elena)
        let told = try await first("the story", in: backend.photos(in: family, for: elena)) { $0.contains { $0.isVisible && $0.sound != nil } }
        let story = try XCTUnwrap(told.first { $0.sound != nil })
        XCTAssertEqual(story.sound, Sound(seconds: 74, photoID: photo.id))
        let heard = try await backend.imageData(at: XCTUnwrap(story.originalPath))
        XCTAssertEqual(heard, sound.data)
        try await backend.delete(story, from: family)
        _ = try await first("only the photo is left", in: backend.photos(in: family, for: elena)) { $0.count == 1 }

        step("Elena exports the archive")
        let session = FamilySession(family: family, account: elena, backend: backend)
        session.start()
        await eventually("the archive is loaded", within: 20) {
            session.hasLoadedPeople && session.photos.count == 1 && session.usedBytes == size
        }
        let place = URL.temporaryDirectory.appending(path: "journey-\(Self.run)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: place) }
        let exporter = ArchiveExporter(session: session)
        exporter.start(in: place)
        await eventually("the export is done", within: 40) { exporter.phase == .done }
        session.stop()
        XCTAssertEqual(exporter.missing, [])
        let day = ArchiveSnapshot.day(Date(timeIntervalSince1970: 0))
        let exported = try XCTUnwrap(exporter.folder)
            .appending(path: "Photos/\(day.prefix(4))/\(day) With the bees.jpg")
        XCTAssertEqual(try? Data(contentsOf: exported), image.data, "The copy is the original, byte for byte")

        step("Elena keeps somebody to herself")
        var secret = Person(name: "Somebody Elena doesn't talk about")
        try await backend.save([secret], new: [secret.id], in: family, by: elena)
        secret.isHidden = true
        let secretID = secret.id
        try await backend.hide(secret, with: [], in: family)
        _ = try await first("she still sees them", in: backend.people(in: family, for: elena)) {
            $0.contains { $0.isHidden }
        }

        // Theo cannot see anything until he uses the code, and then only look.
        step("Theo joins")
        let theo = try await signIn("theo", to: backend)
        await assertRefusedReading("reading a stranger's tree", backend.people(in: family, for: theo))
        await assertRefused(.notAllowed, "opening a stranger's photo") {
            _ = try await backend.imageData(at: photo.originalPath!)
        }
        await assertRefusedReading("seeing what a stranger pays for", backend.plan(of: family))
        await assertRefused(.notAllowed, "paying for a stranger's family") {
            try await backend.claim("signed.by.apple", for: family, by: theo)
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
        let shared = try await first("Elena's plan covers Theo", in: backend.plan(of: family)) { $0 != nil }
        XCTAssertEqual(shared?.payerID, elena.id)
        let known = try await first("the tree", in: backend.people(in: family, for: theo)) { !$0.isEmpty }
        XCTAssertFalse(known.contains { $0.id == secretID }, "The server keeps them back")
        let pretending = Account(id: elena.id, displayName: "")
        await assertRefusedReading("asking for everybody, hidden people included", backend.people(in: family, for: pretending))
        let seen = try await backend.imageData(at: XCTUnwrap(photo.originalPath))
        XCTAssertEqual(seen, image.data)
        // Looking is enough to say something about it.
        step("Theo comments, and reports one of Elena's")
        let about = Comment(id: "theo-\(Self.run)", subject: .item(photo.id), text: "I know those hives", authorID: theo.id, addedAt: Date())
        try await backend.add(about, in: family)
        let said = try await first("the comment", in: backend.comments(in: family, for: theo)) { !$0.isEmpty }
        XCTAssertEqual(said.map(\.text), ["I know those hives"])
        XCTAssertEqual(said.first?.subject, .item(photo.id))
        try await backend.send(
            Report(id: "report-\(Self.run)", target: .item(photo.id), reason: .private, note: "", reporterID: theo.id, addedAt: Date()),
            in: family
        )
        await assertRefused(.notAllowed, "reading what others reported") {
            for try await _ in backend.reports(in: family) { return }
        }
        try await backend.block(elena.id, by: theo)
        _ = try await first("Elena is blocked", in: backend.blocked(by: theo)) { $0 == [elena.id] }
        try await backend.unblock(elena.id, by: theo)
        await assertRefused(.notAllowed, "a viewer adding a photo") {
            try await backend.add(image, of: [], to: family, by: theo)
        }
        await assertRefused(.notAllowed, "a viewer deleting a photo") {
            try await backend.delete(photo, from: family)
        }
        await assertRefused(.notAllowed, "a viewer inviting") {
            _ = try await backend.createInvitation(to: family, role: .editor, by: theo)
        }

        // The code is spent.
        let third = try await signIn("third", to: backend)
        await assertRefused(.invitationNotValid, "a used code") { try await backend.accept(found, as: third) }

        step("Elena names Theo, and stays away")
        _ = try await signIn("elena", to: backend)
        try await backend.passOn(family, to: theo.id, after: .year)
        let named = try await first("Theo is named", in: backend.succession(of: family)) { $0 != nil }
        XCTAssertEqual(named?.heirID, theo.id)
        XCTAssertEqual(named?.silence, .year)
        _ = try await signIn("theo", to: backend)
        await assertRefused(.notAllowed, "asking while Elena is around") {
            try await backend.ask(for: family, true)
        }
        try await pretend(family, lastSeen: 366, asked: nil)
        try await backend.ask(for: family, true)
        await assertRefused(.notAllowed, "taking over on the same day") {
            try await backend.takeOver(family, by: theo)
        }
        try await pretend(family, lastSeen: 400, asked: 31)
        try await backend.takeOver(family, by: theo)
        family = try await first("Theo owns it", in: backend.families(for: theo)) { $0.first?.ownerID == theo.id }[0]
        let stays = try await first("Elena is still in it", in: backend.members(of: family)) { $0.first?.id == elena.id }
        XCTAssertEqual(stays.map(\.role), [.editor])
        try await backend.handOver(family, to: Member(id: elena.id, name: "elena", role: .editor), by: theo)
        _ = try await signIn("elena", to: backend)
        family = try await first("Elena has it back", in: backend.families(for: elena)) { $0.first?.ownerID == elena.id }[0]
        try await backend.passOn(family, to: theo.id, after: .halfYear)

        step("Elena hands over and leaves")
        // Elena owns an archive Theo uses, so her account cannot simply vanish.
        _ = try await signIn("elena", to: backend)
        await assertRefused(.accountMismatch, "confirming with another Apple Account") {
            try await backend.deleteAccount(confirmedBy: self.apple("theo"), includingSharedArchives: true)
        }
        await assertRefused(.ownsSharedArchive, "leaving Theo without an archive") {
            try await backend.deleteAccount(confirmedBy: self.apple("elena"), includingSharedArchives: false)
        }
        let reports = try await first("the report", in: backend.reports(in: family)) { !$0.isEmpty }
        XCTAssertEqual(reports.map(\.target), [.item(photo.id)])
        try await backend.handOver(family, to: members[0], by: elena)
        try await backend.deleteAccount(confirmedBy: apple("elena"), includingSharedArchives: false)

        step("Theo deletes everything")
        // Theo has everything, is the only one left, and can delete it all.
        let owner = try await signIn("theo", to: backend)
        XCTAssertEqual(owner.id, theo.id)
        family = try await first("Theo owns it", in: backend.families(for: owner)) { $0.first?.memberIDs.count == 1 }[0]
        XCTAssertEqual(family.ownerID, theo.id)
        XCTAssertEqual(family.ownerName, "theo")
        _ = try await first("he sees who Elena hid", in: backend.people(in: family, for: owner)) {
            $0.contains { $0.id == secretID }
        }
        let kept = try await first("the photo is still there", in: backend.photos(in: family, for: owner)) { !$0.isEmpty }
        XCTAssertEqual(kept.first?.caption, "With the bees")

        try await backend.save(
            FamilyGraph(people).recordsChangedByRemoving(arthur.id), new: [], in: family, by: owner
        )
        try await backend.delete(photo, from: family)
        let none = try await first("no photos", in: backend.photos(in: family, for: owner)) { $0.isEmpty }
        XCTAssertTrue(none.isEmpty)
        _ = try await first("nothing is counted", in: backend.usedBytes(in: family)) { $0 == 0 }
        try await backend.deleteAccount(confirmedBy: apple("theo"), includingSharedArchives: false)

        for collection in ["family_comments", "family_reports"] {
            let left = try await ask("GET", collection)
            XCTAssertNil(left["documents"], "\(collection) goes with the archive and its author")
        }
        let plans = try await ask("GET", "family_successions")
        XCTAssertNil(plans["documents"], "Nobody is left waiting for an archive that is gone")
        let counts = try await ask("GET", "family_usage")
        XCTAssertNil(counts["documents"], "Deleting the archive leaves no count behind")

        // The same Apple Account starts from nothing.
        let returned = try await signIn("theo", to: backend)
        XCTAssertNotEqual(returned.id, theo.id)
        let left = try await first("nothing left", in: backend.families(for: returned))
        XCTAssertTrue(left.isEmpty)
    }
}
