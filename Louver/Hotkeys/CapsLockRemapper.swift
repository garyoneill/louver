import AppKit

/// Remaps Caps Lock → F18 with `hidutil` so Caps Lock can be held like a modifier.
///
/// hidutil mappings live in the HID system (not in our process) and survive until reboot,
/// so we save whatever mapping existed before and restore it on quit. A flag in
/// UserDefaults lets us undo the remap on next launch if we ever crash while it's active.
@MainActor
final class CapsLockRemapper {
    // HID usage IDs (page 0x07 = keyboard), as hidutil expects: 0x7_0000_0000 | usage.
    private static let capsLockUsage: Int64 = 0x7_0000_0039
    private static let f18Usage: Int64 = 0x7_0000_006D
    private static let srcKey = "HIDKeyboardModifierMappingSrc"
    private static let dstKey = "HIDKeyboardModifierMappingDst"

    private let defaults = UserDefaults.standard
    private let activeKey = "capsLockRemap.active"
    private let originalKey = "capsLockRemap.originalMapping"

    private(set) var isActive: Bool {
        get { defaults.bool(forKey: activeKey) }
        set { defaults.set(newValue, forKey: activeKey) }
    }

    /// Call at launch: undoes a remap left behind by a crash.
    func recoverIfNeeded() {
        if isActive { disable() }
    }

    /// Whether the remap is wanted right now (it may be waiting for Caps Lock to be turned off).
    private var wanted = false
    private var warnedAboutLock = false

    func setEnabled(_ enabled: Bool) {
        wanted = enabled
        if !enabled { warnedAboutLock = false }
        enabled ? enable() : disable()
    }

    /// Whether Caps Lock is switched on (its light is lit).
    private var capsLockIsOn: Bool { CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift) }

    func enable() {
        guard !isActive else { return }
        // Once remapped, the key can't switch Caps Lock off any more. Taking it over while
        // it's on would leave the Mac typing in capitals with no way out, so wait.
        if capsLockIsOn {
            if !warnedAboutLock {
                warnedAboutLock = true
                Toast.show("Turn Caps Lock off, and Louver will start using the key", symbol: "capslock")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.wanted, !self.isActive else { return }
                self.enable()
            }
            return
        }
        warnedAboutLock = false
        let original = currentMappings()
        if let data = try? JSONSerialization.data(withJSONObject: original) {
            defaults.set(data, forKey: originalKey)
        }
        // Keep any of the user's own mappings, replacing only Caps Lock's.
        var mappings = original.filter { ($0[Self.srcKey]) != Self.capsLockUsage }
        mappings.append([Self.srcKey: Self.capsLockUsage, Self.dstKey: Self.f18Usage])
        if setMappings(mappings) { isActive = true }
    }

    /// Re-applies the mapping (e.g. after wake), keeping the saved original.
    func reapply() {
        guard isActive else { enable(); return }
        var current = currentMappings().filter { ($0[Self.srcKey]) != Self.capsLockUsage }
        current.append([Self.srcKey: Self.capsLockUsage, Self.dstKey: Self.f18Usage])
        setMappings(current)
    }

    func disable() {
        guard isActive else { return }
        var original: [[String: Int64]] = []
        if let data = defaults.data(forKey: originalKey),
           let saved = try? JSONSerialization.jsonObject(with: data) as? [[String: NSNumber]] {
            original = saved.map { $0.mapValues { $0.int64Value } }
        }
        // Start from what's mapped now, so a mapping the user added while Louver was running
        // is kept; take out our Caps → F18; put back whatever Caps Lock was mapped to before.
        var restored = currentMappings().filter { $0[Self.srcKey] != Self.capsLockUsage }
        restored += original.filter { $0[Self.srcKey] == Self.capsLockUsage && $0[Self.dstKey] != Self.f18Usage }
        // If hidutil failed, the key is still remapped: keep the flag, so the next launch
        // (or the next call) tries again instead of forgetting about it.
        guard setMappings(restored) else {
            Log.app.error("Couldn't restore Caps Lock; will try again")
            return
        }
        isActive = false
        defaults.removeObject(forKey: originalKey)
    }

    // MARK: hidutil

    @discardableResult
    private func setMappings(_ mappings: [[String: Int64]]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: ["UserKeyMapping": mappings]),
              let json = String(data: data, encoding: .utf8) else { return false }
        return run(["property", "--set", json]) != nil
    }

    /// Reads the existing UserKeyMapping. hidutil prints one row per HID service, with the
    /// value as an old-style (OpenStep) plist, e.g.
    ///     ( { HIDKeyboardModifierMappingDst = 30064771181; HIDKeyboardModifierMappingSrc = 30064771129; } )
    /// or "(null)". We take the first non-null array.
    private func currentMappings() -> [[String: Int64]] {
        guard let output = run(["property", "--get", "UserKeyMapping"]) else { return [] }
        var searchStart = output.startIndex
        var plistText: String?
        while plistText == nil, let start = output[searchStart...].firstIndex(of: "(") {
            var depth = 0
            var end: String.Index?
            for i in output[start...].indices {
                if output[i] == "(" { depth += 1 }
                if output[i] == ")" { depth -= 1; if depth == 0 { end = i; break } }
            }
            guard let end else { break }
            let candidate = String(output[start...end])
            if candidate != "(null)" { plistText = candidate }
            searchStart = output.index(after: end)
        }
        guard let data = plistText?.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return [] }
        return plist.compactMap { entry in
            var result: [String: Int64] = [:]
            for (k, v) in entry {
                if let n = v as? NSNumber { result[k] = n.int64Value }
                else if let s = v as? String, let n = Int64(s) { result[k] = n }
            }
            return result.isEmpty ? nil : result
        }
    }

    private func run(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
