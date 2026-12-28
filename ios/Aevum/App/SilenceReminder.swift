import UserNotifications

/// Reminds an owner who stays away that the archive will go to somebody else.
/// The phone does this by itself, so nothing about it leaves the device.
@MainActor
enum SilenceReminder {
    private static let name = "silence"

    /// Asks once, at the moment the owner names a relative.
    static func askPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// The next person to use this phone has nothing to do with this family.
    static func forgetEverything() { UNUserNotificationCenter.current().removeAllPendingNotificationRequests() }

    static func plan(for succession: Succession?, of family: Family, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<3).map { "\(name)-\(family.id)-\($0)" })
        guard let succession else { return }
        for (index, date) in succession.reminders.enumerated() where date > now {
            let content = UNMutableNotificationContent()
            content.title = "Are you still looking after \(family.name)?"
            content.body = index == 2
                ? "Your relative can ask for the archive from today. Open Aevum to keep it."
                : "Open Aevum by \(succession.opensAt.formatted(date: .long, time: .omitted)). After that your relative can ask for the archive."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSince(now), repeats: false)
            try? await center.add(UNNotificationRequest(
                identifier: "\(name)-\(family.id)-\(index)", content: content, trigger: trigger
            ))
        }
    }
}
