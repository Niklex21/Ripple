import AppKit
import Testing
import RippleCore
@testable import Ripple

// All NSEvents in this suite are passed directly to the filter. No tap is
// installed, no system event is posted, and no focus or device state changes.
@MainActor
struct LocalTests {
    @Test func wheelUsesOneCircularHitSurface() {
        for d: CGFloat in [112, 192, 332, 380, 700] {
            for index in 0..<8 {
                for offset in [-0.30, -0.06, 0, 0.06, 0.30] {
                    let angle = WheelMath.angle(index) + offset
                    for radius in [0.185, 0.35, 0.49] {
                        let point = CGPoint(x: d * (0.5 + cos(angle) * radius), y: d * (0.5 + sin(angle) * radius))
                        #expect(WheelTarget.at(point, diameter: d) == .sector(index))
                    }
                }
            }
            #expect(WheelTarget.at(CGPoint(x: d / 2, y: d / 2), diameter: d) == .center)
            #expect(WheelTarget.at(.zero, diameter: d) == .outside)
            #expect(WheelTarget.at(CGPoint(x: d * 0.5, y: d * 0.87), diameter: d) == .cancel)
        }
    }

    @Test func keyPassThroughAndShortcuts() throws {
        let gate = EventGate()
        var typed = 0
        var requested: [Hotkey] = []
        gate.onTyping = { typed += 1 }
        gate.onHotkey = { key in
            requested.append(key); return true
        }
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
        let up = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: false))
        down.flags = []
        #expect(gate.accept(.keyDown, down))
        #expect(gate.accept(.keyUp, up))
        #expect(typed == 1)
        down.flags = Hotkey.flags
        #expect(!gate.accept(.keyDown, down))
        #expect(!gate.accept(.keyDown, down))
        #expect(!gate.accept(.keyUp, up))
        #expect(requested == [.wheel])
        down.flags = []
        down.setIntegerValueField(.eventSourceUserData, value: InputSender.tag)
        #expect(gate.accept(.keyDown, down))
        #expect(typed == 1)
        #expect(!gate.installed)
    }
    @Test func middleDragEmitsBalancedTaggedEventsInBounds() {
        let box = CGRect(x: -1400, y: 70, width: 1400, height: 920)
        let center = CGPoint(x: box.midX, y: box.midY)
        var events: [CGEvent] = []
        let drag = MiddleDrag(bounds: box, origin: center) { events.append($0) }
        #expect(events.isEmpty)
        #expect(!drag.move(Point(.infinity, 0)))
        #expect(drag.move(Point(0.1, 0.2)))
        #expect(drag.move(Point(0.1, 0.2)))
        #expect(drag.move(Point(1, 1)))
        #expect(drag.pressed)
        drag.finish()
        drag.finish()
        #expect(!drag.pressed)
        #expect(!drag.move(Point(0.2, 0.3)))
        #expect(events.map(\.type) == [.otherMouseDown, .otherMouseDragged, .otherMouseDragged, .otherMouseUp])
        #expect(events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == InputSender.tag })
        #expect(events.allSatisfy { $0.getIntegerValueField(.mouseEventButtonNumber) == 2 })
        #expect(events.last?.location == CGPoint(x: -1, y: 989))
        #expect(events[1].getIntegerValueField(.mouseEventDeltaX) == 140)
        #expect(events[1].getIntegerValueField(.mouseEventDeltaY) == 184)
        let held = MiddleDrag(bounds: box, origin: center) { events.append($0) }
        held.finish()
        #expect(events.count == 4)
    }

    @Test func gateReleasesClicksAfterCancellation() throws {
        let gate = EventGate()
        let event = try #require(CGEvent(source: nil))
        var count = 0
        gate.onPeekClick = {
            count += 1; return true
        }
        #expect(gate.accept(.mouseMoved, event))
        #expect(gate.accept(.scrollWheel, event))
        #expect(gate.accept(.leftMouseDown, event))
        #expect(gate.mouseDown)
        #expect(gate.accept(.leftMouseUp, event))
        gate.active = .peek
        #expect(!gate.accept(.leftMouseDown, event))
        #expect(count == 1)
        #expect(!gate.accept(.mouseMoved, event))
        #expect(!gate.accept(.leftMouseDragged, event))
        #expect(!gate.accept(.scrollWheel, event))
        gate.release()
        #expect(!gate.accept(.leftMouseUp, event))
        #expect(gate.accept(.mouseMoved, event))
        gate.active = .peek
        #expect(!gate.accept(.rightMouseDown, event))
        #expect(count == 2)
        gate.release()
        #expect(!gate.accept(.rightMouseUp, event))
        #expect(gate.accept(.leftMouseDown, event))
        #expect(gate.accept(.leftMouseUp, event))
        #expect(!gate.mouseDown)
        gate.active = .wheel
        #expect(gate.accept(.tapDisabledByTimeout, event))
        #expect(gate.active == nil)
        #expect(gate.accept(.mouseMoved, event))
    }
    @Test func rightClickAndOtherButtonStayBalanced() throws {
        let gate = EventGate()
        let event = try #require(CGEvent(source: nil))
        #expect(gate.accept(.rightMouseDown, event))
        #expect(gate.accept(.otherMouseDown, event))
        #expect(gate.mouseDown)
        #expect(gate.accept(.rightMouseUp, event))
        #expect(gate.mouseDown)
        #expect(gate.accept(.otherMouseUp, event))
        #expect(!gate.mouseDown)
        gate.active = .dial
        #expect(!gate.accept(.rightMouseDown, event))
        #expect(!gate.accept(.otherMouseDown, event))
        gate.release()
        #expect(!gate.accept(.rightMouseDragged, event))
        #expect(!gate.accept(.rightMouseUp, event))
        #expect(!gate.accept(.otherMouseUp, event))
        #expect(gate.accept(.rightMouseDown, event))
        #expect(gate.accept(.rightMouseUp, event))
        #expect(!gate.mouseDown)
    }

    @Test func timeoutCannotLeaveAStuckShortcut() throws {
        let gate = EventGate()
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
        event.flags = Hotkey.flags
        gate.onHotkey = { _ in true }
        #expect(!gate.accept(.keyDown, event))
        #expect(gate.accept(.tapDisabledByTimeout, event))
        event.flags = []
        #expect(gate.accept(.keyDown, event))
        #expect(gate.accept(.keyUp, event))
    }

    @Test func escapeOnlyDuringActiveControl() throws {
        let gate = EventGate()
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true))
        #expect(gate.accept(.keyDown, down))
        gate.onEscape = { true }
        #expect(!gate.accept(.keyDown, down))
        #expect(!gate.accept(.keyUp, down))
    }
    @Test func bindingsSelectTheIntendedProfile() {
        let model = Model()
        #expect(model.prefs.enabled == false)
        #expect(!model.active)
        model.editID = Preset.browser.id
        #expect(model.controlID == Preset.standard.id)
        model.profileSetting(\.commands)[0].wrappedValue = Command(.downloads)
        #expect(model.prefs.resolved(for: "com.apple.Safari").commands[0].action == .downloads)
        #expect(model.prefs.profiles[0].commands[0].action == .frame)
        model.setting(\.followProfiles).wrappedValue = false
        #expect(model.controlID == Preset.browser.id)
        model.profileSetting(\.dial, id: model.controlID).wrappedValue = .brush
        #expect(model.prefs.resolved(for: "com.apple.Safari").dial == .brush)
        #expect(model.prefs.resolved(for: "com.apple.finder").dial == .volume)
        model.toggle(.middle, for: model.editID).wrappedValue = false
        #expect(model.prefs.resolved(for: "com.apple.Safari").disabled == [.middle])
        #expect(model.prefs.resolved(for: "com.apple.finder").disabled.isEmpty)
        model.toggle(.dial).wrappedValue = false
        #expect(model.prefs.resolved(for: "com.apple.finder").disabled == [.dial])
        model.toggle(.dial).wrappedValue = true
        #expect(model.prefs.resolved(for: "com.apple.finder").disabled.isEmpty)
    }
    @Test func menuSwapKeepsCustomPayloadAndScope() {
        let model = Model()
        let standard = model.editing
        model.editID = Preset.finder.id
        model.profileSetting(\.commands)[0].wrappedValue = Command(.workflow, argument: "My workflow")
        let start = model.editing
        model.swapWheelSlots(0, 7)
        #expect(model.editing.commands[7] == Command(.workflow, argument: "My workflow"))
        #expect(model.editing.commands[0] == start.commands[7])
        #expect(model.slot == 7)
        model.swapWheelSlots(7, 0)
        model.swapWheelSlots(-1, 0)
        #expect(model.editing == start)
        #expect(model.prefs.profile(standard.id) == standard)
    }

    @Test func profilePersistenceInDistinctSuite() throws {
        let key = "io.github.Niklex21.Ripple.Test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let model = Model(defaults: defaults)
        model.setting(\.inkWidth).wrappedValue = 13
        model.profileSetting(\.commands)[2].wrappedValue = Command(.workflow, argument: "My Shortcut")
        model.toggle(.talk).wrappedValue = false
        let restored = Model(defaults: defaults)
        #expect(model.prefs == restored.prefs)
        #expect(restored.prefs.inkWidth == 13)
        #expect(restored.prefs.profiles[0].commands[2].argument == "My Shortcut")
        #expect(!restored.toggle(.talk).wrappedValue)
    }
    @Test func talkReleasesOnlyItsOriginalApplicationAndOnlyOnce() {
        struct Record: Equatable {
            var code: UInt16
            var flags: CGEventFlags
            var down: Bool
            var pid: pid_t
        }
        let app = FrontApp(pid: 1, id: "com.microsoft.teams2")
        let another = FrontApp(pid: 2, id: "us.zoom.xos")
        var received: [Record] = []
        let shortcut = TalkShortcut { code, flags, down, pid in
            received.append(Record(code: code, flags: flags, down: down, pid: pid))
            return true
        }
        #expect(shortcut.begin(app, flags: .maskAlternate))
        #expect(!shortcut.begin(another, flags: []))
        #expect(shortcut.active)
        shortcut.release()
        shortcut.release()
        #expect(!shortcut.active)
        #expect(
            received == [
                Record(code: 49, flags: .maskAlternate, down: true, pid: 1),
                Record(code: 49, flags: .maskAlternate, down: false, pid: 1),
            ])
        let denied = TalkShortcut { _, _, _, _ in false }
        #expect(!denied.begin(app, flags: []))
        #expect(!denied.active)
        #expect(!shortcut.begin(FrontApp(pid: getpid(), id: "self"), flags: []))
    }

    @Test func brightnessCanReachExactZeroAndRecoverWithoutTouchingTheDisplay() throws {
        let fake = DisplayLevel(
            id: 45,
            get: { _, level in
                level.pointee = 0.02; return 0
            },
            set: { id, value in id == 45 && value == 0 ? 0 : -1 })
        let old = try #require(fake.read())
        let off = Adjustment.brightness.level(from: old, ticks: -1)
        #expect(off == 0)
        #expect(fake.write(off))
        #expect(fake.write(-0.1))
        #expect(!fake.write(.nan))
        #expect(Adjustment.brightness.level(from: off, ticks: 1) == 0.02)
        #expect(Adjustment.brightness.level(from: 0.3, ticks: -40) == 0)
        #expect(Adjustment.brightness.level(from: 0.9, ticks: 30) == 1)
        let live = LiveReadout()
        live.levels = [.brightness: old]
        live.show(.adjust(.brightness, -1), profile: Profile())
        #expect(live.displayedLevel(for: .brightness) == 0)
        live.show(.adjust(.brightness, 1), profile: Profile())
        #expect(live.displayedLevel(for: .brightness) == 0.02)
    }

    @Test func liveLevelsAreReversibleInPractice() {
        let live = LiveReadout()
        live.levels = [.volume: 0.62, .brightness: 0.36]
        live.show(.begin(.edges), profile: Profile())
        live.show(.adjust(.volume, 5), profile: Profile())
        #expect(live.displayedLevel(for: .volume) == 0.72)
        #expect(live.levels[.volume] == 0.62)
        #expect(live.displayedLevel(for: .brightness) == 0.36)
        live.show(.end(.edges, cancelled: false), profile: Profile())
        #expect(live.displayedLevel(for: .volume) == 0.62)
        live.show(.begin(.dial), profile: Profile())
        live.show(.adjust(.volume, 3), profile: Profile())
        live.setLevel(0.77, for: .volume)
        live.show(.end(.dial, cancelled: false), profile: Profile())
        #expect(live.displayedLevel(for: .volume) == 0.77)
        #expect(live.displayedLevel(for: .seek) == nil)
    }

    @Test func callTargetsAreRestricted() {
        var config = Preferences()
        let zoom = FrontApp(pid: 1, id: "us.zoom.xos")
        let teams = FrontApp(pid: 2, id: "com.microsoft.teams2")
        let safari = FrontApp(pid: 3, id: "com.apple.Safari")
        let unknown = FrontApp(pid: 4, id: "other")
        #expect(zoom.talkKey(config) == [])
        #expect(teams.talkKey(config) == .maskAlternate)
        #expect(safari.talkKey(config) == nil)
        config.talkMeet = true
        #expect(safari.talkKey(config) == [])
        #expect(unknown.talkKey(config) == nil)
        config.talkTeams = false; config.talkZoom = false
        #expect(teams.talkKey(config) == nil)
        #expect(zoom.talkKey(config) == nil)
    }

    @Test func peekCanChooseAnotherWindowInTheSameApp() {
        func window(_ pid: pid_t, _ id: CGWindowID, _ width: CGFloat = 820) -> WindowReference {
            WindowReference(pid: pid, id: id, rect: CGRect(x: 0, y: 5, width: width, height: 425))
        }
        let top = window(101, 14), second = window(101, 15), third = window(203, 4)
        let frames = [window(77, 2), top, window(0, 0), window(101, 22, 80), second, third]
        #expect(WindowReference.previous(in: frames, front: 101, own: 0) == second)
        #expect(WindowReference.previous(in: [top, third], front: 101, own: 0) == third)
        #expect(WindowReference.previous(in: [top], front: 101, own: 0) == nil)
        #expect(WindowReference.previous(in: frames, front: 24, own: 0) == nil)
    }

    @Test func mediaShortcutsMatchTheirPlayers() {
        #expect(InputSender.mediaSeek(bundle: "com.apple.Music", forward: true)?.1 == [.maskCommand, .maskAlternate])
        #expect(InputSender.mediaSeek(bundle: "org.videolan.vlc", forward: false)?.1 == [.maskCommand, .maskControl])
        #expect(InputSender.mediaSeek(bundle: "com.spotify.client", forward: false) == nil)
        #expect(InputSender.mediaSeek(bundle: "com.google.Chrome", forward: true) == nil)
        #expect(InputSender.mediaSeek(bundle: "com.apple.Safari", forward: false) == nil)
        #expect(InputSender.mediaSeek(bundle: "com.apple.mail", forward: false) == nil)
        #expect(InputSender.keys(.closeTab, bundle: "com.apple.Pages") == nil)
        #expect(InputSender.keys(.closeTab, bundle: "com.apple.Safari")?.0 == 13)
    }

    @Test func appCommandsAreRestricted() {
        #expect(InputSender.keys(.history, bundle: "com.google.Chrome")?.0 == 16)
        #expect(InputSender.keys(.nextTab, bundle: "com.apple.Safari")?.0 == 48)
        #expect(InputSender.keys(.reload, bundle: "com.apple.finder") == nil)
        #expect(InputSender.keys(.run, bundle: "com.apple.Safari") == nil)
        #expect(InputSender.keys(.rename, bundle: "com.apple.Safari") == nil)
        #expect(InputSender.keys(.rename, bundle: "com.apple.finder")?.0 == 36)
        for preset in Preset.allCases {
            let bundle: String =
                switch preset {
                case .finder: "com.apple.finder"
                case .editor: "com.microsoft.VSCode"
                case .browser: "com.google.Chrome"
                case .music: "com.spotify.client"
                default: "com.apple.TextEdit"
                }
            for action in preset.actions
            where ![
                .ink, .frame, .switchApp, .left, .right, .fill, .translate, .summarize, .rewrite, .findSelection,
                .rewind, .skipAhead,
            ]
            .contains(action) {
                #expect(InputSender.keys(action, bundle: bundle) != nil)
            }
        }
    }
}
