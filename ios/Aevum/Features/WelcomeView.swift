import SwiftUI

/// For somebody who is signed in but not in a family yet.
struct WelcomeView: View {
    let account: Account

    @Environment(AppModel.self) private var model
    @State private var runner = ActionRunner()
    @State private var name: String
    @State private var familyName = ""
    @State private var pastedText = ""
    @State private var invitation: Invitation?
    @State private var isDeletingAccount = false

    init(account: Account) {
        self.account = account
        _name = State(initialValue: account.displayName)
    }

    private var namedAccount: Account {
        Account(id: account.id, displayName: name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var trimmedFamilyName: String { familyName.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $name)
                        .textContentType(.name)
                } header: {
                    Text("Your name")
                } footer: {
                    Text("This is how your relatives will see you.")
                }

                Section {
                    TextField("Invitation code", text: $pastedText, axis: .vertical)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button("Join a family") { findInvitation() }
                        .disabled(InvitationCode(pastedText: pastedText) == nil || namedAccount.displayName.isEmpty)
                } header: {
                    Text("I have an invitation")
                } footer: {
                    Text("Paste the code, or the whole message it came in.")
                }

                Section {
                    TextField("The Marsh family", text: $familyName)
                    Button("Start this archive") {
                        Task {
                            await runner.run {
                                try await model.backend.createFamily(named: trimmedFamilyName, by: namedAccount)
                            }
                        }
                    }
                    .disabled(trimmedFamilyName.isEmpty || namedAccount.displayName.isEmpty)
                } header: {
                    Text("I'm starting a new archive")
                } footer: {
                    Text("You decide who can see it. You can hand it to somebody else later.")
                }

                Section {
                    Button("Sign out") { Task { await runner.run { try await model.backend.signOut() } } }
                    Button("Delete my account", role: .destructive) { isDeletingAccount = true }
                }
            }
            .navigationTitle("Welcome")
            .disabled(runner.isRunning)
            .overlay { if runner.isRunning { ProgressView() } }
        }
        .errorAlert(runner)
        .confirmationDialog(
            invitation.map { "Join \($0.familyName)?" } ?? "",
            isPresented: Binding(get: { invitation != nil }, set: { if !$0 { invitation = nil } }),
            titleVisibility: .visible,
            presenting: invitation
        ) { invitation in
            Button("Join") {
                Task { await runner.run { try await model.backend.accept(invitation, as: namedAccount) } }
            }
        } message: { invitation in
            Text(invitation.role == .editor
                ? "You'll be able to add and change photos and people."
                : "You'll be able to look at everything, but not change it.")
        }
        .sheet(isPresented: $isDeletingAccount) { DeleteAccountView(ownsSharedArchive: false) }
    }

    private func findInvitation() {
        guard let code = InvitationCode(pastedText: pastedText) else { return }
        Task { await runner.run { invitation = try await model.backend.invitation(for: code) } }
    }
}
