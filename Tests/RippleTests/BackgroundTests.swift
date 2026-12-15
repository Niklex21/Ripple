import AppKit
import Testing
@testable import Ripple

@MainActor
struct BackgroundTests {
    @Test func quietOnlyWhenRequested() {
        #expect(LaunchMode(arguments: ["Ripple"]).showsSettings)
        #expect(LaunchMode(arguments: ["Ripple", "-psn_0_1"]).showsSettings)
        #expect(!LaunchMode(arguments: ["Ripple", "--background"]).showsSettings)
        #expect(!LaunchMode(arguments: ["Ripple", "-psn_0_1", "--background"]).showsSettings)
        #expect(LaunchMode(arguments: ["--background"]).showsSettings)
    }

    @Test func noRecoveryWhenPausedAndBoundedRetriesOtherwise() {
        var policy = RecoverySchedule()
        #expect(policy.delay(wanted: false, healthy: true) == nil)
        for expected: TimeInterval in [2, 4, 8, 16, 30, 30, 30] {
            #expect(policy.delay(wanted: true, healthy: false) == expected)
        }
        #expect(policy.delay(wanted: true, healthy: true) == 45)
        #expect(policy.delay(wanted: true, healthy: false) == 2)
        #expect(policy.delay(wanted: false, healthy: false) == nil)
        #expect(policy.delay(wanted: true, healthy: false) == 2)
    }

    @Test func statusWaitsForNewSessionAndRejectsStaleProcessIDs() {
        var reports = ["171 Enabled", "17 Needs Accessibility"].makeIterator()
        let result = BackgroundService.stateForProcess(17, waitForLaunch: true) { reports.next() }
        #expect(result == "Needs Accessibility")
        #expect(BackgroundService.stateForProcess(17) { "18 Enabled" } == nil)
        #expect(BackgroundService.stateForProcess(17) { nil } == nil)
        #expect(BackgroundService.stateForProcess(17) { "17 Enabled" } == "Enabled")
    }

    @Test func bundledServiceRunsOnlyForLoggedInUserAndHonorsQuit() throws {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        func plist(_ name: String) throws -> [String: Any] {
            let data = try Data(contentsOf: base.appendingPathComponent(name))
            return try #require(
                PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
        }
        let info = try plist("Info.plist"), service = try plist(BackgroundService.file)
        let exe = try #require(info["CFBundleExecutable"] as? String)
        #expect(info["CFBundleIdentifier"] as? String == BackgroundService.identifier)
        #expect(info["LSUIElement"] as? Bool == true)
        #expect(info["NSSupportsAutomaticTermination"] as? Bool == false)
        #expect(info["NSSupportsSuddenTermination"] as? Bool == false)
        #expect(info["LSMultipleInstancesProhibited"] as? Bool == true)
        #expect(service["Label"] as? String == BackgroundService.label)
        #expect(service["BundleProgram"] as? String == "Contents/MacOS/" + exe)
        #expect(service["LimitLoadToSessionType"] as? String == "Aqua")
        #expect(service["RunAtLoad"] as? Bool == true)
        #expect(service["KeepAlive"] as? [String: Bool] == ["SuccessfulExit": false])
        #expect(service["ThrottleInterval"] as? Int == 15)
        let args = try #require(service["ProgramArguments"] as? [String])
        #expect(args == [exe, "--background"])
        #expect(!LaunchMode(arguments: args).showsSettings)
    }
}
