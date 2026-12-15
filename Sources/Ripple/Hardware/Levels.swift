import AppKit
import AudioToolbox
import CoreAudio
import RippleCore

struct SpeakerLevel: LevelControl {
    let device: AudioObjectID
    let selector: AudioObjectPropertySelector

    private static func outputID() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id: AudioObjectID = 0
        var size = UInt32(MemoryLayout.size(ofValue: id))
        guard
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
            id != 0
        else { return nil }
        return id
    }

    /// The output mute bit is independent of the scalar volume. It follows
    /// external changes and does not require a saved level across restarts.
    static func muteState() -> Bool? { outputMute(toggle: false) }
    static func toggleMute() -> Bool? { outputMute(toggle: true) }

    private static func outputMute(toggle: Bool) -> Bool? {
        guard let id = outputID() else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var writable = DarwinBoolean(false)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(id, &address),
            AudioObjectIsPropertySettable(id, &address, &writable) == noErr, writable.boolValue,
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
            size == MemoryLayout<UInt32>.size, outputID() == id
        else { return nil }
        if !toggle { return value != 0 }
        value = value == 0 ? 1 : 0
        guard AudioObjectSetPropertyData(id, &address, 0, nil, size, &value) == noErr else { return nil }
        return value != 0
    }

    static func current() -> SpeakerLevel? {
        guard let id = outputID() else { return nil }
        for option in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            let level = SpeakerLevel(device: id, selector: option)
            var a = level.address
            var flag = DarwinBoolean(false)
            if AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &flag) == noErr, flag.boolValue,
                level.read() != nil
            {
                return level
            }
        }
        return nil
    }
    private var address: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }
    func read() -> Double? {
        var a = address
        var v = Float(0)
        var n = UInt32(MemoryLayout<Float>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &n, &v) == noErr, v.isFinite else { return nil }
        return Double(v).limited(0...1)
    }
    func write(_ value: Double) -> Bool {
        var a = address, v = Float(value.limited(0...1))
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float>.size), &v) == noErr
    }
}

struct DisplayLevel: LevelControl {
    typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (UInt32, Float) -> Int32
    private let get: Get
    private let set: Set
    let id: CGDirectDisplayID

    init?(id: CGDirectDisplayID) {
        let library = DynamicLibrary("DisplayServices")
        guard let get = library.load("DisplayServicesGetBrightness", Get.self),
            let set = library.load("DisplayServicesSetBrightness", Set.self)
        else { return nil }
        self.init(id: id, get: get, set: set)
    }
    init(id: CGDirectDisplayID, get: @escaping Get, set: @escaping Set) {
        self.id = id
        self.get = get
        self.set = set
    }
    func read() -> Double? {
        var b = Float(0)
        guard get(id, &b) == 0, b.isFinite else { return nil }
        return Double(b).limited(0...1)
    }
    func write(_ value: Double) -> Bool { value.isFinite && set(id, Float(value.limited(0...1))) == 0 }
}

final class KeyLevel: LevelControl {
    typealias Get = @convention(c) (AnyObject, Selector, UInt64) -> Float
    typealias Set = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
    let client: NSObject
    let keyboardID: UInt64
    let get: Get
    let set: Set
    let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    init?() {
        let _ = DynamicLibrary("CoreBrightness")
        let copySelector = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
            let read = class_getInstanceMethod(type, getSelector),
            let write = class_getInstanceMethod(type, setSelector),
            method_getNumberOfArguments(read) == 3, method_getNumberOfArguments(write) == 4
        else { return nil }
        client = type.init()
        guard client.responds(to: copySelector),
            let ids = client.perform(copySelector)?.takeRetainedValue() as? [NSNumber],
            let id = ids.first
        else { return nil }
        keyboardID = id.uint64Value
        get = unsafeBitCast(method_getImplementation(read), to: Get.self)
        set = unsafeBitCast(method_getImplementation(write), to: Set.self)
    }
    func read() -> Double? {
        let value = Double(get(client, getSelector, keyboardID))
        return value.isFinite ? value.limited(0...1) : nil
    }
    func write(_ value: Double) -> Bool { set(client, setSelector, Float(value.limited(0...1)), keyboardID) }
}
