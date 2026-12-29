import SwiftUI

struct PersonView: View {
    let personID: Person.ID

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var editor: PersonEditor.Purpose?
    @State private var linking: FamilyGraph.Relation?
    @State private var isConfirmingDelete = false
    @State private var editedEvent: LifeEvent?
    @State private var isRecording = false
    @State private var isDraftingStory = false

    private var person: Person? { session.graph[personID] }

    var body: some View {
        Group {
            if let person {
                content(person)
            } else {
                ContentUnavailableView("This person was removed", systemImage: "person")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert(runner)
    }

    private func content(_ person: Person) -> some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Portrait(person: person, size: 112)
                    Text(person.name)
                        .font(.system(.title, design: .serif, weight: .semibold))
                        .multilineTextAlignment(.center)
                    dates(person)
                    if person.isHidden { HiddenBadge() }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            let canDraft = session.canEdit && StoryDrafter.isAvailable
                && LifeFacts(of: person, in: session.graph, session.items).isEnough
            if !person.biography.isEmpty || canDraft {
                Section("Story") {
                    if !person.biography.isEmpty { Text(person.biography) }
                    if canDraft {
                        Button("Write a story from the archive", systemImage: "apple.intelligence") { isDraftingStory = true }
                    }
                }
            }

            life(of: person)

            relatives("Parents", session.graph.parents(of: person), .parent, of: person)
            relatives("Partner", session.graph.partners(of: person), .partner, of: person)
            relatives("Children", session.graph.children(of: person), .child, of: person)
            relatives("Brothers and sisters", session.graph.siblings(of: person), nil, of: person)

            if session.canEdit {
                Section {
                    Button("Add an event", systemImage: "calendar.badge.plus") { editedEvent = LifeEvent() }
                    Menu("Add a relative", systemImage: "person.badge.plus") {
                        ForEach(FamilyGraph.Relation.allCases) { relation in
                            Button(relation.title) { editor = .relative(relation, of: person.id) }
                                .disabled(relation == .sibling && person.parentIDs.isEmpty)
                        }
                    }
                    Menu("Link somebody already in the tree", systemImage: "link") {
                        ForEach(FamilyGraph.Relation.allCases) { relation in
                            Button(relation.title) { linking = relation }
                                .disabled(session.graph.candidates(for: relation, of: person).isEmpty)
                        }
                    }
                }
            }

            let photos = session.photos(of: person)
            if !photos.isEmpty {
                Section("Photos") {
                    ScrollView(.horizontal) {
                        LazyHStack {
                            ForEach(photos) { photo in
                                NavigationLink {
                                    PhotoView(photoID: photo.id)
                                } label: {
                                    StoredImage(path: photo.gridPath, maximumPixels: 400)
                                        .frame(width: 110, height: 110)
                                        .clipShape(.rect(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }

            let stories = session.stories(of: person)
            if !stories.isEmpty || session.canEdit {
                Section("Voice stories") {
                    ForEach(stories) { StoryRow(story: $0) }
                    if session.canEdit {
                        Button("Record a story", systemImage: "mic") { isRecording = true }
                    }
                }
            }

            let records = session.records(of: person)
            if !records.isEmpty || session.canEdit {
                Section("Records") {
                    ForEach(records) { record in
                        NavigationLink { RecordView(recordID: record.id) } label: { RecordRow(record: record) }
                    }
                    if session.canEdit { AddRecordMenu(personID: person.id) }
                }
            }

            Section("Comments") { CommentsSection(subject: .person(person.id)) }

            if session.canEdit {
                Section {
                    Button("Remove from the tree", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .toolbar {
            if !session.isOwner {
                Menu("More", systemImage: "ellipsis") { ReportButtons(target: .person(person.id)) }
            }
            if session.canEdit {
                Button("Edit", systemImage: "pencil") { editor = .existing(person.id) }
            }
        }
        .sheet(item: $editor) { PersonEditor(purpose: $0) }
        .sheet(isPresented: $isDraftingStory) { DraftStoryView(person: person) }
        .sheet(isPresented: $isRecording) { RecordStoryView(personID: person.id) }
        .sheet(item: $editedEvent) { EventEditor(personID: person.id, event: $0) }
        .sheet(item: $linking) { relation in LinkPicker(person: person, relation: relation) }
        .confirmationDialog(
            "Remove \(person.name) from the tree?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                Task { if await runner.run({ try await session.delete(person) }) { dismiss() } }
            }
        } message: {
            Text("Their story and links are deleted. Photos of them stay. This can't be undone.")
        }
        .disabled(runner.isRunning)
    }

    @ViewBuilder
    private func dates(_ person: Person) -> some View {
        VStack(spacing: 2) {
            if let birth = person.birth { Text("Born \(birth.displayText)") }
            if let death = person.death {
                Text("Died \(death.displayText)")
            } else if person.hasDied {
                Text("Has died")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func life(of person: Person) -> some View {
        let moments = session.graph.life(of: person)
        let stops = FamilyMap(session.graph, session.photos, of: person.id).stops
        // A birthday alone is at the top already.
        if moments.contains(where: { $0.place != nil || ($0.kind != .birth && $0.kind != .death) }) || !stops.isEmpty {
            Section("Life") {
                ForEach(moments) { moment in
                    if case let .event(id) = moment.kind, session.canEdit {
                        Button { editedEvent = person.events.first { $0.id == id } } label: { MomentRow(moment: moment) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Edits this event")
                    } else {
                        MomentRow(moment: moment)
                    }
                }
                if !stops.isEmpty {
                    NavigationLink { FamilyMapView(personID: person.id) } label: { Label("Show on a map", systemImage: "map") }
                }
            }
        }
    }

    @ViewBuilder
    private func relatives(
        _ title: String,
        _ people: [Person],
        _ relation: FamilyGraph.Relation?,
        of person: Person
    ) -> some View {
        if !people.isEmpty {
            Section(title) {
                ForEach(people) { relative in
                    NavigationLink { PersonView(personID: relative.id) } label: { PersonRow(person: relative) }
                        .swipeActions {
                            if session.canEdit, let relation {
                                Button("Unlink", role: .destructive) {
                                    Task { await runner.run { try await session.unlink(relative, as: relation, of: person) } }
                                }
                            }
                        }
                }
            }
        }
    }
}

extension FamilyGraph.Relation {
    var title: String {
        switch self {
        case .parent: "Parent"
        case .partner: "Partner"
        case .child: "Child"
        case .sibling: "Brother or sister"
        }
    }
}

private struct LinkPicker: View {
    let person: Person
    let relation: FamilyGraph.Relation

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()

    var body: some View {
        NavigationStack {
            List(session.graph.candidates(for: relation, of: person)) { candidate in
                Button {
                    Task {
                        if await runner.run({ try await session.link(candidate, as: relation, of: person) }) { dismiss() }
                    }
                } label: {
                    PersonRow(person: candidate)
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("\(relation.title) of \(person.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
    }
}
