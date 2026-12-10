import AppKit

/// The app strip, styled after macOS's own ⌘-Tab switcher: a translucent rounded panel,
/// large icons, a soft neutral highlight, and the app's name under the selected icon.
/// Under it, on request, a row of the selected app's windows; above it, what's been typed.
///
/// Plain AppKit with manual layout, so it stays instant: views are rebuilt only when the
/// apps or windows change, and moving the selection only animates a frame and a label.
@MainActor
final class AppSwitcherHUD {
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var onHoverWindow: ((Int) -> Void)?
    var onClickWindow: ((Int) -> Void)?

    private let panel: NSPanel
    private let container = NSView()
    private let background = NSVisualEffectView()
    private let edge = NSView()
    private let highlight = NSView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let windowHighlight = NSView()
    private let messageLabel = NSTextField(labelWithString: "")
    private let rowMessageLabel = NSTextField(labelWithString: "No windows on this desktop")
    private let queryPill = NSView()
    private let queryIcon = NSImageView()
    private let queryLabel = NSTextField(labelWithString: "")
    private var cells: [SwitcherCellView] = []
    private var chips: [SwitcherChipView] = []
    private var currentPIDs: [pid_t] = []
    private var currentIconSize: CGFloat = 0
    private var rowSignature: [String]?
    private var lastAnnouncement = ""
    private var fadeGeneration = 0
    /// Mouse position when the HUD appeared; hover only counts once the mouse really moves.
    private var mouseAtShow: NSPoint = .zero

    // Layout metrics. Corners are concentric: the panel's radius is the highlight's radius
    // plus the padding, so the gap around the selected app is even, corners included.
    private let padding: CGFloat = 14
    private let spacing: CGFloat = 2
    private let highlightRadius: CGFloat = 18
    private var cornerRadius: CGFloat { highlightRadius + padding }
    private let nameGap: CGFloat = 4
    private let nameHeight: CGFloat = 18
    private let bottomPadding: CGFloat = 12
    private var cellSize: CGFloat = 104
    // The window row: compact chips, wrapping onto more lines when an app has many windows.
    private let rowGap: CGFloat = 10
    private let chipHeight: CGFloat = SwitcherChipView.height
    private let chipSpacing: CGFloat = 4
    // The search, shown above the strip while there is one.
    private let queryHeight: CGFloat = 24
    private let queryGap: CGFloat = 8
    private let emptyWidth: CGFloat = 240

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        container.wantsLayer = true
        panel.contentView = container

        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        container.addSubview(background)

        // Hairline edge, as on system HUDs.
        edge.wantsLayer = true
        edge.layer?.borderWidth = 1
        edge.layer?.cornerCurve = .continuous
        container.addSubview(edge)

        for view in [highlight, windowHighlight, queryPill] {
            view.wantsLayer = true
            view.layer?.cornerCurve = .continuous
            container.addSubview(view)
        }
        highlight.layer?.cornerRadius = highlightRadius
        windowHighlight.layer?.cornerRadius = SwitcherChipView.cornerRadius
        queryPill.layer?.cornerRadius = queryHeight / 2

        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.textColor = .labelColor
        container.addSubview(nameLabel)

        for label in [messageLabel, rowMessageLabel] {
            label.font = .systemFont(ofSize: 13)
            label.alignment = .center
            label.textColor = .secondaryLabelColor
            label.isHidden = true
            container.addSubview(label)
        }

        queryIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        queryIcon.contentTintColor = .secondaryLabelColor
        queryIcon.imageScaling = .scaleNone
        queryLabel.font = .systemFont(ofSize: 13, weight: .medium)
        queryLabel.textColor = .labelColor
        queryLabel.lineBreakMode = .byTruncatingHead   // keep the end, where you're typing
        container.addSubview(queryIcon)
        container.addSubview(queryLabel)
    }

    var isVisible: Bool { panel.isVisible && panel.alphaValue > 0 }

    // MARK: Show / hide

    func show(_ content: SwitcherHUDContent) {
        guard let screen = ScreenGeometry.screen(containingCocoaPoint: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let isNew = !isVisible
        layout(content, on: screen, animated: !isNew && panel.screen == screen)
        announce(content)

        fadeGeneration += 1
        if isNew {
            mouseAtShow = NSEvent.mouseLocation
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.1
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    func fadeOut() {
        guard panel.isVisible else { return }
        fadeGeneration += 1
        let generation = fadeGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fadeGeneration == generation else { return }  // re-shown meanwhile
                self.panel.orderOut(nil)
                self.currentPIDs = []
                // The window row goes with it: left in place, the last session's windows
                // would still be drawn (and clickable) the next time the switcher opens.
                self.chips.forEach { $0.removeFromSuperview() }
                self.chips = []
                self.rowSignature = nil
                self.lastAnnouncement = ""
            }
        })
    }

    // MARK: Layout

    private func layout(_ content: SwitcherHUDContent, on screen: NSScreen, animated: Bool) {
        let items = content.items
        let maxWidth = screen.visibleFrame.width * 0.92

        // Icons are 80 pt with breathing room inside each cell; shrink everything
        // proportionally if there are many apps so the strip fits on screen.
        let capacity = CGFloat(max(content.sessionCount, items.count, 1))
        var iconSize: CGFloat = 80
        func cell(for icon: CGFloat) -> CGFloat { (icon * 1.3).rounded() }
        while iconSize > 32 && (capacity * cell(for: iconSize) + (capacity - 1) * spacing + padding * 2) > maxWidth { iconSize -= 4 }
        cellSize = cell(for: iconSize)
        let n = CGFloat(items.count)
        let stripWidth = items.isEmpty ? 0 : n * cellSize + (n - 1) * spacing

        // The window row: chips sized to their titles on one centred line. When an app has
        // too many windows for that, they line up in even columns instead.
        let rowLimit = max(stripWidth, min(maxWidth - padding * 2, 720))
        var chipWidths = (content.windows ?? []).map(SwitcherChipView.width(for:))
        var lines: [[(index: Int, width: CGFloat)]] = []
        if width(of: chipWidths) <= rowLimit {
            if !chipWidths.isEmpty { lines = [chipWidths.enumerated().map { ($0.offset, $0.element) }] }
        } else {
            let column = min(chipWidths.max() ?? 0, rowLimit)
            let fitting = max(Int((rowLimit + chipSpacing) / (column + chipSpacing)), 1)
            let lineCount = Int((Double(chipWidths.count) / Double(fitting)).rounded(.up))
            let columns = Int((Double(chipWidths.count) / Double(lineCount)).rounded(.up))   // even lines
            chipWidths = chipWidths.map { _ in column }
            lines = stride(from: 0, to: chipWidths.count, by: columns).map { start in
                (start..<min(start + columns, chipWidths.count)).map { ($0, column) }
            }
        }
        let rowShown = content.windows != nil && !items.isEmpty
        let rowEmpty = rowShown && lines.isEmpty
        let lineCount = CGFloat(max(lines.count, 1))
        let rowHeight = rowShown ? lineCount * chipHeight + (lineCount - 1) * chipSpacing : 0
        let rowWidth = rowEmpty ? ceil(rowMessageLabel.fittingSize.width) : (lines.map { width(of: $0.map(\.width)) }.max() ?? 0)

        // The search pill.
        let hasQuery = !content.query.isEmpty
        queryLabel.stringValue = content.query
        let queryTextWidth = min(ceil(queryLabel.fittingSize.width), maxWidth - padding * 2 - 44)
        let pillWidth = hasQuery ? 10 + 14 + 4 + queryTextWidth + 12 : 0

        let contentWidth = max(stripWidth, rowShown ? rowWidth : 0, pillWidth, items.isEmpty ? emptyWidth : 0)
        let width = contentWidth + padding * 2
        // The strip stays where it is on screen: the search grows the panel upwards and the
        // window row grows it downwards.
        let collapsedHeight = padding + cellSize + nameGap + nameHeight + bottomPadding
        let above = hasQuery ? queryHeight + queryGap : 0
        let below = rowShown ? rowGap + rowHeight + (padding - bottomPadding) : 0
        let height = collapsedHeight + above + below
        let top = screen.frame.midY + collapsedHeight / 2 + above
        let frame = NSRect(x: (screen.frame.midX - width / 2).rounded(),
                           y: max((top - height).rounded(), screen.visibleFrame.minY + 8),
                           width: width, height: height)
        let sameWidth = panel.frame.width == frame.width
        if panel.frame != frame { panel.setFrame(frame, display: false) }

        let bounds = NSRect(origin: .zero, size: frame.size)
        container.frame = bounds
        background.frame = bounds
        background.maskImage = Self.roundedMask(radius: cornerRadius)
        edge.frame = bounds
        edge.layer?.cornerRadius = cornerRadius

        // Search.
        queryPill.isHidden = !hasQuery
        queryIcon.isHidden = !hasQuery
        queryLabel.isHidden = !hasQuery
        if hasQuery {
            let pill = NSRect(x: ((width - pillWidth) / 2).rounded(), y: height - padding - queryHeight, width: pillWidth, height: queryHeight)
            queryPill.frame = pill
            queryIcon.frame = NSRect(x: pill.minX + 10, y: pill.minY, width: 14, height: queryHeight)
            queryLabel.frame = NSRect(x: pill.minX + 28, y: pill.minY + ((queryHeight - 16) / 2).rounded(), width: queryTextWidth, height: 16)
        }

        // App strip.
        let pids = items.map(\.app.processIdentifier)
        let rebuiltCells = pids != currentPIDs || iconSize != currentIconSize
        let cellY = height - padding - above - cellSize
        let stripX = ((width - stripWidth) / 2).rounded()
        if rebuiltCells {
            cells.forEach { $0.removeFromSuperview() }
            cells = items.enumerated().map { i, item in
                let cell = SwitcherCellView(frame: NSRect(x: 0, y: 0, width: cellSize, height: cellSize))
                cell.configure(item: item, index: i, iconSize: iconSize)
                cell.onHover = { [weak self] index in if self?.mouseHasMoved == true { self?.onHover?(index) } }
                cell.onClick = { [weak self] index in self?.onClick?(index) }
                container.addSubview(cell, positioned: .above, relativeTo: highlight)
                return cell
            }
            currentPIDs = pids
            currentIconSize = iconSize
        }
        for (i, cell) in cells.enumerated() {
            cell.frame.origin = NSPoint(x: stripX + CGFloat(i) * (cellSize + spacing), y: cellY)
            cell.setDimmed(items[i].isDimmed)
        }

        // Nothing matches the search.
        messageLabel.isHidden = !items.isEmpty
        if items.isEmpty {
            messageLabel.stringValue = "No Results"
            messageLabel.frame = NSRect(x: padding, y: cellY - nameGap - nameHeight + ((cellSize + nameGap + nameHeight - 18) / 2).rounded(),
                                        width: width - padding * 2, height: 18)
        }

        // Window row.
        let signature = rowShown ? zip(content.windows ?? [], chipWidths).map { "\($0.isMinimized ? "–" : "+")\($1) \($0.title)" }
            + ["\(pids.indices.contains(content.selected) ? pids[content.selected] : 0)"] : nil
        let rebuiltRow = signature != rowSignature
        let rowAppeared = rowSignature == nil && signature != nil
        if rebuiltRow {
            chips.forEach { $0.removeFromSuperview() }
            let icon = items.indices.contains(content.selected) ? items[content.selected].app.icon : nil
            chips = (rowShown ? content.windows ?? [] : []).enumerated().map { i, window in
                let chip = SwitcherChipView(frame: NSRect(x: 0, y: 0, width: chipWidths[i], height: chipHeight))
                chip.configure(window: window, icon: icon, index: i)
                chip.onHover = { [weak self] index in if self?.mouseHasMoved == true { self?.onHoverWindow?(index) } }
                chip.onClick = { [weak self] index in self?.onClickWindow?(index) }
                container.addSubview(chip, positioned: .above, relativeTo: windowHighlight)
                return chip
            }
            rowSignature = signature
        }
        let rowTop = cellY - nameGap - nameHeight - rowGap
        let rowX = ((width - rowWidth) / 2).rounded()   // lines share a left edge
        for (l, line) in lines.enumerated() {
            var x = rowX
            for entry in line where chips.indices.contains(entry.index) {
                chips[entry.index].frame.origin = NSPoint(x: x, y: rowTop - CGFloat(l + 1) * chipHeight - CGFloat(l) * chipSpacing)
                x += entry.width + chipSpacing
            }
        }
        rowMessageLabel.isHidden = !rowEmpty
        if rowEmpty { rowMessageLabel.frame = NSRect(x: padding, y: rowTop - chipHeight + ((chipHeight - 18) / 2).rounded(), width: width - padding * 2, height: 18) }

        // Selection. A highlight only slides when nothing else moved under it.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let rowHasFocus = rowShown && chips.indices.contains(content.selectedWindow)
        applyColors(rowHasFocus: rowHasFocus)
        highlight.isHidden = !cells.indices.contains(content.selected)
        nameLabel.isHidden = highlight.isHidden
        if cells.indices.contains(content.selected) {
            let cell = cells[content.selected].frame
            nameLabel.stringValue = items[content.selected].app.localizedName ?? "App"
            // The name is sized to its text and centred exactly under the selected icon
            // (like ⌘-Tab). Only a name wider than the space by the panel's edge is nudged inward.
            // fittingSize includes the text field's own insets (raw text width would truncate).
            let textWidth = ceil(nameLabel.fittingSize.width) + 4
            let nameWidth = min(textWidth, width - padding * 2)
            let nameX = min(max(cell.midX - nameWidth / 2, padding), width - padding - nameWidth)
            let nameFrame = NSRect(x: nameX.rounded(), y: cell.minY - nameGap - nameHeight, width: nameWidth, height: nameHeight)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = animated && sameWidth && !rebuiltCells && !reduceMotion ? 0.12 : 0
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
                ctx.allowsImplicitAnimation = true
                highlight.animator().frame = cell
                nameLabel.animator().frame = nameFrame
            }
        }
        for (i, c) in cells.enumerated() { c.setSelected(i == content.selected) }

        windowHighlight.isHidden = !rowHasFocus
        if rowHasFocus {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = animated && sameWidth && !rebuiltRow && !reduceMotion ? 0.12 : 0
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
                ctx.allowsImplicitAnimation = true
                windowHighlight.animator().frame = chips[content.selectedWindow].frame
            }
        }
        for (i, chip) in chips.enumerated() { chip.setSelected(i == content.selectedWindow) }

        // The row fades in when it opens (a fade, not a move, so it's fine with Reduce Motion).
        if rowAppeared && animated {
            let fading: [NSView] = chips + [windowHighlight, rowMessageLabel]
            fading.forEach { $0.alphaValue = 0 }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                fading.forEach { $0.animator().alphaValue = 1 }
            }
        }
    }

    private func width(of widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + CGFloat(max(widths.count - 1, 0)) * chipSpacing
    }

    private var mouseHasMoved: Bool {
        let m = NSEvent.mouseLocation
        return hypot(m.x - mouseAtShow.x, m.y - mouseAtShow.y) > 3
    }

    /// Resolves dynamic colours for the panel's current light/dark appearance. While a window
    /// is selected in the row, the app's own highlight steps back.
    private func applyColors(rowHasFocus: Bool) {
        // With Increase Contrast on, the selection gets a stronger fill and an outline.
        let strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            highlight.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(rowHasFocus ? (strong ? 0.14 : 0.08) : (strong ? 0.26 : 0.16)).cgColor
            windowHighlight.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(strong ? 0.26 : 0.16).cgColor
            for layer in [highlight.layer, windowHighlight.layer] {
                layer?.borderWidth = strong ? 1.5 : 0
                layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.8).cgColor
            }
            queryPill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            let dark = panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            edge.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.08)).cgColor
        }
    }

    /// VoiceOver: say what letting go will switch to, whenever that changes.
    private func announce(_ content: SwitcherHUDContent) {
        let text: String
        if !content.items.indices.contains(content.selected) {
            text = "No results"
        } else {
            let app = content.items[content.selected].app.localizedName ?? "App"
            if let windows = content.windows {
                if windows.indices.contains(content.selectedWindow) {
                    let window = windows[content.selectedWindow]
                    text = "\(window.title)\(window.isMinimized ? ", minimized" : ""), window \(content.selectedWindow + 1) of \(windows.count), \(app)"
                } else {
                    text = "\(app), no windows on this desktop"
                }
            } else {
                text = app
            }
        }
        guard text != lastAnnouncement else { return }
        lastAnnouncement = text
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    #if DEBUG
    /// Renders the HUD offscreen (for DebugSnapshots). The behind-window blur can't be
    /// captured offscreen, so a solid stand-in colour is drawn behind it.
    func renderPreview(_ content: SwitcherHUDContent) -> NSBitmapImageRep? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }
        layout(content, on: screen, animated: false)
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        container.layer?.cornerRadius = cornerRadius
        guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else { return nil }
        container.cacheDisplay(in: container.bounds, to: rep)
        return rep
    }
    #endif

    /// Stretchable rounded-rect mask; NSVisualEffectView needs a mask image (not a layer
    /// corner radius) to clip its behind-window blur correctly.
    private static func roundedMask(radius: CGFloat) -> NSImage {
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

/// A view in the HUD that can be pointed at and clicked: reports hover and click with its index.
@MainActor
private class SwitcherHoverView: NSView {
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var index = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // .activeAlways: our app is never active while the switcher is up.
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(index) }
    override func mouseMoved(with event: NSEvent) { onHover?(index) }
    override func mouseDown(with event: NSEvent) { onClick?(index) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One icon in the strip.
@MainActor
private final class SwitcherCellView: SwitcherHoverView {
    private let iconView = NSImageView()
    private var dimmed = false
    private var selected = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(item: SwitcherItem, index: Int, iconSize: CGFloat) {
        self.index = index
        dimmed = item.isDimmed
        iconView.image = item.app.icon
        iconView.frame = NSRect(x: (bounds.width - iconSize) / 2, y: (bounds.height - iconSize) / 2,
                                width: iconSize, height: iconSize)
        setAccessibilityLabel(item.app.localizedName)
        setSelected(false)
    }

    /// Hidden, or no window left on screen (it can change while the HUD is open: H, W, M).
    func setDimmed(_ dimmed: Bool) {
        self.dimmed = dimmed
        setSelected(selected)
    }

    func setSelected(_ selected: Bool) {
        self.selected = selected
        iconView.alphaValue = dimmed && !selected ? 0.5 : 1
    }
}

/// One window in the row: the app's icon, the window's title, and a mark if it's minimized.
@MainActor
private final class SwitcherChipView: SwitcherHoverView {
    static let height: CGFloat = 32
    static let cornerRadius: CGFloat = 9
    private static let font = NSFont.systemFont(ofSize: 13)
    private static let iconSize: CGFloat = 18
    private static let inset: CGFloat = 8
    private static let iconGap: CGFloat = 7
    private static let trailing: CGFloat = 11
    private static let markSize: CGFloat = 13
    private static let markGap: CGFloat = 5
    private static let maxTitleWidth: CGFloat = 190

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let markView = NSImageView()
    private var minimized = false

    /// Wide enough for the title, up to a limit (longer titles are cut in the middle, so
    /// "Document — Edited" style endings stay readable).
    static func width(for window: SwitcherWindow) -> CGFloat {
        let text = ceil((window.title as NSString).size(withAttributes: [.font: font]).width) + 4
        return inset + iconSize + iconGap + min(text, maxTitleWidth) + (window.isMinimized ? markGap + markSize : 0) + trailing
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        titleLabel.font = Self.font
        titleLabel.lineBreakMode = .byTruncatingMiddle
        markView.image = NSImage(systemSymbolName: "minus.circle.fill", accessibilityDescription: "Minimized")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        markView.contentTintColor = .secondaryLabelColor
        markView.imageScaling = .scaleNone
        [iconView, titleLabel, markView].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(window: SwitcherWindow, icon: NSImage?, index: Int) {
        self.index = index
        minimized = window.isMinimized
        iconView.image = icon
        titleLabel.stringValue = window.title
        markView.isHidden = !minimized
        let h = bounds.height
        iconView.frame = NSRect(x: Self.inset, y: (h - Self.iconSize) / 2, width: Self.iconSize, height: Self.iconSize)
        let titleX = Self.inset + Self.iconSize + Self.iconGap
        let markSpace = minimized ? Self.markGap + Self.markSize : 0
        titleLabel.frame = NSRect(x: titleX, y: ((h - 17) / 2).rounded(), width: bounds.width - titleX - markSpace - Self.trailing + 4, height: 17)
        markView.frame = NSRect(x: bounds.width - Self.trailing - Self.markSize, y: 0, width: Self.markSize, height: h)
        setAccessibilityLabel(minimized ? "\(window.title), minimized" : window.title)
        setSelected(false)
    }

    func setSelected(_ selected: Bool) {
        // A minimized window is quieter until it's the one selected.
        iconView.alphaValue = minimized && !selected ? 0.5 : 1
        titleLabel.textColor = minimized && !selected ? .secondaryLabelColor : .labelColor
    }
}
