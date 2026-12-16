import AppKit
import ScreenCaptureKit
import SwiftUI
import RippleCore
import Vision

/// Keep capture at native resolution. Fit once inside the chosen screen
/// fraction, with the caption using only the space left below the image.
struct PeekLayout {
    static let footer: CGFloat = 58
    let panel: CGSize
    let scale: CGFloat
    var fraction: CGFloat = Preferences.defaultPeekSize

    static func pixels(for points: CGSize, sourceScale: CGFloat) -> CGSize {
        guard points.width > 0, points.height > 0 else { return .zero }
        let ratio = max(1, sourceScale)
        return CGSize(width: (points.width * ratio).rounded(), height: (points.height * ratio).rounded())
    }

    func frame(for image: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, scale > 0, panel.width > 0, panel.height > 0 else { return .zero }
        let width = panel.width * scale, height = panel.height * scale
        let factor = min(1, floor(width * fraction) / image.width, floor(height * fraction) / image.height)
        let w = max(1, (image.width * factor).rounded()), h = max(1, (image.height * factor).rounded())
        return CGRect(
            x: floor((width - w) / 2) / scale, y: floor((height - h) / 2) / scale,
            width: w / scale, height: h / scale)
    }
}

@MainActor
enum Pixels {
    enum PixelError: LocalizedError {
        case noScreen, noWindow, unavailable
        var errorDescription: String? {
            switch self {
            case .noScreen: "The selected display is no longer connected."
            case .noWindow: "No previous window available."
            case .unavailable: "Allow Screen Recording in Preferences."
            }
        }
    }

    static func screen(_ screen: NSScreen) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw PixelError.unavailable }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            throw PixelError.noScreen
        }
        let own = content.windows.filter { $0.owningApplication?.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingWindows: own)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.width = Int(screen.frame.width * screen.backingScaleFactor)
        config.height = Int(screen.frame.height * screen.backingScaleFactor)
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    static func previous(_ pid: pid_t, windowID: CGWindowID?) async throws
        -> CGImage
    {
        guard CGPreflightScreenCaptureAccess() else { throw PixelError.unavailable }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let options = content.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 100
                && $0.frame.height > 80
        }
        guard let target = options.first(where: { windowID == nil || $0.windowID == windowID }) else {
            throw PixelError.noWindow
        }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        let size = filter.contentRect.isEmpty ? target.frame.size : filter.contentRect.size
        let pixels = PeekLayout.pixels(for: size, sourceScale: CGFloat(filter.pointPixelScale))
        guard pixels.width > 0, pixels.height > 0 else { throw PixelError.noWindow }
        config.captureResolution = .best
        config.scalesToFit = false
        config.preservesAspectRatio = true
        config.width = Int(pixels.width)
        config.height = Int(pixels.height)
        try Task.checkCancellation()
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    nonisolated static func text(in image: CGImage) async throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

@MainActor @Observable
final class PeekState {
    var name = ""
    var icon: NSImage?
    var image: CGImage?
    var hint = ""
    var message = ""
    var opacity: Double = 1
    var fraction = Preferences.defaultPeekSize
}

struct PeekSurface: View {
    let state: PeekState
    @Environment(\.displayScale) private var scale
    var body: some View {
        GeometryReader { proxy in
            if let cg = state.image {
                let layout = PeekLayout(panel: proxy.size, scale: scale, fraction: state.fraction)
                let rect = layout.frame(for: CGSize(width: cg.width, height: cg.height))
                let native = rect.width * scale == CGFloat(cg.width) && rect.height * scale == CGFloat(cg.height)
                let image = Image(decorative: cg, scale: scale, orientation: .up)
                Group {
                    if native { image.interpolation(.none) } else { image.resizable().interpolation(.high) }
                }
                .frame(width: rect.width, height: rect.height)
                .shadow(color: .black.opacity(0.4), radius: 20, y: 9)
                .position(x: rect.midX, y: rect.midY)
                if proxy.size.height - rect.maxY >= PeekLayout.footer {
                    caption.position(x: proxy.size.width / 2, y: rect.maxY + PeekLayout.footer / 2)
                }
            } else {
                VStack(spacing: 12) {
                    VStack(spacing: 12) {
                        if let icon = state.icon { Image(nsImage: icon).resizable().frame(width: 76, height: 76) }
                        Text(state.message).foregroundStyle(Color.detail)
                    }.padding(25).background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
                        .shadow(color: .black.opacity(0.17), radius: 18, y: 6)
                    caption
                }.frame(width: proxy.size.width, height: proxy.size.height)
            }
        }.ignoresSafeArea().opacity(state.opacity)
    }

    private var caption: some View {
        HStack(spacing: 12) {
            Text(state.name).font(.system(size: 14, weight: .semibold))
            Text(state.hint).foregroundStyle(Color.detail)
        }.lineLimit(1).foregroundStyle(Color.ink).padding(.vertical, 10).padding(.horizontal, 16)
            .background(Color.panel, in: Capsule()).shadow(color: .black.opacity(0.2), radius: 8, y: 4)
    }
}

@MainActor
final class Peek {
    private var request: Task<Void, Never>?
    private var panel: FloatingPanel?
    private(set) var target: PeekTarget?
    func show(_ destination: PeekTarget, settings: Preferences) {
        let app = destination.app
        close()
        guard let screen = NSScreen.atPointer else { return }
        target = destination
        let state = PeekState()
        state.name = app.localizedName ?? "Last app"
        state.icon = app.icon
        state.opacity = settings.peekOpacity
        state.fraction = settings.peekSize
        state.hint = settings.peekOnClick ? "Lift to return  ·  Click to switch" : "Lift to return"
        let allowed = CGPreflightScreenCaptureAccess()
        state.message = allowed ? "Loading preview…" : "Allow Screen Recording for a window preview"
        let rect = screen.frame
        let p = FloatingPanel(frame: rect)
        p.host(PeekSurface(state: state))
        p.show()
        panel = p
        guard allowed else { return }
        request = Task {
            do {
                let picture = try await Pixels.previous(
                    app.processIdentifier, windowID: destination.reference?.id)
                try Task.checkCancellation()
                state.image = picture
            } catch {
                if !Task.isCancelled { state.message = "Window preview unavailable" }
            }
        }
    }
    func close() {
        request?.cancel()
        request = nil
        target = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
