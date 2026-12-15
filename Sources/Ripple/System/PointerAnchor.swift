import AppKit

/// A physical contact can move the system cursor before the session event tap
/// runs. Keep its position in Quartz display coordinates, including negative
/// origins. The live driver also filters motion before the session tap.
@MainActor
final class PointerAnchor {
    private let read: () -> CGPoint?
    private let place: (CGPoint) -> Void
    private let pressed: () -> Bool
    let motion: PointerMotion?
    private var origin: CGPoint?
    private var confirmed = false
    private var slider = false
    private var outsideTolerance = false
    var onEdgeResult: ((PointerMotion.Result, Bool, Bool) -> Void)?
    private(set) var enabled = true
    private(set) var holding = false
    var buttonDown: Bool { pressed() }
    var interrupted: Bool { holding && motion?.holding == false }

    convenience init() {
        self.init(
            read: {
                guard let app = NSApp, app.activationPolicy() != .prohibited else { return nil }
                return CGEvent(source: nil)?.location
            }, place: { _ = CGWarpMouseCursorPosition($0) },
            pressed: { NSEvent.pressedMouseButtons != 0 }, motion: PointerMotion())
    }

    init(
        read: @escaping () -> CGPoint?, place: @escaping (CGPoint) -> Void, pressed: @escaping () -> Bool,
        motion: PointerMotion? = nil
    ) {
        self.motion = motion
        self.read = read
        self.place = place
        self.pressed = pressed
    }

    /// Record the start before the recognition threshold, without changing
    /// normal pointing or a drag that began outside the gesture.
    func prepare(enabled: Bool, at contactPosition: CGPoint? = nil) {
        cancel()
        self.enabled = enabled
        if enabled, !buttonDown, let point = contactPosition ?? read(), point.x.isFinite, point.y.isFinite {
            origin = point
        }
    }

    func hold(confirmed: Bool = true, slider: Bool = false) {
        guard let origin else { return }
        self.confirmed = self.confirmed || confirmed
        self.slider = self.slider || slider
        holding = true
        motion?.hold(at: origin, confirmed: confirmed)
        correct()
    }

    /// A synchronous movement callback can precede the cursor position query.
    /// Always consume the movement and reinforce the anchor on this path.
    func intercept(_ event: CGEvent) -> Bool {
        if let motion { return motion.intercept(timestamp: event.timestamp) }
        guard holding, let origin else { return false }
        place(origin)
        return true
    }

    /// Recheck both on physical movement events and on incoming touch frames.
    /// This also works in foreground practice where there is no event tap.
    func correct() {
        guard holding, !interrupted, let origin, let point = read(), point != origin else { return }
        if abs(point.x - origin.x) >= 1 || abs(point.y - origin.y) >= 1 { outsideTolerance = true }
        place(origin)
    }

    /// A tentative stroke can turn into normal pointing before recognition.
    func relax() {
        if holding { motion?.end() }
        holding = false
        confirmed = false
        slider = false
        outsideTolerance = false
    }

    func finish() {
        correct()
        let result = motion?.end(drain: true)
        if confirmed, slider, let result, let origin, let final = read() {
            let stable = abs(final.x - origin.x) < 1 && abs(final.y - origin.y) < 1
            onEdgeResult?(result, !outsideTolerance, stable)
        }
        holding = false
        confirmed = false
        slider = false
        outsideTolerance = false
        origin = nil
    }

    func cancel() {
        motion?.end()
        holding = false
        confirmed = false
        slider = false
        outsideTolerance = false
        origin = nil
    }
}
