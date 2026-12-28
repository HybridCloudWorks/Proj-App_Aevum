import SwiftUI

/// One photo with its caption, story and the people in it.
struct PhotoView: View {
    let photoID: String

    @Environment(FamilySession.self) private var session
    @Environment(ImageStore.self) private var images
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @State private var runner = ActionRunner()
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var isNamingFaces = Self.startsNamingFaces
    @State private var showsNames = false
    @State private var original: URL?

    private var photo: Photo? { session.photos.first { $0.id == photoID } }

    var body: some View {
        Group {
            if let photo {
                content(photo)
            } else {
                ContentUnavailableView("This photo was removed", systemImage: "photo")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert(runner)
    }

    /// The picture above its story on a phone. Where there is room they stand
    /// side by side, and the system keeps both clear of an iPhone Duo's fold.
    @ViewBuilder
    private func arranged(_ photo: Photo) -> some View {
        if width == .regular, #available(iOS 27.1, visionOS 27.1, *) {
            ArrangementView {
                picture(photo).frame(maxHeight: .infinity)
            } secondary: {
                ScrollView { details(photo).padding(.vertical) }
            }
            .arrangementViewStyle(.split)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    picture(photo)
                    details(photo)
                }
                .padding(.bottom, 32)
            }
        }
    }

    private func picture(_ photo: Photo) -> some View {
        StoredImage(path: photo.screenPath, maximumPixels: 2600, contentMode: .fit)
            .overlay { names(on: photo) }
            .frame(maxWidth: .infinity, minHeight: 240)
            .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
    }

    /// Names on the faces, for as long as somebody wants to see them.
    @ViewBuilder
    private func names(on photo: Photo) -> some View {
        let faces = photo.faces.filter { session.graph[$0.personID] != nil }
        if showsNames, !faces.isEmpty {
            GeometryReader { frame in
                ForEach(faces, id: \.self) { face in
                    FaceMark(name: session.graph[face.personID]?.name)
                        .frame(width: face.width * frame.size.width, height: face.height * frame.size.height)
                        .position(x: face.area.midX * frame.size.width, y: face.area.midY * frame.size.height)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func details(_ photo: Photo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !photo.caption.isEmpty {
                Text(photo.caption).font(.system(.title2, design: .serif, weight: .semibold))
            }
            Text(photo.takenAt.map { $0.formatted(date: .long, time: .omitted) } ?? "Date unknown")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let place = photo.place {
                Label(place.name, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
            }
            if !photo.story.isEmpty { Text(photo.story) }

            let people = photo.personIDs.compactMap { session.graph[$0] }
            if !people.isEmpty {
                Divider()
                Text("In this photo").font(.headline)
                ForEach(people) { person in
                    NavigationLink {
                        PersonView(personID: person.id)
                    } label: {
                        PersonRow(person: person)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .highlightsOnHover(cornerRadius: 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
    }

    private func content(_ photo: Photo) -> some View {
        arranged(photo)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let original {
                    ShareLink(item: original)
                }
                if photo.faces.contains(where: { session.graph[$0.personID] != nil }) {
                    Toggle("Names on the photo", systemImage: "person.text.rectangle", isOn: $showsNames)
                }
                if session.canEdit {
                    Button("Say who is in it", systemImage: "person.crop.circle.badge.questionmark") { isNamingFaces = true }
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                    Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .task(id: photo.originalPath) { original = await exportOriginal(photo) }
        .sheet(isPresented: $isEditing) { PhotoEditor(photo: photo) }
        .sheet(isPresented: $isNamingFaces) { FacesView(photoIDs: [photo.id]) }
        .confirmationDialog(
            "Delete this photo for everyone?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete photo", role: .destructive) {
                Task {
                    if await runner.run({ try await session.delete(photo) }) { dismiss() }
                }
            }
        } message: {
            Text("The original and every copy are removed. This can't be undone.")
        }
        .disabled(runner.isRunning)
    }

    private static var startsNamingFaces: Bool {
        #if DEBUG
        DemoLaunch.current.screen == "faces"
        #else
        false
        #endif
    }

    /// The untouched original, under a readable name, for sharing or saving.
    private func exportOriginal(_ photo: Photo) async -> URL? {
        guard let path = photo.originalPath, let data = try? await images.data(at: path) else { return nil }
        let folder = ImageStore.exports.appending(path: photo.id, directoryHint: .isDirectory)
        let safeName = photo.caption.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: " ")
        let file = folder
            .appending(path: safeName.isEmpty ? "Photo" : String(safeName.prefix(80)))
            .appendingPathExtension((path as NSString).pathExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            return file
        } catch {
            return nil
        }
    }
}

private struct PhotoEditor: View {
    @State var photo: Photo

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @Environment(ImageStore.self) private var images
    /// A phone writes down where it was. That is only used when somebody says so.
    @State private var placeInFile: Place?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Caption", text: $photo.caption)
                    TextField("The story behind it", text: $photo.story, axis: .vertical).lineLimit(3...10)
                }
                Section {
                    Toggle("I know when it was taken", isOn: Binding(
                        get: { photo.takenAt != nil },
                        set: { photo.takenAt = $0 ? photo.date : nil }
                    ))
                    if photo.takenAt != nil {
                        DatePicker(
                            "Taken",
                            selection: Binding(get: { photo.date }, set: { photo.takenAt = $0 }),
                            in: ...Date(),
                            displayedComponents: .date
                        )
                    }
                }
                Section {
                    PlaceRow(title: "Place", place: $photo.place)
                    if let taken = placeInFile, taken != photo.place {
                        Button("Use where the photo was taken", systemImage: "location") { photo.place = taken }
                    }
                } footer: {
                    if let taken = placeInFile, taken != photo.place { Text("The file says \(taken.name).") }
                }
                Section("In this photo") {
                    if session.people.isEmpty {
                        Text("Add people in the Family tab first.").foregroundStyle(.secondary)
                    }
                    ForEach(session.people) { person in
                        let isTagged = photo.personIDs.contains(person.id)
                        Button {
                            if isTagged {
                                photo.untag(person.id)
                            } else {
                                photo.personIDs.append(person.id)
                            }
                        } label: {
                            HStack {
                                PersonRow(person: person)
                                Spacer()
                                if isTagged { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isTagged ? .isSelected : [])
                    }
                }
            }
            .navigationTitle("Edit photo")
            .task {
                guard placeInFile == nil, let path = photo.originalPath, let data = try? await images.data(at: path) else { return }
                placeInFile = await PlaceFinder.place(inPhoto: data)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        Task {
                            if await runner.run({ try await session.backend.update(photo) }) { dismiss() }
                        }
                    }
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
    }
}
