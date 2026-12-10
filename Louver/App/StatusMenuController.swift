import AppKit
import Combine
import SwiftUI

/// The menu bar icon. A left click opens a Control Center-style panel (MenuPanelView);
/// a right click opens a small classic menu.
@MainActor
final class StatusMenuController: NSObject, NSWindowDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let settings: AppSettings
    private let permissions: PermissionsManager
    private let conflicts: ConflictDetector
    private let secureInput: SecureInputMonitor
    private var observers = Set<AnyCancellable>()

    private var panel: MenuBarPanel?
    private var hosting: NSHostingView<AnyView>?
    /// When the panel last closed, so a click on the icon that *caused* the close (by taking
    /// focus) doesn't immediately reopen it.
    private var lastClosed = Date.distantPast

    var performAction: ((WindowAction) -> Void)?
    var openSettings: (() -> Void)?
    var showOnboarding: (() -> Void)?
    /// Replays the welcome tour from its first page.
    var showWelcomeTour: (() -> Void)?

    init(settings: AppSettings, permissions: PermissionsManager, conflicts: ConflictDetector, secureInput: SecureInputMonitor) {
        self.settings = settings
        self.permissions = permissions
        self.conflicts = conflicts
        self.secureInput = secureInput
        super.init()

        if let button = statusItem.button {
            button.image = LouverLogo.menuBarImage()
            button.toolTip = "Louver"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            // On the press, not the release, as the system's own menu bar items open.
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }

        // Dim the icon while paused, or while permission is missing.
        settings.$isPaused.combineLatest(permissions.$isTrusted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] paused, trusted in
                guard let self else { return }
                self.statusItem.button?.appearsDisabled = paused || !trusted
                // The dimmed icon looks the same for both, so say which it is.
                let status = !trusted ? "Louver: needs access to move windows"
                    : paused ? "Louver: paused" : "Louver"
                self.statusItem.button?.toolTip = status
                self.statusItem.button?.setAccessibilityLabel(status)
            }
            .store(in: &observers)
    }

    // MARK: Clicks

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        // A secondary click, however it's made (right button, or Control-click).
        if NSApp.currentEvent?.type == .rightMouseDown {
            closePanel(animated: false)
            showContextMenu()
            return
        }
        if NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            // A Control-click arrives as a left press, and the button is still following that
            // press. Opening a menu inside it would leave the button waiting for a release the
            // menu has already taken, so the menu opens once the button is let go.
            closePanel(animated: false)
            whenMouseIsUp { [weak self] in self?.showContextMenu() }
            return
        }
        if panel?.isVisible == true {
            closePanel(animated: true)
        } else if Date().timeIntervalSince(lastClosed) > 0.25 {
            openPanel()
        }
    }

    private var mouseUpTimer: Timer?

    /// Runs `work` as soon as no mouse button is down (straight away if none is). The timer
    /// runs in every run-loop mode, so it keeps going while the button follows a press.
    private func whenMouseIsUp(_ work: @escaping () -> Void) {
        mouseUpTimer?.invalidate()
        let started = Date()
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] timer in
            guard NSEvent.pressedMouseButtons == 0 || Date().timeIntervalSince(started) > 5 else { return }
            timer.invalidate()
            MainActor.assumeIsolated {
                self?.mouseUpTimer = nil
                // After the button has finished with the release, not in the middle of it.
                DispatchQueue.main.async(execute: work)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        mouseUpTimer = timer
    }

    private func showContextMenu() {
        let menu = NSMenu()
        func item(_ title: String, symbol: String, action: Selector, key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
            return item
        }
        // A newer version, when there is one, before everything else.
        if let release = UpdateChecker.shared.available {
            _ = item("\(UpdateChecker.shared.canInstall ? "Install" : "Download") Louver \(VersionNumber.display(release.version))",
                     symbol: "arrow.down.circle", action: #selector(downloadClicked))
            menu.addItem(.separator())
        }
        // What you'd reach for first comes first: pausing, then the one switch worth having here.
        _ = item(settings.isPaused ? "Resume Louver" : "Pause Louver", symbol: settings.isPaused ? "play.fill" : "pause.fill", action: #selector(togglePause))
        item("Dim Other Windows", symbol: "circle.lefthalf.filled", action: #selector(toggleDim)).state = settings.dimInactiveWindows ? .on : .off
        menu.addItem(.separator())
        _ = item("Settings…", symbol: "gearshape", action: #selector(openSettingsClicked), key: ",")
        _ = item("Welcome Tour…", symbol: "hand.wave", action: #selector(showOnboardingClicked))
        menu.addItem(.separator())
        _ = item("About Louver", symbol: "info.circle", action: #selector(showAbout))
        _ = item("Louver Website", symbol: "globe", action: #selector(websiteClicked))
        _ = item("Louver on GitHub", symbol: "chevron.left.forwardslash.chevron.right", action: #selector(sourceClicked))
        _ = item("Contact \(AppInfo.author) on X", symbol: "bubble.left", action: #selector(contactClicked))
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Louver", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quit)
        // Attach the menu just for this click so left clicks keep opening the panel.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openSettingsClicked() { openSettings?() }
    @objc private func showOnboardingClicked() { showWelcomeTour?() }
    @objc private func togglePause() { settings.isPaused.toggle() }
    @objc private func toggleDim() { settings.dimInactiveWindows.toggle() }

    /// Opens Settings on its About page.
    @objc private func showAbout() { AppInfo.showAbout() }
    @objc private func contactClicked() { AppInfo.openProfile() }
    @objc private func websiteClicked() { AppInfo.openWebsite() }
    @objc private func sourceClicked() { AppInfo.openSource() }
    @objc private func downloadClicked() {
        let updates = UpdateChecker.shared
        if updates.canInstall { Task { await updates.install() } } else { updates.openDownload() }
    }

    // MARK: Panel

    #if DEBUG
    /// louver://debug/panel: opens the panel without a click, for checking its layout.
    func openPanelForDebug() { if panel?.isVisible != true { openPanel() } }
    #endif

    private func openPanel() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }

        let actions = MenuPanelActions(
            snap: { [weak self] action in self?.closeThen { self?.performAction?(action) } },
            openSettings: { [weak self] in self?.closeThen { self?.openSettings?() } },
            openAccessibility: { [weak self] in self?.closeThen { self?.showOnboarding?() } },
            quit: { NSApp.terminate(nil) })
        conflicts.refresh()
        let root = AnyView(
            MenuPanelView(settings: settings, permissions: permissions, conflicts: conflicts, secureInput: secureInput,
                          actions: actions)
                .onExitCommand { [weak self] in self?.closePanel(animated: true) }
                // Keep the panel fitted when its content changes while open (e.g. a conflict resolved).
                .background(GeometryReader { geo in Color.clear.preference(key: PanelSizeKey.self, value: geo.size) })
                .onPreferenceChange(PanelSizeKey.self) { [weak self] size in
                    MainActor.assumeIsolated { self?.fitPanel(to: size) }
                }
                // A new identity per opening, so nothing (hover state) carries over.
                .id(UUID())
        )

        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let hosting {
            hosting.rootView = root
        } else {
            let hosting = NSHostingView(rootView: root)
            panel.contentView?.addSubview(hosting)
            self.hosting = hosting
        }
        guard let hosting else { return }
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)

        // Where Battery's menu opens: its right edge under the right edge of the icon's
        // highlight, reaching left from there; 1 pt below the menu bar.
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let pill = pillWidth(for: button) / 2
        var x = buttonFrame.midX + pill - size.width
        // (Kept on the screen if the icon is ever near its left edge.)
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        // Never run off the bottom of a short display.
        let y = max(buttonWindow.frame.minY - 1 - size.height, visible.minY + 6)
        let target = NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)

        // A short drop-in, like Control Center (no movement with Reduce Motion on).
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduceMotion ? target : target.offsetBy(dx: 0, dy: 6), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)   // key without activating Louver: your front app stays in front
        setIconLit(true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }
    }

    /// Resizes the open panel to its content, keeping its top edge under the menu bar.
    private func fitPanel(to size: CGSize) {
        guard let panel, panel.isVisible, size.width > 0, size.height > 0,
              abs(panel.frame.height - size.height) > 0.5 || abs(panel.frame.width - size.width) > 0.5 else { return }
        let top = panel.frame.maxY
        hosting?.frame = NSRect(origin: .zero, size: size)
        let floor = (panel.screen?.visibleFrame.minY ?? -.greatestFiniteMagnitude) + 6
        panel.setFrame(NSRect(x: panel.frame.minX, y: max(top - size.height, floor), width: size.width, height: size.height), display: true)
    }

    private var iconPill: MenuBarIconPill?
    /// The system's highlight behind a menu bar icon: 24 pt tall, about 9 pt wider than the
    /// icon on each side (measured from Battery's on macOS 26).
    private static let pillSize = NSSize(width: 36, height: 24)

    /// Lights the menu bar icon for as long as the panel is open, the way Battery's or Wi-Fi's
    /// stays lit while its menu is.
    ///
    /// Before macOS 26 the button's own highlight does this. From macOS 26 the system only
    /// draws that pill while it is tracking a real menu, and `highlight(true)` shows nothing
    /// (tried four ways on 26.2), so Louver draws the same pill itself.
    /// How wide the highlight is for this button: the system's width, or as much of it as the
    /// status item's window has room for. The panel lines up with this, not with a constant.
    private func pillWidth(for button: NSStatusBarButton) -> CGFloat {
        let room = (button.window?.contentView?.bounds.width ?? button.bounds.width) - 2
        return max(button.bounds.width, min(Self.pillSize.width, room))
    }

    private func setIconLit(_ lit: Bool) {
        guard let button = statusItem.button else { return }
        guard #available(macOS 26.0, *) else {
            button.highlight(lit)
            // The button drops its highlight when the mouse button comes up, which is after
            // this press has been handled, however long it's held: light it again then.
            if lit {
                whenMouseIsUp { [weak self] in
                    if self?.panel?.isVisible == true { button.highlight(true) }
                }
            }
            return
        }
        // The system can rebuild a status item's window (a display change, the icon moved):
        // a pill left in the old one would light nothing.
        if let pill = iconPill, pill.superview == nil || pill.window !== button.window {
            pill.removeFromSuperview()
            iconPill = nil
        }
        if lit, iconPill == nil {
            // Behind the icon, in the status item's window rather than in the button: the pill
            // is wider than the button, as the system's is.
            let pill = MenuBarIconPill(frame: .zero)
            pill.alphaValue = 0
            if let holder = button.window?.contentView, holder !== button {
                holder.addSubview(pill, positioned: .below, relativeTo: nil)
            } else {
                button.addSubview(pill)
            }
            iconPill = pill
        }
        if lit, let pill = iconPill, let holder = pill.superview {
            let around = holder === button ? button.bounds : button.convert(button.bounds, to: holder)
            let size = NSSize(width: pillWidth(for: button), height: min(Self.pillSize.height, holder.bounds.height - 2))
            pill.frame = NSRect(x: (around.midX - size.width / 2).rounded(), y: (around.midY - size.height / 2).rounded(),
                                width: size.width, height: size.height)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = lit ? 0.08 : 0.15
            iconPill?.animator().alphaValue = lit ? 1 : 0
        }
    }

    private func makePanel() -> MenuBarPanel {
        let panel = MenuBarPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self

        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.maskImage = .roundedMask(radius: MenuPanelView.panelRadius)
        panel.contentView = material
        return panel
    }

    private func closePanel(animated: Bool) {
        guard let panel, panel.isVisible else { return }
        lastClosed = Date()
        setIconLit(false)
        guard animated else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    /// Closes the panel, then runs `work` once it's gone (so actions target your front window).
    private func closeThen(_ work: @escaping () -> Void) {
        closePanel(animated: false)
        DispatchQueue.main.async { work() }
    }

    // Clicking anywhere else takes focus away from the panel: close it.
    func windowDidResignKey(_ notification: Notification) {
        closePanel(animated: true)
    }
}

private struct PanelSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// The rounded highlight behind a menu bar icon whose menu is open, drawn to match the
/// system's: a capsule a little wider than the icon, in the label colour at low opacity, so
/// it is light on a dark menu bar and dark on a light one.
private final class MenuBarIconPill: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        // Resolved here, where the current appearance is the menu bar's own.
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.12)).cgColor
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2   // fully rounded, like the system's
    }

    /// Clicks belong to the icon underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A borderless panel that can take keyboard focus (for Esc and hover) without
/// activating Louver, so the app you're working in stays frontmost.
final class MenuBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

extension NSImage {
    /// Stretchable rounded-rect mask; NSVisualEffectView needs a mask image (not a layer
    /// corner radius) to clip its behind-window blur correctly.
    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
