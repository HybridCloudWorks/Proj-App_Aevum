import SwiftUI

struct PersonEditor: View {
    enum Purpose: Identifiable, Hashable {
        case new
        case existing(Person.ID)
        case relative(FamilyGraph.Relation, of: Person.ID)

        var id: Self { self }
    }

    let purpose: Purpose

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var person = Person(name: "")
    @State private var birth = DateEntry()
    @State private var death = DateEntry()
    @State private var hasLoaded = false

    private var title: String {
        switch purpose {
        case .new: "New person"
        case .existing: "Edit"
        case let .relative(relation, id): "\(relation.title) of \(session.graph[id]?.name ?? "")"
        }
    }

    private var trimmedName: String { person.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var problem: String? {
        if !birth.isValid || (person.isDeceased && !death.isValid) { return "That isn't a real date." }
        if person.isDeceased, let birth = birth.date, let death = death.date, death.year < birth.year {
            return "The date of death is before the date of birth."
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Full name", text: $person.name)
                        .textContentType(nil)
                        .textInputAutocapitalization(.words)
                }
                Section {
                    DateEntryRow(title: "Born", entry: $birth)
                    PlaceRow(title: "Birthplace", place: $person.birthPlace)
                    Toggle("Has died", isOn: $person.isDeceased)
                    if person.isDeceased {
                        DateEntryRow(title: "Died", entry: $death)
                        PlaceRow(title: "Place of death", place: $person.deathPlace)
                    }
                } footer: {
                    Text(problem ?? "Only the year is fine. Leave it empty when nobody knows.")
                        .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }
                Section("Story") {
                    TextField("What should the family remember?", text: $person.biography, axis: .vertical)
                        .lineLimit(4...14)
                }
                if case .existing = purpose { portraitSection }
                if session.isOwner {
                    HiddenSection(isHidden: $person.isHidden, footer: hidingFooter)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { Task { if await runner.run(save) { dismiss() } } }
                        .disabled(trimmedName.isEmpty || problem != nil)
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
        .onAppear(perform: load)
    }

    private var hidingFooter: String {
        let wasHidden = session.graph[person.id]?.isHidden ?? false
        if person.isHidden, !wasHidden {
            let count = session.itemsToHide(with: person).count
            return "Nobody else sees them in the tree or finds them." + (count == 0 ? "" : count == 1
                ? " 1 photo or record about them gets hidden too."
                : " \(count) photos and records about them get hidden too.")
                + " Look through stories and captions yourself: those may still mention them."
        }
        if !person.isHidden, wasHidden {
            return "The family sees them again. Photos and records about them stay hidden, and you can show each one yourself."
        }
        return "Whoever owns the archive after you will see them too."
    }

    @ViewBuilder
    private var portraitSection: some View {
        let photos = session.photos(of: person)
        Section {
            if !photos.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack {
                        ForEach(photos) { photo in
                            let isChosen = person.photoID == photo.id
                            Button {
                                person.photoID = isChosen ? nil : photo.id
                            } label: {
                                StoredImage(path: photo.gridPath, maximumPixels: 300)
                                    .frame(width: 84, height: 84)
                                    .clipShape(.circle)
                                    .overlay { Circle().strokeBorder(.tint, lineWidth: isChosen ? 4 : 0) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
                            .accessibilityAddTraits(isChosen ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        } header: {
            Text("Portrait")
        } footer: {
            if photos.isEmpty { Text("Tag them in a photo first, and it can be their portrait.") }
        }
    }

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        if case let .existing(id) = purpose, let current = session.graph[id] {
            person = current
            person.isDeceased = current.hasDied
            birth = DateEntry(current.birth)
            death = DateEntry(current.death)
        }
    }

    private func save() async throws {
        var edited = person
        edited.name = trimmedName
        edited.biography = person.biography.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.birth = birth.date
        edited.death = person.isDeceased ? death.date : nil
        if !person.isDeceased { edited.deathPlace = nil }

        switch purpose {
        case .new:
            try await session.save(edited)
        case let .existing(id):
            // Links and events may have changed on another phone while this sheet was open.
            if let current = session.graph[id] {
                edited.parentIDs = current.parentIDs
                edited.spouseIDs = current.spouseIDs
                edited.events = current.events
                if edited.isHidden, !current.isHidden { return try await session.hide(edited) }
            }
            try await session.save(edited)
        case let .relative(relation, id):
            guard let relative = session.graph[id] else { throw AevumError.unavailable }
            try await session.link(edited, as: relation, of: relative)
        }
    }
}

/// What is typed into a date row, before it is known to be a real date.
struct DateEntry: Equatable {
    var year = ""
    var month: Int?
    var day: Int?

    init(_ date: PartialDate? = nil) {
        guard let date else { return }
        year = String(date.year)
        month = date.month
        day = date.day
    }

    var date: PartialDate? {
        let digits = year.trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty, let number = Int(digits), number <= Calendar(identifier: .gregorian).component(.year, from: Date()) else {
            return nil
        }
        return PartialDate(year: number, month: month, day: month == nil ? nil : day)
    }

    /// Empty is fine. A year is needed before a month means anything.
    var isValid: Bool {
        year.trimmingCharacters(in: .whitespaces).isEmpty ? month == nil : date != nil
    }
}

struct DateEntryRow: View {
    let title: String
    @Binding var entry: DateEntry

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("Year", text: $entry.year)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 52)
                    .accessibilityLabel("\(title), year")
                Picker("\(title), month", selection: $entry.month) {
                    Text("Month").tag(Int?.none)
                    ForEach(1...12, id: \.self) { month in
                        Text(Calendar.current.shortMonthSymbols[month - 1]).tag(Int?.some(month))
                    }
                }
                .labelsHidden()
                if let month = entry.month {
                    Picker("\(title), day", selection: $entry.day) {
                        Text("Day").tag(Int?.none)
                        ForEach(1...PartialDate.days(inMonth: month, year: Int(entry.year) ?? 2000), id: \.self) { day in
                            Text(String(day)).tag(Int?.some(day))
                        }
                    }
                    .labelsHidden()
                }
            }
        }
        .onChange(of: entry) { _, new in
            if new.month == nil, new.day != nil { entry.day = nil }
        }
    }
}
