import AppKit
import RippleCore
import os

/// One reusable device for the lifetime of the menu bar application.
@MainActor
final class TouchSource {
    private typealias Handle = UnsafeMutableRawPointer
    private typealias Start = @convention(c) (Handle, Int32) -> Int32
    private typealias Stop = @convention(c) (Handle) -> Int32
    private typealias Check = @convention(c) (Handle) -> Bool
    private typealias Frame = @convention(c) (Handle?, UnsafeRawPointer?, Int32, Double, Int32) -> Void
    private typealias Register = @convention(c) (Handle, Frame) -> Void

    private static let library = DynamicLibrary("MultitouchSupport")
    private static weak var current: TouchSource?
    // Snapshot at touch-down, before the potentially busy UI queue. The
    // callback discards this value after delivering the first frame.
    nonisolated private static let waitingForTouch = OSAllocatedUnfairLock(initialState: true)
    private(set) var contactPosition: CGPoint?
    private let startDevice = library.load("MTDeviceStart", Start.self)
    private let stopDevice = library.load("MTDeviceStop", Stop.self)
    private let running = library.load("MTDeviceIsRunning", Check.self)
    private let register = library.load("MTRegisterContactFrameCallback", Register.self)
    private let unregister = library.load("MTUnregisterContactFrameCallback", Register.self)
    private var device: Handle?
    private var startedAt = 0.0
    private var invalidFrames = 0
    private(set) var active = false
    private(set) var builtIn = false
    var operational: Bool {
        guard active, let device else { return false }
        return running?(device) ?? true
    }
    var onFrame: (([Contact], Double) -> Void)?
    var onError: ((String) -> Void)?

    private static let callback: Frame = { _, raw, length, _, _ in
        let now = ProcessInfo.processInfo.systemUptime
        let n = Int(length)
        let points: [Contact]?
        if n == 0 {
            points = []
        } else if let raw, (1...16).contains(n) {
            let bytes = UnsafeRawBufferPointer(start: raw, count: n * ContactDecoder.stride)
            points = ContactDecoder.decode(bytes, count: n)
        } else {
            points = nil
        }
        let first = waitingForTouch.withLock { idle in
            let start = idle && points?.isEmpty == false
            idle = points?.isEmpty ?? true
            return start
        }
        let position = first ? CGEvent(source: nil)?.location : nil
        DispatchQueue.main.async {
            guard let receiver = current, receiver.active, now >= receiver.startedAt else { return }
            guard let points else {
                receiver.invalidFrames += 1
                if receiver.invalidFrames >= 6 { receiver.stop() }
                receiver.onError?("Unrecognized contact data")
                return
            }
            receiver.invalidFrames = 0
            receiver.contactPosition = position
            receiver.onFrame?(points, now)
            receiver.contactPosition = nil
        }
    }

    @discardableResult func start() -> Bool {
        if active { return true }
        guard let register, unregister != nil, stopDevice != nil, let startDevice else {
            onError?("The trackpad service is unavailable on this version of macOS.")
            return false
        }
        if device == nil {
            let create = Self.library.load("MTDeviceCreateDefault", (@convention(c) () -> Handle?).self)
            device = create?()
        }
        guard let device else { onError?("No compatible trackpad found."); return false }
        builtIn = Self.library.load("MTDeviceIsBuiltIn", Check.self)?(device) ?? false
        startedAt = ProcessInfo.processInfo.systemUptime
        invalidFrames = 0
        Self.waitingForTouch.withLock { $0 = true }
        Self.current = self
        active = true
        register(device, Self.callback)
        let code = startDevice(device, 0)
        if !(running?(device) ?? (code == 0)) {
            stop()
            onError?("Couldn’t start the trackpad. Try reconnecting it.")
        }
        return active
    }

    func stop() {
        if let device, active {
            active = false
            unregister?(device, Self.callback)
            _ = stopDevice?(device)
        }
        Self.current = nil
    }
}

final class DynamicLibrary {
    private let handle: UnsafeMutableRawPointer?
    init(_ name: String) {
        handle = dlopen("/System/Library/PrivateFrameworks/\(name).framework/\(name)", RTLD_LOCAL | RTLD_LAZY)
    }
    func load<T>(_ name: String, _ type: T.Type) -> T? {
        guard let handle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: type)
    }
}
