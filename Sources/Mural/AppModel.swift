import AppKit
import MuralCore
import Observation
import ServiceManagement
import UniformTypeIdentifiers

/// Everything that is written to disk.
struct SavedState: Codable {
    var current = Composition()
    var applied: Composition?
    var files: [String: String] = [:]
    var signature = ""
    var library: [Composition] = []
    var folders: [String] = []
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var displays: [Display] = []
    private(set) var current = Composition()
    private(set) var library: [Composition] = []
    private(set) var folders: [String] = []
    private(set) var isApplying = false
    /// Bumped when a preview finishes loading, so the canvas redraws.
    private(set) var previewRevision = 0
    var selection: Layer.ID?
    var errorMessage: String?

    /// What the user last set as wallpaper. Changes of arrangement always refit this original,
    /// so unplugging and replugging a display brings back exactly what was there.
    private var applied: Composition?
    private var files: [String: String] = [:]
    private var signature = ""

    @ObservationIgnored let previews = PreviewCache()
    @ObservationIgnored private var undoStack: [Composition] = []
    @ObservationIgnored private var redoStack: [Composition] = []
    @ObservationIgnored private var lastEdit = (key: "", time: Date.distantPast)
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var refitTask: Task<Void, Never>?
    @ObservationIgnored private var applyTask: Task<Void, Never>?
    @ObservationIgnored private var spaceObserver: NSObjectProtocol?
    private var undoCounts = (undo: 0, redo: 0)

    @ObservationIgnored private let support = URL.applicationSupportDirectory.appending(path: "Mural")
    private var stateFile: URL { support.appending(path: "state.json") }
    private var wallpapers: URL { support.appending(path: "Wallpapers") }

    var allSpaces: Bool = UserDefaults.standard.object(forKey: "allSpaces") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(allSpaces, forKey: "allSpaces")
            updateSpaceObserver()
            syncSpace()
        }
    }
    var restoreAtLogin = Restorer.isOn { didSet { Restorer.setOn(restoreAtLogin) } }
    var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    var layout: DisplayLayout { current.layout(for: displays) }
    var selectedLayer: Layer? { current.layers.first { $0.id == selection } }
    var isSaved: Bool { library.contains { $0.id == current.id } }
    var canUndo: Bool { undoCounts.undo > 0 }
    var canRedo: Bool { undoCounts.redo > 0 }

    // MARK: Lifecycle

    func start() {
        displays = Desktop.displays()
        load()
        current = current.adapted(to: displays)
        selection = current.layers.last?.id
        previews.onLoad = { [weak self] in self?.previewRevision += 1 }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppModel.shared.scheduleRefit() }
        }
        updateSpaceObserver()
        refitWallpaper()
        if applied != nil { Restorer.register() }
    }

    private func updateSpaceObserver() {
        if allSpaces, spaceObserver == nil {
            spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { AppModel.shared.syncSpace() }
            }
        } else if !allSpaces, let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
    }

    func prepareEditor() {
        previews.clearFailed()
        previewRevision += 1
    }

    func releaseEditorMemory() {
        previews.clear()
        ThumbnailCache.clear()
    }

    func refreshLoginItemStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Displays come and go in bursts while docking, so wait for things to settle.
    private func scheduleRefit() {
        refitTask?.cancel()
        refitTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            displaysChanged()
        }
    }

    private func displaysChanged() {
        let previous = displays
        displays = Desktop.displays()
        guard !displays.isEmpty, displays != previous else { return syncSpace() }
        // If the canvas still shows the wallpaper, refit from the original here too.
        if var original = applied, original.adapted(to: previous).layers == current.layers {
            (original.id, original.name) = (current.id, current.name)
            (original.gap, original.background) = (current.gap, current.background)
            current = original
        }
        current = current.adapted(to: displays)
        save()
        refitWallpaper()
    }

    private func refitWallpaper() {
        guard let applied, !displays.isEmpty else { return }
        if isWallpaperCurrent(applied) {
            syncSpace()
        } else {
            setWallpaper(applied.adapted(to: displays))
        }
    }

    /// macOS keeps a separate picture per Space, so set ours whenever a new Space comes into view.
    private func syncSpace() {
        guard allSpaces, !files.isEmpty else { return }
        if let applied, !isApplying, !isWallpaperCurrent(applied) {
            refitWallpaper()
            return
        }
        try? Desktop.show(files.mapValues { URL(fileURLWithPath: $0) })
    }

    // MARK: Wallpaper

    func apply() {
        guard !current.layers.isEmpty else { return }
        setWallpaper(current, commitApplied: current)
    }

    /// Puts the wallpaper back without opening the app. See `Restorer`.
    func restore(mayRender: Bool) async {
        guard let state = try? readState() else { return }
        use(state)
        displays = Desktop.displays()
        guard let applied, !displays.isEmpty else { return }
        if isWallpaperCurrent(applied) || !mayRender {
            try? Desktop.show(files.mapValues { URL(fileURLWithPath: $0) }, replacingOnly: wallpapers)
        } else {
            setWallpaper(applied.adapted(to: displays), replacingOnly: wallpapers)
            await applyTask?.value
            saveNow()
        }
    }

    /// Whether the files on disk are for the displays as they are now.
    private func isWallpaperCurrent(_ applied: Composition) -> Bool {
        guard !displays.isEmpty, signature == applied.layout(for: displays).signature else { return false }
        return displays.allSatisfy { display in
            files[display.id].map { FileManager.default.fileExists(atPath: $0) } == true
        }
    }

    private func setWallpaper(_ composition: Composition, commitApplied: Composition? = nil,
                              replacingOnly ours: URL? = nil) {
        applyTask?.cancel()
        isApplying = true
        let displays = displays, folder = wallpapers
        applyTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Desktop.render(composition, displays: displays, into: folder) }
            }.value
            guard !Task.isCancelled else { return }
            isApplying = false
            do {
                let rendered = try result.get()
                if let commitApplied {
                    applied = commitApplied
                    Restorer.register()
                }
                files = rendered.mapValues(\.path)
                signature = composition.layout(for: displays).signature
                save()
                try Desktop.show(rendered, replacingOnly: ours)
                let protected = Set(rendered.values.map { $0.deletingLastPathComponent().standardizedFileURL })
                Desktop.prune(folder, protecting: protected)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func export(as type: UTType) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = current.name.isEmpty ? "Mural" : current.name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let composition = current, layout = layout
        Task {
            do {
                try await Task.detached { try Compositor.export(composition, layout: layout, to: url, as: type) }.value
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Editing

    /// Every change goes through here. Edits that share a `key` in quick succession undo together.
    func edit(_ key: String? = nil, _ change: (inout Composition) -> Void) {
        var next = current
        change(&next)
        next.place(on: displays)
        guard next != current else { return }
        let continuing = key != nil && key == lastEdit.key && Date().timeIntervalSince(lastEdit.time) < 0.8
        if !continuing {
            undoStack = undoStack.suffix(99) + [current]
        }
        redoStack = []
        lastEdit = (key ?? "", .now)
        show(next)
    }

    func editSelected(_ key: String? = nil, _ change: (inout Layer) -> Void) {
        guard let i = current.layers.firstIndex(where: { $0.id == selection }) else { return }
        edit(key.map { "\($0) \(current.layers[i].id)" }) { change(&$0.layers[i]) }
    }

    /// Ends a run of merged edits, e.g. when the mouse is released.
    func endEdit() { lastEdit.key = "" }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(current)
        endEdit()
        show(previous.adapted(to: displays))
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(current)
        endEdit()
        show(next.adapted(to: displays))
    }

    private func show(_ composition: Composition) {
        current = composition
        undoCounts = (undoStack.count, redoStack.count)
        if selectedLayer == nil { selection = composition.layers.last?.id }
        previews.keepOnly(Set(composition.layers.map(\.image.path)))
        save()
    }

    /// Shows images: one across every display (or on `target`), several as one per display, left to right.
    func use(_ urls: [URL], on target: String? = nil) {
        let images = readable(urls)
        guard let first = images.first else { return }
        var used: UUID?
        edit {
            if images.count == 1 || displays.count < 2 || target != nil {
                used = $0.use(first, on: target)
            } else {
                let ordered = displays.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
                for (image, display) in zip(images, ordered) { used = $0.use(image, on: display.id) }
            }
        }
        if let used { selection = used }
    }

    /// Adds images on top, each at its natural shape inside the wall, ready to be arranged.
    func addLayers(_ urls: [URL]) {
        let images = readable(urls)
        guard !images.isEmpty else { return }
        let bounds = layout.bounds
        guard !bounds.isNull else { return }
        let layers = images.enumerated().map { i, image in
            let box = bounds.insetBy(dx: bounds.width * 0.2, dy: bounds.height * 0.2)
                .offsetBy(dx: CGFloat(i) * 60, dy: CGFloat(i) * 60)
            return current.layers.isEmpty && images.count == 1
                ? Layer(image: image)
                : Layer(image: image, placement: .custom, frame: Geometry.place(image.size, in: box, .fit))
        }
        edit { $0.layers += layers }
        selection = layers.last?.id
    }

    private func readable(_ urls: [URL]) -> [ImageRef] {
        let images = urls.filter(ImageLoader.isSupported).compactMap(ImageLoader.reference)
        if images.isEmpty, let url = urls.first {
            errorMessage = "“\(url.lastPathComponent)” isn’t an image Mural can read."
        }
        return images
    }

    func setTarget(_ target: String?, mirrored: Bool = false) {
        editSelected {
            $0.target = target
            $0.mirrored = mirrored
            if $0.placement == .custom { $0.placement = .fill }
        }
    }

    func removeSelected() {
        guard let selection else { return }
        edit { $0.layers.removeAll { $0.id == selection } }
    }

    /// Moves the selected layer up (+1) or down (-1) the stack.
    func moveSelected(_ step: Int) {
        guard let i = current.layers.firstIndex(where: { $0.id == selection }),
              current.layers.indices.contains(i + step) else { return }
        edit { $0.layers.swapAt(i, i + step) }
    }

    // MARK: Library and folders

    func new() {
        edit {
            var fresh = Composition()
            fresh.gap = $0.gap
            $0 = fresh
        }
    }

    func saveToLibrary(name: String? = nil) {
        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            current.id = UUID()
            current.name = trimmed.isEmpty ? "Untitled" : trimmed
            library.append(current)
        } else if let i = library.firstIndex(where: { $0.id == current.id }) {
            library[i] = current
        }
        save()
    }

    func open(_ saved: Composition) {
        edit { $0 = saved.adapted(to: displays) }
        selection = current.layers.last?.id
    }

    func removeFromLibrary(_ saved: Composition) {
        library.removeAll { $0.id == saved.id }
        save()
    }

    func add(_ urls: [URL], on target: String? = nil) {
        let isFolder = { (url: URL) in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        let paths = urls.filter(isFolder).map(\.path).filter { !folders.contains($0) }
        if !paths.isEmpty {
            folders += paths
            save()
        }
        let images = urls.filter { !isFolder($0) }
        if !images.isEmpty { use(images, on: target) }
    }

    func removeFolder(_ path: String) {
        folders.removeAll { $0 == path }
        save()
    }

    func chooseFiles(folders: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.allowsMultipleSelection = true
        if !folders { panel.allowedContentTypes = ImageLoader.types }
        return panel.runModal() == .OK ? panel.urls : []
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = "Mural couldn’t change its login item. \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Persistence

    private func readState() throws -> SavedState? {
        guard FileManager.default.fileExists(atPath: stateFile.path) else { return nil }
        let data = try Data(contentsOf: stateFile)
        return try JSONDecoder().decode(SavedState.self, from: data)
    }

    private func use(_ state: SavedState) {
        current = state.current
        applied = state.applied
        files = state.files
        signature = state.signature
        library = state.library
        folders = state.folders
    }

    private func load() {
        do {
            if let state = try readState() { use(state) }
        } catch {
            // Never overwrite a library we failed to read.
            let backup = support.appending(path: "state-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: stateFile, to: backup)
            errorMessage = "Mural couldn’t read its saved data and started fresh. The old file was kept at \(backup.path)."
        }
    }

    private func save() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { saveNow() }
        }
    }

    func saveNow() {
        let state = SavedState(current: current, applied: applied, files: files, signature: signature,
                               library: library, folders: folders)
        do {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
        } catch {
            errorMessage = "Mural couldn’t save its data. \(error.localizedDescription)"
        }
    }
}
