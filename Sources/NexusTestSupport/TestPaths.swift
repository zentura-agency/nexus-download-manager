import Foundation

/// Temporary-directory helpers for tests.
///
/// Directories are created directly under `/tmp` with short names so that Unix domain
/// socket paths inside them stay well below the 104-byte `sun_path` limit. Returned URLs
/// have symlinks resolved (`/tmp` → `/private/tmp`) so path comparisons are stable.
/// Nothing here ever touches `~/Library/Application Support/NexusDownloadManager`.
public enum TestPaths {
    /// Creates a fresh, empty, owner-only directory such as `/private/tmp/nx-3f9a1c2b`.
    public static func makeTempDirectory(prefix: String = "nx") throws -> URL {
        let fm = FileManager.default
        for _ in 0..<16 {
            let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
            let url = URL(fileURLWithPath: "/tmp/\(prefix)-\(token)", isDirectory: true)
            if fm.fileExists(atPath: url.path) { continue }
            try fm.createDirectory(at: url, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
            return url.resolvingSymlinksInPath()
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Removes a directory created by ``makeTempDirectory(prefix:)`` (errors ignored).
    public static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Runs `body` with a fresh temporary directory that is removed afterwards.
    public static func withTempDirectory<T>(
        prefix: String = "nx",
        _ body: (URL) async throws -> T
    ) async throws -> T {
        let dir = try makeTempDirectory(prefix: prefix)
        defer { remove(dir) }
        return try await body(dir)
    }
}

/// Deterministic pseudo-random data (SplitMix64), identical across runs and machines.
public enum DeterministicData {
    /// Returns `count` pseudo-random bytes derived from `seed`.
    public static func bytes(count: Int, seed: UInt64 = 0x5EED) -> Data {
        guard count > 0 else { return Data() }
        var state = seed
        var data = Data(count: count)
        data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < count {
                state &+= 0x9E37_79B9_7F4A_7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                z ^= (z >> 31)
                let n = min(8, count - offset)
                withUnsafeBytes(of: z.littleEndian) { word in
                    for i in 0..<n { base.storeBytes(of: word[i], toByteOffset: offset + i, as: UInt8.self) }
                }
                offset += n
            }
        }
        return data
    }
}
