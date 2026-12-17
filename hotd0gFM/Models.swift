//
//  Models.swift
//  hotd0gFM
//

import Foundation

struct GrantInfo: Equatable {
    var ok: Bool = false
    var route: String = ""
    var resolvedPath: String = ""
    var tokenClass: String = "none"
    var tokenBytes: Int = 0
    var writable: Bool = false
    var message: String = ""

    static let none = GrantInfo()
}

struct FileEntry: Identifiable, Hashable {
    let name: String
    let path: String
    let isDir: Bool
    let isLink: Bool
    let linkTarget: String
    let linkIsDir: Bool
    let size: UInt64
    let modeString: String
    let uid: UInt32
    let gid: UInt32
    let mtime: Date
    let readable: Bool
    let writable: Bool

    // Optional app-container identity resolved for UUID entries under known
    // container roots (e.g. .../Containers/Data/Application/<UUID>).
    var appLabel: String? = nil
    var appIdentifier: String? = nil
    var appIconPath: String? = nil

    var id: String { path }

    var displayTitle: String {
        if let appLabel, !appLabel.isEmpty { return appLabel }
        return name
    }

    var sortName: String { displayTitle }

    var isNavigableDirectory: Bool { isDir || (isLink && linkIsDir) }

    var kind: String {
        if isLink { return linkIsDir ? "Symlink → folder" : "Symlink" }
        if isDir { return "Folder" }
        let ext = (name as NSString).pathExtension.lowercased()
        return ext.isEmpty ? "File" : "\(ext.uppercased()) file"
    }

    var iconName: String {
        if isLink { return "arrow.triangle.turn.up.right.diamond" }
        if isDir { return "folder.fill" }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif":
            return "photo"
        case "mp4", "mov", "m4v", "mkv", "avi", "webm":
            return "film"
        case "mp3", "m4a", "wav", "flac", "aac", "caf", "aiff":
            return "music.note"
        case "plist", "json", "xml", "strings":
            return "doc.text"
        case "db", "sqlite", "sqlite3", "db-wal", "db-shm":
            return "cylinder.split.1x2"
        case "zip", "tar", "gz", "7z", "xz", "bz2", "dmg", "ipa":
            return "archivebox"
        case "swift", "m", "mm", "h", "c", "cpp", "hpp", "py", "js", "ts", "sh", "rb", "go", "rs":
            return "chevron.left.forwardslash.chevron.right"
        case "txt", "md", "log", "conf", "cfg", "ini":
            return "doc.plaintext"
        case "dylib", "framework", "a", "o":
            return "shippingbox"
        case "app":
            return "app"
        case "ttf", "otf", "ttc":
            return "textformat"
        case "car":
            return "paintpalette"
        default:
            return "doc"
        }
    }

    var sizeText: String {
        if isDir { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var mtimeText: String {
        FileEntry.dateFormatter.string(from: mtime)
    }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}

struct DirectoryResult {
    let path: String
    let grant: GrantInfo
    let entries: [FileEntry]
    let error: String?
}

struct ReadResult {
    let data: Data
    let size: UInt64
    let truncated: Bool
    let grant: GrantInfo
    let error: String?
}

struct OpResult {
    let ok: Bool
    let message: String

    static func success(_ message: String = "") -> OpResult { OpResult(ok: true, message: message) }
    static func failure(_ message: String) -> OpResult { OpResult(ok: false, message: message) }
}

enum SortOption: String, CaseIterable, Identifiable {
    case name = "Name"
    case size = "Size"
    case date = "Date"
    var id: String { rawValue }
}
