import Foundation
import Observation

/// Who is signed in, and which family they are looking at.
@MainActor
@Observable
final class AppModel {
    enum Phase {
        case loading
        case signedOut
        case noFamily(Account)
        case family(FamilySession)
        case failed(Account, AevumError)
    }

    private(set) var phase: Phase = .loading
    let backend: any ArchiveBackend
    let images: ImageStore
    private var familyTask: Task<Void, Never>?

    init(backend: any ArchiveBackend) {
        self.backend = backend
        images = ImageStore(backend: backend)
    }

    /// Runs for as long as the app is on screen.
    func run() async {
        for await account in backend.accounts() {
            familyTask?.cancel()
            endSession()
            guard let account else {
                images.forgetEverything()
                SilenceReminder.forgetEverything()
                phase = .signedOut
                continue
            }
            phase = .loading
            watchFamilies(of: account)
        }
    }

    func retry() {
        guard case let .failed(account, _) = phase else { return }
        phase = .loading
        watchFamilies(of: account)
    }

    private func watchFamilies(of account: Account) {
        familyTask?.cancel()
        familyTask = Task { [weak self, backend] in
            do {
                for try await families in backend.families(for: account) {
                    guard !Task.isCancelled else { return }
                    self?.show(families, for: account)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.endSession()
                self?.phase = .failed(account, error as? AevumError ?? .unavailable)
            }
        }
    }

    /// The first release shows one family. If an account somehow has more, the
    /// one on screen stays, and otherwise the most recently changed one opens.
    private func show(_ families: [Family], for account: Account) {
        if case let .family(session) = phase, let current = families.first(where: { $0.id == session.family.id }) {
            session.family = current
        } else if let first = families.first {
            endSession()
            let session = FamilySession(family: first, account: account, backend: backend)
            session.start()
            phase = .family(session)
        } else {
            endSession()
            phase = .noFamily(account)
        }
    }

    private func endSession() {
        if case let .family(session) = phase { session.stop() }
    }
}
