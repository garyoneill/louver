import SwiftUI
import AppKit

/// Saved window layouts: rename, apply, update, link and auto-apply per set of displays.
struct LayoutsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var layouts: LayoutManager
    @State private var currentDisplays = LayoutManager.displaySignature()
    @State private var pendingDelete: WindowLayout?

    var body: some View {
        Form {
            PaneHeader(tab: .layouts, subtitle: "Save how your windows are arranged across apps and displays, and bring it back in one click.")

            Section {
                if settings.layouts.isEmpty {
                    Text("No saved layouts.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 6)
                } else {
                    ForEach(settings.layouts) { layout in row(binding(for: layout.id)) }
                }
            } header: {
                Text("Saved Layouts")
            } footer: {
                HStack(alignment: .top) {
                    Text("Rearranged your windows? Click Update to save the layout again. Apps that aren't open are opened for you, and links like louver://layout/Desk work from Shortcuts, Raycast or a script.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save Current Layout") { layouts.saveCurrent(named: layouts.nextName()) }
                        .fixedSize()
                        .disabled(!layouts.isEnabled)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { layouts.normalizeNames() }
        .confirmationDialog("Delete “\(pendingDelete?.name ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { layout in
            Button("Delete Layout", role: .destructive) { layouts.delete(layout) }
        } message: { _ in
            Text("The layout and its shortcut are removed. Your windows stay where they are.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            currentDisplays = LayoutManager.displaySignature()
        }
    }

    /// Looks the layout up by id on every access, so deleting a row can't read a stale index.
    private func binding(for id: UUID) -> Binding<WindowLayout> {
        Binding(
            get: { settings.layouts.first { $0.id == id } ?? WindowLayout(name: "", windows: [], displaySignature: "") },
            set: { new in
                guard let i = settings.layouts.firstIndex(where: { $0.id == id }) else { return }
                var all = settings.layouts
                // Only one layout can apply itself for a given set of displays.
                if new.autoApply && !all[i].autoApply {
                    for j in all.indices where j != i && all[j].displaySignature == new.displaySignature { all[j].autoApply = false }
                }
                if new.name != all[i].name { layouts.lastRenamed = id }
                all[i] = new
                settings.layouts = all
            })
    }

    private func row(_ layout: Binding<WindowLayout>) -> some View {
        let value = layout.wrappedValue
        return HStack(spacing: 10) {
            LayoutThumbnail(layout: value, quiet: true)
                .frame(width: 84, height: 52)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: layout.name)
                    .labelsHidden()
                    .onSubmit { layouts.normalizeNames(edited: layout.id) }
                    .textFieldStyle(.plain)
                    .font(.body)
                    .accessibilityLabel("Layout name")
                Text(value.autoApply ? "\(value.summary) · applies when these displays connect" : value.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let slot = value.slot, WindowAction.layoutSlots.indices.contains(slot - 1) {
                    let slotAction = WindowAction.layoutSlots[slot - 1]
                    HStack(spacing: 6) {
                        Text("Shortcut").font(.caption).foregroundStyle(.secondary)
                        ShortcutField(action: slotAction)
                    }
                    .padding(.top, 2)
                    ForEach(ShortcutConflicts.warnings(for: slotAction, in: settings.bindings, normalSide: settings.normalShortcutSide,
                                                       title: settings.displayTitle(for:)).filter { $0.kind == .duplicate },
                            id: \.self) { warning in
                        Label(warning.text, systemImage: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Button("Apply") { layouts.apply(value) }
                    .accessibilityLabel("Apply \(value.name)")
                Button("Update") { layouts.update(value) }
                    .help("Replace this layout with how your windows are arranged now")
                    .accessibilityLabel("Update \(value.name) to the current windows")
            }
            .disabled(!layouts.isEnabled)
            Menu {
                Button("Update to Current Windows") { layouts.update(value) }
                    .disabled(!layouts.isEnabled)
                if layouts.canRevert(value) {
                    Button("Revert Last Update") { layouts.revert(value) }
                }
                Divider()
                Toggle("Open Apps That Aren't Running", isOn: layout.opensApps)
                Toggle("Hide Other Apps", isOn: layout.hidesOthers)
                Toggle("Apply When These Displays Connect", isOn: layout.autoApply)
                    .disabled(value.displaySignature != currentDisplays && !value.autoApply)
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value.link, forType: .string)
                }
                Divider()
                Button("Delete…", role: .destructive) { pendingDelete = value }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More options for \(value.name)")
            // Delete in plain sight, not only at the bottom of the menu.
            Button(role: .destructive) { pendingDelete = value } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this layout")
            .accessibilityLabel("Delete \(value.name)")
        }
        .contextMenu {
            Button("Apply") { layouts.apply(value) }.disabled(!layouts.isEnabled)
            Button("Update to Current Windows") { layouts.update(value) }.disabled(!layouts.isEnabled)
            Divider()
            Button("Delete…", role: .destructive) { pendingDelete = value }
        }
    }
}
