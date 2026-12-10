import SwiftUI

/// Keycap-style shortcut field (like System Settings › Keyboard Shortcuts) plus a ⋯ menu
/// for the trigger key, Restore Default and Clear.
///
/// Recording goes through the event tap so it can tell Left ⌘ from Right ⌘ and see
/// Caps Lock (F18). Holding a trigger while pressing a key records both; a plain key keeps
/// the current trigger. Esc cancels.
struct ShortcutField: View {
    let action: WindowAction
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var hotkeys = HotkeyManager.shared
    @State private var isRecording = false

    private var binding: KeyBinding? { settings.binding(for: action) }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggleRecording) {
                HStack(spacing: 3) {
                    if isRecording {
                        Text("Type Shortcut")
                            .foregroundStyle(.secondary)
                    } else if let binding {
                        KeyCap(binding.trigger.symbol)
                        if binding.extras.contains(.control) { KeyCap("⌃") }
                        if binding.extras.contains(.shift) { KeyCap("⇧") }
                        KeyCap(KeyNames.name(for: binding.keyCode))
                    } else {
                        Text("None")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 6)
                .frame(minWidth: 132, minHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor).opacity(isRecording ? 1 : 0.6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isRecording ? Color.accentColor : Color(nsColor: .separatorColor),
                                      lineWidth: isRecording ? 2 : 0.5)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hotkeys.isRunning)
            .help(hotkeys.isRunning ? "Click, then press the new shortcut. Esc cancels." : "Shortcuts can be changed once Louver is running.")
            .accessibilityLabel("\(action.title) shortcut")
            .accessibilityValue(isRecording ? "Type a shortcut" : (binding?.spokenName ?? "None"))

            Menu {
                Picker("Trigger Key", selection: Binding<TriggerKey>(
                    get: { binding?.trigger ?? settings.defaultBinding(for: action)?.trigger ?? .rightOption },
                    set: { settings.setTrigger($0, for: action) }
                )) {
                    ForEach(TriggerKey.allCases) { Text($0.title).tag($0) }
                }
                .disabled(binding == nil && action.defaultBinding == nil)
                Divider()
                Button("Restore Default") { settings.resetBinding(for: action) }
                    .disabled(settings.isDefault(action))
                Button("Clear Shortcut") { settings.setBinding(nil, for: action) }
                    .disabled(binding == nil)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Trigger key and more")
            .accessibilityLabel("Shortcut Options")
        }
        .onDisappear { if isRecording { hotkeys.cancelRecording() } }
    }

    private func toggleRecording() {
        if isRecording {
            hotkeys.cancelRecording()
            return
        }
        isRecording = true
        hotkeys.beginRecording { recorded in
            isRecording = false
            guard let recorded else { return }
            let trigger = recorded.trigger
                ?? binding?.trigger
                ?? settings.groupTrigger(for: action.group)
                ?? settings.defaultBinding(for: action)?.trigger
                ?? .rightOption
            settings.setBinding(KeyBinding(trigger: trigger, keyCode: recorded.keyCode, extras: recorded.extras), for: action)
            if trigger == .capsLock { settings.capsLockRemapEnabled = true }
        }
    }
}
