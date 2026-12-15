import Foundation
import Testing
@testable import Ripple

struct PeekLayoutTests {
    @Test func smallWindowsKeepNativePixelSize() {
        let layout = PeekLayout(panel: CGSize(width: 1512, height: 930), scale: 2)
        let window = CGSize(width: 701, height: 491)
        let pixels = layout.pixels(for: window, sourceScale: 2)
        #expect(pixels == CGSize(width: 1402, height: 982))
        #expect(layout.frame(for: pixels).size == window)
    }

    @Test func neverMagnifiesLowResolutionWindows() {
        let layout = PeekLayout(panel: CGSize(width: 1440, height: 900), scale: 2)
        let window = CGSize(width: 501, height: 435)
        let pixels = layout.pixels(for: window, sourceScale: 1)
        #expect(pixels == window)
        #expect(layout.frame(for: pixels).width == 250.5)
    }

    @Test func captionAndRoundingDoNotTriggerSecondResize() {
        for scale: CGFloat in [1, 2] {
            let panel = CGSize(width: 1441, height: 931)
            let layout = PeekLayout(panel: panel, scale: scale)
            for window in [
                CGSize(width: 3024, height: 1964), CGSize(width: 540, height: 2103),
                CGSize(width: 1376.5, height: 511.5), CGSize(width: 670, height: 390),
            ] {
                let pixels = layout.pixels(for: window, sourceScale: 2)
                let rect = layout.frame(for: pixels)
                #expect(rect.width * scale == pixels.width)
                #expect(rect.height * scale == pixels.height)
                #expect(rect.minY >= PeekLayout.inset && rect.minX >= PeekLayout.inset)
                #expect(rect.maxY + PeekLayout.footer <= panel.height - PeekLayout.inset)
                #expect(rect.minX * scale == (rect.minX * scale).rounded())
                #expect(rect.minY * scale == (rect.minY * scale).rounded())
            }
        }
    }
}
