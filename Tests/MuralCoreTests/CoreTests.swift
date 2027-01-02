import XCTest
@testable import MuralCore

final class CoreTests: XCTestCase {
    let left = Display(id: "L", name: "Left", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1)
    let right = Display(id: "R", name: "Right", frame: CGRect(x: 1920, y: 0, width: 2560, height: 1440), scale: 2)
    let below = Display(id: "B", name: "Below", frame: CGRect(x: 1000, y: 1440, width: 1512, height: 982), scale: 2)
    let pano = ImageRef(path: "/tmp/My Pano.jpg", size: CGSize(width: 8000, height: 2000))

    func testLayoutWithoutGapKeepsFrames() {
        let layout = DisplayLayout(displays: [left, right])
        XCTAssertEqual(layout.regions["R"], right.frame)
        XCTAssertEqual(layout.bounds, CGRect(x: 0, y: 0, width: 4480, height: 1440))
    }

    func testGapSeparatesDisplaysAndNeverOverlaps() {
        let layout = DisplayLayout(displays: [right, below, left], gap: 50)
        XCTAssertEqual(layout.regions["L"], left.frame)
        XCTAssertEqual(layout.regions["R"]?.minX, 1970)
        XCTAssertEqual(layout.regions["B"]?.minY, 1490)
        let all = Array(layout.regions.values)
        for i in all.indices { for j in all.indices where i < j { XCTAssertFalse(all[i].intersects(all[j])) } }
    }

    func testGridGaps() {
        let grid = (0..<9).map { i in
            Display(id: "\(i)", name: "", frame: CGRect(x: (i % 3) * 100, y: (i / 3) * 100, width: 100, height: 100), scale: 1)
        }
        let layout = DisplayLayout(displays: grid, gap: 10)
        XCTAssertEqual(layout.regions["8"]?.origin, CGPoint(x: 220, y: 220))
        XCTAssertEqual(layout.bounds.size, CGSize(width: 320, height: 320))
    }

    func testNegativeOriginsAreSupported() {
        let d = Display(id: "N", name: "", frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080), scale: 1)
        let layout = DisplayLayout(displays: [left, d], gap: 20)
        XCTAssertEqual(layout.bounds, CGRect(x: -1920, y: -200, width: 3860, height: 1280))
        XCTAssertEqual(layout.display(at: CGPoint(x: -5, y: 0))?.id, "N")
        XCTAssertNil(layout.display(at: CGPoint(x: 10, y: 0)))
    }

    func testPlacement() {
        let region = CGRect(x: 100, y: 0, width: 400, height: 200)
        let square = CGSize(width: 50, height: 50)
        XCTAssertEqual(Geometry.place(square, in: region, .fill), CGRect(x: 100, y: -100, width: 400, height: 400))
        XCTAssertEqual(Geometry.place(square, in: region, .fit), CGRect(x: 200, y: 0, width: 200, height: 200))
        XCTAssertEqual(Geometry.place(square, in: region, .stretch), region)
    }

    func testZoomKeepsAnchorAndRespectsLimits() {
        let f = CGRect(x: 0, y: 0, width: 200, height: 100)
        XCTAssertEqual(Geometry.zoom(f, by: 2, about: CGPoint(x: 100, y: 50)), CGRect(x: -100, y: -50, width: 400, height: 200))
        XCTAssertEqual(Geometry.zoom(f, by: 0.0001, about: .zero).height, 40, accuracy: 0.001)
        XCTAssertEqual(Geometry.zoom(f, by: 1e9, about: .zero).width, 200_000, accuracy: 0.01)
        XCTAssertEqual(Geometry.zoom(f, by: 0, about: .zero), f)
    }

    func testSnap() {
        let r = [CGRect(x: 0, y: 0, width: 1000, height: 1000)]
        XCTAssertEqual(Geometry.snap(CGRect(x: 6, y: 300, width: 200, height: 200), to: r, within: 10).minX, 0)
        XCTAssertEqual(Geometry.snap(CGRect(x: 30, y: 300, width: 200, height: 200), to: r, within: 10).minX, 30)
        XCTAssertEqual(Geometry.snap(CGRect(x: 403, y: 300, width: 200, height: 200), to: r, within: 10).midX, 500)
        // An already-aligned edge must not be pulled away by a nearby centre.
        let aligned = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let wider = [CGRect(x: 0, y: 0, width: 1004, height: 1000)]
        XCTAssertEqual(Geometry.snap(aligned, to: wider, within: 10).minX, 0)
    }

    func testPanoramaSpansEveryDisplay() {
        var c = Composition()
        c.use(pano, on: nil)
        c.place(on: [left, right])
        XCTAssertTrue(c.layers[0].frame.contains(CGRect(x: 0, y: 0, width: 4480, height: 1440)))
    }

    func testUseReplacesByRoleAndKeepsWallImageUnderneath() {
        var c = Composition()
        c.use(pano, on: "L")
        c.use(pano, on: nil)
        XCTAssertEqual(c.layers.map(\.target), [nil, "L"])
        let other = ImageRef(path: "/b.png", size: CGSize(width: 1, height: 1))
        c.use(other, on: "L")
        XCTAssertEqual(c.layers.map(\.image.path), [pano.path, other.path])
        XCTAssertEqual(pano.name, "My Pano")
    }

    func testUndockAndRedockFromOriginalIsLossless() {
        var c = Composition()
        c.use(pano, on: nil)
        c.use(pano, on: "R")
        c.place(on: [left, right])
        for i in c.layers.indices { c.layers[i].placement = .custom }
        c.layers[0].frame = CGRect(x: -500, y: -100, width: 6400, height: 1600)

        let undocked = c.adapted(to: [left])
        XCTAssertTrue(undocked.layers[0].frame.contains(left.frame), "still covers what it covered")
        XCTAssertEqual(undocked.layers[1].frame, c.layers[1].frame, "disconnected display's layer is untouched")
        XCTAssertEqual(c.adapted(to: [left, right]), c)
        XCTAssertEqual(undocked.adapted(to: [left, right]).layers[1].frame, c.layers[1].frame)
    }

    func testDisplayWithANewIDKeepsItsLayers() {
        var c = Composition()
        c.use(pano, on: "R")
        c.place(on: [left, right])
        var renamed = right
        renamed.id = "R2"
        XCTAssertEqual(c.adapted(to: [left, renamed]).layers.first?.target, "R2")
        XCTAssertEqual(c.adapted(to: [left, renamed]).layers.first?.frame, c.layers[0].frame)
        XCTAssertEqual(c.adapted(to: [left, below]).layers.first?.target, "R", "a different display is not mistaken for it")
        XCTAssertEqual(c.adapted(to: [left]).layers.first?.target, "R")
    }

    func testNoDisplaysIsHarmless() {
        var c = Composition()
        c.use(pano, on: nil)
        c.place(on: [left])
        XCTAssertEqual(c.adapted(to: []), c)
    }

    func testVersionsCompareByNumber() {
        XCTAssertTrue(Release.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertTrue(Release.isNewer("1.1", than: "1.0.9"))
        XCTAssertTrue(Release.isNewer("2", than: "1.9.9"))
        XCTAssertFalse(Release.isNewer("1.0.1", than: "1.0.1"))
        XCTAssertFalse(Release.isNewer("1.1", than: "1.1.0"))
        XCTAssertFalse(Release.isNewer("1.0.0", than: "1.0.1"))
        XCTAssertFalse(Release.isNewer("2.0-beta", than: "1.0.1"))
        XCTAssertFalse(Release.isNewer("1.0.1", than: ""))
    }

    func testReleaseIsOnlyOfferedOnceItsAppIsAttached() throws {
        func release(_ assets: String) throws -> Release {
            try JSONDecoder().decode(Release.self, from: Data(#"{"tag_name":"v1.2.0","assets":[\#(assets)]}"#.utf8))
        }
        XCTAssertEqual(try release("").version, "1.2.0")
        XCTAssertNil(try release("").download)
        XCTAssertEqual(try release(#"{"name":"Mural.zip","size":1,"browser_download_url":"https://example.com/Mural.zip"}"#).download?.lastPathComponent, "Mural.zip")
    }

    func testMirrorMeetsAtTheSeamOnDisplaysOfAnySize() {
        for gap in [0.0, 60] {
            let layout = DisplayLayout(displays: [left, right], gap: gap)
            let seam = 1920 + gap / 2
            // Points equally far from the seam show the same spot of the image.
            for distance in [gap / 2 + 1, 700, 1500] {
                let a = CGPoint(x: seam - distance, y: 300), b = CGPoint(x: seam + distance, y: 300)
                XCTAssertEqual(layout.fold(at: a)?.unfold(a), a)
                XCTAssertEqual(layout.fold(at: b)?.unfold(b), a)
                XCTAssertEqual(layout.fold(at: b).map { a.applying($0.transform) }, b)
            }
            XCTAssertEqual(layout.mirrorBounds, CGRect(x: seam - 2560 - gap / 2, y: 0, width: 2560 + gap / 2, height: 1440))
        }
    }

    func testMirrorAlternatesAcrossThreeDisplays() {
        let row = (0..<3).map {
            Display(id: "\($0)", name: "", frame: CGRect(x: $0 * 100, y: 0, width: 100, height: 100), scale: 1)
        }
        let layout = DisplayLayout(displays: row)
        XCTAssertEqual(layout.folds.map(\.reversed), [false, true, false])
        XCTAssertEqual(layout.mirrorBounds, row[0].frame)
        XCTAssertEqual(layout.folds[2].unfold(CGPoint(x: 210, y: 5)), CGPoint(x: 10, y: 5))
        XCTAssertFalse(DisplayLayout(displays: [left]).canMirror)
    }

    func testMirroredLayerSurvivesUndocking() {
        var c = Composition()
        c.use(pano, on: nil)
        c.layers[0].mirrored = true
        c.place(on: [left, right])
        XCTAssertTrue(c.layers[0].frame.contains(c.layout(for: [left, right]).mirrorBounds))
        c.layers[0].placement = .custom
        XCTAssertTrue(c.adapted(to: [left]).layers[0].frame.contains(left.frame))
        XCTAssertEqual(c.adapted(to: [left, right]), c)
    }

    func testMuralsSavedBeforeFlipAndMirrorStillOpen() throws {
        var c = Composition()
        c.use(pano, on: "L")
        c.place(on: [left])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as? [String: Any])
        var layer = try XCTUnwrap((json["layers"] as? [[String: Any]])?.first)
        for key in ["flipX", "flipY", "mirrored"] { XCTAssertNotNil(layer.removeValue(forKey: key)) }
        json["layers"] = [layer]
        json["mirrorWall"] = nil
        let old = try JSONDecoder().decode(Composition.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.layers, c.layers)
    }

    func testCodableRoundTrip() throws {
        var c = Composition()
        c.use(pano, on: nil)
        c.place(on: [left, right])
        XCTAssertEqual(try JSONDecoder().decode(Composition.self, from: JSONEncoder().encode(c)), c)
    }
}
