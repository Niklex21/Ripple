import AppKit
import RippleCore

enum Hotkey: UInt16, CaseIterable {
    case wheel = 49, frame = 3, ink = 2, pause = 35
    var title: String {
        switch self {
        case .wheel: "Menu";
        case .frame: "Frame";
        case .ink: "Ink";
        case .pause: "Pause"
        }
    }
    var label: String {
        switch self {
        case .wheel: "⌃⌥⌘ Space";
        case .frame: "⌃⌥⌘ F";
        case .ink: "⌃⌥⌘ D";
        case .pause: "⌃⌥⌘ P"
        }
    }
    static let flags: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
}

/// Light, synchronous filter for recognized gestures. Never stores typed characters.
/// No event tap exists until the user switches on global controls.
@MainActor
final class EventGate {
    let pointer: PointerAnchor
    init(pointer: PointerAnchor = PointerAnchor()) {
        self.pointer = pointer
    }

    private var hardware: PointerMotionTap?
    var earlyMotionEnabled: Bool { hardware?.running == true }
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var ignoreUps = Set<UInt16>()
    private var ignoredButtonUps = Set<UInt32>()
    private var heldButtons = Set<UInt32>()
    var onHotkey: ((Hotkey) -> Bool)?
    var onEscape: (() -> Bool)?
    var onPeekClick: (() -> Bool)?
    var onTyping: (() -> Void)?
    var onTimeout: (() -> Void)?
    var active: Feature?
    var selectingFrame = false
    private var wheelScroll = false
    private var ignoreScrollUntil: TimeInterval = 0
    private var edgeTapUntil: TimeInterval = 0
    private(set) var lastTyping: TimeInterval = -.infinity
    var mouseDown: Bool { !heldButtons.isEmpty }
    var installed: Bool { port != nil }
    var operational: Bool {
        guard let port else { return false }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

    /// The cursor and event filter share one gesture lifetime. Practice can
    /// pin the cursor without installing a tap or claiming system commands.
    func update(_ engine: GestureEngine, practice: Bool) {
        // Reserve scrolling from the first bottom-edge pair so the underlying
        // page stays still while the menu is opening.
        wheelScroll = engine.wheelPending || engine.active == .wheel
        if !engine.tracking || engine.quarantined {
            pointer.finish()
        } else if engine.active != nil || engine.preparingGesture {
            pointer.hold(confirmed: engine.active != nil, slider: engine.active == .edges)
        } else {
            pointer.relax()
        }
        if !practice {
            if engine.justTappedEdge { edgeTapUntil = ProcessInfo.processInfo.systemUptime + 0.075 }
            if let gesture = engine.active { active = gesture } else if active != nil { clearClaims() }
        }
    }

    func release() {
        pointer.cancel()
        edgeTapUntil = 0
        clearClaims()
    }

    private func clearClaims() {
        if active != nil || selectingFrame { ignoreScrollUntil = ProcessInfo.processInfo.systemUptime + 0.10 }
        active = nil
        selectingFrame = false
        wheelScroll = false
    }

    private func configureMotion(_ enabled: Bool) {
        if !enabled {
            hardware?.stop()
            hardware = nil
        } else if let motion = pointer.motion, hardware == nil {
            let tap = PointerMotionTap(motion)
            hardware = tap
            tap.start()
        }
    }

    func start(keepPointerStill: Bool = true) -> Bool {
        if operational {
            configureMotion(keepPointerStill)
            return true
        }
        if port != nil { stop() }
        guard AXIsProcessTrusted() else { return false }
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged,
            .scrollWheel, .keyDown, .keyUp,
        ]
        var mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        // Gesture events may arrive as AppKit system events (e.g. rotate or pinch).
        for t: NSEvent.EventType in [
            .gesture, .magnify, .swipe, .rotate, .beginGesture, .endGesture, .pressure, .smartMagnify,
        ] where t.rawValue < 64 {
            mask |= CGEventMask(1) << t.rawValue
        }
        let callback: CGEventTapCallBack = { _, type, event, pointer in
            guard let pointer else { return .passUnretained(event) }
            let gate = Unmanaged<EventGate>.fromOpaque(pointer).takeUnretainedValue()
            let keep = MainActor.assumeIsolated { gate.accept(type, event) }
            return keep ? .passUnretained(event) : nil
        }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        else { return false }
        self.port = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        configureMotion(keepPointerStill)
        return true
    }
    func stop() {
        release()
        hardware?.stop()
        hardware = nil
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil
        source = nil
        ignoreUps.removeAll()
        ignoredButtonUps.removeAll()
        heldButtons.removeAll()
        ignoreScrollUntil = 0
    }
    func accept(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            release()
            ignoredButtonUps.removeAll()
            heldButtons.removeAll()
            ignoreUps.removeAll()
            onTimeout?()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return true
        }
        if event.getIntegerValueField(.eventSourceUserData) == InputSender.tag { return true }
        if pointer.interrupted {
            release()
            onTimeout?()
        }
        let now = ProcessInfo.processInfo.systemUptime
        if type == .keyDown || type == .keyUp {
            let key = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            if type == .keyUp { return ignoreUps.remove(key) == nil }
            if ignoreUps.contains(key) { return false }
            let held = event.flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift])
            if (key == 53 && onEscape?() == true)
                || (held == Hotkey.flags && Hotkey(rawValue: key).map({ onHotkey?($0) == true }) == true)
            {
                ignoreUps.insert(key)
                return false
            }
            lastTyping = now
            onTyping?()
            return true
        }
        let claimed = active != nil || selectingFrame
        if type == .mouseMoved {
            if pointer.intercept(event) { return false }
            return !claimed || !pointer.enabled
        }
        // Pair each down with its matching up. If a gesture is cancelled between
        // them, never deliver half a click or swallow the end of a real drag.
        let button: UInt32?
        switch type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged: button = 0
        case .rightMouseDown, .rightMouseUp, .rightMouseDragged: button = 1
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            button = UInt32(clamping: max(2, event.getIntegerValueField(.mouseEventButtonNumber)))
        default: button = nil
        }
        if let button {
            switch type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                // A touch-only tap can synthesize a click just after lift
                // if Tap to Click is on. Never deliver its matching up alone.
                if claimed || (button == 0 && now < edgeTapUntil) {
                    ignoredButtonUps.insert(button)
                    // macOS can report the physical two-finger press as a secondary click.
                    if active == .peek && button <= 1 { _ = onPeekClick?() }
                    return false
                }
                pointer.cancel()
                ignoredButtonUps.remove(button)
                heldButtons.insert(button)
                return true
            case .leftMouseUp, .rightMouseUp, .otherMouseUp:
                heldButtons.remove(button)
                return ignoredButtonUps.remove(button) == nil
            default:
                if ignoredButtonUps.contains(button) {
                    _ = pointer.intercept(event)
                    return false
                }
                return true
            }
        }
        if type == .scrollWheel && (wheelScroll || now < ignoreScrollUntil) { return false }
        return !claimed
    }
}

@MainActor
enum InputSender {
    nonisolated static let tag: Int64 = 0x5250504c45

    static func key(_ key: UInt16, flags: CGEventFlags = [], down: Bool, pid: pid_t) -> Bool {
        guard pid > 0, let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else {
            return false
        }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: tag)
        event.postToPid(pid)
        return true
    }

    @discardableResult static func tap(_ key: UInt16, flags: CGEventFlags = [], pid: pid_t) -> Bool {
        guard self.key(key, flags: flags, down: true, pid: pid) else { return false }
        return self.key(key, flags: flags, down: false, pid: pid)
    }

    // NX_SUBTYPE_AUX_CONTROL_BUTTONS. Build both halves before posting either.
    static func mediaEvents(_ command: MediaCommand) -> [CGEvent] {
        let code: Int
        switch command {
        case .playPause: code = 16
        case .next: code = 17
        case .previous: code = 18
        }
        return [0xA00, 0xB00].compactMap { state in
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state)),
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                subtype: 8, data1: (code << 16) | state, data2: -1)?.cgEvent
            event?.setIntegerValueField(.eventSourceUserData, value: tag)
            return event
        }
    }

    static func media(_ command: MediaCommand) -> Bool {
        let events = mediaEvents(command)
        guard events.count == 2 else { return false }
        for event in events { event.post(tap: .cghidEventTap) }
        return true
    }

    static func middle() {
        guard let p = CGEvent(source: nil)?.location else { return }
        for kind: CGEventType in [.otherMouseDown, .otherMouseUp] {
            guard
                let event = CGEvent(
                    mouseEventSource: nil, mouseType: kind, mouseCursorPosition: p, mouseButton: .center)
            else { continue }
            event.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            event.post(tap: .cghidEventTap)
        }
    }

    static func scroll(_ amount: Int) {
        let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(clamping: amount * 34), wheel2: 0,
            wheel3: 0)
        event?.setIntegerValueField(.eventSourceUserData, value: tag)
        event?.post(tap: .cghidEventTap)
    }

    nonisolated static func mediaSeek(bundle: String, forward: Bool) -> (UInt16, CGEventFlags)? {
        let arrow: UInt16 = forward ? 124 : 123
        switch bundle {
        case "com.apple.Music": return (arrow, [.maskCommand, .maskAlternate])
        case "org.videolan.vlc": return (arrow, [.maskCommand, .maskControl])
        case "com.apple.QuickTimePlayerX", "com.colliderli.iina", "io.mpv", "io.mpv.mpv", "com.apple.TV":
            return (arrow, [])
        default: return nil
        }
    }

    static func keys(_ action: Action, bundle: String) -> (UInt16, CGEventFlags)? {
        let cmd = CGEventFlags.maskCommand
        let shift: CGEventFlags = [.maskCommand, .maskShift]
        let option: CGEventFlags = [.maskCommand, .maskAlternate]
        let safari = bundle.hasPrefix("com.apple.Safari")
        let xcode = bundle == "com.apple.dt.Xcode"
        let browser = Preset.matching(bundle) == .browser
        let editor = Preset.matching(bundle) == .editor
        switch action {
        case .playPause: return Preset.matching(bundle) == .music ? (49, []) : nil
        case .musicSearch:
            if bundle == "com.spotify.client" { return (37, shift) }
            return bundle == "com.apple.Music" ? (3, cmd) : nil
        case .parentFolder: return bundle == "com.apple.finder" ? (126, cmd) : nil
        case .newTab: return (17, cmd)
        case .nextTab: return xcode ? (30, shift) : (48, .maskControl)
        case .previousTab: return xcode ? (33, shift) : (48, [.maskControl, .maskShift])
        // In an unrelated application Command-W often closes the document.
        // An explicit recorded keystroke remains available for custom apps.
        case .closeTab:
            return (browser || editor || bundle == "com.apple.finder" || bundle == "com.apple.Terminal")
                ? (13, cmd) : nil
        case .reopen:
            return (browser || editor || bundle == "com.apple.finder" || bundle == "com.apple.Terminal")
                ? (17, shift) : nil
        case .address: return browser ? (37, cmd) : nil
        case .reload: return browser ? (15, cmd) : nil
        case .back: return (33, cmd)
        case .forward: return (30, cmd)
        case .downloads: return browser ? (safari ? (37, option) : (38, shift)) : nil
        case .history: return browser ? (16, cmd) : nil
        case .bookmarks: return browser ? (11, safari ? option : shift) : nil
        case .find: return (3, cmd)
        case .cut: return (7, cmd)
        case .copy: return (8, cmd)
        case .paste: return (9, cmd)
        case .selectAll: return (0, cmd)
        case .undo: return (6, cmd)
        case .redo: return (6, shift)
        case .save: return (1, cmd)
        case .newFolder: return bundle == "com.apple.finder" ? (45, shift) : nil
        case .quickLook: return bundle == "com.apple.finder" ? (49, []) : nil
        case .rename: return bundle == "com.apple.finder" ? (36, []) : nil
        case .info: return (34, cmd)
        case .duplicate: return (2, cmd)
        case .palette: return editor ? (xcode ? 31 : 35, shift) : nil
        case .run: return !editor ? nil : (xcode ? (15, cmd) : (96, .maskControl))
        case .debug: return !editor ? nil : (xcode ? (16, shift) : (96, []))
        case .format: return !editor ? nil : (xcode ? (34, .maskControl) : (3, [.maskShift, .maskAlternate]))
        case .terminal: return editor && !xcode ? (50, .maskControl) : nil
        default: return nil
        }
    }
}
