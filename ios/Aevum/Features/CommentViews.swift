import SwiftUI

/// What relatives say about something, and a place to answer.
struct CommentsSection: View {
    let subject: Subject

    @Environment(FamilySession.self) private var session
    @State private var runner = ActionRunner()
    @State private var text = ""

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(session.comments(about: subject)) { CommentRow(comment: $0) }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Add a comment", text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 18))
                    .onChange(of: text) { _, new in
                        if new.count > Comment.maximumLength { text = String(new.prefix(Comment.maximumLength)) }
                    }
                Button("Send", systemImage: "arrow.up.circle.fill") {
                    Task { if await runner.run({ try await session.comment(words, about: subject) }) { text = "" } }
                }
                .labelStyle(.iconOnly)
                .font(.title)
                .buttonStyle(.plain)
                .foregroundStyle(words.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                .disabled(words.isEmpty || runner.isRunning)
            }
        }
        .errorAlert(runner)
    }
}

private struct CommentRow: View {
    let comment: Comment

    @Environment(FamilySession.self) private var session
    @State private var runner = ActionRunner()

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.name(of: comment.authorID)).font(.subheadline.weight(.semibold))
                    Text(comment.addedAt, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.secondary)
                }
                Text(comment.text).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Menu("More", systemImage: "ellipsis") {
                if session.isOwner || comment.authorID == session.account.id {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        Task { await runner.run { try await session.backend.delete(comment) } }
                    }
                }
                ReportButtons(target: .comment(comment.id), by: comment.authorID)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .frame(minWidth: 32, minHeight: 32)
        }
        .errorAlert(runner)
    }
}

/// For somebody else's things: tell the owner, or don't hear from that relative again.
struct ReportButtons: View {
    let target: Report.Target
    /// Nil where nobody in particular did it.
    var by: Account.ID?

    @Environment(FamilySession.self) private var session

    var body: some View {
        if by != session.account.id {
            Button("Report", systemImage: "exclamationmark.bubble") { session.reporting = target }
            if let by, session.members.contains(where: { $0.id == by }) {
                Button("Block \(session.name(of: by))", systemImage: "hand.raised") { session.blocking = by }
            }
        }
    }
}

/// The same choices below a photo, a record or a person.
struct ReportMenu: View {
    let target: Report.Target
    var by: Account.ID?

    @Environment(FamilySession.self) private var session

    var body: some View {
        if by != session.account.id {
            Menu("Report or block", systemImage: "exclamationmark.bubble") { ReportButtons(target: target, by: by) }
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// Shows the report form and the question before blocking, wherever they were asked for.
    func reportsAndBlocks() -> some View { modifier(ReportsAndBlocks()) }
}

private struct ReportsAndBlocks: ViewModifier {
    @Environment(FamilySession.self) private var session
    @State private var runner = ActionRunner()

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { session.reporting != nil }, set: { if !$0 { session.reporting = nil } })) {
                if let target = session.reporting { ReportView(target: target) }
            }
            .confirmationDialog(
                session.blocking.map { "Block \(session.name(of: $0))?" } ?? "",
                isPresented: Binding(get: { session.blocking != nil }, set: { if !$0 { session.blocking = nil } }),
                titleVisibility: .visible,
                presenting: session.blocking
            ) { member in
                Button("Block", role: .destructive) {
                    Task { await runner.run { try await session.backend.block(member, by: session.account) } }
                }
            } message: { _ in
                Text("You won't see their comments or anything they add. They aren't told, and the rest of the family still sees it. You can undo this in Sharing.")
            }
            .errorAlert(runner)
    }
}

private struct ReportView: View {
    let target: Report.Target

    @Environment(FamilySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var reason = Report.Reason.hurtful
    @State private var note = ""
    @State private var isSent = false

    var body: some View {
        NavigationStack {
            Form {
                if isSent {
                    ContentUnavailableView(
                        "Thank you",
                        systemImage: "checkmark.circle",
                        description: Text("\(session.name(of: session.family.ownerID)) will see your report and decide what to do.")
                    )
                } else {
                    Section("What's wrong with it?") {
                        Picker("Reason", selection: $reason) {
                            ForEach(Report.Reason.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    Section {
                        TextField("Anything else to say?", text: $note, axis: .vertical).lineLimit(2...6)
                            .onChange(of: note) { _, new in
                                if new.count > Report.maximumLength { note = String(new.prefix(Report.maximumLength)) }
                            }
                    } footer: {
                        Text("Only the owner of the archive sees this.")
                    }
                }
            }
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isSent ? "Close" : "Cancel", systemImage: "xmark") { dismiss() }
                }
                if !isSent {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send", systemImage: "paperplane") {
                            Task { isSent = await runner.run { try await session.report(target, reason, note) } }
                        }
                    }
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
    }
}

/// In Sharing: what relatives reported, for the owner to settle.
struct ReportsSection: View {
    @Environment(FamilySession.self) private var session
    @State private var runner = ActionRunner()

    var body: some View {
        if session.isOwner, !session.reports.isEmpty {
            Section {
                ForEach(session.reports) { report in row(report) }
            } header: {
                Text("Reported").errorAlert(runner)
            } footer: {
                Text("Nobody but you sees what was reported, and by whom.")
            }
        }
    }

    private func row(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.title(of: report.target)).lineLimit(3)
            Text("\(report.reason.title), says \(session.name(of: report.reporterID))").font(.subheadline).foregroundStyle(.secondary)
            if !report.note.isEmpty { Text(report.note).font(.subheadline) }
            HStack {
                switch report.target {
                case let .item(id) where session.exists(report.target):
                    NavigationLink("Look at it") { ItemView(itemID: id) }
                case let .person(id) where session.exists(report.target):
                    NavigationLink("Look at them") { PersonView(personID: id) }
                case .comment where session.exists(report.target):
                    Button("Delete the comment", role: .destructive) {
                        Task { await runner.run { try await session.deleteComment(in: report) } }
                    }
                default:
                    Text("It's gone already").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Settled") { Task { await runner.run { try await session.backend.settle(report) } } }
            }
            .buttonStyle(.borderless)
        }
    }
}

/// In Sharing: whom somebody blocked, to take it back.
struct BlockedSection: View {
    @Environment(FamilySession.self) private var session
    @State private var runner = ActionRunner()

    var body: some View {
        let blocked = session.members.filter { session.blocked.contains($0.id) }
        if !blocked.isEmpty {
            Section {
                ForEach(blocked) { member in
                    LabeledContent(member.name.isEmpty ? "A relative" : member.name) {
                        Button("Unblock") {
                            Task { await runner.run { try await session.backend.unblock(member.id, by: session.account) } }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Blocked by you").errorAlert(runner)
            }
        }
    }
}

/// Opens whatever a stored file belongs to: a photo, a record or a story.
struct ItemView: View {
    let itemID: Photo.ID

    @Environment(FamilySession.self) private var session

    var body: some View {
        if let record = session.records.first(where: { $0.pages.contains { $0.id == itemID } }) {
            RecordView(recordID: record.id)
        } else if let story = session.stories.first(where: { $0.id == itemID }) {
            List {
                Section { StoryRow(story: story) }
                Section("Comments") { CommentsSection(subject: .item(story.id)) }
                ReportMenu(target: .item(story.id), by: story.addedBy)
            }
            .navigationTitle(story.caption.isEmpty ? "Voice story" : story.caption)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            PhotoView(photoID: itemID)
        }
    }
}
