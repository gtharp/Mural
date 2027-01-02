import AppKit
import ImageIO
import MuralCore
import UniformTypeIdentifiers

/// Reads images (anything ImageIO supports, plus the first page of PDFs).
enum ImageLoader {
    static let types: [UTType] = [.image, .pdf]

    private static let supportedTypes: [UTType] = {
        let identifiers = (CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []
        return identifiers.compactMap(UTType.init) + [.pdf]
    }()
    private static let supportedIdentifiers: Set<String> = Set(supportedTypes.map(\.identifier))

    static func isSupported(_ url: URL) -> Bool {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { return false }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return supportedIdentifiers.contains(type.identifier) || supportedTypes.contains { type.conforms(to: $0) }
    }

    static func reference(to url: URL) -> ImageRef? {
        guard let size = size(of: url) else { return nil }
        return ImageRef(path: url.path, bookmark: try? url.bookmarkData(), size: size)
    }

    /// Finds the file, following it if it was moved since the reference was made.
    static func resolve(_ ref: ImageRef) -> URL? {
        if FileManager.default.fileExists(atPath: ref.path) { return URL(fileURLWithPath: ref.path) }
        var stale = false
        guard let bookmark = ref.bookmark,
              let url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Size in pixels, as displayed (EXIF rotation applied).
    static func size(of url: URL) -> CGSize? {
        if let page = pdfPage(url) { return uprightBox(of: page).size }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = info[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        let rotated = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// Decodes the image no larger than needed. `maxSide` is in pixels.
    static func load(_ url: URL, maxSide: CGFloat) -> CGImage? {
        if let page = pdfPage(url) { return rasterize(page, maxSide: maxSide) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxSide.rounded(.up))),
        ] as CFDictionary)
    }

    private static func pdfPage(_ url: URL) -> CGPDFPage? {
        guard url.pathExtension.lowercased() == "pdf" else { return nil }
        return CGPDFDocument(url as CFURL)?.page(at: 1)
    }

    private static func uprightBox(of page: CGPDFPage) -> CGRect {
        let box = page.getBoxRect(.cropBox)
        return page.rotationAngle % 180 == 0 ? box : CGRect(x: 0, y: 0, width: box.height, height: box.width)
    }

    private static func rasterize(_ page: CGPDFPage, maxSide: CGFloat) -> CGImage? {
        let size = uprightBox(of: page).size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(maxSide, 16_384) / max(size.width, size.height)
        let width = max(1, (size.width * scale).rounded()), height = max(1, (size.height * scale).rounded())
        guard let ctx = Compositor.bitmap(width: Int(width), height: Int(height)) else { return nil }
        ctx.scaleBy(x: width / size.width, y: height / size.height)
        // At 1:1 this only applies the page's own rotation and crop origin.
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                 rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }
}

/// Screen-sized previews for the canvas, loaded in the background.
@MainActor
final class PreviewCache {
    private var images: [String: CGImage] = [:]
    private var pending: Set<String> = []
    private var failed: Set<String> = []
    private var generation: UInt64 = 0
    var onLoad: () -> Void = {}

    func image(for ref: ImageRef) -> CGImage? {
        let key = ref.path
        if let image = images[key] { return image }
        guard !failed.contains(key), pending.insert(key).inserted else { return nil }
        let loadGeneration = generation
        Task {
            let image = await Task.detached(priority: .userInitiated) {
                ImageLoader.resolve(ref).flatMap { ImageLoader.load($0, maxSide: 2560) }
            }.value
            guard generation == loadGeneration else { return }
            pending.remove(key)
            if let image { images[key] = image } else { failed.insert(key) }
            onLoad()
        }
        return nil
    }

    func isMissing(_ ref: ImageRef) -> Bool { failed.contains(ref.path) }

    func keepOnly(_ paths: Set<String>) {
        images = images.filter { paths.contains($0.key) }
        failed.formIntersection(paths)
    }

    func clearFailed() {
        failed.removeAll()
    }

    /// Drops all decoded previews and ignores any in-flight loads (e.g. when the window closes).
    func clear() {
        generation &+= 1
        images.removeAll()
        pending.removeAll()
        failed.removeAll()
    }
}
