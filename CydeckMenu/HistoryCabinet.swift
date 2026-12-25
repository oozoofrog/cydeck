import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The SSD: a cabinet of drawers. Twenty drawers hold a twentieth of the disk each. The bright brass drawers are the room
/// that is left, like the figure below them. A used drawer is shut and dark. The drawer in use stands open while the disk
/// reads or writes.
struct HistoryCabinet: HistoryWork {
    static let columns = 4, rows = 5
    static var drawers: Int { columns * rows }

    let frame: Rect2D
    /// Used part of the disk on `0...1`. `nil` when it is unknown.
    let level: Float?
    let hot: Bool
    let active: Bool
    let still: Bool

    static let textHeight: Float = 19
    var body: Rect2D {
        let top = frame.y + 11, bottom = frame.maxY - Self.textHeight - 2, height = min(bottom - top, 72)
        return Rect2D(x: frame.x + 5, y: top + (bottom - top - height) / 2, width: frame.width - 10, height: height)
    }

    /// Full drawers, and the filled part of the next one.
    static func filled(_ level: Float) -> (full: Int, part: Float) {
        let amount = min(1, max(0, level)) * Float(drawers), full = Int(amount + 0.001)
        return (full, max(0, amount - Float(full)))
    }

    /// Drawers fill from the bottom left.
    func slot(_ i: Int) -> Rect2D {
        let w = body.width / Float(Self.columns), h = body.height / Float(Self.rows)
        return Rect2D(x: body.x + Float(i % Self.columns) * w, y: body.maxY - Float(i / Self.columns + 1) * h, width: w, height: h).expanded(-0.7)
    }

    func drawBase(_ out: inout PrimitiveEmitter) {
        let b = body, mid = b.midX
        // Broken pediment: two scrolls lean on the cornice around a jewel.
        for side: Float in [-1, 1] {
            let rake = F.curl(from: Point2D(x: b.width / 2 + 0.5, y: -1.6), heading: .pi + 0.16, length: 22, bend: (0.01, 0.75), steps: 22)
            F.scroll(&out, rake.map { Point2D(x: mid + side * $0.point.x, y: b.y + $0.point.y) }, width: (1.4, 1.7), height: 2)
        }
        F.jewel(&out, at: Point2D(x: mid, y: b.y - 3.6), radius: 1.3)
        F.cast(&out, b.expanded(1.6), cornerRadius: 1.5, height: 3)
        out.roundedRect(b.expanded(2.2), fill: F.rivetShadow, cornerRadius: 1.6)
        out.roundedRect(b.expanded(1.6), fill: F.walnut, cornerRadius: 1.4, gradient: F.lit(F.walnut, 0.25, 0.5))
        for y in [b.y - 1.4, b.maxY + 1.4] { F.plate(&out, from: b.x - 2.6, to: b.maxX + 2.6, y: y) }
        let full = level.map { Self.filled($0).full }
        for i in 0..<Self.drawers {
            guard let full else { hole(&out, slot(i)); continue }
            if i < full { shut(&out, slot(i)) } else { front(&out, slot(i)) }
        }
    }

    private func hole(_ out: inout PrimitiveEmitter, _ r: Rect2D) {
        out.roundedRect(r, fill: F.rivetShadow, cornerRadius: 0.6)
        out.line(from: Point2D(x: r.x + 0.8, y: r.maxY - 0.4), to: Point2D(x: r.maxX - 0.8, y: r.maxY - 0.4), color: F.mix(F.walnut, F.brass, 0.3), width: 0.5, glow: 0)
    }

    /// A used drawer.
    private func shut(_ out: inout PrimitiveEmitter, _ r: Rect2D) {
        out.roundedRect(r, fill: F.walnut, cornerRadius: 0.6, gradient: LinearGradient(startColor: F.mix(F.walnut, F.rivetShadow, 0.35), endColor: F.mix(F.walnut, F.rivetShadow, 0.75), angleRadians: F.lightAngle))
        out.circle(.disk(Point2D(x: r.midX, y: r.midY), 0.9), fill: F.brassDark)
    }

    /// A drawer with room.
    private func front(_ out: inout PrimitiveEmitter, _ r: Rect2D, bright: Bool = false) {
        let metal = hot ? F.rustRed : F.brass
        out.roundedRect(r, fill: metal, cornerRadius: 0.6, gradient: F.lit(metal, bright ? 0.6 : 0.3, bright ? 0.3 : 0.5))
        out.circle(.disk(Point2D(x: r.midX, y: r.midY + 0.3), 1.2), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: r.midX - 0.1, y: r.midY), 0.85), fill: hot ? F.rustBright : F.parchment)
    }

    var parts: [HistoryPart] {
        guard let level else { return [] }
        let (full, part) = Self.filled(level)
        // A full disk has no next drawer. The last one stays in use.
        let index = min(full, Self.drawers - 1), home = slot(0), r = slot(index), open: Float = active ? 1 : 0
        return [HistoryPart("disk.drawer", height: 0.6 + 4 * open, shift: SIMD2(r.x - home.x, r.y - home.y + 1.6 * open), glides: true) { drawDrawer(&$0, home, part: full == Self.drawers ? 1 : part) }]
    }

    private func drawDrawer(_ out: inout PrimitiveEmitter, _ r: Rect2D, part: Float) {
        if active {
            F.cast(&out, r, cornerRadius: 0.8, height: 3.4)
            // Paper behind the front, and the sheet that goes in.
            out.roundedRect(Rect2D(x: r.x + 0.5, y: r.y - 2.2, width: r.width - 1, height: 3), fill: F.rivetShadow, cornerRadius: 0.5)
            for (dy, color) in [(Float(-1.7), F.parchment), (-0.9, F.ivory)] {
                out.line(from: Point2D(x: r.x + 1.4, y: r.y + dy), to: Point2D(x: r.maxX - 1.4, y: r.y + dy), color: color, width: 0.6, glow: 0)
            }
            if !still { out.flowPoint(at: Point2D(x: r.midX, y: r.y - 2.2), travel: SIMD2(0, 3.6), rate: 0.9, phase: 0, color: F.ivory, diameter: 1.8, trail: 0.1) }
        }
        out.roundedRect(r.expanded(0.5), fill: F.rivetShadow, cornerRadius: 0.8)
        // The last drawer of a full disk has no room either.
        guard part < 1 else { return shut(&out, r) }
        front(&out, r, bright: true)
        // The bar under the knob is the room left in this drawer.
        out.line(from: Point2D(x: r.x + 1, y: r.maxY - 0.6), to: Point2D(x: r.x + 1 + (r.width - 2) * (1 - part), y: r.maxY - 0.6),
                 color: hot ? F.amber : F.verdigrisBright, width: 0.8, glow: 0)
    }
}
