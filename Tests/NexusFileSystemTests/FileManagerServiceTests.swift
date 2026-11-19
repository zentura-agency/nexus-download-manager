import Foundation
import NexusCore
import Testing
@testable import NexusFileSystem

@Suite("File placement")
struct FileManagerServiceTests {
    let service = FileManagerService()

    func partial(_ dir: TempDir, _ name: String, _ content: String) throws -> URL {
        try dir.write(name + ".nexuspart", Data(content.utf8))
    }

    @Test("Finalize renames the partial atomically when there is no conflict")
    func finalizeSimple() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let p = try partial(dir, "report.pdf", "new")
        let final = try await service.finalize(partial: p, to: dir.path("report.pdf"), policy: .rename)
        #expect(final == dir.path("report.pdf"))
        #expect(try String(contentsOf: final, encoding: .utf8) == "new")
        #expect(!FileManager.default.fileExists(atPath: p.path))
    }

    @Test("Conflict policies: rename, fail and overwrite")
    func conflictPolicies() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let dest = try dir.write("file.zip", Data("old".utf8))

        let renamed = try await service.finalize(partial: try partial(dir, "file.zip", "v2"), to: dest, policy: .rename)
        #expect(renamed.lastPathComponent == "file (1).zip")
        let renamed2 = try await service.finalize(partial: try partial(dir, "file.zip", "v3"), to: dest, policy: .rename)
        #expect(renamed2.lastPathComponent == "file (2).zip")
        #expect(try String(contentsOf: dest, encoding: .utf8) == "old")

        let p = try partial(dir, "file.zip", "v4")
        await #expect(throws: NexusError.fileExists(dest.path)) {
            _ = try await service.finalize(partial: p, to: dest, policy: .fail)
        }
        #expect(FileManager.default.fileExists(atPath: p.path))
        #expect(try String(contentsOf: dest, encoding: .utf8) == "old")

        let overwritten = try await service.finalize(partial: p, to: dest, policy: .overwrite)
        #expect(overwritten == dest)
        #expect(try String(contentsOf: dest, encoding: .utf8) == "v4")
    }

    @Test("Move, rename and delete")
    func moveRenameDelete() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let file = try dir.write("a/doc.txt", Data("doc".utf8))
        _ = try dir.write("b/doc.txt", Data("existing".utf8))

        let moved = try await service.move(file, toDirectory: dir.path("b"), policy: .rename)
        #expect(moved.path == dir.path("b/doc (1).txt").path)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let renamed = try await service.rename(moved, to: "notes.txt", policy: .fail)
        #expect(renamed.lastPathComponent == "notes.txt")
        await #expect(throws: NexusError.self) { _ = try await service.rename(renamed, to: "../escape.txt", policy: .rename) }
        await #expect(throws: NexusError.self) { _ = try await service.rename(renamed, to: "doc.txt", policy: .fail) }
        #expect(try await service.rename(renamed, to: "notes.txt", policy: .fail) == renamed)

        let created = try await service.move(renamed, toDirectory: dir.path("c/new"), policy: .rename)
        #expect(FileManager.default.fileExists(atPath: created.path))

        try await service.delete(created, preferTrash: false)
        #expect(!FileManager.default.fileExists(atPath: created.path))
        try await service.delete(created, preferTrash: false) // missing → no error
    }
}

@Suite("Download locations and temporary files")
struct DownloadLocationTests {
    @Test("Directory resolution: explicit, category folder, custom category dir")
    func directories() throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        var general = GeneralSettings()
        general.defaultDownloadDirectory = dir.path("dl").path
        general.organizeByCategory = true
        var categories = CategoryClassifier.builtIn
        categories[0].directory = dir.path("apps").path
        let m = DownloadLocationManager()

        let video = try m.resolveDirectory(explicitDirectory: nil, categoryID: CategoryClassifier.videosID,
                                           categories: categories, settings: general)
        #expect(video.path == dir.path("dl/Videos").path)
        #expect(FileManager.default.fileExists(atPath: video.path))

        let program = try m.resolveDirectory(explicitDirectory: nil, categoryID: CategoryClassifier.programsID,
                                             categories: categories, settings: general)
        #expect(program.path == dir.path("apps").path)

        let explicit = try m.resolveDirectory(explicitDirectory: dir.path("x").path, categoryID: CategoryClassifier.videosID,
                                              categories: categories, settings: general)
        #expect(explicit.path == dir.path("x").path)
        #expect(throws: NexusError.self) {
            try m.resolveDirectory(explicitDirectory: "relative/dir", categoryID: nil, categories: categories, settings: general)
        }
        general.organizeByCategory = false
        let flat = try m.resolveDirectory(explicitDirectory: nil, categoryID: CategoryClassifier.videosID,
                                          categories: categories, settings: general)
        #expect(flat.path == dir.path("dl").path)
        #expect(m.defaultDirectoryPath(settings: GeneralSettings()) == AppPaths.defaultDownloadsDirectory.path)
    }

    @Test("File names honor conflict policies and in-progress partials")
    func fileNames() throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let m = DownloadLocationManager()
        _ = try dir.write("a.zip", Data())
        _ = try dir.write("b.zip.nexuspart", Data())
        #expect(try m.resolveFileURL(directory: dir.url, fileName: "a.zip", policy: .rename).lastPathComponent == "a (1).zip")
        #expect(try m.resolveFileURL(directory: dir.url, fileName: "b.zip", policy: .rename).lastPathComponent == "b (1).zip")
        #expect(try m.resolveFileURL(directory: dir.url, fileName: "c.zip", policy: .rename,
                                     reservedNames: ["c.zip"]).lastPathComponent == "c (1).zip")
        #expect(try m.resolveFileURL(directory: dir.url, fileName: "a.zip", policy: .overwrite).lastPathComponent == "a.zip")
        #expect(throws: NexusError.fileExists(dir.path("a.zip").path)) {
            try m.resolveFileURL(directory: dir.url, fileName: "a.zip", policy: .fail)
        }
        #expect(try m.resolveFileURL(directory: dir.url, fileName: "../../etc/passwd", policy: .rename).lastPathComponent == "passwd")
    }

    @Test("Free-space check")
    func diskSpace() throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let tiny = DownloadLocationManager(capacityProvider: { _ in 1000 })
        #expect(throws: NexusError.insufficientDiskSpace(required: 2000, available: 1000)) {
            try tiny.ensureFreeSpace(2000, at: dir.url)
        }
        #expect(throws: NexusError.insufficientDiskSpace(required: 1100, available: 1000)) {
            try tiny.ensureFreeSpace(1000, at: dir.url, reserve: 100)
        }
        try tiny.ensureFreeSpace(999, at: dir.url)
        let unknown = DownloadLocationManager(capacityProvider: { _ in nil })
        try unknown.ensureFreeSpace(.max / 2, at: dir.url)

        let real = DownloadLocationManager()
        let available = try #require(try real.availableCapacity(at: dir.url.appendingPathComponent("not/yet/created")))
        #expect(available > 0)
        #expect(throws: NexusError.self) { try real.ensureFreeSpace(Int64.max / 4, at: dir.url) }
    }

    @Test("Partial naming, orphan cleanup and private temp directories")
    func temporaryFiles() throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let dest = dir.path("x.iso")
        let partial = TemporaryFileManager.partialURL(for: dest)
        #expect(TemporaryFileManager.isPartialFile(partial))
        #expect(TemporaryFileManager.destinationURL(forPartial: partial) == dest)
        #expect(TemporaryFileManager.destinationURL(forPartial: dest) == nil)

        let active = try dir.write("active.bin.nexuspart", Data())
        let orphan = try dir.write("orphan.bin.nexuspart", Data())
        let other = try dir.write("keep.txt", Data())
        let removed = TemporaryFileManager.removeOrphanedPartials(in: [dir.url], keeping: [active])
        #expect(removed.map(\.lastPathComponent) == ["orphan.bin.nexuspart"])
        #expect(FileManager.default.fileExists(atPath: active.path))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(TemporaryFileManager.removeOrphanedPartials(in: [dir.url], keeping: [], minimumAge: 3600).isEmpty)

        let temps = TemporaryFileManager(paths: AppPaths(root: dir.path("appdata")))
        let work = try temps.makePrivateDirectory(prefix: "hls")
        #expect(work.path.hasPrefix(dir.path("appdata/Temp").path))
        #expect(try posixPermissions(work) == 0o700)
        #expect(throws: NexusError.self) { try temps.removePrivateDirectory(dir.path("keep.txt")) }
        #expect(throws: NexusError.self) { try temps.removePrivateDirectory(dir.path("appdata/Temp")) }
        try temps.removePrivateDirectory(work)
        #expect(!FileManager.default.fileExists(atPath: work.path))
        _ = try temps.makePrivateDirectory()
        #expect(temps.purgeStaleTemporaryItems(olderThan: 0, now: Date().addingTimeInterval(10)).count == 1)
    }
}

@Suite("Partial file names fit the 255-byte limit (B36)")
struct PartialNameLengthTests {
    @Test func longNamesStillGetACreatablePartial() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nx-b36-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let longName = String(repeating: "🌟", count: 62) + "abc.mp4"   // 255 bytes
        #expect(longName.utf8.count == 255)
        let partial = TemporaryFileManager.partialURL(for: dir.appendingPathComponent(longName))
        #expect(partial.lastPathComponent.utf8.count <= 255)
        #expect(partial.pathExtension == "nexuspart")
        #expect(FileManager.default.createFile(atPath: partial.path, contents: Data("x".utf8)))
        let other = TemporaryFileManager.partialURL(for: dir.appendingPathComponent(String(repeating: "🌟", count: 62) + "abd.mp4"))
        #expect(other != partial, "different names stay distinct")
        #expect(TemporaryFileManager.partialURL(for: dir.appendingPathComponent("a.zip")).lastPathComponent == "a.zip.nexuspart")
    }
}
