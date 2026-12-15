import AppKit
import Testing
import RippleCore
@testable import Ripple

private actor TestBrowser: WebPlaybackSource {
    let target: WebPlayback.Target?
    let ignored: Bool
    var failure: WebPlayback.Problem?
    var updates: [Double] = []
    var probes = 0

    init(_ player: WebPlayer?, focused: Bool = false, position: PlaybackPosition? = nil, ignored: Bool = false) {
        target = player.map {
            .init(player: $0, position: position, direct: $0 == .spotify && position != nil, focusOnTimeline: focused)
        }
        self.ignored = ignored
    }
    func resolve() -> WebPlayback.Target? { target }
    func validate() throws {
        probes += 1
        if let failure { throw failure }
    }
    func interrupt(_ failure: WebPlayback.Problem) { self.failure = failure }
    func move(to position: PlaybackPosition) throws -> PlaybackPosition {
        try validate()
        if ignored { throw WebPlayback.Problem.ignored }
        updates.append(position.time)
        return position
    }
}

@MainActor
private final class PlaybackRig {
    let target: FrontApp
    let browser: TestBrowser
    var foreground: FrontApp?
    var feedback: [PlaybackControl.Feedback] = []
    var posted: [(UInt16, CGEventFlags, pid_t)] = []
    var systemKeys: [MediaCommand] = []
    var typing = false
    var keys: [UInt16] { posted.map { $0.0 } }

    init(_ browser: TestBrowser, app: String = "com.ardia.browser") {
        self.browser = browser
        target = FrontApp(pid: 91234, id: app)
        foreground = target
    }
    lazy var player = PlaybackControl(
        activeApp: { [weak self] in self?.foreground },
        typing: { [weak self] _ in self?.typing == true },
        browser: { [browser] _ in browser },
        send: { [weak self] code, flags, pid in
            self?.posted.append((code, flags, pid)); return true
        },
        systemKey: { [weak self] command in
            self?.systemKeys.append(command); return true
        },
        show: { [weak self] item in self?.feedback.append(item) })

    func move(_ seconds: Int) { player.move(seconds: seconds, app: target, allowBackground: false) }
    func lift() { player.finish(commit: true) }

    func wait(until condition: () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Expected the playback action before timeout")
    }
}

@MainActor
struct PlaybackControlTests {
    @Test func mediaCommandsTargetValidatedYouTubeOnce() async throws {
        let rig = PlaybackRig(TestBrowser(.youtube))
        for (index, command) in MediaCommand.allCases.enumerated() {
            rig.player.media(command, app: rig.target)
            try await rig.wait { rig.feedback.count > index }
            #expect(rig.feedback.last?.text == command.title)
            #expect(rig.feedback.last?.tick == true)
        }
        #expect(rig.keys == [35, 40, 45])
        #expect(rig.posted.map { $0.1 } == [.maskShift, [], .maskShift])
        #expect(rig.posted.allSatisfy { $0.2 == rig.target.pid })
        #expect(rig.systemKeys.isEmpty)
    }

    @Test func mediaCommandsCancelWhenFocusChanges() async throws {
        for problem in [WebPlayback.Problem.editing, .changed] {
            let rig = PlaybackRig(TestBrowser(.youtube))
            await rig.browser.interrupt(problem)
            rig.player.media(.next, app: rig.target)
            try await rig.wait { rig.feedback.last?.warning == true }
            #expect(rig.posted.isEmpty && rig.systemKeys.isEmpty)
        }
        let rig = PlaybackRig(TestBrowser(.youtube))
        rig.player.media(.previous, app: rig.target)
        rig.player.finish(commit: false)
        rig.player.media(.playPause, app: rig.target)
        rig.foreground = nil
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.posted.isEmpty && rig.systemKeys.isEmpty && rig.feedback.isEmpty)
    }

    @Test func otherAppsGetOnlyMediaKeys() async throws {
        for app in ["com.apple.TextEdit", "com.apple.Safari"] {
            let rig = PlaybackRig(TestBrowser(nil), app: app)
            for (index, command) in MediaCommand.allCases.enumerated() {
                rig.player.media(command, app: rig.target)
                try await rig.wait { rig.feedback.count > index }
            }
            #expect(rig.systemKeys == [.previous, .playPause, .next])
            #expect(rig.keys.isEmpty)
        }
    }

    @Test func macAndSpotifyCommandsEncodeWithoutPosting() throws {
        for (command, key, code) in [
            (MediaCommand.previous, 18, UInt32(0x50726576)), (.playPause, 16, 0x506C5073), (.next, 17, 0x4E657874),
        ] {
            let request = Spotify.transport(command, pid: 91234)
            #expect(request.eventClass == 0x73706679)
            #expect(request.eventID == code)
            let pair = InputSender.mediaEvents(command)
            #expect(pair.count == 2)
            for (event, state) in zip(pair, [0xA00, 0xB00]) {
                let native = try #require(NSEvent(cgEvent: event))
                #expect(native.type == .systemDefined && native.subtype.rawValue == 8)
                #expect(native.data1 == key << 16 | state)
                #expect(event.getIntegerValueField(.eventSourceUserData) == InputSender.tag)
            }
        }
    }

    @Test func ariaPlayerUsesSiteShortcutsInArdia() async throws {
        let rig = PlaybackRig(TestBrowser(.youtube))
        rig.move(7)
        rig.move(11)
        try await rig.wait { rig.keys.count >= 2 }
        #expect(rig.keys == [37, 37])
        #expect(rig.feedback.last?.text == "YouTube  ·  +0:20")
        rig.move(-18)
        rig.lift()
        try await rig.wait { rig.keys.count >= 4 }
        #expect(rig.keys == [37, 37, 38, 38])
        #expect(rig.posted.allSatisfy { $0.1.isEmpty && $0.2 == rig.target.pid })
        #expect(rig.feedback.last?.text == "YouTube  ·  0:00")
    }

    @Test func focusedTimelineUsesFiveSecondSteps() async throws {
        let page = TestBrowser(.youtube, focused: true, position: PlaybackPosition(time: 102, duration: 208))
        let rig = PlaybackRig(page, app: "com.apple.Safari")
        rig.move(-10)
        rig.lift()
        try await rig.wait { rig.keys.count >= 2 }
        #expect(rig.keys == [123, 123])
        #expect(rig.feedback.last?.text == "YouTube  ·  1:32 / 3:28")
    }

    @Test func activeSearchCommentsOrChangedTabStopTheDrag() async throws {
        for problem in [WebPlayback.Problem.editing, .changed] {
            let page = TestBrowser(.youtube)
            let rig = PlaybackRig(page)
            rig.move(10)
            try await rig.wait { !rig.posted.isEmpty }
            await page.interrupt(problem)
            rig.move(30)
            rig.lift()
            try await rig.wait { rig.feedback.last?.warning == true }
            #expect(rig.keys == [37])
        }
    }

    @Test func neverIssuesArrowsToAnUnknownPageOrArbitraryApp() async throws {
        for app in ["com.ardia.browser", "com.google.Chrome", "com.apple.Safari", "com.apple.TextEdit"] {
            let rig = PlaybackRig(TestBrowser(nil), app: app)
            rig.move(45)
            rig.lift()
            try await rig.wait { !rig.feedback.isEmpty }
            #expect(rig.posted.isEmpty)
            #expect(rig.feedback.last?.warning == true)
        }
    }

    @Test func largeDragRevalidatesAndStopsOnInterruption() async throws {
        let page = TestBrowser(.youtube)
        let rig = PlaybackRig(page)
        rig.move(180)
        try await rig.wait { rig.keys.count >= 5 }
        rig.player.finish(commit: false)
        try await Task.sleep(for: .milliseconds(85))
        #expect(rig.keys == Array(repeating: 37, count: 5))
        #expect(await page.probes == 1)
    }

    @Test func realInputOrLossOfFocusCancelsQueuedWork() async throws {
        let a = PlaybackRig(TestBrowser(.youtube))
        a.move(17)
        a.foreground = nil
        a.lift()
        let b = PlaybackRig(TestBrowser(.youtube))
        b.move(30)
        b.player.finish(commit: false)
        try await Task.sleep(for: .milliseconds(70))
        #expect(a.posted.isEmpty && b.posted.isEmpty)
    }

    @Test func directWebSeekIsCoalescedAndClamped() async throws {
        let page = TestBrowser(.spotify, position: PlaybackPosition(time: 32, duration: 180))
        let rig = PlaybackRig(page)
        for _ in 0..<26 { rig.move(1) }
        try await rig.wait { !rig.feedback.isEmpty }
        rig.move(-10)
        try await rig.wait { rig.feedback.count == 2 }
        rig.move(-200)
        rig.lift()
        try await rig.wait { rig.feedback.count == 3 }
        #expect(await page.updates == [58, 48, 0])
        #expect(rig.posted.isEmpty)
        #expect(rig.feedback.first?.text == "Spotify  ·  0:58 / 3:00")
        #expect(rig.feedback.last?.level == 0)
    }

    @Test func spotifyWebFallsBackOnlyAfterAnIgnoredWrite() async throws {
        let rig = PlaybackRig(TestBrowser(.spotify, position: PlaybackPosition(time: 30, duration: 125), ignored: true))
        rig.move(10)
        rig.lift()
        try await rig.wait { rig.posted.count >= 2 }
        #expect(rig.keys == [124, 124])
        #expect(rig.posted.allSatisfy { $0.1 == .maskShift })
    }

    @Test func nativeShortcutsStayInPlayer() async throws {
        let rig = PlaybackRig(TestBrowser(nil), app: "com.apple.Music")
        rig.move(8)
        try await rig.wait { !rig.keys.isEmpty }
        rig.typing = true
        rig.move(16)
        rig.lift()
        try await rig.wait { rig.feedback.last?.warning == true }
        #expect(rig.keys == [124])
        #expect(rig.posted.first?.1 == [.maskCommand, .maskAlternate])
    }

    @Test func appThumbCommandsAreEditableSeparately() {
        let model = Model()
        model.editID = Preset.music.id
        #expect(model.controlID == Preset.standard.id)
        #expect(model.thumbID == Preset.music.id)
        #expect(model.controls.thumb[1].action == .skipAhead)
        model.profileSetting(\.thumb, id: model.thumbID)[1].wrappedValue = Command(.playPause)
        #expect(model.prefs.resolved(for: "com.spotify.client").thumb[1].action == .playPause)
        #expect(model.prefs.resolved(for: "com.ardia.browser").thumb[1].action == .nextTab)
        #expect(InputSender.keys(.playPause, bundle: "com.spotify.client")?.0 == 49)
        #expect(InputSender.keys(.playPause, bundle: "com.apple.TextEdit") == nil)
        #expect(InputSender.keys(.musicSearch, bundle: "com.spotify.client")?.1 == [.maskCommand, .maskShift])
        #expect(InputSender.keys(.parentFolder, bundle: "com.apple.finder")?.0 == 126)
        #expect(InputSender.keys(.parentFolder, bundle: "com.ardia.browser") == nil)
    }
}
