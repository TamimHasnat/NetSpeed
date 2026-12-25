import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    let model = Model()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private var timer: Timer?
    private var shown = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        popover.behavior = .transient
        popover.delegate = self
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        model.isVisible = { [weak self] in
            guard let self else { return false }
            return self.popover.isShown || self.window?.isVisible == true
        }
        applySettings()
    }

    // Opening the app from Finder or Spotlight shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applySettings() {
        switch UserDefaults.standard.integer(forKey: Setting.appearance) {
        case 1: NSApp.appearance = NSAppearance(named: .aqua)
        case 2: NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
        timer?.invalidate()
        let interval = Double(max(1, UserDefaults.standard.integer(forKey: Setting.interval)))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.model.tick()
            self?.updateMenuBar()
        }
        timer?.tolerance = interval / 5
        shown = ""
        updateMenuBar()
    }

    // MARK: Panel and windows

    private func dashboard(inWindow: Bool) -> Dashboard {
        Dashboard(model: model, inWindow: inWindow,
                  openWindow: { [weak self] in self?.showWindow() },
                  openSettings: { [weak self] in self?.showSettings() })
    }

    /// The panel's views exist only while it is open, so it costs nothing when closed.
    @objc private func togglePanel() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        let host = NSHostingController(rootView: dashboard(inWindow: false))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        model.refresh()
        NSApp.activate()
        popover.contentViewController?.view.window?.makeFirstResponder(nil)   // no focus ring until Tab is pressed
    }

    func popoverDidClose(_ notification: Notification) { popover.contentViewController = nil }

    private func makeWindow<Content: View>(_ title: String, _ content: Content) -> NSWindow {
        let host = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func showWindow() {
        popover.performClose(nil)
        if window == nil { window = makeWindow("NetSpeed", dashboard(inWindow: true)) }
        present(window)
        model.refresh()
    }

    func showSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            settingsWindow = makeWindow("NetSpeed Settings", SettingsView(model: model) { [weak self] in self?.applySettings() })
        }
        present(settingsWindow)
    }

    private func present(_ window: NSWindow?) {
        NSApp.setActivationPolicy(.regular)   // Dock icon while a window is open
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window { window = nil }
        if closing === settingsWindow { settingsWindow = nil }
        if window == nil && settingsWindow == nil { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Menu bar

    /// Coarse steps, so idle background traffic doesn't keep redrawing the bar.
    private func barSpeed(_ value: Double) -> String {
        let step: Double = value < 100_000 ? 5000 : 10_000
        return speed(value < 10_000 ? 0 : (value / step).rounded() * step, bits: UserDefaults.standard.bool(forKey: Setting.bits))
    }

    private func updateMenuBar() {
        guard let button = item.button else { return }
        let defaults = UserDefaults.standard
        func on(_ key: String) -> Bool { defaults.bool(forKey: key) }
        if on(Setting.barCountry) && model.publicAddress == nil { model.lookUpPublicAddress() }

        // Small labelled readouts first, then the speeds stacked together.
        var readouts: [(label: String, value: String)] = []
        if on(Setting.barCPU) { readouts.append(("CPU", String(format: "%.0f%%", model.cpu))) }
        if on(Setting.barMemory) { readouts.append(("MEM", String(format: "%.0f%%", 100 * readMemory().used / Memory.total))) }
        if on(Setting.barGPU) { readouts.append(("GPU", String(format: "%.0f%%", model.gpu.device))) }
        if on(Setting.barDisk) { readouts.append(("SSD", String(format: "%.0fG", readDisk().free / 1_000_000_000))) }
        if on(Setting.barCountry), let address = model.publicAddress { readouts.append((address.countryCode, address.flag)) }
        var speeds: [(color: NSColor, value: String)] = []
        if on(Setting.barUpload) { speeds.append((NSColor(Color.sent), barSpeed(model.upload))) }
        if on(Setting.barDownload) { speeds.append((NSColor(Color.received), barSpeed(model.download))) }

        let key = readouts.map { $0.label + $0.value }.joined() + speeds.map(\.value).joined() + button.effectiveAppearance.name.rawValue
        if key == shown { return }
        shown = key

        if readouts.isEmpty && speeds.isEmpty {
            button.image = NSImage(systemSymbolName: "speedometer", accessibilityDescription: "NetSpeed")
            return
        }
        let column: CGFloat = 31, speedWidth: CGFloat = speeds.isEmpty ? 0 : 62
        let size = NSSize(width: CGFloat(readouts.count) * column + speedWidth, height: 22)
        let image = NSImage(size: size, flipped: false) { _ in
            func text(_ string: String, size: CGFloat, weight: NSFont.Weight = .medium) -> NSAttributedString {
                NSAttributedString(string: string, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.labelColor])
            }
            for (index, readout) in readouts.enumerated() {
                let x = CGFloat(index) * column
                text(readout.label, size: 7, weight: .semibold).draw(at: NSPoint(x: x, y: 12))
                text(readout.value, size: 11).draw(at: NSPoint(x: x, y: 0))
            }
            let left = CGFloat(readouts.count) * column
            for (index, line) in speeds.enumerated() {
                let y: CGFloat = speeds.count == 1 ? 5.5 : index == 0 ? 10.5 : 0.5
                line.color.setFill()
                NSBezierPath(ovalIn: NSRect(x: left + 1, y: y + 2.5, width: 6, height: 6)).fill()
                let string = text(line.value, size: 9)
                string.draw(at: NSPoint(x: size.width - string.size().width, y: y))
            }
            return true
        }
        // A ready-made bitmap is much cheaper to show on several displays than a drawing block.
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            var area = NSRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2)
            let scale = NSAffineTransform()
            scale.scale(by: 2)
            if let bitmap = image.cgImage(forProposedRect: &area, context: nil, hints: [.ctm: scale]) {
                button.image = NSImage(cgImage: bitmap, size: size)
            } else {
                button.image = image
            }
        }
        button.toolTip = "NetSpeed"
    }
}
