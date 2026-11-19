import Foundation

/// Built-in categories and extension-based classification.
public enum CategoryClassifier {
    public static let programsID: Int64 = 1
    public static let videosID: Int64 = 2
    public static let musicID: Int64 = 3
    public static let documentsID: Int64 = 4
    public static let archivesID: Int64 = 5
    public static let othersID: Int64 = 6

    /// Seed data inserted by the first migration.
    public static let builtIn: [DownloadCategory] = [
        DownloadCategory(id: programsID, name: "Programs", symbolName: "app.badge",
                         fileExtensions: ["dmg", "pkg", "app", "exe", "msi", "apk", "deb", "rpm", "appimage", "jar", "bin", "sh", "mpkg"],
                         isBuiltIn: true, sortOrder: 0),
        DownloadCategory(id: videosID, name: "Videos", symbolName: "film",
                         fileExtensions: ["mp4", "m4v", "mkv", "avi", "mov", "wmv", "flv", "webm", "mpeg", "mpg", "3gp", "ts", "m2ts", "ogv"],
                         isBuiltIn: true, sortOrder: 1),
        DownloadCategory(id: musicID, name: "Music", symbolName: "music.note",
                         fileExtensions: ["mp3", "m4a", "aac", "flac", "wav", "ogg", "oga", "opus", "wma", "aiff", "alac"],
                         isBuiltIn: true, sortOrder: 2),
        DownloadCategory(id: documentsID, name: "Documents", symbolName: "doc.text",
                         fileExtensions: ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "rtf", "odt", "ods", "odp", "epub", "mobi", "csv", "md", "pages", "numbers", "key"],
                         isBuiltIn: true, sortOrder: 3),
        DownloadCategory(id: archivesID, name: "Archives", symbolName: "archivebox",
                         fileExtensions: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "iso", "lz", "lzma", "cab"],
                         isBuiltIn: true, sortOrder: 4),
        DownloadCategory(id: othersID, name: "Others", symbolName: "folder",
                         fileExtensions: [], isBuiltIn: true, sortOrder: 5),
    ]

    /// Returns the category ID for a file name using the given categories (falls back to Others).
    public static func classify(fileName: String, categories: [DownloadCategory] = builtIn) -> Int64 {
        let lower = fileName.lowercased()
        var ext = (lower as NSString).pathExtension
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tar.xz") || lower.hasSuffix(".tar.bz2") { ext = "tar" }
        guard !ext.isEmpty else { return othersID }
        for c in categories.sorted(by: { $0.sortOrder < $1.sortOrder }) where c.fileExtensions.contains(ext) {
            return c.id
        }
        return othersID
    }

    /// Classifies by MIME type when the extension is unknown.
    public static func classify(mimeType: String?) -> Int64? {
        guard let m = mimeType?.lowercased() else { return nil }
        if m.hasPrefix("video/") || m.contains("mpegurl") || m.contains("dash+xml") { return videosID }
        if m.hasPrefix("audio/") { return musicID }
        if m == "application/pdf" || m.hasPrefix("text/") || m.contains("document") || m.contains("msword") { return documentsID }
        if m.contains("zip") || m.contains("compressed") || m.contains("tar") || m.contains("gzip") { return archivesID }
        if m.contains("diskimage") || m.contains("installer") || m.contains("executable") { return programsID }
        return nil
    }
}
