import Foundation

/// The family tree as GEDCOM 5.5.1, the format that practically every family tree
/// app and website can import.
///
/// Aevum stores one full name and no sex, so this doesn't guess at either: the
/// surname isn't marked, and everybody's sex is "U". GEDCOM only knows couples as
/// "husband" and "wife", so those words say nothing about the two people here.
struct FamilyTreeFile {
    private var lines: [String] = []

    /// The largest line the format allows is 255 characters.
    private static let longestText = 200

    init(_ snapshot: ArchiveSnapshot, without missing: Set<String> = []) {
        let graph = snapshot.graph
        let items = snapshot.items.filter { !missing.contains($0.id) }
        let personIDs = Self.pointers("I", graph.people.map(\.id))
        let photoIDs = Self.pointers("M", items.map(\.id))
        let families = Self.families(in: graph)

        add(0, "HEAD")
        add(1, "SOUR", "AEVUM")
        add(2, "NAME", "Aevum")
        add(1, "DATE", Self.date(snapshot.madeOn))
        add(1, "SUBM", pointer: "@U1@")
        add(1, "GEDC")
        add(2, "VERS", "5.5.1")
        add(2, "FORM", "LINEAGE-LINKED")
        add(1, "CHAR", "UTF-8")
        lines.append("0 @U1@ SUBM")
        add(1, "NAME", snapshot.madeBy.isEmpty ? snapshot.familyName : snapshot.madeBy)

        for person in graph.people {
            lines.append("0 \(personIDs[person.id]!) INDI")
            add(1, "NAME", person.name)
            add(1, "SEX", "U")
            if person.birth != nil || person.birthPlace != nil {
                add(1, "BIRT")
                add(person.birth, person.birthPlace)
            }
            for event in person.events {
                add(1, "EVEN")
                add(2, "TYPE", event.title)
                add(event.date, event.place)
            }
            if person.death != nil || (person.hasDied && person.deathPlace != nil) {
                add(1, "DEAT")
                add(person.death, person.deathPlace)
            } else if person.hasDied {
                add(1, "DEAT", "Y")
            }
            for (index, family) in families.enumerated() {
                if family.children.contains(person.id) { add(1, "FAMC", pointer: "@F\(index + 1)@") }
                if family.couple.contains(person.id) { add(1, "FAMS", pointer: "@F\(index + 1)@") }
            }
            if !person.biography.isEmpty { add(1, "NOTE", person.biography) }
            for item in items where item.photo.personIDs.contains(person.id) {
                add(1, "OBJE", pointer: photoIDs[item.id]!)
            }
        }

        for (index, family) in families.enumerated() {
            lines.append("0 @F\(index + 1)@ FAM")
            for (role, id) in zip(["HUSB", "WIFE"], family.couple) { add(1, role, pointer: personIDs[id]!) }
            for id in family.children { add(1, "CHIL", pointer: personIDs[id]!) }
        }

        for item in items {
            lines.append("0 \(photoIDs[item.id]!) OBJE")
            add(1, "FILE", item.file)
            add(2, "FORM", (item.file as NSString).pathExtension)
            if !item.photo.caption.isEmpty { add(2, "TITL", item.photo.caption) }
            let taken = item.photo.takenAt.map { "Taken on \(ArchiveSnapshot.day($0))" }
            // A title has to fit on one line, so a long caption is in the note too.
            let caption = item.photo.caption.count > Self.longestText ? item.photo.caption : nil
            let place = item.photo.place.map { "Place: \($0.name)" }
            let note = [taken, place, caption, item.photo.story].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            if !note.isEmpty { add(1, "NOTE", note) }
        }
        add(0, "TRLR")
    }

    /// Starts with a mark that tells older programs the file is Unicode.
    var text: String { "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n" }

    // MARK: - Lines

    private mutating func add(_ level: Int, _ tag: String, pointer: String) {
        lines.append("\(level) \(tag) \(pointer)")
    }

    /// When and where something happened, under the line that says what.
    private mutating func add(_ date: PartialDate?, _ place: Place?) {
        if let date { add(2, "DATE", Self.date(date)) }
        guard let place else { return }
        add(2, "PLAC", place.name)
        if let point = place.point {
            add(3, "MAP")
            add(4, "LATI", Self.degrees(point.latitude, "N", "S"))
            add(4, "LONG", Self.degrees(point.longitude, "E", "W"))
        }
    }

    private static func degrees(_ value: Double, _ positive: String, _ negative: String) -> String {
        (value < 0 ? negative : positive) + String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), abs(value))
    }

    /// Text with several paragraphs goes on in CONT lines, and a long paragraph in
    /// CONC lines. An "@" is doubled, because a single one starts a pointer.
    private mutating func add(_ level: Int, _ tag: String, _ value: String = "") {
        guard !value.isEmpty else {
            lines.append("\(level) \(tag)")
            return
        }
        let takesParagraphs = tag == "NOTE"
        let paragraphs = value.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        let text = takesParagraphs ? paragraphs : [paragraphs.joined(separator: " ")]
        for (index, paragraph) in text.enumerated() {
            let start = index == 0 ? "\(level) \(tag)" : "\(level + 1) CONT"
            let pieces = takesParagraphs ? Self.pieces(of: paragraph) : [String(paragraph.prefix(Self.longestText))]
            for (number, piece) in pieces.enumerated() {
                let safe = piece.replacingOccurrences(of: "@", with: "@@")
                lines.append(number == 0 ? (safe.isEmpty ? start : "\(start) \(safe)") : "\(level + 1) CONC \(safe)")
            }
        }
    }

    /// Never cuts next to a space: many programs trim the ends of a line.
    private static func pieces(of paragraph: String) -> [String] {
        var pieces: [String] = []
        var rest = Substring(paragraph)
        while rest.count > longestText {
            var cut = rest.index(rest.startIndex, offsetBy: longestText)
            while cut > rest.index(after: rest.startIndex),
                  rest[cut].isWhitespace || rest[rest.index(before: cut)].isWhitespace {
                cut = rest.index(before: cut)
            }
            pieces.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        return pieces + [String(rest)]
    }

    private static func pointers(_ letter: String, _ ids: [String]) -> [String: String] {
        Dictionary(
            ids.enumerated().map { ($1, "@\(letter)\($0 + 1)@") }, uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: - Dates

    private static let months = [
        "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC",
    ]

    private static func date(_ date: PartialDate) -> String {
        [
            date.day.map(String.init),
            date.month.map { months[$0 - 1] },
            String(format: "%04d", date.year),
        ].compactMap { $0 }.joined(separator: " ")
    }

    private static func date(_ date: Date) -> String {
        PartialDate(ArchiveSnapshot.day(date)).map(Self.date) ?? ""
    }

    // MARK: - Couples and their children

    private struct Household {
        /// One or two people.
        let couple: [String]
        var children: [String] = []
    }

    /// GEDCOM hangs children on couples and Aevum on each parent, so every set of
    /// parents becomes a couple. Somebody with more than two parents is in several.
    private static func families(in graph: FamilyGraph) -> [Household] {
        var households: [Household] = []
        func index(of couple: [String]) -> Int {
            if let known = households.firstIndex(where: { Set($0.couple) == Set(couple) }) { return known }
            households.append(Household(couple: couple))
            return households.count - 1
        }
        for person in graph.people {
            for partner in graph.partners(of: person) { _ = index(of: [person.id, partner.id]) }
        }
        for person in graph.people {
            let parents = graph.parents(of: person).map(\.id)
            for start in stride(from: 0, to: parents.count, by: 2) {
                households[index(of: Array(parents[start..<min(start + 2, parents.count)]))].children.append(person.id)
            }
        }
        return households
    }
}
