import SwiftUI

/// Dockline drawn in the three colours: the pointer rests on a Dock icon, the app's windows rise from it,
/// and one of them is chosen.
struct DockScene: View {
    /// How large the cards are drawn, as a share of the largest size.
    var cardShare: CGFloat = 0.8

    var body: some View {
        LoopScene(duration: 7, still: 2.4) { [cardShare] context, size, clock in
            Self.draw(&context, size, clock, cardShare)
        }
    }

    private static func draw(_ context: inout GraphicsContext, _ size: CGSize, _ clock: SceneClock, _ share: CGFloat) {
        // The Dock.
        let tile: CGFloat = 24, gap: CGFloat = 9, count = 7
        let width = CGFloat(count) * tile + CGFloat(count + 1) * gap
        let dock = CGRect(x: (size.width - width) / 2, y: size.height - tile - 2 * gap - 8, width: width, height: tile + 2 * gap)
        context.fill(dock, radius: 14, clock.tone(0.08))
        context.line(dock, radius: 14, clock.tone(0.16))

        func icon(_ index: Int) -> CGRect {
            CGRect(x: dock.minX + gap + CGFloat(index) * (tile + gap), y: dock.minY + gap, width: tile, height: tile)
        }
        // The pointer comes in, rests on one icon, then on another, then picks a card.
        let first = 2, second = 5
        let onFirst = clock.ramp(0.3, 1.1), onSecond = clock.ramp(3.0, 3.6), onCard = clock.ramp(4.7, 5.3), away = clock.ramp(6.2, 6.8)
        for index in 0..<count {
            var rect = icon(index)
            let lift = (index == first ? onFirst * (1 - onSecond) : 0) + (index == second ? onSecond * (1 - away) : 0)
            rect = rect.insetBy(dx: -2 * lift, dy: -2 * lift).offsetBy(dx: 0, dy: -2 * lift)
            let lit = lift > 0.5
            context.fill(rect, radius: 7, lit ? Look.accent : clock.tone(0.34))
            context.fill(Path(ellipseIn: CGRect(x: icon(index).midX - 1.2, y: dock.maxY - 5, width: 2.4, height: 2.4)), with: .color(clock.tone(index % 3 == 1 ? 0 : 0.5)))
        }

        // The panel: two windows for the first app, three for the second.
        let height = 62 * (0.72 + 0.28 * share)
        func panel(at index: Int, windows: Int, rise: CGFloat, chosen: CGFloat) {
            guard rise > 0.01 else { return }
            let cardWidth = height * 1.32, pad: CGFloat = 8
            let w = CGFloat(windows) * cardWidth + CGFloat(windows + 1) * pad, h = height + 2 * pad
            let center = min(max(icon(index).midX, w / 2 + 12), size.width - w / 2 - 12)
            var layer = context
            layer.opacity = Double(min(rise, 1))
            let scale = 0.9 + 0.1 * rise
            layer.translateBy(x: icon(index).midX, y: dock.minY - 8)
            layer.scaleBy(x: scale, y: scale)
            layer.translateBy(x: -icon(index).midX, y: -(dock.minY - 8))
            let rect = CGRect(x: center - w / 2, y: dock.minY - 8 - h, width: w, height: h)
            layer.fill(rect, radius: 13, clock.ground)
            layer.fill(rect, radius: 13, clock.tone(0.08))
            layer.line(rect, radius: 13, clock.tone(0.22))
            for card in 0..<windows {
                let frame = CGRect(x: rect.minX + pad + CGFloat(card) * (cardWidth + pad), y: rect.minY + pad, width: cardWidth, height: height)
                layer.miniWindow(frame, clock: clock, accent: chosen > 0.5 && card == 1)
            }
        }
        let firstRise = clock.spring(1.2) * (1 - clock.ramp(3.2, 3.4)), secondRise = clock.spring(3.7) * (1 - clock.ramp(5.8, 6.0))
        panel(at: first, windows: 2, rise: firstRise, chosen: 0)
        panel(at: second, windows: 3, rise: secondRise, chosen: onCard)

        let start = CGPoint(x: size.width * 0.16, y: size.height * 0.42)
        let a = CGPoint(x: icon(first).midX - 1, y: icon(first).midY - 1), b = CGPoint(x: icon(second).midX - 1, y: icon(second).midY - 1)
        let card = CGPoint(x: min(icon(second).midX - 18, size.width * 0.62), y: dock.minY - 8 - height * 0.55)
        var at = start
        at = mix(at, a, onFirst); at = mix(at, b, onSecond); at = mix(at, card, onCard); at = mix(at, start, away)
        context.pointer(at: at, clock: clock)
    }

    private static func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}
