import AppKit
import SwiftUI

/// Who made Louver and which version this is, defined once and shown in Settings › About and
/// the menus.
enum AppInfo {
    static let author = "Gary O’Neill"
    static let profile = "x.com/garyoneill"
    static let profileURL = URL(string: "https://x.com/garyoneill")!
    static let website = "louver.app"
    static let websiteURL = URL(string: "https://louver.app")!
    /// Where the source lives: issues, pull requests and releases.
    static let source = "github.com/garyoneill/louver"
    static let sourceURL = URL(string: "https://github.com/garyoneill/louver")!
    /// The newest published release (see UpdateChecker). Drafts and pre-releases never show here.
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/garyoneill/louver/releases/latest")!
    /// Every release, for when the newest one can't be named.
    static let releasesURL = URL(string: "https://github.com/garyoneill/louver/releases")!
    static let tagline = "Snap windows and switch apps without leaving the keyboard."

    /// "1.0": the marketing version only, never the build number.
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    /// "1.0"
    static var versionLabel: String { version }

    static var copyright: String {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? "© 2026 \(author)"
    }

    @MainActor
    static func openProfile() {
        NSWorkspace.shared.open(profileURL)
    }

    @MainActor
    static func openWebsite() {
        NSWorkspace.shared.open(websiteURL)
    }

    @MainActor
    static func openSource() {
        NSWorkspace.shared.open(sourceURL)
    }

    /// Set by the app delegate: open Settings on its About page, and replay the welcome tour.
    @MainActor static var aboutHandler: (() -> Void)?
    @MainActor static var welcomeTourHandler: (() -> Void)?

    /// "About Louver" in the menus opens Settings › About: one place for it, not a second window.
    @MainActor
    static func showAbout() { aboutHandler?() }

    @MainActor
    static func showWelcomeTour() { welcomeTourHandler?() }
}
