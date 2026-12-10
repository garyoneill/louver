import AppKit
import SwiftUI

/// The keyboard with one trigger's shortcuts on it. The held trigger is the one key in
/// colour; every key it turns into a shortcut carries the miniature screen for what it does.
struct KeyboardMapView: View {
    let trigger: TriggerKey
    @ObservedObject var settings: AppSettings
    /// The width of one key, in points.
    var unit: CGFloat = 58
    /// Small sizes (Settings) drop the caption under each miniature.
    var showsCaptions = true

    private var gap: CGFloat { max(3, (unit * 0.1).rounded()) }
    private var radius: CGFloat { (unit * 0.17).rounded() }

    /// One size for the caption on every key, on every trigger's sheet: 15 % of a key, or
    /// smaller if that's what the widest caption of all ("Bottom Right") needs to fit a
    /// single key. No caption is scaled by itself, so none reads smaller than its neighbour.
    private var captionSize: CGFloat { Self.captionSize(unit: unit, gap: gap) }

    private static var captionSizes: [CGFloat: CGFloat] = [:]

    private static func captionSize(unit: CGFloat, gap: CGFloat) -> CGFloat {
        if let known = captionSizes[unit] { return known }
        let room = unit - gap - 4   // a key, less the 2 pt kept clear each side of a caption
        /// The widest caption in ems (its width over the point size it was measured at).
        func widest(at size: CGFloat) -> CGFloat {
            let font = NSFont.systemFont(ofSize: size, weight: .medium)
            let widths = WindowAction.allCases.map { ($0.shortTitle as NSString).size(withAttributes: [.font: font]).width }
            return (widths.max() ?? size) / size
        }
        // The system font spaces its letters wider as it gets smaller (6.6 em at 9 pt against
        // 5.7 em at 100 pt for "Previous App"), so the ems are measured at the size being
        // drawn: start from the nominal size and repeat until the answer settles.
        var size = unit * 0.15
        for _ in 0..<4 { size = min(unit * 0.15, room / widest(at: size)) }
        captionSizes[unit] = size
        return size
    }

    /// Only what works right now: a feature that's switched off shows nothing.
    private func isLive(_ action: WindowAction) -> Bool {
        action.group == .switching ? settings.appSwitchingEnabled : settings.keyboardSnappingEnabled
    }

    var body: some View {
        let layout = KeyboardMap.layout(for: trigger, bindings: settings.bindings, shape: settings.keyboardShape, includes: isLive)
        ZStack(alignment: .topLeading) {
            ForEach(KeyboardMap.keys(settings.keyboardShape)) { key in
                if key.isTall {
                    tallCap(key, action: action(on: key, in: layout.onKeys))
                        .frame(width: key.width * unit - gap, height: unit * 2 - gap)
                        .offset(x: key.x * unit, y: CGFloat(key.row) * unit)
                } else {
                    cap(key, action: action(on: key, in: layout.onKeys))
                        .frame(width: key.width * unit - gap, height: unit - gap)
                        .offset(x: key.x * unit, y: CGFloat(key.row) * unit)
                }
            }
        }
        .frame(width: KeyboardMap.columns * unit - gap, height: CGFloat(KeyboardMap.rows) * unit - gap, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    private func action(on key: KeyboardMap.Key, in onKeys: [UInt16: WindowAction]) -> WindowAction? {
        if case .key(let code) = key.kind { return onKeys[code] }
        return nil
    }

    @ViewBuilder
    private func cap(_ key: KeyboardMap.Key, action: WindowAction?) -> some View {
        switch key.kind {
        case .trigger(let candidate) where candidate == trigger:
            heldCap(candidate)
        case .trigger(let other):
            quietCap(Self.legend(for: other))
        case .modifier(let symbol):
            quietCap(symbol)
        case .key(let code):
            if let action {
                boundCap(action, keyName: KeyNames.name(for: code))
            } else {
                quietCap(KeyNames.name(for: code))
            }
        }
    }

    /// A UK Return: two rows tall and narrower in its lower row. Its legend (or, if a shortcut
    /// sits on it, the shortcut's miniature) goes in the upper part.
    @ViewBuilder
    private func tallCap(_ key: KeyboardMap.Key, action: WindowAction?) -> some View {
        let shape = TallKeyShape(notch: key.notch * unit, upperHeight: unit - gap, radius: radius)
        let bound = action != nil
        ZStack(alignment: .top) {
            shape.fill(bound ? AnyShapeStyle(LinearGradient(colors: [Color.primary.opacity(0.17), Color.primary.opacity(0.11)], startPoint: .top, endPoint: .bottom))
                             : AnyShapeStyle(Color.primary.opacity(0.045)))
            shape.stroke(Color.primary.opacity(bound ? 0.2 : 0.07), lineWidth: 0.5)
            Group {
                if case .key(let code) = key.kind {
                    if let action {
                        boundCap(action, keyName: KeyNames.name(for: code), bare: true)
                    } else {
                        quietCap(KeyNames.name(for: code), bare: true)
                    }
                }
            }
            .frame(height: unit - gap)
        }
    }

    /// A key that does something while the trigger is held.
    /// (`bare`: without its own keycap, when the caller has drawn one of another shape.)
    private func boundCap(_ action: WindowAction, keyName: String, bare: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            if !bare {
                shape.fill(LinearGradient(colors: [Color.primary.opacity(0.17), Color.primary.opacity(0.11)], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5)
            }
            VStack(spacing: showsCaptions ? unit * 0.045 : 0) {
                if showsCaptions {
                    ActionGlyph(action: action, tileFill: Color.primary.opacity(0.1))
                        .frame(width: unit * 0.54, height: unit * 0.35)
                } else if action == .nextDisplay || action == .previousDisplay {
                    // Two displays need their two screens drawn, at any size.
                    ActionGlyph(action: action, tileFill: Color.primary.opacity(0.12))
                        .frame(width: unit * 0.7, height: unit * 0.42)
                } else {
                    // Small: the keycap itself is the screen, so the shape stays readable.
                    ActionGlyph(action: action, showsTile: false, radius: radius)
                        .frame(width: unit * 0.86, height: unit * 0.74)
                }
                if showsCaptions {
                    Text(action.shortTitle)
                        .font(.system(size: captionSize, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 2)
                }
            }
            .padding(.top, showsCaptions ? unit * 0.13 : 0)
            if showsCaptions {
                // The key's own legend, small in the corner, as on a real keycap.
                Text(keyName)
                    .font(.system(size: max(7.5, unit * 0.155), weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, unit * 0.1)
                    .padding(.top, unit * 0.055)
            }
        }
        .shadow(color: .black.opacity(bare ? 0 : 0.22), radius: 0, x: 0, y: 1)
        .help("\(action.title)  ·  \(trigger.symbol) \(keyName)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(keyName): \(action.title)")
    }

    /// A key Louver leaves alone on this trigger.
    private func quietCap(_ legend: String, bare: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            if !bare {
                shape.fill(Color.primary.opacity(0.045))
                shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
            }
            if showsCaptions {
                // Full size: every legend the same size, "Space" included.
                Text(legend)
                    .font(.system(size: unit * 0.21, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.3))
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            } else {
                // The small keyboard in Settings: legends shrink to stay inside their keys.
                Text(legend)
                    .font(.system(size: max(8, unit * (legend.count > 2 ? 0.17 : 0.21)), weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.3))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
            }
        }
        .accessibilityHidden(true)
    }

    /// The trigger being held: the one key in colour.
    private func heldCap(_ trigger: TriggerKey) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            shape.fill(Brand.sky)
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            Text(Self.legend(for: trigger))
                .font(.system(size: max(9, unit * 0.27), weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white)
        }
        .shadow(color: Brand.skyBottom.opacity(0.55), radius: unit * 0.16, x: 0, y: unit * 0.04)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(trigger.spokenName), held")
    }

    private static func legend(for trigger: TriggerKey) -> String {
        switch trigger {
        case .leftCommand, .rightCommand: return "⌘"
        case .leftOption, .rightOption: return "⌥"
        case .capsLock: return "⇪"
        }
    }
}

/// The outline of a UK Return key: a full-width upper part, and a lower part set in from the
/// left by `notch`, joined into one keycap with every corner rounded.
private struct TallKeyShape: Shape {
    let notch: CGFloat
    let upperHeight: CGFloat
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        // Clockwise from the top left; the fifth and sixth points make the step.
        let points = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                      CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX + notch, y: rect.maxY),
                      CGPoint(x: rect.minX + notch, y: rect.minY + upperHeight), CGPoint(x: rect.minX, y: rect.minY + upperHeight)]
        var path = Path()
        let count = points.count
        // Start halfway along the top edge, so every corner can be rounded the same way.
        path.move(to: CGPoint(x: (points[0].x + points[1].x) / 2, y: points[0].y))
        for i in 1...count {
            let corner = points[i % count], next = points[(i + 1) % count]
            // The step's own corners are shallow (the notch is narrow), so they take a smaller radius.
            let room = min(hypot(next.x - corner.x, next.y - corner.y), hypot(corner.x - points[(i - 1) % count].x, corner.y - points[(i - 1) % count].y)) / 2
            path.addArc(tangent1End: corner, tangent2End: next, radius: min(radius, room))
        }
        path.closeSubpath()
        return path
    }
}
