import SwiftUI

struct SettingsView: View {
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

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { model.launchesAtLogin }, set: { model.launchesAtLogin = $0 }))
                Picker("Appearance", selection: $appearance) {
                    Text("Match system").tag(0)
                    Text("Light").tag(1)
                    Text("Dark").tag(2)
                }
                Picker("Update every", selection: $interval) {
                    Text("1 second").tag(1)
                    Text("2 seconds").tag(2)
                    Text("3 seconds").tag(3)
                    Text("5 seconds").tag(5)
                    Text("10 seconds").tag(10)
                }
            }
            Section("Show in the menu bar") {
                Toggle("Download speed", isOn: $barDownload)
                Toggle("Upload speed", isOn: $barUpload)
                Toggle("Processor", isOn: $barCPU)
                Toggle("Memory", isOn: $barMemory)
                Toggle("GPU", isOn: $barGPU)
                Toggle("Free storage", isOn: $barDisk)
                Toggle("Country flag", isOn: $barCountry)
                Picker("Speed units", selection: $bits) {
                    Text("Bytes (KB/s)").tag(false)
                    Text("Bits (Kb/s)").tag(true)
                }
            }
            Section("Show on the Overview page") {
                Toggle("Network details", isOn: $showNetwork)
                Toggle("Speed test", isOn: $showSpeedTest)
                Toggle("Memory", isOn: $showMemory)
                Toggle("Apps", isOn: $showApps)
            }
            Section("Cleaner") {
                Picker("Only remove files older than", selection: $cleanerAge) {
                    Text("1 day").tag(1)
                    Text("3 days").tag(3)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }
            }
            Section {
                Toggle("Show public IP and country", isOn: $publicIP)
            } header: {
                Text("Privacy")
            } footer: {
                Text("When on, NetSpeed asks cloudflare.com for your public IP. Nothing else is sent.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 620)
        .onChange(of: [interval, appearance]) { apply() }
        .onChange(of: [bits, barDownload, barUpload, barCPU, barMemory, barGPU, barDisk, barCountry]) { apply() }
        .onChange(of: [publicIP, barCountry]) { model.lookUpPublicAddress() }
    }
}
