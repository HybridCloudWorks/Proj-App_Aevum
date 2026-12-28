import FirebaseAppCheck
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import FirebaseStorage
import Foundation

/// The archive on Google's Firebase. Field names, paths and the order of writes
/// follow docs/data-contract.md, and firestore.rules and storage.rules decide
/// what is allowed. Nothing here is a security boundary.
@MainActor
final class FirebaseBackend: ArchiveBackend {
    struct Emulator {
        var host = "127.0.0.1"
        var authPort = 9099
        var firestorePort = 8080
        var storagePort = 9199
    }

    private let emulator: Emulator?
    private var auth: Auth { Auth.auth() }
    private var store: Firestore { Firestore.firestore() }
    private var storage: Storage { Storage.storage() }

    /// Longest wait for the server to confirm a write.
    private let patience: TimeInterval

    init(emulator: Emulator? = nil) {
        self.emulator = emulator
        // The first write in a cold simulator on a busy Mac has taken longer than 15.
        patience = emulator == nil ? 15 : 45
        if let emulator {
            // A project ID that starts with "demo-" can never reach a real project.
            let options = FirebaseOptions(googleAppID: "1:1234567890:ios:abcdef1234567890", gcmSenderID: "1234567890")
            options.apiKey = "A" + String(repeating: "a", count: 38)
            options.projectID = "demo-aevum"
            options.storageBucket = "demo-aevum.appspot.com"
            FirebaseApp.configure(options: options)
            auth.useEmulator(withHost: emulator.host, port: emulator.authPort)
            storage.useEmulator(withHost: emulator.host, port: emulator.storagePort)
        } else {
            #if DEBUG
            AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
            #else
            AppCheck.setAppCheckProviderFactory(AppAttestProviderFactory())
            #endif
            FirebaseApp.configure()
        }
        // The defaults keep somebody without a connection waiting for minutes.
        storage.maxOperationRetryTime = 20
        storage.maxDownloadRetryTime = 60
        storage.maxUploadRetryTime = 120
        configureStore()
    }

    private func configureStore() {
        guard let emulator else { return }
        let settings = FirestoreSettings()
        settings.host = "\(emulator.host):\(emulator.firestorePort)"
        settings.isSSLEnabled = false
        settings.cacheSettings = MemoryCacheSettings()
        store.settings = settings
    }

    // MARK: - Account

    func accounts() -> AsyncStream<Account?> {
        AsyncStream { continuation in
            let auth = self.auth
            let handle = auth.addStateDidChangeListener { _, user in
                continuation.yield(user.map { Account(id: $0.uid, displayName: $0.displayName ?? "") })
            }
            continuation.onTermination = { _ in auth.removeStateDidChangeListener(handle) }
        }
    }

    func signIn(with credential: AppleCredential) async throws {
        try await translatingErrors {
            _ = try await auth.signIn(with: firebaseCredential(credential))
        }
    }

    func signOut() async throws {
        try translatingErrorsNow { try auth.signOut() }
        await forgetLocalCopies()
    }

    func deleteAccount(confirmedBy credential: AppleCredential, includingSharedArchives: Bool) async throws {
        guard let user = auth.currentUser else { throw AevumError.notAllowed }
        try await translatingErrors {
            // Firebase's async version hands back the other person instead of an
            // error when somebody signs in with a different Apple Account
            // (seen in 13.3.0), so compare them here before deleting anything.
            let confirmed = try await user.reauthenticate(with: firebaseCredential(credential))
            guard confirmed.user.uid == user.uid else { throw AevumError.accountMismatch }

            let snapshot = try await store.collection("families")
                .whereField("collaboratorIds", arrayContains: user.uid)
                .getDocuments(source: .server)
            let families = snapshot.documents.compactMap(Self.family)
            let owned = families.filter { $0.ownerID == user.uid }
            if !includingSharedArchives, owned.contains(where: { $0.memberIDs.count > 1 }) {
                throw AevumError.ownsSharedArchive
            }

            for family in owned { try await deleteArchive(family) }
            for family in families where family.ownerID != user.uid {
                try await leave(family, as: Account(id: user.uid, displayName: ""))
            }
            let claims = try await claimCollection.whereField("payerId", isEqualTo: user.uid).getDocuments(source: .server)
            for claim in claims.documents { try await claim.reference.delete() }
            for (collection, author) in [("family_comments", "createdBy"), ("family_reports", "reportedBy")] {
                let mine = try await store.collection(collection).whereField(author, isEqualTo: user.uid).getDocuments(source: .server)
                for document in mine.documents { try await document.reference.delete() }
            }
            for block in try await blocks(of: user.uid).getDocuments(source: .server).documents { try await block.reference.delete() }
            try await store.collection("users").document(user.uid).delete()

            // Apple asks apps to revoke their token. A failure here must not
            // keep somebody's account alive, so it does not stop the deletion.
            if let code = credential.authorizationCode {
                try? await auth.revokeToken(withAuthorizationCode: code)
            }
            try await user.delete()
        }
        await forgetLocalCopies()
    }

    private func firebaseCredential(_ credential: AppleCredential) -> AuthCredential {
        OAuthProvider.appleCredential(
            withIDToken: credential.identityToken,
            rawNonce: credential.rawNonce,
            fullName: credential.fullName
        )
    }

    /// The next person to use this phone must not find this family's data on it.
    private func forgetLocalCopies() async {
        let previous = store
        try? await previous.terminate()
        try? await previous.clearPersistence()
        configureStore()
    }

    // MARK: - Family

    private func document(_ family: Family) -> DocumentReference {
        store.collection("families").document(family.id)
    }

    private func collaborator(_ id: String, in family: Family) -> DocumentReference {
        document(family).collection("collaborators").document(id)
    }

    func families(for account: Account) -> AsyncThrowingStream<[Family], Error> {
        listen(
            store.collection("families")
                .whereField("collaboratorIds", arrayContains: account.id)
                .order(by: "updatedAt", descending: true),
            Self.family
        )
    }

    func createFamily(named name: String, by account: Account) async throws {
        let batch = store.batch()
        batch.setData([
            "name": name,
            "ownerId": account.id,
            "ownerName": account.displayName,
            "createdBy": account.id,
            "collaboratorIds": [account.id],
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: store.collection("families").document())
        try await commit(batch, waitForServer: true)
    }

    func renameFamily(_ family: Family, to name: String) async throws {
        let batch = store.batch()
        batch.updateData(["name": name, "updatedAt": FieldValue.serverTimestamp()], forDocument: document(family))
        try await commit(batch, waitForServer: false)
    }

    func members(of family: Family) -> AsyncThrowingStream<[Member], Error> {
        listen(document(family).collection("collaborators")) { snapshot in
            let data = snapshot.data()
            guard
                data["status"] as? String == "active",
                let role = (data["role"] as? String).flatMap(Role.init(rawValue:)), role != .owner
            else { return nil }
            return Member(id: snapshot.documentID, name: data["displayName"] as? String ?? "", role: role)
        }
    }

    func remove(_ member: Member, from family: Family) async throws {
        let batch = store.batch()
        batch.updateData([
            "collaboratorIds": FieldValue.arrayRemove([member.id]),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: document(family))
        batch.deleteDocument(collaborator(member.id, in: family))
        try await commit(batch, waitForServer: true)
    }

    func handOver(_ family: Family, to member: Member, by account: Account) async throws {
        let batch = store.batch()
        batch.updateData([
            "ownerId": member.id,
            "ownerName": member.name,
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: document(family))
        batch.deleteDocument(collaborator(member.id, in: family))
        batch.setData([
            "userId": account.id,
            "displayName": account.displayName,
            "role": Role.editor.rawValue,
            "status": "active",
            "invitedBy": account.id,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: collaborator(account.id, in: family))
        batch.deleteDocument(successor(of: family))
        try await commit(batch, waitForServer: true)
    }

    func leave(_ family: Family, as account: Account) async throws {
        let batch = store.batch()
        batch.updateData([
            "collaboratorIds": FieldValue.arrayRemove([account.id]),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: document(family))
        batch.deleteDocument(collaborator(account.id, in: family))
        try await commit(batch, waitForServer: true)
    }

    /// Content first and the family last, because every permission hangs on it.
    /// If this stops halfway the owner can run it again.
    private func deleteArchive(_ family: Family) async throws {
        let photos = try await store.collection("media_items")
            .whereField("familyId", isEqualTo: family.id)
            .getDocuments(source: .server)
        for photo in photos.documents.compactMap(Self.photo) { try await delete(photo, from: family) }

        var references: [DocumentReference] = []
        for collection in ["family_members", "albums", "family_invitations", "family_comments", "family_reports"] {
            references += try await store.collection(collection)
                .whereField("familyId", isEqualTo: family.id)
                .getDocuments(source: .server)
                .documents.map(\.reference)
        }
        for start in stride(from: 0, to: references.count, by: 400) {
            let batch = store.batch()
            references[start..<min(start + 400, references.count)].forEach { batch.deleteDocument($0) }
            try await commit(batch, waitForServer: true)
        }

        let collaborators = try await document(family).collection("collaborators").getDocuments(source: .server)
        let batch = store.batch()
        batch.updateData([
            "collaboratorIds": [family.ownerID],
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: document(family))
        collaborators.documents.forEach { batch.deleteDocument($0.reference) }
        batch.deleteDocument(entitlement(of: family))
        batch.deleteDocument(successor(of: family))
        try await commit(batch, waitForServer: true)
        // The rules only let go of a count that is back at zero. Should one ever be
        // left over, it holds a number and no more, so it stops nobody's deletion.
        try? await usage(of: family).delete()
        try await document(family).delete()
    }

    // MARK: - Comments, reports and blocking

    private var commentCollection: CollectionReference { store.collection("family_comments") }
    private var reportCollection: CollectionReference { store.collection("family_reports") }

    private func blocks(of account: Account.ID) -> CollectionReference {
        store.collection("users").document(account).collection("blocked")
    }

    func comments(in family: Family, for account: Account) -> AsyncThrowingStream<[Comment], Error> {
        listen(visible(commentCollection, in: family, to: account)) { snapshot in
            let data = snapshot.data(with: .estimate)
            guard
                let text = data["text"] as? String,
                let author = data["createdBy"] as? String,
                let id = data["aboutId"] as? String,
                let addedAt = data["createdAt"] as? Timestamp
            else { return nil }
            return Comment(
                id: snapshot.documentID,
                subject: data["aboutKind"] as? String == "person" ? .person(id) : .item(id),
                text: text, authorID: author, addedAt: addedAt.dateValue(), isHidden: data["hidden"] as? Bool ?? true
            )
        }
    }

    func add(_ comment: Comment, in family: Family) async throws {
        let (kind, id) = switch comment.subject {
        case let .item(id): ("item", id)
        case let .person(id): ("person", id)
        }
        let batch = store.batch()
        batch.setData([
            "familyId": family.id,
            "aboutKind": kind,
            "aboutId": id,
            "text": comment.text,
            "hidden": comment.isHidden,
            "createdBy": comment.authorID,
            "createdAt": FieldValue.serverTimestamp(),
        ], forDocument: commentCollection.document(comment.id))
        try await commit(batch, waitForServer: true)
    }

    func delete(_ comment: Comment) async throws {
        let batch = store.batch()
        batch.deleteDocument(commentCollection.document(comment.id))
        try await commit(batch, waitForServer: true)
    }

    func hide(_ comments: [Comment], _ hidden: Bool) async throws {
        for start in stride(from: 0, to: comments.count, by: 400) {
            let batch = store.batch()
            for comment in comments[start..<min(start + 400, comments.count)] {
                batch.updateData(["hidden": hidden], forDocument: commentCollection.document(comment.id))
            }
            try await commit(batch, waitForServer: true)
        }
    }

    func reports(in family: Family) -> AsyncThrowingStream<[Report], Error> {
        listen(reportCollection.whereField("familyId", isEqualTo: family.id)) { snapshot in
            let data = snapshot.data(with: .estimate)
            guard
                let id = data["targetId"] as? String,
                let reason = (data["reason"] as? String).flatMap(Report.Reason.init(rawValue:)),
                let reporter = data["reportedBy"] as? String,
                let addedAt = data["createdAt"] as? Timestamp
            else { return nil }
            let target: Report.Target = switch data["kind"] as? String {
            case "person": .person(id)
            case "comment": .comment(id)
            default: .item(id)
            }
            return Report(
                id: snapshot.documentID, target: target, reason: reason, note: data["note"] as? String ?? "",
                reporterID: reporter, addedAt: addedAt.dateValue()
            )
        }
    }

    func send(_ report: Report, in family: Family) async throws {
        let (kind, id) = switch report.target {
        case let .item(id): ("item", id)
        case let .person(id): ("person", id)
        case let .comment(id): ("comment", id)
        }
        let batch = store.batch()
        batch.setData([
            "familyId": family.id,
            "kind": kind,
            "targetId": id,
            "reason": report.reason.rawValue,
            "note": report.note,
            "reportedBy": report.reporterID,
            "createdAt": FieldValue.serverTimestamp(),
        ], forDocument: reportCollection.document(report.id))
        try await commit(batch, waitForServer: true)
    }

    func settle(_ report: Report) async throws {
        let batch = store.batch()
        batch.deleteDocument(reportCollection.document(report.id))
        try await commit(batch, waitForServer: true)
    }

    func blocked(by account: Account) -> AsyncThrowingStream<Set<Account.ID>, Error> {
        let collection = blocks(of: account.id)
        return AsyncThrowingStream { continuation in
            let listener = collection.addSnapshotListener { snapshot, error in
                if let error {
                    continuation.finish(throwing: Self.translate(error))
                } else if let snapshot {
                    continuation.yield(Set(snapshot.documents.map(\.documentID)))
                }
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func block(_ member: Account.ID, by account: Account) async throws {
        let batch = store.batch()
        batch.setData(["createdAt": FieldValue.serverTimestamp()], forDocument: blocks(of: account.id).document(member))
        try await commit(batch, waitForServer: true)
    }

    func unblock(_ member: Account.ID, by account: Account) async throws {
        let batch = store.batch()
        batch.deleteDocument(blocks(of: account.id).document(member))
        try await commit(batch, waitForServer: true)
    }

    // MARK: - Passing it on

    private func successor(of family: Family) -> DocumentReference {
        store.collection("family_successions").document(family.id)
    }

    func succession(of family: Family) -> AsyncThrowingStream<Succession?, Error> {
        let reference = successor(of: family)
        return AsyncThrowingStream { continuation in
            let listener = reference.addSnapshotListener { snapshot, error in
                if let error {
                    continuation.finish(throwing: Self.translate(error))
                } else if let snapshot {
                    continuation.yield(Self.succession(snapshot))
                }
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    private nonisolated static func succession(_ snapshot: DocumentSnapshot) -> Succession? {
        guard
            let data = snapshot.data(with: .estimate),
            let heirID = data["heirId"] as? String,
            let silence = (data["silenceDays"] as? Int).flatMap(Succession.Silence.init(rawValue:)),
            let lastSeen = data["lastSeenAt"] as? Timestamp
        else { return nil }
        return Succession(
            heirID: heirID, silence: silence, lastSeen: lastSeen.dateValue(),
            askedAt: (data["askedAt"] as? Timestamp)?.dateValue()
        )
    }

    func passOn(_ family: Family, to heir: Account.ID, after silence: Succession.Silence) async throws {
        let batch = store.batch()
        batch.setData([
            "heirId": heir,
            "silenceDays": silence.rawValue,
            "lastSeenAt": FieldValue.serverTimestamp(),
            "askedAt": NSNull(),
        ], forDocument: successor(of: family))
        try await commit(batch, waitForServer: true)
    }

    func stopPassingOn(_ family: Family) async throws {
        let batch = store.batch()
        batch.deleteDocument(successor(of: family))
        try await commit(batch, waitForServer: true)
    }

    func ask(for family: Family, _ wants: Bool) async throws {
        let batch = store.batch()
        batch.updateData(
            ["askedAt": wants ? FieldValue.serverTimestamp() : NSNull()], forDocument: successor(of: family)
        )
        try await commit(batch, waitForServer: true)
    }

    func takeOver(_ family: Family, by account: Account) async throws {
        let batch = store.batch()
        batch.updateData([
            "ownerId": account.id,
            "ownerName": account.displayName,
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: document(family))
        batch.deleteDocument(collaborator(account.id, in: family))
        batch.setData([
            "userId": family.ownerID,
            "displayName": family.ownerName,
            "role": Role.editor.rawValue,
            "status": "active",
            "invitedBy": account.id,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: collaborator(family.ownerID, in: family))
        batch.deleteDocument(successor(of: family))
        try await commit(batch, waitForServer: true)
    }

    // MARK: - Invitations

    private var invitationCollection: CollectionReference { store.collection("family_invitations") }

    func invitations(to family: Family) -> AsyncThrowingStream<[Invitation], Error> {
        listen(invitationCollection.whereField("familyId", isEqualTo: family.id)) { snapshot in
            snapshot.data()["status"] as? String == "pending" ? Self.invitation(snapshot) : nil
        }
    }

    func createInvitation(to family: Family, role: Role, by account: Account) async throws -> Invitation {
        let invitation = Invitation(
            code: .random(),
            familyID: family.id,
            familyName: family.name,
            role: role,
            createdBy: account.id,
            expiresAt: Date(timeIntervalSinceNow: 7 * 24 * 60 * 60)
        )
        let batch = store.batch()
        batch.setData([
            "familyId": invitation.familyID,
            "familyName": invitation.familyName,
            "role": role.rawValue,
            "status": "pending",
            "createdBy": invitation.createdBy,
            "createdAt": FieldValue.serverTimestamp(),
            "expiresAt": Timestamp(date: invitation.expiresAt),
        ], forDocument: invitationCollection.document(invitation.code.rawValue))
        try await commit(batch, waitForServer: true)
        return invitation
    }

    func withdraw(_ invitation: Invitation) async throws {
        let batch = store.batch()
        batch.deleteDocument(invitationCollection.document(invitation.code.rawValue))
        try await commit(batch, waitForServer: true)
    }

    func invitation(for code: InvitationCode) async throws -> Invitation {
        do {
            let snapshot = try await invitationCollection.document(code.rawValue).getDocument(source: .server)
            guard let invitation = Self.invitation(snapshot) else { throw AevumError.invitationNotValid }
            return invitation
        } catch {
            // The rules hide unknown, used and expired codes behind one answer.
            let translated = Self.translate(error)
            throw translated == .notAllowed ? AevumError.invitationNotValid : translated
        }
    }

    func accept(_ invitation: Invitation, as account: Account) async throws {
        let family = store.collection("families").document(invitation.familyID)
        let batch = store.batch()
        batch.updateData([
            "status": "accepted",
            "acceptedBy": account.id,
            "acceptedAt": FieldValue.serverTimestamp(),
        ], forDocument: invitationCollection.document(invitation.code.rawValue))
        batch.updateData([
            "collaboratorIds": FieldValue.arrayUnion([account.id]),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: family)
        batch.setData([
            "userId": account.id,
            "displayName": String(account.displayName.prefix(100)),
            "role": invitation.role.rawValue,
            "status": "active",
            "invitedBy": invitation.createdBy,
            "invitationId": invitation.code.rawValue,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: family.collection("collaborators").document(account.id))
        do {
            try await commit(batch, waitForServer: true)
        } catch AevumError.notAllowed {
            throw AevumError.invitationNotValid
        }
    }

    // MARK: - The family plan

    private var claimCollection: CollectionReference { store.collection("purchase_claims") }

    private func entitlement(of family: Family) -> DocumentReference {
        store.collection("family_entitlements").document(family.id)
    }

    func plan(of family: Family) -> AsyncThrowingStream<FamilyPlan?, Error> {
        let reference = entitlement(of: family)
        return AsyncThrowingStream { continuation in
            let listener = reference.addSnapshotListener { snapshot, error in
                if let error {
                    continuation.finish(throwing: Self.translate(error))
                } else if let snapshot {
                    continuation.yield(Self.familyPlan(snapshot))
                }
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    /// The server watches this collection, checks Apple's signature and answers in
    /// the same document.
    func claim(_ signedTransaction: String, for family: Family, by account: Account) async throws {
        let claim = claimCollection.document()
        let batch = store.batch()
        batch.setData([
            "familyId": family.id,
            "payerId": account.id,
            "signedTransaction": signedTransaction,
            "status": "pending",
            "createdAt": FieldValue.serverTimestamp(),
        ], forDocument: claim)
        try await commit(batch, waitForServer: true)

        let answer = try await self.answer(to: claim)
        try? await claim.delete()
        switch answer {
        case "recorded": return
        case "other_family": throw AevumError.planUsedElsewhere
        case "not_in_family": throw AevumError.notAllowed
        default: throw AevumError.purchaseRefused
        }
    }

    /// "recorded", or the reason why not. A server that was asleep needs a few seconds.
    private func answer(to claim: DocumentReference) async throws -> String {
        let answers = AsyncThrowingStream<String, Error> { continuation in
            let listener = claim.addSnapshotListener { snapshot, error in
                if let error {
                    continuation.finish(throwing: Self.translate(error))
                    return
                }
                let data = snapshot?.data()
                switch data?["status"] as? String {
                case "recorded": continuation.yield("recorded")
                case "refused": continuation.yield(data?["reason"] as? String ?? "")
                default: break
                }
            }
            continuation.onTermination = { _ in listener.remove() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                continuation.finish(throwing: AevumError.purchaseNotConfirmed)
            }
        }
        for try await answer in answers { return answer }
        throw AevumError.purchaseNotConfirmed
    }

    // MARK: - The tree

    func people(in family: Family, for account: Account) -> AsyncThrowingStream<[Person], Error> {
        listen(visible(store.collection("family_members"), in: family, to: account), Self.person)
    }

    private func visible(_ collection: CollectionReference, in family: Family, to account: Account) -> Query {
        let all = collection.whereField("familyId", isEqualTo: family.id)
        return account.id == family.ownerID ? all : all.whereField("hidden", isEqualTo: false)
    }

    func hide(_ person: Person, with items: [Photo], in family: Family) async throws {
        for start in stride(from: 0, to: items.count, by: 400) {
            let batch = store.batch()
            for item in items[start..<min(start + 400, items.count)] {
                batch.updateData([
                    "hidden": true, "updatedAt": FieldValue.serverTimestamp(),
                ], forDocument: store.collection("media_items").document(item.id))
            }
            try await commit(batch, waitForServer: true)
        }
        let batch = store.batch()
        batch.updateData(Self.fields(of: person), forDocument: store.collection("family_members").document(person.id))
        try await commit(batch, waitForServer: true)
    }

    func save(_ people: [Person], new: Set<String>, in family: Family, by account: Account) async throws {
        let batch = store.batch()
        for person in people {
            var fields = Self.fields(of: person)
            let reference = store.collection("family_members").document(person.id)
            if new.contains(person.id) {
                fields["familyId"] = family.id
                fields["createdBy"] = account.id
                fields["createdAt"] = FieldValue.serverTimestamp()
                batch.setData(fields, forDocument: reference)
            } else {
                batch.updateData(fields, forDocument: reference)
            }
        }
        try await commit(batch, waitForServer: false)
    }

    func delete(_ person: Person, saving changed: [Person], untagging photos: [Photo], in family: Family) async throws {
        let batch = store.batch()
        for other in changed {
            batch.updateData(Self.fields(of: other), forDocument: store.collection("family_members").document(other.id))
        }
        // A batch holds 500 writes. A tag left on an older photo is harmless:
        // people who no longer exist are skipped wherever photos are shown.
        for photo in photos.prefix(400) {
            batch.updateData([
                "memberIds": FieldValue.arrayRemove([person.id]),
                "updatedAt": FieldValue.serverTimestamp(),
            ], forDocument: store.collection("media_items").document(photo.id))
        }
        batch.deleteDocument(store.collection("family_members").document(person.id))
        try await commit(batch, waitForServer: false)
    }

    // MARK: - Photos

    func photos(in family: Family, for account: Account) -> AsyncThrowingStream<[Photo], Error> {
        listen(
            visible(store.collection("media_items"), in: family, to: account)
                .order(by: "createdAt", descending: true),
            Self.photo
        )
    }

    private func usage(of family: Family) -> DocumentReference {
        store.collection("family_usage").document(family.id)
    }

    func usedBytes(in family: Family) -> AsyncThrowingStream<Int, Error> {
        let reference = usage(of: family)
        return AsyncThrowingStream { continuation in
            let listener = reference.addSnapshotListener { snapshot, error in
                if let error {
                    continuation.finish(throwing: Self.translate(error))
                } else if let snapshot {
                    continuation.yield(snapshot.data()?["bytes"] as? Int ?? 0)
                }
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    /// The rules want the count to move in the same batch as the photo it is about.
    private func count(_ bytes: Int, for photoID: String, in family: Family, with batch: WriteBatch) {
        batch.setData([
            "bytes": FieldValue.increment(Int64(bytes)),
            "mediaId": photoID,
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: usage(of: family), merge: true)
    }

    /// Reserve the record and its space, upload the file, then mark it uploaded.
    func add(_ file: PreparedFile, _ draft: PhotoDraft, to family: Family, by account: Account) async throws {
        let record = store.collection("media_items").document()
        let path = "families/\(family.id)/media/\(record.documentID)/original/\(file.name)"

        var reservation: [String: Any] = [
            "familyId": family.id,
            "createdBy": account.id,
            "uploadedBy": account.id,
            "title": draft.caption,
            "description": draft.story,
            "tags": [String](),
            "memberIds": draft.personIDs,
            "status": Photo.Status.uploading.rawValue,
            "aiStatus": "waiting",
            "storage": [String: Any](),
            "fileName": file.name,
            "bytes": file.data.count,
            "hidden": draft.isHidden,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        // The date a page was scanned says nothing about the paper.
        if let takenAt = draft.takenAt ?? (draft.record == nil ? file.takenAt : nil) {
            reservation["date"] = Timestamp(date: takenAt)
        }
        if let place = Self.fields(of: draft.place) { reservation["place"] = place }
        if let record = draft.record { reservation["record"] = Self.fields(of: record) }
        if let repairOf = draft.repairOf { reservation["repairOf"] = repairOf }
        if let sound = draft.sound {
            reservation["sound"] = ["seconds": sound.seconds, "photoId": Self.orNull(sound.photoID)] as [String: Any]
        }
        let reserve = store.batch()
        reserve.setData(reservation, forDocument: record)
        count(file.data.count, for: record.documentID, in: family, with: reserve)
        try await commit(reserve, about: record.documentID, in: family) { $0 != nil }

        do {
            let metadata = StorageMetadata()
            metadata.contentType = file.contentType
            _ = try await storage.reference(withPath: path).putDataAsync(file.data, metadata: metadata)

            let finish = store.batch()
            var finished: [String: Any] = [
                "status": Photo.Status.uploaded.rawValue,
                "storage": ["originalPath": path],
                "uploadCompletedAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp(),
            ]
            if let width = file.width, let height = file.height { finished["imageMetadata"] = ["width": width, "height": height] }
            finish.updateData(finished, forDocument: record)
            try await commit(finish, about: record.documentID, in: family) {
                $0?["status"] as? String == Photo.Status.uploaded.rawValue
            }
        } catch {
            // Leave nothing half finished behind. The person can try again.
            try? await storage.reference(withPath: path).delete()
            let undo = store.batch()
            undo.deleteDocument(record)
            count(-file.data.count, for: record.documentID, in: family, with: undo)
            try? await commit(undo, waitForServer: false)
            throw Self.translate(error)
        }
    }

    func update(_ photo: Photo) async throws {
        let batch = store.batch()
        batch.updateData([
            "title": photo.caption,
            "description": photo.story,
            "memberIds": photo.personIDs,
            "faces": photo.faces.map { face in
                ["personId": face.personID, "x": face.x, "y": face.y, "width": face.width, "height": face.height] as [String: Any]
            },
            "date": Self.orNull(photo.takenAt.map { Timestamp(date: $0) }),
            "place": Self.orNull(Self.fields(of: photo.place)),
            "record": Self.orNull(photo.record.map { Self.fields(of: $0) }),
            "hidden": photo.isHidden,
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: store.collection("media_items").document(photo.id))
        try await commit(batch, waitForServer: false)
    }

    /// The original goes first. Its deletion is what tells the server to remove
    /// the smaller copies and the archived ones.
    func delete(_ photo: Photo, from family: Family) async throws {
        try await translatingErrors {
            if let path = photo.originalPath {
                do {
                    try await storage.reference(withPath: path).delete()
                } catch let error as NSError where Self.isMissingObject(error) {
                    // Already gone from an earlier attempt.
                }
            }
            let batch = store.batch()
            batch.deleteDocument(store.collection("media_items").document(photo.id))
            if photo.bytes > 0 { count(-photo.bytes, for: photo.id, in: family, with: batch) }
            try await commit(batch, about: photo.id, in: family) { $0 == nil }
        }
    }

    func imageData(at path: String) async throws -> Data {
        try await translatingErrors {
            try await storage.reference(withPath: path).data(maxSize: Int64(PreparedImage.maximumBytes))
        }
    }

    // MARK: - Reading documents

    private nonisolated static func family(_ snapshot: QueryDocumentSnapshot) -> Family? {
        let data = snapshot.data()
        // No createdAt means the server has not confirmed the family yet. Until
        // it has, nothing inside the family can be read.
        guard
            data["createdAt"] is Timestamp,
            let name = data["name"] as? String,
            let ownerID = data["ownerId"] as? String
        else { return nil }
        return Family(
            id: snapshot.documentID,
            name: name,
            ownerID: ownerID,
            ownerName: data["ownerName"] as? String ?? "",
            memberIDs: data["collaboratorIds"] as? [String] ?? []
        )
    }

    private nonisolated static func familyPlan(_ snapshot: DocumentSnapshot) -> FamilyPlan? {
        guard
            let data = snapshot.data(),
            let expiresAt = data["expiresAt"] as? Timestamp,
            let payerID = data["payerId"] as? String
        else { return nil }
        return FamilyPlan(expiresAt: expiresAt.dateValue(), renews: data["renews"] as? Bool ?? false, payerID: payerID)
    }

    private nonisolated static func invitation(_ snapshot: DocumentSnapshot) -> Invitation? {
        guard
            let data = snapshot.data(),
            let code = InvitationCode(rawValue: snapshot.documentID),
            let familyID = data["familyId"] as? String,
            let familyName = data["familyName"] as? String,
            let role = (data["role"] as? String).flatMap(Role.init(rawValue:)),
            let createdBy = data["createdBy"] as? String,
            let expiresAt = data["expiresAt"] as? Timestamp
        else { return nil }
        return Invitation(
            code: code,
            familyID: familyID,
            familyName: familyName,
            role: role,
            createdBy: createdBy,
            expiresAt: expiresAt.dateValue()
        )
    }

    private nonisolated static func person(_ snapshot: QueryDocumentSnapshot) -> Person? {
        let data = snapshot.data()
        guard let name = data["name"] as? String else { return nil }
        var person = Person(id: snapshot.documentID, name: name)
        person.birth = (data["birthDate"] as? String).flatMap { PartialDate($0) }
        person.death = (data["deathDate"] as? String).flatMap { PartialDate($0) }
        person.isDeceased = data["isDeceased"] as? Bool ?? false
        person.biography = data["biography"] as? String ?? ""
        person.birthPlace = place(data["birthPlace"])
        person.deathPlace = place(data["deathPlace"])
        person.events = (data["events"] as? [[String: Any]] ?? []).compactMap { event in
            guard let id = event["id"] as? String, let title = event["title"] as? String else { return nil }
            return LifeEvent(
                id: id, title: title, date: (event["date"] as? String).flatMap { PartialDate($0) }, place: place(event["place"])
            )
        }
        person.parentIDs = data["parentIds"] as? [String] ?? []
        person.spouseIDs = data["spouseIds"] as? [String] ?? []
        person.photoID = data["photoMediaId"] as? String
        // Nobody but the owner gets a record that doesn't say.
        person.isHidden = data["hidden"] as? Bool ?? true
        return person
    }

    private nonisolated static func fields(of person: Person) -> [String: Any] {
        [
            "name": person.name,
            "birthDate": orNull(person.birth?.storageText),
            "deathDate": orNull(person.death?.storageText),
            "isDeceased": person.hasDied,
            "biography": person.biography,
            "birthPlace": orNull(fields(of: person.birthPlace)),
            "deathPlace": orNull(fields(of: person.deathPlace)),
            "events": person.events.map { event in
                [
                    "id": event.id, "title": event.title,
                    "date": orNull(event.date?.storageText), "place": orNull(fields(of: event.place)),
                ] as [String: Any]
            },
            "parentIds": person.parentIDs,
            "spouseIds": person.spouseIDs,
            "photoMediaId": orNull(person.photoID),
            "hidden": person.isHidden,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
    }

    private nonisolated static func place(_ value: Any?) -> Place? {
        guard let value = value as? [String: Any], let name = value["name"] as? String else { return nil }
        return Place(name: name, latitude: value["latitude"] as? Double, longitude: value["longitude"] as? Double)
    }

    private nonisolated static func fields(of place: Place?) -> [String: Any]? {
        place.map { ["name": $0.name, "latitude": orNull($0.latitude), "longitude": orNull($0.longitude)] }
    }

    private nonisolated static func record(_ value: Any?) -> RecordPage? {
        guard let value = value as? [String: Any], let id = value["id"] as? String else { return nil }
        let kind = (value["kind"] as? String).flatMap(RecordKind.init(rawValue:)) ?? .other
        return RecordPage(recordID: id, kind: kind, number: value["page"] as? Int ?? 1)
    }

    private nonisolated static func fields(of record: RecordPage) -> [String: Any] {
        ["id": record.recordID, "kind": record.kind.rawValue, "page": record.number]
    }

    private nonisolated static func orNull(_ value: Any?) -> Any { value ?? NSNull() }

    private nonisolated static func photo(_ snapshot: QueryDocumentSnapshot) -> Photo? {
        let data = snapshot.data()
        guard
            let status = (data["status"] as? String).flatMap(Photo.Status.init(rawValue:)),
            let addedBy = data["uploadedBy"] as? String
        else { return nil }
        let storage = data["storage"] as? [String: Any] ?? [:]
        return Photo(
            id: snapshot.documentID,
            caption: data["title"] as? String ?? "",
            story: data["description"] as? String ?? "",
            personIDs: data["memberIds"] as? [String] ?? [],
            faces: (data["faces"] as? [[String: Any]] ?? []).compactMap { face in
                guard
                    let personID = face["personId"] as? String,
                    let x = face["x"] as? Double, let y = face["y"] as? Double,
                    let width = face["width"] as? Double, let height = face["height"] as? Double
                else { return nil }
                return FaceTag(personID: personID, area: CGRect(x: x, y: y, width: width, height: height))
            },
            takenAt: (data["date"] as? Timestamp)?.dateValue(),
            place: place(data["place"]),
            record: record(data["record"]),
            sound: (data["sound"] as? [String: Any]).map {
                Sound(seconds: $0["seconds"] as? Int ?? 0, photoID: $0["photoId"] as? String)
            },
            repairOf: data["repairOf"] as? String,
            isHidden: data["hidden"] as? Bool ?? true,
            addedAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date(),
            addedBy: addedBy,
            status: status,
            bytes: data["bytes"] as? Int ?? 0,
            originalPath: storage["originalPath"] as? String,
            displayPath: storage["displayPath"] as? String,
            thumbnailPath: storage["thumbnailPath"] as? String
        )
    }

    // MARK: - Plumbing

    private func listen<Element>(
        _ query: Query,
        _ read: @escaping (QueryDocumentSnapshot) -> Element?
    ) -> AsyncThrowingStream<[Element], Error> {
        AsyncThrowingStream { continuation in
            let listener = query.addSnapshotListener { snapshot, error in
                if let error {
                    continuation.finish(throwing: Self.translate(error))
                } else if let snapshot {
                    continuation.yield(snapshot.documents.compactMap(read))
                }
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    /// When the answer to a write gets lost, Firestore sends the write again. The rules
    /// refuse the second one, because the photo and the count have moved already. So
    /// look at what is there before calling it a failure.
    private func commit(
        _ batch: WriteBatch, about photoID: Photo.ID, in family: Family, isDone: ([String: Any]?) -> Bool
    ) async throws {
        do { try await commit(batch, waitForServer: true) } catch AevumError.notAllowed {
            let me = Account(id: auth.currentUser?.uid ?? "", displayName: "")
            let found = try? await visible(store.collection("media_items"), in: family, to: me)
                // As a range, because the rules refuse to say that one document is missing.
                .order(by: FieldPath.documentID()).start(at: [photoID]).end(at: [photoID])
                .getDocuments(source: .server)
            guard let found, isDone(found.documents.first?.data()) else { throw AevumError.notAllowed }
        }
    }

    /// Firestore keeps a write and sends it later when the phone is offline, and
    /// only then calls back. So never wait for it without a limit. When the
    /// screen already shows the change, running out of time is not a failure.
    private func commit(_ batch: WriteBatch, waitForServer: Bool) async throws {
        let patience = waitForServer ? self.patience : 3
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once(continuation)
            batch.commit { error in
                if let error {
                    once.resume(with: .failure(Self.translate(error)))
                } else {
                    once.resume(with: .success(()))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + patience) {
                once.resume(with: waitForServer ? .failure(AevumError.offline) : .success(()))
            }
        }
    }

    private func translatingErrors<Value>(_ work: () async throws -> Value) async throws -> Value {
        do { return try await work() } catch { throw Self.translate(error) }
    }

    private func translatingErrorsNow<Value>(_ work: () throws -> Value) throws -> Value {
        do { return try work() } catch { throw Self.translate(error) }
    }

    private nonisolated static func isMissingObject(_ error: NSError) -> Bool {
        error.domain == StorageErrorDomain && error.code == StorageErrorCode.objectNotFound.rawValue
    }

    private nonisolated static func translate(_ error: Error) -> AevumError {
        if let error = error as? AevumError { return error }
        let error = error as NSError
        #if DEBUG
        // What the person reads leaves out which rule refused and why.
        print("Firebase said: \(error.domain) \(error.code) \(error.localizedDescription)")
        #endif
        switch error.domain {
        case FirestoreErrorDomain:
            switch FirestoreErrorCode.Code(rawValue: error.code) {
            case .permissionDenied, .unauthenticated: return .notAllowed
            case .unavailable, .deadlineExceeded: return .offline
            default: return .unavailable
            }
        case StorageErrorDomain:
            switch StorageErrorCode(rawValue: error.code) {
            case .unauthorized, .unauthenticated: return .notAllowed
            case .retryLimitExceeded: return .offline
            default: return .unavailable
            }
        case AuthErrors.domain:
            switch AuthErrorCode(rawValue: error.code) {
            case .networkError: return .offline
            case .userMismatch: return .accountMismatch
            case .invalidCredential, .missingOrInvalidNonce: return .appleSignInFailed
            default: return .unavailable
            }
        case NSURLErrorDomain: return .offline
        default: return .unavailable
        }
    }
}

/// A continuation may be resumed only once, and here two callbacks race for it.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }

    func resume(with result: Result<Void, Error>) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }
}
