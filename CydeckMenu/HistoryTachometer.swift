import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The speed of one fan: number wheels in the hub, and a pointer over a scale on the rim of the rotor.
/// Every long mark is `1000 RPM`, and the scale ends at the highest speed of the fan.
struct HistoryTachometer: Sendable {
    /// Inner and outer edge of the scale as parts of the rotor radius.
    static let band: ClosedRange<Float> = 0.84...0.97

    let index: Int
    let fan: CutawayReadings.FanReading
    let center: Point2D
    let radius: Float
    /// Dial in the hub. `nil` on a narrow bank, which has its figure on a rail above or below the rotor.
    let hub: Rect2D?
    let register: HistoryRegister
    private let unit: Rect2D
    private let contrast: Bool

    init(index: Int, fan: CutawayReadings.FanReading, slot: CGRect, turn: HistoryFigures.Turn?, contrast: Bool) {
        let box = slot.insetBy(dx: 2, dy: 2), diameter = min(box.width, box.height)
        (self.index, self.fan, self.contrast) = (index, fan, contrast)
        center = Rect2D(box).center
        radius = Float(diameter) / 2
        let number: CGRect, unit: CGRect
        if diameter >= 37 {
            let d = CGFloat(Self.hubDiameter(Float(diameter)))
            let hub = CGRect(x: box.midX - d / 2, y: box.midY - d / 2, width: d, height: d)
            self.hub = Rect2D(hub)
            number = CGRect(x: hub.minX + 2, y: hub.midY - 6, width: d - 4, height: 7.6)
            unit = CGRect(x: hub.minX + 4, y: hub.midY + 2, width: d - 8, height: 6)
        } else if box.width >= 22 {
            hub = nil
            // A narrow fan bank has spare height above and below each rotor.
            number = CGRect(x: box.minX - 2, y: box.minY - 1, width: box.width + 4, height: 12)
            unit = CGRect(x: box.minX - 2, y: box.maxY - 9, width: box.width + 4, height: 10)
        } else {
            hub = nil
            // Alternate whole labels between the two rails so their columns cannot collide.
            let w = min(32, 2 * (box.width + 4))
            number = CGRect(x: box.midX - w / 2, y: index.isMultiple(of: 2) ? box.minY - 1 : box.maxY - 19, width: w, height: 10)
            unit = number.offsetBy(dx: 0, dy: 10)
        }
        self.unit = Rect2D(unit)
        register = HistoryRegister(HistoryFigures.key(fan: index), fan.isKnown ? String(fan.rpm) : "—", Rect2D(number), size: hub == nil ? 8 : 7,
                                   color: contrast ? F.ivory : F.parchment, turn: turn)
    }

    /// The dial stays small, so the blades show their speed.
    static func hubDiameter(_ rotor: Float) -> Float { max(23, rotor * 0.46) }

    /// Angle of the pointer. The scale has the same sweep as the iris of the GPU.
    static func sweep(_ fraction: Double) -> Float { HistoryLantern.sweep(Float(fraction)) }

    /// The marks from `0` to the highest speed, one for each `500 RPM`.
    var marks: [(fraction: Double, major: Bool)] {
        (0...Int(min(fan.limit, 20_000) / 500)).map { (Double($0) * 500 / fan.limit, $0.isMultiple(of: 2)) }
    }

    /// The scale. It is engraved on the shroud that covers the tips of the blades.
    func drawScale(_ out: inout PrimitiveEmitter) {
        let r = radius, width = r * (Self.band.upperBound - Self.band.lowerBound)
        // The shroud throws its shadow on the blades.
        out.circle(.disk(center, r * Self.band.lowerBound), fill: ColorRGBA.black.opacity(0.4), ringWidth: 1.8)
        let metal = contrast ? F.rivetShadow : F.brass, ink = contrast ? F.ivory : F.rivetShadow
        out.circle(.disk(center, r * Self.band.upperBound + 0.5), fill: F.rivetShadow, ringWidth: width + 1)
        out.circle(.disk(center, r * Self.band.upperBound), fill: metal, ringWidth: width, gradient: contrast ? nil : F.lit(F.brass, 0.55, 0.6))
        for mark in marks where mark.major || r >= 20 {
            let a = Self.sweep(mark.fraction) - .pi / 2, inner = r * (mark.major ? Self.band.lowerBound : Self.band.lowerBound + 0.06)
            out.line(from: .polar(center, r * Self.band.upperBound, a), to: .polar(center, inner, a),
                     color: mark.fraction >= 0.8 ? F.rustRed : ink, width: mark.major ? 1.1 : 0.6, glow: 0)
        }
    }

    /// The dial, the wheels that stand still and the unit.
    func drawFigure(_ out: inout PrimitiveEmitter) {
        if let hub {
            let r = hub.width / 2
            F.cast(&out, center, r, height: 5, 0.85)
            out.circle(.disk(center, r + 1), fill: F.rivetShadow)
            out.circle(.disk(center, r), fill: F.sootCharcoal, gradient: F.lit(F.sootCharcoal, 0.1, 0.5))
            out.circle(.disk(center, r), fill: F.brass, ringWidth: 1.6, gradient: F.lit(F.brass, 0.5))
        }
        register.draw(&out)
        out.sheetText("RPM", Rect2D(x: unit.x - 0.5, y: unit.y, width: unit.width + 1, height: unit.height), F.instrumentFont(hub == nil ? 7 : 5, weight: .bold), F.parchment, alignment: .center)
    }

    var parts: [HistoryPart] {
        let c = center, r = radius, width = max(1.1, r * 0.075), hot = fan.fraction >= 0.8
        // Without a hub the figure stands close above the rotor.
        let reach: Float = hub == nil ? 0.94 : 1.06
        return [HistoryPart("fan.pointer.\(index)", height: 2, turn: Self.sweep(fan.fraction), about: c, glides: true) { out in
            // Drawn at 12 o'clock.
            for (color, width, from, to) in [(F.rivetShadow, width + 1.3, Float(0.76), reach), (hot ? F.rustBright : F.ivory, width, 0.79, reach - 0.03)] {
                out.line(from: Point2D(x: c.x, y: c.y - r * from), to: Point2D(x: c.x, y: c.y - r * to), color: color, width: width, glow: 0)
            }
        }] + register.parts
    }
}
