import CoreGraphics
import Foundation
import os

/// Handles the small part of pointer control that must not wait for SwiftUI,
/// CoreAudio or a display brightness write on the application run loop.
/// State contains only the current anchor, never a trail of user positions.
final class PointerMotion: Sendable {
    struct Driver: Sendable {
        let connect: @Sendable (Bool) -> Bool
        let warp: @Sendable (CGPoint) -> Bool
        static let quartz = Driver(
            connect: { CGAssociateMouseAndMouseCursorPosition($0 ? 1 : 0) == .success },
            warp: { CGWarpMouseCursorPosition($0) == .success })
    }

    struct Result: Equatable, Sendable {
        var detached = false
        var intercepted = false
        var warpFailed = false
        var expired = false
    }

    private struct Session {
        var point: CGPoint?
        var started: UInt64 = 0
        var deadline: UInt64 = 0
        var detached = false
        var confirmed = false
        var report = Result()
        // A hardware event generated before lift can be delivered just after it.
        var released: UInt64 = 0
        var tail: CGPoint?
        var generation: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: Session())
    private let driver: Driver
    private let clock: @Sendable () -> UInt64
    private let watchdog: Bool
    private static let lease: UInt64 = 550_000_000
    private static let drain: UInt64 = 35_000_000

    init(
        driver: Driver = .quartz, clock: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        watchdog: Bool = true
    ) {
        self.driver = driver
        self.clock = clock
        self.watchdog = watchdog
    }

    /// A possible edge only reserves movement. Disconnect the device from the
    /// pointer after an action is recognized, if WindowServer allows it for
    /// the current app. Hardware motion filtering also works in the background.
    func hold(at point: CGPoint, confirmed: Bool) {
        guard point.x.isFinite, point.y.isFinite else { return }
        let now = clock()
        let timer = state.withLock { s -> UInt64? in
            let starting = s.point == nil
            if starting {
                s.generation &+= 1
                s.point = point
                s.started = now
                s.tail = nil
                s.report = Result()
            }
            s.deadline = now &+ Self.lease
            if confirmed && !s.confirmed {
                s.confirmed = true
                s.detached = driver.connect(false)
                s.report.detached = s.detached
                // Apply the original position even if a concurrent location
                // sample still reflects a pending, not-yet-displayed event.
                if !driver.warp(point) { s.report.warpFailed = true }
            }
            return starting ? s.generation : nil
        }
        if watchdog, let timer { schedule(timer, delay: Self.lease) }
    }

    /// This runs independently of the main thread. Never let a delayed action
    /// or lost lift leave the user with a disconnected pointing device.
    private func schedule(_ generation: UInt64, delay: UInt64) {
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + .nanoseconds(Int(delay))) {
            [weak self] in
            guard let self else { return }
            let remaining = self.expireIfNecessary(generation: generation)
            if let remaining { self.schedule(generation, delay: remaining) }
        }
    }

    @discardableResult func expireIfNecessary(generation: UInt64? = nil) -> UInt64? {
        let now = clock()
        return state.withLock { s in
            guard s.point != nil, generation == nil || s.generation == generation else { return nil }
            if now < s.deadline { return s.deadline - now }
            s.report.expired = true
            release(&s, now: now, drain: false)
            return nil
        }
    }

    var holding: Bool { state.withLock { $0.point != nil } }

    /// The event tap only calls this for untagged mouse movement. A returning
    /// true consumes the event. Do not depend on a second, possibly stale query
    /// of the cursor position inside the tap.
    func intercept(timestamp: UInt64) -> Bool {
        let now = clock()
        return state.withLock { s in
            if let point = s.point {
                guard now < s.deadline else {
                    s.report.expired = true
                    release(&s, now: now, drain: false)
                    return false
                }
                s.report.intercepted = true
                if !driver.warp(point) { s.report.warpFailed = true }
                return true
            }
            if let point = s.tail {
                guard now <= s.released &+ Self.drain, timestamp <= s.released else {
                    s.tail = nil
                    return false
                }
                if timestamp >= s.started {
                    _ = driver.warp(point)
                    return true
                }
            }
            return false
        }
    }

    @discardableResult func end(drain: Bool = false) -> Result {
        let now = clock()
        return state.withLock { s in
            if s.point != nil { release(&s, now: now, drain: drain) } else if !drain { s.tail = nil }
            return s.report
        }
    }

    private func release(_ s: inout Session, now: UInt64, drain: Bool) {
        s.tail = drain && s.confirmed ? s.point : nil
        s.released = now
        if drain, s.confirmed, let point = s.point, !driver.warp(point) { s.report.warpFailed = true }
        if s.detached {
            // This must be balanced even on app changes, timeout or tap loss.
            if !driver.connect(true) { _ = driver.connect(true) }
        }
        s.point = nil
        s.confirmed = false
        s.detached = false
    }

    deinit { _ = end() }
}

/// A dedicated mouse-movement-only tap. Keys, buttons and scrolling are still
/// handled by EventGate in the session. If HID is unavailable the session tap
/// and frame corrections stay in place.
final class PointerMotionTap: Sendable {
    private struct Lifecycle {
        var port: CFMachPort?
        var loop: CFRunLoop?
        var running = false
    }
    private let lifecycle = OSAllocatedUnfairLock(uncheckedState: Lifecycle())
    let motion: PointerMotion
    init(_ motion: PointerMotion) { self.motion = motion }

    var running: Bool {
        lifecycle.withLockUnchecked { s in
            guard let port = s.port else { return false }
            return s.running && CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
        }
    }

    func start() {
        let start = lifecycle.withLockUnchecked { s in
            guard !s.running else { return false }
            s.running = true
            return true
        }
        if start { Thread.detachNewThread { [self] in run() } }
    }

    private func run() {
        Thread.current.name = "Ripple pointer motion"
        Thread.current.qualityOfService = .userInteractive
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            let instance = Unmanaged<PointerMotionTap>.fromOpaque(context).takeUnretainedValue()
            return instance.accept(type, event) ? .passUnretained(event) : nil
        }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: CGEventMask(1) << CGEventType.mouseMoved.rawValue, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0), let loop = CFRunLoopGetCurrent()
        else {
            lifecycle.withLockUnchecked { $0.running = false }
            return
        }
        defer {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            CFRunLoopRemoveSource(loop, source, .commonModes)
            lifecycle.withLockUnchecked { $0 = Lifecycle() }
        }
        let installed = lifecycle.withLockUnchecked { s in
            guard s.running else { return false }
            s.loop = loop
            s.port = tap
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            return true
        }
        guard installed else { return }
        // The run loop is woken only by movement and explicit shutdown.
        CFRunLoopRun()
    }

    func accept(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            motion.end()
            enableIfNeeded()
            return true
        }
        guard type == .mouseMoved, event.getIntegerValueField(.eventSourceUserData) != InputSender.tag else {
            return true
        }
        return !motion.intercept(timestamp: event.timestamp)
    }

    private func enableIfNeeded() {
        lifecycle.withLockUnchecked { s in
            if s.running, let port = s.port { CGEvent.tapEnable(tap: port, enable: true) }
        }
    }

    func stop() {
        lifecycle.withLockUnchecked { s in
            s.running = false
            if let port = s.port { CGEvent.tapEnable(tap: port, enable: false) }
            if let loop = s.loop {
                CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
                CFRunLoopWakeUp(loop)
            }
        }
    }
}
