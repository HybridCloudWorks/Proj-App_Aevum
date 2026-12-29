import PhotosUI
import SwiftUI

struct PhotosView: View {
    @Environment(FamilySession.self) private var session
    @State private var picked: [PhotosPickerItem] = []
    @State private var route = Self.firstRoute
    @State private var isShowingRecords = Self.startsOnRecord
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
            .navigationTitle("Photos")
            .navigationDestination(for: String.self) { PhotoView(photoID: $0) }
            .navigationDestination(isPresented: $isShowingRecords) {
                #if DEBUG
                if Self.startsOnRecord { RecordView(recordID: "letter") } else { RecordsView() }
                #else
                RecordsView()
                #endif
            }
            .toolbar {
                Button("Records", systemImage: "doc.text") { isShowingRecords = true }
                if session.canEdit {
                    AddPhotosButton(picked: $picked)
                }
            }
        }
        .addsToArchive($picked)
    }

    private static var startsOnRecord: Bool {
        #if DEBUG
        DemoLaunch.current.screen == "records"
        #else
        false
        #endif
    }

    private static var firstRoute: [Photo.ID] {
        #if DEBUG
        if ["photo", "faces", "repair"].contains(DemoLaunch.current.screen) { return ["photo-5"] }
        #endif
        return []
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
            .overlay(alignment: .bottomTrailing) {
                if photo.isHidden { Image(systemName: "eye.slash.fill").font(.caption).foregroundStyle(.white).shadow(radius: 2).padding(6) }
            }
            .clipped()
            .contentShape(.rect)
            .highlightsOnHover(cornerRadius: 0)
            .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
            .accessibilityValue(Text(photo.date, format: .dateTime.day().month().year()))
            .accessibilityAddTraits(.isImage)
    }
}

struct UploadRow: View {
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
                Text(upload.draft.sound != nil ? "Adding a story" : upload.draft.record != nil ? "Adding a page" : "Adding a photo").font(.subheadline).foregroundStyle(.secondary)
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
