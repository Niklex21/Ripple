// Minimal windowless app for verify-restart.sh. No login item or input taps.
import AppKit
import Foundation
guard let id = Bundle.main.bundleIdentifier, id.hasPrefix("io.github.Niklex21.RippleFixture.") else { exit(1) }
guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { exit(1) }
let folder = Bundle.main.bundleURL.deletingLastPathComponent()
func record(_ value: String) {
    try? value.write(to: folder.appendingPathComponent("start-" + version), atomically: true, encoding: .utf8)
}
if CommandLine.arguments.contains("--login") {
    print("Login service: disabled")
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: id)
    where app.processIdentifier != getpid() {
        print("Ripple process:", app.processIdentifier, "menu-bar background", app.bundleURL?.path ?? "-")
    }
    exit(0)
}
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let launch = Process()
let log = try FileHandle(forWritingTo: folder.appendingPathComponent("run.log"))
DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
    record("PID \(getpid()) version \(version)")
    if version == "1" {
        launch.executableURL = URL(fileURLWithPath: "/bin/zsh")
        launch.currentDirectoryURL = folder
        launch.arguments = ["-f", "Scripts/install.sh", "--apply-staged", String(getpid()), "1", "2"]
        launch.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
            "RIPPLE_INSTALL_DIR": folder.path, "USER": NSUserName(),
        ]
        launch.standardInput = FileHandle.nullDevice
        launch.standardError = log
        launch.standardOutput = log
        do { try launch.run() } catch { application.terminate(nil) }
    } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { application.terminate(nil) }
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { application.terminate(nil) }
application.run()
