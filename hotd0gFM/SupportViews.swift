//
//  SupportViews.swift
//  hotd0gFM
//

import SwiftUI
import UIKit

// MARK: - live shim log

final class LogStore: ObservableObject {
    static let shared = LogStore()
    @Published var lines: [String] = []
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        hd_set_logger { [weak self] line in
            let text = line ?? ""
            DispatchQueue.main.async {
                guard let self else { return }
                self.lines.append(text)
                if self.lines.count > 600 {
                    self.lines.removeFirst(self.lines.count - 600)
                }
            }
        }
    }

    func clear() { lines.removeAll() }
}

struct LogView: View {
    @ObservedObject private var log = LogStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(log.lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(8)
            }
            .onChange(of: log.lines.count) { _ in
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .navigationTitle("Exploit Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Clear") { log.clear() }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }
}

// MARK: - share sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - app icon cache

final class IconCache: @unchecked Sendable {
    static let shared = IconCache()
    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "hotd0g.fm.icon-cache", qos: .utility)

    private init() {
        cache.countLimit = 400
    }

    func cached(_ bundleID: String) -> UIImage? {
        cache.object(forKey: bundleID as NSString)
    }

    func image(for bundleID: String, scale: Double) async -> UIImage? {
        if let hit = cached(bundleID) { return hit }
        return await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            queue.async {
                if let hit = self.cached(bundleID) {
                    continuation.resume(returning: hit)
                    return
                }
                var loaded: UIImage? = nil
                if let data = hd_app_icon_png(bundleID, scale) {
                    loaded = UIImage(data: data)
                }
                if let loaded {
                    self.cache.setObject(loaded, forKey: bundleID as NSString)
                }
                continuation.resume(returning: loaded)
            }
        }
    }
}

struct AppIconView: View {
    let bundleID: String
    let label: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                InitialsTile(label: label)
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .task(id: bundleID) {
            if let hit = IconCache.shared.cached(bundleID) {
                image = hit
                return
            }
            let scale = Double(UIScreen.main.scale)
            image = await IconCache.shared.image(for: bundleID, scale: scale)
        }
    }
}

struct InitialsTile: View {
    let label: String

    private var initials: String {
        let words = label.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }).prefix(2)
        if words.isEmpty { return "?" }
        let letters = words.compactMap { $0.first }.map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    private var paletteIndex: Int {
        var hash: UInt64 = 5381
        for b in label.utf8 { hash = ((hash << 5) &+ hash) &+ UInt64(b) }
        return Int(hash % UInt64(Self.palettes.count))
    }

    private static let palettes: [[Color]] = [
        [Color(red: 0.18, green: 0.46, blue: 0.96), Color(red: 0.10, green: 0.29, blue: 0.72)],
        [Color(red: 0.93, green: 0.38, blue: 0.30), Color(red: 0.68, green: 0.19, blue: 0.22)],
        [Color(red: 0.20, green: 0.68, blue: 0.45), Color(red: 0.10, green: 0.44, blue: 0.32)],
        [Color(red: 0.61, green: 0.34, blue: 0.87), Color(red: 0.40, green: 0.18, blue: 0.65)],
        [Color(red: 0.95, green: 0.62, blue: 0.18), Color(red: 0.74, green: 0.38, blue: 0.06)],
        [Color(red: 0.18, green: 0.66, blue: 0.74), Color(red: 0.08, green: 0.42, blue: 0.52)]
    ]

    var body: some View {
        ZStack {
            LinearGradient(colors: Self.palettes[paletteIndex], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(initials)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(2)
        }
    }
}

// MARK: - list row

struct EntryRow: View {
    let entry: FileEntry
    let selected: Bool?

    var body: some View {
        HStack(spacing: 12) {
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            if let bid = entry.appIdentifier, !bid.isEmpty {
                AppIconView(bundleID: bid, label: entry.displayTitle)
            } else {
                Image(systemName: entry.iconName)
                    .frame(width: 24)
                    .foregroundStyle(entry.isNavigableDirectory ? Color.accentColor : Color.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    if let ident = entry.appIdentifier, !ident.isEmpty {
                        Text(ident)
                    } else {
                        Text(entry.kind)
                    }
                    if entry.isLink && !entry.linkTarget.isEmpty {
                        Text("→ \(entry.linkTarget)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if !entry.isDir {
                        Text(entry.sizeText)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if entry.isLink {
                Image(systemName: "link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !entry.writable && !entry.isDir {
                Image(systemName: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - entry info

struct EntryInfoView: View {
    let entry: FileEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("General") {
                infoRow("Name", entry.displayTitle)
                if entry.appLabel != nil && entry.appLabel != entry.name {
                    infoRow("Container ID", entry.name)
                }
                if let ident = entry.appIdentifier, !ident.isEmpty {
                    infoRow("Bundle ID", ident)
                }
                infoRow("Path", entry.path)
                infoRow("Kind", entry.kind)
                if entry.isLink {
                    infoRow("Link target", entry.linkTarget)
                }
                infoRow("Size", entry.isDir ? "—" : entry.sizeText)
                infoRow("Modified", entry.mtimeText)
            }
            Section("Permissions") {
                infoRow("Mode", entry.modeString)
                infoRow("UID", String(entry.uid))
                infoRow("GID", String(entry.gid))
                infoRow("Readable", entry.readable ? "Yes" : "No")
                infoRow("Writable", entry.writable ? "Yes" : "No")
            }
        }
        .navigationTitle("Info")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func infoRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(key).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
