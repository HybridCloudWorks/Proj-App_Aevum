import LocalAuthentication
import SwiftUI

/// Whether the archive is kept shut on this device, in every window it has open.
@MainActor
@Observable
final class LockSetting {
    static let key = "locksArchive"
    static let shared = LockSetting(isOn: UserDefaults.standard.bool(forKey: key))

    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: Self.key) } }

    init(isOn: Bool) { self.isOn = isOn }
}

/// Keeps the archive shut on this device until its owner is here, when they
/// turned that on.
@MainActor
@Observable
final class ArchiveLock {
    /// Leaving for a moment, to copy a name for example, doesn't lock it.
    static let patience: TimeInterval = 60

    private(set) var isOpen = false
    private(set) var isAsking = false
    private var isAway = false
    private var leftAt: Date?
    @ObservationIgnored private let ask: @MainActor (String) async -> Bool

    private let setting: LockSetting

    init(setting: LockSetting, ask: @escaping @MainActor (String) async -> Bool = { await DeviceOwner.isHere(to: $0) }) {
        self.setting = setting
        self.ask = ask
    }

    var isOn: Bool { setting.isOn }

    /// Also while the app is only seen from outside, in the app switcher.
    var coversArchive: Bool { isOn && (!isOpen || isAway) }
    var needsUnlocking: Bool { isOn && !isOpen }

    func moved(to phase: ScenePhase, at now: Date = Date()) {
        #if os(visionOS)
        // A window there goes inactive while it stays in front of whoever wears it.
        isAway = phase == .background
        #else
        isAway = phase != .active
        #endif
        if phase == .background, leftAt == nil { leftAt = now }
        if phase == .active {
            if let leftAt, now.timeIntervalSince(leftAt) > Self.patience { isOpen = false }
            leftAt = nil
        }
    }

    func unlock() async {
        guard needsUnlocking, !isAsking else { return }
        isAsking = true
        isOpen = await ask("Open your family's archive")
        isAsking = false
    }

    func turn(on wanted: Bool) async {
        guard await ask(wanted ? "Lock the archive on this device" : "Stop locking the archive") else { return }
        // Whoever turns it on proved who they are just now.
        isOpen = true
        setting.isOn = wanted
    }
}

/// Face ID, Touch ID or Optic ID, and the passcode when those don't work.
@MainActor
enum DeviceOwner {
    static func isHere(to reason: String) async -> Bool {
        // Taking the passcode off a device takes the passcode. After that there is
        // nothing left to ask for, and the archive must not stay shut for good.
        guard canBeAsked else { return true }
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    static var canBeAsked: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    static var method: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        return switch context.biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "your passcode"
        }
    }
}
