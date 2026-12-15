import AppKit
import SwiftUI

@MainActor @Observable
final class TextReadout {
    private(set) var pendingCopy: String?
    private var panel: FloatingPanel?
    private var work: Task<Void, Never>?
    var showing: Bool { panel != nil }

    /// OCR doesn't keep the selection tool open. A late result must never overwrite
    /// a newer copy, even if the user switches applications while Vision is busy.
    func read(_ crop: CGImage, report: ((String, String) -> Void)?) {
        cancel()
        let original = NSPasteboard.general.changeCount
        guard let screen = NSScreen.atPointer else { return }
        let frame = screen.visibleFrame
        let box = FloatingPanel.frameAround(
            CGPoint(x: frame.midX, y: frame.maxY - 60),
            size: CGSize(width: 464, height: 96), on: screen)
        let panel = FloatingPanel(frame: box, interactive: true)
        self.panel = panel
        panel.host(ReadingNotice(reader: self))
        panel.show()
        work = Task { [weak self] in
            do {
                let text = try await Pixels.text(in: crop)
                try Task.checkCancellation()
                guard let self else { return }
                if text.isEmpty {
                    self.cancel()
                    report?("text.viewfinder", "No text found")
                } else if Self.copy(text, to: .general, ifUnchanged: original) {
                    self.cancel()
                    report?("text.viewfinder", "Copied text")
                } else {
                    self.pendingCopy = text
                    try await Task.sleep(for: .seconds(60))
                    if !Task.isCancelled { self.cancel() }
                }
            } catch {
                if !Task.isCancelled {
                    self?.cancel()
                    report?("exclamationmark.circle", "Couldn’t read the text")
                }
            }
        }
    }

    static func copy(_ text: String, to board: NSPasteboard, ifUnchanged count: Int? = nil) -> Bool {
        if let count, board.changeCount != count { return false }
        board.clearContents()
        return board.setString(text, forType: .string)
    }

    func confirm() {
        if let pendingCopy, Self.copy(pendingCopy, to: .general) { cancel() }
    }

    func cancel() {
        work?.cancel()
        work = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        pendingCopy = nil
    }
}

struct ReadingNotice: View {
    let reader: TextReadout
    var body: some View {
        HStack(spacing: 13) {
            if reader.pendingCopy == nil {
                ProgressView().controlSize(.small)
                Text("Reading text on this Mac…")
                Button("Cancel") { reader.cancel() }.buttonStyle(AccentButton())
            } else {
                Image(systemName: "text.viewfinder").foregroundStyle(Color.iris)
                Text("Your clipboard changed.")
                Button("Copy text") { reader.confirm() }.buttonStyle(AccentButton(primary: true))
                Button {
                    reader.cancel()
                } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(.plain).accessibilityLabel("Dismiss")
            }
        }.font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Color.panel, in: Capsule()).shadow(color: .black.opacity(0.2), radius: 10, y: 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
