import AppKit
import os
import Testing
import RippleCore
@testable import Ripple

/// Use the production motion filter with a fake WindowServer. No actual cursor
/// changes, event injection, global event taps or real gesture effects.
private final class CursorDriver: Sendable {
    struct State {
        var now: UInt64 = 1_000_000_000
        var connected = true
        var canDetach = true
        var canWarp = true
        var connections: [Bool] = []
        var position = CGPoint(x: -402.5, y: 337.5)
        var corrections = 0
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    var snapshot: State { state.withLock { $0 } }
    var driver: PointerMotion.Driver {
        .init(
            connect: { [self] flag in
                state.withLock {
                    $0.connections.append(flag)
                    guard flag || $0.canDetach else { return false }
                    $0.connected = flag
                    return true
                }
            },
            warp: { [self] point in
                state.withLock {
                    $0.corrections += 1
                    guard $0.canWarp else { return false }
                    $0.position = point
                    return true
                }
            })
    }
    func make() -> PointerMotion {
        PointerMotion(driver: driver, clock: { [self] in snapshot.now }, watchdog: false)
    }
    func advance(_ nanos: UInt64) { state.withLock { $0.now += nanos } }
    @MainActor func anchor(_ motion: PointerMotion) -> PointerAnchor {
        PointerAnchor(
            read: { [self] in snapshot.position }, place: { [self] p in _ = driver.warp(p) }, pressed: { false },
            motion: motion)
    }
}

@MainActor
struct PointerMotionTests {
    @Test func firstMotionOnAllFourEdgesWithStaleQuartzRead() throws {
        let event = try #require(
            CGEvent(
                mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 815, y: 555),
                mouseButton: .left))
        for edge in RippleCore.Edge.allCases {
            func location(_ distance: Double) -> Contact {
                switch edge {
                case .left: return Contact(1, 0.02, 0.5 - distance)
                case .right: return Contact(1, 0.98, 0.5 - distance)
                case .top: return Contact(1, 0.5 + distance, 0.02)
                case .bottom: return Contact(1, 0.5 + distance, 0.98)
                }
            }
            for allow in [true, false] {
                let d = CursorDriver()
                d.state.withLock { $0.canDetach = allow }
                let m = d.make(), tap = PointerMotionTap(m), a = d.anchor(m)
                let gate = EventGate(pointer: a)
                var core = GestureEngine()
                let p = d.snapshot.position
                let context = GestureContext()
                a.prepare(enabled: true, at: p)
                var report: PointerMotion.Result?
                var atAnchor = false
                a.onEdgeResult = { result, _, restored in
                    report = result; atAnchor = restored
                }
                _ = core.update([location(0)], at: 0, context: context)
                gate.update(core, practice: false)
                #expect(a.holding)
                #expect(gate.active == nil)
                #expect(d.snapshot.connections.isEmpty)
                // At this point Quartz still says the cursor is at p. A real
                // move has been delivered and must still trigger a correction.
                #expect(!tap.accept(.mouseMoved, event))
                #expect(d.snapshot.corrections == 1)
                for n in 1...24 {
                    d.advance(8_000_000)
                    d.state.withLock { $0.position.x += 100 }
                    _ = core.update([location(Double(n) * 0.01)], at: Double(n) / 120, context: context)
                    gate.update(core, practice: false)
                    #expect(!tap.accept(.mouseMoved, event))
                    #expect(d.snapshot.position == p)
                }
                #expect(core.activeEdge == edge)
                #expect(gate.active == .edges)
                #expect(d.snapshot.connected != allow)
                #expect(d.snapshot.connections == [false])
                _ = core.update([], at: 0.22, context: context)
                gate.update(core, practice: false)
                #expect(report?.detached == allow)
                #expect(report?.intercepted == true)
                #expect(atAnchor)
                #expect(d.snapshot.connected)
                #expect(d.snapshot.connections == (allow ? [false, true] : [false]))
                #expect(!m.holding)
                #expect(!a.holding)
                d.advance(40_000_000)
                #expect(tap.accept(.mouseMoved, event))
                #expect(gate.accept(.mouseMoved, event))
            }
        }
    }

    @Test func startPositionComesFromContactBeforeUIQueue() {
        let d = CursorDriver()
        let motion = d.make()
        let a = d.anchor(motion)
        let position = d.snapshot.position
        d.state.withLock { $0.position.y += 45 }
        a.prepare(enabled: true, at: position)
        a.hold(confirmed: false)
        #expect(d.snapshot.position == position)
        a.cancel()
        #expect(!motion.holding)
        #expect(d.snapshot.connections.isEmpty)
    }

    @Test func normalInwardMovementAndDisabledEdgeStayFree() {
        for disabled in [true, false] {
            let d = CursorDriver()
            let m = d.make(), a = d.anchor(m), gate = EventGate(pointer: a)
            var ctx = GestureContext(), core = GestureEngine()
            if disabled { ctx.profile.edges[.right] = .disabled }
            a.prepare(enabled: true)
            _ = core.update([Contact(1, 0.99, 0.4)], at: 0, context: ctx)
            gate.update(core, practice: false)
            #expect(m.holding != disabled)
            _ = core.update([Contact(1, 0.95, 0.4)], at: 0.012, context: ctx)
            gate.update(core, practice: false)
            #expect(!m.holding)
            _ = core.update([Contact(1, 0.95, 0.2)], at: 0.070, context: ctx)
            gate.update(core, practice: false)
            #expect(!m.holding)
            #expect(gate.active == nil)
            #expect(d.snapshot.corrections == 0)
            #expect(d.snapshot.connections.isEmpty)
        }
    }

    @Test func timeoutPauseAndStopReconnectExactlyOnce() throws {
        let event = try #require(CGEvent(source: nil))
        for scenario in 0..<6 {
            let d = CursorDriver(), m = d.make(), tap = PointerMotionTap(m)
            let a = d.anchor(m), gate = EventGate(pointer: a)
            a.prepare(enabled: true)
            a.hold()
            a.hold()
            #expect(!d.snapshot.connected)
            switch scenario {
            case 0: gate.stop()
            case 1: gate.release()
            case 2: _ = gate.accept(.tapDisabledByTimeout, event)
            case 3: _ = tap.accept(.tapDisabledByUserInput, event)
            case 4: _ = tap.accept(.tapDisabledByTimeout, event)
            default: a.cancel()
            }
            #expect(!m.holding)
            #expect(d.snapshot.connected)
            #expect(tap.accept(.mouseMoved, event))
            gate.stop()
            #expect(d.snapshot.connections == [false, true])
        }
    }

    @Test func fallbackSuppressesEvenIfQuartzRefusesBothCalls() throws {
        let d = CursorDriver()
        d.state.withLock {
            $0.canDetach = false; $0.canWarp = false
        }
        let m = d.make(), a = d.anchor(m), gate = EventGate(pointer: a)
        a.prepare(enabled: true)
        a.hold()
        let e = try #require(CGEvent(source: nil))
        #expect(!gate.accept(.mouseMoved, e))
        let r = m.end()
        #expect(r.warpFailed)
        #expect(!r.detached)
        #expect(d.snapshot.connected)
        a.cancel()
        #expect(gate.accept(.mouseMoved, e))
    }

    @Test func lateHardwareEventsAreSeparatedFromNewMovement() {
        let d = CursorDriver(), m = d.make()
        let start = d.snapshot.now
        m.hold(at: d.snapshot.position, confirmed: true)
        d.advance(200_000_000)
        let lift = d.snapshot.now
        m.end(drain: true)
        d.advance(1_000_000)
        #expect(!m.intercept(timestamp: start - 1))
        #expect(m.intercept(timestamp: lift - 100))
        #expect(!m.intercept(timestamp: lift + 1))
        #expect(!m.intercept(timestamp: lift - 500))
        #expect(d.snapshot.connected)
    }

    @Test func independentDeadlineProtectsDroppedLiftAndUnresponsiveUI() {
        let d = CursorDriver(), m = d.make()
        m.hold(at: d.snapshot.position, confirmed: true)
        d.advance(400_000_000)
        m.hold(at: d.snapshot.position, confirmed: true)
        d.advance(170_000_000)
        #expect(m.expireIfNecessary() != nil)
        #expect(!d.snapshot.connected)
        d.advance(450_000_000)
        #expect(m.expireIfNecessary() == nil)
        #expect(d.snapshot.connected)
        #expect(!m.holding)
        #expect(!m.intercept(timestamp: d.snapshot.now))
        #expect(m.end().expired)
        #expect(d.snapshot.connections == [false, true])
    }

    @Test func missingTouchUpCannotSnapBackAfterAnInterruption() throws {
        let d = CursorDriver(), m = d.make(), a = d.anchor(m), gate = EventGate(pointer: a)
        let move = try #require(CGEvent(source: nil))
        var cancelled = false
        gate.onTimeout = { cancelled = true }
        a.prepare(enabled: true)
        a.hold()
        gate.active = .edges
        d.advance(600_000_000)
        m.expireIfNecessary()
        #expect(a.interrupted)
        d.state.withLock { $0.position.x += 480 }
        let after = d.snapshot.position
        #expect(gate.accept(.mouseMoved, move))
        #expect(cancelled)
        #expect(gate.active == nil)
        a.finish()
        #expect(d.snapshot.position == after)
        #expect(d.snapshot.connected)
    }

    @Test func watchdogWorksWithoutAnyMoreCalls() async throws {
        let d = CursorDriver(), m = PointerMotion(driver: d.driver)
        m.hold(at: d.snapshot.position, confirmed: true)
        #expect(!d.snapshot.connected)
        try await Task.sleep(for: .milliseconds(780))
        #expect(d.snapshot.connected)
        #expect(!m.holding)
        #expect(m.end().expired)
    }

    @Test func overlappingMotionAndReleaseNeverLeaveThePointerDisconnected() async {
        let d = CursorDriver(), m = d.make()
        let p = d.snapshot.position
        // Compete on a real background queue like the HID thread, using
        // in-memory callbacks and a deterministic clock.
        await withTaskGroup(of: Void.self) { workers in
            workers.addTask {
                for i in 0..<500 {
                    m.hold(at: p, confirmed: false)
                    m.hold(at: p, confirmed: true)
                    d.advance(1_000_000)
                    m.end(drain: i % 2 == 0)
                }
            }
            workers.addTask {
                for _ in 0..<12000 { _ = m.intercept(timestamp: d.snapshot.now) }
            }
            workers.addTask {
                for _ in 0..<2000 { m.expireIfNecessary() }
            }
        }
        m.end()
        #expect(!m.holding)
        #expect(d.snapshot.connected)
        #expect(d.snapshot.connections == Array(repeating: [false, true], count: 500).flatMap { $0 })
        #expect(!m.intercept(timestamp: d.snapshot.now + 1))
    }

    @Test func staleWatchdogCannotReleaseAFreshGesture() {
        let d = CursorDriver(), m = d.make()
        m.hold(at: d.snapshot.position, confirmed: true)
        m.end()
        d.advance(100_000_000)
        m.hold(at: d.snapshot.position, confirmed: true)
        d.advance(500_000_000)
        #expect(m.expireIfNecessary(generation: 1) == nil)
        #expect(m.holding)
        #expect(!d.snapshot.connected)
        m.end()
        #expect(d.snapshot.connected)
        #expect(d.snapshot.connections == [false, true, false, true])
    }

    @Test func taggedMotionAndOrdinaryClicksPassThroughEarlyFilter() throws {
        let d = CursorDriver(), m = d.make(), tap = PointerMotionTap(m)
        m.hold(at: d.snapshot.position, confirmed: true)
        defer { m.end() }
        let event = try #require(CGEvent(source: nil))
        #expect(tap.accept(.leftMouseDown, event))
        #expect(tap.accept(.leftMouseUp, event))
        #expect(tap.accept(.scrollWheel, event))
        event.setIntegerValueField(.eventSourceUserData, value: InputSender.tag)
        #expect(tap.accept(.mouseMoved, event))
        #expect(d.snapshot.corrections == 1)
    }
}
