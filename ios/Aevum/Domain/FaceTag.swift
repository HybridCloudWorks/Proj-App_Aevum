import CoreGraphics
import Foundation

/// Where one person's face is in a photo, and who that is.
///
/// Only the place in the picture is kept, as parts of its width and height from
/// the top left. Nothing about what the face looks like is worked out or stored.
struct FaceTag: Hashable, Sendable {
    let personID: Person.ID
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(personID: Person.ID, area: CGRect) {
        self.personID = personID
        let area = area.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        x = area.isNull ? 0 : area.minX
        y = area.isNull ? 0 : area.minY
        width = area.isNull ? 0 : area.width
        height = area.isNull ? 0 : area.height
    }

    var area: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension CGRect {
    /// How much two areas have in common, from 0 to 1.
    func overlap(with other: CGRect) -> Double {
        let shared = intersection(other)
        guard !shared.isNull else { return 0 }
        let both = width * height + other.width * other.height - shared.width * shared.height
        return both > 0 ? shared.width * shared.height / both : 0
    }

    /// A square around a face with some hair and shoulder, inside the picture.
    /// Everything is in pixels here.
    func portraitCrop(in picture: CGSize) -> CGRect {
        let side = min(max(width, height) * 1.9, picture.width, picture.height)
        return CGRect(
            x: min(max(midX - side / 2, 0), picture.width - side),
            y: min(max(midY - side * 0.47, 0), picture.height - side),
            width: side,
            height: side
        )
    }
}

extension Photo {
    /// Says who a face belongs to. A face has one name, and a person one face.
    mutating func name(_ area: CGRect, as personID: Person.ID) {
        if let former = face(at: area), former.personID != personID { untag(former.personID) }
        faces.removeAll { $0.personID == personID }
        faces.append(FaceTag(personID: personID, area: area))
        if !personIDs.contains(personID) { personIDs.append(personID) }
    }

    mutating func untag(_ personID: Person.ID) {
        personIDs.removeAll { $0 == personID }
        faces.removeAll { $0.personID == personID }
    }

    /// The name that somebody gave this face, even when it is found a little to the
    /// side of where it was found before.
    func face(at area: CGRect) -> FaceTag? {
        faces.filter { $0.area.overlap(with: area) > 0.3 }.max { $0.area.overlap(with: area) < $1.area.overlap(with: area) }
    }
}

extension FamilyGraph {
    /// Who a face in this photo most likely is. Goes by who was alive, who else is in
    /// the photo and who is in many photos, and never by what a face looks like.
    func suggestions(for photo: Photo, among photos: [Photo], calendar: Calendar = .current) -> [Person] {
        let year = photo.takenAt.map { calendar.component(.year, from: $0) }
        let present = Set(photo.personIDs)
        var together: [Person.ID: Int] = [:]
        var total: [Person.ID: Int] = [:]
        for other in photos where other.id != photo.id {
            let company = present.intersection(other.personIDs).count
            for id in other.personIDs {
                total[id, default: 0] += 1
                together[id, default: 0] += company
            }
        }
        for id in present {
            guard let person = self[id] else { continue }
            for relative in partners(of: person) + children(of: person) + parents(of: person) {
                together[relative.id, default: 0] += 1
            }
        }
        func wasAlive(_ person: Person) -> Bool {
            guard let year else { return true }
            return (person.birth?.year ?? year) <= year && (person.death?.year ?? year) >= year
        }
        let candidates = people.enumerated().filter { !present.contains($0.element.id) && wasAlive($0.element) }
        return candidates.sorted { left, right in
            let (a, b) = (left.element.id, right.element.id)
            if together[a, default: 0] != together[b, default: 0] { return together[a, default: 0] > together[b, default: 0] }
            if total[a, default: 0] != total[b, default: 0] { return total[a, default: 0] > total[b, default: 0] }
            return left.offset < right.offset
        }.map(\.element)
    }
}
