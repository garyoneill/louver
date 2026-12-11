#if DEBUG
import AppKit
import SwiftUI

/// Debug-only: `LOUVER_SNAPSHOT_DIR=/some/dir` renders the main UI surfaces to PNGs and
/// quits. Lets UI be reviewed without Screen Recording permission. Not compiled in Release.
@MainActor
enum DebugSnapshots {
    /// `LOUVER_DEMO_WINDOW=1` shows only the welcome page in a window (no shortcuts, no menu
    /// bar icon) so its animation can be watched and recorded. Prints the window's number.
    private static var demoWindow: NSWindow?
    static func showDemoIfRequested(permissions: PermissionsManager) -> Bool {
        guard ProcessInfo.processInfo.environment["LOUVER_DEMO_WINDOW"] != nil else { return false }
        if ProcessInfo.processInfo.environment["LOUVER_SNAPSHOT_APPEARANCE"] == "dark" { NSApp.appearance = NSAppearance(named: .darkAqua) }
        let hosting = NSHostingController(rootView: OnboardingView(permissions: permissions, initialStep: 0, onDone: {}))
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.setContentSize(NSSize(width: 640, height: 600))
        window.setFrameOrigin(NSPoint(x: 40, y: 40))
        window.orderFrontRegardless()
        demoWindow = window
        print("DEMO_WINDOW \(window.windowNumber)")
        fflush(stdout)
        return true
    }

    static func runIfRequested(settings: AppSettings, permissions: PermissionsManager) -> Bool {
        guard let dir = ProcessInfo.processInfo.environment["LOUVER_SNAPSHOT_DIR"] else { return false }
        let out = URL(fileURLWithPath: dir)
        let appearanceName = ProcessInfo.processInfo.environment["LOUVER_SNAPSHOT_APPEARANCE"] == "dark" ? NSAppearance.Name.darkAqua : .aqua
        NSApp.appearance = NSAppearance(named: appearanceName)

        let conflictDetector = ConflictDetector()
        var jobs: [(String, AnyView, NSSize)] = [
            ("onboarding-1", AnyView(OnboardingView(permissions: permissions, initialStep: 0, onDone: {})), NSSize(width: 640, height: 600)),
            ("onboarding-2", AnyView(OnboardingView(permissions: permissions, initialStep: 1, onDone: {})), NSSize(width: 640, height: 600)),
            ("onboarding-3", AnyView(OnboardingView(permissions: permissions, initialStep: 2, onDone: {})), NSSize(width: 640, height: 600)),
            ("onboarding-3-done", AnyView(OnboardingView(permissions: permissions, initialStep: 2, previewCelebration: true, onDone: {})), NSSize(width: 640, height: 600)),
            ("onboarding-3-held", AnyView(OnboardingView(permissions: permissions, initialStep: 2, previewHeld: true, onDone: {})), NSSize(width: 640, height: 600)),
            // The try-it page's keys while the first is held, and once the task is done.
            ("lesson-held", AnyView(LessonKeys(binding: KeyBinding(trigger: .rightOption, keyCode: KeyCode.leftArrow), held: true, succeeded: false).padding(30)), NSSize(width: 360, height: 190)),
            ("lesson-done", AnyView(LessonKeys(binding: KeyBinding(trigger: .rightOption, keyCode: KeyCode.leftArrow), held: false, succeeded: true).padding(30)), NSSize(width: 360, height: 190)),
            ("menu", AnyView(MenuPanelView(settings: settings, permissions: permissions, conflicts: ConflictDetector(), secureInput: SecureInputMonitor(),
                                           actions: MenuPanelActions(snap: { _ in }, openSettings: {}, openAccessibility: {}, quit: {}), previewActive: true)
                .background(.regularMaterial)), NSSize(width: 356, height: 700)),
            ("menu-hover", AnyView(MenuPanelView(settings: settings, permissions: permissions, conflicts: ConflictDetector(), secureInput: SecureInputMonitor(),
                                           actions: MenuPanelActions(snap: { _ in }, openSettings: {}, openAccessibility: {}, quit: {}), previewActive: true, previewHovered: .tileAll)
                .background(.regularMaterial)), NSSize(width: 356, height: 700)),
        ]
        jobs.append(("glyphs", AnyView(GlyphSheet()), NSSize(width: 620, height: 520)))
        jobs.append(("cheatsheet", AnyView(CheatSheetView(trigger: .rightOption, settings: settings).padding(30)), NSSize(width: 1340, height: 580)))
        jobs.append(("cheatsheet-apps", AnyView(CheatSheetView(trigger: .rightCommand, settings: settings).padding(30)), NSSize(width: 1340, height: 580)))
        jobs.append(("cheatsheet-narrow-display", AnyView(CheatSheetView(trigger: .rightOption, settings: settings, unit: 44).padding(30)), NSSize(width: 910, height: 440)))
        // Snap Assist over a free right half, with stand-in windows (nothing is read from real apps).
        // LOUVER_SNAPSHOT_STAGED=1 (for pictures that will be published): only Apple's own apps,
        // in a fixed order, with made-up titles that suit each, so nothing about this Mac shows.
        let staged = ProcessInfo.processInfo.environment["LOUVER_SNAPSHOT_STAGED"] != nil
        let stagedTitles: [(String, String)] = [("com.apple.finder", "Downloads"), ("com.apple.iCal", ""),
                                                ("com.apple.Notes", "Shortcuts to learn"), ("com.apple.Preview", "Floor plan.pdf"),
                                                ("com.apple.TextEdit", "Release notes"), ("com.apple.Safari", "louver.app"),
                                                ("com.apple.Dictionary", "")]
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let shownApps: [NSRunningApplication] = staged
            ? stagedTitles.compactMap { id, _ in running.first { $0.bundleIdentifier == id } }
            : Array(running.prefix(5))
        let assistApps = shownApps.prefix(5)
        let assistTitles = staged
            ? assistApps.map { app in stagedTitles.first { $0.0 == app.bundleIdentifier }?.1 ?? "" }
            : ["Inbox — 3 unread", "Q4 Budget.numbers", "", "Release Notes — Edited", "louver — zsh — 120×40"]
        func assistModel(count: Int, in size: NSSize, hovered: Int? = nil) -> SnapAssistModel {
            let layout = SnapAssistLayout(count: count, in: size)
            let cards = zip(assistApps, assistTitles).prefix(layout.cards.count).map { app, title in
                SnapAssistCard(title: title.isEmpty ? (app.localizedName ?? "App") : title, appName: title.isEmpty ? nil : app.localizedName, icon: app.icon)
            }
            let model = SnapAssistModel(cards: Array(cards), layout: layout, trigger: settings.mouseTrigger, showsKeys: true)
            model.hovered = hovered
            return model
        }
        for (name, size, count, hovered) in [("snap-assist", NSSize(width: 708, height: 860), 5, Optional(1)),
                                             ("snap-assist-third", NSSize(width: 468, height: 860), 4, nil),
                                             ("snap-assist-bottom", NSSize(width: 1428, height: 420), 5, nil)] {
            jobs.append((name, AnyView(SnapAssistView(model: assistModel(count: count, in: size, hovered: hovered))), size))
        }
        // LOUVER_SNAPSHOT_TALL=1 draws each Settings page at its full length, to check wording
        // that the real window would need scrolling to reach.
        let settingsHeight: CGFloat = ProcessInfo.processInfo.environment["LOUVER_SNAPSHOT_TALL"] == nil ? 580 : 2600
        for tab in SettingsTab.allCases {
            jobs.append(("settings-\(tab.rawValue)",
                         AnyView(SettingsView(permissions: permissions, initialTab: tab, height: settingsHeight).environmentObject(settings).environmentObject(conflictDetector).environmentObject(SecureInputMonitor())),
                         NSSize(width: 760, height: settingsHeight)))
        }
        var windows: [NSWindow] = []
        for (_, view, size) in jobs {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            // Offscreen captures skip the window's own background, so draw it explicitly.
            window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
            window.orderFrontRegardless()
            windows.append(window)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for ((name, _, _), window) in zip(jobs, windows) {
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
            }
            let hud = AppSwitcherHUD()
            let counts = AppSwitcher.onScreenWindowCounts()
            let apps = shownApps.prefix(5)
            let items = apps.map { SwitcherItem(app: $0, windowCount: counts[$0.processIdentifier] ?? 0) }
            // Stand-in windows (titles only; nothing here is read from the real apps).
            func standIns(_ titles: [(String, Bool)], of item: SwitcherItem) -> [SwitcherWindow] {
                let element = AXUIElementCreateApplication(item.app.processIdentifier)
                return titles.map { SwitcherWindow(element: element, title: $0.0, isMinimized: $0.1) }
            }
            var previews: [(String, SwitcherHUDContent)] = []
            if !items.isEmpty {
                let middle = items.count / 2
                func strip(_ selected: Int) -> SwitcherHUDContent {
                    SwitcherHUDContent(items: Array(items), selected: selected, sessionCount: items.count)
                }
                previews = [("switcher-first", strip(0)), ("switcher-middle", strip(middle)), ("switcher-last", strip(items.count - 1))]

                // ↓: the selected app's windows, one of them minimized.
                var expanded = strip(middle)
                expanded.windows = staged
                    ? standIns([("Shortcuts to learn", false), ("Packing list", false), ("Ideas", true)], of: items[middle])
                    : standIns([("Inbox — 3 unread", false), ("Q4 Budget.numbers", false), ("Release Notes — Edited", true)], of: items[middle])
                expanded.selectedWindow = 1
                previews.append(("switcher-windows", expanded))
                var minimized = expanded
                minimized.selectedWindow = 2
                previews.append(("switcher-windows-minimized", minimized))
                var many = strip(0)
                many.windows = standIns((1...11).map { ("Project \($0) — Planning and a rather long window title", $0 % 4 == 0) }, of: items[0])
                many.selectedWindow = 6
                previews.append(("switcher-windows-many", many))
                var none = strip(items.count - 1)
                none.windows = []
                previews.append(("switcher-windows-none", none))

                // Typing: a name match, a window-title match (row opens by itself), and no match.
                var byName = SwitcherHUDContent(items: Array(items.prefix(2)), selected: 0, sessionCount: items.count)
                byName.query = "co"
                previews.append(("switcher-search", byName))
                var byTitle = SwitcherHUDContent(items: [items[middle]], selected: 0, sessionCount: items.count)
                byTitle.query = "budget"
                byTitle.windows = standIns([("Q4 Budget.numbers", false), ("Budget 2027 — Draft", true)], of: items[middle])
                previews.append(("switcher-search-windows", byTitle))
                var noResults = SwitcherHUDContent(items: [], selected: 0, sessionCount: items.count)
                noResults.query = "zzz"
                previews.append(("switcher-search-none", noResults))
            }
            for (name, content) in previews {
                if let rep = hud.renderPreview(content) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
                }
            }
            let icon = LouverLogo.menuBarImage()
            if let tiff = NSImage(size: NSSize(width: 72, height: 72), flipped: false, drawingHandler: { r in
                icon.draw(in: r); return true }).tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("menubar.png"))
            }
            NSApp.terminate(nil)
        }
        return true
    }
}

/// Every action's glyph at list size and at panel size, to check the family as a whole.
private struct GlyphSheet: View {
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(190), alignment: .leading), count: 3), alignment: .leading, spacing: 4) {
            ForEach(WindowAction.allCases, id: \.self) { action in
                HStack(spacing: 8) {
                    ActionGlyph(action: action).frame(width: 30, height: 20)
                    ActionGlyph(action: action, highlighted: true).frame(width: 41, height: 30)
                    Text(action.title).font(.system(size: 11)).lineLimit(1)
                }
            }
        }
        .padding(16)
    }
}
#endif
