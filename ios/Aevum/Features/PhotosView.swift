import PhotosUI
import SwiftUI

struct PhotosView: View {
    @Environment(FamilySession.self) private var session
    @State private var picked: [PhotosPickerItem] = []
    @State private var unreadable = 0
    @State private var route = Self.firstRoute
    @State private var columns = 3
    @Environment(\.horizontalSizeClass) private var width

    /// A year stays in view while its photos scroll under it. On Vision Pro's
    /// glass that would take a dark band across the window, so there it scrolls.
    #if os(visionOS)
    private static let pinned: PinnedScrollableViews = []
    #else
    private static let pinned: PinnedScrollableViews = .sectionHeaders
    #endif

    private struct Year: Identifiable {
        let id: Int
        var photos: [Photo]
    }

    /// By year, because a family's old photos are few and far between.
    private var years: [Year] {
        let groups = Dictionary(grouping: session.photos) { Calendar.current.component(.year, from: $0.date) }
        return groups.map { Year(id: $0, photos: $1.sorted { $0.date > $1.date }) }.sorted { $0.id > $1.id }
    }

    var body: some View {
        NavigationStack(path: $route) {
            ScrollView {
                if let problem = session.problem { ProblemBanner(problem: problem) }
                ForEach(session.uploads) { UploadRow(upload: $0) }
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns),
                    spacing: 2,
                    pinnedViews: Self.pinned
                ) {
                    ForEach(years) { year in
                        Section {
                            ForEach(year.photos) { photo in
                                NavigationLink(value: photo.id) { PhotoTile(photo: photo) }
                                    .buttonStyle(.plain)
                            }
                        } header: {
                            Text(String(year.id))
                                .font(.system(.headline, design: .serif))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                                .padding(.vertical, 8)
                                .background(Self.pinned.isEmpty ? AnyShapeStyle(.clear) : AnyShapeStyle(.background))
                        }
                    }
                }
            }
            .onGeometryChange(for: Int.self) { proxy in
                PhotoGrid.columns(width: proxy.size.width, isRegular: width == .regular)
            } action: { columns = $0 }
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

enum PhotoGrid {
    /// As many as fit at a comfortable size. Where there is room for a wide
    /// layout the number is even, so the fold of an iPhone Duo falls between two
    /// photos and never across one.
    static func columns(width: CGFloat, isRegular: Bool) -> Int {
        let fitting = max(3, Int(width / 125))
        return isRegular && !fitting.isMultiple(of: 2) ? fitting - 1 : fitting
    }
}

private struct PhotoTile: View {
    let photo: Photo

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { StoredImage(path: photo.gridPath, maximumPixels: 600) }
            .clipped()
            .contentShape(.rect)
            .highlightsOnHover(cornerRadius: 0)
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
