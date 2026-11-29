import SwiftUI

struct DiscoveryView: View {
    @EnvironmentObject private var monitor: Monitor
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var kind: RuntimeKind?
    @State private var selection: String?
    @FocusState private var searchFocused: Bool
    private var candidates: [Service] { monitor.sortedCandidates(query, kind: kind) }

    var body: some View {
        let rows = candidates
        let selected = rows.first { $0.id == selection }
        let watched = Set(monitor.watches.map(\.id))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Add Service").font(.title2.bold())
                    Text("Choose a running service on " + monitor.hostName + ".").foregroundStyle(Color.muted)
                }
                Spacer()
                Button { Task { await monitor.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(monitor.refreshing).help("Refresh discovery").accessibilityLabel("Refresh discovery")
            }.padding(20)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search name, path, image, or port", text: $query).textFieldStyle(.plain).focused($searchFocused)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(9).background(Color.panel, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.edge) }.padding(.horizontal, 20)
            Picker("Source", selection: $kind) {
                Text("All").tag(RuntimeKind?.none)
                Text("Apps").tag(RuntimeKind?.some(.application))
                Text("Background").tag(RuntimeKind?.some(.background))
                Text("Containers").tag(RuntimeKind?.some(.docker))
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if rows.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                    Text(monitor.snapshot.timestamp == nil ? "Discovering services…" : "No matching services").font(.headline)
                    if !query.isEmpty { Text("Try a different name or port.").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    ForEach(rows) { s in
                        HStack(spacing: 10) {
                            Tile(service: s, size: 32)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.name).fontWeight(.medium)
                                Text(s.origin).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if watched.contains(s.id) {
                                Label("Added", systemImage: "checkmark").font(.caption)
                            } else {
                                Text(s.kind.title).font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 3).tag(s.id)
                    }
                }.listStyle(.inset).scrollContentBackground(.hidden)
            }
            if kind == .docker || kind == nil, let note = monitor.snapshot.docker.note {
                Label(note, systemImage: "shippingbox").font(.caption).foregroundStyle(Color.muted)
                    .padding(.horizontal, 20).padding(.vertical, 7)
            }
            if kind != .docker, let note = monitor.snapshot.native.note {
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Color.muted)
                    .padding(.horizontal, 20).padding(.bottom, 6)
            }
            Divider()
            HStack {
                Text(selected.map { s in
                    let count = s.ports.count
                    return "\(count) observed port binding\(count == 1 ? "" : "s")"
                } ?? "\(rows.count) discovered").font(.caption).foregroundStyle(Color.muted)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Service") {
                    if let selected { monitor.add(selected); dismiss() }
                }.keyboardShortcut(.defaultAction)
                    .disabled(selected == nil || selected.map { watched.contains($0.id) } == true)
            }.padding(16)
        }.frame(width: 600, height: 560).background(Color.canvas)
            .onAppear { searchFocused = true }.task { await monitor.refresh() }
    }
}

struct DetailView: View {
    let id: String
    @EnvironmentObject private var monitor: Monitor
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var remove = false
    @State private var name = ""
    @State private var address = ""

    var body: some View {
        Group {
            if let watch = monitor.watches.first(where: { $0.id == id }) {
                let service = monitor.snapshot.resolve(watch)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 13) {
                        Tile(service: service, size: 46)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(watch.label).font(.title2.bold()).lineLimit(1)
                            Text(service.kind.title).font(.callout).foregroundStyle(Color.muted)
                        }
                        Spacer()
                        StateBadge(state: service.state)
                    }.padding(20)
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 17) {
                            if editing { editor }
                            else {
                                HStack(spacing: 10) {
                                    stat("CPU", service.cpu.map { String(format: "%.1f%%", $0) } ?? "—")
                                    stat("Memory", sizeText(service.memory))
                                    stat(service.kind == .docker ? "Runtime status" : "Uptime",
                                         service.detail ?? service.started.map { durationText(Date().timeIntervalSince($0)) } ?? "—")
                                }
                                VStack(alignment: .leading, spacing: 10) {
                                    Eyebrow("Service details")
                                    if let note = service.stateNote { Text(note).font(.callout).foregroundStyle(Color.muted) }
                                    detailLine(service.kind == .docker ? "Image" : "Executable / app", service.origin)
                                    if !service.pids.isEmpty { detailLine("Process IDs", service.pids.map(String.init).joined(separator: ", ")) }
                                    let url = Watch.webURL(watch.address) ?? service.endpoint
                                    HStack(alignment: .firstTextBaseline) {
                                        Text("Web address").foregroundStyle(Color.muted).frame(width: 108, alignment: .leading)
                                        if let url {
                                            Link(destination: url) { Label(url.absoluteString, systemImage: "arrow.up.right.square") }
                                                .textSelection(.enabled)
                                            Button {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                            } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                                                .help("Copy web address").accessibilityLabel("Copy web address")
                                        } else { Text("No web address detected").foregroundStyle(.secondary) }
                                    }.font(.callout)
                                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panelStyle()
                                Text("Port bindings").font(.headline)
                                VStack(spacing: 0) {
                                    if service.ports.isEmpty {
                                        Text("No port bindings observed.").font(.callout).foregroundStyle(Color.muted)
                                            .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                                    } else {
                                        ForEach(service.ports) { port in
                                            HStack(spacing: 8) {
                                                Text(port.transport).font(.caption.monospaced()).foregroundStyle(Color.ocean)
                                                Text(port.binding).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                                Spacer()
                                                if let container = port.containerPort {
                                                    Text("Container \(container)").font(.caption).foregroundStyle(Color.muted)
                                                } else {
                                                    Text([port.family, port.transport == "UDP" ? "Bound" : "Listening"].compactMap { $0 }.joined(separator: " · "))
                                                        .font(.caption).foregroundStyle(Color.muted)
                                                }
                                            }.padding(.horizontal, 14).frame(height: 32)
                                            if port != service.ports.last { Divider() }
                                        }
                                    }
                                }.panelStyle()
                                if let note = (service.kind == .docker ? monitor.snapshot.docker : monitor.snapshot.native).note {
                                    Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Color.muted)
                                }
                            }
                        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                    HStack {
                        if editing {
                            Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                            Spacer()
                            Button("Save Changes") {
                                var updated = watch
                                updated.label = cleanedName
                                updated.address = cleanedAddress
                                monitor.update(updated)
                                editing = false
                            }.keyboardShortcut(.defaultAction).disabled(!valid)
                        } else {
                            Button("Remove from Watchlist", role: .destructive) { remove = true }
                            Spacer()
                            Button("Configure") { name = watch.label; address = watch.address; editing = true }
                            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                        }
                    }.padding(16)
                }.alert("Remove \(watch.label) from the watchlist?", isPresented: $remove) {
                    Button("Cancel", role: .cancel) {}
                    Button("Remove", role: .destructive) { monitor.remove(watch); dismiss() }
                } message: { Text("The service will keep running on your Mac.") }
            }
        }.frame(width: 620, height: 530).background(Color.canvas)
    }

    private var cleanedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanedAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { !cleanedName.isEmpty && (cleanedAddress.isEmpty || Watch.webURL(cleanedAddress) != nil) }
    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Monitor configuration").font(.headline)
            Text("Display name").font(.callout)
            TextField("Service name", text: $name)
            Text("Web address override").font(.callout).padding(.top, 6)
            TextField("Use detected address", text: $address)
            Text("Leave blank to use the detected address, or enter an HTTP or HTTPS URL.").font(.caption).foregroundStyle(Color.muted)
            if !cleanedAddress.isEmpty && Watch.webURL(cleanedAddress) == nil {
                Text("Enter a web URL with a host and no embedded credentials.").font(.caption).foregroundStyle(.red)
            }
        }.textFieldStyle(.roundedBorder).padding(16).panelStyle()
    }
    private func detailLine(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).foregroundStyle(Color.muted).frame(width: 108, alignment: .leading)
            Text(value).textSelection(.enabled)
        }.font(.callout)
    }
    private func stat(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Eyebrow(key)
            Text(value).font(.system(size: 17, weight: .medium)).monospacedDigit().lineLimit(2)
        }.padding(12).frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading).panelStyle()
    }
}
