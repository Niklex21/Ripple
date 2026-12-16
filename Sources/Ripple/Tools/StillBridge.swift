import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Still owns the imported copy. Ripple only stages the selected pixels long
/// enough for a cold launch, without modifying the clipboard or Still's store.
@MainActor
enum StillBridge {
    static let shelfURL = URL(string: "still://shelf")!
    static var application: URL? {
        let directories = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        return directories.map { $0.appendingPathComponent("Still.app") }.first { url in
            guard let bundle = Bundle(url: url),
                bundle.executableURL?.lastPathComponent == "Still",
                let types = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
            else { return false }
            return types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains("still") == true }
        }
    }

    private static func open(_ url: URL, app: URL, activate: Bool) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = activate
        config.addsToRecentItems = false
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
    }

    static func shelf() async throws {
        guard let app = application else { throw CocoaError(.fileNoSuchFile) }
        try await open(shelfURL, app: app, activate: true)
    }

    static func send(_ image: CGImage) async throws {
        guard let app = application else { throw CocoaError(.fileNoSuchFile) }
        let url = try await Task.detached(priority: .userInitiated) { try stage(image) }.value
        do {
            try await open(url, app: app, activate: false)
        } catch {
            remove(url)
            throw error
        }
        // Launch Services acknowledges delivery before the importer necessarily
        // finishes reading. Give Still time to finish even on its first launch.
        Task {
            try? await Task.sleep(for: .seconds(60))
            remove(url)
        }
    }

    nonisolated private static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Ripple-Frames", isDirectory: true)
    }

    nonisolated static func stage(_ image: CGImage) throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let name = Date().formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
        let url = directory.appendingPathComponent("Ripple Frame " + name + ".png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else {
            remove(url)
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            remove(url)
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    nonisolated static func remove(_ url: URL) {
        let directory = url.deletingLastPathComponent()
        guard directory.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
            UUID(uuidString: directory.lastPathComponent) != nil,
            url.lastPathComponent.hasPrefix("Ripple Frame "), url.pathExtension == "png"
        else { return }
        try? FileManager.default.removeItem(at: url)
        _ = rmdir(directory.path)
    }

    nonisolated static func cleanExpired() {
        let manager = FileManager.default
        guard let folders = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            guard let values = try? folder.resourceValues(forKeys: [.isSymbolicLinkKey, .creationDateKey]),
                values.isSymbolicLink == false, let created = values.creationDate, created.timeIntervalSinceNow < -60,
                let urls = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            else { continue }
            for url in urls { remove(url) }
        }
    }
}
