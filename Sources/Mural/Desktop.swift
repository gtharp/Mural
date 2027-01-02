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
        let oursPrefix = ours.map { $0.standardizedFileURL.path + "/" }
        var firstError: Error?
        for screen in NSScreen.screens {
            let current = NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL.path
            guard let file = files[id(of: screen)]?.standardizedFileURL,
                  current != file.path,
                  FileManager.default.fileExists(atPath: file.path) else { continue }
            if let oursPrefix, let current, !current.hasPrefix(oursPrefix),
               !current.hasPrefix("/System/Library/CoreServices/") { continue }
            do {
                try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleAxesIndependently.rawValue,
                    .allowClipping: true,
                ])
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    /// Renders one native-resolution file per display. Each batch gets its own folder, because macOS
    /// keeps showing the old picture when a file is replaced in place.
    nonisolated static func render(_ composition: Composition, displays: [Display], into folder: URL) throws -> [String: URL] {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let batch = folder.appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        do {
            try Task.checkCancellation()
            let layout = composition.layout(for: displays)
            let sources = Compositor.Sources(composition, displays: displays)
            var files: [String: URL] = [:]
            for (i, display) in displays.enumerated() {
                try Task.checkCancellation()
                guard let area = layout.regions[display.id] else { continue }
                try autoreleasepool {
                    let image = try Compositor.render(composition, layout: layout, area: area,
                                                      scale: display.scale, sources: sources)
                    try Task.checkCancellation()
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
    nonisolated static func prune(_ folder: URL, keeping count: Int = 6, protecting protected: Set<URL> = []) {
        let protectedPaths = Set(protected.map { $0.standardizedFileURL.path })
        let batches = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )) ?? []
        let sorted = batches.sorted { a, b in
            let ka = batchOrder(a.lastPathComponent), kb = batchOrder(b.lastPathComponent)
            if ka != kb { return ka > kb }
            return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedDescending
        }
        for old in sorted.dropFirst(count) where !protectedPaths.contains(old.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    private nonisolated static func batchOrder(_ name: String) -> Int64 {
        Int64(name.prefix { $0.isNumber }) ?? -1
    }
}
