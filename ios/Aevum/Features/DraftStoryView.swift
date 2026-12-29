import SwiftUI

/// A first version of somebody's story, for a relative to check and correct. Nothing is
/// saved until they do, and what the family wrote before stays above it.
struct DraftStoryView: View {
    let person: Person

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var text = ""
    @State private var attempt = 0
    @State private var failure: AevumError?

    private var facts: LifeFacts { LifeFacts(of: person, in: session.graph, session.items) }
    private var isWriting: Bool { text.isEmpty && failure == nil }

    var body: some View {
        NavigationStack {
            Form {
                if let failure {
                    ContentUnavailableView {
                        Label("No story yet", systemImage: "text.page")
                    } description: {
                        Text(failure.localizedDescription)
                    } actions: {
                        Button("Try again") { again() }.buttonStyle(.borderedProminent)
                    }
                } else if isWriting {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Writing from what the archive knows").foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        TextField("Story", text: $text, axis: .vertical).lineLimit(6...30)
                    } footer: {
                        Text("Written on this device by Apple Intelligence, from the facts below. It can still be wrong, so read it before you save it.")
                    }
                    Section { Button("Write it again", systemImage: "arrow.clockwise") { again() } }
                }
                Section("What it was written from") {
                    ForEach(facts.facts, id: \.self) { Text($0).font(.subheadline).lineLimit(4) }
                }
            }
            .navigationTitle(person.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { Task { if await runner.run(save) { dismiss() } } }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
        .task(id: attempt) {
            guard isWriting else { return }
            do { text = try await StoryDrafter.draft(from: facts) } catch is CancellationError {
            } catch { failure = error as? AevumError ?? .storyNotWritten }
        }
    }

    private func again() {
        text = ""
        failure = nil
        attempt += 1
    }

    private func save() async throws {
        guard var current = session.graph[person.id] else { throw AevumError.unavailable }
        current.addToStory(text)
        try await session.save(current)
    }
}

extension Person {
    /// Below what is there. Somebody's own words are never replaced by a machine's.
    mutating func addToStory(_ text: String) {
        biography = [biography, text].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
