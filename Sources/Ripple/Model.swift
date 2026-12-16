import SwiftUI
import RippleCore

enum Page: Hashable {
    case live, feature(Feature), profiles, preferences
    var title: String {
        switch self {
        case .live: "Live trackpad"
        case .feature(let f): f.title
        case .profiles: "App profiles"
        case .preferences: "Preferences"
        }
    }
    var icon: String {
        switch self {
        case .live: "rectangle.and.hand.point.up.left"
        case .feature(let f): f.icon
        case .profiles: "square.stack.3d.up"
        case .preferences: "gearshape"
        }
    }
}

@MainActor @Observable
final class LiveReadout {
    var contacts: [Contact] = []
    var feature: Feature?
    var edge: RippleCore.Edge?
    var sector: Int?
    var title: String = "Ready"
    var detail: String = "Touch the trackpad to begin"
    var trail: [Contact] = []
    var frame: PadRect?
    @ObservationIgnored private(set) var practiceFrame = FrameSelection()
    var simulated = false
    var strength: Double { contacts.map(\.strength).max() ?? 0 }
    var heldLevel = 0.5
    var outputMuted = false
    var mediaTap: MediaCommand?
    var adjustment: Adjustment?
    var levels: [Adjustment: Double] = [:]
    var currentProfile: Profile?
    var steps = 0
    var dialRotation = 0.0

    func displayedLevel(for action: Adjustment) -> Double? {
        guard [.brightness, .volume, .keyboard].contains(action) else { return nil }
        return action == adjustment ? heldLevel : levels[action]
    }
    func setLevel(_ level: Double, for action: Adjustment) {
        levels[action] = level
        heldLevel = level
        detail = "\(Int((level*100).rounded()))%"
    }
    func reset() {
        mediaTap = nil
        contacts = []
        feature = nil
        edge = nil
        sector = nil
        frame = nil
        practiceFrame = FrameSelection()
        trail = []
        heldLevel = 0.5
        adjustment = nil
        currentProfile = nil
        steps = 0
    }
    /// Local practice deliberately has no route to screen capture, pasteboard,
    /// drawing panels or system events.
    func practiceTool(_ tool: Feature, _ touches: [Contact], began: Bool, saveToStill: Bool = false) {
        guard !simulated else { return }
        switch tool {
        case .capture:
            let result = practiceFrame.update(touches)
            if let result {
                title = result.resolved(saveToStill: saveToStill).title
                detail = "Preview only"
                frame = nil
                feature = nil
                practiceFrame = FrameSelection()
            } else {
                frame = practiceFrame.rect
                feature = .capture
                title = practiceFrame.choice?.resolved(saveToStill: saveToStill).title ?? "Frame capture"
                detail = practiceFrame.ready ? "Swipe to choose an action" : "Place two fingertips"
            }
        case .ink:
            if began { trail = [] }
            if let first = touches.first, !first.palm {
                if trail.last?.id != first.id { trail = [] }
                if trail.last?.point != first.point { trail.append(first) }
                if trail.count > 420 { trail.removeFirst(60) }
            }
            feature = .ink
            title = "Practice stroke"
            detail = "Touch again to start over"
        default: break
        }
    }
    func show(_ fingerprint: GestureEvent, profile: Profile) {
        mediaTap = nil
        switch fingerprint {
        case .begin(let action):
            feature = action
            adjustment = action == .dial ? profile.dial : nil
            if action == .dial { heldLevel = levels[profile.dial] ?? 0.5 }
            steps = 0
            title = action == .middle ? "Ready to drag" : action.title
            detail = action == .middle ? "Slide three fingers" : "Gesture recognized"
        case .end(_, let cancelled):
            feature = nil; edge = nil; sector = nil
            adjustment = nil
            if cancelled { title = "Released"; detail = "Ready for another gesture" }
        case .middleDrag:
            title = "Middle drag"
            detail = "Lift to release"
        case .middle:
            title = profile.middleAction?.title ?? "Middle click"
            detail = "Three-finger tap"
        case .adjust(let action, let n):
            if adjustment != action { heldLevel = levels[action] ?? 0.5; steps = 0 }
            adjustment = action
            steps += n
            heldLevel = action.level(from: heldLevel, ticks: n)
            title = action.title
            if action == .seek {
                detail = (n < 0 ? "Rewind" : "Forward") + "  ·  " + PlaybackTime.offset(steps)
            } else if let level = displayedLevel(for: action) {
                detail = "Preview  ·  \(Int((level*100).rounded()))%"
            } else {
                detail = n > 0 ? "Increase" : "Decrease"
            }
        case .media(let command):
            mediaTap = command
            title = command.title
            detail = "Double-tap the playback edge"
        case .toggleMute:
            title = "Mute / Unmute"
            detail = "Double-tap the volume edge"
        case .thumbPress(let i):
            title = profile.thumb[i].title
            detail = "Lift to tap or slide to change"
        case .thumb(let i):
            title = profile.thumb[i].title
            detail = "Thumb controls"
        case .highlight(let index):
            title = index.map { profile.commands[$0].title } ?? "Cancel"
            sector = index
            detail = "Lift to confirm"
        case .choose(let i):
            title = profile.commands[i].title
            detail = "Radial menu"
        case .preview(let placement):
            title = placement?.title ?? "Release to cancel"
            detail = "Window preview"
        case .place(let p): title = p.title; detail = "Window throw"
        case .switchWindow: title = "Switch windows"; detail = "Peek"
        }
    }
}

@MainActor @Observable
final class Model {
    var page: Page = .live { didSet { stopPractice() } }
    var editID = Preset.standard.id { didSet { stopPractice() } }
    var slot = 0
    var demoFeature: Feature = .wheel { didSet { stopPractice() } }
    let live = LiveReadout()
    var touchConnected = false
    var touchMessage = "Waiting for trackpad"
    var trusted = false
    var screenAccess = false
    var active = false
    var waitingForAccess = false
    var loginStatus: LoginStatus = .unavailable
    let updates: UpdateCenter
    @ObservationIgnored var onLoginAction: (() -> Void)?
    var globalMessage: String?
    var lastApp = "Default"
    var lastAppName = "Default"
    var requestPermission = false
    var failure: String?
    var recordingShortcut = false
    var prefs: Preferences {
        didSet {
            if oldValue != prefs {
                if let store, let data = try? JSONEncoder().encode(prefs) {
                    store.set(data, forKey: Self.key)
                }
                onChange?()
            }
        }
    }
    @ObservationIgnored private let store: UserDefaults?
    @ObservationIgnored private static let key = "Ripple.preferences.v1"
    @ObservationIgnored private var demoTask: Task<Void, Never>?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var toggleActive: (() -> Void)?
    @ObservationIgnored var onEnableRequest: (() -> Void)?
    @ObservationIgnored var requestScreenAccess: (() -> Void)?
    @ObservationIgnored var retryHardware: (() -> Void)?
    @ObservationIgnored var previewWheel: (() -> Void)?
    @ObservationIgnored var openTool: ((Feature) -> Void)?
    @ObservationIgnored var onShow: (() -> Void)?
    @ObservationIgnored var refreshPermissions: (() -> Void)?
    @ObservationIgnored var readLevels: (() -> [Adjustment: Double]?)?

    init(defaults: UserDefaults? = nil) {
        self.store = defaults
        self.updates = UpdateCenter(defaults: defaults)
        if let data = defaults?.data(forKey: Self.key),
            var loaded = try? JSONDecoder().decode(Preferences.self, from: data)
        {
            loaded.sanitize()
            self.prefs = loaded
        } else {
            self.prefs = Preferences()
        }
    }
    var editing: Profile { prefs.profile(editID) }
    var builtIn: Bool { Preset(rawValue: editID) != nil }
    var inherits: Bool { builtIn && editID != Preset.standard.id && prefs.followProfiles }
    var controlID: String { inherits ? Preset.standard.id : editID }
    var thumbID: String { builtIn && !prefs.appThumbs ? Preset.standard.id : editID }
    var controls: Profile {
        var result = prefs.profile(controlID)
        result.thumb = prefs.profile(thumbID).thumb
        if inherits {
            result.disabled = editing.disabled
            result.paused = editing.paused
        }
        return result
    }

    func observeLevels() async {
        guard let readLevels else { return }
        while !Task.isCancelled {
            if !live.simulated, live.feature == nil, let next = readLevels(), next != live.levels {
                live.levels = next
            }
            do { try await Task.sleep(for: .milliseconds(1250), tolerance: .milliseconds(225)) } catch { return }
        }
    }

    func setting<T>(_ path: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { self.prefs[keyPath: path] }, set: { self.prefs[keyPath: path] = $0 })
    }
    func profileSetting<T>(_ path: WritableKeyPath<Profile, T>, id: String? = nil) -> Binding<T> {
        let key = id ?? editID
        return Binding(
            get: { self.prefs.profile(key)[keyPath: path] },
            set: { value in
                self.updateProfile(key) { $0[keyPath: path] = value }
            })
    }
    func updateProfile(_ key: String, edit: (inout Profile) -> Void) {
        guard let i = prefs.profiles.firstIndex(where: { $0.id == key }) else { return }
        var result = prefs.profiles[i]
        edit(&result)
        prefs.profiles[i] = result
    }

    func toggle(_ feature: Feature, for id: String? = nil) -> Binding<Bool> {
        Binding(
            get: {
                if let id { return !self.prefs.profile(id).disabled.contains(feature) }
                return !self.prefs.defaultOff.contains(feature)
            },
            set: { enabled in
                func set(_ disabled: inout Set<Feature>) {
                    if enabled { disabled.remove(feature) } else { disabled.insert(feature) }
                }
                if let id { self.updateProfile(id) { set(&$0.disabled) } } else { set(&self.prefs.defaultOff) }
            })
    }

    func swapWheelSlots(_ first: Int, _ second: Int) {
        guard first != second, editing.commands.indices.contains(first), editing.commands.indices.contains(second)
        else { return }
        updateProfile(editID) { $0.commands.swapAt(first, second) }
        slot = second
    }

    func addApplication(_ url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else {
            failure = "Choose a Mac application with a bundle identifier."
            return
        }
        if !prefs.profiles.contains(where: { $0.id == id }) {
            var copy = prefs.resolved(for: id)
            copy.disabled.subtract(prefs.defaultOff)
            copy.id = id
            copy.name = url.deletingPathExtension().lastPathComponent
            prefs.profiles.append(copy)
        }
        editID = id
        prefs.autoProfiles = true
    }

    func removeApplication(_ id: String) {
        guard Preset(rawValue: id) == nil else { return }
        editID = Preset.standard.id
        prefs.profiles.removeAll { $0.id == id }
    }

    var practiceFeature: Feature? {
        switch page {
        case .feature(let target): target
        case .live: demoFeature
        default: nil
        }
    }

    func stopPractice() {
        stopDemo()
        live.reset()
        live.title = "Ready"
        live.detail = "Touch the trackpad to begin"
    }

    func stopDemo() {
        demoTask?.cancel()
        demoTask = nil
        guard live.simulated else { return }
        live.simulated = false
        live.reset()
        live.title = "Ready"
        live.detail = "Try it on your trackpad"
    }
    func play(_ f: Feature, scrubEdge: RippleCore.Edge? = nil) {
        stopDemo()
        let cfg = prefs
        var p = controls
        p.commands = editing.commands
        p.paused = false
        p.disabled = []
        var ctx = GestureContext(preferences: cfg, profile: p)
        ctx.preferences.defaultOff = []
        ctx.dialModifier = f == .dial
        ctx.overTitleBar = f == .windows
        ctx.canTalk = true
        live.reset()
        live.simulated = true
        live.title = f.title
        live.detail = "Playing demo"
        demoTask = Task { [weak self] in
            var engine = GestureEngine()
            var frame = FrameSelection()
            for step in 0...120 {
                guard let self, !Task.isCancelled else { return }
                let fraction = Double(step) / 120
                let touches =
                    scrubEdge.map { Demo.scrub($0, fraction: fraction) }
                    ?? Demo.frames(for: f, fraction: fraction, config: cfg)
                let reader = self.live
                reader.contacts = touches
                if f == .capture {
                    let choice = frame.update(touches)
                    reader.frame = frame.rect
                    reader.title =
                        (choice ?? frame.choice)?.resolved(saveToStill: cfg.frameToStill).title ?? "Frame capture"
                } else if f == .ink {
                    if let first = touches.first { reader.trail.append(first) }
                } else {
                    let events = engine.update(touches, at: Double(step) / 40, context: ctx)
                    reader.edge = engine.activeEdge
                    reader.dialRotation = engine.dialRotation
                    for event in events { reader.show(event, profile: p) }
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            if Task.isCancelled { return }
            self?.stopDemo()
        }
    }
}
