import AppKit
import SwiftUI
import RippleCore

@MainActor
final class FloatingPanel: NSPanel {
    var acceptsKeys = false
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    init(frame: CGRect = .zero, interactive: Bool = false, key: Bool = false) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        acceptsKeys = key
        isReleasedWhenClosed = false
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        ignoresMouseEvents = !interactive
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }
    func host<V: View>(_ view: V) {
        let wrapper = NSHostingView(rootView: view)
        wrapper.sizingOptions = []
        wrapper.frame = CGRect(origin: .zero, size: frame.size)
        contentView = wrapper
    }

    func show() {
        orderFrontRegardless()
        if acceptsKeys { makeKey() }
    }

    static func frameAround(_ location: CGPoint, size: CGSize, on screen: NSScreen) -> CGRect {
        let box = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let w = min(size.width, box.width), h = min(size.height, box.height)
        let x = (location.x - w / 2).limited(box.minX...max(box.minX, box.maxX - w))
        let y = (location.y - h / 2).limited(box.minY...max(box.minY, box.maxY - h))
        return CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
    }
}

@MainActor @Observable
final class MenuState {
    var profile = Profile()
    var highlighted: Int?
    var clickable = false
    var preview = false
    var select: ((Int?) -> Void)?
}

struct MenuSurface: View {
    let state: MenuState
    var body: some View {
        ZStack {
            WheelView(
                profile: state.profile, selected: state.highlighted, diameter: 332, overlay: true,
                center: "Cancel",
                onSlot: state.clickable ? { i in state.select?(i) } : nil,
                onCenter: state.clickable ? { state.select?(nil) } : nil)
            Text(state.preview ? "Preview  ·  \(state.profile.name)" : state.profile.name)
                .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                .foregroundStyle(Color.ink).padding(.horizontal, 14).padding(.vertical, 7)
                .background(Color.panel, in: Capsule())
                .shadow(color: .black.opacity(0.17), radius: 9, y: 4)
                .offset(y: 196)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor @Observable
final class FeedbackState {
    var icon = "checkmark"
    var label = "Ready"
    var level: Double?
    var color = Color.iris
    var thumb: [String]?
    var pressed: Int?
}

struct FeedbackSurface: View {
    let state: FeedbackState
    var body: some View {
        Group {
            if let labels = state.thumb {
                VStack(spacing: 7) {
                    Text(state.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.detail)
                    HStack(spacing: 5) {
                        ForEach(0..<min(4, labels.count), id: \.self) { i in
                            HStack(spacing: 3) {
                                Image(systemName: ["arrow.left", "arrow.right", "arrow.up", "arrow.down"][i])
                                Text(labels[i]).lineLimit(1).minimumScaleFactor(0.72)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 5)
                            .foregroundStyle(state.pressed == i ? Color.white : Color.ink)
                            .background(
                                state.pressed == i ? Color.iris : Color.iris.opacity(0.085),
                                in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            } else {
                HStack(spacing: 11) {
                    Image(systemName: state.icon).font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(state.color).frame(width: 25)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(state.label).font(.system(size: 14, weight: .semibold)).monospacedDigit().lineLimit(2)
                        if let level = state.level {
                            GeometryReader { proxy in
                                Capsule().fill(state.color.opacity(0.2))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(state.color).frame(
                                            width: proxy.size.width * CGFloat(level.limited(0...1)))
                                    }
                            }.frame(width: 146, height: 5)
                        }
                    }.foregroundStyle(Color.ink)
                }
            }
        }
        .padding(.horizontal, state.thumb == nil ? 20 : 11).padding(.vertical, state.thumb == nil ? 13 : 9)
        .background(Color.panel.opacity(0.86), in: RoundedRectangle(cornerRadius: 20))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.23), radius: 10, y: 5).padding(17)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
final class Panels {
    let menu = MenuState()
    let feedback = FeedbackState()
    let dial = DialState()
    private var dialPanel: FloatingPanel?
    var showingDial: Bool { dialPanel != nil }

    func showDial(_ reading: DialReading) {
        guard let screen = NSScreen.atPointer else { return }
        hideFeedback()
        dial.reading = reading
        let panel = FloatingPanel(
            frame: FloatingPanel.frameAround(
                NSEvent.mouseLocation, size: CGSize(width: 266, height: 266), on: screen))
        panel.host(DialSurface(state: dial))
        panel.show()
        dialPanel = panel
    }

    func closeDial() {
        dialPanel?.orderOut(nil)
        dialPanel = nil
    }
    private var wheelPanel: FloatingPanel?
    private var outsideMonitor: Any?
    private var localMonitor: Any?
    private var toastPanel: FloatingPanel?
    private var placements: [FloatingPanel] = []
    private var dismissTask: Task<Void, Never>?
    private var wheelTask: Task<Void, Never>?
    var showingMenu: Bool { wheelPanel?.isVisible == true }
    var clickable: Bool { showingMenu && menu.clickable }
    private var lastTick: TimeInterval = 0

    var haptic: (NSHapticFeedbackManager.FeedbackPattern) -> Void = {
        NSHapticFeedbackManager.defaultPerformer.perform($0, performanceTime: .now)
    }

    func thumbPress() {
        // Unlike sliding, each new contact is intentional, even when it
        // lands inside the normal tick rate limit after the hold.
        lastTick = ProcessInfo.processInfo.systemUptime
        haptic(.generic)
    }

    func tick(_ strong: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTick >= (strong ? 0.045 : 0.065) else { return }
        lastTick = now
        haptic(strong ? .levelChange : .alignment)
    }

    func wheel(_ profile: Profile, click: Bool, preview: Bool = false, select: @escaping (Int?) -> Void) {
        closeMenu()
        hideFeedback()
        guard let screen = NSScreen.atPointer else { return }
        menu.profile = profile
        menu.clickable = click
        menu.preview = preview
        menu.highlighted = nil
        menu.select = { [weak self] i in
            self?.closeMenu(); select(i)
        }
        let box = FloatingPanel.frameAround(NSEvent.mouseLocation, size: CGSize(width: 400, height: 442), on: screen)
        let panel = FloatingPanel(frame: box, interactive: click, key: click)
        panel.onCancel = { [weak self] in self?.closeMenu() }
        panel.host(MenuSurface(state: menu))
        wheelPanel = panel
        panel.show()
        if click {
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
                [weak self] _ in self?.closeMenu()
            }
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown, .rightMouseDown]) {
                [weak self] event in
                guard let self else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53 { self.closeMenu(); return nil }
                    if let text = event.charactersIgnoringModifiers, let n = Int(text), (1...8).contains(n) {
                        self.menu.select?(n - 1); return nil
                    }
                } else {
                    let p = event.locationInWindow
                    if event.window !== self.wheelPanel || hypot(p.x - box.width / 2, p.y - box.height / 2) > 171 {
                        self.closeMenu()
                    }
                }
                return event
            }
            wheelTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { self?.closeMenu() }
            }
        }
    }

    func closeMenu() {
        wheelTask?.cancel()
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor); self.outsideMonitor = nil }
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        menu.select = nil
        wheelPanel?.orderOut(nil)
        wheelPanel = nil
    }

    func showThumb(_ profile: Profile, appName: String, allowDown: Bool, selected: Int? = nil) {
        var labels = profile.thumb.map(\.title)
        if !allowDown { labels[3] = "Off" }
        cue(Feature.thumb.icon, appName, persistent: true, thumb: labels, selected: selected)
    }

    func cue(
        _ icon: String, _ label: String, level: Double? = nil, color: Color = .iris, persistent: Bool = false,
        thumb: [String]? = nil, selected: Int? = nil
    ) {
        dismissTask?.cancel()
        feedback.thumb = thumb
        feedback.pressed = selected
        feedback.icon = icon
        feedback.label = label
        feedback.level = level
        feedback.color = color
        if let screen = NSScreen.atPointer {
            let visible = screen.visibleFrame
            let box = FloatingPanel.frameAround(
                CGPoint(x: visible.midX, y: visible.minY + 85), size: CGSize(width: 412, height: 110), on: screen)
            if toastPanel == nil {
                let panel = FloatingPanel(frame: box)
                panel.host(FeedbackSurface(state: feedback))
                toastPanel = panel
            }
            if toastPanel?.frame != box { toastPanel?.setFrame(box, display: true) }
            if toastPanel?.isVisible != true { toastPanel?.show() }
        }
        if !persistent {
            dismissTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(level == nil ? 1300 : 750))
                if !Task.isCancelled { self?.hideFeedback() }
            }
        }
    }
    func hideFeedback() {
        dismissTask?.cancel()
        toastPanel?.orderOut(nil)
    }
    func previewWindows(_ frames: [CGRect]) {
        while placements.count > frames.count { placements.removeLast().orderOut(nil) }
        for (index, box) in frames.enumerated() {
            let rect = box.insetBy(dx: 5, dy: 5)
            if index >= placements.count {
                let window = FloatingPanel(frame: rect)
                window.host(
                    RoundedRectangle(cornerRadius: 18).fill(Color.accentFill.opacity(index == 0 ? 0.20 : 0.11))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.iris.opacity(0.90), lineWidth: 4))
                        .padding(2))
                window.level = .floating
                placements.append(window)
                window.show()
            } else {
                placements[index].setFrame(rect, display: true)
            }
        }
    }
    func dismiss() {
        closeDial()
        closeMenu()
        hideFeedback()
        previewWindows([])
    }
}
