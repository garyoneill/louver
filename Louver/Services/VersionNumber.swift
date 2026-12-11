import Foundation

/// Comparing version numbers such as "1.0", "1.0.2" and "1.10".
enum VersionNumber {
    /// The numeric parts of a version: "1.10.2" is [1, 10, 2]. Anything that isn't a number
    /// (a "v" in front, a "-beta" suffix) is ignored.
    static func parts(_ version: String) -> [Int] {
        version.split(separator: ".").map { part in
            Int(part.drop { !$0.isNumber }.prefix { $0.isNumber }) ?? 0
        }
    }

    /// A release tag as people read it: "v1.1" is shown as "1.1".
    static func display(_ version: String) -> String {
        version.lowercased().hasPrefix("v") ? String(version.dropFirst()) : version
    }

    /// Whether `candidate` is a later version than `current`. Compared number by number, so
    /// 1.10 is newer than 1.9, and 1.0 is the same as 1.0.0.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
