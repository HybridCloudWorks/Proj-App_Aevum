import PhotosUI
import SwiftUI

struct PhotosView: View {
    @Environment(FamilySession.self) private var session
    @State private var picked: [PhotosPickerItem] = []
    @State private var unreadable = 0
    @State private var route = Self.firstRoute

    private struct Month: Identifiable {
        let id: Date
        var photos: [Photo]
    }

    private var months: [Month] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: session.photos) { photo in
            calendar.dateInterval(of: .month, for: photo.date)?.start ?? photo.date
        }
        return groups.map { Month(id: $0, photos: $1.sorted { $0.date > $1.date }) }.sorted { $0.id > $1.id }
    }

    var body: some View {
        NavigationStack(path: $route) {
            ScrollView {
                if let problem = session.problem { ProblemBanner(problem: problem) }
                ForEach(session.uploads) { UploadRow(upload: $0) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 2)], spacing: 2, pinnedViews: .sectionHeaders) {
                    ForEach(months) { month in
                        Section {
                            ForEach(month.photos) { photo in
                                NavigationLink(value: photo.id) { PhotoTile(photo: photo) }
                                    .buttonStyle(.plain)
                            }
                        } header: {
                            Text(month.id, format: .dateTime.month(.wide).year())
                                .font(.system(.headline, design: .serif))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                                .padding(.vertical, 8)
                                .background(.background)
                        }
                    }
                }
            }
            .overlay {
                if session.hasLoadedPhotos, session.photos.isEmpty, session.uploads.isEmpty {
                    ContentUnavailableView(
                        "No photos yet",
                        systemImage: "photo.on.rectangle.angled",
                        description: Text(session.canEdit
                            ? "Add the first one. The original file is kept exactly as it is."
                            : "Photos your family adds will show here.")
                    )
                } else if !session.hasLoadedPhotos, session.problem == nil {
                    ProgressView()
                }
            }
            .navigationTitle(session.family.name)
            .navigationDestination(for: String.self) { PhotoView(photoID: $0) }
            .toolbar {
                if session.canEdit {
                    PhotosPicker(
                        selection: $picked,
                        maxSelectionCount: 30,
                        matching: .images,
                        preferredItemEncoding: .current
                    ) {
                        Label("Add photos", systemImage: "plus")
                    }
                }
            }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await add(items) }
        }
        .alert("\(unreadable) of those couldn't be added", isPresented: Binding(
            get: { unreadable > 0 }, set: { if !$0 { unreadable = 0 } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("They couldn't be read as photos.")
        }
    }

    private static var firstRoute: [Photo.ID] {
        #if DEBUG
        if DemoLaunch.current.screen == "photo" { return ["photo-5"] }
        #endif
        return []
    }

    /// One at a time, so thirty full-size photos never sit in memory together.
    private func add(_ items: [PhotosPickerItem]) async {
        var failed = 0
        for item in items {
            guard
                let data = try? await item.loadTransferable(type: Data.self),
                let image = try? await Task.detached(operation: { try PreparedImage(data: data) }).value
            else {
                failed += 1
                continue
            }
            await session.upload(image)
        }
        unreadable = failed
    }
}

private struct PhotoTile: View {
    let photo: Photo

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { StoredImage(path: photo.gridPath, maximumPixels: 400) }
            .clipped()
            .contentShape(.rect)
            .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
            .accessibilityValue(Text(photo.date, format: .dateTime.day().month().year()))
            .accessibilityAddTraits(.isImage)
    }
}

private struct UploadRow: View {
    let upload: FamilySession.Upload
    @Environment(FamilySession.self) private var session

    var body: some View {
        HStack(spacing: 12) {
            if let failure = upload.failure {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                Text(failure.localizedDescription).font(.subheadline)
                Spacer()
                Button("Try again") { Task { await session.retry(upload) } }
                Button("Remove", systemImage: "xmark") { session.discard(upload) }.labelStyle(.iconOnly)
            } else {
                ProgressView()
                Text("Adding a photo").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }
}

struct ProblemBanner: View {
    let problem: AevumError
    @Environment(FamilySession.self) private var session

    var body: some View {
        HStack {
            Label(problem.localizedDescription, systemImage: "wifi.exclamationmark").font(.subheadline)
            Spacer()
            Button("Try again") { session.start() }
        }
        .padding()
        .background(.orange.opacity(0.15), in: .rect(cornerRadius: 12))
        .padding(.horizontal)
    }
}
