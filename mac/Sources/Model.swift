import AppKit
import ServiceManagement

enum Setting {
    static let interval = "interval", bits = "bits", publicIP = "publicIP", appearance = "appearance"
    static let barDownload = "barDownload", barUpload = "barUpload", barCPU = "barCPU", barMemory = "barMemory"
    static let barGPU = "barGPU", barDisk = "barDisk", barCountry = "barCountry", autoUpdate = "autoUpdate"
    static let showNetwork = "showNetwork", showSpeedTest = "showSpeedTest", showMemory = "showMemory", showApps = "showApps"
    static let cleanerAge = "cleanerAge", screenTime = "screenTime"

    static func register() {
        UserDefaults.standard.register(defaults: [screenTime: true, interval: 3, bits: false, publicIP: true, appearance: 0, cleanerAge: 3,
                                                   barDownload: true, barUpload: true, barCPU: false, barMemory: false,
                                                   barGPU: false, barDisk: false, barCountry: false, autoUpdate: true,
                                                   showNetwork: true, showSpeedTest: true, showMemory: true, showApps: true])
    }
}

struct PublicAddress: Equatable {
    var ip: String
    var countryCode: String
    var country: String { Locale.current.localizedString(forRegionCode: countryCode) ?? countryCode }
    var flag: String {
        String(String.UnicodeScalarView(countryCode.uppercased().unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }))
    }
}

struct SpeedResult {
    var download: Double, upload: Double   // bits per second
    var ping: Double                       // milliseconds
    var responsiveness: Double             // round trips per minute under load
    var date: Date
}

final class Model: ObservableObject {
    @Published var cpu = 0.0
    @Published var systemCPU = 0.0
    @Published var memory = readMemory()
    @Published var disk = readDisk()
    @Published var download = 0.0
    @Published var upload = 0.0
    @Published var cpuHistory = [Double](repeating: 0, count: 60)
    @Published var downloadHistory = [Double](repeating: 0, count: 60)
    @Published var uploadHistory = [Double](repeating: 0, count: 60)
    @Published var totalDownload = 0.0
    @Published var totalUpload = 0.0
    @Published var apps: [AppUsage] = []
    @Published var network = LocalNetwork()
    @Published var publicAddress: PublicAddress?
    @Published var lookingUp = false
    @Published var speedResult: SpeedResult?
    @Published var testStarted: Date?
    @Published var testError: String?
    @Published var freeing = false
    @Published var freeMessage: String?
    @Published var gpu = GPUStats()
    @Published var gpuHistory = [Double](repeating: 0, count: 60)
    @Published var displays: [Display] = []
    @Published var categories: [CleanCategory] = []
    @Published var scanning = false
    @Published var cleanMessage: String?
    @Published var page = 0
    @Published var hardware = Hardware.quick()
    @Published var coreLoads: [Double] = []
    @Published var volumes: [Volume] = []
    @Published var battery: Battery?
    @Published var swap = 0.0
    @Published var loadAverages = "—"
    @Published var thermal = "—"
    private var lastCores = coreTicks()
    private var readHardwareDetails = false
    let screen: ScreenTime
    private var readingApps = false

    init(screen: ScreenTime = ScreenTime()) { self.screen = screen }

    /// Heavier readings only run while the panel or window is on screen.
    var isVisible: () -> Bool = { false }

    private var lastCPU = cpuLoad()
    private var lastTraffic = trafficCounters()
    private var lastDate = Date()
    private var lookupDate = Date.distantPast
    private var speedTest: Process?

    func tick() {
        let load = cpuLoad(), traffic = trafficCounters(), now = Date()
        let seconds = max(0.1, now.timeIntervalSince(lastDate))
        let span = max(1, load.total - lastCPU.total)
        var received = 0.0, sent = 0.0
        for (name, value) in traffic {
            guard let old = lastTraffic[name] else { continue }
            received += Double(value.0 &- old.0)   // counters are 32-bit and wrap
            sent += Double(value.1 &- old.1)
        }
        let cpuNow = 100 * (load.busy - lastCPU.busy) / span
        let systemNow = 100 * (load.system - lastCPU.system) / span
        lastCPU = load; lastTraffic = traffic; lastDate = now

        if UserDefaults.standard.bool(forKey: Setting.screenTime) {
            screen.record(longestGap: Double(max(1, UserDefaults.standard.integer(forKey: Setting.interval))) * 2 + 5)
        }
        cpu = cpuNow; systemCPU = systemNow
        download = received / seconds; upload = sent / seconds
        totalDownload += received; totalUpload += sent
        cpuHistory = Array(cpuHistory.dropFirst()) + [cpu]
        downloadHistory = Array(downloadHistory.dropFirst()) + [download]
        uploadHistory = Array(uploadHistory.dropFirst()) + [upload]
        if isVisible() || UserDefaults.standard.bool(forKey: Setting.barGPU) {
            gpu = readGPU()
            gpuHistory = Array(gpuHistory.dropFirst()) + [gpu.device]
        }
        if isVisible() { refresh() }
    }

    /// Per-core load and the other readings on the This Mac page.
    private func refreshDevice() {
        let cores = coreTicks()
        if cores.count == lastCores.count {
            let loads = zip(cores, lastCores).map { now, old in 100 * (now.busy - old.busy) / max(1, now.total - old.total) }
            // Opening the panel can ask twice within a moment; keep the earlier sample until time has passed.
            if zip(cores, lastCores).contains(where: { $0.total - $1.total > 20 }) { coreLoads = loads; lastCores = cores }
        }
        swap = swapUsed()
        loadAverages = loadAverage()
        thermal = thermalState()
        battery = readBattery()
        guard !readHardwareDetails else { return }
        readHardwareDetails = true
        let known = hardware
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let detailed = known.detailed()
            DispatchQueue.main.async { self?.hardware = detailed }
        }
    }

    func refresh() {
        memory = readMemory()
        readSlowThings()
        refreshDevice()
        gpu = readGPU()
        displays = readDisplays()
        let current = readLocalNetwork()
        let changed = current != network
        network = current
        if changed || Date().timeIntervalSince(lookupDate) > 600 { lookUpPublicAddress() }
    }

    /// The app list and free space take a moment to read, so that happens off the main thread.
    private func readSlowThings() {
        guard !readingApps else { return }
        readingApps = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let apps = readApps(), disk = readDisk(), volumes = readVolumes()
            DispatchQueue.main.async {
                self?.apps = apps
                self?.disk = disk
                self?.volumes = volumes
                self?.readingApps = false
            }
        }
    }

    /// Asks Cloudflare which public IP and country this connection comes from. Can be switched off in Settings.
    func lookUpPublicAddress() {
        guard UserDefaults.standard.bool(forKey: Setting.publicIP) else { publicAddress = nil; return }
        guard !lookingUp, let url = URL(string: "https://www.cloudflare.com/cdn-cgi/trace") else { return }
        lookingUp = true
        lookupDate = Date()
        URLSession(configuration: .ephemeral).dataTask(with: url) { [weak self] data, _, _ in
            var fields: [String: String] = [:]
            for line in String(decoding: data ?? Data(), as: UTF8.self).split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 { fields[String(parts[0])] = String(parts[1]) }
            }
            DispatchQueue.main.async {
                self?.lookingUp = false
                self?.publicAddress = fields["ip"].map { PublicAddress(ip: $0, countryCode: fields["loc"] ?? "") }
            }
        }.resume()
    }

    // MARK: Speed test (uses Apple's built-in networkQuality tool)

    func startSpeedTest() {
        guard speedTest == nil else { return }
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
        task.arguments = ["-c"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        testError = nil
        do { try task.run() } catch { testError = "Speed test couldn't start."; return }
        speedTest = task
        testStarted = Date()
        DispatchQueue.global().async { [weak self] in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            DispatchQueue.main.async {
                guard let self, self.speedTest === task else { return }   // cancelled
                self.speedTest = nil
                self.testStarted = nil
                if let json, let down = json["dl_throughput"] as? Double, let up = json["ul_throughput"] as? Double {
                    self.speedResult = SpeedResult(download: down, upload: up, ping: json["base_rtt"] as? Double ?? 0,
                                                   responsiveness: json["responsiveness"] as? Double ?? 0, date: Date())
                } else {
                    self.testError = "Speed test failed. Check your connection and try again."
                }
            }
        }
    }

    /// Forgets the last result, so the card is empty again.
    func clearSpeedTest() {
        speedResult = nil
        testError = nil
    }

    func cancelSpeedTest() {
        speedTest?.terminate()
        speedTest = nil
        testStarted = nil
    }

    // MARK: Actions

    /// Runs Apple's `purge`, which empties the file cache. macOS asks for an administrator password.
    func freeMemory() {
        guard !freeing else { return }
        freeing = true
        freeMessage = nil
        let before = readMemory().cached
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", "do shell script \"/usr/sbin/purge\" with prompt \"NetSpeed wants to clear cached files from memory.\" with administrator privileges"]
        task.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                guard let self else { return }
                self.freeing = false
                self.memory = readMemory()
                self.freeMessage = finished.terminationStatus == 0
                    ? "Cleared \(gigabytes(max(0, before - self.memory.cached))) of cached files."
                    : "Cancelled. Nothing was cleared."
            }
        }
        do { try task.run() } catch { freeing = false; freeMessage = "Couldn't start." }
    }

    // MARK: Temporary file cleaner

    func scanTemporaryFiles() {
        guard !scanning else { return }
        scanning = true
        cleanMessage = nil
        let rules = CleanerRules.current(minimumAgeDays: UserDefaults.standard.integer(forKey: Setting.cleanerAge))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = rules.scan()
            DispatchQueue.main.async {
                self?.categories = found
                self?.scanning = false
            }
        }
    }

    /// Scans again first, so files an app started using since the last scan are left alone.
    func cleanTemporaryFiles() {
        guard !scanning else { return }
        scanning = true
        let chosen = Set(categories.filter(\.selected).map(\.id))
        let rules = CleanerRules.current(minimumAgeDays: UserDefaults.standard.integer(forKey: Setting.cleanerAge))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var fresh = rules.scan()
            for index in fresh.indices { fresh[index].selected = chosen.contains(fresh[index].id) }
            let done = CleanerRules.clean(fresh)
            DispatchQueue.main.async {
                self?.scanning = false
                self?.categories = []
                self?.cleanMessage = done.moved == 0 ? "Nothing needed cleaning."
                    : "Moved \(done.moved) files (\(fileSize(Double(done.bytes)))) to the Trash. Empty the Trash to get the space back."
            }
        }
    }

    var launchesAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSSound.beep()
            }
            objectWillChange.send()
        }
    }
}
