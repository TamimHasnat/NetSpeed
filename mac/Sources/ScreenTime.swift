import AppKit

/// How long each app was in front while you were at the computer.
///
/// NetSpeed counts this itself (it doesn't read Apple's Screen Time database), so history starts when you
/// start using it. It stays in one small file on this Mac.
struct ScreenDay: Codable {
    var hours = [Double](repeating: 0, count: 24)
    var apps: [String: Double] = [:]      // bundle identifier → seconds
    var names: [String: String] = [:]     // bundle identifier → name
    var longest = 0.0                     // longest stretch without a break
    var total: Double { hours.reduce(0, +) }
}

final class ScreenTime {
    static let breakAfter = 300.0   // five minutes without input counts as away

    private(set) var days: [String: ScreenDay] = [:]
    private var last: Date?
    private var stretch = 0.0
    private var saved = Date()
    private let file: URL?

    private static let dayFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    init(file: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NetSpeed/screentime.json")) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode([String: ScreenDay].self, from: data) {
            days = stored
        }
    }

    var today: ScreenDay { days[Self.dayFormat.string(from: Date())] ?? ScreenDay() }

    /// The last seven days, oldest first.
    var week: [(label: String, seconds: Double)] {
        (0..<7).reversed().map { back in
            let date = Calendar.current.date(byAdding: .day, value: -back, to: Date())!
            return (back == 0 ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)), days[Self.dayFormat.string(from: date)]?.total ?? 0)
        }
    }

    /// Called on every update; adds the time since the previous call to the app in front.
    func record(longestGap: Double) {
        let now = Date()
        defer { last = now }
        guard let last else { return }
        let elapsed = now.timeIntervalSince(last)
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard elapsed > 0, elapsed <= longestGap, idle < Self.breakAfter, CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              id != "com.apple.loginwindow", id != "com.apple.ScreenSaver.Engine" else { stretch = 0; return }
        add(seconds: elapsed, app: id, name: app.localizedName ?? id, at: now)
        if now.timeIntervalSince(saved) > 60 { save() }
    }

    func add(seconds: Double, app: String, name: String, at date: Date) {
        let key = Self.dayFormat.string(from: date)
        var day = days[key] ?? ScreenDay()
        day.hours[Calendar.current.component(.hour, from: date)] += seconds
        day.apps[app, default: 0] += seconds
        day.names[app] = name
        stretch += seconds
        day.longest = max(day.longest, stretch)
        days[key] = day
    }

    func save() {
        saved = Date()
        guard let file else { return }
        for key in days.keys.sorted().dropLast(30) { days[key] = nil }   // keep a month
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(days).write(to: file, options: .atomic)
    }

    /// A break: the next seconds start a new stretch.
    func endStretch() { stretch = 0 }

    func erase() {
        days = [:]
        stretch = 0
        if let file { try? FileManager.default.removeItem(at: file) }
    }
}

func duration(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
}
