import Foundation

public enum Feature: String, CaseIterable, Codable, Identifiable, Sendable {
    case wheel, thumb, edges, peek, windows, dial, middle, capture, ink, talk, hush
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .wheel: "Radial menu"
        case .thumb: "Thumb controls"
        case .edges: "Edge sliders"
        case .peek: "Peek"
        case .windows: "Window throw"
        case .dial: "Precision dial"
        case .middle: "Middle click"
        case .capture: "Frame capture"
        case .ink: "Presentation ink"
        case .talk: "Push to talk"
        case .hush: "Instant hush"
        }
    }
    public var icon: String {
        switch self {
        case .wheel: "circle.dotted.circle"
        case .thumb: "hand.thumbsup"
        case .edges: "slider.horizontal.3"
        case .peek: "rectangle.on.rectangle"
        case .windows: "macwindow.on.rectangle"
        case .dial: "dial.medium"
        case .middle: "computermouse"
        case .capture: "viewfinder"
        case .ink: "scribble.variable"
        case .talk: "mic"
        case .hush: "speaker.wave.1"
        }
    }
    public var hint: String {
        switch self {
        case .wheel:
            "Pull up with two fingers from the bottom center. Steer with one or both. Lift to choose, or slide down to cancel."
        case .thumb:
            "Hold two fingers in the lower left. Use a third finger to tap either half, slide across, or swipe up or down."
        case .edges: "Start at an edge and slide along it. Drift inward as you move for finer adjustments."
        case .peek:
            "Hold two fingers in the lower right to preview the window behind this one. Lift to return or click to switch."
        case .windows:
            "Point at a title bar. Swipe two fingers sideways to tile, pinch to minimize or spread to fill the screen."
        case .dial: "Hold the modifier and turn two fingers like a knob. Spread them farther apart for finer control."
        case .middle: "Tap with three fingers to open a link in a background tab or send a middle click."
        case .capture:
            "Choose Frame from the wheel. Place two fingertips at opposite corners, lift, then swipe to choose what happens next."
        case .ink:
            "Choose Ink from the wheel. Click and drag to draw over a presentation. Press harder for a thicker line."
        case .talk:
            "Hold two fingers along the top center while muted. Lift to release the call app’s temporary unmute shortcut."
        case .hush: "Hold two fingers together in the upper left to lower your audio. Lift either finger to restore it."
        }
    }
}

public enum Edge: String, CaseIterable, Codable, Identifiable, Sendable {
    case left, right, top, bottom
    public var id: Self { self }
    public var vertical: Bool { self == .left || self == .right }
    public var label: String { rawValue.capitalized }
    public func distance(_ p: Point) -> Double {
        switch self {
        case .left: p.x;
        case .right: 1 - p.x;
        case .top: p.y;
        case .bottom: 1 - p.y
        }
    }
    public func value(_ p: Point) -> Double { vertical ? 1 - p.y : p.x }
}

public enum Adjustment: String, CaseIterable, Codable, Identifiable, Sendable {
    case volume, brightness, keyboard, seek, zoom, brush, step, tabs, scroll, disabled
    public var id: Self { self }
    public var title: String {
        switch self {
        case .volume: "Volume"
        case .brightness: "Brightness"
        case .keyboard: "Key backlight"
        case .seek: "Scrub playback"
        case .zoom: "Zoom"
        case .brush: "Brush size"
        case .step: "Value at pointer"
        case .tabs: "Tabs"
        case .scroll: "Scroll"
        case .disabled: "Off"
        }
    }
    public var icon: String {
        switch self {
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .keyboard: "light.max"
        case .seek: "timeline.selection"
        case .zoom: "plus.magnifyingglass"
        case .brush: "paintbrush"
        case .step: "plus.forwardslash.minus"
        case .tabs: "square.on.square"
        case .scroll: "arrow.up.and.down"
        case .disabled: "minus"
        }
    }
    /// Device readings arrive as floats. Snap rounding residue at either
    /// endpoint so a final downward step reaches exactly zero.
    public func level(from value: Double, ticks: Int) -> Double {
        let next = value + Double(ticks) / steps
        if next <= 0.000001 { return 0 }
        if next >= 0.999999 { return 1 }
        return next
    }

    public var steps: Double {
        switch self {
        case .volume, .brightness, .keyboard: 50
        case .tabs, .zoom: 8
        case .seek: 120  // Seconds per full-width drag at normal sensitivity.
        case .scroll: 42
        default: 26
        }
    }
}

public enum DialKey: String, Codable, CaseIterable, Identifiable, Sendable {
    case option, control, shift, none
    public var id: Self { self }
    public var title: String {
        switch self {
        case .option: "⌥ Option";
        case .control: "⌃ Control";
        case .shift: "⇧ Shift";
        case .none: "No modifier"
        }
    }
}

public struct Shortcut: Codable, Equatable, Sendable {
    public let key: UInt16
    public let flags: UInt64
    public let label: String

    public init(key: UInt16, flags: UInt64, label: String) {
        self.key = key
        self.flags = flags
        self.label = label
    }
}

public enum Action: String, CaseIterable, Codable, Identifiable, Sendable {
    case frame, stillShelf, ink, switchApp, showSettings, left, right, fill, minimize, restore
    case newTab, previousTab, nextTab, closeTab, reopen, reload, address, back, forward, bookmarks, downloads, history
    case find, copy, cut, paste, selectAll, undo, redo, duplicate, save, newFolder, quickLook, rename, info
    case palette, run, debug, format, terminal
    case parentFolder, rewind, skipAhead, playPause, musicSearch
    case translate, summarize, rewrite, findSelection
    case app, shortcut, workflow, disabled

    public var id: Self { self }
    public var title: String {
        switch self {
        case .frame: "Frame"
        case .stillShelf: "Still shelf"
        case .ink: "Ink"
        case .switchApp: "Switch back"
        case .showSettings: "Ripple"
        case .left: "Tile left"
        case .right: "Tile right"
        case .fill: "Fill"
        case .restore: "Restore"
        case .minimize: "Minimize"
        case .newTab: "New tab"
        case .previousTab: "Previous tab"
        case .nextTab: "Next tab"
        case .closeTab: "Close tab"
        case .reopen: "Reopen tab"
        case .reload: "Reload"
        case .address: "Address bar"
        case .back: "Back"
        case .forward: "Forward"
        case .bookmarks: "Bookmarks"
        case .downloads: "Downloads"
        case .history: "History"
        case .find: "Find"
        case .copy: "Copy"
        case .cut: "Cut"
        case .paste: "Paste"
        case .selectAll: "Select all"
        case .undo: "Undo"
        case .redo: "Redo"
        case .duplicate: "Duplicate"
        case .save: "Save"
        case .newFolder: "New folder"
        case .quickLook: "Quick Look"
        case .rename: "Rename"
        case .info: "Get info"
        case .translate: "Translate"
        case .summarize: "Summarize"
        case .rewrite: "Rewrite"
        case .findSelection: "Find text"
        case .parentFolder: "Enclosing folder"
        case .rewind: "Rewind"
        case .skipAhead: "Skip ahead"
        case .playPause: "Play / Pause"
        case .musicSearch: "Search music"
        case .palette: "Commands"
        case .run: "Run"
        case .debug: "Debug"
        case .format: "Format"
        case .terminal: "Terminal"
        case .app: "Open app"
        case .shortcut: "Keystroke"
        case .workflow: "Run Shortcut"
        case .disabled: "Off"
        }
    }

    public var icon: String {
        switch self {
        case .frame: "viewfinder"
        case .stillShelf: "square.stack.3d.up"
        case .ink: "pencil.tip"
        case .switchApp: "square.on.square"
        case .showSettings: "circle.dotted.circle"
        case .left: "rectangle.lefthalf.filled"
        case .right: "rectangle.righthalf.filled"
        case .fill: "arrow.up.left.and.arrow.down.right"
        case .minimize: "arrow.down.right.and.arrow.up.left"
        case .restore: "rectangle.arrowtriangle.2.outward"
        case .newTab: "plus.rectangle.on.rectangle"
        case .previousTab: "chevron.left.square"
        case .nextTab: "chevron.right.square"
        case .closeTab: "xmark.square"
        case .reopen: "arrow.uturn.backward.square"
        case .address: "link"
        case .reload: "arrow.clockwise"
        case .back: "chevron.left"
        case .forward: "chevron.right"
        case .bookmarks: "book"
        case .downloads: "arrow.down.circle"
        case .history: "clock.arrow.circlepath"
        case .find: "magnifyingglass"
        case .copy: "doc.on.doc"
        case .cut: "scissors"
        case .paste: "doc.on.clipboard"
        case .selectAll: "selection.pin.in.out"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .duplicate: "plus.square.on.square"
        case .save: "square.and.arrow.down"
        case .newFolder: "folder.badge.plus"
        case .quickLook: "eye"
        case .rename: "rectangle.and.pencil.and.ellipsis"
        case .info: "info.circle"
        case .translate: "character.bubble"
        case .summarize: "text.alignleft"
        case .rewrite: "wand.and.stars"
        case .findSelection: "text.magnifyingglass"
        case .parentFolder: "arrow.up.square"
        case .rewind: "gobackward"
        case .skipAhead: "goforward"
        case .playPause: "playpause.fill"
        case .musicSearch: "music.note.list"
        case .palette: "command"
        case .run: "play.fill"
        case .debug: "ladybug"
        case .format: "text.alignleft"
        case .terminal: "terminal"
        case .app: "app"
        case .shortcut: "keyboard"
        case .workflow: "square.stack.3d.up"
        case .disabled: "minus"
        }
    }

    /// Repeating one-shot commands across an entire glide could open
    /// several windows, start several workflows, or close several tabs.
    public var repeatsWhileSliding: Bool {
        switch self {
        case .nextTab, .previousTab, .back, .forward, .rewind, .skipAhead: true
        default: false
        }
    }

    public static let groups: [(String, [Action])] = [
        ("Ripple", [.frame, .stillShelf, .ink, .switchApp, .showSettings]),
        ("Windows", [.left, .right, .fill, .minimize, .restore]),
        (
            "Tabs & browser",
            [
                .newTab, .previousTab, .nextTab, .closeTab, .reopen, .reload, .address, .back, .forward, .bookmarks,
                .downloads, .history,
            ]
        ),
        ("Editing", [.find, .copy, .cut, .paste, .selectAll, .undo, .redo, .duplicate, .save]),
        ("Selected text", [.translate, .summarize, .rewrite, .findSelection]),
        ("Finder", [.newFolder, .parentFolder, .quickLook, .rename, .info]),
        ("Playback", [.rewind, .skipAhead, .playPause, .musicSearch]),
        ("Editor", [.palette, .run, .debug, .format, .terminal]),
        ("Custom", [.app, .shortcut, .workflow]),
    ]
}

public struct Command: Codable, Equatable, Sendable {
    public var action: Action
    public var argument: String
    public var shortcut: Shortcut?

    public init(_ action: Action, argument: String = "", shortcut: Shortcut? = nil) {
        self.action = action
        self.argument = argument
        self.shortcut = shortcut
    }
    public var title: String {
        if action == .app, !argument.isEmpty {
            return URL(fileURLWithPath: argument).deletingPathExtension().lastPathComponent
        }
        if action == .workflow, !argument.isEmpty { return argument }
        if action == .shortcut, let shortcut { return shortcut.label }
        return action.title
    }
    public var icon: String { action.icon }
}

public enum Preset: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard, browser, finder, editor, music, selection
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .standard: "Default"
        case .browser: "Browser"
        case .finder: "Finder"
        case .editor: "Code editor"
        case .music: "Music"
        case .selection: "Selected text"
        }
    }
    public static func matching(_ bundleID: String) -> Self {
        switch bundleID.lowercased() {
        case "com.apple.finder": .finder
        case "com.spotify.client", "com.apple.music": .music
        case "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "org.mozilla.firefox",
            "company.thebrowser.browser", "com.microsoft.edgemac", "com.brave.browser", "app.zen-browser.zen",
            "com.openai.atlas", "com.ardia.browser", "org.chromium.chromium", "com.vivaldi.vivaldi",
            "com.google.chrome.beta", "com.google.chrome.canary":
            .browser
        case "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.apple.dt.xcode",
            "com.todesktop.230313mzl4w4u92", "dev.zed.zed":
            .editor
        default: .standard
        }
    }
    public var thumbActions: [Action] {
        switch self {
        case .standard: [.left, .right, .fill, .restore]
        case .browser: [.previousTab, .nextTab, .reopen, .closeTab]
        case .finder: [.back, .forward, .parentFolder, .quickLook]
        case .editor: [.previousTab, .nextTab, .palette, .find]
        case .music: [.rewind, .skipAhead, .playPause, .musicSearch]
        case .selection: [.copy, .paste, .findSelection, .selectAll]
        }
    }

    public var actions: [Action] {
        switch self {
        case .standard: [.frame, .ink, .right, .paste, .switchApp, .copy, .left, .find]
        case .browser: [.newTab, .frame, .nextTab, .ink, .reopen, .reload, .previousTab, .address]
        case .finder: [.newFolder, .frame, .quickLook, .info, .paste, .duplicate, .copy, .rename]
        case .editor: [.palette, .frame, .run, .ink, .terminal, .find, .debug, .format]
        case .music: [.playPause, .frame, .skipAhead, .ink, .musicSearch, .switchApp, .rewind, .find]
        case .selection: [.copy, .translate, .findSelection, .summarize, .paste, .rewrite, .frame, .ink]
        }
    }
}

public enum InkColor: String, CaseIterable, Codable, Identifiable, Sendable {
    case coral, gold, mint, sky, violet, white, black
    public var id: Self { self }
}

public struct Profile: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var commands: [Command]
    public var edges: [Edge: Adjustment]
    public var dial: Adjustment
    public var thumb: [Command]
    public var disabled: Set<Feature> = []
    public var paused = false
    public var middleAction: Command? = nil
    public var useSelection = true

    public init(_ preset: Preset = .standard, id: String? = nil, name: String? = nil) {
        self.id = id ?? preset.rawValue
        self.name = name ?? preset.title
        commands = preset.actions.map { Command($0) }
        edges = [.left: .brightness, .right: .volume, .top: .seek, .bottom: .keyboard]
        thumb = preset.thumbActions.map { Command($0) }
        dial = .volume
    }

    public mutating func repair() {
        let fallback = Profile(Preset(rawValue: id) ?? .standard)
        if commands.count != 8 { commands = fallback.commands }
        if thumb.count != 4 { thumb = fallback.thumb }
        for edge in Edge.allCases where edges[edge] == nil { edges[edge] = fallback.edges[edge] }
    }
}

public struct Preferences: Codable, Equatable, Sendable {
    public var profiles: [Profile] = Preset.allCases.map { Profile($0) }
    public var autoProfiles = true
    public var selectionWheel = true
    public var enabled = false
    // Missing in 1.0 settings. Optional storage keeps existing configurations decodable.
    private var keepPointerStillOverride: Bool?
    public var keepPointerStill: Bool {
        get { keepPointerStillOverride ?? true }
        set { keepPointerStillOverride = newValue ? nil : false }
    }
    // Old profiles all used the browser's four shortcuts. Only the untouched
    // built-in layouts migrate. A saved per-app layout always wins.
    private var appThumbsOverride: Bool? = true
    public var appThumbs: Bool {
        get { appThumbsOverride ?? true }
        set { appThumbsOverride = newValue }
    }
    private var backgroundSpotifyOverride: Bool?
    public var backgroundSpotify: Bool {
        get { backgroundSpotifyOverride ?? false }
        set { backgroundSpotifyOverride = newValue ? true : nil }
    }
    private var frameToStillOverride: Bool?
    public var frameToStill: Bool {
        get { frameToStillOverride ?? false }
        set { frameToStillOverride = newValue ? true : nil }
    }
    private var doubleTapMediaOverride: Bool?
    public var doubleTapMedia: Bool {
        get { doubleTapMediaOverride ?? true }
        set { doubleTapMediaOverride = newValue ? nil : false }
    }
    private var doubleTapMuteOverride: Bool?
    public var doubleTapMute: Bool {
        get { doubleTapMuteOverride ?? true }
        set { doubleTapMuteOverride = newValue ? nil : false }
    }
    public var haptics = true
    public var showFeedback = true
    public var holdDelay = 0.32
    public var sensitivity = 1.0
    public var edgeWidth = 0.065
    public var typingDelay = 0.42
    public var wheelRadius = 0.072
    public var dialKey: DialKey = .option
    public var dialDegrees = 13.0
    public var hushLevel = 0.15
    public var pairWindows = true
    public var throwToDisplay = true
    public var peekOnClick = true
    public static let defaultPeekSize = 0.80
    public static let peekSizeRange = 0.70...1.0
    private var peekSizeOverride: Double?
    public var peekSize: Double {
        get { peekSizeOverride?.limited(Self.peekSizeRange) ?? Self.defaultPeekSize }
        set { peekSizeOverride = newValue == Self.defaultPeekSize ? nil : newValue.limited(Self.peekSizeRange) }
    }
    public var peekOpacity = 1.0
    public var talkZoom = true
    public var talkTeams = true
    public var talkMeet = false
    public var talkWithOneFinger = false
    public var middleDrag = true
    public var inkColor: InkColor = .coral
    public var inkWidth = 5.0
    public var inkFade = 4.0
    public var globalShortcuts = true
    public var followProfiles = true
    public var thumbClosing = true
    public var bottomAnchorLeft = true
    public var middleTime = 0.24
    public var defaultOff: Set<Feature> = []

    public init() {}
    public func profile(_ id: String) -> Profile {
        profiles.first { $0.id == id } ?? Profile(Preset(rawValue: id) ?? .standard)
    }
    public func resolved(for bundle: String) -> Profile {
        var p = profile(Preset.standard.id)
        if autoProfiles {
            p = profiles.first(where: { $0.id == bundle }) ?? profile(Preset.matching(bundle).id)
            if let preset = Preset(rawValue: p.id), preset != .standard, followProfiles {
                let base = profile(Preset.standard.id)
                p.edges = base.edges
                p.dial = base.dial
                p.middleAction = base.middleAction
            }
            if !appThumbs && Preset(rawValue: p.id) != nil { p.thumb = profile(Preset.standard.id).thumb }
        }
        if bundle == "com.apple.dt.Xcode", p.id == Preset.editor.id, p.commands[4].action == .terminal {
            p.commands[4] = Command(.save)
        }
        p.disabled.formUnion(defaultOff)
        return p
    }
    public func wheel(for p: Profile, selectedText: Bool) -> Profile {
        guard selectionWheel, selectedText, p.useSelection else { return p }
        let selection = profile(Preset.selection.id)
        return selection.paused || selection.disabled.contains(.wheel) ? p : selection
    }
    public mutating func sanitize() {
        if appThumbsOverride == nil {
            let legacy = Profile(.browser).thumb
            appThumbs = !followProfiles || profile(Preset.standard.id).thumb == legacy
            for i in profiles.indices {
                if let preset = Preset(rawValue: profiles[i].id), profiles[i].thumb == legacy {
                    profiles[i].thumb = Profile(preset).thumb
                }
            }
        }
        var existing = Set<String>()
        profiles = profiles.filter { !$0.id.isEmpty && existing.insert($0.id).inserted }
        for p in Preset.allCases where !existing.contains(p.id) { profiles.append(Profile(p)) }
        for i in profiles.indices { profiles[i].repair() }
        holdDelay = holdDelay.limited(0.18...0.8)
        sensitivity = sensitivity.limited(0.4...2)
        typingDelay = typingDelay.limited(0...1.5)
        edgeWidth = edgeWidth.limited(0.035...0.12)
        wheelRadius = wheelRadius.limited(0.045...0.125)
        dialDegrees = dialDegrees.limited(5...30)
        hushLevel = hushLevel.limited(0...0.6)
        peekOpacity = peekOpacity.limited(0.5...1)
        inkFade = inkFade.limited(0...12)
        inkWidth = inkWidth.limited(2...16)
        middleTime = middleTime.limited(0.12...0.4)
    }
}
