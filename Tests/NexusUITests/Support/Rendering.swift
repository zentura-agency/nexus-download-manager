import AppKit
import SwiftUI

/// Offscreen rendering of SwiftUI views for appearance tests.
@MainActor
enum Renderer {
    struct Result {
        let rep: NSBitmapImageRep
        let luminance: Double
        let distinctColors: Int
        let fingerprint: [UInt8]
    }

    /// Renders `view` at a fixed size with an explicit appearance through an `NSHostingView` placed in
    /// an offscreen window. `settle` gives `.task`/`onAppear` work time to run before capture.
    static func render<V: View>(_ view: V, size: CGSize = CGSize(width: 1100, height: 720), dark: Bool,
                                settle: Duration = .milliseconds(150)) async -> Result? {
        _ = NSApplication.shared
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = appearance
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: settle)
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.contentView = nil
        window.close()
        return analyze(rep)
    }

    static func analyze(_ rep: NSBitmapImageRep) -> Result {
        var total = 0.0
        var count = 0
        var colors = Set<UInt32>()
        var fingerprint: [UInt8] = []
        let step = 6
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
                total += 0.2126 * r + 0.7152 * g + 0.0722 * b
                count += 1
                let key = UInt32(r * 31) << 10 | UInt32(g * 31) << 5 | UInt32(b * 31)
                colors.insert(key)
                if x % 60 == 0 && y % 60 == 0 { fingerprint.append(UInt8(min(255, max(0, (r + g + b) / 3 * 255)))) }
            }
        }
        return Result(rep: rep, luminance: count > 0 ? total / Double(count) : 0, distinctColors: colors.count,
                      fingerprint: fingerprint)
    }

    /// Renders in both appearances and returns (light, dark).
    static func renderBoth<V: View>(_ view: @autoclosure () -> V, size: CGSize = CGSize(width: 1100, height: 720)) async -> (Result, Result)? {
        guard let light = await render(view(), size: size, dark: false),
              let dark = await render(view(), size: size, dark: true) else { return nil }
        return (light, dark)
    }
}
