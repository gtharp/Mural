import AppKit
import MuralCore
import XCTest
@testable import Mural

final class RenderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Four quadrants: red, green on top; blue, white below.
    private func makeImage(_ name: String = "quad.png", width: Int = 800, height: Int = 400) throws -> ImageRef {
        let ctx = try XCTUnwrap(Compositor.bitmap(width: width, height: height))
        let w = CGFloat(width) / 2, h = CGFloat(height) / 2
        for (color, x, y) in [(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), 0, h),
                              (CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), w, h),
                              (CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), 0, 0),
                              (CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), w, 0)] as [(CGColor, CGFloat, CGFloat)] {
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        let url = folder.appendingPathComponent(name)
        try Compositor.write(XCTUnwrap(ctx.makeImage()), to: url, as: .png)
        return try XCTUnwrap(ImageLoader.reference(to: url))
    }

    /// Dominant colour at a point measured from the top left, as "r", "g", "b", "w" or "k".
    private func color(_ image: CGImage, _ x: Int, _ y: Int) throws -> String {
        let c = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        let on = [c.redComponent, c.greenComponent, c.blueComponent].map { $0 > 0.6 }
        switch on {
        case [true, true, true]: return "w"
        case [false, false, false]: return "k"
        default: return on[0] ? "r" : on[1] ? "g" : "b"
        }
    }

    private let displays = [
        Display(id: "L", name: "Left", frame: CGRect(x: 0, y: 0, width: 400, height: 400), scale: 1),
        Display(id: "R", name: "Right", frame: CGRect(x: 400, y: 0, width: 400, height: 400), scale: 2),
    ]

    func testOneImageIsSplitAcrossDisplaysAtNativeResolution() throws {
        var c = Composition()
        c.use(try makeImage(), on: nil)
        c.place(on: displays)
        let files = try Desktop.render(c, displays: displays, into: folder.appendingPathComponent("out"))
        let left = try XCTUnwrap(ImageLoader.load(XCTUnwrap(files["L"]), maxSide: 5000))
        let right = try XCTUnwrap(ImageLoader.load(XCTUnwrap(files["R"]), maxSide: 5000))
        XCTAssertEqual([left.width, left.height, right.width, right.height], [400, 400, 800, 800])
        XCTAssertEqual([try color(left, 200, 50), try color(left, 200, 350)], ["r", "b"])
        XCTAssertEqual([try color(right, 400, 100), try color(right, 400, 700)], ["g", "w"])
    }

    func testDisplayLayerStaysOnItsDisplay() throws {
        var c = Composition()
        let id = c.use(try makeImage(), on: "L")
        c.place(on: displays)
        XCTAssertEqual(c.layers.first?.id, id)
        let layout = c.layout(for: displays)
        let wall = try Compositor.render(c, layout: layout, area: layout.bounds, scale: 1,
                                         sources: .init(c, scale: 1))
        XCTAssertEqual(try color(wall, 390, 50), "g")
        XCTAssertEqual(try color(wall, 410, 50), "k", "a filled image must not spill onto the next display")
    }

    func testMirroredImageMeetsItselfBetweenDisplays() throws {
        var c = Composition()
        c.use(try makeImage(), on: nil)
        c.layers[0].mirrored = true
        c.place(on: displays)
        let files = try Desktop.render(c, displays: displays, into: folder.appendingPathComponent("out"))
        let left = try XCTUnwrap(ImageLoader.load(XCTUnwrap(files["L"]), maxSide: 5000))
        let right = try XCTUnwrap(ImageLoader.load(XCTUnwrap(files["R"]), maxSide: 5000))
        XCTAssertEqual([try color(left, 50, 50), try color(left, 350, 50), try color(left, 50, 350)], ["r", "g", "b"])
        XCTAssertEqual([try color(right, 100, 100), try color(right, 700, 100), try color(right, 700, 700)], ["g", "r", "b"])
    }

    func testFlip() throws {
        var c = Composition()
        c.use(try makeImage(), on: nil)
        c.place(on: displays)
        let layout = c.layout(for: displays)
        func corners() throws -> [String] {
            let wall = try Compositor.render(c, layout: layout, area: layout.bounds, scale: 1, sources: .init(c, scale: 1))
            return [try color(wall, 50, 50), try color(wall, 750, 50), try color(wall, 50, 350), try color(wall, 750, 350)]
        }
        XCTAssertEqual(try corners(), ["r", "g", "b", "w"])
        c.layers[0].flipX = true
        XCTAssertEqual(try corners(), ["g", "r", "w", "b"])
        c.layers[0].flipY = true
        XCTAssertEqual(try corners(), ["w", "b", "g", "r"])
    }

    func testMissingImageFailsInsteadOfDrawingBlackAndLeavesNothingBehind() throws {
        var c = Composition()
        c.use(ImageRef(path: "/nope.png", size: CGSize(width: 10, height: 10)), on: nil)
        c.place(on: displays)
        let out = folder.appendingPathComponent("out")
        XCTAssertThrowsError(try Desktop.render(c, displays: displays, into: out))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
    }

    func testMovedImageIsFoundAgain() throws {
        let ref = try makeImage()
        let moved = folder.appendingPathComponent("renamed.png")
        try FileManager.default.moveItem(atPath: ref.path, toPath: moved.path)
        XCTAssertEqual(ImageLoader.resolve(ref)?.lastPathComponent, "renamed.png")
    }

    func testPDFExportCanBeUsedAsAnImage() throws {
        var c = Composition()
        c.use(try makeImage(), on: nil)
        c.place(on: displays)
        let url = folder.appendingPathComponent("wall.pdf")
        try Compositor.export(c, layout: c.layout(for: displays), to: url, as: .pdf)
        XCTAssertEqual(ImageLoader.size(of: url), CGSize(width: 800, height: 400))
        let image = try XCTUnwrap(ImageLoader.load(url, maxSide: 1600))
        XCTAssertEqual(image.width, 1600)
        XCTAssertEqual([try color(image, 400, 100), try color(image, 1200, 700)], ["r", "w"])
    }

    func testPruneKeepsNewest() throws {
        for i in 1...11 {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("\(i)-abcd"), withIntermediateDirectories: true)
        }
        let protected = folder.appendingPathComponent("2-abcd")
        Desktop.prune(folder, keeping: 3, protecting: [protected])
        let remaining = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(remaining, ["10-abcd", "11-abcd", "2-abcd", "9-abcd"])
    }

    func testSupportedImageTypesRejectDirectoriesAndUnsupportedVectors() throws {
        let dir = folder.appendingPathComponent("Fake.png")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertFalse(ImageLoader.isSupported(dir))
        XCTAssertFalse(ImageLoader.isSupported(folder.appendingPathComponent("icon.svg")))
        XCTAssertTrue(ImageLoader.isSupported(folder.appendingPathComponent("photo.jpg")))
        XCTAssertTrue(ImageLoader.isSupported(folder.appendingPathComponent("photo.heic")))
        XCTAssertTrue(ImageLoader.isSupported(folder.appendingPathComponent("poster.pdf")))
    }

    @MainActor
    func testPreviewCacheClearDropsCachedImages() throws {
        let ref = try makeImage()
        let cache = PreviewCache()
        let loaded = expectation(description: "preview loaded")
        cache.onLoad = { loaded.fulfill() }
        XCTAssertNil(cache.image(for: ref))
        wait(for: [loaded], timeout: 5)
        XCTAssertNotNil(cache.image(for: ref))
        cache.onLoad = {}
        cache.clear()
        XCTAssertNil(cache.image(for: ref))
        cache.clear()
    }

    /// Changes the real desktop picture, so it only runs on CI.
    @MainActor
    func testSetsRealWallpaper() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CI"] != nil, "changes the desktop picture")
        let displays = Desktop.displays()
        try XCTSkipIf(displays.isEmpty, "no display attached")
        var c = Composition()
        c.use(try makeImage(), on: nil)
        c.place(on: displays)
        let files = try Desktop.render(c, displays: displays, into: folder.appendingPathComponent("out"))
        XCTAssertEqual(files.count, displays.count)
        try Desktop.show(files)
        // macOS reports the new picture a moment after accepting it.
        let expected = Set(files.values.map(\.path))
        var shown: Set<String> = []
        for _ in 0..<50 where shown != expected {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            shown = Set(NSScreen.screens.compactMap { NSWorkspace.shared.desktopImageURL(for: $0)?.path })
        }
        XCTAssertEqual(shown, expected)
    }
}
