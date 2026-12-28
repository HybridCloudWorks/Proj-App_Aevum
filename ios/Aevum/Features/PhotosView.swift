import PhotosUI
import SwiftUI

struct PhotosView: View {
    /// What happened to the photos somebody picked, when not all of them were added.
    private struct Shortfall {
        var unreadable = 0
        var withoutRoom = 0
    }

    @Environment(FamilySession.self) private var session
    @Environment(Purchases.self) private var purchases
    @State private var picked: [PhotosPickerItem] = []
    @State private var shortfall: Shortfall?
    @State private var isChoosingPlan = false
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
        .alert(
            title(of: shortfall),
            isPresented: Binding(get: { shortfall != nil }, set: { if !$0 { shortfall = nil } }),
            presenting: shortfall
        ) { shortfall in
            if shortfall.withoutRoom > 0, canGetPlan {
                Button("See the family plan") { isChoosingPlan = true }
            }
            Button("OK", role: .cancel) {}
        } message: { shortfall in
            Text(message(about: shortfall))
        }
        .sheet(isPresented: $isChoosingPlan) {
            Task { await purchases.refresh() }
        } content: {
            PlanView()
        }
    }

    private var canGetPlan: Bool { purchases.isOffered && session.plan?.isActive() != true }

    private func title(of shortfall: Shortfall?) -> String {
        guard let shortfall else { return "" }
        return shortfall.withoutRoom > 0
            ? "The archive is full"
            : "\(shortfall.unreadable) of those couldn't be added"
    }

    private func message(about shortfall: Shortfall) -> String {
        guard shortfall.withoutRoom > 0 else { return "They couldn't be read as photos." }
        let room = StorageAllowance.text(session.allowance)
        let plan = StorageAllowance.text(StorageAllowance.withPlan)
        return "It has room for \(room), and \(shortfall.withoutRoom) of the photos you picked didn't fit. "
            + (canGetPlan
                ? "The family plan makes room for \(plan). You can also delete photos you don't need."
                : "Delete photos you don't need to make room.")
    }

    private static var firstRoute: [Photo.ID] {
        #if DEBUG
        if DemoLaunch.current.screen == "photo" { return ["photo-5"] }
        #endif
        return []
    }

    /// One at a time, so thirty full-size photos never sit in memory together.
    private func add(_ items: [PhotosPickerItem]) async {
        var result = Shortfall()
        for (index, item) in items.enumerated() {
            guard
                let data = try? await item.loadTransferable(type: Data.self),
                let image = try? await Task.detached(operation: { try PreparedImage(data: data) }).value
            else {
                result.unreadable += 1
                continue
            }
            guard session.hasRoom(for: image) else {
                result.withoutRoom = items.count - index
                break
            }
            await session.upload(image)
        }
        if result.unreadable + result.withoutRoom > 0 { shortfall = result }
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
