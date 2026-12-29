import StoreKit
import StoreKitTest
import SwiftUI
import XCTest
@testable import Aevum

final class FamilyPlanTests: XCTestCase {
    func testTheAppAndTheServerDeriveTheSameToken() {
        // The same pair is in family-plans/tests/test_main.py.
        XCTAssertEqual(
            FamilyPlan.token(for: "aB3dEfGh1JkLmNoPqRsT"),
            UUID(uuidString: "13376535-f4e8-54af-8948-df7406c266d8")
        )
    }

    func testACanceledPlanLastsUntilItsEnd() {
        let end = Date(timeIntervalSince1970: 1_000_000)
        let plan = FamilyPlan(expiresAt: end, renews: false, payerID: "elena")
        XCTAssertTrue(plan.isActive(at: end.addingTimeInterval(-1)))
        XCTAssertFalse(plan.isActive(at: end))
    }
}

/// Real StoreKit against Xcode's local test store. Nobody is charged.
@MainActor
final class PurchaseTests: XCTestCase {
    private var store: SKTestSession!
    private var backend: DemoBackend!
    private var session: FamilySession!
    private var purchases: Purchases!
    private let yearly = FamilyPlan.productIDs[0]

    override func setUp() async throws {
        let configuration = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Aevum", withExtension: "storekit"))
        store = try SKTestSession(contentsOf: configuration)
        store.resetToDefaultState()
        store.disableDialogs = true
        store.clearTransactions()

        backend = DemoBackend()
        session = try await openFamily(as: "elena")
        purchases = Purchases(session: session)
    }

    override func tearDown() async throws {
        session?.stop()
        // What this test finished has to arrive before the next one buys.
        for _ in 0..<20 {
            guard await unfinished() > 0 else { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        store?.clearTransactions()
    }

    private func openFamily(as id: String) async throws -> FamilySession {
        let account = Account(id: id, displayName: id)
        try await backend.createFamily(named: "Family of \(id)", by: account)
        let family = try XCTUnwrap(backend.allFamilies.value.first { $0.ownerID == id })
        let session = FamilySession(family: family, account: account, backend: backend)
        session.start()
        await eventually("\(id)'s plan has loaded") { session.hasLoadedPlan }
        return session
    }

    private func unfinished() async -> Int {
        var count = 0
        for await _ in StoreKit.Transaction.unfinished { count += 1 }
        return count
    }

    /// The test store needs a moment before its lists show what just happened. The
    /// app doesn't depend on that: it gets a purchase straight from the payment
    /// sheet, or through `Transaction.updates`.
    private func settled(_ what: String, line: UInt = #line, _ condition: () async -> Bool) async {
        for _ in 0..<100 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Never happened: \(what)", line: line)
    }

    /// Now and then the test store takes the payment and never lists the purchase as
    /// unfinished. Nothing can be tested with that one, so it buys again.
    @discardableResult
    private func buy(line: UInt = #line) async throws -> StoreKit.Transaction {
        for _ in 0..<3 {
            let transaction = try await store.buyProduct(identifier: yearly, options: purchases.options)
            for _ in 0..<50 {
                if await Purchases.isPaying(), await unfinished() == 1 { return transaction }
                try? await Task.sleep(for: .milliseconds(100))
            }
            store.clearTransactions()
        }
        XCTFail("Never happened: the store lists the purchase", line: line)
        throw AevumError.purchaseFailed
    }

    func testBothPlansAreForSaleTogether() async throws {
        let products = try await Product.products(for: FamilyPlan.productIDs)
        XCTAssertEqual(Set(products.map(\.id)), Set(FamilyPlan.productIDs))
        XCTAssertEqual(Set(products.compactMap { $0.subscription?.subscriptionGroupID }).count, 1)
        XCTAssertFalse(products.contains(where: \.isFamilyShareable), "One payment is for one archive")
    }

    func testAPurchaseTurnsThePlanOn() async throws {
        XCTAssertNil(session.plan)
        let bought = try await buy()
        await purchases.refresh()
        await eventually("the plan is on") { self.session.plan?.isActive() == true }
        XCTAssertEqual(session.plan?.payerID, "elena")
        XCTAssertTrue(session.isPayer)
        let paidUntil = try XCTUnwrap(bought.expirationDate)
        XCTAssertEqual(try XCTUnwrap(session.plan).expiresAt.timeIntervalSince(paidUntil), 0, accuracy: 1)
        XCTAssertNil(purchases.problem)
        await settled("Apple knows it was delivered") { await unfinished() == 0 }
    }

    func testARenewalArrivesByItself() async throws {
        try await buy()
        let running = Task { [purchases] in await purchases!.run() }
        defer { running.cancel() }
        await eventually("the plan is on") { self.session.isPayer }
        await eventually("the store says it is for sale") { self.purchases.isOffered }
        let firstEnd = try XCTUnwrap(session.plan).expiresAt

        // The archive stays open here, and nobody touches anything.
        try store.forceRenewalOfSubscription(productIdentifier: yearly)
        await eventually("the plan lasts longer", within: 15) {
            self.session.plan.map { $0.expiresAt > firstEnd } ?? false
        }
    }

    func testAPurchaseSurvivesALostConnection() async throws {
        // Nothing gets through, whichever list the purchase is found in.
        backend.failsEveryClaim = true
        // The test store numbers purchases from the start again in every test, so an
        // earlier test can still close this one there. If the app closed it, that
        // would happen each time.
        var isOpen = false
        for _ in 0..<3 where !isOpen {
            store.clearTransactions()
            try await buy()
            await purchases.refresh()
            XCTAssertEqual(purchases.problem, .offline)
            XCTAssertNil(session.plan)
            for _ in 0..<20 where !isOpen {
                try? await Task.sleep(for: .milliseconds(100))
                isOpen = await unfinished() == 1
            }
        }
        XCTAssertTrue(isOpen, "It must stay open until the server has it")

        backend.failsEveryClaim = false
        await purchases.refresh()
        await eventually("the plan is on") { self.session.plan?.isActive() == true }
        XCTAssertNil(purchases.problem)
    }

    func testAPlanForAnotherArchiveMovesOnlyWhenAsked() async throws {
        try await buy()
        await purchases.refresh()
        await eventually("the first family has it") { self.session.isPayer }

        let other = try await openFamily(as: "elena-again")
        defer { other.stop() }
        let there = Purchases(session: other)
        await there.refresh()
        XCTAssertTrue(there.isUsedElsewhere)
        XCTAssertNil(other.plan)

        await there.moveHere()
        await eventually("the other family has it") { other.isPayer }
        XCTAssertFalse(there.isUsedElsewhere)
    }

    func testAnEndedPlanIsNotHandedOverAgain() async throws {
        try await buy()
        // Right after a purchase the test store can miss the first request.
        await settled("the store ends the plan") {
            try? store.expireSubscription(productIdentifier: yearly)
            try? await Task.sleep(for: .milliseconds(300))
            return await !Purchases.isPaying()
        }
        await purchases.refresh()
        XCTAssertNil(session.plan)
        XCTAssertNil(purchases.problem)
    }

    func testWhatThePaymentSheetCanAnswer() async {
        let changedTheirMind = await purchases.finish(.success(.userCancelled))
        XCTAssertFalse(changedTheirMind, "The store screen stays open")
        XCTAssertNil(purchases.problem)

        let needsApproval = await purchases.finish(.success(.pending))
        XCTAssertTrue(needsApproval)
        XCTAssertTrue(purchases.isWaitingForApproval)

        let failed = await purchases.finish(.failure(StoreKitError.unknown))
        XCTAssertTrue(failed)
        XCTAssertEqual(purchases.problem, .purchaseFailed)
        XCTAssertFalse(purchases.isWaitingForApproval)
    }

    /// Photographs Apple's store screen, which has nothing to sell outside a test.
    func testTheStoreScreenOpens() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: PlanView().environment(purchases))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(6))

        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertGreaterThan(picture.size.width, 0)
        if let folder = ProcessInfo.processInfo.environment["AEVUM_SCREENSHOTS"] {
            try picture.pngData()?.write(to: URL(filePath: folder).appending(path: "10-plan.png"))
        }
    }
}
