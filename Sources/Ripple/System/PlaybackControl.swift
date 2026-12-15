import AppKit
import RippleCore

/// A drag is bound to the foreground process at touchdown. Coalesce high
/// frequency contact frames into a single outstanding operation. Real input,
/// app changes and cancellations invalidate an in-flight request.
@MainActor
final class PlaybackControl {
    struct Feedback: Equatable {
        let icon: String
        let text: String
        let level: Double?
        let tick: Bool
        let warning: Bool

        static func message(_ text: String) -> Self {
            .init(icon: "info.circle", text: text, level: nil, tick: false, warning: true)
        }
    }

    enum Shortcut: Equatable {
        case youtube(focused: Bool)
        case spotify
        case native(String)

        var step: Int {
            switch self {
            case .youtube(let focused): focused ? 5 : 10
            case .spotify: 5
            case .native: 8
            }
        }

        func keys(forward: Bool) -> (UInt16, CGEventFlags)? {
            let arrow: UInt16 = forward ? 124 : 123
            switch self {
            case .youtube(true): return (arrow, [])
            case .youtube(false): return (forward ? 37 : 38, [])  // L and J
            case .spotify: return (arrow, .maskShift)
            case .native(let bundle): return InputSender.mediaSeek(bundle: bundle, forward: forward)
            }
        }
    }

    private enum Route {
        case keys(Shortcut)
        case webSlider
        case spotify(pid_t, Spotify.Track, background: Bool)
    }

    private final class Drag {
        let app: FrontApp
        let allowBackground: Bool
        var web: (any WebPlaybackSource)?
        var route: Route?
        var motion = ScrubMotion()
        var name = "Playback"
        var position: PlaybackPosition?
        var delivered = 0
        var lastInput = ProcessInfo.processInfo.systemUptime
        var ended = false
        var stopped = false
        var task: Task<Void, Never>?

        init(_ app: FrontApp, allowBackground: Bool) {
            self.app = app
            self.allowBackground = allowBackground
        }
    }

    private var transport: Task<Void, Never>?
    private let systemKey: (MediaCommand) -> Bool
    private var drag: Drag?
    private let activeApp: () -> FrontApp?
    private let show: (Feedback) -> Void
    private let send: (UInt16, CGEventFlags, pid_t) -> Bool
    private let typing: (pid_t) -> Bool
    private let browser: (pid_t) -> any WebPlaybackSource

    init(
        activeApp: @escaping () -> FrontApp? = { FrontApp.current },
        typing: @escaping (pid_t) -> Bool = { Access.typingField($0) },
        browser: @escaping (pid_t) -> any WebPlaybackSource = { WebPlayback(pid: $0) },
        send: @escaping (UInt16, CGEventFlags, pid_t) -> Bool = { InputSender.tap($0, flags: $1, pid: $2) },
        systemKey: @escaping (MediaCommand) -> Bool = { InputSender.media($0) },
        show: @escaping (Feedback) -> Void
    ) {
        self.activeApp = activeApp
        self.typing = typing
        self.browser = browser
        self.send = send
        self.systemKey = systemKey
        self.show = show
    }

    func move(seconds: Int, app: FrontApp, allowBackground: Bool) {
        guard seconds != 0, app.pid > 0, !app.own, app == activeApp() else { finish(commit: false); return }
        if drag?.app != app || drag?.ended == true {
            finish(commit: false)
            drag = Drag(app, allowBackground: allowBackground)
        }
        guard let drag, !drag.stopped else { return }
        drag.motion.add(seconds)
        drag.lastInput = ProcessInfo.processInfo.systemUptime
        guard drag.task == nil else { return }
        drag.task = Task { [weak self, weak drag] in
            guard let self, let drag else { return }
            await self.run(drag)
        }
    }

    func media(_ command: MediaCommand, app: FrontApp) {
        finish(commit: false)
        guard app.pid > 0, !app.own, activeApp() == app else { return }
        let started = ProcessInfo.processInfo.systemUptime
        transport = Task { [weak self] in
            guard let self else { return }
            @MainActor func valid() -> Bool {
                !Task.isCancelled && activeApp() == app && ProcessInfo.processInfo.systemUptime - started < 0.5
            }
            guard valid() else { return }
            do {
                let ok: Bool
                if Preset.matching(app.id) == .browser {
                    let web = browser(app.pid)
                    if try await web.resolve()?.player == .youtube {
                        try await web.validate()
                        guard valid() else { return }
                        switch command {
                        case .previous: ok = send(35, .maskShift, app.pid)  // Shift-P
                        case .playPause: ok = send(40, [], app.pid)  // K
                        case .next: ok = send(45, .maskShift, app.pid)  // Shift-N
                        }
                    } else {
                        guard valid() else { return }
                        ok = systemKey(command)
                    }
                } else if app.id == "com.spotify.client",
                    await Spotify.shared.permission(app.pid, request: false) == .authorized
                {
                    guard valid() else { return }
                    // Never retry a timed-out toggle. The player may have handled it.
                    try await Spotify.shared.control(command, pid: app.pid)
                    ok = true
                } else {
                    guard valid() else { return }
                    ok = systemKey(command)
                }
                guard valid() else { return }
                guard ok else { show(.message("Couldn’t send the player command.")); return }
                show(.init(icon: command.icon, text: command.title, level: nil, tick: true, warning: false))
            } catch WebPlayback.Problem.editing {
                if valid() { show(.message("Leave the text field to control playback.")) }
            } catch {
                if valid() { show(.message("Player unavailable. Double-tap again.")) }
            }
        }
    }

    func finish(commit: Bool) {
        if !commit { transport?.cancel(); transport = nil }
        guard let drag else { return }
        drag.ended = true
        if !commit || drag.task == nil {
            drag.task?.cancel()
            self.drag = nil
        }
    }

    private func current(_ d: Drag) -> Bool {
        !Task.isCancelled && d === drag && d.app == activeApp()
            && ProcessInfo.processInfo.systemUptime - d.lastInput < 0.45
    }

    private func stop(_ d: Drag, _ message: String) {
        d.stopped = true
        if current(d) { show(.message(message)) }
    }

    private func resolve(_ d: Drag) async throws {
        if Preset.matching(d.app.id) == .browser {
            let web = browser(d.app.pid)
            if let target = try await web.resolve() {
                d.web = web
                d.name = target.player?.rawValue ?? "Playback"
                d.position = target.position
                if target.direct {
                    d.route = .webSlider
                } else if target.player == .youtube {
                    d.route = .keys(.youtube(focused: target.focusOnTimeline))
                } else {
                    d.route = .keys(.spotify)
                }
                return
            }
        } else if InputSender.mediaSeek(bundle: d.app.id, forward: true) != nil {
            d.route = .keys(.native(d.app.id))
            return
        }

        let background = d.app.id != "com.spotify.client"
        guard !background || d.allowBackground,
            let pid = background
                ? NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client")
                    .first?.processIdentifier : d.app.pid,
            current(d)
        else { stop(d, "Open a video or music player first."); return }
        d.name = "Spotify"
        let spotify = Spotify.shared
        let permission = await spotify.permission(pid, request: false)
        guard current(d) else { return }
        if permission == .needsApproval && !background {
            stop(d, "Allow Spotify access, then drag again.")
            // Permission may outlive this gesture. Never replay a queued
            // seek when the user returns from the macOS permission sheet.
            _ = await spotify.permission(pid, request: true)
            return
        }
        if permission == .authorized {
            do {
                let track = try await spotify.current(pid, background: background)
                d.route = .spotify(pid, track, background: background)
                d.position = track.position
                return
            } catch Spotify.Failure.notPlaying {
                stop(d, "Start a track in Spotify first.")
                return
            } catch {
                if background { throw error }
            }
        }
        guard !background else { stop(d, "Drag in Spotify first to allow access."); return }
        // User declined automation or this Spotify build lacks a position.
        // Only use its own shortcut while the app itself is in front.
        d.route = .keys(.spotify)
    }

    private func run(_ d: Drag) async {
        defer {
            d.task = nil
            if d === drag && d.ended { drag = nil }
        }
        guard current(d) else { return }
        do {
            if d.route == nil { try await resolve(d) }
            while let route = d.route, current(d), !d.stopped {
                let request = d.motion.requested
                switch route {
                case .keys(let shortcut):
                    try await keys(shortcut, drag: d)
                case .spotify(let pid, var track, let background):
                    let amount = d.motion.pending(step: 1)
                    if amount != 0 {
                        track.position.move(amount)
                        try await Spotify.shared.seek(pid, track: track, background: background)
                        guard current(d) else { return }
                        d.route = .spotify(pid, track, background: background)
                        update(d, amount: amount, position: track.position)
                    }
                case .webSlider:
                    guard let web = d.web, var target = d.position else { throw WebPlayback.Problem.noTimeline }
                    let amount = d.motion.pending(step: 1)
                    if amount != 0 {
                        target.move(amount)
                        do {
                            let confirmed = try await web.move(to: target)
                            guard current(d) else { return }
                            update(d, amount: amount, position: confirmed)
                        } catch WebPlayback.Problem.ignored where d.name == WebPlayer.spotify.rawValue {
                            guard current(d) else { return }
                            d.route = .keys(.spotify)
                            d.position = nil
                            try await keys(.spotify, drag: d)
                        }
                    }
                }
                let remaining: Bool
                if case .keys(let shortcut) = d.route {
                    remaining = d.motion.pending(step: shortcut.step) != 0
                } else {
                    remaining = false
                }
                if d.ended && !remaining && request == d.motion.requested { return }
                try await Task.sleep(for: .milliseconds(40))
                if !remaining && request == d.motion.requested { return }
            }
        } catch is CancellationError {
            return
        } catch WebPlayback.Problem.editing {
            stop(d, "Leave the text field to scrub playback.")
        } catch WebPlayback.Problem.changed, Spotify.Failure.changed {
            stop(d, "Player changed. Lift and drag again.")
        } catch WebPlayback.Problem.disabled {
            stop(d, "This player can’t seek right now.")
        } catch {
            stop(d, "Playback position is unavailable.")
        }
    }

    private func keys(_ shortcut: Shortcut, drag d: Drag) async throws {
        if let web = d.web { try await web.validate() } else if typing(d.app.pid) { throw WebPlayback.Problem.editing }
        guard current(d) else { return }
        let count = d.motion.pending(step: shortcut.step)
        guard count != 0, let key = shortcut.keys(forward: count > 0) else {
            if d.motion.sent == 0 && d.motion.requested != 0 {
                show(
                    .init(
                        icon: "arrow.left.and.right", text: "Slide farther to seek", level: nil, tick: false,
                        warning: false))
            }
            return
        }
        let direction = count > 0 ? 1 : -1
        var sent = 0
        // Keep bursts short. Every batch rechecks the page and text focus.
        for _ in 0..<min(5, abs(count)) {
            guard current(d), send(key.0, key.1, d.app.pid) else { break }
            sent += direction
        }
        guard sent != 0 else { stop(d, "Couldn’t send the player command."); return }
        d.delivered += sent
        let amount = sent * shortcut.step
        if case .youtube = shortcut {
            var target = d.position
            target?.move(amount)
            update(d, amount: amount, position: target)
        } else {
            d.motion.commit(amount)
            let direction = d.delivered < 0 ? "Rewind" : "Forward"
            let text = d.delivered == 0 ? "Starting point" : "\(direction)  ×\(abs(d.delivered))"
            show(
                .init(
                    icon: sent < 0 ? "gobackward" : "goforward", text: "\(d.name)  ·  \(text)",
                    level: nil, tick: true, warning: false))
        }
    }

    private func update(_ d: Drag, amount: Int, position: PlaybackPosition?) {
        let previous = d.motion.sent
        d.motion.commit(amount)
        d.position = position
        let text = position?.label ?? PlaybackTime.offset(d.motion.sent)
        let tick = previous / 10 != d.motion.sent / 10 || position == nil
        show(
            .init(
                icon: amount < 0 ? "gobackward" : "goforward", text: "\(d.name)  ·  \(text)",
                level: position?.fraction, tick: tick, warning: false))
    }
}
