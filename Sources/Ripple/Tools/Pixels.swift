import AppKit
import ScreenCaptureKit
import SwiftUI
import RippleCore
import Vision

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

    static func previous(_ pid: pid_t, windowID: CGWindowID?, maxWidth: CGFloat, maxHeight: CGFloat) async throws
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
        let scale = min(CGFloat(filter.pointPixelScale), maxWidth / target.frame.width, maxHeight / target.frame.height)
        config.width = max(1, Int(target.frame.width * scale))
        config.height = max(1, Int(target.frame.height * scale))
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
}

struct PeekSurface: View {
    let state: PeekState
    var body: some View {
        VStack(spacing: 12) {
            if let cg = state.image {
                Image(decorative: cg, scale: 2, orientation: .up).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 17))
                    .overlay(RoundedRectangle(cornerRadius: 17).stroke(.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: .black.opacity(0.4), radius: 20, y: 9)
            } else {
                VStack(spacing: 12) {
                    if let icon = state.icon { Image(nsImage: icon).resizable().frame(width: 76, height: 76) }
                    Text(state.message).foregroundStyle(Color.detail)
                }.padding(25).background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
                    .shadow(color: .black.opacity(0.17), radius: 18, y: 6)
            }
            HStack(spacing: 12) {
                Text(state.name).font(.system(size: 14, weight: .semibold))
                Text(state.hint).foregroundStyle(Color.detail)
            }.foregroundStyle(Color.ink).padding(.vertical, 10).padding(.horizontal, 16)
                .background(Color.panel, in: Capsule()).shadow(color: .black.opacity(0.2), radius: 8, y: 4)
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).opacity(state.opacity)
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
        state.hint = settings.peekOnClick ? "Lift to return  ·  Click to switch" : "Lift to return"
        let allowed = CGPreflightScreenCaptureAccess()
        state.message = allowed ? "Loading preview…" : "Allow Screen Recording for a window preview"
        let rect = screen.visibleFrame.insetBy(
            dx: screen.visibleFrame.width * 0.08, dy: screen.visibleFrame.height * 0.05)
        let p = FloatingPanel(frame: rect)
        p.host(PeekSurface(state: state))
        p.show()
        panel = p
        guard allowed else { return }
        request = Task {
            do {
                let picture = try await Pixels.previous(
                    app.processIdentifier, windowID: destination.reference?.id, maxWidth: rect.width * 2,
                    maxHeight: rect.height * 2)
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
