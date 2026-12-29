import SwiftUI
import UIKit

extension View {
    func locksWhenLeft() -> some View { modifier(LocksWhenLeft()) }
}

private struct LocksWhenLeft: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @State private var lock = ArchiveLock(setting: .shared)
    @State private var curtain = Curtain()

    func body(content: Content) -> some View {
        content
            .environment(lock)
            // Until the window that covers everything is there.
            .overlay { if lock.coversArchive { Rectangle().fill(.background).ignoresSafeArea() } }
            .background { SceneReader { curtain.scene = $0; draw() } }
            .onAppear { lock.moved(to: phase) }
            .task { await lock.unlock() }
            .onChange(of: phase) { _, phase in
                lock.moved(to: phase)
                if phase == .active { Task { await lock.unlock() } }
            }
            .onChange(of: lock.coversArchive) { draw() }
            .onDisappear { curtain.open() }
    }

    private func draw() {
        if lock.coversArchive { curtain.close(over: LockView().environment(lock)) } else { curtain.open() }
    }
}

/// A window of its own, because a sheet lies on top of everything in the first one.
@MainActor
private final class Curtain {
    weak var scene: UIWindowScene?
    private var window: UIWindow?

    func close(over view: some View) {
        guard window == nil, let scene else { return }
        scene.windows.forEach { $0.endEditing(true) }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        self.window = window
    }

    func open() {
        window?.isHidden = true
        window = nil
    }
}

private struct SceneReader: UIViewRepresentable {
    let found: @MainActor (UIWindowScene) -> Void

    final class Reader: UIView {
        var found: (@MainActor (UIWindowScene) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { found?(scene) }
        }
    }

    func makeUIView(context: Context) -> Reader {
        let reader = Reader()
        reader.found = found
        return reader
    }

    func updateUIView(_ reader: Reader, context: Context) { reader.found = found }
}

private struct LockView: View {
    @Environment(ArchiveLock.self) private var lock

    var body: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                if lock.needsUnlocking, !lock.isAsking {
                    Button("Open the archive") { Task { await lock.unlock() } }.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

struct LockSection: View {
    @Environment(ArchiveLock.self) private var lock

    var body: some View {
        if DeviceOwner.canBeAsked || lock.isOn {
            Section {
                Toggle("Lock with \(DeviceOwner.method)", isOn: Binding(
                    get: { lock.isOn },
                    set: { wanted in Task { await lock.turn(on: wanted) } }
                ))
            } footer: {
                Text("Only on this device. It locks a minute after you leave the app.")
            }
        }
    }
}
