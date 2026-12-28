import Foundation
import NaturalLanguage

/// What the archive knows about somebody, as a numbered list. A story is written from
/// this and nothing else.
struct LifeFacts {
    let name: String
    private(set) var facts: [String] = []

    /// The model on a phone reads a few pages at most, so the rest is left out.
    static let maximumLength = 6000
    /// With less than this there is nothing to tell that isn't on the page already.
    static let enough = 3

    /// The story is for the whole family. So what only the owner sees stays out of it,
    /// unless it is about somebody the owner keeps to themselves anyway.
    init(of person: Person, in graph: FamilyGraph, _ items: [Photo]) {
        name = person.name
        let mayUse = { (hidden: Bool) in person.isHidden || !hidden }
        let names = { (people: [Person]) in people.filter { mayUse($0.isHidden) }.map(\.name).formatted() }

        for moment in graph.life(of: person) {
            if case let .child(id) = moment.kind, let child = graph[id], !mayUse(child.isHidden) { continue }
            var words = [moment.title]
            if let date = moment.date { words.append(date.displayText) }
            if let place = moment.place { words.append(place.name) }
            add(words.joined(separator: ", "))
        }
        add("Parents", names(graph.parents(of: person)))
        add("Partner", names(graph.partners(of: person)))
        add("Children", names(graph.children(of: person)))
        add("Brothers and sisters", names(graph.siblings(of: person)))
        add("The family wrote", String(person.biography.prefix(1500)))

        let about = items.filter { $0.personIDs.contains(person.id) && mayUse($0.isHidden) }
            .sorted { ($0.takenAt ?? .distantFuture, $0.id) < ($1.takenAt ?? .distantFuture, $1.id) }
        for item in about {
            let year = item.takenAt.map { String(Calendar.current.component(.year, from: $0)) }
            let kind = item.sound != nil ? "A relative tells" : item.record?.kind.title ?? "A photo"
            let words = [item.caption, String(item.story.prefix(500))].filter { !$0.isEmpty }
            guard !words.isEmpty else { continue }
            add([kind, year].compactMap { $0 }.joined(separator: ", "), words.joined(separator: ". "))
        }
    }

    private mutating func add(_ label: String, _ text: String) {
        if !text.isEmpty { add("\(label): \(text)") }
    }

    private mutating func add(_ fact: String) {
        let line = fact.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard facts.reduce(line.count, { $0 + $1.count }) <= Self.maximumLength else { return }
        facts.append(line)
    }

    var isEnough: Bool { facts.count >= Self.enough }

    var list: String { facts.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") }

    // MARK: Checking what was written

    /// A model can sound sure of something nobody ever told it. So every sentence has to
    /// name the facts it comes from, and any number or name in it has to be in the
    /// archive. What doesn't pass is left out.
    func isSupported(_ sentence: String, by numbers: [Int]) -> Bool {
        guard !numbers.isEmpty, numbers.allSatisfy({ facts.indices.contains($0 - 1) }) else { return false }
        let cited = Self.words(numbers.map { facts[$0 - 1] }.joined(separator: " "))
        let known = Self.words(name + " " + facts.joined(separator: " "))
        let written = Self.words(sentence)
        guard written.filter({ $0.contains(where: \.isNumber) }).isSubset(of: cited) else { return false }
        return Self.names(in: sentence).isSubset(of: known)
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }

    /// The words in the names of people, places and organizations.
    ///
    /// Apple's tagger doesn't know every name, and on some devices it knows none until its
    /// model is there. So a capital inside a sentence counts as a name too, except in
    /// German, which writes every noun that way.
    private static func names(in text: String) -> Set<String> {
        let tagger = NLTagger(tagSchemes: [.nameType, .language])
        tagger.string = text
        let isGerman = tagger.dominantLanguage == .german
        var found: [Substring] = []
        var isFirst = true
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace]
        ) { tag, range in
            let word = text[range]
            let hasCapital = word.first?.isUppercase == true
            if let tag, [.personalName, .placeName, .organizationName].contains(tag) {
                found.append(word)
            } else if hasCapital, !isFirst, !isGerman, word != "I" {
                found.append(word)
            }
            isFirst = false
            return true
        }
        // What is left of "Arthur's".
        return words(found.joined(separator: " ")).subtracting(["s"])
    }
}
