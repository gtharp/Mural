import CoreGraphics
import Foundation
import ImageIO
import MuralCore
import UniformTypeIdentifiers

/// Draws compositions. The canvas preview and the final wallpaper share `draw`, so they always match.
enum Compositor {
    enum Failure: LocalizedError {
        case missing(String), render, write

        var errorDescription: String? {
            switch self {
            case .missing(let name): "“\(name)” can’t be found or read. Choose the image again."
            case .render: "There wasn’t enough memory to draw the wallpaper."
            case .write: "The image couldn’t be saved. Check that there is free disk space."
            }
        }
    }

    static func bitmap(width: Int, height: Int) -> CGContext? {
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: colorSpace,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Draws one image into a y-down context.
    static func draw(_ image: CGImage, for layer: Layer, alpha: Double, ctx: CGContext) {
        let frame = layer.frame
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.translateBy(x: layer.flipX ? frame.maxX : frame.minX, y: layer.flipY ? frame.minY : frame.maxY)
        ctx.scaleBy(x: layer.flipX ? -1 : 1, y: layer.flipY ? 1 : -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: frame.size))
        ctx.restoreGState()
    }

    /// Draws the background and layers that fall inside `area`, in y-down wall coordinates.
    static func draw(_ composition: Composition, layout: DisplayLayout, area: CGRect, ctx: CGContext,
                     image: (Layer) throws -> CGImage?) rethrows {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: area)
        let bg = composition.background
        ctx.setFillColor(CGColor(srgbRed: bg.red, green: bg.green, blue: bg.blue, alpha: 1))
        ctx.fill(area)
        for layer in visibleLayers(of: composition, in: area, layout: layout) {
            guard let image = try image(layer) else { continue }
            if layer.mirrored, layer.target == nil {
                for fold in layout.folds where fold.area.intersects(area) {
                    ctx.saveGState()
                    ctx.clip(to: fold.area)
                    ctx.concatenate(fold.transform)
                    draw(image, for: layer, alpha: layer.opacity, ctx: ctx)
                    ctx.restoreGState()
                }
                continue
            }
            ctx.saveGState()
            if let target = layer.target, let region = layout.regions[target] { ctx.clip(to: region) }
            draw(image, for: layer, alpha: layer.opacity, ctx: ctx)
            ctx.restoreGState()
        }
    }

    private static func visibleLayers(of composition: Composition, in area: CGRect, layout: DisplayLayout) -> [Layer] {
        composition.layers.filter { layer in
            if layer.mirrored, layer.target == nil { return true }
            guard let region = layout.region(for: layer.target) else { return false }
            return layer.frame.intersection(region).intersects(area)
        }
    }

    /// Full-resolution source images, decoded once when shared between displays.
    final class Sources {
        private var cache: [String: CGImage] = [:]
        private let maxSides: [String: CGFloat]
        private let sharedPaths: Set<String>

        init(_ composition: Composition, scale: CGFloat) {
            var sides: [String: CGFloat] = [:]
            var counts: [String: Int] = [:]
            for layer in composition.layers {
                let path = layer.image.path
                let native = max(layer.image.size.width, layer.image.size.height)
                let needed = max(layer.frame.width, layer.frame.height) * scale
                // Vector art has no native size, so it always gets the pixels it needs.
                let side = path.lowercased().hasSuffix(".pdf") ? needed : min(native, needed)
                sides[path] = max(sides[path] ?? 0, side)
                counts[path, default: 0] += 1
            }
            maxSides = sides
            sharedPaths = Set(counts.filter { $0.value > 1 }.keys)
        }

        init(_ composition: Composition, displays: [Display]) {
            let displayScales = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.scale) })
            let maxDisplayScale = displays.map(\.scale).max() ?? 1
            var sides: [String: CGFloat] = [:]
            var displayUsage: [String: Int] = [:]
            for layer in composition.layers {
                let path = layer.image.path
                let scale = layer.target.flatMap { displayScales[$0] } ?? maxDisplayScale
                let native = max(layer.image.size.width, layer.image.size.height)
                let needed = max(layer.frame.width, layer.frame.height) * scale
                let side = path.lowercased().hasSuffix(".pdf") ? needed : min(native, needed)
                sides[path] = max(sides[path] ?? 0, side)
                displayUsage[path, default: 0] += layer.target == nil ? displays.count : 1
            }
            maxSides = sides
            sharedPaths = Set(displayUsage.filter { $0.value > 1 }.keys)
        }

        func image(for ref: ImageRef) throws -> CGImage {
            if let image = cache[ref.path] { return image }
            guard let url = ImageLoader.resolve(ref) else { throw Failure.missing(ref.name) }
            let maxSide = maxSides[ref.path] ?? 0
            guard let image = ImageLoader.load(url, maxSide: maxSide) else {
                throw Failure.missing(ref.name)
            }
            if sharedPaths.contains(ref.path) { cache[ref.path] = image }
            return image
        }
    }

    static func render(_ composition: Composition, layout: DisplayLayout, area: CGRect, scale: CGFloat,
                       sources: Sources) throws -> CGImage {
        let width = Int((area.width * scale).rounded()), height = Int((area.height * scale).rounded())
        guard width > 0, height > 0, let ctx = bitmap(width: width, height: height) else { throw Failure.render }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        try draw(composition, layout: layout, area: area, ctx: ctx) { try sources.image(for: $0.image) }
        guard let image = ctx.makeImage() else { throw Failure.render }
        return image
    }

    static func write(_ image: CGImage, to url: URL, as type: UTType, quality: Double = 0.92) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw Failure.write }
        let options: CFDictionary? = type == .png ? nil : [
            kCGImageDestinationLossyCompressionQuality: quality,
        ] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { throw Failure.write }
    }

    /// Exports the whole wall as one picture.
    static func export(_ composition: Composition, layout: DisplayLayout, to url: URL, as type: UTType) throws {
        let bounds = layout.bounds
        let longest = max(bounds.width, bounds.height)
        guard !bounds.isNull, longest > 0 else { throw Failure.render }
        let native = layout.displays.map(\.scale).max() ?? 1
        let scale = min(native, 24_000 / longest)
        let sources = Sources(composition, scale: scale)
        guard type == .pdf else {
            return try write(render(composition, layout: layout, area: bounds, scale: scale, sources: sources),
                             to: url, as: type)
        }
        var page = CGRect(origin: .zero, size: bounds.size)
        guard let ctx = CGContext(url as CFURL, mediaBox: &page, nil) else { throw Failure.write }
        ctx.beginPDFPage(nil)
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        try draw(composition, layout: layout, area: bounds, ctx: ctx) { try sources.image(for: $0.image) }
        ctx.endPDFPage()
        ctx.closePDF()
    }
}
