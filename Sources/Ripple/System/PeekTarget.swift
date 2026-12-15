import AppKit
import RippleCore

/// WindowServer returns visible windows in front-to-back order. Read their
/// identifiers and rectangles only on Peek, never cache their titles or pixels.
struct WindowReference: Equatable {
    let pid: pid_t
    let id: CGWindowID
    let rect: CGRect

    static func previous(in ordered: [WindowReference], front: pid_t, own: pid_t) -> WindowReference? {
        let choices = ordered.filter { $0.pid != own && $0.rect.width > 150 && $0.rect.height > 95 }
        guard let top = choices.firstIndex(where: { $0.pid == front }) else { return nil }
        return choices.dropFirst(top + 1).first
    }
}

@MainActor
struct PeekTarget {
    let app: NSRunningApplication
    let reference: WindowReference?

    static func resolve(front: pid_t, fallback: NSRunningApplication?) -> PeekTarget? {
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
        {
            var items: [WindowReference] = []
            for data in list {
                guard let layer = data[kCGWindowLayer as String] as? Int, layer == 0,
                    let pid = data[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                    let id = data[kCGWindowNumber as String] as? CGWindowID,
                    let dimensions = data[kCGWindowBounds as String] as? [String: Any],
                    let rect = CGRect(dictionaryRepresentation: dimensions as CFDictionary),
                    (data[kCGWindowAlpha as String] as? Double ?? 1) > 0.2,
                    let owner = NSRunningApplication(processIdentifier: pid), owner.activationPolicy == .regular
                else { continue }
                items.append(WindowReference(pid: pid, id: id, rect: rect))
                if let target = WindowReference.previous(in: items, front: front, own: getpid()),
                    let app = NSRunningApplication(processIdentifier: target.pid)
                {
                    return PeekTarget(app: app, reference: target)
                }
            }
        }
        return fallback.map { PeekTarget(app: $0, reference: nil) }
    }

    func focus() -> Bool {
        guard !app.isTerminated else { return false }
        var matching: TargetWindow?
        if let reference {
            let target = WindowGeometry.flipped(reference.rect, primaryHeight: NSScreen.primaryHeight)
            let root = Access.application(app.processIdentifier)
            if let windows = Access.read(root, kAXWindowsAttribute) as? [AXUIElement] {
                let current = Access.related(root, kAXFocusedWindowAttribute)
                for element in windows.prefix(35) {
                    if app.isActive, let current, CFEqual(element, current) { continue }
                    guard let window = TargetWindow(element), let frame = window.frame,
                        abs(target.minX - frame.minX) < 3, abs(target.minY - frame.minY) < 3,
                        abs(target.width - frame.width) < 3, abs(target.height - frame.height) < 3
                    else { continue }
                    matching = window
                    break
                }
            }
        }
        let wasActive = app.isActive
        if !wasActive, !app.activate(options: []) { return false }
        if let matching { return AXUIElementPerformAction(matching.element, kAXRaiseAction as CFString) == .success }
        return !wasActive
    }
}
