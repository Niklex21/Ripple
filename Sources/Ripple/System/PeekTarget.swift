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

    private func matchingWindow(in root: AXUIElement, sameApp: Bool) -> AXUIElement? {
        guard let reference, let windows = Access.read(root, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        let target = WindowGeometry.flipped(reference.rect, primaryHeight: NSScreen.primaryHeight)
        let current = sameApp ? Access.related(root, kAXFocusedWindowAttribute) : nil
        return windows.prefix(35).first { element in
            if let current, CFEqual(element, current) { return false }
            guard let frame = TargetWindow(element)?.frame else { return false }
            return abs(target.minX - frame.minX) < 3 && abs(target.minY - frame.minY) < 3
                && abs(target.width - frame.width) < 3 && abs(target.height - frame.height) < 3
        }
    }

    func focus(from origin: pid_t) async -> Bool {
        let pid = app.processIdentifier
        guard !app.isTerminated, !Task.isCancelled else { return false }
        let root = Access.application(pid)
        let window = matchingWindow(in: root, sameApp: origin == pid)
        guard origin != pid || window != nil else { return false }

        return await PeekActivation.run(
            origin: origin, destination: pid,
            front: { app.isTerminated ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier },
            focused: {
                guard let window else { return true }
                guard let focused = Access.related(root, kAXFocusedWindowAttribute) else { return false }
                return CFEqual(focused, window)
            },
            request: { retry in
                if retry {
                    // A background sender can get a successful AppKit reply
                    // while the browser stays behind the original app.
                    AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                } else if origin != pid {
                    app.activate(options: [])
                }
                if let window {
                    AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                }
            })
    }
}

/// AppKit and AX report whether they accepted a request. Check the actual
/// foreground app and window after the event loop has processed it.
@MainActor
enum PeekActivation {
    static func run(
        origin: pid_t, destination: pid_t, front: () -> pid_t?, focused: () -> Bool,
        request: (_ retry: Bool) -> Void
    ) async -> Bool {
        guard !Task.isCancelled, front() == origin else { return false }
        for retry in [false, true] {
            request(retry)
            do { try await Task.sleep(for: .milliseconds(retry ? 160 : 90)) } catch { return false }
            guard !Task.isCancelled, let current = front(), current == origin || current == destination else {
                return false
            }
            if current == destination, focused() { return true }
        }
        return false
    }
}
