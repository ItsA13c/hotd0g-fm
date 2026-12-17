//
//  FileSystem.swift
//  hotd0gFM
//
//  Single serial IO queue for every shim call. The hotd0g shim is not thread-safe
//  (it keeps singletons for the XPC connection and the inode map), so all ObjC
//  calls funnel through here.
//

import Foundation

final class FileSystem: @unchecked Sendable {
    static let shared = FileSystem()

    private let queue = DispatchQueue(label: "hotd0g.fm.io", qos: .userInitiated)
    private init() {}

    private func run<T>(_ block: @escaping () -> T) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            queue.async {
                continuation.resume(returning: block())
            }
        }
    }

    // MARK: - bridging helpers

    static func dict(_ value: Any?) -> [String: Any] {
        guard let raw = value as? [AnyHashable: Any] else { return [:] }
        var out: [String: Any] = [:]
        for (k, v) in raw {
            if let key = k as? String { out[key] = v } else { out[String(describing: k)] = v }
        }
        return out
    }

    static func string(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    static func bool(_ v: Any?) -> Bool {
        if let n = v as? NSNumber { return n.boolValue }
        if let b = v as? Bool { return b }
        return false
    }

    static func int(_ v: Any?) -> Int {
        if let n = v as? NSNumber { return n.intValue }
        if let i = v as? Int { return i }
        return 0
    }

    static func uint64(_ v: Any?) -> UInt64 {
        if let n = v as? NSNumber { return n.uint64Value }
        if let u = v as? UInt64 { return u }
        return 0
    }

    static func double(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        if let d = v as? Double { return d }
        return 0
    }

    /// Force the `/private/var` spelling. `NSString.standardizingPath` can canonicalize an
    /// existing `/private/var/...` path to `/var/...` (and back), so apply the rewrite both
    /// before and after standardization.
    private static func privateVarPrefix(_ path: String) -> String {
        if path == "/var" { return "/private/var" }
        if path.hasPrefix("/var/") { return "/private" + path }
        return path
    }

    static func normalize(_ path: String) -> String {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return p }
        p = privateVarPrefix(p)
        p = (p as NSString).standardizingPath
        p = privateVarPrefix(p)
        if p.isEmpty { p = "/" }
        return p
    }

    static func looksLikeUUID(_ value: String) -> Bool {
        guard value.count == 36 else { return false }
        let chars = Array(value)
        for (i, c) in chars.enumerated() {
            if i == 8 || i == 13 || i == 18 || i == 23 {
                if c != "-" { return false }
            } else if !c.isHexDigit {
                return false
            }
        }
        return true
    }

    static let containerParentRoots: Set<String> = [
        "/private/var/mobile/Containers/Data/Application",
        "/private/var/containers/Data/Application",
        "/private/var/mobile/Containers/Data/PluginKitPlugin",
        "/private/var/containers/Data/PluginKitPlugin",
        "/private/var/mobile/Containers/Shared/AppGroup",
        "/private/var/containers/Shared/AppGroup",
        "/private/var/containers/Bundle/Application",
        "/private/var/mobile/Containers/Bundle/Application"
    ]

    static func parent(of path: String) -> String {
        let p = normalize(path)
        if p == "/" { return "/" }
        let parent = (p as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    static func join(_ dir: String, _ name: String) -> String {
        let d = normalize(dir)
        if d == "/" { return "/" + name }
        return (d as NSString).appendingPathComponent(name)
    }

    static func errnoText(_ e: Int) -> String {
        switch e {
        case 1: return "Operation not permitted (errno 1)"
        case 2: return "No such file or directory (errno 2)"
        case 5: return "Input/output error (errno 5)"
        case 9: return "Bad file descriptor (errno 9)"
        case 13: return "Permission denied (errno 13)"
        case 17: return "File exists (errno 17)"
        case 20: return "Not a directory (errno 20)"
        case 21: return "Is a directory (errno 21)"
        case 22: return "Invalid argument (errno 22)"
        case 28: return "No space left on device (errno 28)"
        case 30: return "Read-only file system (errno 30)"
        default: return "errno \(e)"
        }
    }

    // MARK: - connection / identity

    func connect() async -> OpResult {
        await run {
            let r = Self.dict(hd_connect())
            if Self.bool(r["ok"]) {
                let control = Self.string(r["control"])
                return OpResult.success(control.isEmpty ? "connected" : "connected (\(control))")
            }
            let err = Self.string(r["error"])
            return OpResult.failure(err.isEmpty ? "could not connect to VoiceShortcuts.xpc" : err)
        }
    }

    func identity() async -> [String: String] {
        await run {
            let r = Self.dict(hd_identity())
            var out: [String: String] = [:]
            for (k, v) in r {
                if let s = v as? String { out[k] = s }
                else if let n = v as? NSNumber { out[k] = n.stringValue }
            }
            return out
        }
    }

    // MARK: - grant

    /// Must be called on the IO queue.
    private func ensureAccessLocked(_ rawPath: String) -> GrantInfo {
        let p = Self.normalize(rawPath)
        let before = Self.dict(hd_status(p))
        let alreadyReadable = Self.bool(before["listable"]) ||
            (Self.bool(before["readable"]) && !Self.bool(before["isDir"]))
        if alreadyReadable {
            return GrantInfo(
                ok: true,
                route: "direct",
                resolvedPath: p,
                tokenClass: "direct",
                tokenBytes: 0,
                writable: Self.bool(before["writable"]),
                message: "already accessible"
            )
        }

        let media = "/private/var/mobile/Media"
        let containers = "/private/var/mobile/Containers"

        var info = GrantInfo()
        if p == media || p.hasPrefix(media + "/") || p.hasPrefix(containers + "/") {
            info.route = "PhotosFileProvider"
            let r = Self.dict(hd_photos_grant(p))
            info.resolvedPath = Self.string(r["standardizedResolvedPath"])
            info.tokenClass = Self.string(r["tokenClass"])
            info.tokenBytes = Self.int(r["tokenBytes"])
            let err = Self.string(r["error"])
            let state = Self.string(r["state"])
            info.message = !err.isEmpty ? err : state
            info.ok = Self.bool(r["ok"])
        } else if p.hasPrefix("/private/var/") || p == "/private" {
            info.route = "LocalStorage fid="
            let r = Self.dict(hd_fid_grant(p))
            info.resolvedPath = Self.string(r["resolved"])
            info.tokenClass = Self.string(r["tokenClass"])
            info.tokenBytes = Self.int(r["tokenBytes"])
            let detail = Self.string(r["detail"])
            let stage = Self.string(r["stage"])
            info.message = !detail.isEmpty ? detail : stage
            info.ok = Self.bool(r["ok"])
            if info.ok && info.tokenClass == "none" {
                info.tokenClass = "fid"
            }
        } else {
            info.route = "direct"
            info.resolvedPath = p
            info.message = "path is outside the grantable /private/var tree"
            info.ok = false
        }

        let after = Self.dict(hd_status(p))
        let readable = Self.bool(after["listable"]) ||
            (Self.bool(after["readable"]) && !Self.bool(after["isDir"]))
        info.writable = Self.bool(after["writable"])
        if readable { info.ok = true }
        if info.resolvedPath.isEmpty { info.resolvedPath = p }
        if !info.ok && info.message.isEmpty {
            let e = Self.int(after["errnoValue"])
            info.message = e != 0 ? Self.errnoText(e) : "access not granted"
        }
        return info
    }

    // MARK: - directory listing

    func loadDirectory(path: String) async -> DirectoryResult {
        await run {
            let p = Self.normalize(path)
            let grant = self.ensureAccessLocked(p)
            let raw = Self.dict(hd_list(p))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                let msg = "Could not list \(p) — " + Self.errnoText(e) +
                    (grant.message.isEmpty ? "" : " (\(grant.message))")
                return DirectoryResult(path: p, grant: grant, entries: [], error: msg)
            }
            let rawEntries = raw["entries"] as? [Any] ?? []
            var entries: [FileEntry] = rawEntries.compactMap { item in
                let d = Self.dict(item)
                let name = Self.string(d["name"])
                let path = Self.string(d["path"])
                if name.isEmpty || path.isEmpty { return nil }
                let mtimeRaw = Self.double(d["mtime"])
                return FileEntry(
                    name: name,
                    path: path,
                    isDir: Self.bool(d["isDir"]),
                    isLink: Self.bool(d["isLink"]),
                    linkTarget: Self.string(d["linkTarget"]),
                    linkIsDir: Self.bool(d["linkIsDir"]),
                    size: Self.uint64(d["size"]),
                    modeString: Self.string(d["modeString"]),
                    uid: UInt32(Self.uint64(d["uid"])),
                    gid: UInt32(Self.uint64(d["gid"])),
                    mtime: Date(timeIntervalSince1970: mtimeRaw),
                    readable: Self.bool(d["readable"]),
                    writable: Self.bool(d["writable"])
                )
            }
            let candidates = entries.filter { entry in
                Self.looksLikeUUID(entry.name) &&
                Self.containerParentRoots.contains(Self.parent(of: entry.path))
            }.map { $0.path }
            if !candidates.isEmpty {
                let rawLabels = Self.dict(hd_app_labels(candidates))
                if !rawLabels.isEmpty {
                    var labels: [String: (label: String, identifier: String, icon: String)] = [:]
                    for path in candidates {
                        let d = Self.dict(rawLabels[path])
                        let label = Self.string(d["label"])
                        if label.isEmpty { continue }
                        labels[path] = (label,
                                        Self.string(d["identifier"]),
                                        Self.string(d["icon"]))
                    }
                    if !labels.isEmpty {
                        entries = entries.map { entry in
                            guard let info = labels[entry.path] else { return entry }
                            var copy = entry
                            copy.appLabel = info.label
                            copy.appIdentifier = info.identifier
                            copy.appIconPath = info.icon.isEmpty ? nil : info.icon
                            return copy
                        }
                    }
                }
            }
            return DirectoryResult(path: p, grant: grant, entries: entries, error: nil)
        }
    }

    // MARK: - reading

    func readFile(path: String, maxBytes: Int) async -> ReadResult {
        await run {
            let p = Self.normalize(path)
            let grant = self.ensureAccessLocked(p)
            let raw = Self.dict(hd_read(p, 0, UInt64(maxBytes)))
            let size = Self.uint64(raw["size"])
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                return ReadResult(data: Data(), size: size, truncated: false, grant: grant,
                                  error: "Could not read file — " + Self.errnoText(e))
            }
            let data = (raw["data"] as? Data) ?? Data()
            let truncated = UInt64(data.count) < size
            return ReadResult(data: data, size: size, truncated: truncated, grant: grant, error: nil)
        }
    }

    func readChunk(path: String, offset: UInt64, length: UInt64) async -> ReadResult {
        await run {
            let p = Self.normalize(path)
            let grant = self.ensureAccessLocked(p)
            let raw = Self.dict(hd_read(p, offset, length))
            let size = Self.uint64(raw["size"])
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                return ReadResult(data: Data(), size: size, truncated: false, grant: grant,
                                  error: "Could not read chunk — " + Self.errnoText(e))
            }
            let data = (raw["data"] as? Data) ?? Data()
            return ReadResult(data: data, size: size, truncated: offset + UInt64(data.count) < size,
                              grant: grant, error: nil)
        }
    }

    // MARK: - mutations

    func write(path: String, data: Data) async -> OpResult {
        await run {
            let p = Self.normalize(path)
            let dir = Self.parent(of: p)
            let g = self.ensureAccessLocked(dir)
            if !g.ok {
                return OpResult.failure(g.message.isEmpty ? "no access to parent folder" : g.message)
            }
            let raw = Self.dict(hd_write_data(p, data))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                let err = Self.string(raw["error"])
                return OpResult.failure(err.isEmpty ? Self.errnoText(e) : "\(err) (\(e))")
            }
            return OpResult.success("Saved \(data.count) bytes")
        }
    }

    func createFile(path: String) async -> OpResult {
        await run {
            let p = Self.normalize(path)
            let g = self.ensureAccessLocked(Self.parent(of: p))
            if !g.ok {
                return OpResult.failure(g.message.isEmpty ? "no access to parent folder" : g.message)
            }
            let raw = Self.dict(hd_create_file(p))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                return OpResult.failure(Self.errnoText(e))
            }
            return OpResult.success()
        }
    }

    func mkdir(path: String) async -> OpResult {
        await run {
            let p = Self.normalize(path)
            let g = self.ensureAccessLocked(Self.parent(of: p))
            if !g.ok {
                return OpResult.failure(g.message.isEmpty ? "no access to parent folder" : g.message)
            }
            let raw = Self.dict(hd_mkdir_all(p))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                return OpResult.failure(Self.errnoText(e))
            }
            return OpResult.success()
        }
    }

    func delete(path: String) async -> OpResult {
        await run {
            let p = Self.normalize(path)
            let g = self.ensureAccessLocked(Self.parent(of: p))
            if !g.ok {
                return OpResult.failure(g.message.isEmpty ? "no access to parent folder" : g.message)
            }
            let raw = Self.dict(hd_delete_path(p, true))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                let err = Self.string(raw["error"])
                return OpResult.failure(err.isEmpty ? Self.errnoText(e) : err)
            }
            return OpResult.success()
        }
    }

    func rename(from src: String, to dst: String) async -> OpResult {
        await run {
            let s = Self.normalize(src)
            let d = Self.normalize(dst)
            let g1 = self.ensureAccessLocked(Self.parent(of: s))
            let g2 = self.ensureAccessLocked(Self.parent(of: d))
            if !g1.ok { return OpResult.failure(g1.message.isEmpty ? "no access to source" : g1.message) }
            if !g2.ok { return OpResult.failure(g2.message.isEmpty ? "no access to destination" : g2.message) }
            let raw = Self.dict(hd_rename_path(s, d))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                return OpResult.failure(Self.errnoText(e))
            }
            return OpResult.success()
        }
    }

    func copy(from src: String, to dst: String) async -> OpResult {
        await run {
            let s = Self.normalize(src)
            let d = Self.normalize(dst)
            let g1 = self.ensureAccessLocked(Self.parent(of: s))
            let g2 = self.ensureAccessLocked(Self.parent(of: d))
            if !g1.ok { return OpResult.failure(g1.message.isEmpty ? "no access to source" : g1.message) }
            if !g2.ok { return OpResult.failure(g2.message.isEmpty ? "no access to destination" : g2.message) }
            let raw = Self.dict(hd_copy_path(s, d, true))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                return OpResult.failure(Self.errnoText(e))
            }
            return OpResult.success()
        }
    }

    func move(from src: String, to dst: String) async -> OpResult {
        await run {
            let s = Self.normalize(src)
            let d = Self.normalize(dst)
            let g1 = self.ensureAccessLocked(Self.parent(of: s))
            let g2 = self.ensureAccessLocked(Self.parent(of: d))
            if !g1.ok { return OpResult.failure(g1.message.isEmpty ? "no access to source" : g1.message) }
            if !g2.ok { return OpResult.failure(g2.message.isEmpty ? "no access to destination" : g2.message) }
            let raw = Self.dict(hd_move_path(s, d))
            if !Self.bool(raw["ok"]) {
                let e = Self.int(raw["errnoValue"])
                return OpResult.failure(Self.errnoText(e))
            }
            return OpResult.success()
        }
    }

    // MARK: - export (copy to app tmp for share sheet)

    func exportToTemp(path: String) async -> (URL?, String?) {
        await run {
            let p = Self.normalize(path)
            let g = self.ensureAccessLocked(p)
            if !g.ok {
                return (nil, g.message.isEmpty ? "no access" : g.message)
            }
            let name = (p as NSString).lastPathComponent
            let tmpRoot = NSTemporaryDirectory() + "hotd0g-export"
            let fm = FileManager.default
            do {
                try fm.createDirectory(atPath: tmpRoot, withIntermediateDirectories: true)
                let dst = (tmpRoot as NSString).appendingPathComponent(name)
                if fm.fileExists(atPath: dst) { try fm.removeItem(atPath: dst) }
                let raw = Self.dict(hd_copy_path(p, dst, true))
                if !Self.bool(raw["ok"]) {
                    let e = Self.int(raw["errnoValue"])
                    return (nil, Self.errnoText(e))
                }
                return (URL(fileURLWithPath: dst), nil)
            } catch {
                return (nil, error.localizedDescription)
            }
        }
    }
}
