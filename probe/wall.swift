import AppKit
func png(_ c: NSColor, _ path: String) {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); c.setFill(); NSRect(x: 0, y: 0, width: 640, height: 400).fill()
    NSGraphicsContext.current?.flushGraphics()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let args = CommandLine.arguments
if args[1] == "make" { png(.red, args[2] + "/red.png"); png(.green, args[2] + "/green.png"); png(.blue, args[2] + "/blue.png"); exit(0) }
_ = NSApplication.shared
if args[1] == "set" {
    for (s, f) in zip(NSScreen.screens, args.dropFirst(2)) { try! NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: f), for: s, options: [.allowClipping: true, .imageScaling: NSImageScaling.scaleAxesIndependently.rawValue]) }
    RunLoop.main.run(until: Date().addingTimeInterval(3))
}
for (i, s) in NSScreen.screens.enumerated() {
    let n = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
    let uuid = CFUUIDCreateString(nil, CGDisplayCreateUUIDFromDisplayID(n)!.takeRetainedValue())! as String
    let shot = NSTemporaryDirectory() + "s\(i).png"
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-D", "\(i + 1)", shot]; try? p.run(); p.waitUntilExit()
    var seen = "?"
    if let r = NSBitmapImageRep(data: (try? Data(contentsOf: URL(fileURLWithPath: shot))) ?? Data()), let c = r.colorAt(x: r.pixelsWide / 2, y: r.pixelsHigh * 3 / 4)?.usingColorSpace(.sRGB) { seen = String(format: "%.1f %.1f %.1f", c.redComponent, c.greenComponent, c.blueComponent) }
    print("  screen \(i) \(uuid) api=\(NSWorkspace.shared.desktopImageURL(for: s)?.lastPathComponent ?? "nil") seen=\(seen)")
}
