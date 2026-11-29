import XCTest
import Darwin
@testable import ApfelLeitstelle

final class MonitoringTests: XCTestCase {
    func testBundleHelpersShareIdentityAndBackgroundIdentitySurvivesPIDChanges() {
        let outer = NativeIdentity(path: "/Applications/LM Studio.app/Contents/MacOS/LM Studio")
        let helper = NativeIdentity(path: "/Applications/LM Studio.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
        XCTAssertEqual(outer.id, helper.id)
        XCTAssertEqual(outer.profile?.id, "lmstudio")
        let first = NativeIdentity(path: "/opt/homebrew/Cellar/syncthing/1/bin/syncthing")
        let updated = NativeIdentity(path: "/opt/homebrew/Cellar/syncthing/2/bin/syncthing")
        XCTAssertEqual(first.id, updated.id)
        XCTAssertNotEqual(NativeIdentity(path: "/tmp/A/tool").id, NativeIdentity(path: "/tmp/B/tool").id)
        XCTAssertNil(NativeIdentity(path: "/tmp/not-jellyfin").profile)
    }

    func testTCPSocketsBoundUDPAndAddressScopes() {
        var scan = SocketScan()
        scan.consume("""
        p31
        cjellyfin
        f8
        tIPv4
        PTCP
        n*:8096
        f9
        tIPv6
        PTCP
        n[::1]:8920
        f10
        tIPv4
        PUDP
        n*:7359
        f11
        tIPv4
        PUDP
        n127.0.0.1:56565->127.0.0.1:7359
        """)
        let ports = scan.ports[31]!
        XCTAssertEqual(ports.count, 3)
        var s = Service(id: "test", name: "Jellyfin", kind: .background, profileID: "jellyfin", origin: "jellyfin", ports: ports)
        XCTAssertEqual(s.endpoint?.absoluteString, "http://127.0.0.1:8096")
        s.ports.removeFirst()
        XCTAssertEqual(s.endpoint?.absoluteString, "https://[::1]:8920")
        s.ports = [Port("*", 8096, "UDP")]
        XCTAssertNil(s.endpoint)
    }

    func testContainerEndpointUsesHostPortAndDistinguishesExposedPorts() throws {
        let json = """
        {"Id":"abc","Names":["/downloads"],"Image":"ghcr.io/linuxserver/transmission:latest",
         "State":"running","Status":"Up 3 hours (healthy)","Ports":[
          {"PrivatePort":51413,"Type":"tcp"},{"IP":"127.0.0.1","PrivatePort":9091,"PublicPort":19091,"Type":"tcp"}]}
        """
        let record = try JSONDecoder().decode(ContainerRecord.self, from: Data(json.utf8))
        let service = record.service(engine: "/path/to/docker.sock")
        XCTAssertEqual(service.name, "downloads")
        XCTAssertEqual(service.profileID, "transmission")
        XCTAssertEqual(service.ports.first(where: { $0.number == 51413 })?.binding, "Container only")
        XCTAssertEqual(service.endpoint?.absoluteString, "http://127.0.0.1:19091")
        XCTAssertEqual(service.state, .running)
        let recreated = try JSONDecoder().decode(ContainerRecord.self, from: Data(json.replacingOccurrences(of: "abc", with: "def").utf8))
        XCTAssertEqual(service.id, recreated.service(engine: "/path/to/docker.sock").id)
        XCTAssertNotEqual(service.id, recreated.service(engine: "/another/socket").id)
    }

    func testUnavailableSourceDoesNotReportAStoppedService() {
        let watch = Watch(Service(id: "docker:/a:test", name: "test", kind: .docker, origin: "image"))
        var snapshot = Snapshot()
        XCTAssertEqual(snapshot.resolve(watch).state, .unknown)
        snapshot.docker = SourceScan(dockerEngine: "/b")
        XCTAssertEqual(snapshot.resolve(watch).state, .unknown)
        snapshot.docker = SourceScan(dockerEngine: "/a")
        XCTAssertEqual(snapshot.resolve(watch).state, .offline)
    }

    func testStatsRequireTwoValidSamples() throws {
        func stats(_ cpu: Int, _ system: Int) throws -> ContainerStats {
            let json = """
            {"cpu_stats":{"cpu_usage":{"total_usage":\(cpu)},"system_cpu_usage":\(system),"online_cpus":4},
             "memory_stats":{"usage":8192,"stats":{"inactive_file":2048}}}
            """
            return try JSONDecoder().decode(ContainerStats.self, from: Data(json.utf8))
        }
        let a = try stats(20, 100), b = try stats(30, 200)
        XCTAssertNil(a.percent(since: nil))
        XCTAssertEqual(b.percent(since: a.cpu_stats), 40)
        XCTAssertNil(a.percent(since: b.cpu_stats))
        XCTAssertEqual(b.memory, 6144)
    }

    @MainActor
    func testWatchlistAddEditRemoveAndReload() throws {
        let suite = "ApfelLeitstelleTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = Monitor(defaults: defaults)
        let s = Service(id: "native:test", name: "Test", kind: .background, origin: "/bin/test")
        a.add(s)
        a.add(s)
        XCTAssertEqual(a.watches.count, 1)
        var watch = try XCTUnwrap(a.watches.first)
        watch.label = "My server"
        watch.address = "https://localhost:9443"
        a.update(watch)
        let b = Monitor(defaults: defaults)
        XCTAssertEqual(b.watches, [watch])
        XCTAssertNotNil(Watch.webURL(watch.address))
        XCTAssertNil(Watch.webURL("file:///etc/hosts"))
        XCTAssertNil(Watch.webURL("https://user:password@localhost"))
        b.remove(watch)
        XCTAssertTrue(Monitor(defaults: defaults).watches.isEmpty)
    }

    func testLocalProcessResolvesWithResidentMemoryAndCPU() throws {
        let source = NativeSource()
        let initial = source.scan(watching: [])
        let sample = source.scan(watching: [])
        let pid = getpid()
        let a = try XCTUnwrap(initial.services.first { $0.pids.contains(pid) })
        let b = try XCTUnwrap(sample.services.first { $0.pids.contains(pid) })
        XCTAssertEqual(a.id, b.id)
        XCTAssertGreaterThan(try XCTUnwrap(b.memory), 0)
        XCTAssertNotNil(b.cpu)
        XCTAssertEqual(b.state, .running)
    }

    func testNativeWatchFollowsRestartAtSameExecutablePath() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("test-service")
        let sourceFile = directory.appendingPathComponent("service.c")
        try "#include <unistd.h>\nint main(void) { sleep(20); return 0; }\n"
            .write(to: sourceFile, atomically: true, encoding: .utf8)
        let compiler = LocalCommand.run("/usr/bin/xcrun", ["clang", sourceFile.path, "-o", executable.path], timeout: 30)
        XCTAssertTrue(compiler.ok, "The temporary test service must compile")
        func launch() throws -> Process {
            let process = Process()
            process.executableURL = executable
            try process.run()
            return process
        }
        func stop(_ process: Process) {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
        }
        let source = NativeSource()
        let first = try launch()
        defer { stop(first) }
        let running = source.scan(watching: [])
        let item = try XCTUnwrap(running.services.first { $0.pids.contains(first.processIdentifier) })
        let watch = Watch(item)
        stop(first)
        let offline = Snapshot(native: source.scan(watching: [watch.id]))
        XCTAssertEqual(offline.resolve(watch).state, .offline)
        let restarted = try launch()
        defer { stop(restarted) }
        let after = Snapshot(native: source.scan(watching: [watch.id]))
        let observed = after.native.services.first { $0.pids.contains(restarted.processIdentifier) }
        XCTAssertEqual(after.resolve(watch).state, .running, "Original \(watch.id), new \(observed?.id ?? "absent"), new process alive \(restarted.isRunning), source available \(after.native.available)")
        XCTAssertTrue(after.resolve(watch).pids.contains(restarted.processIdentifier))
    }

    func testLiveLoopbackListenerDiscovery() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if rc != 0 && [EPERM, EACCES].contains(errno) { throw XCTSkip("This environment restricts opening a local listener") }
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(listen(fd, 1), 0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
        }
        XCTAssertEqual(status, 0)
        let number = Int(UInt16(bigEndian: address.sin_port))
        let sample = NativeSource().scan(watching: [])
        let item = try XCTUnwrap(sample.services.first { $0.pids.contains(getpid()) })
        XCTAssertTrue(item.ports.contains { $0.host == "127.0.0.1" && $0.number == number })
    }
}
