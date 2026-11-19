import Foundation
import NexusCore

/// Streams files into one output file in order (constant memory, cancellation-aware).
enum FileConcatenator {
    private static let chunkSize = 1 << 20

    /// Concatenates `parts` into `output`. The output is assembled under a temporary name next to it
    /// and moved into place only when complete; an existing file at `output` is replaced.
    static func concatenate(_ parts: [URL], to output: URL) throws {
        let fm = FileManager.default
        let temp = output.deletingLastPathComponent()
            .appendingPathComponent(".\(output.lastPathComponent).\(UUID().uuidString.prefix(8)).assembling")
        guard fm.createFile(atPath: temp.path, contents: nil) else {
            throw NexusError.fileSystem("Cannot create \(output.deletingLastPathComponent().path)/\(output.lastPathComponent)")
        }
        do {
            let out = try FileHandle(forWritingTo: temp)
            defer { try? out.close() }
            for part in parts {
                let input = try FileHandle(forReadingFrom: part)
                defer { try? input.close() }
                while true {
                    try Task.checkCancellation()
                    guard let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty else { break }
                    try out.write(contentsOf: chunk)
                }
            }
            try out.synchronize()
            if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
            try fm.moveItem(at: temp, to: output)
        } catch {
            try? fm.removeItem(at: temp)
            if error is CancellationError { throw error }
            throw NexusError.wrap(error)
        }
    }

    /// Moves `source` to `destination`, replacing any existing file.
    static func move(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: source, to: destination)
        } catch {
            throw NexusError.wrap(error)
        }
    }
}
