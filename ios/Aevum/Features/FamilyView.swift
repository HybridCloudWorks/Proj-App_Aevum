import SwiftUI

/// The family tree, as a drawing or as a list.
struct FamilyView: View {
    enum Style: String, CaseIterable, Identifiable {
        case tree = "Tree", list = "List"
        var id: String { rawValue }
    }

    @Environment(FamilySession.self) private var session
    @AppStorage("familyStyle") private var style = Style.tree
    @State private var isAdding = false
    @State private var search = ""
    @State private var route = Self.firstRoute

    var body: some View {
        NavigationStack(path: $route) {
            Group {
                if session.people.isEmpty {
                    empty
                } else if style == .tree {
                    TreeView()
                } else {
                    list
                }
            }
            .navigationTitle("Family")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Person.ID.self) { PersonView(personID: $0) }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show as", selection: $style) {
                        ForEach(Style.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                if session.canEdit {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add a person", systemImage: "plus") { isAdding = true }
                    }
                }
            }
            .sheet(isPresented: $isAdding) { PersonEditor(purpose: .new) }
        }
    }

    private static var firstRoute: [Person.ID] {
        #if DEBUG
        if DemoLaunch.current.screen == "person" { return ["david"] }
        #endif
        return []
    }

    @ViewBuilder
    private var empty: some View {
        if session.hasLoadedPeople {
            ContentUnavailableView {
                Label("Nobody here yet", systemImage: "person.3")
            } description: {
                Text(session.canEdit
                    ? "Start with yourself or a grandparent, then add relatives from there."
                    : "People your family adds will show here.")
            } actions: {
                if session.canEdit {
                    Button("Add the first person") { isAdding = true }.buttonStyle(.borderedProminent)
                }
            }
        } else if let problem = session.problem {
            ProblemBanner(problem: problem)
        } else {
            ProgressView()
        }
    }

    private var list: some View {
        let found = search.isEmpty
            ? session.people
            : session.people.filter { $0.name.localizedStandardContains(search) }
        return List(found) { person in
            NavigationLink(value: person.id) { PersonRow(person: person) }
        }
        .searchable(text: $search, prompt: "Name")
        .overlay { if found.isEmpty { ContentUnavailableView.search(text: search) } }
    }
}

struct TreeView: View {
    @Environment(FamilySession.self) private var session
    @ScaledMetric private var cardWidth = 116.0
    @ScaledMetric private var cardHeight = 132.0
    @State private var zoom = 1.0
    @GestureState private var pinch = 1.0

    private var step: CGSize { CGSize(width: cardWidth + 16, height: cardHeight + 56) }
    private var scale: Double { min(max(zoom * pinch, 0.4), 1.6) }

    private var size: CGSize {
        CGSize(
            width: session.layout.columns * step.width + 32,
            height: Double(session.layout.rows) * step.height + 32
        )
    }

    private func center(_ position: TreeLayout.Position) -> CGPoint {
        CGPoint(
            x: 16 + (position.x + 0.5) * step.width,
            y: 16 + Double(position.row) * step.height + cardHeight / 2
        )
    }

    var body: some View {
        GeometryReader { screen in
            ScrollView([.horizontal, .vertical]) {
                ZStack {
                    lines
                    ForEach(session.people) { person in
                        if let position = session.layout.positions[person.id] {
                            NavigationLink(value: person.id) {
                                TreeCard(person: person).frame(width: cardWidth, height: cardHeight)
                            }
                            .buttonStyle(.plain)
                            .position(center(position))
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
                .scaleEffect(scale)
                .frame(width: size.width * scale, height: size.height * scale)
                // A small tree sits in the middle instead of the corner.
                .frame(minWidth: screen.size.width, minHeight: screen.size.height)
            }
            .defaultScrollAnchor(.top)
            .gesture(
                MagnifyGesture()
                    .updating($pinch) { value, pinch, _ in pinch = value.magnification }
                    .onEnded { zoom = min(max(zoom * $0.magnification, 0.4), 1.6) }
            )
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: 8) {
                Button("Zoom in", systemImage: "plus.magnifyingglass") { withAnimation { zoom = min(zoom * 1.25, 1.6) } }
                Button("Zoom out", systemImage: "minus.magnifyingglass") { withAnimation { zoom = max(zoom / 1.25, 0.4) } }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .padding()
        }
    }

    /// Partners are joined by a straight line. Children hang from the middle of
    /// their parents.
    private var lines: some View {
        Canvas { context, _ in
            var path = Path()
            for pair in session.layout.partnerships {
                guard
                    let first = session.layout.positions[pair[0]],
                    let second = session.layout.positions[pair[1]]
                else { continue }
                path.move(to: center(first))
                path.addLine(to: center(second))
            }
            for descent in session.layout.descents {
                let parents = descent.parents.compactMap { session.layout.positions[$0] }.map(center)
                let children = descent.children.compactMap { session.layout.positions[$0] }.map(center)
                guard let lowest = parents.map(\.y).max(), !children.isEmpty else { continue }
                let start = CGPoint(x: parents.map(\.x).reduce(0, +) / Double(parents.count), y: lowest)
                let bar = lowest + cardHeight / 2 + (step.height - cardHeight) / 2
                path.move(to: start)
                path.addLine(to: CGPoint(x: start.x, y: bar))
                for child in children {
                    path.move(to: CGPoint(x: start.x, y: bar))
                    path.addLine(to: CGPoint(x: child.x, y: bar))
                    path.addLine(to: child)
                }
            }
            context.stroke(path, with: .color(.secondary.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

private struct TreeCard: View {
    let person: Person

    var body: some View {
        VStack(spacing: 6) {
            Portrait(person: person, size: 52)
            Text(person.name)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let lifeSpan = person.lifeSpan {
                Text(lifeSpan).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary) }
        .accessibilityElement(children: .combine)
    }
}
