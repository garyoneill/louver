import SwiftUI

struct ShortcutsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var confirmReset = false
    /// The trigger whose keys the keyboard picture shows.
    @State private var shownTrigger: TriggerKey?

    /// Trigger keys that have at least one shortcut, snapping's first.
    private var usedTriggers: [TriggerKey] {
        let used = Set(settings.bindings.values.map(\.trigger))
        let first = [settings.groupTrigger(for: .snapping), settings.groupTrigger(for: .switching)].compactMap { $0 }
        return (first + TriggerKey.allCases).reduce(into: [TriggerKey]()) { result, trigger in
            if used.contains(trigger) && !result.contains(trigger) { result.append(trigger) }
        }
    }

    var body: some View {
        Form {
            PaneHeader(tab: .shortcuts,
                       subtitle: "Hold a trigger key and press a key. Click a shortcut to change it.")

            if let trigger = shownTrigger.flatMap({ usedTriggers.contains($0) ? $0 : nil }) ?? usedTriggers.first {
                Section {
                    VStack(spacing: 12) {
                        HStack {
                            if usedTriggers.count > 1 {
                                Picker("Trigger key", selection: Binding(get: { trigger }, set: { shownTrigger = $0 })) {
                                    ForEach(usedTriggers) { Text($0.symbol).tag($0) }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .fixedSize()
                            }
                            Spacer()
                            // The keyboard the picture is drawn as (here and when a trigger is held).
                            Picker("Keyboard", selection: $settings.keyboardShape) {
                                ForEach(KeyboardShape.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            .help("Draw a UK or a US keyboard")
                            .accessibilityLabel("Keyboard shape")
                        }
                        // Sized to the card, whatever the window's width.
                        GeometryReader { geo in
                            KeyboardMapView(trigger: trigger, settings: settings, unit: (geo.size.width / KeyboardMap.columns).rounded(.down), showsCaptions: false)
                                .frame(width: geo.size.width)
                        }
                        .aspectRatio(KeyboardMap.columns / CGFloat(KeyboardMap.rows), contentMode: .fit)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                } footer: {
                    // (Only promised while the switch for it, below, is on.)
                    Text(settings.cheatSheetEnabled
                         ? "Point at a key for its name. Hold \(trigger.spokenName) by itself to see this larger."
                         : "Point at a key for its name.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("macOS Shortcuts Stay On", selection: $settings.normalShortcutSide) {
                    Text("Left ⌘ and ⌥").tag(KeySide.left)
                    Text("Right ⌘ and ⌥").tag(KeySide.right)
                }
            } footer: {
                Text("\(settings.normalShortcutSide.title) ⌘C still copies. Change this and Louver’s shortcuts move to the other side.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                triggerPicker("App Switcher", detail: "The key you hold to move between apps.", group: .switching)
                triggerPicker("Snapping", detail: "The key you hold to snap and drag windows.", group: .snapping)
                Toggle(isOn: $settings.capsLockRemapEnabled) {
                    Text("Use Caps Lock as a Trigger Key")
                    Text("Caps Lock becomes a trigger key you can pick, and no longer locks capitals.")
                }
                if settings.anyBindingUsesCapsLock && !settings.capsLockRemapEnabled {
                    Label("Some shortcuts use Caps Lock and won’t work until this is on.", systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.callout)
                }
                Toggle(isOn: $settings.cheatSheetEnabled) {
                    Text("Show Shortcuts While Holding a Trigger Key")
                    Text("Hold a trigger key by itself to see its shortcuts.")
                }
            } header: {
                Text("Trigger Keys")
            } footer: {
                Text("Pick the same key for both and the two swap.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("App Switcher") {
                ForEach([WindowAction.previousApp, .nextApp]) { ShortcutRow(action: $0) }
            }
            Section("Arrange") {
                ForEach([WindowAction.leftHalf, .rightHalf, .topHalf, .bottomHalf, .fill, .almostFill, .maximizeHeight, .maximizeWidth,
                         .center, .larger, .smaller, .restore]) { ShortcutRow(action: $0) }
            }
            Section {
                ForEach([WindowAction.sideBySide, .tileAll]) { ShortcutRow(action: $0) }
            } header: {
                Text("Several Windows")
            } footer: {
                Text("Both use your most recent windows. Press again to swap or rotate them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Focus") {
                ForEach([WindowAction.focusLeft, .focusRight, .focusUp, .focusDown]) { ShortcutRow(action: $0) }
            }
            Section("Thirds") {
                ForEach([WindowAction.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds]) { ShortcutRow(action: $0) }
            }
            Section("Quarters") {
                ForEach([WindowAction.topLeft, .topRight, .bottomLeft, .bottomRight]) { ShortcutRow(action: $0) }
            }
            Section("Displays") {
                ForEach([WindowAction.nextDisplay, .previousDisplay]) { ShortcutRow(action: $0) }
            }

            PaneFooterButton(label: "Default Shortcuts", detail: "Reset every shortcut to its original keys.",
                             title: "Restore") { confirmReset = true }
        }
        .formStyle(.grouped)
        .confirmationDialog("Restore default shortcuts?", isPresented: $confirmReset) {
            Button("Restore Defaults", role: .destructive) { settings.resetBindings() }
        } message: {
            Text("Every shortcut is reset. Your other settings stay.")
        }
    }

    private func triggerPicker(_ title: String, detail: String, group: WindowAction.Group) -> some View {
        Picker(selection: Binding<TriggerKey?>(
            get: { settings.groupTrigger(for: group) },
            set: { if let t = $0 { settings.setGroupTrigger(t, for: group) } }
        )) {
            ForEach(TriggerKey.allCases) { Text($0.title).tag(Optional($0)) }
            if settings.groupTrigger(for: group) == nil {
                Divider()
                Text("None").tag(TriggerKey?.none)   // every shortcut in the group is cleared
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

/// One shortcut: title on the left, keycap field on the right, any issue underneath.
private struct ShortcutRow: View {
    let action: WindowAction
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent {
                ShortcutField(action: action)
            } label: {
                HStack(spacing: 10) {
                    ActionIcon(action: action)
                    Text(action.title)
                }
            }
            ForEach(ShortcutConflicts.warnings(for: action, in: settings.bindings, normalSide: settings.normalShortcutSide,
                                               title: settings.displayTitle(for:)),
                    id: \.self) { warning in
                issue(warning)
            }
        }
    }

    @ViewBuilder
    private func issue(_ warning: ShortcutConflicts.Warning) -> some View {
        switch warning.kind {
        case .note:
            // Expected for Louver's own side; nothing to act on, so stay quiet.
            EmptyView()
        case .duplicate:
            Label(warning.text, systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .clash:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(warning.text, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                ForEach(warning.fixes) { fix in
                    Button("Use \(fix == .capsLock ? "Caps Lock" : fix.symbol)") { settings.setTrigger(fix, for: action) }
                        .buttonStyle(.link)
                }
            }
            .font(.footnote)
        }
    }
}
