import Foundation
import Testing
@testable import Ripple

struct PeekLayoutTests {
    @Test func smallWindowsKeepNativePixelSize() {
        let layout = PeekLayout(panel: CGSize(width: 1512, height: 930), scale: 2)
        let window = CGSize(width: 701, height: 491)
        let pixels = PeekLayout.pixels(for: window, sourceScale: 2)
        #expect(pixels == CGSize(width: 1402, height: 982))
        #expect(layout.frame(for: pixels).size == window)
    }

    @Test func neverMagnifiesLowResolutionWindows() {
        let layout = PeekLayout(panel: CGSize(width: 1440, height: 900), scale: 2)
        let window = CGSize(width: 501, height: 435)
        let pixels = PeekLayout.pixels(for: window, sourceScale: 1)
        #expect(pixels == window)
        #expect(layout.frame(for: pixels).width == 250.5)
    }

    @Test func maximizedWindowsKeepEveryPixelAndNeverMakeRoomForACaption() {
        for scale: CGFloat in [1, 2] {
            let panel = CGSize(width: 1512, height: 982)
            let layout = PeekLayout(panel: panel, scale: scale)
            for height: CGFloat in [982, 950, 903, 511.5] {
                let pixels = PeekLayout.pixels(for: CGSize(width: 1512, height: height), sourceScale: scale)
                let rect = layout.frame(for: pixels)
                #expect(rect.width * scale == pixels.width)
                #expect(rect.height * scale == pixels.height)
                #expect(rect.minY >= 0 && rect.maxY <= panel.height)
                #expect(rect.minY * scale == (rect.minY * scale).rounded())
                if height == 982 { #expect(rect == CGRect(origin: .zero, size: panel)) }
            }
        }
    }

    @Test func oversizedExternalWindowFitsOnceAndRespectsPhysicalPixelGrid() {
        for scale: CGFloat in [1, 2] {
            let panel = CGSize(width: 1441, height: 931)
            let layout = PeekLayout(panel: panel, scale: scale)
            for source in [
                CGSize(width: 6048, height: 3928), CGSize(width: 1080, height: 4206), CGSize(width: 5001, height: 1731),
            ] {
                let rect = layout.frame(for: source)
                #expect(rect.width == panel.width || rect.height == panel.height)
                #expect(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= panel.width && rect.maxY <= panel.height)
                #expect(abs(rect.height - rect.width * source.height / source.width) < 2)
                for value in [rect.minX, rect.minY, rect.width, rect.height] {
                    #expect(value * scale == (value * scale).rounded())
                }
            }
        }
    }
}
