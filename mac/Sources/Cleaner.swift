import AppKit

/// Finds temporary files that are safe to remove.
///
/// The rules are deliberately cautious:
/// - only three places: app caches, the per-user temporary folder and old logs
/// - only files that haven't changed for a number of days
/// - never files a process has open, never the folders of running apps, never Apple's own caches
/// - nothing is deleted outright: it all goes into one folder in the Trash
struct CleanCategory: Identifiable {
    let id: String
    let title: String
    let detail: String
    let root: URL
    var files: [URL] = []
    var bytes: Int64 = 0
    var selected = true
}

struct CleanerRules {
    var caches = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
    var temporary = URL(fileURLWithPath: NSTemporaryDirectory())
    var logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
    var minimumAgeDays = 3
    var busyNames: Set<String> = []     // folder names belonging to running apps, lower-case
    var openFiles: Set<String> = []     // paths some process is using

    static func current(minimumAgeDays: Int) -> CleanerRules {
        var rules = CleanerRules()
        rules.minimumAgeDays = minimumAgeDays
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { rules.busyNames.insert(id.lowercased()) }
            if let name = app.localizedName { rules.busyNames.insert(name.lowercased()) }
        }
        rules.openFiles = openFilesOfThisUser()
        return rules
    }

    private func isProtected(topFolder: String) -> Bool {
        let name = topFolder.lowercased()
        if name.hasPrefix("com.apple.") || name == "cloudkit" || name == "netspeed" { return true }
        // "com.example.app.helper" and a vendor folder like "Google" for "Google Chrome" both count as busy.
        return busyNames.contains { name == $0 || name.hasPrefix($0 + ".") || $0.hasPrefix(name + " ") }
    }

    func scan() -> [CleanCategory] {
        var result = [
            CleanCategory(id: "caches", title: "App caches", detail: "Rebuilt by apps when needed. Running apps are skipped.", root: caches),
            CleanCategory(id: "temporary", title: "Temporary files", detail: "Leftovers in your temporary folder.", root: temporary),
            CleanCategory(id: "logs", title: "Old logs", detail: "Diagnostic logs more than a week old.", root: logs),
        ]
        for index in result.indices {
            let age = result[index].id == "logs" ? max(7, minimumAgeDays) : minimumAgeDays
            collect(into: &result[index], cutoff: Date().addingTimeInterval(-Double(age) * 86_400))
        }
        return result
    }

    private func collect(into category: inout CleanCategory, cutoff: Date) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .creationDateKey, .totalFileAllocatedSizeKey]
        let root = category.root.resolvingSymlinksInPath()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return }
        let depth = root.pathComponents.count
        for case let file as URL in walker {
            let parts = file.resolvingSymlinksInPath().pathComponents
            if parts.count == depth + 1, isProtected(topFolder: parts[depth]) { walker.skipDescendants(); continue }
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified < cutoff,
                  (values.creationDate ?? modified) < cutoff,
                  !openFiles.contains(file.resolvingSymlinksInPath().path) else { continue }
            category.files.append(file)
            category.bytes += Int64(values.totalFileAllocatedSize ?? 0)
        }
    }

    /// Moves the chosen files into one dated folder, then puts that folder in the Trash.
    static func clean(_ categories: [CleanCategory], stagingParent: URL? = nil) -> (moved: Int, bytes: Int64, trashed: URL?) {
        let manager = FileManager.default
        let parent = stagingParent ?? manager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/NetSpeed")
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let staging = parent.appendingPathComponent("Cleaned by NetSpeed \(stamp)")
        var moved = 0
        var bytes: Int64 = 0
        for category in categories where category.selected {
            let base = category.root.resolvingSymlinksInPath().pathComponents.count
            for file in category.files {
                let relative = file.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")
                let target = staging.appendingPathComponent(category.title).appendingPathComponent(relative)
                let size = (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
                do {
                    try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try manager.moveItem(at: file, to: target)
                    moved += 1
                    bytes += Int64(size)
                } catch { continue }   // no permission, or the file has gone: leave it alone
            }
        }
        guard moved > 0 else { return (0, 0, nil) }
        var result: NSURL?
        try? manager.trashItem(at: staging, resultingItemURL: &result)
        return (moved, bytes, result as URL?)
    }
}

/// Every file path currently open by one of your processes.
func openFilesOfThisUser() -> Set<String> {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    task.arguments = ["-u", "\(getuid())", "-Fn"]
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    guard (try? task.run()) != nil else { return [] }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return Set(output.split(separator: "\n").filter { $0.hasPrefix("n/") }.map {
        URL(fileURLWithPath: String($0.dropFirst())).resolvingSymlinksInPath().path
    })
}
