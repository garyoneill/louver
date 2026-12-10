import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The apps whose windows Louver doesn't touch (the App Switcher still lists them).
struct AppsPane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            PaneHeader(tab: .apps, subtitle: "Louver doesn’t snap, move or resize windows in these apps.")

            Section {
                if settings.excludedBundleIDs.isEmpty {
                    EmptyRow(text: "No Ignored Apps")
                } else {
                    ForEach(settings.excludedBundleIDs, id: \.self) { id in
                        HStack {
                            AppLabel(bundleID: id)
                            Spacer()
                            removeButton(name: AppLabel.name(for: id)) { settings.excludedBundleIDs.removeAll { $0 == id } }
                        }
                    }
                }
            } footer: {
                HStack {
                    Text("Snapping shortcuts go to the app instead. The App Switcher still works.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    appMenu("Add App") { id in
                        if !settings.excludedBundleIDs.contains(id) { settings.excludedBundleIDs.append(id) }
                    } filter: { id in !settings.excludedBundleIDs.contains(id) }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Rows

    private func removeButton(name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help("Remove")
        .accessibilityLabel("Remove \(name)")
    }

    /// "Add" menu listing running apps, plus "Choose from Applications…".
    private func appMenu(_ title: String, add: @escaping (String) -> Void, filter: @escaping (String) -> Bool) -> some View {
        Menu(title) {
            let apps = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                    && $0.bundleIdentifier != Bundle.main.bundleIdentifier && filter($0.bundleIdentifier!) }
                .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            ForEach(apps, id: \.processIdentifier) { app in
                Button {
                    add(app.bundleIdentifier!)
                } label: {
                    if let icon = app.icon { Image(nsImage: Self.menuIcon(icon)) }
                    Text(app.localizedName ?? app.bundleIdentifier ?? "")
                }
            }
            if !apps.isEmpty { Divider() }
            Button("Choose from Applications…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.application]
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.allowsMultipleSelection = true
                guard panel.runModal() == .OK else { return }
                for url in panel.urls {
                    if let id = Bundle(url: url)?.bundleIdentifier, filter(id) { add(id) }
                }
            }
        }
        .fixedSize()
    }

    static func menuIcon(_ image: NSImage) -> NSImage {
        let copy = image.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}

/// The empty state.
private struct EmptyRow: View {
    let text: String
    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
            .padding(.vertical, 6)
    }
}

/// App icon + name for a bundle ID (works whether or not the app is running).
private struct AppLabel: View {
    let bundleID: String

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: icon).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
            Text(Self.name(for: bundleID)).lineLimit(1)
        }
    }

    static func name(for bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }

    private var icon: NSImage {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!
    }
}
