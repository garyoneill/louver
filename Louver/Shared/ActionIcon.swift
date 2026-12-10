import SwiftUI

/// The small picture beside an action in a list: Louver's own glyph for the action.
struct ActionIcon: View {
    let action: WindowAction

    var body: some View {
        ActionGlyph(action: action)
            .frame(width: 30, height: 20)
            .accessibilityHidden(true)
    }
}
