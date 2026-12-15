import AppKit
import RippleCore
import Testing
@testable import Ripple

/// The event manager dispatches self-targeted requests on the sending thread.
/// Each operation completes before assertions read the simulated player.
private final class PlaybackFixture: NSObject {
    var playback = 32.5
    var playing = true
    var identifier = "fake-track"
    var writes = 0

    @MainActor func install() {
        for event in [kAEGetData, kAESetData] {
            NSAppleEventManager.shared().setEventHandler(
                self, andSelector: #selector(reply(_:with:)), forEventClass: AEEventClass(kAECoreSuite),
                andEventID: AEEventID(event))
        }
    }

    @MainActor func uninstall() {
        for event in [kAEGetData, kAESetData] {
            NSAppleEventManager.shared().removeEventHandler(
                forEventClass: AEEventClass(kAECoreSuite), andEventID: AEEventID(event))
        }
    }

    @objc func reply(_ event: NSAppleEventDescriptor, with answer: NSAppleEventDescriptor) {
        guard let spec = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)),
            let code = spec.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue,
            let property = Spotify.Property(rawValue: code)
        else { Issue.record("Expected a Spotify property event"); return }
        let result: NSAppleEventDescriptor
        if property == .id || property == .duration {
            guard
                spec.forKeyword(AEKeyword(keyAEContainer))?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue
                    == Spotify.Property.track.rawValue
            else { Issue.record("Expected a nested track specifier"); return }
        }
        switch property {
        case .id: result = .init(string: identifier)
        case .duration: result = .init(int32: 241_500)
        case .position:
            if event.eventID == kAESetData {
                playback = event.paramDescriptor(forKeyword: AEKeyword(keyAEData))?.doubleValue ?? -1
                writes += 1
            }
            result = .init(double: playback)
        case .state: result = .init(enumCode: playing ? 0x6B505350 : 0x6B505370)
        default: Issue.record("Unexpected property"); return
        }
        answer.setParam(result, forKeyword: AEKeyword(keyDirectObject))
    }
}

@MainActor
struct SpotifyTests {
    @Test func localAppleEventRoundTrip() async throws {
        _ = NSApplication.shared
        let fixture = PlaybackFixture()
        fixture.install()
        defer { fixture.uninstall() }
        let pid = getpid()
        let client = Spotify.shared
        var track = try await client.current(pid, background: false)
        #expect(track.position.time == 32.5)
        #expect(track.position.duration == 241.5)
        track.position.move(18)
        try await client.seek(pid, track: track, background: false)
        #expect(fixture.playback == 50.5)
        track.position.move(-60)
        try await client.seek(pid, track: track, background: true)
        #expect(fixture.playback == 0)
        track.position.move(2415)
        try await client.seek(pid, track: track, background: false)
        #expect(fixture.playback == 241.25)
        fixture.playing = false
        do {
            try await client.seek(pid, track: track, background: true); Issue.record("moved paused track in background")
        } catch Spotify.Failure.notPlaying {}
        fixture.identifier = "new-track"
        do {
            try await client.seek(pid, track: track, background: false); Issue.record("moved a changed track")
        } catch Spotify.Failure.changed {}
        #expect(fixture.writes == 3)
    }
}
