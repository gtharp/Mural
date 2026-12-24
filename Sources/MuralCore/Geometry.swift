import CoreGraphics
import Foundation

public enum Placement: String, Codable, CaseIterable, Sendable {
    case fill, fit, stretch, custom
}

public enum Geometry {
    /// Frame for an image of `size` inside `region`. `.custom` has no computed frame and behaves as `.fill`.
    public static func place(_ size: CGSize, in region: CGRect, _ placement: Placement) -> CGRect {
        guard placement != .stretch, size.width > 0, size.height > 0 else { return region }
        let x = region.width / size.width, y = region.height / size.height
        let scale = placement == .fit ? min(x, y) : max(x, y)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: region.midX - width / 2, y: region.midY - height / 2, width: width, height: height)
    }

    /// Scales `frame` while keeping `anchor` over the same spot of the image.
    public static func zoom(_ frame: CGRect, by factor: CGFloat, about anchor: CGPoint,
                            minSide: CGFloat = 40, maxSide: CGFloat = 200_000) -> CGRect {
        let short = min(frame.width, frame.height), long = max(frame.width, frame.height)
        guard short > 0, factor > 0, factor.isFinite else { return frame }
        let k = max(min(factor, max(1, maxSide / long)), min(1, minSide / short))
        return CGRect(x: anchor.x + (frame.minX - anchor.x) * k,
                      y: anchor.y + (frame.minY - anchor.y) * k,
                      width: frame.width * k, height: frame.height * k)
    }

    /// Nudges `frame` so its nearest edge or centre lines up with one of `regions`.
    public static func snap(_ frame: CGRect, to regions: [CGRect], within threshold: CGFloat) -> CGRect {
        func offset(_ own: [CGFloat], _ targets: [CGFloat]) -> CGFloat {
            var best: CGFloat = 0, distance = threshold
            for a in own {
                for b in targets where abs(b - a) < distance {
                    distance = abs(b - a)
                    best = b - a
                }
            }
            return best
        }
        let dx = offset([frame.minX, frame.maxX], regions.flatMap { [$0.minX, $0.maxX] })
        let dy = offset([frame.minY, frame.maxY], regions.flatMap { [$0.minY, $0.maxY] })
        let cx = offset([frame.midX], regions.map(\.midX)), cy = offset([frame.midY], regions.map(\.midY))
        return frame.offsetBy(dx: dx != 0 ? dx : cx, dy: dy != 0 ? dy : cy)
    }

    /// Carries a hand-placed frame from one region to another. The scale is uniform, and a frame
    /// that covered the old region still covers the new one.
    public static func carry(_ frame: CGRect, from old: CGRect, to new: CGRect) -> CGRect {
        guard old != new, old.width > 0, old.height > 0 else { return frame }
        let k = max(new.width / old.width, new.height / old.height)
        return CGRect(x: new.midX + (frame.minX - old.midX) * k,
                      y: new.midY + (frame.minY - old.midY) * k,
                      width: frame.width * k, height: frame.height * k)
    }
}
