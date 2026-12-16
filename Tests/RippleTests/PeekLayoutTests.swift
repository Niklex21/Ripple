import Foundation
import RippleCore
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

    @Test func maximizedWindowsAreCenteredWithAScreenRelativeMargin() {
        for scale: CGFloat in [1, 2] {
            let panel = CGSize(width: 1512, height: 982)
            let layout = PeekLayout(panel: panel, scale: scale)
            for height: CGFloat in [982, 950, 903, 511.5] {
                let pixels = PeekLayout.pixels(for: CGSize(width: 1512, height: height), sourceScale: scale)
                let rect = layout.frame(for: pixels)
                #expect(abs(rect.width * scale - pixels.width * 0.8) <= 2)
                #expect(abs(rect.height * scale - pixels.height * 0.8) <= 2)
                #expect(abs(rect.midY - panel.height / 2) <= 0.5 / scale)
                #expect(abs(rect.midX - panel.width / 2) <= 0.5 / scale)
                #expect(rect.width <= panel.width * 0.8 && rect.height <= panel.height * 0.8)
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
                #expect(
                    rect.width * scale == floor(panel.width * scale * 0.8)
                        || rect.height * scale == floor(panel.height * scale * 0.8))
                #expect(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= panel.width && rect.maxY <= panel.height)
                #expect(abs(rect.height - rect.width * source.height / source.width) < 2)
                for value in [rect.minX, rect.minY, rect.width, rect.height] {
                    #expect(value * scale == (value * scale).rounded())
                }
            }
        }
    }

    @Test func sizeIsOptionalForExistingProfilesAndCanRestoreFullSize() throws {
        let old = try JSONEncoder().encode(Preferences())
        #expect(!String(decoding: old, as: UTF8.self).contains("peekSizeOverride"))
        var settings = try JSONDecoder().decode(Preferences.self, from: old)
        #expect(settings.peekSize == 0.8)
        settings.peekSize = 0.5
        #expect(settings.peekSize == 0.7)
        settings.peekSize = 1
        let saved = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(settings))
        let panel = CGSize(width: 1512, height: 982)
        let layout = PeekLayout(panel: panel, scale: 2, fraction: saved.peekSize)
        #expect(layout.frame(for: CGSize(width: 3024, height: 1964)) == CGRect(origin: .zero, size: panel))
    }
}
