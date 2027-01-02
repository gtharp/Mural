import AppKit
import MuralCore
import Observation
import UserNotifications

/// Asks GitHub once a week whether there is a newer Mural, and installs it when the user says so.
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

    private(set) var isInstalling = false

    /// Installs the newest release and restarts, or opens its page where that isn't possible.
    func update() {
        guard !isInstalling else { return }
        guard SelfUpdate.isPossible else { openDownloadPage(); return }
        isInstalling = true
        Task {
            do {
                guard let download = try await newest().download else { throw URLError(.fileDoesNotExist) }
                let current = current
                try await SelfUpdate.install(download) { Release.isNewer($0, than: current) }
                AppModel.shared.saveNow() // the new copy reads this as it opens
                try await SelfUpdate.relaunch()
            } catch {
                isInstalling = false
                let alert = NSAlert()
                alert.messageText = "Mural couldn’t be updated"
                alert.informativeText = "\(error.localizedDescription) You can download the new version from GitHub instead."
                alert.addButton(withTitle: "Open Download Page")
                alert.addButton(withTitle: "Cancel")
                NSApp.activate()
                if alert.runModal() == .alertFirstButtonReturn { openDownloadPage() }
            }
        }
    }

    private func openDownloadPage() { NSWorkspace.shared.open(Self.page) }

    func checkNow() {
        Task {
            let alert = NSAlert()
            do {
                try await check()
                if let available {
                    alert.messageText = "Mural \(available) is available"
                    alert.informativeText = "You have version \(current). Updating restarts Mural."
                    alert.addButton(withTitle: SelfUpdate.isPossible ? "Update" : "Download…")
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
            if alert.runModal() == .alertFirstButtonReturn, alert.buttons.count == 2 { update() }
        }
    }

    private var isDue: Bool {
        guard let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date else { return true }
        return abs(last.timeIntervalSinceNow) >= Self.week
    }

    private func newest() async throws -> Release {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: Self.api)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    private func check() async throws {
        let release = try await newest()
        guard release.download != nil else { return }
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
            content.body = SelfUpdate.isPossible ? "Click to update and restart Mural." : "Click to download it from GitHub."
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
        await update()
    }
}
