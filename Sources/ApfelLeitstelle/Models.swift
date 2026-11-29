import Foundation

enum RuntimeKind: String, Codable, CaseIterable {
    case application, background, docker
    var title: String {
        switch self {
        case .application: return "Application"
        case .background: return "Background process"
        case .docker: return "Docker container"
        }
    }
    var symbol: String {
        switch self {
        case .application: return "macwindow"
        case .background: return "terminal"
        case .docker: return "shippingbox"
        }
    }
}

enum ServiceState: String {
    case running = "Running", stopped = "Stopped", paused = "Paused", starting = "Starting"
    case unhealthy = "Unhealthy", offline = "Offline", unknown = "Unknown"
}

struct Port: Hashable, Identifiable {
    let host: String?
    let number: Int
    let transport: String
    let containerPort: Int?
    let family: String?
    var id: Self { self }

    init(_ host: String?, _ number: Int, _ transport: String = "TCP", containerPort: Int? = nil, family: String? = nil) {
        self.host = host
        self.number = number
        self.transport = transport
        self.containerPort = containerPort
        self.family = family
    }

    var binding: String {
        guard let host else { return "Container only" }
        return "\(host):\(number)"
    }
    var localHost: String? {
        guard let host else { return nil }
        if ["*", "0.0.0.0"].contains(host) { return family == "IPv6" ? "[::1]" : "127.0.0.1" }
        if ["::", "[::]"].contains(host) { return "[::1]" }
        return host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }
    static func ordered(_ ports: [Port]) -> [Port] {
        Array(Set(ports)).sorted {
            ($0.number, $0.transport, $0.binding, $0.family ?? "", $0.containerPort ?? 0) <
            ($1.number, $1.transport, $1.binding, $1.family ?? "", $1.containerPort ?? 0)
        }
    }
}

struct ServiceProfile {
    let id: String
    let title: String
    let symbol: String
    let names: Set<String>
    let webPorts: [(Int, String)]
    static let all = [
        Self(id: "jellyfin", title: "Jellyfin", symbol: "play.rectangle", names: ["jellyfin", "jellyfin server"], webPorts: [(8096, "http"), (8920, "https")]),
        Self(id: "transmission", title: "Transmission", symbol: "arrow.down.to.line", names: ["transmission", "transmission-daemon"], webPorts: [(9091, "http")]),
        Self(id: "syncthing", title: "Syncthing", symbol: "arrow.triangle.2.circlepath", names: ["syncthing"], webPorts: [(8384, "http")]),
        Self(id: "glimmer", title: "Glimmer", symbol: "gamecontroller", names: ["glimmer"], webPorts: []),
        Self(id: "lmstudio", title: "LM Studio Model Server", symbol: "cpu", names: ["lm studio", "lm studio model server", "llmster", "lm-studio", "lm studio helper"], webPorts: [(1234, "http")]),
        Self(id: "unifi", title: "UniFi Endpoint", symbol: "dot.radiowaves.left.and.right", names: ["unifi endpoint", "unifi-endpoint", "unifi endpoint agent", "unifi identity endpoint", "unifi identity", "unifi endpoint manager"], webPorts: [])
    ]
    static func matching(_ names: [String]) -> Self? {
        let values = Set(names.map { $0.lowercased() })
        return all.first { !$0.names.isDisjoint(with: values) }
    }
}

struct Service: Identifiable {
    let id: String
    var name: String
    var kind: RuntimeKind
    var profileID: String?
    var origin: String
    var state: ServiceState = .running
    var pids: [Int32] = []
    var ports: [Port] = []
    var cpu: Double?
    var memory: UInt64?
    var started: Date?
    var detail: String?
    var stateNote: String?
    var profile: ServiceProfile? { ServiceProfile.all.first { $0.id == profileID } }
    var symbol: String { profile?.symbol ?? kind.symbol }
    var endpoint: URL? {
        // Only suggest addresses backed by an observed web port. Do not probe unknown listeners.
        let rules = (profile?.webPorts ?? []) + [(443, "https"), (80, "http")]
        for (port, scheme) in rules {
            if let mapping = ports.first(where: {
                $0.transport == "TCP" && ($0.containerPort ?? $0.number) == port && $0.host != nil
            }), let host = mapping.localHost {
                return URL(string: "\(scheme)://\(host):\(mapping.number)")
            }
        }
        return nil
    }
}

struct Watch: Identifiable, Codable, Equatable {
    let id: String
    let kind: RuntimeKind
    let profileID: String?
    let originalName: String
    let origin: String
    var label: String
    var address: String

    init(_ item: Service) {
        id = item.id
        kind = item.kind
        profileID = item.profileID
        originalName = item.name
        origin = item.origin
        label = item.name
        address = ""
    }

    func placeholder(state: ServiceState) -> Service {
        Service(id: id, name: originalName, kind: kind, profileID: profileID, origin: origin, state: state)
    }

    static func webURL(_ string: String) -> URL? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct SourceScan {
    var services: [Service] = []
    var available = true
    var note: String?
    var dockerEngine: String?
}

protocol ServiceSource {
    func scan(watching: Set<String>) -> SourceScan
}

struct HostSample {
    var cpu: Double?
    var memory: UInt64?
    var totalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    var diskFree: UInt64?
    var diskTotal: UInt64?
    var uptime = ProcessInfo.processInfo.systemUptime
}

struct Snapshot {
    var native = SourceScan(available: false)
    var docker = SourceScan(available: false)
    var host = HostSample()
    var timestamp: Date?
    var services: [Service] { native.services + docker.services }
    func resolve(_ watch: Watch) -> Service {
        let scan = watch.kind == .docker ? docker : native
        let sameEngine = watch.kind != .docker || scan.dockerEngine.map { watch.id.hasPrefix("docker:\($0):") } == true
        return scan.services.first { $0.id == watch.id } ?? watch.placeholder(state: scan.available && sameEngine ? .offline : .unknown)
    }
}

func sizeText(_ bytes: UInt64?) -> String {
    guard let bytes else { return "—" }
    return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
}

func durationText(_ seconds: TimeInterval) -> String {
    let minutes = max(0, Int(seconds / 60))
    if minutes >= 1_440 { return "\(minutes / 1_440)d \(minutes % 1_440 / 60)h" }
    if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
    return minutes < 1 ? "< 1m" : "\(minutes)m"
}
