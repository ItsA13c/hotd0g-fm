//
//  BrowserView.swift
//  hotd0gFM
//

import Foundation
import SwiftUI

@MainActor
final class BrowserViewModel: ObservableObject {
    let path: String

    @Published var entries: [FileEntry] = []
    @Published var grant: GrantInfo = .none
    @Published var isLoading = false
    @Published var loadError: String?
    @Published var searchText = ""
    @Published var showHidden = true
    @Published var sort: SortOption = .name
    @Published var ascending = true

    init(path: String) {
        self.path = FileSystem.normalize(path)
    }

    var visibleEntries: [FileEntry] {
        var list = entries
        if !showHidden {
            list = list.filter { !$0.name.hasPrefix(".") }
        }
        if !searchText.isEmpty {
            list = list.filter { $0.sortName.localizedCaseInsensitiveContains(searchText) }
        }
        list.sort { a, b in
            if a.isNavigableDirectory != b.isNavigableDirectory {
                return a.isNavigableDirectory && !b.isNavigableDirectory
            }
            var cmp: ComparisonResult
            switch sort {
            case .name:
                cmp = a.sortName.localizedStandardCompare(b.sortName)
            case .size:
                if a.size == b.size { cmp = .orderedSame }
                else { cmp = a.size < b.size ? .orderedAscending : .orderedDescending }
            case .date:
                if a.mtime == b.mtime { cmp = .orderedSame }
                else { cmp = a.mtime < b.mtime ? .orderedAscending : .orderedDescending }
            }
            if cmp == .orderedSame {
                cmp = a.sortName.localizedStandardCompare(b.sortName)
            }
            return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
        return list
    }

    func load() async {
        if isLoading { return }
        isLoading = true
        loadError = nil
        let result = await FileSystem.shared.loadDirectory(path: path)
        grant = result.grant
        entries = result.entries
        loadError = result.error
        isLoading = false
    }
}

struct PickerRequest: Identifiable {
    let id = UUID()
    let entries: [FileEntry]
    let move: Bool
}

struct BrowserView: View {
    let path: String
    @Binding var navPath: [String]
    @StateObject private var model: BrowserViewModel

    @State private var viewingEntry: FileEntry?
    @State private var infoEntry: FileEntry?
    @State private var renameEntry: FileEntry?
    @State private var renameText = ""
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var showGoTo = false
    @State private var goToText = ""
    @State private var picker: PickerRequest?
    @State private var selectMode = false
    @State private var selection = Set<String>()
    @State private var confirmDelete = false
    @State private var alertText: String?
    @State private var showLog = false

    init(path: String, navPath: Binding<[String]>) {
        let normalized = FileSystem.normalize(path)
        self.path = normalized
        self._navPath = navPath
        self._model = StateObject(wrappedValue: BrowserViewModel(path: normalized))
    }

    private var title: String {
        let last = (model.path as NSString).lastPathComponent
        return last.isEmpty ? "/" : last
    }

    var body: some View {
        List {
            if model.isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Resolving sandbox extension… (first Library access can take ~10 s)")
                        .foregroundStyle(.secondary)
                }
            }

            if let err = model.loadError {
                Label {
                    Text(err).font(.footnote)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .foregroundStyle(.secondary)
            }

            Section {
                ForEach(model.visibleEntries) { entry in
                    row(entry)
                }
            } header: {
                HStack {
                    Text("\(model.visibleEntries.count) items")
                    Spacer()
                    if model.grant.route != "" && model.grant.route != "direct" {
                        Text(model.grant.tokenClass == "none" ? model.grant.route : "\(model.grant.route) · \(model.grant.tokenClass)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } footer: {
                Text(model.path)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .listStyle(.plain)
        .searchable(text: $model.searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Filter")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .task { await model.load() }
        .refreshable { await model.load() }
        .sheet(item: $viewingEntry) { entry in
            NavigationStack { FileViewerView(entry: entry) }
        }
        .sheet(item: $infoEntry) { entry in
            NavigationStack { EntryInfoView(entry: entry) }
        }
        .sheet(item: $picker) { req in
            DirectoryPickerView(title: req.move ? "Move to…" : "Copy to…", startPath: model.path) { destination in
                performPicker(req, destination: destination)
            }
        }
        .sheet(isPresented: $showLog) {
            NavigationStack { LogView() }
        }
        .alert("New Folder", isPresented: $showNewFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Cancel", role: .cancel) { newFolderName = "" }
            Button("Create") { createFolder() }
        }
        .alert("New File", isPresented: $showNewFile) {
            TextField("File name", text: $newFileName)
            Button("Cancel", role: .cancel) { newFileName = "" }
            Button("Create") { createFile() }
        }
        .alert("Rename", isPresented: Binding(
            get: { renameEntry != nil },
            set: { if !$0 { renameEntry = nil } }
        )) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renameEntry = nil }
            Button("Rename") { performRename() }
        }
        .alert("Go to Path", isPresented: $showGoTo) {
            TextField("/private/var/mobile/...", text: $goToText)
            Button("Cancel", role: .cancel) {}
            Button("Go") { performGoTo() }
        }
        .confirmationDialog("Delete \(selection.count) item(s)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleteSelection() }
            Button("Cancel", role: .cancel) {}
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

    // MARK: - toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Button {
                goUp()
            } label: {
                Image(systemName: "arrow.up")
            }
            .disabled(model.path == "/")
        }

        ToolbarItemGroup(placement: .navigationBarTrailing) {
            Button(selectMode ? "Done" : "Select") {
                selectMode.toggle()
                if !selectMode { selection.removeAll() }
            }

            Menu {
                Section("New") {
                    Button {
                        newFolderName = ""
                        showNewFolder = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                    Button {
                        newFileName = ""
                        showNewFile = true
                    } label: {
                        Label("New File", systemImage: "doc.badge.plus")
                    }
                }
                Section("View") {
                    Button {
                        model.showHidden.toggle()
                    } label: {
                        Label(model.showHidden ? "Hide Hidden Files" : "Show Hidden Files",
                              systemImage: model.showHidden ? "eye.slash" : "eye")
                    }
                    Picker("Sort By", selection: $model.sort) {
                        ForEach(SortOption.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    Button {
                        model.ascending.toggle()
                    } label: {
                        Label(model.ascending ? "Sort Descending" : "Sort Ascending",
                              systemImage: "arrow.up.arrow.down")
                    }
                    Button {
                        model.showHidden = true
                        model.searchText = ""
                    } label: {
                        Label("Clear Filters", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
                Section {
                    Button {
                        goToText = model.path
                        showGoTo = true
                    } label: {
                        Label("Go to Path…", systemImage: "arrow.right.circle")
                    }
                    Button {
                        showLog = true
                    } label: {
                        Label("Exploit Log", systemImage: "terminal")
                    }
                    Button {
                        Task { await model.load() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }

        if selectMode {
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    copySelection(move: false)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(selection.isEmpty)

                Button {
                    copySelection(move: true)
                } label: {
                    Label("Move", systemImage: "folder")
                }
                .disabled(selection.isEmpty)

                Spacer()

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(selection.isEmpty)
            }
        }
    }

    // MARK: - rows

    @ViewBuilder
    private func row(_ entry: FileEntry) -> some View {
        Button {
            if selectMode {
                if selection.contains(entry.path) {
                    selection.remove(entry.path)
                } else {
                    selection.insert(entry.path)
                }
            } else if entry.isNavigableDirectory {
                navPath.append(entry.path)
            } else {
                viewingEntry = entry
            }
        } label: {
            EntryRow(entry: entry, selected: selectMode ? selection.contains(entry.path) : nil)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !selectMode {
                Button {
                    if entry.isNavigableDirectory {
                        navPath.append(entry.path)
                    } else {
                        viewingEntry = entry
                    }
                } label: {
                    Label(entry.isNavigableDirectory ? "Open Folder" : "Open",
                          systemImage: entry.isNavigableDirectory ? "folder" : "eye")
                }
                Button {
                    infoEntry = entry
                } label: {
                    Label("Info", systemImage: "info.circle")
                }
                Button {
                    renameEntry = entry
                    renameText = entry.name
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button {
                    picker = PickerRequest(entries: [entry], move: false)
                } label: {
                    Label("Copy to…", systemImage: "doc.on.doc")
                }
                Button {
                    picker = PickerRequest(entries: [entry], move: true)
                } label: {
                    Label("Move to…", systemImage: "folder")
                }
                Button(role: .destructive) {
                    deleteSingle(entry)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                deleteSingle(entry)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button {
                renameEntry = entry
                renameText = entry.name
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .tint(.blue)
        }
    }

    // MARK: - actions

    private func goUp() {
        let parent = FileSystem.parent(of: model.path)
        if parent == model.path { return }
        if navPath.count >= 2 && navPath[navPath.count - 2] == parent {
            navPath.removeLast()
        } else {
            navPath.append(parent)
        }
    }

    private func run(_ label: String, _ operation: @escaping () async -> OpResult) {
        Task {
            let result = await operation()
            if !result.ok {
                alertText = "\(label) failed: \(result.message)"
            }
            await model.load()
        }
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        newFolderName = ""
        guard !name.isEmpty else { return }
        let dest = FileSystem.join(model.path, name)
        run("New folder") { await FileSystem.shared.mkdir(path: dest) }
    }

    private func createFile() {
        let name = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        newFileName = ""
        guard !name.isEmpty else { return }
        let dest = FileSystem.join(model.path, name)
        run("New file") { await FileSystem.shared.createFile(path: dest) }
    }

    private func performRename() {
        guard let entry = renameEntry else { return }
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renameEntry = nil
        guard !name.isEmpty, name != entry.name else { return }
        let dest = FileSystem.join(FileSystem.parent(of: entry.path), name)
        run("Rename") { await FileSystem.shared.rename(from: entry.path, to: dest) }
    }

    private func deleteSingle(_ entry: FileEntry) {
        Task {
            let result = await FileSystem.shared.delete(path: entry.path)
            if !result.ok {
                alertText = "Delete failed: \(result.message)"
            }
            await model.load()
        }
    }

    private func deleteSelection() {
        let targets = model.entries.filter { selection.contains($0.path) }
        selection.removeAll()
        selectMode = false
        Task {
            var failures: [String] = []
            for entry in targets {
                let result = await FileSystem.shared.delete(path: entry.path)
                if !result.ok {
                    failures.append("\(entry.name): \(result.message)")
                }
            }
            if !failures.isEmpty {
                alertText = failures.joined(separator: "\n")
            }
            await model.load()
        }
    }

    private func copySelection(move: Bool) {
        let entries = model.entries.filter { selection.contains($0.path) }
        guard !entries.isEmpty else { return }
        picker = PickerRequest(entries: entries, move: move)
    }

    private func performPicker(_ request: PickerRequest, destination: String) {
        picker = nil
        let entries = request.entries
        Task {
            var failures: [String] = []
            for entry in entries {
                let dst = FileSystem.join(destination, entry.name)
                let result: OpResult
                if request.move {
                    result = await FileSystem.shared.move(from: entry.path, to: dst)
                } else {
                    result = await FileSystem.shared.copy(from: entry.path, to: dst)
                }
                if !result.ok {
                    failures.append("\(entry.name): \(result.message)")
                }
            }
            selection.removeAll()
            selectMode = false
            if !failures.isEmpty {
                alertText = failures.joined(separator: "\n")
            }
            await model.load()
        }
    }

    private func performGoTo() {
        let target = goToText.trimmingCharacters(in: .whitespacesAndNewlines)
        showGoTo = false
        guard !target.isEmpty else { return }
        navPath.append(FileSystem.normalize(target))
    }
}
