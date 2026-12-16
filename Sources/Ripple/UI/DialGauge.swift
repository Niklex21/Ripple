import SwiftUI
import RippleCore

/// Levels use a fixed 0–100 scale. For relative controls the scale marks
/// rotation, with the requested change in the middle.
struct DialReading: Equatable {
    let action: Adjustment
    var level: Double?
    var steps = 0
    var rotation = 0.0
    var fraction: Double {
        if let level { return min(1, max(0, level)) }
        let turn = rotation / (2 * .pi)
        return turn - floor(turn)
    }
    var sweep: Double { level == nil ? 360 : 270 }
    var start: Double { level == nil ? -90 : 135 }
    var heading: Double { start + fraction * sweep }
    var value: String {
        if level != nil { return "\(Int((fraction * 100).rounded()))%" }
        if action == .seek { return PlaybackTime.offset(steps) }
        return (steps > 0 ? "+" : "") + String(steps)
    }
}

@MainActor @Observable
final class DialState {
    var reading = DialReading(action: .volume)
}

struct DialGauge: View {
    let reading: DialReading
    let diameter: CGFloat
    private var compact: Bool { diameter < 180 }
    private var accent: Color { Feature.dial.color }
    var body: some View {
        ZStack {
            Circle().fill(Color.panel)
                .overlay(Circle().stroke(Color.detail.opacity(0.25), lineWidth: 1))
                .shadow(color: .black.opacity(0.2), radius: diameter * 0.052, y: 5)
            Canvas { ctx, size in
                let r = size.width / 2
                func point(_ angle: Double, _ distance: CGFloat) -> CGPoint {
                    let t = angle * Double.pi / 180
                    return CGPoint(x: r + cos(t) * distance * r, y: r + sin(t) * distance * r)
                }
                func arc(_ end: Double, _ color: Color) {
                    guard end > reading.start else { return }
                    var path = Path()
                    path.addArc(
                        center: CGPoint(x: r, y: r), radius: r * 0.92, startAngle: .degrees(reading.start),
                        endAngle: .degrees(end), clockwise: false)
                    ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: r * 0.043, lineCap: .round))
                }
                arc(reading.start + reading.sweep, Color.detail.opacity(0.18))
                if reading.level != nil { arc(reading.heading, accent) }
                let divisions = reading.level == nil ? 48 : 40
                for i in 0...divisions {
                    let angle = reading.start + reading.sweep * Double(i) / Double(divisions)
                    let major = i % (divisions / 4) == 0
                    var tick = Path()
                    tick.move(to: point(angle, 0.85))
                    tick.addLine(to: point(angle, major ? 0.75 : 0.805))
                    ctx.stroke(
                        tick, with: .color(major ? Color.ink : Color.detail.opacity(0.55)), lineWidth: major ? 1.7 : 1)
                    if major, i < divisions || reading.level != nil {
                        let label = reading.level == nil ? "\(i * 360 / divisions)°" : String(i * 100 / divisions)
                        let text = Text(label).font(
                            .system(size: compact ? 9 : 12, weight: .semibold, design: .rounded)
                        )
                        .foregroundColor(Color.ink)
                        ctx.draw(text, at: point(angle, 0.64))
                    }
                }
                let tip = point(reading.heading, 0.92)
                let marker = Path(
                    ellipseIn: CGRect(x: tip.x - r * 0.06, y: tip.y - r * 0.06, width: r * 0.12, height: r * 0.12))
                ctx.fill(marker, with: .color(accent))
                ctx.stroke(marker, with: .color(Color.panel), lineWidth: 2)
            }
            VStack(spacing: compact ? 2 : 5) {
                Image(systemName: reading.action.icon).font(.system(size: diameter * 0.078, weight: .medium))
                    .foregroundStyle(accent)
                Text(reading.value).font(.system(size: diameter * 0.136, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.53)
                Text(reading.action.title).font(.system(size: compact ? 9 : 12, weight: .medium))
                    .foregroundStyle(Color.detail).lineLimit(1).minimumScaleFactor(0.7)
            }.foregroundStyle(Color.ink).frame(width: diameter * 0.46)
        }.frame(width: diameter, height: diameter).accessibilityElement(children: .ignore)
            .accessibilityLabel(reading.action.title).accessibilityValue(reading.value)
    }
}

struct DialSurface: View {
    let state: DialState
    var body: some View { DialGauge(reading: state.reading, diameter: 218).padding(24) }
}
