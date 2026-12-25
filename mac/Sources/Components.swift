import SwiftUI

// Small, quiet building blocks. Colour is reserved for data; controls stay neutral like the rest of macOS.

/// A tiny stand-in for `@State`, so the project also builds with only the Command Line Tools installed.
final class Box<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

extension Color {
    static let hairline = Color.primary.opacity(0.10)
    static let surface = Color.primary.opacity(0.045)
    // Data colours: a colour-blind-safe set (after Okabe and Ito). Each colour means one thing everywhere.
    static let received = Color(.sRGB, red: 0.19, green: 0.56, blue: 0.91)     // download
    static let sent = Color(.sRGB, red: 0.90, green: 0.55, blue: 0.00)         // upload
    static let appMemory = Color(.sRGB, red: 0.19, green: 0.56, blue: 0.91)
    static let wiredMemory = Color(.sRGB, red: 0.00, green: 0.62, blue: 0.45)
    static let compressedMemory = Color(.sRGB, red: 0.80, green: 0.47, blue: 0.65)

    /// Status colours: calm until something needs attention.
    static func level(_ fraction: Double) -> Color {
        fraction >= 0.9 ? Color(nsColor: .systemRed) : fraction >= 0.75 ? Color(nsColor: .systemOrange) : .accentColor
    }
}

struct PushButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, prominent: prominent, destructive: destructive)
    }

    private struct Face: View {
        let configuration: Configuration
        let prominent: Bool, destructive: Bool
        @StateObject private var hover = Box(false)

        var body: some View {
            let tint: Color = destructive ? .red : .accentColor
            let pressed = configuration.isPressed
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(prominent || destructive ? Color.white : Color.primary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(prominent || destructive ? tint.opacity(pressed ? 0.75 : hover.value ? 0.9 : 1)
                                                      : Color.primary.opacity(pressed ? 0.18 : hover.value ? 0.12 : 0.07),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hover.value = $0 }
                .pointerStyle(.link)
        }
    }
}

extension ButtonStyle where Self == PushButtonStyle {
    static var push: PushButtonStyle { PushButtonStyle() }
    static var primary: PushButtonStyle { PushButtonStyle(prominent: true) }
    static var destroy: PushButtonStyle { PushButtonStyle(destructive: true) }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            trailing
        }
        .frame(height: 24)
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// A grouped list, the way System Settings draws one.
struct Group_<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline))
    }
}

struct Divided: View {
    var body: some View { Rectangle().fill(Color.hairline).frame(height: 1).padding(.leading, 12) }
}

struct InfoRow: View {
    let label: String
    let value: String
    var copy: String? = nil
    @StateObject private var hovering = Box(false)
    @StateObject private var copied = Box(false)

    var body: some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            if let copy {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copy, forType: .string)
                    copied.value = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied.value = false }
                } label: {
                    Image(systemName: copied.value ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help("Copy \(label.lowercased())")
                .opacity(hovering.value || copied.value ? 1 : 0.35)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 30)
        .onHover { hovering.value = $0 }
    }
}

struct LineChart: View {
    let values: [Double]
    let ceiling: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(values.count - 1)
            var line = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: CGFloat(index) * step,
                                    y: 1 + (size.height - 2) * (1 - CGFloat(min(1, value / max(1, ceiling)))))
                if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            context.fill(area, with: .color(color.opacity(0.12)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
        }
    }
}

struct SegmentBar: View {
    let parts: [(Double, Color)]

    var body: some View {
        GeometryReader { space in
            HStack(spacing: 1) {
                ForEach(parts.indices, id: \.self) { index in
                    Rectangle().fill(parts[index].1).frame(width: max(0, space.size.width * parts[index].0))
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(Capsule())
        }
        .frame(height: 6)
    }
}
