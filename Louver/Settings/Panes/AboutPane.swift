import SwiftUI

/// Settings › About: what Louver is, which version this is, who made it, and whether there's
/// a newer one. Everything "about the app" lives here, so General is only settings.
struct AboutPane: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        Form {
            Section {
                PaneHeaderContent(subtitle: AppInfo.tagline) {
                    // The tile without its own baked-in shadow: SwiftUI draws the shadow here,
                    // where nothing can clip it.
                    Image(nsImage: LouverLogo.tile(PaneHeaderMetrics.iconSize))
                        .resizable()
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
                } title: {
                    Text("Louver")
                }
            }

            Section {
                LabeledContent("Version") {
                    Text(AppInfo.versionLabel).textSelection(.enabled)
                }
                LabeledContent("Built by") {
                    HStack(spacing: 4) {
                        Text("\(AppInfo.author) ·")
                        Link(AppInfo.profile, destination: AppInfo.profileURL)
                            .accessibilityLabel("\(AppInfo.author) on X")
                    }
                    .lineLimit(1)
                }
                LabeledContent("Website") {
                    Link(AppInfo.website, destination: AppInfo.websiteURL)
                }
                LabeledContent("Source Code") {
                    Link(AppInfo.source, destination: AppInfo.sourceURL)
                }
                LabeledContent("Licence") {
                    Text("Free and open source, MIT")
                }
            } footer: {
                Text(AppInfo.copyright).font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $settings.checksForUpdates) {
                    Text("Check for Updates")
                    Text("Looks for a new release on GitHub once a day. Sends nothing about you.")
                }
                Toggle(isOn: $settings.installsUpdatesAutomatically) {
                    Text("Install Updates Automatically")
                    Text("Installs a new release by itself, then reopens Louver while you’re away.")
                }
                .disabled(!settings.checksForUpdates)
                if let release = updates.available {
                    PaneControlRow(label: "Louver \(VersionNumber.display(release.version)) Is Available",
                                   detail: updateDetail(release)) {
                        if updates.canInstall {
                            Button { Task { await updates.install() } } label: { RowButtonLabel(installTitle) }
                                .buttonStyle(.borderedProminent)
                                .disabled(updates.phase != .idle)
                        } else {
                            Button { updates.openDownload() } label: { RowButtonLabel("Download") }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    // (Not "Louver 1.0" again: the version is two rows up.)
                    PaneControlRow(label: "Latest Version",
                                   detail: updates.message ?? "See whether a newer version is out.") {
                        Button { Task { await updates.check(manual: true) } } label: {
                            RowButtonLabel(updates.isChecking ? "Checking" : "Check Now")
                        }
                        .disabled(updates.isChecking)
                    }
                }
            } header: {
                Text("Updates")
            }

            Section {
                PaneControlRow(label: "Welcome Tour", detail: "Go through the welcome tour again.") {
                    Button { AppInfo.showWelcomeTour() } label: { RowButtonLabel("Open") }
                }
                PaneControlRow(label: "Like Louver?", detail: "A star on GitHub helps other Mac users find it.") {
                    Button { AppInfo.openSource() } label: { RowButtonLabel("Star") }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The button's words while an install runs.
    private var installTitle: String {
        switch updates.phase {
        case .idle: return "Install"
        case .downloading: return "Downloading"
        case .installing: return "Installing"
        case .ready: return "Reopening"
        }
    }

    /// What the row under "Louver 1.1 Is Available" says: how far along an install is, why
    /// one failed, or the release's own first line.
    private func updateDetail(_ release: UpdateChecker.Release) -> String {
        switch updates.phase {
        case .downloading(let fraction): return "Downloading from GitHub, \(Int((fraction * 100).rounded())) %."
        case .installing: return "Checking the signature and putting it in place."
        case .ready(let version): return "Louver \(VersionNumber.display(version)) opens when you’re back."
        case .idle:
            if let problem = updates.message { return problem }
            if !updates.canInstall, let why = UpdateInstaller.whyNotInstallable { return why }
            return release.notes ?? "You have \(AppInfo.version)."
        }
    }
}
