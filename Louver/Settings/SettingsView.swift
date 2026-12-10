import SwiftUI
import AppKit

/// The panes of the Settings window, in sidebar order.
extension Notification.Name {
    /// Switches the open Settings window to a page (object: SettingsTab.rawValue).
    static let louverShowSettingsTab = Notification.Name("LouverShowSettingsTab")
    /// Posted when the Settings window closes (it's hidden, so views don't get onDisappear).
    static let louverSettingsDidClose = Notification.Name("LouverSettingsDidClose")
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, shortcuts, snapping, switcher, apps, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .shortcuts: return "Shortcuts"
        case .snapping: return "Snapping"
        case .switcher: return "App Switcher"
        case .apps: return "Ignored Apps"
        case .about: return "About"
        }
    }

    /// The icons follow System Settings: a filled white symbol on a tile in a colour of its
    /// own, so a page is found by its colour as much as its shape. General is the grey gear
    /// it is everywhere on the Mac; the rest take the system's own colours.
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .shortcuts: return "keyboard.fill"
        case .snapping: return "rectangle.split.2x1.fill"
        case .switcher: return "square.stack.3d.up.fill"
        case .apps: return "hand.raised.fill"
        case .about: return "info.circle.fill"   // not drawn: About wears Louver's own icon
        }
    }

    var tint: Color {
        switch self {
        case .general: return Color(nsColor: .systemGray)
        case .shortcuts: return Color(white: 0.36)          // graphite: a keyboard, and not General's grey
        case .snapping: return Color(nsColor: .systemBlue)
        case .switcher: return Color(nsColor: .systemIndigo)
        case .apps: return Color(nsColor: .systemRed)
        case .about: return Color(nsColor: .systemGray)
        }
    }

    @ViewBuilder
    func icon(size: CGFloat) -> some View {
        if self == .about {
            // About is about the app, so it wears the app's icon.
            Image(nsImage: LouverLogo.tile(size))
                .resizable()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            SettingsIcon(symbol: symbol, tint: tint, size: size)
        }
    }
}

/// Root of the Settings window: a System Settings-style sidebar and detail pane.
struct SettingsView: View {
    @ObservedObject var permissions: PermissionsManager
    @State private var selection: SettingsTab?
    /// 580 in the real window. The debug renders ask for a taller one to show a whole page.
    private let height: CGFloat

    init(permissions: PermissionsManager, initialTab: SettingsTab = .general, height: CGFloat = 580) {
        self.permissions = permissions
        self.height = height
        _selection = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    row(.general)
                }
                Section {
                    row(.shortcuts)
                    row(.snapping)
                    row(.switcher)
                    row(.apps)
                }
                Section {
                    row(.about)
                }
            }
            .listStyle(.sidebar)
            // The first row's top meets the first card's top on the right.
            .modifier(SidebarTopInset(points: 10))
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 240)
        } detail: {
            detail(for: selection ?? .general)
                .navigationTitle((selection ?? .general).title)
        }
        .modifier(HideSidebarToggle())
        .onReceive(NotificationCenter.default.publisher(for: .louverShowSettingsTab)) { note in
            if let raw = note.object as? String, let tab = SettingsTab(rawValue: raw) { selection = tab }
        }
        .frame(width: 760, height: height)
    }

    private func row(_ tab: SettingsTab) -> some View {
        Label {
            Text(tab.title)
        } icon: {
            tab.icon(size: 20)
        }
        .tag(tab)
    }

    @ViewBuilder
    private func detail(for tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralPane(permissions: permissions)
        case .shortcuts: ShortcutsPane()
        case .snapping: SnappingPane()
        case .switcher: SwitcherPane()
        case .apps: AppsPane()
        case .about: AboutPane()
        }
    }
}

/// Moves the sidebar's rows down without moving its background.
private struct SidebarTopInset: ViewModifier {
    let points: CGFloat
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.padding(.top, points)
        } else {
            content.padding(.top, points)
        }
    }
}

private struct HideSidebarToggle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.toolbar(removing: .sidebarToggle)
        } else {
            content
        }
    }
}

// MARK: - Shared building blocks

/// A white symbol on a rounded, coloured tile: the shape and lighting of System Settings'
/// icons (a shade lighter at the top, a hairline of light around the edge).
struct SettingsIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        // Fitted into the middle 58 % of the tile, whatever the symbol's own shape: a wide
        // keyboard and a round gear both keep the same margin from the tile's edge, as the
        // icons in System Settings do.
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.medium)
            .foregroundStyle(Color.white)
            .frame(width: size * 0.58, height: size * 0.58)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                    .fill(tint)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                    )
            )
            .accessibilityHidden(true)
    }
}

/// The first card on every page: the page's icon, its name and one line on what it's for,
/// left-aligned so the icon sits on the same edge as every row of text below it.
struct PaneHeader: View {
    let tab: SettingsTab
    let subtitle: String

    var body: some View {
        Section {
            PaneHeaderContent(subtitle: subtitle) { tab.icon(size: PaneHeaderMetrics.iconSize) } title: {
                Text(tab.title)
            }
        }
    }
}

/// The layout every page header shares (also used by General's status card),
/// so they're the same height, the same icon size and the same type everywhere.
enum PaneHeaderMetrics {
    static let iconSize: CGFloat = 44
}

struct PaneHeaderContent<Icon: View, Title: View, Accessory: View>: View {
    let subtitle: String
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var title: () -> Title
    @ViewBuilder var accessory: () -> Accessory

    init(subtitle: String, @ViewBuilder icon: @escaping () -> Icon, @ViewBuilder title: @escaping () -> Title,
         @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }) {
        self.subtitle = subtitle
        self.icon = icon
        self.title = title
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            icon()
                .frame(width: PaneHeaderMetrics.iconSize, height: PaneHeaderMetrics.iconSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                title()
                    .font(.title3.weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A small keyboard key, as used in System Settings › Keyboard Shortcuts.
struct KeyCap: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 19)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(Color(nsColor: .controlColor))
                    .shadow(color: .black.opacity(0.18), radius: 0, x: 0, y: 0.75)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
            )
    }
}

/// A row with a title, a line of explanation and a control on the right, such as Restore
/// Defaults or Deactivate. The control sits in the middle of the row's height, however many
/// lines the explanation runs to (a labelled row on its own pins it to the top line, which
/// leaves a button hanging above the text beside it).
struct PaneControlRow<Control: View>: View {
    let label: String
    let detail: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // The system's own label styling (title, then a smaller grey line), so the text
            // matches every switch row above it.
            LabeledContent {
                EmptyView()
            } label: {
                Text(label)
                Text(detail)
            }
            control()
        }
    }
}

/// The words on a button at the end of a Settings row. Every such button is the same width,
/// so a column of them (Show, Copy, Check Now, Deactivate) has one left edge and one right
/// edge instead of four widths.
struct RowButtonLabel: View {
    /// Wide enough for the longest of them ("Deactivating"). One exact width, not a minimum,
    /// so two buttons side by side can't come out a few points narrower than one on its own.
    static let width: CGFloat = 84
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).lineLimit(1).minimumScaleFactor(0.9).frame(width: Self.width)
    }
}

/// The same row with a plain button: the same shape as every other row, so the button lines
/// up with the switches above.
struct PaneFooterButton: View {
    let label: String
    let detail: String
    let title: String
    let action: () -> Void

    var body: some View {
        Section {
            PaneControlRow(label: label, detail: detail) {
                Button(action: action) { RowButtonLabel(title) }
            }
        }
    }
}
