import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The GPU: a magic lantern. It makes images, and its iris decides how much light reaches the screen.
///
/// Eight blades turn on eight pins in the housing. Together they open one hole, whose width is the load. The ring that
/// turns them carries a pointer over a scale. The reading stands on the lit screen.
struct HistoryLantern: HistoryWork {
    static let blades = 8
    /// Sizes as parts of the housing radius. With these the closed blades leave no gap in front of the lamp.
    static let bladeWidth: Float = 0.38, pinRadius: Float = 0.79, bladeSpan: Float = 130 * .pi / 180
    static let opening = pinRadius - bladeWidth / 2

    let frame: Rect2D
    /// Width of the hole on `0...1`.
    let level: Float
    let hot: Bool
    let contrast: Bool

    var radius: Float { min(frame.height / 2 - 2, 14) }
    var center: Point2D { Point2D(x: frame.x + radius + 5, y: frame.midY) }
    var screen: Rect2D {
        let x = center.x + radius + 9
        return Rect2D(x: x, y: frame.y + 3, width: frame.maxX - 4 - x, height: frame.height - 6)
    }

    /// Where the light falls on the screen. The strip below it holds the name and the figure.
    var picture: Rect2D { Rect2D(x: screen.x + 2, y: screen.y + 2, width: screen.width - 4, height: screen.height - 15.5) }

    /// Turn of each blade about its pin. `0` hides the blade behind the housing.
    static func turn(_ level: Float) -> Float { 2 * asin(opening * (1 - min(1, max(0, level))) / (2 * pinRadius)) }

    private var lamp: ColorRGBA {
        level < 0.5 ? F.mix(F.walnut, F.amberWarm, level * 2) : F.mix(F.amberWarm, F.ivory, level * 2 - 1)
    }

    func drawBase(_ out: inout PrimitiveEmitter) {
        let c = center, r = radius, s = screen
        // The light widens from the lens to the screen.
        if !contrast {
            let from = c.x + r * 0.9, slices = 12, step = (s.x - from) / Float(slices)
            for i in 0..<slices {
                let t = (Float(i) + 0.5) / Float(slices), half = r * Self.opening * level * (1 - t) + (s.height / 2 - 1) * t
                out.roundedRect(Rect2D(x: from + Float(i) * step, y: c.y - half, width: step, height: 2 * half), fill: lamp.opacity((0.12 + 0.6 * level) * (1 - 0.6 * t)))
            }
        }
        // Two scrolls hold the screen on the housing.
        for side: Float in [-1, 1] {
            let stem = F.curl(from: Point2D(x: c.x + r * 0.62, y: c.y + side * r * 0.86), heading: side * 0.25, length: 21, bend: (side * 0.03, -side * 0.62), steps: 18)
            F.scroll(&out, stem.map(\.point), width: (2, 1), height: 2)
        }
        F.cast(&out, s, cornerRadius: 2, height: 2.4)
        out.roundedRect(s.expanded(0.9), fill: F.rivetShadow, cornerRadius: 2.8)
        out.roundedRect(s, fill: F.sootCharcoal, cornerRadius: 2, border: hot ? F.rustBright : F.brass, borderWidth: 0.9)
        // Housing and lamp.
        F.cast(&out, c, r, height: 4)
        out.circle(.disk(c, r), fill: F.rivetShadow)
        out.circle(.disk(c, r * (Self.opening + 0.02)), fill: lamp)
        out.circle(.disk(c, r * Self.opening * 0.55), fill: F.mix(lamp, F.ivory, 0.6 * level))
    }

    var parts: [HistoryPart] {
        (0..<Self.blades).map { k in
            let pin = pin(k)
            return HistoryPart("gpu.blade.\(k)", height: 1 + Float(k) * 0.1, turn: Self.turn(level), about: pin, glides: true) { drawBlade(&$0, k) }
        } + [HistoryPart("gpu.housing", height: 3.5) { drawHousing(&$0) },
             HistoryPart("gpu.light", height: 0.5, stretch: 0.6 + 0.4 * level, widen: max(0.001, level), about: picture.center, glides: true) { drawLight(&$0) },
             HistoryPart("gpu.pointer", height: 4.2, turn: Self.sweep(level), about: center, glides: true) { drawPointer(&$0) }]
    }

    /// The picture on the screen at full load. The layer narrows it with the iris.
    private func drawLight(_ out: inout PrimitiveEmitter) {
        let p = picture
        for (inset, alpha) in [(Float(0), Float(0.35)), (1.2, 0.6), (2.6, 1)] {
            out.roundedRect(p.expanded(-inset), fill: F.mix(lamp, F.glow(level), 0.45).opacity(alpha), cornerRadius: 3)
        }
        out.roundedRect(p.expanded(-3.6), fill: F.mix(lamp, F.ivory, 0.5 * level), cornerRadius: 2)
    }

    private func angle(_ k: Int) -> Float { Float(k) * 2 * .pi / Float(Self.blades) }
    private func pin(_ k: Int) -> Point2D { .polar(center, radius * Self.pinRadius, angle(k)) }

    /// The round ends of the stroke add half a width.
    private static let cap = bladeWidth / 2 / pinRadius
    /// Angles of the corners of a drawn blade from its pin.
    static let blade = (0...9).map { (bladeSpan - cap) * Float($0) / 9 }

    /// Open pose: the blade lies along the housing.
    private func drawBlade(_ out: inout PrimitiveEmitter, _ k: Int) {
        let c = center, r = radius, width = r * Self.bladeWidth
        func arc(_ radius: Float, _ from: Float, _ to: Float) -> [Point2D] {
            (0...9).map { .polar(c, radius, angle(k) + from + (to - from) * Float($0) / 9) }
        }
        // The caps of the stroke add half a width at each end.
        let cap = Self.cap, metal = F.mix(HistoryMovement.steel, F.castIron, k.isMultiple(of: 2) ? 0.35 : 0.5)
        let blade = Self.blade.map { Point2D.polar(c, r * Self.pinRadius, angle(k) + $0) }
        out.path(blade, color: F.rivetShadow, width: width)
        out.path(blade, color: hot ? F.mix(metal, F.rustRed, 0.35) : metal, width: width - 0.8)
        out.path(arc(r * (Self.opening + 0.05), 0.1, Self.bladeSpan - cap), color: F.mix(HistoryMovement.steel, F.ivory, 0.35), width: 0.5)
    }

    private func drawHousing(_ out: inout PrimitiveEmitter) {
        let c = center, r = radius
        out.circle(.disk(c, r + 0.7), fill: F.rivetShadow, ringWidth: r * 0.2 + 1.4)
        out.circle(.disk(c, r), fill: F.brass, ringWidth: r * 0.2, gradient: F.lit(F.brass, 0.55, 0.6))
        out.circle(.disk(c, r * 0.83), fill: hot ? F.rustBright : F.brassDark, ringWidth: 0.7)
        for i in 0...20 {
            let a = Self.sweep(Float(i) / 20) - .pi / 2, major = i.isMultiple(of: 2)
            out.line(from: .polar(c, r * 0.97, a), to: .polar(c, r * (major ? 0.83 : 0.9), a), color: i >= 16 ? F.rustRed : F.rivetShadow, width: major ? 0.9 : 0.5, glow: 0)
        }
        F.screw(&out, at: Point2D(x: c.x, y: c.y + r * 0.9), slot: 0.5)
    }

    /// Angle of the pointer. The scale runs over three quarters of the housing.
    static func sweep(_ level: Float) -> Float { (min(1, max(0, level)) - 0.5) * 1.5 * .pi }

    /// Drawn at 12 o'clock. The ring of the blades turns it through a gear.
    private func drawPointer(_ out: inout PrimitiveEmitter) {
        let c = center, r = radius
        for (color, width, reach) in [(F.rivetShadow, Float(3), Float(1.06)), (hot ? F.rustBright : F.ivory, 1.7, 1.03)] {
            out.line(from: Point2D(x: c.x, y: c.y - r * 0.68), to: Point2D(x: c.x, y: c.y - r * reach), color: color, width: width, glow: 0)
        }
    }
}
