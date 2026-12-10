import CoreGraphics
import Foundation

/// Where the cards go in a panel of a given size (top-left origin, y down). Shared by the
/// picture and by the views that take the clicks, so the two can't drift apart.
struct SnapAssistLayout {
    static let cardSize = CGSize(width: 156, height: 136)
    static let spacing: CGFloat = 10
    /// Room kept clear above and below the cards for the title and the key hint.
    static let chrome: CGFloat = 150
    /// Never more than the digits can reach.
    static let limit = 9

    let cards: [CGRect]
    /// The vertical centre of the title line and of the hint line.
    let titleY: CGFloat
    let hintY: CGFloat

    init(count: Int, in size: CGSize) {
        let width = min(Self.cardSize.width, size.width - 40)
        let height = Self.cardSize.height
        let columnsThatFit = max(1, Int((size.width - 40 + Self.spacing) / (width + Self.spacing)))
        let rowsThatFit = max(1, Int((size.height - Self.chrome + Self.spacing) / (height + Self.spacing)))
        let shown = max(0, min(count, columnsThatFit * rowsThatFit, Self.limit))
        guard shown > 0, width >= 120 else {
            cards = []; titleY = 0; hintY = 0
            return
        }
        // Even rows: five windows in a space three wide sit 3 + 2, not 3 + 1 + 1.
        let rows = Int((Double(shown) / Double(columnsThatFit)).rounded(.up))
        let columns = Int((Double(shown) / Double(rows)).rounded(.up))
        let blockHeight = CGFloat(rows) * height + CGFloat(rows - 1) * Self.spacing
        let top = ((size.height - blockHeight) / 2).rounded() + 6
        cards = (0..<shown).map { index in
            let row = index / columns, column = index % columns
            let inRow = row == rows - 1 ? shown - row * columns : columns   // a short last row is centred
            let rowWidth = CGFloat(inRow) * width + CGFloat(inRow - 1) * Self.spacing
            return CGRect(x: ((size.width - rowWidth) / 2).rounded() + CGFloat(column) * (width + Self.spacing),
                          y: top + CGFloat(row) * (height + Self.spacing), width: width, height: height)
        }
        titleY = top - 34
        hintY = top + blockHeight + 32
    }

    /// The card an arrow key moves the highlight to. The first press, with nothing
    /// highlighted yet, lands on the first card (the most recently used window). Left and
    /// right follow the numbers and stop at the ends. Up and down go to the card nearest
    /// above or below, and stay put when there is no row that way.
    func index(from current: Int?, dx: Int, dy: Int) -> Int? {
        guard !cards.isEmpty else { return nil }
        guard let current, cards.indices.contains(current) else { return 0 }
        if dx != 0 { return min(max(current + dx, 0), cards.count - 1) }
        let here = cards[current]
        let rows = Array(Set(cards.map(\.minY))).sorted()
        guard let row = rows.firstIndex(of: here.minY), rows.indices.contains(row + dy) else { return current }
        let target = rows[row + dy]
        return cards.indices.filter { cards[$0].minY == target }
            .min { abs(cards[$0].midX - here.midX) < abs(cards[$1].midX - here.midX) } ?? current
    }
}
