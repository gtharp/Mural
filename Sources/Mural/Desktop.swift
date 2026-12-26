import AppKit
import MuralCore
import UniformTypeIdentifiers

/// Talks to macOS about displays and their desktop pictures.
@MainActor
enum Desktop {
    static func displays() -> [Display] {
        // Screen coordinates are y-up from the main display's bottom-left corner; ours are y-down.
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return [] }
        return NSScreen.screens.map { screen in
            let f = screen.frame
            return Display(id: id(of: screen), name: screen.localizedName,
                           frame: CGRect(x: f.minX, y: mainHeight - f.maxY, width: f.width, height: f.height),
                           scale: screen.backingScaleFactor)
        }
    }

    /// A display's identity that survives unplugging and restarts.
    private static func id(of screen: NSScreen) -> String {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let number = (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return "\(number)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// Points each display at its file, for the Space it is showing now. Displays already set are left alone.
    /// With `ours`, only pictures from that folder and macOS's default are replaced, because anything
    /// else was chosen by the user outside Mural.
    static func show(_ files: [String: URL], replacingOnly ours: URL? = nil) throws {
        for screen in NSScreen.screens {
            let current = NSWorkspace.shared.desktopImageURL(for: screen)?.path
            guard let file = files[id(of: screen)], current != file.path else { continue }
            if let ours, let current, !current.hasPrefix(ours.path + "/"),
               !current.hasPrefix("/System/Library/CoreServices/") { continue }
            try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
                .imageScaling: NSImageScaling.scaleAxesIndependently.rawValue,
                .allowClipping: true,
            ])
        }
    }

    /// Renders one native-resolution file per display. Each batch gets its own folder, because macOS
    /// keeps showing the old picture when a file is replaced in place.
    nonisolated static func render(_ composition: Composition, displays: [Display], into folder: URL) throws -> [String: URL] {
        let batch = folder.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        do {
            let layout = composition.layout(for: displays)
            let sources = Compositor.Sources(composition, scale: displays.map(\.scale).max() ?? 1)
            var files: [String: URL] = [:]
            for (i, display) in displays.enumerated() {
                guard let area = layout.regions[display.id] else { continue }
                try autoreleasepool {
                    let image = try Compositor.render(composition, layout: layout, area: area,
                                                      scale: display.scale, sources: sources)
                    var file = batch.appendingPathComponent("Display \(i + 1).heic")
                    do {
                        try Compositor.write(image, to: file, as: .heic)
                    } catch {
                        file = batch.appendingPathComponent("Display \(i + 1).png")
                        try Compositor.write(image, to: file, as: .png)
                    }
                    files[display.id] = file
                }
            }
            return files
        } catch {
            try? FileManager.default.removeItem(at: batch)
            throw error
        }
    }

    /// Other Spaces may still show recent batches, so a few are kept.
    nonisolated static func prune(_ folder: URL, keeping count: Int = 6) {
        let batches = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for old in batches.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(count) {
            try? FileManager.default.removeItem(at: old)
        }
    }
}
