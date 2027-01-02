import MuralCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var showInspector = true

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 420)
        } detail: {
            CanvasView(model: model, composition: model.current, displays: model.displays,
                       selection: model.selection, revision: model.previewRevision)
                .overlay {
                    if model.current.layers.isEmpty { emptyState }
                }
                .frame(minWidth: 420, minHeight: 320)
                .inspector(isPresented: $showInspector) {
                    Inspector(model: model)
                        .inspectorColumnWidth(min: 230, ideal: 260, max: 340)
                }
                .toolbar { toolbar }
        }
        .navigationTitle(model.current.name.isEmpty ? "Mural" : model.current.name)
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {} message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text("Drop an image here").font(.title2.weight(.semibold))
            Text("It spans all your displays. Hold Option to use just one.")
                .foregroundStyle(.secondary)
            Button("Choose Image…") { model.use(model.chooseFiles()) }
                .padding(.top, 4)
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button("Choose Image", systemImage: "photo.badge.plus") { model.use(model.chooseFiles()) }
                .help("Choose an image for the wall")
        }
        ToolbarItem {
            Button("Inspector", systemImage: "sidebar.right") { showInspector.toggle() }
                .help("Show or hide the inspector")
        }
        ToolbarItem(placement: .primaryAction) {
            Button { model.apply() } label: {
                Text(model.isApplying ? "Setting…" : "Set Wallpaper")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.current.layers.isEmpty || model.isApplying)
            .help("Use this as your desktop picture (⌘↩)")
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    let model: AppModel
    @State private var folderImages: [String: [URL]] = [:]
    @State private var folderStamps: [String: Date] = [:]
    @State private var refresh = 0
    @AppStorage("collapsedFolders") private var collapsed = ""

    var body: some View {
        List {
            Section("Saved") {
                if model.library.isEmpty {
                    Text("Save a mural to reuse it later.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(model.library) { saved in
                    Button { model.open(saved) } label: {
                        Label(saved.name, systemImage: "photo.on.rectangle.angled")
                            .fontWeight(saved.id == model.current.id ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(saved.id == model.current.id ? .isSelected : [])
                    .contextMenu {
                        Button("Set as Wallpaper") { model.open(saved); model.apply() }
                        Button("Delete", role: .destructive) { model.removeFromLibrary(saved) }
                    }
                }
            }
            ForEach(model.folders, id: \.self) { path in
                Section(isExpanded: expanded(path)) {
                    grid(folderImages[path])
                } header: {
                    Text((path as NSString).lastPathComponent)
                        .help(path)
                        .contextMenu {
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            }
                            Button("Remove from Sidebar") { model.removeFolder(path) }
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Add Folder…", systemImage: "plus") { model.add(model.chooseFiles(folders: true)) }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        }
        .task(id: "\(refresh)\(model.folders)") { await scan() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh += 1
        }
    }

    @ViewBuilder private func grid(_ images: [URL]?) -> some View {
        if let images, images.isEmpty {
            Text("No images in this folder.").font(.callout).foregroundStyle(.secondary)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], spacing: 6) {
                ForEach(images ?? [], id: \.self) { url in
                    Button { model.use([url]) } label: { Thumbnail(url: url) }
                        .buttonStyle(.plain)
                        .help(url.lastPathComponent)
                        .accessibilityLabel(url.lastPathComponent)
                        .draggable(url)
                        .contextMenu {
                            Button("Span All Displays") { model.use([url]) }
                            ForEach(model.displays) { display in
                                Button("Show on \(display.name)") { model.use([url], on: display.id) }
                            }
                            Divider()
                            Button("Add as Layer") { model.addLayers([url]) }
                        }
                }
            }
        }
    }

    private func expanded(_ path: String) -> Binding<Bool> {
        Binding {
            !collapsed.split(separator: "\n").contains(Substring(path))
        } set: { open in
            var paths = collapsed.split(separator: "\n").map(String.init).filter { $0 != path }
            if !open { paths.append(path) }
            collapsed = paths.joined(separator: "\n")
        }
    }

    private func scan() async {
        let folders = model.folders
        let existingImages = folderImages
        let existingStamps = folderStamps
        let (images, stamps) = await Task.detached(priority: .utility) {
            var nextImages: [String: [URL]] = [:]
            var nextStamps: [String: Date] = [:]
            for path in folders {
                let dir = URL(fileURLWithPath: path)
                let stamp = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let stamp, existingStamps[path] == stamp, let cached = existingImages[path] {
                    nextImages[path] = cached
                    nextStamps[path] = stamp
                    continue
                }
                let files = (try? FileManager.default.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
                nextImages[path] = files.filter { url in
                    (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true
                        && ImageLoader.isSupported(url)
                }.sorted {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
                if let stamp { nextStamps[path] = stamp }
            }
            return (nextImages, nextStamps)
        }.value
        folderImages = images
        folderStamps = stamps
    }
}

@MainActor
enum ThumbnailCache {
    private static let cache: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.countLimit = 200
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    static func image(for url: URL) -> CGImage? { cache.object(forKey: url as NSURL) }

    static func store(_ image: CGImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
    }

    static func clear() { cache.removeAllObjects() }
}

private actor ThumbnailDecodeGate {
    static let shared = ThumbnailDecodeGate()
    private let limit = 4
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            active = max(0, active - 1)
        }
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(1.5, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: 5))
            .contentShape(.rect)
            .task(id: url) {
                if let cached = ThumbnailCache.image(for: url) { image = cached; return }
                await ThumbnailDecodeGate.shared.acquire()
                let loaded: CGImage?
                if Task.isCancelled {
                    loaded = nil
                } else {
                    let url = url
                    loaded = await Task.detached(priority: .utility) { ImageLoader.load(url, maxSide: 280) }.value
                }
                await ThumbnailDecodeGate.shared.release()
                guard !Task.isCancelled else { return }
                if let loaded { ThumbnailCache.store(loaded, for: url) }
                image = loaded
            }
    }
}

// MARK: - Inspector

private struct Inspector: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            if let layer = model.selectedLayer { imageSection(layer) }
            layersSection
            Section("Wall") {
                ColorPicker("Background", selection: background, supportsOpacity: false)
                if model.displays.count > 1 {
                    LabeledContent("Bezel gap") {
                        Text("\(Int(model.current.gap)) pt").monospacedDigit()
                    }
                    Slider(value: gap, in: 0...300) { Text("Bezel gap") }
                        .labelsHidden()
                        .accessibilityValue("\(Int(model.current.gap)) points")
                        .help("Hides the strip of image that would fall behind the display edges, so lines run straight across")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func imageSection(_ layer: Layer) -> some View {
        Section(layer.image.name) {
            Picker("Show on", selection: coverage(of: layer)) {
                Text("All Displays").tag(Coverage.span)
                if model.layout.canMirror || layer.mirrored {
                    Text("All Displays, Mirrored").tag(Coverage.mirror)
                }
                ForEach(model.displays) { Text($0.name).tag(Coverage.display($0.id)) }
                if let target = layer.target, model.layout.regions[target] == nil {
                    Text("Disconnected Display").tag(Coverage.display(target))
                }
            }
            LabeledContent("Flip") {
                HStack {
                    flip("Flip Horizontally", "arrow.left.and.right.righttriangle.left.righttriangle.right", layer, \.flipX)
                    flip("Flip Vertically", "arrow.up.and.down.righttriangle.up.righttriangle.down", layer, \.flipY)
                }
            }
            Picker("Fit", selection: Binding(
                get: { layer.placement },
                set: { placement in model.editSelected { $0.placement = placement } }
            )) {
                Text("Fill").tag(Placement.fill)
                Text("Fit").tag(Placement.fit)
                Text("Stretch").tag(Placement.stretch)
                Text("Custom").tag(Placement.custom)
            }
            if let region = model.layout.region(for: layer) {
                let full = Geometry.place(layer.image.size, in: region, .fill).width
                if full > 0, layer.frame.width > 0 {
                    let ratio = layer.frame.width / full
                    let percent = Int((ratio * 100).rounded())
                    LabeledContent("Size") { Text("\(percent)%").monospacedDigit() }
                    Slider(value: Binding(
                        get: { min(4, max(0.1, ratio)) },
                        set: { zoom(layer, to: full * $0, in: region) }
                    ), in: 0.1...4) { Text("Size") }
                        .labelsHidden()
                        .accessibilityValue("\(percent) percent")
                }
            }
            let opacityPercent = Int((layer.opacity * 100).rounded())
            LabeledContent("Opacity") { Text("\(opacityPercent)%").monospacedDigit() }
            Slider(value: Binding(
                get: { layer.opacity },
                set: { value in model.editSelected("opacity") { $0.opacity = value } }
            ), in: 0...1) { Text("Opacity") }
                .labelsHidden()
                .accessibilityValue("\(opacityPercent) percent")
        }
    }

    /// What an image covers, as one choice.
    private enum Coverage: Hashable {
        case span, mirror, display(String)
    }

    private func coverage(of layer: Layer) -> Binding<Coverage> {
        Binding {
            layer.target.map(Coverage.display) ?? (layer.mirrored ? .mirror : .span)
        } set: {
            switch $0 {
            case .span: model.setTarget(nil)
            case .mirror: model.setTarget(nil, mirrored: true)
            case .display(let id): model.setTarget(id)
            }
        }
    }

    private func flip(_ title: String, _ icon: String, _ layer: Layer, _ key: WritableKeyPath<Layer, Bool>) -> some View {
        Toggle(title, systemImage: icon, isOn: Binding(
            get: { layer[keyPath: key] },
            set: { on in model.editSelected { $0[keyPath: key] = on } }
        ))
        .toggleStyle(.button)
        .labelStyle(.iconOnly)
        .help(title)
    }

    private var layersSection: some View {
        Section("Layers") {
            ForEach(model.current.layers.reversed()) { layer in
                Button { model.selection = layer.id } label: {
                    HStack {
                        Text(layer.image.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if layer.id == model.selection {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(layer.id == model.selection ? .isSelected : [])
            }
            HStack(spacing: 14) {
                Button("Add Layer", systemImage: "plus") { model.addLayers(model.chooseFiles()) }
                    .help("Add an image layer")
                Button("Remove Layer", systemImage: "minus") { model.removeSelected() }
                    .disabled(model.selectedLayer == nil)
                    .help("Remove the selected layer")
                Spacer()
                Button("Bring Forward", systemImage: "arrow.up") { model.moveSelected(1) }
                    .disabled(model.selectedLayer == nil || model.selection == model.current.layers.last?.id)
                    .help("Bring the selected layer forward")
                Button("Send Backward", systemImage: "arrow.down") { model.moveSelected(-1) }
                    .disabled(model.selectedLayer == nil || model.selection == model.current.layers.first?.id)
                    .help("Send the selected layer backward")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }

    private func zoom(_ layer: Layer, to width: CGFloat, in region: CGRect) {
        guard layer.frame.width > 0 else { return }
        let center = CGPoint(x: region.midX, y: region.midY)
        model.editSelected("zoom") {
            $0.frame = Geometry.zoom(layer.frame, by: width / layer.frame.width, about: center)
            $0.placement = .custom
        }
    }

    private var gap: Binding<Double> {
        Binding { model.current.gap } set: { value in model.edit("gap") { $0.gap = value.rounded() } }
    }

    private var background: Binding<Color> {
        Binding {
            let c = model.current.background
            return Color(.sRGB, red: c.red, green: c.green, blue: c.blue)
        } set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            model.edit("background") {
                $0.background = RGB(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent)
            }
        }
    }
}
