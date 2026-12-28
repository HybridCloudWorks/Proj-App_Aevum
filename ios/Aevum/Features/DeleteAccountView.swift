import StoreKit
import SwiftUI

/// Deleting an account from inside the app, which Apple requires of every app
/// with accounts. Signing in again proves it is really this person.
struct DeleteAccountView: View {
    let ownsSharedArchive: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var deletesForEveryone = false
    @State private var isPaying = false
    @State private var isManagingPlan = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Your account and sign-in are deleted.", systemImage: "person.crop.circle.badge.xmark")
                    Label("An archive only you use is deleted, with every photo in it.", systemImage: "photo.stack")
                    Label("Photos and people you added to somebody else's archive stay there.", systemImage: "person.3")
                } footer: {
                    Text("This can't be undone. To keep a copy of your archive, close this and choose Export everything first.")
                }

                // Apple keeps charging after an account is gone, so say it in time.
                if isPaying {
                    Section {
                        Button("Cancel the plan with Apple") { isManagingPlan = true }
                    } header: {
                        Text("Your family plan")
                    } footer: {
                        Text("You pay for a family plan. Deleting your account doesn't cancel it, and Apple keeps charging you until you do.")
                    }
                }

                if ownsSharedArchive {
                    Section {
                        Toggle("Delete the archive for everyone", isOn: $deletesForEveryone)
                    } footer: {
                        Text("Relatives use an archive you own. To keep it for them, close this, open the menu next to somebody's name and choose Make owner. Otherwise turn this on.")
                    }
                }

                Section {
                    AppleSignInButton(label: .continue) { credential in
                        let done = await runner.run {
                            try await model.backend.deleteAccount(
                                confirmedBy: credential,
                                includingSharedArchives: deletesForEveryone
                            )
                        }
                        if done { dismiss() }
                    } onFailure: {
                        runner.error = .appleSignInFailed
                    }
                    .disabled(ownsSharedArchive && !deletesForEveryone)
                    .opacity(ownsSharedArchive && !deletesForEveryone ? 0.4 : 1)
                    .listRowInsets(EdgeInsets())
                } header: {
                    Text("Sign in once more to delete")
                }
            }
            .navigationTitle("Delete my account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
            .disabled(runner.isRunning)
            .overlay { if runner.isRunning { ProgressView("Deleting") } }
            .interactiveDismissDisabled(runner.isRunning)
        }
        .errorAlert(runner)
        .manageSubscriptionsSheet(isPresented: $isManagingPlan)
        .task { isPaying = await Purchases.isPaying() }
    }
}
