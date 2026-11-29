import Foundation

/// What kind of risk a file type carries.
public enum FileRiskKind: String, Sendable, Hashable, Codable {
    /// Runs code: apps, installers, disk images, scripts, Windows and Android programs.
    case program
    /// May contain programs: zip, rar, 7z, tar…, ISO images.
    case archive
    /// Office documents with macros.
    case macroDocument
    /// Media, documents, images, text.
    case ordinary
}

/// The result of a pre-download check.
public struct SafetyAssessment: Sendable, Hashable {
    public enum Level: Int, Sendable, Comparable, Codable {
        /// Nothing to say.
        case none
        /// Worth knowing (a banner): an archive from a new site, a macro document.
        case caution
        /// Ask before downloading: a program from a new site, over http, from a bare IP address,
        /// or a file whose name hides its type.
        case warning
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public var level: Level
    public var kind: FileRiskKind
    /// Plain reasons, most important first.
    public var reasons: [String]
    /// The site's registrable domain ("example.com"), for "Trust this site".
    public var site: String

    public init(level: Level, kind: FileRiskKind, reasons: [String], site: String) {
        self.level = level
        self.kind = kind
        self.reasons = reasons
        self.site = site
    }

    public static let clear = SafetyAssessment(level: .none, kind: .ordinary, reasons: [], site: "")
}

/// Pre-download safety check (pure). Nexus is not an antivirus: it warns about risky
/// combinations before a download starts; macOS (Gatekeeper and XProtect, through the quarantine
/// flag every completed download gets) checks files when they are opened; and after a program
/// downloads, Nexus asks Gatekeeper about it (and ClamAV when installed).
public enum DownloadSafety {
    static let programExtensions: Set<String> = [
        "app", "dmg", "pkg", "mpkg", "command", "tool", "workflow", "scpt", "applescript", "sh", "bash", "zsh", "csh", "run",
        "exe", "msi", "msix", "msp", "bat", "cmd", "com", "scr", "pif", "vbs", "vbe", "js", "jse", "wsf", "wsh", "hta", "cpl",
        "ps1", "psm1", "reg", "lnk", "dll", "sys", "inf", "jar", "apk", "xapk", "aab", "ipa", "deb", "rpm", "appimage",
        "dylib", "kext", "plugin", "prefpane", "osax", "xpi", "crx",
    ]
    static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "zst", "lz", "lzma", "cab", "cpio", "sit", "sitx",
        "iso", "img", "toast", "udf",
    ]
    static let macroExtensions: Set<String> = ["docm", "dotm", "xlsm", "xltm", "xlam", "pptm", "potm", "ppam", "sldm"]
    /// Types a disguised name pretends to be ("invoice.pdf.exe").
    static let decoyExtensions: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "rtf", "jpg", "jpeg", "png", "gif", "heic", "mp4", "mov",
        "mkv", "avi", "mp3", "m4a", "wav", "zip",
    ]
    /// Publishers whose download sites are well known (programs from them aren't flagged as "new").
    static let wellKnownSites: Set<String> = [
        "apple.com", "microsoft.com", "windowsupdate.com", "github.com", "githubusercontent.com", "gitlab.com",
        "google.com", "googleapis.com", "gstatic.com", "mozilla.org", "mozilla.net", "videolan.org", "python.org",
        "nodejs.org", "gnu.org", "kernel.org", "ubuntu.com", "debian.org", "fedoraproject.org", "archlinux.org",
        "docker.com", "jetbrains.com", "adobe.com", "zoom.us", "slack.com", "dropbox.com", "brave.com", "opera.com",
        "vivaldi.com", "visualstudio.com", "sourceforge.net", "apache.org", "oracle.com", "java.com", "brew.sh",
    ]
    /// Two-part public suffixes common enough to matter ("example.co.uk" → "example.co.uk").
    static let secondLevelSuffixes: Set<String> = ["co", "com", "net", "org", "gov", "edu", "ac", "or", "ne", "go", "gob", "mil"]

    /// File type risk from a file name (the last extension; ".tar.gz" counts as an archive).
    public static func kind(ofFileName name: String) -> FileRiskKind {
        let ext = (name as NSString).pathExtension.lowercased()
        if programExtensions.contains(ext) { return .program }
        if archiveExtensions.contains(ext) { return .archive }
        if macroExtensions.contains(ext) { return .macroDocument }
        return .ordinary
    }

    /// "downloads.example.co.uk" → "example.co.uk"; "www.example.com" → "example.com"; IPs unchanged.
    public static func registrableDomain(_ hostOrURL: String) -> String {
        var host = hostOrURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.contains("://"), let h = URL(string: host)?.host { host = h.lowercased() }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: ".*"))
        if host.hasPrefix("[") || isIPAddress(host) { return host }
        let labels = host.split(separator: ".").map(String.init).filter { !$0.isEmpty }
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let tld = labels[labels.count - 1]
        let second = labels[labels.count - 2]
        let take = tld.count == 2 && secondLevelSuffixes.contains(second) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }

    static func isIPAddress(_ host: String) -> Bool {
        if host.contains(":") { return true }   // IPv6
        let parts = host.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy { $0.allSatisfy(\.isNumber) && Int($0).map { (0...255).contains($0) } == true }
    }

    /// Checks a download before it starts.
    /// - Parameters:
    ///   - fileName: the name it will be saved under (or the URL's last path part).
    ///   - knownSites: registrable domains the user has downloaded from before.
    ///   - trustedSites: domains the user marked as trusted (never warned about).
    public static func assess(url: URL, fileName: String?, knownSites: Set<String>, trustedSites: Set<String>) -> SafetyAssessment {
        let host = (url.host ?? "").lowercased()
        let site = registrableDomain(host)
        let name = (fileName?.isEmpty == false ? fileName! : (url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent))
        let kind = kind(ofFileName: name)
        guard !trustedSites.contains(site) else { return SafetyAssessment(level: .none, kind: kind, reasons: [], site: site) }

        var reasons: [String] = []
        var level = SafetyAssessment.Level.none
        func raise(_ to: SafetyAssessment.Level, _ reason: String) {
            if to > level { level = to }
            reasons.append(reason)
        }
        // A disguised type ("invoice.pdf.exe") is always worth stopping for.
        let parts = name.lowercased().split(separator: ".").map(String.init)
        if parts.count >= 3, kind == .program, decoyExtensions.contains(parts[parts.count - 2]) {
            raise(.warning, "The name hides its real type: “\(name)” is a program, not a .\(parts[parts.count - 2]) file.")
        }
        let risky = kind != .ordinary
        let newSite = !knownSites.contains(site) && !wellKnownSites.contains(site)
        if risky {
            let what: String
            switch kind {
            case .program: what = "This is a program or installer"
            case .archive: what = "This archive may contain programs"
            case .macroDocument: what = "This document can contain macros (code)"
            case .ordinary: what = ""
            }
            if newSite {
                raise(kind == .program ? .warning : .caution, "\(what), from a site you haven't downloaded from before (\(site)).")
            }
            if url.scheme?.lowercased() == "http" {
                raise(kind == .program ? .warning : .caution, "The connection isn't encrypted (http), so the file could be changed on the way.")
            }
            if isIPAddress(host) || host.hasPrefix("[") {
                raise(kind == .program ? .warning : .caution, "The address is a bare IP address, not a named site.")
            }
            if host.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }) {
                raise(.warning, "The site's name uses look-alike characters (\(host)).")
            }
            if kind == .macroDocument, reasons.isEmpty {
                raise(.caution, "\(what). Open it only if you trust the sender.")
            }
        }
        return SafetyAssessment(level: level, kind: kind, reasons: reasons, site: site)
    }
}

/// The result of checking a downloaded file (Gatekeeper, signature, optional ClamAV).
public struct FileSafetyReport: Codable, Sendable, Hashable {
    public enum Verdict: String, Codable, Sendable, Hashable {
        /// Notarized by Apple / accepted by Gatekeeper.
        case trusted
        /// Signed but not accepted for opening (for example a Developer ID app that isn't notarized).
        case signedNotNotarized
        /// Not signed: macOS will block it; open only if you trust the source.
        case unsigned
        /// A malware scanner found a threat.
        case infected
        /// Nothing Nexus can check for this type (scanner not installed); macOS checks it when opened.
        case notChecked
    }

    public var verdict: Verdict
    /// One plain sentence ("Notarized by Apple · Developer ID: Mozilla Corporation (43AQ936H96)").
    public var summary: String
    /// "Gatekeeper", "ClamAV 1.4.1"…
    public var checkedWith: [String]
    public var checkedAt: Date

    public init(verdict: Verdict, summary: String, checkedWith: [String], checkedAt: Date = Date()) {
        self.verdict = verdict
        self.summary = summary
        self.checkedWith = checkedWith
        self.checkedAt = checkedAt
    }

    /// Worth a notification.
    public var isAlarming: Bool { verdict == .infected || verdict == .unsigned }
}

/// Checks downloaded files (implemented by the app with Gatekeeper's `spctl`, `codesign` and,
/// when installed, ClamAV).
public protocol FileSafetyChecking: Sendable {
    func check(fileAt url: URL, kind: FileRiskKind) async -> FileSafetyReport
}
