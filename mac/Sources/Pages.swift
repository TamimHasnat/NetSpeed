import SwiftUI

extension Dashboard {
    // MARK: Screen time

    var screenTimePage: some View {
        let day = model.screen.today
        let week = model.screen.week
        let used = week.filter { $0.seconds > 0 }
        let top = day.apps.filter { $0.value >= 60 }.sorted { $0.value > $1.value }
        return VStack(spacing: 14) {
            Group_ {
                HStack(spacing: 0) {
                    fact("Today", duration(day.total), "while you were active")
                    divider
                    fact("Most used", top.first.flatMap { day.names[$0.key] } ?? "–", top.first.map { duration($0.value) } ?? "no data yet")
                    divider
                    fact("Longest stretch", duration(day.longest), "without a 5 minute break")
                    divider
                    fact("Daily average", duration(used.isEmpty ? 0 : used.reduce(0) { $0 + $1.seconds } / Double(used.count)), "last 7 days")
                }
            }
            VStack(spacing: 6) {
                SectionTitle("Today by hour")
                Group_ {
                    Bars(values: day.hours, ceiling: 3600, labels: (0..<24).map { $0 % 3 == 0 ? "\($0)" : "" })
                        .frame(height: 110).padding(12)
                }
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 6) {
                    SectionTitle("Apps today")
                    Group_ {
                        if top.isEmpty {
                            Text("Screen time is counted while NetSpeed is running.")
                                .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 90)
                        }
                        ForEach(Array(top.prefix(6).enumerated()), id: \.element.key) { index, entry in
                            if index > 0 { Divided() }
                            HStack(spacing: 8) {
                                Image(nsImage: appIcon(entry.key)).resizable().frame(width: 18, height: 18)
                                Text(day.names[entry.key] ?? entry.key).lineLimit(1).frame(width: 110, alignment: .leading)
                                SegmentBar(parts: [(entry.value / max(1, top[0].value), .accentColor)])
                                Text(duration(entry.value)).monospacedDigit().frame(width: 56, alignment: .trailing)
                            }
                            .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 30)
                        }
                    }
                }
                VStack(spacing: 6) {
                    SectionTitle("Last 7 days")
                    Group_ {
                        Bars(values: week.map(\.seconds), ceiling: max(3600, week.map(\.seconds).max() ?? 0), labels: week.map(\.label))
                            .frame(height: 150).padding(12)
                    }
                    HStack {
                        Text("Kept on this Mac for 30 days.").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Delete history") { confirmErase() }.buttonStyle(.push)
                    }
                }
                .frame(width: 260)
            }
        }
    }

    private func appIcon(_ bundleID: String) -> NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func confirmErase() {
        let alert = NSAlert()
        alert.messageText = "Delete all screen time history?"
        alert.informativeText = "This can't be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.screen.erase(); model.objectWillChange.send() }
    }

    func fact(_ title: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Bars: View {
    let values: [Double]
    let ceiling: Double
    let labels: [String]

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(values.indices, id: \.self) { index in
                VStack(spacing: 4) {
                    GeometryReader { space in
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(values[index] > 0 ? Color.accentColor : Color.primary.opacity(0.08))
                                .frame(height: max(3, space.size.height * min(1, values[index] / max(1, ceiling))))
                        }
                    }
                    Text(labels[index]).font(.system(size: 9)).foregroundStyle(.secondary).fixedSize().frame(height: 11)
                }
                .help(duration(values[index]))
            }
        }
    }
}
