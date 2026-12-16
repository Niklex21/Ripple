import AppKit
import SwiftUI
import RippleCore

/// Offline visual regression runner. No event tap, system actions, trackpad
/// monitoring, activation, screen capture or preferences are used here.
@MainActor
enum Verification {
    static func render() throws {
        let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = Model()
        model.touchMessage = "MacBook trackpad"
        model.touchConnected = true
        model.loginStatus = .enabled
        model.live.levels = [.brightness: 0.73, .volume: 0.56, .keyboard: 0.22]
        let all = CommandLine.arguments.contains("--all")
        let small = CommandLine.arguments.contains("--small")
        let width: CGFloat = small ? 990 : 1110
        let height: CGFloat = small ? 684 : 754
        let dark = CommandLine.arguments.contains("--dark")
        let style: NSAppearance.Name = dark ? .darkAqua : .aqua
        NSApp.appearance = NSAppearance(named: style)
        var pages: [Page] = [
            .live, .feature(.wheel), .feature(.edges), .feature(.thumb), .feature(.ink), .preferences, .profiles,
        ]
        if all { pages = [.live] + Feature.allCases.map { Page.feature($0) } + [.preferences, .profiles] }
        for page in pages {
            model.page = page
            let name = page.title.lowercased().replacingOccurrences(of: " ", with: "-")
            try snapshot(
                RippleRoot(model: model), size: CGSize(width: width, height: height),
                to: destination.appendingPathComponent(name + ".png"))
        }
        model.page = .live
        model.live.contacts = [Contact(1, 0.08, 0.92, 0.64), Contact(2, 0.21, 0.91), Contact(3, 0.68, 0.35, 0.22)]
        model.live.feature = .thumb
        model.live.currentProfile = Profile(.browser)
        model.live.title = "Next tab"
        model.live.detail = "Thumb controls"
        try snapshot(
            RippleRoot(model: model), size: CGSize(width: width, height: height),
            to: destination.appendingPathComponent("touches.png"))
        model.live.reset()
        model.live.contacts = [Contact(1, 0.974, 0.28, 0.38)]
        model.live.show(.begin(.edges), profile: model.controls)
        model.live.edge = .right
        model.live.show(.adjust(.volume, 6), profile: model.controls)
        try snapshot(
            RippleRoot(model: model), size: CGSize(width: width, height: height),
            to: destination.appendingPathComponent("adjusting.png"))
        model.live.reset()
        model.live.contacts = [Contact(1, 0.715, 0.027, 0.31)]
        model.live.show(.begin(.edges), profile: model.controls)
        model.live.edge = .top
        model.live.show(.adjust(.seek, 35), profile: model.controls)
        try snapshot(
            RippleRoot(model: model), size: CGSize(width: width, height: height),
            to: destination.appendingPathComponent("scrubbing.png"))
        model.live.reset()
        try snapshot(
            WheelView(profile: Profile(.browser), selected: 1, diameter: 340, overlay: true).frame(
                maxWidth: .infinity, maxHeight: .infinity
            ).background(Color.cloud),
            size: CGSize(width: 420, height: 420), to: destination.appendingPathComponent("overlay.png"))
        if all {
            try verifyTools(model, at: destination, size: CGSize(width: width, height: height))
        }
        let symbols = Set(
            Feature.allCases.map(\.icon) + Action.allCases.map(\.icon) + Adjustment.allCases.map(\.icon) + [
                Page.live.icon, Page.preferences.icon, Page.profiles.icon,
            ])
        for icon in symbols.sorted() where NSImage(systemSymbolName: icon, accessibilityDescription: nil) == nil {
            throw Failure.state("Missing symbol: \(icon)")
        }
        print("Rendered", pages.count + (all ? 17 : 4), "views")
    }

    static func snapshot<V: View>(_ view: V, size: CGSize, to file: URL) throws {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.setContentSize(size)
        try cache(host, to: file)
        window.close()
    }

    static func cache(_ host: NSView, to file: URL) throws {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.055))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: file)
    }

    enum Failure: Error { case state(String) }

    static func verifyTools(_ model: Model, at folder: URL, size: CGSize) throws {
        func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".png") }
        model.live.title = "Ready"
        model.live.detail = "Touch the trackpad to begin"
        let appWindow = AppDelegate.makeWindow(model)
        defer { appWindow.close() }
        appWindow.setContentSize(size)
        guard let view = appWindow.contentView else { throw Failure.state("Missing main view") }
        try cache(view, to: url("native-window"))
        guard !appWindow.isVisible, !NSApp.isActive else { throw Failure.state("Verification must stay offscreen") }
        model.page = .feature(.wheel)
        model.editID = Preset.browser.id
        model.slot = 2
        try cache(view, to: url("browser"))
        try snapshot(
            PermissionSheet(model: model).background(Color.paper), size: CGSize(width: 430, height: 352),
            to: url("permission"))
        guard let bitmap = NSBitmapImageRep(data: try Data(contentsOf: url("browser"))), let cg = bitmap.cgImage else {
            throw Failure.state("Couldn’t create test image")
        }
        let frame = FrameState()
        frame.stillInstalled = true
        frame.pointer(CGPoint(x: 258, y: 104), CGPoint(x: 672, y: 528), in: size, end: true)
        try snapshot(FrameSurface(picture: cg, state: frame), size: size, to: url("framing"))
        guard let crop = frame.selection.rect?.scaled(to: CGSize(width: cg.width, height: cg.height)),
            let selection = cg.cropping(to: crop)
        else { throw Failure.state("Missing frame crop") }
        try snapshot(DraftSurface(image: selection, scale: 2), size: CGSize(width: 500, height: 530), to: url("draft"))
        let peek = PeekState()
        peek.image = cg
        peek.name = "Example window"
        peek.hint = "Lift to return  ·  Click to switch"
        try snapshot(PeekSurface(state: peek).background(Color.cloud), size: size, to: url("peek-overlay"))
        let feedback = FeedbackState()
        let dial = DialState()
        dial.reading = DialReading(action: .volume, level: 0.68)
        try snapshot(
            DialSurface(state: dial).background(Color.cloud), size: CGSize(width: 266, height: 266),
            to: url("dial-level"))
        dial.reading = DialReading(action: .zoom, steps: -3, rotation: -0.8)
        try snapshot(
            DialSurface(state: dial).background(Color.cloud), size: CGSize(width: 266, height: 266),
            to: url("dial-relative"))
        feedback.icon = "speaker.wave.2.fill"
        feedback.label = "Volume  67%"
        feedback.level = 0.67
        try snapshot(
            FeedbackSurface(state: feedback).background(Color.cloud), size: CGSize(width: 412, height: 110),
            to: url("feedback"))
        feedback.icon = "goforward"
        feedback.label = "Spotify  ·  1:32 / 3:41"
        feedback.color = .aqua
        feedback.level = 92.0 / 221
        try snapshot(
            FeedbackSurface(state: feedback).background(Color.cloud), size: CGSize(width: 412, height: 110),
            to: url("playback-feedback"))
        feedback.label = "Finder"
        feedback.thumb = Profile(.finder).thumb.map(\.title)
        feedback.pressed = 2
        try snapshot(
            FeedbackSurface(state: feedback).background(Color.cloud), size: CGSize(width: 412, height: 110),
            to: url("thumb-feedback"))
        let menu = MenuState()
        menu.profile = Profile(.selection)
        menu.highlighted = 3
        menu.clickable = true
        menu.preview = true
        try snapshot(
            MenuSurface(state: menu).background(Color.cloud), size: CGSize(width: 400, height: 442),
            to: url("click-menu"))
        try verifyInk(size, to: url("drawing"))
    }

    private static func verifyInk(_ size: CGSize, to file: URL) throws {
        let rect = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let pen = Pen(Preferences())
        let canvas = InkCanvas(frame: rect, pen: pen)
        window.contentView = canvas
        // Direct calls into an offscreen NSView, without putting anything on an event queue.
        func stroke(_ path: [CGPoint]) throws {
            for (i, p) in path.enumerated() {
                let type: NSEvent.EventType =
                    i == 0 ? .leftMouseDown : (i == path.count - 1 ? .leftMouseUp : .leftMouseDragged)
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: p, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: i, clickCount: 1, pressure: 0)
                else { throw Failure.state("No test stroke") }
                canvas.contact = Double(i) / Double(path.count)
                switch type {
                case .leftMouseDown: canvas.mouseDown(with: event)
                case .leftMouseDragged: canvas.mouseDragged(with: event)
                default: canvas.mouseUp(with: event)
                }
            }
        }
        let x = rect.midX, y = rect.midY
        let curve = [CGPoint](
            (0...90).map { i in
                let a = Double(i) * 0.075
                return CGPoint(x: x + 138 * cos(a), y: y + 72 * sin(a) + Double(i) * 0.14)
            })
        try stroke(curve)
        guard let first = canvas.lines.first?.points.first, let last = canvas.lines.first?.points.last,
            first.width < last.width
        else { throw Failure.state("No pressure change") }
        pen.color = .violet
        try stroke([CGPoint(x: x + 264, y: y + 130), CGPoint(x: x + 166, y: y + 46)])
        try stroke([CGPoint(x: x + 210, y: y + 51), CGPoint(x: x + 166, y: y + 46), CGPoint(x: x + 176, y: y + 93)])
        try cache(canvas, to: file)
        guard canvas.lines.count == 3 else { throw Failure.state("Stroke completion") }
        canvas.undo()
        guard canvas.lines.count == 2 else { throw Failure.state("Undo") }
        canvas.clear()
        guard canvas.lines.isEmpty else { throw Failure.state("Clear") }
        let toolbar = canvas.subviews.first
        pen.atTop = true
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.07))
        guard let toolbar, toolbar.frame.minY > rect.midY, rect.contains(toolbar.frame) else {
            throw Failure.state("Toolbar placement")
        }
        pen.fade = 0.02
        try stroke(curve)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.81))
        guard canvas.lines.isEmpty else { throw Failure.state("Fade") }
        print("Ink pressure, undo, clear, toolbar placement and fade passed.")
    }
}

#if DEBUG
    #Preview("Live") { RippleRoot(model: Model()).frame(width: 1110, height: 754) }
    #Preview("Menu") {
        let model = Model()
        model.page = .feature(.wheel)
        return RippleRoot(model: model).frame(width: 1110, height: 754)
    }
#endif
