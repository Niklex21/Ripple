import SwiftUI
import RippleCore

struct RippleRoot: View {
    @Bindable var model: Model
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 216)
            Rectangle().fill(Color.softLine).frame(width: 0.75)
            VStack(spacing: 0) {
                TopBar(model: model).padding(.horizontal, 30)
                switch model.page {
                case .live: LivePage(model: model)
                case .feature(.wheel): MenuEditor(model: model)
                case .feature(let f): GestureSettings(model: model, feature: f).id(f)
                case .profiles: ProfilesPage(model: model)
                case .preferences: PreferencesPage(model: model)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.paper)
        .tint(Color.accentFill)
        .ignoresSafeArea()
        .preferredColorScheme(nil)
        .frame(minWidth: 990, minHeight: 672)
        .sheet(isPresented: $model.requestPermission) { PermissionSheet(model: model) }
        .alert("Ripple", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
            Button("OK") { model.failure = nil }
        } message: {
            Text(model.failure ?? "")
        }
    }
}

struct RippleMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [.hex(0x9686ff), .hex(0x6247e5), .hex(0x4630ac)], startPoint: .topLeading,
                        endPoint: .bottomTrailing)
                )
                .shadow(color: .purple.opacity(0.18), radius: 4, y: 2)
            ForEach(0..<3, id: \.self) { i in
                Ellipse().stroke(.white.opacity(1 - Double(i) * 0.17), lineWidth: 1.55)
                    .frame(width: CGFloat(14 + i * 6), height: CGFloat(7 + i * 4)).offset(y: CGFloat(i * 2))
            }
            Circle().fill(.white).frame(width: 5, height: 5).offset(y: -5)
        }.frame(width: 34, height: 34).accessibilityHidden(true)
    }
}

private struct Sidebar: View {
    let model: Model
    @State private var hover: Page?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                RippleMark()
                Text("Ripple").font(.system(size: 21, weight: .bold, design: .rounded)).foregroundStyle(Color.ink)
                    .tracking(-0.4)
            }.padding(.leading, 13).padding(.top, 44).padding(.bottom, 21)
            VStack(alignment: .leading, spacing: 2) {
                row(.live)
                row(.feature(.wheel))
                category("Gestures")
                ForEach([Feature.thumb, .edges, .peek, .windows, .dial, .middle]) { row(.feature($0)) }
                category("Tools")
                ForEach([Feature.capture, .ink, .talk, .hush]) { row(.feature($0)) }
            }
            Spacer(minLength: 10)
            Hairline().padding(.horizontal, 9).padding(.bottom, 10)
            row(.profiles)
            row(.preferences)
        }.padding(.horizontal, 12).padding(.bottom, 15)
            .background(
                LinearGradient(
                    colors: [Color.pair(0xf0eff8, 0x22212b), Color.pair(0xefeff4, 0x202027)], startPoint: .topLeading,
                    endPoint: .bottom))
    }

    private func category(_ label: String) -> some View {
        Text(label).foregroundStyle(Color.detail).font(.system(size: 11.5, weight: .semibold)).padding(.top, 14)
            .padding(.bottom, 4).padding(.leading, 13)
    }
    private func row(_ page: Page) -> some View {
        let selected = page == model.page
        return Button {
            model.page = page
        } label: {
            HStack(spacing: 10) {
                Image(systemName: page.icon).font(.system(size: 14, weight: .medium)).frame(width: 20)
                    .foregroundStyle(selected ? Color.iris : Color.detail)
                Text(page.title).font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.iris : Color.ink)
                Spacer()
                if case .feature(let f) = page, model.prefs.defaultOff.contains(f) {
                    Text("Off").font(.caption2).foregroundStyle(Color.detail)
                }
            }.padding(.horizontal, 11).frame(height: 33)
                .background(
                    selected
                        ? Color.iris.opacity(scheme == .light ? 0.115 : 0.18)
                        : (hover == page ? Color.primary.opacity(0.048) : .clear),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .contentShape(Rectangle())
        }.buttonStyle(PlainPress()).onHover { inside in
            if inside { hover = page } else if hover == page { hover = nil }
        }.accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("page." + page.title)
    }
}

private struct TopBar: View {
    let model: Model
    var body: some View {
        HStack(spacing: 12) {
            Text(model.page.title).font(.system(size: 26, weight: .semibold)).tracking(-0.65).foregroundStyle(Color.ink)
            Spacer()
            if case .feature(let feature) = model.page {
                FeatureSwitch(model: model, feature: feature)
                Divider().frame(height: 19).padding(.horizontal, 3)
            }
            HStack(spacing: 7) {
                Circle().fill(model.active ? Color.activeDot : (model.touchConnected ? .iris : .apricot)).frame(
                    width: 7, height: 7)
                Text(
                    model.waitingForAccess
                        ? "Waiting for access"
                        : model.active
                            ? "Enabled"
                            : (model.prefs.enabled ? (model.trusted ? "Check setup" : "Needs access") : "Practice mode")
                )
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.detail)
            }
            if model.waitingForAccess {
                Button("Open Settings") { model.onEnableRequest?() }.buttonStyle(.link)
            }
            Button {
                model.toggleActive?()
            } label: {
                Label(
                    model.waitingForAccess
                        ? "Cancel" : model.active ? "Pause" : model.trusted && model.prefs.enabled ? "Retry" : "Enable",
                    systemImage: model.waitingForAccess ? "xmark" : model.active ? "pause.fill" : "power")
            }.buttonStyle(AccentButton(primary: !model.active))
                .help(
                    model.globalMessage ?? (model.active ? "Pause system-wide gestures" : "Set up system-wide gestures")
                )
        }.frame(height: 80)
    }
}

private struct FeatureSwitch: View {
    let model: Model
    let feature: Feature
    var body: some View {
        let binding = model.toggle(feature)
        Toggle(binding.wrappedValue ? "On" : "Off", isOn: binding)
            .toggleStyle(.switch).controlSize(.small)
            .accessibilityLabel("Enable \(feature.title) for all profiles")
            .accessibilityIdentifier("enabled." + feature.rawValue)
    }
}

struct ProfilePicker: View {
    @Bindable var model: Model
    var includeSelection = false
    var body: some View {
        Menu {
            ForEach(model.prefs.profiles.filter { includeSelection || $0.id != Preset.selection.id }) { p in
                Button {
                    model.editID = p.id
                } label: {
                    if model.editID == p.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                }
            }
            Divider()
            Button("Manage App Profiles…") { model.page = .profiles }
        } label: {
            Label(model.editing.name, systemImage: "square.stack.3d.up").lineLimit(1)
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible)
        .tint(Color.iris)
        .font(.system(size: 13, weight: .medium))
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10).frame(height: 30)
        .background(Color.panel, in: Capsule()).overlay(Capsule().stroke(Color.softLine))
        .accessibilityLabel("Editing profile, \(model.editing.name)")
    }
}

struct LivePage: View {
    @Bindable var model: Model
    var body: some View {
        VStack(spacing: 17) {
            HStack {
                Image(systemName: "macbook").font(.system(size: 15))
                Text(model.globalMessage ?? model.touchMessage).lineLimit(1).help(
                    model.globalMessage ?? model.touchMessage)
                if !model.touchConnected { Button("Reconnect") { model.retryHardware?() }.buttonStyle(.link) }
                Spacer()
                if model.live.simulated {
                    Label("Demo", systemImage: "play.circle.fill").foregroundStyle(Color.iris)
                } else if let p = model.live.currentProfile {
                    Text(model.lastAppName).lineLimit(1)
                    Label(p.name, systemImage: "square.stack.3d.up").foregroundStyle(Color.iris).lineLimit(1)
                } else {
                    Text("Practice with").help("Ripple only previews gestures in this window.")
                    ProfilePicker(model: model, includeSelection: true)
                }
            }.foregroundStyle(Color.detail).font(.system(size: 13))
                .frame(height: 31)
            GeometryReader { proxy in
                ZStack {
                    DotField().mask(
                        RadialGradient(
                            colors: [.black, .black.opacity(0.68), .clear], center: .center,
                            startRadius: proxy.size.height * 0.4, endRadius: proxy.size.width * 0.54))
                    Trackpad(model: model, interactive: true)
                        .padding(.vertical, 16).padding(.horizontal, 50)
                }
            }
            .frame(maxWidth: 940, maxHeight: 510)
            ReadoutBar(reader: model.live)
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous).fill(model.demoFeature.color.opacity(0.10))
                    Image(systemName: model.demoFeature.icon).font(.system(size: 21, weight: .medium)).foregroundStyle(
                        model.demoFeature.color)
                }.frame(width: 45, height: 45)
                VStack(alignment: .leading, spacing: 6) {
                    Menu {
                        ForEach(Feature.allCases) { f in
                            Button {
                                model.demoFeature = f
                            } label: {
                                Label(f.title, systemImage: f.icon)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Try \(model.demoFeature.title.lowercased())").font(
                                .system(size: 15, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                        }.foregroundStyle(Color.ink)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Color.iris).fixedSize()
                    Text(model.hint(for: model.demoFeature)).font(.system(size: 13))
                        .foregroundStyle(Color.detail).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 3)
                DemoButton(model: model, feature: model.demoFeature)
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.pair(0xefedfc, 0x2a283d), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.padding(.horizontal, 30).padding(.bottom, 26).frame(maxHeight: .infinity, alignment: .top)
            .task { await model.observeLevels() }
    }
}

extension Model {
    func hint(for feature: Feature) -> String {
        var text = feature.hint
        if !prefs.bottomAnchorLeft && feature == .thumb {
            text = text.replacingOccurrences(of: "lower left", with: "lower right")
        }
        if !prefs.bottomAnchorLeft && feature == .peek {
            text = text.replacingOccurrences(of: "lower right", with: "lower left")
        }
        if feature == .talk && prefs.talkWithOneFinger {
            text =
                "Hold one finger at the very top center while muted. Lift to release the call app’s temporary unmute shortcut."
        }
        if feature == .middle {
            if let cmd = controls.middleAction {
                text = "Tap with three fingers for \(cmd.title)."
            } else if prefs.middleDrag {
                text =
                    "Tap three fingers to middle-click a link. Hold still for a tick, then drag with all three to pan in supported apps."
            }
        }
        if feature == .dial {
            if prefs.dialKey == .none {
                text = "Turn two fingers like a knob. Spread them farther apart for finer control."
            } else {
                text = text.replacingOccurrences(of: "the modifier", with: prefs.dialKey.title)
            }
        }
        if feature == .peek && !prefs.peekOnClick {
            text = text.replacingOccurrences(of: " or click to switch", with: "")
        }
        return text
    }
}

struct DemoButton: View {
    let model: Model
    let feature: Feature
    var body: some View {
        Button {
            if model.live.simulated { model.stopDemo() } else { model.play(feature) }
        } label: {
            Label(
                model.live.simulated ? "Stop demo" : "Play demo",
                systemImage: model.live.simulated ? "stop.fill" : "play.fill")
        }.buttonStyle(AccentButton()).accessibilityIdentifier("demo." + feature.rawValue)
    }
}

private struct ReadoutBar: View {
    let reader: LiveReadout
    var body: some View {
        HStack(spacing: 21) {
            Label(
                "\(reader.contacts.count) \(reader.contacts.count == 1 ? "touch" : "touches")",
                systemImage: "hand.point.up.left"
            )
            .frame(width: 102, alignment: .leading)
            Divider().frame(height: 17)
            HStack(spacing: 8) {
                Text("Strength")
                HStack(spacing: 3) {
                    ForEach(0..<12, id: \.self) { i in
                        Capsule().fill(Double(i) / 12 < reader.strength ? Color.iris : Color.detail.opacity(0.20))
                            .frame(width: 4, height: 14)
                    }
                }.accessibilityLabel("Estimated strength \(Int(reader.strength*100)) percent")
            }.help("Estimated from the area of contact, not a force measurement.")
            Divider().frame(height: 17)
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg").foregroundStyle(Color.iris)
                Text(reader.title).lineLimit(1).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                Text(reader.detail).font(.system(size: 12)).lineLimit(1).layoutPriority(-1)
            }
        }.font(.system(size: 13, weight: .medium)).foregroundStyle(Color.detail).monospacedDigit()
            .padding(.horizontal, 18).frame(height: 53)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.softLine, lineWidth: 0.8))
    }
}

struct PermissionSheet: View {
    let model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RippleMark()
            Text("Use gestures across your Mac").font(.title2.weight(.semibold))
            Text(
                "Allow Ripple in Accessibility so it can move windows, send your shortcuts and keep a gesture from also scrolling the page."
            ).fixedSize(horizontal: false, vertical: true)
            Text(
                "Touch data stays in memory. Ripple checks when you type to prevent accidental gestures. It saves only shortcuts you record."
            ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(
                "Screen Recording is only needed for window previews and capture. Push to talk uses your call app’s shortcut."
            ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Keep practicing") { model.requestPermission = false }.keyboardShortcut(.cancelAction)
                Button("Open Accessibility") {
                    model.requestPermission = false; model.onEnableRequest?()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width: 430)
    }
}
