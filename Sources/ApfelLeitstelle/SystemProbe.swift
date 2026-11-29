import Darwin
import Foundation

struct CommandResult {
    let output: String
    let status: Int32
    let timedOut: Bool
    var ok: Bool { status == 0 && !timedOut }
}

enum LocalCommand {
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 5) -> CommandResult {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        // A monitor must always address the local engine selected by the provider.
        for key in ["DOCKER_CONTEXT", "DOCKER_HOST", "DOCKER_TLS_VERIFY", "DOCKER_CERT_PATH"] {
            environment.removeValue(forKey: key)
        }
        task.environment = environment
        do { try task.run() } catch { return CommandResult(output: "", status: -1, timedOut: false) }
        let deadline = DispatchTime.now() + timeout
        let timer = DispatchWorkItem {
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: deadline, execute: timer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        timer.cancel()
        return CommandResult(output: String(decoding: data, as: UTF8.self), status: task.terminationStatus,
                             timedOut: task.terminationReason == .uncaughtSignal)
    }
}

final class HostProbe {
    private var previous: [UInt32]?
    private let host = mach_host_self()
    deinit { mach_port_deallocate(mach_task_self_, host) }

    func sample() -> HostSample {
        var result = HostSample()
        var boot = timeval()
        var bootSize = MemoryLayout.size(ofValue: boot)
        if sysctlbyname("kern.boottime", &boot, &bootSize, nil, 0) == 0, boot.tv_sec > 0 {
            result.uptime = max(0, Date().timeIntervalSince1970 - Double(boot.tv_sec))
        }
        var cpu = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &cpu) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            let ticks = [cpu.cpu_ticks.0, cpu.cpu_ticks.1, cpu.cpu_ticks.2, cpu.cpu_ticks.3]
            if let previous {
                let delta = zip(ticks, previous).map { Double($0 &- $1) }
                let total = delta.reduce(0, +)
                if total > 0 { result.cpu = 1 - delta[Int(CPU_STATE_IDLE)] / total }
            }
            previous = ticks
        }
        var vm = vm_statistics64()
        count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let vmStatus = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if vmStatus == KERN_SUCCESS {
            // Physical pages backing anonymous memory, wired memory, and the compressor.
            let pages = UInt64(vm.internal_page_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
            let purgeable = min(pages, UInt64(vm.purgeable_count))
            result.memory = min(result.totalMemory, (pages - purgeable) * UInt64(vm_kernel_page_size))
        }
        let path = URL(fileURLWithPath: NSHomeDirectory())
        if let capacity = try? path.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]) {
            result.diskTotal = capacity.volumeTotalCapacity.flatMap { UInt64(exactly: $0) }
            result.diskFree = capacity.volumeAvailableCapacity.flatMap { UInt64(exactly: $0) }
        }
        return result
    }

    static func sysctlString(_ key: String) -> String? {
        var length = 0
        guard sysctlbyname(key, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: length)
        guard sysctlbyname(key, &bytes, &length, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }
}
