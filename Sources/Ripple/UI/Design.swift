import SwiftUI
import RippleCore

extension Color {
    static func hex(_ value: Int) -> Color {
        Color(
            .sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
            blue: Double(value & 255) / 255)
    }
    static func pair(_ light: Int, _ dark: Int) -> Color {
        func rgb(_ value: Int) -> NSColor {
            NSColor(
                srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        let a = rgb(light), b = rgb(dark)
        return Color(
            nsColor: NSColor(
                name: nil,
                dynamicProvider: { appearance in
                    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? b : a
                }))
    }
    static let paper = pair(0xf9f9fc, 0x19191e)
    static let panel = pair(0xffffff, 0x25262e)
    static let cloud = pair(0xf0f1f6, 0x31323c)
    static let ink = pair(0x202332, 0xf2f2fb)
    static let detail = pair(0x646779, 0xb0b1c1)
    static let softLine = pair(0xe4e5ee, 0x383945)
    static let iris = pair(0x5544cc, 0xb5a4ff)
    static let accentFill = pair(0x6250dc, 0x705ce9)
    static let aqua = pair(0x007d80, 0x56d6c8)
    static let sky = pair(0x286cba, 0x79b8ff)
    static let apricot = pair(0xb85a0b, 0xffb768)
    static let berry = pair(0xbc4267, 0xff8eac)
    static let activeDot = pair(0x08a575, 0x49e2b4)
}

extension InkColor {
    var color: Color {
        switch self {
        case .coral: .hex(0xff435e)
        case .gold: .hex(0xffbf19)
        case .mint: .hex(0x14e0ab)
        case .sky: .hex(0x149aff)
        case .violet: .hex(0x9155ff)
        case .white: .white
        case .black: .black
        }
    }
}
extension Feature {
    var color: Color {
        switch self {
        case .wheel, .thumb, .peek: .iris
        case .talk, .middle, .capture: .sky
        case .dial, .edges, .windows: .aqua
        case .hush: .apricot
        case .ink: .berry
        }
    }
}

struct PlainPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.66 : 1)
    }
}

struct AccentButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(primary ? Color.white : .ink)
            .padding(.horizontal, 14).frame(height: 33)
            .background(primary ? Color.accentFill : .panel, in: Capsule())
            .overlay(Capsule().stroke(primary ? .clear : Color.softLine, lineWidth: 1))
            .shadow(color: primary ? Color.accentFill.opacity(0.22) : .black.opacity(0.045), radius: 4, y: 2)
            .opacity(!enabled ? 0.4 : (configuration.isPressed ? 0.70 : 1))
    }
}

struct Surface<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 5)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.softLine, lineWidth: 0.8))
            .shadow(color: .black.opacity(0.022), radius: 5, y: 2)
    }
}

struct SettingRow<Content: View>: View {
    var title: String
    var info: String?
    var icon: String?
    var color: Color
    @ViewBuilder var content: () -> Content

    init(
        _ title: String, info: String? = nil, icon: String? = nil, color: Color = .iris,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title; self.info = info; self.icon = icon; self.color = color; self.content = content
    }
    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(color).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink)
                if let info {
                    Text(info).font(.system(size: 12)).foregroundStyle(Color.detail).fixedSize(
                        horizontal: false, vertical: true
                    ).lineSpacing(2)
                }
            }
            Spacer(minLength: 12)
            content().labelsHidden().accessibilityLabel(title)
        }.frame(minHeight: 31).padding(.vertical, 9)
    }
}

struct InlineToggle: View {
    let title: String
    var info: String? = nil
    @Binding var value: Bool
    var body: some View {
        SettingRow(title, info: info) { Toggle(title, isOn: $value).toggleStyle(.switch).controlSize(.small) }
    }
}

struct RangeRow: View {
    let label: String
    var info: String?
    var value: Binding<Double>
    var range: ClosedRange<Double>
    var step: Double
    var format: (Double) -> String
    init(
        _ label: String, info: String? = nil, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double,
        format: @escaping (Double) -> String
    ) {
        self.label = label; self.info = info; self.value = value; self.range = range; self.step = step;
        self.format = format
    }
    var body: some View {
        SettingRow(label, info: info) {
            HStack(spacing: 10) {
                Slider(value: value, in: range, step: step).frame(width: 152).accessibilityLabel(label)
                Text(format(value.wrappedValue)).monospacedDigit().font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.detail).frame(width: 60, alignment: .trailing)
            }
        }
    }
}

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).padding(.leading, 3).padding(
            .bottom, -6)
    }
}
struct Hairline: View {
    var body: some View { Rectangle().fill(Color.softLine).frame(height: 0.75) }
}

struct DotField: View {
    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            for x in stride(from: CGFloat(5), through: size.width, by: 14) {
                for y in stride(from: CGFloat(5), through: size.height, by: 14) {
                    path.addEllipse(in: CGRect(x: x, y: y, width: 1.35, height: 1.35))
                }
            }
            ctx.fill(path, with: .color(Color.detail.opacity(0.2)))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
