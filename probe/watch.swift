import AppKit
for _ in 0..<8 { print("  watch: \(NSScreen.screens.count) screens, CG says", { var n: UInt32 = 0; CGGetActiveDisplayList(0, nil, &n); return n }()); fflush(stdout); RunLoop.main.run(until: Date().addingTimeInterval(2)) }
