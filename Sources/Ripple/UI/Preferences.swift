import SwiftUI
import RippleCore

struct ScreenAccessRow: View {
    let model: Model
    var body: some View {
        Surface {
            SettingRow(
                "Screen recording",
                info: model.screenAccess
                    ? "Available for Peek and Frame capture." : "Optional. Required to read window or screen pixels.",
                icon: "rectangle.inset.filled.and.person.filled", color: .sky
            ) {
                if model.screenAccess {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.aqua)
                } else {
                    Button("Allow…") { model.requestScreenAccess?() }
                }
            }
        }
    }
}

struct PreferencesPage: View {
    let model: Model
    @State private var confirm = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                SectionTitle("Background")
                Surface {
                    SettingRow("Start at login", info: model.loginStatus.explanation, icon: "power.circle") {
                        if model.loginStatus == .enabled {
                            Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(Color.aqua)
                        }
                        Button(
                            model.loginStatus == .disabled
                                ? "Enable" : model.loginStatus == .needsApproval ? "Allow…" : "Manage…"
                        ) {
                            model.onLoginAction?()
                        }.disabled(model.loginStatus == .unavailable)
                    }
                    Hairline()
                    SettingRow("Automatic updates", info: model.updates.message, icon: "arrow.triangle.2.circlepath") {
                        if model.updates.busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(model.updates.canInstall ? "Update" : "Check now") { model.updates.performAction() }
                                .disabled(!model.updates.supported)
                        }
                        Toggle(
                            "Automatic updates",
                            isOn: Binding(
                                get: { model.updates.automatic }, set: { model.updates.setAutomatic($0) }
                            )
                        ).toggleStyle(.switch).controlSize(.small)
                            .disabled(!model.updates.supported || model.updates.installing)
                    }
                }
                SectionTitle("Access")
                Surface {
                    SettingRow(
                        "Accessibility", info: "Send shortcuts, manage windows and filter recognized gestures.",
                        icon: "accessibility"
                    ) {
                        if model.trusted {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.aqua)
                        } else {
                            Button(model.waitingForAccess ? "Cancel" : "Enable…") { model.toggleActive?() }
                        }
                    }
                    Hairline()
                    SettingRow("Trackpad", info: model.touchMessage, icon: "macbook") {
                        Button("Reconnect") { model.retryHardware?() }
                    }
                }
                ScreenAccessRow(model: model)
                if let issue = model.globalMessage {
                    Text(issue).foregroundStyle(Color.apricot).fixedSize(horizontal: false, vertical: true)
                }
                SectionTitle("Feel")
                Surface {
                    InlineToggle(
                        title: "Keep pointer still",
                        info: "Hold the pointer during gestures. Drawing and normal drags stay free.",
                        value: model.setting(\.keepPointerStill))
                    Hairline()
                    InlineToggle(
                        title: "Haptic feedback", info: "Feel a light tick on supported trackpads.",
                        value: model.setting(\.haptics))
                    Hairline()
                    InlineToggle(
                        title: "Show feedback", info: "Show small on-screen confirmations as controls change.",
                        value: model.setting(\.showFeedback))
                    Hairline()
                    RangeRow("Hold duration", model.setting(\.holdDelay), 0.18...0.8, step: 0.02) {
                        "\(Int(($0*1000).rounded())) ms"
                    }
                    Hairline()
                    RangeRow(
                        "Menu dead zone", info: "How far to move from the center, as a share of trackpad height.",
                        model.setting(\.wheelRadius), 0.045...0.125, step: 0.005
                    ) { String(format: "%.1f%%", $0 * 100) }
                    Hairline()
                    RangeRow(
                        "Typing protection", info: "Ignore new touch gestures just after typing.",
                        model.setting(\.typingDelay), 0...1.5, step: 0.05
                    ) { "\(Int(($0*1000).rounded())) ms" }
                }
                SectionTitle("Keyboard shortcuts")
                Surface {
                    InlineToggle(
                        title: "Listen for shortcuts", info: "While system-wide gestures are enabled.",
                        value: model.setting(\.globalShortcuts))
                    ForEach(Hotkey.allCases, id: \.rawValue) { key in
                        Hairline()
                        SettingRow(key.title) {
                            Text(key.label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.detail)
                        }
                    }
                }
                Surface {
                    SettingRow("Restore defaults", info: "Remove custom profiles and return to practice mode.") {
                        Button("Reset…") { confirm = true }
                            .confirmationDialog("Reset all gestures and profiles?", isPresented: $confirm) {
                                Button("Restore defaults", role: .destructive) {
                                    model.editID = Preset.standard.id
                                    model.prefs = Preferences()
                                }
                                Button("Cancel", role: .cancel) {}
                            }
                    }
                }
                Text("Ripple \(BackgroundService.version)  ·  Built for this Mac")
                    .foregroundStyle(Color.detail).font(.caption)
            }.padding(.horizontal, 30).padding(.bottom, 30)
        }.onAppear { model.refreshPermissions?() }
    }
}

struct ProfilesPage: View {
    @Bindable var model: Model
    @State private var remove = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Surface {
                    InlineToggle(
                        title: "Automatic app profiles",
                        info: "Use the frontmost app’s menu and controls. A custom app profile takes priority.",
                        value: model.setting(\.autoProfiles))
                    Hairline()
                    InlineToggle(
                        title: "Share default controls",
                        info:
                            "Use the same dial, middle click and edges across built-in profiles.",
                        value: model.setting(\.followProfiles))
                    Hairline()
                    InlineToggle(
                        title: "App-specific thumb controls",
                        info: "Use a different set of four commands in each built-in profile.",
                        value: model.setting(\.appThumbs))
                    Hairline()
                    InlineToggle(
                        title: "Selected text menu",
                        info: "Checks the selection length. Text is read only when you choose a text command.",
                        value: model.setting(\.selectionWheel))
                }
                HStack {
                    ProfilePicker(model: model, includeSelection: true)
                    Spacer()
                    if !model.builtIn {
                        Button("Remove…") { remove = true }.foregroundStyle(.red)
                            .confirmationDialog("Remove the profile for \(model.editing.name)?", isPresented: $remove) {
                                Button("Remove", role: .destructive) { model.removeApplication(model.editID) }
                                Button("Cancel", role: .cancel) {}
                            }
                    }
                    Button {
                        ApplicationChooser.choose { model.addApplication($0) }
                    } label: {
                        Label("Add app", systemImage: "plus")
                    }.buttonStyle(AccentButton())
                }
                Surface {
                    InlineToggle(
                        title: model.editID == Preset.selection.id ? "Pause text menu" : "Pause this profile",
                        info: model.editID == Preset.selection.id
                            ? "Keep the app menu even when text is selected."
                            : "Leave all gestures to macOS when this app is active.",
                        value: model.profileSetting(\.paused))
                    Hairline()
                    SettingRow(
                        "Radial menu", info: model.editing.commands.map(\.title).joined(separator: " · "),
                        icon: Feature.wheel.icon
                    ) {
                        Button("Edit menu") { model.page = .feature(.wheel) }
                    }
                    if model.editID != Preset.selection.id {
                        Hairline()
                        InlineToggle(
                            title: "Allow text menu", info: "When the selected text menu is enabled.",
                            value: model.profileSetting(\.useSelection))
                    }
                }
                if model.editID != Preset.selection.id {
                    SectionTitle("Allowed gestures")
                    Surface {
                        ForEach(Feature.allCases) { f in
                            if f != .wheel { Hairline() }
                            SettingRow(
                                f.title, info: model.prefs.defaultOff.contains(f) ? "Turned off for all profiles" : nil,
                                icon: f.icon, color: f.color
                            ) {
                                Toggle(f.title, isOn: model.toggle(f, for: model.editID)).toggleStyle(.switch)
                                    .controlSize(.small)
                                    .disabled(model.prefs.defaultOff.contains(f))
                            }
                        }
                    }
                }
            }.padding(.horizontal, 30).padding(.bottom, 26)
        }
    }
}
