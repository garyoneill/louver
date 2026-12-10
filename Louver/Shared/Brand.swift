import SwiftUI

/// Louver's brand colours, defined once.
enum Brand {
    static let skyTop = Color(red: 0.36, green: 0.78, blue: 1.0)
    static let skyBottom = Color(red: 0.12, green: 0.40, blue: 0.96)
    /// The sky-blue gradient used by the app icon and every miniature desktop.
    static var sky: LinearGradient {
        LinearGradient(colors: [skyTop, skyBottom], startPoint: .top, endPoint: .bottom)
    }

    /// The deeper sky behind Louver's own pictures (the panel's stage): the
    /// same blue, running into indigo at the far corner and lit from the top left.
    static var dusk: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.33, green: 0.66, blue: 1.0), Color(red: 0.11, green: 0.33, blue: 0.90),
                                    Color(red: 0.20, green: 0.16, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.30), .clear], center: .topLeading, startRadius: 0, endRadius: 230)
        }
    }
}
