import AppKit
import SwiftUI
import Carbon.HIToolbox

/// Hold a trigger key on its own (Right ⌥, Right ⌘ or Caps Lock) for a moment and a glass
/// sheet shows every shortcut on it. Let go, or press anything, and it's gone. It teaches the
/// shortcuts without anyone ever opening Settings.
@MainActor
final class CheatSheetController {
    private let settings: AppSettings
    /// Whether Louver is running (allowed, not paused).
    var isActive: () -> Bool = { false }

    private var timer: Timer?
    private var panel: NSPanel?
    private static let delay: TimeInterval = 0.7

    init(settings: AppSettings) {
        self.settings = settings
    }

    func handle(_ hold: TriggerHold) {
        switch hold {
        case .pressed(let trigger): schedule(trigger)
        case .interrupted, .released: dismiss()
        }
    }

    private func schedule(_ trigger: TriggerKey) {
        dismiss()
        // Only when there's something to show: a shortcut on this key whose feature is on.
        guard settings.cheatSheetEnabled, isActive(), !HotkeyManager.shared.isRecording,
              WindowAction.allCases.contains(where: { action in
                  guard settings.binding(for: action)?.trigger == trigger else { return false }
                  return action.group == .switching ? settings.appSwitchingEnabled : settings.keyboardSnappingEnabled
              }) else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(trigger) }
        }
    }

    private func show(_ trigger: TriggerKey) {
        // Re-check: Louver may have stopped, or a password field taken over the keyboard.
        guard isActive(), !IsSecureEventInputEnabled(), !HotkeyManager.shared.isRecording else { return }
        guard let screen = ScreenGeometry.screen(containingCocoaPoint: NSEvent.mouseLocation) ?? NSScreen.main else { return }
        // The keys are drawn at full size where there's room, smaller on a narrow display.
        let room = screen.visibleFrame.insetBy(dx: 20, dy: 20).size
        let unit = min(CheatSheetView.fullUnit, ((room.width - CheatSheetView.padding * 2) / KeyboardMap.columns).rounded(.down))
        let hosting = NSHostingView(rootView: CheatSheetView(trigger: trigger, settings: settings, unit: unit))
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = hosting
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded()))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
            panel.animator().alphaValue = 1
        }
        self.panel = panel
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(trigger.spokenName) shortcuts", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }
}

/// The sheet itself: a picture of the keyboard. The trigger being held is lit, and every key
/// it turns into a shortcut shows where the window goes. Shortcuts the picture can't hold
/// (the ones that also need ⇧ or ⌃) are listed under it.
struct CheatSheetView: View {
    let trigger: TriggerKey
    @ObservedObject var settings: AppSettings
    /// The width of one key. Smaller on a narrow display, so the keyboard always fits.
    var unit: CGFloat = CheatSheetView.fullUnit

    static let fullUnit: CGFloat = 68
    static let padding: CGFloat = 26

    private var others: [WindowAction] {
        KeyboardMap.layout(for: trigger, bindings: settings.bindings, shape: settings.keyboardShape) { action in
            action.group == .switching ? settings.appSwitchingEnabled : settings.keyboardSnappingEnabled
        }.others
    }

    private var showsMouseHints: Bool { settings.mouseMoveEnabled && settings.mouseTrigger == trigger }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Text("Hold")
                KeyCap(trigger.symbol)
                Text("and press a key")
                Spacer()
                Text("Let go to close").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .font(.system(size: 15, weight: .semibold))

            KeyboardMapView(trigger: trigger, settings: settings, unit: unit)

            if !others.isEmpty || showsMouseHints {
                HStack(spacing: 16) {
                    ForEach(others) { action in
                        if let binding = settings.binding(for: action) {
                            HStack(spacing: 7) {
                                ActionIcon(action: action)
                                Text(action.shortTitle).font(.system(size: 12)).lineLimit(1).fixedSize()
                                HStack(spacing: 3) {
                                    if !binding.extras.isEmpty { KeyCap(binding.extras.symbols) }
                                    KeyCap(KeyNames.name(for: binding.keyCode))
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(action.title): \(binding.spokenName)")
                        }
                    }
                    Spacer(minLength: 0)
                    if showsMouseHints {
                        Label("Drag a window to move it", systemImage: "hand.point.up.left")
                        Label("Right-drag to resize", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(Self.padding)
        .frame(width: KeyboardMap.columns * unit + Self.padding * 2)
        .background(VisualEffectBackground())
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }
}

/// Frosted HUD material behind SwiftUI content.
private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
