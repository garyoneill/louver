import SwiftUI

struct GeneralPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var conflicts: ConflictDetector
    @ObservedObject var permissions: PermissionsManager
    @StateObject private var launchAtLogin = LaunchAtLogin()
    @State private var confirmReset = false

    var body: some View {
        Form {
            if !permissions.isTrusted || settings.isPaused {
                Section { StatusCard(permissions: permissions) }
            } else {
                PaneHeader(tab: .general, subtitle: "How Louver starts and where it shows up.")
            }

            Section {
                Toggle(isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) })) {
                    Text("Open at Login")
                    Text("Start Louver when you log in.")
                }
                if launchAtLogin.needsApproval {
                    PaneControlRow(label: "Waiting for Approval", detail: "Allow Louver in System Settings › Login Items.") {
                        Button { launchAtLogin.openLoginItemsSettings() } label: { RowButtonLabel("Open") }
                    }
                }
                Toggle(isOn: $settings.showInDock) {
                    Text("Show in Dock")
                    Text("The menu bar icon stays either way.")
                }
            } footer: {
                if let error = launchAtLogin.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }

            Section {
                Toggle(isOn: $settings.dimInactiveWindows) {
                    Text("Dim Other Windows")
                    Text("Darkens every window except the one you’re using.")
                }
                if settings.dimInactiveWindows {
                    LabeledContent("Dimming") {
                        HStack(spacing: 10) {
                            Slider(value: Binding(get: { settings.dimAmount },
                                                  set: { settings.dimAmount = ($0 * 20).rounded() / 20 }), in: 0.1...0.7) {
                                Text("Dimming")
                            }
                            .labelsHidden()
                            .frame(width: 180)
                            .accessibilityValue("\(Int((settings.dimAmount * 100).rounded())) percent")
                            Text("\(Int((settings.dimAmount * 100).rounded()))%")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }

            if !conflicts.conflicts.isEmpty {
                Section {
                    ForEach(conflicts.conflicts) { conflict in
                        HStack(spacing: 10) {
                            if let icon = conflict.icon {
                                Image(nsImage: icon).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                            }
                            Text(conflict.name)
                            Spacer()
                            Button { conflicts.resolve(conflict) } label: { RowButtonLabel(conflict.kind == .systemTiling ? "Turn Off" : "Quit") }
                                .accessibilityLabel(conflict.kind == .systemTiling ? "Turn off macOS window tiling" : "Quit \(conflict.name)")
                        }
                    }
                } header: {
                    Text("Also Arranging Windows")
                } footer: {
                    Text("These apps move windows too, and may use the same shortcuts.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            PaneFooterButton(label: "Default Settings",
                             detail: "Restores settings and shortcuts. Open at Login and ignored apps stay.",
                             title: "Restore") { confirmReset = true }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin.refresh() }
        .confirmationDialog("Restore all settings to their defaults?", isPresented: $confirmReset) {
            Button("Restore Defaults", role: .destructive) { settings.resetAll() }
        } message: {
            Text("Every setting and shortcut is restored. Open at Login and your ignored apps stay.")
        }
    }
}

/// Shown at the top of General when something needs attention: missing access or paused.
/// The same shape as every page header, with the fix on the right.
private struct StatusCard: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        PaneHeaderContent(subtitle: permissions.isTrusted ? "Paused. Shortcuts and drag to snap are off."
                                                          : "Allow access so Louver can move your windows.") {
            Image(nsImage: LouverLogo.tile(PaneHeaderMetrics.iconSize))
                .resizable()
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        } title: {
            HStack(spacing: 6) {
                Text("Louver")
                Circle().fill(permissions.isTrusted ? Color.yellow : .orange).frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
        } accessory: {
            if !permissions.isTrusted {
                Button { permissions.openAccessibilitySettings() } label: { RowButtonLabel("Allow Access") }
                    .buttonStyle(.borderedProminent)
            } else {
                Button { settings.isPaused = false } label: { RowButtonLabel("Resume") }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
