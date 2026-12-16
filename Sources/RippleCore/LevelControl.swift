import Foundation
import CoreGraphics

/// Model an output explicitly. If the user adjusts the device while hushed, respect
/// that change. Never write a previous device's volume to a newly attached one.
public protocol LevelControl {
    func read() -> Double?
    func write(_ value: Double) -> Bool
}

public final class Hush {
    private var saved: (any LevelControl, Double, Double)?
    public var isActive: Bool { saved != nil }
    public init() {}
    public func lower(_ device: any LevelControl, scale: Double) -> Bool {
        guard saved == nil, let before = device.read(), (0...1).contains(before), scale.isFinite else { return false }
        let after = before * scale.limited(0...1)
        guard device.write(after) else { return false }
        // Some Core Audio devices acknowledge a set before a read reflects it.
        // Save the requested level in that case, while respecting real quantization.
        let readback = device.read() ?? after
        let settled = abs(readback - before) < 0.000_01 ? after : readback
        saved = (device, before, settled)
        return true
    }
    @discardableResult public func restore() -> Bool {
        guard let (device, original, lowered) = saved else { return true }
        saved = nil
        guard let now = device.read() else { return false }
        if abs(now - lowered) > 0.012 && abs(now - original) > 0.000_01 { return true }
        return device.write(original)
    }
}

public struct PadRect: Equatable, Sendable {
    public let origin: Point
    public let size: Point

    public init(_ a: Point, _ b: Point) {
        let p = a.clamped, q = b.clamped
        origin = Point(min(p.x, q.x), min(p.y, q.y))
        size = Point(abs(p.x - q.x), abs(p.y - q.y))
    }
    public func scaled(to size: CGSize) -> CGRect {
        let x: CGFloat = CGFloat(self.origin.x) * size.width
        let y: CGFloat = CGFloat(self.origin.y) * size.height
        let w: CGFloat = CGFloat(self.size.x) * size.width
        let h: CGFloat = CGFloat(self.size.y) * size.height
        return CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: w, height: h))
    }
}

public enum FrameChoice: String, CaseIterable, Identifiable, Sendable {
    case copy, text, pin, draft, still
    public func resolved(saveToStill: Bool) -> Self {
        self == .pin && saveToStill ? .still : self
    }
    public static func options(saveToStill: Bool, installed: Bool) -> [Self] {
        var items: [Self] = [.copy, .text, saveToStill ? .still : .pin, .draft]
        if saveToStill { items.append(.pin) } else if installed { items.append(.still) }
        return items
    }
    public func shortcut(saveToStill: Bool) -> String {
        if self == .still { return saveToStill ? "→" : "⌘S" }
        return self == .pin && saveToStill ? "P" : arrow
    }
    public var id: Self { self }
    public var title: String {
        switch self {
        case .copy: "Copy";
        case .text: "Read text";
        case .pin: "Pin";
        case .still: "Save to Still"
        case .draft: "Draft"
        }
    }
    public var arrow: String {
        switch self {
        case .copy: "←";
        case .text: "↑";
        case .pin: "→";
        case .still: "→"
        case .draft: "↓"
        }
    }
    public var icon: String {
        switch self {
        case .copy: "doc.on.doc";
        case .text: "text.viewfinder";
        case .pin: "pin";
        case .still: "square.stack.3d.up"
        case .draft: "square.and.pencil"
        }
    }
    public static func from(_ delta: Point) -> Self? {
        guard delta.physical.magnitude > 0.12 else { return nil }
        if abs(delta.x) * 1.6 > abs(delta.y) * 1.2 { return delta.x < 0 ? .copy : .pin }
        if abs(delta.y) > abs(delta.x) * 1.6 * 1.2 { return delta.y < 0 ? .text : .draft }
        return nil
    }
}

/// Capture has two explicit phases. Releasing one of the selection fingers must
/// not count as a swipe. A third finger invalidates the whole current stroke.
public struct FrameSelection: Sendable {
    public var rect: PadRect?
    public private(set) var ready = false
    public private(set) var choice: FrameChoice?
    private var start: Contact?
    private var choosing = false
    private var ignore = false
    public init() {}

    public mutating func update(_ touches: [Contact]) -> FrameChoice? {
        if touches.isEmpty {
            let action = ignore ? nil : choice
            ignore = false
            if choosing { ready = !ignore && (rect?.size.x ?? 0) > 0.008 && (rect?.size.y ?? 0) > 0.008 }
            start = nil
            choosing = false
            choice = nil
            return action
        }
        if touches.count > 2
            || touches.contains(where: { $0.palm || !(0...1).contains($0.point.x) || !(0...1).contains($0.point.y) })
            || Set(touches.map(\.id)).count != touches.count
        {
            ignore = true
            choice = nil
            if choosing { rect = nil }
        }
        if ignore { return nil }
        if touches.count == 2 {
            ready = false
            choice = nil
            choosing = true
            rect = PadRect(touches[0].point, touches[1].point)
        } else if ready && !choosing {
            if let start {
                guard touches[0].id == start.id else { ignore = true; choice = nil; return nil }
                choice = FrameChoice.from(touches[0].point - start.point)
            } else {
                start = touches[0]
            }
        }
        return nil
    }

    public mutating func mouseSelection(_ a: Point, _ b: Point, ended: Bool) {
        choosing = false
        ignore = false
        rect = PadRect(a, b)
        ready = ended && (rect?.size.x ?? 0) > 0.003 && (rect?.size.y ?? 0) > 0.003
        start = nil
        choice = nil
    }
}
