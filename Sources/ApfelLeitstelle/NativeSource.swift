import AppKit
import Darwin

struct SocketScan {
    var ports = [Int32: [Port]]()
    var names = [Int32: String]()
    mutating func consume(_ output: String) {
        var pid: Int32?
        var family: String?
        var transport = ""
        for line in output.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value)
            case "c": if let pid { names[pid] = value }
            case "f": family = nil; transport = ""
            case "t": family = value
            case "P": transport = value
            case "n":
                guard let pid, !value.contains("->"), let colon = value.lastIndex(of: ":"),
                      let port = Int(value[value.index(after: colon)...]), (1...65535).contains(port),
                      ["TCP", "UDP"].contains(transport) else { continue }
                ports[pid, default: []].append(Port(String(value[..<colon]), port, transport, family: family))
            default: break
            }
        }
    }
}

struct NativeIdentity {
    let id: String
    let name: String
    let kind: RuntimeKind
    let profile: ServiceProfile?
    let path: String

    init(path: String, bundlePath: String? = nil, displayName: String? = nil) {
        let executable = URL(fileURLWithPath: path).lastPathComponent
        let outerApp = path.range(of: ".app/", options: .caseInsensitive).map { String(path[..<$0.upperBound].dropLast()) }
        let bundle = outerApp ?? bundlePath.flatMap { $0.lowercased().hasSuffix(".app") ? $0 : nil }
        let appName = bundle.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        profile = ServiceProfile.matching([appName, executable, displayName].compactMap { $0 })
        self.path = bundle ?? path
        kind = bundle == nil ? .background : .application
        id = profile.map { "native:profile:\($0.id)" } ?? "native:\(bundle ?? path)"
        name = profile?.title ?? appName ?? displayName ?? executable
    }
}

final class NativeSource: ServiceSource {
    private struct Counter {
        let birth: UInt64
        let ticks: UInt64
        let time: UInt64
    }
    private var previous: [Int32: Counter] = [:]

    func scan(watching: Set<String>) -> SourceScan {
        var sockets = SocketScan()
        var notes = [String]()
        for options in [["-iTCP", "-sTCP:LISTEN"], ["-iUDP"]] {
            let info = LocalCommand.run("/usr/sbin/lsof", ["-nP", "+c", "0", "-a"] + options + ["-FpcftPn"])
            // lsof exits with 1 when there are no matching sockets.
            if info.ok || (info.status == 1 && !info.timedOut) { sockets.consume(info.output) }
            else { notes.append("Some socket information is unavailable.") }
        }

        let apps = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
                              uniquingKeysWith: { a, _ in a })
        let estimate = proc_listallpids(nil, 0)
        var ids = [Int32](repeating: 0, count: max(256, Int(estimate) + 256))
        var count: Int32 = 0
        repeat {
            let bytes = Int32(ids.count * MemoryLayout<Int32>.size)
            count = proc_listallpids(&ids, bytes)
            if count != ids.count { break }
            ids.append(contentsOf: Array(repeating: 0, count: ids.count))
        } while true
        let pids = Set(ids.prefix(max(0, Int(count)))).union(apps.keys).union(sockets.ports.keys)
        var groups = [String: Service]()
        var counters = [Int32: Counter]()
        var cpuSamples = [String: Int]()
        var memorySamples = [String: Int]()
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        for pid in pids where pid > 0 {
            let app = apps[pid]
            let length = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let path = length > 0 ? String(cString: pathBuffer) : app?.executableURL?.path
            // When a protected process hides its path, retain a stable, named identity if lsof saw it.
            guard let path = path ?? sockets.names[pid] else { continue }
            let identity = NativeIdentity(path: path, bundlePath: app?.bundleURL?.path, displayName: app?.localizedName)
            var item = groups[identity.id] ?? Service(id: identity.id, name: identity.name, kind: identity.kind,
                                                       profileID: identity.profile?.id, origin: identity.path)
            if identity.kind == .application { item.kind = .application; item.origin = identity.path }
            item.pids.append(pid)
            item.ports += sockets.ports[pid] ?? []
            var task = proc_taskallinfo()
            let size = Int32(MemoryLayout.size(ofValue: task))
            if proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &task, size) == size {
                let memory = task.ptinfo.pti_resident_size
                item.memory = (item.memory ?? 0) + memory
                memorySamples[item.id, default: 0] += 1
                let birth = task.pbsd.pbi_start_tvsec * 1_000_000 + task.pbsd.pbi_start_tvusec
                let start = Date(timeIntervalSince1970: Double(birth) / 1_000_000)
                item.started = min(item.started ?? start, start)
                let ticks = task.ptinfo.pti_total_user + task.ptinfo.pti_total_system
                let time = mach_absolute_time()
                if let prev = previous[pid], prev.birth == birth, time > prev.time, ticks >= prev.ticks {
                    let percent = 100 * Double(ticks - prev.ticks) / Double(time - prev.time)
                    item.cpu = (item.cpu ?? 0) + percent
                    cpuSamples[item.id, default: 0] += 1
                }
                counters[pid] = Counter(birth: birth, ticks: ticks, time: time)
            }
            groups[item.id] = item
        }
        previous = counters
        let services = groups.values.map { value in
            var item = value
            item.ports = Port.ordered(item.ports)
            item.pids.sort()
            if item.profileID == "lmstudio" && item.endpoint == nil {
                item.state = .unknown
                item.stateNote = "LM Studio is running. The model server’s standard TCP listener was not observed."
            }
            if cpuSamples[item.id] != item.pids.count { item.cpu = nil }
            if memorySamples[item.id] != item.pids.count { item.memory = nil }
            return item
        }
        if count <= 0 { notes.append("macOS limited process discovery to visible apps and sockets.") }
        return SourceScan(services: services, available: count > 0, note: Array(Set(notes)).sorted().joined(separator: " ").nilIfEmpty)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
