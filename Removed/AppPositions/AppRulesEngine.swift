import AppKit
import ApplicationServices
import Combine

/// "Always open here": places new windows of apps that have a rule.
///
/// Watches app launches and, for apps with a rule, subscribes to Accessibility
/// "window created" notifications so later windows are placed too. Only standard windows
/// are touched (never dialogs, sheets or panels).
@MainActor
final class AppRulesEngine {
    private let settings: AppSettings
    private let windowManager: WindowManager
    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var axObservers: [pid_t: AXObserver] = [:]
    private var settingsObserver: AnyCancellable?
    private var isRunning = false

    init(settings: AppSettings, windowManager: WindowManager) {
        self.settings = settings
        self.windowManager = windowManager
    }

    func start() {
        isRunning = true
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self?.appLaunched(app) }
        }
        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self?.removeObserver(app.processIdentifier) }
        }
        settingsObserver = settings.$appRules.sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncObservers() }
        }
        syncObservers()
    }

    func stop() {
        isRunning = false
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
        if let terminateObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminateObserver) }
        terminateObserver = nil
        settingsObserver = nil
        for pid in axObservers.keys { removeObserver(pid) }
    }

    /// Applies an app's rule to one of its windows. Fixed-size windows (an app's Settings,
    /// About…) are left where the app puts them. `openedAt` is when the window appeared: if
    /// the user has moved a window since then, the rule stands down.
    func apply(to window: AXWindow, openedAt: Date? = nil) {
        guard isRunning, !settings.isPaused, window.isStandardWindow, !window.isMinimized, !window.isFullScreen,
              window.isResizable, !settings.isExcluded(bundleID: window.bundleIdentifier),
              let rule = settings.rule(for: window.bundleIdentifier) else { return }
        if let openedAt, windowManager.lastUserActionAt > openedAt { return }
        let screen = rule.display.flatMap(ScreenGeometry.screen(withID:))
        windowManager.perform(rule.action, on: window, screen: screen, allowCycling: false)
    }

    // MARK: Launches

    private func appLaunched(_ app: NSRunningApplication) {
        guard settings.rule(for: app.bundleIdentifier) != nil else { return }
        addObserver(for: app.processIdentifier)
        // The first window often appears a moment after launch; wait for it.
        waitForWindow(of: app.processIdentifier, attemptsLeft: 20)
    }

    private func waitForWindow(of pid: pid_t, attemptsLeft: Int) {
        if let window = AXWindow.windows(of: pid).first(where: { $0.isStandardWindow }) {
            apply(to: window)
        } else if attemptsLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.waitForWindow(of: pid, attemptsLeft: attemptsLeft - 1)
            }
        }
    }

    // MARK: New windows of running apps

    private func syncObservers() {
        let ruleApps = Set(settings.appRules.map(\.bundleID))
        let running = NSWorkspace.shared.runningApplications.filter { ruleApps.contains($0.bundleIdentifier ?? "") }
        let wanted = Set(running.map(\.processIdentifier))
        for pid in axObservers.keys where !wanted.contains(pid) { removeObserver(pid) }
        for pid in wanted where axObservers[pid] == nil { addObserver(for: pid) }
    }

    private func addObserver(for pid: pid_t, attempt: Int = 0) {
        guard isRunning, axObservers[pid] == nil else { return }
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, _, refcon in
            guard let refcon else { return }
            let engine = Unmanaged<AppRulesEngine>.fromOpaque(refcon).takeUnretainedValue()
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            let window = AXWindow(element: element, pid: pid)
            // Let the app finish setting up the window before moving it. Electron apps restore
            // their own saved bounds a little later, so apply once more after that, unless
            // the user has moved a window in the meantime (it would jump back).
            let openedAt = Date()
            for delay in [0.15, 0.9] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated { engine.apply(to: window, openedAt: delay > 0.5 ? openedAt : nil) }
                }
            }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        let result = AXObserverAddNotification(observer, app, kAXWindowCreatedNotification as CFString,
                                               Unmanaged.passUnretained(self).toOpaque())
        guard result == .success || result == .notificationAlreadyRegistered else {
            // A just-launched app often isn't ready for Accessibility yet: try again shortly.
            if attempt < 8, NSRunningApplication(processIdentifier: pid) != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 * Double(attempt + 1)) { [weak self] in
                    self?.addObserver(for: pid, attempt: attempt + 1)
                }
            }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axObservers[pid] = observer
    }

    private func removeObserver(_ pid: pid_t) {
        guard let observer = axObservers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}
