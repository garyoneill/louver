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
        onChange?(trusted)
    }

    private var promptedThisLaunch = false

    /// Opens System Settings › Privacy & Security › Accessibility.
    func openAccessibilitySettings() {
        // Louver has to be in that list to be switched on, and on a Mac that has never run it,
        // only the system's own request reliably adds it. So the first time, ask through the
        // system as well (its alert has its own Open System Settings button).
        if !isTrusted && !promptedThisLaunch {
            promptedThisLaunch = true
            showSystemPrompt()
        }
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    /// Shows the system's own "would like to control this computer" alert, which also adds
    /// Louver to the Accessibility list if it's missing.
    func showSystemPrompt() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
