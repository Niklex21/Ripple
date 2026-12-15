import AppKit
import RippleCore

/// A drag belongs to its starting app, including the final mouse up. The
/// initializer does not post a down, so a stationary hold has no side effects.
@MainActor
final class MiddleDrag {
    private let bounds: CGRect
    private let origin: CGPoint
    private var last: CGPoint
    private var emit: (CGEvent) -> Void
    private(set) var pressed = false
    private var closed = false

    static func begin(in pid: pid_t) -> MiddleDrag? {
        guard pid > 0, let screen = NSScreen.atPointer, let origin = CGEvent(source: nil)?.location else { return nil }
        let box = WindowGeometry.flipped(screen.frame, primaryHeight: NSScreen.primaryHeight)
        return MiddleDrag(bounds: box, origin: origin) { $0.postToPid(pid) }
    }
    init(bounds: CGRect, origin: CGPoint, emit: @escaping (CGEvent) -> Void) {
        self.bounds = bounds
        self.origin = origin
        last = origin
        self.emit = emit
    }

    @discardableResult
    func move(_ vector: Point) -> Bool {
        guard !closed, vector.x.isFinite, vector.y.isFinite, bounds.width > 1, bounds.height > 1 else { return false }
        let x = (origin.x + vector.x * bounds.width).limited(bounds.minX...(bounds.maxX - 1))
        let y = (origin.y + vector.y * bounds.height).limited(bounds.minY...(bounds.maxY - 1))
        let location = CGPoint(x: x.rounded(), y: y.rounded())
        guard last != location else { return true }
        if !pressed {
            guard send(.otherMouseDown, to: origin) else { return false }
            pressed = true
        }
        return send(.otherMouseDragged, to: location)
    }

    func finish() {
        guard !closed else { return }
        closed = true
        if pressed { _ = send(.otherMouseUp, to: last) }
        pressed = false
    }

    private func send(_ kind: CGEventType, to p: CGPoint) -> Bool {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: p, mouseButton: .center)
        else { return false }
        event.setIntegerValueField(.eventSourceUserData, value: InputSender.tag)
        event.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - last.x).rounded()))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64((p.y - last.y).rounded()))
        event.flags = CGEventSource.flagsState(.combinedSessionState).intersection([
            .maskShift, .maskControl, .maskAlternate, .maskCommand,
        ])
        last = p
        emit(event)
        return true
    }
}
