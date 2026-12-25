import AppKit
import SystemConfiguration

/// Facts about this Mac that don't change while the app runs.
struct Hardware {
    struct Core { let id: Int; let efficiency: Bool }

    var name = "This Mac"
    var model = "Mac", identifier = "—", modelNumber = "—", serial = "—"
    var chip = "—", memoryType = "—", gpuCores = 0, metal = "—"
    var system = "—", kernel = "—"
    var cores: [Core] = []
    var booted = Date()

    var performanceCores: [Core] { cores.filter { !$0.efficiency } }
    var efficiencyCores: [Core] { cores.filter(\.efficiency) }
    var summary: String { "\(model), \(chip), \(String(format: "%.0f GB", Memory.total / 1_073_741_824))" }

    /// Everything that can be read instantly.
    static func quick() -> Hardware {
        var hardware = Hardware()
        hardware.name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "This Mac"
        hardware.identifier = sysctlText("hw.model")
        hardware.chip = sysctlText("machdep.cpu.brand_string")
        let version = ProcessInfo.processInfo.operatingSystemVersion
        hardware.system = "macOS \(version.majorVersion).\(version.minorVersion)"
            + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "") + " (\(sysctlText("kern.osversion")))"
        hardware.kernel = "Darwin \(sysctlText("kern.osrelease"))"
        var boot = timeval(), size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 { hardware.booted = Date(timeIntervalSince1970: Double(boot.tv_sec)) }
        hardware.cores = readCores()
        return hardware
    }

    /// Adds the details only `system_profiler` knows. Takes under a second, so call it off the main thread.
    func detailed() -> Hardware {
        var hardware = self
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["-json", "SPHardwareDataType", "SPMemoryDataType", "SPDisplaysDataType"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return hardware }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        func first(_ key: String) -> [String: Any] { (root?[key] as? [[String: Any]])?.first ?? [:] }
        let machine = first("SPHardwareDataType"), memory = first("SPMemoryDataType"), graphics = first("SPDisplaysDataType")
        hardware.model = machine["machine_name"] as? String ?? hardware.model
        hardware.modelNumber = machine["model_number"] as? String ?? "—"
        hardware.serial = machine["serial_number"] as? String ?? "—"
        hardware.memoryType = [memory["dimm_type"], memory["dimm_manufacturer"]].compactMap { $0 as? String }.joined(separator: ", ")
        if hardware.memoryType.isEmpty { hardware.memoryType = "—" }
        hardware.gpuCores = Int(graphics["sppci_cores"] as? String ?? "") ?? 0
        if let family = graphics["spdisplays_mtlgpufamilysupport"] as? String {
            hardware.metal = "Metal " + family.replacingOccurrences(of: "spdisplays_metal", with: "")
        }
        return hardware
    }
}

private func sysctlText(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return "—" }
    var buffer = [CChar](repeating: 0, count: size)
    sysctlbyname(name, &buffer, &size, nil, 0)
    return String(cString: buffer)
}

/// Which logical processor is a performance core and which an efficiency core, from the device tree.
private func readCores() -> [Hardware.Core] {
    var cores: [Hardware.Core] = []
    let parent = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
    if parent != 0 {
        var children = io_iterator_t()
        if IORegistryEntryGetChildIterator(parent, kIODeviceTreePlane, &children) == KERN_SUCCESS {
            while case let child = IOIteratorNext(children), child != 0 {
                func property(_ key: String) -> Any? {
                    IORegistryEntryCreateCFProperty(child, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                }
                let type = (property("cluster-type") as? Data).map { String(decoding: $0.prefix(1), as: UTF8.self) }
                let raw = property("logical-cpu-id")
                let id = (raw as? NSNumber)?.intValue
                    ?? (raw as? Data).map { $0.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) } }
                if let type, let id { cores.append(Hardware.Core(id: id, efficiency: type == "E")) }
                IOObjectRelease(child)
            }
            IOObjectRelease(children)
        }
        IOObjectRelease(parent)
    }
    if cores.count != ProcessInfo.processInfo.processorCount {
        cores = (0..<ProcessInfo.processInfo.processorCount).map { Hardware.Core(id: $0, efficiency: false) }
    }
    return cores.sorted { $0.id < $1.id }
}

/// Busy and total ticks for every logical processor.
func coreTicks() -> [(busy: Double, total: Double)] {
    var count = natural_t(0), info: processor_info_array_t?, length = mach_msg_type_number_t(0)
    guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &length) == KERN_SUCCESS,
          let info else { return [] }
    defer {
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(length) * vm_size_t(MemoryLayout<integer_t>.size))
    }
    return (0..<Int(count)).map { core in
        let base = core * Int(CPU_STATE_MAX)
        func tick(_ state: Int32) -> Double { Double(UInt32(bitPattern: info[base + Int(state)])) }
        let busy = tick(CPU_STATE_USER) + tick(CPU_STATE_SYSTEM) + tick(CPU_STATE_NICE)
        return (busy, busy + tick(CPU_STATE_IDLE))
    }
}

struct Volume: Identifiable {
    var id: String { name }
    let name: String, format: String
    let free: Double, total: Double
}

/// Drives in this Mac or plugged into it. Network shares are left out.
func readVolumes() -> [Volume] {
    let keys: [URLResourceKey] = [.volumeNameKey, .volumeLocalizedFormatDescriptionKey, .volumeTotalCapacityKey,
                                  .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey]
    let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
    return urls.compactMap { url in
        guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsLocal == true,
              let total = values.volumeTotalCapacity, total > 0 else { return nil }
        let important = Double(values.volumeAvailableCapacityForImportantUsage ?? 0)
        return Volume(name: values.volumeName ?? url.lastPathComponent, format: values.volumeLocalizedFormatDescription ?? "—",
                      free: important > 0 ? important : Double(values.volumeAvailableCapacity ?? 0), total: Double(total))
    }
}

func swapUsed() -> Double {
    var usage = xsw_usage(), size = MemoryLayout<xsw_usage>.size
    return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? Double(usage.xsu_used) : 0
}

func loadAverage() -> String {
    var values = [Double](repeating: 0, count: 3)
    guard getloadavg(&values, 3) == 3 else { return "—" }
    return values.map { String(format: "%.2f", $0) }.joined(separator: "   ")
}

func thermalState() -> String {
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: return "Normal"
    case .fair: return "Warm"
    case .serious: return "Hot"
    case .critical: return "Very hot"
    @unknown default: return "—"
    }
}

func uptime(since date: Date) -> String {
    let minutes = max(0, Int(Date().timeIntervalSince(date)) / 60)
    let days = minutes / 1440, hours = minutes % 1440 / 60
    if days > 0 { return "\(days) d \(hours) h" }
    return "\(hours) h \(minutes % 60) m"
}

/// Battery facts, or nil on a desktop Mac.
struct Battery {
    var charge = 0, cycles = 0, health = 0
    var charging = false, pluggedIn = false
}

func readBattery() -> Battery? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    func number(_ key: String) -> Int {
        (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? 0
    }
    let design = number("DesignCapacity")
    return Battery(charge: number("CurrentCapacity"), cycles: number("CycleCount"),
                   health: design > 0 ? min(100, number("AppleRawMaxCapacity") * 100 / design) : 0,
                   charging: number("IsCharging") != 0, pluggedIn: number("ExternalConnected") != 0)
}
