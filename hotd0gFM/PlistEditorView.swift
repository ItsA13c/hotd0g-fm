//
//  PlistEditorView.swift
//  hotd0gFM
//

import SwiftUI
import Foundation
import CoreFoundation

// MARK: - tree model

enum PlistKey: Hashable {
    case key(String)
    case index(Int)
}

struct PlistPath: Hashable {
    var parts: [PlistKey]
    init(_ parts: [PlistKey] = []) {
        self.parts = parts
    }

    var title: String {
        switch parts.last {
        case .key(let key): return key
        case .index(let index): return "[\(index)]"
        case nil: return "Root"
        }
    }

    var parent: PlistPath {
        guard !parts.isEmpty else { return self }
        return PlistPath(Array(parts.dropLast()))
    }
}

indirect enum PlistValue {
    case dict([(String, PlistValue)])
    case array([PlistValue])
    case string(String)
    case number(NSNumber)
    case bool(Bool)
    case date(Date)
    case data(Data)

    var typeDescription: String {
        switch self {
        case .dict: return "Dict"
        case .array: return "Array"
        case .string: return "String"
        case .number(let n):
            let t = String(cString: n.objCType)
            return (t == "d" || t == "f") ? "Float" : "Int"
        case .bool: return "Bool"
        case .date: return "Date"
        case .data: return "Data"
        }
    }

    var displayText: String {
        switch self {
        case .dict(let pairs): return "\(pairs.count) keys"
        case .array(let items): return "\(items.count) items"
        case .string(let s): return s
        case .number(let n): return n.stringValue
        case .bool(let b): return b ? "true" : "false"
        case .date(let d): return PlistValue.dateFormatter.string(from: d)
        case .data(let d): return "\(d.count) bytes"
        }
    }

    var isContainer: Bool {
        switch self {
        case .dict, .array: return true
        default: return false
        }
    }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    static func from(_ any: Any) -> PlistValue {
        if let dict = any as? [String: Any] {
            let pairs = dict.keys.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }.map { key in (key, PlistValue.from(dict[key]!)) }
            return .dict(pairs)
        }
        if let array = any as? [Any] {
            return .array(array.map { PlistValue.from($0) })
        }
        if let number = any as? NSNumber {
            if CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number)
        }
        if let string = any as? String {
            return .string(string)
        }
        if let date = any as? Date {
            return .date(date)
        }
        if let data = any as? Data {
            return .data(data)
        }
        return .string(String(describing: any))
    }

    func toAny() -> Any {
        switch self {
        case .dict(let pairs):
            var result: [String: Any] = [:]
            for (key, value) in pairs {
                result[key] = value.toAny()
            }
            return result
        case .array(let items):
            return items.map { $0.toAny() }
        case .string(let s):
            return s
        case .number(let n):
            return n
        case .bool(let b):
            return NSNumber(value: b)
        case .date(let d):
            return d
        case .data(let d):
            return d
        }
    }
}

// MARK: - codec

enum PlistCodec {
    static func parse(_ data: Data) -> (root: PlistValue, format: PropertyListSerialization.PropertyListFormat)? {
        guard !data.isEmpty else { return nil }
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let any = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) else {
            return nil
        }
        return (PlistValue.from(any), format)
    }

    static func serialize(_ root: PlistValue, format: PropertyListSerialization.PropertyListFormat) -> Data? {
        try? PropertyListSerialization.data(fromPropertyList: root.toAny(), format: format, options: 0)
    }

    static func formatName(_ format: PropertyListSerialization.PropertyListFormat) -> String {
        switch format {
        case .binary: return "Binary plist"
        case .xml: return "XML plist"
        case .openStep: return "OpenStep plist"
        @unknown default: return "Plist"
        }
    }

    static func summary(_ root: PlistValue) -> String {
        switch root {
        case .dict(let pairs): return "Root dictionary · \(pairs.count) keys"
        case .array(let items): return "Root array · \(items.count) items"
        default: return "Root value: \(root.typeDescription) = \(root.displayText)"
        }
    }
}

// MARK: - model

@MainActor
final class PlistEditorModel: ObservableObject {
    @Published var root: PlistValue
    @Published var dirty = false
    let format: PropertyListSerialization.PropertyListFormat

    init(root: PlistValue, format: PropertyListSerialization.PropertyListFormat) {
        self.root = root
        self.format = format
    }

    func value(at path: PlistPath) -> PlistValue? {
        var current = root
        for part in path.parts {
            switch (current, part) {
            case (.dict(let pairs), .key(let key)):
                guard let found = pairs.first(where: { $0.0 == key }) else { return nil }
                current = found.1
            case (.array(let items), .index(let index)):
                guard items.indices.contains(index) else { return nil }
                current = items[index]
            default:
                return nil
            }
        }
        return current
    }

    func set(_ newValue: PlistValue, at path: PlistPath) {
        root = Self.replacing(root, parts: path.parts, with: newValue)
        dirty = true
    }

    func delete(at path: PlistPath) {
        guard let last = path.parts.last else { return }
        let parentParts = Array(path.parts.dropLast())
        let parentPath = PlistPath(parentParts)
        guard let parent = value(at: parentPath) else { return }
        switch (parent, last) {
        case (.dict(let pairs), .key(let key)):
            let filtered = pairs.filter { $0.0 != key }
            set(.dict(filtered), at: parentPath)
        case (.array(let items), .index(let index)):
            guard items.indices.contains(index) else { return }
            var updated = items
            updated.remove(at: index)
            set(.array(updated), at: parentPath)
        default:
            break
        }
    }

    func addEntry(at parentPath: PlistPath, key: String, value newValue: PlistValue) {
        guard let parent = value(at: parentPath) else { return }
        switch parent {
        case .dict(var pairs):
            guard !key.isEmpty, !pairs.contains(where: { $0.0 == key }) else { return }
            pairs.append((key, newValue))
            pairs.sort { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            set(.dict(pairs), at: parentPath)
        case .array(var items):
            items.append(newValue)
            set(.array(items), at: parentPath)
        default:
            break
        }
    }

    func serialized() -> Data? {
        PlistCodec.serialize(root, format: format)
    }

    private static func replacing(_ node: PlistValue, parts: [PlistKey], with newValue: PlistValue) -> PlistValue {
        guard let first = parts.first else { return newValue }
        let rest = Array(parts.dropFirst())
        if case .dict(var pairs) = node, case .key(let key) = first {
            if let index = pairs.firstIndex(where: { $0.0 == key }) {
                pairs[index] = (key, replacing(pairs[index].1, parts: rest, with: newValue))
            }
            return .dict(pairs)
        }
        if case .array(var items) = node, case .index(let index) = first, items.indices.contains(index) {
            items[index] = replacing(items[index], parts: rest, with: newValue)
            return .array(items)
        }
        return node
    }
}

// MARK: - editor view

struct PlistEditorView: View {
    let filePath: String
    let onSaved: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PlistEditorModel
    @State private var alertText: String?

    init(filePath: String,
         root: PlistValue,
         format: PropertyListSerialization.PropertyListFormat,
         onSaved: @escaping (Data) -> Void) {
        self.filePath = filePath
        self.onSaved = onSaved
        self._model = StateObject(wrappedValue: PlistEditorModel(root: root, format: format))
    }

    var body: some View {
        NavigationStack {
            PlistLevelView(model: model, path: PlistPath())
                .navigationTitle((filePath as NSString).lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: PlistPath.self) { path in
                    if let value = model.value(at: path) {
                        if value.isContainer {
                            PlistLevelView(model: model, path: path)
                                .navigationTitle(path.title)
                                .navigationBarTitleDisplayMode(.inline)
                        } else {
                            PlistPrimitiveEditor(model: model, path: path)
                        }
                    } else {
                        Text("Value no longer exists")
                            .foregroundStyle(.secondary)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Close") { dismiss() }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Save") { save() }
                            .disabled(!model.dirty)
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

    private func save() {
        guard let data = model.serialized() else {
            alertText = "Could not serialize this property list."
            return
        }
        Task {
            let result = await FileSystem.shared.write(path: filePath, data: data)
            if result.ok {
                model.dirty = false
                onSaved(data)
                dismiss()
            } else {
                alertText = "Save failed: \(result.message)"
            }
        }
    }
}

// MARK: - level view (dictionary / array)

private struct PlistDictRow: Identifiable {
    let id: String
    let key: String
    let value: PlistValue
}

private struct PlistArrayRow: Identifiable {
    let id: Int
    let index: Int
    let value: PlistValue
}

struct PlistLevelView: View {
    @ObservedObject var model: PlistEditorModel
    let path: PlistPath

    @State private var showAddSheet = false

    private var currentValue: PlistValue? { model.value(at: path) }

    var body: some View {
        Group {
            if let currentValue {
                switch currentValue {
                case .dict(let pairs):
                    let rows = pairs.map { PlistDictRow(id: $0.0, key: $0.0, value: $0.1) }
                    List {
                        ForEach(rows) { item in
                            row(key: item.key,
                                value: item.value,
                                childPath: PlistPath(path.parts + [.key(item.key)]))
                        }
                        .onDelete { offsets in
                            for index in offsets where rows.indices.contains(index) {
                                model.delete(at: PlistPath(path.parts + [.key(rows[index].key)]))
                            }
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button {
                                showAddSheet = true
                            } label: {
                                Image(systemName: "plus")
                            }
                        }
                    }
                    .sheet(isPresented: $showAddSheet) {
                        PlistAddSheet(parentIsDict: true) { key, value in
                            model.addEntry(at: path, key: key, value: value)
                        }
                    }

                case .array(let items):
                    let rows = items.enumerated().map {
                        PlistArrayRow(id: $0.offset, index: $0.offset, value: $0.element)
                    }
                    List {
                        ForEach(rows) { item in
                            row(key: "[\(item.index)]",
                                value: item.value,
                                childPath: PlistPath(path.parts + [.index(item.index)]))
                        }
                        .onDelete { offsets in
                            for index in offsets.sorted(by: >) where rows.indices.contains(index) {
                                model.delete(at: PlistPath(path.parts + [.index(rows[index].index)]))
                            }
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button {
                                showAddSheet = true
                            } label: {
                                Image(systemName: "plus")
                            }
                        }
                    }
                    .sheet(isPresented: $showAddSheet) {
                        PlistAddSheet(parentIsDict: false) { _, value in
                            model.addEntry(at: path, key: "", value: value)
                        }
                    }

                default:
                    Text("Not a container")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Value no longer exists")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func row(key: String, value: PlistValue, childPath: PlistPath) -> some View {
        NavigationLink(value: childPath) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(key)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(value.displayText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                Text(value.typeDescription)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - add entry sheet

struct PlistAddSheet: View {
    let parentIsDict: Bool
    let onAdd: (String, PlistValue) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var kind = 0

    private let kinds = ["String", "Boolean", "Number", "Array", "Dictionary"]

    var body: some View {
        NavigationStack {
            Form {
                if parentIsDict {
                    Section("Key") {
                        TextField("Key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    }
                }
                Section("Type") {
                    Picker("Type", selection: $kind) {
                        ForEach(Array(kinds.enumerated()), id: \.offset) { item in
                            Text(item.element).tag(item.offset)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            .navigationTitle("Add Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Add") { add() }
                        .disabled(parentIsDict && key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func add() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: PlistValue
        switch kind {
        case 1: value = .bool(false)
        case 2: value = .number(NSNumber(value: 0))
        case 3: value = .array([])
        case 4: value = .dict([])
        default: value = .string("")
        }
        onAdd(trimmed, value)
        dismiss()
    }
}

// MARK: - primitive value editor

struct PlistPrimitiveEditor: View {
    @ObservedObject var model: PlistEditorModel
    let path: PlistPath

    @State private var text = ""
    @State private var boolValue = false
    @State private var numberIsFloat = false
    @State private var loaded = false

    private var currentValue: PlistValue? { model.value(at: path) }

    var body: some View {
        Form {
            if let currentValue {
                switch currentValue {
                case .string:
                    Section("String") {
                        TextEditor(text: $text)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .frame(minHeight: 180)
                            .onChange(of: text) { _ in
                                guard loaded else { return }
                                model.set(.string(text), at: path)
                            }
                    }

                case .bool:
                    Section("Boolean") {
                        Toggle("Value", isOn: $boolValue)
                            .onChange(of: boolValue) { _ in
                                guard loaded else { return }
                                model.set(.bool(boolValue), at: path)
                            }
                    }

                case .number:
                    Section("Number") {
                        TextField("Value", text: $text)
                            .keyboardType(.numbersAndPunctuation)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .onChange(of: text) { _ in
                                guard loaded else { return }
                                applyNumber()
                            }
                        Text(numberIsFloat ? "Floating point" : "Integer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                case .date(let date):
                    Section("Date") {
                        Text(PlistValue.dateFormatter.string(from: date))
                        Text("Editing dates isn't supported yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                case .data(let data):
                    Section("Data") {
                        Text("\(data.count) bytes")
                        Text("Editing raw data isn't supported yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                default:
                    Section {
                        Text("This is a container — go back and pick one of its entries.")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    Text("Value no longer exists")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Edit Value")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded, let value = currentValue else { return }
            switch value {
            case .string(let s):
                text = s
            case .bool(let b):
                boolValue = b
            case .number(let number):
                let objcType = String(cString: number.objCType)
                numberIsFloat = (objcType == "d" || objcType == "f")
                text = number.stringValue
            default:
                break
            }
            loaded = true
        }
    }

    private func applyNumber() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if numberIsFloat {
            if let value = Double(trimmed) {
                model.set(.number(NSNumber(value: value)), at: path)
            }
        } else {
            if let value = Int64(trimmed) {
                model.set(.number(NSNumber(value: value)), at: path)
            }
        }
    }
}
