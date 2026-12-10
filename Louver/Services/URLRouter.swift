import Foundation

/// Handles louver:// links, so Raycast script commands, Shortcuts, Alfred, Keyboard Maestro
/// or a terminal (`open -g louver://snap/left-half`) can drive Louver.
///
///     louver://snap/<action>        left-half, right-half, top-half, bottom-half,
///                                   top-left, top-right, bottom-left, bottom-right,
///                                   left-third, center-third, right-third,
///                                   left-two-thirds, right-two-thirds,
///                                   larger, smaller, fill, center, restore
///     louver://display/next         move the front window to the next display
///     louver://display/previous
///     louver://pause · louver://resume · louver://toggle
///     louver://settings
enum URLRoute: Equatable {
    case perform(WindowAction)
    case pause, resume, toggle, settings

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "louver" else { return nil }
        let host = (url.host ?? "").lowercased()
        let path = url.pathComponents.filter { $0 != "/" }.map { $0.lowercased() }
        switch (host, path.first) {
        case ("snap", let name?):
            guard let action = WindowAction(urlName: name), action.group == .snapping else { return nil }
            self = .perform(action)
        case ("display", "next"): self = .perform(.nextDisplay)
        case ("display", "previous"): self = .perform(.previousDisplay)
        case ("pause", _): self = .pause
        case ("resume", _): self = .resume
        case ("toggle", _): self = .toggle
        case ("settings", _): self = .settings
        default:
            // Shorthand: louver://left-half
            guard let action = WindowAction(urlName: host), action.group == .snapping else { return nil }
            self = .perform(action)
        }
    }
}
