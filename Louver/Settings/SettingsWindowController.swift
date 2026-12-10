import AppKit
import SwiftUI

/// Hosts the SwiftUI settings in an AppKit window (we use an AppKit app lifecycle, so the
/// SwiftUI `Settings` scene isn't available).
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: AppSettings
    private let permissions: PermissionsManager
    private let conflicts: ConflictDetector
    private let secureInput: SecureInputMonitor

    init(settings: AppSettings, permissions: PermissionsManager, conflicts: ConflictDetector, secureInput: SecureInputMonitor) {
        self.settings = settings
        self.permissions = permissions
        self.conflicts = conflicts
        self.secureInput = secureInput
    }

    /// Opens Settings, optionally on a specific page (e.g. About from the menus).
    func show(tab: SettingsTab? = nil) {
        if let tab, window != nil {
            NotificationCenter.default.post(name: .louverShowSettingsTab, object: tab.rawValue)
        }
        if window == nil {
            let root = SettingsView(permissions: permissions, initialTab: tab ?? .general).environmentObject(settings).environmentObject(conflicts).environmentObject(secureInput)
            let hosting = NSHostingController(rootView: root)
            if #available(macOS 14.0, *) {
                // No toolbar: each page carries its own header, lined up with its content.
                hosting.sceneBridgingOptions = []
            }
            let window = NSWindow(contentViewController: hosting)
            window.title = "Louver Settings"   // for the Window menu and Mission Control; not drawn
            // Full-size content lets the sidebar run up under the title bar. No title text or
            // toolbar strip: a title there never lines up with the page below it.
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbar = nil
            window.titlebarSeparatorStyle = .none
            window.isReleasedWhenClosed = false
            window.delegate = self
            // Follow the user to whatever Space they're on instead of switching Spaces
            // (or opening silently on another desktop).
            window.collectionBehavior = [.moveToActiveSpace]
            self.window = window
        }
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        // Open in the centre of the screen you're using, every time it's opened: also when
        // it was left open somewhere else and is being called back. (Left where it is only
        // if it's already the window you're in, so changing page doesn't make it jump.)
        if !(window.isVisible && window.isKeyWindow && NSApp.isActive) {
            window.layoutIfNeeded()
            window.centerOnActiveScreen()
        }
        NSApp.bringToFront(window)
    }

    func windowWillClose(_ notification: Notification) {
        HotkeyManager.shared.cancelRecording()
        // The window is hidden, not destroyed, so SwiftUI's onDisappear never runs: say so here.
        NotificationCenter.default.post(name: .louverSettingsDidClose, object: nil)
    }

    /// Clicking into another app mid-recording must not swallow its next keystroke.
    func windowDidResignKey(_ notification: Notification) {
        HotkeyManager.shared.cancelRecording()
    }
}
