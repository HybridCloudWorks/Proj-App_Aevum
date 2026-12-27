import XCTest
@testable import Aevum

/// Builds people quickly: `person("child", parents: ["a", "b"])`.
func person(_ id: String, parents: [String] = [], partners: [String] = [], born: String? = nil) -> Person {
    var person = Person(id: id, name: id)
    person.parentIDs = parents
    person.spouseIDs = partners
    person.birth = born.flatMap { PartialDate($0) }
    return person
}

final class FamilyGraphTests: XCTestCase {
    private let graph = FamilyGraph([
        person("grandma"),
        person("mum", parents: ["grandma"], partners: ["dad"]),
        person("dad", partners: ["mum"]),
        person("older", parents: ["mum", "dad"], born: "1984"),
        person("younger", parents: ["mum", "dad"], born: "1987"),
        person("half", parents: ["dad"]),
        person("friend"),
    ])

    private func ids(_ people: [Person]) -> [String] { people.map(\.id) }

    private func apply(_ changed: [Person], to graph: FamilyGraph) -> FamilyGraph {
        let changedIDs = Set(changed.map(\.id))
        return FamilyGraph(graph.people.filter { !changedIDs.contains($0.id) } + changed)
    }

    func testWorksOutRelatives() {
        XCTAssertEqual(ids(graph.children(of: graph["mum"]!)), ["older", "younger"])
        XCTAssertEqual(ids(graph.siblings(of: graph["older"]!)), ["younger", "half"])
        XCTAssertEqual(ids(graph.partners(of: graph["mum"]!)), ["dad"])
        XCTAssertEqual(graph.descendantIDs(of: "grandma"), ["mum", "older", "younger"])
    }

    func testLinksToRemovedPeopleAreSkipped() {
        let graph = FamilyGraph([person("a", parents: ["gone"], partners: ["gone", "a"])])
        XCTAssertTrue(graph.parents(of: graph["a"]!).isEmpty)
        XCTAssertTrue(graph.partners(of: graph["a"]!).isEmpty)
    }

    func testNobodyCanBecomeTheirOwnAncestor() {
        let parents = ids(graph.candidates(for: .parent, of: graph["mum"]!))
        XCTAssertFalse(parents.contains("older"))
        XCTAssertFalse(parents.contains("mum"))
        XCTAssertFalse(parents.contains("grandma"), "Already a parent")
        XCTAssertTrue(parents.contains("friend"))

        let children = ids(graph.candidates(for: .child, of: graph["older"]!))
        XCTAssertFalse(children.contains("grandma"))
        XCTAssertFalse(children.contains("dad"))

        let siblings = ids(graph.candidates(for: .sibling, of: graph["older"]!))
        XCTAssertFalse(siblings.contains("grandma"), "She would become her own grandchild")
        XCTAssertFalse(siblings.contains("half"), "Already a sibling")
        XCTAssertTrue(siblings.contains("friend"))
    }

    func testAddingEachKindOfRelative() {
        let baby = Person(id: "new", name: "new")

        var after = apply(graph.linking(baby, as: .child, of: graph["mum"]!), to: graph)
        XCTAssertEqual(Set(after["new"]!.parentIDs), ["mum", "dad"], "The only partner is assumed to be the other parent")

        after = apply(graph.linking(baby, as: .parent, of: graph["dad"]!), to: graph)
        XCTAssertEqual(ids(after.parents(of: after["dad"]!)), ["new"])

        after = apply(graph.linking(baby, as: .partner, of: graph["friend"]!), to: graph)
        XCTAssertEqual(after["new"]!.spouseIDs, ["friend"])
        XCTAssertEqual(after["friend"]!.spouseIDs, ["new"])

        after = apply(graph.linking(baby, as: .sibling, of: graph["half"]!), to: graph)
        XCTAssertEqual(after["new"]!.parentIDs, ["dad"])
    }

    func testLinkingAnExistingChildKeepsTheirOtherParent() {
        let changed = graph.linking(graph["half"]!, as: .child, of: graph["friend"]!)
        XCTAssertEqual(changed.first?.parentIDs, ["dad", "friend"])
    }

    func testUnlinkingUndoesLinking() {
        for relation in [FamilyGraph.Relation.parent, .partner, .child] {
            let linked = apply(graph.linking(graph["friend"]!, as: relation, of: graph["half"]!), to: graph)
            let undone = apply(
                linked.unlinking(linked["friend"]!, as: relation, of: linked["half"]!), to: linked
            )
            XCTAssertEqual(undone["half"], graph["half"], relation.rawValue)
            XCTAssertEqual(undone["friend"]?.spouseIDs, [], relation.rawValue)
        }
    }

    func testRemovingSomebodyClearsEveryLinkToThem() {
        let changed = graph.recordsChangedByRemoving("dad")
        XCTAssertEqual(Set(ids(changed)), ["mum", "older", "younger", "half"])
        XCTAssertFalse(changed.contains { $0.parentIDs.contains("dad") || $0.spouseIDs.contains("dad") })
    }
}

final class TreeLayoutTests: XCTestCase {
    private func check(_ people: [Person], file: StaticString = #filePath, line: UInt = #line) -> TreeLayout {
        let graph = FamilyGraph(people)
        let layout = TreeLayout(graph)
        XCTAssertEqual(Set(layout.positions.keys), Set(people.map(\.id)), "Everybody is drawn", file: file, line: line)
        for (_, row) in Dictionary(grouping: layout.positions.values, by: \.row) {
            let xs = row.map(\.x).sorted()
            for (left, right) in zip(xs, xs.dropFirst()) {
                XCTAssertGreaterThanOrEqual(right - left, 0.999, "Two cards overlap", file: file, line: line)
            }
        }
        XCTAssertEqual(layout.positions.values.map(\.x).min() ?? 0, 0, accuracy: 0.001, file: file, line: line)
        return layout
    }

    func testEmptyTree() {
        XCTAssertEqual(TreeLayout(FamilyGraph([])).rows, 0)
    }

    func testThreeGenerations() {
        let layout = check([
            person("grandpa", partners: ["grandma"]), person("grandma", partners: ["grandpa"]),
            person("mum", parents: ["grandpa", "grandma"], partners: ["dad"]), person("dad", partners: ["mum"]),
            person("a", parents: ["mum", "dad"], born: "1984"), person("b", parents: ["mum", "dad"], born: "1987"),
        ])
        XCTAssertEqual(layout.rows, 3)
        let at = layout.positions
        XCTAssertEqual(at["grandpa"]!.row, 0)
        XCTAssertEqual(at["dad"]!.row, 1, "He stands beside his partner, not at the top")
        XCTAssertEqual(abs(at["mum"]!.x - at["dad"]!.x), 1, accuracy: 0.001)
        XCTAssertLessThan(at["a"]!.x, at["b"]!.x, "Oldest first")
        let parents = (at["mum"]!.x + at["dad"]!.x) / 2
        XCTAssertEqual(parents, (at["a"]!.x + at["b"]!.x) / 2, accuracy: 0.2, "Parents are centred over their children")
        XCTAssertEqual(layout.descents.count, 2)
        XCTAssertEqual(layout.partnerships.count, 2)
    }

    func testBothSidesOfAFamilyMeetInTheMiddle() {
        let layout = check([
            person("p1", partners: ["p2"]), person("p2", partners: ["p1"]),
            person("q1", partners: ["q2"]), person("q2", partners: ["q1"]),
            person("mum", parents: ["p1", "p2"], partners: ["dad"]),
            person("dad", parents: ["q1", "q2"], partners: ["mum"]),
            person("child", parents: ["mum", "dad"]),
        ])
        let at = layout.positions
        XCTAssertEqual(Set(["p1", "p2", "q1", "q2"].map { at[$0]!.row }), [0])
        let mumIsLeft = at["mum"]!.x < at["dad"]!.x
        let hersAreLeft = at["p1"]!.x < at["q1"]!.x
        XCTAssertEqual(mumIsLeft, hersAreLeft, "Lines to their parents must not cross")
    }

    func testParentsWhoWereNeverPartnersStandTogether() {
        let layout = check([person("a"), person("b"), person("child", parents: ["a", "b"])])
        XCTAssertEqual(abs(layout.positions["a"]!.x - layout.positions["b"]!.x), 1, accuracy: 0.001)
        XCTAssertTrue(layout.partnerships.isEmpty)
    }

    func testUntidyFamilies() {
        // Two marriages, a one-sided link, an uncle who married his niece, and
        // somebody nobody has been linked to.
        let layout = check([
            person("root"), person("uncle", parents: ["root"], partners: ["niece"]),
            person("sister", parents: ["root"]), person("niece", parents: ["sister"]),
            person("twice", partners: ["first", "second"]), person("first"), person("second"),
            person("c1", parents: ["twice", "first"]), person("c2", parents: ["twice", "second"]),
            person("alone"),
        ])
        let at = layout.positions
        XCTAssertGreaterThan(at["niece"]!.row, at["sister"]!.row)
        XCTAssertEqual(at["niece"]!.row, at["uncle"]!.row)
        XCTAssertEqual(abs(at["twice"]!.x - at["first"]!.x), 1, accuracy: 0.001)
        XCTAssertEqual(abs(at["twice"]!.x - at["second"]!.x), 1, accuracy: 0.001)
    }

    func testImpossibleRecordsStillDraw() {
        _ = check([person("a", parents: ["b"]), person("b", parents: ["a"]), person("c", parents: ["c"])])
    }

    func testALargeFamilyIsDrawnQuickly() {
        var people = [person("0-0", partners: ["0-0p"]), person("0-0p", partners: ["0-0"])]
        for generation in 1...5 {
            for index in 0..<(1 << (generation + 1)) {
                let parent = "\(generation - 1)-\(index / 2 % (1 << generation))"
                let id = "\(generation)-\(index)"
                let hasParent = people.contains { $0.id == parent }
                people.append(person(id, parents: hasParent ? [parent] : [], partners: [id + "p"]))
                people.append(person(id + "p", partners: [id]))
            }
        }
        let start = Date()
        let layout = check(people)
        XCTAssertEqual(layout.positions.count, people.count)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testSpreadStaysCloseToWhatWasWanted() {
        XCTAssertEqual(TreeLayout.spread([0, 5, 10], widths: [1, 1, 1]), [0, 5, 10])
        let pushed = TreeLayout.spread([2, 2, 2], widths: [1, 1, 1])
        for (value, expected) in zip(pushed, [1.0, 2, 3]) { XCTAssertEqual(value, expected, accuracy: 0.001) }
    }
}
