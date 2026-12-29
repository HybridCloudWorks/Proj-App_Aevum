import Foundation

/// The people of one family and how they are related.
///
/// Only two links are stored: a person's parents, and who they are or were
/// partnered with. Everything else (children, siblings) is worked out from those.
struct FamilyGraph {
    enum Relation: String, CaseIterable, Identifiable {
        case parent, partner, child, sibling
        var id: String { rawValue }
    }

    let people: [Person]
    private let byID: [String: Person]
    private let childIDs: [String: [String]]

    init(_ people: [Person]) {
        let ordered = people.sorted(by: Person.inFamilyOrder)
        self.people = ordered
        byID = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var children: [String: [String]] = [:]
        for person in ordered {
            for parent in Set(person.parentIDs) where parent != person.id {
                children[parent, default: []].append(person.id)
            }
        }
        childIDs = children
    }

    subscript(id: String) -> Person? { byID[id] }

    func parents(of person: Person) -> [Person] { resolve(person.parentIDs, excluding: person.id) }
    func partners(of person: Person) -> [Person] { resolve(person.spouseIDs, excluding: person.id) }
    func children(of person: Person) -> [Person] { resolve(childIDs[person.id] ?? [], excluding: person.id) }

    func siblings(of person: Person) -> [Person] {
        let ids = person.parentIDs.flatMap { childIDs[$0] ?? [] }
        return resolve(ids, excluding: person.id)
    }

    /// Links to people who were removed are skipped, never shown as gaps.
    private func resolve(_ ids: [String], excluding own: String) -> [Person] {
        Set(ids).subtracting([own]).compactMap { byID[$0] }.sorted(by: Person.inFamilyOrder)
    }

    func descendantIDs(of id: String) -> Set<String> {
        var found: Set<String> = []
        var queue = childIDs[id] ?? []
        while let next = queue.popLast() {
            guard found.insert(next).inserted else { continue }
            queue += childIDs[next] ?? []
        }
        return found
    }

    /// Who may still be linked to this person that way, without anybody
    /// ending up as their own ancestor.
    func candidates(for relation: Relation, of person: Person) -> [Person] {
        let descendants = descendantIDs(of: person.id)
        return people.filter { other in
            guard other.id != person.id else { return false }
            switch relation {
            case .parent:
                return !person.parentIDs.contains(other.id) && !descendants.contains(other.id)
            case .child:
                return !other.parentIDs.contains(person.id) && !descendantIDs(of: other.id).contains(person.id)
            case .partner:
                return !person.spouseIDs.contains(other.id)
            case .sibling:
                return !person.parentIDs.isEmpty
                    && Set(other.parentIDs).isDisjoint(with: person.parentIDs)
                    && !person.parentIDs.contains(other.id)
                    && person.parentIDs.allSatisfy { !descendantIDs(of: other.id).contains($0) }
            }
        }
    }

    /// Links `relative` to `person` and returns everybody whose record changed.
    ///
    /// A new child also gets the person's partner as a parent when there is
    /// exactly one, and a sibling gets the same parents. Both can be undone.
    func linking(_ relative: Person, as relation: Relation, of person: Person) -> [Person] {
        var person = person
        var relative = relative
        switch relation {
        case .parent:
            person.parentIDs.appendIfMissing(relative.id)
            return [person, relative]
        case .partner:
            person.spouseIDs.appendIfMissing(relative.id)
            relative.spouseIDs.appendIfMissing(person.id)
            return [person, relative]
        case .child:
            relative.parentIDs.appendIfMissing(person.id)
            let partners = partners(of: person)
            if relative.parentIDs.count == 1, partners.count == 1, partners[0].id != relative.id {
                relative.parentIDs.appendIfMissing(partners[0].id)
            }
            return [relative]
        case .sibling:
            for parent in person.parentIDs { relative.parentIDs.appendIfMissing(parent) }
            return [relative]
        }
    }

    /// Removes one stored link and returns everybody whose record changed.
    func unlinking(_ relative: Person, as relation: Relation, of person: Person) -> [Person] {
        var person = person
        var relative = relative
        switch relation {
        case .parent:
            person.parentIDs.removeAll { $0 == relative.id }
            return [person]
        case .child:
            relative.parentIDs.removeAll { $0 == person.id }
            return [relative]
        case .partner:
            person.spouseIDs.removeAll { $0 == relative.id }
            relative.spouseIDs.removeAll { $0 == person.id }
            return [person, relative]
        case .sibling:
            relative.parentIDs.removeAll { person.parentIDs.contains($0) }
            return [relative]
        }
    }

    /// Everybody else's records after one person is taken out of the tree.
    func recordsChangedByRemoving(_ id: String) -> [Person] {
        people.compactMap { person in
            guard person.id != id, person.parentIDs.contains(id) || person.spouseIDs.contains(id) else { return nil }
            var changed = person
            changed.parentIDs.removeAll { $0 == id }
            changed.spouseIDs.removeAll { $0 == id }
            return changed
        }
    }
}

extension FamilyGraph {
    /// What has to be hidden together with a person: every record and recording
    /// about them, and the photos in which nobody else is named.
    func itemsToHide(with person: Person, among items: [Photo]) -> [Photo] {
        let hidden = items.filter { item in
            guard !item.isHidden, item.personIDs.contains(person.id) else { return false }
            if item.record != nil || item.sound != nil { return true }
            return !item.personIDs.contains { $0 != person.id && self[$0]?.isHidden == false }
        }
        let ids = Set(hidden.map(\.id))
        return hidden + items.filter { item in !item.isHidden && item.repairOf.map(ids.contains) ?? false }
    }
}

private extension Array where Element: Equatable {
    mutating func appendIfMissing(_ element: Element) {
        if !contains(element) { append(element) }
    }
}
