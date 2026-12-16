import SwiftUI
import RippleCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let mode: LaunchMode
    let model = Model(defaults: .standard)
    init(mode: LaunchMode = .manual) {
        self.mode = mode
        super.init()
    }
    lazy var coordinator = Coordinator(model)
    private var settings: NSWindow?
    private var status: NSStatusItem?
    private let statusMenu = NSMenu()
    private var running = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        running = true
        Task.detached(priority: .background) { StillBridge.cleanExpired() }
        model.onShow = { [weak self] in self?.show() }
        model.onLoginAction = { [weak self] in self?.configureLogin() }
        model.loginStatus = BackgroundService.status
        coordinator.onStatusChanged = { [weak self] in self?.updateStatus() }
        coordinator.gate.pointer.onEdgeResult = { [weak self] report, steady, restored in
            guard let self, self.running else { return }
            BackgroundService.publishEdgeCheck(
                report, hardware: self.coordinator.gate.earlyMotionEnabled, steady: steady, restored: restored)
        }
        NSApp.mainMenu = mainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status = item
        statusMenu.delegate = self
        item.menu = statusMenu
        coordinator.start()
        model.updates.isIdle = { [weak self] in
            guard let self, self.running, self.coordinator.readyToUpdate, !NSApp.isActive,
                NSApp.activationPolicy() == .accessory, NSEvent.pressedMouseButtons == 0
            else { return false }
            return !NSApp.windows.contains {
                $0.isMiniaturized || ($0.isVisible && $0.frame.width > 48 && $0.frame.height > 40)
            }
        }
        model.updates.start()
        updateStatus()
        if mode.showsSettings { show() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if running {
            model.loginStatus = BackgroundService.status
            coordinator.becameActive()
        }
    }

    private func configureLogin() {
        let status = BackgroundService.status
        if status == .disabled {
            do { model.loginStatus = try BackgroundService.enable() } catch {
                model.loginStatus = BackgroundService.status
                if model.loginStatus != .needsApproval {
                    model.failure = "Couldn’t start Ripple at login. " + error.localizedDescription
                }
            }
        } else {
            model.loginStatus = status
        }
        if status == .enabled || model.loginStatus == .needsApproval { BackgroundService.manage() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if running { coordinator.resigned() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show(); return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.updates.installing && !model.updates.isIdle() { return .terminateCancel }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        running = false
        model.updates.stop()
        coordinator.stop()
        BackgroundService.publish(nil)
        if let status { NSStatusBar.system.removeStatusItem(status) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func windowWillClose(_ notification: Notification) {
        guard running else { return }
        coordinator.setVisible(false)
        DispatchQueue.main.async {
            if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if running { coordinator.setVisible(true) }
    }

    @objc func show() {
        if settings == nil {
            let window = Self.makeWindow(model)
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("RippleSettingsWindow")
            settings = window
        }
        coordinator.setVisible(true)
        NSApp.setActivationPolicy(.regular)
        settings?.deminiaturize(nil)
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func makeWindow(_ model: Model) -> NSWindow {
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let frame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1300, height: 810)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: min(1110, frame.width - 30), height: min(754, frame.height - 24)),
            styleMask: style, backing: .buffered, defer: false)
        window.title = "Ripple"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isMovableByWindowBackground = true
        window.contentMinSize = NSSize(width: 990, height: 672)
        window.backgroundColor = NSColor(Color.paper)
        let view = NSHostingView(rootView: RippleRoot(model: model))
        view.sizingOptions = []
        window.contentView = view
        return window
    }

    private var sessionState: String {
        if model.active { return "Enabled" }
        if !model.prefs.enabled { return "Practice mode" }
        if !model.trusted { return "Needs Accessibility" }
        return model.touchConnected ? "Waiting for input access" : "Waiting for trackpad"
    }

    private func updateStatus() {
        let enabled = model.active
        if running { BackgroundService.publish(sessionState) }
        let symbol = enabled ? "circle.dotted.circle.fill" : "circle.dotted.circle"
        let image =
            NSImage(systemSymbolName: symbol, accessibilityDescription: "Ripple")
            ?? NSImage(systemSymbolName: "circle.dotted.circle", accessibilityDescription: "Ripple")
        image?.isTemplate = true
        status?.button?.image = image
        status?.button?.toolTip =
            enabled ? "Ripple · \(model.lastAppName) · \(model.lastApp)" : "Ripple · " + sessionState
    }

    func menuWillOpen(_ menu: NSMenu) {
        coordinator.statusMenu(true)
        statusMenu.removeAllItems()
        let status = model.active ? "Enabled  ·  \(model.lastApp)" : sessionState
        let item = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
        add(menu, "Open Ripple…", #selector(show), ",", symbol: "macwindow")
        add(
            menu, model.active ? "Pause Gestures" : "Enable Gestures…", #selector(toggle),
            symbol: model.active ? "pause.circle" : "power")
        if !model.active && model.prefs.enabled {
            add(menu, "Pause Gestures", #selector(pauseGestures), symbol: "pause.circle")
        }
        menu.addItem(.separator())
        add(menu, model.active ? "Radial Menu" : "Preview Radial Menu", #selector(wheel), symbol: Feature.wheel.icon)
        if !model.prefs.defaultOff.contains(.capture) {
            add(menu, "Frame Capture…", #selector(frame), symbol: Feature.capture.icon)
        }
        if !model.prefs.defaultOff.contains(.ink) {
            add(
                menu, coordinator.ink.showing ? "Finish Drawing" : "Draw on Screen", #selector(ink),
                symbol: Feature.ink.icon)
        }
        menu.addItem(.separator())
        add(menu, "Preferences…", #selector(preferences), symbol: "gearshape")
        add(menu, "Check for Updates…", #selector(checkUpdates), symbol: "arrow.triangle.2.circlepath")
        add(menu, "Quit Ripple", #selector(quit), "q", symbol: "power")
    }
    func menuDidClose(_ menu: NSMenu) { coordinator.statusMenu(false) }

    @objc func preferences() { model.page = .preferences; show() }
    @objc func checkUpdates() {
        preferences()
        model.updates.checkNow()
    }
    @objc func toggle() { coordinator.toggle() }
    @objc func pauseGestures() { coordinator.pause() }
    @objc func wheel() { DispatchQueue.main.async { [weak self] in self?.coordinator.openMenu(preview: false) } }
    @objc func frame() { coordinator.openTool(.capture) }
    @objc func ink() { coordinator.openTool(.ink) }
    @objc func quit() { NSApp.terminate(nil) }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", symbol: String? = nil) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    private func mainMenu() -> NSMenu {
        let menu = NSMenu()
        func group(_ name: String) -> NSMenu {
            let item = NSMenuItem()
            menu.addItem(item)
            let group = NSMenu(title: name)
            item.submenu = group
            return group
        }
        let application = group("Ripple")
        application.addItem(
            withTitle: "About Ripple", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        add(application, "Preferences…", #selector(preferences), ",")
        application.addItem(.separator())
        application.addItem(withTitle: "Hide Ripple", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        add(application, "Quit Ripple", #selector(quit), "q")
        let file = group("File")
        add(file, "Open Ripple", #selector(show))
        add(file, "Frame Capture…", #selector(frame))
        add(file, "Draw on Screen", #selector(ink))
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = group("Edit")
        for (title, selector, key) in [
            ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        let window = group("Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window
        return menu
    }
}
