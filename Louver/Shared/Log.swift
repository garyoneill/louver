import os

/// Unified logging. Read with:
///     /usr/bin/log stream --predicate   (zsh has its own `log` builtin)
///     'subsystem == "app.louver.Louver"' --level info
/// Nothing typed is ever logged — only which Louver action ran and why one couldn't.
enum Log {
    static let app = Logger(subsystem: "app.louver.Louver", category: "app")
    static let keys = Logger(subsystem: "app.louver.Louver", category: "shortcuts")
    static let windows = Logger(subsystem: "app.louver.Louver", category: "windows")
}
