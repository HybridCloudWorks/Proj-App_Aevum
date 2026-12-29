import SwiftUI

/// Who can open the archive, invitations, and the account.
struct SharingView: View {
    @Environment(AppModel.self) private var model
    @Environment(FamilySession.self) private var session
    @Environment(Purchases.self) private var purchases
    @State private var runner = ActionRunner()
    @State private var isInviting = false
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var removing: Member?
    @State private var handingOver: Member?
    @State private var isLeaving = false
    @State private var isDeletingAccount = false
    @State private var isChoosingPlan = false
    @State private var isManagingPlan = false
    @State private var isExporting = Self.startsExporting

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.members) { member in memberRow(member) }
                } header: {
                    Text("Who can see this archive")
                } footer: {
                    Text("Only these people. There are no public links.")
                }

                ReportsSection()
                BlockedSection()

                if session.isOwner {
                    Section {
                        ForEach(session.invitations) { invitation in
                            InvitationRow(invitation: invitation)
                                .swipeActions {
                                    Button("Withdraw", role: .destructive) {
                                        Task { await runner.run { try await session.backend.withdraw(invitation) } }
                                    }
                                }
                        }
                        Button("Invite somebody", systemImage: "person.badge.plus") { isInviting = true }
                    } header: {
                        Text("Invitations")
                    }
                    Section {
                        Button("Rename the archive") {
                            newName = session.family.name
                            isRenaming = true
                        }
                    }
                } else {
                    Section {
                        Button("Leave this family", role: .destructive) { isLeaving = true }
                    }
                }

                PassingOnSection()
                SpaceSection()
                PlanSection(isChoosing: $isChoosingPlan, isManaging: $isManagingPlan)

                if session.canEdit {
                    Section {
                        Button("Export everything", systemImage: "square.and.arrow.up") { isExporting = true }
                    } footer: {
                        Text("A copy of every photo, the stories and the family tree, in a folder you choose.")
                    }
                }

                LockSection()

                Section {
                    Button("Sign out") { Task { await runner.run { try await model.backend.signOut() } } }
                    Button("Delete my account", role: .destructive) { isDeletingAccount = true }
                } header: {
                    Text("Your account")
                }
            }
            .navigationTitle("Sharing")
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
        .sheet(isPresented: $isInviting) { InviteView() }
        .sheet(isPresented: $isExporting) { ExportView(session: session) }
        .sheet(isPresented: $isChoosingPlan) {
            // Covers "Restore Purchases" too, which tells nobody that it is done.
            Task { await purchases.refresh() }
        } content: {
            PlanView()
        }
        .manageSubscriptionsSheet(isPresented: $isManagingPlan)
        .sheet(isPresented: $isDeletingAccount) {
            DeleteAccountView(ownsSharedArchive: session.isOwner && session.members.count > 1)
        }
        .alert("Rename the archive", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                Task { await runner.run { try await session.backend.renameFamily(session.family, to: name) } }
            }
        }
        .confirmationDialog(
            removing.map { "Remove \($0.name)?" } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { member in
            Button("Remove", role: .destructive) {
                Task { await runner.run { try await session.backend.remove(member, from: session.family) } }
            }
        } message: { _ in
            Text("They can no longer open the archive. What they added stays, comments too.")
        }
        .confirmationDialog(
            handingOver.map { "Make \($0.name) the owner?" } ?? "",
            isPresented: Binding(get: { handingOver != nil }, set: { if !$0 { handingOver = nil } }),
            titleVisibility: .visible,
            presenting: handingOver
        ) { member in
            Button("Hand over the archive") {
                Task {
                    await runner.run {
                        try await session.backend.handOver(session.family, to: member, by: owner)
                    }
                }
            }
        } message: { member in
            Text("\(member.name) will decide who can see it and can delete it. You can still add and edit. Only they can hand it back."
                + (session.hiddenCount == 0 ? "" : " They will see everything you hid, and you won't any more."))
        }
        .confirmationDialog("Leave \(session.family.name)?", isPresented: $isLeaving, titleVisibility: .visible) {
            Button("Leave", role: .destructive) {
                Task { await runner.run { try await session.backend.leave(session.family, as: session.account) } }
            }
        } message: {
            Text(session.isPayer
                ? "You'll need a new invitation to come back. What you added stays, and you keep paying for this family until you cancel the plan."
                : "You'll need a new invitation to come back. What you added stays.")
        }
    }

    private static var startsExporting: Bool {
        #if DEBUG
        DemoLaunch.current.screen == "export"
        #else
        false
        #endif
    }

    /// The name relatives know the owner by, which Apple may not have given us.
    private var owner: Account {
        Account(id: session.account.id, displayName: session.family.ownerName)
    }

    private func memberRow(_ member: Member) -> some View {
        let isMe = member.id == session.account.id
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(member.name.isEmpty ? "A relative" : member.name)
                Text(isMe ? "\(member.role.title), you" : member.role.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if session.isOwner, !isMe {
                Menu("Options for \(member.name)", systemImage: "gearshape") {
                    Button("Make owner", systemImage: "key") { handingOver = member }
                    Button("Remove", systemImage: "person.badge.minus", role: .destructive) { removing = member }
                }
                .labelStyle(.iconOnly)
            }
        }
    }
}

private struct InvitationRow: View {
    let invitation: Invitation

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(invitation.code.displayText).font(.callout.monospaced()).lineLimit(1).minimumScaleFactor(0.7)
                Text("\(invitation.role.title), until \(invitation.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ShareLink(item: invitation.message).labelStyle(.iconOnly)
        }
    }
}

extension Invitation {
    var message: String {
        """
        You're invited to \(familyName) on Aevum, our private family archive.

        Install Aevum on your iPhone, sign in, and paste this code:
        \(code.displayText)

        It works once, until \(expiresAt.formatted(date: .long, time: .omitted)).
        """
    }
}

private struct InviteView: View {
    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var role = Role.viewer
    @State private var invitation: Invitation?

    var body: some View {
        NavigationStack {
            Form {
                if let invitation {
                    Section {
                        Text(invitation.code.displayText)
                            .font(.title3.monospaced().weight(.semibold))
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .textSelection(.enabled)
                        ShareLink("Send the invitation", item: invitation.message)
                    } footer: {
                        Text("Send it only to the person you mean. Whoever uses it first joins the family, and it works once.")
                    }
                } else {
                    Section {
                        Picker("They can", selection: $role) {
                            Text("Look at everything").tag(Role.viewer)
                            Text("Look, add and edit").tag(Role.editor)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("What can they do?")
                    }
                    Button("Create invitation") {
                        Task {
                            await runner.run {
                                invitation = try await session.backend.createInvitation(
                                    to: session.family, role: role, by: session.account
                                )
                            }
                        }
                    }
                }
            }
            .navigationTitle("Invite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
    }
}
