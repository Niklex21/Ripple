// Invoked by install.sh after it verifies both signed bundles. Do not
// prompt for privacy permissions, request admin rights or force-quit.
import AppKit
import Darwin
import Foundation

func require(_ condition: Bool, _ reason: String) {
    if !condition {
        FileHandle.standardError.write(Data((reason + "\n").utf8))
        exit(1)
    }
}

@discardableResult
func run(_ executable: String, _ arguments: [String]) -> (ok: Bool, output: String) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: executable)
    task.arguments = arguments
    let pipe = Pipe()
    task.standardOutput = pipe
    do { try task.run() } catch { return (false, "") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    return (task.terminationStatus == 0, String(decoding: data, as: UTF8.self))
}

func waitUntil(_ condition: () -> Bool) -> Bool {
    let stop = Date(timeIntervalSinceNow: 8)
    while !condition(), Date() < stop {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
    }
    return condition()
}

func idle(_ app: NSRunningApplication) -> Bool {
    guard app.activationPolicy == .accessory, !app.isActive, NSEvent.pressedMouseButtons == 0,
        let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]]
    else { return false }
    for entry in windows where entry[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier {
        guard let bounds = entry[kCGWindowBounds as String] as? [String: Any],
            let size = CGRect(dictionaryRepresentation: bounds as CFDictionary)
        else { return false }
        if size.width > 48 && size.height > 40 { return false }
    }
    return true
}

require(CommandLine.arguments.count == 6, "Run Scripts/install.sh from the project directory.")
let destination = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let staged = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
let bundleID = CommandLine.arguments[3]
let automatic = CommandLine.arguments[4] == "automatic"
let restart = automatic || CommandLine.arguments[4] == "restart"
let files = FileManager.default
let program = destination.appendingPathComponent("Contents/MacOS/Ripple")
let label = bundleID + ".session"
let service = "gui/\(getuid())/\(label)"
let job = "Contents/Library/LaunchAgents/\(label).plist"
let installed = files.fileExists(atPath: destination.path)
require(
    destination.lastPathComponent == "Ripple.app" && staged.lastPathComponent == "Ripple.app"
        && staged.deletingLastPathComponent().lastPathComponent.hasPrefix(".Ripple-install.")
        && destination.deletingLastPathComponent() == staged.deletingLastPathComponent().deletingLastPathComponent(),
    "Unexpected staging folder.")
require(
    Bundle(url: staged)?.bundleIdentifier == bundleID
        && files.fileExists(atPath: staged.appendingPathComponent(job).path), "Invalid staging bundle.")
require(!installed || Bundle(url: destination)?.bundleIdentifier == bundleID, "Different app at destination.")

// When the app starts its own installer, AppKit can report the parent as
// running until the installer itself exits. Signal 0 only tests existence.
func exists(_ pid: pid_t) -> Bool {
    pid > 0 && (kill(pid, 0) == 0 || errno != ESRCH)
}

func residents() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
        !$0.isTerminated && $0.activationPolicy != .prohibited && exists($0.processIdentifier)
    }
}

func refreshRegistration() {
    try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
    let register =
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if files.isExecutableFile(atPath: register) { run(register, ["-f", destination.path]) }
}

func waitForApp() -> Bool {
    if waitUntil({
        let apps = residents()
        return apps.count == 1 && apps[0].executableURL?.standardizedFileURL == program
            && apps[0].isFinishedLaunching
    }) {
        return true
    }
    // A fresh process can query Launch Services independently of any stale
    // NSRunningApplication instances retained in the installer.
    let report = run(program.path, ["--login", "status"])
    return report.ok
        && report.output.split(separator: "\n").contains { line in
            let parts = line.split(separator: " ", maxSplits: 5)
            guard line.hasPrefix("Ripple process: "), parts.count == 6, let pid = Int32(parts[2]),
                parts[5] == destination.path
            else { return false }
            return exists(pid)
        }
}

// SMAppService may still be removing the old job after unregister returns.
// Avoid immediately registering against the stale executable.
func unregisterEnabledService() {
    require(
        run(program.path, ["--login", "status"]).output.hasPrefix("Login service: enabled\n") && residents().isEmpty,
        "Ripple’s login setting or running state changed. Check the app before trying again.")
    require(run(program.path, ["--login", "disable"]).ok, "Could not refresh the existing login registration.")
    _ = waitUntil { !run("/bin/launchctl", ["print", service]).ok }
}

func registerService() {
    require(run(program.path, ["--login", "enable"]).ok, "Check Ripple in Login Items & Extensions.")
}

func exchange() -> Bool {
    renamex_np(
        destination.appendingPathComponent("Contents").path,
        staged.appendingPathComponent("Contents").path, UInt32(RENAME_SWAP)) == 0
}

let instances = residents()
let running = instances.first
if automatic {
    let env = ProcessInfo.processInfo.environment
    guard let pid = Int32(env["RIPPLE_UPDATE_PID"] ?? ""), pid > 0,
        running?.processIdentifier == pid,
        let old = Int(env["RIPPLE_OLD_BUILD"] ?? ""), let new = Int(env["RIPPLE_NEW_BUILD"] ?? ""), new > old,
        Bundle(url: destination)?.infoDictionary?["CFBundleVersion"] as? String == String(old),
        Bundle(url: staged)?.infoDictionary?["CFBundleVersion"] as? String == String(new)
    else { exit(1) }
    // Finish the exchange even when launchd cleans up the old app's process group.
    if getpgrp() == getpgid(pid) { require(setpgid(0, 0) == 0, "Cannot isolate the installer.") }
}
if let running {
    require(
        restart && instances.count == 1 && running.executableURL?.standardizedFileURL == program && idle(running),
        "Quit Ripple first, or close its windows and use --restart for an idle menu bar copy.")
}

let status = installed ? run(program.path, ["--login", "status"]) : (ok: true, output: "")
require(status.ok && (!installed || status.output.hasPrefix("Login service: ")), "Could not read login settings.")
let enabled = status.output.hasPrefix("Login service: enabled\n")
let wasAdHoc = CommandLine.arguments[5] == "adhoc"
let jobChanged =
    installed
    && !files.contentsEqual(
        atPath: destination.appendingPathComponent(job).path,
        andPath: staged.appendingPathComponent(job).path)
let refreshService = enabled && (jobChanged || wasAdHoc)

func restorePreviousSession() {
    guard running != nil, residents().isEmpty else { return }
    if enabled {
        run("/bin/launchctl", ["kickstart", service])
    } else {
        run("/usr/bin/open", ["-gj", destination.path, "--args", "--background"])
    }
}

if let running {
    let pid = running.processIdentifier
    require(
        idle(running) && exists(pid) && running.terminate() && waitUntil { !exists(pid) },
        "Could not quit Ripple normally. The installed app is unchanged.")
}
require(residents().isEmpty, "Another copy of Ripple is running. The installed app is unchanged.")
if installed {
    do {
        try Data().write(to: staged.deletingLastPathComponent().appendingPathComponent(".exchanging"))
    } catch {
        restorePreviousSession()
        throw error
    }
    if refreshService { unregisterEnabledService() }
    guard exchange() else {
        if refreshService { registerService() } else { restorePreviousSession() }
        require(false, "Could not exchange app contents. The previous files are intact.")
        exit(1)
    }
} else {
    try files.moveItem(at: staged, to: destination)
}

if !run("/usr/bin/codesign", ["--verify", "--deep", "--strict", destination.path]).ok {
    if installed && exchange() {
        refreshRegistration()
        if refreshService { registerService() } else { restorePreviousSession() }
    }
    require(false, "Installed signature check failed. Check the previous copy and staging folder.")
}
if enabled || running != nil { refreshRegistration() }

// Preserve the registration for routine updates. An enabled login item
// doesn't guarantee that launchd can start the new executable.
if refreshService {
    registerService()
} else if running != nil {
    if enabled {
        run("/bin/launchctl", ["kickstart", service])
    } else {
        require(
            run("/usr/bin/open", ["-gj", destination.path, "--args", "--background"]).ok, "Could not reopen Ripple.")
    }
}
if running != nil || refreshService {
    // On some releases the previous executable's hash can remain cached
    // even after registration. Retry once, only for a previously enabled,
    // still enabled service with no running instance. Never force quit.
    if !waitForApp() && enabled && residents().isEmpty {
        print("Refreshing the stale login item for the new build.")
        unregisterEnabledService()
        refreshRegistration()
        registerService()
    }
    require(
        waitForApp(),
        "Ripple did not restart. The previous contents remain in the staging folder.")
    print("Verified that the installed copy is running.")
}
if enabled || running != nil {
    let current = run(program.path, ["--login", "status"])
    require(current.ok, "Could not check the updated app’s status.")
    if enabled {
        require(current.output.hasPrefix("Login service: enabled\n"), "Check the login setting in Ripple.")
    }
    // Report readiness from the resident process. The installer's own
    // Accessibility permission says nothing about the menu bar app.
    if let live = current.output.split(separator: "\n").first(where: { $0.hasPrefix("Live gestures: ") }) {
        print(live)
        if live == "Live gestures: Needs Accessibility" {
            print("Allow the installed Ripple in System Settings → Privacy & Security → Accessibility.")
        }
    }
}
