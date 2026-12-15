import AppKit
import RippleCore

@MainActor
enum HardwareReport {
    static func run() {
        print("System version", ProcessInfo.processInfo.operatingSystemVersionString)
        let source = TouchSource()
        var invalid = 0, frames = 0, multi = 0
        source.onError = { message in
            invalid += 1; if invalid == 1 { print(message) }
        }
        source.onFrame = { contacts, _ in
            frames += 1; if contacts.count > 1 { multi += 1 }
        }
        print("Contact source", source.start() ? "running" : "unavailable", source.builtIn ? "built-in" : "")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        source.stop()
        print("Frame count", frames, "multi-contact", multi, "invalid", invalid)
        print("Can control apps", AXIsProcessTrusted())
        print("Audio readable", SpeakerLevel.current()?.read() != nil)
        print("Output mute supported", SpeakerLevel.muteState() != nil)
        print("Key backlight readable", KeyLevel()?.read() != nil)
        let display = DynamicLibrary("DisplayServices")
        var value = Float.nan
        if let get = display.load(
            "DisplayServicesGetBrightness", (@convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32).self)
        {
            print("Display readable", get(CGMainDisplayID(), &value) == 0 && value.isFinite)
        }
    }
}
