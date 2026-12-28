import Foundation

/// The archive as one web page that needs no internet, no app and no account.
/// It holds no scripts, and everything it shows lies in the folder next to it.
struct ArchivePage {
    let snapshot: ArchiveSnapshot
    var missing: Set<String> = []

    var html: String {
        """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(Self.safe(snapshot.familyName))</title>
        <style>\(Self.style)</style>
        </head>
        <body>
        <header>
        <h1>\(Self.safe(snapshot.familyName))</h1>
        <p>Copied from Aevum on \(snapshot.madeOn.formatted(date: .long, time: .omitted)). Choose a picture to open the original.</p>
        <nav>\(navigation)</nav>
        </header>
        <main>
        \(notCopied)\(people)\(photos)
        </main>
        </body>
        </html>

        """
    }

    // MARK: - Parts

    private var groups: [(name: String, items: [ArchiveSnapshot.Item])] {
        // The items are in order already, with the undated ones last.
        var groups: [(name: String, items: [ArchiveSnapshot.Item])] = []
        for item in snapshot.items {
            if groups.last?.name == item.group {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append((item.group, [item]))
            }
        }
        return groups
    }

    private var navigation: String {
        let people = snapshot.graph.people.isEmpty ? [] : ["<a href=\"#people\">People</a>"]
        return (people + groups.map { "<a href=\"#\(Self.anchor($0.name))\">\($0.name)</a>" }).joined(separator: "\n")
    }

    private var notCopied: String {
        let count = snapshot.items.filter { missing.contains($0.id) }.count
        guard count > 0 else { return "" }
        return "<p class=\"warning\">Files that couldn't be copied: \(count). They are marked below.</p>\n"
    }

    private var people: String {
        let everybody = snapshot.graph.people
        guard !everybody.isEmpty else { return "" }
        let entries = everybody.map { person in
            """
            <article id="i\(Self.safe(person.id))">
            <h3>\(Self.safe(person.name))</h3>
            \(facts(about: person))\(Self.paragraphs(person.biography))\(pictures(of: person))
            </article>
            """
        }
        return "<section id=\"people\">\n<h2>People</h2>\n\(entries.joined(separator: "\n"))\n</section>\n"
    }

    private func facts(about person: Person) -> String {
        let graph = snapshot.graph
        var facts: [String] = []
        for moment in graph.life(of: person) {
            if case .child = moment.kind { continue }
            let title = Self.safe(moment.title)
            let place = moment.place.map { Self.safe($0.name) }
            facts.append([[title, moment.date?.displayText].compactMap { $0 }.joined(separator: " "), place]
                .compactMap { $0 }.joined(separator: ", "))
        }
        if person.hasDied, person.death == nil, person.deathPlace == nil { facts.append("Has died") }
        for (title, relatives) in [
            ("Parents", graph.parents(of: person)),
            ("Partners", graph.partners(of: person)),
            ("Children", graph.children(of: person)),
            ("Brothers and sisters", graph.siblings(of: person)),
        ] where !relatives.isEmpty {
            let names = relatives.map { "<a href=\"#i\(Self.safe($0.id))\">\(Self.safe($0.name))</a>" }
            facts.append("\(title): \(names.joined(separator: ", "))")
        }
        let stories = snapshot.photos(of: person).filter { $0.photo.sound != nil }
            .map { "<a href=\"#p\(Self.safe($0.id))\">\(Self.safe($0.photo.caption.isEmpty ? "Story" : $0.photo.caption))</a>" }
        if !stories.isEmpty { facts.append("Voice stories: \(stories.joined(separator: ", "))") }
        guard !facts.isEmpty else { return "" }
        return "<ul>\n\(facts.map { "<li>\($0)</li>" }.joined(separator: "\n"))\n</ul>\n"
    }

    private func pictures(of person: Person) -> String {
        let items = snapshot.photos(of: person).filter { !missing.contains($0.id) && $0.photo.sound == nil }
        guard !items.isEmpty else { return "" }
        let pictures = items.map { item in
            "<a href=\"#p\(Self.safe(item.id))\"><img loading=\"lazy\" src=\"\(Self.link(item.preview))\" alt=\"\(Self.title(of: item))\"></a>"
        }
        return "<div class=\"strip\">\n\(pictures.joined(separator: "\n"))\n</div>\n"
    }

    private var photos: String {
        groups.map { group in
            let figures = group.items.map(figure)
            return """
            <section id="\(Self.anchor(group.name))">
            <h2>\(group.name)</h2>
            <div class="photos">
            \(figures.joined(separator: "\n"))
            </div>
            </section>
            """
        }.joined(separator: "\n")
    }

    private func figure(_ item: ArchiveSnapshot.Item) -> String {
        let photo = item.photo
        let picture = missing.contains(item.id)
            ? "<p class=\"warning\">This one couldn't be copied.</p>"
            : photo.sound != nil
            ? "<audio controls preload=\"none\" src=\"\(Self.link(item.file))\"></audio>"
            : "<a href=\"\(Self.link(item.file))\"><img loading=\"lazy\" src=\"\(Self.link(item.preview))\" alt=\"\(Self.title(of: item))\"></a>"
        let names = photo.personIDs.compactMap { snapshot.graph[$0] }
            .map { "<a href=\"#i\(Self.safe($0.id))\">\(Self.safe($0.name))</a>" }
        let day = photo.takenAt.map { "<small>\($0.formatted(date: .long, time: .omitted))</small>" } ?? ""
        let place = photo.place.map { "<small>\(Self.safe($0.name))</small>" } ?? ""
        return """
        <figure id="p\(Self.safe(item.id))">
        \(picture)
        <figcaption>\(photo.caption.isEmpty ? "" : "<strong>\(Self.safe(photo.caption))</strong>")\(day)\(place)\
        \(names.isEmpty ? "" : "<small>\(names.joined(separator: ", "))</small>")\(Self.paragraphs(photo.story))</figcaption>
        </figure>
        """
    }

    private static func anchor(_ group: String) -> String { "y" + group.replacingOccurrences(of: " ", with: "-") }

    // MARK: - Text

    private static func title(of item: ArchiveSnapshot.Item) -> String {
        item.photo.caption.isEmpty ? "Photo" : safe(item.photo.caption)
    }

    /// What people wrote is shown as text and never read as part of the page.
    static func safe(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func paragraphs(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { "<p>\(safe($0))</p>\n" }
            .joined()
    }

    static func link(_ file: String) -> String {
        safe(file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file)
    }

    private static let style = """
    :root { color-scheme: light dark; --line: #8884; --quiet: light-dark(#666, #aaa); }
    body { font: 17px/1.5 system-ui, sans-serif; margin: 0 auto; max-width: 1100px; padding: 24px; }
    h1, h2, h3 { font-family: ui-serif, Georgia, serif; line-height: 1.2; }
    h2 { border-bottom: 1px solid var(--line); margin-top: 48px; padding-bottom: 8px; }
    nav a { display: inline-block; margin: 0 12px 6px 0; }
    article { margin: 32px 0; }
    ul { color: var(--quiet); list-style: none; margin: 0 0 12px; padding: 0; }
    .strip { display: flex; flex-wrap: wrap; gap: 6px; }
    .strip img { border-radius: 6px; height: 96px; }
    .photos { display: grid; gap: 28px 20px; grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); }
    figure { margin: 0; }
    figure img { border-radius: 8px; display: block; max-width: 100%; }
    audio { width: 100%; }
    figcaption { margin-top: 8px; }
    figcaption p { margin: 6px 0; }
    small { color: var(--quiet); display: block; font-size: 14px; }
    .warning { border: 1px solid var(--line); border-radius: 8px; padding: 12px; }
    """
}
