import SwiftUI
import Vision

/// Finds faces on the device. It says where a face is and never whose, and
/// nothing is sent anywhere.
enum FaceFinder {
    static func faces(in image: CGImage) async -> [CGRect] {
        #if os(visionOS) && targetEnvironment(simulator)
        // The Vision Pro simulator (27.2) lacks a file of Apple's face model and crashes
        // inside it, so here somebody marks each face by hand.
        return []
        #else
        guard let found = try? await DetectFaceRectanglesRequest().perform(on: image) else { return [] }
        // Vision counts from the bottom and screens count from the top.
        return found.map(\.boundingBox.cgRect).map {
            CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height)
        }
        .sorted { $0.minX < $1.minX }
        #endif
    }
}

/// Goes through photos one by one and asks who each face is.
struct FacesView: View {
    /// Kept as it was at the start: naming a photo takes it off the list it came from.
    @State var photoIDs: [Photo.ID]

    @Environment(FamilySession.self) private var session
    @Environment(ImageStore.self) private var images
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var position = 0
    @State private var picture: UIImage?
    @State private var couldNotLoad = false
    @State private var found: [CGRect] = []
    @State private var isLooking = true
    @State private var asked: Face?

    private struct Face: Identifiable {
        let area: CGRect
        var id: String { "\(area)" }
    }

    private var photo: Photo? {
        guard photoIDs.indices.contains(position) else { return nil }
        return session.photos.first { $0.id == photoIDs[position] }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let photo {
                    content(photo)
                } else {
                    ContentUnavailableView("This photo was removed", systemImage: "photo")
                }
            }
            .navigationTitle(photoIDs.count > 1 ? "Photo \(position + 1) of \(photoIDs.count)" : "Who is this?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", systemImage: "xmark") { dismiss() } }
                if position + 1 < photoIDs.count {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Next photo", systemImage: "chevron.forward") { position += 1 }
                    }
                }
            }
        }
        .task(id: position) { await load() }
        .errorAlert(runner)
    }

    private func content(_ photo: Photo) -> some View {
        VStack(spacing: 16) {
            if let picture {
                Image(uiImage: picture)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .overlay { marks(on: photo) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
            } else if couldNotLoad {
                ContentUnavailableView("The photo didn't open", systemImage: "photo.badge.exclamationmark")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(hint(for: photo))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Spacer(minLength: 0)
        }
        .padding(.vertical)
        .disabled(runner.isRunning)
        .sheet(item: $asked) { face in
            PersonPicker(photo: photo, named: photo.face(at: face.area)?.personID) { choice in
                Task { await answer(choice, for: face.area) }
            }
        }
    }

    private func hint(for photo: Photo) -> String {
        if isLooking { return "Looking for faces on this device." }
        if areas(in: photo).isEmpty { return "No face was found. Tap one yourself to say who it is." }
        return "Tap a face to say who it is. Tap anywhere else to mark a face that was missed."
    }

    /// Faces the device found, and those that somebody marked by hand.
    private func areas(in photo: Photo) -> [CGRect] {
        let known = photo.faces.filter { session.graph[$0.personID] != nil }.map(\.area)
        return known + found.filter { area in !known.contains { $0.overlap(with: area) > 0.3 } }
    }

    private func marks(on photo: Photo) -> some View {
        GeometryReader { frame in
            Color.clear
                .contentShape(.rect)
                .onTapGesture { point in
                    guard !isLooking, frame.size.width > 0, frame.size.height > 0 else { return }
                    let side = min(frame.size.width, frame.size.height) * 0.16
                    asked = Face(area: CGRect(
                        x: (point.x - side / 2) / frame.size.width, y: (point.y - side / 2) / frame.size.height,
                        width: side / frame.size.width, height: side / frame.size.height
                    ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)))
                }
            ForEach(areas(in: photo).map(Face.init(area:))) { face in
                let name = photo.face(at: face.area).flatMap { session.graph[$0.personID]?.name }
                Button { asked = face } label: { FaceMark(name: name) }
                    .buttonStyle(.plain)
                    .frame(width: face.area.width * frame.size.width, height: face.area.height * frame.size.height)
                    .position(x: face.area.midX * frame.size.width, y: face.area.midY * frame.size.height)
                    .accessibilityLabel(name ?? "A face without a name")
                    .accessibilityHint("Says who this is")
            }
        }
    }

    private func load() async {
        picture = nil
        found = []
        couldNotLoad = false
        isLooking = true
        guard let path = photo?.screenPath, let image = try? await images.image(at: path, maximumPixels: 2000) else {
            couldNotLoad = !Task.isCancelled
            isLooking = false
            return
        }
        picture = image
        if let pixels = image.cgImage {
            let faces = await FaceFinder.faces(in: pixels)
            guard !Task.isCancelled else { return }
            found = faces
        }
        isLooking = false
    }

    private func answer(_ choice: PersonPicker.Choice, for area: CGRect) async {
        guard var photo else { return }
        switch choice {
        case let .person(person):
            photo.name(area, as: person.id)
        case let .somebodyNew(name):
            let person = Person(name: name)
            guard await runner.run({ try await session.save(person) }) else { return }
            photo.name(area, as: person.id)
        case .nobody:
            guard let former = photo.face(at: area) else { return }
            photo.untag(former.personID)
        }
        await runner.run { try await session.backend.update(photo) }
    }
}

/// A box around a face, with the name under it once somebody gave one.
struct FaceMark: View {
    let name: String?

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(.white, lineWidth: 2.5)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .overlay(alignment: .bottom) {
                Text(name ?? "Who?")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: .capsule)
                    .alignmentGuide(.bottom) { $0[VerticalAlignment.center] }
            }
            .contentShape(.rect)
    }
}

/// Everybody in the tree, the likely ones first.
private struct PersonPicker: View {
    enum Choice {
        case person(Person)
        case somebodyNew(String)
        case nobody
    }

    let photo: Photo
    let named: Person.ID?
    let choose: (Choice) -> Void

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let likely = session.graph.suggestions(for: photo, among: session.photos)
        let shown = typed.isEmpty ? likely : session.people.filter { $0.name.localizedStandardContains(typed) }
        NavigationStack {
            List {
                if let named, let person = session.graph[named] {
                    Section {
                        Button("This isn't \(person.name)", role: .destructive) { finish(.nobody) }
                    }
                }
                if !typed.isEmpty {
                    Section {
                        Button("Add \(typed) to the family", systemImage: "person.badge.plus") { finish(.somebodyNew(typed)) }
                    }
                }
                if !shown.isEmpty {
                    Section {
                        ForEach(shown) { person in
                            Button { finish(.person(person)) } label: { PersonRow(person: person).contentShape(.rect) }
                                .buttonStyle(.plain)
                        }
                    } header: {
                        Text(typed.isEmpty ? "People" : "Found")
                    } footer: {
                        if typed.isEmpty, photo.takenAt != nil {
                            Text("Only people who were alive when this was taken. Search to find anybody else.")
                        }
                    }
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name")
            .navigationTitle("Who is this?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func finish(_ choice: Choice) {
        choose(choice)
        dismiss()
    }
}
