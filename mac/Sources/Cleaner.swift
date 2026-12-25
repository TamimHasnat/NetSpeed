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

    /// The three folders are walked at the same time.
    func scan() -> [CleanCategory] {
        var result = [
            CleanCategory(id: "caches", title: "App caches", detail: "Rebuilt by apps when needed. Running apps are skipped.", root: caches),
            CleanCategory(id: "temporary", title: "Temporary files", detail: "Leftovers in your temporary folder.", root: temporary),
            CleanCategory(id: "logs", title: "Old logs", detail: "Diagnostic logs more than a week old.", root: logs),
        ]
        let now = Int(Date().timeIntervalSince1970)
        result.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: slots.count) { index in
                let age = slots[index].id == "logs" ? max(7, minimumAgeDays) : minimumAgeDays
                collect(into: &slots[index], cutoff: now - age * 86_400)
            }
        }
        return result
    }

    /// `fts` reads names and file details in one pass, far faster than asking about each file separately.
    private func collect(into category: inout CleanCategory, cutoff: Int) {
        let root = realPath(category.root.path)
        var paths: [UnsafeMutablePointer<CChar>?] = [strdup(root), nil]
        defer { free(paths[0]) }
        guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }   // never follows links
        defer { fts_close(tree) }
        while let entry = fts_read(tree) {
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_D && entry.pointee.fts_level == 1 {
                let name = String(cString: entry.pointee.fts_path).split(separator: "/").last.map(String.init) ?? ""
                if isProtected(topFolder: name) { fts_set(tree, entry, FTS_SKIP) }
                continue
            }
            guard info == FTS_F, let status = entry.pointee.fts_statp?.pointee,
                  status.st_mtimespec.tv_sec < cutoff, status.st_birthtimespec.tv_sec < cutoff else { continue }
            if entry.pointee.fts_level == 1 && category.id == "caches" && isProtected(topFolder: String(cString: entry.pointee.fts_path).split(separator: "/").last.map(String.init) ?? "") { continue }
            let path = String(cString: entry.pointee.fts_path)
            if openFiles.contains(path) { continue }
            category.files.append(URL(fileURLWithPath: path, isDirectory: false))
            category.bytes += Int64(status.st_blocks) * 512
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
            let base = realPath(category.root.path).count + 1
            for file in category.files {
                let relative = String(file.path.dropFirst(base))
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

private func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// Every file path currently open by one of your processes, asked straight from the system
/// (the same information `lsof` prints, in milliseconds instead of many seconds).
func openFilesOfThisUser() -> Set<String> {
    var result = Set<String>()
    var processes = [pid_t](repeating: 0, count: 8192)
    let used = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &processes, Int32(processes.count * MemoryLayout<pid_t>.size))
    for pid in processes.prefix(max(0, Int(used)) / MemoryLayout<pid_t>.size) where pid > 0 {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { continue }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / MemoryLayout<proc_fdinfo>.stride + 8)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * MemoryLayout<proc_fdinfo>.stride))
        for descriptor in descriptors.prefix(max(0, Int(filled)) / MemoryLayout<proc_fdinfo>.stride)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty { result.insert(path) }
        }
    }
    return result
}
