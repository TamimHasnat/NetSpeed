import AppKit
import CryptoKit

/// Updates NetSpeed from its GitHub releases. Each build there carries a number and the fingerprint of each download;
/// a higher number than this copy's means there is something newer. Nothing is installed without asking.
/// What the last check found, so the window and panel can offer it.
final class UpdateState: ObservableObject {
    static let shared = UpdateState()
    @Published var available: Int?
}

@MainActor
enum Updater {
    private static let release = "https://github.com/TamimHasnat/NetSpeed/releases/latest/download/"
    private static var working = false
    private static var declined = 0

    nonisolated static var build: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    nonisolated static func name(_ build: Int) -> String { "1.0.\(build)" }

    /// `asked` means you chose to check, so "up to date" and problems are reported too.
    static func check(asked: Bool) async {
        guard !working else { return }
        working = true
        defer { working = false }
        var agreed = false
        do {
            let lines = String(decoding: try await fetch("version.txt"), as: UTF8.self).split(whereSeparator: \.isNewline)
            var info: [String: String] = [:]
            for line in lines {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 { info[String(parts[0])] = String(parts[1]) }
            }
            guard let latest = info["build"].flatMap(Int.init), let fingerprint = info["mac"] else { throw Problem("The release list couldn't be read.") }
            UpdateState.shared.available = latest > build ? latest : nil
            if latest <= build {
                if asked { show("NetSpeed is up to date", "You have version \(name(build)).") }
                return
            }
            if !asked && latest == declined { return }
            agreed = show("A new NetSpeed is available", "Version \(name(latest)) is ready; you have \(name(build)). NetSpeed will restart.", "Update", "Later")
            guard agreed else { declined = latest; return }
            try await install(fingerprint)
        } catch {
            if asked || agreed { show("Couldn't update NetSpeed", error.localizedDescription) }
        }
    }

    private static func install(_ fingerprint: String) async throws {
        let zip = try await fetch("NetSpeed-macOS.zip")
        guard SHA256.hash(data: zip).map({ String(format: "%02x", $0) }).joined() == fingerprint else {
            throw Problem("The download didn't match the release. Try again in a few minutes.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NetSpeed-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("NetSpeed.zip")
        try zip.write(to: file)
        try run("/usr/bin/ditto", "-x", "-k", file.path, folder.path)
        let new = folder.appendingPathComponent("NetSpeed.app"), current = Bundle.main.bundleURL
        guard Bundle(url: new)?.bundleIdentifier == Bundle.main.bundleIdentifier else { throw Problem("The download isn't NetSpeed.") }
        try run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path)
        _ = try FileManager.default.replaceItemAt(current, withItemAt: new)

        // Open the new copy once this one has gone.
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
        reopen.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; open \"$1\"",
                            "\(ProcessInfo.processInfo.processIdentifier)", current.path]
        try reopen.run()
        NSApp.terminate(nil)
    }

    private static func fetch(_ name: String) async throws -> Data {
        let session = URLSession(configuration: .ephemeral)
        let (data, response) = try await session.data(from: URL(string: release + name)!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("GitHub didn't answer. Check your connection and try again.") }
        return data
    }

    private static func run(_ tool: String, _ arguments: String...) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw Problem("The download couldn't be verified.") }
    }

    @discardableResult
    private static func show(_ title: String, _ text: String, _ buttons: String...) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}
