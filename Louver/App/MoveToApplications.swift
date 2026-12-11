import AppKit
import Security

/// Opened straight from the disk image (or from Downloads), macOS runs Louver from a hidden,
/// read-only copy ("App Translocation") at a path that changes every launch. Open at Login
/// would then point at nothing, and the Accessibility permission wouldn't stick. So the first
/// thing Louver does there is offer to move itself to Applications and reopen from there: one
/// click, instead of quitting and dragging.
///
/// The copy in Applications is checked before anything there is replaced, a newer Louver
/// already there is never replaced by an older one, and only a disk image is ejected, never a
/// real drive.
@MainActor
enum MoveToApplications {
    /// Where this copy really is: for a translocated copy, the place it was opened from.
    private static var realPath: String { originalPath() ?? Bundle.main.bundlePath }

    private static var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    /// The disk image volume this copy sits on ("/Volumes/Louver"), if it's on one.
    private static var diskImageVolume: String? {
        let path = realPath
        let parts = path.split(separator: "/")
        guard path.hasPrefix("/Volumes/"), parts.count >= 2 else { return nil }
        let volume = "/" + parts[0] + "/" + parts[1]
        return mountedDiskImages().contains(volume) ? volume : nil
    }

    /// Whether the folder it was opened from is already an Applications folder (put there some
    /// way other than the Finder, so macOS still treats it as a fresh download).
    private static var isInApplications: Bool {
        let folder = (realPath as NSString).deletingLastPathComponent
        return folder == "/Applications" || folder == NSHomeDirectory() + "/Applications"
    }

    /// Offers the move. Returns true when Louver is quitting to reopen from Applications.
    static func offerIfNeeded() -> Bool {
        guard isTranslocated || diskImageVolume != nil else { return false }
        // Already in Applications: no question to ask. Mark it as opened and reopen it there.
        if isTranslocated, isInApplications {
            clearDownloadMark(URL(fileURLWithPath: realPath))
            return reopen(URL(fileURLWithPath: realPath), ejecting: nil)
        }
        let alert = NSAlert()
        alert.messageText = "Move Louver to Applications?"
        alert.informativeText = "Louver is running from the disk image. In Applications it can open at login and keep its permission to move windows."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        NSApp.activateCompat()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            let destination = try move()
            return reopen(destination, ejecting: diskImageVolume)
        } catch {
            let failed = NSAlert()
            failed.alertStyle = .warning
            failed.messageText = "Louver couldn’t move itself"
            failed.informativeText = "\(error.localizedDescription)\n\nQuit Louver, drag it into Applications, then open it from there."
            failed.addButton(withTitle: "OK")
            failed.runModal()
            return false
        }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Puts this Louver in Applications and returns where it is. A Louver already there that
    /// is the same version or newer is kept, and that one is opened instead.
    private static func move() throws -> URL {
        let fileManager = FileManager.default
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let folder: URL
        if fileManager.isWritableFile(atPath: system.path) {
            folder = system
        } else {
            // Not an administrator: the Applications folder in the home folder works the same.
            folder = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let destination = folder.appendingPathComponent("Louver.app")

        if fileManager.fileExists(atPath: destination.path), isIntact(destination),
           !VersionNumber.isNewer(AppInfo.version, than: version(of: destination)) {
            clearDownloadMark(destination)
            return destination
        }

        // Copy beside it under a temporary name, check the copy, and only then put it in place.
        // ditto keeps the signature and Apple's notarization ticket.
        let staged = folder.appendingPathComponent(".Louver-move-\(UUID().uuidString).app")
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copy.arguments = [Bundle.main.bundlePath, staged.path]
        copy.standardInput = FileHandle.nullDevice
        try copy.run()
        copy.waitUntilExit()
        guard copy.terminationStatus == 0, isIntact(staged) else {
            try? fileManager.removeItem(at: staged)
            throw Failure("The copy in \(folder.lastPathComponent) didn’t come out whole.")
        }
        clearDownloadMark(staged)
        do {
            if fileManager.fileExists(atPath: destination.path) {
                // An older Louver: swapped in one step, and the old one goes.
                _ = try fileManager.replaceItemAt(destination, withItemAt: staged, backupItemName: nil, options: [])
            } else {
                try fileManager.moveItem(at: staged, to: destination)
            }
        } catch {
            try? fileManager.removeItem(at: staged)
            throw Failure("Louver couldn’t be put in \(folder.lastPathComponent): \(error.localizedDescription)")
        }
        Log.app.notice("Moved Louver to \(destination.path, privacy: .public)")
        return destination
    }

    /// Once this copy has quit: eject the disk image it came from, if any, then open `app`.
    private static func reopen(_ app: URL, ejecting volume: String?) -> Bool {
        let pid = ProcessInfo.processInfo.processIdentifier
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", """
            while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done
            if [ -n "$2" ]; then /usr/bin/hdiutil detach "$2" >/dev/null 2>&1; fi
            /usr/bin/open "$1"
            """, "sh", app.path, volume ?? ""]
        do { try waiter.run() } catch { return false }
        NSApp.terminate(nil)
        return true
    }

    /// The moved copy no longer counts as a fresh download, so macOS runs it from where it is
    /// instead of from another hidden copy. It is the same notarized Louver that was just opened.
    private static func clearDownloadMark(_ app: URL) {
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", app.path]
        xattr.standardOutput = FileHandle.nullDevice
        xattr.standardError = FileHandle.nullDevice
        try? xattr.run()
        xattr.waitUntilExit()
    }

    private static func version(of app: URL) -> String {
        Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// The copy's signature is complete and valid, and it is Louver.
    private static func isIntact(_ app: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("identifier \"app.louver.Louver\"" as CFString, [], &requirement) == errSecSuccess
        else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), requirement) == errSecSuccess
    }

    /// Mount points of the disk images that are open right now.
    private static func mountedDiskImages() -> Set<String> {
        let info = Process()
        info.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        info.arguments = ["info", "-plist"]
        let pipe = Pipe()
        info.standardOutput = pipe
        info.standardError = FileHandle.nullDevice
        info.standardInput = FileHandle.nullDevice
        guard (try? info.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        info.waitUntilExit()
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = plist["images"] as? [[String: Any]] else { return [] }
        var points = Set<String>()
        for image in images {
            for entity in image["system-entities"] as? [[String: Any]] ?? [] {
                if let point = entity["mount-point"] as? String { points.insert(point) }
            }
        }
        return points
    }

    /// Where a translocated copy really lives. macOS has no public call for this, so it's looked
    /// up at run time; without it, the disk image simply isn't ejected.
    private static func originalPath() -> String? {
        guard isTranslocated,
              let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(handle, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let function = unsafeBitCast(symbol, to: Original.self)
        return (function(Bundle.main.bundleURL as CFURL, nil)?.takeRetainedValue() as URL?)?.path
    }
}
