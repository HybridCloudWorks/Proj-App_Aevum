import SwiftUI

/// Takes a copy of the whole archive out of Aevum. Free for every family, with or
/// without a plan: it is their own history.
struct ExportView: View {
    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var exporter: ArchiveExporter
    @State private var isChoosing = false
    @State private var couldNotOpen = false

    init(session: FamilySession) {
        _exporter = State(initialValue: ArchiveExporter(session: session))
    }

    var body: some View {
        NavigationStack {
            Form {
                switch exporter.phase {
                case .ready: introduction
                case .writing: progress
                case let .stopped(problem): stopped(by: problem)
                case .done: result
                }
            }
            .navigationTitle("Export everything")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.disabled(isWriting)
                }
            }
        }
        .interactiveDismissDisabled(isWriting)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { choice in
            switch choice {
            case let .success(place): exporter.start(in: place)
            case .failure: couldNotOpen = true
            }
        }
        .alert("That folder couldn't be opened", isPresented: $couldNotOpen) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose another one.")
        }
        // iOS cuts connections while the app is away. Go on without being asked.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, exporter.phase == .stopped(.offline) { exporter.resume() }
        }
    }

    private var isWriting: Bool { exporter.phase == .writing }

    @ViewBuilder private var introduction: some View {
        Section {
            Label("Every original photo, exactly as it was added", systemImage: "photo.stack")
            Label("A page with the photos, captions and stories, for any computer", systemImage: "globe")
            Label("The family tree as a GEDCOM file, for other family tree apps", systemImage: "person.3")
        } header: {
            Text("What you get")
        } footer: {
            Text("\(session.items.count) photos, pages and recordings, \(StorageAllowance.text(session.usedBytes)). Nothing in the archive changes."
                + (session.hiddenCount == 0 ? "" : " What only you can see is in it too.")
                + (session.blocked.isEmpty ? "" : " What somebody you blocked added is left out."))
        }
        Section {
            Button("Choose where to put it", systemImage: "folder") { isChoosing = true }
                .disabled(!session.hasLoadedPhotos || !session.hasLoadedPeople)
        } footer: {
            Text("For example iCloud Drive or a USB drive. The copy has no lock: whoever can open the folder sees everything in it.")
        }
    }

    private var progress: some View {
        Section {
            ProgressView(value: Double(exporter.copied), total: Double(max(exporter.total, 1))) {
                Text("\(exporter.copied) of \(exporter.total) photos")
            }
            Button("Stop", role: .destructive) { exporter.stop() }
        } footer: {
            Text("Keep Aevum open until it is done. If it is interrupted, it goes on where it stopped.")
        }
    }

    private func stopped(by problem: AevumError) -> some View {
        Section {
            Label(problem.localizedDescription, systemImage: "exclamationmark.circle")
            Button("Continue") { exporter.resume() }
            Button("Choose another place", systemImage: "folder") { isChoosing = true }
        } footer: {
            Text("\(exporter.copied) of \(exporter.total) photos are copied. They stay where they are.")
        }
    }

    @ViewBuilder private var result: some View {
        Section {
            if exporter.missing.isEmpty { Label("Everything is copied", systemImage: "checkmark.circle") }
            Text(exporter.folder?.lastPathComponent ?? "")
        } header: {
            Text("Your copy")
        } footer: {
            Text("In Files you find the photos by year. On a computer, open the page \u{201C}Start here\u{201D} to look through everything.")
        }
        if !exporter.missing.isEmpty {
            Section {
                Label("Not copied: \(exporter.missing.count) of \(exporter.total) photos", systemImage: "exclamationmark.circle")
                Button("Try those again") { exporter.resume() }
            } footer: {
                Text("The server didn't hand them over whole. The page marks which ones.")
            }
        }
    }
}
