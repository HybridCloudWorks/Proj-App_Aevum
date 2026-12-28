import SwiftUI

/// In Sharing: the owner's choice, or what the relative who was chosen can do.
struct PassingOnSection: View {
    @Environment(FamilySession.self) private var session
    @State private var runner = ActionRunner()
    @State private var isChoosing = false
    @State private var isTakingOver = false

    var body: some View {
        if session.isOwner { owner } else if let succession = session.succession, session.isHeir { heir(succession) }
    }

    // MARK: The owner

    private var owner: some View {
        Section {
            Button { isChoosing = true } label: {
                LabeledContent {
                    Text(session.heir?.name ?? "Nobody").foregroundStyle(.secondary)
                } label: {
                    Label("Pass it on", systemImage: "arrowshape.turn.up.forward")
                }
            }
            .sheet(isPresented: $isChoosing) { PassingOnView() }
            .task { if Self.startsOpen { isChoosing = true } }
        } footer: {
            if let succession = session.succession, let heir = session.heir {
                Text("If you don't open Aevum for \(succession.silence.title), \(heir.name) can ask for the archive.")
            } else if session.succession != nil {
                Text("Whoever you chose is no longer in this family. Choose somebody else.")
            } else {
                Text("Choose who looks after the archive if you no longer can.")
            }
        }
    }

    // MARK: The relative

    private func heir(_ succession: Succession) -> some View {
        let owner = session.family.ownerName.isEmpty ? "the owner" : session.family.ownerName
        return Section {
            if succession.canTakeOver() {
                Button("Take over the archive") { isTakingOver = true }
                    .confirmationDialog("Take over \(session.family.name)?", isPresented: $isTakingOver, titleVisibility: .visible) {
                        Button("Take over") { Task { await runner.run { try await session.takeOver() } } }
                    } message: {
                        Text("You'll decide who can see it, and you'll see what \(owner) kept to themselves. \(owner) can still open and edit it.")
                    }
            } else if succession.askedAt != nil {
                Button("Take back my request") { Task { await runner.run { try await session.ask(for: false) } } }
            } else if succession.canAsk() {
                Button("Ask for the archive") { Task { await runner.run { try await session.ask(for: true) } } }
            }
        } header: {
            Text("Looking after the archive").errorAlert(runner)
        } footer: {
            Text(explanation(succession, owner))
        }
        .disabled(runner.isRunning)
    }

    private func explanation(_ succession: Succession, _ owner: String) -> String {
        func day(_ date: Date) -> String { date.formatted(date: .long, time: .omitted) }
        if succession.canTakeOver() {
            return "\(owner) hasn't opened Aevum since you asked, so the archive can be yours now."
        }
        if let passes = succession.passesAt {
            return "You can take over after \(day(passes)). If \(owner) opens Aevum before then, nothing changes."
        }
        if succession.canAsk() {
            return "\(owner) chose you, and hasn't opened Aevum for \(succession.silence.title). Try to reach them first. After you ask, they have \(Succession.noticeDays) days to open it."
        }
        return "\(owner) chose you to look after this archive if they don't open Aevum for \(succession.silence.title). There's nothing to do now."
    }

    private static var startsOpen: Bool {
        #if DEBUG
        DemoLaunch.current.screen == "passing-on"
        #else
        false
        #endif
    }
}

/// Where the owner chooses the relative and how long to wait.
private struct PassingOnView: View {
    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var heirID: Account.ID?
    @State private var silence = Succession.Silence.year
    @State private var hasLoaded = false

    private var relatives: [Member] { session.members.filter { $0.id != session.family.ownerID } }

    var body: some View {
        NavigationStack {
            Form {
                if relatives.isEmpty {
                    ContentUnavailableView(
                        "Nobody to choose yet",
                        systemImage: "person.2",
                        description: Text("Invite a relative first. Then you can choose them here.")
                    )
                } else {
                    Section {
                        Picker("Goes to", selection: $heirID) {
                            Text("Nobody").tag(Account.ID?.none)
                            ForEach(relatives) { Text($0.name.isEmpty ? "A relative" : $0.name).tag(Account.ID?.some($0.id)) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("Who looks after it")
                    }
                    if heirID != nil {
                        Section {
                            Picker("If I don't open Aevum for", selection: $silence) {
                                ForEach(Succession.Silence.allCases) { Text($0.title).tag($0) }
                            }
                        } footer: {
                            Text("They can ask for the archive after that. You then have \(Succession.noticeDays) more days. Opening Aevum is enough to keep it, and Aevum reminds you on this device in time.")
                        }
                        Section("What they get") {
                            Label("They decide who can see the archive", systemImage: "key")
                            Label("They see what only you can see now", systemImage: "eye")
                            Label("You stay in it, and can still add and edit", systemImage: "person")
                        }
                    }
                }
            }
            .navigationTitle("Pass it on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { Task { if await runner.run(save) { dismiss() } } }
                        .disabled(relatives.isEmpty)
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            heirID = session.heir?.id
            silence = session.succession?.silence ?? .year
        }
    }

    private func save() async throws {
        if heirID != nil { await SilenceReminder.askPermission() }
        try await session.passOn(to: heirID, after: silence)
    }
}

/// Tells an owner who was away that a relative had asked for the archive.
struct AskedForArchiveBanner: View {
    @Environment(FamilySession.self) private var session

    var body: some View {
        if let asked = session.askedWhileAway {
            HomeCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("The archive is still yours", systemImage: "key").font(.headline)
                    Text("\(session.heir?.name ?? "Your relative") asked for it on \(asked.formatted(date: .long, time: .omitted)), because you hadn't opened Aevum for a while. You're here now, so nothing changed.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("OK") { session.askedWhileAway = nil }.buttonStyle(.bordered)
                }
            }
        }
    }
}
