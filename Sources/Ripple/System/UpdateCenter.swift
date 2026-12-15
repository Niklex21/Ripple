import AppKit
import Observation

@MainActor @Observable
final class UpdateCenter {
    static let preference = "Ripple.automaticUpdates"
    static let lastCheck = "Ripple.updateChecked"
    static let lastBuild = "Ripple.updateCheckedBuild"
    static let statusKey = "Ripple.updateStatus"
    static let interval: TimeInterval = 12 * 60 * 60
    static let retry: TimeInterval = 60 * 60

    private let defaults: UserDefaults?
    private let localBuild: Int
    private let key: Data?
    let supported: Bool
    private(set) var automatic: Bool
    private(set) var message: String {
        didSet { defaults?.set("\(getpid()) " + message, forKey: Self.statusKey) }
    }
    private(set) var busy = false
    private(set) var installing = false
    private var available: UpdateRelease?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored var isIdle: () -> Bool = { false }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let info = Bundle.main.infoDictionary ?? [:]
        localBuild = Int(info["CFBundleVersion"] as? String ?? "") ?? 0
        key = Data(base64Encoded: info["RippleUpdatePublicKey"] as? String ?? "")
        supported = defaults == nil || (info["RippleCanUpdate"] as? Bool == true && localBuild > 0 && key?.count == 32)
        automatic = supported && (defaults?.bool(forKey: Self.preference) ?? true)
        message =
            supported
            ? "Checks GitHub every 12 hours and installs signed releases while idle."
            : "Install with a signing identity to enable automatic updates."
        if supported && !automatic { message = "Automatic updates are off. You can still check manually." }
    }

    var canInstall: Bool { available != nil && !busy }

    static func delay(now: Date, checked: Date?, build: Int, lastBuild: Int) -> TimeInterval {
        guard let checked, lastBuild == build else { return 0 }
        let elapsed = now.timeIntervalSince(checked)
        return elapsed < 0 ? 0 : max(0, interval - elapsed)
    }

    func start() {
        guard let defaults, automatic else { return }
        let checked = defaults.object(forKey: Self.lastCheck) as? Date
        let delay = Self.delay(
            now: Date(), checked: checked, build: localBuild, lastBuild: defaults.integer(forKey: Self.lastBuild))
        if delay > 0, let checked { showCurrent(checked) }
        schedule(in: max(10, delay))
    }

    func stop() {
        work?.cancel()
        work = nil
    }

    func setAutomatic(_ value: Bool) {
        guard supported, !installing, value != automatic else { return }
        stop()
        automatic = value
        defaults?.set(value, forKey: Self.preference)
        busy = false
        available = nil
        if value { check() } else { message = "Automatic updates are off. You can still check manually." }
    }

    func performAction() {
        guard !busy else { return }
        check(install: canInstall)
    }

    func checkNow() {
        check()
    }

    private func showCurrent(_ date: Date) {
        message = "Up to date · Checked " + date.formatted(date: .abbreviated, time: .shortened)
    }

    private func schedule(in delay: TimeInterval) {
        guard automatic else { return }
        work = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .seconds(min(30, delay / 5))) } catch { return }
            self?.check()
        }
    }

    private func check(install: Bool = false) {
        guard supported, let key, let defaults, !busy else { return }
        stop()
        busy = true
        message = "Checking for signed releases…"
        work = Task { [weak self] in
            guard let self else { return }
            var next = Self.interval
            do {
                let data = try await UpdateTransport.fetch(UpdateRelease.feed, limit: 4096)
                let release = try UpdateRelease.verify(data, publicKey: key)
                try Task.checkCancellation()
                let checked = Date()
                if release.isNewer(than: localBuild) {
                    available = release
                    message = "Ripple \(release.version) is available."
                    if automatic || install { try await prepareAndInstall(release, key: key) }
                } else {
                    available = nil
                    defaults.set(checked, forKey: Self.lastCheck)
                    defaults.set(localBuild, forKey: Self.lastBuild)
                    showCurrent(checked)
                }
            } catch {
                guard !Task.isCancelled else { return }
                next = Self.retry
                message = ((error as? UpdateFailure) ?? .unavailable).message
            }
            guard !Task.isCancelled else { return }
            busy = false
            installing = false
            schedule(in: next)
        }
    }

    private func prepareAndInstall(_ release: UpdateRelease, key: Data) async throws {
        message = "Downloading Ripple \(release.version)…"
        let data = try await UpdateTransport.fetch(release.archiveURL, limit: 16 * 1024 * 1024)
        try Task.checkCancellation()
        let build = UpdateBuild(app: Bundle.main.bundleURL, identifier: BackgroundService.identifier, release: release)
        defer { build.cleanUp() }
        message = "Building \(release.version) on this Mac…"
        do {
            try await Task.detached(priority: .utility) { try build.prepare(data, publicKey: key) }.value
        } catch {
            throw (error as? UpdateFailure) ?? UpdateFailure.build
        }
        try Task.checkCancellation()
        message = "Update ready. Ripple will restart when its windows are closed and the trackpad is idle."
        while !isIdle() {
            try await Task.sleep(for: .seconds(10), tolerance: .seconds(2))
        }
        try Task.checkCancellation()
        installing = true
        message = "Installing Ripple \(release.version)…"
        let pid = getpid()
        let previous = localBuild
        // The installer runs independently and rechecks idleness. On success
        // it terminates this process normally and restarts the installed app.
        _ = try await Task.detached(priority: .utility) { try build.apply(pid: pid, previousBuild: previous) }.value
        throw UpdateFailure.install
    }
}
