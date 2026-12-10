import SwiftUI

/// Everything the menu bar panel can do, supplied by the app delegate.
struct MenuPanelActions {
    var snap: (WindowAction) -> Void
    var openSettings: () -> Void
    var openAccessibility: () -> Void
    var quit: () -> Void
}

/// The panel shown when the menu bar icon is clicked.
///
/// Built around one idea: you see your own window on a small picture of your screen, and
/// whatever you point at below moves it there before you click.
///
/// Under that stage, each kind of thing is drawn the way macOS draws that kind of thing, so
/// nothing has to be guessed at:
///  • places a window can go are pictures of themselves: small displays, divided, whose
///    panes are the buttons;
///  • actions that aren't a place (Fill, Center, Undo…) are named rows, like a menu;
///  • things that are on or off are Control Center tiles with a round badge that lights up;
///  • Settings and Quit are plain buttons at the bottom.
///
/// Colour is kept for the stage, for whatever is under the pointer, and for what's switched on.
///
/// The panel has the corner radius of a menu bar item's own menu (16 pt on macOS 26, measured
/// from Battery's), so it sits in the menu bar like one of the system's. The cards inside are
/// a step tighter, as nested corners should be.
struct MenuPanelView: View {
    static let padding: CGFloat = 12
    static let moduleRadius: CGFloat = 10
    static let panelRadius: CGFloat = 16
    static let width: CGFloat = 340

    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var conflicts: ConflictDetector
    @ObservedObject var secureInput: SecureInputMonitor
    let actions: MenuPanelActions

    @State private var hoveredAction: WindowAction?
    @State private var front: FrontWindow?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var ink: Ink { Ink(strong: contrast == .increased, dark: scheme == .dark) }

    /// Debug renders only: draw the panel as if Louver were running.
    var previewActive = false
    /// Debug renders only: draw this action as if the pointer were over it.
    var previewHovered: WindowAction?
    private var pointedAction: WindowAction? { hoveredAction ?? previewHovered }

    private var isActive: Bool { previewActive || (permissions.isTrusted && !settings.isPaused) }

    var body: some View {
        VStack(spacing: 12) {
            header
            if hasCards {
                VStack(spacing: 8) {
                    if !permissions.isTrusted && !previewActive { accessCard }
                    if permissions.isTrusted && !conflicts.conflicts.isEmpty { conflictCard }
                }
            }
            snapSection
            footer
        }
        .padding(Self.padding)
        .frame(width: Self.width)
        .onAppear { front = previewActive ? .sample : FrontWindow.current() }
    }

    private var hasCards: Bool {
        (!permissions.isTrusted && !previewActive) || (permissions.isTrusted && !conflicts.conflicts.isEmpty)
    }

    private func hover(_ action: WindowAction, _ inside: Bool) {
        if inside { hoveredAction = action } else if hoveredAction == action { hoveredAction = nil }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 11) {
            Image(nsImage: LouverLogo.tile(32))
                .resizable()
                .frame(width: 32, height: 32)
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Louver").font(.system(size: 14, weight: .semibold))
                // A second line only when there's something to say: paused, no access, not
                // activated. When all is well the switch beside it already says so.
                if statusText != "On" {
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 6, height: 6).accessibilityHidden(true)
                        Text(statusText).font(.system(size: 11.5)).foregroundStyle(ink.soft).lineLimit(1)
                    }
                }
            }
            Spacer()
            Toggle("Louver", isOn: Binding(get: { !settings.isPaused }, set: { settings.isPaused = !$0 }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(!previewActive && !permissions.isTrusted)
                .help(settings.isPaused ? "Resume Louver" : "Pause Louver")
        }
        .padding(.horizontal, 2)
    }

    private var statusColor: Color {
        if previewActive { return .green }
        if !permissions.isTrusted { return .orange }
        if settings.isPaused || secureInput.isActive { return .yellow }
        return .green
    }

    private var statusText: String {
        if previewActive { return "On" }
        if !permissions.isTrusted { return "Needs access to move windows" }
        if settings.isPaused { return "Paused" }
        if secureInput.isActive { return "Paused while you type a password" }
        return "On"
    }

    private var accessCard: some View {
        Module {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.orange.gradient))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Allow Access").font(.system(size: 13, weight: .semibold))
                    Text("Needed to move windows").font(.system(size: 11)).foregroundStyle(ink.soft)
                }
                Spacer()
                Button("Allow", action: actions.openAccessibility)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private var conflictCard: some View {
        Module {
            VStack(alignment: .leading, spacing: 8) {
                Text("Also Arranging Windows")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.soft)
                ForEach(conflicts.conflicts.prefix(3)) { conflict in
                    HStack(spacing: 8) {
                        if let icon = conflict.icon {
                            Image(nsImage: icon).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                        }
                        Text(conflict.name).font(.system(size: 13))
                        Spacer()
                        Button(conflict.kind == .systemTiling ? "Turn Off" : "Quit") { conflicts.resolve(conflict) }
                            .controlSize(.small)
                            .accessibilityLabel(conflict.kind == .systemTiling ? "Turn off macOS window tiling" : "Quit \(conflict.name)")
                    }
                }
            }
        }
    }

    // MARK: Snap

    /// The places a window can go, as divided screens: each zone is a button.
    private static let templates: [[Zone]] = [
        [Zone(.leftHalf, 0, 0, 0.5, 1), Zone(.rightHalf, 0.5, 0, 0.5, 1)],
        [Zone(.topLeft, 0, 0, 0.5, 0.5), Zone(.topRight, 0.5, 0, 0.5, 0.5),
         Zone(.bottomLeft, 0, 0.5, 0.5, 0.5), Zone(.bottomRight, 0.5, 0.5, 0.5, 0.5)],
        [Zone(.topHalf, 0, 0, 1, 0.5), Zone(.bottomHalf, 0, 0.5, 1, 0.5)],
        [Zone(.leftThird, 0, 0, 1.0 / 3, 1), Zone(.centerThird, 1.0 / 3, 0, 1.0 / 3, 1), Zone(.rightThird, 2.0 / 3, 0, 1.0 / 3, 1)],
        [Zone(.leftTwoThirds, 0, 0, 2.0 / 3, 1), Zone(.rightThird, 2.0 / 3, 0, 1.0 / 3, 1)],
        [Zone(.leftThird, 0, 0, 1.0 / 3, 1), Zone(.rightTwoThirds, 1.0 / 3, 0, 2.0 / 3, 1)],
    ]

    /// What isn't a place, as named rows, in pairs that belong together: the two fills, the
    /// two stretches, the two that arrange several windows, then Center with Undo, which is
    /// always last. A second display adds one more pair, so the rows are always even.
    private var namedActions: [WindowAction] {
        var actions: [WindowAction] = [.fill, .almostFill, .maximizeHeight, .maximizeWidth, .sideBySide, .tileAll]
        if NSScreen.screens.count > 1 { actions += [.previousDisplay, .nextDisplay] }
        return actions + [.center, .restore]
    }

    private var snapSection: some View {
        VStack(spacing: 8) {
            SnapStage(action: pointedAction, front: front, binding: pointedAction.flatMap { settings.binding(for: $0) })

            Group {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Self.templates.indices, id: \.self) { i in
                    ZoneTemplate(zones: Self.templates[i], hovered: pointedAction, onHover: hover, onPick: actions.snap,
                                 hint: { settings.binding(for: $0)?.spokenName ?? "" })
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 2), spacing: 2) {
                ForEach(namedActions, id: \.self) { action in
                    ActionRow(action: action, highlighted: pointedAction == action,
                              hint: settings.binding(for: action)?.spokenName ?? "",
                              onHover: { hover(action, $0) }, onPick: { actions.snap(action) })
                }
            }
            .padding(4)
            .background(CardBackground(radius: MenuPanelView.moduleRadius))
            }
            // Louver won't move an ignored app's window: don't offer to, and the stage says why.
            .disabled(front?.isIgnored ?? false)
            .opacity(front?.isIgnored ?? false ? 0.45 : 1)
        }
        .disabled(!isActive)
        .opacity(isActive ? 1 : 0.45)
    }

    // MARK: Footer

    /// What's worth switching from here, then Settings and Quit.
    private var footer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ToggleTile(title: "Drag to Snap", symbol: "rectangle.lefthalf.inset.filled.arrow.left", isOn: $settings.dragSnapEnabled)
                ToggleTile(title: "App Switcher", symbol: "square.stack.3d.up.fill", isOn: $settings.appSwitchingEnabled)
                ToggleTile(title: "Dim Others", fullTitle: "Dim Other Windows", symbol: "circle.lefthalf.filled", isOn: $settings.dimInactiveWindows)
            }
            .disabled(!previewActive && !permissions.isTrusted)
            HStack(spacing: 8) {
                FooterButton(title: "Settings", symbol: "gearshape", action: actions.openSettings)
                FooterButton(title: "Quit Louver", symbol: "power", action: actions.quit)
            }
        }
    }
}

// MARK: - The stage

/// The front window, as the panel shows it.
struct FrontWindow {
    var name: String
    var icon: NSImage?
    /// Where it is, as a fraction of its display's usable area (nil if that isn't known).
    var frame: CGRect?
    /// Its app is in Settings › Ignored Apps, so Louver won't move it.
    var isIgnored = false

    /// The window shortcuts would act on right now. The panel never takes focus, so the
    /// frontmost app is still the one the user was in.
    @MainActor
    static func current() -> FrontWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        var unit: CGRect?
        if let frame = AXWindow.focused()?.frame, let screen = ScreenGeometry.screen(containingMostOf: frame) {
            let area = ScreenGeometry.axVisibleFrame(of: screen)
            let visible = frame.intersection(area)
            if area.width > 0, area.height > 0, !visible.isNull, visible.width > 0, visible.height > 0 {
                unit = CGRect(x: (visible.minX - area.minX) / area.width, y: (visible.minY - area.minY) / area.height,
                              width: visible.width / area.width, height: visible.height / area.height)
            }
        }
        return FrontWindow(name: app.localizedName ?? "App", icon: app.icon, frame: unit,
                           isIgnored: AppSettings.shared.isExcluded(bundleID: app.bundleIdentifier))
    }

    /// Debug renders only.
    static var sample: FrontWindow {
        var sample = FrontWindow(name: "Finder", icon: NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app"), frame: nil)
        #if DEBUG
        sample.isIgnored = ProcessInfo.processInfo.environment["LOUVER_SNAPSHOT_IGNORED"] != nil
        #endif
        return sample
    }
}

/// A small picture of the display with the front window on it. Point at a place below and
/// the window moves to where it would land, with the action's name and shortcut.
private struct SnapStage: View {
    let action: WindowAction?
    let front: FrontWindow?
    let binding: KeyBinding?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One window drawn on the stage, in fractions of the screen.
    private struct Card {
        var rect: CGRect
        var icons: [NSImage] = []
        var solid = true
    }

    /// The most windows drawn at once (Tile shows four).
    private static let slots = 4

    private var current: CGRect { front?.frame ?? CGRect(x: 0.19, y: 0.13, width: 0.5, height: 0.62) }

    /// What's on the stage: the front window where the action would put it, then the others
    /// a multi-window action arranges.
    private var cards: [Card] {
        targets.enumerated().map { Card(rect: $1, icons: $0 == 0 ? [front?.icon].compactMap { $0 } : [], solid: $0 == 0) }
    }

    private var targets: [CGRect] {
        let c = current
        switch action {
        case .leftHalf: return [CGRect(x: 0, y: 0, width: 0.5, height: 1)]
        case .rightHalf: return [CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
        case .topHalf: return [CGRect(x: 0, y: 0, width: 1, height: 0.5)]
        case .bottomHalf: return [CGRect(x: 0, y: 0.5, width: 1, height: 0.5)]
        case .topLeft: return [CGRect(x: 0, y: 0, width: 0.5, height: 0.5)]
        case .topRight: return [CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)]
        case .bottomLeft: return [CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)]
        case .bottomRight: return [CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)]
        case .leftThird: return [CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)]
        case .centerThird: return [CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)]
        case .rightThird: return [CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)]
        case .leftTwoThirds: return [CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1)]
        case .rightTwoThirds: return [CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)]
        case .fill: return [CGRect(x: 0, y: 0, width: 1, height: 1)]
        case .almostFill: return [CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)]
        case .center: return [CGRect(x: (1 - c.width) / 2, y: (1 - c.height) / 2, width: c.width, height: c.height)]
        case .maximizeHeight: return [CGRect(x: c.minX, y: 0, width: c.width, height: 1)]
        case .maximizeWidth: return [CGRect(x: 0, y: c.minY, width: 1, height: c.height)]
        case .sideBySide: return [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
        case .tileAll: return [CGRect(x: 0, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                               CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)]
        default: return [c]
        }
    }

    var body: some View {
        GeometryReader { geo in
            // Windows live between the menu bar and the caption, which sits where the Dock
            // would be, so the two never overlap.
            let menuBar: CGFloat = 10, dock: CGFloat = 34
            let area = CGRect(x: 0, y: menuBar, width: geo.size.width, height: geo.size.height - menuBar - dock)
                .insetBy(dx: 4, dy: 4)
            let shown = cards
            ZStack(alignment: .topLeading) {
                Self.wallpaper
                // The menu bar.
                HStack(spacing: 4) {
                    Circle().fill(.white.opacity(0.8)).frame(width: 3.5, height: 3.5)
                    Capsule().fill(.white.opacity(0.55)).frame(width: 16, height: 2.5)
                    Capsule().fill(.white.opacity(0.35)).frame(width: 11, height: 2.5)
                    Spacer()
                    Capsule().fill(.white.opacity(0.35)).frame(width: 14, height: 2.5)
                }
                .padding(.horizontal, 8)
                .frame(height: menuBar)
                .background(.white.opacity(0.14))

                // Back to front, so the front window stays on top. The same few views are
                // reused for whatever is shown, so windows glide from one preview to the next;
                // spare ones wait, invisible, where the front window is.
                ForEach((0..<Self.slots).reversed(), id: \.self) { i in
                    let card = shown.indices.contains(i) ? shown[i] : nil
                    let r = frame(card?.rect ?? shown.first?.rect ?? current, in: area)
                    StageWindow(icons: card?.icons ?? [], isFront: card?.solid ?? false)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .opacity(card == nil ? 0 : 1)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: previewKey)
        }
        .frame(height: 156)
        .overlay(alignment: .bottom) { caption.padding(.bottom, 8) }
        .clipShape(RoundedRectangle(cornerRadius: MenuPanelView.moduleRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MenuPanelView.moduleRadius, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        .accessibilityHidden(true)
    }

    private var previewKey: String { action?.rawValue ?? "" }

    /// What's under the pointer and its shortcut, or a word on what this is.
    private var caption: some View {
        HStack(spacing: 7) {
            if let action {
                Text(action.title).font(.system(size: 11.5, weight: .semibold))
                if let binding { ShortcutCaps(binding: binding) }
            } else {
                Text(front.map { $0.isIgnored ? "\($0.name) is in Ignored Apps" : "Choose where \($0.name) goes" } ?? "Choose where the front window goes")
                    .font(.system(size: 11.5, weight: .medium))
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 10)
        .padding(.trailing, action != nil && binding != nil ? 5 : 10)
        .frame(height: 26)
        .background(Capsule().fill(.black.opacity(0.42)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
    }

    private func frame(_ unit: CGRect, in area: CGRect) -> CGRect {
        let gap: CGFloat = 4
        let x = min(max(unit.minX, 0), 1), y = min(max(unit.minY, 0), 1)
        let w = min(max(unit.width, 0.04), 1 - x), h = min(max(unit.height, 0.04), 1 - y)
        return CGRect(x: area.minX + x * area.width + gap / 2, y: area.minY + y * area.height + gap / 2,
                      width: max(w * area.width - gap, 12), height: max(h * area.height - gap, 10))
    }

    /// The desktop: Louver's own blue, lit from the top left.
    private static var wallpaper: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.33, green: 0.66, blue: 1.0), Color(red: 0.11, green: 0.33, blue: 0.90),
                                    Color(red: 0.20, green: 0.16, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.30), .clear], center: .topLeading, startRadius: 0, endRadius: 230)
        }
    }
}

/// A window on the stage: title bar lights, and the app's icon if it's the front one.
private struct StageWindow: View {
    let icons: [NSImage]
    let isFront: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(isFront ? 1 : 0.62))
                HStack(spacing: 2.5) {
                    ForEach(Array([Color.red, .yellow, .green].enumerated()), id: \.offset) { _, color in
                        Circle().fill(isFront ? color.opacity(0.9) : Color.primary.opacity(0.25)).frame(width: 4, height: 4)
                    }
                }
                .padding(5)
                if !icons.isEmpty, geo.size.width > 34, geo.size.height > 38 {
                    // As many as fit side by side.
                    let side: CGFloat = 26
                    let fitting = max(1, Int((geo.size.width - 12) / (side + 4)))
                    HStack(spacing: 4) {
                        ForEach(Array(icons.prefix(fitting).enumerated()), id: \.offset) { _, icon in
                            Image(nsImage: icon).resizable().frame(width: side, height: side)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .offset(y: 3)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
        .shadow(color: .black.opacity(isFront ? 0.32 : 0.16), radius: isFront ? 7 : 3, y: isFront ? 4 : 1.5)
    }
}

// MARK: - Zones and actions

/// One place a window can go: the action, and where it is on the screen (in fractions).
private struct Zone: Identifiable {
    let action: WindowAction
    let rect: CGRect
    var id: WindowAction { action }

    init(_ action: WindowAction, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        self.action = action
        rect = CGRect(x: x, y: y, width: width, height: height)
    }
}

/// A divided screen: every zone is a button that puts the front window there.
private struct ZoneTemplate: View {
    let zones: [Zone]
    let hovered: WindowAction?
    let onHover: (WindowAction, Bool) -> Void
    let onPick: (WindowAction) -> Void
    let hint: (WindowAction) -> String
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var ink: Ink { Ink(strong: contrast == .increased, dark: scheme == .dark) }

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 4, gap: CGFloat = 3
            let area = CGRect(origin: .zero, size: geo.size).insetBy(dx: inset, dy: inset)
            ZStack(alignment: .topLeading) {
                // The display itself: a shade darker than the panel, like a screen that's off.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(ink.dark ? 0.22 : 0.07))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(ink.strong ? 0.6 : 0.14), lineWidth: ink.strong ? 1 : 0.75))
                ForEach(zones) { zone in
                    let lit = hovered == zone.action
                    let r = CGRect(x: area.minX + zone.rect.minX * area.width + gap / 2,
                                   y: area.minY + zone.rect.minY * area.height + gap / 2,
                                   width: zone.rect.width * area.width - gap, height: zone.rect.height * area.height - gap)
                    Button { onPick(zone.action) } label: {
                        // A pane of glass: a light fill, and an edge strong enough to be seen
                        // on its own (3:1 against the display behind it).
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(lit ? AnyShapeStyle(Brand.sky) : AnyShapeStyle(ink.pane))
                            .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .strokeBorder(lit ? AnyShapeStyle(Color.white.opacity(0.45)) : AnyShapeStyle(ink.paneEdge), lineWidth: 1))
                            .shadow(color: lit ? Brand.skyBottom.opacity(0.55) : .clear, radius: 5, y: 1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .frame(width: r.width, height: r.height)
                    // Hover is attached to the zone itself, before it's placed. (Placed with
                    // position, which gives it a real frame; an offset only moves the drawing,
                    // and hover would still track where the zone was laid out.)
                    .onHover { onHover(zone.action, $0) }
                    .accessibilityLabel(zone.action.title)
                    .accessibilityHint(hint(zone.action))
                    .position(x: r.midX, y: r.midY)
                }
            }
            .animation(.easeOut(duration: 0.12), value: hovered)
        }
        .frame(height: 48)
    }
}

/// An action that isn't a place on the screen, as a named row: its miniature, then its name.
/// Its shortcut shows on the stage while the pointer is on it.
private struct ActionRow: View {
    let action: WindowAction
    let highlighted: Bool
    let hint: String
    let onHover: (Bool) -> Void
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 8) {
                ActionGlyph(action: action, highlighted: highlighted)
                    .frame(width: 27, height: 18)
                Text(action.title)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            // 5 pt around the miniature on every side (18 pt tall in a 28 pt row), and the
            // card adds 4: the first miniature is 9 pt from the card's top and from its left.
            .padding(.horizontal, 5)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(highlighted ? 0.1 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover(perform: onHover)
        .accessibilityLabel(action.title)
        .accessibilityHint(hint)
    }
}

// MARK: - Building blocks

/// How strongly the panel draws things, in one place. Measured against the panel's own
/// background: secondary text stays above 7:1 and shapes you click stay above 3:1 against
/// what they sit on, in light and dark. With Increase Contrast on, everything steps up again.
private struct Ink {
    var strong: Bool
    var dark: Bool

    /// Secondary text and icons. (The system's secondary label colour is about 3.9:1 on a
    /// light panel, too faint at 11 pt.)
    var soft: Color { Color.primary.opacity(strong ? 0.92 : 0.7) }
    /// A pane you can click, at rest: a light fill with an edge that carries the contrast.
    /// (On a light panel a dark tint reads as a grey block, so the panes there are white.)
    var pane: Color { dark ? Color.white.opacity(strong ? 0.3 : 0.13) : Color.white.opacity(strong ? 1 : 0.92) }
    var paneEdge: Color { Color.primary.opacity(strong ? 0.85 : dark ? 0.42 : 0.5) }
    /// A card's fill and the line around it.
    func card(highlighted: Bool) -> Color { Color.primary.opacity(highlighted ? 0.15 : 0.085) }
    var edgeTop: Color { Color.primary.opacity(strong ? 0.6 : 0.26) }
    var edgeBottom: Color { Color.primary.opacity(strong ? 0.6 : 0.12) }
}

/// The soft card everything sits on: a faint fill, lit along its top edge.
private struct CardBackground: View {
    var radius: CGFloat
    var highlighted = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var ink: Ink { Ink(strong: contrast == .increased, dark: scheme == .dark) }

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(ink.card(highlighted: highlighted))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [ink.edgeTop, ink.edgeBottom], startPoint: .top, endPoint: .bottom),
                                  lineWidth: ink.strong ? 1 : 0.75)
            )
    }
}

/// A card for the alerts at the top (access, other window managers).
private struct Module<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SectionLabel(title) }
            content
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardBackground(radius: MenuPanelView.moduleRadius))
    }
}

/// The small name above a section.
private struct SectionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var ink: Ink { Ink(strong: contrast == .increased, dark: scheme == .dark) }

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ink.soft)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Something that's on or off, as a Control Center tile: a round badge that fills with
/// Louver's blue when it's on, and its name beside it.
private struct ToggleTile: View {
    let title: String
    /// The whole name, where the tile's is shortened to fit.
    var fullTitle: String?
    let symbol: String
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() }
        } label: {
            // The symbol above its name, as on a small Control Center tile, so every name is
            // one line. One size for all three, never scaled: a name too long for the tile is
            // shortened on it instead ("Dim Others"), with the whole name in its tooltip and
            // for VoiceOver.
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(isOn ? AnyShapeStyle(Brand.sky) : AnyShapeStyle(Color.primary.opacity(0.14))))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(CardBackground(radius: MenuPanelView.moduleRadius, highlighted: hovering))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .help("\(fullTitle ?? title): \(isOn ? "On" : "Off")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fullTitle ?? title)
        .accessibilityValue(isOn ? "On" : "Off")
        .modifier(ToggleTrait())
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Marks a custom control as a toggle for VoiceOver (macOS 14+; on 13 the On/Off value suffices).
private struct ToggleTrait: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) { content.accessibilityAddTraits(.isToggle) } else { content }
    }
}

/// Settings and Quit: plain named buttons across the bottom.
private struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var ink: Ink { Ink(strong: contrast == .increased, dark: scheme == .dark) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .medium))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(hovering ? Color.primary : ink.soft)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.12 : 0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// Small keycaps for a binding, e.g. [Right ⌥] [←].
struct ShortcutCaps: View {
    let binding: KeyBinding

    var body: some View {
        HStack(spacing: 3) {
            KeyCap(binding.trigger.symbol)
            if !binding.extras.isEmpty { KeyCap(binding.extras.symbols) }
            KeyCap(KeyNames.name(for: binding.keyCode))
        }
        .scaleEffect(0.9, anchor: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(binding.spokenName)
    }
}

/// Subtle press feedback for custom buttons.
private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
