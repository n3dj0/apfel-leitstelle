import AppKit
import SwiftUI

actor Sampler {
    private let native = NativeSource()
    private let docker = DockerSource()
    private let host = HostProbe()

    func sample(watching: Set<String>) -> Snapshot {
        let host = host.sample()
        return Snapshot(native: native.scan(watching: watching), docker: docker.scan(watching: watching),
                        host: host, timestamp: Date())
    }
}

struct ActivityEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let message: String
    let symbol: String
}

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var watches: [Watch]
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var activity: [ActivityEntry] = []
    @Published private(set) var refreshing = false
    @Published var interval: Int {
        didSet { defaults.set(interval, forKey: "sampleInterval") }
    }
    private let defaults: UserDefaults
    private let sampler = Sampler()
    private static let watchKey = "watchlist.v1"
    let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    let chip = HostProbe.sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
    let cores = ProcessInfo.processInfo.activeProcessorCount

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        watches = defaults.data(forKey: Self.watchKey).flatMap { try? JSONDecoder().decode([Watch].self, from: $0) } ?? []
        let saved = defaults.integer(forKey: "sampleInterval")
        interval = [3, 5, 10, 30].contains(saved) ? saved : 5
    }

    func poll() async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(interval)) } catch { return }
        }
    }
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let next = await sampler.sample(watching: Set(watches.map(\.id)))
        if snapshot.timestamp != nil {
            for w in watches {
                let old = snapshot.resolve(w).state, new = next.resolve(w).state
                if old != new { log("\(w.label) changed to \(new.rawValue.lowercased())", symbol: "waveform.path.ecg") }
            }
        }
        snapshot = next
        if let value = next.host.cpu {
            cpuHistory = Array((cpuHistory + [value]).suffix(40))
        }
    }
    func add(_ service: Service) {
        guard !watches.contains(where: { $0.id == service.id }) else { return }
        watches.append(Watch(service))
        persist()
        log("Added \(service.name) to the watchlist", symbol: "plus.circle")
    }
    func update(_ watch: Watch) {
        guard let i = watches.firstIndex(where: { $0.id == watch.id }) else { return }
        watches[i] = watch
        persist()
    }
    func remove(_ watch: Watch) {
        watches.removeAll { $0.id == watch.id }
        persist()
        log("Removed \(watch.label) from the watchlist", symbol: "minus.circle")
    }
    func sortedCandidates(_ query: String, kind: RuntimeKind?) -> [Service] {
        snapshot.services.filter { service in
            guard (kind == nil || kind == service.kind), service.state != .stopped else { return false }
            return query.isEmpty || [service.name, service.origin, service.kind.title,
                                     service.ports.map { String($0.number) }.joined(separator: " ")].contains { $0.localizedCaseInsensitiveContains(query) }
        }.sorted { a, b in
            func rank(_ s: Service) -> Int {
                if s.profileID != nil { return 0 }
                if s.kind == .docker { return 1 }
                if !s.ports.isEmpty { return 2 }
                if s.kind == .application { return 3 }
                return 4
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(watches) { defaults.set(data, forKey: Self.watchKey) }
    }
    private func log(_ text: String, symbol: String) {
        activity = Array(([ActivityEntry(message: text, symbol: symbol)] + activity).prefix(50))
    }
}
