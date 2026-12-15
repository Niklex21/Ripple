import SwiftUI
import RippleCore

struct WheelSlice: Shape {
    var index: Int
    var gap: Double = 0.014
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        let a = Double(index) * Double.pi / 4 - Double.pi / 2
        let p = CGPoint(x: rect.midX, y: rect.midY)
        let from = Angle.radians(a - Double.pi / 8 + gap)
        let to = Angle.radians(a + Double.pi / 8 - gap)
        var path = Path()
        path.addArc(center: p, radius: r, startAngle: from, endAngle: to, clockwise: false)
        path.addArc(center: p, radius: r * 0.38, startAngle: to, endAngle: from, clockwise: true)
        path.closeSubpath()
        return path
    }
}

/// A single circular hit surface avoids overlapping rectangular SwiftUI hover
/// regions. The visual wheel and the gesture recognizer share their angle math.
enum WheelTarget: Equatable {
    case center, sector(Int), outside
    static func at(_ point: CGPoint, diameter: CGFloat) -> Self {
        guard diameter > 0, diameter.isFinite, point.x.isFinite, point.y.isFinite else { return .outside }
        let vector = Point(point.x / diameter - 0.5, point.y / diameter - 0.5)
        guard vector.magnitude <= 0.5 else { return .outside }
        guard let i = WheelMath.sector(vector, deadZone: 0.18, current: nil) else { return .center }
        return .sector(i)
    }
}

struct WheelView: View {
    let profile: Profile
    var selected: Int? = nil
    var diameter: CGFloat = 300
    var compact = false
    var overlay = false
    var center: String = "Menu"
    var onSlot: ((Int) -> Void)?
    var onCenter: (() -> Void)?
    @State private var hover: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var current: Int? { onSlot == nil ? selected : (hover ?? selected) }
    private var core: CGFloat { diameter * 0.33 }
    var body: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .overlay(Circle().stroke(Color.white.opacity(0.38), lineWidth: 1.2))
                .shadow(
                    color: Color.black.opacity(overlay ? 0.22 : 0.11), radius: diameter * 0.047, y: diameter * 0.018)
            ForEach(0..<8, id: \.self) { i in
                let cmd = profile.commands[i]
                let chosen = current == i
                let slice = WheelSlice(index: i)
                let angle = Double(i) * Double.pi / 4 - Double.pi / 2
                let radius = diameter * (compact ? 0.342 : 0.355)
                let dx = CGFloat(cos(angle)) * radius, dy = CGFloat(sin(angle)) * radius
                ZStack {
                    slice.fill(
                        chosen
                            ? LinearGradient(
                                colors: [.hex(0x9485ff), .hex(0x5741d4)], startPoint: .topLeading,
                                endPoint: .bottomTrailing)
                            : LinearGradient(
                                colors: [Color.panel.opacity(0.98), Color.panel.opacity(0.83)], startPoint: .topLeading,
                                endPoint: .bottomTrailing))
                    slice.stroke(chosen ? .white.opacity(0.4) : .detail.opacity(0.17), lineWidth: 0.7)
                    VStack(spacing: compact ? 0 : 4) {
                        Image(systemName: cmd.icon)
                            .font(.system(size: compact ? (diameter < 190 ? 15 : 18) : 22, weight: .medium))
                            .frame(height: compact ? 20 : 26)
                        if !compact {
                            Text(cmd.title)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1).minimumScaleFactor(0.76).frame(width: diameter * 0.226)
                        }
                    }
                    .foregroundStyle(chosen ? Color.white : (cmd.action == .disabled ? .detail : .ink))
                    .offset(x: dx, y: dy).allowsHitTesting(false)
                }
                .scaleEffect(chosen ? 1.028 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(WheelMath.directions[i]), \(cmd.title)")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("wheel." + String(i))
                .accessibilityAction { onSlot?(i) }
            }
            .padding(diameter * 0.027)
            Circle().fill(Color.accentFill.opacity(0.14)).frame(width: core + 5, height: core + 5)
            Circle().fill(
                LinearGradient(
                    colors: [Color.hex(0x9282fb), Color.hex(0x5541cf)], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
            )
            .frame(width: core, height: core)
            .overlay(Circle().stroke(.white.opacity(0.43), lineWidth: 1))
            .shadow(color: .accentFill.opacity(0.25), radius: 6, y: 3)
            .overlay {
                VStack(spacing: 3) {
                    Image(systemName: current.map { profile.commands[$0].icon } ?? "circle.dotted.circle")
                        .font(.system(size: min(27, core * 0.34), weight: .medium))
                    if core > 68 {
                        Text(current.map { profile.commands[$0].title } ?? center).lineLimit(1).font(
                            .system(size: 12, weight: .medium)
                        )
                        .minimumScaleFactor(0.70).frame(maxWidth: core * 0.83)
                    }
                }.foregroundStyle(.white)
            }
            .contentShape(Circle())
            .accessibilityLabel(center)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("wheel.center")
            .accessibilityAction { onCenter?() }
        }.frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .onContinuousHover { phase in
                guard onSlot != nil else { return }
                switch phase {
                case .active(let point):
                    if case .sector(let i) = WheelTarget.at(point, diameter: diameter) {
                        hover = i
                    } else {
                        hover = nil
                    }
                case .ended: hover = nil
                }
            }
            .onTapGesture(coordinateSpace: .local) { point in
                switch WheelTarget.at(point, diameter: diameter) {
                case .sector(let i): onSlot?(i)
                case .center: onCenter?()
                case .outside: break
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: current)
    }
}
