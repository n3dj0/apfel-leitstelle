import SwiftUI

enum SectionPage: String, CaseIterable {
    case overview = "Overview", all = "All services", native = "Native", docker = "Docker"
    var icon: String {
        switch self {
        case .overview: return "rectangle.3.group"
        case .all: return "square.stack.3d.up"
        case .native: return "macwindow"
        case .docker: return "shippingbox"
        }
    }
    func includes(_ w: Watch) -> Bool {
        switch self {
        case .native: return w.kind != .docker
        case .docker: return w.kind == .docker
        default: return true
        }
    }
}

enum SheetRoute: Identifiable {
    case discovery, details(String)
    var id: String {
        switch self { case .discovery: return "discovery"; case .details(let id): return id }
    }
}

struct Dashboard: View {
    @EnvironmentObject var monitor: Monitor
    @State private var page = SectionPage.overview
    @State private var sheet: SheetRoute?
    @State private var filter = ""
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 208).background(Color.rail)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "desktopcomputer").foregroundStyle(Color.muted)
                    Text("Local Mac").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
                    Text(page.rawValue)
                    Spacer()
                    Circle().fill(monitor.snapshot.timestamp == nil ? Color.secondary : Color.leaf).frame(width: 6, height: 6)
                    Text(monitor.snapshot.timestamp == nil ? "Connecting" : "Live")
                    Button { Task { await monitor.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).foregroundStyle(Color.muted).disabled(monitor.refreshing)
                        .help("Refresh now").accessibilityLabel("Refresh now")
                }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 25).frame(height: 45)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 23) {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(page == .overview ? "System overview" : page.rawValue)
                                    .font(.system(size: 30, weight: .semibold)).tracking(-1)
                                Text(page == .overview ? monitor.hostName + "  ·  " + monitor.chip : "Services in your watchlist")
                                    .font(.system(size: 13)).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Button { sheet = .discovery } label: { Label("Add Service", systemImage: "plus") }
                                .buttonStyle(PrimaryButton())
                        }
                        if page == .overview {
                            Metrics().environmentObject(monitor)
                        }
                        watchlist
                        if page == .overview { activity }
                    }.padding(25).frame(maxWidth: 1500)
                    .frame(maxWidth: .infinity)
                }
            }.background(Color.canvas)
        }.frame(minWidth: 940, minHeight: 580)
        .sheet(item: $sheet) { route in
            switch route {
            case .discovery: DiscoveryView()
            case .details(let id): DetailView(id: id)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .addService)) { _ in sheet = .discovery }
        .onReceive(NotificationCenter.default.publisher(for: .refreshDashboard)) { _ in Task { await monitor.refresh() } }
        .task(id: monitor.interval) { await monitor.poll() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Apfel").font(.system(size: 16, weight: .bold))
                    Text("Leitstelle").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.muted)
                }
            }.padding(.top, 44).padding(.horizontal, 19).padding(.bottom, 31)
            Eyebrow("Workspace").padding(.horizontal, 20).padding(.bottom, 8)
            nav(.overview)
            Eyebrow("Watchlist").padding(.horizontal, 20).padding(.top, 25).padding(.bottom, 8)
            ForEach([SectionPage.all, .native, .docker], id: \.self) { nav($0) }
            Spacer()
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: "desktopcomputer").foregroundStyle(Color.leaf)
                    Text(monitor.hostName).font(.system(size: 12, weight: .semibold)).lineLimit(1).help(monitor.hostName)
                }
                Text("Uptime  " + durationText(monitor.snapshot.host.uptime)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.muted)
                Divider()
                HStack {
                    Text("Refresh").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Refresh interval", selection: $monitor.interval) {
                        ForEach([3, 5, 10, 30], id: \.self) { Text("\($0) sec").tag($0) }
                    }.labelsHidden().fixedSize().controlSize(.small)
                }
            }.padding(13).background(Color.panel.opacity(0.64), in: RoundedRectangle(cornerRadius: 10))
                .padding(12)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func nav(_ item: SectionPage) -> some View {
        Button {
            page = item
            filter = ""
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon).frame(width: 17)
                Text(item.rawValue)
                Spacer()
                if item != .overview {
                    Text("\(monitor.watches.filter(item.includes).count)").monospacedDigit().foregroundStyle(.secondary)
                }
            }.font(.system(size: 13, weight: item == page ? .semibold : .regular))
                .padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(item == page ? Color.leaf : Color.primary)
            .background(item == page ? Color.leafWash : .clear, in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 10).padding(.vertical, 1)
            .accessibilityAddTraits(item == page ? .isSelected : [])
    }

    private var watchlist: some View {
        let all = monitor.watches.filter(page.includes)
        let visible = all.filter { filter.isEmpty || $0.label.localizedCaseInsensitiveContains(filter) }
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Monitored services").font(.system(size: 18, weight: .semibold)).tracking(-0.3)
                Text("\(all.count)").font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color.edge, in: Capsule())
                Spacer()
                if !all.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Filter services", text: $filter).textFieldStyle(.plain).frame(width: 108)
                    }.font(.caption).padding(6).background(Color.panel, in: RoundedRectangle(cornerRadius: 5))
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.edge) }
                }
            }
            VStack(spacing: 0) {
                serviceColumns {
                    Eyebrow("Service")
                } state: { Eyebrow("State") } ports: { Eyebrow("Ports") } cpu: { Eyebrow("CPU") } memory: { Eyebrow("Memory") }
                .padding(.vertical, 10).background(Color.rail.opacity(0.56))
                Divider()
                if visible.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: all.isEmpty ? "square.stack.3d.up" : "magnifyingglass")
                            .font(.system(size: 23, weight: .light)).foregroundStyle(Color.leaf)
                            .frame(width: 44, height: 44).background(Color.leafWash.opacity(0.7), in: RoundedRectangle(cornerRadius: 11))
                        Text(all.isEmpty ? "No services monitored here yet" : "No matching services").font(.headline)
                        Text(all.isEmpty ? "Add a running app, background process, or container." : "Try another service name.")
                            .font(.callout).foregroundStyle(Color.muted)
                        if all.isEmpty {
                            Button("Browse running services") { sheet = .discovery }.buttonStyle(.link)
                        }
                    }.padding(22).frame(maxWidth: .infinity)
                } else {
                    ForEach(visible) { w in
                        let s = monitor.snapshot.resolve(w)
                        Button { sheet = .details(w.id) } label: {
                            serviceColumns {
                                HStack(spacing: 9) {
                                    Tile(service: s)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(w.label).fontWeight(.semibold).lineLimit(1)
                                        Text(s.kind.title).font(.caption).foregroundStyle(Color.muted)
                                    }
                                }
                            } state: { StateBadge(state: s.state) } ports: {
                                let ports = Set(s.ports.map(\.number)).sorted()
                                Text((s.endpoint?.port ?? ports.first).map { "\($0)" + (ports.count > 1 ? " +\(ports.count - 1)" : "") } ?? "—")
                            } cpu: { Text(s.cpu.map { String(format: "%.1f%%", $0) } ?? "—") }
                              memory: { Text(sizeText(s.memory)) }
                            .padding(.vertical, 9).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Inspect " + w.label)
                        if w.id != visible.last?.id { Divider() }
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 12)).panelStyle()
            if let note = monitor.snapshot.native.note, page != .docker {
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Color.muted)
            }
            if let note = monitor.snapshot.docker.note, page == .docker || all.contains(where: { $0.kind == .docker }) {
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private func serviceColumns<A: View, B: View, C: View, D: View, E: View>(
        @ViewBuilder name: () -> A, @ViewBuilder state: () -> B, @ViewBuilder ports: () -> C,
        @ViewBuilder cpu: () -> D, @ViewBuilder memory: () -> E) -> some View {
        HStack(spacing: 8) {
            name().frame(maxWidth: .infinity, alignment: .leading)
            state().frame(width: 78, alignment: .leading)
            ports().frame(width: 81, alignment: .leading)
            cpu().frame(width: 50, alignment: .trailing)
            memory().frame(width: 69, alignment: .trailing)
        }.font(.system(size: 12)).monospacedDigit().padding(.horizontal, 15)
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Recent activity").font(.system(size: 18, weight: .semibold)).tracking(-0.3)
            VStack(alignment: .leading, spacing: 0) {
                if monitor.activity.isEmpty {
                    HStack(spacing: 11) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.muted)
                        Text("Watchlist and service state changes will appear here.").foregroundStyle(Color.muted)
                    }.font(.callout).padding(15)
                } else {
                    ForEach(monitor.activity.prefix(5)) { event in
                        HStack(spacing: 10) {
                            Image(systemName: event.symbol).foregroundStyle(Color.leaf).frame(width: 16)
                            Text(event.message).lineLimit(1)
                            Spacer()
                            Text(event.date, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }.font(.callout).padding(.horizontal, 15).frame(height: 36)
                        if event.id != monitor.activity.prefix(5).last?.id { Divider() }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).panelStyle()
        }
    }
}

struct Metrics: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let h = monitor.snapshot.host
        HStack(spacing: 12) {
            card("CPU load", icon: "cpu", color: .leaf, value: h.cpu.map { String(format: "%.1f%%", $0 * 100) } ?? "—",
                 caption: "\(monitor.cores) logical cores") {
                Trend(values: monitor.cpuHistory).frame(height: 24)
            }
            card("Memory", icon: "memorychip", color: .iris, value: sizeText(h.memory),
                 caption: "of \(sizeText(h.totalMemory)) unified memory") {
                Meter(value: h.memory.map { Double($0) / Double(max(1, h.totalMemory)) }, color: .iris)
            }
            let used = h.diskTotal.flatMap { total in h.diskFree.map { total - min(total, $0) } }
            card("Storage used", icon: "internaldrive", color: .ocean, value: sizeText(used),
                 caption: "\(sizeText(h.diskFree)) available") {
                Meter(value: used.flatMap { used in h.diskTotal.map { Double(used) / Double(max(1, $0)) } }, color: .ocean)
            }
        }
    }
    private func card<V: View>(_ title: String, icon: String, color: Color, value: String,
                               caption: String, @ViewBuilder graph: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(color)
                Eyebrow(title)
            }
            Text(value).font(.system(size: 27, weight: .medium)).tracking(-0.8).monospacedDigit().padding(.top, 9)
            Text(caption).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
            Spacer(minLength: 4)
            graph().frame(maxWidth: .infinity, alignment: .bottomLeading)
        }.padding(15).frame(maxWidth: .infinity, minHeight: 125, maxHeight: 125, alignment: .topLeading).panelStyle()
    }
}
