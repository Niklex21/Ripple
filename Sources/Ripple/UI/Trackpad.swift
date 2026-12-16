import SwiftUI
import RippleCore

extension RippleCore.Edge {
    var accent: Color {
        switch self {
        case .left: .apricot
        case .right: .sky
        case .top: .aqua
        case .bottom: .iris
        }
    }
}

struct Trackpad: View {
    let model: Model
    var focus: Feature?
    var interactive = false
    @State private var hovering: Feature?
    private var reader: LiveReadout { model.live }
    private var profile: Profile { reader.currentProfile ?? model.controls }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let w = min(geometry.size.width, geometry.size.height * 1.60)
            let h = w / 1.60
            let radius = w * 0.053
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            ZStack {
                shape.fill(Color.pair(0xb1b4c5, 0x111116)).offset(y: 3)
                    .shadow(color: .black.opacity(0.14), radius: 13, y: 11)
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.pair(0xffffff, 0x434551), Color.pair(0xf0f1fa, 0x343542),
                            Color.pair(0xeeeeF8, 0x2c2e38),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.stroke(
                    LinearGradient(
                        colors: [.white.opacity(scheme == .light ? 1 : 0.4), .white.opacity(0.08)], startPoint: .top,
                        endPoint: .bottom), lineWidth: 2)
                shape.stroke(Color.detail.opacity(0.34), lineWidth: 0.75)
                shape.inset(by: 4).stroke(Color.white.opacity(scheme == .light ? 0.95 : 0.08), lineWidth: 1)
                if focus == nil || focus == .edges {
                    ForEach(RippleCore.Edge.allCases) { edge in
                        let action = profile.edges[edge] ?? .disabled
                        EdgeMark(
                            edge: edge, action: action, level: reader.displayedLevel(for: action),
                            muted: action == .volume && reader.outputMuted,
                            active: reader.edge == edge, large: w > 400, width: w, height: h
                        )
                        .opacity(opacity(.edges))
                        .onTapGesture { select(.edges) }
                        .allowsHitTesting(interactive)
                        if focus == .edges, action == .seek, model.prefs.doubleTapMedia {
                            ForEach(MediaCommand.allCases, id: \.self) { command in
                                let along: CGFloat = command == .previous ? 0.13 : command == .next ? 0.87 : 0.50
                                let x = edge.vertical ? (edge == .left ? 19 : w - 19) : w * along
                                let y = edge.vertical ? h * (1 - along) : (edge == .top ? 19 : h - 19)
                                Image(systemName: command.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(edge.accent)
                                    .opacity(opacity(.edges))
                                    .position(x: x, y: y)
                                    .allowsHitTesting(false)
                                    .accessibilityLabel("Double-tap for " + command.title)
                            }
                        }
                    }
                }
                if focus == nil || [.talk, .hush, .wheel].contains(focus) {
                    ForEach([Feature.hush, .talk, .thumb, .peek, .wheel]) { f in
                        if focus == nil || f == focus {
                            let p = location(f)
                            mark(f, small: w < 410)
                                .opacity(opacity(f))
                                .position(x: w * CGFloat(p.x), y: h * CGFloat(p.y))
                                .allowsHitTesting(interactive)
                        }
                    }
                }
                if focus == nil || focus == .wheel {
                    if reader.feature == .wheel || (!reader.simulated && reader.feature == nil)
                        || (reader.simulated && model.demoFeature == .wheel && focus == nil)
                    {
                        WheelView(
                            profile: reader.currentProfile ?? model.editing, selected: reader.sector,
                            diameter: h * 0.68, compact: true, center: "Menu",
                            onSlot: interactive && reader.feature == nil
                                ? { index in
                                    model.slot = index; select(.wheel)
                                } : nil,
                            onCenter: interactive ? { select(.wheel) } : nil
                        )
                        .opacity(
                            model.prefs.defaultOff.contains(.wheel) || profile.disabled.contains(.wheel)
                                || profile.paused ? 0.25 : 1
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }
                }
                if reader.feature == .dial, let change = reader.adjustment, focus == nil || focus == .dial {
                    DialGauge(
                        reading: DialReading(
                            action: change, level: reader.displayedLevel(for: change),
                            steps: reader.steps, rotation: reader.dialRotation), diameter: min(214, h * 0.84)
                    )
                    .allowsHitTesting(false)
                } else if let change = reader.adjustment, focus == nil || focus == reader.feature {
                    AdjustmentReadout(reader: reader, action: change, small: w < 400)
                        .allowsHitTesting(false)
                }
                if let f = focus, f != .edges && f != .wheel, !reader.simulated, reader.contacts.isEmpty,
                    reader.frame == nil, reader.trail.isEmpty
                {
                    PadDiagram(
                        feature: f, alternate: !model.prefs.bottomAnchorLeft, oneFinger: model.prefs.talkWithOneFinger
                    )
                    .allowsHitTesting(false)
                }
                ContactLayer(reader: reader, ink: model.prefs.inkColor.color)
            }
            .frame(width: w, height: h)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: reader.contacts.isEmpty)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }

    private func opacity(_ f: Feature) -> Double {
        if profile.paused || model.prefs.defaultOff.contains(f) || profile.disabled.contains(f) { return 0.24 }
        if reader.contacts.isEmpty || reader.feature == f || f == .edges && reader.feature == nil { return 1 }
        return 0.34
    }

    private func select(_ f: Feature) { if interactive { model.page = .feature(f) } }
    private func location(_ f: Feature) -> Point {
        switch f {
        case .wheel: Point(0.5, 0.915)
        case .thumb: Point(model.prefs.bottomAnchorLeft ? 0.147 : 0.853, 0.877)
        case .peek: Point(model.prefs.bottomAnchorLeft ? 0.853 : 0.147, 0.877)
        case .talk: Point(0.50, 0.099)
        default: Point(0.147, 0.123)
        }
    }
    private func mark(_ f: Feature, small: Bool) -> some View {
        let active = reader.feature == f || hovering == f
        let symbol = f == .wheel ? "arrow.up" : f.icon
        return HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: small ? 12 : 14, weight: .semibold))
            if f == .wheel {
                Text(small ? "2" : "2 fingers").font(.system(size: small ? 10 : 11, weight: .semibold))
            } else if !small {
                Text(f == .talk ? "Talk" : f == .thumb ? "Thumb" : f == .hush ? "Hush" : "Peek")
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .foregroundStyle(active ? Color.white : f.color)
        .padding(.horizontal, small ? 7 : 11).frame(height: small ? 23 : 28)
        .background(active ? f.color : f.color.opacity(0.097), in: Capsule())
        .onHover { over in if over { hovering = f } else if hovering == f { hovering = nil } }
        .onTapGesture { select(f) }.accessibilityLabel(f.title).help(model.hint(for: f))
    }
}

private struct EdgeMark: View {
    let edge: RippleCore.Edge
    let action: Adjustment
    let level: Double?
    let muted: Bool
    let active: Bool
    let large: Bool
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let vertical = edge.vertical
        let color = edge.accent
        let length = vertical ? height * 0.56 : width * 0.51
        let x = edge == .left ? width * 0.027 : (edge == .right ? width * 0.973 : width * 0.5)
        let y = edge == .top ? height * 0.034 : (edge == .bottom ? height * 0.966 : height * 0.5)
        let leading = edge == .left ? 1.0 : -1.0
        ZStack {
            Capsule().fill(color.opacity(active ? 0.55 : (level == nil ? 0.43 : 0.17)))
                .frame(width: vertical ? (active ? 6 : 3) : length, height: vertical ? length : (active ? 5 : 2.6))
                .overlay(alignment: vertical ? .bottom : .leading) {
                    if let level {
                        let amount = length * level.limited(0...1)
                        Capsule().fill(color.opacity(active ? 1 : 0.76))
                            .frame(width: vertical ? nil : amount, height: vertical ? amount : nil)
                    }
                }
            if large {
                if vertical {
                    ForEach(0..<25, id: \.self) { i in
                        if !(10...14).contains(i) {
                            Capsule().fill(color.opacity(i % 4 == 0 ? 0.44 : 0.24)).frame(
                                width: i % 4 == 0 ? 10 : 5, height: 1.3
                            )
                            .offset(x: leading * 11, y: length * CGFloat(i - 12) / 24)
                        }
                    }
                }
                if let level {
                    Text(muted ? "Muted" : "\(Int((level*100).rounded()))%")
                        .font(.system(size: 11.5, weight: .medium)).monospacedDigit().fixedSize()
                        .foregroundStyle(color)
                        .offset(x: vertical ? leading * 51 : (edge == .top ? length / 2 + 48 : -length / 2 - 48))
                }
                Image(systemName: muted ? "speaker.slash.fill" : action.icon).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
                    .offset(x: vertical ? leading * 19 : (edge == .top ? length / 2 + 16 : -length / 2 - 16))
            }
        }
        .frame(width: vertical ? 28 : length + 28, height: vertical ? length : 22)
        .contentShape(Rectangle())
        .position(x: x, y: y)
        .accessibilityLabel("\(edge.label) edge, \(action.title)")
    }
}

private struct AdjustmentReadout: View {
    let reader: LiveReadout
    let action: Adjustment
    let small: Bool
    var body: some View {
        VStack(spacing: small ? 4 : 9) {
            Image(systemName: action == .seek ? (reader.steps < 0 ? "gobackward" : "goforward") : action.icon)
                .font(.system(size: small ? 16 : 26, weight: .medium))
                .foregroundStyle(reader.edge?.accent ?? Color.iris)
            Text(action.title).font(.system(size: small ? 11 : 14, weight: .semibold))
            if let level = reader.displayedLevel(for: action) {
                Text("\(Int((level*100).rounded()))%").font(
                    .system(size: small ? 15 : 26, weight: .semibold, design: .rounded))
                ProgressView(value: level).progressViewStyle(.linear).tint(reader.edge?.accent ?? Color.iris).frame(
                    width: small ? 86 : 141)
            } else {
                Text(action == .seek ? PlaybackTime.offset(reader.steps) : String(format: "%+d", reader.steps))
                    .font(.system(size: small ? 16 : 24, weight: .semibold, design: .rounded))
                if action == .seek {
                    let value = Double(reader.steps).limited(-60...60) / 60
                    let half: CGFloat = small ? 46 : 74
                    let color = reader.edge?.accent ?? .aqua
                    ZStack {
                        Capsule().fill(color.opacity(0.15)).frame(width: half * 2, height: 4)
                        Capsule().fill(color).frame(width: abs(value) * half, height: 4).offset(x: value * half / 2)
                        Capsule().fill(color.opacity(0.6)).frame(width: 1.5, height: 10)
                        Circle().fill(color).frame(width: 8, height: 8).offset(x: value * half)
                    }.accessibilityHidden(true)
                }
            }
        }
        .foregroundStyle(Color.ink).monospacedDigit()
        .padding(small ? 9 : 19)
        .background(Color.panel.opacity(0.91), in: RoundedRectangle(cornerRadius: 19))
        .shadow(color: .black.opacity(0.09), radius: 11, y: 5)
    }
}

private struct PadDiagram: View {
    let feature: Feature
    let alternate: Bool
    let oneFinger: Bool
    var body: some View {
        Canvas { ctx, s in
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s.width, y: y * s.height) }
            func dot(_ x: CGFloat, _ y: CGFloat, held: Bool = false) {
                let center = pt(x, y)
                let r = s.width * 0.027
                for scale: CGFloat in [1.8, 1.0] {
                    let rr = r * scale
                    let path = Path(
                        ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2))
                    ctx.fill(path, with: .color(feature.color.opacity(scale > 1 ? 0.14 : 0.94)))
                    if held || scale == 1 {
                        ctx.stroke(path, with: .color(scale == 1 ? .white : feature.color), lineWidth: 1.5)
                    }
                }
            }
            func arrow(_ a: CGPoint, _ b: CGPoint) {
                let angle = atan2(b.y - a.y, b.x - a.x)
                var path = Path(); path.move(to: a); path.addLine(to: b)
                for delta in [-0.62, 0.62] {
                    path.move(to: b);
                    path.addLine(to: CGPoint(x: b.x - 9 * cos(angle + delta), y: b.y - 9 * sin(angle + delta)))
                }
                ctx.stroke(path, with: .color(feature.color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
            switch feature {
            case .peek:
                dot(alternate ? 0.11 : 0.89, 0.91, held: true)
                dot(alternate ? 0.21 : 0.79, 0.73, held: true)
            case .thumb:
                let center: CGFloat = alternate ? 0.85 : 0.15
                dot(center - 0.065, 0.89, held: true)
                dot(center + 0.065, 0.89, held: true)
                arrow(pt(0.32, 0.5), pt(0.74, 0.5)); dot(0.32, 0.5)
            case .talk:
                if oneFinger {
                    dot(0.5, 0.1, held: true)
                } else {
                    dot(0.41, 0.15, held: true); dot(0.59, 0.15, held: true)
                }
            case .hush: dot(0.09, 0.25, held: true); dot(0.23, 0.25, held: true)
            case .windows:
                for y in [0.4, 0.6] { arrow(pt(0.35, y), pt(0.72, y)); dot(0.35, y) }
            case .middle: dot(0.35, 0.54); dot(0.50, 0.46); dot(0.65, 0.54)
            case .dial:
                let r = s.height * 0.28
                let center = pt(0.5, 0.5)
                var path = Path()
                for i in 0..<36 {
                    let a = CGFloat(i) * CGFloat.pi / 18, long = i % 3 == 0
                    let start = r + (long ? 6 : 10)
                    path.move(to: CGPoint(x: center.x + start * cos(a), y: center.y + start * sin(a)))
                    path.addLine(to: CGPoint(x: center.x + (r + 14) * cos(a), y: center.y + (r + 14) * sin(a)))
                }
                ctx.stroke(path, with: .color(feature.color.opacity(0.48)), lineWidth: 1.2)
                dot(0.325, 0.50); dot(0.675, 0.50)
            case .capture:
                let box = Path(
                    roundedRect: CGRect(
                        x: s.width * 0.2, y: s.height * 0.2, width: s.width * 0.6, height: s.height * 0.6),
                    cornerRadius: 4)
                ctx.fill(box, with: .color(feature.color.opacity(0.1)))
                ctx.stroke(box, with: .color(feature.color), style: StrokeStyle(lineWidth: 1.6, dash: [5, 4]))
                dot(0.2, 0.2); dot(0.8, 0.8)
            case .ink:
                var path = Path()
                path.move(to: pt(0.22, 0.62))
                path.addCurve(to: pt(0.77, 0.39), control1: pt(0.55, -0.22), control2: pt(0.37, 1.2))
                ctx.stroke(path, with: .color(feature.color), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                dot(0.77, 0.39)
            default: break
            }
        }
    }
}

private struct ContactLayer: View {
    let reader: LiveReadout
    let ink: Color
    var body: some View {
        let contacts = reader.contacts, path = reader.trail, frame = reader.frame
        Canvas { ctx, s in
            if let frame {
                let rect = Path(frame.scaled(to: s))
                ctx.fill(rect, with: .color(Color.sky.opacity(0.07)))
                ctx.stroke(rect, with: .color(Color.sky), lineWidth: 2)
            }
            func location(_ t: Contact) -> CGPoint {
                CGPoint(x: CGFloat(t.point.x) * s.width, y: CGFloat(t.point.y) * s.height)
            }
            for (a, b) in zip(path, path.dropFirst()) {
                var stroke = Path(); stroke.move(to: location(a)); stroke.addLine(to: location(b))
                ctx.stroke(
                    stroke, with: .color(ink),
                    style: StrokeStyle(lineWidth: CGFloat(2 + 7 * a.strength), lineCap: .round))
            }
            for t in contacts {
                let color = t.palm ? Color.detail : Color.accentFill
                let center = location(t)
                let r = CGFloat(0.038 + t.strength * 0.048) * s.height
                let circle = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
                ctx.fill(circle, with: .color(color.opacity(0.19)))
                ctx.stroke(circle, with: .color(color.opacity(0.8)), lineWidth: 1.6)
                let inner = r * 0.55
                let tip = Path(
                    ellipseIn: CGRect(x: center.x - inner, y: center.y - inner, width: 2 * inner, height: 2 * inner))
                ctx.fill(tip, with: .color(color))
                ctx.stroke(tip, with: .color(.white), lineWidth: 1.5)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
