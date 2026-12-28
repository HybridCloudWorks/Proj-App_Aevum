import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .loading:
            ProgressView("Opening your archive")
        case .signedOut:
            SignInView()
        case let .noFamily(account):
            WelcomeView(account: account)
        case let .family(session):
            ArchiveView(session: session).id(session.family.id)
        case let .failed(_, error):
            ContentUnavailableView {
                Label("Your archive didn't open", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                Button("Try again") { model.retry() }.buttonStyle(.borderedProminent)
                Button("Sign out") { Task { try? await model.backend.signOut() } }
            }
        }
    }
}

struct ArchiveView: View {
    enum Screen: String, Hashable { case photos, tree, sharing }

    let session: FamilySession
    @State private var screen = Self.firstScreen
    @State private var purchases: Purchases

    init(session: FamilySession) {
        self.session = session
        _purchases = State(initialValue: Purchases(session: session))
    }

    var body: some View {
        TabView(selection: $screen) {
            Tab("Photos", systemImage: "photo.on.rectangle", value: Screen.photos) {
                PhotosView()
            }
            Tab("Family", systemImage: "person.3", value: Screen.tree) {
                FamilyView()
            }
            Tab("Sharing", systemImage: "person.badge.key", value: Screen.sharing) {
                SharingView()
            }
        }
        .environment(session)
        .environment(purchases)
        .task { await purchases.run() }
    }

    private static var firstScreen: Screen {
        #if DEBUG
        switch DemoLaunch.current.screen {
        case "tree", "person": return .tree
        case "sharing": return .sharing
        default: break
        }
        #endif
        return .photos
    }
}
