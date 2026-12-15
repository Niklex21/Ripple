import AppKit
import ApplicationServices
import RippleCore

protocol WebPlaybackSource: Sendable {
    func resolve() async throws -> WebPlayback.Target?
    func validate() async throws
    func move(to position: PlaybackPosition) async throws -> PlaybackPosition
}

/// All interprocess Accessibility calls run away from the input tap and main
/// actor. Targets last for one drag. No titles, URLs or tab lists are stored.
actor WebPlayback: WebPlaybackSource {
    enum Problem: Error {
        case editing, changed, noTimeline, disabled, ignored
    }

    struct Target: Sendable {
        let player: WebPlayer?
        let position: PlaybackPosition?
        let direct: Bool
        let focusOnTimeline: Bool
    }

    private let app: AXUIElement
    private var window: AXUIElement?
    private var area: AXUIElement?
    private var pageKey: Int?
    private var slider: AXUIElement?
    private var scale = 1.0
    private var requiresSliderFocus = false
    private var writeAsString = true

    init(pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.055)
    }

    private func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func read(_ item: AXUIElement, _ keys: [String]) -> [AnyObject]? {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(item, keys as CFArray, [], &raw) == .success,
            let values = raw as? [AnyObject], values.count == keys.count
        else { return nil }
        return values
    }

    private func url(_ raw: CFTypeRef?) -> URL? {
        if let raw = raw as? URL { return raw }
        if let raw = raw as? String, let parsed = URL(string: raw), parsed.host != nil { return parsed }
        return nil
    }

    private struct Focus {
        let window: AXUIElement
        let area: AXUIElement
        let element: AXUIElement
        let page: URL
    }

    /// Check the actual focused element and its ancestors. In Chromium
    /// a comment editor can focus a group nested inside an AXTextArea.
    private func focus() throws -> Focus {
        guard let root = read(app, [kAXFrontmostAttribute, kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute]),
            root[0] as? Bool == true, let window = element(root[1]), let focused = element(root[2])
        else { throw Problem.changed }
        var item = focused
        for _ in 0..<40 {
            try Task.checkCancellation()
            guard
                let attrs = read(
                    item,
                    [
                        kAXRoleAttribute, kAXSubroleAttribute, "AXEditable",
                        "AXEditableAncestor", kAXParentAttribute,
                    ])
            else { throw Problem.changed }
            let role = attrs[0] as? String
            let typing = attrs[2] as? Bool == true || element(attrs[3]) != nil
            if CFEqual(item, focused) {
                guard WebPlayer.safeFocus(role: role, subrole: attrs[1] as? String, editable: typing)
                else { throw Problem.editing }
            }
            if typing || ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role ?? "") {
                throw Problem.editing
            }
            if role == "AXWebArea" {
                guard let page = url(value(item, kAXURLAttribute)) ?? url(value(window, kAXDocumentAttribute))
                else { throw Problem.noTimeline }
                return Focus(window: window, area: item, element: focused, page: page)
            }
            guard let parent = element(attrs[4]), !CFEqual(parent, item) else { break }
            item = parent
        }
        // Browser chrome (including the address bar) never receives player keys.
        throw Problem.editing
    }

    private func isTimeline(_ element: AXUIElement) -> Bool {
        guard value(element, kAXRoleAttribute) as? String == kAXSliderRole,
            let fields = read(
                element,
                [
                    kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute,
                    kAXIdentifierAttribute, "AXDOMIdentifier", "AXDOMClassList",
                ])
        else { return false }
        return WebPlayer.isSeekSlider(fields.compactMap { $0 as? String } + (fields.last as? [String] ?? []))
    }

    private func findSlider(in focus: Focus) -> AXUIElement? {
        if isTimeline(focus.element) { return focus.element }
        // Use the focused document's indexed control search. Never recurse
        // through an entire page or inspect other tabs to find a player.
        let query: [String: Any] = [
            "AXSearchKey": "AXControlSearchKey", "AXResultsLimit": 96,
            "AXDirection": "AXDirectionNext",
        ]
        var result: CFTypeRef?
        let start = ProcessInfo.processInfo.systemUptime
        guard
            AXUIElementCopyParameterizedAttributeValue(
                focus.area, "AXUIElementsForSearchPredicate" as CFString,
                query as CFDictionary, &result) == .success, let controls = result as? [AXUIElement]
        else { return nil }
        for control in controls.prefix(96) {
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime - start > 0.065 { break }
            if isTimeline(control) { return control }
        }
        return nil
    }

    func resolve() async throws -> Target? {
        // Chromium and WebKit may populate their accessibility tree in
        // response to the first query, one run-loop turn later.
        let start: Focus
        do { start = try focus() } catch {
            try await Task.sleep(for: .milliseconds(48))
            start = try focus()
        }
        let player = WebPlayer(url: start.page)
        window = start.window
        area = start.area
        pageKey = start.page.absoluteString.hashValue
        slider = findSlider(in: start)
        var position: PlaybackPosition?
        var direct = false
        if let slider,
            let attrs = read(
                slider,
                [
                    kAXMinValueAttribute, kAXMaxValueAttribute,
                    kAXValueAttribute, kAXEnabledAttribute,
                ])
        {
            guard attrs[3] as? Bool != false else { throw Problem.disabled }
            if let max = (attrs[1] as? NSNumber)?.doubleValue, let current = (attrs[2] as? NSNumber)?.doubleValue,
                (attrs[0] as? NSNumber)?.doubleValue == 0
            {
                // Spotify's range is in milliseconds. YouTube uses seconds.
                scale = player == .spotify && max > 10_000 ? 1000 : 1
                if player == .spotify && max <= 0 { throw Problem.disabled }
                if max > 1 && (max != 100 || player == .youtube) {
                    position = PlaybackPosition(time: current / scale, duration: max / scale)
                }
            }
            // YouTube's ARIA slider can acknowledge a value write without
            // moving the video. Use its player commands instead.
            var writable = DarwinBoolean(false)
            if player != .youtube, position != nil {
                direct =
                    AXUIElementIsAttributeSettable(slider, kAXValueAttribute as CFString, &writable) == .success
                    && writable.boolValue
            }
            requiresSliderFocus = player == .youtube && CFEqual(slider, start.element)
        }
        guard player != nil || direct else { return nil }
        return Target(player: player, position: position, direct: direct, focusOnTimeline: requiresSliderFocus)
    }

    func validate() throws {
        let current = try focus()
        guard let window, let area, CFEqual(current.window, window), CFEqual(current.area, area),
            current.page.absoluteString.hashValue == pageKey
        else { throw Problem.changed }
        if requiresSliderFocus, let slider, !CFEqual(slider, current.element) { throw Problem.changed }
    }

    func move(to position: PlaybackPosition) async throws -> PlaybackPosition {
        try validate()
        guard let slider,
            let initial = (value(slider, kAXValueAttribute) as? NSNumber)?.doubleValue,
            let limit = (value(slider, kAXMaxValueAttribute) as? NSNumber)?.doubleValue,
            abs(limit / scale - position.duration) < 0.05
        else { throw Problem.changed }
        let goal = position.time * scale
        if abs(initial - goal) < 0.001 { return position }

        // WebKit can return AXSuccess for a numeric set without firing
        // an input event. Try the string representation and confirm the
        // resulting value before trusting a write in either format.
        for asString in [writeAsString, !writeAsString] {
            try Task.checkCancellation()
            let encoded: CFTypeRef = asString ? (String(goal) as CFString) : NSNumber(value: goal)
            guard AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, encoded) == .success
            else { continue }
            for delay in [10, 22, 43] {
                try await Task.sleep(for: .milliseconds(delay))
                guard let actual = (value(slider, kAXValueAttribute) as? NSNumber)?.doubleValue,
                    let result = PlaybackPosition(time: actual / scale, duration: position.duration)
                else { throw Problem.changed }
                if abs(actual - goal) <= scale * 0.55 {
                    writeAsString = asString
                    return result
                }
            }
            try validate()
        }
        guard let actual = (value(slider, kAXValueAttribute) as? NSNumber)?.doubleValue,
            abs(initial - actual) < scale * 0.6
        else { throw Problem.changed }
        throw Problem.ignored
    }
}
