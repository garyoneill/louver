import AppKit
import Combine

/// Finds other window managers that would fight Louver over the same windows and shortcuts
/// (Rectangle, Magnet, ChainYourMac, …) plus macOS's own edge tiling, and keeps the list
/// current as apps launch and quit.
@MainActor
final class ConflictDetector: ObservableObject {
    struct Conflict: Identifiable, Equatable {
        enum Kind: Equatable { case app(pid_t), systemTiling }
        let id: String
        let name: String
        let kind: Kind
        var icon: NSImage? {
            if case .app(let pid) = kind { return NSRunningApplication(processIdentifier: pid)?.icon }
            return NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: nil)
        }
    }

    @Published private(set) var conflicts: [Conflict] = []

    /// Bundle IDs (or name fragments) of window managers known to overlap with Louver.
    private static let known: [(match: String, name: String)] = [
        ("com.knollsoft.Rectangle", "Rectangle"),
        ("com.knollsoft.Hookshot", "Rectangle Pro"),
        ("com.crowdcafe.windowmagnet", "Magnet"),
        ("com.hegenberg.BetterSnapTool", "BetterSnapTool"),
        ("com.manytricks.Moom", "Moom"),
        ("com.divisiblebyzero.Spectacle", "Spectacle"),
        ("com.mizage.Divvy", "Divvy"),
        ("com.mizage.direct.Divvy", "Divvy"),
        ("com.amethyst.Amethyst", "Amethyst"),
        ("bobko.aerospace", "AeroSpace"),
        ("com.MrKai77.Loop", "Loop"),
        ("co.highlyopinionated.swish", "Swish"),
    ]

    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    func refresh() {
        var found: [Conflict] = []
        var seen = Set<String>()
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            let bundle = app.bundleIdentifier?.lowercased() ?? ""
            let name = app.localizedName?.lowercased() ?? ""
            guard let match = Self.known.first(where: { bundle == $0.match.lowercased() || bundle.contains($0.match.lowercased())
                                                       || name.replacingOccurrences(of: " ", with: "").contains($0.match.lowercased()) }),
                  !seen.contains(match.name) else { continue }
            seen.insert(match.name)
            found.append(Conflict(id: match.name, name: app.localizedName ?? match.name, kind: .app(app.processIdentifier)))
        }
        if SystemTiling.isEnabled {
            found.append(Conflict(id: "system-tiling", name: "macOS window tiling", kind: .systemTiling))
        }
        if found != conflicts { conflicts = found }
    }

    /// Quits a conflicting app, or opens Desktop & Dock settings for macOS tiling.
    func resolve(_ conflict: Conflict) {
        switch conflict.kind {
        case .app(let pid):
            NSRunningApplication(processIdentifier: pid)?.terminate()
        case .systemTiling:
            SystemTiling.openSettings()
        }
        // Re-check shortly after (quitting is asynchronous; the tiling setting may change).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }
    }
}
