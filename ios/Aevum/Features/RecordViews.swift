import PhotosUI
import QuickLook
import SwiftUI
import Vision
#if os(iOS)
import VisionKit
#endif

/// Reads printed and written words on the device. Nothing is sent anywhere.
enum TextReader {
    static func text(in data: Data) async -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        guard let lines = try? await request.perform(on: data) else { return "" }
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// Every document in the archive.
struct RecordsView: View {
    @Environment(FamilySession.self) private var session

    var body: some View {
        List {
            ForEach(session.records) { record in
                NavigationLink { RecordView(recordID: record.id) } label: { RecordRow(record: record) }
            }
        }
        .overlay {
            if session.records.isEmpty {
                ContentUnavailableView(
                    "No records yet",
                    systemImage: "doc.text",
                    description: Text("Certificates, letters and other papers the family kept.")
                )
            }
        }
        .navigationTitle("Records")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if session.canEdit { AddRecordMenu() } }
    }
}

struct RecordRow: View {
    let record: FamilyRecord

    var body: some View {
        HStack(spacing: 12) {
            StoredImage(path: record.pages[0].gridPath, maximumPixels: 200)
                .frame(width: 44, height: 56)
                .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String? {
        let parts = [
            record.date?.formatted(date: .long, time: .omitted),
            record.pages.count > 1 ? "\(record.pages.count) pages" : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Scans a paper, or takes pictures of one from the photo library.
struct AddRecordMenu: View {
    var personID: Person.ID?

    @Environment(FamilySession.self) private var session
    @State private var picked: [PhotosPickerItem] = []
    @State private var isPicking = false
    @State private var isScanning = false
    @State private var pages: Pages?
    @State private var couldNotRead = false

    private struct Pages: Identifiable {
        let id = UUID()
        let images: [PreparedImage]
    }

    private var canScan: Bool {
        #if os(iOS)
        VNDocumentCameraViewController.isSupported
        #else
        false
        #endif
    }

    var body: some View {
        Menu("Add a record", systemImage: "doc.badge.plus") {
            if canScan { Button("Scan with the camera", systemImage: "doc.viewfinder") { isScanning = true } }
            Button("Choose from photos", systemImage: "photo.on.rectangle") { isPicking = true }
        }
        .photosPicker(
            isPresented: $isPicking, selection: $picked, maxSelectionCount: 20, selectionBehavior: .ordered,
            matching: .images, preferredItemEncoding: .current
        )
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task {
                var files: [Data] = []
                for item in items { if let data = try? await item.loadTransferable(type: Data.self) { files.append(data) } }
                await prepare(files)
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $isScanning) {
            DocumentCamera { scans in
                isScanning = false
                guard !scans.isEmpty else { return }
                Task { await prepare(scans.compactMap { $0.jpegData(compressionQuality: 0.85) }) }
            }
            .ignoresSafeArea()
        }
        #endif
        .sheet(item: $pages) { RecordEditor(
                images: $0.images, personID: personID, isHidden: personID.flatMap { session.graph[$0]?.isHidden } ?? false
            ) }
        .alert("That couldn't be read as a picture", isPresented: $couldNotRead) { Button("OK", role: .cancel) {} }
    }

    private func prepare(_ files: [Data]) async {
        let images = await Task.detached { files.compactMap { try? PreparedImage(data: $0) } }.value
        if images.isEmpty { couldNotRead = true } else { pages = Pages(images: images) }
    }
}

#if os(iOS)
/// Apple's own scanner, which finds the edges and straightens the page.
private struct DocumentCamera: UIViewControllerRepresentable {
    /// Gets no pages when somebody cancels.
    let finish: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let finish: ([UIImage]) -> Void

        init(finish: @escaping ([UIImage]) -> Void) { self.finish = finish }

        func documentCameraViewController(_ camera: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            finish((0..<scan.pageCount).map(scan.imageOfPage(at:)))
        }

        func documentCameraViewControllerDidCancel(_ camera: VNDocumentCameraViewController) { finish([]) }

        func documentCameraViewController(_ camera: VNDocumentCameraViewController, didFailWithError error: Error) { finish([]) }
    }
}
#endif

/// Describes a new document before it is added, or changes one that is there.
struct RecordEditor: View {
    private let images: [PreparedImage]
    private let record: FamilyRecord?

    @Environment(FamilySession.self) private var session
    @Environment(ImageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var kind: RecordKind
    @State private var draft: PhotoDraft
    @State private var isReading = false
    @State private var foundNothing = false

    init(images: [PreparedImage], personID: Person.ID?, isHidden: Bool) {
        self.images = images
        record = nil
        _kind = State(initialValue: .birth)
        _draft = State(initialValue: PhotoDraft(personIDs: personID.map { [$0] } ?? [], isHidden: isHidden))
    }

    init(record: FamilyRecord) {
        images = []
        self.record = record
        _kind = State(initialValue: record.kind)
        _draft = State(initialValue: PhotoDraft(
            personIDs: record.personIDs, caption: record.pages[0].caption, story: record.text,
            takenAt: record.date, place: record.place, isHidden: record.isHidden
        ))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(RecordKind.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Title, if it needs one", text: $draft.caption)
                } footer: {
                    if record == nil { Text(images.count == 1 ? "1 page" : "\(images.count) pages, in this order.") }
                }
                Section {
                    Toggle("I know the date on it", isOn: Binding(
                        get: { draft.takenAt != nil }, set: { draft.takenAt = $0 ? draft.takenAt ?? Date() : nil }
                    ))
                    if draft.takenAt != nil {
                        DatePicker(
                            "Date", selection: Binding(get: { draft.takenAt ?? Date() }, set: { draft.takenAt = $0 }),
                            in: ...Date(), displayedComponents: .date
                        )
                    }
                    PlaceRow(title: "Place", place: $draft.place)
                }
                Section {
                    TextField("What it says, or what the family knows about it", text: $draft.story, axis: .vertical)
                        .lineLimit(3...14)
                    Button("Read the words on it", systemImage: "text.viewfinder") { Task { await read() } }
                        .disabled(isReading)
                } footer: {
                    Text(foundNothing
                        ? "No words were found."
                        : "Your device reads them, and nothing is sent anywhere. Check old handwriting yourself.")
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
            .navigationTitle(record == nil ? "New record" : "Edit record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { Task { await save() } }
                }
            }
            .disabled(runner.isRunning)
            .interactiveDismissDisabled(record == nil)
        }
        .errorAlert(runner)
    }

    private func read() async {
        isReading = true
        defer { isReading = false }
        var pages = images.map(\.data)
        for page in record?.pages ?? [] {
            if let path = page.originalPath, let data = try? await store.data(at: path) { pages.append(data) }
        }
        var texts: [String] = []
        for page in pages { texts.append(await TextReader.text(in: page)) }
        let text = texts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        foundNothing = text.isEmpty
        if !text.isEmpty { draft.story = draft.story.isEmpty ? text : draft.story + "\n\n" + text }
    }

    private func save() async {
        var draft = draft
        draft.caption = draft.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.story = draft.story.trimmingCharacters(in: .whitespacesAndNewlines)
        if let record {
            let changed = record.changed(to: draft, kind: kind)
            let done = await runner.run {
                for page in changed { try await session.update(page) }
            }
            if done { dismiss() }
        } else {
            // The pages go up while the family looks at something else.
            Task { [session, images, kind, draft] in await session.addRecord(images, draft, kind: kind) }
            dismiss()
        }
    }
}

private extension View {
    /// Apple's own viewer, which zooms in and shares.
    @ViewBuilder
    func looksCloser(at file: Binding<URL?>) -> some View {
        #if os(visionOS)
        // A window of its own there.
        onChange(of: file.wrappedValue) { _, url in
            guard let url else { return }
            _ = PreviewApplication.open(urls: [url])
            file.wrappedValue = nil
        }
        #else
        quickLookPreview(file)
        #endif
    }
}

/// One document: its pages, and what is known about it.
struct RecordView: View {
    let recordID: FamilyRecord.ID

    @Environment(FamilySession.self) private var session
    @Environment(ImageStore.self) private var images
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var opened: URL?

    private var record: FamilyRecord? { session.records.first { $0.id == recordID } }

    var body: some View {
        Group {
            if let record {
                content(record)
            } else {
                ContentUnavailableView("This record was removed", systemImage: "doc.text")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert(runner)
    }

    private func content(_ record: FamilyRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(record.pages) { page in
                    Button { Task { opened = await images.file(of: page) } } label: {
                        StoredImage(path: page.screenPath, maximumPixels: 2200, contentMode: .fit)
                            .frame(maxWidth: .infinity, minHeight: 240)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(record.pages.count > 1 ? "Page \(page.record?.number ?? 1)" : record.title)
                    .accessibilityHint("Opens it, to zoom in")
                }
                details(record).padding(.horizontal)
            }
            .padding(.bottom, 32)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .looksCloser(at: $opened)
        .toolbar {
            if session.canEdit {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                    Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .sheet(isPresented: $isEditing) { RecordEditor(record: record) }
        .confirmationDialog("Delete this record for everyone?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete record", role: .destructive) {
                Task {
                    if await runner.run({ for page in record.pages { try await session.delete(page) } }) { dismiss() }
                }
            }
        } message: {
            Text("Every page and every copy is removed. This can't be undone.")
        }
        .disabled(runner.isRunning)
    }

    private func details(_ record: FamilyRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if record.isHidden { HiddenBadge() }
            Text(record.title).font(.system(.title2, design: .serif, weight: .semibold))
            VStack(alignment: .leading, spacing: 4) {
                if record.title != record.kind.title { Text(record.kind.title) }
                if let date = record.date { Text(date.formatted(date: .long, time: .omitted)) }
                if let place = record.place { Label(place.name, systemImage: "mappin.and.ellipse") }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if !record.text.isEmpty { Text(record.text).textSelection(.enabled) }
            let people = record.personIDs.compactMap { session.graph[$0] }
            if !people.isEmpty {
                Divider()
                Text("Who it is about").font(.headline)
                ForEach(people) { person in
                    NavigationLink { PersonView(personID: person.id) } label: {
                        PersonRow(person: person).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider()
            Text("Comments").font(.headline)
            CommentsSection(subject: .item(record.pages[0].id))
            ReportMenu(target: .item(record.pages[0].id), by: record.pages[0].addedBy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Everybody in the tree, with a check on those that were chosen.
struct PeopleSection: View {
    let title: String
    let chosen: [Person.ID]
    let toggle: (Person) -> Void

    @Environment(FamilySession.self) private var session

    var body: some View {
        Section(title) {
            if session.people.isEmpty {
                Text("Add people in the Family tab first.").foregroundStyle(.secondary)
            }
            ForEach(session.people) { person in
                let isChosen = chosen.contains(person.id)
                Button { toggle(person) } label: {
                    HStack {
                        PersonRow(person: person)
                        Spacer()
                        if isChosen { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}
