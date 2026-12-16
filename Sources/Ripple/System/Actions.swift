import AppKit
import SwiftUI
import RippleCore

struct FrontApp: Equatable {
    let pid: pid_t
    let id: String

    @MainActor static var current: Self? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return FrontApp(pid: app.processIdentifier, id: app.bundleIdentifier ?? "")
    }

    var own: Bool { pid == getpid() }

    func talkKey(_ config: Preferences) -> CGEventFlags? {
        if config.talkZoom && id == "us.zoom.xos" { return [] }
        if config.talkTeams && ["com.microsoft.teams", "com.microsoft.teams2"].contains(id) { return .maskAlternate }
        if config.talkMeet && Preset.matching(id) == .browser { return [] }
        return nil
    }
}

/// A down always has one matching up, even if the app loses focus while
/// the shortcut is held. This does not control or sample the microphone.
@MainActor
final class TalkShortcut {
    typealias Delivery = (UInt16, CGEventFlags, Bool, pid_t) -> Bool
    private let deliver: Delivery
    private var held: (pid_t, CGEventFlags)?
    var active: Bool { held != nil }

    init(
        deliver: @escaping Delivery = { key, flags, down, pid in
            InputSender.key(key, flags: flags, down: down, pid: pid)
        }
    ) { self.deliver = deliver }

    func begin(_ target: FrontApp, flags: CGEventFlags) -> Bool {
        guard !active, !target.own, target.pid > 0, deliver(49, flags, true, target.pid) else { return false }
        held = (target.pid, flags)
        return true
    }

    func release() {
        guard let (pid, flags) = held else { return }
        held = nil
        _ = deliver(49, flags, false, pid)
    }
}

@MainActor
final class Actions {
    let panels: Panels
    let windows: WindowTools
    let model: Model
    let hush = Hush()
    private let textTools = SelectionTools()
    private let talk = TalkShortcut()
    private lazy var playback = PlaybackControl { [weak self] result in
        guard let self, self.model.active else { return }
        if result.warning { self.unavailable(result.text); return }
        if result.tick { self.feedbackTick() }
        if !self.model.live.simulated { self.model.live.detail = result.text }
        self.feedback(result.icon, result.text, level: result.level, color: .aqua)
    }
    private var middle: MiddleDrag?
    private lazy var keyLevel = KeyLevel()
    private var currentDevice: (any LevelControl)?
    private var lastValue: Double?
    private var lastAdjustment: Adjustment?
    private var hardwareClient: [CGDirectDisplayID: DisplayLevel] = [:]
    var showTool: ((Feature) -> Void)?

    init(_ model: Model, panels: Panels, windows: WindowTools) {
        self.model = model; self.panels = panels; self.windows = windows
    }

    func feedback(
        _ icon: String, _ label: String, level: Double? = nil, color: Color = .iris, always: Bool = false,
        persistent: Bool = false
    ) {
        if model.prefs.showFeedback || always {
            panels.cue(icon, label, level: level, color: color, persistent: persistent)
        }
    }
    func unavailable(_ label: String) {
        feedback("exclamationmark.circle", label, color: .apricot, always: true)
        model.live.detail = label
    }
    func feedbackTick(strong: Bool = false) {
        if model.prefs.haptics { panels.tick(strong) }
    }

    func media(_ command: MediaCommand, app: FrontApp) {
        playback.media(command, app: app)
    }

    func toggleMute() {
        guard let muted = SpeakerLevel.toggleMute() else { unavailable("This output has no mute switch."); return }
        feedbackTick(strong: true)
        model.live.outputMuted = muted
        let label = muted ? "Muted" : "Sound on"
        model.live.title = label
        feedback(
            muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label,
            level: muted ? nil : SpeakerLevel.current()?.read(), color: .sky)
    }

    func beginHush() {
        guard let device = SpeakerLevel.current(), hush.lower(device, scale: model.prefs.hushLevel) else {
            unavailable("This output has no volume control.")
            return
        }
        feedback("speaker.wave.1", "Hushed  ·  Lift to restore", color: .apricot, persistent: true)
    }

    func beginTalk(_ app: FrontApp) {
        guard !talk.active, let flags = app.talkKey(model.prefs),
            app == FrontApp.current, !Access.typingField(app.pid)
        else {
            unavailable("Focus the meeting window to talk.")
            return
        }
        if Preset.matching(app.id) == .browser {
            guard let window = Access.related(Access.application(app.pid), kAXFocusedWindowAttribute),
                let raw = Access.read(window, kAXTitleAttribute) as? String,
                raw.lowercased().contains("meet - ") || raw.lowercased().contains("google meet")
            else {
                unavailable("Focus the Google Meet tab to talk.")
                return
            }
        }
        guard talk.begin(app, flags: flags) else { unavailable("Couldn’t hold the talk shortcut."); return }
        feedback("mic", "Talk shortcut held  ·  Lift to release", color: .sky, always: true, persistent: true)
    }

    func prepareMiddle(_ app: FrontApp) {
        middle = MiddleDrag.begin(in: app.pid)
        feedback("computermouse", "Move three fingers to drag", persistent: true)
    }

    func dragMiddle(_ vector: Point) {
        if middle?.pressed == false { panels.hideFeedback() }
        _ = middle?.move(vector)
    }

    func cancelPlayback() { playback.finish(commit: false) }

    func releaseHeld(commitSeek: Bool = false) {
        panels.closeDial()
        playback.finish(commit: commitSeek)
        let important = talk.active || hush.isActive || middle != nil
        middle?.finish()
        middle = nil
        talk.release()
        if important { panels.hideFeedback() }
        if !hush.restore() { unavailable("Couldn’t restore this audio output.") }
        currentDevice = nil; lastAdjustment = nil; lastValue = nil
    }

    func switchBack(to target: NSRunningApplication? = nil) {
        guard let app = target ?? windows.lastApplication, !app.isTerminated else {
            unavailable("No previous app yet."); return
        }
        if !app.activate(options: []) { unavailable("Couldn’t bring \(app.localizedName ?? "that app") forward.") }
    }

    func perform(_ command: Command, for app: FrontApp, fromThumb: Bool = false) {
        guard model.active, app == FrontApp.current, !app.own else { return }
        switch command.action {
        case .disabled: return
        case .rewind, .skipAhead:
            playback.move(
                seconds: command.action == .rewind ? -10 : 10, app: app, allowBackground: model.prefs.backgroundSpotify)
            if !fromThumb { playback.finish(commit: true) }
        case .frame: showTool?(.capture)
        case .stillShelf:
            Task {
                do { try await StillBridge.shelf() } catch {
                    unavailable("Couldn’t open Still. Check your Applications folder.")
                }
            }
        case .ink: showTool?(.ink)
        case .showSettings: model.onShow?()
        case .switchApp: switchBack()
        case .fill, .left, .right, .restore, .minimize:
            let placement: Placement =
                switch command.action {
                case .fill: .maximize
                case .left: .snap(.left)
                case .right: .snap(.right)
                case .restore: .restore
                default: .minimize
                }
            guard windows.prepare(TargetWindow.front(app.pid)), windows.apply(placement) else {
                unavailable(placement == .restore ? "No saved window size." : "This window can’t be resized.")
                return
            }
        case .findSelection:
            guard Access.hasSelection(app.pid) else { unavailable("Select some text first."); return }
            InputSender.tap(14, flags: .maskCommand, pid: app.pid)
            InputSender.tap(3, flags: .maskCommand, pid: app.pid)
        case .translate, .summarize, .rewrite:
            guard let original = Access.selectedText(app.pid) else {
                unavailable("This app didn’t share a text selection."); return
            }
            guard original.count < 8000 else { unavailable("Select fewer than 8,000 characters."); return }
            textTools.show(command.action, text: original)
        case .shortcut:
            guard let key = command.shortcut else { unavailable("Record a shortcut in Ripple first."); return }
            InputSender.tap(key.key, flags: CGEventFlags(rawValue: key.flags), pid: app.pid)
        case .app:
            let url = URL(fileURLWithPath: command.argument)
            guard url.pathExtension.lowercased() == "app", Bundle(url: url) != nil else {
                unavailable("Choose an app in Ripple first."); return
            }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
                if error != nil { Task { @MainActor in self?.unavailable("Couldn’t open the selected app.") } }
            }
        case .workflow:
            let name = command.argument.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !name.hasPrefix("-") else { unavailable("Set a valid Shortcut name first."); return }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            process.standardOutput = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [weak self] p in
                if p.terminationStatus != 0 { Task { @MainActor in self?.unavailable("Couldn’t run that Shortcut.") } }
            }
            do { try process.run() } catch { unavailable("Couldn’t start Shortcuts.") }
        default:
            if [.playPause, .quickLook].contains(command.action), Access.typingField(app.pid) {
                unavailable("Leave the text field first.")
                return
            }
            guard let (key, flags) = InputSender.keys(command.action, bundle: app.id) else {
                unavailable("\(command.title) isn’t available in this app.")
                return
            }
            InputSender.tap(key, flags: flags, pid: app.pid)
            if !fromThumb { feedback(command.icon, command.title) }
        }
    }

    private func levelDevice(_ action: Adjustment) -> (any LevelControl)? {
        switch action {
        case .brightness:
            let id =
                NSScreen.screens.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 })?.displayID ?? CGMainDisplayID()
            if hardwareClient[id] == nil { hardwareClient[id] = DisplayLevel(id: id) }
            return hardwareClient[id]
        case .volume: return SpeakerLevel.current()
        case .keyboard: return keyLevel
        default: return nil
        }
    }

    func readLevels() -> [Adjustment: Double] {
        let muted = SpeakerLevel.muteState() == true
        if model.live.outputMuted != muted { model.live.outputMuted = muted }
        var result: [Adjustment: Double] = [:]
        for action in [Adjustment.brightness, .volume, .keyboard] {
            result[action] = levelDevice(action)?.read()
        }
        return result
    }

    func beginDial(_ action: Adjustment) {
        guard model.prefs.showFeedback else { return }
        let level = levelDevice(action)?.read()
        panels.showDial(DialReading(action: action, level: level))
    }

    func adjust(_ action: Adjustment, ticks: Int, app: FrontApp) {
        guard ticks != 0, app == FrontApp.current, model.active, !app.own else { return }
        if action != lastAdjustment { currentDevice = nil; lastValue = nil }
        lastAdjustment = action
        if panels.showingDial { panels.dial.reading.steps += ticks }
        switch action {
        case .brightness, .volume, .keyboard:
            if currentDevice == nil { currentDevice = levelDevice(action) }
            guard let device = currentDevice, let old = lastValue ?? device.read() else {
                unavailable("\(action.title) is unavailable on this device.")
                return
            }
            let value = action.level(from: old, ticks: ticks)
            guard value == old || device.write(value) else {
                unavailable("Can’t change \(action.title.lowercased())."); return
            }
            lastValue = value
            if !model.live.simulated { model.live.setLevel(value, for: action) }
            let muted = action == .volume && SpeakerLevel.muteState() == true
            let label = muted ? "Muted  ·  Volume" : action.title
            if panels.showingDial {
                panels.dial.reading.level = value
            } else {
                feedback(
                    muted ? "speaker.slash.fill" : action.icon, "\(label)  \(Int((value*100).rounded()))%",
                    level: value, color: .iris)
            }
            if Int(old * 10) != Int(value * 10) || (old != value && value == 0) {
                feedbackTick(strong: value == 1 || value == 0)
            }
            return
        case .disabled: return
        case .scroll: InputSender.scroll(ticks)
        case .step:
            if !Access.nudge(ticks, pid: app.pid) { unavailable("Point at an adjustable value."); return }
        case .seek:
            playback.move(seconds: ticks, app: app, allowBackground: model.prefs.backgroundSpotify)
            return
        case .zoom, .brush, .tabs:
            let cmd: (UInt16, CGEventFlags)
            switch action {
            case .zoom: cmd = (ticks > 0 ? 24 : 27, .maskCommand)
            case .brush: cmd = (ticks > 0 ? 30 : 33, [])
            case .tabs:
                guard let keys = InputSender.keys(ticks > 0 ? .nextTab : .previousTab, bundle: app.id) else { return }
                cmd = keys
            default: return
            }
            for _ in 0..<min(abs(ticks), 8) { InputSender.tap(cmd.0, flags: cmd.1, pid: app.pid) }
        }
        feedbackTick()
        if !panels.showingDial { feedback(action.icon, action.title + (ticks > 0 ? "  +" : "  −")) }
    }
}
