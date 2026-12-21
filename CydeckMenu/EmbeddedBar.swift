import CoreGraphics
import Swiftal

/// A caption and rows of choices that an embedding host (a preview) draws inside the deck's own surface, below the
/// deck. A shared live view carries only that surface, so a preview's selection menus live here and not in the
/// window around it. The app itself never sets one.
struct EmbeddedBar: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        var choices: [String]
        var selected: Int?
    }

    // A minimal HUD can be much narrower than the six state controls.
    static let minimumWidth: CGFloat = 320
    static let captionHeight: CGFloat = 16
    static let rowHeight: CGFloat = 24
    static let rowGap: CGFloat = 3

    var caption: String
    var rows: [Row]

    var height: CGFloat { Self.height(rows: rows.count) }

    static func height(rows: Int) -> CGFloat {
        captionHeight + CGFloat(rows) * (rowHeight + rowGap) + rowGap
    }
}

/// Keep a narrow HUD at its own size, centered over the wider controls.
struct SwiftalEmbeddedDeck: SwiftalView {
    let deck: SwiftalDeckView
    let bar: EmbeddedBar
    let onChoose: @Sendable (_ row: Int, _ index: Int) -> Void

    private var size: Size2D {
        if let hud = deck.layer.hud, deck.layer.isCompact || deck.panel == nil { return hud.viewport }
        let panel = deck.panel?.state.size ?? .zero
        return Size2D(width: Float(panel.width), height: Float(panel.height))
    }

    var body: some SwiftalView {
        let size = size
        return VStack(alignment: .center, spacing: 0) {
            deck.frame(width: size.width, height: size.height, alignment: .topLeading)
            SwiftalEmbeddedBar(bar: bar, width: max(Float(EmbeddedBar.minimumWidth), size.width), onChoose: onChoose)
        }
    }
}

/// The bar as one caption line over rows of equal chips. It uses fixed ink, so it reads the same in both themes.
struct SwiftalEmbeddedBar: SwiftalView {
    let bar: EmbeddedBar
    let width: Float
    let onChoose: @Sendable (_ row: Int, _ index: Int) -> Void

    var body: some SwiftalView {
        let inset: Float = 4, gap = Float(EmbeddedBar.rowGap)
        let rows = bar.rows.enumerated().map { (index: $0.offset, row: $0.element) }
        return VStack(alignment: .leading, spacing: gap) {
            Canvas { frame, out in
                out.fitted(bar.caption, Rect2D(x: frame.x + inset, y: frame.y + 2, width: frame.width - inset * 2, height: 13),
                           FontSpec(size: 10, weight: .medium, monospacedDigits: true), Ink.text.rgba, alignment: .center)
            }
            .frame(width: width, height: Float(EmbeddedBar.captionHeight))
            .accessibility(identifier: "embedded.caption", label: bar.caption, role: .staticText)
            ForEach(rows, id: \.index) { entry in
                strip(entry.index, entry.row, inset: inset, gap: gap)
            }
        }
        .frame(width: width, height: Float(bar.height), alignment: .topLeading)
        .background(Ink.ground.rgba)
    }

    private func strip(_ row: Int, _ content: EmbeddedBar.Row, inset: Float, gap: Float) -> some SwiftalView {
        let count = max(1, content.choices.count)
        let chip = max(8, (width - inset * 2 - gap * Float(count - 1)) / Float(count))
        let choices = content.choices.enumerated().map { (index: $0.offset, title: $0.element) }
        return HStack(spacing: gap) {
            ForEach(choices, id: \.index) { choice in
                let selected = choice.index == content.selected
                let ink = selected ? Ink.amber : Ink.cyan
                let choose: @Sendable () -> Void = { onChoose(row, choice.index) }
                Canvas { frame, out in
                    out.fitted(choice.title, Rect2D(x: frame.x + 2, y: frame.y + 5, width: frame.width - 4, height: 14),
                               FontSpec(size: 10, weight: selected ? .bold : .medium), ink.rgba, alignment: .center)
                }
                .frame(width: chip, height: Float(EmbeddedBar.rowHeight))
                .background(Ink.surface.rgba)
                .chamfer(4, border: ink.rgba, borderWidth: selected ? 2 : 1)
                .onTap(choose)
                .cursor(.pointingHand)
                .accessibility(identifier: "embedded.choice.\(row).\(choice.index)", label: choice.title, role: .radioButton,
                               isSelected: selected)
            }
        }
        .padding(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
    }
}
