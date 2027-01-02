import AppKit
import MuralCore
import SwiftUI

/// The editable picture of the wall.
struct CanvasView: NSViewRepresentable {
    let model: AppModel
    // Read here so SwiftUI redraws the canvas whenever any of them change.
    let composition: Composition
    let displays: [Display]
    let selection: Layer.ID?
    let revision: Int

    func makeNSView(context: Context) -> WallView { WallView(model: model) }

    func updateNSView(_ view: WallView, context: Context) {
        view.needsDisplay = true
        if !view.isDragging { view.window?.invalidateCursorRects(for: view) }
    }
}

final class WallView: NSView {
    private let model: AppModel
    private var drag: Drag?
    private var dropTarget: CGRect?

    var isDragging: Bool { drag != nil }

    private struct Drag {
        var layer: Layer.ID
        var start: CGPoint
        var frame: CGRect
        /// The corner that stays put while resizing; nil when moving.
        var anchor: CGPoint?
        /// Where a mirrored image was grabbed, so it follows the pointer on reversed displays too.
        var fold: Fold?
    }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
        setAccessibilityRole(.image)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 4, yRadius: 4).fill()
    }

    override func accessibilityLabel() -> String? { "Wall preview" }

    override func accessibilityHelp() -> String? {
        "Arrow keys move the selected image, Shift-Arrow moves faster, plus and minus resize, and Delete removes it."
    }

    override func accessibilityValue() -> Any? {
        let displays = model.displays.count, layers = model.current.layers.count
        let summary = "\(displays) \(displays == 1 ? "display" : "displays"), \(layers) \(layers == 1 ? "layer" : "layers")"
        guard let selected = model.selectedLayer else { return summary }
        return "\(summary). Selected: \(selected.image.name)."
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let drag {
            if drag.anchor == nil { NSCursor.pop() }
            self.drag = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    // MARK: Coordinates

    private var scale: CGFloat {
        let wall = model.layout.bounds
        guard !wall.isNull, wall.width > 0, wall.height > 0 else { return 1 }
        return max(0.001, min((bounds.width - 96) / wall.width, (bounds.height - 96) / wall.height))
    }

    private var origin: CGPoint {
        let wall = model.layout.bounds
        guard !wall.isNull else { return .zero }
        return CGPoint(x: bounds.midX - wall.midX * scale, y: bounds.midY - wall.midY * scale)
    }

    private func toView(_ r: CGRect) -> CGRect {
        CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
    }

    private func toWall(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale)
    }

    private func wallPoint(_ event: NSEvent) -> CGPoint { toWall(convert(event.locationInWindow, from: nil)) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let layout = model.layout, composition = model.current
        guard !layout.bounds.isNull else { return }

        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = drag == nil ? .medium : .low
        // A faint ghost shows what is cropped away around the displays.
        for layer in composition.layers where layer.target == nil {
            if let image = model.previews.image(for: layer.image) {
                Compositor.draw(image, for: layer, alpha: 0.18 * layer.opacity, ctx: ctx)
            }
        }
        for region in layout.regions.values {
            Compositor.draw(composition, layout: layout, area: region, ctx: ctx) { model.previews.image(for: $0.image) }
        }
        ctx.restoreGState()

        for display in layout.displays {
            guard let region = layout.regions[display.id].map(toView) else { continue }
            NSColor.separatorColor.setStroke()
            NSBezierPath(rect: region.insetBy(dx: -0.5, dy: -0.5)).stroke()
            drawLabel(display.name, in: region)
        }
        if let layer = model.selectedLayer, layout.region(for: layer.target) != nil { drawSelection(layer) }
        if let dropTarget {
            NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
            dropTarget.fill(using: .sourceOver)
        }
        for layer in composition.layers where model.previews.isMissing(layer.image) {
            guard layout.region(for: layer.target) != nil else { continue }
            drawLabel("Missing: \(layer.image.name)", in: toView(layer.frame).intersection(bounds), centered: true)
        }
    }

    private func drawLabel(_ text: String, in rect: CGRect, centered: Bool = false) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
        ])
        let size = string.size()
        guard size.width + 24 < rect.width, size.height + 16 < rect.height else { return }
        let pill = centered
            ? CGRect(x: rect.midX - size.width / 2 - 7, y: rect.midY - 10, width: size.width + 14, height: 20)
            : CGRect(x: rect.minX + 8, y: rect.maxY - 28, width: size.width + 14, height: 20)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10).fill()
        string.draw(at: CGPoint(x: pill.minX + 7, y: pill.midY - size.height / 2))
    }

    private func drawSelection(_ layer: Layer) {
        let frame = toView(layer.frame)
        NSColor.controlAccentColor.setStroke()
        let outline = NSBezierPath(rect: frame)
        outline.lineWidth = 1.5
        outline.stroke()
        for (corner, _) in corners(of: layer.frame) {
            let dot = NSBezierPath(ovalIn: handle(at: corner))
            NSColor.white.setFill()
            dot.fill()
            dot.lineWidth = 1.5
            dot.stroke()
        }
    }

    /// Each corner with the opposite one, in wall coordinates.
    private func corners(of f: CGRect) -> [(CGPoint, CGPoint)] {
        let tl = CGPoint(x: f.minX, y: f.minY), tr = CGPoint(x: f.maxX, y: f.minY)
        let bl = CGPoint(x: f.minX, y: f.maxY), br = CGPoint(x: f.maxX, y: f.maxY)
        return [(tl, br), (tr, bl), (bl, tr), (br, tl)]
    }

    private func handle(at p: CGPoint) -> CGRect {
        CGRect(x: origin.x + p.x * scale - 5, y: origin.y + p.y * scale - 5, width: 10, height: 10)
    }

    override func resetCursorRects() {
        guard let layer = model.selectedLayer else { return }
        addCursorRect(toView(layer.mirrored ? model.layout.bounds : layer.frame).intersection(bounds), cursor: .openHand)
        for (corner, _) in corners(of: layer.frame) {
            let rect = handle(at: corner).insetBy(dx: -4, dy: -4).intersection(bounds)
            if !rect.isEmpty { addCursorRect(rect, cursor: .crosshair) }
        }
    }

    // MARK: Mouse, trackpad and keyboard

    private func layer(at p: CGPoint) -> Layer? {
        let layout = model.layout
        return model.current.layers.last { layer in
            guard layer.frame.contains(unfold(p, for: layer)), let region = layout.region(for: layer.target) else { return false }
            return layer.target == nil || region.contains(p)
        }
    }

    private func fold(at p: CGPoint, for layer: Layer) -> Fold? { layer.mirrored ? model.layout.fold(at: p) : nil }

    /// The point in the layer's own coordinates, which differ from the wall's when it is mirrored.
    private func unfold(_ p: CGPoint, for layer: Layer) -> CGPoint { fold(at: p, for: layer)?.unfold(p) ?? p }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = wallPoint(event), viewPoint = convert(event.locationInWindow, from: nil)
        if let selected = model.selectedLayer, model.layout.region(for: selected.target) != nil,
           let (_, opposite) = corners(of: selected.frame).first(where: {
               handle(at: $0.0).insetBy(dx: -5, dy: -5).contains(viewPoint)
           }) {
            drag = Drag(layer: selected.id, start: p, frame: selected.frame, anchor: opposite)
        } else if let hit = layer(at: p) {
            model.selection = hit.id
            drag = Drag(layer: hit.id, start: unfold(p, for: hit), frame: hit.frame, anchor: nil, fold: fold(at: p, for: hit))
            NSCursor.closedHand.push()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = wallPoint(event), p = drag.fold?.unfold(point) ?? point
        var frame: CGRect
        if let anchor = drag.anchor {
            let before = hypot(drag.start.x - anchor.x, drag.start.y - anchor.y)
            let along = (p.x - anchor.x) * (drag.start.x - anchor.x) + (p.y - anchor.y) * (drag.start.y - anchor.y)
            guard before > 0 else { return }
            frame = Geometry.zoom(drag.frame, by: max(0.001, along / (before * before)), about: anchor)
        } else {
            frame = drag.frame.offsetBy(dx: p.x - drag.start.x, dy: p.y - drag.start.y)
            // Hold Command to place freely.
            if !event.modifierFlags.contains(.command) {
                let layout = model.layout
                let layer = model.selectedLayer
                let regions = layer?.mirrored == true
                    ? layout.folds.map { $0.unfold($0.area) } + [layout.mirrorBounds]
                    : layer?.target.flatMap { layout.regions[$0] }.map { [$0] }
                        ?? Array(layout.regions.values) + [layout.bounds]
                frame = Geometry.snap(frame, to: regions, within: 8 / scale)
            }
        }
        setFrame(frame, key: "drag")
    }

    override func mouseUp(with event: NSEvent) {
        if let drag, drag.anchor == nil { NSCursor.pop() }
        drag = nil
        model.endEdit()
        needsDisplay = true
    }

    /// Two fingers pan; a mouse wheel, or scrolling with Command held, zooms.
    override func scrollWheel(with event: NSEvent) {
        guard let layer = model.selectedLayer, model.layout.region(for: layer.target) != nil else { return }
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
            let direction: CGFloat = fold(at: wallPoint(event), for: layer)?.reversed == true ? -1 : 1
            setFrame(layer.frame.offsetBy(dx: direction * event.scrollingDeltaX / scale, dy: event.scrollingDeltaY / scale), key: "pan")
        } else {
            let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.005 : event.scrollingDeltaY * 0.03
            setFrame(Geometry.zoom(layer.frame, by: exp(step), about: unfold(wallPoint(event), for: layer)), key: "zoom")
        }
    }

    override func magnify(with event: NSEvent) {
        guard let layer = model.selectedLayer, model.layout.region(for: layer.target) != nil else { return }
        setFrame(Geometry.zoom(layer.frame, by: 1 + event.magnification, about: unfold(wallPoint(event), for: layer)), key: "zoom")
    }

    override func keyDown(with event: NSEvent) {
        guard let layer = model.selectedLayer, model.layout.region(for: layer.target) != nil else {
            return super.keyDown(with: event)
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 50 : 1
        let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
        switch event.specialKey {
        case .leftArrow: return setFrame(layer.frame.offsetBy(dx: -step, dy: 0), key: "nudge")
        case .rightArrow: return setFrame(layer.frame.offsetBy(dx: step, dy: 0), key: "nudge")
        case .upArrow: return setFrame(layer.frame.offsetBy(dx: 0, dy: -step), key: "nudge")
        case .downArrow: return setFrame(layer.frame.offsetBy(dx: 0, dy: step), key: "nudge")
        case .delete, .deleteForward: return model.removeSelected()
        default: break
        }
        switch event.charactersIgnoringModifiers {
        case "+", "=": setFrame(Geometry.zoom(layer.frame, by: 1.02, about: center), key: "zoom")
        case "-": setFrame(Geometry.zoom(layer.frame, by: 1 / 1.02, about: center), key: "zoom")
        default: super.keyDown(with: event)
        }
    }

    private func setFrame(_ frame: CGRect, key: String) {
        guard frame != model.selectedLayer?.frame else { return }
        model.editSelected(key) {
            $0.frame = frame
            $0.placement = .custom
        }
    }

    // MARK: Drag and drop

    /// Dropping spans the wall. With Option held, it goes on the display under the pointer.
    private func dropDisplay(_ info: NSDraggingInfo) -> Display? {
        guard NSEvent.modifierFlags.contains(.option) else { return nil }
        return model.layout.display(at: toWall(convert(info.draggingLocation, from: nil)))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let layout = model.layout
        guard !layout.bounds.isNull else { return [] }
        dropTarget = toView(layout.region(for: dropDisplay(sender)?.id) ?? layout.bounds)
        needsDisplay = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropTarget = nil
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let display = dropDisplay(sender)
        draggingExited(sender)
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        model.add(urls, on: display?.id)
        return true
    }
}
