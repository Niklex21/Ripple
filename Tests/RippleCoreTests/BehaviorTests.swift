import CoreGraphics
import Foundation
import XCTest
@testable import RippleCore

final class BehaviorTests: XCTestCase {
    func testProfilePriorityAndGlobalRestrictions() throws {
        var prefs = Preferences()
        XCTAssertEqual(prefs.resolved(for: "com.apple.Safari").id, "browser")
        XCTAssertEqual(prefs.resolved(for: "com.microsoft.VSCode").id, "editor")
        XCTAssertEqual(prefs.resolved(for: "com.apple.finder").id, "finder")
        XCTAssertEqual(prefs.resolved(for: "misc").id, "standard")
        prefs.profiles[0].dial = .zoom
        prefs.profiles[0].edges[.right] = .scroll
        XCTAssertEqual(prefs.resolved(for: "com.google.Chrome").dial, .zoom)
        XCTAssertEqual(prefs.resolved(for: "com.google.Chrome").edges[.right], .scroll)
        prefs.followProfiles = false
        XCTAssertEqual(prefs.resolved(for: "com.google.Chrome").dial, .volume)
        var chrome = Profile(.browser, id: "com.google.Chrome", name: "Chrome")
        chrome.dial = .brush
        chrome.disabled = [.middle]
        chrome.thumb[1] = Command(.frame)
        chrome.commands[6] = Command(.shortcut, shortcut: Shortcut(key: 49, flags: 131072, label: "⇧ Space"))
        prefs.profiles.append(chrome)
        prefs.defaultOff = [.talk]
        let p = prefs.resolved(for: "com.google.Chrome")
        XCTAssertEqual(p.dial, .brush)
        XCTAssertEqual(p.thumb[1].action, .frame)
        XCTAssertEqual(p.disabled, [.middle, .talk])
        prefs.selectionWheel = true
        XCTAssertEqual(prefs.wheel(for: p, selectedText: true).id, "selection")
        XCTAssertEqual(prefs.wheel(for: p, selectedText: false).id, "com.google.Chrome")
        prefs.autoProfiles = false
        XCTAssertEqual(prefs.resolved(for: "com.google.Chrome").id, "standard")
        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(decoded, prefs)
    }

    func testMalformedPreferencesAreRepaired() {
        var p = Preferences()
        p.profiles[0].commands = []
        p.profiles[0].thumb = [Command(.frame)]
        p.profiles[0].edges.removeAll()
        p.profiles.append(p.profiles[0])
        p.profiles.remove(at: 2)
        p.holdDelay = -1
        p.wheelRadius = 12
        p.sensitivity = 0
        p.sanitize()
        XCTAssertEqual(p.profiles.count, Preset.allCases.count)
        XCTAssertEqual(Set(p.profiles.map(\.id)).count, p.profiles.count)
        XCTAssertTrue(p.profiles.allSatisfy { $0.commands.count == 8 && $0.thumb.count == 4 && $0.edges.count == 4 })
        XCTAssertEqual(p.holdDelay, 0.18)
        XCTAssertEqual(p.wheelRadius, 0.125)
        XCTAssertGreaterThan(p.sensitivity, 0)
    }

    func testPresetAndActionCoverage() {
        for p in Preset.allCases {
            XCTAssertEqual(p.actions.count, 8)
            XCTAssertEqual(Set(p.actions).count, 8)
        }
        XCTAssertEqual(Set(Action.groups.flatMap { $0.1 } + [.disabled]), Set(Action.allCases))
    }

    func testRetinaDisplayFlipAndOppositeDisplays() {
        let box = CGRect(x: -400, y: -900, width: 301, height: 520)
        let once = WindowGeometry.flipped(box, primaryHeight: 930)
        XCTAssertEqual(once.minY, 1310)
        XCTAssertEqual(WindowGeometry.flipped(once, primaryHeight: 930), box)
        let main = CGRect(x: 0, y: 40, width: 1511, height: 900)
        let left = CGRect(x: -1050, y: 100, width: 1050, height: 804)
        let far = CGRect(x: -2250, y: 190, width: 1200, height: 690)
        let above = CGRect(x: 0, y: 950, width: 1511, height: 850)
        let list = [main, far, left, above]
        XCTAssertEqual(WindowGeometry.neighbor(of: main, in: list, toward: .left), left)
        XCTAssertNil(WindowGeometry.neighbor(of: main, in: list, toward: .right))
        let moved = WindowGeometry.moved(CGRect(x: 0, y: 80, width: 1510, height: 700), from: main, to: left)
        XCTAssertTrue(left.contains(moved))
        for split in [0.2, 0.43, 0.5, 0.75] {
            let a = WindowGeometry.tile(on: main, side: .left, split: split)
            let b = WindowGeometry.tile(on: main, side: .right, split: split)
            XCTAssertEqual(a.maxX, b.minX)
            XCTAssertEqual(a.union(b), main)
        }
    }

    private final class Audio: LevelControl {
        var value: Double? = 0.82
        var changes: [Double] = []
        var writable = true
        var delayed = false
        func read() -> Double? { value }
        func write(_ v: Double) -> Bool {
            guard writable else { return false }
            changes.append(v)
            if !delayed { value = v }
            return true
        }
    }

    func testHushRestoresOriginalDeviceExactlyOnce() {
        let a = Audio(), b = Audio(), h = Hush()
        XCTAssertTrue(h.lower(a, scale: 0.2))
        XCTAssertEqual(a.value ?? -1, 0.164, accuracy: 1e-6)
        XCTAssertFalse(h.lower(b, scale: 0.4))
        XCTAssertTrue(h.restore())
        XCTAssertTrue(h.restore())
        XCTAssertEqual(a.value, 0.82)
        XCTAssertEqual(a.changes.count, 2)
        XCTAssertEqual(b.changes, [])
        XCTAssertFalse(h.isActive)
    }
    func testHushRestoresEvenIfTheAudioDeviceUpdatesAsynchronously() {
        for finishedBeforeLift in [false, true] {
            let a = Audio(), h = Hush()
            a.delayed = true
            XCTAssertTrue(h.lower(a, scale: 0.15))
            if finishedBeforeLift { a.value = a.changes[0] }
            XCTAssertTrue(h.restore())
            XCTAssertEqual(a.changes.count, 2)
            XCTAssertEqual(a.changes.last, 0.82)
        }
    }

    func testHushRespectsManualChangeAndReadOnlyOutput() {
        let a = Audio(), h = Hush()
        a.writable = false
        XCTAssertFalse(h.lower(a, scale: 0.4))
        XCTAssertFalse(h.isActive)
        a.writable = true
        XCTAssertTrue(h.lower(a, scale: 0.4))
        a.value = 0.57
        XCTAssertTrue(h.restore())
        XCTAssertEqual(a.value, 0.57)
        XCTAssertEqual(a.changes.count, 1)
        a.value = nil
        XCTAssertFalse(h.lower(a, scale: 0.4))
    }
    func testFrameCornersCropAndCardinalFlicks() {
        let x = Contact(4, 0.75, 0.25), y = Contact(1, 0.25, 0.5)
        for (destination, action) in [
            (Contact(1, 0.25, 0.50), FrameChoice.copy), (Contact(1, 0.50, 0.20), .text), (Contact(1, 0.8, 0.50), .pin),
            (Contact(1, 0.5, 0.8), .draft),
        ] {
            var selection = FrameSelection()
            XCTAssertNil(selection.update([x]))
            XCTAssertNil(selection.update([x, y]))
            XCTAssertEqual(
                selection.rect?.scaled(to: CGSize(width: 3024, height: 1964)),
                CGRect(x: 756, y: 491, width: 1512, height: 491))
            XCTAssertNil(selection.update([x]))
            XCTAssertNil(selection.update([Contact(4, 0.12, 0.92)]))
            XCTAssertNil(selection.update([]))
            XCTAssertTrue(selection.ready)
            XCTAssertNil(selection.update([Contact(1, 0.5, 0.5)]))
            XCTAssertNil(selection.update([destination]))
            XCTAssertEqual(selection.choice, action)
            XCTAssertEqual(selection.update([]), action)
            XCTAssertNil(selection.update([]))
        }
    }
    func testFrameCanBeRedrawnAndCancelled() {
        var selection = FrameSelection()
        selection.mouseSelection(Point(0.5, 0.65), Point(0.5, 0.32), ended: true)
        XCTAssertFalse(selection.ready)
        selection.mouseSelection(Point(0.89, 0.23), Point(0.32, 0.62), ended: true)
        XCTAssertTrue(selection.ready)
        let a = Contact(2, 0.7, 0.4), b = Contact(3, 0.8, 0.5), c = Contact(4, 0.63, 0.29)
        _ = selection.update([a])
        _ = selection.update([b])
        _ = selection.update([a, b, c])
        XCTAssertNil(selection.update([]))
        _ = selection.update([a, b])
        XCTAssertNil(selection.update([]))
        XCTAssertEqual(selection.rect, PadRect(a.point, b.point))
        XCTAssertNil(FrameChoice.from(Point(0.2, 0.32)))
    }
    func testFrameNeverCommitsAReplacedFingerOrPalm() {
        var state = FrameSelection()
        let a = Contact(1, 0.1, 0.1), b = Contact(2, 0.8, 0.85)
        _ = state.update([a, b])
        _ = state.update([a, b, Contact(3, 0.25, 0.5)])
        XCTAssertNil(state.update([]))
        XCTAssertFalse(state.ready)
        XCTAssertNil(state.rect)
        _ = state.update([a, b])
        _ = state.update([])
        _ = state.update([a])
        _ = state.update([Contact(1, 0.8, 0.1)])
        XCTAssertEqual(state.choice, .pin)
        _ = state.update([b])
        XCTAssertNil(state.update([]))
        _ = state.update([a])
        _ = state.update([Contact(1, 0.5, 0.1, palm: true)])
        XCTAssertNil(state.update([]))
    }

    func testFrameDemoProducesOCRChoice() {
        var state = FrameSelection()
        var results: [FrameChoice] = []
        for i in 0...120 {
            if let result = state.update(Demo.frames(for: .capture, fraction: Double(i) / 120, config: Preferences())) {
                results.append(result)
            }
        }
        XCTAssertEqual(results, [.text])
    }

    func testRepeatedStressAlwaysBalancesBeginAndEnd() {
        var seed: UInt64 = 0x77c56738fc0234ab
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        var ctx = GestureContext()
        ctx.overTitleBar = true
        ctx.dialModifier = true
        ctx.canTalk = true
        var engine = GestureEngine(), time = 0.0, balance: [Feature] = []
        var recognized = 0
        for _ in 0..<5000 {
            let n = 1 + Int(random() * 3)
            let steps = Int(random() * 19) + 3
            let x = random(), y = random()
            var pts = (0..<n).map { Contact($0, (x + Double($0) * 0.11).limited(0...1), y) }
            for i in 0...steps {
                if i == steps {
                    pts = []
                } else if i == steps - 1 && random() < 0.32 {
                    pts.removeLast()
                } else if i > 1 && random() < 0.35 {
                    let delta = Point(random() - 0.5, random() - 0.5) * 0.25
                    for j in pts.indices { pts[j].point = (pts[j].point + delta).clamped }
                }
                time += 0.04
                let events = engine.update(pts, at: time, context: ctx)
                for e in events {
                    switch e {
                    case .begin(let feature): XCTAssertTrue(balance.isEmpty); balance.append(feature); recognized += 1
                    case .end(let feature, _): XCTAssertEqual(balance.popLast(), feature)
                    case .adjust(let action, let value): XCTAssertTrue(abs(value) <= (action == .seek ? 240 : 50))
                    case .choose(let item): XCTAssertTrue((0..<8).contains(item)); XCTAssertEqual(balance.last, .wheel)
                    default: break
                    }
                }
            }
            XCTAssertFalse(engine.tracking)
            XCTAssertTrue(balance.isEmpty)
        }
        XCTAssertGreaterThan(recognized, 50)
    }
}
