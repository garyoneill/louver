import Foundation

/// "Always open here": where an app's windows are placed when they open.
struct AppRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var bundleID: String
    var action: WindowAction
    /// Display identifier (see ScreenGeometry.id(of:)) to place it on, or nil for whichever
    /// display the window opens on.
    var display: String?
}

/// Decodes a saved list one entry at a time: an entry this version can't read is skipped and
/// the rest are kept. Decoding the list whole would lose every saved layout or rule over a
/// single bad one, and the next save would then overwrite them for good.
enum SavedList {
    private struct Entry<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// Nil only when the data isn't a list at all.
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> [T]? {
        (try? JSONDecoder().decode([Entry<T>].self, from: data))?.compactMap(\.value)
    }
}
