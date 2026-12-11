import AppKit
import ApplicationServices

/// Tracks Accessibility permission and notices when it's granted or revoked, without a relaunch.
@MainActor
final class PermissionsManager: ObservableObject {
    @Published private(set) var isTrusted = AXIsProcessTrusted()

    /// Called whenever trust flips.
    var onChange: ((Bool) -> Void)?

    private var timer: Timer?
    private var distributedObserver: NSObjectProtocol?

    init() {
        // The system posts this when anything in the Accessibility list changes. It arrives
        // slightly before the new state is readable, so re-check after a short delay.
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.check() }
        }
        schedulePolling()
    }

    /// Polls once a second while waiting for permission, and every few seconds afterwards
    /// so we notice if the user revokes it. AXIsProcessTrusted is a cheap local call.
    private func schedulePolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: isTrusted ? 3 : 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func check() {
        let trusted = AXIsProcessTrusted()
        guard trusted != isTrusted else { return }
        isTrusted = trusted
        schedulePolling()
        if trusted { closeSystemRequest() }
        onChange?(trusted)
    }

    /// macOS's request ("Louver would like to control this Mac…") stays on screen until one of
    /// its buttons is clicked, even after Louver has been switched on in System Settings. Once
    /// access is granted it has nothing left to ask, so it's closed: its process quits politely,
    /// and macOS starts it again the next time any app asks. Only a request that names Louver
    /// is closed, read now that Louver can read other windows.
    private func closeSystemRequest() {
        guard Self.isSystemRequestShowing else { return }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.accessibility.universalAccessAuthWarn") {
            // Its text names the app it's asking for. If it can't be read, it's closed only when
            // Louver itself asked this launch.
            guard let mentions = Self.request(of: app.processIdentifier, mentions: "Louver") ?? (promptedThisLaunch ? true : nil),
                  mentions else { continue }
            app.terminate()
            Log.app.notice("Closed macOS's Accessibility request: access is granted")
        }
    }

    /// Whether any text in that process's windows names the app; nil if nothing could be read.
    private static func request(of pid: pid_t, mentions name: String) -> Bool? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        func texts(in element: AXUIElement, depth: Int) -> [String] {
            guard depth < 6 else { return [] }
            var found: [String] = []
            for attribute in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let text = value as? String {
                    found.append(text)
                }
            }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
               let list = children as? [AXUIElement] {
                for child in list { found += texts(in: child, depth: depth + 1) }
            }
            return found
        }
        let all = texts(in: app, depth: 0)
        return all.isEmpty ? nil : all.contains { $0.contains(name) }
    }

    private var promptedThisLaunch = false

    /// Opens System Settings › Privacy & Security › Accessibility.
    ///
    /// On a Mac that has never run Louver, the only thing that puts Louver in that list is
    /// macOS's own request ("Louver would like to control this computer…"), and that request
    /// has its own Open System Settings button, which opens the right page and closes it. So
    /// the first time, only the request is shown: opening System Settings as well would leave
    /// the request hanging on screen. If it doesn't appear (macOS has shown it before), Louver
    /// opens System Settings itself.
    func openAccessibilitySettings() {
        guard !isTrusted, !promptedThisLaunch else { openSettingsPage(); return }
        promptedThisLaunch = true
        showSystemPrompt()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, !self.isTrusted, !Self.isSystemRequestShowing else { return }
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            if front != "com.apple.systempreferences" { self.openSettingsPage() }
        }
    }

    private func openSettingsPage() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    /// Whether macOS's Accessibility request is on screen right now. (Its process,
    /// universalAccessAuthWarn, runs all the time; only a window means the request is up.)
    private static var isSystemRequestShowing: Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { (($0[kCGWindowOwnerName as String] as? String) ?? "").localizedCaseInsensitiveContains("universalAccessAuthWarn") }
    }

    /// Shows the system's own "would like to control this computer" alert, which also adds
    /// Louver to the Accessibility list if it's missing.
    func showSystemPrompt() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
