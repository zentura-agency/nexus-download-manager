import Testing
import AppKit
import NexusCore
@testable import NexusUI

@Suite("Design system")
@MainActor
struct DesignSystemTests {
    /// WCAG 2.x relative luminance of an sRGB color.
    static func luminance(_ c: NSColor) -> Double {
        guard let s = c.usingColorSpace(.sRGB) else { return 0 }
        func lin(_ v: CGFloat) -> Double {
            let d = Double(v)
            return d <= 0.04045 ? d / 12.92 : pow((d + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(s.redComponent) + 0.7152 * lin(s.greenComponent) + 0.0722 * lin(s.blueComponent)
    }

    static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Resolves a dynamic color in an appearance.
    static func resolve(_ color: NSColor, dark: Bool) -> NSColor {
        var resolved = color
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        return resolved
    }

    @Test("Status tones meet WCAG AA (4.5:1) on light and dark backgrounds", arguments: StatusTone.allCases)
    func contrast(tone: StatusTone) {
        let (light, dark) = tone.hexValues
        let lightBackgrounds: [UInt32] = [0xFFFFFF, 0xF5F5F5, 0xECECEC]
        let darkBackgrounds: [UInt32] = [0x1E1E1E, 0x282828, 0x323232]
        for bg in lightBackgrounds {
            let ratio = Self.contrast(NSColor.fromHex(light), NSColor.fromHex(bg))
            #expect(ratio >= 4.5, "\(tone) light on #\(String(bg, radix: 16)): \(ratio)")
        }
        for bg in darkBackgrounds {
            let ratio = Self.contrast(NSColor.fromHex(dark), NSColor.fromHex(bg))
            #expect(ratio >= 4.5, "\(tone) dark on #\(String(bg, radix: 16)): \(ratio)")
        }
    }

    @Test("Status colors are dynamic and resolve per appearance", arguments: StatusTone.allCases)
    func dynamic(tone: StatusTone) {
        let lightColor = Self.resolve(tone.nsColor, dark: false)
        let darkColor = Self.resolve(tone.nsColor, dark: true)
        #expect(abs(Self.luminance(lightColor) - Self.luminance(NSColor.fromHex(tone.hexValues.light))) < 0.001)
        #expect(abs(Self.luminance(darkColor) - Self.luminance(NSColor.fromHex(tone.hexValues.dark))) < 0.001)
        #expect(Self.luminance(darkColor) > Self.luminance(lightColor), "dark-mode tones are lighter for contrast")
    }

    @Test("Dialog secondary text meets WCAG AA on light and dark backgrounds (L3)")
    func dialogSecondaryText() {
        let (light, dark) = Palette.dialogSecondaryTextHex
        for bg: UInt32 in [0xFFFFFF, 0xFBFBFB, 0xF5F5F5, 0xECECEC] {
            let ratio = Self.contrast(NSColor.fromHex(light), NSColor.fromHex(bg))
            #expect(ratio >= 4.5, "light on #\(String(bg, radix: 16)): \(ratio)")
        }
        for bg: UInt32 in [0x1E1E1E, 0x282828, 0x2A2A2A, 0x323232] {
            let ratio = Self.contrast(NSColor.fromHex(dark), NSColor.fromHex(bg))
            #expect(ratio >= 4.5, "dark on #\(String(bg, radix: 16)): \(ratio)")
        }
        let l = Self.resolve(Palette.dialogSecondaryTextNS, dark: false), d = Self.resolve(Palette.dialogSecondaryTextNS, dark: true)
        #expect(abs(Self.luminance(l) - Self.luminance(NSColor.fromHex(light))) < 0.001)
        #expect(abs(Self.luminance(d) - Self.luminance(NSColor.fromHex(dark))) < 0.001)
    }

    @Test("Every download and torrent state has a tone and symbol")
    func stateTones() {
        for s in NexusCoreStatuses.download { #expect(!s.symbolName.isEmpty) }
        for s in NexusCoreStatuses.torrent { #expect(!s.symbolName.isEmpty) }
        #expect(NexusCoreStatuses.download.map(\.tone).contains(.error))
    }

    /// EmptyStateView is shown in sheets (the media sheet's errors). A ContentUnavailableView that
    /// appears there after the sheet's first render closes an AttributeGraph cycle with the sheet's
    /// toolbar-dependent root layout, and the next accessibility request on the sheet never returns.
    @Test("Empty state is built without ContentUnavailableView (accessibility hang in sheets)")
    func emptyStateAvoidsContentUnavailableView() {
        let body = EmptyStateView("Nothing", systemImage: "tray", message: "Empty", actionTitle: "Add", action: {}).body
        #expect(!String(reflecting: type(of: body)).contains("ContentUnavailableView"))
    }
}

enum NexusCoreStatuses {
    static let download = DownloadStatus.allCases
    static let torrent = TorrentState.allCases
}
