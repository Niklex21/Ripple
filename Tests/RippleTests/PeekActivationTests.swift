import AppKit
import RippleCore
import Testing
@testable import Ripple

@MainActor
struct PeekActivationTests {
    @Test func browserSwitchWaitsForFocusAndRetriesOnce() async {
        var front: pid_t = 1
        var attempts: [Bool] = []
        let switched = await PeekActivation.run(
            origin: 1, destination: 2, front: { front }, focused: { true },
            request: { retry in
                attempts.append(retry)
                if retry { front = 2 }
            })
        #expect(switched)
        #expect(attempts == [false, true])
    }

    @Test func successfulSwitchDoesNotRaiseTwice() async {
        var front: pid_t = 1
        var requests = 0
        let switched = await PeekActivation.run(
            origin: 1, destination: 2, front: { front }, focused: { true },
            request: { _ in
                requests += 1
                front = 2
            })
        #expect(switched)
        #expect(requests == 1)
    }

    @Test func wrongWindowInSameAppIsNotSuccess() async {
        var requests = 0
        let switched = await PeekActivation.run(
            origin: 1, destination: 1, front: { 1 }, focused: { false },
            request: { _ in requests += 1 })
        #expect(!switched)
        #expect(requests == 2)
    }

    @Test func userSwitchingAppsStopsRetry() async {
        var front: pid_t = 1
        var requests = 0
        let switched = await PeekActivation.run(
            origin: 1, destination: 2, front: { front }, focused: { true },
            request: { _ in
                requests += 1
                front = 3
            })
        #expect(!switched)
        #expect(requests == 1)
    }

    @Test func staleClickCannotChangeFocus() async {
        let switched = await PeekActivation.run(
            origin: 1, destination: 2, front: { 3 }, focused: { true },
            request: { _ in Issue.record("Stale click attempted activation") })
        #expect(!switched)
    }

    @Test func staggeredLiftPreservesOneCommittedClick() throws {
        for button: CGEventType in [.leftMouseDown, .rightMouseDown] {
            let cursor = PointerTests.Cursor()
            var commands: [GestureEvent] = []
            cursor.gate.onPeekClick = {
                commands += cursor.engine.clickPeek()
                return true
            }
            let pair = [Contact(1, 0.80, 0.9), Contact(2, 0.93, 0.92)]
            let context = GestureContext(profile: Preferences().resolved(for: "com.ardia.browser"))
            cursor.feed(pair, 0, context)
            cursor.feed(pair, 0.4, context)
            let click = try #require(CGEvent(source: nil))
            #expect(!cursor.gate.accept(button, click))
            cursor.feed([pair[1]], 0.41, context)
            #expect(cursor.gate.active == nil)
            #expect(!cursor.gate.accept(button == .leftMouseDown ? .leftMouseUp : .rightMouseUp, click))
            cursor.feed([], 0.45, context)
            #expect(commands == [.switchWindow])
        }
    }
}
