import Foundation

/// Practice animations are contact recordings synthesized in normalized pad
/// coordinates. They deliberately use the production recognizer.
public enum Demo {
    public static func scrub(_ edge: Edge, fraction t: Double) -> [Contact] {
        guard t < 0.94 else { return [] }
        let x = ((t - 0.07) / 0.83).limited(0...1)
        let travel = 0.45 + 0.30 * sin(x * .pi * 1.55)
        let inward = 0.022 + 0.12 * ((x - 0.74) / 0.12).limited(0...1)
        switch edge {
        case .top: return [Contact(1, travel, inward)]
        case .bottom: return [Contact(1, travel, 1 - inward)]
        case .left: return [Contact(1, inward, 1 - travel)]
        case .right: return [Contact(1, 1 - inward, 1 - travel)]
        }
    }
    public static func frames(for feature: Feature, fraction t: Double, config: Preferences) -> [Contact] {
        let u = t.limited(0...1)
        func ramp(_ a: Double, _ b: Double) -> Double {
            let x = ((u - a) / (b - a)).limited(0...1)
            return x * x * (3 - 2 * x)
        }
        func point(_ x: Double, _ y: Double, _ id: Int = 1, _ s: Double = 0.4) -> Contact { Contact(id, x, y, s) }
        guard u < 0.91 else { return [] }
        switch feature {
        case .wheel:
            let y = 0.965 - ramp(0.06, 0.28) * 0.148
            if u < 0.34 { return [point(0.436, y), point(0.564, y, 2)] }
            let angle = -.pi / 2 + ramp(0.48, 0.81) * .pi / 2
            let radius = 0.10 * ramp(0.36, 0.48)
            return [point(0.564 + radius * cos(angle) / 1.6, y + radius * sin(angle), 2)]
        case .thumb:
            let x = config.bottomAnchorLeft ? 0.15 : 0.85
            let anchors = [point(x - 0.065, 0.91), point(x + 0.065, 0.91, 2)]
            if (0.35...0.43).contains(u) { return anchors + [point(0.65, 0.44, 3)] }
            return u >= 0.56 && u < 0.86 ? anchors + [point(0.37 + 0.32 * ramp(0.56, 0.82), 0.46, 4)] : anchors
        case .edges:
            return [point(0.98 - 0.16 * ramp(0.45, 0.58), 0.82 - 0.36 * ramp(0.05, 0.44) - 0.28 * ramp(0.6, 0.85))]
        case .peek:
            let x = config.bottomAnchorLeft ? 0.85 : 0.15
            let pressure = 0.22 + 0.6 * ramp(0.5, 0.75)
            return [point(x - 0.065, 0.91, 1, pressure), point(x + 0.065, 0.91, 2, pressure)]
        case .windows:
            let x = 0.35 + 0.17 * ramp(0.06, 0.29) + 0.10 * ramp(0.55, 0.82)
            return [point(x, 0.42), point(x + 0.16, 0.42, 2)]
        case .dial:
            let a = 1.72 * ramp(0.04, 0.82), d = 0.20 + 0.105 * ramp(0.38, 0.80)
            let x = cos(a) * d / 1.6, y = sin(a) * d
            return [point(0.5 - x, 0.5 - y), point(0.5 + x, 0.5 + y, 2)]
        case .middle:
            let pulse = u.truncatingRemainder(dividingBy: 0.34)
            return pulse < 0.045 ? [point(0.36, 0.5), point(0.5, 0.43, 2), point(0.64, 0.5, 3)] : []
        case .capture:
            let s = ramp(0.03, 0.39)
            if u < 0.52 { return [point(0.4 - 0.21 * s, 0.43 - 0.21 * s), point(0.6 + 0.21 * s, 0.57 + 0.2 * s, 2)] }
            return u > 0.59 ? [point(0.5, 0.64 - 0.4 * ramp(0.6, 0.86))] : []
        case .ink:
            let f = ramp(0.02, 0.85)
            return [point(0.20 + 0.60 * f, 0.5 - sin(2.3 * Double.pi * f) * 0.14, 1, 0.25 + 0.65 * sin(Double.pi * f))]
        case .talk: return config.talkWithOneFinger ? [point(0.5, 0.065)] : [point(0.43, 0.10), point(0.57, 0.10, 2)]
        case .hush: return [point(0.09, 0.105), point(0.205, 0.11, 2)]
        }
    }
}
