import AppKit

/// The translucent rectangle that shows where a dragged window will land.
@MainActor
final class SnapPreviewWindow {
    private let panel: NSPanel
    private let effect = NSVisualEffectView()
    private let tint = NSView()
    private var hideGeneration = 0

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Above normal windows (including the one being dragged) but below menus.
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        // Frosted glass with a hairline edge, like macOS's own tiling preview.
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]

        tint.wantsLayer = true
        tint.layer?.cornerRadius = 14
        tint.layer?.cornerCurve = .continuous
        tint.layer?.borderWidth = 1
        tint.autoresizingMask = [.width, .height]
        effect.addSubview(tint)
        panel.contentView = effect
    }

    /// Shows (or glides) the preview to a frame in Cocoa screen coordinates.
    func show(cocoaFrame: NSRect) {
        hideGeneration += 1
        let frame = cocoaFrame.insetBy(dx: 4, dy: 4)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // A soft spring-like curve: quick to start, settling gently.
        let spring = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
        if panel.isVisible && panel.alphaValue > 0.01 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = reduceMotion ? 0 : 0.2
                ctx.timingFunction = spring
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            // Grow in from slightly smaller, so the preview feels like it opens up.
            let start = reduceMotion ? frame : frame.insetBy(dx: frame.width * 0.04, dy: frame.height * 0.04)
            panel.setFrame(start, display: true)
            tint.frame = effect.bounds   // then follows the panel as it grows (autoresizing)
            // Resolve colors for the current light/dark appearance.
            panel.effectiveAppearance.performAsCurrentDrawingAppearance {
                // A visible edge over both light and dark windows.
                let dark = panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                tint.layer?.backgroundColor = NSColor.white.withAlphaComponent(dark ? 0.06 : 0.18).cgColor
                tint.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.35) : NSColor.black.withAlphaComponent(0.18)).cgColor
            }
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = reduceMotion ? 0.1 : 0.22
                ctx.timingFunction = spring
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide(animated: Bool = true) {
        guard panel.isVisible else { return }
        hideGeneration += 1
        let generation = hideGeneration
        guard animated else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hideGeneration == generation else { return }
                self.panel.orderOut(nil)
            }
        })
    }
}
