//
//  DirectoryPickerView.swift
//  hotd0gFM
//

import SwiftUI

struct DirectoryPickerView: View {
    let title: String
    let startPath: String
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentPath: String = ""
    @State private var entries: [FileEntry] = []
    @State private var grant: GrantInfo = .none
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(currentPath.isEmpty ? "…" : currentPath)
                        .font(.caption)
                        .textSelection(.enabled)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
                if isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Resolving sandbox extension…")
                            .foregroundStyle(.secondary)
                    }
                }
                if let errorText {
                    Label {
                        Text(errorText).font(.footnote)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(.secondary)
                }
                Section("Folders") {
                    ForEach(entries) { entry in
                        Button {
                            Task { await load(entry.path) }
                        } label: {
                            EntryRow(entry: entry, selected: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button("Up") { goUp() }
                        .disabled(currentPath.isEmpty || currentPath == "/")
                    Button("Choose") {
                        onPick(currentPath)
                        dismiss()
                    }
                    .disabled(currentPath.isEmpty)
                }
            }
            .task {
                if currentPath.isEmpty {
                    await load(FileSystem.normalize(startPath))
                }
            }
        }
    }

    private func load(_ path: String) async {
        let p = FileSystem.normalize(path)
        currentPath = p
        isLoading = true
        errorText = nil
        let result = await FileSystem.shared.loadDirectory(path: p)
        grant = result.grant
        if let err = result.error {
            errorText = err
            entries = []
        } else {
            entries = result.entries
                .filter { $0.isNavigableDirectory }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        isLoading = false
    }

    private func goUp() {
        let parent = FileSystem.parent(of: currentPath)
        if parent == currentPath { return }
        Task { await load(parent) }
    }
}
