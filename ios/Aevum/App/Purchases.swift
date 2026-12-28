import Foundation
import Observation
import StoreKit

/// Buying the family plan. Apple takes the payment and the server decides what it
/// is worth, so everything here ends in handing Apple's signed receipt over.
///
/// A purchase stays "unfinished" with Apple until the server has recorded it. So
/// losing the connection at the wrong moment loses nothing: the next time the
/// archive opens, the purchase is found and handed over again.
@MainActor
@Observable
final class Purchases {
    /// False until the plan is for sale in the App Store. Then nothing about it shows.
    private(set) var isOffered = false
    private(set) var isConfirming = false
    /// Somebody else has to approve the purchase first, for example a parent.
    private(set) var isWaitingForApproval = false
    /// This person pays for a plan already, but for another archive.
    private(set) var isUsedElsewhere = false
    private(set) var problem: AevumError?

    private let session: FamilySession
    private var recorded: Set<UInt64> = []
    /// Purchases on their way to the server. One can turn up in several places at once.
    private var underway: Set<UInt64> = []

    init(session: FamilySession) { self.session = session }

    private var token: UUID { FamilyPlan.token(for: session.family.id) }

    /// Ties the purchase to this family.
    var options: Set<Product.PurchaseOption> { [.appAccountToken(token)] }

    /// Runs for as long as the archive is on screen.
    func run() async {
        // Renewals, purchases on another device and approvals that came later. This
        // starts first, so nothing falls between it and the first look below.
        async let listening: Void = listen()
        isOffered = await Self.isForSale()
        await refresh()
        await listening
    }

    private func listen() async {
        for await update in Transaction.updates {
            await waitForPlan()
            await handle(update)
        }
    }

    /// Without the plan, every launch would hand over what the server already has.
    private func waitForPlan() async {
        while !session.hasLoadedPlan {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
        }
    }

    /// Hands over whatever Apple says was paid and the server doesn't know yet.
    func refresh() async {
        await waitForPlan()
        guard !Task.isCancelled else { return }
        problem = nil
        isUsedElsewhere = false
        for await purchase in Transaction.unfinished { await handle(purchase) }
        for await purchase in Transaction.currentEntitlements { await handle(purchase) }
    }

    /// Lets a plan that paid for another archive pay for this one instead.
    func moveHere() async {
        problem = nil
        for await purchase in Transaction.currentEntitlements { await handle(purchase, moving: true) }
    }

    /// What came of the App Store's payment sheet. Returns true unless the person
    /// changed their mind, in which case they are still choosing.
    func finish(_ result: Result<Product.PurchaseResult, any Error>) async -> Bool {
        problem = nil
        isWaitingForApproval = false
        switch result {
        case let .success(.success(purchase)): await handle(purchase)
        case .success(.pending): isWaitingForApproval = true
        case .success(.userCancelled): return false
        case .success: break
        case .failure: problem = .purchaseFailed
        }
        return true
    }

    private func handle(_ purchase: VerificationResult<Transaction>, moving: Bool = false) async {
        guard
            case let .verified(transaction) = purchase,
            FamilyPlan.productIDs.contains(transaction.productID),
            transaction.ownershipType == .purchased
        else { return }

        // Apple tells the server itself when a plan ends or is refunded.
        let hasEnded = transaction.revocationDate != nil || (transaction.expirationDate ?? .distantPast) <= Date()
        if hasEnded || transaction.isUpgraded || isRecorded(transaction) {
            await transaction.finish()
            return
        }

        // No token means it was bought on the App Store's own page.
        let isMeantForThisFamily = transaction.appAccountToken.map { $0 == token } ?? true
        guard moving || isMeantForThisFamily else {
            isUsedElsewhere = true
            return
        }

        guard underway.insert(transaction.id).inserted else { return }
        isConfirming = true
        defer {
            underway.remove(transaction.id)
            isConfirming = !underway.isEmpty
        }
        do {
            try await session.backend.claim(purchase.jwsRepresentation, for: session.family, by: session.account)
            recorded.insert(transaction.id)
            isUsedElsewhere = false
            isWaitingForApproval = false
            await transaction.finish()
        } catch AevumError.planUsedElsewhere {
            isUsedElsewhere = true
        } catch {
            problem = error as? AevumError ?? .unavailable
        }
    }

    private func isRecorded(_ transaction: Transaction) -> Bool {
        if recorded.contains(transaction.id) { return true }
        guard let plan = session.plan, let expiration = transaction.expirationDate else { return false }
        return plan.payerID == session.account.id && plan.expiresAt >= expiration
    }

    private static func isForSale() async -> Bool {
        let products = try? await Product.products(for: FamilyPlan.productIDs)
        return products?.isEmpty == false
    }

    /// Whether this person's Apple Account pays for a plan, for whichever family.
    static func isPaying() async -> Bool {
        for await purchase in Transaction.currentEntitlements {
            if case let .verified(transaction) = purchase,
               FamilyPlan.productIDs.contains(transaction.productID),
               transaction.ownershipType == .purchased {
                return true
            }
        }
        return false
    }
}
