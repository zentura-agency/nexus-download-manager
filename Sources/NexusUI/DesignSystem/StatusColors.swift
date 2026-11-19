import SwiftUI
import AppKit
import NexusCore

/// Semantic tone of a status indicator.
enum StatusTone: String, CaseIterable, Sendable {
    case neutral, info, success, warning, error, paused, seeding

    /// sRGB hex values used in light and dark appearance. Each value meets WCAG AA (4.5:1)
    /// against the corresponding window/control background (verified in `DesignSystemTests`).
    var hexValues: (light: UInt32, dark: UInt32) {
        switch self {
        case .neutral: return (0x57606A, 0xA8B1BB)
        case .info: return (0x0A5FC2, 0x58A6FF)
        case .success: return (0x18742F, 0x4AC26B)
        case .warning: return (0x8A5A00, 0xE3B341)
        case .error: return (0xC9271B, 0xFF7B72)
        case .paused: return (0x6E40C9, 0xBC8CFF)
        case .seeding: return (0x08707D, 0x39C5CF)
        }
    }

    /// Dynamic AppKit color resolving to the light or dark value for the drawing appearance.
    var nsColor: NSColor {
        let values = hexValues
        return NSColor(name: NSColor.Name("nexus.status.\(rawValue)")) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor.fromHex(isDark ? values.dark : values.light)
        }
    }

    /// SwiftUI color for this tone (adapts to appearance).
    var color: Color { Color(nsColor: nsColor) }
}

extension NSColor {
    /// Creates an opaque sRGB color from a 0xRRGGBB value.
    static func fromHex(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
    }
}

extension DownloadStatus {
    /// Tone used for badges and progress fills.
    var tone: StatusTone {
        switch self {
        case .connecting, .downloading, .resuming, .verifying: return .info
        case .created, .queued, .cancelled: return .neutral
        case .pausing, .paused: return .paused
        case .completed: return .success
        case .failed: return .error
        }
    }

    /// SF Symbol for the status.
    var symbolName: String {
        switch self {
        case .created, .queued: return "clock"
        case .connecting: return "antenna.radiowaves.left.and.right"
        case .downloading, .resuming: return "arrow.down.circle"
        case .pausing, .paused: return "pause.circle"
        case .verifying: return "checkmark.shield"
        case .completed: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .cancelled: return "xmark.circle"
        }
    }
}

extension TorrentState {
    /// Tone used for badges and progress fills.
    var tone: StatusTone {
        switch self {
        case .downloading, .downloadingMetadata: return .info
        case .seeding: return .seeding
        case .finished: return .success
        case .paused: return .paused
        case .added, .queued: return .neutral
        case .checkingFiles, .checkingResumeData: return .warning
        case .error: return .error
        }
    }

    /// SF Symbol for the state.
    var symbolName: String {
        switch self {
        case .downloading: return "arrow.down.circle"
        case .downloadingMetadata: return "magnifyingglass.circle"
        case .seeding: return "arrow.up.circle"
        case .finished: return "checkmark.circle"
        case .paused: return "pause.circle"
        case .added, .queued: return "clock"
        case .checkingFiles, .checkingResumeData: return "checkmark.shield"
        case .error: return "exclamationmark.triangle"
        }
    }
}
