import SwiftUI
import AppKit

/// A miniature of a saved layout: each display as a small sky-blue desktop, with the saved
/// windows drawn where they belong and their app icons on them. Used in Settings › Layouts
/// and (without icons) in the menu bar panel.
struct LayoutThumbnail: View {
    let layout: WindowLayout
    var showIcons = true
    /// Drawn in the label colour instead of sky blue (the menu bar panel).
    var quiet = false

    /// Displays in left-to-right order (connected ones by position, then the rest).
    private var displays: [String] {
        var seen: [String] = []
        for window in layout.windows where !seen.contains(window.displayID) { seen.append(window.displayID) }
        return seen.sorted { a, b in
            let fa = ScreenGeometry.screen(withID: a)?.frame.minX ?? .greatestFiniteMagnitude
            let fb = ScreenGeometry.screen(withID: b)?.frame.minX ?? .greatestFiniteMagnitude
            return fa < fb
        }
    }

    var body: some View {
        GeometryReader { geo in
            let ids = displays.isEmpty ? [""] : displays
            let gap: CGFloat = 3
            // Widths follow each display's shape, so a portrait screen beside an ultrawide reads right.
            let aspects = ids.map { id -> CGFloat in
                guard let frame = ScreenGeometry.screen(withID: id)?.frame, frame.height > 0 else { return 1.6 }
                return frame.width / frame.height
            }
            let total = aspects.reduce(0, +)
            let usable = geo.size.width - gap * CGFloat(ids.count - 1)
            HStack(spacing: gap) {
                ForEach(Array(ids.enumerated()), id: \.offset) { i, id in
                    DisplayMiniature(windows: layout.windows.filter { $0.displayID == id }, showIcons: showIcons, quiet: quiet)
                        .frame(width: usable * aspects[i] / total, height: geo.size.height)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct DisplayMiniature: View {
    let windows: [SavedWindow]
    let showIcons: Bool
    var quiet = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let radius = max(2, min(size.width, size.height) * 0.08)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(quiet ? AnyShapeStyle(Color.primary.opacity(showIcons ? 0.07 : 0.10)) : AnyShapeStyle(Brand.sky))
                // Drawn in reverse save order. Windows in the same spot share one tile, showing
                // every app's icon, so stacked full-screen windows still read clearly.
                ForEach(Array(groups.enumerated().reversed()), id: \.offset) { _, group in
                    let r = rect(for: group.frame, in: size)
                    RoundedRectangle(cornerRadius: max(1.5, radius * 0.6), style: .continuous)
                        .fill(quiet ? (showIcons ? AnyShapeStyle(Color.primary.opacity(0.13)) : AnyShapeStyle(ActionGlyph.ink))
                                    : AnyShapeStyle(Color(nsColor: .windowBackgroundColor)))
                        .overlay(
                            RoundedRectangle(cornerRadius: max(1.5, radius * 0.6), style: .continuous)
                                .strokeBorder(quiet ? Color.primary.opacity(showIcons ? 0.12 : 0) : Color.black.opacity(0.12), lineWidth: 0.5)
                        )
                        .overlay {
                            if showIcons, min(r.width, r.height) > 14 {
                                let side = min(22, min(r.width, r.height) * 0.62,
                                               (r.width - 6) / CGFloat(min(group.bundleIDs.count, 3)) - 2)
                                HStack(spacing: 2) {
                                    ForEach(group.bundleIDs.prefix(3), id: \.self) { id in
                                        Image(nsImage: AppIconCache.icon(for: id))
                                            .resizable()
                                            .frame(width: side, height: side)
                                    }
                                }
                            }
                        }
                        .shadow(color: .black.opacity(quiet ? 0 : 0.15), radius: 1, y: 0.5)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    private struct Group { var frame: CGRect; var bundleIDs: [String] }

    /// Windows sharing (nearly) the same frame, front-most first.
    private var groups: [Group] {
        var result: [Group] = []
        for window in windows {
            if let i = result.firstIndex(where: { close($0.frame, window.frame) }) {
                if !result[i].bundleIDs.contains(window.bundleID) { result[i].bundleIDs.append(window.bundleID) }
            } else {
                result.append(Group(frame: window.frame, bundleIDs: [window.bundleID]))
            }
        }
        return result
    }

    /// Two windows that mostly cover each other (stacked or cascaded) share one tile, so
    /// every app in the layout stays visible in the miniature.
    private func close(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        guard !overlap.isNull else { return false }
        let smaller = min(a.width * a.height, b.width * b.height), larger = max(a.width * a.height, b.width * b.height)
        // Similar in size too: a small window floating over a big one keeps its own tile.
        return smaller > 0 && smaller >= larger * 0.5 && overlap.width * overlap.height >= smaller * 0.8
    }

    /// Saved relative frame → points inside the miniature, with a little inset so windows
    /// at the edges read as separate from the desktop.
    private func rect(for rel: CGRect, in size: CGSize) -> CGRect {
        let inset = max(1.5, min(size.width, size.height) * 0.05)
        let area = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        let x = min(max(rel.minX, 0), 1), y = min(max(rel.minY, 0), 1)
        let w = min(max(rel.width, 0.02), 1 - x), h = min(max(rel.height, 0.02), 1 - y)
        return CGRect(x: area.minX + x * area.width + 0.5, y: area.minY + y * area.height + 0.5,
                      width: max(3, w * area.width - 1), height: max(3, h * area.height - 1))
    }
}

/// App icons by bundle ID, loaded once.
@MainActor
enum AppIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleID: String) -> NSImage {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            // Not installed: a placeholder, not cached, so the real icon shows once it is.
            return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}
