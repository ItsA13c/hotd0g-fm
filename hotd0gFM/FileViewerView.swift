//
//  FileViewerView.swift
//  hotd0gFM
//

import Foundation
import SwiftUI
import UIKit

struct FileViewerView: View {
    let entry: FileEntry
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable {
        case content = "Content"
        case plist = "Plist"
        case hex = "Hex"
        case info = "Info"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .content
    @State private var data = Data()
    @State private var text = ""
    @State private var hexText = ""
    @State private var image: UIImage?
    @State private var isText = false
    @State private var isImage = false
    @State private var fullSize: UInt64 = 0
    @State private var truncated = false
    @State private var grant: GrantInfo = .none
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var dirty = false
    @State private var alertText: String?
    @State private var exportURL: URL?
    @State private var showShare = false
    @State private var plistRoot: PlistValue?
    @State private var plistFormat: PropertyListSerialization.PropertyListFormat?
    @State private var showPlistEditor = false

    private let maxBytes = 4_000_000
    private let hexLimit = 65_536

    private var availableModes: [Mode] {
        Mode.allCases.filter { m in
            if m == .plist { return plistRoot != nil }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mode", selection: $mode) {
                ForEach(availableModes) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            if isLoading {
                Spacer()
                ProgressView("Reading…")
                Spacer()
            } else if let errorText {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(errorText)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
                Spacer()
            } else {
                content
            }
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .task { await load() }
        .sheet(isPresented: $showShare) {
            if let url = exportURL {
                ShareSheet(items: [url])
            }
        }
        .fullScreenCover(isPresented: $showPlistEditor) {
            if let root = plistRoot, let format = plistFormat {
                PlistEditorView(filePath: entry.path, root: root, format: format) { saved in
                    handlePlistSaved(saved)
                }
            }
        }
        .alert("hotd0g FM", isPresented: Binding(
            get: { alertText != nil },
            set: { if !$0 { alertText = nil } }
        )) {
            Button("OK", role: .cancel) { alertText = nil }
        } message: {
            Text(alertText ?? "")
        }
    }

    // MARK: - content

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .content:
            if isImage, let img = image {
                VStack(spacing: 8) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: UIScreen.main.bounds.width)
                    }
                    if truncated {
                        Text("Preview truncated — full size \(ByteCountFormatter.string(fromByteCount: Int64(fullSize), countStyle: .file))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                    }
                }
            } else if isText {
                VStack(spacing: 0) {
                    TextEditor(text: $text)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .onChange(of: text) { _ in if !isLoading { dirty = true } }
                    if truncated {
                        Text("Showing first \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: Int64(fullSize), countStyle: .file)) — editing disabled")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        Image(systemName: "doc")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(plistRoot != nil ? "Binary property list" : "Binary file")
                            .font(.headline)
                        Text("\(ByteCountFormatter.string(fromByteCount: Int64(fullSize), countStyle: .file)) — " + (plistRoot != nil ? "switch to Plist, Hex or Info." : "switch to Hex or Info."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }
        case .plist:
            plistSummary
        case .hex:
            ScrollView([.horizontal, .vertical]) {
                Text(hexText)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
            }
        case .info:
            List {
                Section("File") {
                    kv("Path", entry.path)
                    kv("Size", ByteCountFormatter.string(fromByteCount: Int64(fullSize), countStyle: .file))
                    kv("Type", plistRoot != nil ? PlistCodec.formatName(plistFormat ?? .binary) : (isText ? "UTF-8 text" : (isImage ? "Image" : "Binary")))
                    kv("Loaded", ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                    kv("Truncated", truncated ? "Yes" : "No")
                }
                Section("Sandbox extension") {
                    kv("Route", grant.route.isEmpty ? "—" : grant.route)
                    kv("Resolved", grant.resolvedPath.isEmpty ? "—" : grant.resolvedPath)
                    kv("Token class", grant.tokenClass)
                    kv("Token bytes", String(grant.tokenBytes))
                    kv("Writable", grant.writable ? "Yes" : "No")
                    if !grant.message.isEmpty {
                        kv("Detail", grant.message)
                    }
                }
            }
        }
    }

    private var plistSummary: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("Property List")
                    .font(.headline)
                if let root = plistRoot, let format = plistFormat {
                    Text(PlistCodec.formatName(format))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(PlistCodec.summary(root))
                        .font(.subheadline)
                    Button {
                        openPlistEditor()
                    } label: {
                        Label("Open Plist Editor", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderedProminent)
                }
                Text("View and edit keys, booleans, strings and numbers. Changes are saved back in the original plist format.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.top, 40)
        }
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(key).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    // MARK: - toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if mode == .content && isText && !truncated {
                Button("Save") { save() }
                    .disabled(!dirty)
            }
            Menu {
                Button {
                    UIPasteboard.general.string = entry.path
                    alertText = "Path copied to clipboard"
                } label: {
                    Label("Copy Path", systemImage: "doc.on.doc")
                }
                if plistRoot != nil {
                    Button {
                        openPlistEditor()
                    } label: {
                        Label("Edit Plist…", systemImage: "square.and.pencil")
                    }
                }
                Button {
                    Task { await exportForShare() }
                } label: {
                    Label("Share / Export…", systemImage: "square.and.arrow.up")
                }
                Button {
                    Task { await reload() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: - load

    private func load() async {
        isLoading = true
        errorText = nil
        let result = await FileSystem.shared.readFile(path: entry.path, maxBytes: maxBytes)
        grant = result.grant
        if let err = result.error {
            errorText = err
            isLoading = false
            return
        }
        data = result.data
        fullSize = result.size
        truncated = result.truncated

        if let parsed = PlistCodec.parse(data) {
            plistRoot = parsed.root
            plistFormat = parsed.format
        } else {
            plistRoot = nil
            plistFormat = nil
        }

        if let str = String(data: data, encoding: .utf8), !data.contains(0) {
            isText = true
            isImage = false
            text = str
        } else if let img = UIImage(data: data), !data.isEmpty {
            isText = false
            isImage = true
            image = img
        } else {
            isText = false
            isImage = false
        }
        hexText = makeHex(data)
        if plistRoot != nil && !isText && mode == .content {
            mode = .plist
        }
        dirty = false
        isLoading = false
    }

    private func reload() async {
        mode = .content
        await load()
    }

    private func openPlistEditor() {
        if let parsed = PlistCodec.parse(data) {
            plistRoot = parsed.root
            plistFormat = parsed.format
            showPlistEditor = true
        } else {
            alertText = "Could not parse this file as a property list."
        }
    }

    private func handlePlistSaved(_ payload: Data) {
        data = payload
        fullSize = UInt64(payload.count)
        truncated = false
        hexText = makeHex(payload)
        if let str = String(data: payload, encoding: .utf8), !payload.contains(0) {
            isText = true
            isImage = false
            text = str
        } else {
            isText = false
            isImage = false
        }
        if let parsed = PlistCodec.parse(payload) {
            plistRoot = parsed.root
            plistFormat = parsed.format
        }
        dirty = false
    }

    private func makeHex(_ raw: Data) -> String {
        let limited = raw.prefix(hexLimit)
        if limited.isEmpty { return "(empty file)" }
        var out = ""
        out.reserveCapacity(limited.count * 4)
        let bytes = [UInt8](limited)
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + 16, bytes.count)
            let chunk = bytes[offset..<end]
            let hex = chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
            let padded = hex.padding(toLength: 16 * 3 - 1, withPad: " ", startingAt: 0)
            let ascii = chunk.map { b -> String in
                if b >= 0x20 && b < 0x7f { return String(UnicodeScalar(b)) }
                return "."
            }.joined()
            out += String(format: "%08x  ", offset) + padded + "  |" + ascii + "|\n"
            offset = end
        }
        if raw.count > hexLimit {
            out += "\n… truncated at \(hexLimit) bytes of \(raw.count) — use Hex of the full file on device to inspect further\n"
        }
        return out
    }

    // MARK: - actions

    private func save() {
        guard let encoded = text.data(using: .utf8) else {
            alertText = "Could not encode text as UTF-8"
            return
        }
        let payload = encoded
        Task {
            let result = await FileSystem.shared.write(path: entry.path, data: payload)
            if result.ok {
                dirty = false
                data = payload
                fullSize = UInt64(payload.count)
                hexText = makeHex(payload)
                alertText = "Saved \(payload.count) bytes"
            } else {
                alertText = "Save failed: \(result.message)"
            }
        }
    }

    private func exportForShare() async {
        let result = await FileSystem.shared.exportToTemp(path: entry.path)
        if let url = result.0 {
            exportURL = url
            showShare = true
        } else {
            alertText = "Export failed: \(result.1 ?? "unknown error")"
        }
    }
}
