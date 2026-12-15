import AppKit
import ApplicationServices
import RippleCore

/// Fixed events from the Spotify scripting dictionary. The target is an
/// already running PID. Nothing here opens Spotify or activates a window.
actor Spotify {
    static let shared = Spotify()

    enum Failure: Error {
        case unavailable, changed, notPlaying
    }

    struct Track: Sendable {
        var position: PlaybackPosition
        let token: Int
    }

    enum Permission: Sendable, Equatable {
        case authorized, needsApproval, denied, unavailable
    }

    func permission(_ pid: pid_t, request: Bool) -> Permission {
        guard pid > 0 else { return .unavailable }
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let result = AEDeterminePermissionToAutomateTarget(
            target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), request)
        switch result {
        case noErr: return .authorized
        case OSStatus(errAEEventWouldRequireUserConsent): return .needsApproval
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .unavailable
        }
    }

    /// These are four-character constants from Spotify.sdef, not script text.
    enum Property: UInt32 {
        case track = 0x7054726B  // pTrk
        case position = 0x70506F73  // pPos
        case state = 0x70506C53  // pPlS
        case duration = 0x70447572  // pDur
        case id = 0x49442020  // ID

        func descriptor() throws -> NSAppleEventDescriptor {
            let record = NSAppleEventDescriptor.record()
            record.setDescriptor(.init(typeCode: OSType(typeProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
            record.setDescriptor(.init(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
            record.setDescriptor(.init(typeCode: rawValue), forKeyword: AEKeyword(keyAEKeyData))
            let container = self == .duration || self == .id ? try Property.track.descriptor() : .null()
            record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
            guard let spec = record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) else {
                throw Failure.unavailable
            }
            return spec
        }
    }

    nonisolated static func event(pid: pid_t, property: Property, set position: Double? = nil) throws
        -> NSAppleEventDescriptor
    {
        let request = NSAppleEventDescriptor(
            eventClass: AEEventClass(kAECoreSuite),
            eventID: AEEventID(position == nil ? kAEGetData : kAESetData),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        request.setParam(try property.descriptor(), forKeyword: AEKeyword(keyDirectObject))
        if let position {
            guard property == .position, position.isFinite, position >= 0 else { throw Failure.unavailable }
            request.setParam(.init(double: position), forKeyword: AEKeyword(keyAEData))
        }
        return request
    }

    nonisolated static func transport(_ command: MediaCommand, pid: pid_t) -> NSAppleEventDescriptor {
        let code: AEEventID
        switch command {
        case .playPause: code = 0x506C5073  // PlPs
        case .previous: code = 0x50726576  // Prev
        case .next: code = 0x4E657874  // Next
        }
        return NSAppleEventDescriptor(
            eventClass: 0x73706679, eventID: code,  // spfy
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    func control(_ command: MediaCommand, pid: pid_t) throws {
        _ = try send(Self.transport(command, pid: pid))
    }

    private func send(_ event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor? {
        try Task.checkCancellation()
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 0.24)
        guard (reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0) == 0 else {
            throw Failure.unavailable
        }
        return reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
    }

    private func read(_ property: Property, _ pid: pid_t) throws -> NSAppleEventDescriptor {
        guard let result = try send(Self.event(pid: pid, property: property)) else { throw Failure.unavailable }
        return result
    }

    private func identifier(_ pid: pid_t) throws -> Int {
        guard let id = try read(.id, pid).stringValue, !id.isEmpty else { throw Failure.unavailable }
        // Retain only an in-process identity check for the current drag.
        return id.hashValue
    }

    private func playing(_ pid: pid_t) throws -> Bool {
        let state = try read(.state, pid).enumCodeValue
        guard state == 0x6B505350 || state == 0x6B505370 else { throw Failure.notPlaying }
        return state == 0x6B505350
    }

    func current(_ pid: pid_t, background: Bool) throws -> Track {
        let active = try playing(pid)
        guard active || !background else { throw Failure.notPlaying }
        let token = try identifier(pid)
        let time = try read(.position, pid).doubleValue
        // Spotify returns pDur in milliseconds and pPos in seconds.
        let duration = try read(.duration, pid).doubleValue / 1000
        guard let position = PlaybackPosition(time: time, duration: duration) else { throw Failure.unavailable }
        return Track(position: position, token: token)
    }

    func seek(_ pid: pid_t, track: Track, background: Bool) throws {
        if background, try !playing(pid) { throw Failure.notPlaying }
        guard try identifier(pid) == track.token else { throw Failure.changed }
        // Stay inside the track at the right edge to avoid a skip to the next song.
        let seconds = min(track.position.time, max(0, track.position.duration - 0.25))
        _ = try send(Self.event(pid: pid, property: .position, set: seconds))
    }
}
