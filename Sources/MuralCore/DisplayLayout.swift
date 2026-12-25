import CoreGraphics
import Foundation

/// A connected display. `frame` is in points, y-down, relative to the main display's top-left corner.
public struct Display: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var frame: CGRect
    public var scale: CGFloat

    public init(id: String, name: String, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.name = name
        self.frame = frame
        self.scale = scale
    }
}

/// One display's share of a mirrored image: which part of the wall it covers, and how that maps to
/// the leftmost column, where the image is placed.
public struct Fold: Equatable, Sendable {
    /// The display plus half of the bezel gap around it.
    public let area: CGRect
    public let reversed: Bool
    fileprivate let shift: CGFloat

    /// From the wall to the leftmost column. Lengths are kept; x runs backwards when reversed.
    public func unfold(_ p: CGPoint) -> CGPoint { CGPoint(x: (reversed ? -p.x : p.x) + shift, y: p.y) }

    public func unfold(_ r: CGRect) -> CGRect {
        CGRect(x: reversed ? shift - r.maxX : r.minX + shift, y: r.minY, width: r.width, height: r.height)
    }

    /// From the leftmost column to the wall.
    public var transform: CGAffineTransform {
        reversed ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: shift, ty: 0)
                 : CGAffineTransform(translationX: -shift, y: 0)
    }
}

/// Where each display sits on the shared wall, once bezel gaps are opened up between them.
public struct DisplayLayout: Equatable, Sendable {
    public let displays: [Display]
    public let regions: [String: CGRect]
    public let bounds: CGRect
    /// How a mirrored image is repeated, one fold per display.
    public let folds: [Fold]
    /// What a mirrored image has to cover so that no display is left with a hole.
    public let mirrorBounds: CGRect

    /// `gap` is the width in points hidden behind the bezels between neighbouring displays.
    public init(displays: [Display], gap: CGFloat = 0) {
        self.displays = displays
        let columns = Self.ranks(displays.map { ($0.frame.minX, $0.frame.maxX) })
        let rows = Self.ranks(displays.map { ($0.frame.minY, $0.frame.maxY) })
        var regions: [String: CGRect] = [:]
        for (i, display) in displays.enumerated() {
            regions[display.id] = display.frame.offsetBy(dx: gap * CGFloat(columns[i]),
                                                         dy: gap * CGFloat(rows[i]))
        }
        self.regions = regions
        let bounds = regions.values.reduce(CGRect.null) { $0.union($1) }
        self.bounds = bounds

        // Fold the wall like an accordion where each column starts, in the middle of the bezel gap.
        // Both sides of a fold show the same spot of the image, even if the displays differ in size.
        var columnFolds: [(reversed: Bool, shift: CGFloat)] = [(false, 0)]
        for column in 0..<(columns.max() ?? 0) {
            let start = displays.indices.filter { columns[$0] == column + 1 }
                .compactMap { regions[displays[$0].id]?.minX }.min() ?? 0
            let axis = start - gap / 2, last = columnFolds[column]
            columnFolds.append((!last.reversed, last.shift + (last.reversed ? -2 : 2) * axis))
        }
        folds = displays.indices.compactMap { i in
            guard let region = regions[displays[i].id] else { return nil }
            let fold = columnFolds[columns[i]]
            return Fold(area: region.insetBy(dx: -gap / 2, dy: -gap / 2).intersection(bounds),
                        reversed: fold.reversed, shift: fold.shift)
        }
        mirrorBounds = folds.reduce(CGRect.null) { $0.union($1.unfold($1.area)) }
    }

    /// Mirroring needs displays side by side.
    public var canMirror: Bool { folds.contains(where: \.reversed) }

    public func fold(at point: CGPoint) -> Fold? { folds.first { $0.area.contains(point) } }

    /// The area a layer is placed in.
    public func region(for layer: Layer) -> CGRect? {
        guard layer.mirrored, layer.target == nil else { return region(for: layer.target) }
        return mirrorBounds.isNull ? nil : mirrorBounds
    }

    /// How many displays are stacked up before each span. A span that starts after another one
    /// ends always ranks higher, so opening the gaps can never make two displays overlap.
    private static func ranks(_ spans: [(start: CGFloat, end: CGFloat)]) -> [Int] {
        var ranks = [Int](repeating: 0, count: spans.count)
        for i in spans.indices.sorted(by: { spans[$0].start < spans[$1].start }) {
            for j in spans.indices where j != i && spans[j].end <= spans[i].start + 1 {
                ranks[i] = max(ranks[i], ranks[j] + 1)
            }
        }
        return ranks
    }

    /// The area a layer occupies: one display, or the whole wall. Nil if that display isn't connected.
    public func region(for target: String?) -> CGRect? {
        guard let target else { return bounds.isNull ? nil : bounds }
        return regions[target]
    }

    public func display(at point: CGPoint) -> Display? {
        displays.first { regions[$0.id]?.contains(point) == true }
    }

    /// Identifies this arrangement, so we can tell whether it changed since wallpaper was last set.
    public var signature: String {
        displays.map {
            "\($0.id):\(Int($0.frame.minX)),\(Int($0.frame.minY)),\(Int($0.frame.width))x\(Int($0.frame.height))@\($0.scale)"
        }.sorted().joined(separator: "|")
    }
}
