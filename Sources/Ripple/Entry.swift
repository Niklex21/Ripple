import AppKit
import RippleCore

@main
@MainActor
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--probe") { HardwareReport.run(); return }
        if CommandLine.arguments.contains("--verify-ui") {
            do { try Verification.verifyControls() } catch { print(error); exit(1) }
            return
        }
        if CommandLine.arguments.count >= 3 && CommandLine.arguments[1] == "--render" {
            do { try Verification.render() } catch { print(error); exit(1) }
            return
        }
        if CommandLine.arguments.dropFirst().first == "--login" {
            do { exit(try BackgroundService.command(CommandLine.arguments.dropFirst(2).first ?? "status")) } catch {
                print("Login service error:", error as NSError); exit(1)
            }
        }
        let mode = LaunchMode(arguments: CommandLine.arguments)
        // When the user is already running a manual session, registering at
        // login must not create a second set of gesture handlers.
        if let resident = BackgroundService.residents.first {
            if mode.showsSettings, let url = resident.bundleURL {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            }
            return
        }
        let app = NSApplication.shared
        if mode == .background { app.setActivationPolicy(.accessory) }
        let delegate = AppDelegate(mode: mode)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
