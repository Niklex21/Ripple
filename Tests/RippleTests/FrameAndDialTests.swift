import AppKit
import Testing
import RippleCore
@testable import Ripple

@MainActor
struct FrameAndDialTests {
    @Test func onlyExplicitFrameActionsSave() throws {
        let frame = FrameState()
        #expect(frame.options == [.copy, .text, .pin, .draft])
        #expect(frame.key(1, command: true) == nil)
        frame.stillInstalled = true
        #expect(frame.key(1, command: true) == .still)
        #expect(frame.key(1, command: false) == nil)
        #expect(frame.key(124, command: false) == .pin)
        #expect(frame.options == [.copy, .text, .pin, .draft, .still])
        frame.saveToStill = true
        #expect(frame.key(124, command: false) == .still)
        #expect(frame.key(35, command: false) == .pin)
        #expect(frame.options == [.copy, .text, .still, .draft, .pin])
        for option in [FrameChoice.copy, .draft, .text] {
            #expect(option.resolved(saveToStill: true) == option)
        }
        frame.selection.mouseSelection(Point(0.1, 0.1), Point(0.7, 0.8), ended: true)
        _ = frame.selection.update([Contact(1, 0.5, 0.5)])
        _ = frame.selection.update([Contact(1, 0.8, 0.5)])
        #expect(frame.highlighted == .still)
        #expect(frame.selection.update([])?.resolved(saveToStill: true) == .still)
        #expect(frame.selection.update([]) == nil)
        var prefs = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(Preferences()))
        #expect(!prefs.frameToStill)
        prefs.frameToStill = true
        let roundTrip = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        #expect(roundTrip.frameToStill)
    }

    @Test func onlyCropPixelsLeaveFrameAndTemporaryFileCleansUp() throws {
        let ctx = try #require(
            CGContext(
                data: nil, width: 512, height: 256, bitsPerComponent: 8, bytesPerRow: 2048,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let crop = try #require(ctx.makeImage()?.cropping(to: CGRect(x: 21, y: 44, width: 113, height: 77)))
        let url = try StillBridge.stage(crop)
        defer { StillBridge.remove(url) }
        let rep = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
        #expect(rep.pixelsWide == 113 && rep.pixelsHigh == 77)
        let directory = url.deletingLastPathComponent()
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)
        StillBridge.remove(url)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(StillBridge.shelfURL.absoluteString == "still://shelf")
    }

    @Test func levelsAndRelativeDialsUseDifferentUnits() {
        let level = DialReading(action: .volume, level: 0.68)
        #expect(level.value == "68%")
        #expect(abs(level.heading - 318.6) < 0.01)
        let relative = DialReading(action: .zoom, steps: -3, rotation: -.pi / 2)
        #expect(relative.value == "-3" && relative.heading == 180)
        #expect(DialReading(action: .seek, steps: 30, rotation: 2 * .pi).value == "+0:30")
        #expect(DialReading(action: .brightness, level: 0).value == "0%")
        #expect(DialReading(action: .keyboard, level: 1).value == "100%")
    }
}
