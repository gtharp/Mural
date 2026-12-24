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

/// Where each display sits on the shared wall, once bezel gaps are opened up between them.
public struct DisplayLayout: Equatable, Sendable {
    public let displays: [Display]
    public let regions: [String: CGRect]
    public let bounds: CGRect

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
        self.bounds = regions.values.reduce(CGRect.null) { $0.union($1) }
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
