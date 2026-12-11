import SwiftUI

struct SwitcherPane: View {
    @EnvironmentObject private var settings: AppSettings

    private var trigger: String {
        settings.binding(for: .nextApp)?.trigger.symbol ?? "Right ⌘"
    }

    private func key(_ action: WindowAction) -> String {
        settings.binding(for: action).map { KeyNames.name(for: $0.keyCode) } ?? (action == .nextApp ? "→" : "←")
    }

    /// One line of the key reference: what it does on the left, its keys on the right.
    private func keys(_ caps: [String], _ title: String, _ detail: String?) -> some View {
        LabeledContent {
            HStack(spacing: 4) { ForEach(caps, id: \.self) { KeyCap($0) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(caps.joined(separator: ", "))
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }

    var body: some View {
        Form {
            PaneHeader(tab: .switcher,
                       subtitle: "Switch apps and windows from the keyboard.")

            Section {
                Toggle(isOn: $settings.appSwitchingEnabled) {
                    Text("App Switcher")
                    Text("Hold \(trigger) and tap \(key(.previousApp)) or \(key(.nextApp)) to move between your open apps. Let go to switch.")
                }
            }

            Section {
                Picker(selection: $settings.appOrder) {
                    ForEach(AppOrder.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Order")
                    Text(settings.appOrder == .launch
                         ? "Apps stay in the order you opened them."
                         : "The app you used last is always next.")
                }
                Toggle(isOn: $settings.includeHiddenApps) {
                    Text("Include Hidden Apps")
                    Text("Also lists hidden apps and apps with no open windows.")
                }
            }
            .disabled(!settings.appSwitchingEnabled)

            Section {
                keys(["←", "→"], "Move Through Apps", "Hold an arrow to keep moving. Let go of \(trigger) to switch.")
                keys(["↓", "↑"], "Show an App’s Windows", "← and → then move through them. ↑ goes back to apps.")
                keys(["A to Z"], "Search", "Type part of an app’s name or a window’s title.")
                keys(["1 to 9"], "Jump to an App", "By its place in the row.")
                keys(["Q", "H"], "Quit or Hide the App", nil)
                keys(["W", "M"], "Close or Minimise the Window", "M also brings a minimised window back.")
                keys(["↩"], "Switch Now", nil)
                keys(["esc"], "Cancel", "Clears the search, or closes without switching.")
            } header: {
                Text("While It’s Open")
            } footer: {
                Text("These keys work while \(trigger) is held. The App Switcher never asks for Screen Recording.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .disabled(!settings.appSwitchingEnabled)
        }
        .formStyle(.grouped)
    }
}
