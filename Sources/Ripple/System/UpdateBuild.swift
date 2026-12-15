import Foundation

/// Builds in a fresh private directory. The user's working tree, Git config
/// and private signing key are never copied into an update.
struct UpdateBuild: Sendable {
    let root: URL
    let app: URL
    let identifier: String
    let release: UpdateRelease
    var source: URL { root.appendingPathComponent("Ripple") }

    init(app: URL, identifier: String, release: UpdateRelease) {
        self.app = app
        self.identifier = identifier
        self.release = release
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RippleUpdate-" + UUID().uuidString)
    }

    private func run(_ command: String, _ args: [String], from folder: URL) throws -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: command)
        task.arguments = args
        task.currentDirectoryURL = folder
        task.qualityOfService = .utility
        task.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(),
            "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
            "RIPPLE_INSTALL_DIR": app.deletingLastPathComponent().path,
        ]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus
    }

    func prepare(_ archive: Data, publicKey: Data) throws {
        try release.verifyArchive(archive)
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let zip = root.appendingPathComponent("source.zip")
        try archive.write(to: zip)
        guard try run("/usr/bin/ditto", ["-x", "-k", zip.path, root.path], from: root) == 0 else {
            throw UpdateFailure.unverified
        }
        let plist = try Data(contentsOf: source.appendingPathComponent("Resources/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        else { throw UpdateFailure.unverified }
        try release.verifyMetadata(info, key: publicKey)
        try identifier.write(to: source.appendingPathComponent(".ripple-bundle-id"), atomically: true, encoding: .utf8)
        guard
            try run("/usr/bin/nice", ["-n", "15", "/bin/zsh", "-f", "Scripts/build.sh", "--staged"], from: source) == 0
        else { throw UpdateFailure.build }
        let staged = source.appendingPathComponent(".build/package/Ripple.app")
        guard let bundle = Bundle(url: staged), bundle.bundleIdentifier == identifier, let built = bundle.infoDictionary
        else { throw UpdateFailure.build }
        try release.verifyMetadata(built, key: publicKey)
    }

    func apply(pid: Int32, previousBuild: Int) throws -> Int32 {
        try run(
            "/bin/zsh",
            ["-f", "Scripts/install.sh", "--apply-staged", String(pid), String(previousBuild), String(release.build)],
            from: source)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}
