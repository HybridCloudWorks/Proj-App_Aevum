import Combine
import PhotosUI
import SwiftUI

/// Something in the archive that a screen can open.
enum ArchiveItem: Hashable {
    case person(Person.ID)
    case photo(Photo.ID)
    case map
    case news
}

extension View {
    func opensArchiveItems() -> some View {
        navigationDestination(for: ArchiveItem.self) { item in
            switch item {
            case let .person(id): PersonView(personID: id)
            case let .photo(id): PhotoView(photoID: id)
            case .map: FamilyMapView()
            case .news: NewsView()
            }
        }
    }
}

/// Where the app opens: a memory for today, the family at a glance, and what
/// relatives added last.
struct HomeView: View {
    /// Goes to another tab.
    let open: (ArchiveView.Screen) -> Void

    @Environment(FamilySession.self) private var session
    @Environment(\.horizontalSizeClass) private var width
    @State private var today = Date()
    /// Large text needs a taller picture to stand on.
    @ScaledMetric(relativeTo: .title2) private var textScale = 1.0
    @State private var path = Self.firstPath
    @State private var picked: [PhotosPickerItem] = []
    @State private var isAddingPerson = false
    @State private var isNamingFaces = false
    @State private var isRecording = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let problem = session.problem { ProblemBanner(problem: problem) }
                    AskedForArchiveBanner()
                    ForEach(session.uploads) { UploadRow(upload: $0) }
                    if width == .regular {
                        HStack(alignment: .top, spacing: 20) {
                            memory(height: 420).frame(maxWidth: .infinity)
                            VStack(spacing: 20) {
                                NewsCard()
                                familyCard
                                mapCard
                                facesCard
                                actions
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        memory(height: 300)
                        NewsCard()
                        familyCard
                        mapCard
                        facesCard
                        actions
                    }
                    latest
                }
                .padding()
            }
            .background(Color.canvas)
            .navigationTitle(session.family.name)
            .opensArchiveItems()
        }
        .addsToArchive($picked)
        .sheet(isPresented: $isAddingPerson) { PersonEditor(purpose: .new) }
        .sheet(isPresented: $isRecording) { RecordStoryView() }
        .sheet(isPresented: $isNamingFaces) { FacesView(photoIDs: unnamed.map(\.id)) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = Date()
        }
    }

    private static var firstPath: [ArchiveItem] {
        #if DEBUG
        if DemoLaunch.current.screen == "news" { return [.news] }
        #endif
        return []
    }

    // MARK: A memory

    @ViewBuilder
    private func memory(height: CGFloat) -> some View {
        if let memory = Memory.of(today, in: session.photos) {
            NavigationLink(value: ArchiveItem.photo(memory.photo.id)) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: height * min(max(textScale, 1), 1.6))
                    .overlay { StoredImage(path: memory.photo.screenPath, maximumPixels: 1600) }
                    .overlay(alignment: .bottom) { words(about: memory) }
                    .clipShape(.rect(cornerRadius: 24))
                    .contentShape(.rect(cornerRadius: 24))
                    .highlightsOnHover(cornerRadius: 24)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the photo")
        } else if session.hasLoadedPhotos {
            HomeCard {
                ContentUnavailableView(
                    "The first photo goes here",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text(session.canEdit
                        ? "Each day the archive opens with one of your family's photos."
                        : "Each day the archive opens with a photo your family added.")
                )
            }
        } else if session.problem == nil {
            ProgressView().frame(maxWidth: .infinity).frame(height: height)
        }
    }

    /// White on a dark fade, because a photo is as light or dark as it likes.
    private func words(about memory: Memory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title(of: memory)).font(.subheadline.weight(.medium)).opacity(0.9)
            if !memory.photo.caption.isEmpty {
                Text(memory.photo.caption)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .multilineTextAlignment(.leading)
            }
            if let taken = memory.photo.takenAt {
                Text(taken, format: .dateTime.day().month(.wide).year()).font(.footnote).opacity(0.9)
            }
        }
        .foregroundStyle(.white)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .padding(.top, 60)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
    }

    private func title(of memory: Memory) -> String {
        switch memory.reason {
        case let .thisDay(years): years == 1 ? "On this day last year" : "On this day, \(years) years ago"
        case .thisMonth: "From an earlier \(today.formatted(.dateTime.month(.wide)))"
        case .anyDay: "From the archive"
        }
    }

    // MARK: The family

    @ViewBuilder
    private var familyCard: some View {
        if !session.people.isEmpty {
            Button { open(.tree) } label: {
                HomeCard {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Family tree").font(.system(.title3, design: .serif, weight: .semibold))
                            HStack(spacing: -12) {
                                ForEach(faces) { person in
                                    Portrait(person: person, size: 44)
                                        .background(.background, in: .circle)
                                        .overlay { Circle().strokeBorder(.background, lineWidth: 2) }
                                }
                            }
                            Text(familySummary).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .contentShape(.rect(cornerRadius: 20))
                .highlightsOnHover(cornerRadius: 20)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var mapCard: some View {
        let stops = FamilyMap(session.graph, session.photos).stops
        if !stops.isEmpty {
            NavigationLink(value: ArchiveItem.map) {
                HomeCard {
                    HStack(spacing: 14) {
                        Image(systemName: "map").font(.title2).foregroundStyle(.tint).frame(width: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Family map").font(.system(.title3, design: .serif, weight: .semibold))
                            Text(stops.prefix(3).map(\.name).joined(separator: ", ") + (stops.count > 3 ? " and \(stops.count - 3) more" : ""))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .contentShape(.rect(cornerRadius: 20))
                .highlightsOnHover(cornerRadius: 20)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }

    /// Nobody was named in these yet. Oldest first: fewer people remember those.
    private var unnamed: [Photo] {
        session.photos.filter { photo in !photo.personIDs.contains { session.graph[$0] != nil } }.sorted { $0.date < $1.date }
    }

    @ViewBuilder
    private var facesCard: some View {
        let count = unnamed.count
        if session.canEdit, count > 0 {
            Button { isNamingFaces = true } label: {
                HomeCard {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.badge.questionmark").font(.title2).foregroundStyle(.tint).frame(width: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Who is this?").font(.system(.title3, design: .serif, weight: .semibold))
                            Text(count == 1 ? "1 photo has no names yet" : "\(count) photos have no names yet")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .contentShape(.rect(cornerRadius: 20))
                .highlightsOnHover(cornerRadius: 20)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }

    /// People with a portrait first, because initials say little.
    private var faces: [Person] {
        let pictured = session.people.filter { session.portrait(of: $0) != nil }
        let others = session.people.filter { session.portrait(of: $0) == nil }
        return Array((pictured + others).prefix(5))
    }

    private var familySummary: String {
        let people = session.people.count
        let generations = session.layout.rows
        var text = people == 1 ? "1 person" : "\(people) people"
        if generations > 1 { text += " in \(generations) generations" }
        if let first = session.people.compactMap({ $0.birth?.year }).min() { text += ", since \(String(first))" }
        return text
    }

    // MARK: What to do next

    @ViewBuilder
    private var actions: some View {
        if session.canEdit {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                AddPhotosButton(picked: $picked).labelStyle(HomeActionStyle())
                Button { isAddingPerson = true } label: { Label("Add a person", systemImage: "person.badge.plus") }
                    .labelStyle(HomeActionStyle())
                Button { isRecording = true } label: { Label("Record a story", systemImage: "mic") }
                    .labelStyle(HomeActionStyle())
                if session.isOwner {
                    Button { open(.sharing) } label: { Label("Invite a relative", systemImage: "envelope") }
                        .labelStyle(HomeActionStyle())
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: What came last

    @ViewBuilder
    private var latest: some View {
        let photos = session.photos.sorted { $0.addedAt > $1.addedAt }.prefix(12)
        if photos.count > 1 {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Added lately").font(.system(.title3, design: .serif, weight: .semibold))
                    Spacer()
                    Button("See all") { open(.photos) }
                }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(photos) { photo in
                            NavigationLink(value: ArchiveItem.photo(photo.id)) { LatestPhoto(photo: photo) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }
}

private struct LatestPhoto: View {
    let photo: Photo

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StoredImage(path: photo.gridPath, maximumPixels: 500)
                .frame(width: 150, height: 150)
                .clipShape(.rect(cornerRadius: 16))
                .highlightsOnHover(cornerRadius: 16)
            Text(photo.caption.isEmpty ? "Photo" : photo.caption)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let taken = photo.takenAt {
                Text(taken, format: .dateTime.year()).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 150, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A rounded panel in the system's own colors, light or dark.
struct HomeCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.card, in: .rect(cornerRadius: 20))
    }
}

private struct HomeActionStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            configuration.icon.font(.title3).foregroundStyle(.tint)
            configuration.title.font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(.card, in: .rect(cornerRadius: 20))
        .contentShape(.rect(cornerRadius: 20))
        .highlightsOnHover(cornerRadius: 20)
    }
}
