import AppKit
import SwiftUI
import RippleCore

/// Routes a full contact session to exactly one destination. Practice, menu
/// previews and demos never reach the system action runner.
@MainActor
final class Coordinator: NSObject {
    let model: Model
    let panels = Panels()
    let windows = WindowTools()
    let gate: EventGate
    let source = TouchSource()
    let capture = FrameCapture()
    let ink = InkSession()
    let peek = Peek()
    private lazy var actions = Actions(model, panels: panels, windows: windows)

    private var pendingSwitch: (pid: pid_t, task: Task<Void, Never>)?
    private var engine = GestureEngine()
    private var context = GestureContext()
    private var sessionApp: FrontApp?
    private let frontApp: () -> FrontApp?
    private var sessionWheel = Profile()
    private var practice = true
    private var contacts: [Contact] = []
    private var lastFrame = 0.0
    private var lastVisual = 0.0
    private var lastCount = 0
    private var watchdog: Timer?
    private var trustTimer: Timer?
    private var recoveryTimer: Timer?
    private var recovery = RecoverySchedule()
    private var appVisible = false
    private var duringSleep = false
    private var shuttingDown = false
    private var waitingForTrust = false
    private var trustDeadline = 0.0
    private var previousPrompt = false
    private var settingsChangesQueued = false
    private var suspendedByMenu = false
    var onStatusChanged: (() -> Void)?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var hasTool: Bool { capture.showing || ink.showing }
    var readyToUpdate: Bool {
        !duringSleep && !shuttingDown && !suspendedByMenu && !hasTool && !waitingForTrust
            && contacts.isEmpty && now - lastFrame > 3
    }

    init(
        _ model: Model, pointer: PointerAnchor = PointerAnchor(),
        frontApp: @escaping () -> FrontApp? = { FrontApp.current }
    ) {
        self.gate = EventGate(pointer: pointer)
        self.frontApp = frontApp
        self.model = model
        super.init()
        model.onChange = { [weak self] in self?.preferencesChanged() }
        model.toggleActive = { [weak self] in self?.toggle() }
        model.requestScreenAccess = { [weak self] in self?.screenPermission() }
        model.onEnableRequest = { [weak self] in self?.askAccessibility() }
        model.retryHardware = { [weak self] in self?.reconnect() }
        model.refreshPermissions = { [weak self] in self?.becameActive() }
        model.readLevels = { [weak self] in
            guard let self, self.appVisible, !self.duringSleep, NSApp.isActive else { return nil }
            return self.actions.readLevels()
        }
        model.previewWheel = { [weak self] in self?.openMenu(preview: true) }
        model.openTool = { [weak self] feature in self?.openTool(feature) }
        source.onFrame = { [weak self] points, time in self?.receive(points, time) }
        source.onError = { [weak self] message in self?.sensorError(message) }
        gate.onHotkey = { [weak self] key in self?.handle(key) ?? false }
        gate.onEscape = { [weak self] in self?.escape() ?? false }
        gate.onTimeout = { [weak self] in self?.abort() }
        gate.onTyping = { [weak self] in
            guard let self else { return }
            self.cancelSwitch()
            if self.engine.tracking { self.abort() } else { self.actions.cancelPlayback() }
        }
        gate.onPeekClick = { [weak self] in
            guard let self, self.model.active, self.model.prefs.peekOnClick, !self.duringSleep, !self.hasTool else {
                return false
            }
            // Commit the destination on button down. Either anchor can lift
            // before the main actor gets to perform the switch.
            let events = self.engine.clickPeek()
            if !events.isEmpty { self.dispatch(events) }
            return true
        }
        actions.showTool = { [weak self] f in self?.openTool(f) }
        capture.report = { [weak self] icon, label in self?.panels.cue(icon, label) }
        capture.onFinish = { [weak self] in self?.toolClosed() }
        ink.onFinish = { [weak self] in self?.toolClosed() }
    }

    func start() {
        let workspace = NSWorkspace.shared
        if let app = workspace.frontmostApplication { remember(app) }
        let nc = workspace.notificationCenter
        nc.addObserver(
            self, selector: #selector(changedApp(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidSleepNotification,
        ] {
            nc.addObserver(self, selector: #selector(sleeping), name: name, object: nil)
        }
        for name in [
            NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.screensDidWakeNotification,
        ] {
            nc.addObserver(self, selector: #selector(waking), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        updateAccess()
        synchronize()
    }

    func stop() {
        shuttingDown = true
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        cancelTrustCheck()
        model.stopDemo()
        abort(everything: true)
        stopHardware()
        gate.stop()
        model.active = false
    }

    func setVisible(_ visible: Bool) {
        appVisible = visible
        if !visible {
            if practice { abort() }
            model.stopDemo()
            model.live.reset()
        }
        ensureSource()
    }

    func statusMenu(_ open: Bool) {
        suspendedByMenu = open
        if open { abort() }
    }

    private func preferencesChanged() {
        guard !settingsChangesQueued else { return }
        settingsChangesQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.shuttingDown else { return }
            self.settingsChangesQueued = false
            self.abort()
            self.synchronize()
        }
    }

    private func updateAccess() {
        model.trusted = AXIsProcessTrusted()
        if appVisible { model.screenAccess = CGPreflightScreenCaptureAccess() }
    }

    func becameActive() {
        updateAccess()
        if waitingForTrust && model.trusted { completeTrust() }
        synchronize()
    }

    func pause() {
        model.prefs.enabled = false
        cancelTrustCheck()
        abort(everything: true)
        synchronize()
    }

    func toggle() {
        updateAccess()
        if model.active || waitingForTrust {
            pause()
        } else if model.trusted {
            model.prefs.enabled = true
            synchronize()
        } else {
            model.onShow?()
            model.requestPermission = true
        }
    }

    func resigned() {
        if !hasTool, practice { abort() }
        if !model.active && !hasTool { stopHardware() }
    }

    private func cancelTrustCheck() {
        waitingForTrust = false
        trustTimer?.invalidate()
        trustTimer = nil
        model.waitingForAccess = false
    }

    private func askAccessibility() {
        guard !AXIsProcessTrusted() else { completeTrust(); return }
        waitingForTrust = true
        model.waitingForAccess = true
        trustDeadline = now + 120
        if previousPrompt,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        } else {
            let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
        }
        previousPrompt = true
        trustTimer?.invalidate()
        let timer = Timer(timeInterval: 1.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.waitingForTrust else { return }
                if AXIsProcessTrusted() {
                    self.completeTrust()
                } else if self.now >= self.trustDeadline {
                    self.cancelTrustCheck()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trustTimer = timer
    }
    private func completeTrust() {
        cancelTrustCheck()
        model.trusted = true
        model.prefs.enabled = true
        synchronize()
    }
    private func screenPermission() {
        if !CGRequestScreenCaptureAccess(),
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
            NSWorkspace.shared.open(url)
        }
        updateAccess()
    }
    private func scheduleRecovery() {
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        guard
            let delay = recovery.delay(
                wanted: model.prefs.enabled && !duringSleep && !shuttingDown, healthy: model.active
            )
        else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.shuttingDown, !self.duringSleep, self.model.prefs.enabled else { return }
                let allowed = AXIsProcessTrusted()
                if self.model.active && allowed && self.source.operational && self.gate.operational {
                    self.scheduleRecovery()
                    return
                }
                if self.model.active { self.abort(everything: true) }
                if self.source.active, !self.source.operational { self.stopHardware() }
                self.model.trusted = allowed
                self.synchronize()
            }
        }
        timer.tolerance = min(delay * 0.15, 6)
        RunLoop.main.add(timer, forMode: .common)
        recoveryTimer = timer
    }

    private func synchronize() {
        guard !shuttingDown else { return }
        let wanted = model.prefs.enabled && model.trusted && !duringSleep
        if wanted {
            let connected = startHardware()
            model.active = connected && gate.start(keepPointerStill: model.prefs.keepPointerStill)
            if !model.active {
                gate.stop()
                model.globalMessage =
                    connected
                    ? "macOS declined event access. Check Accessibility and reopen Ripple." : model.touchMessage
            } else {
                model.globalMessage = nil
            }
        } else {
            if model.active { abort(everything: true) }
            gate.stop()
            model.active = false
            model.globalMessage =
                model.prefs.enabled && !model.trusted
                ? "Allow Ripple in Accessibility to use gestures outside this window." : nil
        }
        if !wanted { ensureSource() }
        scheduleRecovery()
        onStatusChanged?()
    }

    private func ensureSource() {
        guard !shuttingDown, !duringSleep, ((appVisible && NSApp.isActive) || model.active || hasTool) else {
            stopHardware(); return
        }
        _ = startHardware()
    }

    private func startHardware() -> Bool {
        if source.operational { return true }
        if source.active { abort(); stopHardware() }
        guard source.start() else { return false }
        model.touchConnected = true
        model.touchMessage = source.builtIn ? "MacBook trackpad" : "Trackpad connected"
        return true
    }
    private func sensorError(_ message: String) {
        abort()
        model.touchMessage = message
        model.touchConnected = false
        if !source.active && model.active {
            gate.stop()
            model.active = false
            model.globalMessage = message
            scheduleRecovery()
            onStatusChanged?()
        }
    }
    private func stopHardware() {
        gate.release()
        source.stop()
        watchdog?.invalidate()
        watchdog = nil
        contacts = []
        _ = engine.cancel(untilLift: false)
        model.touchConnected = false
        model.live.reset()
    }
    func reconnect() {
        abort()
        stopHardware()
        updateAccess()
        synchronize()
    }

    @objc private func changedApp(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if sessionApp?.pid != app.processIdentifier { abort(activated: app.processIdentifier) }
        if panels.clickable { panels.closeMenu() }
        remember(app)
    }
    private func remember(_ app: NSRunningApplication) {
        windows.noteApp(app)
        if app != .current && app.activationPolicy == .regular {
            let p = model.prefs.resolved(for: app.bundleIdentifier ?? "")
            model.lastApp = p.name
            model.lastAppName = app.localizedName ?? p.name
            onStatusChanged?()
        }
    }
    @objc private func screensChanged() { abort(everything: true) }
    @objc private func sleeping() {
        duringSleep = true
        abort(everything: true)
        synchronize()
    }
    @objc private func waking() {
        duringSleep = false
        updateAccess()
        synchronize()
    }

    @discardableResult
    private func escape() -> Bool {
        guard engine.active != nil || gate.pointer.holding || panels.showingMenu || hasTool || capture.reader.showing
        else { return false }
        abort(everything: true)
        return true
    }
    private func handle(_ key: Hotkey) -> Bool {
        guard model.prefs.globalShortcuts, !model.recordingShortcut, model.active else { return false }
        if key != .pause {
            guard let app = FrontApp.current else { return false }
            let profile = model.prefs.resolved(for: app.id)
            let feature: Feature = key == .wheel ? .wheel : key == .frame ? .capture : .ink
            if profile.paused || profile.disabled.contains(feature) { return false }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch key {
            case .pause: self.toggle()
            case .wheel: self.openMenu(preview: false)
            case .frame: self.openTool(.capture)
            case .ink: self.openTool(.ink)
            }
        }
        return true
    }

    func openMenu(preview: Bool) {
        if panels.showingMenu { panels.closeMenu(); return }
        guard !hasTool else { return }
        abort()
        let app = FrontApp.current
        let practice = preview || !model.active || app?.own != false
        var profile = practice ? model.editing : model.prefs.resolved(for: app?.id ?? "")
        if !practice {
            guard !profile.paused, !profile.disabled.contains(.wheel) else { return }
            if model.prefs.selectionWheel, profile.useSelection, let app {
                profile = model.prefs.wheel(for: profile, selectedText: Access.hasSelection(app.pid))
            }
        }
        let commands = profile.commands
        panels.wheel(profile, click: true, preview: practice) { [weak self] i in
            guard let self, let i else { return }
            if practice {
                self.model.slot = i
                self.panels.cue(commands[i].icon, "Preview  ·  \(commands[i].title)")
            } else if let app {
                self.actions.perform(commands[i], for: app)
            }
        }
    }

    func openTool(_ f: Feature) {
        if f == .ink && ink.showing { ink.close(); return }
        if f == .capture && capture.showing { capture.dismiss(); return }
        guard !model.prefs.defaultOff.contains(f) else { actions.unavailable("\(f.title) is turned off."); return }
        if let app = FrontApp.current, !app.own {
            let p = model.prefs.resolved(for: app.id)
            guard !p.paused, !p.disabled.contains(f) else {
                actions.unavailable("\(f.title) is off for this app."); return
            }
        }
        abort(everything: true)
        if f == .capture {
            if !CGPreflightScreenCaptureAccess() {
                model.onShow?()
                model.page = .feature(.capture)
                model.failure =
                    "Allow Screen Recording for Frame capture, then try again. Ripple only reads the display when you invoke capture or Peek."
                return
            }
            capture.begin(saveToStill: model.prefs.frameToStill)
        } else if f == .ink {
            ink.show(model.prefs)
        }
        ensureSource()
    }
    private func toolClosed() {
        gate.release()
        _ = engine.cancel(untilLift: !contacts.isEmpty)
        ensureSource()
    }

    private func cancelSwitch() {
        pendingSwitch?.task.cancel()
        pendingSwitch = nil
    }

    private func abort(everything: Bool = false, activated: pid_t? = nil) {
        if pendingSwitch?.pid != activated { cancelSwitch() }
        if engine.active == .thumb { panels.hideFeedback() }
        _ = engine.cancel(untilLift: !contacts.isEmpty)
        gate.release()
        actions.releaseHeld()
        peek.close()
        windows.clear()
        if !panels.clickable { panels.closeMenu() }
        panels.previewWindows([])
        if everything { panels.dismiss(); capture.dismiss(); ink.close() }
        if !model.live.simulated { model.live.reset() }
        sessionApp = nil
        windowIntent = WindowIntent()
    }

    /// The one watchdog runs only while a contact is reported. It detects a
    /// stationary hold and fails closed on dropped release frames.
    private func ensureWatchdog() {
        if contacts.isEmpty { watchdog?.invalidate(); watchdog = nil; return }
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHold() }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }
    private func checkHold() {
        let gap = now - lastFrame
        if gap > (engine.active == .edges ? 0.4 : 1.0) {
            capture.interruptStroke()
            contacts = []
            ensureWatchdog()
            abort()
        } else if gap > 0.055, !contacts.isEmpty, engine.tracking, !engine.quarantined,
            engine.active == nil || engine.active == .windows || (engine.active == .wheel && contacts.count == 1),
            !hasTool, !panels.clickable, sessionApp != nil
        {
            advance(contacts, at: now)
        }
    }

    private func receive(_ points: [Contact], _ time: Double) {
        if shuttingDown || duringSleep { return }
        let wasEmpty = contacts.isEmpty
        contacts = points
        lastFrame = time
        if wasEmpty != points.isEmpty { ensureWatchdog() }
        if now - time > 0.23 || gate.pointer.interrupted {
            capture.interruptStroke()
            abort()
            return
        }
        if capture.showing {
            if wasEmpty && !points.isEmpty {
                gate.pointer.prepare(
                    enabled: model.prefs.keepPointerStill && !gate.mouseDown, at: source.contactPosition)
            }
            // The alternative click-and-drag rectangle always uses the real pointer.
            if gate.mouseDown || (!gate.selectingFrame && gate.pointer.buttonDown) {
                gate.pointer.cancel()
                gate.selectingFrame = false
                return
            }
            gate.selectingFrame = capture.input(points)
            if gate.selectingFrame {
                gate.pointer.hold()
            } else if points.isEmpty {
                gate.pointer.finish()
            }
            return
        }
        if ink.showing { gate.pointer.cancel(); ink.input(points); return }
        if panels.clickable || suspendedByMenu || model.recordingShortcut {
            if sessionApp != nil || gate.pointer.holding { abort() }
            _ = engine.cancel(untilLift: !points.isEmpty); return
        }
        if !model.touchConnected && source.active {
            model.touchConnected = true
            model.touchMessage = source.builtIn ? "MacBook trackpad" : "Trackpad connected"
        }
        if appVisible && !model.live.simulated
            && (lastCount != points.count || time - lastVisual > 1.0 / 60 || points.isEmpty)
        {
            model.live.contacts = points
            lastVisual = time
            lastCount = points.count
        }
        if wasEmpty && !points.isEmpty {
            cancelSwitch()
            guard let app = frontApp() else { abort(); return }
            if appVisible && model.live.mediaTap != nil { model.live.mediaTap = nil }
            actions.cancelPlayback()
            sessionApp = app
            practice = !model.active || app.own
            var profile = practice ? model.controls : model.prefs.resolved(for: app.id)
            if practice { profile.commands = model.editing.commands }
            sessionWheel = profile
            if appVisible && !model.live.simulated { model.live.currentProfile = practice ? nil : profile }
            context = GestureContext(preferences: model.prefs, profile: profile)
            context.blocked =
                gate.mouseDown || gate.pointer.buttonDown
                || (!practice && time - gate.lastTyping < model.prefs.typingDelay)
            let canHold = !practice || (app.own && appVisible && !model.live.simulated)
            gate.pointer.prepare(
                enabled: canHold && model.prefs.keepPointerStill && !context.blocked && !profile.paused,
                at: source.contactPosition)
            context.canTalk = practice || app.talkKey(model.prefs) != nil
            if practice { context.overTitleBar = model.practiceFeature == .windows }
        }
        guard sessionApp != nil else {
            // A contact can disappear once in the decoded frame and again
            // in the device's empty frame. Keep an eligible first tap.
            if points.isEmpty && engine.quarantined { _ = engine.cancel(untilLift: false) }
            return
        }
        if !practice, !model.active { abort(); return }
        if practice && (model.live.simulated || gate.mouseDown || gate.pointer.buttonDown) {
            abort()
            return
        }
        if practice, appVisible, let tool = model.practiceFeature, tool == .capture || tool == .ink {
            _ = engine.cancel(untilLift: false)
            if points.isEmpty {
                gate.pointer.finish()
            } else if tool == .capture && (points.count == 2 || model.live.practiceFrame.ready) {
                gate.pointer.hold()
            }
            model.live.practiceTool(tool, points, began: wasEmpty, saveToStill: model.prefs.frameToStill)
            if points.isEmpty { sessionApp = nil }
            return
        }
        if gate.mouseDown && engine.active == nil { context.blocked = true }
        if points.count == 2 && !context.blocked && !engine.quarantined && engine.active == nil && !practice {
            if !context.profile.paused, !context.profile.disabled.contains(.windows), windowIntent.check(points),
                nearTopBar(), let window = TargetWindow.onTitleBar(), window.pid == sessionApp?.pid
            {
                context.overTitleBar = windows.prepare(window)
            }
        }
        advance(points, at: time)
        if points.isEmpty {
            sessionApp = nil; windowIntent = WindowIntent(); windows.clear(); model.live.currentProfile = nil
        }
    }
    private var windowIntent = WindowIntent()
    private func nearTopBar() -> Bool {
        // Check only window geometry before doing a cross-process AX hit test.
        guard let point = CGEvent(source: nil)?.location else { return false }
        guard
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return false }
        for item in list {
            guard let layer = item[kCGWindowLayer as String] as? Int, layer == 0,
                let data = item[kCGWindowBounds as String] as? [String: Any],
                let rect = CGRect(dictionaryRepresentation: data as CFDictionary), rect.contains(point)
            else { continue }
            return point.y - rect.minY <= 35
        }
        return false
    }

    private func advance(_ points: [Contact], at time: Double) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        switch context.preferences.dialKey {
        case .option: context.dialModifier = flags.contains(.maskAlternate)
        case .control: context.dialModifier = flags.contains(.maskControl)
        case .shift: context.dialModifier = flags.contains(.maskShift)
        case .none: context.dialModifier = false
        }
        let events = engine.update(points, at: time, context: context)
        gate.update(engine, practice: practice)
        if !events.isEmpty { dispatch(events) }
        if engine.active == .dial {
            if panels.showingDial { panels.dial.reading.rotation = engine.dialRotation }
            if appVisible && !model.live.simulated { model.live.dialRotation = engine.dialRotation }
        }
        if !practice, engine.active == .thumb, points.count == 2, panels.feedback.pressed != nil {
            panels.feedback.pressed = nil
        }
    }

    private func presentThumb(_ app: FrontApp, selected: Int? = nil) {
        guard model.prefs.showFeedback else { return }
        let name = NSRunningApplication(processIdentifier: app.pid)?.localizedName ?? context.profile.name
        panels.showThumb(
            context.profile, appName: name, allowDown: context.preferences.thumbClosing, selected: selected)
    }

    private func dispatch(_ events: [GestureEvent]) {
        guard let app = sessionApp else { return }
        if !practice && app != FrontApp.current { abort(); return }
        for e in events {
            if appVisible && !model.live.simulated {
                var p = context.profile
                p.commands = sessionWheel.commands
                model.live.edge = engine.activeEdge
                model.live.show(e, profile: p)
            }
            if case .thumbPress = e, model.prefs.haptics, !practice || (app.own && appVisible && !model.live.simulated)
            {
                panels.thumbPress()
            }
            guard !practice else { continue }
            switch e {
            case .begin(let f):
                actions.feedbackTick(strong: true)
                switch f {
                case .wheel:
                    if model.prefs.selectionWheel, context.profile.useSelection {
                        sessionWheel = model.prefs.wheel(
                            for: context.profile, selectedText: Access.hasSelection(app.pid))
                    }
                    if appVisible && !model.live.simulated { model.live.currentProfile = sessionWheel }
                    panels.wheel(sessionWheel, click: false) { _ in }
                case .thumb: presentThumb(app)
                case .dial: actions.beginDial(context.profile.dial)
                case .middle: actions.prepareMiddle(app)
                case .talk: actions.beginTalk(app)
                case .hush: actions.beginHush()
                case .peek:
                    if let target = PeekTarget.resolve(front: app.pid, fallback: windows.lastApplication) {
                        peek.show(target, settings: model.prefs)
                    } else {
                        actions.unavailable("Switch apps once to use Peek.")
                    }
                default: break
                }
            case .media(let command): actions.media(command, app: app)
            case .toggleMute: actions.toggleMute()
            case .thumbPress(let index):
                presentThumb(app, selected: index)
            case .thumb(let index):
                if engine.thumbMoving { actions.feedbackTick() }
                presentThumb(app, selected: index)
                actions.perform(context.profile.thumb[index], for: app, fromThumb: true)
            case .middleDrag(let vector): actions.dragMiddle(vector)
            case .middle:
                actions.feedbackTick()
                if let custom = context.profile.middleAction {
                    actions.perform(custom, for: app)
                } else {
                    InputSender.middle()
                }
            case .adjust(let action, let n): actions.adjust(action, ticks: n, app: app)
            case .switchWindow:
                guard let target = peek.target else { continue }
                cancelSwitch()
                let task = Task { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.peek.close()
                    let switched = await target.focus(from: app.pid)
                    guard !Task.isCancelled else { return }
                    self.pendingSwitch = nil
                    if !switched { self.actions.unavailable("Couldn’t switch to this window.") }
                }
                pendingSwitch = (target.app.processIdentifier, task)
            case .highlight(let index):
                panels.menu.highlighted = index
                actions.feedbackTick()
            case .choose(let i):
                let cmd = sessionWheel.commands[i]
                panels.closeMenu()
                DispatchQueue.main.async { [weak self] in self?.actions.perform(cmd, for: app) }
            case .preview(let placement):
                let preview = placement.map(windows.preview) ?? []
                panels.previewWindows(preview)
                if let placement {
                    let label: String
                    if case .pair(let side, _) = placement, preview.count == 1 {
                        label = Placement.snap(side).title
                    } else {
                        label = placement.title
                    }
                    actions.feedback("macwindow", label)
                } else {
                    panels.hideFeedback()
                }
            case .place(let placement):
                panels.previewWindows([])
                if !windows.apply(placement) { actions.unavailable("This window can’t be moved.") }
            case .end(let f, let cancelled):
                actions.releaseHeld(commitSeek: !cancelled)
                if f == .thumb { panels.hideFeedback() }
                if f == .peek { peek.close() }
                if f == .wheel { panels.closeMenu() }
                if f == .windows { panels.previewWindows([]) }
            }
        }
    }
}
