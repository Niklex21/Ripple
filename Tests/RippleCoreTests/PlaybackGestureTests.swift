import Foundation
import XCTest
@testable import RippleCore

final class PlaybackGestureTests: XCTestCase {
    private struct Pad {
        var engine = GestureEngine()
        var context = GestureContext()
        var now: Double = 0

        @discardableResult mutating func frame(_ contacts: [Contact], after delay: Double = 0.025) -> [GestureEvent] {
            now += delay
            return engine.update(contacts, at: now, context: context)
        }

        @discardableResult mutating func tap(
            _ x: Double = 0.98, _ y: Double = 0.48,
            gap: Double = 0.095, duration: Double = 0.065
        ) -> [GestureEvent] {
            let down = frame([Contact(1, x, y)], after: gap)
            return down + frame([], after: duration)
        }
    }

    func testPlaybackZonesFollowEveryEdgeAndFireOnlyOnce() {
        for edge in Edge.allCases {
            for (value, action) in [
                (0.02, MediaCommand.previous), (0.17, .previous), (0.19, .playPause),
                (0.5, .playPause), (0.81, .playPause), (0.83, .next), (0.98, .next),
            ] {
                var p = Pad()
                p.context.profile.edges = [edge: .seek]
                let x = edge.vertical ? (edge == .left ? 0.02 : 0.98) : value
                let y = edge.vertical ? 1 - value : (edge == .top ? 0.02 : 0.98)
                XCTAssertEqual(p.tap(x, y), [])
                XCTAssertTrue(p.engine.justTappedEdge)
                XCTAssertEqual(p.tap(x, y), [.media(action)])
                XCTAssertEqual(p.tap(x, y), [])
            }
        }
    }

    func testMediaTapRejectsMismatchedZonesChangesDragsAndHolds() throws {
        for change in 0..<8 {
            var p = Pad()
            let point = Contact(1, 0.17, 0.02)
            p.tap(0.17, 0.02)
            switch change {
            case 0: XCTAssertEqual(p.tap(0.19, 0.02), [])
            case 1: XCTAssertEqual(p.tap(0.17, 0.02, gap: 0.35), [])
            case 2:
                p.context.preferences.doubleTapMedia = false
                XCTAssertEqual(p.tap(0.17, 0.02), [])
                XCTAssertFalse(p.engine.justTappedEdge)
                let saved = try JSONEncoder().encode(p.context.preferences)
                XCTAssertFalse(try JSONDecoder().decode(Preferences.self, from: saved).doubleTapMedia)
            case 3:
                p.frame([point])
                XCTAssertTrue(p.frame([Contact(1, 0.5, 0.02)]).contains(.begin(.edges)))
                XCTAssertEqual(p.frame([]), [.end(.edges, cancelled: false)])
                XCTAssertEqual(p.tap(0.17, 0.02), [])
            case 4:
                p.context.blocked = true
                XCTAssertEqual(p.tap(0.17, 0.02), [])
            case 5:
                p.context.profile.edges[.bottom] = .seek
                let thumb = Contact(1, 0.08, 0.97)
                p.frame([thumb, Contact(2, 0.21, 0.9)])
                XCTAssertEqual(p.frame([thumb, Contact(2, 0.21, 0.9)], after: 0.35), [.begin(.thumb)])
                XCTAssertEqual(p.frame([]), [.end(.thumb, cancelled: false)])
            case 6:
                p.tap(0.5, 0.02)
                p.context.profile.edges[.top] = .volume
                XCTAssertEqual(p.tap(0.5, 0.02), [])
            default:
                p.context.profile.edges[.bottom] = .seek
                let peek = Contact(1, 0.95, 0.97)
                p.frame([peek, Contact(2, 0.8, 0.9)])
                XCTAssertEqual(p.frame([peek, Contact(2, 0.8, 0.9)], after: 0.35), [.begin(.peek)])
                XCTAssertEqual(p.frame([]), [.end(.peek, cancelled: false)])
            }
        }
    }

    func testMuteFollowsEveryVolumeEdgeAndPairsOnlyOnce() {
        for (edge, x, y) in [
            (Edge.right, 0.99, 0.48), (.left, 0.02, 0.46),
            (.top, 0.51, 0.03), (.bottom, 0.43, 0.99),
        ] {
            var p = Pad()
            p.context.profile.edges = [edge: .volume]
            XCTAssertEqual(p.tap(x, y), [])
            XCTAssertTrue(p.engine.justTappedEdge)
            XCTAssertFalse(p.engine.tracking)
            XCTAssertEqual(p.tap(x, y), [.toggleMute])
            XCTAssertEqual(p.tap(x, y), [])
            XCTAssertEqual(p.tap(x, y), [.toggleMute])
        }
    }

    func testMuteRejectsOtherActionsCornersTravelAndDelays() {
        for (x, y) in [(0.98, 0.08), (0.98, 0.89), (0.02, 0.51), (0.40, 0.98), (0.61, 0.46)] {
            var p = Pad()
            p.tap(x, y)
            XCTAssertEqual(p.tap(x, y), [])
            XCTAssertFalse(p.engine.justTappedEdge)
        }
        for (gap, length) in [(0.14, 0.009), (0.13, 0.3), (0.01, 0.05), (0.47, 0.07)] {
            var p = Pad()
            p.tap()
            XCTAssertEqual(p.tap(gap: gap, duration: length), [])
        }
        var p = Pad()
        p.tap()
        XCTAssertEqual(p.tap(0.98, 0.72), [])
        p.frame([Contact(1, 0.98, 0.71)])
        p.frame([Contact(1, 0.98, 0.67)])
        p.frame([])
        XCTAssertEqual(p.tap(0.98, 0.71), [])
        p.frame([Contact(1, 0.98, 0.73)])
        XCTAssertTrue(p.frame([Contact(1, 0.98, 0.43)]).contains(.begin(.edges)))
        XCTAssertEqual(p.frame([]), [.end(.edges, cancelled: false)])
        XCTAssertEqual(p.tap(0.98, 0.43), [])
    }

    func testTapInterruptedByChangesNeverMutes() {
        for change in 0..<9 {
            var p = Pad()
            p.tap()
            switch change {
            case 0: p.context.blocked = true
            case 1: p.context.profile.paused = true
            case 2: p.context.profile.disabled = [.edges]
            case 3: p.context.preferences.defaultOff = [.edges]
            case 4: p.context.preferences.doubleTapMute = false
            case 5: p.context.profile = Profile(.browser)
            case 6: _ = p.engine.cancel(untilLift: false)
            case 7:
                p.frame([Contact(1, 0.98, 0.48), Contact(2, 0.7, 0.5)])
                p.frame([])
            default:
                p.frame([Contact(1, 0.98, 0.48, palm: true)])
                p.frame([])
            }
            XCTAssertEqual(p.tap(), [], "change \(change)")
        }
    }

    func testFingerDownIsDistinctFromTapAndNeverRetriggersWhileHeld() {
        var p = Pad()
        let a = Contact(1, 0.12, 0.92)
        let b = Contact(10, 0.25, 0.92)
        p.frame([a, b])
        XCTAssertEqual(p.frame([a, b], after: 0.34), [.begin(.thumb)])
        for i in 0..<5 {
            let finger = Contact(i + 2, i.isMultiple(of: 2) ? 0.29 : 0.61, 0.4)
            XCTAssertEqual(p.frame([a, b, finger]), [.thumbPress(i % 2)])
            for _ in 0..<3 { XCTAssertEqual(p.frame([finger, b, a]), []) }
            XCTAssertEqual(p.frame([a, b]), [.thumb(i % 2)])
        }
        XCTAssertEqual(p.frame([a, b, Contact(9, 0.77, 0.45)]), [.thumbPress(1)])
        XCTAssertEqual(p.frame([a, b], after: 0.4), [])
    }

    func testGlidingDoesNotRepeatOneShotActions() {
        var p = Pad()
        p.context.profile.thumb[1] = Command(.closeTab)
        let a = Contact(1, 0.12, 0.92)
        let b = Contact(10, 0.25, 0.92)
        p.frame([a, b])
        p.frame([a, b], after: 0.35)
        p.frame([a, b, Contact(2, 0.23, 0.43)])
        XCTAssertEqual(p.frame([a, b, Contact(2, 0.65, 0.43)]), [.thumb(1)])
        XCTAssertTrue(p.engine.thumbMoving)
        XCTAssertEqual(p.frame([a, b, Contact(2, 0.88, 0.43)]), [])
        XCTAssertEqual(p.frame([a, b]), [])
        XCTAssertFalse(p.engine.thumbMoving)
    }

    func testTopEdgeSecondsAndInwardFineMode() {
        var p = Pad()
        p.frame([Contact(1, 0.25, 0.02)])
        XCTAssertEqual(p.frame([Contact(1, 0.5, 0.02)]), [.begin(.edges), .adjust(.seek, 30)])
        XCTAssertEqual(p.frame([Contact(1, 0.25, 0.02)]), [.adjust(.seek, -30)])
        XCTAssertEqual(p.frame([Contact(1, 0.75, 0.19)]), [.adjust(.seek, 15)])
        XCTAssertEqual(p.frame([Contact(1, 0.25, 0.18)]), [.adjust(.seek, -15)])
        XCTAssertEqual(p.frame([]), [.end(.edges, cancelled: false)])
    }

    func testSmallFramesMatchFastDragAndReverse() {
        for count in [1, 4, 16, 48, 120] {
            var p = Pad()
            var total = 0
            let path = (0...count).map { 0.25 + Double($0) / Double(count) * 0.5 }
            for x in path + path.reversed() {
                for e in p.frame([Contact(1, x, 0.02)], after: 0.006) {
                    if case .adjust(.seek, let seconds) = e { total += seconds }
                }
                if x == 0.75 { XCTAssertEqual(total, 60, accuracy: 1) }
            }
            XCTAssertLessThanOrEqual(abs(total), 1)
        }
    }

    func testProfileUpgradePreservesEditedAndExplicitAppCommands() throws {
        var source = Preferences()
        for i in source.profiles.indices { source.profiles[i].thumb = Profile(.browser).thumb }
        source.profiles.removeAll { $0.id == Preset.music.id }
        source.profiles[2].thumb[0] = Command(.copy)
        source.profiles.append(Profile(.browser, id: "com.spotify.client", name: "Own layout"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(source)) as? [String: Any])
        json.removeValue(forKey: "appThumbsOverride")
        var p = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: json))
        p.sanitize()
        XCTAssertTrue(p.appThumbs && p.doubleTapMute && p.doubleTapMedia)
        XCTAssertFalse(p.backgroundSpotify)
        XCTAssertEqual(p.resolved(for: "com.ardia.browser").thumb.map(\.action), Preset.browser.thumbActions)
        XCTAssertEqual(p.resolved(for: "com.apple.Music").thumb.map(\.action), Preset.music.thumbActions)
        XCTAssertEqual(p.resolved(for: "com.spotify.client").thumb.map(\.action), Preset.browser.thumbActions)
        XCTAssertEqual(p.resolved(for: "com.apple.finder").thumb[0].action, .copy)
        XCTAssertEqual(p.resolved(for: "com.apple.dt.Xcode").thumb[2].action, .palette)
        XCTAssertEqual(p.resolved(for: "other").thumb[0].action, .left)
        p.sanitize()
        XCTAssertEqual(p.resolved(for: "com.apple.finder").thumb[0].action, .copy)
    }

    func testThumbSharingIndependentOfOtherControls() {
        var p = Preferences()
        p.profiles[0].thumb[0] = Command(.frame)
        p.profiles[0].edges[.right] = .zoom
        XCTAssertEqual(p.resolved(for: "com.apple.finder").thumb[0].action, .back)
        XCTAssertEqual(p.resolved(for: "com.apple.finder").edges[.right], .zoom)
        p.appThumbs = false
        p.followProfiles = false
        XCTAssertEqual(p.resolved(for: "com.apple.finder").thumb[0].action, .frame)
        XCTAssertEqual(p.resolved(for: "com.apple.finder").edges[.right], .volume)
        p.autoProfiles = false
        XCTAssertEqual(p.resolved(for: "com.ardia.browser").thumb[0].action, .frame)
    }

    func testPlaybackPageRequiresActualPlayerURL() throws {
        for path in [
            "www.youtube.com/watch?v=abc", "m.youtube.com/shorts/abc", "youtube.com/live/abc",
            "www.youtube-nocookie.com/embed/abc", "music.youtube.com/watch?list=foo&v=abc",
        ] {
            XCTAssertEqual(WebPlayer(url: try XCTUnwrap(URL(string: "https://" + path))), .youtube)
        }
        for path in [
            "www.youtube.com/", "www.youtube.com/watch", "www.youtube.com/results?search_query=x",
            "evil.example/watch?v=youtube.com", "youtube.com.example.net/watch?v=abc", "open.spotify.com.example",
            "example.com@www.youtube.com/watch?v=abc", "www.youtube.com/watch?v=",
        ] {
            XCTAssertNil(WebPlayer(url: try XCTUnwrap(URL(string: "https://" + path))))
        }
        XCTAssertEqual(WebPlayer(url: try XCTUnwrap(URL(string: "https://open.spotify.com/album/xyz"))), .spotify)
        XCTAssertNil(WebPlayer(url: try XCTUnwrap(URL(string: "file:///tmp/www.youtube.com/watch?v=i"))))
    }

    func testNoTypingOrVolumeSliderInterference() {
        for role in ["AXSearchField", "AXTextField", "AXComboBox", "AXTextArea", "AXUnknown", "AXWindow"] {
            XCTAssertFalse(WebPlayer.safeFocus(role: role, subrole: nil, editable: false))
        }
        XCTAssertFalse(WebPlayer.safeFocus(role: "AXGroup", subrole: nil, editable: true))
        XCTAssertFalse(WebPlayer.safeFocus(role: "AXGroup", subrole: "AXSecureTextField", editable: false))
        XCTAssertTrue(WebPlayer.safeFocus(role: "AXWebArea", subrole: nil, editable: false))
        XCTAssertTrue(WebPlayer.isSeekSlider(["Seek slider"]))
        XCTAssertTrue(WebPlayer.isSeekSlider(["Change progress"]))
        XCTAssertTrue(WebPlayer.isSeekSlider(["ytp-progress-bar", "ytp-swatch-background-color"]))
        XCTAssertFalse(WebPlayer.isSeekSlider(["Change volume"]))
        XCTAssertFalse(WebPlayer.isSeekSlider(["Volume", "seek"]))
        XCTAssertFalse(WebPlayer.isSeekSlider(["Resize main navigation"]))
        XCTAssertFalse(WebPlayer.isSeekSlider(["Playback speed"]))
    }

    func testTimeFormattingClampingAndSignedOffsets() throws {
        XCTAssertEqual(PlaybackTime.clock(3661.59), "1:01:01")
        XCTAssertEqual(PlaybackTime.clock(.nan), "–:––")
        XCTAssertEqual(PlaybackTime.offset(40), "+0:40")
        XCTAssertEqual(PlaybackTime.offset(-125), "−2:05")
        XCTAssertNil(PlaybackPosition(time: 1, duration: 0))
        XCTAssertNil(PlaybackPosition(time: .infinity, duration: 100))
        var pos = try XCTUnwrap(PlaybackPosition(time: 30, duration: 90))
        pos.move(1000)
        XCTAssertEqual(pos.label, "1:30 / 1:30")
        XCTAssertEqual(pos.fraction, 1)
        pos.move(-10)
        XCTAssertEqual(pos.label, "1:20 / 1:30")
        pos.move(-200)
        XCTAssertEqual(pos.fraction, 0)
    }

    func testReversibleQuantizationAndNoDoubleDelivery() {
        var m = ScrubMotion()
        m.add(4)
        XCTAssertEqual(m.pending(step: 10), 0)
        m.add(2)
        XCTAssertEqual(m.pending(step: 10), 1)
        m.commit(10)
        m.add(-1)
        XCTAssertEqual(m.pending(step: 10), 0)
        m.add(-5)
        XCTAssertEqual(m.pending(step: 10), -1)
        m.commit(-10)
        XCTAssertEqual(m.pending(step: 10), 0)
        m.add(72)
        m.add(-65)
        XCTAssertEqual(m.pending(step: 10), 1)
        XCTAssertEqual(m.pending(step: 1), 7)
    }
}
