import Foundation
import CoreGraphics

/// Ordinary two-finger scrolling should not pay for a window-server or
/// Accessibility lookup. Ask once, after an early horizontal or pinch cue.
public struct WindowIntent: Sendable {
    private var pair: [Contact] = []
    private var done = false
    public init() {}
    public mutating func check(_ points: [Contact]) -> Bool {
        guard !done, points.count == 2 else { return false }
        let current = points.sorted { $0.id < $1.id }
        if pair.isEmpty { pair = current; return false }
        guard current.map(\.id) == pair.map(\.id), !current.contains(where: \.palm) else { done = true; return false }
        let delta = (current[0].point - pair[0].point + current[1].point - pair[1].point) * 0.5
        let span = (current[0].point - current[1].point).physical.magnitude
        let before = (pair[0].point - pair[1].point).physical.magnitude
        if abs(span - before) > 0.06 || abs(delta.x) > 0.035 && abs(delta.y) < abs(delta.x) {
            done = true
            return true
        }
        if abs(delta.y) > 0.065 { done = true }
        return false
    }
}

public enum WindowGeometry {
    /// Flipping is an involution. The reference is the menu bar display, not the
    /// screen containing the current pointer (which can have a negative origin).
    public static func flipped(_ frame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    public static func tile(on visible: CGRect, side: Side, split: Double = 0.5) -> CGRect {
        let x = (visible.minX + visible.width * CGFloat(split.limited(0.2...0.8))).rounded()
        let left = side == .left
        return CGRect(
            x: left ? visible.minX : x, y: visible.minY, width: left ? x - visible.minX : visible.maxX - x,
            height: visible.height)
    }

    public static func neighbor(of source: CGRect, in screens: [CGRect], toward direction: Side) -> CGRect? {
        let candidates = screens.filter { direction == .left ? $0.midX < source.midX - 1 : $0.midX > source.midX + 1 }
        func score(_ target: CGRect) -> CGFloat { abs(target.midX - source.midX) + abs(target.midY - source.midY) * 2 }
        return candidates.min { score($0) < score($1) }
    }

    public static func moved(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        let w = min(window.width, target.width), h = min(window.height, target.height)
        let dx = ((window.minX - source.minX) / max(1, source.width - window.width)).limited(0...1)
        let dy = ((window.minY - source.minY) / max(1, source.height - window.height)).limited(0...1)
        let x = (target.minX + dx * (target.width - w)).rounded()
        let y = (target.minY + dy * (target.height - h)).rounded()
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
