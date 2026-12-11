import AppKit

/// The app's main menu.
///
/// Louver's menu bar: drawn when Louver is in front with its Dock icon on, and in any case the
/// home of the standard shortcuts, which work while one of Louver's windows is in front.
/// Without an Edit menu, ⌘V does nothing in text fields, ⌘W doesn't close Settings
/// and ⌘Q doesn't quit. (Everything here that needs to be seen is also in the menu bar icon's
/// right-click menu.)
@MainActor
final class MainMenu: NSObject, NSMenuItemValidation {
    var openSettings: (() -> Void)?
    var showWelcome: (() -> Void)?

    func install() {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(editMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        let help = helpMenu()
        main.addItem(submenu(help))
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    private func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private func item(_ title: String, _ action: Selector?, _ key: String = "", modifiers: NSEvent.ModifierFlags = .command,
                      target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }

    private func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Louver")
        menu.addItem(item("About Louver", #selector(showAbout), target: self))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(settingsClicked), ",", target: self))
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = item("Services", nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        menu.addItem(servicesItem)
        menu.addItem(.separator())
        menu.addItem(item("Hide Louver", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", modifiers: [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit Louver", #selector(quitClicked), "q", target: self))
        return menu
    }

    /// Standard editing commands, sent to whatever text field has focus.
    private func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Delete", #selector(NSText.delete(_:))))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    private func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        menu.addItem(item("Minimise", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    private func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(item("Welcome Tour…", #selector(welcomeClicked), target: self))
        menu.addItem(item("Louver Website", #selector(websiteClicked), target: self))
        menu.addItem(item("Star Louver on GitHub", #selector(sourceClicked), target: self))
        menu.addItem(item("Contact \(AppInfo.author) on X", #selector(contactClicked), target: self))
        return menu
    }

    @objc private func quitClicked() { NSApp.terminate(nil) }

    /// ⌘Q quits from Settings, the welcome tour or About, as in any app. Not from the menu bar
    /// panel: with that open, ⌘Q is far more likely meant for the app behind it, and quitting a
    /// window manager by accident just looks like it stopped working.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(quitClicked) else { return true }
        return !(NSApp.keyWindow is MenuBarPanel)
    }

    @objc private func settingsClicked() { openSettings?() }
    @objc private func welcomeClicked() { showWelcome?() }

    @objc private func showAbout() { AppInfo.showAbout() }
    @objc private func contactClicked() { AppInfo.openProfile() }
    @objc private func websiteClicked() { AppInfo.openWebsite() }
    @objc private func sourceClicked() { AppInfo.openSource() }
}
