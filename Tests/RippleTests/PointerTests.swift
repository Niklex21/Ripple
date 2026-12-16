import AppKit
import RippleCore
import Testing
@testable import Ripple

/// All pointer positions are in memory. No hardware, live pointer or input
/// handlers are used by these tests.
@MainActor
struct PointerTests {
    private func pair(_ y: Double, x: Double = 0.5) -> [Contact] {
        [Contact(1, x - 0.065, y), Contact(2, x + 0.065, y)]
    }
    @MainActor final class Cursor {
        var location = CGPoint(x: -422.5, y: 210.5)
        var corrections = 0
        var pressed = false
        lazy var anchor = PointerAnchor(
            read: { [unowned self] in self.location },
            place: { [unowned self] in
                self.corrections += 1; self.location = $0
            },
            pressed: { [unowned self] in self.pressed })
        lazy var gate = EventGate(pointer: anchor)
        var engine = GestureEngine()

        func feed(_ contacts: [Contact], _ t: Double, _ c: GestureContext = GestureContext(), practice: Bool = false) {
            if !engine.tracking && !contacts.isEmpty { anchor.prepare(enabled: c.preferences.keepPointerStill) }
            _ = engine.update(contacts, at: t, context: c)
            gate.update(engine, practice: practice)
        }
    }

    @Test func remembersTouchDownThroughFullRadialMenu() throws {
        let cursor = Cursor()
        let start = cursor.location
        let move = try #require(CGEvent(source: nil))
        cursor.feed(pair(0.98), 0)
        #expect(!cursor.anchor.holding)
        #expect(cursor.gate.accept(.mouseMoved, move))
        #expect(!cursor.gate.accept(.scrollWheel, move))
        cursor.location.x += 7
        cursor.feed(pair(0.96), 0.04)
        #expect(cursor.gate.active == nil)
        #expect(cursor.anchor.holding)
        #expect(cursor.location == start)
        #expect(cursor.corrections == 1)
        cursor.feed(pair(0.80), 0.10)
        #expect(cursor.gate.active == .wheel)
        cursor.feed(pair(0.83, x: 0.65), 0.15)
        #expect(cursor.corrections == 1)
        for i in 1...128 {
            cursor.location.x += CGFloat(i)
            cursor.location.y -= CGFloat(i)
            #expect(!cursor.gate.accept(.mouseMoved, move))
            #expect(cursor.location == start)
        }
        cursor.location.y += 2
        cursor.feed([], 0.19)
        #expect(cursor.location == start)
        #expect(cursor.gate.active == nil)
        #expect(!cursor.anchor.holding)
        cursor.location.y += 10
        #expect(cursor.gate.accept(.mouseMoved, move))
        #expect(cursor.location != start)
    }

    @Test func bottomSingleFingerAndNormalScrollDoNotReserveThePointer() throws {
        let cursor = Cursor()
        let e = try #require(CGEvent(source: nil))
        for (i, y) in [0.98, 0.96, 0.92, 0.85, 0.8, 0.7, 0.48].enumerated() {
            cursor.feed([Contact(1, 0.5, y)], Double(i) / 40)
            if i == 0 {
                // An edge touch temporarily reserves movement until direction is known.
                #expect(cursor.gate.active == nil)
                continue
            }
            cursor.location.y -= 30
            #expect(cursor.gate.accept(.mouseMoved, e))
            #expect(cursor.gate.accept(.scrollWheel, e))
            #expect(!cursor.anchor.holding)
            #expect(cursor.gate.active == nil)
        }
        cursor.feed([], 0.21)
        cursor.feed(pair(0.78), 0.31)
        cursor.feed(pair(0.52), 0.42)
        #expect(cursor.gate.accept(.scrollWheel, e))
        #expect(cursor.corrections == 0)
    }

    @Test func edgesAreHeldEarlyAndReversible() throws {
        let cursor = Cursor()
        let start = cursor.location
        cursor.feed([Contact(1, 0.98, 0.70)], 0)
        cursor.location.y -= 4
        cursor.feed([Contact(1, 0.98, 0.68)], 0.025)
        #expect(cursor.anchor.holding)
        #expect(cursor.location == start)
        cursor.feed([Contact(1, 0.92, 0.68)], 0.042)
        #expect(!cursor.anchor.holding)
        cursor.location.x -= 58
        cursor.feed([], 0.05)
        #expect(cursor.location.x == start.x - 58)
        let next = cursor.location
        cursor.feed([Contact(1, 0.98, 0.72)], 0.1)
        cursor.location.y -= 35
        cursor.feed([Contact(1, 0.98, 0.59)], 0.15)
        #expect(cursor.gate.active == .edges)
        #expect(cursor.location == next)
        cursor.location.y -= 35
        cursor.feed([Contact(1, 0.81, 0.41)], 0.42)
        #expect(cursor.location == next)
        cursor.feed([], 0.43)
        #expect(!cursor.anchor.holding)
    }

    @Test func pointingScrollingAndInvalidContactsAreFree() throws {
        let cursor = Cursor()
        let move = try #require(CGEvent(source: nil))
        for i in 0...20 {
            cursor.feed([Contact(1, 0.30 + Double(i) * 0.015, 0.5)], Double(i) * 0.01)
            cursor.location.x += 3
            #expect(cursor.gate.accept(.mouseMoved, move))
            #expect(!cursor.anchor.holding)
        }
        cursor.feed([], 0.3)
        cursor.feed([Contact(1, 0.37, 0.37), Contact(2, 0.55, 0.37)], 0.4)
        cursor.feed([Contact(1, 0.37, 0.57), Contact(2, 0.55, 0.57)], 0.55)
        #expect(!cursor.anchor.holding)
        #expect(cursor.gate.accept(.scrollWheel, move))
        cursor.feed([], 0.57)
        cursor.feed([Contact(1, 0.5, 0.98, palm: true)], 0.62)
        cursor.feed([Contact(1, 0.5, 0.68)], 0.75)
        #expect(!cursor.anchor.holding)
        #expect(cursor.corrections == 0)
    }

    @Test func disabledAndBlockedGesturesNeverPin() {
        for i in 0..<5 {
            let cursor = Cursor()
            var c = GestureContext()
            switch i {
            case 0: c.blocked = true
            case 1: c.profile.paused = true
            case 2: c.profile.disabled.insert(.wheel)
            case 3: c.preferences.defaultOff.insert(.wheel)
            default: c.preferences.keepPointerStill = false
            }
            cursor.feed(pair(0.98), 0, c)
            cursor.location.y -= 17
            cursor.feed(pair(0.95), 0.05, c)
            #expect(!cursor.anchor.holding)
            cursor.feed(pair(0.71), 0.20, c)
            #expect(!cursor.anchor.holding)
            #expect(cursor.corrections == 0)
            if i == 4 {
                #expect(cursor.gate.active == .wheel)
                if let move = CGEvent(source: nil) { #expect(cursor.gate.accept(.mouseMoved, move)) }
            }
        }
    }

    @Test func avoidsExistingDragsAndCancelsOnTentativeClick() throws {
        let cursor = Cursor()
        cursor.pressed = true
        cursor.anchor.prepare(enabled: true)
        cursor.anchor.hold()
        #expect(!cursor.anchor.holding)
        cursor.pressed = false
        cursor.feed(pair(0.98), 0)
        cursor.feed(pair(0.94), 0.03)
        #expect(cursor.anchor.holding)
        let e = try #require(CGEvent(source: nil))
        #expect(cursor.gate.accept(.leftMouseDown, e))
        #expect(!cursor.anchor.holding)
        #expect(cursor.gate.accept(.leftMouseDragged, e))
        #expect(cursor.gate.accept(.leftMouseUp, e))
        #expect(cursor.corrections == 0)
    }

    @Test func allInterruptionPathsFreeTheCursor() throws {
        let event = try #require(CGEvent(source: nil))
        for i in 0..<6 {
            let cursor = Cursor()
            cursor.feed(pair(0.98), 0)
            cursor.feed(pair(0.70), 0.10)
            #expect(cursor.anchor.holding)
            switch i {
            case 0: cursor.gate.release()
            case 1: cursor.gate.stop()
            case 2: _ = cursor.gate.accept(.tapDisabledByUserInput, event)
            case 3: _ = cursor.gate.accept(.tapDisabledByTimeout, event)
            case 4: cursor.feed([Contact(1, 0.5, 0.6), Contact(3, 0.65, 0.6)], 0.15)
            default: cursor.feed([Contact(1, 0.5, 0.6)], 0.04)
            }
            #expect(!cursor.anchor.holding)
            #expect(cursor.gate.active == nil)
            cursor.location.y += 55
            #expect(cursor.gate.accept(.mouseMoved, event))
            #expect(cursor.corrections == 0)
        }
    }

    @Test func taggedMovementCanPassAndHeldClickCannotDrift() throws {
        let cursor = Cursor()
        let event = try #require(CGEvent(source: nil))
        cursor.feed([Contact(1, 0.93, 0.91), Contact(2, 0.8, 0.91)], 0)
        cursor.feed([Contact(1, 0.93, 0.91), Contact(2, 0.8, 0.91)], 0.5)
        #expect(cursor.gate.active == .peek)
        #expect(cursor.anchor.holding)
        let tagged = try #require(CGEvent(source: nil))
        tagged.setIntegerValueField(.eventSourceUserData, value: InputSender.tag)
        #expect(cursor.gate.accept(.mouseMoved, tagged))
        #expect(event.getIntegerValueField(.eventSourceUserData) != InputSender.tag)
        #expect(!cursor.gate.accept(.leftMouseDown, event))
        let start = cursor.location
        cursor.location.x += 16
        #expect(!cursor.gate.accept(.leftMouseDragged, event))
        #expect(cursor.location == start)
        cursor.feed([], 0.55)
        #expect(!cursor.gate.accept(.leftMouseUp, event))
        #expect(!cursor.anchor.holding)
    }

    @Test func threeFingerDragAndStaggeredLift() {
        let cursor = Cursor()
        let trio = [Contact(1, 0.3, 0.5), Contact(2, 0.5, 0.5), Contact(3, 0.7, 0.5)]
        cursor.feed(trio, 0)
        #expect(cursor.anchor.holding)
        cursor.feed(trio, 0.37)
        #expect(cursor.gate.active == .middle)
        cursor.feed(trio.map { Contact($0.id, $0.point.x + 0.12, $0.point.y) }, 0.45)
        #expect(cursor.anchor.holding)
        cursor.feed(Array(trio.prefix(2)), 0.48)
        #expect(!cursor.anchor.holding)
        #expect(cursor.gate.active == nil)
        cursor.feed([], 0.49)
        #expect(!cursor.anchor.holding)
    }

    @Test func wheelPauseAndLiftDoNotChangeSubsequentPointerOrigin() throws {
        let move = try #require(CGEvent(source: nil))
        let cursor = Cursor()
        for session in 0..<150 {
            let start = CGPoint(x: CGFloat(session) * 20 - 1600, y: CGFloat(session % 7) * 100 - 425)
            let base = Double(session) * 2
            cursor.location = start
            cursor.feed(pair(0.99), base)
            cursor.feed(pair(0.76), base + 0.17)
            #expect(cursor.anchor.holding)
            cursor.location.x += 187
            #expect(!cursor.gate.accept(.mouseMoved, move))
            #expect(cursor.location == start)
            if session % 2 == 0 {
                cursor.feed([pair(0.76)[0]], base + 0.24)
                #expect(cursor.anchor.holding)
                cursor.feed([], base + 0.31)
            } else {
                _ = cursor.engine.cancel()
                cursor.gate.release()
                cursor.feed([], base + 0.31)
            }
            #expect(cursor.gate.active == nil)
            #expect(!cursor.anchor.holding)
            cursor.location.x += 27
            #expect(cursor.gate.accept(.mouseMoved, move))
            #expect(cursor.location.x == start.x + 27)
        }
        #expect(cursor.corrections == 150)
    }

    @Test func noPositionOrInvalidCoordinatesFailOpen() {
        for initial: CGPoint? in [nil, CGPoint(x: CGFloat.nan, y: 44), CGPoint(x: 100, y: CGFloat.infinity)] {
            var moved = false
            let pointer = PointerAnchor(read: { initial }, place: { _ in moved = true }, pressed: { false })
            pointer.prepare(enabled: true)
            pointer.hold()
            #expect(!pointer.holding)
            pointer.correct()
            pointer.finish()
            #expect(!moved)
        }
    }

    @Test func oldPreferencesPreservedWithHoldEnabled() throws {
        var p = Preferences()
        p.enabled = true
        p.wheelRadius = 0.086
        p.profiles[0].name = "My gestures"
        let encoded = try JSONEncoder().encode(p)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("keepPointerStill"))
        var decoded = try JSONDecoder().decode(Preferences.self, from: encoded)
        #expect(decoded == p)
        #expect(decoded.keepPointerStill)
        decoded.keepPointerStill = false
        let again = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(decoded))
        #expect(!again.keepPointerStill)
        decoded.keepPointerStill = true
        #expect(decoded == p)
    }
}
