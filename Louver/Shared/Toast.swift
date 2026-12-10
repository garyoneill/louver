import AppKit
import SwiftUI

/// A small, quiet notice near the bottom of the screen ("Safari can't get any smaller"),
/// shown instead of a bare beep when Louver can't do what was asked.
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var generation = 0

    static func show(_ text: String, symbol: String = "info.circle") {
        guard let screen = ScreenGeometry.screen(containingCocoaPoint: NSEvent.mouseLocation) ?? NSScreen.main else { return }
        generation += 1
        let current = generation
        panel?.orderOut(nil)

        let hosting = NSHostingView(rootView: ToastView(text: text, symbol: symbol))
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
        panel.setFrameOrigin(NSPoint(x: (visible.midX - size.width / 2).rounded(), y: visible.minY + 80))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        self.panel = panel
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])

        // Long enough to read: about two seconds, more for longer notices.
        let duration = min(max(2.0, Double(text.count) * 0.06), 5.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            guard current == generation else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 },
                                                 completionHandler: { MainActor.assumeIsolated { if current == generation { panel.orderOut(nil) } } })
        }
    }
}

private struct ToastView: View {
    let text: String
    let symbol: String

    var body: some View {
        // Two lines at most and never wider than a small display: a long name is cut
        // in the middle rather than running off both edges of the screen.
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(2)
            .truncationMode(.middle)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 440)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
            .padding(8)
    }
}
