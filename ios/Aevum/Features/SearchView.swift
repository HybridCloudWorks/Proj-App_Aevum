import SwiftUI

/// One search across people, stories and photos.
struct SearchView: View {
    private enum Scope: String, CaseIterable, Identifiable {
        case everything = "All"
        case people = "People"
        case photos = "Photos"
        case records = "Records"
        var id: String { rawValue }
    }

    @Environment(FamilySession.self) private var session
    @State private var text = Self.firstText
    @State private var scope = Scope.everything
    @State private var decade: ArchiveSearch.Decade?

    var body: some View {
        let search = ArchiveSearch(text, in: decade)
        let found = search.results(in: session.graph, session.photos, session.records, session.stories)
        let people = [.everything, .people].contains(scope) ? found.people : []
        let photos = [.everything, .photos].contains(scope) ? found.photos : []
        let records = [.everything, .records].contains(scope) ? found.records : []
        let stories = scope == .everything ? found.stories : []

        NavigationStack {
            List {
                if let decade {
                    Section {
                        Button {
                            self.decade = nil
                        } label: {
                            HStack {
                                Label(decade.title, systemImage: "calendar")
                                Spacer()
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityLabel("Only the \(decade.title). Show every year")
                    }
                }
                if search.isBlank {
                    decades
                }
                if !people.isEmpty {
                    Section("People") {
                        ForEach(people) { person in
                            NavigationLink(value: ArchiveItem.person(person.id)) { PersonRow(person: person) }
                        }
                    }
                }
                if !photos.isEmpty {
                    Section("Photos") {
                        ForEach(photos) { photo in
                            NavigationLink(value: ArchiveItem.photo(photo.id)) { PhotoRow(photo: photo) }
                        }
                    }
                }
                if !records.isEmpty {
                    Section("Records") {
                        ForEach(records) { record in
                            NavigationLink { RecordView(recordID: record.id) } label: { RecordRow(record: record) }
                        }
                    }
                }
                if !stories.isEmpty {
                    Section("Voice stories") { ForEach(stories) { StoryRow(story: $0) } }
                }
            }
            .overlay {
                if !search.isBlank, people.isEmpty, photos.isEmpty, records.isEmpty, stories.isEmpty {
                    if text.isEmpty {
                        ContentUnavailableView("Nothing from those years", systemImage: "calendar")
                    } else {
                        ContentUnavailableView.search(text: text)
                    }
                }
            }
            .navigationTitle("Search")
            .opensArchiveItems()
            .searchable(text: $text, prompt: "Names, stories, places, years")
            .searchScopes($scope) {
                ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
            }
        }
    }

    @ViewBuilder
    private var decades: some View {
        let decades = ArchiveSearch.decades(in: session.graph, session.items)
        if decades.isEmpty {
            Text("Once there are people and photos here, you can look through them by name, story or year.")
                .foregroundStyle(.secondary)
        } else {
            Section("Look through the years") {
                ForEach(decades) { decade in
                    Button {
                        self.decade = decade
                    } label: {
                        HStack {
                            Text(decade.title)
                            Spacer()
                            Text(summary(of: decade)).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func summary(of decade: ArchiveSearch.Decade) -> String {
        let found = ArchiveSearch("", in: decade).results(in: session.graph, session.photos, session.records)
        return [
            found.photos.isEmpty ? nil : found.photos.count == 1 ? "1 photo" : "\(found.photos.count) photos",
            found.people.isEmpty ? nil : found.people.count == 1 ? "1 person" : "\(found.people.count) people",
            found.records.isEmpty ? nil : found.records.count == 1 ? "1 record" : "\(found.records.count) records",
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private static var firstText: String {
        #if DEBUG
        if DemoLaunch.current.screen == "search" { return "Elena" }
        #endif
        return ""
    }
}

struct PhotoRow: View {
    let photo: Photo

    var body: some View {
        HStack(spacing: 12) {
            StoredImage(path: photo.gridPath, maximumPixels: 200)
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(photo.caption.isEmpty ? "Photo" : photo.caption)
                if let taken = photo.takenAt {
                    Text(taken, format: .dateTime.day().month(.wide).year()).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
