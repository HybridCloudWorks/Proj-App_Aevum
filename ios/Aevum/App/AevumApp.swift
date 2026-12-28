import SwiftUI

@main
struct AevumApp: App {
    @State private var model = AppModel(backend: Self.makeBackend())

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.images)
                .task { await model.run() }
        }
        // Where windows have a size of their own: Vision Pro, and iPad windows.
        .defaultSize(width: 1100, height: 820)
    }

    private static func makeBackend() -> any ArchiveBackend {
        #if DEBUG
        let launch = DemoLaunch.current
        if launch.isUnitTest { return DemoBackend() }
        if launch.isDemo {
            let backend = DemoBackend(signedIn: !launch.startsSignedOut, sample: launch.showsSample)
            if launch.screen == "hidden" { backend.hideSomebody() }
            return backend
        }
        #endif
        #if WITHOUT_FIREBASE
        // Only project-without-firebase.yml sets this. See that file.
        return DemoBackend()
        #else
        return FirebaseBackend()
        #endif
    }
}

#if DEBUG
/// Launch arguments that open the app on made-up data, for screenshots:
/// `-demo`, with `-demo-signed-out`, `-demo-new` or `-demo-screen tree`.
struct DemoLaunch {
    static let current = DemoLaunch(arguments: ProcessInfo.processInfo.arguments)

    let arguments: [String]

    var isUnitTest: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }
    var isDemo: Bool { arguments.contains("-demo") }
    var startsSignedOut: Bool { arguments.contains("-demo-signed-out") }
    var showsSample: Bool { !arguments.contains("-demo-new") && !startsSignedOut }

    var screen: String? {
        guard let index = arguments.firstIndex(of: "-demo-screen"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
#endif
