import Foundation

public enum PlaybackTime {
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–:––" }
        let t = Int(seconds.limited(0...31_536_000).rounded(.down))
        let minutes = (t % 3600) / 60
        return t >= 3600
            ? String(format: "%d:%02d:%02d", t / 3600, minutes, t % 60)
            : String(format: "%d:%02d", minutes, t % 60)
    }

    public static func offset(_ seconds: Int) -> String {
        guard seconds != 0 else { return "0:00" }
        return (seconds < 0 ? "−" : "+") + clock(abs(Double(seconds)))
    }
}

/// Only a known playback page can receive site shortcuts. A title alone
/// (or a query string containing a video URL) isn't proof of the target.
public enum WebPlayer: String, Sendable {
    case youtube = "YouTube"
    case spotify = "Spotify"

    public init?(url: URL) {
        guard ["https", "http"].contains(url.scheme?.lowercased()),
            let host = url.host?.lowercased(), url.user == nil, url.password == nil
        else { return nil }
        let parts = url.path.split(separator: "/")
        switch host {
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
            "www.youtube-nocookie.com", "youtube-nocookie.com":
            let watch =
                parts == ["watch"]
                && URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.contains { $0.name == "v" && $0.value?.isEmpty == false } == true
            let clip = parts.count >= 2 && ["shorts", "embed", "live"].contains(String(parts[0]))
            guard watch || clip else { return nil }
            self = .youtube
        case "open.spotify.com": self = .spotify
        default: return nil
        }
    }

    public static func safeFocus(role: String?, subrole: String?, editable: Bool) -> Bool {
        guard let role, !editable, !["AXSearchField", "AXSecureTextField"].contains(subrole ?? "") else {
            return false
        }
        return [
            "AXWebArea", "AXGroup", "AXButton", "AXLink", "AXHeading", "AXStaticText", "AXImage",
            "AXVideo", "AXAudio", "AXSlider", "AXCheckBox", "AXRadioButton", "AXScrollArea",
        ].contains(role)
    }

    public static func isSeekSlider(_ labels: [String]) -> Bool {
        let text = labels.joined(separator: " ").lowercased()
        guard !["volume", "speed", "zoom", "balance", "brightness"].contains(where: text.contains) else { return false }
        return [
            "seek", "playback position", "playback progress", "change progress", "playback-bar", "ytp-progress-bar",
            "media timeline", "video timeline", "audio timeline", "video progress", "playback timeline",
            "playback time", "scrubber",
        ].contains(where: text.contains)
    }
}

public struct PlaybackPosition: Sendable, Equatable {
    public var time: Double
    public let duration: Double

    public init?(time: Double, duration: Double) {
        guard time.isFinite, duration.isFinite, duration > 0, duration <= 31_536_000,
            time >= 0, time <= duration + 1
        else { return nil }
        self.duration = duration
        self.time = min(time, duration)
    }

    public var fraction: Double { (time / duration).limited(0...1) }
    public var label: String { PlaybackTime.clock(time) + " / " + PlaybackTime.clock(duration) }
    public mutating func move(_ seconds: Int) {
        time = (time + Double(seconds)).limited(0...duration)
    }
}

/// Accumulate physical travel in seconds. A site's discrete key presses
/// are derived from the net distance, so reversing a partial drag cancels it.
public struct ScrubMotion: Sendable {
    public private(set) var requested = 0
    public private(set) var sent = 0

    public init() {}
    public mutating func add(_ seconds: Int) {
        requested = (requested + seconds.limited(-240...240)).limited(-86400...86400)
    }

    public func pending(step: Int) -> Int {
        let quantum = step.limited(1...60)
        let delta = requested - sent
        if quantum > 1, sent != 0, abs(delta) * 2 == quantum { return 0 }
        return Int((Double(delta) / Double(quantum)).rounded())
    }

    public mutating func commit(_ seconds: Int) {
        sent = (sent + seconds.limited(-86400...86400)).limited(-86400...86400)
    }

}
