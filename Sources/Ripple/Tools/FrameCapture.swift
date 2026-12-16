import SwiftUI
import AppKit
import RippleCore

@MainActor @Observable
final class FrameState {
    var stillInstalled = false
    var saveToStill = false
    var options: [FrameChoice] {
        FrameChoice.options(saveToStill: saveToStill, installed: stillInstalled)
    }
    var highlighted: FrameChoice? { selection.choice?.resolved(saveToStill: saveToStill) }
    func key(_ code: UInt16, command: Bool) -> FrameChoice? {
        if command { return code == 1 && options.contains(.still) ? .still : nil }
        switch code {
        case 123: return .copy
        case 124: return saveToStill ? .still : .pin
        case 125: return .draft
        case 126: return .text
        case 35: return saveToStill ? .pin : nil
        default: return nil
        }
    }
    var selection = FrameSelection()
    var physical = false
    var submit: ((FrameChoice) -> Void)?
    var cancel: (() -> Void)?
    func pointer(_ a: CGPoint, _ b: CGPoint, in size: CGSize, end: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        func point(_ p: CGPoint) -> Point { Point(p.x / size.width, p.y / size.height) }
        physical = false
        selection.mouseSelection(point(a), point(b), ended: end)
    }
}

struct FrameSurface: View {
    let picture: CGImage
    let state: FrameState
    var body: some View {
        GeometryReader { proxy in
            let selection = state.selection
            let crop = selection.rect?.scaled(to: proxy.size)
            ZStack {
                Image(decorative: picture, scale: 1, orientation: .up)
                    .resizable().frame(width: proxy.size.width, height: proxy.size.height)
                Canvas { context, size in
                    var dim = Path(CGRect(origin: .zero, size: size))
                    if let crop { dim.addRect(crop) }
                    context.fill(dim, with: .color(.black.opacity(0.48)), style: FillStyle(eoFill: true))
                    if let crop {
                        context.stroke(Path(crop), with: .color(.white), lineWidth: 1.5)
                        for x in [crop.minX, crop.maxX] {
                            for y in [crop.minY, crop.maxY] {
                                let dot = Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                                context.fill(dot, with: .color(.white))
                                context.stroke(dot, with: .color(Color.accentFill), lineWidth: 1)
                            }
                        }
                    }
                }.allowsHitTesting(false)
                Color.clear.contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .local)
                            .onChanged { value in
                                state.pointer(value.startLocation, value.location, in: proxy.size, end: false)
                            }
                            .onEnded { value in
                                state.pointer(value.startLocation, value.location, in: proxy.size, end: true)
                            })
                if let crop, let rect = selection.rect {
                    let px = rect.scaled(to: CGSize(width: picture.width, height: picture.height)).integral
                    Text("\(Int(px.width)) × \(Int(px.height))")
                        .monospacedDigit().font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.black.opacity(0.74), in: Capsule())
                        .position(
                            x: crop.midX.limited(68...max(68, proxy.size.width - 68)),
                            y: crop.minY > 59 ? crop.minY - 21 : min(crop.maxY + 21, proxy.size.height - 34)
                        )
                        .allowsHitTesting(false)
                }
                VStack(spacing: 0) {
                    if (crop?.midY ?? 0) < proxy.size.height * 0.62 { Spacer() }
                    HStack(spacing: 12) {
                        if selection.ready {
                            ForEach(state.options) { choice in
                                let shortcut = choice.shortcut(saveToStill: state.saveToStill)
                                Button {
                                    state.submit?(choice)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: choice.icon)
                                        Text(choice.title)
                                        Text(shortcut).font(.system(size: 14, weight: .medium))
                                    }.padding(.horizontal, 12).frame(height: 34)
                                        .foregroundStyle(choice == state.highlighted ? .white : Color.ink)
                                        .background(
                                            choice == state.highlighted ? .accentFill : Color.cloud, in: Capsule())
                                }.buttonStyle(PlainPress()).help(
                                    choice == .still ? "Import into Still’s searchable history" : "Press \(shortcut)")
                            }
                        } else {
                            Image(systemName: "viewfinder").foregroundStyle(Color.iris)
                            Text("Place two fingers at opposite corners or drag a rectangle.")
                        }
                        Divider().frame(height: 20)
                        Button("Cancel") { state.cancel?() }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    }.font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 19).frame(height: 56)
                        .background(Color.panel, in: Capsule())
                        .shadow(color: .black.opacity(0.24), radius: 17, y: 6)
                    if (crop?.midY ?? 0) >= proxy.size.height * 0.62 { Spacer() }
                }.padding(.vertical, 44)
            }.ignoresSafeArea()
        }
    }
}

@MainActor
final class FrameCapture {
    var report: ((String, String) -> Void)?
    var onFinish: (() -> Void)?
    private var task: Task<Void, Never>?
    private var overlay: FloatingPanel?
    private var keyMonitor: Any?
    private var state: FrameState?
    private var picture: CGImage?
    private var windowController = DocumentWindows()
    let reader = TextReadout()
    var showing: Bool { task != nil || overlay != nil }

    func begin(saveToStill: Bool) {
        guard !showing, let screen = NSScreen.atPointer else { return }
        task = Task { [weak self] in
            do {
                // Give the wheel/panel a compositor turn to leave the screen.
                try await Task.sleep(for: .milliseconds(85))
                let cg = try await Pixels.screen(screen)
                try Task.checkCancellation()
                self?.task = nil
                self?.present(cg, on: screen, saveToStill: saveToStill)
            } catch {
                guard !Task.isCancelled else { return }
                self?.task = nil
                self?.report?("exclamationmark.circle", error.localizedDescription)
                self?.onFinish?()
            }
        }
    }

    private func present(_ cg: CGImage, on screen: NSScreen, saveToStill: Bool) {
        let panel = FloatingPanel(frame: screen.frame, interactive: true, key: true)
        let state = FrameState()
        state.stillInstalled = StillBridge.application != nil
        state.saveToStill = saveToStill
        state.submit = { [weak self] in self?.complete($0) }
        state.cancel = { [weak self] in self?.dismiss() }
        self.state = state
        picture = cg
        overlay = panel
        panel.onCancel = state.cancel
        panel.host(FrameSurface(picture: cg, state: state))
        panel.show()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.overlay else { return e }
            if e.keyCode == 53 { self.dismiss(); return nil }
            guard let choice = self.state?.key(e.keyCode, command: e.modifierFlags.contains(.command)) else { return e }
            if !e.isARepeat { self.complete(choice) }
            return nil
        }
    }

    func interruptStroke() {
        guard let state, state.physical else { return }
        state.physical = false
        state.selection = FrameSelection()
    }

    func input(_ contacts: [Contact]) -> Bool {
        guard let state else { return false }
        if contacts.count >= 2 { state.physical = true }
        guard state.physical else { return false }
        if let result = state.selection.update(contacts) {
            complete(result.resolved(saveToStill: state.saveToStill))
            return false
        }
        return !contacts.isEmpty
    }

    func dismiss() {
        reader.cancel()
        guard showing || state != nil else { return }
        task?.cancel()
        task = nil
        overlay?.orderOut(nil)
        overlay = nil
        state = nil
        picture = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        onFinish?()
    }

    private func complete(_ choice: FrameChoice) {
        guard let state, state.selection.ready, let rect = state.selection.rect, let source = picture else { return }
        let size = CGSize(width: source.width, height: source.height)
        let box = rect.scaled(to: size).integral.intersection(CGRect(origin: .zero, size: size))
        guard let crop = source.cropping(to: box), box.width >= 2, box.height >= 2 else {
            report?("exclamationmark.circle", "Choose a larger area.")
            return
        }
        let scale = overlay?.screen?.backingScaleFactor ?? 2
        dismiss()
        switch choice {
        case .copy:
            let ok = DocumentWindows.copyImage(crop, scale: scale)
            report?(ok ? "checkmark" : "xmark", ok ? "Copied image" : "Couldn’t copy this image")
        case .text: reader.read(crop, report: report)
        case .still:
            Task {
                do {
                    try await StillBridge.send(crop)
                    report?("checkmark", "Sent to Still")
                } catch {
                    windowController.open(crop, scale: scale, draft: false)
                    report?("exclamationmark.circle", "Couldn’t reach Still. Pinned the crop instead.")
                }
            }
        case .pin, .draft:
            windowController.open(crop, scale: scale, draft: choice == .draft)
        }
    }
}

@MainActor
final class DocumentWindows: NSObject, NSWindowDelegate {
    private var documents: [NSWindow] = []
    static func copyImage(_ image: CGImage, scale: CGFloat) -> Bool {
        let ns = NSImage(
            cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([ns])
    }

    /// Use an actual file-backed attachment so the pixels survive a save and reopen.
    static func draft(_ text: String, image: CGImage, scale: CGFloat) throws -> FileWrapper {
        let bitmap = NSBitmapImageRep(cgImage: image)
        bitmap.size = CGSize(width: CGFloat(image.width) / max(1, scale), height: CGFloat(image.height) / max(1, scale))
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let png = FileWrapper(regularFileWithContents: data)
        png.preferredFilename = "Frame.png"
        let attachment = NSTextAttachment(fileWrapper: png)
        let note = NSMutableAttributedString(string: text + "\n\n")
        note.append(NSAttributedString(attachment: attachment))
        return try note.fileWrapper(
            from: NSRange(location: 0, length: note.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    }

    func open(_ image: CGImage, scale: CGFloat, draft: Bool) {
        let screen = NSScreen.atPointer?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 840)
        let w = draft ? min(590, screen.width * 0.82) : min(max(238, CGFloat(image.width) / scale), screen.width * 0.64)
        let h =
            draft
            ? min(632, screen.height * 0.87)
            : min(max(150, w * CGFloat(image.height) / CGFloat(image.width)), screen.height * 0.72)
        let box = CGRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h)
        let window = NSWindow(
            contentRect: box, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = draft ? "Draft for Codex" : "Pinned frame"
        window.delegate = self
        if draft {
            window.contentMinSize = CGSize(width: 438, height: 402)
            window.contentView = NSHostingView(rootView: DraftSurface(image: image, scale: scale))
        } else {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentMinSize = CGSize(width: 146, height: 96)
            window.contentView = NSHostingView(rootView: PinnedSurface(image: image, scale: scale))
        }
        documents.append(window)
        window.setContentSize(box.size)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { documents.removeAll { $0 === window } }
    }
}

struct PinnedSurface: View {
    let image: CGImage
    let scale: CGFloat
    var body: some View {
        Image(decorative: image, scale: scale, orientation: .up).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contextMenu { Button("Copy image") { _ = DocumentWindows.copyImage(image, scale: scale) } }
    }
}

struct DraftSurface: View {
    let image: CGImage
    let scale: CGFloat
    @State private var text = ""
    @State private var status = "Only on this Mac. Nothing is sent."
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Draft for Codex").font(.title2.weight(.semibold))
            Image(decorative: image, scale: scale, orientation: .up).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(
                    Color.cloud, in: RoundedRectangle(cornerRadius: 12))
            Text("What should change?").font(.headline)
            TextEditor(text: $text).font(.system(size: 14)).scrollContentBackground(.hidden).padding(9)
                .frame(minHeight: 70, idealHeight: 94, maxHeight: 125)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).overlay(
                    RoundedRectangle(cornerRadius: 12).stroke(Color.softLine))
            HStack {
                Button("Copy image") {
                    status =
                        DocumentWindows.copyImage(image, scale: scale)
                        ? "Image copied. Paste it into your draft." : "Couldn’t copy image."
                }
                Button("Copy note") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string);
                    status = "Note copied."
                }.disabled(text.isEmpty)
                Spacer()
                Button("Save draft…") { save() }.buttonStyle(AccentButton(primary: true))
            }
            Text(status).font(.callout).foregroundStyle(Color.detail)
        }.padding(20).background(Color.paper)
    }
    private func save() {
        let picker = NSSavePanel()
        picker.nameFieldStringValue = "Ripple draft.rtfd"
        picker.allowedContentTypes = [.rtfd]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let wrapper = try DocumentWindows.draft(text, image: image, scale: scale)
            try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
            status = "Draft saved on this Mac."
        } catch { status = "Couldn’t save this draft. Try another location." }
    }
}
