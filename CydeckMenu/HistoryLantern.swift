import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The GPU: a magic lantern. It makes images, and its iris decides how much light reaches the screen.
///
/// Eight blades turn on eight pins in the housing. Together they open one hole, whose width is the load. The reading
/// stands on the lit screen.
struct HistoryLantern: HistoryWork {
    static let blades = 8
    /// Sizes as parts of the housing radius. With these the closed blades leave no gap in front of the lamp.
    static let bladeWidth: Float = 0.38, pinRadius: Float = 0.79, bladeSpan: Float = 130 * .pi / 180
    static let opening = pinRadius - bladeWidth / 2

    let frame: Rect2D
    /// Width of the hole on `0...1`.
    let level: Float
    let hot: Bool
    /// Increase Contrast and Reduce Transparency take away the beam and the light on the screen.
    let lit: Bool

    var radius: Float { min(frame.height / 2 - 2, 14) }
    var center: Point2D { Point2D(x: frame.x + radius + 5, y: frame.midY) }
    var screen: Rect2D {
        let x = center.x + radius + 9
        return Rect2D(x: x, y: frame.y + 3, width: frame.maxX - 4 - x, height: frame.height - 6)
    }

    /// Turn of each blade about its pin. `0` hides the blade behind the housing.
    static func turn(_ level: Float) -> Float { 2 * asin(opening * (1 - min(1, max(0, level))) / (2 * pinRadius)) }

    /// Rust red is too dark for text on the lit screen, so the light bleaches it.
    var title: ColorRGBA? { hot && lit ? F.mix(F.rustBright, F.ivory, 0.5) : nil }

    private var lamp: ColorRGBA {
        level < 0.5 ? F.mix(F.walnut, F.amberWarm, level * 2) : F.mix(F.amberWarm, F.ivory, level * 2 - 1)
    }

    func drawBase(_ out: inout PrimitiveEmitter) {
        let c = center, r = radius, s = screen
        // The light widens from the lens to the screen.
        if lit {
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
        if lit {
            let light = lamp.opacity(0.04 + 0.2 * level)
            out.linearGradient(s.expanded(-1.2), startColor: light, endColor: lamp.opacity(0.02), cornerRadius: 1.4)
        }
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
        } + [HistoryPart("gpu.housing", height: 3.5) { drawHousing(&$0) }]
    }

    private func angle(_ k: Int) -> Float { Float(k) * 2 * .pi / Float(Self.blades) }
    private func pin(_ k: Int) -> Point2D { .polar(center, radius * Self.pinRadius, angle(k)) }

    /// Open pose: the blade lies along the housing.
    private func drawBlade(_ out: inout PrimitiveEmitter, _ k: Int) {
        let c = center, r = radius, width = r * Self.bladeWidth
        func arc(_ radius: Float, _ from: Float, _ to: Float) -> [Point2D] {
            (0...9).map { .polar(c, radius, angle(k) + from + (to - from) * Float($0) / 9) }
        }
        // The caps of the stroke add half a width at each end.
        let cap = Self.bladeWidth / 2 / Self.pinRadius, metal = F.mix(HistoryMovement.steel, F.castIron, k.isMultiple(of: 2) ? 0.35 : 0.5)
        let blade = arc(r * Self.pinRadius, 0, Self.bladeSpan - cap)
        out.path(blade, color: F.rivetShadow, width: width)
        out.path(blade, color: hot ? F.mix(metal, F.rustRed, 0.35) : metal, width: width - 0.8)
        out.path(arc(r * (Self.opening + 0.05), 0.1, Self.bladeSpan - cap), color: F.mix(HistoryMovement.steel, F.ivory, 0.35), width: 0.5)
    }

    private func drawHousing(_ out: inout PrimitiveEmitter) {
        let c = center, r = radius
        out.circle(.disk(c, r + 0.7), fill: F.rivetShadow, ringWidth: r * 0.2 + 1.4)
        out.circle(.disk(c, r), fill: F.brass, ringWidth: r * 0.2, gradient: F.lit(F.brass, 0.55, 0.6))
        out.circle(.disk(c, r * 0.83), fill: hot ? F.rustBright : F.brassDark, ringWidth: 0.7)
        for k in 0..<Self.blades { F.rivet(&out, at: .polar(c, r * 0.9, angle(k)), radius: 0.8, cap: F.parchment) }
    }
}
