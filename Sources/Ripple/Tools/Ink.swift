import AppKit
import SwiftUI
import RippleCore

@MainActor @Observable
final class Pen {
    var color: InkColor
    var width: Double
    var fade: Double
    var atTop = false
    var undo: (() -> Void)?
    var clear: (() -> Void)?
    var done: (() -> Void)?
    init(_ prefs: Preferences) {
        color = prefs.inkColor
        width = prefs.inkWidth
        fade = prefs.inkFade
    }
}

struct PenToolbar: View {
    @Bindable var pen: Pen
    var body: some View {
        HStack(spacing: 9) {
            ForEach(InkColor.allCases) { shade in
                ColorButton(shade: shade, selected: shade == pen.color) { pen.color = shade }
            }
            Divider().frame(height: 20)
            Circle().fill(pen.color.color).frame(width: pen.width, height: pen.width).frame(width: 17)
            Slider(value: $pen.width, in: 2...16, step: 1).frame(width: 88).accessibilityLabel("Line width")
            Divider().frame(height: 20)
            Button {
                pen.undo?()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }.help("Undo (⌘Z)").accessibilityLabel("Undo")
            Button {
                pen.clear?()
            } label: {
                Image(systemName: "eraser")
            }.help("Clear (Delete)").accessibilityLabel("Clear")
            Button {
                pen.atTop.toggle()
            } label: {
                Image(systemName: pen.atTop ? "arrow.down.to.line" : "arrow.up.to.line")
            }
            .help("Move toolbar").accessibilityLabel("Move toolbar")
            Button("Done") { pen.done?() }.buttonStyle(AccentButton(primary: true)).fixedSize().help("Finish (Esc)")
        }.buttonStyle(.borderless).foregroundStyle(Color.ink).tint(Color.accentFill)
            .font(.system(size: 15, weight: .medium)).padding(.horizontal, 15).frame(height: 54)
            .background(Color.panel.opacity(0.93), in: Capsule())
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.softLine))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
            .padding(.horizontal, 12).padding(.vertical, 14)
    }
}

@MainActor
final class InkCanvas: NSView {
    struct Sample {
        let position: CGPoint
        let width: CGFloat
    }
    struct Line {
        var points: [Sample]
        let color: NSColor
        var finished: TimeInterval?
    }
    let pen: Pen
    var contact: Double = 0.35
    private(set) var lines: [Line] = []
    private var stroke: Line?
    private var fadeTimer: Timer?
    private var pressure: Double?
    private var palette: NSHostingView<PenToolbar>?
    private var lastLocation: CGPoint?
    private var lastWidth: CGFloat = 0
    private var tracking: NSTrackingArea?

    init(frame: NSRect, pen: Pen) {
        self.pen = pen
        super.init(frame: frame)
        pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryGeneric)
        let palette = NSHostingView(rootView: PenToolbar(pen: pen))
        palette.sizingOptions = []
        self.palette = palette
        addSubview(palette)
        positionPalette()
    }
    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        if let palette { addCursorRect(palette.frame, cursor: .arrow) }
    }

    private func positionPalette() {
        guard let palette else { return }
        let size = palette.fittingSize
        let w = min(max(size.width, 668), bounds.width)
        let top = pen.atTop
        palette.frame = NSRect(x: (bounds.width - w) / 2, y: top ? bounds.height - 110 : 22, width: w, height: 84)
        window?.invalidateCursorRects(for: self)
        withObservationTracking {
            _ = pen.atTop
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.positionPalette() }
        }
    }

    override func pressureChange(with event: NSEvent) {
        guard event.stage > 0 else { pressure = nil; return }
        let amount = Double(event.pressure)
        pressure = (event.stage > 1 ? 0.72 + amount * 0.28 : amount * 0.72).limited(0...1)
    }

    override func mouseDown(with event: NSEvent) {
        stroke = Line(points: [], color: NSColor(pen.color.color))
        lastLocation = nil
        add(convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        add(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        add(convert(event.locationInWindow, from: nil))
        guard var line = stroke else { return }
        line.finished = ProcessInfo.processInfo.systemUptime
        lines.append(line)
        if lines.count > 160 { lines.removeFirst() }
        stroke = nil
        pressure = nil
        lastLocation = nil
        scheduleFade()
        needsDisplay = true
    }
    private func add(_ location: CGPoint) {
        guard stroke != nil else { return }
        if let p = lastLocation, hypot(p.x - location.x, p.y - location.y) < 0.6 { return }
        let desired = CGFloat(pen.width * (0.50 + 1.40 * (pressure ?? contact)))
        let width = lastLocation == nil ? desired : lastWidth * 0.6 + desired * 0.4
        stroke?.points.append(Sample(position: location, width: width))
        lastWidth = width
        lastLocation = location
        needsDisplay = true
    }

    private func scheduleFade() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        guard pen.fade > 0, let time = lines.first?.finished else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let next = max(1 / 30, time + pen.fade - now)
        let timer = Timer(timeInterval: next, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fade() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }
    private func fade() {
        let now = ProcessInfo.processInfo.systemUptime
        lines.removeAll { now - ($0.finished ?? now) >= pen.fade + 0.55 }
        needsDisplay = true
        scheduleFade()
    }
    func undo() {
        if !lines.isEmpty { lines.removeLast(); needsDisplay = true }
        scheduleFade()
    }
    func clear() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        lines.removeAll()
        stroke = nil
        pressure = nil
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        // An almost transparent surface keeps empty portions of a borderless
        // window eligible for hit testing over a presentation.
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.006).cgColor)
        ctx.fill(dirtyRect)
        let now = ProcessInfo.processInfo.systemUptime
        for line in lines { draw(line, in: ctx, now: now) }
        if let stroke { draw(stroke, in: ctx, now: now) }
    }

    private func draw(_ line: Line, in ctx: CGContext, now: TimeInterval) {
        guard let head = line.points.first else { return }
        let alpha: Double =
            if let finish = line.finished, pen.fade > 0 {
                (1 - (now - finish - pen.fade) / 0.55).limited(0...1)
            } else { 1 }
        guard alpha > 0 else { return }
        ctx.saveGState()
        ctx.setAlpha(CGFloat(alpha))
        if alpha < 1 { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
        ctx.setFillColor(line.color.cgColor)
        ctx.setStrokeColor(line.color.cgColor)
        ctx.setLineCap(.round)
        ctx.fillEllipse(
            in: CGRect(
                x: head.position.x - head.width / 2, y: head.position.y - head.width / 2, width: head.width,
                height: head.width))
        var a = head
        var last = a.position
        for b in line.points.dropFirst() {
            let mid = CGPoint(x: (a.position.x + b.position.x) * 0.5, y: (a.position.y + b.position.y) * 0.5)
            ctx.setLineWidth((a.width + b.width) / 2)
            ctx.move(to: last)
            ctx.addQuadCurve(to: mid, control: a.position)
            ctx.strokePath()
            last = mid
            a = b
        }
        ctx.setLineWidth(a.width)
        ctx.move(to: last); ctx.addLine(to: a.position); ctx.strokePath()
        if alpha < 1 { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }
}

@MainActor
final class InkSession {
    private var window: FloatingPanel?
    private var canvas: InkCanvas?
    private var monitor: Any?
    var showing: Bool { window != nil }
    var onFinish: (() -> Void)?

    func show(_ prefs: Preferences) {
        if showing { close(); return }
        guard let screen = NSScreen.atPointer else { return }
        let p = FloatingPanel(frame: screen.frame, interactive: true, key: true)
        let pen = Pen(prefs)
        let view = InkCanvas(frame: NSRect(origin: .zero, size: screen.frame.size), pen: pen)
        pen.clear = { [weak view] in view?.clear() }
        pen.undo = { [weak view] in view?.undo() }
        pen.done = { [weak self] in self?.close() }
        p.onCancel = pen.done
        p.contentView = view
        p.show()
        p.makeFirstResponder(view)
        canvas = view
        window = p
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            switch event.keyCode {
            case 53: self.close()
            case 6 where event.modifierFlags.contains(.command): self.canvas?.undo()
            case 51: self.canvas?.clear()
            default: return event
            }
            return nil
        }
    }
    func input(_ contacts: [Contact]) {
        canvas?.contact = contacts.first?.strength ?? 0.35
    }
    func close() {
        guard showing else { return }
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        canvas?.clear()
        canvas = nil
        window?.orderOut(nil)
        window = nil
        onFinish?()
    }
}
