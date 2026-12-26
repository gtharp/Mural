import CoreGraphics
import Foundation

/// A reference to an image on disk. The bookmark lets us find the file again if it is moved or renamed.
public struct ImageRef: Codable, Equatable, Sendable {
    public var path: String
    public var bookmark: Data?
    public var size: CGSize

    public init(path: String, bookmark: Data? = nil, size: CGSize) {
        self.path = path
        self.bookmark = bookmark
        self.size = size
    }

    public var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
}

public struct Layer: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var image: ImageRef
    /// The display this layer is limited to, or nil to span the whole wall.
    public var target: String?
    public var placement: Placement
    public var frame: CGRect
    public var opacity: Double
    public var flipX = false
    public var flipY = false
    /// Repeats a wall-wide image on each column of displays, every other one reversed, so that
    /// neighbours meet like a reflection. `frame` then describes the leftmost column.
    public var mirrored = false

    public init(image: ImageRef, target: String? = nil, placement: Placement = .fill,
                frame: CGRect = .zero, opacity: Double = 1) {
        self.image = image
        self.target = target
        self.placement = placement
        self.frame = frame
        self.opacity = opacity
    }

    /// Murals saved by older versions have no flip or mirror settings.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        image = try values.decode(ImageRef.self, forKey: .image)
        target = try values.decodeIfPresent(String.self, forKey: .target)
        placement = try values.decode(Placement.self, forKey: .placement)
        frame = try values.decode(CGRect.self, forKey: .frame)
        opacity = try values.decode(Double.self, forKey: .opacity)
        flipX = try values.decodeIfPresent(Bool.self, forKey: .flipX) ?? false
        flipY = try values.decodeIfPresent(Bool.self, forKey: .flipY) ?? false
        mirrored = try values.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
    }
}

public struct RGB: Codable, Equatable, Sendable {
    public var red, green, blue: Double
    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
    public static let black = RGB(red: 0, green: 0, blue: 0)
}

/// The document: layers (bottom to top) on a wall that spans every display.
public struct Composition: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name = ""
    public var layers: [Layer] = []
    public var background = RGB.black
    public var gap: Double = 0
    /// The wall and display regions the layers were last laid out for.
    private var wall: CGRect?
    private var mirrorWall: CGRect?
    private var regions: [String: CGRect] = [:]

    public init() {}

    public func layout(for displays: [Display]) -> DisplayLayout {
        DisplayLayout(displays: displays, gap: gap)
    }

    /// Recomputes every fill/fit/stretch layer. Hand-placed layers stay where they are.
    public mutating func place(on displays: [Display]) {
        let layout = layout(for: displays)
        guard !layout.bounds.isNull else { return }
        for i in layers.indices where layers[i].placement != .custom {
            guard let region = layout.region(for: layers[i]) else { continue }
            layers[i].frame = Geometry.place(layers[i].image.size, in: region, layers[i].placement)
        }
        wall = layout.bounds
        mirrorWall = layout.mirrorBounds
        // Disconnected displays keep their last region, so their layers survive until they return.
        regions.merge(layout.regions) { $1 }
    }

    /// This composition refitted to a different set of displays.
    public func adapted(to displays: [Display]) -> Composition {
        let layout = layout(for: displays)
        var copy = self
        copy.recognize(layout)
        let (layers, regions) = (copy.layers, copy.regions)
        for i in layers.indices where layers[i].placement == .custom {
            let layer = layers[i]
            let whole = layer.mirrored ? mirrorWall : wall
            guard let old = layer.target.map({ regions[$0] }) ?? whole,
                  let new = layout.region(for: layer) else { continue }
            copy.layers[i].frame = Geometry.carry(layers[i].frame, from: old, to: new)
        }
        copy.place(on: displays)
        return copy
    }

    /// macOS can give a display a new ID after a restart or an update. An unknown display with the
    /// place and size of one that is gone takes over its layers.
    private mutating func recognize(_ layout: DisplayLayout) {
        for (new, region) in layout.regions where regions[new] == nil {
            guard let old = regions.first(where: { $0.value == region && layout.regions[$0.key] == nil })?.key
            else { continue }
            for i in layers.indices where layers[i].target == old { layers[i].target = new }
            regions[new] = regions.removeValue(forKey: old)
        }
    }

    /// Puts an image on one display, or across all of them when `target` is nil, replacing the
    /// image that already plays that role. A new wall-wide image goes underneath per-display ones.
    @discardableResult
    public mutating func use(_ image: ImageRef, on target: String?) -> UUID {
        if let i = layers.lastIndex(where: { $0.target == target }) {
            layers[i].image = image
            (layers[i].flipX, layers[i].flipY) = (false, false)
            if layers[i].placement == .custom { layers[i].placement = .fill }
            return layers[i].id
        }
        let layer = Layer(image: image, target: target)
        layers.insert(layer, at: target == nil ? 0 : layers.count)
        return layer.id
    }
}
