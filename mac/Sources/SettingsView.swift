import SwiftUI

/// Settings, as one page of the dashboard: two columns of switches.
struct SettingsPage: View {
    @ObservedObject var model: Model
    var apply: () -> Void

    @AppStorage(Setting.interval) private var interval = 3
    @AppStorage(Setting.bits) private var bits = false
    @AppStorage(Setting.publicIP) private var publicIP = true
    @AppStorage(Setting.appearance) private var appearance = 0
    @AppStorage(Setting.barDownload) private var barDownload = true
    @AppStorage(Setting.barUpload) private var barUpload = true
    @AppStorage(Setting.barCPU) private var barCPU = false
    @AppStorage(Setting.barMemory) private var barMemory = false
    @AppStorage(Setting.barGPU) private var barGPU = false
    @AppStorage(Setting.barDisk) private var barDisk = false
    @AppStorage(Setting.barCountry) private var barCountry = false
    @AppStorage(Setting.showNetwork) private var showNetwork = true
    @AppStorage(Setting.showSpeedTest) private var showSpeedTest = true
    @AppStorage(Setting.showMemory) private var showMemory = true
    @AppStorage(Setting.showApps) private var showApps = true
    @AppStorage(Setting.cleanerAge) private var cleanerAge = 3
    @AppStorage(Setting.screenTime) private var screenTime = true
    @AppStorage(Setting.autoUpdate) private var autoUpdate = true

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                card("General") {
                    row("Open at login", Binding(get: { model.launchesAtLogin }, set: { model.launchesAtLogin = $0 }))
                    Divided()
                    choice("Appearance", $appearance, [(0, "Match system"), (1, "Light"), (2, "Dark")])
                    Divided()
                    choice("Update every", $interval, [(1, "1 second"), (2, "2 seconds"), (3, "3 seconds"), (5, "5 seconds"), (10, "10 seconds")])
                }
                card("Updates") {
                    row("Check for updates automatically", $autoUpdate)
                    Divided()
                    HStack {
                        Text("Version \(Updater.name(Updater.build))")
                        Spacer()
                        Button("Check now") { Task { @MainActor in await Updater.check(asked: true) } }.controlSize(.small).pointerStyle(.link)
                    }
                }
                card("On the Overview page") {
                    row("Network details", $showNetwork)
                    Divided()
                    row("Speed test", $showSpeedTest)
                    Divided()
                    row("Memory", $showMemory)
                    Divided()
                    row("Apps", $showApps)
                }
                card("Cleaner and privacy") {
                    choice("Remove files older than", $cleanerAge, [(1, "1 day"), (3, "3 days"), (7, "7 days"), (30, "30 days")])
                    Divided()
                    row("Count screen time", $screenTime)
                    Divided()
                    row("Show public IP and country", $publicIP)
                }
                Text("The public IP comes from cloudflare.com. Screen time never leaves this Mac.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            card("In the menu bar") {
                row("Download speed", $barDownload)
                Divided()
                row("Upload speed", $barUpload)
                Divided()
                row("Processor", $barCPU)
                Divided()
                row("Memory", $barMemory)
                Divided()
                row("GPU", $barGPU)
                Divided()
                row("Free storage", $barDisk)
                Divided()
                row("Country flag", $barCountry)
                Divided()
                choice("Speed units", Binding(get: { bits ? 1 : 0 }, set: { bits = $0 == 1 }), [(0, "Bytes (KB/s)"), (1, "Bits (Kb/s)")])
            }
        }
        .onChange(of: [interval, appearance]) { apply() }
        .onChange(of: [bits, barDownload, barUpload, barCPU, barMemory, barGPU, barDisk, barCountry]) { apply() }
        .onChange(of: [publicIP, barCountry]) { model.lookUpPublicAddress() }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 6) {
            SectionTitle(title)
            Group_ { content() }
        }
    }

    private func row(_ title: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.mini).pointerStyle(.link)
        }
        .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 32)
    }

    private func choice(_ title: String, _ value: Binding<Int>, _ options: [(Int, String)]) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: value) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .labelsHidden().fixedSize().controlSize(.small).pointerStyle(.link)
        }
        .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 32)
    }
}
