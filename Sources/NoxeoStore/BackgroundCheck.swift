import Foundation
import ServiceManagement
import StoreCore
import UserNotifications

/// Runs in a short-lived process started by launchd, whether or not the store is open.
enum BackgroundCheck {
    static var service: SMAppService { .agent(plistName: Settings.identifier + ".check.plist") }

    static func run() async {
        Settings.register()
        let schedule = Schedule(hours: Settings.store.integer(forKey: Settings.intervalHours))
        guard schedule.isDue(last: Settings.store.object(forKey: Settings.lastCheck) as? Date),
              let repos = try? Settings.repoList.load() else { return }
        let refresh = await Refresh.run(repos)
        // Offline: do not count this as a check, try again at the next wake-up.
        guard !refresh.indexes.isEmpty || refresh.store != nil else { return }
        Settings.store.set(Date.now, forKey: Settings.lastCheck)
        await announce(refresh.updates)
    }

    static func announce(_ offers: [Offer]) async {
        let new = Offer.unannounced(offers, announced: Settings.map(Settings.announced))
        guard Settings.store.bool(forKey: Settings.notify), !new.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        if new.count == 1, let offer = new.first, let release = offer.release {
            content.title = "\(offer.app.name) \(release.version) ist da"
            content.body = release.notes?.split(separator: "\n").first.map(String.init) ?? "Ein Update steht bereit."
        } else {
            content.title = "\(new.count) Updates stehen bereit"
            content.body = new.map(\.app.name).formatted(.list(type: .and))
        }
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: "updates", content: content, trigger: nil))
            for offer in new { Settings.set(offer.release?.build, for: offer.id, in: Settings.announced) }
        } catch { NSLog("Mitteilung fehlgeschlagen: %@", error.localizedDescription) }
    }
}
