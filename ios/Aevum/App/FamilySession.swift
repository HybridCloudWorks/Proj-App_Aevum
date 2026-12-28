import Foundation
import Observation

/// Everything on screen about one family, kept up to date by the backend.
@MainActor
@Observable
final class FamilySession {
    struct Upload: Identifiable {
        let id = UUID()
        let file: PreparedFile
        let draft: PhotoDraft
        var failure: AevumError?
    }

    let account: Account
    let backend: any ArchiveBackend
    var family: Family {
        // The owner sees more than relatives do, so a new one has to ask again.
        didSet {
            guard family.ownerID != oldValue.ownerID, !tasks.isEmpty else { return }
            if !isOwner { Task { [family] in await SilenceReminder.plan(for: nil, of: family) } }
            start()
        }
    }

    private(set) var graph = FamilyGraph([])
    private(set) var layout = TreeLayout(FamilyGraph([]))
    /// Every file the family keeps.
    private(set) var items: [Photo] = []
    /// Those that are photos, and not pages of a document or recordings.
    private(set) var photos: [Photo] = []
    private(set) var records: [FamilyRecord] = []
    /// Recordings of somebody telling a story, newest first.
    private(set) var stories: [Photo] = []
    private(set) var collaborators: [Member] = []
    private(set) var invitations: [Invitation] = []
    private(set) var plan: FamilyPlan?
    private(set) var succession: Succession?
    /// When a relative asked for the archive while its owner was away.
    var askedWhileAway: Date?
    private(set) var uploads: [Upload] = []
    private(set) var usedBytes = 0
    private(set) var hasLoadedPeople = false
    private(set) var hasLoadedPhotos = false
    private(set) var hasLoadedPlan = false
    private(set) var hasLoadedUsage = false
    /// Set when a live update stops, so the screen can say it may be out of date.
    private(set) var problem: AevumError?

    private var tasks: [Task<Void, Never>] = []
    private var invitationTask: Task<Void, Never>?
    private var isOwnerHere = false
    private var isShowingUp = false

    init(family: Family, account: Account, backend: any ArchiveBackend) {
        self.family = family
        self.account = account
        self.backend = backend
    }

    // MARK: Who I am here

    var role: Role {
        if family.ownerID == account.id { return .owner }
        return collaborators.first { $0.id == account.id }?.role ?? .viewer
    }

    var canEdit: Bool { role.canEdit }
    var isOwner: Bool { role == .owner }
    /// Pays for the family right now.
    var isPayer: Bool { plan.map { $0.payerID == account.id && $0.isActive() } ?? false }

    /// The owner first, then everybody else by name.
    var members: [Member] {
        [Member(id: family.ownerID, name: family.ownerName, role: .owner)]
            + collaborators.filter { $0.id != family.ownerID }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var people: [Person] { graph.people }

    // MARK: Live updates

    func start() {
        stop()
        problem = nil
        tasks = [
            watch({ [account] in $0.people(in: $1, for: account) }) { session, people in
                session.graph = FamilyGraph(people)
                session.layout = TreeLayout(session.graph)
                session.hasLoadedPeople = true
            },
            watch({ [account] in $0.photos(in: $1, for: account) }) { session, photos in
                session.items = photos.filter(\.isVisible)
                session.photos = session.items.filter { $0.record == nil && $0.sound == nil && $0.repairOf == nil }
                session.stories = session.items.filter { $0.sound != nil }.sorted { $0.addedAt > $1.addedAt }
                session.records = FamilyRecord.gather(session.items)
                if !session.hasLoadedPhotos { session.clearAbandonedUploads(photos) }
                session.hasLoadedPhotos = true
            },
            watch({ $0.usedBytes(in: $1) }) { session, bytes in
                session.usedBytes = bytes
                session.hasLoadedUsage = true
            },
            watch({ $0.members(of: $1) }) { session, members in
                session.collaborators = members
                session.watchInvitationsIfOwner()
            },
            watch({ $0.plan(of: $1) }) { session, plan in
                session.plan = plan
                session.hasLoadedPlan = true
            },
            watchSuccession(),
        ]
        watchInvitationsIfOwner()
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        invitationTask?.cancel()
        invitationTask = nil
    }

    private func watch<Value>(
        _ source: @escaping @MainActor (any ArchiveBackend, Family) -> AsyncThrowingStream<Value, Error>,
        _ apply: @escaping @MainActor (FamilySession, Value) -> Void
    ) -> Task<Void, Never> {
        let backend = backend
        let family = family
        return Task { [weak self] in
            do {
                for try await value in source(backend, family) {
                    guard let self, !Task.isCancelled else { return }
                    apply(self, value)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.problem = error as? AevumError ?? .unavailable
            }
        }
    }

    /// Most relatives get no answer here, and that is not a problem to show them.
    private func watchSuccession() -> Task<Void, Never> {
        let backend = backend
        let family = family
        return Task { [weak self] in
            do {
                for try await succession in backend.succession(of: family) {
                    guard let self, !Task.isCancelled else { return }
                    self.succession = succession
                    if isOwner { await SilenceReminder.plan(for: succession, of: self.family) }
                    await showUp()
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.succession = nil
            }
        }
    }

    /// Only the owner may list invitations, and ownership can change hands.
    private func watchInvitationsIfOwner() {
        if isOwner, invitationTask == nil {
            invitationTask = watch({ $0.invitations(to: $1) }) { session, invitations in
                session.invitations = invitations.sorted { $0.expiresAt < $1.expiresAt }
            }
        } else if !isOwner {
            invitationTask?.cancel()
            invitationTask = nil
            invitations = []
        }
    }

    // MARK: Passing it on

    var heir: Member? { succession.flatMap { plan in members.first { $0.id == plan.heirID && $0.role != .owner } } }
    var isHeir: Bool { succession?.heirID == account.id }

    /// The owner's name as the tree of members shows it, which Apple may not give.
    private var me: Account { Account(id: account.id, displayName: members.first { $0.id == account.id }?.name ?? account.displayName) }

    func passOn(to heir: Account.ID?, after silence: Succession.Silence) async throws {
        if let heir {
            try await backend.passOn(family, to: heir, after: silence)
        } else {
            try await backend.stopPassingOn(family)
        }
    }

    func ask(for wants: Bool) async throws { try await backend.ask(for: family, wants) }
    func takeOver() async throws { try await backend.takeOver(family, by: me) }

    /// The owner opened the archive, so it stays theirs. Call it only when they did:
    /// not while it is locked, and not for something that runs in the background.
    func ownerIsHere() async {
        isOwnerHere = true
        await showUp()
    }

    private func showUp() async {
        guard isOwnerHere, isOwner, let succession, succession.needsSign(), !isShowingUp else { return }
        isShowingUp = true
        defer { isShowingUp = false }
        if let asked = succession.askedAt { askedWhileAway = asked }
        // Without a connection it goes out the next time the app opens.
        try? await backend.passOn(family, to: succession.heirID, after: succession.silence)
    }

    // MARK: People

    func save(_ person: Person) async throws {
        try await backend.save([person], new: graph[person.id] == nil ? [person.id] : [], in: family, by: account)
    }

    /// Links two people, creating the relative first when they are new.
    func link(_ relative: Person, as relation: FamilyGraph.Relation, of person: Person) async throws {
        let changed = graph.linking(relative, as: relation, of: person)
        let new = Set(changed.map(\.id).filter { graph[$0] == nil })
        try await backend.save(changed, new: new, in: family, by: account)
    }

    func unlink(_ relative: Person, as relation: FamilyGraph.Relation, of person: Person) async throws {
        try await backend.save(graph.unlinking(relative, as: relation, of: person), new: [], in: family, by: account)
    }

    /// Photos and records that go out of sight together with this person.
    func itemsToHide(with person: Person) -> [Photo] { graph.itemsToHide(with: person, among: items) }

    func hide(_ person: Person) async throws {
        var person = person
        person.isHidden = true
        try await backend.hide(person, with: itemsToHide(with: person), in: family)
    }

    func delete(_ person: Person) async throws {
        try await backend.delete(
            person,
            saving: graph.recordsChangedByRemoving(person.id),
            untagging: items.filter { $0.personIDs.contains(person.id) },
            in: family
        )
    }

    var hiddenCount: Int { people.filter(\.isHidden).count + items.filter(\.isHidden).count }

    // MARK: Photos

    func photos(of person: Person) -> [Photo] {
        photos.filter { $0.personIDs.contains(person.id) }
    }

    func records(of person: Person) -> [FamilyRecord] {
        records.filter { $0.personIDs.contains(person.id) }
    }

    func stories(of person: Person) -> [Photo] { stories.filter { $0.personIDs.contains(person.id) } }
    func stories(about photo: Photo) -> [Photo] { stories.filter { $0.sound?.photoID == photo.id } }

    func portrait(of person: Person) -> Photo? {
        person.photoID.flatMap { id in photos.first { $0.id == id } }
    }

    private func repairs(of photo: Photo) -> [Photo] { items.filter { $0.repairOf == photo.id } }

    /// The repaired copy, if somebody made one.
    func repair(of photo: Photo) -> Photo? { repairs(of: photo).max { $0.addedAt < $1.addedAt } }

    /// Saves what is known about a photo. A repaired copy is never seen by more people
    /// than the photo itself.
    func update(_ photo: Photo) async throws {
        for var repair in repairs(of: photo) where repair.isHidden != photo.isHidden {
            repair.isHidden = photo.isHidden
            try await backend.update(repair)
        }
        try await backend.update(photo)
    }

    /// The new copy takes the place of an earlier one. The original stays.
    func keep(_ file: PreparedImage, asRepairOf photo: Photo) async throws {
        guard hasRoom(for: file) else { throw AevumError.archiveFull }
        let earlier = repairs(of: photo)
        let draft = PhotoDraft(caption: photo.caption, takenAt: photo.takenAt, repairOf: photo.id, isHidden: photo.isHidden)
        try await backend.add(PreparedFile(file), draft, to: family, by: account)
        for repair in earlier { try await backend.delete(repair, from: family) }
    }

    func removeRepair(of photo: Photo) async throws {
        for repair in repairs(of: photo) { try await backend.delete(repair, from: family) }
    }

    var allowance: Int { StorageAllowance.bytes(with: plan) }
    var isOverAllowance: Bool { usedBytes > allowance }

    /// While the numbers are on their way, the server is the one to say no.
    func hasRoom(for bytes: Int) -> Bool {
        guard hasLoadedUsage, hasLoadedPlan else { return true }
        return usedBytes + bytes <= allowance
    }

    func hasRoom(for image: PreparedImage) -> Bool { hasRoom(for: image.data.count) }

    func delete(_ photo: Photo) async throws {
        for repair in repairs(of: photo) { try await backend.delete(repair, from: family) }
        try await backend.delete(photo, from: family)
    }

    /// An app that was closed in the middle of an upload leaves a record nobody can
    /// see, and it takes up space. Another device may still be busy with a recent one.
    private func clearAbandonedUploads(_ photos: [Photo]) {
        let abandoned = photos.filter {
            $0.status == .uploading && $0.addedBy == account.id && $0.addedAt < Date(timeIntervalSinceNow: -60 * 60)
        }
        guard !abandoned.isEmpty else { return }
        Task { for photo in abandoned { try? await delete(photo) } }
    }

    /// One page after the other, so they arrive in order.
    func addRecord(_ pages: [PreparedImage], _ draft: PhotoDraft, kind: RecordKind) async {
        let id = UUID().uuidString.lowercased()
        for (index, page) in pages.enumerated() {
            var draft = draft
            if index > 0 { draft.story = "" }
            draft.record = RecordPage(recordID: id, kind: kind, number: index + 1)
            await upload(PreparedFile(page), draft)
        }
    }

    func upload(_ image: PreparedImage) async { await upload(PreparedFile(image), PhotoDraft()) }

    func upload(_ file: PreparedFile, _ draft: PhotoDraft) async {
        let upload = Upload(file: file, draft: draft)
        uploads.append(upload)
        await send(upload)
    }

    func retry(_ upload: Upload) async {
        guard let index = uploads.firstIndex(where: { $0.id == upload.id }) else { return }
        uploads[index].failure = nil
        await send(upload)
    }

    func discard(_ upload: Upload) {
        uploads.removeAll { $0.id == upload.id }
    }

    private func send(_ upload: Upload) async {
        do {
            guard hasRoom(for: upload.file.data.count) else { throw AevumError.archiveFull }
            try await backend.add(upload.file, upload.draft, to: family, by: account)
            uploads.removeAll { $0.id == upload.id }
        } catch {
            guard let index = uploads.firstIndex(where: { $0.id == upload.id }) else { return }
            let failure = error as? AevumError ?? .unavailable
            // A relative can take the last space in the same moment.
            uploads[index].failure = failure == .notAllowed && !hasRoom(for: upload.file.data.count) ? .archiveFull : failure
        }
    }
}
