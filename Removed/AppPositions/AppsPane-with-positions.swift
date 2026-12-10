import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Per-app behavior: where apps open, and which apps Louver ignores.
struct AppsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var screens = NSScreen.screens

    /// Places an app position can use.
    private let ruleActions: [WindowAction] = [.leftHalf, .rightHalf, .topHalf, .bottomHalf,
                                               .topLeft, .topRight, .bottomLeft, .bottomRight,
                                               .leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds,
                                               .fill, .almostFill, .maximizeHeight, .maximizeWidth, .center]

    var body: some View {
        Form {
            PaneHeader(tab: .apps, subtitle: "Choose where apps open, and which apps Louver leaves alone.")

            Section {
                if settings.appRules.isEmpty {
                    EmptyRow(text: "No app positions. Choose Add App to give an app's new windows a place.")
                } else {
                    ForEach(settings.appRules) { rule in ruleRow(rule) }
                }
            } header: {
                Text("App Positions")
            } footer: {
                HStack {
                    Text("New windows of these apps open in their chosen place.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    appMenu("Add App") { id in
                        settings.setRule(AppRule(bundleID: id, action: .rightHalf, display: nil))
                    } filter: { id in settings.rule(for: id) == nil }
                }
            }

            Section {
                if settings.excludedBundleIDs.isEmpty {
                    EmptyRow(text: "No ignored apps.")
                } else {
                    ForEach(settings.excludedBundleIDs, id: \.self) { id in
                        HStack {
                            AppLabel(bundleID: id)
                            Spacer()
                            removeButton(name: AppLabel.name(for: id)) { settings.excludedBundleIDs.removeAll { $0 == id } }
                        }
                    }
                }
            } header: {
                Text("Ignored Apps")
            } footer: {
                HStack {
                    Text("Louver won't move these apps' windows.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    appMenu("Add App") { id in
                        if !settings.excludedBundleIDs.contains(id) { settings.excludedBundleIDs.append(id) }
                    } filter: { id in !settings.excludedBundleIDs.contains(id) }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
    }

    // MARK: Rows

    private func ruleRow(_ rule: AppRule) -> some View {
        HStack(spacing: 10) {
            AppLabel(bundleID: rule.bundleID)
            Spacer()
            Picker("Position", selection: Binding(
                get: { rule.action },
                set: { var r = rule; r.action = $0; settings.setRule(r) }
            )) {
                ForEach(ruleActions) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("Position for \(AppLabel.name(for: rule.bundleID))")
            if screens.count > 1 || rule.display != nil {
                Picker("Display", selection: Binding(
                    get: { rule.display ?? "" },
                    set: { var r = rule; r.display = $0.isEmpty ? nil : $0; settings.setRule(r) }
                )) {
                    Text("Any Display").tag("")
                    ForEach(screens, id: \.self) { screen in
                        Text(screen.localizedName).tag(ScreenGeometry.id(of: screen))
                    }
                    if let display = rule.display, ScreenGeometry.screen(withID: display) == nil {
                        Text("Disconnected Display").tag(display)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Display for \(AppLabel.name(for: rule.bundleID))")
            }
            removeButton(name: AppLabel.name(for: rule.bundleID)) { settings.appRules.removeAll { $0.id == rule.id } }
        }
    }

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

/// Matching empty state for both sections.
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
