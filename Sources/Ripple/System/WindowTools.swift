import AppKit
import ApplicationServices
import RippleCore

@MainActor
extension NSScreen {
    static var atPointer: NSScreen? { screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? main }
    static var primaryHeight: CGFloat { screens.first?.frame.height ?? 0 }
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
}

@MainActor
enum Access {
    static func application(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.08)
        return element
    }

    static func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    static func related(_ element: AXUIElement, _ key: String) -> AXUIElement? {
        guard let raw = read(element, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    static func canSet(_ element: AXUIElement, _ key: String) -> Bool {
        var allowed = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, key as CFString, &allowed) == .success && allowed.boolValue
    }

    static func pid(_ element: AXUIElement) -> pid_t {
        var result: pid_t = -1
        AXUIElementGetPid(element, &result)
        return result
    }

    static func underPointer() -> AXUIElement? {
        let point = NSEvent.mouseLocation
        var result: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.06)
        AXUIElementCopyElementAtPosition(system, Float(point.x), Float(NSScreen.primaryHeight - point.y), &result)
        return result
    }

    static func focused(_ pid: pid_t) -> AXUIElement? { related(application(pid), kAXFocusedUIElementAttribute) }

    static func typingField(_ pid: pid_t) -> Bool {
        guard let element = focused(pid), let role = read(element, kAXRoleAttribute) as? String else { return false }
        return [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role)
            || canSet(element, kAXSelectedTextAttribute)
    }

    static func hasSelection(_ pid: pid_t) -> Bool {
        guard let element = focused(pid),
            read(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
            let v = read(element, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID()
        else { return false }
        var range = CFRange()
        return AXValueGetValue(v as! AXValue, .cfRange, &range) && range.length > 0
    }

    static func selectedText(_ pid: pid_t) -> String? {
        // Only called after the user explicitly chooses a text tool.
        guard let e = focused(pid), read(e, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
            let value = read(e, kAXSelectedTextAttribute) as? String,
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return value
    }

    static func nudge(_ count: Int, pid: pid_t) -> Bool {
        guard let element = underPointer(), self.pid(element) == pid,
            let role = read(element, kAXRoleAttribute) as? String,
            [kAXSliderRole, kAXIncrementorRole, "AXValueIndicator", kAXTextFieldRole].contains(role)
        else { return false }
        let action = count > 0 ? kAXIncrementAction : kAXDecrementAction
        for index in 0..<min(12, abs(count)) {
            guard AXUIElementPerformAction(element, action as CFString) == .success else {
                if index > 0 { return true }
                guard role == kAXTextFieldRole, canSet(element, kAXValueAttribute),
                    read(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
                    let raw = read(element, kAXValueAttribute) as? String,
                    let number = Double(raw), number.isFinite, raw.count <= 14
                else { return false }
                let value = number + Double(count)
                let formatted = value.rounded() == value ? String(format: "%.0f", value) : String(value)
                return AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, formatted as CFString)
                    == .success
            }
        }
        return true
    }
}

@MainActor
struct TargetWindow {
    let element: AXUIElement
    var pid: pid_t { Access.pid(element) }

    init?(_ element: AXUIElement?) {
        guard let element, Access.read(element, kAXRoleAttribute) as? String == kAXWindowRole,
            Access.read(element, "AXFullScreen") as? Bool != true,
            Access.read(element, kAXMinimizedAttribute) as? Bool != true
        else { return nil }
        self.element = element
    }

    static func front(_ pid: pid_t) -> TargetWindow? {
        let app = Access.application(pid)
        return TargetWindow(
            Access.related(app, kAXFocusedWindowAttribute) ?? Access.related(app, kAXMainWindowAttribute))
    }

    static func onTitleBar() -> TargetWindow? {
        guard let e = Access.underPointer(), let role = Access.read(e, kAXRoleAttribute) as? String,
            ![
                kAXTextAreaRole, kAXTextFieldRole, kAXButtonRole, kAXRadioButtonRole, kAXScrollAreaRole, kAXSliderRole,
                "AXWebArea", "AXTabGroup",
            ].contains(role),
            let w = TargetWindow(role == kAXWindowRole ? e : Access.related(e, kAXWindowAttribute)),
            let box = w.frame, box.width > 120, box.height > 60,
            Access.canSet(w.element, kAXPositionAttribute)
        else { return nil }
        let p = NSEvent.mouseLocation
        return p.y > box.maxY - 34 && p.y <= box.maxY && p.x > box.minX + 70 && p.x < box.maxX - 8 ? w : nil
    }

    var frame: CGRect? {
        guard let pos = Access.read(element, kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
            let size = Access.read(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p),
            AXValueGetValue(size as! AXValue, .cgSize, &s)
        else { return nil }
        return WindowGeometry.flipped(CGRect(origin: p, size: s), primaryHeight: NSScreen.primaryHeight)
    }

    var resizable: Bool { Access.canSet(element, kAXSizeAttribute) && Access.canSet(element, kAXPositionAttribute) }

    func set(_ frame: CGRect) -> Bool {
        guard resizable else { return false }
        var display = WindowGeometry.flipped(frame, primaryHeight: NSScreen.primaryHeight)
        guard let xy = AXValueCreate(.cgPoint, &display.origin), let size = AXValueCreate(.cgSize, &display.size) else {
            return false
        }
        // Resize first so AppKit doesn't clamp the first move to the old display.
        _ = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, size)
        let moved = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, xy)
        let resized = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, size)
        return moved == .success && resized == .success
    }

    func minimize() -> Bool {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
    }
}

@MainActor
final class WindowTools {
    private var previous: [NSRunningApplication] = []
    private var saved: [(AXUIElement, CGRect)] = []
    private var currentPID: pid_t = 0
    private var active: TargetWindow?
    private var sourceFrame: CGRect?
    private var sourceVisible: CGRect?
    private var partner: TargetWindow?
    private var lookedForPartner = false

    var lastApplication: NSRunningApplication? {
        previous.first { !$0.isTerminated && $0.processIdentifier != currentPID }
    }

    func noteApp(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, app != .current else { return }
        currentPID = app.processIdentifier
        previous.removeAll { $0.isTerminated || $0 == app }
        previous.insert(app, at: 0)
        if previous.count > 12 { previous.removeLast() }
    }

    @discardableResult func prepare(_ window: TargetWindow?) -> Bool {
        clear()
        guard let window, let box = window.frame,
            let screen = NSScreen.screens.max(by: { $0.frame.intersection(box).area < $1.frame.intersection(box).area })
        else { return false }
        active = window
        sourceFrame = box
        sourceVisible = screen.visibleFrame
        return true
    }

    func clear() { active = nil; sourceFrame = nil; sourceVisible = nil; partner = nil; lookedForPartner = false }

    func preview(_ placement: Placement) -> [CGRect] {
        guard let app = active, let frame = sourceFrame, let visible = sourceVisible else { return [] }
        switch placement {
        case .snap(let side): return [WindowGeometry.tile(on: visible, side: side)]
        case .pair(let side, let fraction):
            if !lookedForPartner {
                lookedForPartner = true
                for candidate in previous.prefix(3)
                where candidate.processIdentifier != app.pid && !candidate.isTerminated {
                    if let other = TargetWindow.front(candidate.processIdentifier),
                        other.frame?.intersects(visible) == true, other.resizable
                    {
                        partner = other
                        break
                    }
                }
            }
            if partner == nil { return [WindowGeometry.tile(on: visible, side: side)] }
            return [side, side == .left ? .right : .left].map {
                WindowGeometry.tile(on: visible, side: $0, split: fraction)
            }
        case .move(let side):
            guard
                let other = WindowGeometry.neighbor(of: visible, in: NSScreen.screens.map(\.visibleFrame), toward: side)
            else {
                return [WindowGeometry.tile(on: visible, side: side)]
            }
            return [WindowGeometry.moved(frame, from: visible, to: other)]
        case .maximize: return [visible]
        case .minimize: return [frame.insetBy(dx: frame.width / 4, dy: frame.height / 4)]
        case .restore: return saved.last(where: { CFEqual($0.0, app.element) }).map { [$0.1] } ?? []
        }
    }

    @discardableResult func apply(_ placement: Placement) -> Bool {
        defer { clear() }
        guard let window = active else { return false }
        if placement == .minimize { return window.minimize() }
        let boxes = preview(placement)
        guard let main = boxes.first else { return false }
        if placement == .restore {
            guard window.set(main) else { return false }
            saved.removeAll { CFEqual($0.0, window.element) }
            return true
        }
        guard let original = sourceFrame, window.resizable else { return false }
        let secondary = boxes.count == 2 ? partner : nil
        let previousRect = secondary?.frame
        if boxes.count == 2 && previousRect == nil { return false }
        guard window.set(main) else {
            _ = window.set(original)
            return false
        }
        if let secondary, let previousRect {
            guard secondary.set(boxes[1]) else {
                _ = secondary.set(previousRect)
                _ = window.set(original)
                return false
            }
            remember(secondary, previousRect)
            AXUIElementPerformAction(secondary.element, kAXRaiseAction as CFString)
            AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        }
        remember(window, original)
        return true
    }

    private func remember(_ window: TargetWindow, _ frame: CGRect) {
        saved.removeAll { CFEqual($0.0, window.element) }
        saved.append((window.element, frame))
        if saved.count > 30 { saved.removeFirst() }
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
