import AppKit
import IOKit.pwr_mgt
import Combine

/// Tells you when a newer Louver is out. Once a day it asks GitHub for the newest release of
/// garyoneill/louver, compares its version with this one, and if there's a newer one says so
/// in Settings › About and in the menu bar icon's menu, with a Download button that opens the
/// release on GitHub.
///
/// It doesn't download or install anything, and it sends nothing: it's a plain request for a
/// public page of GitHub's API, with no identifier, no account and no cookies.
///
/// A release is made on GitHub with a tag such as `v1.1`. The first line of its notes is what
/// Settings shows, so keep that line short. Drafts and pre-releases are never offered.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    struct Release: Equatable {
        let version: String
        let url: URL?
        /// The first line of the release notes, short enough for one line in Settings.
        let notes: String?
        /// The release's disk image on GitHub, if it has one Louver can install from.
        let image: URL?
    }

    /// Where an install has got to.
    enum Phase: Equatable {
        case idle
        case downloading(Double)
        case installing
        /// The new Louver is in place and opens when this one quits.
        case ready(String)
    }

    /// The parts of GitHub's answer that matter here.
    private struct GitHubRelease: Decodable {
        let tag_name: String
        let html_url: URL?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?

        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
    }

    /// Where to ask. Debug builds can be pointed at a local file instead (LOUVER_UPDATE_FEED),
    /// shaped like GitHub's answer, to try an install end to end without publishing anything.
    private static var feedURL: URL {
        #if DEBUG
        if let file = ProcessInfo.processInfo.environment["LOUVER_UPDATE_FEED"] { return URL(fileURLWithPath: file) }
        #endif
        return AppInfo.latestReleaseURL
    }

    /// The disk image attached to a release, if it's on this project's releases on GitHub.
    private static func image(in assets: [GitHubRelease.Asset]?) -> URL? {
        let url = assets?.first { $0.name.lowercased().hasSuffix(".dmg") }?.browser_download_url
        #if DEBUG
        if feedURL.isFileURL, let url, url.isFileURL { return url }
        #endif
        guard let url, url.scheme == "https", url.host?.lowercased() == "github.com",
              url.standardized.pathComponents.map({ $0.lowercased() }).starts(with: ["/", "garyoneill", "louver", "releases", "download"])
        else { return nil }
        return url
    }

    /// The first line of the notes that says something, without Markdown marks, cut at a word
    /// to fit one line.
    nonisolated static func firstLine(of body: String?) -> String? {
        guard let body else { return nil }
        let line = body.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#*-•> ")) }
            .first { !$0.isEmpty }
        guard let line else { return nil }
        guard line.count > 64 else { return line }
        let cut = line.prefix(63)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// A version newer than this one, once a check has found it.
    @Published private(set) var available: Release?
    @Published private(set) var isChecking = false
    /// What the last check you asked for found, in a sentence.
    @Published private(set) var message: String?
    @Published private(set) var phase: Phase = .idle

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private static let lastCheckKey = "lastUpdateCheck"
    private static let interval: TimeInterval = 24 * 60 * 60

    /// Starts the daily check (if it's switched on in Settings › About).
    func start() {
        guard timer == nil else { return }
        #if DEBUG
        // LOUVER_UPDATE_TEST=1 with LOUVER_UPDATE_FEED: check and install straight away.
        if ProcessInfo.processInfo.environment["LOUVER_UPDATE_TEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                Task { await self?.check(manual: true); await self?.install() }
            }
        }
        #endif
        // Shortly after launch, then hourly: a check only goes out when a day has passed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }

    private func checkIfDue() {
        guard AppSettings.shared.checksForUpdates else { return }
        let last = defaults.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= Self.interval else { return }
        Task { await check(manual: false) }
    }

    /// Asks GitHub now. `manual` is a click on Check Now: it always answers in words.
    func check(manual: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        defaults.set(Date(), forKey: Self.lastCheckKey)

        var request = URLRequest(url: Self.feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? (Self.feedURL.isFileURL ? 200 : 0)
            if status == 404 {
                // No release published yet: nothing can be newer than this copy.
                available = nil
                if manual { message = "Louver \(AppInfo.version) is the latest version." }
                return
            }
            guard status == 200, data.count < 512_000,
                  let found = try? JSONDecoder().decode(GitHubRelease.self, from: data),
                  found.draft != true, found.prerelease != true else {
                if manual { message = "Couldn’t read the latest release on GitHub. Try again later." }
                retrySoon()
                return
            }
            let release = Release(version: found.tag_name, url: found.html_url, notes: Self.firstLine(of: found.body),
                                  image: Self.image(in: found.assets))
            if VersionNumber.isNewer(release.version, than: AppInfo.version) {
                available = release
                message = nil
                if !manual, AppSettings.shared.installsUpdatesAutomatically, phase == .idle, release.image != nil,
                   UpdateInstaller.canInstallInPlace, defaults.string(forKey: Self.failedVersionKey) != release.version {
                    await install(automatically: true)
                }
            } else {
                available = nil
                if manual { message = "Louver \(AppInfo.version) is the latest version." }
            }
        } catch {
            if manual { message = "Couldn’t reach GitHub. Check your connection and try again." }
            retrySoon()
        }
    }

    /// A check that didn't get an answer (offline, GitHub busy) is tried again within the hour,
    /// not a day later.
    private func retrySoon() {
        defaults.set(Date().addingTimeInterval(-Self.interval + 60 * 60), forKey: Self.lastCheckKey)
    }

    /// Whether the update on offer can be installed from inside Louver (otherwise Download
    /// opens the release on GitHub).
    var canInstall: Bool { available?.image != nil && UpdateInstaller.canInstallInPlace }

    /// Downloads the update from GitHub and puts it in place. Asked for by a click, Louver
    /// reopens straight away; done automatically, it waits until the Mac has been left alone
    /// for a minute, so it never disappears from under someone mid-task.
    func install(automatically: Bool = false) async {
        if case .ready = phase {
            // Already installed and waiting for a quiet moment: asked for, reopen now.
            if !automatically { UpdateInstaller.relaunch() }
            return
        }
        guard phase == .idle else { return }   // one install at a time
        guard let release = available, let image = release.image else {
            if !automatically { openDownload() }
            return
        }
        message = nil
        phase = .downloading(0)
        do {
            try await UpdateInstaller.install(from: image, expectedVersion: release.version) { [weak self] fraction in
                if case .downloading = self?.phase { self?.phase = fraction >= 1 ? .installing : .downloading(fraction) }
            }
            phase = .ready(release.version)
            defaults.removeObject(forKey: Self.failedVersionKey)
            if automatically { relaunchWhenIdle() } else { UpdateInstaller.relaunch() }
        } catch {
            phase = .idle
            message = error.localizedDescription
            // Not tried again by itself: a release that can't be installed shouldn't fail every day.
            // A click on Install still tries.
            defaults.set(release.version, forKey: Self.failedVersionKey)
            Log.app.error("Update failed: \(error.localizedDescription, privacy: .public)")
            if automatically { Toast.show("Louver couldn’t update itself. See Settings › About.", symbol: "exclamationmark.triangle") }
        }
    }

    /// Reopens Louver as the new version once nobody has touched the keyboard or mouse for a
    /// minute, and nothing is keeping the screen awake (a video, a presentation, a call).
    private func relaunchWhenIdle() {
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { timer in
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            guard idle >= 60, !Self.somethingKeepsScreenAwake() else { return }
            timer.invalidate()
            MainActor.assumeIsolated { UpdateInstaller.relaunch() }
        }
    }

    /// A version whose automatic install failed: left for a click on Install.
    private static let failedVersionKey = "failedUpdateVersion"

    /// Whether an app is holding the display awake (video playback, a presentation, a call).
    nonisolated static func somethingKeepsScreenAwake() -> Bool {
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess,
              let dictionary = status?.takeRetainedValue() as? [String: Any] else { return false }
        return (dictionary["PreventUserIdleDisplaySleep"] as? Int ?? 0) > 0
    }

    /// After an update, the first launch of the new version says so once.
    func announceIfUpdated() {
        guard let old = defaults.string(forKey: UpdateInstaller.updatedFromKey) else { return }
        defaults.removeObject(forKey: UpdateInstaller.updatedFromKey)
        guard old != AppInfo.version else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Toast.show("Louver is now version \(AppInfo.version)", symbol: "checkmark.circle")
        }
    }

    /// Opens the release to download the new version from: the one GitHub named if it's on
    /// github.com/garyoneill/louver, otherwise the list of releases.
    func openDownload() {
        if let url = available?.url, url.scheme == "https", url.host?.lowercased() == "github.com",
           url.path.lowercased().hasPrefix("/garyoneill/louver/") {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(AppInfo.releasesURL)
        }
    }
}
