import Foundation

public enum Side: String, Equatable, Sendable {
    case left, right
}

public enum Placement: Equatable, Sendable {
    case snap(Side)
    case move(Side)
    case pair(Side, Double)
    case maximize, minimize, restore

    public var title: String {
        switch self {
        case .snap(let side): "Tile \(side.rawValue)"
        case .move(let side): "Move \(side.rawValue)"
        case .pair(_, let ratio): "Pair  \(Int((ratio*100).rounded())) / \(Int(((1-ratio)*100).rounded()))"
        case .maximize: "Fill screen"
        case .minimize: "Minimize"
        case .restore: "Restore"
        }
    }
}

public enum MediaCommand: CaseIterable, Equatable, Sendable {
    case previous, playPause, next

    public var title: String {
        switch self {
        case .previous: "Previous"
        case .playPause: "Play / Pause"
        case .next: "Next"
        }
    }

    public var icon: String {
        switch self {
        case .previous: "backward.end.fill"
        case .playPause: "playpause.fill"
        case .next: "forward.end.fill"
        }
    }
}

public enum GestureEvent: Equatable, Sendable {
    case begin(Feature)
    case end(Feature, cancelled: Bool)
    case adjust(Adjustment, Int)
    case toggleMute
    case media(MediaCommand)
    case thumbPress(Int)
    case thumb(Int)
    case middle
    case middleDrag(Point)
    case highlight(Int?)
    case choose(Int)
    case switchWindow
    case preview(Placement?)
    case place(Placement)
}

public struct GestureContext: Sendable {
    public var preferences: Preferences
    public var profile: Profile
    public var dialModifier = false
    public var overTitleBar = false
    public var canTalk = false
    public var blocked = false

    public init(preferences: Preferences = Preferences(), profile: Profile = Profile()) {
        self.preferences = preferences
        self.profile = profile
    }

    func has(_ f: Feature) -> Bool {
        !profile.paused && !profile.disabled.contains(f) && !preferences.defaultOff.contains(f)
    }
}

public enum WheelMath {
    public static let directions = [
        "Up", "Upper right", "Right", "Lower right", "Lower left", "Left", "Upper left", "Top left",
    ]

    // Eight 36° actions share the arc above a double-width cancel wedge.
    // Offset by 9° to keep direct up, left and right off sector boundaries.
    public static let step = Double.pi / 5
    public static let cancelAngle = 2.25 * step
    public static func angle(_ index: Int) -> Double {
        (Double(index < 4 ? index : index + 2) - 2.25) * step
    }

    public static func sector(_ vector: Point, deadZone: Double, current: Int?) -> Int? {
        let threshold = current == nil ? deadZone : deadZone * 0.78
        guard vector.magnitude >= threshold else { return nil }
        let heading = vector.angle
        guard abs(delta(heading - cancelAngle)) > step else { return nil }
        if let current, (0..<8).contains(current), abs(delta(heading - angle(current))) < step / 2 + 0.05 {
            return current
        }
        return (0..<8).first { abs(delta(heading - angle($0))) <= step / 2 + 1e-9 }
    }
    public static func delta(_ angle: Double) -> Double { atan2(sin(angle), cos(angle)) }
}

/// A session owns one gesture from first contact to lift. It never posts events
/// or calls macOS, which lets the same recognizer run in the practice surface.
public struct GestureEngine: Sendable {
    public private(set) var active: Feature?
    public private(set) var highlighted: Int?
    public private(set) var activeEdge: Edge?
    public private(set) var origin: Point?
    public private(set) var quarantined = false
    /// A short, directed lead-in to a gesture. Only the pointer uses this
    /// signal. No action or overlay is allowed until full recognition.
    public private(set) var preparingGesture = false
    public var tracking: Bool { first != nil || quarantined }

    // Only the first eligible tap survives the reset between contacts.
    private struct EdgeTap: Sendable {
        let event: GestureEvent
        let edge: Edge
        let point: Point
        let liftedAt: Double
        let profile: String
    }
    private var firstTap: EdgeTap?
    public private(set) var justTappedEdge = false
    private var first: Contact?
    private var began = 0.0
    private var firstPair: [Contact] = []
    private var starts: [Int: Point] = [:]
    private var highCount = 0
    private var lastPoint: Point?
    private var lastTime: Double?
    private var maxTravel = 0.0
    private var residual = 0.0
    public var thumbMoving: Bool { active == .thumb && secondary != nil && axis != nil }
    private var secondary: Contact?
    private var secondaryAt = 0.0
    private var previousThumbDirection: Int?
    private var secondaryTravel = 0.0
    private enum Axis: Sendable { case horizontal, vertical }
    private var axis: Axis?
    private var previousAngle = 0.0
    private var dialMotion = 0.0
    public private(set) var dialRotation = 0.0
    private var leftEdgeBand = Set<Edge>()
    private var candidateWindow = false
    private var candidateWheel = false
    private var wheelFinger: Contact?
    private var steeringSolo = false
    private var handoffAt = 0.0
    public var wheelPending: Bool { candidateWheel && highCount == 2 && lastTouchCount == 2 && active == nil }
    private var candidateDial = false
    private var pairStart = 0.0
    private var snapSince: Double?
    private var snapAnchor: Point?
    private var placement: Placement?
    private var peekSelected = false
    private var maxTouchMovement = 0.0
    private var lastTouchCount = 0
    private var trioBegan: Double?
    private var dragOrigin: Point?
    private var dragging = false
    public init() {}

    public mutating func cancel(untilLift: Bool = true) -> [GestureEvent] {
        let events: [GestureEvent] = active.map { [.end($0, cancelled: true)] } ?? []
        self = GestureEngine()
        quarantined = untilLift
        return events
    }

    public mutating func clickPeek() -> [GestureEvent] {
        guard active == .peek, !peekSelected else { return [] }
        peekSelected = true
        return [.switchWindow]
    }

    public mutating func update(_ contacts: [Contact], at time: Double, context c: GestureContext) -> [GestureEvent] {
        preparingGesture = false
        justTappedEdge = false
        guard time.isFinite, time >= (lastTime ?? 0) else { return cancel(untilLift: !contacts.isEmpty) }
        lastTime = time
        if quarantined || c.blocked || c.profile.paused || contacts.count > 3
            || contacts.contains(where: {
                $0.palm || !(0...1).contains($0.point.x) || !(0...1).contains($0.point.y) || !$0.strength.isFinite
            })
        {
            return cancel(untilLift: !contacts.isEmpty)
        }
        if contacts.isEmpty {
            if first == nil {
                if let tap = firstTap, time - tap.liftedAt > 0.32 { firstTap = nil }
                return []
            }
            return lift(at: time, context: c)
        }
        let count = contacts.count
        guard Set(contacts.map(\.id)).count == count else { return cancel() }
        if first == nil {
            first = contacts[0]
            began = time
            lastPoint = first?.point
        }
        guard let initial = first else { return [] }
        let elapsed = time - began
        let cfg = c.preferences
        for contact in contacts {
            if starts[contact.id] == nil { starts[contact.id] = contact.point }
            let start = starts[contact.id] ?? contact.point
            maxTouchMovement = max(maxTouchMovement, (contact.point - start).physical.magnitude)
        }
        highCount = max(count, highCount)
        let previousCount = lastTouchCount
        lastTouchCount = count
        if active == .thumb || active == .peek {
            // Keep the original two fingers anchored. A command finger must
            // never take over for a lifted anchor or start a middle click.
            guard
                firstPair.allSatisfy({ anchor in
                    guard let current = contacts.first(where: { $0.id == anchor.id }) else { return false }
                    return (current.point - anchor.point).physical.magnitude < 0.115
                })
            else { return cancel() }
            if active == .peek { return count == 2 ? [] : cancel() }
            let finger = contacts.first { touch in !firstPair.contains { $0.id == touch.id } }
            return handleThumb(finger, at: time, context: c)
        }
        if active == .talk && cfg.talkWithOneFinger {
            guard count == 1, contacts[0].id == initial.id, maxTouchMovement < 0.095 else { return cancel() }
            return []
        }
        if active == .hush || active == .talk {
            guard count == 2, contacts.allSatisfy({ starts[$0.id] != nil }),
                contacts.map(\.id).sorted() == firstPair.map(\.id).sorted(),
                maxTouchMovement < 0.16
            else { return cancel() }
            return []
        }
        if active == .windows || active == .dial {
            if count == 1, previousCount == 2, firstPair.contains(where: { $0.id == contacts[0].id }) {
                return finishPair()
            }
            guard count == 2 else { return cancel() }
        }
        if active == .wheel {
            // A quick, staggered release keeps the current selection. If the
            // remaining fingertip moves, use its handoff position as center.
            if count == 1, let finger = contacts.first, firstPair.contains(where: { $0.id == finger.id }) {
                guard let anchor = wheelFinger else {
                    wheelFinger = finger
                    handoffAt = time
                    return []
                }
                guard finger.id == anchor.id else { return cancel() }
                if !steeringSolo {
                    guard (finger.point - anchor.point).physical.magnitude >= 0.025 || time - handoffAt > 0.22 else {
                        return []
                    }
                    steeringSolo = true
                    origin = anchor.point
                }
                return steer(finger.point, config: cfg)
            }
            guard count == 2, wheelFinger == nil else { return cancel() }
        }
        if active == .edges, count != 1 {
            return cancel()
        }
        // A three-finger tap can arrive in one, two, or three successive frames.
        // Don't reinterpret staggered lifts as fresh gestures.
        if highCount == 3 {
            guard c.has(.middle), starts.count == 3, active == nil || active == .middle else { return cancel() }
            let center = contacts.reduce(Point(0, 0)) { $0 + $1.point } * (1 / Double(count))
            if active == .middle {
                guard count == 3, let origin = dragOrigin else { return cancel() }
                let delta = center - origin
                guard dragging || delta.physical.magnitude > 0.024 else { return [] }
                dragging = true
                return [.middleDrag(delta)]
            }
            guard maxTouchMovement < 0.043 else { return cancel() }
            if count == 3, trioBegan == nil { trioBegan = time }
            if elapsed <= cfg.middleTime {
                preparingGesture = true
                return []
            }
            guard count == 3, cfg.middleDrag, c.profile.middleAction == nil, let trioBegan else { return cancel() }
            preparingGesture = true
            if time - trioBegan >= cfg.holdDelay {
                active = .middle
                dragOrigin = center
                return [.begin(.middle)]
            }
            return []
        }
        if count == 2 {
            if firstPair.isEmpty {
                guard elapsed <= 0.18, maxTravel < 0.09 else { return cancel() }
                firstPair = contacts.sorted { $0.id < $1.id }
                pairStart = time
                previousAngle = vector(firstPair).angle
                candidateDial = c.has(.dial) && c.profile.dial != .disabled && (c.dialModifier || cfg.dialKey == .none)
                candidateWindow = c.has(.windows) && !(candidateDial && c.dialModifier)
                // Require a bottom-center pair with both fingertips near the
                // edge. Ordinary one-finger movement is never a menu trigger.
                let center = midpoint(firstPair)
                candidateWheel =
                    c.has(.wheel) && !(candidateDial && c.dialModifier)
                    && (0.30...0.70).contains(center.x) && center.y >= 1 - max(0.10, cfg.edgeWidth)
                    && firstPair.allSatisfy { $0.point.y >= 0.855 }
                    && (0.035...0.43).contains(abs(firstPair[0].point.x - firstPair[1].point.x))
            }
            return handlePair(contacts.sorted { $0.id < $1.id }, at: time, context: c)
        }
        guard highCount == 1, contacts[0].id == initial.id else { return cancel() }
        let p = contacts[0].point, anchor = initial.point
        let delta = p - anchor
        maxTravel = max(maxTravel, delta.physical.magnitude)
        let old = lastPoint ?? anchor
        lastPoint = p
        if let edge = activeEdge, active == .edges { return slide(edge, from: old, to: p, context: c) }

        if c.has(.edges), elapsed < 0.9 {
            let vertical: Edge = anchor.x < 0.5 ? .left : .right
            let horizontal: Edge = anchor.y < 0.5 ? .top : .bottom
            for edge in [vertical, horizontal] where edge.distance(anchor) <= cfg.edgeWidth {
                let along = abs(edge.value(p) - edge.value(anchor))
                let cross = abs(edge.distance(p) - edge.distance(anchor))
                guard !leftEdgeBand.contains(edge), let action = c.profile.edges[edge], action != .disabled else {
                    continue
                }
                if cross > max(0.012, along * 1.05) {
                    leftEdgeBand.insert(edge)
                    continue
                }
                // Guard the first hardware movement, before the slider has
                // crossed its action threshold. Hand off immediately on inward
                // movement, button down, an extra finger or disabled controls.
                let starting = along < 0.006 && cross < 0.004
                let parallel = along >= 0.003 && cross < along * 0.70
                if starting || parallel { preparingGesture = true }
                if along > (edge.vertical ? 0.048 : 0.039), cross < along * 0.70 {
                    active = .edges
                    activeEdge = edge
                    return [.begin(.edges)] + slide(edge, from: anchor, to: p, context: c)
                }
            }
        }
        if cfg.talkWithOneFinger, c.has(.talk), c.canTalk,
            maxTravel <= 0.028, elapsed >= cfg.holdDelay, anchor.y < 0.095, (0.30...0.82).contains(anchor.x)
        {
            active = .talk
            return [.begin(.talk)]
        }
        if maxTravel > 0.25 || elapsed > 1.0 { return cancel() }
        return []
    }

    private mutating func steer(_ p: Point, config: Preferences) -> [GestureEvent] {
        guard let origin else { return [] }
        let vector = (p - origin).physical
        // Keep a short turning radius after long flicks. Excess travel
        // carries the center along, so changing direction stays easy.
        let radius = config.wheelRadius * (steeringSolo ? 0.8 : 1)
        let limit = radius * 1.8
        if steeringSolo && vector.magnitude > limit { self.origin = p - (p - origin) * (limit / vector.magnitude) }
        let index = WheelMath.sector(vector, deadZone: radius, current: highlighted)
        guard highlighted != index else { return [] }
        highlighted = index
        return [.highlight(index)]
    }

    private mutating func slide(_ edge: Edge, from old: Point, to p: Point, context c: GestureContext) -> [GestureEvent]
    {
        guard let adjustment = c.profile.edges[edge], adjustment != .disabled else { return cancel() }
        let precision = edge.distance(p) > c.preferences.edgeWidth + 0.035 ? 0.25 : 1.0
        let distance = edge.value(p) - edge.value(old)
        residual += distance * adjustment.steps * precision * c.preferences.sensitivity
        return steps(adjustment)
    }

    private mutating func steps(_ action: Adjustment) -> [GestureEvent] {
        guard residual.isFinite else { return cancel() }
        let maxDelta: Double = action == .seek ? 240 : 50
        let n = Int(residual.limited(-maxDelta...maxDelta))
        guard n != 0 else { return [] }
        residual -= Double(n)
        return [.adjust(action, n)]
    }

    private mutating func handleThumb(_ finger: Contact?, at time: Double, context c: GestureContext) -> [GestureEvent]
    {
        guard let finger else { return finishThumb(at: time) }
        guard let down = secondary else {
            lastPoint = nil
            secondary = finger
            previousThumbDirection = nil
            secondaryAt = time
            axis = nil
            secondaryTravel = 0
            return [.thumbPress(finger.point.x < 0.5 ? 0 : 1)]
        }
        guard down.id == finger.id else { return cancel() }
        let d = finger.point - down.point
        secondaryTravel = max(secondaryTravel, d.physical.magnitude)
        if axis == .vertical { return [] }
        if axis == nil, abs(d.y) > 0.19, abs(d.x) < 0.075 {
            axis = .vertical
            if d.y > 0 && !c.preferences.thumbClosing { return [] }
            return [.thumb(d.y < 0 ? 2 : 3)]
        }
        if axis == nil, abs(d.x) > 0.084, abs(d.y) < 0.095 {
            axis = .horizontal
            residual = d.x
            lastPoint = finger.point
        } else if axis == .horizontal, let previous = lastPoint, secondaryTravel >= 0.1, abs(d.y) < 0.125 {
            residual += finger.point.x - previous.x
            lastPoint = finger.point
        } else {
            return []
        }
        let threshold = 0.084 / c.preferences.sensitivity
        let ticks = Int((residual / threshold).limited(-5...5))
        residual -= Double(ticks) * threshold
        guard ticks != 0 else { return [] }
        let index = ticks > 0 ? 1 : 0
        let previous = previousThumbDirection
        previousThumbDirection = index
        if !c.profile.thumb[index].action.repeatsWhileSliding { return previous == index ? [] : [.thumb(index)] }
        return Array(repeating: .thumb(index), count: abs(ticks))
    }

    private mutating func finishThumb(at time: Double) -> [GestureEvent] {
        defer { secondary = nil; residual = 0; lastPoint = nil }
        guard let down = secondary, axis == nil, time - secondaryAt < 0.32, secondaryTravel < 0.053 else { return [] }
        return [.thumb(down.point.x < 0.5 ? 0 : 1)]
    }

    private func vector(_ contacts: [Contact]) -> Point { (contacts[1].point - contacts[0].point).physical }
    private func midpoint(_ contacts: [Contact]) -> Point { (contacts[1].point + contacts[0].point) * 0.5 }

    private mutating func handlePair(_ pair: [Contact], at time: Double, context c: GestureContext) -> [GestureEvent] {
        guard pair[0].id == firstPair[0].id, pair[1].id == firstPair[1].id else { return cancel() }
        let cfg = c.preferences
        let elapsed = time - pairStart
        let center = midpoint(pair), start = midpoint(firstPair)
        if active == .wheel { return steer(center, config: cfg) }
        let v = vector(pair), initial = vector(firstPair)
        let move = center - start
        let spread = v.magnitude - initial.magnitude
        if candidateWheel, active == nil {
            let up = -move.y
            let pulls = (firstPair[0].point.y - pair[0].point.y, firstPair[1].point.y - pair[1].point.y)
            let aligned =
                abs(move.x) < max(0.035, up * 0.57) && abs(move.x) < 0.085
                && abs(spread) < 0.09 && abs(pulls.0 - pulls.1) < 0.10
            if elapsed < 0.95, up >= -0.026, aligned {
                if up >= 0.145, min(pulls.0, pulls.1) > 0.085 {
                    active = .wheel
                    // Interpolate to the crossing to preserve fast flicks.
                    origin = Point(start.x + move.x * (0.145 / up), start.y - 0.145)
                    return [.begin(.wheel)] + steer(center, config: cfg)
                }
                preparingGesture = up >= 0.007
                return []
            }
            candidateWheel = false
        }
        if active == nil, maxTouchMovement < 0.042, elapsed >= cfg.holdDelay {
            if starts.count == 2, !(candidateDial && c.dialModifier),
                let a = starts[pair[0].id], let b = starts[pair[1].id]
            {
                let left = start.x < 0.5
                let corner: Feature = left == cfg.bottomAnchorLeft ? .thumb : .peek
                func onSide(_ x: Double) -> Bool { left ? x < 0.295 : x > 0.705 }
                func inside(_ point: Point) -> Bool { point.y > 0.825 && onSide(point.x) }
                let firstAnchored = inside(a) && inside(pair[0].point)
                let secondAnchored = inside(b) && inside(pair[1].point)
                let matches: Bool
                if corner == .peek {
                    // One stable corner anchor, with its partner at any angle.
                    // Measure in pad heights and keep the midpoint clear of the wheel.
                    let reach = 0.33
                    matches =
                        (firstAnchored || secondAnchored)
                        && onSide((a.x + b.x) / 2) && onSide(center.x)
                        && (b - a).physical.magnitude <= reach && v.magnitude <= reach
                } else {
                    matches = firstAnchored && secondAnchored
                }
                if matches && c.has(corner) {
                    active = corner
                    return [.begin(corner)]
                }
            }
            if c.has(.hush), firstPair.allSatisfy({ $0.point.x < 0.295 && $0.point.y < 0.24 }) {
                active = .hush
                return [.begin(.hush)]
            }
            if c.has(.talk), c.canTalk, !cfg.talkWithOneFinger,
                firstPair.allSatisfy({ (0.30...0.82).contains($0.point.x) && $0.point.y < 0.18 })
            {
                active = .talk
                return [.begin(.talk)]
            }
        }
        if candidateDial && active != .windows {
            guard cfg.dialKey == .none || c.dialModifier else { return cancel() }
            guard v.magnitude > 0.075, initial.magnitude > 0.075 else { return cancel() }
            let turn = WheelMath.delta(v.angle - previousAngle)
            previousAngle = v.angle
            guard abs(turn) < .pi / 2 else { return cancel() }
            var events: [GestureEvent] = []
            dialMotion += turn
            dialRotation += turn
            if active == nil, abs(dialMotion) > 0.115, move.physical.magnitude < 0.24 {
                active = .dial
                events.append(.begin(.dial))
            }
            if active == .dial {
                let fine = (v.magnitude / max(initial.magnitude, 0.2)).limited(1...3)
                residual += dialMotion * 180 / (.pi * cfg.dialDegrees * fine)
                dialMotion = 0
                let changes = steps(c.profile.dial)
                if c.profile.dial == .seek, case .adjust(_, let n) = changes.first {
                    return events + [.adjust(.seek, n * 10)]
                }
                return events + changes
            }
        }
        guard candidateWindow, c.overTitleBar else { return [] }
        if active == nil, elapsed < 0.82 {
            if abs(move.x) > 0.065, abs(move.x) > abs(move.y), abs(spread) < 0.075 {
                active = .windows
            } else if abs(spread) > 0.12, move.physical.magnitude < 0.11 {
                active = .windows
                placement = spread > 0 ? .maximize : .minimize
                return [.begin(.windows), .preview(placement)]
            }
            guard active == .windows else { return [] }
            placement = .snap(move.x < 0 ? .left : .right)
            snapSince = time
            snapAnchor = midpoint(pair)
            if cfg.throwToDisplay, abs(move.x) > 0.26, elapsed < 0.36 { placement = .move(move.x < 0 ? .left : .right) }
            return [.begin(.windows), .preview(placement)]
        }
        guard active == .windows else { return [] }
        let next: Placement?
        if snapSince == nil {
            next = abs(spread) < 0.075 ? nil : (spread > 0 ? .maximize : .minimize)
        } else if abs(move.x) < 0.028, !isPair {
            next = nil
        } else {
            let side: Side = move.x < 0 ? .left : .right
            if case let .pair(savedSide, _) = placement, let snapAnchor {
                next = .pair(savedSide, ratio(midpoint(pair).x - snapAnchor.x))
            } else if cfg.throwToDisplay, abs(move.x) > 0.26, elapsed < 0.36 {
                next = .move(side)
            } else if placement == .move(side), abs(move.x) > 0.19 {
                next = .move(side)
            } else if cfg.pairWindows, let since = snapSince, time - since >= 0.38, placement == .snap(side) {
                snapAnchor = midpoint(pair)
                next = .pair(side, 0.5)
            } else {
                next = .snap(side)
            }
        }
        guard next != placement else { return [] }
        placement = next
        return [.preview(next)]
    }

    private var isPair: Bool { if case .pair = placement { true } else { false } }
    private func ratio(_ offset: Double) -> Double { ((0.5 + offset).limited(0.25...0.75) * 100).rounded() / 100 }

    private mutating func finishPair() -> [GestureEvent] {
        let action: [GestureEvent] = placement.map { [.place($0)] } ?? []
        let finish: [GestureEvent] = active.map { [.end($0, cancelled: false)] } ?? []
        self = GestureEngine()
        quarantined = true
        return action + finish
    }

    private func edgeTap(at time: Double, context c: GestureContext) -> EdgeTap? {
        guard c.has(.edges), active == nil, highCount == 1,
            starts.count == 1, let point = first?.point, (0.022...0.20).contains(time - began),
            maxTravel < 0.028, maxTouchMovement < 0.028
        else { return nil }
        // Resolve shared corners by proximity when two adjacent edges both scrub.
        let edges = Edge.allCases.filter { $0.distance(point) <= c.preferences.edgeWidth }
        for edge in edges.sorted(by: { $0.distance(point) < $1.distance(point) }) {
            let value = edge.value(point)
            let event: GestureEvent
            switch c.profile.edges[edge] {
            case .volume where c.preferences.doubleTapMute && (0.18...0.82).contains(value):
                event = .toggleMute
            case .seek where c.preferences.doubleTapMedia:
                event = .media(value < 0.18 ? .previous : value > 0.82 ? .next : .playPause)
            default: continue
            }
            return EdgeTap(event: event, edge: edge, point: point, liftedAt: time, profile: c.profile.id)
        }
        return nil
    }

    private mutating func lift(at time: Double, context c: GestureContext) -> [GestureEvent] {
        if let tap = edgeTap(at: time, context: c) {
            let matched =
                firstTap.map {
                    $0.edge == tap.edge && $0.profile == tap.profile && $0.event == tap.event
                        && (0.035...0.32).contains(began - $0.liftedAt)
                        && (tap.point - $0.point).physical.magnitude < 0.11
                } ?? false
            self = GestureEngine()
            justTappedEdge = true
            if matched { return [tap.event] }
            firstTap = tap
            return []
        }
        defer { self = GestureEngine() }
        var events: [GestureEvent] = []
        if let active {
            switch active {
            case .wheel:
                if wheelFinger != nil, !steeringSolo, time - handoffAt > 0.22 { return [.end(.wheel, cancelled: true)] }
                if let highlighted { events.append(.choose(highlighted)) }
            case .thumb: events += finishThumb(at: time)
            case .windows:
                if let placement { events.append(.place(placement)) }
            default: break
            }
            events.append(.end(active, cancelled: false))
        } else if highCount == 3, c.has(.middle), time - began <= c.preferences.middleTime,
            starts.count == 3, maxTouchMovement < 0.043
        {
            events.append(.middle)
        }
        return events
    }
}
