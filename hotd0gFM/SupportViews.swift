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
            Image(systemName: entry.iconName)
                .frame(width: 24)
                .foregroundStyle(entry.isNavigableDirectory ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(entry.kind)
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
                infoRow("Name", entry.name)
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
