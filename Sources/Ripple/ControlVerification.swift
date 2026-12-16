import SwiftUI
import AppKit
import RippleCore

extension Verification {
    /// Deliver local NSEvent objects directly to the hidden NSHostingView. No
    /// event is posted or sent to the window server. No coordinator is installed.
    static func verifyControls() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = Model()
        let window = AppDelegate.makeWindow(model)
        defer { window.close() }
        window.setContentSize(CGSize(width: 1110, height: 754))
        guard let view = window.contentView else { throw Failure.state("Missing root") }
        func settle() {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            view.layoutSubtreeIfNeeded()
        }
        var count = 0
        func press(_ x: CGFloat, _ y: CGFloat, in panel: NSWindow? = nil) throws {
            let window = panel ?? window
            guard let view = window.contentView else { throw Failure.state("Missing test view") }
            let point = CGPoint(x: x, y: view.bounds.height - y)
            let target = view.hitTest(view.superview?.convert(point, from: nil) ?? point)
            if let toggle = target as? NSSwitch {
                toggle.performClick(nil)
            } else if let button = target as? NSButton {
                button.performClick(nil)
            } else {
                for (step, kind) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
                    guard
                        let local = NSEvent.mouseEvent(
                            with: kind, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime + Double(step) * 0.001,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 2 * count + step,
                            clickCount: 1, pressure: step == 0 ? 1 : 0)
                    else {
                        throw Failure.state("Couldn't construct view input.")
                    }
                    if step == 0 { view.mouseDown(with: local) } else { view.mouseUp(with: local) }
                }
            }
            count += 1
            settle()
        }
        settle()
        guard !NSApp.isActive, !window.isVisible else { throw Failure.state("Visible test window") }
        let pages: [Page] = Feature.allCases.map { Page.feature($0) } + [.profiles, .preferences, .live]
        let positions: [CGFloat] = [151, 220, 255, 290, 325, 360, 395, 464, 499, 534, 569, 689, 723, 116]
        for (page, y) in zip(pages, positions) {
            try press(99, y)
            guard model.page == page else { throw Failure.state("Navigation to " + page.title) }
            if case .feature(let f) = page {
                try press(820, 40)
                guard model.prefs.defaultOff.contains(f) else { throw Failure.state(f.title + " did not switch off") }
                try press(820, 40)
                guard !model.prefs.defaultOff.contains(f) else { throw Failure.state(f.title + " did not switch on") }
                if f == .wheel {
                    for i in 0..<8 {
                        model.slot = (i + 3) % 8
                        settle()
                        try press(1010, 185 + CGFloat(i) * 47)
                        guard model.slot == i else { throw Failure.state("Command list selection") }
                        let other = (i + 4) % 8
                        let a = WheelMath.angle(other)
                        try press(514 + 131 * cos(a), 312 + 131 * sin(a))
                        guard model.slot == other else {
                            throw Failure.state("Radial selection \(other) got \(model.slot) after \(count) actions")
                        }
                    }
                    var previews = 0
                    model.previewWheel = { previews += 1 }
                    try press(450, 536)
                    try press(514, 312)
                    guard previews == 2 else { throw Failure.state("Menu preview") }
                } else {
                    try press(630, 214)
                    guard model.live.simulated else { throw Failure.state("Start demo " + f.title) }
                    try press(630, 201)
                    guard !model.live.simulated else { throw Failure.state("Stop demo " + f.title) }
                }
            }
        }
        let targets: [(CGFloat, CGFloat, Feature)] = [
            (445, 190, .hush), (660, 183, .talk), (442, 485, .thumb), (880, 483, .peek),
            (370, 330, .edges), (957, 330, .edges), (600, 157, .edges), (610, 518, .edges),
        ]
        for (x, y, feature) in targets {
            try press(x, y)
            guard model.page == .feature(feature) else {
                throw Failure.state("Live \(feature.title) target at \(x) \(y) gave \(model.page.title)")
            }
            try press(99, 116)
        }
        try press(750, 338)
        guard model.page == .feature(.wheel), model.slot == 2 else { throw Failure.state("Live wheel hit area") }
        guard model.prefs == Preferences(), !model.active else {
            throw Failure.state("Settings did not return to defaults")
        }
        let overlay = FloatingPanel(frame: NSRect(x: 0, y: 0, width: 400, height: 442), interactive: true, key: true)
        defer { overlay.close() }
        let state = MenuState()
        state.clickable = true
        state.preview = true
        var taps: [Int?] = []
        state.select = { taps.append($0) }
        overlay.host(MenuSurface(state: state))
        settle()
        for i in 0..<8 {
            let a = WheelMath.angle(i)
            try press(200 + 113 * cos(a), 221 + 113 * sin(a), in: overlay)
        }
        try press(200, 221, in: overlay)
        guard taps == [0, 1, 2, 3, 4, 5, 6, 7, nil] else { throw Failure.state("Overlay directions or cancel missed") }
        let frame = FrameState()
        var selected: [FrameChoice] = []
        var dismissed = false
        frame.submit = { selected.append($0) }
        frame.cancel = { dismissed = true }
        guard
            let picture = CGContext(
                data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .makeImage()
        else {
            throw Failure.state("Missing test card")
        }
        overlay.setContentSize(CGSize(width: 1110, height: 754))
        overlay.host(FrameSurface(picture: picture, state: frame))
        settle()
        guard let canvas = overlay.contentView else { throw Failure.state("Missing capture surface") }
        for (step, kind) in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp]
            .enumerated()
        {
            let p = CGPoint(x: 200 + step * 120, y: 650 - step * 110)
            guard
                let event = NSEvent.mouseEvent(
                    with: kind, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.windowNumber, context: nil,
                    eventNumber: 4 * count + step, clickCount: 1, pressure: step == 3 ? 0 : 1)
            else { throw Failure.state("Missing drag") }
            switch kind {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseUp: canvas.mouseUp(with: event)
            default: canvas.mouseDragged(with: event)
            }
            settle()
        }
        guard frame.selection.ready, let crop = frame.selection.rect?.scaled(to: canvas.bounds.size),
            abs(crop.width - 360) < 1, abs(crop.height - 330) < 1
        else { throw Failure.state("Pointer selection " + String(describing: frame.selection.rect)) }
        count += 1
        for x: CGFloat in [348, 476, 588, 696, 792] { try press(x, 682, in: overlay) }
        guard selected == [.copy, .text, .pin, .draft], dismissed else {
            throw Failure.state("Capture commands " + String(describing: selected))
        }
        frame.stillInstalled = true
        settle()
        try press(740, 682, in: overlay)
        guard selected.count == 5, selected.last == .still else { throw Failure.state("Still import button") }
        frame.saveToStill = true
        settle()
        try press(540, 682, in: overlay)
        try press(775, 682, in: overlay)
        guard selected.count == 7, selected.suffix(2) == [.still, .pin] else {
            throw Failure.state("Still and Pin buttons after reassignment " + String(describing: selected))
        }
        var penCommands: [String] = []
        let pen = Pen(Preferences())
        pen.undo = { penCommands.append("undo") }
        pen.clear = { penCommands.append("clear") }
        pen.done = { penCommands.append("done") }
        overlay.setContentSize(CGSize(width: 668, height: 84))
        overlay.host(PenToolbar(pen: pen))
        settle()
        for (index, color) in InkColor.allCases.enumerated() {
            try press(86 + CGFloat(index) * 34, 42, in: overlay)
            guard pen.color == color else { throw Failure.state("Color " + color.rawValue) }
        }
        for x: CGFloat in [462, 490, 517, 563] { try press(x, 42, in: overlay) }
        guard pen.atTop, penCommands == ["undo", "clear", "done"] else {
            throw Failure.state("Pen toolbar " + String(describing: penCommands))
        }
        guard !NSApp.isActive, !window.isVisible, !overlay.isVisible else {
            throw Failure.state("Verification left an active window")
        }
        print(count, "offscreen control actions passed. No system input generated.")
        try verifyPractice()
    }

    static func verifyPractice() throws {
        guard !NSApp.isActive, NSApp.activationPolicy() == .prohibited else {
            throw Failure.state("Unsafe test context")
        }
        let model = Model()
        model.prefs.dialKey = .none
        let local = FrontApp(pid: getpid(), id: "local.practice")
        var testPosition = CGPoint(x: -250, y: 600)
        let pointer = PointerAnchor(read: { testPosition }, place: { testPosition = $0 }, pressed: { false })
        let coordinator = Coordinator(model, pointer: pointer, frontApp: { local })
        // Do not start the coordinator. Inactive .prohibited windows never start
        // hardware. Feed deterministic data to the same callback used by MT.
        var presses = 0
        coordinator.panels.haptic = { if $0 == .generic { presses += 1 } }
        coordinator.setVisible(true)
        defer { coordinator.stop() }
        guard let emit = coordinator.source.onFrame, !coordinator.source.active else {
            throw Failure.state("Unexpected hardware access")
        }
        var timestamp = ProcessInfo.processInfo.systemUptime
        for feature in Feature.allCases {
            model.page = .feature(feature)
            var titles = Set<String>()
            var recognized = false
            var held = false
            for n in 0...120 {
                let points = Demo.frames(for: feature, fraction: Double(n) / 120, config: model.prefs)
                emit(points, timestamp)
                if pointer.holding {
                    held = true
                    let expected = testPosition
                    testPosition.x += 30
                    testPosition.y -= 17
                    guard let moved = CGEvent(source: nil), !coordinator.gate.accept(.mouseMoved, moved),
                        testPosition == expected
                    else { throw Failure.state("Pointer drift " + feature.title) }
                }
                if points.isEmpty, pointer.holding { throw Failure.state("Pointer held after lift") }
                timestamp += 0.025
                if model.live.feature == feature { recognized = true }
                titles.insert(model.live.title)
                guard !coordinator.gate.installed, coordinator.gate.active == nil,
                    !coordinator.panels.showingMenu, !coordinator.capture.showing,
                    !coordinator.ink.showing, !model.active
                else { throw Failure.state("Practice leaked a live command") }
            }
            if feature == .middle { recognized = titles.contains("Middle click") }
            if feature == .capture { recognized = titles.contains(FrameChoice.text.title) }
            if feature == .ink { recognized = model.live.trail.count > 10 }
            if feature == .wheel { recognized = titles.contains(model.editing.commands[2].title) }
            guard held == (feature != .ink), !pointer.holding else {
                throw Failure.state("Unexpected pointer ownership " + feature.title)
            }
            guard recognized, model.live.contacts.isEmpty else {
                throw Failure.state("Practice replay " + feature.title + " " + String(describing: titles))
            }
        }
        guard presses == 2 else { throw Failure.state("Expected one tactile pulse per command finger contact") }
        model.page = .feature(.edges)
        for _ in 0..<2 {
            emit([Contact(1, 0.98, 0.43)], timestamp)
            emit([], timestamp + 0.07)
            emit([], timestamp + 0.094)
            timestamp += 0.17
        }
        guard model.live.title == "Mute / Unmute", !pointer.holding else { throw Failure.state("Volume double-tap") }
        for (x, command) in [(0.02, MediaCommand.previous), (0.5, .playPause), (0.98, .next)] {
            for _ in 0..<2 {
                emit([Contact(1, x, 0.02)], timestamp)
                emit([], timestamp + 0.07)
                emit([], timestamp + 0.094)
                timestamp += 0.17
            }
            guard model.live.title == command.title, model.live.mediaTap == command,
                !pointer.holding, !coordinator.gate.installed
            else {
                throw Failure.state("Media double-tap " + command.title)
            }
        }
        var ahead = false, behind = false
        for n in 0...120 {
            emit(Demo.scrub(.top, fraction: Double(n) / 120), timestamp)
            ahead = ahead || model.live.steps > 15
            behind = behind || model.live.steps < -5
            timestamp += 0.025
        }
        guard ahead && behind && !pointer.holding && !coordinator.gate.installed else {
            throw Failure.state("Bidirectional playback preview")
        }
        print("Thumb pulse timing, volume and media double-taps and reversible playback preview passed.")
        model.page = .feature(.wheel)
        emit([Contact(1, 0.43, 0.98), Contact(2, 0.57, 0.98)], timestamp)
        emit([Contact(1, 0.43, 0.65), Contact(2, 0.57, 0.65)], timestamp + 0.1)
        guard model.live.feature == .wheel, model.live.sector == 0 else { throw Failure.state("Missing test wheel") }
        emit([Contact(1, 0.55, 0.835), Contact(2, 0.69, 0.835)], ProcessInfo.processInfo.systemUptime - 1)
        emit([], timestamp + 0.2)
        guard !pointer.holding, model.live.feature == nil, model.live.sector == nil, model.live.detail != "Radial menu"
        else {
            throw Failure.state("Stale input committed a selection")
        }
        model.page = .feature(.peek)
        let peekPair = [Contact(1, 0.93, 0.91), Contact(2, 0.8, 0.92)]
        emit(peekPair, timestamp + 0.3)
        emit(peekPair, timestamp + 0.7)
        guard model.live.feature == .peek else { throw Failure.state("Missing practice peek") }
        coordinator.gate.onTimeout?()
        emit([], timestamp + 0.8)
        guard !pointer.holding, model.live.feature == nil, !coordinator.gate.installed else {
            throw Failure.state("Interrupted hold")
        }
        print(Feature.allCases.count, "features replayed through the practice input route.")
        print("Pointer hold and release, stale frame and interrupted hold checks passed.")
    }
}
