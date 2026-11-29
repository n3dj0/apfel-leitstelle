import Foundation

// Docker's read-only HTTP endpoints are reachable over the local Unix socket,
// including on OrbStack. No CLI, remote Docker context, or VM process matching is needed.
struct ContainerRecord: Decodable {
    struct Mapping: Decodable {
        let IP: String?
        let PrivatePort: Int
        let PublicPort: Int?
        let transport: String
        enum CodingKeys: String, CodingKey {
            case IP, PrivatePort, PublicPort
            case transport = "Type"
        }
    }
    let Id: String
    let Names: [String]
    let Image: String
    let State: String
    let Status: String
    let Ports: [Mapping]?

    func service(engine: String) -> Service {
        let name = Names.first.map { String($0.drop(while: { $0 == "/" })) } ?? String(Id.prefix(12))
        let repository = Image.split(separator: "@").first?.split(separator: "/").last
        let imageName = repository?.split(separator: ":").first.map(String.init) ?? ""
        let profile = ServiceProfile.matching([name, imageName])
        let state: ServiceState
        switch State {
        case "running":
            if Status.contains("(unhealthy)") { state = .unhealthy }
            else if Status.contains("health: starting") { state = .starting }
            else { state = .running }
        case "paused": state = .paused
        case "restarting": state = .starting
        case "exited", "created", "dead", "removing": state = .stopped
        default: state = .unknown
        }
        let ports = (Ports ?? []).map { p in
            let ip = p.IP.flatMap { $0.contains(":") && !$0.hasPrefix("[") ? "[\($0)]" : $0 }
            return Port(p.PublicPort == nil ? nil : ip ?? "*", p.PublicPort ?? p.PrivatePort,
                        p.transport.uppercased(), containerPort: p.PrivatePort)
        }
        return Service(id: "docker:\(engine):\(name)", name: name, kind: .docker, profileID: profile?.id,
                       origin: Image, state: state, ports: Port.ordered(ports), detail: Status)
    }
}

struct ContainerStats: Decodable {
    struct CPU: Decodable {
        struct Usage: Decodable { let total_usage: UInt64 }
        let cpu_usage: Usage
        let system_cpu_usage: UInt64?
        let online_cpus: Int?
    }
    struct Memory: Decodable {
        let usage: UInt64?
        let stats: [String: UInt64]?
    }
    let cpu_stats: CPU
    let memory_stats: Memory
    var memory: UInt64? {
        guard let used = memory_stats.usage else { return nil }
        let cache = memory_stats.stats?["total_inactive_file"] ?? memory_stats.stats?["inactive_file"] ?? 0
        return used - min(used, cache)
    }
    func percent(since previous: CPU?) -> Double? {
        guard let previous, let system = cpu_stats.system_cpu_usage, let old = previous.system_cpu_usage,
              system > old, cpu_stats.cpu_usage.total_usage >= previous.cpu_usage.total_usage,
              let cores = cpu_stats.online_cpus, cores > 0 else { return nil }
        return 100 * Double(cpu_stats.cpu_usage.total_usage - previous.cpu_usage.total_usage) * Double(cores) / Double(system - old)
    }
}

final class DockerSource: ServiceSource {
    private var previous = [String: ContainerStats.CPU]()
    private let fm = FileManager.default
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 4
        return q
    }()
    private func get<T: Decodable>(_ type: T.Type, socket: String, route: String) -> T? {
        let response = LocalCommand.run("/usr/bin/curl", ["-q", "--noproxy", "*", "--unix-socket", socket,
            "--max-time", "3", "--fail", "--silent", "--globoff", "http://localhost" + route], timeout: 4)
        guard response.ok else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(response.output.utf8))
    }

    func scan(watching: Set<String>) -> SourceScan {
        let home = fm.homeDirectoryForCurrentUser.path
        let paths = [home + "/.orbstack/run/docker.sock", home + "/.docker/run/docker.sock", "/var/run/docker.sock"]
        var tried = Set<String>()
        for path in paths where fm.fileExists(atPath: path) {
            let socket = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            guard tried.insert(socket).inserted else { continue }
            guard let records = get([ContainerRecord].self, socket: socket, route: "/containers/json?all=1") else { continue }
            var services = records.map { $0.service(engine: socket) }
            let samples = StatsBatch()
            for (index, record) in records.enumerated() where record.State == "running" && watching.contains(services[index].id) {
                // Use the engine's hexadecimal ID as the route component.
                guard !record.Id.isEmpty, record.Id.allSatisfy(\.isHexDigit) else { continue }
                queue.addOperation {
                    if let stats = self.get(ContainerStats.self, socket: socket, route: "/containers/\(record.Id)/stats?stream=false&one-shot=true") {
                        samples.insert(stats, id: record.Id)
                    }
                }
            }
            queue.waitUntilAllOperationsAreFinished()
            var next = [String: ContainerStats.CPU]()
            for (index, record) in records.enumerated() {
                guard let stats = samples.values[record.Id] else { continue }
                services[index].cpu = stats.percent(since: previous[record.Id])
                services[index].memory = stats.memory
                next[record.Id] = stats.cpu_stats
            }
            previous = next
            return SourceScan(services: services, dockerEngine: socket)
        }
        previous.removeAll()
        let note = tried.isEmpty ? "No local Docker socket found. Start OrbStack or Docker Desktop to discover containers."
                                 : "The local Docker engine is unreachable. Check that it is running and its socket is accessible."
        return SourceScan(available: false, note: note)
    }

    private final class StatsBatch: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var values = [String: ContainerStats]()
        func insert(_ stats: ContainerStats, id: String) {
            lock.lock()
            defer { lock.unlock() }
            values[id] = stats
        }
    }
}
