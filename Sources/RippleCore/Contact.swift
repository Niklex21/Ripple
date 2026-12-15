import Foundation

/// All gesture math uses unit coordinates, with y increasing down from the keyboard.
public struct Point: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public static func - (lhs: Point, rhs: Point) -> Point { Point(lhs.x - rhs.x, lhs.y - rhs.y) }
    public static func + (lhs: Point, rhs: Point) -> Point { Point(lhs.x + rhs.x, lhs.y + rhs.y) }
    public static func * (lhs: Point, rhs: Double) -> Point { Point(lhs.x * rhs, lhs.y * rhs) }
    public var physical: Point { Point(x * 1.6, y) }
    public var magnitude: Double { hypot(x, y) }
    public var angle: Double { atan2(y, x) }
    public var clamped: Point { Point(x.limited(0...1), y.limited(0...1)) }
}

extension Comparable {
    public func limited(_ bounds: ClosedRange<Self>) -> Self {
        min(bounds.upperBound, max(bounds.lowerBound, self))
    }
}

public struct Contact: Equatable, Sendable {
    public let id: Int
    public var point: Point
    /// Estimated contact strength. The system pressure event is used for ink whenever available.
    public let strength: Double
    public let palm: Bool
    public init(_ id: Int, _ x: Double, _ y: Double, _ strength: Double = 0.2, palm: Bool = false) {
        self.id = id
        self.point = Point(x, y)
        self.strength = strength.limited(0...1)
        self.palm = palm
    }
}

public enum ContactDecoder {
    public static let stride = 96

    // The macOS contact ABI is private. Read only the known prefix of each record and
    // fail closed on unexpected data. Don't retain any of the framework's memory.
    public static func decode(_ bytes: UnsafeRawBufferPointer, count: Int) -> [Contact]? {
        guard (0...16).contains(count), bytes.count >= count * stride else { return nil }
        var result: [Contact] = []
        for i in 0..<count {
            let base = i * stride
            func int(_ off: Int) -> Int { Int(bytes.loadUnaligned(fromByteOffset: base + off, as: Int32.self)) }
            func scalar(_ off: Int) -> Double {
                Double(bytes.loadUnaligned(fromByteOffset: base + off, as: Float.self))
            }
            let state = int(20), id = int(16)
            guard (0...8).contains(state) else { return nil }
            guard state == 3 || state == 4 else { continue }
            let x = scalar(32), y = scalar(36), area = scalar(48), major = scalar(60), minor = scalar(64)
            guard id >= 0, !result.contains(where: { $0.id == id }),
                (-0.12...1.12).contains(x), (-0.12...1.12).contains(y),
                area.isFinite, major.isFinite, minor.isFinite
            else { return nil }
            let palm = major > 26 || minor > 20 || area > 3.2
            result.append(Contact(id, x.limited(0...1), (1 - y).limited(0...1), (area - 0.18) / 1.35, palm: palm))
        }
        return result
    }
}
