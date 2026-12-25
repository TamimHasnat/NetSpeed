import AppKit
import SwiftUI

Setting.register()
let app = NSApplication.shared

// Developer option: `NetSpeed --snapshot out.png [light|dark] [page]` draws the dashboard with sample
// apps and addresses, for screenshots that don't reveal anything about your own Mac.
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--snapshot" {
    MainActor.assumeIsolated {
        let light = CommandLine.arguments.count > 3 && CommandLine.arguments[3] == "light"
        let tab = CommandLine.arguments.count > 4 ? Int(CommandLine.arguments[4]) ?? 0 : 0
        let model = Model(screen: ScreenTime(file: nil))
        for (index, entry) in [("com.apple.Safari", "Safari", 9800.0), ("com.apple.Terminal", "Terminal", 4300.0), ("com.apple.mail", "Mail", 2100.0),
                                      ("com.apple.Notes", "Notes", 1500.0), ("com.apple.Music", "Music", 900.0)].enumerated() {
            var left = entry.2, hour = 9 + index
            while left > 0 {
                let part = min(1700, left)
                model.screen.add(seconds: part, app: entry.0, name: entry.1, at: Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: Date())!)
                left -= part; hour += 1
            }
            model.screen.endStretch()
        }
        for back in 1..<7 {
            model.screen.add(seconds: [21_000, 17_500, 25_200, 9_000, 6_300, 19_800][back - 1], app: "com.apple.Safari", name: "Safari",
                             at: Calendar.current.date(byAdding: .day, value: -back, to: Date())!)
        }
        for _ in 0..<59 { Thread.sleep(forTimeInterval: 0.05); model.tick() }
        Thread.sleep(forTimeInterval: 1); model.tick()
        model.memory = readMemory(); model.disk = readDisk(); model.gpu = readGPU()
        func sample(_ id: pid_t, _ name: String, _ symbol: String, _ cpu: Double, _ gigabyte: Double) -> AppUsage {
            AppUsage(id: id, name: name, icon: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(),
                     cpu: cpu, memory: gigabyte * 1_073_741_824)
        }
        model.apps = [sample(1, "Web browser", "globe", 14.2, 6.4), sample(2, "Code editor", "chevron.left.forwardslash.chevron.right", 6.1, 2.1),
                      sample(3, "Design tool", "paintbrush.pointed", 3.4, 1.6), sample(4, "Messages", "bubble.left", 0.8, 0.5),
                      sample(5, "Music", "music.note", 2.0, 0.4), sample(6, "Notes", "note.text", 0.0, 0.2)]
        model.network = LocalNetwork(kind: "Ethernet", device: "192.168.1.20", router: "192.168.1.1", interface: "en0")
        model.publicAddress = PublicAddress(ip: "203.0.113.42", countryCode: "BD")
        model.speedResult = SpeedResult(download: 200_600_000, upload: 71_400_000, ping: 28, responsiveness: 479, date: Date())
        model.displays = [Display(id: 0, name: "Main display", detail: "2560 × 1440 at 180 Hz"), Display(id: 1, name: "Second display", detail: "1920 × 1080 at 180 Hz")]
        model.categories = [CleanCategory(id: "caches", title: "App caches", detail: "Rebuilt by apps when needed. Running apps are skipped.", root: URL(fileURLWithPath: "/"),
                                          files: Array(repeating: URL(fileURLWithPath: "/"), count: 1284), bytes: 1_840_000_000),
                            CleanCategory(id: "temporary", title: "Temporary files", detail: "Leftovers in your temporary folder.", root: URL(fileURLWithPath: "/"),
                                          files: Array(repeating: URL(fileURLWithPath: "/"), count: 312), bytes: 420_000_000),
                            CleanCategory(id: "logs", title: "Old logs", detail: "Diagnostic logs more than a week old.", root: URL(fileURLWithPath: "/"),
                                          files: Array(repeating: URL(fileURLWithPath: "/"), count: 96), bytes: 58_000_000)]

        model.page = max(0, tab)
        app.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let host = NSHostingView(rootView: Dashboard(model: model, inWindow: tab >= 0).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
    }
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
