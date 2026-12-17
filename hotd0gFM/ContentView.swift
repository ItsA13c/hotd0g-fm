//
//  ContentView.swift
//  hotd0gFM
//

import Foundation
import SwiftUI

@MainActor
final class DeviceInfoModel: ObservableObject {
    @Published var identity: [String: String] = [:]
    @Published var connectionText: String = "Not connected"
    @Published var connected = false
    @Published var busy = false

    func refresh() async {
        busy = true
        identity = await FileSystem.shared.identity()
        let c = await FileSystem.shared.connect()
        connectionText = c.message
        connected = c.ok
        busy = false
    }
}

private struct LocationItem: Identifiable {
    let title: String
    let subtitle: String
    let icon: String
    let path: String
    var id: String { path }
}

struct RootView: View {
    @State private var navPath: [String] = []
    @StateObject private var model = DeviceInfoModel()
    @State private var showLog = false

    private var locations: [LocationItem] {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? ""
        return [
            LocationItem(title: "App Documents", subtitle: "own sandbox container", icon: "doc.on.doc", path: docs),
            LocationItem(title: "Media", subtitle: "/private/var/mobile/Media", icon: "photo.on.rectangle", path: "/private/var/mobile/Media"),
            LocationItem(title: "App Data Containers", subtitle: "/private/var/mobile/Containers/Data/Application", icon: "shippingbox", path: "/private/var/mobile/Containers/Data/Application"),
            LocationItem(title: "App Groups", subtitle: "/private/var/mobile/Containers/Shared/AppGroup", icon: "square.grid.2x2", path: "/private/var/mobile/Containers/Shared/AppGroup"),
            LocationItem(title: "App Extensions", subtitle: "/private/var/mobile/Containers/Data/PluginKitPlugin", icon: "puzzlepiece.extension", path: "/private/var/mobile/Containers/Data/PluginKitPlugin"),
            LocationItem(title: "User Library", subtitle: "/private/var/mobile/Library", icon: "building.columns", path: "/private/var/mobile/Library"),
            LocationItem(title: "Mobile Home", subtitle: "/private/var/mobile", icon: "house", path: "/private/var/mobile")
        ].filter { !$0.path.isEmpty }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            List {
                Section("Device") {
                    infoRow("OS", identityValue("os"))
                    infoRow("Build", identityValue("build"))
                    infoRow("Machine", identityValue("machine"))
                    infoRow("UID", identityValue("uid"))
                    HStack(spacing: 8) {
                        Circle()
                            .fill(model.connected ? Color.green : Color.orange)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("VoiceShortcuts.xpc")
                            Text(model.connectionText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.busy {
                            ProgressView()
                        } else {
                            Button("Retry") { Task { await model.refresh() } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }

                Section {
                    ForEach(locations) { loc in
                        Button {
                            navPath.append(loc.path)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: loc.icon)
                                    .frame(width: 24)
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(loc.title)
                                    Text(loc.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Locations")
                } footer: {
                    Text("Access to Media/Containers is granted through a forged PhotosFileProvider bookmark; Library and the rest of /private/var/mobile through LocalStorage fid=<inode>.")
                }

                Section("About") {
                    Text("Filza-style browser built on the hotd0g sandbox escape (siriactionsd resolveBookmarkData: missing VCAccessSpecifier check). Every folder is granted lazily via a consumed sandbox extension.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("hotd0g FM")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showLog = true
                    } label: {
                        Image(systemName: "terminal")
                    }
                }
            }
            .navigationDestination(for: String.self) { path in
                BrowserView(path: path, navPath: $navPath)
            }
            .sheet(isPresented: $showLog) {
                NavigationStack { LogView() }
            }
            .task { await model.refresh() }
        }
    }

    private func identityValue(_ key: String) -> String {
        let v = model.identity[key] ?? ""
        return v.isEmpty ? "—" : v
    }

    private func infoRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).foregroundStyle(.secondary)
            Spacer()
            Text(value).textSelection(.enabled)
        }
    }
}
