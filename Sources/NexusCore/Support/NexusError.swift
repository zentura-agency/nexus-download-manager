import Foundation

/// Unified error type surfaced across modules. Each case carries enough context
/// to render a user-facing message and to decide whether retrying is useful.
public enum NexusError: Error, Sendable, Hashable, LocalizedError {
    case invalidURL(String)
    case unsupportedScheme(String)
    case insecureRedirect(from: String, to: String)
    case tooManyRedirects
    case httpStatus(Int)
    case rangeNotSupported
    case invalidContentRange(String)
    /// Remote resource changed (ETag / Last-Modified / size mismatch) since the download started.
    case resourceChanged(String)
    case sizeMismatch(expected: Int64, actual: Int64)
    case checksumMismatch(expected: String, actual: String)
    case network(String, retryable: Bool)
    case timeout
    case cancelled
    case fileSystem(String)
    case fileExists(String)
    case pathTraversal(String)
    case insufficientDiskSpace(required: Int64, available: Int64)
    case invalidStateTransition(from: String, to: String)
    case notFound(String)
    case duplicate(String)
    case database(String)
    case keychain(String)
    case torrent(String)
    case invalidMagnet(String)
    case invalidTorrent(String)
    case protectedContent(String)
    case ipc(String)
    case unsupported(String)
    case invalidArgument(String)
    /// A site video (yt-dlp) failure, already classified; the message is user-facing and plain.
    case siteMedia(SiteFailureKind, String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let s): return "Invalid URL: \(s)"
        case .unsupportedScheme(let s): return "Unsupported URL scheme “\(s)”."
        case .insecureRedirect(let from, let to): return "Blocked insecure redirect from \(from) to \(to)."
        case .tooManyRedirects: return "Too many redirects."
        case .httpStatus(let code):
            return "Server responded with HTTP \(code) (\(HTTPURLResponse.localizedString(forStatusCode: code)))."
        case .rangeNotSupported: return "The server does not support resuming (HTTP Range)."
        case .invalidContentRange(let s): return "Server returned an invalid Content-Range: \(s)"
        case .resourceChanged(let s): return "The file on the server has changed: \(s)"
        case .sizeMismatch(let e, let a): return "Size mismatch: expected \(e) bytes, got \(a) bytes."
        case .checksumMismatch(let e, let a): return "SHA-256 mismatch: expected \(e), got \(a)."
        case .network(let s, _): return "Network error: \(s)"
        case .timeout: return "The connection timed out."
        case .cancelled: return "Cancelled."
        case .fileSystem(let s): return "File system error: \(s)"
        case .fileExists(let s): return "A file already exists at \(s)."
        case .pathTraversal(let s): return "Unsafe path rejected: \(s)"
        case .insufficientDiskSpace(let r, let a):
            // U4: readable sizes ("needs 100.7 MB, 20.3 MB free"), not raw byte counts.
            guard r > 0 else { return "Not enough disk space on the destination drive." }
            let f = ByteCountFormatter()
            f.countStyle = .file
            return "Not enough disk space: this file needs \(f.string(fromByteCount: r)), but only \(f.string(fromByteCount: max(0, a))) is free. Choose another folder or free up space."
        case .invalidStateTransition(let f, let t): return "Invalid state transition from \(f) to \(t)."
        case .notFound(let s): return "Not found: \(s)"
        case .duplicate(let s): return "Already exists: \(s)"
        case .database(let s): return "Database error: \(s)"
        case .keychain(let s): return "Keychain error: \(s)"
        case .torrent(let s): return "BitTorrent error: \(s)"
        case .invalidMagnet(let s): return "Invalid magnet link: \(s)"
        case .invalidTorrent(let s): return "Invalid torrent file: \(s)"
        case .protectedContent(let s): return "Protected content cannot be downloaded: \(s)"
        case .ipc(let s): return "Browser bridge error: \(s)"
        case .unsupported(let s): return "Unsupported: \(s)"
        case .invalidArgument(let s): return "Invalid argument: \(s)"
        case .siteMedia(_, let message): return message
        }
    }

    /// Whether automatically retrying the operation may succeed.
    public var isRetryable: Bool {
        switch self {
        case .network(_, let retryable): return retryable
        case .timeout: return true
        case .httpStatus(let code): return RetryPolicy.retryableHTTPStatusCodes.contains(code)
        case .siteMedia(let kind, _): return kind == .rateLimited || kind == .network
        default: return false
        }
    }
}

extension NexusError {
    /// Maps arbitrary errors (URLError, POSIX, CancellationError…) into NexusError.
    public static func wrap(_ error: any Error) -> NexusError {
        if let e = error as? NexusError { return e }
        if error is CancellationError { return .cancelled }
        if let u = error as? URLError {
            switch u.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timeout
            case .badURL, .unsupportedURL: return .invalidURL(u.failingURL?.absoluteString ?? u.localizedDescription)
            case .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost,
                 .dnsLookupFailed, .resourceUnavailable, .internationalRoamingOff, .callIsActive,
                 .dataNotAllowed, .secureConnectionFailed, .cannotLoadFromNetwork, .badServerResponse,
                 .backgroundSessionWasDisconnected:
                return .network(u.localizedDescription, retryable: true)
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired,
                 .appTransportSecurityRequiresSecureConnection:
                return .network(u.localizedDescription, retryable: false)
            case .userAuthenticationRequired, .userCancelledAuthentication:
                return .httpStatus(401)
            case .cannotCreateFile, .cannotOpenFile, .cannotWriteToFile, .cannotRemoveFile, .cannotMoveFile:
                return .fileSystem(u.localizedDescription)
            default:
                return .network(u.localizedDescription, retryable: true)
            }
        }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain || ns.domain == NSCocoaErrorDomain {
            if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) {
                return .insufficientDiskSpace(required: 0, available: 0)
            }
            return .fileSystem(ns.localizedDescription)
        }
        return .network(error.localizedDescription, retryable: false)
    }
}
