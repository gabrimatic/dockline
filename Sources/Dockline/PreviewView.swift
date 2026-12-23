import SwiftUI

/// Everything a card can ask for.
struct PreviewHandlers {
    var focus: @MainActor (PreviewCard) -> Void = { _ in }
    var close: @MainActor (PreviewCard) -> Void = { _ in }
    var minimize: @MainActor (PreviewCard) -> Void = { _ in }
    var fullScreen: @MainActor (PreviewCard) -> Void = { _ in }
    var hideApp: @MainActor () -> Void = {}
    var quitApp: @MainActor () -> Void = {}
    var openApp: @MainActor () -> Void = {}
}

/// Glass that falls back to a solid surface when Reduce Transparency is on.
private struct Surface<S: InsettableShape>: ViewModifier {
    let shape: S
    let model: PreviewModel

    func body(content: Content) -> some View {
        if model.reduceTransparency {
            content
                .background(shape.fill(Look.ground))
                .overlay(shape.strokeBorder(Look.hairline, lineWidth: 1))
        } else {
            content
                .overlay { if model.increaseContrast { shape.strokeBorder(Look.text.opacity(0.7), lineWidth: 1.5) } }
                .glassEffect(.regular, in: shape)
        }
    }
}

struct PreviewRoot: View {
    let model: PreviewModel
    let handlers: PreviewHandlers
    static let padding: CGFloat = 12
    static let radius: CGFloat = 26

    private var anchor: UnitPoint {
        switch model.edge {
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        case .center: .center
        }
    }

    var body: some View {
        VStack(alignment: model.mode == .dock ? .leading : .center, spacing: 10) {
            if model.mode == .dock { header }
            if model.rows.isEmpty {
                empty
            } else {
                ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: PreviewModel.spacing) {
                        ForEach(row) { card in
                            CardView(card: card, model: model, handlers: handlers)
                                .transition(.opacity.combined(with: .scale(scale: model.reduceMotion ? 1 : 0.9)))
                        }
                    }
                }
            }
        }
        .id(model.subject)
        .transition(.opacity)
        .padding(14)
        .modifier(Surface(shape: RoundedRectangle(cornerRadius: Self.radius, style: .continuous), model: model))
        .padding(Self.padding)
        .scaleEffect(model.appeared || model.reduceMotion ? 1 : 0.92, anchor: anchor)
        .opacity(model.appeared ? 1 : 0)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.mode == .dock ? "\(model.appName) windows" : "Window switcher")
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let icon = model.appIcon {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
            }
            Text(model.appName).font(Look.font(13, .medium)).foregroundStyle(Look.text).lineLimit(1)
            if model.cards.count > 1 {
                Text("\(model.cards.count)").font(Look.font(12)).foregroundStyle(Look.secondary)
                    .accessibilityLabel("\(model.cards.count) windows")
            }
            Spacer(minLength: 24)
            HeaderButton(symbol: "eye.slash", label: "Hide \(model.appName)", action: handlers.hideApp)
            HeaderButton(symbol: "power", label: "Quit \(model.appName)", action: handlers.quitApp)
        }
        .padding(.horizontal, 2)
    }

    private var empty: some View {
        HStack(spacing: 12) {
            Text("No open windows").font(Look.font(13)).foregroundStyle(Look.secondary)
            Spacer(minLength: 16)
            PillButton(title: "Open", prominent: true, action: handlers.openApp)
        }
        .frame(minWidth: 240)
    }
}

private struct HeaderButton: View {
    let symbol: String
    let label: String
    let action: @MainActor () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Look.fill.opacity(hovered ? 1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovered ? Look.text : Look.secondary)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct CardView: View {
    let card: PreviewCard
    let model: PreviewModel
    let handlers: PreviewHandlers
    private var width: CGFloat { model.width(of: card) }
    private var hovered: Bool { model.hovered == card.id }
    private var selected: Bool { model.selected == card.id }
    private static let corner: CGFloat = 12
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.corner, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                picture
                if hovered, card.handle != nil {
                    controls.padding(6).transition(.opacity.combined(with: .offset(y: model.reduceMotion ? 0 : -3)))
                }
            }
            .frame(width: width, height: model.cardHeight)
            .overlay {
                shape.strokeBorder(selected || hovered ? Look.accent : Look.hairline, lineWidth: selected ? 3 : (hovered ? 2 : 1))
            }
            .scaleEffect(hovered && !model.reduceMotion ? 1.015 : 1)
            HStack(spacing: 6) {
                if model.mode == .switcher, let icon = model.icons[card.info.pid] {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                }
                Text(title).font(Look.font(12, selected ? .medium : .regular)).foregroundStyle(Look.text).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if let note { Text(note).font(Look.font(11)).foregroundStyle(Look.secondary).fixedSize() }
            }
            .frame(width: width, height: 16)
        }
        .contentShape(Rectangle())
        .onTapGesture { handlers.focus(card) }
        .onHover { inside in
            if inside { model.hovered = card.id } else if hovered { model.hovered = nil }
        }
        .animation(.easeOut(duration: 0.14), value: hovered)
        .animation(.easeOut(duration: 0.1), value: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(note.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { handlers.focus(card) }
        .accessibilityAction(named: "Close") { handlers.close(card) }
        .accessibilityAction(named: card.info.minimized ? "Restore" : "Minimize") { handlers.minimize(card) }
    }

    private var title: String {
        card.info.title.isEmpty ? (model.names[card.info.pid] ?? model.appName) : card.info.title
    }

    private var note: String? {
        if card.info.minimized { return "Minimized" }
        if card.info.elsewhere { return "Other Space" }
        return nil
    }

    @ViewBuilder private var picture: some View {
        if let image = card.image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: width, height: model.cardHeight)
                .background(shape.fill(Look.surface))
                .clipShape(shape)
                .opacity(card.info.minimized && !hovered ? 0.75 : 1)
                .accessibilityHidden(true)
        } else {
            // A window Dockline has not seen at full size yet: a clean card, never a smeared thumbnail.
            ZStack {
                shape.fill(Look.surface)
                if let icon = model.icons[card.info.pid] ?? model.appIcon {
                    Image(nsImage: icon).resizable()
                        .frame(width: min(56, model.cardHeight * 0.45), height: min(56, model.cardHeight * 0.45))
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            CircleControl(symbol: "arrow.up.left.and.arrow.down.right", label: "Full Screen") { handlers.fullScreen(card) }
            CircleControl(symbol: card.info.minimized ? "arrow.up" : "minus", label: card.info.minimized ? "Restore" : "Minimize") { handlers.minimize(card) }
            CircleControl(symbol: "xmark", label: "Close") { handlers.close(card) }
        }
    }
}

private struct CircleControl: View {
    let symbol: String
    let label: String
    let action: @MainActor () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Look.ice)
        // Solid enough to read over any window.
        .background(Circle().fill(hovered ? Look.accent : Look.ink.opacity(0.78)))
        .overlay(Circle().strokeBorder(Look.ice.opacity(0.2), lineWidth: 1))
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.1), value: hovered)
        .help(label)
        .accessibilityLabel(label)
    }
}
