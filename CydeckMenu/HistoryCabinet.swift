import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The SSD: a cabinet of drawers. Twenty drawers hold a twentieth of the disk each. The bright brass drawers are the room
/// that is left, like the figure below them. A used drawer is shut and dark. Work opens drawers: a read takes sheets out
/// of used drawers, and a write puts sheets into the drawer in use. More bytes open more drawers, and open them wider.
struct HistoryCabinet: HistoryWork {
    static let columns = 4, rows = 5
    static var drawers: Int { columns * rows }

    let frame: Rect2D
    /// Used part of the disk on `0...1`. `nil` when it is unknown.
    let level: Float?
    let hot: Bool
    /// Read and write rate on `0...1` (`rate`). `0` keeps the drawers shut.
    var read: Float = 0, write: Float = 0
    var still = false
    /// Ways of the sheets: out of the drawers, then into the drawer in use.
    var sheets = [GPURotor(), GPURotor()]

    /// Drawers that a read can open at the same time. Each of them needs about eight times the bytes of the one before.
    static let hands = 4
    /// A rate from 1 MB/s to 4 GB/s on a logarithmic scale. Less is the idle murmur of the system.
    static func rate(_ bytesPerSecond: Double) -> Float {
        guard bytesPerSecond >= 1_000_000 else { return 0 }
        return Float(min(1, 0.02 + 0.98 * log10(bytesPerSecond / 1_000_000) / log10(4000)))
    }
    static func pace(_ rate: Float) -> Float { 0.4 + 1.2 * min(1, max(0, rate)) }
    static func opened(_ rate: Float) -> Int { rate <= 0 ? 0 : 1 + Int(min(1, rate) * (Float(hands) - 0.01)) }
    /// How far a drawer stands open, in points. The lowest row opens less, so it does not cover the figure.
    static func pull(_ rate: Float, drawer: Int) -> Float { rate <= 0 ? 0 : (3 + 4 * min(1, rate)) * (drawer < columns ? 0.5 : 1) }
    /// Used drawers in the order in which a read opens them. They keep their places while the rate changes.
    static func reached(full: Int) -> [Int] {
        guard full >= columns + 2 * hands else { return (max(0, full - hands)..<full).reversed() }
        return [0.5, 0, 0.85, 0.25].map { columns + Int($0 * Double(full - columns)) }
    }

    static let textHeight: Float = 19
    /// The name stands in the broken pediment.
    var plate: Rect2D { Rect2D(x: frame.midX - 12, y: body.y - 10.2, width: 24, height: 8.6) }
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
        // Broken pediment: two scrolls lean on the cornice around the name (`plate`).
        for side: Float in [-1, 1] {
            let rake = F.curl(from: Point2D(x: b.width / 2 + 0.5, y: -1.6), heading: .pi + 0.16, length: 22, bend: (0.01, 0.75), steps: 22)
            F.scroll(&out, rake.map { Point2D(x: mid + side * $0.point.x, y: b.y + $0.point.y) }, width: (1.4, 1.7), height: 2)
        }
        F.cast(&out, b.expanded(1.6), cornerRadius: 1.5, height: 3)
        out.roundedRect(b.expanded(2.2), fill: F.rivetShadow, cornerRadius: 1.6)
        out.roundedRect(b.expanded(1.6), fill: F.walnut, cornerRadius: 1.4, gradient: F.lit(F.walnut, 0.25, 0.5))
        for y in [b.y - 1.4, b.maxY + 1.4] { F.plate(&out, from: b.x - 2.6, to: b.maxX + 2.6, y: y) }
        let full = level.map { Self.filled($0).full }
        for i in 0..<Self.drawers {
            guard let full else { hole(&out, slot(i)); continue }
            if i < full { shut(&out, slot(i)) } else { front(&out, slot(i)) }
        }
        // The cornice shades the upper row.
        out.linearGradient(Rect2D(x: b.x, y: b.y, width: b.width, height: 5), startColor: ColorRGBA.black.opacity(0.55),
                           endColor: ColorRGBA.black.opacity(0), angleRadians: .pi / 2)
        guard let full else { return }
        for i in Self.reached(full: full).prefix(Self.opened(read)) { inside(&out, i, rate: read, way: -1, rotor: sheets[0]) }
        if write > 0, full < Self.drawers { inside(&out, full, rate: write, way: 1, rotor: sheets[1]) }
    }

    /// The box behind an open front, its sheets, and the sheet on its way.
    private func inside(_ out: inout PrimitiveEmitter, _ drawer: Int, rate: Float, way: Float, rotor: GPURotor) {
        let r = slot(drawer), pull = Self.pull(rate, drawer: drawer)
        out.roundedRect(r.expanded(0.6), fill: F.rivetShadow, cornerRadius: 0.6)
        let count = 1 + Int(rate * 2.99)
        for k in 0..<count {
            let y = r.y + 0.9 + Float(k) * pull / Float(count)
            out.roundedRect(Rect2D(x: r.x + 0.8, y: y, width: r.width - 1.6, height: pull / Float(count) - 0.4),
                            fill: k.isMultiple(of: 2) ? F.ivory : F.parchment, cornerRadius: 0.3)
        }
        guard !still else { return }
        for (diameter, color) in [(Float(3.4), F.rivetShadow), (2.5, F.ivory)] {
            out.flowPoint(at: Point2D(x: r.midX, y: r.y - 3), travel: SIMD2(0, way * 9),
                          rate: rotor.rate, phase: rotor.phase, color: color, diameter: diameter, trail: 0.12)
        }
    }

    private func hole(_ out: inout PrimitiveEmitter, _ r: Rect2D) {
        out.roundedRect(r, fill: F.rivetShadow, cornerRadius: 0.6)
        out.line(from: Point2D(x: r.x + 0.8, y: r.maxY - 0.4), to: Point2D(x: r.maxX - 0.8, y: r.maxY - 0.4), color: F.mix(F.walnut, F.brass, 0.3), width: 0.5, glow: 0)
    }

    /// A used drawer.
    private func shut(_ out: inout PrimitiveEmitter, _ r: Rect2D) {
        out.roundedRect(r, fill: F.walnut, cornerRadius: 0.6,
                        gradient: LinearGradient(startColor: F.mix(F.walnut, F.rivetShadow, 0.35),
                                                 endColor: F.mix(F.walnut, F.rivetShadow, 0.75), angleRadians: F.lightAngle))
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
        // A full disk has no next drawer. The last one stays in use.
        let (full, part) = Self.filled(level), home = slot(0), opened = Self.opened(read), used = min(full, Self.drawers - 1)
        func front(_ id: String, _ index: Int, pull: Float, draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> HistoryPart {
            let r = slot(index)
            return HistoryPart(id, height: 0.6 + pull, shift: SIMD2(r.x - home.x, r.y - home.y + pull), glides: true, draw: draw)
        }
        return Self.reached(full: full).enumerated().map { k, index in
            let open = k < opened
            return front("disk.read.\(k)", index, pull: open ? Self.pull(read, drawer: index) : 0) { drawReader(&$0, home, open: open) }
        } + [front("disk.drawer", used, pull: Self.pull(write, drawer: used)) { drawDrawer(&$0, home, part: full == Self.drawers ? 1 : part) }]
    }

    /// Front of a used drawer. It takes the light when it is open.
    private func drawReader(_ out: inout PrimitiveEmitter, _ r: Rect2D, open: Bool) {
        guard open else { return shut(&out, r) }
        F.cast(&out, r, cornerRadius: 0.8, height: 3.4)
        out.roundedRect(r.expanded(0.5), fill: F.rivetShadow, cornerRadius: 0.8)
        out.roundedRect(r, fill: F.copper, cornerRadius: 0.6, gradient: F.lit(F.copper, 0.35, 0.45))
        out.circle(.disk(Point2D(x: r.midX, y: r.midY), 1.2), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: r.midX - 0.1, y: r.midY - 0.2), 0.85), fill: F.brassBright)
    }

    private func drawDrawer(_ out: inout PrimitiveEmitter, _ r: Rect2D, part: Float) {
        if write > 0 { F.cast(&out, r, cornerRadius: 0.8, height: 3.4) }
        out.roundedRect(r.expanded(0.5), fill: F.rivetShadow, cornerRadius: 0.8)
        // The last drawer of a full disk has no room either.
        guard part < 1 else { return shut(&out, r) }
        front(&out, r, bright: true)
        // The bar under the knob is the room left in this drawer.
        out.line(from: Point2D(x: r.x + 1, y: r.maxY - 0.6), to: Point2D(x: r.x + 1 + (r.width - 2) * (1 - part), y: r.maxY - 0.6),
                 color: hot ? F.amber : F.verdigrisBright, width: 0.8, glow: 0)
    }
}
