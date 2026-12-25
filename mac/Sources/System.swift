import AppKit
import SystemConfiguration

// Readings taken straight from macOS. No third-party code, no private APIs.

struct CPULoad { var busy = 0.0, system = 0.0, total = 0.0 }

func cpuLoad() -> CPULoad {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
        }
    }
    let t = info.cpu_ticks   // user, system, idle, nice
    let busy = Double(t.0) + Double(t.1) + Double(t.3)
    return CPULoad(busy: busy, system: Double(t.1), total: busy + Double(t.2))
}

struct Memory {
    var app = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0
    var used: Double { app + wired + compressed }
    static let total = Double(ProcessInfo.processInfo.physicalMemory)
}

func readMemory() -> Memory {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &stats) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    let page = Double(getpagesize())
    return Memory(app: (Double(stats.internal_page_count) - Double(stats.purgeable_count)) * page,
                  wired: Double(stats.wire_count) * page,
                  compressed: Double(stats.compressor_page_count) * page,
                  cached: (Double(stats.external_page_count) + Double(stats.purgeable_count)) * page)
}

func memoryPressure() -> String {
    var level: Int32 = 0
    var size = MemoryLayout<Int32>.size
    sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
    return level >= 4 ? "Critical" : level >= 2 ? "Warning" : "Normal"
}

func readDisk() -> (free: Double, total: Double) {
    let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
    let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys)
    return (Double(values?.volumeAvailableCapacityForImportantUsage ?? 0), Double(values?.volumeTotalCapacity ?? 1))
}

/// Calls `body` for every network interface address.
private func forEachInterface(_ body: (ifaddrs) -> Void) {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0 else { return }
    defer { freeifaddrs(head) }
    var pointer = head
    while let entry = pointer?.pointee {
        body(entry)
        pointer = entry.ifa_next
    }
}

/// Bytes received and sent per physical interface, so VPN traffic isn't counted twice.
func trafficCounters() -> [String: (UInt32, UInt32)] {
    var result: [String: (UInt32, UInt32)] = [:]
    forEachInterface { entry in
        let name = String(cString: entry.ifa_name)
        guard name.hasPrefix("en"), entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = entry.ifa_data else { return }
        let stats = data.assumingMemoryBound(to: if_data.self).pointee
        result[name] = (stats.ifi_ibytes, stats.ifi_obytes)
    }
    return result
}

struct LocalNetwork: Equatable {
    var kind = "Offline", device = "—", router = "—", interface = ""
}

func readLocalNetwork() -> LocalNetwork {
    var network = LocalNetwork()
    guard let store = SCDynamicStoreCreate(nil, "NetSpeed" as CFString, nil, nil),
          let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
          let primary = global["PrimaryInterface"] as? String else { return network }
    network.interface = primary
    network.router = global["Router"] as? String ?? "—"
    let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
    let match = all.first { SCNetworkInterfaceGetBSDName($0) as String? == primary }
    network.kind = match.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? }
        ?? (primary.hasPrefix("utun") ? "VPN" : primary)
    forEachInterface { entry in
        guard String(cString: entry.ifa_name) == primary, let address = entry.ifa_addr,
              address.pointee.sa_family == UInt8(AF_INET) else { return }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        network.device = String(cString: host)
    }
    return network
}

struct AppUsage: Identifiable {
    let id: pid_t
    let name: String
    let icon: NSImage
    let cpu: Double
    let memory: Double
    var app: NSRunningApplication? = nil   // nil for sample data
}

/// CPU and memory for every open app, including its helper processes.
func readApps() -> [AppUsage] {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-Ao", "%cpu=,rss=,comm="]
    task.standardOutput = pipe
    guard (try? task.run()) != nil else { return [] }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let rows = output.split(separator: "\n").compactMap { line -> (cpu: Double, bytes: Double, path: String)? in
        let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard fields.count == 3, let cpu = Double(fields[0]), let kilobytes = Double(fields[1]) else { return nil }
        return (cpu, kilobytes * 1024, String(fields[2]))
    }
    return NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && $0 != NSRunningApplication.current }
        .compactMap { app in
            guard let path = app.bundleURL?.path else { return nil }
            let own = rows.filter { $0.path.hasPrefix(path + "/") }
            return AppUsage(id: app.processIdentifier, name: app.localizedName ?? "App", icon: app.icon ?? NSImage(),
                            cpu: own.reduce(0) { $0 + $1.cpu }, memory: own.reduce(0) { $0 + $1.bytes }, app: app)
        }
}

// MARK: - Formatting

func gigabytes(_ bytes: Double) -> String { String(format: "%.1f GB", bytes / 1_073_741_824) }

func fileSize(_ bytes: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

/// A transfer speed, in bytes or bits per second.
func speed(_ bytesPerSecond: Double, bits: Bool) -> String {
    let value = bits ? bytesPerSecond * 8 : bytesPerSecond
    let unit = bits ? "b/s" : "B/s"
    if value < 1_000_000 { return String(format: "%.0f K%@", value / 1000, unit) }
    return String(format: "%.1f M%@", value / 1_000_000, unit)
}
