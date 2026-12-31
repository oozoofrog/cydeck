import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The power of a Mac without a battery: a steam engine with the governor of James Watt.
///
/// The piston drives the flywheel through a slotted yoke, so the piston moves as the exact sine of the wheel. The
/// flywheel turns faster with the measured watts, and the balls of the governor swing out with them.
struct HistoryEngine: Sendable {
    let frame: Rect2D
    /// Measured power on `0...1`. `nil` when the Mac does not report it: the engine stands.
    let level: Float?
    let hot: Bool
    /// Turns the flywheel. It keeps its angle when the speed changes.
    let rotor: GPURotor

    /// Turns per second of the flywheel at a power on `0...1`.
    static func speed(_ level: Double) -> Double { 0.12 + 1.2 * min(1, max(0, level)) }

    static let width: Float = 75
    static let crank: Float = 6.8, arm: Float = 9.5
    var wheel: (center: Point2D, radius: Float) { (Point2D(x: frame.x + 18, y: frame.midY - 0.2), 14.4) }
    var cylinder: Rect2D { Rect2D(x: frame.x + 38.5, y: wheel.center.y - 5.6, width: 15.5, height: 11.2) }
    private var spindle: Point2D { Point2D(x: frame.x + 63.5, y: frame.y + 6) }
    /// Exposed exact governor spindle top coordinate (`1:1` shared with Split Caliber dual-organ lift!).
    var governorSpindleTop: Point2D { spindle }
    /// Exposed exact governor spindle bottom coordinate (`1:1` shared with Split Caliber dual-organ lift!).
    var governorSpindleBottom: Point2D { Point2D(x: spindle.x, y: frame.maxY - 5) }

    /// Angle between the spindle and the arms of the governor. The sleeve climbs evenly with the power.
    static func spread(_ level: Float) -> Float {
        let shut = cos(16 * Float.pi / 180), open = cos(66 * Float.pi / 180)
        return acos(shut + (open - shut) * min(1, max(0, level)))
    }
    /// The bevel gear turns the governor twice for each turn of the flywheel.
    private var governor: GPURotor { GPURotor(rate: rotor.rate * 2, phase: rotor.phase * 2) }

    func drawBase(_ out: inout PrimitiveEmitter) {
        let base = frame.maxY - 3.6
        F.plate(&out, from: frame.x + 4, to: frame.x + Self.width - 1, y: base)
        // Steam pipe from the governor valve to the cylinder.
        let pipe = [Point2D(x: spindle.x, y: base - 2), Point2D(x: spindle.x, y: cylinder.midY + 2.5), Point2D(x: cylinder.maxX, y: cylinder.midY + 2.5)]
        for (color, width) in [(F.rivetShadow, Float(3.4)), (F.copper, 2.4), (F.mix(F.copper, F.ivory, 0.4), 0.7)] { out.polyline(pipe, color: color, width: width, glow: 0) }
    }

    var parts: [HistoryPart] {
        let shut = 2 * Self.arm * cos(Self.spread(0)), drop = 2 * Self.arm * cos(Self.spread(level ?? 0))
        return [HistoryPart("power.flywheel", height: 2) { drawFlywheel(&$0) },
                HistoryPart("power.piston", height: 4) { drawPiston(&$0) },
                HistoryPart("power.governor", height: 5) { drawGovernor(&$0) },
                // The sleeve climbs as the balls swing out, and closes the valve.
                HistoryPart("power.sleeve", height: 5, shift: SIMD2(0, drop - shut), glides: true) { out in
                    F.hoop(&out, spindle.x, spindle.y + shut, 3, F.brass, width: 2.4)
                }]
    }

    private func drawFlywheel(_ out: inout PrimitiveEmitter) {
        let (c, r) = wheel, rim = F.heated(F.brass, level ?? 0)
        F.cast(&out, c, r, height: 3.4)
        out.circle(.disk(c, r + 0.7), fill: F.rivetShadow, ringWidth: 4)
        out.rotating(about: c, rotor: rotor) { out in
            for i in 0..<6 {
                let a = Float(i) * .pi / 3
                for (color, width) in [(F.rivetShadow, Float(2.4)), (F.mix(F.castIron, F.brass, 0.55), 1.5)] {
                    out.line(from: c, to: .polar(c, r - 1.5, a), color: color, width: width, glow: 0)
                }
            }
        }
        out.circle(.disk(c, r), fill: rim, ringWidth: 2.5, gradient: F.lit(rim, 0.5, 0.6))
        out.circle(.disk(c, r - 0.9), fill: F.rivetShadow.opacity(0.5), ringWidth: 0.5)
        out.circle(.disk(c, 2.6), fill: F.brass, gradient: F.lit(F.brass, 0.5))
        // Crank web and pin.
        out.rotating(about: c, rotor: rotor) { out in
            for (color, width) in [(F.rivetShadow, Float(3.6)), (HistoryMovement.steel, 2.4)] {
                out.line(from: c, to: .polar(c, Self.crank, 0), color: color, width: width, glow: 0)
            }
        }
    }

    /// A point that only goes to and fro: the shadow of the crank pin on the axis of the cylinder.
    private func slide(_ out: inout PrimitiveEmitter, _ p: Point2D, color: ColorRGBA, width: Float) {
        // Seen from far away the point keeps its size. Two points hide the parts below.
        for _ in 0..<2 {
            out.spinningPoint(SIMD3(Self.crank, 0, 0), about: p, axis: SIMD3(0, 1, 0), rate: Double(rotor.rate), phase: rotor.phase,
                              focalDistance: 4000, color: color, diameter: width)
        }
    }

    private func drawPiston(_ out: inout PrimitiveEmitter) {
        let c = wheel.center, box = cylinder, steel = F.mix(HistoryMovement.steel, F.ivory, 0.25)
        // The rod is always longer than its way, so its end stays in the cylinder.
        let reach = box.x - c.x + Self.crank - 2
        for (color, width) in [(F.rivetShadow, Float(2.8)), (steel, 1.7)] {
            var x: Float = 0
            while x <= reach {
                slide(&out, Point2D(x: c.x + x, y: c.y), color: color, width: width)
                x += 1
            }
        }
        // Slotted yoke around the crank pin.
        let half = Self.crank + 1.6
        for (color, width) in [(F.rivetShadow, Float(3.8)), (F.brass, 2.8), (F.rivetShadow, 1.2)] {
            var y = -half
            while y <= half {
                slide(&out, Point2D(x: c.x, y: c.y + y), color: color, width: width)
                y += 1
            }
        }
        out.rotating(about: c, rotor: rotor) { out in
            let pin = Point2D.polar(c, Self.crank, 0)
            out.line(from: pin, to: pin, color: hot ? F.rustBright : F.ivory, width: 2.2, glow: 0)
        }
        // Cylinder with its gland and two bands.
        F.cast(&out, box, cornerRadius: 1.5, height: 3)
        F.barrel(&out, Rect2D(x: box.x - 2, y: box.midY - 2.6, width: 3, height: 5.2), F.brass)
        F.barrel(&out, box, F.heated(F.copper, level ?? 0), cornerRadius: 1.5)
        for x in [box.x + 0.4, box.maxX - 2.2] { F.barrel(&out, Rect2D(x: x, y: box.y - 0.8, width: 1.8, height: box.height + 1.6), F.brass) }
    }

    private func drawGovernor(_ out: inout PrimitiveEmitter) {
        let top = spindle, angle = Self.spread(level ?? 0), rho = Self.arm * sin(angle), drop = Self.arm * cos(angle)
        F.rod(&out, top, Point2D(x: top.x, y: frame.maxY - 5), gauge: 2)
        // Marks for 0, 25, 50, 75 and 100 % of the scale, where the sleeve stands at that power.
        for i in 0...4 {
            let y = top.y + 2 * Self.arm * cos(Self.spread(Float(i) / 4))
            out.line(from: Point2D(x: top.x + 4.4, y: y), to: Point2D(x: top.x + (i.isMultiple(of: 2) ? 7.6 : 6.4), y: y), color: i == 4 ? F.rustBright : F.parchment, width: 0.7, glow: 0)
        }
        func orbit(_ side: Float, _ radius: Float, _ y: Float, color: ColorRGBA, width: Float) {
            out.spinningPoint(SIMD3(side * radius, 0, 0), about: Point2D(x: top.x, y: y), axis: SIMD3(0, 1, 0), rate: Double(governor.rate),
                              phase: governor.phase, focalDistance: 90, color: color, diameter: width)
        }
        for side: Float in [-1, 1] {
            for i in 1..<7 {
                let t = Float(i) / 7
                orbit(side, 1 + (rho - 1) * t, top.y + drop * t, color: HistoryMovement.steel, width: 1.2)
                orbit(side, 1 + (rho - 1) * t, top.y + 2 * drop - drop * t, color: HistoryMovement.steel, width: 1.2)
            }
            orbit(side, rho, top.y + drop, color: F.rivetShadow, width: 5)
            // Points are translucent at the sides of their orbit. Two hide the spindle.
            for _ in 0..<2 { orbit(side, rho, top.y + drop, color: hot ? F.rustBright : F.brassBright, width: 4) }
        }
        F.jewel(&out, at: top, radius: 1.2)
    }

    // MARK: - 1:1 Split Caliber Dual-Organ Snapshot & Hero Renderers (Flywheel + Watt Governor)

    /// Static snapshot helper for Split Caliber closed `PWR` front face.
    /// Keeps the cast-iron bedplate, copper steam cylinder, Scotch-yoke piston, and steam pipe intact on the `pwr`
    /// leaf while cleanly lifting BOTH the rigid 6-spoked flywheel (`includeFlywheel: false`) and the right Watt
    /// centrifugal governor (`includeGovernor: false`) into the foreground (`0.00 px` Frame-0 continuity!).
    func drawStaticSnapshot(_ out: inout PrimitiveEmitter, includeFlywheel: Bool, includeGovernor: Bool, contrast: Bool = false) {
        drawBase(&out)
        let c = wheel.center, box = cylinder
        // Static horizontal steel piston rod + slotted yoke + finned copper steam cylinder
        let steel = contrast ? F.ivory : F.mix(HistoryMovement.steel, F.ivory, 0.25)
        F.rod(&out, Point2D(x: c.x + Self.crank * 0.5, y: c.y), Point2D(x: box.x + 1.0, y: c.y), gauge: 1.8, shadows: false)
        F.barrel(&out, Rect2D(x: box.x - 2, y: box.midY - 2.6, width: 3, height: 5.2), F.brass)
        F.barrel(&out, box, contrast ? F.sootCharcoal : F.heated(F.copper, level ?? 0), cornerRadius: 1.5)
        for x in [box.x + 0.4, box.maxX - 2.2] {
            F.barrel(&out, Rect2D(x: x, y: box.y - 0.8, width: 1.8, height: box.height + 1.6), F.brass)
        }
        // Governor scale marks stay on the engine backplate behind the lifting Watt governor
        let top = spindle
        for i in 0...4 {
            let y = top.y + 2 * Self.arm * cos(Self.spread(Float(i) / 4))
            out.line(from: Point2D(x: top.x + 4.4, y: y), to: Point2D(x: top.x + (i.isMultiple(of: 2) ? 7.6 : 6.4), y: y),
                     color: i == 4 && !contrast ? F.rustBright : F.parchment, width: 0.7, glow: 0)
        }
        if includeFlywheel {
            drawHeroFlywheel(&out, at: c, contrast: contrast, still: true)
        } else {
            // Recessed brass journal bearing pocket exposed as the 6-spoked flywheel lifts out!
            out.circle(.disk(c, 4.4), fill: F.rivetShadow)
            out.circle(.disk(c, 3.2), fill: contrast ? F.ivory : F.brassDark, ringWidth: 1.0)
            F.jewel(&out, at: c, radius: 1.2)
        }
        if includeGovernor {
            drawHeroGovernor(&out, top: top, contrast: contrast, still: true)
        } else {
            // Exposed vertical bevel-gear socket seat on the bedplate as the Watt governor lifts out!
            out.circle(.disk(Point2D(x: top.x, y: frame.maxY - 5.0), 2.4), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: top.x, y: frame.maxY - 5.0), 1.5), fill: contrast ? F.ivory : F.brassDark)
        }
    }

    /// Exact 1:1 rigid 6-spoked machined brass flywheel (`r = 14.4 pt`, `scale == .one`) matching `drawFlywheel`.
    func drawHeroFlywheel(_ out: inout PrimitiveEmitter, at c: Point2D, contrast: Bool, still: Bool) {
        let r = wheel.radius
        let rim = contrast ? F.ivory : F.heated(F.brass, level ?? 0)
        out.circle(.disk(c, r + 0.7), fill: F.rivetShadow, ringWidth: 4)
        let drawSpokes: (inout PrimitiveEmitter) -> Void = { em in
            for i in 0..<6 {
                let a = Float(i) * .pi / 3
                em.line(from: c, to: .polar(c, r - 1.5, a), color: F.rivetShadow, width: 2.4, glow: 0)
                em.line(from: c, to: .polar(c, r - 1.5, a),
                        color: contrast ? F.ivory : F.mix(F.castIron, F.brass, 0.55), width: 1.5, glow: 0)
            }
            // Steel crank web
            em.line(from: c, to: .polar(c, Self.crank, 0), color: F.rivetShadow, width: 3.6, glow: 0)
            em.line(from: c, to: .polar(c, Self.crank, 0), color: contrast ? F.ivory : HistoryMovement.steel, width: 2.4, glow: 0)
            let pin = Point2D.polar(c, Self.crank, 0)
            em.circle(.disk(pin, 1.3), fill: hot && !contrast ? F.rustBright : F.ivory)
        }
        if !still && rotor.isSpinning {
            out.rotating(about: c, rotor: rotor, drawSpokes)
        } else {
            drawSpokes(&out)
        }
        out.circle(.disk(c, r), fill: rim, ringWidth: 2.5, gradient: contrast ? nil : F.lit(rim, 0.5, 0.6))
        out.circle(.disk(c, r - 0.9), fill: F.rivetShadow.opacity(0.5), ringWidth: 0.5)
        out.circle(.disk(c, 2.8), fill: contrast ? F.ivory : F.brass, gradient: contrast ? nil : F.lit(F.brass, 0.5))
        F.jewel(&out, at: c, radius: 1.2)
    }

    /// Exact 1:1 rigid Watt centrifugal flyball governor (`arm = 9.5 pt`, `scale == .one`) matching `drawGovernor`.
    func drawHeroGovernor(_ out: inout PrimitiveEmitter, top: Point2D, contrast: Bool, still: Bool) {
        let angle = Self.spread(level ?? 0), rho = Self.arm * sin(angle), drop = Self.arm * cos(angle)
        let sleeveY = top.y + 2 * drop
        let botY = top.y + (frame.maxY - 5.0 - spindle.y)
        F.rod(&out, top, Point2D(x: top.x, y: botY), gauge: 2.0, shadows: false)
        F.hoop(&out, top.x, sleeveY, 3.2, contrast ? F.ivory : F.brass, light: F.brassBright, width: 2.4)
        let ballCol = contrast ? F.ivory : (hot ? F.rustBright : F.brassBright)
        if still || !rotor.isSpinning {
            for side: Float in [-1, 1] {
                let ball = Point2D(x: top.x + side * rho, y: top.y + drop)
                out.line(from: Point2D(x: top.x, y: top.y + 0.8), to: ball,
                         color: contrast ? F.ivory : HistoryMovement.steel, width: 1.2, glow: 0)
                out.line(from: ball, to: Point2D(x: top.x, y: sleeveY),
                         color: contrast ? F.ivory.opacity(0.8) : HistoryMovement.steel, width: 1.1, glow: 0)
                out.circle(.disk(ball, 2.6), fill: F.rivetShadow)
                out.circle(.disk(ball, 2.0), fill: ballCol, gradient: contrast ? nil : F.lit(ballCol, 0.45, 0.45))
            }
        } else {
            func orbit(_ side: Float, _ radius: Float, _ y: Float, color: ColorRGBA, width: Float) {
                out.spinningPoint(SIMD3(side * radius, 0, 0), about: Point2D(x: top.x, y: y), axis: SIMD3(0, 1, 0),
                                  rate: Double(governor.rate), phase: governor.phase, focalDistance: 90, color: color, diameter: width)
            }
            for side: Float in [-1, 1] {
                for i in 1..<7 {
                    let t = Float(i) / 7
                    orbit(side, 1 + (rho - 1) * t, top.y + drop * t, color: contrast ? F.ivory : HistoryMovement.steel, width: 1.2)
                    orbit(side, 1 + (rho - 1) * t, sleeveY - drop * t, color: contrast ? F.ivory : HistoryMovement.steel, width: 1.2)
                }
                orbit(side, rho, top.y + drop, color: F.rivetShadow, width: 5.0)
                for _ in 0..<2 { orbit(side, rho, top.y + drop, color: ballCol, width: 4.0) }
            }
        }
        F.jewel(&out, at: top, radius: 1.2)
    }
}
