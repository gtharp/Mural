import Carbon.HIToolbox
import MuralCore
import SwiftUI

@main
enum Launcher {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--restore") { Restorer.run() }
        if CommandLine.arguments.contains("--restore-once") { Restorer.runOnce() }
        MuralApp.main()
    }
}

struct MuralApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel.shared

    private static var windowSize: CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 720)
        return CGSize(width: min(1160, screen.width - 40), height: min(680, screen.height - 40))
    }

    var body: some Scene {
        Window("Mural", id: "main") {
            ContentView(model: model)
        }
        .defaultSize(Self.windowSize)
        .commands { MuralCommands(model: model) }

        MenuBarExtra("Mural", systemImage: "rectangle.split.2x1") {
            MenuBarContent(model: model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Before "did finish", so files the app was opened with arrive after the saved state is loaded.
    func applicationWillFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
        Updater.shared.start()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Mural lives in the menu bar and only takes a Dock icon while its window is open.
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeMain(_:)),
                                               name: NSWindow.didBecomeMainNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: nil)
        if launchedAtLogin {
            NSApp.windows.filter(Self.isMainWindow).forEach { $0.close() }
            NSApp.setActivationPolicy(.accessory)
            AppModel.shared.releaseEditorMemory()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppModel.shared.refreshLoginItemStatus()
    }

    @objc private func windowDidBecomeMain(_ note: Notification) {
        guard Self.isMainWindow(note.object) else { return }
        _ = NSApp.setActivationPolicy(.regular)
        AppModel.shared.prepareEditor()
    }

    @objc private func windowWillClose(_ note: Notification) {
        guard Self.isMainWindow(note.object) else { return }
        _ = NSApp.setActivationPolicy(.accessory)
        AppModel.shared.releaseEditorMemory()
    }

    private static func isMainWindow(_ object: Any?) -> Bool {
        guard let id = (object as? NSWindow)?.identifier?.rawValue else { return false }
        return id == "main" || id.hasPrefix("main-")
    }

    private var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }

    /// Images dropped on the Dock icon, or opened with Mural from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.add(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.saveNow() }
}

private struct MuralCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) { UpdateButton() }
        CommandGroup(replacing: .newItem) {
            Button("New Mural") { model.new() }.keyboardShortcut("n")
            Button("Choose Image…") { model.use(model.chooseFiles()) }.keyboardShortcut("o")
            Button("Add Layer…") { model.addLayers(model.chooseFiles()) }.keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Add Folder…") { model.add(model.chooseFiles(folders: true)) }
        }
        // Not `replacing`: this group also holds the standard Close command.
        CommandGroup(before: .saveItem) {
            Button("Save") {
                if model.isSaved { model.saveToLibrary() } else { promptAndSave() }
            }
            .keyboardShortcut("s")
            .disabled(model.current.layers.isEmpty)
            Button("Save As…") { promptAndSave() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.current.layers.isEmpty)
            Divider()
            Button("Export as PNG…") { model.export(as: .png) }.disabled(model.current.layers.isEmpty)
            Button("Export as PDF…") { model.export(as: .pdf) }.disabled(model.current.layers.isEmpty)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo)
            Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
        }
        CommandMenu("Wallpaper") {
            Button("Set Wallpaper") { model.apply() }
                .keyboardShortcut(.return)
                .disabled(model.current.layers.isEmpty)
        }
    }

    private func promptAndSave() {
        let alert = NSAlert()
        alert.messageText = "Save this mural"
        alert.informativeText = "It will appear in the sidebar and the menu bar."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = model.current.name.isEmpty ? model.current.layers.last?.image.name ?? "" : model.current.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.layout()
        alert.window.initialFirstResponder = field
        alert.window.makeFirstResponder(field)
        if alert.runModal() == .alertFirstButtonReturn { model.saveToLibrary(name: field.stringValue) }
    }
}

private struct UpdateButton: View {
    private let updater = Updater.shared

    var body: some View {
        if let version = updater.available {
            Button(updater.isInstalling ? "Updating Mural…" : SelfUpdate.isPossible ? "Update to Mural \(version)" : "Download Mural \(version)…") {
                updater.update()
            }
            .disabled(updater.isInstalling)
        } else {
            Button("Check for Updates…") { updater.checkNow() }
        }
    }
}

private struct MenuBarContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open Mural") {
            NSApp.setActivationPolicy(.regular)
            openWindow(id: "main")
            NSApp.activate()
        }
        if !model.library.isEmpty {
            Divider()
            ForEach(model.library) { saved in
                Button(saved.name) { model.open(saved); model.apply() }
            }
        }
        Divider()
        Toggle("Show on All Spaces", isOn: $model.allSpaces)
        Toggle("Restore Wallpaper at Login", isOn: $model.restoreAtLogin)
        Toggle("Launch at Login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        Divider()
        UpdateButton()
        Button("Quit Mural") { NSApp.terminate(nil) }
    }
}
