import AppKit
import Security

/// Downloads a release's disk image from GitHub, checks it, puts the new Louver in place of
/// this one and reopens it.
///
/// Every step that could go wrong stops before anything is changed on disk, and says why. The
/// new copy is only used if it is signed by the same certificate as the Louver that is
/// running, or with this project's Developer ID team (so macOS keeps its Accessibility
/// permission, and nobody else's build can slip in), and is a newer version. The swap itself is one call that macOS performs as a unit, so a
/// failure leaves the old Louver where it was.
@MainActor
enum UpdateInstaller {
    enum Failure: LocalizedError {
        case notInstallable(String), download(String), image(String), check(String), replace(String)

        var errorDescription: String? {
            switch self {
            case .notInstallable(let why), .download(let why), .image(let why), .check(let why), .replace(let why): return why
            }
        }
    }

    /// Whether this copy can replace itself: it has to be a normal app on a disk it can write,
    /// not one macOS is running from a hidden read-only copy of a download.
    static var canInstallInPlace: Bool { whyNotInstallable == nil }

    static var whyNotInstallable: String? {
        #if DEBUG
        // A development copy never replaces itself with a release, unless an install is being tried.
        if ProcessInfo.processInfo.environment["LOUVER_UPDATE_FEED"] == nil { return "Development copies don’t install updates." }
        #endif
        let bundle = Bundle.main.bundleURL
        if bundle.path.contains("/AppTranslocation/") { return "Move Louver to Applications first." }
        guard FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path) else {
            return "Louver can’t write to the folder it’s in."
        }
        return nil
    }

    /// Downloads `image`, checks the Louver inside and replaces this one with it. Calls
    /// `progress` with 0…1 while downloading. On success the new Louver is in place and
    /// `relaunch()` opens it.
    static func install(from image: URL, expectedVersion: String,
                        progress: @escaping @MainActor (Double) -> Void) async throws {
        if let why = whyNotInstallable { throw Failure.notInstallable(why) }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("LouverUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // 1. Download.
        let dmg = work.appendingPathComponent("Louver.dmg")
        try await download(image, to: dmg, progress: progress)

        // 2. Open the disk image where nobody sees it.
        let mount = work.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", mount.path, dmg.path]) == 0 else {
            throw Failure.image("The downloaded update couldn’t be opened.")
        }
        defer { _ = run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
        let found = mount.appendingPathComponent("Louver.app")
        guard FileManager.default.fileExists(atPath: found.path) else { throw Failure.image("The update has no Louver in it.") }

        // 3. Check it: newer, and signed by the same certificate as this copy.
        let version = Bundle(url: found)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        guard VersionNumber.isNewer(version, than: AppInfo.version) else {
            throw Failure.check("The update is Louver \(version.isEmpty ? "?" : version), not newer than this one.")
        }
        if !expectedVersion.isEmpty, VersionNumber.parts(version) != VersionNumber.parts(expectedVersion) {
            Log.app.notice("Update: GitHub named \(expectedVersion, privacy: .public), the image holds \(version, privacy: .public)")
        }
        try checkSignature(of: found)

        // 4. Copy it next to this one (same disk, so the swap is a rename), check the copy, then swap.
        let target = Bundle.main.bundleURL
        let staged = target.deletingLastPathComponent().appendingPathComponent(".Louver-update-\(UUID().uuidString).app")
        guard run("/usr/bin/ditto", [found.path, staged.path]) == 0 else {
            try? FileManager.default.removeItem(at: staged)
            throw Failure.replace("Louver couldn’t copy the update into place.")
        }
        do {
            try checkSignature(of: staged)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: staged, backupItemName: nil, options: [])
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw Failure.replace("Louver couldn’t replace itself: \(error.localizedDescription)")
        }
        Log.app.notice("Update: Louver \(version, privacy: .public) is in place of \(AppInfo.version, privacy: .public)")
        UserDefaults.standard.set(AppInfo.version, forKey: updatedFromKey)
    }

    /// Opens the Louver now on disk once this one has quit, then quits.
    static func relaunch() {
        let path = Bundle.main.bundleURL.path
        let pid = ProcessInfo.processInfo.processIdentifier
        // A small shell outlives Louver: it waits for this process to end, then opens the new one.
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\" || /usr/bin/open -b app.louver.Louver",
                            "sh", path]
        do {
            try waiter.run()
        } catch {
            // Without the waiter nobody would reopen Louver: stay, and say so.
            Log.app.error("Couldn’t start the relaunch helper: \(error.localizedDescription, privacy: .public)")
            Toast.show("The update is installed. Quit and reopen Louver to use it.", symbol: "arrow.clockwise")
            return
        }
        NSApp.terminate(nil)
    }

    /// The Apple team that signs Louver's releases.
    static let developerTeam = "N9BFHA8Z2P"

    /// Set to the old version just before relaunching, so the new copy can say it was updated.
    static let updatedFromKey = "updatedFromVersion"

    // MARK: Steps

    private static func download(_ url: URL, to destination: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpShouldHandleCookies = false
        let watcher = DownloadProgress(report: progress)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (file, response) = try await session.download(for: request, delegate: watcher)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw Failure.download("GitHub answered \(http.statusCode) for the update.")
            }
            try FileManager.default.moveItem(at: file, to: destination)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.download("The update couldn’t be downloaded. Check your connection and try again.")
        }
    }

    /// The new copy must be intact and meet this copy's own designated requirement: the same
    /// bundle identifier, signed with the same certificate.
    private static func checkSignature(of app: URL) throws {
        var running: SecCode?
        var mine: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure.check("Louver couldn’t read its own signature to compare the update with.")
        }
        var theirs: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &theirs) == errSecSuccess, let theirs else {
            throw Failure.check("The update isn’t signed.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        var status = SecStaticCodeCheckValidity(theirs, flags, requirement)
        if status != errSecSuccess {
            // Also accepted: Louver signed with this project's own Developer ID team (a copy built
            // and signed locally can still take a release).
            var developerID: SecRequirement?
            let text = "identifier \"app.louver.Louver\" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(developerTeam)\""
            if SecRequirementCreateWithString(text as CFString, [], &developerID) == errSecSuccess, let developerID {
                status = SecStaticCodeCheckValidity(theirs, flags, developerID)
            }
        }
        guard status == errSecSuccess else {
            Log.app.error("Update: signature check failed (\(status))")
            throw Failure.check("The update isn’t signed by the same developer as this Louver, so it wasn’t installed.")
        }
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}

/// Reports how much of the download has arrived.
private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @MainActor (Double) -> Void
    init(report: @escaping @MainActor (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in report(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
