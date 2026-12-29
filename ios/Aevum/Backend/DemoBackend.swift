#if DEBUG
import UIKit

/// The whole archive in memory: for previews, unit tests and screenshots.
/// It never touches the network and never ships in a release build.
///
/// It follows the same rules as the server where a test depends on them:
/// invitations work once, and an owner cannot walk away from relatives.
@MainActor
final class DemoBackend: ArchiveBackend {
    private(set) var account = Broadcast<Account?>(nil)
    private(set) var allFamilies = Broadcast<[Family]>([])
    private(set) var memberRoles = Broadcast<[String: [Member]]>([:])
    private(set) var openInvitations = Broadcast<[Invitation]>([])
    private(set) var allPeople = Broadcast<[String: [Person]]>([:])
    private(set) var allPhotos = Broadcast<[String: [Photo]]>([:])
    private(set) var plans = Broadcast<[String: FamilyPlan]>([:])
    /// Bytes per family. Tests set it, because nobody wants to add a gigabyte.
    let usage = Broadcast<[String: Int]>([:])
    /// Tests set the times in it, because nobody wants to wait a year.
    let successions = Broadcast<[String: Succession]>([:])
    private(set) var allComments = Broadcast<[String: [Comment]]>([:])
    private(set) var allReports = Broadcast<[String: [Report]]>([:])
    private(set) var allBlocks = Broadcast<[Account.ID: Set<Account.ID>]>([:])
    private var files: [String: Data] = [:]

    /// When set, the next call that writes throws it.
    var nextFailure: AevumError?
    /// When set, no photo can be opened, for this reason.
    var refusesImages: AevumError?
    private(set) var imagesHandedOver = 0
    /// No purchase reaches the server while this is true.
    var failsEveryClaim = false

    init(signedIn: Bool = false, sample: Bool = false) {
        let me = Account(id: "demo-user", displayName: "Elena Marsh")
        if signedIn { account.value = me }
        if sample { loadSample(owner: me) }
    }

    private func failIfAsked() throws {
        if let failure = nextFailure {
            nextFailure = nil
            throw failure
        }
    }

    // MARK: Account

    func accounts() -> AsyncStream<Account?> {
        AsyncStream { continuation in
            account.subscribe { continuation.yield($0) }
        }
    }

    func signIn(with credential: AppleCredential) async throws {
        try failIfAsked()
        let name = credential.fullName.map { PersonNameComponentsFormatter().string(from: $0) } ?? ""
        account.value = Account(id: credential.identityToken, displayName: name)
    }

    func signOut() async throws { account.value = nil }

    func deleteAccount(confirmedBy credential: AppleCredential, includingSharedArchives: Bool) async throws {
        try failIfAsked()
        guard let me = account.value else { throw AevumError.notAllowed }
        guard credential.identityToken == me.id else { throw AevumError.accountMismatch }
        let mine = allFamilies.value.filter { $0.memberIDs.contains(me.id) }
        let owned = mine.filter { $0.ownerID == me.id }
        if !includingSharedArchives, owned.contains(where: { $0.memberIDs.count > 1 }) {
            throw AevumError.ownsSharedArchive
        }
        for family in mine {
            if family.ownerID == me.id {
                allFamilies.value.removeAll { $0.id == family.id }
                allPeople.value[family.id] = nil
                allPhotos.value[family.id] = nil
                memberRoles.value[family.id] = nil
                plans.value[family.id] = nil
                usage.value[family.id] = nil
                allComments.value[family.id] = nil
                allReports.value[family.id] = nil
            } else {
                try await leave(family, as: me)
            }
        }
        for id in allComments.value.keys { allComments.value[id]?.removeAll { $0.authorID == me.id } }
        for id in allReports.value.keys { allReports.value[id]?.removeAll { $0.reporterID == me.id } }
        allBlocks.value[me.id] = nil
        account.value = nil
    }

    // MARK: Comments, reports and blocking

    func comments(in family: Family, for account: Account) -> AsyncThrowingStream<[Comment], Error> {
        stream(allComments) { ($0[family.id] ?? []).filter { !$0.isHidden || family.ownerID == account.id } }
    }

    func add(_ comment: Comment, in family: Family) async throws {
        try failIfAsked()
        allComments.value[family.id, default: []].append(comment)
    }

    func delete(_ comment: Comment) async throws {
        try failIfAsked()
        for id in allComments.value.keys { allComments.value[id]?.removeAll { $0.id == comment.id } }
    }

    func hide(_ comments: [Comment], _ hidden: Bool) async throws {
        let ids = Set(comments.map(\.id))
        for (family, all) in allComments.value {
            allComments.value[family] = all.map { comment in
                var comment = comment
                if ids.contains(comment.id) { comment.isHidden = hidden }
                return comment
            }
        }
    }

    func reports(in family: Family) -> AsyncThrowingStream<[Report], Error> { stream(allReports) { $0[family.id] ?? [] } }

    func send(_ report: Report, in family: Family) async throws {
        try failIfAsked()
        allReports.value[family.id, default: []].append(report)
    }

    func settle(_ report: Report) async throws {
        for id in allReports.value.keys { allReports.value[id]?.removeAll { $0.id == report.id } }
    }

    func blocked(by account: Account) -> AsyncThrowingStream<Set<Account.ID>, Error> {
        stream(allBlocks) { $0[account.id] ?? [] }
    }

    func block(_ member: Account.ID, by account: Account) async throws {
        try failIfAsked()
        allBlocks.value[account.id, default: []].insert(member)
    }

    func unblock(_ member: Account.ID, by account: Account) async throws { allBlocks.value[account.id]?.remove(member) }

    // MARK: Family

    func families(for account: Account) -> AsyncThrowingStream<[Family], Error> {
        stream(allFamilies) { $0.filter { $0.memberIDs.contains(account.id) } }
    }

    func createFamily(named name: String, by account: Account) async throws {
        try failIfAsked()
        allFamilies.value.append(Family(
            id: UUID().uuidString, name: name, ownerID: account.id, ownerName: account.displayName, memberIDs: [account.id]
        ))
    }

    func renameFamily(_ family: Family, to name: String) async throws {
        try failIfAsked()
        change(family) { $0.name = name }
    }

    func members(of family: Family) -> AsyncThrowingStream<[Member], Error> {
        stream(memberRoles) { $0[family.id] ?? [] }
    }

    func remove(_ member: Member, from family: Family) async throws {
        try failIfAsked()
        memberRoles.value[family.id]?.removeAll { $0.id == member.id }
        change(family) { $0.memberIDs.removeAll { $0 == member.id } }
    }

    func handOver(_ family: Family, to member: Member, by account: Account) async throws {
        try failIfAsked()
        guard family.ownerID == account.id else { throw AevumError.notAllowed }
        memberRoles.value[family.id]?.removeAll { $0.id == member.id }
        memberRoles.value[family.id, default: []].append(
            Member(id: account.id, name: account.displayName, role: .editor)
        )
        change(family) {
            $0.ownerID = member.id
            $0.ownerName = member.name
        }
        successions.value[family.id] = nil
    }

    func succession(of family: Family) -> AsyncThrowingStream<Succession?, Error> {
        stream(successions) { $0[family.id] }
    }

    func passOn(_ family: Family, to heir: Account.ID, after silence: Succession.Silence) async throws {
        try failIfAsked()
        successions.value[family.id] = Succession(heirID: heir, silence: silence, lastSeen: Date())
    }

    func stopPassingOn(_ family: Family) async throws {
        try failIfAsked()
        successions.value[family.id] = nil
    }

    func ask(for family: Family, _ wants: Bool) async throws {
        try failIfAsked()
        guard let succession = successions.value[family.id], !wants || succession.canAsk() else { throw AevumError.notAllowed }
        successions.value[family.id]?.askedAt = wants ? Date() : nil
    }

    func takeOver(_ family: Family, by account: Account) async throws {
        try failIfAsked()
        guard let succession = successions.value[family.id], succession.heirID == account.id, succession.canTakeOver()
        else { throw AevumError.notAllowed }
        try await handOver(
            family, to: Member(id: account.id, name: account.displayName, role: .editor),
            by: Account(id: family.ownerID, displayName: family.ownerName)
        )
    }

    func leave(_ family: Family, as account: Account) async throws {
        try failIfAsked()
        guard family.ownerID != account.id else { throw AevumError.notAllowed }
        memberRoles.value[family.id]?.removeAll { $0.id == account.id }
        change(family) { $0.memberIDs.removeAll { $0 == account.id } }
    }

    private func change(_ family: Family, _ edit: (inout Family) -> Void) {
        guard let index = allFamilies.value.firstIndex(where: { $0.id == family.id }) else { return }
        edit(&allFamilies.value[index])
    }

    // MARK: Invitations

    func invitations(to family: Family) -> AsyncThrowingStream<[Invitation], Error> {
        stream(openInvitations) { $0.filter { $0.familyID == family.id } }
    }

    func createInvitation(to family: Family, role: Role, by account: Account) async throws -> Invitation {
        try failIfAsked()
        let invitation = Invitation(
            code: .random(), familyID: family.id, familyName: family.name, role: role,
            createdBy: account.id, expiresAt: Date(timeIntervalSinceNow: 7 * 24 * 60 * 60)
        )
        openInvitations.value.append(invitation)
        return invitation
    }

    func withdraw(_ invitation: Invitation) async throws {
        try failIfAsked()
        openInvitations.value.removeAll { $0.id == invitation.id }
    }

    func invitation(for code: InvitationCode) async throws -> Invitation {
        try failIfAsked()
        guard let found = openInvitations.value.first(where: { $0.code == code && $0.expiresAt > Date() }) else {
            throw AevumError.invitationNotValid
        }
        return found
    }

    func accept(_ invitation: Invitation, as account: Account) async throws {
        _ = try await self.invitation(for: invitation.code)
        openInvitations.value.removeAll { $0.id == invitation.id }
        memberRoles.value[invitation.familyID, default: []].append(
            Member(id: account.id, name: account.displayName, role: invitation.role)
        )
        if let family = allFamilies.value.first(where: { $0.id == invitation.familyID }) {
            change(family) { $0.memberIDs.append(account.id) }
        }
    }

    // MARK: The family plan

    func plan(of family: Family) -> AsyncThrowingStream<FamilyPlan?, Error> {
        stream(plans) { $0[family.id] }
    }

    /// What Apple signs is plain JSON between two dots. The real server checks the
    /// signature too, which nothing in memory could.
    private struct SignedPurchase: Decodable {
        let expiresDate: Double
    }

    func claim(_ signedTransaction: String, for family: Family, by account: Account) async throws {
        if failsEveryClaim { throw AevumError.offline }
        let parts = signedTransaction.split(separator: ".")
        guard parts.count == 3 else { throw AevumError.purchaseRefused }
        var body = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        guard
            let data = Data(base64Encoded: body),
            let purchase = try? JSONDecoder().decode(SignedPurchase.self, from: data)
        else { throw AevumError.purchaseRefused }
        plans.value[family.id] = FamilyPlan(
            expiresAt: Date(timeIntervalSince1970: purchase.expiresDate / 1000), renews: true, payerID: account.id
        )
    }

    // MARK: People

    func people(in family: Family, for account: Account) -> AsyncThrowingStream<[Person], Error> {
        stream(allPeople) { ($0[family.id] ?? []).filter { !$0.isHidden || family.ownerID == account.id } }
    }

    func save(_ people: [Person], new: Set<String>, in family: Family, by account: Account) async throws {
        try failIfAsked()
        var current = allPeople.value[family.id] ?? []
        for person in people {
            if let index = current.firstIndex(where: { $0.id == person.id }) {
                current[index] = person
            } else {
                current.append(person)
            }
        }
        allPeople.value[family.id] = current
    }

    /// For the screenshot of what only the owner sees.
    func hideSomebody() {
        for (family, people) in allPeople.value {
            allPeople.value[family] = people.map { person in
                var person = person
                if person.id == "clara" { person.isHidden = true }
                return person
            }
        }
    }

    func hide(_ person: Person, with items: [Photo], in family: Family) async throws {
        for var item in items {
            item.isHidden = true
            try await update(item)
        }
        try await save([person], new: [], in: family, by: Account(id: family.ownerID, displayName: family.ownerName))
    }

    func delete(_ person: Person, saving changed: [Person], untagging photos: [Photo], in family: Family) async throws {
        try failIfAsked()
        var current = allPeople.value[family.id] ?? []
        for other in changed {
            if let index = current.firstIndex(where: { $0.id == other.id }) { current[index] = other }
        }
        current.removeAll { $0.id == person.id }
        allPeople.value[family.id] = current
        for var photo in photos {
            photo.untag(person.id)
            try await update(photo)
        }
    }

    // MARK: Photos

    func photos(in family: Family, for account: Account) -> AsyncThrowingStream<[Photo], Error> {
        stream(allPhotos) { ($0[family.id] ?? []).filter { !$0.isHidden || family.ownerID == account.id }.sorted { $0.addedAt > $1.addedAt } }
    }

    func usedBytes(in family: Family) -> AsyncThrowingStream<Int, Error> {
        stream(usage) { $0[family.id] ?? 0 }
    }

    func add(_ file: PreparedFile, _ draft: PhotoDraft, to family: Family, by account: Account) async throws {
        try failIfAsked()
        let used = usage.value[family.id, default: 0] + file.data.count
        guard used <= StorageAllowance.bytes(with: plans.value[family.id]) else { throw AevumError.notAllowed }
        usage.value[family.id] = used
        let id = UUID().uuidString
        let path = "families/\(family.id)/media/\(id)/original/\(file.name)"
        files[path] = file.data
        allPhotos.value[family.id, default: []].append(Photo(
            id: id, caption: draft.caption, story: draft.story, personIDs: draft.personIDs,
            takenAt: draft.takenAt ?? (draft.record == nil ? file.takenAt : nil), place: draft.place,
            record: draft.record, sound: draft.sound, repairOf: draft.repairOf, isHidden: draft.isHidden, addedAt: Date(), addedBy: account.id,
            bytes: file.data.count, originalPath: path
        ))
    }

    func update(_ photo: Photo) async throws {
        try failIfAsked()
        for (family, photos) in allPhotos.value {
            if let index = photos.firstIndex(where: { $0.id == photo.id }) {
                allPhotos.value[family]?[index] = photo
            }
        }
    }

    func delete(_ photo: Photo, from family: Family) async throws {
        try failIfAsked()
        if let kept = allPhotos.value[family.id]?.first(where: { $0.id == photo.id }) {
            usage.value[family.id, default: 0] -= kept.bytes
        }
        for family in allPhotos.value.keys { allPhotos.value[family]?.removeAll { $0.id == photo.id } }
        if let path = photo.originalPath { files[path] = nil }
    }

    func imageData(at path: String) async throws -> Data {
        if let refusesImages { throw refusesImages }
        guard let data = files[path] else { throw AevumError.unavailable }
        imagesHandedOver += 1
        return data
    }

    private func stream<Value, Output>(
        _ source: Broadcast<Value>,
        _ transform: @escaping (Value) -> Output
    ) -> AsyncThrowingStream<Output, Error> {
        AsyncThrowingStream { continuation in
            source.subscribe { continuation.yield(transform($0)) }
        }
    }

    // MARK: A made-up family

    private func loadSample(owner: Account) {
        let family = Family(
            id: "demo-family", name: "The Marsh Family", ownerID: owner.id, ownerName: owner.displayName,
            memberIDs: [owner.id, "demo-theo", "demo-ruth"]
        )
        allFamilies.value = [family]
        memberRoles.value = [family.id: [
            Member(id: "demo-theo", name: "Theo Marsh", role: .editor),
            Member(id: "demo-ruth", name: "Ruth Calder", role: .viewer),
        ]]

        func person(
            _ id: String, _ name: String, _ birth: String?, _ death: String? = nil,
            parents: [String] = [], partner: String? = nil, story: String = "", photo: String? = nil
        ) -> Person {
            var person = Person(id: id, name: name)
            person.birth = birth.flatMap { PartialDate($0) }
            person.death = death.flatMap { PartialDate($0) }
            person.isDeceased = death != nil
            person.parentIDs = parents
            person.spouseIDs = partner.map { [$0] } ?? []
            person.biography = story
            person.photoID = photo
            return person
        }
        var people = [
            person("arthur", "Arthur Marsh", "1928-03-14", "2009", partner: "ines",
                   story: "Kept bees behind the house and wrote down the weather every morning for forty years.", photo: "photo-1"),
            person("ines", "Ines Marsh", "1931", "2015-11-02", partner: "arthur", photo: "photo-2"),
            person("walter", "Walter Calder", "1925", "1998", partner: "june"),
            person("june", "June Calder", "1930-06", "2020", partner: "walter"),
            person("david", "David Marsh", "1956-08-21", parents: ["arthur", "ines"], partner: "ruth", photo: "photo-3"),
            person("clara", "Clara Marsh", "1959", parents: ["arthur", "ines"]),
            person("ruth", "Ruth Calder", "1958-02-03", parents: ["walter", "june"], partner: "david"),
            person("elena", "Elena Marsh", "1984-05-30", parents: ["david", "ruth"], partner: "sam", photo: "photo-4"),
            person("theo", "Theo Marsh", "1987", parents: ["david", "ruth"]),
            person("sam", "Sam Okoye", "1983", partner: "elena"),
            person("noor", "Noor Marsh Okoye", "2014", parents: ["elena", "sam"]),
            person("ivo", "Ivo Marsh Okoye", "2017-12", parents: ["elena", "sam"]),
        ]
        let whitby = Place(name: "Whitby, North Yorkshire, England", latitude: 54.486, longitude: -0.613)
        let cadiz = Place(name: "Cádiz, Spain", latitude: 36.529, longitude: -6.292)
        let hull = Place(name: "Hull, East Yorkshire, England", latitude: 53.744, longitude: -0.333)
        let lagos = Place(name: "Lagos, Nigeria", latitude: 6.455, longitude: 3.394)
        func change(_ id: String, _ edit: (inout Person) -> Void) {
            if let index = people.firstIndex(where: { $0.id == id }) { edit(&people[index]) }
        }
        change("arthur") { $0.birthPlace = whitby }
        change("ines") {
            $0.birthPlace = cadiz
            $0.deathPlace = hull
            $0.events = [
                LifeEvent(id: "ines-1", title: "Took the train north", date: PartialDate("1951-09"), place: cadiz),
                LifeEvent(id: "ines-2", title: "Married Arthur", date: PartialDate("1954-05-22"), place: whitby),
            ]
        }
        change("david") {
            $0.birthPlace = whitby
            $0.events = [
                LifeEvent(id: "david-1", title: "Started at the shipyard", date: PartialDate("1974"), place: hull),
                LifeEvent(id: "david-2", title: "Won the village bicycle race"),
            ]
        }
        change("sam") { $0.birthPlace = lagos }
        allPeople.value = [family.id: people]

        let samples: [(caption: String, people: [String], year: Int, month: Int, hue: CGFloat, symbol: String)] = [
            ("Arthur with the bees", ["arthur"], 1962, 6, 0.12, "leaf.fill"),
            ("Ines at the station", ["ines"], 1951, 9, 0.58, "tram.fill"),
            ("David's first bicycle", ["david"], 1963, 6, 0.33, "bicycle"),
            ("Elena on the ferry", ["elena"], 1991, 8, 0.55, "ferry.fill"),
            ("Christmas at Clara's", ["clara", "david", "ruth"], 1991, 12, 0.98, "gift.fill"),
            ("The old kitchen", [], 1974, 3, 0.08, "house.fill"),
            ("Theo's birthday", ["theo", "elena"], 1993, 4, 0.80, "birthday.cake.fill"),
            ("Noor finds a shell", ["noor", "sam"], 2019, 8, 0.50, "beach.umbrella.fill"),
            ("Ivo and the snowman", ["ivo"], 2021, 12, 0.62, "snowflake"),
        ]
        var photos: [Photo] = []
        for (index, sample) in samples.enumerated() {
            let id = "photo-\(index + 1)"
            let path = "families/\(family.id)/media/\(id)/original/photo.jpg"
            files[path] = Self.picture(hue: sample.hue, symbol: sample.symbol, tall: index.isMultiple(of: 3))
            photos.append(Photo(
                id: id,
                caption: sample.caption,
                personIDs: sample.people,
                faces: index == 4 ? [
                    FaceTag(personID: "clara", area: CGRect(x: 0.2, y: 0.3, width: 0.16, height: 0.2)),
                    FaceTag(personID: "david", area: CGRect(x: 0.6, y: 0.25, width: 0.16, height: 0.2)),
                ] : [],
                takenAt: Calendar.current.date(from: DateComponents(year: sample.year, month: sample.month, day: 12)),
                place: [0: whitby, 1: cadiz, 3: hull][index],
                addedAt: Date(timeIntervalSinceNow: Double(-index) * 3600),
                addedBy: owner.id,
                status: .processed,
                originalPath: path
            ))
        }
        for page in 1...2 {
            let path = "families/\(family.id)/media/letter-\(page)/original/photo.jpg"
            files[path] = Self.letter(page: page)
            photos.append(Photo(
                id: "letter-\(page)", caption: "Ines writes home",
                story: page == 1 ? "Dear Mother, the sea here is grey and the people are kind." : "",
                personIDs: ["ines"],
                takenAt: Calendar.current.date(from: DateComponents(year: 1951, month: 10, day: 3)), place: whitby,
                record: RecordPage(recordID: "letter", kind: .letter, number: page),
                addedAt: Date(timeIntervalSinceNow: -86400), addedBy: owner.id, status: .processed, originalPath: path
            ))
        }
        let story = "families/\(family.id)/media/story/original/story.m4a"
        files[story] = Self.hum(seconds: 2)
        photos.append(Photo(
            id: "story", caption: "The winter the bees survived",
            story: "We carried the hives into the kitchen, all four of them, and your grandmother never said a word.",
            personIDs: ["arthur", "david"], sound: Sound(seconds: 74, photoID: "photo-1"),
            addedAt: Date(timeIntervalSinceNow: -7200), addedBy: "demo-theo", status: .processed, originalPath: story
        ))
        allPhotos.value = [family.id: photos]
        allComments.value = [family.id: [
            Comment(id: "comment-1", subject: .item("photo-5"), text: "I remember this one! Clara had been baking for three days.",
                    authorID: "demo-ruth", addedAt: Date(timeIntervalSinceNow: -2 * 24 * 60 * 60)),
            Comment(id: "comment-2", subject: .item("photo-5"), text: "And the cat ate the ham.",
                    authorID: "demo-theo", addedAt: Date(timeIntervalSinceNow: -26 * 60 * 60)),
        ]]
        usage.value = [family.id: 1_640_000_000]
        plans.value = [family.id: FamilyPlan(
            expiresAt: Date(timeIntervalSinceNow: 200 * 24 * 60 * 60), renews: true, payerID: owner.id
        )]
        openInvitations.value = [Invitation(
            code: InvitationCode(rawValue: "7KQ2M9XWT4HB6RNP")!, familyID: family.id, familyName: family.name,
            role: .viewer, createdBy: owner.id, expiresAt: Date(timeIntervalSinceNow: 5 * 24 * 60 * 60)
        )]
    }

    /// A quiet tone, as the plainest sound file there is.
    private static func hum(seconds: Int) -> Data {
        let rate = 8000
        let samples = (0..<rate * seconds).map { Int16(3000 * sin(Double($0) * 2 * .pi * 220 / Double(rate))) }
        func bytes<Number: FixedWidthInteger>(_ number: Number) -> Data { withUnsafeBytes(of: number.littleEndian) { Data($0) } }
        var file = Data("RIFF".utf8) + bytes(UInt32(36 + samples.count * 2)) + Data("WAVEfmt ".utf8)
        file += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(rate))
        file += bytes(UInt32(rate * 2)) + bytes(UInt16(2)) + bytes(UInt16(16))
        file += Data("data".utf8) + bytes(UInt32(samples.count * 2))
        for sample in samples { file += bytes(sample) }
        return file
    }

    private static func letter(page: Int) -> Data {
        let size = CGSize(width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
            UIColor(red: 0.95, green: 0.91, blue: 0.80, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let words = page == 1
                ? "Whitby, 3 October 1951\n\nDear Mother,\n\nthe sea here is grey\nand the people are kind."
                : "Arthur has shown me\nhis bees.\n\nYour loving daughter,\nInes"
            let font = UIFont(name: "SnellRoundhand", size: 40) ?? .italicSystemFont(ofSize: 36)
            words.draw(in: CGRect(x: 60, y: 90, width: 500, height: 640), withAttributes: [
                .font: font, .foregroundColor: UIColor(red: 0.16, green: 0.18, blue: 0.35, alpha: 1),
            ])
        }
    }

    private static func picture(hue: CGFloat, symbol: String, tall: Bool) -> Data {
        let size = tall ? CGSize(width: 600, height: 800) : CGSize(width: 800, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
            let colors = [
                UIColor(hue: hue, saturation: 0.35, brightness: 0.92, alpha: 1).cgColor,
                UIColor(hue: hue, saturation: 0.55, brightness: 0.55, alpha: 1).cgColor,
            ]
            let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
            context.cgContext.drawLinearGradient(
                gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: []
            )
            let configuration = UIImage.SymbolConfiguration(pointSize: 200, weight: .light)
            if let image = UIImage(systemName: symbol, withConfiguration: configuration)?
                .withTintColor(.white.withAlphaComponent(0.85), renderingMode: .alwaysOriginal) {
                image.draw(at: CGPoint(x: (size.width - image.size.width) / 2, y: (size.height - image.size.height) / 2))
            }
        }
    }
}

/// A value that tells everybody listening when it changes.
@MainActor
final class Broadcast<Value> {
    var value: Value { didSet { listeners.forEach { $0(value) } } }
    private var listeners: [(Value) -> Void] = []

    init(_ value: Value) { self.value = value }

    func subscribe(_ listener: @escaping (Value) -> Void) {
        listeners.append(listener)
        listener(value)
    }
}
#endif
