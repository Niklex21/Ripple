import XCTest
@testable import RippleCore

private func pad(_ x: Double, _ y: Double, _ id: Int = 1, _ force: Double = 0.25) -> Contact {
    Contact(id, x, y, force)
}
private func wheelPair(_ x: Double, _ y: Double) -> [Contact] {
    [pad(x - 0.065, y), pad(x + 0.065, y, 2)]
}
private struct Session {
    var engine = GestureEngine()
    var context = GestureContext()
    var clock = 0.0
    var events: [GestureEvent] = []
    @discardableResult
    mutating func feed(_ touches: [Contact], _ dt: Double = 0.014) -> [GestureEvent] {
        clock += dt
        let result = engine.update(touches, at: clock, context: context)
        events += result
        return result
    }
}
final class GestureTests: XCTestCase {
    func testScrollingSkipsWindowLookupsAndFlicksOnlyCheckOnce() {
        let a = pad(0.25, 0.3), b = pad(0.54, 0.38, 2)
        var motion = WindowIntent()
        XCTAssertFalse(motion.check([a, b]))
        XCTAssertFalse(motion.check([pad(0.25, 0.42), pad(0.54, 0.50, 2)]))
        XCTAssertFalse(motion.check([pad(0.55, 0.42), pad(0.84, 0.50, 2)]))
        for pair in [[pad(0.36, 0.3), pad(0.65, 0.38, 2)], [pad(0.20, 0.3), pad(0.59, 0.38, 2)]] {
            var probe = WindowIntent()
            XCTAssertFalse(probe.check([b, a]))
            XCTAssertTrue(probe.check(pair))
            XCTAssertFalse(probe.check(pair))
            var s = Session()
            s.feed([a, b])
            s.context.overTitleBar = true
            XCTAssertTrue(s.feed(pair).contains(.begin(.windows)))
        }
    }
    func testEightDirectionsAndCenter() {
        for i in 0..<8 {
            let angle = WheelMath.angle(i)
            var s = Session()
            s.feed(wheelPair(0.5, 0.98))
            XCTAssertEqual(s.feed(wheelPair(0.5, 0.825)), [.begin(.wheel)])
            let dx = cos(angle) * 0.09, dy = sin(angle) * 0.14
            XCTAssertEqual(s.feed(wheelPair(0.50 + dx, 0.835 + dy)), [.highlight(i)])
            XCTAssertEqual(s.feed([]), [.choose(i), .end(.wheel, cancelled: false)])
            XCTAssertFalse(s.engine.tracking)
        }
        var s = Session()
        s.feed(wheelPair(0.5, 0.99))
        XCTAssertEqual(s.feed(wheelPair(0.5, 0.60)), [.begin(.wheel), .highlight(0)])
        XCTAssertEqual(s.feed(wheelPair(0.51, 0.85)), [.highlight(nil)])
        XCTAssertEqual(s.feed([]), [.end(.wheel, cancelled: false)])
    }

    func testMenuSweepAcrossDifferentHandsAndSamplingRates() {
        // Synthetic two-finger traces change the spacing, resting angle, pull
        // speed and order that fingers arrive in each hardware frame.
        var sessions = 0
        for x in [0.31, 0.43, 0.50, 0.66] {
            for y in [0.915, 0.945, 0.98] {
                for spread in [0.085, 0.135, 0.21] {
                    for hz in [60, 90, 120] {
                        for i in 0..<8 {
                            var s = Session()
                            s.context.preferences.edgeWidth = i % 2 == 0 ? 0.035 : 0.12
                            let delta = 1.0 / Double(hz)
                            let tilt = i % 2 == 0 ? 0.013 : -0.013
                            let length = hz / 5
                            func sample(_ center: Point, _ frame: Int) -> [Contact] {
                                let a = pad(center.x - spread / 2, center.y - tilt, 31)
                                let b = pad(center.x + spread / 2, center.y + tilt, 9)
                                return frame % 2 == 0 ? [b, a] : [a, b]
                            }
                            let start = Point(x, y)
                            s.feed([sample(start, 0)[i % 2]], delta)
                            for n in 0...length {
                                let f = Double(n) / Double(length)
                                s.feed(sample(Point(x + 0.009 * f, y - 0.155 * f), n), delta)
                            }
                            guard let origin = s.engine.origin else { XCTFail("No center"); return }
                            let theta = WheelMath.angle(i)
                            let span = Point(0.076 * cos(theta), 0.121 * sin(theta))
                            for n in 1...length {
                                s.feed(sample(origin + span * (Double(n) / Double(length)), n), delta)
                            }
                            s.feed([sample(origin + span, 0)[i % 2]], delta)
                            s.feed([], 0.090)
                            XCTAssertEqual(
                                s.events.filter {
                                    if case .choose = $0 { return true }; return false
                                }, [.choose(i)])
                            XCTAssertEqual(s.events.last, .end(.wheel, cancelled: false))
                            XCTAssertFalse(s.engine.tracking)
                            sessions += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(sessions, 864)
    }

    func testAngleHysteresis() {
        let boundary = WheelMath.angle(2) + WheelMath.step / 2
        let v = Point(cos(boundary + 0.01), sin(boundary + 0.01))
        XCTAssertEqual(WheelMath.sector(v, deadZone: 0.06, current: 2), 2)
        XCTAssertEqual(WheelMath.sector(v, deadZone: 0.06, current: nil), 3)
        XCTAssertNil(WheelMath.sector(Point(0.03, 0), deadZone: 0.07, current: 2))
        XCTAssertEqual(WheelMath.delta(2 * .pi - 0.1), -0.1, accuracy: 1e-7)
    }

    func testEveryDemoExercisesTheRealGesture() {
        for f in Feature.allCases where ![.capture, .ink].contains(f) {
            var s = Session()
            s.context.canTalk = true
            s.context.overTitleBar = f == .windows
            s.context.dialModifier = f == .dial
            for step in 0...120 {
                s.feed(Demo.frames(for: f, fraction: Double(step) / 120, config: Preferences()), 0.025)
            }
            if f == .middle {
                XCTAssertEqual(s.events.filter { $0 == .middle }.count, 3)
            } else {
                XCTAssertTrue(s.events.contains(.begin(f)), "Missing \(f.rawValue). \(s.events)")
                XCTAssertFalse(s.engine.tracking)
            }
            switch f {
            case .thumb: XCTAssertTrue(s.events.contains(.thumb(1)))
            case .wheel: XCTAssertTrue(s.events.contains(.choose(2)))
            case .edges: XCTAssertTrue(s.events.contains(.adjust(.volume, 1)))
            case .dial: XCTAssertTrue(s.events.contains(.adjust(.volume, 1)))
            case .windows:
                XCTAssertTrue(s.events.contains { if case .place(.pair(.right, _)) = $0 { true } else { false } })
            default: break
            }
        }
    }

    func testOrdinaryScrollPinchDragAndPalmAreIgnored() {
        var s = Session()
        for t in 0...80 {
            let y = 0.1 + Double(t) / 100
            s.feed([pad(0.40, y), pad(0.59, y, 2)])
        }
        s.feed([])
        for t in 0...15 {
            s.feed([pad(0.42 - Double(t) * 0.02, 0.65), pad(0.55 + Double(t) * 0.02, 0.65, 2)])
        }
        s.feed([])
        s.feed([pad(0.50, 0.63)]); s.feed([pad(0.96, 0.77)])
        s.feed([pad(0.96, 0.20)]); s.feed([])
        s.feed([Contact(1, 0.1, 0.94, palm: true)])
        s.feed([pad(0.1, 0.94)], 0.51); s.feed([])
        XCTAssertTrue(s.events.isEmpty)
    }

    func testAccidentalGesturesBlockedUntilLift() {
        for choice in 0..<3 {
            var s = Session()
            if choice == 0 { s.context.blocked = true }
            if choice == 1 { s.context.profile.paused = true }
            if choice == 2 { s.context.profile.disabled.insert(.wheel) }
            s.feed(wheelPair(0.50, 0.98))
            s.feed(wheelPair(0.5, 0.6))
            s.feed([])
            XCTAssertTrue(s.events.isEmpty)
        }
        var s = Session()
        s.feed(wheelPair(0.5, 0.99)); s.feed(wheelPair(0.5, 0.61))
        XCTAssertEqual(s.engine.cancel(), [.end(.wheel, cancelled: true)])
        XCTAssertEqual(s.engine.cancel(), [])
        XCTAssertEqual(s.feed(wheelPair(0.5, 0.60)), [])
        XCTAssertEqual(s.feed([]), [])
        XCTAssertTrue(s.feed(wheelPair(0.5, 0.99)).isEmpty)
        XCTAssertTrue(s.feed(wheelPair(0.5, 0.61)).contains(.begin(.wheel)))
    }

    func testWheelCannotCommitWithUnexpectedFinger() {
        for unexpected in [[pad(0.45, 0.52), pad(0.58, 0.52, 9)], wheelPair(0.45, 0.52) + [pad(0.8, 0.48, 3)]] {
            var s = Session()
            s.feed(wheelPair(0.45, 0.95)); s.feed(wheelPair(0.45, 0.52))
            XCTAssertEqual(s.feed(unexpected), [.end(.wheel, cancelled: true)])
            XCTAssertEqual(s.feed([]), [])
        }
    }

    func testWheelRequiresTwoFingersAndRejectsScrollingOutsideTheStartZone() {
        var s = Session()
        for x in [0.3, 0.4, 0.50, 0.55, 0.67] {
            s.feed([pad(x, 0.97)]); s.feed([pad(x, 0.81)])
            s.feed([pad(x, 0.47)]); s.feed([])
        }
        for (x, y) in [(0.5, 0.88), (0.19, 0.96), (0.84, 0.97)] {
            s.feed(wheelPair(x, y)); XCTAssertFalse(s.engine.wheelPending)
            s.feed(wheelPair(x, 0.45)); s.feed([])
        }
        s.feed(wheelPair(0.50, 0.97))
        XCTAssertTrue(s.engine.wheelPending)
        s.feed([pad(0.435, 0.97), pad(0.565, 0.51, 2)])
        XCTAssertFalse(s.engine.wheelPending)
        s.feed([])
        s.feed(wheelPair(0.50, 0.97)); s.feed(wheelPair(0.63, 0.96)); s.feed(wheelPair(0.54, 0.55)); s.feed([])
        s.feed(wheelPair(0.50, 0.97)); s.feed(wheelPair(0.5, 0.60), 1.0); s.feed([])
        XCTAssertTrue(s.events.isEmpty)
    }

    func testWheelHandlesStaggeredArrivalReorderedContactsAndUnevenLift() {
        for which in 0..<2 {
            var s = Session()
            let initial = wheelPair(0.50, 0.97)
            s.feed([initial[which]])
            s.feed(initial, 0.07)
            XCTAssertTrue(s.engine.wheelPending)
            let up = wheelPair(0.50, 0.79)
            XCTAssertEqual(s.feed(Array(up.reversed())), [.begin(.wheel)])
            let right = wheelPair(0.61, 0.825)
            XCTAssertEqual(s.feed(right), [.highlight(2)])
            XCTAssertTrue(s.feed([right[which]]).isEmpty)
            XCTAssertTrue(s.feed([right[which]], 0.03).isEmpty)
            XCTAssertEqual(s.feed([]), [.choose(2), .end(.wheel, cancelled: false)])
            XCTAssertTrue(s.feed([]).isEmpty)
        }
    }

    func testWheelSoloSteeringRoundTripWithEitherFinger() {
        for which in 0...1 {
            for target in 0..<8 {
                var s = Session()
                s.feed(wheelPair(0.5, 0.97))
                let pair = wheelPair(0.5, 0.72)
                s.feed(pair)
                let anchor = pair[which]
                s.feed([anchor])
                s.feed([anchor], 0.35)
                XCTAssertNil(s.engine.highlighted)
                for i in (0...target).reversed() + Array(0...target) {
                    let angle = WheelMath.angle(i)
                    s.feed([pad(anchor.point.x + cos(angle) * 0.06, anchor.point.y + sin(angle) * 0.096, anchor.id)])
                    XCTAssertEqual(s.engine.highlighted, i)
                }
                XCTAssertEqual(s.feed([]), [.choose(target), .end(.wheel, cancelled: false)])
            }
        }
    }
    func testDownwardFanAndStaleHandoffCannotCommit() {
        for degrees in [137.0, 151, 180, 196, 206] {
            var s = Session()
            s.feed(wheelPair(0.5, 0.98))
            let pair = wheelPair(0.5, 0.65)
            s.feed(pair)
            s.feed([pair[0]])
            let angle = degrees * .pi / 180
            s.feed([pad(pair[0].point.x + sin(angle) * 0.06, 0.65 - cos(angle) * 0.096)])
            XCTAssertNil(s.engine.highlighted)
            XCTAssertEqual(s.feed([]), [.end(.wheel, cancelled: false)])
        }
        for choice in 0...2 {
            var s = Session()
            s.feed(wheelPair(0.5, 0.97))
            let pair = wheelPair(0.5, 0.57)
            s.feed(pair)
            s.feed([pair[0]])
            switch choice {
            case 0: s.feed(pair)
            case 1: s.feed([pad(0.75, 0.55, 9)])
            default: s.feed([], 0.35)
            }
            s.feed([])
            XCTAssertEqual(s.events, [.begin(.wheel), .highlight(0), .end(.wheel, cancelled: true)])
        }
    }

    func testWheelDoesNotStealModifiedDialOrThreeFingerTap() {
        var s = Session()
        s.context.dialModifier = true
        s.feed(wheelPair(0.5, 0.95))
        XCTAssertFalse(s.engine.wheelPending)
        s.feed([pad(0.435, 0.90), pad(0.565, 1.0, 2)])
        XCTAssertEqual(s.engine.active, .dial)
        s.feed([])
        var tap = Session()
        let pair = wheelPair(0.5, 0.98)
        tap.feed(pair)
        tap.feed(pair + [pad(0.75, 0.94, 3)])
        XCTAssertFalse(tap.engine.wheelPending)
        XCTAssertEqual(tap.feed([]), [.middle])
    }

    func testCornersIgnoreSingleFingersAndSplitPairs() {
        for left in [true, false] {
            for touches in [
                [pad(0.08, 0.93)], [pad(0.93, 0.92)], [pad(0.12, 0.92), pad(0.88, 0.92, 2)],
                [pad(0.09, 0.91), pad(0.2, 0.6, 2)], [pad(0.91, 0.94), pad(0.6, 0.91, 2)],
            ] {
                var s = Session()
                s.context.preferences.bottomAnchorLeft = left
                s.feed(touches)
                s.feed(touches, 0.5)
                s.feed([])
                XCTAssertTrue(s.events.isEmpty)
            }
        }
    }

    func testPeekAcceptsNearbyFingersAtEveryAngleInEitherCorner() {
        for right in [true, false] {
            let x = right ? 0.85 : 0.15
            for degrees in stride(from: 0, through: 180, by: 5) {
                let angle = Double(degrees) * .pi / 180
                for anchorFirst in [true, false] {
                    var s = Session()
                    s.context.preferences.bottomAnchorLeft = right
                    let a = pad(x, 0.93, anchorFirst ? 1 : 2)
                    let b = pad(x + 0.22 * cos(angle) / 1.6, 0.93 - 0.22 * sin(angle), anchorFirst ? 2 : 1)
                    s.feed([anchorFirst ? a : b])
                    s.feed([a, b], 0.08)
                    XCTAssertEqual(s.feed([b, a], 0.20), [])
                    XCTAssertEqual(s.feed([a, b], 0.15), [.begin(.peek)])
                    XCTAssertEqual(s.engine.clickPeek(), [.switchWindow])
                    XCTAssertEqual(s.feed([a]), [.end(.peek, cancelled: true)])
                }
            }
        }
    }

    func testPeekRejectsDistantPairsMissingAnchorsAndCenterHolds() {
        for pair in [
            [pad(0.86, 0.93), pad(0.86, 0.58, 2)],
            [pad(0.97, 0.91), pad(0.74, 0.91, 2)],
            [pad(0.88, 0.80), pad(0.87, 0.68, 2)],
            [pad(0.73, 0.92), pad(0.64, 0.76, 2)],
            [pad(0.12, 0.92), pad(0.12, 0.69, 2)],
        ] {
            var s = Session()
            s.feed(pair)
            XCTAssertEqual(s.feed(pair, 0.45), [])
            XCTAssertNil(s.engine.active)
        }
    }

    func testVerticalPeekDoesNotClaimScrollingOrDisabledGestures() {
        let pair = [pad(0.88, 0.93), pad(0.88, 0.69, 2)]
        var scroll = Session()
        scroll.feed(pair)
        scroll.feed([pad(0.88, 0.87), pad(0.88, 0.63, 2)], 0.12)
        scroll.feed(pair, 0.35)
        XCTAssertTrue(scroll.events.isEmpty)
        var disabled = Session()
        disabled.context.profile.disabled.insert(.peek)
        disabled.feed(pair)
        XCTAssertEqual(disabled.feed(pair, 0.4), [])
    }

    func testBothCornerContactsMustHoldAndStay() {
        for left in [true, false] {
            for x in [0.15, 0.85] {
                var s = Session()
                s.context.preferences.bottomAnchorLeft = left
                let expected: Feature = (x < 0.5) == left ? .thumb : .peek
                let a = pad(x - 0.06, 0.92), b = pad(x + 0.06, 0.93, 2)
                s.feed([a])
                s.feed([a, b], 0.10)
                XCTAssertEqual(s.feed([b, a], 0.25), [])
                XCTAssertEqual(s.feed([a, b], 0.09), [.begin(expected)])
                XCTAssertEqual(s.feed([b]), [.end(expected, cancelled: true)])
                XCTAssertEqual(s.feed([b, a], 0.4), [])
                XCTAssertEqual(s.feed([]), [])
                XCTAssertEqual(s.engine.clickPeek(), [])
            }
        }
    }

    func testCornerMovementAndReplacedAnchorNeverSendCommands() {
        var s = Session()
        let a = pad(0.08, 0.93), b = pad(0.22, 0.91, 2), finger = pad(0.6, 0.4, 3)
        s.feed([a, b])
        s.feed([a, pad(0.22, 0.83, 2)])
        XCTAssertEqual(s.feed([a, b], 0.4), [])
        s.feed([])
        s.feed([a, b])
        XCTAssertEqual(s.feed([a, b], 0.4), [.begin(.thumb)])
        XCTAssertEqual(s.feed([finger, b, a]), [.thumbPress(1)])
        XCTAssertEqual(s.feed([a, finger]), [.end(.thumb, cancelled: true)])
        XCTAssertEqual(s.feed([]), [])
    }

    func testThumbTipsAndReorderedContacts() {
        var s = Session()
        let a = pad(0.13, 0.92)
        let b = Contact(10, 0.25, 0.92)
        s.feed([a, b])
        XCTAssertEqual(s.feed([a, b], 0.39), [.begin(.thumb)])
        s.feed([pad(0.80, 0.47, 2), b, a])
        XCTAssertEqual(s.feed([a, b]), [.thumb(1)])
        s.feed([a, b, pad(0.27, 0.6, 3)])
        XCTAssertEqual(s.feed([a, b]), [.thumb(0)])
        s.feed([a, b, pad(0.42, 0.64, 4)])
        XCTAssertEqual(s.feed([pad(0.42, 0.22, 4), b, a]), [.thumb(2)])
        XCTAssertEqual(s.feed([a, b]), [])
        s.feed([a, b, pad(0.42, 0.3, 5)])
        XCTAssertEqual(s.feed([a, b, pad(0.42, 0.72, 5)]), [.thumb(3)])
        s.feed([a, b]); s.feed([a, b, pad(0.41, 0.51, 6)])
        XCTAssertEqual(s.feed([]), [.thumb(0), .end(.thumb, cancelled: false)])
    }

    func testHorizontalThumbRepeatAndReversal() {
        var s = Session()
        s.context.profile = Profile(.browser)
        let a = pad(0.13, 0.91)
        let b = Contact(10, 0.25, 0.92)
        s.feed([a, b]); s.feed([a, b], 0.4)
        s.feed([a, b, pad(0.2, 0.3, 2)])
        XCTAssertEqual(s.feed([a, b, pad(0.56, 0.3, 2)]), Array(repeating: .thumb(1), count: 4))
        XCTAssertEqual(s.feed([a, b, pad(0.30, 0.3, 2)]), [.thumb(0), .thumb(0)])
        s.feed([a, b]); s.feed([])
    }

    func testVerticalThumbReturnNeverChangesTabs() {
        var s = Session()
        let a = pad(0.13, 0.91)
        let b = Contact(10, 0.25, 0.92)
        s.feed([a, b]); s.feed([a, b], 0.4)
        s.feed([a, b, pad(0.52, 0.31, 2)])
        XCTAssertEqual(s.feed([a, b, pad(0.52, 0.61, 2)]), [.thumb(3)])
        XCTAssertEqual(s.feed([a, b, pad(0.52, 0.31, 2)]), [])
        XCTAssertEqual(s.feed([a, b]), [])
    }

    func testThumbSingleTapAndCloseGuard() {
        var s = Session()
        s.context.preferences.thumbClosing = false
        let a = pad(0.13, 0.9)
        let b = Contact(10, 0.25, 0.92)
        s.feed([a, b]); s.feed([a, b], 0.4); s.feed([a, b, pad(0.42, 0.3, 5)])
        XCTAssertEqual(s.feed([a, b, pad(0.42, 0.72, 5)]), [])
        XCTAssertEqual(s.feed([a, b]), [])
        XCTAssertEqual(s.feed([pad(0.5, 0.3, 5)]), [.end(.thumb, cancelled: true)])
    }

    func testAllEdgesFineControlAndCorners() {
        for (first, second, expected) in [
            (pad(0.02, 0.62), pad(0.02, 0.4), Adjustment.brightness),
            (pad(0.98, 0.7), pad(0.97, 0.5), .volume),
            (pad(0.50, 0.02), pad(0.75, 0.02), .seek),
            (pad(0.4, 0.97), pad(0.55, 0.98), .keyboard),
        ] {
            var s = Session()
            s.feed([first])
            let events = s.feed([second])
            XCTAssertTrue(events.contains(.begin(.edges)))
            XCTAssertTrue(
                events.contains { if case .adjust(let a, let n) = $0 { a == expected && n > 0 } else { false } })
            XCTAssertEqual(s.feed([]), [.end(.edges, cancelled: false)])
        }
        var s = Session()
        s.feed([pad(0.98, 0.75)])
        XCTAssertEqual(s.feed([pad(0.98, 0.5)]), [.begin(.edges), .adjust(.volume, 12)])
        XCTAssertEqual(s.feed([pad(0.8, 0.25)]), [.adjust(.volume, 3)])
        XCTAssertEqual(s.feed([pad(0.8, 0.25)], 0.4), [])
        XCTAssertEqual(s.feed([pad(0.8, 0.25), pad(0.41, 0.4, 2)]), [.end(.edges, cancelled: true)])
    }

    func testPeekCornerSwapAndClickOnce() {
        var s = Session(); s.context.preferences.bottomAnchorLeft = false
        let a = pad(0.11, 0.95)
        let b = pad(0.24, 0.9, 2)
        s.feed([a, b]); XCTAssertEqual(s.feed([a, b], 0.36), [.begin(.peek)])
        XCTAssertEqual(s.engine.clickPeek(), [.switchWindow]); XCTAssertEqual(s.engine.clickPeek(), [])
        XCTAssertEqual(s.feed([]), [.end(.peek, cancelled: false)])
        XCTAssertEqual(s.engine.clickPeek(), [])
    }

    func testThreeFingerTapStaggeredAndTooSlow() {
        var s = Session()
        let a = pad(0.3, 0.47), b = pad(0.44, 0.43, 2), c = pad(0.6, 0.52, 3)
        s.feed([a]); s.feed([a, b]); s.feed([c, a, b]); s.feed([b, a]); s.feed([b])
        XCTAssertEqual(s.feed([]), [.middle])
        s.feed([a, b, c]); XCTAssertEqual(s.feed([], 0.55), [])
        s.feed([a, b, c]); s.feed([a, b, pad(0.65, 0.52, 3)])
        XCTAssertEqual(s.feed([]), [])
        XCTAssertEqual(s.events, [.middle])
    }

    func testTalkEligibilityAndImmediateRelease() {
        let a = pad(0.44, 0.09), b = pad(0.6, 0.12, 2)
        var s = Session()
        s.feed([a, b]); s.feed([a, b], 0.4); s.feed([])
        XCTAssertEqual(s.events, [])
        s.context.canTalk = true
        s.feed([a, b])
        XCTAssertEqual(s.feed([b, a], 0.5), [.begin(.talk)])
        XCTAssertEqual(s.feed([a]), [.end(.talk, cancelled: true)])
        XCTAssertEqual(s.feed([a, b], 0.44), [])
        XCTAssertEqual(s.feed([]), [])
    }

    func testOneFingerTalkIsExplicitAndExclusive() {
        let a = pad(0.53, 0.06), b = pad(0.65, 0.06, 2)
        var s = Session()
        s.context.canTalk = true
        s.feed([a]); s.feed([a], 0.5); s.feed([])
        XCTAssertTrue(s.events.isEmpty)
        s.context.preferences.talkWithOneFinger = true
        s.feed([a, b]); s.feed([a, b], 0.43); s.feed([])
        XCTAssertTrue(s.events.isEmpty)
        s.feed([a])
        XCTAssertEqual(s.feed([a], 0.42), [.begin(.talk)])
        XCTAssertTrue(s.feed([a], 0.56).isEmpty)
        XCTAssertEqual(s.feed([a, b]), [.end(.talk, cancelled: true)])
        s.feed([])
        s.context.canTalk = false
        s.feed([a]); XCTAssertEqual(s.feed([a], 0.5), [])
    }

    func testMiddleDragRequiresSteadyHoldAndReleasesOnFirstLift() {
        let a = pad(0.3, 0.47), b = pad(0.44, 0.43, 2), c = pad(0.6, 0.52, 3)
        let left = [pad(0.2, 0.4), pad(0.34, 0.36, 2), pad(0.5, 0.45, 3)]
        var s = Session()
        s.feed([a, b, c])
        XCTAssertEqual(s.feed([c, b, a], 0.37), [.begin(.middle)])
        XCTAssertTrue(s.feed([b, a, c]).isEmpty)
        if case .middleDrag(let motion)? = s.feed(left).first {
            XCTAssertEqual(motion.x, -0.1, accuracy: 1e-6)
            XCTAssertEqual(motion.y, -0.07, accuracy: 1e-6)
        } else {
            XCTFail("Missing middle drag")
        }
        XCTAssertEqual(s.feed([a, b]), [.end(.middle, cancelled: true)])
        XCTAssertEqual(s.feed([]), [])
        for mode in 0...2 {
            var blocked = Session()
            if mode == 0 { blocked.context.preferences.middleDrag = false }
            if mode == 1 { blocked.context.profile.middleAction = Command(.copy) }
            blocked.feed([a, b, c])
            if mode == 2 { blocked.feed(left) }
            blocked.feed([a, b, c], 0.45)
            blocked.feed(left)
            blocked.feed([])
            XCTAssertTrue(blocked.events.isEmpty)
        }
    }

    func testHushCanNeverStartOnNormalScrolling() {
        let a = pad(0.12, 0.12), b = pad(0.22, 0.12, 2)
        var s = Session()
        s.feed([a, b]); s.feed([pad(0.12, 0.25), pad(0.22, 0.25, 2)], 0.2)
        s.feed([a, b], 0.35); s.feed([])
        XCTAssertEqual(s.events, [])
        s.feed([a, b]); s.feed([a, b], 0.35); s.feed([])
        XCTAssertEqual(s.events, [.begin(.hush), .end(.hush, cancelled: false)])
    }

    func testDialRequiresModifierAndUnwrapsAngle() {
        func turn(_ angle: Double) -> [Contact] {
            let x = 0.13 * cos(angle), y = 0.208 * sin(angle)
            return [pad(0.50 - x, 0.50 - y), pad(0.50 + x, 0.50 + y, 2)]
        }
        var s = Session()
        s.feed(turn(3.10)); s.feed(turn(-2.8)); s.feed([])
        XCTAssertEqual(s.events, [])
        s.context.dialModifier = true
        s.feed(turn(3.10))
        XCTAssertEqual(s.feed(turn(-2.8)), [.begin(.dial), .adjust(.volume, 1)])
        XCTAssertEqual(s.engine.dialRotation, 2 * .pi - 5.9, accuracy: 1e-6)
        s.context.dialModifier = false
        XCTAssertEqual(s.feed(turn(-2.75)), [.end(.dial, cancelled: true)])
    }

    func testOnlyTitleBarGetsWindowActions() {
        let a = [pad(0.45, 0.42), pad(0.61, 0.42, 2)]
        let b = [pad(0.25, 0.42), pad(0.41, 0.42, 2)]
        var s = Session()
        s.feed(a); s.feed(b); s.feed([])
        XCTAssertEqual(s.events, [])
        s.context.overTitleBar = true
        s.feed(a); s.feed(b)
        XCTAssertEqual(s.feed([b[1]]), [.place(.snap(.left)), .end(.windows, cancelled: false)])
        XCTAssertEqual(s.feed([]), [])
        s.feed(a); s.feed([pad(0.12, 0.42), pad(0.28, 0.42, 2)], 0.12)
        XCTAssertEqual(s.feed([]), [.place(.move(.left)), .end(.windows, cancelled: false)])
        s.feed(a); s.feed(b)
        XCTAssertEqual(s.feed(b, 0.5), [.preview(.pair(.left, 0.5))])
        XCTAssertEqual(s.feed([pad(0.33, 0.42), pad(0.49, 0.42, 2)]), [.preview(.pair(.left, 0.58))])
        XCTAssertEqual(s.feed([]), [.place(.pair(.left, 0.58)), .end(.windows, cancelled: false)])
    }

    func testPinchSpreadAndReturn() {
        var s = Session()
        s.context.overTitleBar = true
        let a = [pad(0.36, 0.5), pad(0.64, 0.5, 2)]
        let b = [pad(0.43, 0.5), pad(0.57, 0.5, 2)]
        let c = [pad(0.2, 0.5), pad(0.8, 0.5, 2)]
        s.feed(a); s.feed(b)
        XCTAssertEqual(s.feed([]), [.place(.minimize), .end(.windows, cancelled: false)])
        s.feed(a); s.feed(c)
        XCTAssertEqual(s.feed([]), [.place(.maximize), .end(.windows, cancelled: false)])
        s.feed(a); s.feed(c); s.feed(a)
        XCTAssertEqual(s.feed([]), [.end(.windows, cancelled: false)])
    }
}
