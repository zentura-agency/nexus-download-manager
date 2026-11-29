import Testing
import Foundation
@testable import NexusCore

@Suite("Filename sanitization")
struct FilenameSanitizerTests {
    @Test("Strips path components and dangerous characters", arguments: [
        ("../../etc/passwd", "passwd"),
        ("..\\..\\windows\\system32", "system32"),
        ("/absolute/path/file.zip", "file.zip"),
        (".hidden", "hidden"),
        ("...", "download"),
        ("", "download"),
        ("   ", "download"),
        ("a:b.txt", "a_b.txt"),
        ("line\nbreak.txt", "line_break.txt"),
        ("nul\u{0}byte.bin", "nul_byte.bin"),
        ("trailing.dots...", "trailing.dots"),
        ("evil\u{202E}fdp.exe", "evil_fdp.exe"),
        ("normal file (1).tar.gz", "normal file (1).tar.gz"),
    ])
    func sanitize(input: String, expected: String) {
        #expect(FilenameSanitizer.sanitize(input) == expected)
    }

    @Test("Truncates to 255 UTF-8 bytes keeping the extension")
    func truncation() {
        let long = String(repeating: "é", count: 300) + ".mp4"
        let s = FilenameSanitizer.sanitize(long)
        #expect(s.utf8.count <= 255)
        #expect(s.hasSuffix(".mp4"))
    }

    @Test("Unique names append counters")
    func unique() {
        var existing: Set<String> = ["file.zip", "file (1).zip"]
        #expect(FilenameSanitizer.uniqueName("file.zip") { existing.contains($0) } == "file (2).zip")
        existing = ["README"]
        #expect(FilenameSanitizer.uniqueName("README") { existing.contains($0) } == "README (1)")
        #expect(FilenameSanitizer.uniqueName("new.bin") { _ in false } == "new.bin")
    }

    @Test("Derives names from URLs")
    func fromURL() throws {
        let u = try #require(URL(string: "https://example.com/dir/My%20File.pdf?x=1"))
        #expect(FilenameSanitizer.fileName(from: u) == "My File.pdf")
        let root = try #require(URL(string: "https://example.com/"))
        #expect(FilenameSanitizer.fileName(from: root) == nil)
    }

    @Test("Adds extension from MIME type only when missing")
    func ensureExtension() {
        #expect(FilenameSanitizer.ensureExtension("archive", mimeType: "application/zip") == "archive.zip")
        #expect(FilenameSanitizer.ensureExtension("a.bin", mimeType: "application/zip") == "a.bin")
        #expect(FilenameSanitizer.ensureExtension("x", mimeType: "application/octet-stream") == "x")
        #expect(FilenameSanitizer.ensureExtension("v", mimeType: "video/mp4; codecs=avc1") == "v.mp4")
    }
}

@Suite("Content-Disposition parsing")
struct ContentDispositionTests {
    @Test(arguments: [
        ("attachment; filename=\"report.pdf\"", "report.pdf"),
        ("attachment; filename=plain.txt", "plain.txt"),
        ("attachment; filename*=UTF-8''na%C3%AFve%20file.txt", "naïve file.txt"),
        ("attachment; filename=\"fallback.txt\"; filename*=UTF-8''pr%C3%A9f%C3%A9r%C3%A9.txt", "préféré.txt"),
        ("attachment; filename=\"semi;colon.txt\"", "semi;colon.txt"),
        ("attachment; filename=\"esc\\\"aped.txt\"", "esc\"aped.txt"),
        ("attachment; filename*=iso-8859-1''caf%E9.txt", "café.txt"),
    ])
    func parse(header: String, expected: String) {
        #expect(ContentDispositionParser.fileName(from: header) == expected)
    }

    @Test func missing() {
        #expect(ContentDispositionParser.fileName(from: "inline") == nil)
        #expect(ContentDispositionParser.fileName(from: "attachment; filename=\"\"") == nil)
    }
}

@Suite("Path safety")
struct PathSafetyTests {
    @Test("Rejects traversal and absolute paths", arguments: [
        "../evil", "a/../../evil", "/etc/passwd", "~/x", "a/\u{0}b", "..", "C:/windows", "", "./", "a\\..\\..\\b",
    ])
    func rejects(path: String) {
        #expect(throws: NexusError.self) { _ = try PathSafety.validatedComponents(of: path) }
    }

    @Test("Accepts nested relative paths")
    func accepts() throws {
        #expect(try PathSafety.validatedComponents(of: "Album/CD1/01 Track.flac") == ["Album", "CD1", "01 Track.flac"])
        #expect(try PathSafety.validatedComponents(of: "./a//b/") == ["a", "b"])
    }

    @Test("Resolution stays inside root even through symlinks")
    func symlinkEscape() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/tmp/nx-ps-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let outside = URL(fileURLWithPath: "/tmp/nx-ps-out-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: outside) }
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)

        let ok = try PathSafety.resolve("sub/file.txt", within: root)
        #expect(ok.path.hasPrefix(root.resolvingSymlinksInPath().path) || ok.path.hasPrefix(root.path))
        #expect(throws: NexusError.self) { _ = try PathSafety.resolve("link/file.txt", within: root) }
    }
}

@Suite("URL validation")
struct URLValidatorTests {
    @Test("Accepts network URLs", arguments: [
        "https://example.com/file.zip", "http://example.com:8080/a", "ftp://ftp.example.org/pub/x.iso",
        "example.com/file.zip", "  https://example.com/space  ",
    ])
    func accepts(_ s: String) throws {
        let u = try URLValidator.validateDownloadURL(s)
        #expect(["http", "https", "ftp"].contains(u.scheme ?? ""))
    }

    @Test("Rejects unsafe or malformed URLs", arguments: [
        "", "file:///etc/passwd", "javascript:alert(1)", "data:text/plain,hi", "https://", "magnet:?xt=urn:btih:abc",
        "chrome://settings", "https://exa mple.com\n/x",
    ])
    func rejects(_ s: String) {
        #expect(throws: NexusError.self) { _ = try URLValidator.validateDownloadURL(s) }
    }

    @Test("Without a scheme, only host-like text is an address: a single word is not", arguments: [
        "asdf", "notaurl", "hello", "word/with/path",
    ])
    func singleWordIsNotAnAddress(_ s: String) {
        #expect(throws: NexusError.self) { _ = try URLValidator.validateDownloadURL(s) }
    }

    @Test("Host names, IP addresses and localhost still work without a scheme; any host works with one", arguments: [
        "localhost/file.zip", "192.168.1.10/file.zip", "[::1]/x.bin", "youtu.be/jNQXAC9IVRw", "http://nas/file.zip",
    ])
    func hostLikeAddresses(_ s: String) throws {
        _ = try URLValidator.validateDownloadURL(s)
    }

    /// The problem the form names for `s`, or nil when `s` is accepted.
    private func problem(_ s: String) -> URLValidator.AddressProblem? {
        do {
            _ = try URLValidator.validateDownloadURL(s)
            return nil
        } catch {
            return URLValidator.addressProblem(for: error, input: s)
        }
    }

    @Test("A turned-down address names its problem for the form; the thrown errors stay the same")
    func addressProblems() {
        #expect(problem("https://example.com/file.zip") == nil)
        #expect(problem("not a web address") == .notAnAddress)
        for s in ["asdf", "word/with/path", "https://", "https:///path", "https://example..com/x",
                  "ht!tp://example.com", "https:example.com", "://example.com"] {
            #expect(problem(s) == .notAnAddress, "\(s)")
        }
        #expect(problem("   ") == .empty)
        #expect(problem(String(repeating: "a", count: 40_000)) == .tooLong)
        #expect(problem("magnet:?xt=urn:btih:abc") == .magnetLink)
        #expect(problem("file:///etc/passwd") == .otherLinkType("file"))
        #expect(problem("javascript:alert(1)") == .otherLinkType("javascript"))
        #expect(problem("https://example.com:99999/a.zip") == .badPort)
        #expect(problem("https://example.com:0/a.zip") == .badPort)
        // A line break or a zero-width space copied along: said plainly, not "doesn't look like an address".
        #expect(problem("https://exa mple.com\n/x") == .hiddenCharacters)
        #expect(problem("https://example.com/\u{200B}file.zip") == .hiddenCharacters)
        #expect(throws: NexusError.invalidURL("control characters in URL")) { _ = try URLValidator.validateDownloadURL("https://example.com/\u{200B}a") }
        // A host and port without "https://" reads as an unknown kind of link.
        #expect(problem("localhost:8080/file.zip") == .missingScheme)
        #expect(problem("nas:5000/movies/file.mkv") == .missingScheme)
        #expect(problem("files.example.com:8080/file.zip") == nil, "a dotted host gets https:// added")
        #expect(problem("mailto:someone@example.com") == .otherLinkType("mailto"), "a word and a colon alone stay a link type")
        #expect(URLValidator.addressProblem(for: CancellationError()) == .notAnAddress)
        // What is thrown, and so what logs and the engine see, is unchanged.
        #expect(throws: NexusError.invalidURL("invalid host")) { _ = try URLValidator.validateDownloadURL("not a web address") }
        #expect(throws: NexusError.invalidURL("empty")) { _ = try URLValidator.validateDownloadURL("   ") }
        #expect(throws: NexusError.invalidURL("URL too long")) { _ = try URLValidator.validateDownloadURL(String(repeating: "a", count: 40_000)) }
        #expect(throws: NexusError.invalidURL("invalid port")) { _ = try URLValidator.validateDownloadURL("https://example.com:99999/a.zip") }
        #expect(throws: NexusError.unsupportedScheme("magnet")) { _ = try URLValidator.validateDownloadURL("magnet:?xt=urn:btih:abc") }
    }

    @Test("Only a host name with a port, or a user name and password, typed without https:// is told to add it")
    func missingSchemeOnlyForHostNames() {
        // These already start with http:, https: or ftp: (no "//"), or name no host: adding https:// can't fix them.
        for s in ["http:5000", "https:8080/file.zip", "ftp:21/pub/file.zip", ":8080/file.zip"] {
            #expect(problem(s) == .notAnAddress, "\(s)")
        }
        // Phone, text-message, mail, map and call links stay other kinds of link, even with a number after the colon.
        let others: [(String, String)] = [
            ("tel:5551234", "tel"), ("tel:18005551234", "tel"), ("tel:12345", "tel"), ("sms:5551234", "sms"), ("sms:12345", "sms"),
            ("mailto:5551234@example.com", "mailto"), ("geo:37.786971,-122.399677", "geo"), ("facetime:12345", "facetime"),
            ("callto:5551234", "callto"), ("fax:12345", "fax"), ("news:8080", "news"),
            ("sip:alice@atlanta.example.com", "sip"), ("xmpp:alice@example.com", "xmpp"), ("javascript:fetch('a@b')", "javascript"),
        ]
        for (s, scheme) in others {
            #expect(problem(s) == .otherLinkType(scheme), "\(s)")
        }
        // A port is 1 to 5 digits followed by "/", "?", "#" or the end.
        for s in ["nas:5000", "nas:5000/movies/file.mkv", "nas:5000?x=1", "nas:5000#top", "nas:99999/x"] {
            #expect(problem(s) == .missingScheme, "\(s)")
        }
        #expect(problem("nas:123456/x") == .otherLinkType("nas"))
        #expect(problem("nas:5000x/y") == .otherLinkType("nas"))
        // A user name and password before "@" get the same advice whatever the password is.
        for s in ["admin:1234@nas:5000/file.zip", "admin:secret@nas:5000/file.zip", "user:pass@nas.local:8080/file.zip",
                  "user:pass@nas/file.zip", "user:pass@nas", "user:p@ss@nas/file.zip"] {
            #expect(problem(s) == .missingScheme, "\(s)")
        }
        // As before.
        #expect(problem("localhost:abc") == .missingScheme)
        #expect(problem("tel:+15551234") == .otherLinkType("tel"))
        #expect(problem("view-source:https://example.com") == .otherLinkType("view-source"))
        #expect(problem("blob:https://example.com/uuid") == .otherLinkType("blob"))
        #expect(problem("sftp://user@example.com/file.zip") == .otherLinkType("sftp"))
        #expect(problem("dead:beef::1") == .otherLinkType("dead"))
    }

    @Test("A label pasted with the address is not a kind of link")
    func labelledAddress() {
        // No kind of link has a space right after its colon; "Link: https://…" is a label and an address.
        for s in ["Link: https://example.com/file.zip", "URL: https://example.com/file.zip", "Mirror: https://example.com/file.zip",
                  "Download: example.com/file.zip", "News: Nexus 1.0 is out", "Size: 4 GB", "Password: hunter2"] {
            #expect(problem(s) == .notAnAddress, "\(s)")
        }
    }

    @Test("Addresses on separate lines are several addresses; other line breaks stay invisible characters")
    func severalAddresses() {
        for s in ["https://example.com/a.zip\nhttps://example.com/b.zip", "https://example.com/a.zip\r\nexample.org/b.zip",
                  "Links:\n\nhttps://example.com/a.zip\n  https://example.com/b.zip  \n"] {
            #expect(problem(s) == .severalAddresses, "\(s)")
        }
        for s in ["https://exa mple.com\n/x", "https://example.com/very/long/\npath/file.zip", "https://example.com/a.zip\nnot an address",
                  "https://example.com/\u{200B}a.zip\nhttps://example.com/b.zip", "https://example.com/a.zip\thttps://example.com/b.zip"] {
            #expect(problem(s) == .hiddenCharacters, "\(s)")
        }
        // Only the advice changes: what is thrown is the same.
        #expect(throws: NexusError.invalidURL("control characters in URL")) {
            _ = try URLValidator.validateDownloadURL("https://example.com/a.zip\nhttps://example.com/b.zip")
        }
    }

    @Test("Redirect validation blocks HTTPS downgrade and non-HTTP schemes")
    func redirects() throws {
        let https = try #require(URL(string: "https://a.com/x"))
        let http = try #require(URL(string: "http://b.com/y"))
        let file = try #require(URL(string: "file:///etc/passwd"))
        #expect(throws: NexusError.self) { try URLValidator.validateRedirect(from: https, to: http, allowInsecure: false) }
        try URLValidator.validateRedirect(from: https, to: http, allowInsecure: true)
        try URLValidator.validateRedirect(from: http, to: https, allowInsecure: false)
        #expect(throws: NexusError.self) { try URLValidator.validateRedirect(from: https, to: file, allowInsecure: true) }
    }

    @Test("Domain matching includes subdomains only")
    func domains() {
        #expect(URLValidator.host("cdn.example.com", matchesAnyOf: ["example.com"]))
        #expect(URLValidator.host("example.com", matchesAnyOf: ["*.example.com"]))
        #expect(!URLValidator.host("badexample.com", matchesAnyOf: ["example.com"]))
        #expect(!URLValidator.host("example.com", matchesAnyOf: []))
    }

    @Test("Credentials are extracted from user-info")
    func credentials() throws {
        let u = try #require(URL(string: "https://user:p%40ss@host.com/f"))
        let (clean, user, pass) = URLValidator.extractCredentials(u)
        #expect(clean.absoluteString == "https://host.com/f")
        #expect(user == "user")
        #expect(pass == "p@ss")
    }

    @Test("Batch parsing expands numeric ranges and reports invalid lines")
    func batch() {
        let text = """
        https://example.com/file[01-03].zip
        # comment
        not a url with spaces
        javascript:alert(1)
        https://example.com/single.iso
        """
        let r = URLValidator.parseBatch(text)
        #expect(r.urls.map(\.lastPathComponent) == ["file01.zip", "file02.zip", "file03.zip", "single.iso"])
        #expect(r.invalid.count == 2)
    }

    @Test("Redaction removes query and credentials")
    func redaction() throws {
        let u = try #require(URL(string: "https://u:p@h.com/a?token=secret"))
        let r = URLValidator.redacted(u)
        #expect(!r.contains("secret"))
        #expect(!r.contains("u:p"))
        // Readable, not percent-encoded (seen in the media pop-up as "watch?%E2%80%A6").
        #expect(r == "https://h.com/a?…")
        #expect(URLValidator.redacted(try #require(URL(string: "https://h.com/cb#access_token=x"))) == "https://h.com/cb#…")
        #expect(URLValidator.redacted(try #require(URL(string: "https://h.com/plain"))) == "https://h.com/plain")
    }
}
