import AppKit
import ApplicationServices

/// One entry in the switcher.
struct SwitcherItem {
    let app: NSRunningApplication
    /// Normal windows on screen in the current Space.
    let windowCount: Int
    /// Hidden, or only minimized / off-Space windows: drawn faded.
    var isDimmed: Bool { app.isHidden || windowCount == 0 }
}

/// One window in the row under the selected app.
struct SwitcherWindow {
    let element: AXUIElement
    var title: String
    var isMinimized: Bool
}

/// Everything the HUD draws.
struct SwitcherHUDContent {
    /// The apps in the strip (already narrowed by the search).
    var items: [SwitcherItem]
    var selected: Int
    /// The selected app's windows, or nil while the row is closed.
    var windows: [SwitcherWindow]? = nil
    var selectedWindow = 0
    /// What has been typed so far.
    var query = ""
    /// Apps in the whole session. Icons are sized for this many, so they keep their size
    /// while a search narrows the strip.
    var sessionCount: Int
}
