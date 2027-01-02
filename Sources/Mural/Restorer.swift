import AppKit
import ServiceManagement

/// macOS files wallpaper under IDs for the display and the Space, and falls back to the main display's
/// picture when a restart or an update changes them. So at login, a background copy of Mural
/// (`Mural --restore`) puts the wallpaper back and quits within about a minute. It has no windows or icons.
@MainActor
enum Restorer {
    private static let agent = SMAppService.agent(plistName: "io.github.gtharp.mural.restore.plist")

    static var isOn: Bool { UserDefaults.standard.object(forKey: "restoreAtLogin") as? Bool ?? true }

    static func setOn(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "restoreAtLogin")
        if on { register() } else { try? agent.unregister() }
    }

    /// Fails quietly if the user turned Mural off in System Settings > Login Items, which is their call.
    static func register() {
        // An app opened straight from a download runs from a temporary place that won't exist later.
        guard isOn, agent.status != .enabled, Bundle.main.bundleURL.pathExtension == "app",
              !Bundle.main.bundlePath.contains("/AppTranslocation/") else { return }
        do { try agent.register() } catch { NSLog("Mural can’t restore wallpaper at login: \(error)") }
    }

    private nonisolated static let muralAlreadyOpenStatus: Int32 = 2

    /// Displays and the wallpaper service come up gradually after login, so this looks several times.
    /// Each look is a short-lived process of its own: macOS takes a process that uses AppKit for the
    /// open app, and would refuse to open Mural for as long as this one waits.
    nonisolated static func run() -> Never {
        for (pass, delay) in [0, 5, 10, 15, 30].enumerated() {
            sleep(UInt32(delay))
            let look = Process()
            look.executableURL = Bundle.main.executableURL
            look.arguments = pass > 1 ? ["--restore-once", "--render"] : ["--restore-once"]
            if (try? look.run()) != nil {
                look.waitUntilExit()
                if look.terminationStatus == muralAlreadyOpenStatus { exit(0) }
            }
        }
        exit(0)
    }

    static func runOnce() -> Never {
        Task {
            // If Mural itself is open, it takes care of this.
            if isMuralOpen { exit(muralAlreadyOpenStatus) }
            await AppModel.shared.restore(mayRender: CommandLine.arguments.contains("--render"))
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }

    private static var isMuralOpen: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != getpid() }
    }
}
