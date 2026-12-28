import Foundation

/// What Sign in with Apple hands over.
struct AppleCredential: Sendable {
    var identityToken: String
    var rawNonce: String?
    var authorizationCode: String?
    var fullName: PersonNameComponents?
}

/// Everything the app needs from a server, in the app's own terms.
///
/// Screens and models only know this protocol. Google's Firebase is one
/// implementation (`FirebaseBackend`); another host could take its place without
/// touching a screen. `DemoBackend` keeps everything in memory for previews,
/// tests and screenshots.
@MainActor
protocol ArchiveBackend: AnyObject {
    // Account
    func accounts() -> AsyncStream<Account?>
    func signIn(with credential: AppleCredential) async throws
    func signOut() async throws
    /// Deletes the account and everything only this person uses. Throws
    /// `ownsSharedArchive` before touching anything when relatives still use an
    /// archive this person owns, unless `includingSharedArchives` is true.
    func deleteAccount(confirmedBy credential: AppleCredential, includingSharedArchives: Bool) async throws

    // Family and who can open it
    func families(for account: Account) -> AsyncThrowingStream<[Family], Error>
    func createFamily(named name: String, by account: Account) async throws
    func renameFamily(_ family: Family, to name: String) async throws
    func members(of family: Family) -> AsyncThrowingStream<[Member], Error>
    func remove(_ member: Member, from family: Family) async throws
    func handOver(_ family: Family, to member: Member, by account: Account) async throws
    func leave(_ family: Family, as account: Account) async throws

    // Invitations
    func invitations(to family: Family) -> AsyncThrowingStream<[Invitation], Error>
    func createInvitation(to family: Family, role: Role, by account: Account) async throws -> Invitation
    func withdraw(_ invitation: Invitation) async throws
    func invitation(for code: InvitationCode) async throws -> Invitation
    func accept(_ invitation: Invitation, as account: Account) async throws

    // The family plan
    func plan(of family: Family) -> AsyncThrowingStream<FamilyPlan?, Error>
    /// Hands over a purchase as Apple signed it, and returns once the server has
    /// recorded that it pays for this family. Handing it over twice does no harm.
    func claim(_ signedTransaction: String, for family: Family, by account: Account) async throws

    // Passing the archive on after a long silence
    /// Only the owner and the relative they chose get an answer.
    func succession(of family: Family) -> AsyncThrowingStream<Succession?, Error>
    /// Also says that the owner is here now, which ends any request.
    func passOn(_ family: Family, to heir: Account.ID, after silence: Succession.Silence) async throws
    func stopPassingOn(_ family: Family) async throws
    func ask(for family: Family, _ wants: Bool) async throws
    func takeOver(_ family: Family, by account: Account) async throws

    // Comments, reports and blocking
    func comments(in family: Family, for account: Account) -> AsyncThrowingStream<[Comment], Error>
    func add(_ comment: Comment, in family: Family) async throws
    func delete(_ comment: Comment) async throws
    func hide(_ comments: [Comment], _ hidden: Bool) async throws
    /// For the owner only.
    func reports(in family: Family) -> AsyncThrowingStream<[Report], Error>
    func send(_ report: Report, in family: Family) async throws
    func settle(_ report: Report) async throws
    func blocked(by account: Account) -> AsyncThrowingStream<Set<Account.ID>, Error>
    func block(_ member: Account.ID, by account: Account) async throws
    func unblock(_ member: Account.ID, by account: Account) async throws

    // The tree
    /// The server refuses a relative who asks for everything, hidden people included.
    func people(in family: Family, for account: Account) -> AsyncThrowingStream<[Person], Error>
    /// Saves people whose records changed. `new` names the ones to create.
    func save(_ people: [Person], new: Set<String>, in family: Family, by account: Account) async throws
    /// Hides the items first, so nothing about the person is ever left in sight.
    func hide(_ person: Person, with items: [Photo], in family: Family) async throws
    func delete(_ person: Person, saving changed: [Person], untagging photos: [Photo], in family: Family) async throws

    // Photos
    /// Every file the family keeps: photos, the pages of documents and recordings.
    func photos(in family: Family, for account: Account) -> AsyncThrowingStream<[Photo], Error>
    /// Bytes of original photos the family keeps, as the server counts them.
    func usedBytes(in family: Family) -> AsyncThrowingStream<Int, Error>
    func add(_ file: PreparedFile, _ draft: PhotoDraft, to family: Family, by account: Account) async throws
    func update(_ photo: Photo) async throws
    func delete(_ photo: Photo, from family: Family) async throws
    func imageData(at path: String) async throws -> Data
}

extension ArchiveBackend {
    func add(_ image: PreparedImage, of personIDs: [String], to family: Family, by account: Account) async throws {
        try await add(PreparedFile(image), PhotoDraft(personIDs: personIDs), to: family, by: account)
    }
}
