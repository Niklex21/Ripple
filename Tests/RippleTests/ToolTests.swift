import AppKit
import Testing
import RippleCore
@testable import Ripple

@MainActor
struct ToolTests {
    /// This is a generated test card. None of these tests use ScreenCaptureKit,
    /// read another application's text, or touch the general pasteboard.
    private func card() throws -> CGImage {
        let width = 840, height = 180
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
        let graphics = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        ("Ripple Studio" as NSString).draw(
            at: NSPoint(x: 70, y: 55),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 62, weight: .semibold), .foregroundColor: NSColor.black,
            ])
        NSGraphicsContext.restoreGraphicsState()
        return try #require(bitmap.cgImage)
    }

    @Test func localTextRecognition() async throws {
        let image = try card()
        let text = try await Pixels.text(in: image)
        #expect(text.lowercased().contains("ripple studio"))
    }

    @Test func draftKeepsNoteAndFullImage() throws {
        let note = "Improve the spacing around the icon. 🎨\nKeep this as a draft."
        let image = try card()
        let wrapper = try DocumentWindows.draft(note, image: image, scale: 2)
        let plain = try #require(NSAttributedString(rtfdFileWrapper: wrapper, documentAttributes: nil))
        #expect(plain.string.contains(note))
        let attachment = try #require(
            plain.attribute(.attachment, at: plain.length - 1, effectiveRange: nil) as? NSTextAttachment)
        let bytes = try #require(attachment.fileWrapper?.regularFileContents)
        let result = try #require(NSBitmapImageRep(data: bytes))
        #expect(result.pixelsWide == image.width)
        #expect(result.pixelsHigh == image.height)
        #expect(wrapper.fileWrappers?.count == 2)
    }

    @Test func lateReadKeepsNewClipboardContents() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let before = board.changeCount
        #expect(TextReadout.copy("first", to: board, ifUnchanged: before))
        let generation = board.changeCount
        #expect(TextReadout.copy("newer", to: board))
        #expect(!TextReadout.copy("stale", to: board, ifUnchanged: generation))
        #expect(board.string(forType: .string) == "newer")
        #expect(TextReadout.copy("confirmed", to: board))
        #expect(board.string(forType: .string) == "confirmed")
    }

    @Test func pointerFramesClampAndReverse() throws {
        let state = FrameState()
        state.physical = true
        let dimensions = CGSize(width: 600, height: 250)
        state.pointer(CGPoint(x: 435, y: 180), CGPoint(x: 100, y: -1), in: dimensions, end: false)
        #expect(!state.selection.ready)
        #expect(!state.physical)
        state.pointer(CGPoint(x: 435, y: 180), CGPoint(x: 100, y: -1), in: dimensions, end: true)
        #expect(state.selection.ready)
        let rect = try #require(state.selection.rect?.scaled(to: dimensions))
        #expect(abs(rect.width - 335) < 0.01)
        #expect(abs(rect.height - 180) < 0.01)
        #expect(rect.origin == CGPoint(x: 100, y: 0))
        state.pointer(.zero, .zero, in: dimensions, end: true)
        #expect(!state.selection.ready)
    }

    @Test func practiceDemoCancelsOnNavigation() async throws {
        let model = Model()
        model.play(.wheel)
        #expect(model.live.simulated)
        try await Task.sleep(for: .milliseconds(100))
        model.page = .feature(.capture)
        #expect(!model.live.simulated)
        #expect(model.live.contacts.isEmpty)
        model.play(.capture)
        model.editID = Preset.browser.id
        try await Task.sleep(for: .milliseconds(100))
        #expect(!model.live.simulated)
        #expect(model.live.contacts.isEmpty)
        #expect(model.live.frame == nil)
        #expect(model.live.feature == nil)
        #expect(!model.prefs.enabled)
    }
}
