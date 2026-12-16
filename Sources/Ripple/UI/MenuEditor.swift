import SwiftUI
import RippleCore
import UniformTypeIdentifiers

@MainActor
enum ApplicationChooser {
    static func choose(_ completion: @escaping (URL) -> Void) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.canChooseFiles = true
        p.prompt = "Choose"
        if let window = NSApp.keyWindow {
            p.beginSheetModal(for: window) { response in if response == .OK, let url = p.url { completion(url) } }
        } else if p.runModal() == .OK, let url = p.url {
            completion(url)
        }
    }
}

struct MenuEditor: View {
    @Bindable var model: Model
    @State private var confirmReset = false
    @State private var over: Int?
    private var profile: Profile { model.editing }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                HStack(spacing: 10) {
                    ProfilePicker(model: model, includeSelection: true)
                    Text(profileSubtitle).font(.system(size: 12)).foregroundStyle(Color.detail).lineLimit(2)
                    Spacer()
                    Button("Reset menu") { confirmReset = true }.buttonStyle(.link)
                        .confirmationDialog(
                            "Restore the original menu for \(profile.name)?", isPresented: $confirmReset
                        ) {
                            Button("Restore menu", role: .destructive) {
                                model.updateProfile(model.editID) { p in
                                    p.commands = Profile(Preset(rawValue: p.id) ?? .standard).commands
                                }
                            }
                            Button("Cancel", role: .cancel) {}
                        }
                }
                HStack(spacing: 22) {
                    VStack(spacing: 12) {
                        GeometryReader { g in
                            ZStack {
                                DotField().mask(
                                    RadialGradient(
                                        colors: [.black, .clear], center: .center, startRadius: 140, endRadius: 260))
                                WheelView(
                                    profile: profile,
                                    selected: model.live.feature == .wheel ? model.live.sector : over ?? model.slot,
                                    diameter: min(380, g.size.width - 16, g.size.height - 14), center: "Menu",
                                    onSlot: { model.slot = $0 },
                                    onCenter: { model.previewWheel?() })
                            }
                        }.frame(height: 390)
                        HStack(spacing: 11) {
                            Button {
                                model.previewWheel?()
                            } label: {
                                Label("Try menu", systemImage: "cursorarrow.motionlines")
                            }
                            .buttonStyle(AccentButton()).accessibilityIdentifier("previewMenu")
                            Button {
                                model.page = .live; model.demoFeature = .wheel; model.play(.wheel)
                            } label: {
                                Label("Show gesture", systemImage: "play.fill")
                            }.buttonStyle(.link)
                        }.frame(height: 34)
                    }.frame(minWidth: 342, maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Directions").font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.ink).padding(.leading, 10).padding(.bottom, 4)
                        ForEach(0..<8, id: \.self) { index in assignment(index) }
                    }.frame(width: 292)
                }
                Hairline()
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(WheelMath.directions[model.slot]) command").font(.system(size: 16, weight: .semibold))
                    Surface {
                        CommandRow(
                            model: model, label: "Command",
                            value: model.profileSetting(\.commands, id: model.editID)[model.slot])
                    }.id(profile.id + String(model.slot))
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "hand.draw")
                        Text(Feature.wheel.hint)
                    }.foregroundStyle(Color.detail).font(.system(size: 12.5)).padding(.leading, 2)
                }
            }.padding(.horizontal, 30).padding(.bottom, 27)
        }
    }

    private var profileSubtitle: String {
        if !model.prefs.autoProfiles && model.editID != Preset.standard.id && model.editID != Preset.selection.id {
            return "Turn on automatic profiles to use this menu."
        }
        if profile.paused || profile.disabled.contains(.wheel) { return "This profile has the menu turned off." }
        switch Preset(rawValue: profile.id) {
        case .standard: return "Used when no other profile matches."
        case .selection:
            return model.prefs.selectionWheel
                ? "Shows when text is selected in supported apps."
                : "Turn on Selected text in App profiles to use this menu."
        case .browser: return "Ardia, Safari, Chrome, Firefox and other supported browsers."
        case .music: return "Used in Spotify and Apple Music."
        case .finder: return "Used in Finder windows and on the desktop."
        case .editor: return "VS Code, Cursor, Xcode and Zed."
        case nil: return "Custom commands for \(profile.name)."
        }
    }
    private func assignment(_ i: Int) -> some View {
        let selected = model.slot == i
        let command = profile.commands[i]
        return HStack(spacing: 0) {
            Button {
                model.slot = i
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up").rotationEffect(.radians(WheelMath.angle(i) + .pi / 2)).font(
                        .system(size: 14, weight: .medium)
                    ).foregroundStyle(selected ? Color.iris : Color.detail)
                        .frame(width: 23, height: 23)
                    Text(WheelMath.directions[i]).font(.system(size: 12)).foregroundStyle(Color.detail)
                    Spacer(minLength: 5)
                    Image(systemName: command.icon).frame(width: 16).foregroundStyle(selected ? Color.iris : Color.ink)
                    Text(command.title).font(.system(size: 13, weight: .medium)).foregroundStyle(
                        selected ? Color.iris : Color.ink
                    ).lineLimit(1)
                        .truncationMode(.middle).frame(maxWidth: 99, alignment: .leading)
                }.padding(.leading, 10).padding(.trailing, 5).frame(height: 41)
                    .contentShape(Rectangle())
            }.buttonStyle(PlainPress())
                .accessibilityLabel("\(WheelMath.directions[i]), \(command.title)")
                .accessibilityIdentifier("slot." + String(i))
                .accessibilityAddTraits(selected ? .isSelected : [])
            Menu {
                CommandChoices(value: model.profileSetting(\.commands, id: profile.id)[i]) { model.slot = i }
                Divider()
                Menu("Swap with") {
                    ForEach(0..<8, id: \.self) { j in
                        if j != i {
                            Button(WheelMath.directions[j] + " · " + profile.commands[j].title) {
                                model.swapWheelSlots(i, j)
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down.circle").font(.system(size: 13))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Color.detail)
                .frame(width: 26, height: 32).padding(.trailing, 5)
                .accessibilityLabel("Change \(WheelMath.directions[i].lowercased()) command")
                .help("Choose a command or swap directions")
        }
        .background(
            selected ? Color.iris.opacity(0.1) : (over == i ? .cloud : .panel), in: RoundedRectangle(cornerRadius: 11)
        )
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? Color.iris.opacity(0.36) : Color.softLine))
        .onHover { if $0 { over = i } else if over == i { over = nil } }
    }
}

struct CommandChoices: View {
    @Binding var value: Command
    var didChoose: () -> Void = {}
    var body: some View {
        ForEach(Action.groups, id: \.0) { group in
            Menu(group.0) {
                ForEach(group.1) { action in
                    Button {
                        didChoose()
                        if action == .app {
                            ApplicationChooser.choose { value = Command(.app, argument: $0.path) }
                        } else if action != value.action {
                            value = Command(action)
                        }
                    } label: {
                        Label(action.title, systemImage: value.action == action ? "checkmark" : action.icon)
                    }
                }
            }
        }
        Divider()
        Button("Off") {
            didChoose(); value = Command(.disabled)
        }
    }
}

struct CommandRow: View {
    let model: Model
    let label: String
    @Binding var value: Command
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingRow(label, icon: value.icon) {
                Menu {
                    CommandChoices(value: $value)
                } label: {
                    Text(value.title).lineLimit(1).truncationMode(.middle)
                }
                .frame(width: 200)
            }
            if value.action == .shortcut {
                ShortcutRecorder(model: model, value: $value.shortcut).padding(.bottom, 12)
            } else if value.action == .workflow {
                HStack(spacing: 14) {
                    Text("Shortcut name").foregroundStyle(Color.detail)
                    TextField("As shown in Apple Shortcuts", text: $value.argument)
                        .textFieldStyle(.roundedBorder)
                }.padding(.bottom, 12)
            }
        }
    }
}

struct ShortcutRecorder: View {
    var model: Model
    @Binding var value: Shortcut?
    @State private var monitor: Any?
    var body: some View {
        HStack(spacing: 12) {
            Text(monitor == nil ? "Record a keyboard shortcut." : "Press the combination, or Esc to cancel.")
                .font(.callout).foregroundStyle(Color.detail)
            Spacer()
            Button(monitor == nil ? (value?.label ?? "Record…") : "Cancel") {
                if monitor != nil { stop(); return }
                model.recordingShortcut = true
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.keyCode != 53 {
                        let keys = event.modifierFlags.intersection([.command, .control, .option, .shift])
                        let glyph =
                            (keys.contains(.control) ? "⌃" : "") + (keys.contains(.option) ? "⌥" : "")
                            + (keys.contains(.shift) ? "⇧" : "") + (keys.contains(.command) ? "⌘" : "")
                        let special: [UInt16: String] = [
                            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
                        ]
                        let key =
                            special[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased()
                            ?? String(event.keyCode)
                        value = Shortcut(key: event.keyCode, flags: UInt64(keys.rawValue), label: glyph + key)
                    }
                    stop()
                    return nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
        .onDisappear { stop() }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil; model.recordingShortcut = false }
    }
}
