import AppKit

/// Dockline's mark: two windows over the Dock, with the app they belong to in accent.
enum BrandMark {
    static let share: CGFloat = 0.7

    static let layers: [MarkLayer] = {
        func window(_ x: CGFloat) -> CGPath {
            Mark.rounded(x, 1.4, 10.6, 11.2, 2.4)
                .cutting(Mark.rounded(x, 5, 10.6, 0.95, 0), Mark.circle(x + 2.5, 3.25, 0.8), Mark.circle(x + 4.9, 3.25, 0.8))
        }
        let dock = Mark.rounded(0.6, 15, 22.8, 7.8, 2.9)
            .cutting(Mark.rounded(3, 16.9, 4, 4, 1.1), Mark.rounded(9, 16, 6, 5.8, 1.6), Mark.rounded(17, 16.9, 4, 4, 1.1))
        return [MarkLayer(name: "app", path: Mark.rounded(9.7, 16.6, 4.6, 4.6, 1.25), tone: .accent),
                MarkLayer(name: "windows", path: Mark.joined([window(0.6), window(12.8)])),
                MarkLayer(name: "dock", path: dock)]
    }()

    /// The same drawing for 18 points, with the detail that size can carry.
    static let menuLayers: [MarkLayer] = {
        func window(_ x: CGFloat) -> CGPath { Mark.rounded(x, 1.6, 10.6, 10.6, 2.2).cutting(Mark.rounded(x, 4.9, 10.6, 1.4, 0)) }
        let dock = Mark.rounded(0.4, 14.4, 23.2, 8.2, 2.8).cutting(Mark.rounded(8.2, 15.7, 7.6, 5.6, 1.5))
        return [MarkLayer(name: "app", path: Mark.rounded(9.6, 16.2, 4.8, 4.6, 1.2), tone: .accent),
                MarkLayer(name: "windows", path: Mark.joined([window(0.4), window(13)])),
                MarkLayer(name: "dock", path: dock)]
    }()

    static func menuBarImage(description: String) -> NSImage { Mark.menuBarImage(menuLayers, description: description) }
}
