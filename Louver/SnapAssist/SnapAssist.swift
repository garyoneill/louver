import AppKit
import SwiftUI

/// Snap Assist: snap a window to one side and the side left free offers your other windows.
/// Click one (or keep holding the snapping key and press its number) and it fills that side,
/// so two keystrokes make a split screen. It never takes focus, and it gets out of the way
/// the moment you do anything else: any key, any click, Esc, or a few seconds of being ignored.
///
/// It shows icons and titles only, so it needs no Screen Recording permission.
@MainActor
final class SnapAssistController {
    private let settings: AppSettings
    private let windowManager: WindowManager
    /// Whether Louver is running (allowed, not paused).
    var isActive: () -> Bool = { false }

    private struct Session {
        /// The place being offered, and the size step that goes with it.
        let action: WindowAction
        let cycle: Int
        let screen: NSScreen
        /// The window that was snapped first.
        let origin: AXWindow
        let windows: [AXWindow]
        /// What's actually left beside it, when that's less than the whole place (the first
        /// window's app has a minimum size and came out bigger). The chosen window goes
        /// exactly there, so the two never overlap.
        let remainder: CGRect?
    }

    private var session: Session?
    private var panel: NSPanel?
    private var model: SnapAssistModel?
    private var monitor: Any?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// Bumped whenever an offer is made or withdrawn, so a late one never appears.
    private var generation = 0
    /// When the offer appeared, or its highlight was last moved.
    private var lastUsed = Date()
    /// A number pressed in the moment between the snap and the panel appearing.
    private var earlyPick: Int?
    /// A snap has been asked for and hasn't landed yet (see `expectOffer`).
    private var expecting = false

    /// A pause before it appears: snapping a window left, right, left in quick succession
    /// shouldn't flash a panel on each side.
    private static let delay: TimeInterval = 0.22
    /// Ignored for this long, it goes away on its own.
    private static let lifetime: TimeInterval = 12

    init(settings: AppSettings, windowManager: WindowManager) {
        self.settings = settings
        self.windowManager = windowManager
    }

    // MARK: Offering

    /// Called the moment a snap shortcut is pressed, before the window has moved. From here
    /// the trigger with a digit already means "that window, for the free side": some apps take
    /// a moment to land (they apply a size late, or have a minimum), and a number typed in that
    /// moment must neither be lost nor reach the front app as a symbol.
    func expectOffer(after action: WindowAction) {
        dismiss(animated: false)
        guard settings.snapAssistEnabled, settings.keyboardSnappingEnabled, isActive(),
              action.assistComplement() != nil else { return }
        expecting = true
        HotkeyManager.shared.setAssist(count: 0, area: nil, pending: true)
        let current = generation
        // The snap never landed (no window, a full-screen one): stop waiting for it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.generation == current, self.expecting else { return }
            self.dismiss(animated: false)
        }
    }

    /// Called after a shortcut or a drag has put a window in a place.
    func offer(after event: WindowManager.SnapEvent) {
        // A number already pressed for this snap survives the tidy-up.
        let early = expecting ? earlyPick : nil
        dismiss(animated: false)
        earlyPick = early
        guard settings.snapAssistEnabled, isActive(),
              event.action.assistComplement(cycle: event.cycle, steps: windowManager.cycleSteps) != nil else { return }
        let current = generation
        // From this moment the trigger with a digit is a pick, even before the panel is up.
        if settings.keyboardSnappingEnabled { HotkeyManager.shared.setAssist(count: 0, area: nil, pending: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay) { [weak self] in
            guard let self, self.generation == current else {   // withdrawn: dismiss() tidied up
                Log.windows.debug("Snap Assist: offer withdrawn before it appeared")
                return
            }
            if self.isActive(), self.settings.snapAssistEnabled { self.present(after: event) }
            self.earlyPick = nil
            // Nothing to offer after all (or the early pick has been made): stop taking digits.
            if self.panel == nil { HotkeyManager.shared.setAssist(count: 0, area: nil) }
        }
    }

    private func present(after event: WindowManager.SnapEvent) {
        let gap = CGFloat(settings.windowGap)
        guard let other = event.action.assistComplement(cycle: event.cycle, steps: windowManager.cycleSteps),
              let place = windowManager.frame(for: other.action, cycle: other.cycle, on: event.screen),
              // Where the window is now: it may have been moved again in the meantime.
              let snapped = event.window.frame, snapped.isApproximately(event.frame, tolerance: 6),
              let free = WindowAction.freeArea(place, clearOf: snapped, gap: gap) else {
            Log.windows.info("Snap Assist: nothing offered (the window moved again, or too little room beside it)")
            return
        }
        let remainder = free.isApproximately(place, tolerance: 4) ? nil : free
        let others = windowManager.otherWindows(than: event.window)
        guard !others.isEmpty else {
            Log.windows.info("Snap Assist: nothing offered (no other window to put there)")
            return
        }
        // Offered every time, whatever is on that side already and even if the window was in
        // this place before the press: the same press always gives the same result, and the
        // window already there is one of the choices.

        // The panel covers the free place, a little inside it, like the drag preview.
        let frame = ScreenGeometry.flip(free).insetBy(dx: 6, dy: 6)
        let layout = SnapAssistLayout(count: others.count, in: frame.size)
        guard !layout.cards.isEmpty else { return }
        let chosen = Array(others.prefix(layout.cards.count))
        // Its number was pressed before the panel could appear: do it, and skip the panel.
        if let number = earlyPick, chosen.indices.contains(number - 1) {
            fill(with: chosen[number - 1].window, action: other.action, cycle: other.cycle, screen: event.screen,
                 beside: event.window, remainder: remainder)
            return
        }
        let cards = chosen.map { entry -> SnapAssistCard in
            let app = NSRunningApplication(processIdentifier: entry.window.pid)
            let name = app?.localizedName ?? "Window"
            let title = (entry.window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return SnapAssistCard(title: title.isEmpty ? name : title, appName: title.isEmpty || title == name ? nil : name, icon: app?.icon)
        }
        let model = SnapAssistModel(cards: cards, layout: layout, trigger: settings.mouseTrigger, showsKeys: true)
        show(model, frame: frame)
        Log.windows.info("Snap Assist: offering \(chosen.compactMap { $0.window.bundleIdentifier }.joined(separator: ", "), privacy: .public) for \(other.action.rawValue, privacy: .public)")
        session = Session(action: other.action, cycle: other.cycle, screen: event.screen, origin: event.window,
                          windows: chosen.map(\.window), remainder: remainder)
        self.model = model
        // The numbers and Esc work however the snap was made, keyboard snapping on or off.
        HotkeyManager.shared.setAssist(count: chosen.count, area: ScreenGeometry.flip(frame))
        watch()

        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "Choose a window for the other side. \(cards.count) window\(cards.count == 1 ? "" : "s").",
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        lastUsed = Date()
        expire(after: Self.lifetime, offer: generation)
    }

    /// Goes away once it has been left alone for `lifetime`. Moving the highlight counts as
    /// using it, so it never disappears from under someone who is choosing.
    private func expire(after wait: TimeInterval, offer: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.generation == offer else { return }
            let idle = Date().timeIntervalSince(self.lastUsed)
            if idle >= Self.lifetime - 0.05 { self.dismiss() } else { self.expire(after: Self.lifetime - idle, offer: offer) }
        }
    }

    private func show(_ model: SnapAssistModel, frame: NSRect) {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Above ordinary windows, below menus and Louver's own notices.
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]

        let bounds = NSRect(origin: .zero, size: frame.size)
        let container = AssistContainerView(frame: bounds)
        let hosting = NSHostingView(rootView: SnapAssistView(model: model))
        hosting.frame = bounds
        container.addSubview(hosting)
        // Louver is never the active app while this is up, so SwiftUI's own hover and buttons
        // don't fire. Plain AppKit views sit over the cards and the glass instead.
        let backdrop = AssistHitView(frame: bounds)
        backdrop.onClick = { [weak self] in self?.dismiss() }
        container.addSubview(backdrop)
        for (index, rect) in model.layout.cards.enumerated() {
            let hit = AssistHitView(frame: rect)
            hit.setAccessibilityElement(true)
            hit.setAccessibilityRole(.button)
            hit.setAccessibilityLabel("\(model.cards[index].title)\(model.cards[index].appName.map { ", \($0)" } ?? "")")
            hit.setAccessibilityHelp("Puts this window on the free side")
            hit.onHover = { [weak model] inside in
                guard let model else { return }
                // Pointing at a card moves the highlight there, so the arrows carry on from it.
                if inside { model.hovered = index; model.selected = index } else if model.hovered == index { model.hovered = nil }
            }
            hit.onClick = { [weak self] in self?.pick(index) }
            container.addSubview(hit)
        }
        panel.contentView = container
        panel.setFrame(frame, display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.05 : 0.18
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    /// Anything else you do means "not now": typing, clicking elsewhere, switching apps or
    /// desktops. (Louver's own shortcuts never reach these monitors; AppDelegate dismisses
    /// the panel before it runs one.)
    private func watch() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }))
        }
        let center = NotificationCenter.default
        observers.append((center, center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }))
    }

    // MARK: Choosing

    /// Esc, a digit, an arrow, or Return after an arrow (see EventTapEngine).
    func handle(_ key: AssistKey) {
        switch key {
        case .cancel: dismiss()
        case .pick(let number):
            // Before the panel is up, the number is kept for the moment it would appear.
            if session == nil { earlyPick = number } else { pick(number - 1) }
        case .move(let dx, let dy):
            guard session != nil, let model else { return }
            model.selected = model.layout.index(from: model.selected, dx: dx, dy: dy)
            lastUsed = Date()
            if let index = model.selected, model.cards.indices.contains(index) {
                let card = model.cards[index]
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: "\(card.title)\(card.appName.map { ", \($0)" } ?? "")",
                                                .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        case .confirm:
            if let index = model?.selected { pick(index) }
        }
    }

    private func pick(_ index: Int) {
        guard let session, session.windows.indices.contains(index) else { return }
        dismiss()
        fill(with: session.windows[index], action: session.action, cycle: session.cycle, screen: session.screen,
             beside: session.origin, remainder: session.remainder)
    }

    /// Puts the chosen window in the free place, beside the window that was snapped first.
    private func fill(with window: AXWindow, action: WindowAction, cycle: Int, screen: NSScreen, beside origin: AXWindow,
                      remainder: CGRect?) {
        Log.windows.info("Snap Assist: \(action.rawValue, privacy: .public)\(remainder == nil ? "" : " (what's left of it)", privacy: .public) → \(window.bundleIdentifier ?? "?", privacy: .public)")
        if let remainder {
            windowManager.place(window, in: remainder, on: screen)
        } else {
            // The ordinary snap, so Undo, dragging it away and moving it between displays all
            // treat it like any other snapped window.
            windowManager.perform(action, on: window, screen: screen, allowCycling: false, keepCycle: cycle)
        }
        // The two are now the pair you're working in: the one you chose comes forward, and
        // Side by Side would swap exactly these two.
        windowManager.noteFocused(origin)
        window.focus()
        windowManager.noteFocused(window)
    }

    #if DEBUG
    /// louver://debug/assist-click?key=2: sends a real mouse-down and mouse-up to the panel at
    /// the middle of a card, so the path a click takes (hit-testing, the views over the cards)
    /// can be checked without a hand on the mouse.
    func clickForDebug(_ number: Int) {
        guard let panel, let model, model.layout.cards.indices.contains(number - 1), let content = panel.contentView else { return }
        let card = model.layout.cards[number - 1]
        let point = content.convert(NSPoint(x: card.midX, y: card.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                panel.sendEvent(event)
            }
        }
    }
    #endif

    // MARK: Going away

    /// The panel is up (the cheat sheet stays out of its way).
    var isOffering: Bool { panel != nil }

    func dismiss(animated: Bool = true) {
        generation += 1
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        session = nil
        model = nil
        earlyPick = nil
        expecting = false
        HotkeyManager.shared.setAssist(count: 0, area: nil)
        guard let panel else { return }
        self.panel = nil
        guard animated else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }
}

// MARK: - The picture

struct SnapAssistCard {
    let title: String
    /// Nil when the window has no title of its own (the title line is then the app's name).
    let appName: String?
    let icon: NSImage?
}

@MainActor
final class SnapAssistModel: ObservableObject {
    @Published var hovered: Int?
    /// The card the arrow keys have put the highlight on, which Return picks.
    @Published var selected: Int?
    let cards: [SnapAssistCard]
    let layout: SnapAssistLayout
    let trigger: TriggerKey
    /// Whether the cards carry their numbers.
    let showsKeys: Bool

    init(cards: [SnapAssistCard], layout: SnapAssistLayout, trigger: TriggerKey, showsKeys: Bool) {
        self.cards = cards
        self.layout = layout
        self.trigger = trigger
        self.showsKeys = showsKeys
    }
}

/// A sheet of glass over the free side, with a card for each window that could go there.
struct SnapAssistView: View {
    @ObservedObject var model: SnapAssistModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Text("Choose a window for this side")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: geo.size.width)
                    .position(x: geo.size.width / 2, y: model.layout.titleY)
                ForEach(Array(model.cards.enumerated()), id: \.offset) { index, card in
                    let rect = model.layout.cards[index]
                    cardView(card, number: index + 1, hovered: (model.hovered ?? model.selected) == index)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                }
                hint
                    .frame(width: geo.size.width)
                    .position(x: geo.size.width / 2, y: model.layout.hintY)
            }
        }
        // A veil of the window colour over the glass: whatever is behind (a white page, a
        // dark editor), the cards and their titles keep their contrast.
        .background(Color(nsColor: .windowBackgroundColor).opacity(contrast == .increased ? 0.8 : 0.42))
        .background(AssistGlass())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0.16), lineWidth: 1))
        .accessibilityHidden(true)   // the AppKit views over the cards speak for them
    }

    private func cardView(_ card: SnapAssistCard, number: Int, hovered: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack(alignment: .topLeading) {
            shape.fill(hovered ? AnyShapeStyle(Brand.skyBottom.opacity(0.22)) : AnyShapeStyle(Color.primary.opacity(contrast == .increased ? 0.16 : 0.09)))
            shape.strokeBorder(hovered ? AnyShapeStyle(Brand.sky) : AnyShapeStyle(Color.primary.opacity(contrast == .increased ? 0.45 : 0.14)),
                               lineWidth: hovered ? 2 : 0.5)
            VStack(spacing: 6) {
                Group {
                    if let icon = card.icon {
                        Image(nsImage: icon).resizable().interpolation(.high)
                    } else {
                        Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary).padding(8)
                    }
                }
                .frame(width: 54, height: 54)
                VStack(spacing: 1) {
                    Text(card.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(card.appName == nil ? 2 : 1)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                    if let appName = card.appName {
                        Text(appName)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 6)
            if model.showsKeys {
                KeyCap("\(number)").padding(8)
            }
        }
        .scaleEffect(hovered ? 1.02 : 1)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private var hint: some View {
        HStack(spacing: 6) {
            if model.showsKeys {
                KeyCap(model.cards.count > 1 ? "1 to \(model.cards.count)" : "1")
                if model.cards.count > 1 { KeyCap("← →") }
                KeyCap("↩")
                Text("or click").padding(.trailing, 8)
            } else {
                Text("Click a window").padding(.trailing, 8)
            }
            KeyCap("esc")
            Text("to skip")
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize()
    }
}

/// The same frosted glass as the drag-to-snap preview: this is that preview, with choices on it.
private struct AssistGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Clicks and hover

/// Top-left origin, so the cards' frames are the same numbers in SwiftUI and in AppKit.
private final class AssistContainerView: NSView {
    override var isFlipped: Bool { true }
}

/// A clear view that reports the pointer entering, leaving and clicking, whether or not
/// Louver is the active app.
private final class AssistHitView: NSView {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseDown(with event: NSEvent) {}
    /// On release, and only if the pointer is still on it, like any button.
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onClick?(); return onClick != nil }
}
