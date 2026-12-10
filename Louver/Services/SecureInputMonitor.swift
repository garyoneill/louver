import AppKit
import Carbon.HIToolbox

/// Watches macOS "Secure Input". While a password field (or an app such as a password
/// manager or terminal with Secure Keyboard Entry) has it on, macOS hides every keystroke
/// from utilities like Louver, so shortcuts can't work. Louver says so, and names the app.
@MainActor
final class SecureInputMonitor: ObservableObject {
    /// Name of the app holding Secure Input, "" if unknown, nil when it's off.
    @Published private(set) var holder: String?
    private var timer: Timer?

    var isActive: Bool { holder != nil }

    func start() {
        guard timer == nil else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        holder = nil
    }

    private func check() {
        let newHolder: String? = IsSecureEventInputEnabled() ? Self.holderName() : nil
        guard newHolder != holder else { return }
        holder = newHolder
        if let newHolder {
            Log.keys.notice("Secure Input is on (held by \(newHolder.isEmpty ? "unknown app" : newHolder, privacy: .public)); shortcuts can't be seen")
        } else {
            Log.keys.notice("Secure Input is off; shortcuts work again")
        }
    }

    private static func holderName() -> String {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let pid = session["kCGSSessionSecureInputPID"] as? pid_t,
              let app = NSRunningApplication(processIdentifier: pid) else { return "" }
        return app.localizedName ?? ""
    }
}
