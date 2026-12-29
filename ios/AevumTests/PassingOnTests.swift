import XCTest
@testable import Aevum

@MainActor
final class PassingOnTests: XCTestCase {
    private let day: TimeInterval = 24 * 60 * 60

    private func open() async throws -> (DemoBackend, owner: FamilySession, heir: FamilySession) {
        let backend = DemoBackend(signedIn: true, sample: true)
        let family = try XCTUnwrap(backend.allFamilies.value.first)
        let relative = try XCTUnwrap(backend.memberRoles.value[family.id]?.first)
        let owner = FamilySession(family: family, account: Account(id: family.ownerID, displayName: "Elena"), backend: backend)
        let heir = FamilySession(family: family, account: Account(id: relative.id, displayName: relative.name), backend: backend)
        owner.start()
        heir.start()
        await eventually("both are in") { !owner.collaborators.isEmpty && !heir.collaborators.isEmpty }
        return (backend, owner, heir)
    }

    func testTheTimesInBetween() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var plan = Succession(heirID: "theo", silence: .halfYear, lastSeen: start)
        XCTAssertFalse(plan.canAsk(at: start.addingTimeInterval(180 * day)))
        XCTAssertTrue(plan.canAsk(at: start.addingTimeInterval(180 * day + 1)))
        XCTAssertFalse(plan.canTakeOver(at: .distantFuture))
        XCTAssertFalse(plan.needsSign(at: start.addingTimeInterval(day - 1)))
        XCTAssertTrue(plan.needsSign(at: start.addingTimeInterval(day + 1)))
        XCTAssertEqual(plan.reminders.map { $0.timeIntervalSince(start) / day }, [150, 173, 180])
        plan.askedAt = start.addingTimeInterval(200 * day)
        XCTAssertFalse(plan.canAsk(at: .distantFuture))
        XCTAssertTrue(plan.needsSign(at: start))
        XCTAssertFalse(plan.canTakeOver(at: start.addingTimeInterval(230 * day)))
        XCTAssertTrue(plan.canTakeOver(at: start.addingTimeInterval(230 * day + 1)))
    }

    func testTheOwnerOpeningTheAppKeepsIt() async throws {
        let (backend, owner, heir) = try await open()
        defer { owner.stop(); heir.stop() }
        try await owner.passOn(to: heir.account.id, after: .year)
        await eventually("they know") { heir.isHeir && owner.heir?.id == heir.account.id }
        let asked = Date(timeIntervalSinceNow: -40 * day)
        backend.successions.value[owner.family.id]?.lastSeen = Date(timeIntervalSinceNow: -500 * day)
        backend.successions.value[owner.family.id]?.askedAt = asked
        await eventually("it could pass") { heir.succession?.canTakeOver() == true }

        await owner.ownerIsHere()
        await eventually("it stays") { heir.succession?.askedAt == nil && heir.succession?.canAsk() == false }
        XCTAssertEqual(owner.askedWhileAway, asked)
        do {
            try await heir.takeOver()
            XCTFail("The owner is back.")
        } catch { XCTAssertEqual(error as? AevumError, .notAllowed) }
    }

    func testTheRelativeTakesOverAndTheOwnerStays() async throws {
        let (backend, owner, heir) = try await open()
        defer { owner.stop(); heir.stop() }
        try await owner.passOn(to: heir.account.id, after: .halfYear)
        backend.successions.value[owner.family.id]?.lastSeen = Date(timeIntervalSinceNow: -181 * day)
        await eventually("they can ask") { heir.succession?.canAsk() == true }
        try await heir.ask(for: true)
        await eventually("they asked") { heir.succession?.askedAt != nil }
        try await heir.ask(for: false)
        await eventually("they took it back") { heir.succession?.askedAt == nil }
        backend.successions.value[owner.family.id]?.askedAt = Date(timeIntervalSinceNow: -31 * day)
        await eventually("it can pass") { heir.succession?.canTakeOver() == true }
        try await heir.takeOver()
        let family = try XCTUnwrap(backend.allFamilies.value.first { $0.id == owner.family.id })
        XCTAssertEqual(family.ownerID, heir.account.id)
        XCTAssertNil(backend.successions.value[family.id])
        XCTAssertTrue(try XCTUnwrap(backend.memberRoles.value[family.id]).contains { $0.id == owner.account.id && $0.role == .editor })
    }

    func testChoosingNobodyEndsIt() async throws {
        let (_, owner, heir) = try await open()
        defer { owner.stop(); heir.stop() }
        try await owner.passOn(to: heir.account.id, after: .twoYears)
        await eventually("they know") { heir.isHeir }
        try await owner.passOn(to: nil, after: .year)
        await eventually("it is over") { !heir.isHeir && owner.succession == nil }
    }
}
