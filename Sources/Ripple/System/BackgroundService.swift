import AppKit
import ServiceManagement

enum LaunchMode: Equatable {
    case manual, background

    init(arguments: [String]) {
        self = arguments.dropFirst().contains("--background") ? .background : .manual
    }
    var showsSettings: Bool { self == .manual }
}

enum LoginStatus: String, Equatable {
    case enabled, disabled, needsApproval, unavailable

    var explanation: String {
        switch self {
        case .enabled:
            "Starts quietly in the menu bar and restarts after a crash. Quit stops Ripple until the next login."
        case .disabled: "Start Ripple in the menu bar without opening this window."
        case .needsApproval: "Allow Ripple under Login Items & Extensions to start it in the background."
        case .unavailable: "Open the packaged Ripple app to manage automatic startup."
        }
    }
}

/// A healthy listener needs only an occasional check. A missing device or
/// approval at login gets fast initial retries and then backs off. No wakeups
/// are scheduled while paused, asleep or shutting down.
struct RecoverySchedule {
    private var retry: TimeInterval = 2
    mutating func delay(wanted: Bool, healthy: Bool) -> TimeInterval? {
        if !wanted || healthy {
            retry = 2
            return wanted ? 45 : nil
        }
        defer { retry = min(30, retry * 2) }
        return retry
    }
}

/// The service is registered per login session, with the app binary itself as
/// the job. launchd supervises it, so there's no second process polling for it.
/// Registration is always explicit. Never undo an opt-out in System Settings.
@MainActor
enum BackgroundService {
    static let identifier: String = {
        let bundle = Bundle.main
        if bundle.bundleURL.pathExtension == "app", bundle.executableURL?.lastPathComponent == "Ripple",
            let id = bundle.bundleIdentifier
        {
            return id
        }
        return "io.github.Niklex21.Ripple"
    }()
    static let label = identifier + ".session"
    static let file = label + ".plist"
    static var version: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        else { return "Dev" }
        return "\(version) (\(build))"
    }

    static var configuredService: SMAppService? {
        let bundle = Bundle.main
        guard bundle.bundleIdentifier == identifier,
            FileManager.default.fileExists(
                atPath: bundle.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/" + file).path)
        else { return nil }
        return SMAppService.agent(plistName: file)
    }

    static var status: LoginStatus {
        guard let service = configuredService else { return .unavailable }
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .needsApproval
        case .notRegistered: return .disabled
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    @discardableResult
    static func enable() throws -> LoginStatus {
        guard let service = configuredService else { throw CocoaError(.fileNoSuchFile) }
        switch service.status {
        case .enabled, .requiresApproval: break
        case .notRegistered, .notFound: try service.register()
        @unknown default: throw CocoaError(.featureUnsupported)
        }
        return status
    }

    static func manage() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static var residents: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            !$0.isTerminated && $0.processIdentifier != getpid() && $0.activationPolicy != .prohibited
        }
    }

    // Only the running PID and readiness are published. No application names,
    // input, or activity history are recorded. Discard any stale PID on read.
    private static let stateKey = "Ripple.session"
    private static let motionKey = "Ripple.motionCheck"

    /// One diagnostic status for this process, overwritten on change and
    /// cleared at exit. No locations, identifiers, counts or timestamps.
    static func publishEdgeCheck(_ result: PointerMotion.Result, hardware: Bool, steady: Bool, restored: Bool) {
        let status = [
            hardware ? "HID" : "session",
            result.detached ? "decoupled" : "coupled",
            result.intercepted ? "motion intercepted" : "no motion events",
            result.warpFailed ? "warp failed" : "warp accepted",
            result.expired ? "timed out" : steady ? "stable samples" : "drift corrected",
            restored ? "at anchor on lift" : "offset on lift",
        ].joined(separator: ", ")
        let value = String(getpid()) + " " + status
        if UserDefaults.standard.string(forKey: motionKey) != value {
            UserDefaults.standard.set(value, forKey: motionKey)
        }
    }
    static func publish(_ state: String?) {
        if let state {
            let value = String(getpid()) + " " + state
            if UserDefaults.standard.string(forKey: stateKey) != value {
                UserDefaults.standard.set(value, forKey: stateKey)
            }
        } else if stateForProcess(getpid()) != nil {
            UserDefaults.standard.removeObject(forKey: stateKey)
            UserDefaults.standard.removeObject(forKey: motionKey)
        }
    }

    // Immediately after a restart the process can exist before the new
    // session has propagated through UserDefaults. Only the status command
    // waits for it. The menu bar app never waits on its own publication.
    static func stateForProcess(
        _ pid: pid_t, waitForLaunch: Bool = false,
        read: () -> String? = { UserDefaults.standard.string(forKey: stateKey) }
    ) -> String? {
        let prefix = String(pid) + " "
        for attempt in 0...(waitForLaunch ? 15 : 0) {
            if attempt > 0 { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
            if let value = read(), value.hasPrefix(prefix) {
                return String(value.dropFirst(prefix.count))
            }
        }
        return nil
    }

    /// Used from the packaged executable for local setup and verification.
    /// No NSApplication, input tap, status item, or foreground window is started.
    static func command(_ verb: String) throws -> Int32 {
        switch verb {
        case "status": break
        case "enable": try enable()
        case "disable":
            if let service = configuredService, service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        default: print("Use --login status, enable or disable."); return 64
        }
        let result = status
        print("Login service:", result.rawValue)
        print("Ripple version:", version)
        let updates = UpdateCenter(defaults: .standard)
        print("Automatic updates:", updates.automatic ? "on" : "off")
        if let date = UserDefaults.standard.object(forKey: UpdateCenter.lastCheck) as? Date {
            print(
                "Last verified update check:", date, "build",
                UserDefaults.standard.integer(forKey: UpdateCenter.lastBuild))
        }
        for app in residents {
            print(
                "Ripple process:", app.processIdentifier, app.activationPolicy == .accessory ? "menu-bar" : "regular",
                app.isActive ? "foreground" : "background", app.bundleURL?.path ?? "")
            if let state = stateForProcess(app.processIdentifier, waitForLaunch: verb == "status") {
                print("Live gestures:", state)
            } else if verb == "status" {
                print("Live gestures: Waiting for Ripple")
            }
            let prefix = String(app.processIdentifier) + " "
            if let report = UserDefaults.standard.string(forKey: UpdateCenter.statusKey), report.hasPrefix(prefix) {
                print("Update status:", String(report.dropFirst(prefix.count)))
            }
            if let report = UserDefaults.standard.string(forKey: motionKey), report.hasPrefix(prefix) {
                print("Slider check:", String(report.dropFirst(prefix.count)))
            }
        }
        let settings = Model(defaults: .standard).prefs
        print("Saved gesture preference:", settings.enabled ? "enabled" : "paused")
        print("Keep pointer still:", settings.keepPointerStill ? "on" : "off")
        return verb == "enable" && result != .enabled ? 1 : 0
    }
}
