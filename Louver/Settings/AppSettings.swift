import Foundation
import Combine

/// What pressing the same snap shortcut again does.
enum RepeatBehavior: String, CaseIterable, Identifiable {
    case nothing, cycleSizes, nextDisplay
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nothing: return "Nothing"
        case .cycleSizes: return "Cycle Sizes"
        case .nextDisplay: return "Move to Next Display"
        }
    }
    var detail: String {
        switch self {
        case .nothing: return "Pressing it again does nothing."
        case .cycleSizes: return "A half steps through ½, ⅔ and ⅓ of the screen."
        case .nextDisplay: return "Left and right snaps move on to the next display."
        }
    }
}

enum AppOrder: String, CaseIterable, Identifiable {
    case launch, recent
    var id: String { rawValue }
    var title: String { self == .launch ? "Launch Order" : "Most Recently Used" }
}

/// All user preferences, persisted to UserDefaults. Observed by SwiftUI and by the
/// controllers (which rebuild their snapshots when anything changes).
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    @Published var isPaused: Bool { didSet { defaults.set(isPaused, forKey: Keys.paused) } }

    // Snapping
    @Published var keyboardSnappingEnabled: Bool { didSet { defaults.set(keyboardSnappingEnabled, forKey: Keys.keyboardSnapping) } }
    @Published var dragSnapEnabled: Bool { didSet { defaults.set(dragSnapEnabled, forKey: Keys.dragSnap) } }
    /// What pressing the same snap shortcut again does. Nothing by default.
    @Published var repeatBehavior: RepeatBehavior { didSet { defaults.set(repeatBehavior.rawValue, forKey: Keys.repeatBehavior) } }
    /// Gap between snapped windows and around the screen edge (0–20 pt).
    @Published var windowGap: Double { didSet { defaults.set(windowGap, forKey: Keys.windowGap) } }
    /// Hold the snapping key and drag anywhere in a window to move it; right-drag to resize.
    @Published var mouseMoveEnabled: Bool { didSet { defaults.set(mouseMoveEnabled, forKey: Keys.mouseMove) } }
    /// After a window is snapped to one side, offer the other windows for the side left free.
    @Published var snapAssistEnabled: Bool { didSet { defaults.set(snapAssistEnabled, forKey: Keys.snapAssist) } }
    /// The keyboard the shortcut picture is drawn as. Starts as the shape of the keyboard
    /// that's attached; either can be chosen in Settings › Shortcuts.
    @Published var keyboardShape: KeyboardShape { didSet { defaults.set(keyboardShape.rawValue, forKey: Keys.keyboardShape) } }
    /// Hold a trigger key on its own for a moment to see every shortcut on it.
    @Published var cheatSheetEnabled: Bool { didSet { defaults.set(cheatSheetEnabled, forKey: Keys.cheatSheet) } }
    /// Distance from a screen edge (in points) that triggers drag to snap. Not shown in the UI.
    let edgeMargin: Double = 5

    // Focus and appearance
    /// Everything but the window you're in fades back a little.
    @Published var dimInactiveWindows: Bool { didSet { defaults.set(dimInactiveWindows, forKey: Keys.dim) } }
    /// How dark the dimming is, 0.1–0.7.
    @Published var dimAmount: Double { didSet { defaults.set(dimAmount, forKey: Keys.dimAmount) } }
    /// Once a day, ask louver.app whether there's a newer version (see UpdateChecker).
    @Published var checksForUpdates: Bool { didSet { defaults.set(checksForUpdates, forKey: Keys.updates) } }
    /// When the daily check finds a newer release, download and install it without asking,
    /// and reopen Louver once the Mac has been left alone for a minute. On unless switched off.
    @Published var installsUpdatesAutomatically: Bool { didSet { defaults.set(installsUpdatesAutomatically, forKey: Keys.autoUpdate) } }
    /// Louver's icon in the Dock as well as the menu bar.
    @Published var showInDock: Bool { didSet { defaults.set(showInDock, forKey: Keys.showInDock) } }

    // App switching
    @Published var appSwitchingEnabled: Bool { didSet { defaults.set(appSwitchingEnabled, forKey: Keys.appSwitching) } }
    @Published var includeHiddenApps: Bool { didSet { defaults.set(includeHiddenApps, forKey: Keys.includeHidden) } }
    @Published var appOrder: AppOrder { didSet { defaults.set(appOrder.rawValue, forKey: Keys.appOrder) } }

    // Shortcuts
    @Published var capsLockRemapEnabled: Bool { didSet { defaults.set(capsLockRemapEnabled, forKey: Keys.capsLock) } }
    /// The side whose ⌘/⌥ keep their standard macOS behavior (⌘C copies, ⌥← moves by word).
    /// Choosing a side moves Louver's shortcuts to the other one, so the choice is the whole job.
    @Published var normalShortcutSide: KeySide {
        didSet {
            defaults.set(normalShortcutSide.rawValue, forKey: Keys.normalSide)
            guard normalShortcutSide != oldValue else { return }
            bindings = ShortcutConflicts.movingOff(normalShortcutSide, in: bindings)
        }
    }
    @Published private(set) var bindings: [WindowAction: KeyBinding] {
        didSet {
            saveBindings()
            // The last shortcut has just moved off Caps Lock (another key picked, or defaults
            // restored): give the key back, or it would stay remapped and do nothing at all.
            let usedCaps = oldValue.values.contains { $0.trigger == .capsLock }
            if usedCaps && !anyBindingUsesCapsLock && capsLockRemapEnabled { capsLockRemapEnabled = false }
        }
    }

    // Apps
    @Published var excludedBundleIDs: [String] { didSet { defaults.set(excludedBundleIDs, forKey: Keys.excluded) } }

    private enum Keys {
        static let paused = "paused", keyboardSnapping = "keyboardSnappingEnabled", dragSnap = "dragSnapEnabled"
        static let cycleSizes = "cycleSizesEnabled", repeatBehavior = "repeatBehavior", windowGap = "windowGap.v4"
        static let appSwitching = "appSwitchingEnabled", includeHidden = "includeHiddenApps", appOrder = "appOrder"
        static let capsLock = "capsLockRemapEnabled", normalSide = "normalShortcutSide", bindings = "bindings.v1"
        /// App positions were removed before 1.0. Anything saved under this key by an earlier
        /// build is left where it is and never read.
        static let rules = "appRules.v1", excluded = "excludedBundleIDs", knownActions = "knownActions.v2"
        static let mouseMove = "mouseMoveEnabled", cheatSheet = "cheatSheetEnabled"
        static let dim = "dimInactiveWindows", dimAmount = "dimAmount", showInDock = "showInDock"
        static let snapAssist = "snapAssistEnabled", keyboardShape = "keyboardShape", updates = "checksForUpdates", autoUpdate = "installsUpdatesAutomatically"
        /// Set once the side picker has taken over moving shortcuts (see init).
        static let sidesSettled = "shortcutSidesSettled"
        static let all = [paused, keyboardSnapping, dragSnap, cycleSizes, repeatBehavior, windowGap, mouseMove,
                          appSwitching, includeHidden, appOrder, capsLock, normalSide, bindings,
                          rules, excluded, knownActions, cheatSheet, dim, dimAmount, showInDock, snapAssist, keyboardShape, updates, autoUpdate]
    }

    /// Points of space around and between snapped windows, out of the box.
    static let defaultWindowGap: Double = 0
    /// How dark Dim Other Windows is, out of the box.
    static let defaultDimAmount: Double = 0.35

    private init() {
        defaults.register(defaults: [
            Keys.keyboardSnapping: true, Keys.dragSnap: true, Keys.appSwitching: true, Keys.mouseMove: true, Keys.cheatSheet: true,
            Keys.snapAssist: true, Keys.updates: true, Keys.autoUpdate: true,
            // Windows meet edge to edge unless you ask for a gap (Settings › Snapping).
            Keys.windowGap: Self.defaultWindowGap,
            Keys.dim: false, Keys.dimAmount: Self.defaultDimAmount, Keys.showInDock: false,
        ])
        isPaused = defaults.bool(forKey: Keys.paused)
        keyboardSnappingEnabled = defaults.bool(forKey: Keys.keyboardSnapping)
        dragSnapEnabled = defaults.bool(forKey: Keys.dragSnap)
        // Migrates the old on/off "Cycle Sizes" setting.
        repeatBehavior = RepeatBehavior(rawValue: defaults.string(forKey: Keys.repeatBehavior) ?? "")
            ?? (defaults.bool(forKey: Keys.cycleSizes) ? .cycleSizes : .nothing)
        windowGap = defaults.double(forKey: Keys.windowGap)
        mouseMoveEnabled = defaults.bool(forKey: Keys.mouseMove)
        snapAssistEnabled = defaults.bool(forKey: Keys.snapAssist)
        keyboardShape = KeyboardShape(rawValue: defaults.string(forKey: Keys.keyboardShape) ?? "") ?? KeyboardLayout.physicalShape
        dimInactiveWindows = defaults.bool(forKey: Keys.dim)
        dimAmount = min(max(defaults.double(forKey: Keys.dimAmount), 0.1), 0.7)
        showInDock = defaults.bool(forKey: Keys.showInDock)
        checksForUpdates = defaults.bool(forKey: Keys.updates)
        installsUpdatesAutomatically = defaults.bool(forKey: Keys.autoUpdate)
        cheatSheetEnabled = defaults.bool(forKey: Keys.cheatSheet)
        appSwitchingEnabled = defaults.bool(forKey: Keys.appSwitching)
        includeHiddenApps = defaults.bool(forKey: Keys.includeHidden)
        appOrder = AppOrder(rawValue: defaults.string(forKey: Keys.appOrder) ?? "") ?? .launch
        capsLockRemapEnabled = defaults.bool(forKey: Keys.capsLock)
        let normalSide = KeySide(rawValue: defaults.string(forKey: Keys.normalSide) ?? "") ?? .left
        normalShortcutSide = normalSide
        excludedBundleIDs = defaults.stringArray(forKey: Keys.excluded) ?? []

        var loaded = Self.loadBindings(from: defaults) ?? WindowAction.defaultBindings
        // Migration: give actions added in newer versions their default shortcut, without
        // touching anything the user has customised (or deliberately cleared).
        let known = Set(defaults.stringArray(forKey: Keys.knownActions) ?? [])
        var migrated = false
        if defaults.data(forKey: Keys.bindings) != nil {
            for action in WindowAction.allCases where !known.contains(action.rawValue) && loaded[action] == nil {
                guard var binding = action.defaultBinding else { continue }
                // Follow the keys this person already uses: if they moved Louver to the left
                // side or to Caps Lock, new shortcuts go there too, never back onto a key they
                // took away from Louver. No matching shortcut to follow: leave it unbound.
                let anchors: [WindowAction] = binding.trigger.isOption
                    ? [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .restore]
                    : [.nextApp, .previousApp]
                guard let trigger = anchors.compactMap({ loaded[$0]?.trigger }).first else { continue }
                binding.trigger = trigger
                if !loaded.values.contains(binding) {
                    loaded[action] = binding
                    migrated = true
                }
            }
        }
        // The one-key Right ⌥ scheme replaced the earlier defaults (Right ⌘ F, Right ⌘ ⇧ S…).
        // Move saved shortcuts over once, but only the ones still on their old default (so
        // never one the user chose), and only onto a key nothing else uses. Actions that
        // had no default before get theirs, on the ⌥-side key this person already uses.
        if !defaults.bool(forKey: "oneKeyDefaults") {
            if defaults.data(forKey: Keys.bindings) != nil {
                let onceUnbound: Set<WindowAction> = [.topLeft, .topRight, .bottomLeft, .bottomRight, .leftThird, .centerThird,
                                                      .rightThird, .leftTwoThirds, .rightTwoThirds, .larger, .smaller]
                let trigger = [WindowAction.leftHalf, .rightHalf, .topHalf, .bottomHalf, .restore].compactMap { loaded[$0]?.trigger }.first
                for action in WindowAction.allCases {
                    guard var binding = action.defaultBinding, loaded[action] != binding else { continue }
                    if let saved = loaded[action] {
                        guard saved == WindowAction.previousDefaultBindings[action] else { continue }
                        // Onto the ⌥-side key this person uses, never back onto one they left.
                        if binding.trigger.isOption, let trigger { binding.trigger = trigger }
                    } else {
                        guard onceUnbound.contains(action), let trigger else { continue }
                        binding.trigger = trigger
                    }
                    if !loaded.contains(where: { $0.key != action && $0.value == binding }) {
                        loaded[action] = binding
                        migrated = true
                    }
                }
            }
            defaults.set(true, forKey: "oneKeyDefaults")
        }
        // Earlier builds changed the side and left the move to a button. If that was never
        // pressed, finish the move once here; from now on the picker does it.
        if !defaults.bool(forKey: Keys.sidesSettled) {
            let settled = ShortcutConflicts.movingOff(normalSide, in: loaded)
            if settled != loaded { loaded = settled; migrated = true }
            defaults.set(true, forKey: Keys.sidesSettled)
        }
        bindings = loaded
        // Property observers don't run during init, so persist the migration explicitly,
        // and only then mark the new actions as known.
        if migrated { saveBindings() }
        defaults.set(WindowAction.allCases.map(\.rawValue), forKey: Keys.knownActions)
    }

    // MARK: Apps

    func isExcluded(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedBundleIDs.contains(bundleID)
    }

    // MARK: Bindings

    func binding(for action: WindowAction) -> KeyBinding? { bindings[action] }

    func setBinding(_ binding: KeyBinding?, for action: WindowAction) {
        bindings[action] = binding
    }

    /// Shortcuts back to their defaults.
    func resetBindings() {
        // On Louver's side of the keyboard, whichever that is now: never onto the side macOS keeps.
        bindings = ShortcutConflicts.movingOff(normalShortcutSide, in: WindowAction.defaultBindings)
    }

    /// An action's original shortcut, on Louver's side of the keyboard.
    func defaultBinding(for action: WindowAction) -> KeyBinding? {
        guard var binding = action.defaultBinding else { return nil }
        binding.trigger = binding.trigger.on(normalShortcutSide.opposite)
        return binding
    }

    func resetBinding(for action: WindowAction) { bindings[action] = defaultBinding(for: action) }

    func isDefault(_ action: WindowAction) -> Bool { bindings[action] == defaultBinding(for: action) }

    /// Changes only the trigger of one shortcut, keeping its key.
    func setTrigger(_ trigger: TriggerKey, for action: WindowAction) {
        guard var binding = bindings[action] ?? action.defaultBinding else { return }
        binding.trigger = trigger
        bindings[action] = binding
        if trigger == .capsLock { capsLockRemapEnabled = true }
    }

    /// The shared trigger for a group, or nil if its shortcuts use different triggers ("Mixed").
    func groupTrigger(for group: WindowAction.Group) -> TriggerKey? {
        // A group's main key is the one its core shortcuts use (the halves; next/previous app).
        let anchors: [WindowAction] = group == .switching ? [.nextApp, .previousApp] : [.leftHalf, .rightHalf, .topHalf, .bottomHalf]
        if let trigger = anchors.compactMap({ bindings[$0]?.trigger }).first { return trigger }
        let triggers = WindowAction.allCases.filter { $0.group == group }.compactMap { bindings[$0]?.trigger }
        let counts = Dictionary(grouping: triggers, by: { $0 }).mapValues(\.count)
        return counts.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
    }

    /// Moves every shortcut in the group onto a new trigger key, keeping their keys.
    func setGroupTrigger(_ trigger: TriggerKey, for group: WindowAction.Group) {
        guard let old = groupTrigger(for: group), old != trigger else { return }
        bindings = ShortcutConflicts.movingGroup(group, from: old, to: trigger, in: bindings)
        if trigger == .capsLock { capsLockRemapEnabled = true }
    }

    /// The key held to move and resize windows with the mouse: the same key the snapping
    /// shortcuts use, so there's only one key to learn.
    var mouseTrigger: TriggerKey {
        groupTrigger(for: .snapping) ?? .rightOption
    }

    /// An action's name for display.
    func displayTitle(for action: WindowAction) -> String { action.title }

    var anyBindingUsesCapsLock: Bool { bindings.values.contains { $0.trigger == .capsLock } }

    /// Resets every preference (shortcuts included) to factory defaults.
    func resetAll() {
        // The list the user made (ignored apps) is theirs to keep.
        let kept = [Keys.rules, Keys.excluded]
        for key in Keys.all where !kept.contains(key) { defaults.removeObject(forKey: key) }
        isPaused = false
        keyboardSnappingEnabled = true
        dragSnapEnabled = true
        repeatBehavior = .nothing
        windowGap = Self.defaultWindowGap
        dimInactiveWindows = false
        dimAmount = Self.defaultDimAmount
        showInDock = false
        checksForUpdates = true
        installsUpdatesAutomatically = true
        mouseMoveEnabled = true
        snapAssistEnabled = true
        keyboardShape = KeyboardLayout.physicalShape
        defaults.removeObject(forKey: Keys.keyboardShape)   // back to following the keyboard that's attached
        cheatSheetEnabled = true
        appSwitchingEnabled = true
        includeHiddenApps = false
        appOrder = .launch
        capsLockRemapEnabled = false
        normalShortcutSide = .left
        resetBindings()
        defaults.set(WindowAction.allCases.map(\.rawValue), forKey: Keys.knownActions)
    }

    // Stored as [actionRawValue: KeyBinding]. A missing entry means "unbound".
    private func saveBindings() {
        let dict = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(dict) { defaults.set(data, forKey: Keys.bindings) }
    }

    private static func loadBindings(from defaults: UserDefaults) -> [WindowAction: KeyBinding]? {
        guard let data = defaults.data(forKey: Keys.bindings),
              let dict = try? JSONDecoder().decode([String: KeyBinding].self, from: data) else { return nil }
        var result: [WindowAction: KeyBinding] = [:]
        for (key, value) in dict { if let action = WindowAction(rawValue: key) { result[action] = value } }
        return result
    }
}
