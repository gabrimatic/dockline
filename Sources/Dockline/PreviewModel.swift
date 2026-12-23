import AppKit
import Observation

/// One window as a card shows it.
struct PreviewCard: Identifiable {
    let info: WindowInfo
    let handle: WindowHandle?
    var image: NSImage?
    var id: CGWindowID { info.id }
}

/// What a panel shows. The controller owns it; SwiftUI only reads it.
@MainActor @Observable
final class PreviewModel {
    enum Mode { case dock, switcher }
    /// Where the panel grows from.
    enum Edge { case bottom, left, right, center }

    var mode = Mode.dock
    var edge = Edge.bottom
    var appName = ""
    var appIcon: NSImage?
    /// Changes when the panel moves to another app, which cross-fades its content.
    var subject: pid_t = 0
    var rows: [[PreviewCard]] = []
    var selected: CGWindowID?
    var appeared = false
    var hovered: CGWindowID?
    var cardHeight: CGFloat = 190
    var reduceMotion = false
    var reduceTransparency = false
    var increaseContrast = false
    @ObservationIgnored var icons: [pid_t: NSImage] = [:]
    @ObservationIgnored var names: [pid_t: String] = [:]

    var cards: [PreviewCard] { rows.flatMap { $0 } }

    static let spacing: CGFloat = 12
    static let titleHeight: CGFloat = 22
    static let smallestCard: CGFloat = 72

    func readDisplayOptions() {
        let ws = NSWorkspace.shared
        reduceMotion = ws.accessibilityDisplayShouldReduceMotion
        reduceTransparency = ws.accessibilityDisplayShouldReduceTransparency
        increaseContrast = ws.accessibilityDisplayShouldIncreaseContrast
    }

    /// A card's width follows its window's shape, within reason.
    func width(of card: PreviewCard) -> CGFloat {
        let aspect = card.info.size.width / max(card.info.size.height, 1)
        return (cardHeight * min(max(aspect, 0.72), 1.9)).rounded()
    }

    /// Wraps cards into rows that fit `limit`, starting at `height` and shrinking until all of them do.
    func arrange(_ cards: [PreviewCard], height: CGFloat, limit: CGSize) {
        var size = height
        while true {
            cardHeight = size.rounded()
            let result = wrap(cards, width: limit.width)
            let tall = CGFloat(result.count) * (cardHeight + Self.titleHeight + Self.spacing)
            if tall <= limit.height || size <= Self.smallestCard {
                rows = result
                return
            }
            size = max(size * 0.9, Self.smallestCard)
        }
    }

    private func wrap(_ cards: [PreviewCard], width limit: CGFloat) -> [[PreviewCard]] {
        var result: [[PreviewCard]] = [[]], used: CGFloat = 0
        for card in cards {
            let width = self.width(of: card) + Self.spacing
            if used + width > limit, !(result.last?.isEmpty ?? true) {
                result.append([])
                used = 0
            }
            result[result.count - 1].append(card)
            used += width
        }
        return result.filter { !$0.isEmpty }
    }

    func update(_ id: CGWindowID, image: NSImage) {
        for row in rows.indices {
            if let index = rows[row].firstIndex(where: { $0.id == id }) { rows[row][index].image = image }
        }
    }

    // MARK: Moving the selection

    func moveSelection(by step: Int) {
        let cards = self.cards
        guard !cards.isEmpty else { return }
        let index = cards.firstIndex { $0.id == selected } ?? 0
        selected = cards[(index + step + cards.count) % cards.count].id
    }

    /// Up or down a row, to the card nearest above or below.
    func moveSelection(rows step: Int) {
        guard rows.count > 1, let row = rows.firstIndex(where: { $0.contains { $0.id == selected } }) else { return moveSelection(by: step) }
        let target = rows[(row + step + rows.count) % rows.count]
        let here = middle(of: selected, in: rows[row])
        selected = target.min { abs(middle(of: $0.id, in: target) - here) < abs(middle(of: $1.id, in: target) - here) }?.id
    }

    /// A card's middle, measured from its row's middle, since rows are centred.
    private func middle(of id: CGWindowID?, in row: [PreviewCard]) -> CGFloat {
        var x: CGFloat = 0, found: CGFloat = 0
        for card in row {
            let width = self.width(of: card)
            if card.id == id { found = x + width / 2 }
            x += width + Self.spacing
        }
        return found - (x - Self.spacing) / 2
    }
}
