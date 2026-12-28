import MapKit
import SwiftUI

/// One line of somebody's life: the year, what happened and where.
struct MomentRow: View {
    let moment: LifeMoment

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(moment.date.map { String($0.year) } ?? "")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(moment.title)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    /// The full date only when it says more than the year does.
    private var detail: String? {
        let day = moment.date?.month == nil ? nil : moment.date?.displayText
        let parts = [day, moment.place?.name].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

struct EventEditor: View {
    let personID: Person.ID
    @State var event: LifeEvent

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var date: DateEntry

    private static let suggestions = ["Got married", "Moved", "Started school", "Started work", "Retired"]

    init(personID: Person.ID, event: LifeEvent) {
        self.personID = personID
        _event = State(initialValue: event)
        _date = State(initialValue: DateEntry(event.date))
    }

    private var person: Person? { session.graph[personID] }
    private var isNew: Bool { person?.events.contains { $0.id == event.id } != true }
    private var title: String { event.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What happened?", text: $event.title, axis: .vertical).lineLimit(1...3)
                    if title.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(Self.suggestions, id: \.self) { suggestion in
                                    Button(suggestion) { event.title = suggestion }.buttonStyle(.bordered)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                }
                Section {
                    DateEntryRow(title: "When", entry: $date)
                    PlaceRow(title: "Where", place: $event.place)
                } footer: {
                    Text(date.isValid ? "Only the year is fine. Leave it empty when nobody knows." : "That isn't a real date.")
                        .foregroundStyle(date.isValid ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }
                if !isNew {
                    Section {
                        Button("Delete this event", role: .destructive) { Task { await finish { $0 = nil } } }
                    }
                }
            }
            .navigationTitle(isNew ? "New event" : "Edit event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        var edited = event
                        edited.title = String(title.prefix(200))
                        edited.date = date.date
                        Task { [edited] in await finish { $0 = edited } }
                    }
                    .disabled(title.isEmpty || !date.isValid)
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
    }

    /// Changes this one event on the person as they are now, whatever a relative
    /// did to their other events in the meantime.
    private func finish(_ change: (inout LifeEvent?) -> Void) async {
        var edited: LifeEvent? = event
        change(&edited)
        let done = await runner.run {
            guard var person else { throw AevumError.unavailable }
            if let index = person.events.firstIndex(where: { $0.id == event.id }) {
                if let edited { person.events[index] = edited } else { person.events.remove(at: index) }
            } else if let edited {
                person.events.append(edited)
            }
            try await session.save(person)
        }
        if done { dismiss() }
    }
}

/// Where the family was born, lived and took photos. For one person, their life.
struct FamilyMapView: View {
    var personID: Person.ID?

    @Environment(FamilySession.self) private var session
    @State private var chosen: FamilyMap.Stop.ID?

    private var map: FamilyMap { FamilyMap(session.graph, session.photos, of: personID) }

    var body: some View {
        let map = self.map
        Group {
            if map.stops.isEmpty {
                ContentUnavailableView(
                    "No places yet",
                    systemImage: "map",
                    description: Text("Add where people were born, where they moved and where photos were taken. Each place gets a pin here.")
                )
            } else {
                Map(initialPosition: position(of: map), selection: $chosen) {
                    ForEach(map.stops) { stop in
                        Marker(stop.name, monogram: Text(String(stop.items.count)), coordinate: stop.coordinate)
                            .tag(stop.id)
                    }
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .sheet(item: Binding(
                    get: { map.stops.first { $0.id == chosen } },
                    set: { chosen = $0?.id }
                )) { stop in
                    StopView(stop: stop).presentationDetents([.medium, .large])
                }
            }
        }
        .navigationTitle(personID.flatMap { session.graph[$0]?.name } ?? "Family map")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// All the pins with some air around them, and never closer than a region.
    private func position(of map: FamilyMap) -> MapCameraPosition {
        guard let extent = map.extent else { return .automatic }
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: extent.latitude, longitude: extent.longitude),
            span: MKCoordinateSpan(
                latitudeDelta: min(max(extent.height * 1.5, 1), 170), longitudeDelta: min(max(extent.width * 1.5, 1), 350)
            )
        ))
    }
}

private extension FamilyMap.Stop {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// What happened at one place.
private struct StopView: View {
    let stop: FamilyMap.Stop

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(stop.items, id: \.self) { item in
                switch item {
                case let .birth(id): row(id, "Born here") { $0.birth }
                case let .death(id): row(id, "Died here") { $0.death }
                case let .event(id, eventID):
                    let event = session.graph[id]?.events.first { $0.id == eventID }
                    row(id, event?.title ?? "") { _ in event?.date }
                case let .photo(id):
                    if let photo = session.photos.first(where: { $0.id == id }) {
                        NavigationLink(value: ArchiveItem.photo(id)) { PhotoRow(photo: photo) }
                    }
                }
            }
            .navigationTitle(stop.name)
            .navigationBarTitleDisplayMode(.inline)
            .opensArchiveItems()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }

    @ViewBuilder
    private func row(_ id: Person.ID, _ what: String, when: (Person) -> PartialDate?) -> some View {
        if let person = session.graph[id] {
            NavigationLink(value: ArchiveItem.person(id)) {
                HStack(spacing: 12) {
                    Portrait(person: person, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.name)
                        Text([what, when(person)?.displayText].compactMap { $0 }.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
