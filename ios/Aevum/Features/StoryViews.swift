import SwiftUI

/// Records a story, and then asks what it is called and who it is about.
struct RecordStoryView: View {
    var personID: Person.ID?
    var photoID: Photo.ID?

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = StoryRecorder()
    @State private var isConfirmingDiscard = false

    var body: some View {
        Group {
            if recorder.phase == .finished, let data = recorder.data {
                StoryEditor(sound: data, seconds: Int(recorder.seconds.rounded()), personID: personID, photoID: photoID, isHidden: startsHidden)
            } else {
                NavigationStack {
                    recording
                        .navigationTitle("Record a story")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel", systemImage: "xmark") {
                                    if recorder.seconds > 3 { isConfirmingDiscard = true } else { dismiss() }
                                }
                                .confirmationDialog("Throw this recording away?", isPresented: $isConfirmingDiscard) {
                                    Button("Throw it away", role: .destructive) { dismiss() }
                                }
                            }
                        }
                }
            }
        }
        .interactiveDismissDisabled(recorder.phase != .ready)
        .onDisappear { recorder.discard() }
    }

    /// About somebody or something hidden, so it starts out that way too.
    private var startsHidden: Bool {
        personID.flatMap { session.graph[$0]?.isHidden } ?? photoID.flatMap { id in session.photos.first { $0.id == id }?.isHidden } ?? false
    }

    private var recording: some View {
        VStack(spacing: 28) {
            Spacer()
            switch recorder.phase {
            case .refused:
                ContentUnavailableView(
                    "Aevum can't use the microphone",
                    systemImage: "mic.slash",
                    description: Text("You can allow it in Settings, under Apps, Aevum.")
                )
            case .failed:
                ContentUnavailableView(
                    "The recording stopped", systemImage: "mic.slash", description: Text("Close this and try again.")
                )
            default:
                Text(Duration.seconds(recorder.seconds).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 56, weight: .light).monospacedDigit())
                    .accessibilityLabel("Recorded")
                LevelBars(levels: recorder.levels).frame(height: 64).padding(.horizontal, 32)
                Text(hint).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                controls
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hint: String {
        switch recorder.phase {
        case .ready: "Ask somebody to tell it in their own words. Up to 15 minutes."
        case .paused: "Paused. Take your time."
        default: "Recording"
        }
    }

    private var controls: some View {
        HStack(spacing: 32) {
            switch recorder.phase {
            case .ready:
                Button { Task { await recorder.start() } } label: {
                    Image(systemName: "mic.fill").font(.largeTitle).frame(width: 72, height: 72)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .tint(.red)
                .accessibilityLabel("Start recording")
            default:
                Button {
                    if recorder.phase == .recording { recorder.pause() } else { recorder.resume() }
                } label: {
                    Image(systemName: recorder.phase == .recording ? "pause.fill" : "mic.fill").font(.title).frame(width: 56, height: 56)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel(recorder.phase == .recording ? "Pause" : "Go on")
                Button { recorder.finish() } label: {
                    Image(systemName: "checkmark").font(.title).frame(width: 56, height: 56)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Finish")
            }
        }
    }
}

private struct LevelBars: View {
    let levels: [Double]

    var body: some View {
        GeometryReader { frame in
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<40, id: \.self) { index in
                    let position = levels.count - 40 + index
                    Capsule()
                        .fill(.tint)
                        .frame(height: max(3, frame.size.height * (position >= 0 ? levels[position] : 0)))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// What a story is called, who it is about, and its words in writing.
struct StoryEditor: View {
    private let sound: Data?
    private let seconds: Int
    private let photoID: Photo.ID?
    private let story: Photo?

    @Environment(FamilySession.self) private var session
    @Environment(ImageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var player = StoryPlayer()
    @State private var draft: PhotoDraft
    @State private var isWriting = false
    @State private var couldNotWrite = false

    init(sound: Data, seconds: Int, personID: Person.ID?, photoID: Photo.ID?, isHidden: Bool) {
        self.sound = sound
        self.seconds = seconds
        self.photoID = photoID
        story = nil
        _draft = State(initialValue: PhotoDraft(personIDs: personID.map { [$0] } ?? [], isHidden: isHidden))
    }

    init(story: Photo) {
        sound = nil
        seconds = story.sound?.seconds ?? 0
        photoID = story.sound?.photoID
        self.story = story
        _draft = State(initialValue: PhotoDraft(personIDs: story.personIDs, caption: story.caption, story: story.story, isHidden: story.isHidden))
    }

    private var title: String { draft.caption.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What is it about?", text: $draft.caption)
                    if sound != nil { PlayerControls(player: player) }
                }
                Section {
                    TextField("What is said, in writing", text: $draft.story, axis: .vertical).lineLimit(3...14)
                    Button {
                        Task { await write() }
                    } label: {
                        if isWriting {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("Listening")
                            }
                        } else {
                            Label("Write down what is said", systemImage: "text.badge.plus")
                        }
                    }
                    .disabled(isWriting)
                } footer: {
                    Text(couldNotWrite
                        ? "This device couldn't write it down. You can type it yourself."
                        : "Your device writes it down, and the recording isn't sent anywhere for that. It makes the story searchable.")
                }
                PeopleSection(title: "Who it is about", chosen: draft.personIDs) { person in
                    if let index = draft.personIDs.firstIndex(of: person.id) {
                        draft.personIDs.remove(at: index)
                    } else {
                        draft.personIDs.append(person.id)
                    }
                }
                if session.isOwner { HiddenSection(isHidden: $draft.isHidden) }
            }
            .navigationTitle(story == nil ? "New story" : "Edit story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { Task { await save() } }.disabled(title.isEmpty || isWriting)
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
        .onAppear { if let sound { try? player.load(sound) } }
        .onDisappear { player.pause() }
    }

    private func write() async {
        isWriting = true
        defer { isWriting = false }
        var data = sound
        if data == nil, let path = story?.originalPath { data = try? await store.data(at: path) }
        let text = data == nil ? nil : await StoryWriter.text(of: data!)
        couldNotWrite = text?.isEmpty != false
        if let text, !text.isEmpty { draft.story = draft.story.isEmpty ? text : draft.story + "\n\n" + text }
    }

    private func save() async {
        var draft = draft
        draft.caption = title
        draft.story = draft.story.trimmingCharacters(in: .whitespacesAndNewlines)
        if var story {
            story.caption = draft.caption
            story.story = draft.story
            story.personIDs = draft.personIDs
            story.isHidden = draft.isHidden
            if await runner.run({ try await session.update(story) }) { dismiss() }
        } else if let sound {
            draft.sound = Sound(seconds: seconds, photoID: photoID)
            guard session.hasRoom(for: sound.count) else {
                runner.error = .archiveFull
                return
            }
            Task { [session, draft] in await session.upload(PreparedFile(sound: sound), draft) }
            dismiss()
        }
    }
}

/// A story that can be played where it stands.
struct StoryRow: View {
    let story: Photo

    @Environment(FamilySession.self) private var session
    @Environment(ImageStore.self) private var store
    @State private var player = StoryPlayer()
    @State private var runner = ActionRunner()
    @State private var isLoading = false
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var showsText = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { Task { await playOrPause() } } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.largeTitle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .disabled(isLoading)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play \(story.caption)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(story.caption.isEmpty ? "Voice story" : story.caption)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Menu("More", systemImage: "ellipsis.circle") {
                    if !story.story.isEmpty {
                        Button(showsText ? "Hide the words" : "Read it", systemImage: "text.alignleft") { showsText.toggle() }
                    }
                    if session.canEdit {
                        Button("Edit", systemImage: "pencil") { isEditing = true }
                        Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                    }
                    ReportButtons(target: .item(story.id), by: story.addedBy)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
            }
            if player.isLoaded { PlayerControls(player: player, showsButton: false) }
            if showsText { Text(story.story).textSelection(.enabled) }
        }
        .onDisappear { player.pause() }
        .sheet(isPresented: $isEditing) { StoryEditor(story: story) }
        .confirmationDialog("Delete this story for everyone?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete story", role: .destructive) { Task { await runner.run { try await session.delete(story) } } }
        } message: {
            Text("The recording is removed. This can't be undone.")
        }
        .errorAlert(runner)
    }

    private var detail: String {
        let teller = session.members.first { $0.id == story.addedBy }.map { "added by \($0.name)" }
        return [story.isHidden ? "only you can see this" : nil, story.sound?.length, teller].compactMap { $0 }.joined(separator: ", ")
    }

    private func playOrPause() async {
        if player.isPlaying { return player.pause() }
        if !player.isLoaded, let path = story.originalPath {
            isLoading = true
            defer { isLoading = false }
            await runner.run { try player.load(try await store.data(at: path)) }
        }
        player.play()
    }
}

/// Where the story is, and a slider to go back to something.
private struct PlayerControls: View {
    let player: StoryPlayer
    var showsButton = true

    var body: some View {
        HStack(spacing: 12) {
            if showsButton {
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if player.isPlaying { player.pause() } else { player.play() }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
            Slider(
                value: Binding(get: { min(player.position, player.length) }, set: { player.move(to: $0) }),
                in: 0...max(player.length, 1)
            )
            .accessibilityLabel("Position")
            Text(Duration.seconds(player.position).formatted(.time(pattern: .minuteSecond)))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
