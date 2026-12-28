import Foundation

/// Somewhere in the family's history. The name is what the family calls it, and
/// a village that no map knows any more is fine without a point on one.
struct Place: Hashable, Sendable {
    var name: String
    var latitude: Double?
    var longitude: Double?

    /// Only as a pair, and only on this planet.
    var point: (latitude: Double, longitude: Double)? {
        guard
            let latitude, let longitude,
            (-90...90).contains(latitude), (-180...180).contains(longitude)
        else { return nil }
        return (latitude, longitude)
    }

    /// "Whitby" out of "Whitby, North Yorkshire, England".
    var shortName: String {
        name.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? name
    }
}

/// Something that happened in somebody's life, besides birth and death.
struct LifeEvent: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var date: PartialDate?
    var place: Place?

    init(id: String = UUID().uuidString.lowercased(), title: String = "", date: PartialDate? = nil, place: Place? = nil) {
        self.id = id
        self.title = title
        self.date = date
        self.place = place
    }
}

/// One line in somebody's life, in the order it happened.
struct LifeMoment: Identifiable, Hashable {
    enum Kind: Hashable {
        case birth
        case event(LifeEvent.ID)
        case child(Person.ID)
        case death
    }

    let kind: Kind
    let title: String
    var date: PartialDate?
    var place: Place?

    var id: Kind { kind }
}

extension FamilyGraph {
    /// Birth first and death last. What has no date comes after what has one,
    /// because nobody can say where it belongs.
    func life(of person: Person) -> [LifeMoment] {
        var moments = person.events.map {
            LifeMoment(kind: .event($0.id), title: $0.title, date: $0.date, place: $0.place)
        }
        moments += children(of: person).compactMap { child in
            child.birth.map { LifeMoment(kind: .child(child.id), title: "\(child.name) was born", date: $0, place: child.birthPlace) }
        }
        let dated = moments.enumerated().filter { $0.element.date != nil }.sorted {
            ($0.element.date!, $0.offset) < ($1.element.date!, $1.offset)
        }.map(\.element)
        var life = dated + moments.filter { $0.date == nil }
        if person.birth != nil || person.birthPlace != nil {
            life.insert(LifeMoment(kind: .birth, title: "Born", date: person.birth, place: person.birthPlace), at: 0)
        }
        if person.hasDied, person.death != nil || person.deathPlace != nil {
            life.append(LifeMoment(kind: .death, title: "Died", date: person.death, place: person.deathPlace))
        }
        return life
    }
}

/// Everything in the archive that happened somewhere, gathered by place.
struct FamilyMap {
    enum Item: Hashable {
        case birth(Person.ID)
        case event(Person.ID, LifeEvent.ID)
        case death(Person.ID)
        case photo(Photo.ID)
    }

    /// Things within a kilometer or so of each other share one pin.
    struct Stop: Identifiable, Hashable {
        let id: String
        let name: String
        let latitude: Double
        let longitude: Double
        var items: [Item]
    }

    private(set) var stops: [Stop] = []

    /// With a person, only their own life and the photos they are in.
    init(_ graph: FamilyGraph, _ photos: [Photo], of personID: Person.ID? = nil) {
        for person in graph.people where personID == nil || person.id == personID {
            add(.birth(person.id), at: person.birthPlace)
            for event in person.events { add(.event(person.id, event.id), at: event.place) }
            if person.hasDied { add(.death(person.id), at: person.deathPlace) }
        }
        for photo in photos where personID.map({ photo.personIDs.contains($0) }) ?? true {
            add(.photo(photo.id), at: photo.place)
        }
    }

    private mutating func add(_ item: Item, at place: Place?) {
        guard let place, let point = place.point else { return }
        let id = String(format: "%.2f %.2f", locale: Locale(identifier: "en_US_POSIX"), point.latitude, point.longitude)
        if let index = stops.firstIndex(where: { $0.id == id }) {
            stops[index].items.append(item)
        } else {
            stops.append(Stop(
                id: id, name: place.shortName, latitude: point.latitude, longitude: point.longitude, items: [item]
            ))
        }
    }

    /// The middle of all the pins and how far they lie apart, in degrees.
    var extent: (latitude: Double, longitude: Double, height: Double, width: Double)? {
        guard
            let south = stops.map(\.latitude).min(), let north = stops.map(\.latitude).max(),
            let west = stops.map(\.longitude).min(), let east = stops.map(\.longitude).max()
        else { return nil }
        return ((south + north) / 2, (west + east) / 2, north - south, east - west)
    }
}
