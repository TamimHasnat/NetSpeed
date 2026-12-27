import SwiftUI

/// A compact panel under the menu bar icon, and the full dashboard (sidebar and pages) in the app window.
struct Dashboard: View {
    @ObservedObject var model: Model
    var inWindow = false
    var openPage: (Int) -> Void = { _ in }
    var apply: () -> Void = {}

    @AppStorage(Setting.bits) var bits = false
    @AppStorage(Setting.publicIP) var showPublicIP = true
    @AppStorage(Setting.showNetwork) var showNetwork = true
    @AppStorage(Setting.showSpeedTest) var showSpeedTest = true
    @AppStorage(Setting.showMemory) var showMemory = true
    @AppStorage(Setting.showApps) var showApps = true
    @AppStorage(Setting.cleanerAge) var cleanerAge = 3
    @StateObject var sortByCPU = Box(false)
    @StateObject var search = Box("")
    @StateObject var confirming = Box<pid_t?>(nil)
    @StateObject var showSerial = Box(false)
    @ObservedObject var updates = UpdateState.shared

    /// Sidebar order; the number is the page's id.
    private let pages = [(0, "Overview", "square.grid.2x2"), (5, "This Mac", "desktopcomputer"), (1, "Screen time", "hourglass"),
                         (2, "GPU", "cpu"), (3, "Cleaner", "sparkles"), (4, "Settings", "gearshape")]

    var body: some View {
        if inWindow { fullView } else { compactPanel }
    }

    private var compactPanel: some View {
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.hardware.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(model.hardware.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text("Up \(uptime(since: model.hardware.booted))").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
            overview
            HStack(spacing: 8) {
                Button("Full view") { openPage(0) }.buttonStyle(.primary)
                Button("This Mac") { openPage(5) }.buttonStyle(.push)
                Button("Screen time") { openPage(1) }.buttonStyle(.push)
                Button("Cleaner") { openPage(3) }.buttonStyle(.push)
                Spacer()
                if updates.available == nil {
                    Button("Check for updates", action: update).buttonStyle(.push)
                } else {
                    Button(updateTitle, action: update).buttonStyle(.primary)
                }
                Button("Quit NetSpeed") { NSApp.terminate(nil) }.buttonStyle(.push)
            }
        }
        .padding(14)
        .frame(width: 704)
    }

    private var fullView: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.hairline).frame(width: 1)
            ScrollView {
                Group {
                    switch model.page {
                    case 1: screenTimePage
                    case 2: gpuPage
                    case 3: cleanerPage
                    case 4: SettingsPage(model: model, apply: apply)
                    case 5: devicePage
                    default: overview
                    }
                }
                .padding(16)
            }
            .frame(width: 752)
        }
        .frame(width: 945, height: 600)
    }

    private var updateTitle: String {
        updates.available.map { "Update to \(Updater.name($0))" } ?? "Check for updates"
    }

    private func update() { Task { @MainActor in await Updater.check(asked: true) } }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.hardware.name).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Text(model.hardware.model).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.bottom, 12)
            ForEach(pages, id: \.0) { id, title, symbol in
                SidebarRow(title: title, symbol: symbol, selected: model.page == id) {
                    model.page = id
                    if id == 3 && model.categories.isEmpty { model.scanTemporaryFiles() }
                }
            }
            Spacer()
            SidebarRow(title: updates.available.map { "Update \(Updater.name($0))" } ?? "Check updates", symbol: "arrow.down.circle", selected: updates.available != nil, action: update)
            Text("Version \(Updater.name(Updater.build))").font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.bottom, 8)
            SidebarRow(title: "Activity Monitor", symbol: "waveform.path.ecg", selected: false) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
            SidebarRow(title: "Quit NetSpeed", symbol: "power", selected: false) { NSApp.terminate(nil) }
        }
        .padding(10)
        .frame(width: 192)
        .background(Color.surface)
    }

    var overview: some View {
        VStack(spacing: 14) {
            summary
            let left = showNetwork || showSpeedTest, right = showMemory || showApps
            if left || right {
                HStack(alignment: .top, spacing: 14) {
                    if left {
                        VStack(spacing: 14) {
                            if showNetwork { network }
                            if showSpeedTest { speedTest }
                        }
                        .frame(width: right ? 300 : nil)
                    }
                    if right {
                        VStack(spacing: 14) {
                            if showMemory { memory }
                            if showApps { applications }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    // MARK: GPU

    var gpuPage: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                SectionTitle(model.gpu.cores > 0 ? "\(model.gpu.name), \(model.gpu.cores)-core GPU" : model.gpu.name)
                Group_ {
                    HStack(spacing: 0) {
                        gauge("Device", model.gpu.device, "Overall load")
                        divider
                        gauge("Renderer", model.gpu.renderer, "Shading pixels")
                        divider
                        gauge("Tiler", model.gpu.tiler, "Processing geometry")
                        divider
                        metric("Graphics memory", gigabytes(model.gpu.memory), "of \(gigabytes(Memory.total)) shared") {
                            meter(model.gpu.memory / Memory.total)
                        }
                    }
                }
            }
            VStack(spacing: 6) {
                SectionTitle("GPU history")
                Group_ { LineChart(values: model.gpuHistory, ceiling: 100, color: .accentColor).frame(height: 150).padding(12) }
            }
            VStack(spacing: 6) {
                SectionTitle("Displays")
                Group_ {
                    ForEach(model.displays) { display in
                        if display.id > 0 { Divided() }
                        InfoRow(label: display.name, value: display.detail)
                    }
                }
            }
            if !model.gpu.available {
                Text("This Mac's graphics driver doesn't report usage.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func gauge(_ title: String, _ percent: Double, _ note: String) -> some View {
        metric(title, String(format: "%.0f%%", percent), note) { meter(percent / 100) }
    }

    // MARK: Cleaner

    var cleanerPage: some View {
        let selected = model.categories.filter(\.selected)
        let total = selected.reduce(Int64(0)) { $0 + $1.bytes }
        return VStack(spacing: 14) {
            VStack(spacing: 6) {
                SectionTitle(title: "Temporary files") {
                    Picker("Older than", selection: $cleanerAge) {
                        Text("Older than 1 day").tag(1)
                        Text("Older than 3 days").tag(3)
                        Text("Older than 7 days").tag(7)
                        Text("Older than 30 days").tag(30)
                    }
                    .labelsHidden().fixedSize().controlSize(.small).pointerStyle(.link)
                    Button(model.scanning ? "Working…" : "Scan") { model.scanTemporaryFiles() }
                        .buttonStyle(.primary).disabled(model.scanning)
                }
                Group_ {
                    if model.categories.isEmpty {
                        Text(model.cleanMessage ?? (model.scanning ? "Looking for temporary files…" : "Scan to see what can be removed. Nothing is touched until you choose Clean."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 90).padding(12)
                    } else {
                        ForEach(model.categories.indices, id: \.self) { index in
                            let category = model.categories[index]
                            if index > 0 { Divided() }
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { model.categories.indices.contains(index) && model.categories[index].selected },
                                    set: { if model.categories.indices.contains(index) { model.categories[index].selected = $0 } }))
                                    .labelsHidden().toggleStyle(.checkbox).pointerStyle(.link)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(category.title).font(.system(size: 12, weight: .medium))
                                    Text(category.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([category.root]) }.buttonStyle(.push)
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(fileSize(Double(category.bytes))).font(.system(size: 12, weight: .medium))
                                    Text("\(category.files.count) files").font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                .monospacedDigit().frame(width: 90, alignment: .trailing)
                            }
                            .padding(.horizontal, 12).frame(height: 46)
                        }
                    }
                }
                if !model.categories.isEmpty {
                    HStack {
                        Text("\(fileSize(Double(total))) selected. Files go to the Trash, so you can restore them.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Clean selected") { confirmClean(total) }.buttonStyle(.primary)
                            .disabled(model.scanning || total == 0)
                    }
                }
            }
            VStack(spacing: 6) {
                SectionTitle("What is never touched")
                Group_ {
                    InfoRow(label: "Files in use by any app", value: "Skipped")
                    Divided()
                    InfoRow(label: "Folders of running apps", value: "Skipped")
                    Divided()
                    InfoRow(label: "Apple's own caches", value: "Skipped")
                    Divided()
                    InfoRow(label: "Recently changed files", value: "Skipped")
                    Divided()
                    InfoRow(label: "Documents, downloads, photos, settings", value: "Never scanned")
                }
            }
            memory
        }
    }

    private func confirmClean(_ total: Int64) {
        let alert = NSAlert()
        alert.messageText = "Move \(fileSize(Double(total))) of temporary files to the Trash?"
        alert.informativeText = "Running apps and files in use are left alone."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.cleanTemporaryFiles() }
    }

    // MARK: Summary strip

    private var summary: some View {
        Group_ {
            HStack(spacing: 0) {
                metric("Processor", String(format: "%.0f%%", model.cpu), String(format: "%.0f%% system", model.systemCPU)) {
                    LineChart(values: model.cpuHistory, ceiling: 100, color: .accentColor)
                }
                divider
                metric("Memory", String(format: "%.0f%%", 100 * model.memory.used / Memory.total), "\(gigabytes(model.memory.used)) used") {
                    meter(model.memory.used / Memory.total)
                }
                divider
                metric("Storage", String(format: "%.0f%%", 100 * (1 - model.disk.free / model.disk.total)), "\(fileSize(model.disk.free)) free") {
                    meter(1 - model.disk.free / model.disk.total)
                }
                divider
                metric("Internet", speed(model.download, bits: bits), "\(speed(model.upload, bits: bits)) up") {
                    LineChart(values: model.downloadHistory,
                              ceiling: max(50_000, model.downloadHistory.max() ?? 0), color: .received)
                }
                divider
                metric("Screen time", duration(model.screen.today.total), "today") {
                    meter(min(1, model.screen.today.total / 28_800), calm: true)
                }
            }
        }
    }

    var divider: some View { Rectangle().fill(Color.hairline).frame(width: 1, height: 70) }

    private func meter(_ fraction: Double, calm: Bool = false) -> some View {
        SegmentBar(parts: [(fraction, calm ? .accentColor : .level(fraction))]).frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func metric<Chart: View>(_ title: String, _ value: String, _ note: String, @ViewBuilder chart: () -> Chart) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            chart().frame(height: 22)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Network

    private var network: some View {
        VStack(spacing: 6) {
            SectionTitle(title: "Network") {
                Button { model.refresh(); model.lookUpPublicAddress() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.push)
                    .help("Refresh network details")
            }
            Group_ {
                InfoRow(label: "Connection", value: model.network.kind)
                Divided()
                InfoRow(label: "Device IP", value: model.network.device, copy: model.network.device)
                Divided()
                InfoRow(label: "Router", value: model.network.router, copy: model.network.router)
                Divided()
                if showPublicIP {
                    InfoRow(label: "Public IP",
                            value: model.publicAddress?.ip ?? (model.lookingUp ? "Looking up…" : "Unavailable"),
                            copy: model.publicAddress?.ip)
                    Divided()
                    InfoRow(label: "Country",
                            value: model.publicAddress.map { "\($0.flag)  \($0.country)" } ?? "—")
                } else {
                    InfoRow(label: "Public IP", value: "Turned off in Settings")
                }
                Divided()
                InfoRow(label: "Since launch",
                        value: "↓ \(fileSize(model.totalDownload))   ↑ \(fileSize(model.totalUpload))")
            }
        }
    }

    private var speedTest: some View {
        VStack(spacing: 6) {
            SectionTitle(title: "Speed test") {
                if model.testStarted == nil {
                    if model.speedResult != nil || model.testError != nil {
                        Button("Clear") { model.clearSpeedTest() }.buttonStyle(.push)
                    }
                    Button(model.speedResult == nil ? "Start test" : "Test again") { model.startSpeedTest() }.buttonStyle(.primary)
                } else {
                    Button("Cancel") { model.cancelSpeedTest() }.buttonStyle(.push)
                }
            }
            Group_ {
                HStack(spacing: 0) {
                    result("Download", model.speedResult?.download, .received)
                    Rectangle().fill(Color.hairline).frame(width: 1, height: 44)
                    result("Upload", model.speedResult?.upload, .sent)
                }
                .opacity(model.testStarted == nil ? 1 : 0.35)
                Divided()
                Group {
                    if let started = model.testStarted {
                        TimelineView(.periodic(from: started, by: 1)) { context in
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Testing, about 30 to 60 seconds (\(Int(context.date.timeIntervalSince(started))) s)")
                            }
                        }
                    } else if let error = model.testError {
                        Text(error)
                    } else if let result = model.speedResult {
                        Text(String(format: "Ping %.0f ms, %.0f RPM, tested ", result.ping, result.responsiveness)
                             + result.date.formatted(date: .omitted, time: .shortened))
                    } else {
                        Text("Uses Apple's test. It can transfer 1 GB or more.")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 32)
            }
        }
    }

    private func result(_ title: String, _ bitsPerSecond: Double?, _ color: Color) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(bitsPerSecond.map { String(format: "%.0f", $0 / 1_000_000) } ?? "—")
                    .font(.system(size: 26, weight: .medium)).monospacedDigit()
                Text("Mbps").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    // MARK: Memory

    private var memory: some View {
        VStack(spacing: 6) {
            SectionTitle(title: "Memory") {
                Text("Pressure: \(memoryPressure().lowercased())").font(.system(size: 11)).foregroundStyle(.secondary)
                Button(model.freeing ? "Waiting…" : "Free up memory") { model.freeMemory() }
                    .buttonStyle(.push)
                    .disabled(model.freeing)
                    .help("Clears cached files from memory. Apps stay open. Needs your password.")
            }
            Group_ {
                VStack(spacing: 10) {
                    SegmentBar(parts: [(model.memory.app / Memory.total, .appMemory),
                                       (model.memory.wired / Memory.total, .wiredMemory),
                                       (model.memory.compressed / Memory.total, .compressedMemory)])
                    HStack {
                        legend("App", model.memory.app, .appMemory)
                        legend("Wired", model.memory.wired, .wiredMemory)
                        legend("Compressed", model.memory.compressed, .compressedMemory)
                        legend("Cached", model.memory.cached, Color.primary.opacity(0.25))
                    }
                    if let message = model.freeMessage {
                        Text(message).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
            }
        }
    }

    private func legend(_ title: String, _ bytes: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text(gigabytes(bytes)).font(.system(size: 12, weight: .medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Apps

    private var visibleApps: [AppUsage] {
        let found = model.apps
            .filter { search.value.isEmpty || $0.name.localizedCaseInsensitiveContains(search.value) }
            .sorted { sortByCPU.value ? $0.cpu > $1.cpu : $0.memory > $1.memory }
        // The panel stays compact: the six heaviest apps, or whatever the search finds.
        return inWindow ? found : Array(found.prefix(6))
    }

    private var applications: some View {
        VStack(spacing: 6) {
            SectionTitle(title: "Apps") {
                TextField("Search", text: $search.value).textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 140)
                Picker("Sort by", selection: $sortByCPU.value) {
                    Text("Memory").tag(false)
                    Text("CPU").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize().pointerStyle(.link)
            }
            Group_ {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(visibleApps) { usage in appRow(usage) }
                        if visibleApps.isEmpty {
                            Text(search.value.isEmpty ? "Reading apps…" : "No app matches “\(search.value)”.")
                                .font(.system(size: 12)).foregroundStyle(.secondary).padding(16)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 232)
            }
        }
    }

    private func appRow(_ usage: AppUsage) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: usage.icon).resizable().frame(width: 18, height: 18)
            Text(usage.name).lineLimit(1)
            Spacer(minLength: 6)
            Text(String(format: "%.1f%%", usage.cpu)).foregroundStyle(.secondary).lineLimit(1).fixedSize().frame(width: 48, alignment: .trailing)
            Text(gigabytes(usage.memory)).frame(width: 56, alignment: .trailing)
            if confirming.value == usage.id {
                Button("Confirm") { usage.app?.terminate(); confirming.value = nil }.buttonStyle(.destroy).fixedSize().frame(width: 72, alignment: .trailing)
            } else {
                Button("Quit") { confirming.value = usage.id }.buttonStyle(.push).fixedSize().frame(width: 72, alignment: .trailing)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .padding(.horizontal, 12)
        .frame(height: 32)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Show") { usage.app?.activate() }
            Button("Reveal in Finder") {
                if let url = usage.app?.bundleURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Divider()
            Button("Force Quit") { confirmForceQuit(usage) }
        }
    }

    private func confirmForceQuit(_ usage: AppUsage) {
        let alert = NSAlert()
        alert.messageText = "Force quit \(usage.name)?"
        alert.informativeText = "Unsaved changes in this app will be lost."
        alert.addButton(withTitle: "Force Quit").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { usage.app?.forceTerminate() }
    }
}

struct SidebarRow: View {
    let title: String, symbol: String
    let selected: Bool
    let action: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(title)
                Spacer()
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 10).frame(height: 30)
            .background(Color.primary.opacity(selected ? 0.10 : hover.value ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
        .pointerStyle(.link)
    }
}
