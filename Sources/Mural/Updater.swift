import AppKit
import MuralCore
import Observation
import UserNotifications

/// Asks GitHub once a week whether there is a newer Mural, and links to its download page.
@MainActor @Observable
final class Updater: NSObject {
    static let shared = Updater()

    private static let api = URL(string: "https://api.github.com/repos/gtharp/Mural/releases/latest")!
    private static let page = URL(string: "https://github.com/gtharp/Mural/releases/latest")!
    private static let week: TimeInterval = 7 * 24 * 60 * 60

    /// The newest version seen, kept so the menus still offer it after a relaunch.
    private var latest = UserDefaults.standard.string(forKey: "latestVersion")
    @ObservationIgnored private let current =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    /// The version to offer, if it is newer than this one.
    var available: String? {
        latest.flatMap { Release.isNewer($0, than: current) ? $0 : nil }
    }

    func start() {
        // Notifications need a real app bundle, which `swift run` doesn't have.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().delegate = self
        Task {
            while true {
                // A failed check isn't recorded, so it is tried again a few hours later.
                if isDue, (try? await check()) != nil, let available { notify(available) }
                try? await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        }
    }

    func openDownloadPage() { NSWorkspace.shared.open(Self.page) }

    func checkNow() {
        Task {
            let alert = NSAlert()
            do {
                try await check()
                if let available {
                    alert.messageText = "Mural \(available) is available"
                    alert.informativeText = "You have version \(current)."
                    alert.addButton(withTitle: "Download…")
                    alert.addButton(withTitle: "Later")
                } else {
                    alert.messageText = "Mural is up to date"
                    alert.informativeText = "You have version \(current)."
                }
            } catch {
                alert.messageText = "Mural couldn’t check for updates"
                alert.informativeText = error.localizedDescription
            }
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn, alert.buttons.count == 2 { openDownloadPage() }
        }
    }

    private var isDue: Bool {
        guard let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date else { return true }
        return abs(last.timeIntervalSinceNow) >= Self.week
    }

    private func check() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: Self.api)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard release.isDownloadable else { return }
        latest = release.version
        UserDefaults.standard.set(release.version, forKey: "latestVersion")
        UserDefaults.standard.set(Date.now, forKey: "lastUpdateCheck")
    }

    /// Notifies once per version. macOS asks for permission the first time; the menus offer the update either way.
    private func notify(_ version: String) {
        guard UserDefaults.standard.string(forKey: "notifiedVersion") != version else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "Mural \(version) is available"
            content.body = "Click to download it from GitHub."
            let request = UNNotificationRequest(identifier: "update", content: content, trigger: nil)
            guard (try? await center.add(request)) != nil else { return }
            UserDefaults.standard.set(version, forKey: "notifiedVersion")
        }
    }
}

extension Updater: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await openDownloadPage()
    }
}
