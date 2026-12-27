import Foundation

/// Where everybody goes in the drawing of the tree.
///
/// Each generation is a row, oldest at the top. Partners, and people who have a
/// child together, stand side by side. Parents are centred over their children
/// as far as the room allows. Distances are in card widths, so this file knows
/// nothing about screens and can be tested on its own.
struct TreeLayout {
    struct Position: Hashable {
        var x: Double
        var row: Int
    }

    /// One set of parents and the children they share.
    struct Descent: Hashable {
        var parents: [String]
        var children: [String]
    }

    private(set) var positions: [String: Position] = [:]
    private(set) var descents: [Descent] = []
    private(set) var partnerships: [[String]] = []
    private(set) var columns = 0.0
    private(set) var rows = 0

    /// Empty room between two people who do not belong side by side.
    static let gap = 0.35

    private struct Unit {
        var ids: [String]
        var component: Int
        var width: Double { Double(ids.count) }
    }

    init(_ graph: FamilyGraph) {
        guard !graph.people.isEmpty else { return }
        let links = Links(graph)
        let (generation, component) = Self.generations(graph, links)
        rows = (generation.values.max() ?? 0) + 1

        var grid = Self.units(graph, links, generation, component)
        Self.order(&grid, graph, links)
        positions = Self.place(grid, links)
        columns = (positions.values.map(\.x).max() ?? 0) + 1

        var byParents: [[String]: [String]] = [:]
        for person in graph.people {
            let parents = links.parents[person.id] ?? []
            if !parents.isEmpty { byParents[parents, default: []].append(person.id) }
        }
        descents = byParents.map { Descent(parents: $0.key, children: $0.value) }
            .sorted { $0.parents.lexicographicallyPrecedes($1.parents) }
        partnerships = graph.people.flatMap { person in
            (links.partners[person.id] ?? []).filter { person.id < $0 }.map { [person.id, $0] }
        }
    }

    // MARK: Links

    private struct Links {
        var parents: [String: [String]] = [:]
        var children: [String: [String]] = [:]
        var partners: [String: [String]] = [:]
        /// Partners plus people who share a child.
        var beside: [String: Set<String>] = [:]

        init(_ graph: FamilyGraph) {
            for person in graph.people {
                let parents = graph.parents(of: person).map(\.id)
                self.parents[person.id] = parents
                children[person.id] = graph.children(of: person).map(\.id)
                // A partnership recorded on one side only still counts for both.
                for partner in graph.partners(of: person).map(\.id) {
                    link(person.id, partner)
                }
                for parent in parents {
                    beside[parent, default: []].formUnion(parents.filter { $0 != parent })
                }
            }
        }

        private mutating func link(_ first: String, _ second: String) {
            for (one, other) in [(first, second), (second, first)] {
                if !(partners[one] ?? []).contains(other) { partners[one, default: []].append(other) }
                beside[one, default: []].insert(other)
            }
        }
    }

    // MARK: Generations

    private static func generations(_ graph: FamilyGraph, _ links: Links) -> ([String: Int], [String: Int]) {
        var generation: [String: Int] = [:]
        var component: [String: Int] = [:]
        var count = 0

        for start in graph.people where generation[start.id] == nil {
            generation[start.id] = 0
            component[start.id] = count
            var members = [start.id]
            var index = 0
            while index < members.count {
                let id = members[index]
                index += 1
                let level = generation[id]!
                let neighbours = (links.parents[id] ?? []).map { ($0, level - 1) }
                    + (links.children[id] ?? []).map { ($0, level + 1) }
                    + (links.beside[id] ?? []).sorted().map { ($0, level) }
                for (next, nextLevel) in neighbours where generation[next] == nil {
                    generation[next] = nextLevel
                    component[next] = count
                    members.append(next)
                }
            }

            // Families are not always tidy. Push people down until every child
            // is below both parents; the limit stops on impossible records.
            for _ in 0...members.count {
                var changed = false
                for id in members {
                    let below = generation[id]! + 1
                    for child in links.children[id] ?? [] where generation[child]! < below {
                        generation[child] = below
                        changed = true
                    }
                    for other in links.beside[id] ?? [] where generation[other]! < generation[id]! {
                        generation[other] = generation[id]!
                        changed = true
                    }
                }
                if !changed { break }
            }

            // Close rows left empty by the step above, and start at the top.
            let used = Set(members.map { generation[$0]! }).sorted()
            let compact = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, $0) })
            for id in members { generation[id] = compact[generation[id]!]! }
            count += 1
        }
        return (generation, component)
    }

    // MARK: Who stands together

    private static func units(
        _ graph: FamilyGraph,
        _ links: Links,
        _ generation: [String: Int],
        _ component: [String: Int]
    ) -> [[Unit]] {
        var grid = Array(repeating: [Unit](), count: (generation.values.max() ?? 0) + 1)
        var seen: Set<String> = []
        for person in graph.people where !seen.contains(person.id) {
            let row = generation[person.id]!
            var group: [String] = []
            var queue = [person.id]
            seen.insert(person.id)
            while !queue.isEmpty {
                let id = queue.removeFirst()
                group.append(id)
                for next in (links.beside[id] ?? []).sorted() where generation[next] == row {
                    if seen.insert(next).inserted { queue.append(next) }
                }
            }
            grid[row].append(Unit(ids: chain(group, links), component: component[person.id]!))
        }
        return grid
    }

    /// Orders a group so that partners are neighbours: the person with the most
    /// partners goes in the middle.
    private static func chain(_ group: [String], _ links: Links) -> [String] {
        guard group.count > 2 else { return group }
        let hub = group.max { (links.beside[$0]?.count ?? 0) < (links.beside[$1]?.count ?? 0) }!
        var line = [hub]
        for (index, id) in group.filter({ $0 != hub }).enumerated() {
            if index.isMultiple(of: 2) { line.append(id) } else { line.insert(id, at: 0) }
        }
        return line
    }

    // MARK: Order in each row

    private static func order(_ grid: inout [[Unit]], _ graph: FamilyGraph, _ links: Links) {
        let rank = Dictionary(uniqueKeysWithValues: graph.people.enumerated().map { ($1.id, $0) })
        for sweep in 0..<6 {
            let goingDown = sweep.isMultiple(of: 2)
            let rows = goingDown ? Array(grid.indices) : grid.indices.reversed()
            for row in rows {
                var spot: [String: Double] = [:]
                for units in grid {
                    var x = 0.0
                    for id in units.flatMap(\.ids) { spot[id] = x; x += 1 }
                }
                func average(_ ids: [String]) -> Double? {
                    let values = ids.compactMap { spot[$0] }
                    return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
                }
                let keyed = grid[row].map { unit -> (unit: Unit, key: Double, rank: Int) in
                    let above = average(unit.ids.flatMap { links.parents[$0] ?? [] })
                    let below = average(unit.ids.flatMap { links.children[$0] ?? [] })
                    let own = average(unit.ids) ?? 0
                    let key = (goingDown ? above ?? below : below ?? above) ?? own
                    return (unit, key, unit.ids.compactMap { rank[$0] }.min() ?? 0)
                }
                grid[row] = keyed.sorted { left, right in
                    if left.unit.component != right.unit.component {
                        return left.unit.component < right.unit.component
                    }
                    return left.key == right.key ? left.rank < right.rank : left.key < right.key
                }
                .map(\.unit)
            }
        }
        // A couple stands the way round that keeps lines from crossing.
        for row in grid.indices {
            var above: [String: Double] = [:]
            if row > 0 {
                for (index, id) in grid[row - 1].flatMap(\.ids).enumerated() { above[id] = Double(index) }
            }
            for index in grid[row].indices where grid[row][index].ids.count == 2 {
                let ids = grid[row][index].ids
                func home(_ id: String) -> Double? {
                    (links.parents[id] ?? []).compactMap { above[$0] }.min()
                }
                if let first = home(ids[0]), let second = home(ids[1]), second < first {
                    grid[row][index].ids = ids.reversed()
                }
            }
        }
    }

    // MARK: Distances

    private static func place(_ grid: [[Unit]], _ links: Links) -> [String: Position] {
        var x: [String: Double] = [:]
        for units in grid {
            var start = 0.0
            for unit in units {
                for (offset, id) in unit.ids.enumerated() { x[id] = start + Double(offset) }
                start += unit.width + gap
            }
        }

        func average(_ ids: [String]) -> Double? {
            let values = ids.compactMap { x[$0] }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }

        for sweep in 0..<10 {
            let goingUp = !sweep.isMultiple(of: 2)
            let rows = goingUp ? grid.indices.reversed() : Array(grid.indices)
            for row in rows where !grid[row].isEmpty {
                let units = grid[row]
                // Where each unit would like to start, looking at one side only.
                let wanted = units.map { unit -> Double in
                    let offsets = unit.ids.enumerated().compactMap { offset, id -> Double? in
                        average(links.parents[id] ?? []).map { $0 - Double(offset) }
                    }
                    let fromParents = offsets.isEmpty ? nil : offsets.reduce(0, +) / Double(offsets.count)
                    let children = Set(unit.ids.flatMap { links.children[$0] ?? [] })
                    let fromChildren = average(Array(children)).map { $0 - (unit.width - 1) / 2 }
                    let preferred = goingUp ? fromChildren ?? fromParents : fromParents ?? fromChildren
                    return preferred ?? x[unit.ids[0]]!
                }
                let starts = spread(wanted, widths: units.map { $0.width + gap })
                for (unit, start) in zip(units, starts) {
                    for (offset, id) in unit.ids.enumerated() { x[id] = start + Double(offset) }
                }
            }
        }

        let left = x.values.min() ?? 0
        var positions: [String: Position] = [:]
        for (row, units) in grid.enumerated() {
            for id in units.flatMap(\.ids) { positions[id] = Position(x: x[id]! - left, row: row) }
        }
        return positions
    }

    /// The closest positions to the wanted ones that keep the order and never
    /// overlap: least squares with minimum distances, solved by pooling.
    static func spread(_ wanted: [Double], widths: [Double]) -> [Double] {
        var offset = 0.0
        var offsets: [Double] = []
        var blocks: [(sum: Double, count: Int)] = []
        for (index, want) in wanted.enumerated() {
            offsets.append(offset)
            blocks.append((want - offset, 1))
            offset += widths[index]
            while blocks.count > 1 {
                let last = blocks[blocks.count - 1]
                let previous = blocks[blocks.count - 2]
                guard previous.sum / Double(previous.count) > last.sum / Double(last.count) else { break }
                blocks.removeLast(2)
                blocks.append((previous.sum + last.sum, previous.count + last.count))
            }
        }
        let levels = blocks.flatMap { Array(repeating: $0.sum / Double($0.count), count: $0.count) }
        return zip(levels, offsets).map { $0 + $1 }
    }
}
