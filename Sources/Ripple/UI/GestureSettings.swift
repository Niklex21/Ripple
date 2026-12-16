import SwiftUI
import RippleCore

struct GestureSettings: View {
    @Bindable var model: Model
    let feature: Feature
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 26) {
                    Trackpad(model: model, focus: feature).frame(width: 286, height: 185)
                    VStack(alignment: .leading, spacing: 13) {
                        Text(model.hint(for: feature)).font(.system(size: 15, weight: .medium)).foregroundStyle(
                            Color.ink
                        )
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 11) {
                            DemoButton(model: model, feature: feature)
                            if feature == .edges, !model.live.simulated,
                                let edge = RippleCore.Edge.allCases.first(where: { model.controls.edges[$0] == .seek })
                            {
                                Button {
                                    model.play(.edges, scrubEdge: edge)
                                } label: {
                                    Label("Try scrubbing", systemImage: "goforward")
                                }
                                .buttonStyle(AccentButton())
                            }
                            if feature == .capture || feature == .ink {
                                Button {
                                    model.openTool?(feature)
                                } label: {
                                    Label(feature == .capture ? "Capture" : "Draw", systemImage: feature.icon)
                                }.buttonStyle(AccentButton(primary: true))
                                    .disabled(model.prefs.defaultOff.contains(feature))
                            }
                        }
                        if feature == .edges, let command = model.live.mediaTap, model.prefs.doubleTapMedia {
                            Label(command.title, systemImage: command.icon)
                                .font(.callout.weight(.medium)).foregroundStyle(feature.color)
                        } else if model.live.simulated || model.live.feature != nil {
                            Label(model.live.title, systemImage: "waveform.path.ecg").font(.callout.weight(.medium))
                                .foregroundStyle(feature.color).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 24).padding(.vertical, 15)
                    .background(
                        feature.color.opacity(0.055), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                if [.thumb, .edges, .dial, .middle].contains(feature) {
                    HStack(spacing: 10) {
                        ProfilePicker(model: model)
                        if feature == .thumb && !model.prefs.autoProfiles {
                            Text("App switching is off").foregroundStyle(Color.detail)
                            Spacer()
                            Button("Turn on") { model.prefs.autoProfiles = true }.buttonStyle(.link)
                        } else if feature == .thumb ? model.editID != model.thumbID : model.inherits {
                            Text("Uses the default controls").foregroundStyle(Color.detail)
                            Spacer()
                            Button("Customize") {
                                if feature == .thumb {
                                    model.prefs.appThumbs = true
                                } else {
                                    model.prefs.followProfiles = false
                                }
                            }.buttonStyle(.link)
                        } else if model.controls.paused || model.controls.disabled.contains(feature) {
                            Text("Off in this profile").foregroundStyle(Color.detail)
                        } else {
                            Text(
                                (feature == .thumb ? model.thumbID : model.controlID) == "standard"
                                    ? "Default controls" : "Controls for \(model.editing.name)"
                            ).foregroundStyle(Color.detail)
                        }
                    }
                }
                featureOptions
            }.padding(.horizontal, 30).padding(.bottom, 28)
        }.onAppear {
            if model.editID == Preset.selection.id { model.editID = Preset.standard.id }
        }
    }

    @ViewBuilder private var featureOptions: some View {
        switch feature {
        case .edges:
            edges
            if model.controls.edges.values.contains(.seek) {
                note(
                    "Keep a YouTube video or Spotify open in the active tab. Click outside search or comments before scrubbing. In the Spotify Mac app, allow Ripple to control playback the first time you drag."
                )
            }
        case .thumb: thumb
        case .dial: dial
        case .peek:
            Surface {
                InlineToggle(
                    title: "Click to switch", info: "A physical click while peeking brings that window forward.",
                    value: model.setting(\.peekOnClick))
                Hairline()
                RangeRow(
                    "Maximum preview size", info: "Relative to the screen. Smaller windows stay at their native size.",
                    model.setting(\.peekSize), Preferences.peekSizeRange, step: 0.05
                ) { "\(Int(($0 * 100).rounded()))%" }
                Hairline()
                RangeRow("Preview opacity", model.setting(\.peekOpacity), 0.5...1, step: 0.05) {
                    "\(($0*100).rounded().formatted())%"
                }
                Hairline()
                hold
                Hairline()
                anchorSide
            }
            ScreenAccessRow(model: model)
            note(
                "Peek shows the next window behind this one, even in the same app. Without screen access, you’ll see its app icon."
            )
        case .windows:
            Surface {
                InlineToggle(
                    title: "Pair two windows",
                    info: "Pause a swipe for a moment. Slide again to adjust the split with your previous app.",
                    value: model.setting(\.pairWindows))
                Hairline()
                InlineToggle(
                    title: "Throw to another display",
                    info: "A long, fast flick moves the window to a display on that side.",
                    value: model.setting(\.throwToDisplay))
            }
            note(
                "Use the blank area of a title bar. The app needs a resizable window and Accessibility access. Add Restore to the menu to undo your last change."
            )
        case .middle:
            let key = model.controlID
            Surface {
                SettingRow("Three-finger tap") {
                    Picker(
                        "Action",
                        selection: Binding(
                            get: { model.controls.middleAction != nil },
                            set: { custom in
                                model.updateProfile(key) { $0.middleAction = custom ? Command(.newTab) : nil }
                            })
                    ) {
                        Text("Middle mouse button").tag(false)
                        Text("Custom command").tag(true)
                    }.frame(width: 201)
                }
                if model.controls.middleAction != nil {
                    Hairline()
                    CommandRow(
                        model: model, label: "Tap action",
                        value: Binding(
                            get: { model.controls.middleAction ?? Command(.newTab) },
                            set: { val in model.updateProfile(key) { $0.middleAction = val } }))
                }
                Hairline()
                if model.controls.middleAction == nil {
                    InlineToggle(
                        title: "Hold and drag",
                        info: "Hold all three fingers still before moving. Lift to release the middle button.",
                        value: model.setting(\.middleDrag))
                    Hairline()
                }
                RangeRow("Maximum tap length", model.setting(\.middleTime), 0.12...0.4, step: 0.02) {
                    "\(Int(($0*1000).rounded())) ms"
                }
            }
            note(
                "If a three-finger tap also opens Look Up, choose Force Click for Look Up in System Settings → Trackpad."
            )
        case .talk:
            SectionTitle("Call apps")
            Surface {
                SettingRow("Hold at the top", info: "Use two fingers to reduce accidental unmuting.") {
                    Picker("Finger count", selection: model.setting(\.talkWithOneFinger)) {
                        Text("One finger").tag(true)
                        Text("Two fingers").tag(false)
                    }.pickerStyle(.segmented).frame(width: 186)
                }
                Hairline()
                InlineToggle(
                    title: "Zoom", info: "Hold Space in the foreground meeting window.",
                    value: model.setting(\.talkZoom))
                Hairline()
                InlineToggle(
                    title: "Microsoft Teams", info: "Hold Option–Space while the meeting is in front.",
                    value: model.setting(\.talkTeams))
                Hairline()
                InlineToggle(
                    title: "Google Meet", info: "Hold Space in a supported browser tab titled Meet.",
                    value: model.setting(\.talkMeet))
                Hairline()
                hold
            }
            note(
                "Start muted and enable temporary unmute in your call app. Ripple releases the shortcut when you lift or switch apps. Check the call app’s microphone indicator for actual mute status."
            )
        case .hush:
            Surface {
                RangeRow(
                    "Keep this much volume", info: "A percentage of your current volume.", model.setting(\.hushLevel),
                    0...0.6, step: 0.05
                ) { "\(Int(($0*100).rounded()))%" }
                Hairline()
                hold
            }
            note(
                "Works on outputs with software volume control. If you change the volume yourself while holding, Ripple keeps your change."
            )
        case .capture:
            ScreenAccessRow(model: model)
            let installed = StillBridge.application != nil
            Surface {
                ForEach(FrameChoice.options(saveToStill: model.prefs.frameToStill, installed: installed)) { option in
                    if option != .copy { Hairline() }
                    SettingRow(option.title, info: explain(option), icon: option.icon, color: feature.color) {
                        Text(option.shortcut(saveToStill: model.prefs.frameToStill)).font(.title2).foregroundStyle(
                            Color.detail)
                    }
                }
            }
            if installed || model.prefs.frameToStill {
                Surface {
                    InlineToggle(
                        title: "Swipe right to save to Still",
                        info: installed
                            ? "Save the crop in Still’s searchable history. Pin stays available as a button."
                            : "Still is unavailable. Ripple will pin the crop instead.",
                        value: model.setting(\.frameToStill))
                }
            }
            note(
                "Open with \(Hotkey.frame.label) or the menu bar. You can also drag with the pointer. Press Esc to cancel. Capture is local and nothing is uploaded."
            )
        case .ink:
            Surface {
                SettingRow("Pen color") {
                    HStack(spacing: 10) {
                        ForEach(InkColor.allCases) { shade in
                            ColorButton(shade: shade, selected: model.prefs.inkColor == shade) {
                                model.prefs.inkColor = shade
                            }
                        }
                    }
                }
                Hairline()
                RangeRow("Line width", model.setting(\.inkWidth), 2...16, step: 1) { "\(Int($0)) pt" }
                Hairline()
                RangeRow(
                    "Fade after", info: "Set to zero to keep marks until you clear them.", model.setting(\.inkFade),
                    0...12, step: 1
                ) { $0 == 0 ? "Never" : "\(Int($0)) s" }
            }
            note(
                "Use \(Hotkey.ink.label) to start or stop. Press ⌘Z to undo or Esc to finish. Share the whole display for your audience to see the ink."
            )
        case .wheel: EmptyView()
        }
    }

    private func instruction(_ action: Adjustment, on edge: RippleCore.Edge) -> String? {
        switch action {
        case .seek where model.prefs.doubleTapMedia:
            edge.vertical
                ? "Drag to scrub. Double-tap the bottom for previous or the top for next."
                : "Drag to scrub. Double-tap the left end for previous or the right for next."
        case .seek:
            edge.vertical ? "Slide up to skip ahead or down to rewind." : "Slide left to rewind or right to skip ahead."
        case .volume where model.prefs.doubleTapMute: "Double-tap to mute or unmute."
        default: nil
        }
    }

    private var edges: some View {
        Surface {
            ForEach(RippleCore.Edge.allCases) { edge in
                if edge != .left { Hairline() }
                let action = model.controls.edges[edge] ?? .disabled
                SettingRow(
                    edge.label + " edge", info: instruction(action, on: edge), icon: action.icon, color: edge.accent
                ) {
                    Picker(
                        edge.label,
                        selection: Binding(
                            get: { action },
                            set: { val in
                                model.updateProfile(model.controlID) { $0.edges[edge] = val }
                            })
                    ) {
                        ForEach(Adjustment.allCases) { Text($0.title).tag($0) }
                    }.frame(width: 201)
                }
            }
            Hairline()
            RangeRow("Edge width", model.setting(\.edgeWidth), 0.035...0.12, step: 0.005) {
                String(format: "%.1f%%", $0 * 100)
            }
            Hairline()
            RangeRow("Sensitivity", model.setting(\.sensitivity), 0.4...2, step: 0.1) { String(format: "%.1f×", $0) }
            if model.controls.edges.values.contains(.volume) {
                Hairline()
                InlineToggle(
                    title: "Double-tap to mute",
                    info: "Tap twice near the middle of the volume edge. Repeat to unmute at the same level.",
                    value: model.setting(\.doubleTapMute))
            }
            if model.controls.edges.values.contains(.seek) {
                Hairline()
                InlineToggle(
                    title: "Double-tap for playback",
                    info: "Middle to play or pause. Double-tap the ends for previous and next.",
                    value: model.setting(\.doubleTapMedia))
                Hairline()
                InlineToggle(
                    title: "Spotify in the background",
                    info: "Scrub a playing track from other apps. Drag in Spotify first to grant access.",
                    value: model.setting(\.backgroundSpotify))
            }
        }
    }
    private var thumb: some View {
        let labels = ["Tap left", "Tap right", "Swipe up", "Swipe down"]
        return Surface {
            ForEach(0..<4, id: \.self) { i in
                if i > 0 { Hairline() }
                CommandRow(model: model, label: labels[i], value: model.profileSetting(\.thumb, id: model.thumbID)[i])
                    .disabled(i == 3 && !model.prefs.thumbClosing)
            }
            Hairline()
            InlineToggle(
                title: "Allow downward swipe",
                info: model.controls.thumb[3].action == .closeTab
                    ? "Closing the last tab can close its window." : "Use the fourth command when you swipe down.",
                value: model.setting(\.thumbClosing))
            Hairline()
            InlineToggle(
                title: "App-specific thumb controls",
                info: "Switch these four commands automatically with the active app.",
                value: model.setting(\.appThumbs))
            Hairline()
            InlineToggle(
                title: "Haptic feedback", info: "Feel a click when your third finger lands. Applies to all gestures.",
                value: model.setting(\.haptics))
            Hairline()
            anchorSide
            Hairline()
            hold
        }
    }
    private var dial: some View {
        VStack(alignment: .leading, spacing: 14) {
            Surface {
                SettingRow("Turn to adjust") {
                    Picker("Control", selection: model.profileSetting(\.dial, id: model.controlID)) {
                        ForEach(Adjustment.allCases) { Text($0.title).tag($0) }
                    }.frame(width: 201)
                }
                Hairline()
                SettingRow("Hold while turning") {
                    Picker("Modifier", selection: model.setting(\.dialKey)) {
                        ForEach(DialKey.allCases) { Text($0.title).tag($0) }
                    }.frame(width: 201)
                }
                Hairline()
                RangeRow("Angle per tick", model.setting(\.dialDegrees), 5...30, step: 1) { "\(Int($0))°" }
            }
            note(
                "The dial shows percentages for volume and lighting. Other controls show degrees around the dial and the change in the middle. Spread your fingers for finer steps."
            )
        }
    }
    private var hold: some View {
        RangeRow(
            "Hold duration", info: "Shared across all hold gestures.", model.setting(\.holdDelay), 0.18...0.8,
            step: 0.02
        ) { "\(Int(($0*1000).rounded())) ms" }
    }
    private var anchorSide: some View {
        SettingRow("Thumb corner", info: "Peek uses the opposite corner.") {
            Picker("Corner", selection: model.setting(\.bottomAnchorLeft)) {
                Text("Left").tag(true)
                Text("Right").tag(false)
            }.pickerStyle(.segmented).frame(width: 172)
        }
    }
    private func explain(_ option: FrameChoice) -> String {
        switch option {
        case .copy: "Copy the image to your clipboard."
        case .text: "Recognize and copy text on this Mac."
        case .pin: "Float a reference image above other windows."
        case .still: "Send only the crop to Still’s searchable history."
        case .draft: "Prepare an image and a note for Codex."
        }
    }
    private func note(_ value: String) -> some View {
        Text(value).font(.system(size: 12.5)).foregroundStyle(Color.detail).lineSpacing(2).fixedSize(
            horizontal: false, vertical: true
        ).padding(.horizontal, 3)
    }
}

struct ColorButton: View {
    let shade: InkColor
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Circle().fill(shade.color)
                .overlay(Circle().stroke(.gray.opacity(0.25), lineWidth: 1))
                .frame(width: 19, height: 19).padding(3)
                .overlay(Circle().stroke(selected ? Color.iris : .clear, lineWidth: 1.8))
        }.buttonStyle(PlainPress()).accessibilityLabel(shade.rawValue).accessibilityAddTraits(
            selected ? .isSelected : [])
    }
}
