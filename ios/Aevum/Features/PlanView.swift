import StoreKit
import SwiftUI

/// The family's plan, in the list on the sharing screen. It says nothing until
/// there is a plan, or one to buy.
struct PlanSection: View {
    @Environment(FamilySession.self) private var session
    @Environment(Purchases.self) private var purchases
    /// The screen presents both sheets, because rows come and go while one is open.
    @Binding var isChoosing: Bool
    @Binding var isManaging: Bool

    var body: some View {
        if let plan = session.plan, plan.isActive() {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.renews
                        ? "Renews on \(plan.expiresAt.formatted(date: .long, time: .omitted))"
                        : "Ends on \(plan.expiresAt.formatted(date: .long, time: .omitted))")
                    Text(payer(of: plan)).font(.subheadline).foregroundStyle(.secondary)
                }
                if session.isPayer {
                    Button("Change or cancel the plan") { isManaging = true }
                }
            } header: {
                Text("Family plan")
            }
        } else if isWorthShowing {
            Section {
                if purchases.isConfirming {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Confirming your purchase")
                    }
                } else if purchases.isWaitingForApproval {
                    Text("Your purchase is waiting for approval. The plan starts by itself once it is approved.")
                } else {
                    if let problem = purchases.problem {
                        Text(problem.localizedDescription)
                        Button("Check again") { Task { await purchases.refresh() } }
                    } else if purchases.isUsedElsewhere {
                        Text("The plan you pay for belongs to another archive.")
                        Button("Use it for this one") { Task { await purchases.moveHere() } }
                    }
                    if purchases.isOffered, !purchases.isUsedElsewhere {
                        Button("See the family plan") { isChoosing = true }
                    }
                }
            } header: {
                Text("Family plan")
            } footer: {
                if let plan = session.plan {
                    Text("The last plan ended on \(plan.expiresAt.formatted(date: .long, time: .omitted)). Everything in the archive is still here.")
                } else {
                    Text("Room for \(StorageAllowance.text(StorageAllowance.withPlan)) of photos instead of \(StorageAllowance.text(StorageAllowance.free)). One person pays for the whole family, and relatives join free.")
                }
            }
        }
    }

    private var isWorthShowing: Bool {
        session.hasLoadedPlan && (
            purchases.isOffered || purchases.isConfirming || purchases.isWaitingForApproval
                || purchases.isUsedElsewhere || purchases.problem != nil
        )
    }

    private func payer(of plan: FamilyPlan) -> String {
        if session.isPayer { return "You pay for the whole family" }
        let name = session.members.first { $0.id == plan.payerID }?.name ?? ""
        return name.isEmpty ? "Somebody in the family pays for everyone" : "\(name) pays for the whole family"
    }
}

/// How much of its space the family uses.
struct SpaceSection: View {
    @Environment(FamilySession.self) private var session

    var body: some View {
        if session.hasLoadedUsage, session.hasLoadedPlan {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(StorageAllowance.text(session.usedBytes)) of \(StorageAllowance.text(session.allowance)) used")
                    ProgressView(
                        value: Double(min(session.usedBytes, session.allowance)), total: Double(session.allowance)
                    )
                    .tint(session.isOverAllowance ? Color.orange : Color.accentColor)
                    .accessibilityHidden(true)
                }
            } header: {
                Text("Space for photos")
            } footer: {
                if session.isOverAllowance {
                    Text("There is more here than fits, so no photos can be added for now. Everything in the archive stays.")
                } else {
                    Text("Only the originals count, not the smaller copies Aevum makes.")
                }
            }
        }
    }
}

/// Apple's own store screen. It shows the prices, the terms and the buttons that
/// App Review asks for, in the person's language and currency.
struct PlanView: View {
    @Environment(Purchases.self) private var purchases
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let options = purchases.options
        SubscriptionStoreView(productIDs: FamilyPlan.productIDs) {
            VStack(spacing: 12) {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("One plan for the whole family")
                    .font(.system(.title, design: .serif, weight: .semibold))
                Text("Room for \(StorageAllowance.text(StorageAllowance.withPlan)) of photos instead of \(StorageAllowance.text(StorageAllowance.free)). One person pays, and everybody you invite joins free. If you stop, everything in the archive stays.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            // Apple's screen would rather cut the words than scroll.
            .fixedSize(horizontal: false, vertical: true)
            .padding()
        }
        .storeButton(.visible, for: .restorePurchases, .policies)
        .inAppPurchaseOptions { _ in options }
        .onInAppPurchaseCompletion { _, result in
            if await purchases.finish(result) { dismiss() }
        }
    }
}
