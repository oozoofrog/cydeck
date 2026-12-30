import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The battery: mainspring barrel, chain and fusee of a table clock, seen from the side.
///
/// A clock stores its power in the spring, and winding it pulls the chain from the barrel onto the fusee. The wound part
/// of the fusee is the charge, so one length of chain is always shared between the two drums.
struct HistoryFusee: HistoryWork {
    static let turns = 6

    let frame: Rect2D
    /// Wound part of the fusee on `0...1`.
    let level: Float
    let hot: Bool
    let rotor: GPURotor
    let blurred: Bool

    /// Left part of the tile. The readings stand to the right of it.
    static let width: Float = 57

    // MARK: - Layout

    /// The two plates that hold the drums.
    var plates: (top: Float, bottom: Float) { (frame.y + 4.5, frame.maxY - 4.5) }
    var barrel: (x: Float, r: Float) { (frame.x + 17, 6.2) }
    var fuseeX: Float { frame.x + 42 }
    private var foot: Float { plates.bottom - 5 }
    private var lift: Float { foot - plates.top - 3.6 }

    /// The spring pulls hardest when it is wound, so the radius falls as `1 / torque`. This gives the fusee its hollow flank.
    static func fuseeRadius(_ turn: Float) -> Float { 1 / (1 / 7.6 + turn * (1 / 3 - 1 / 7.6)) }

    func height(_ turn: Float) -> Float { foot - turn * lift }
    /// Distance of the chain from its lowest turn.
    var chainShift: Float { -level * lift }

    /// Turns that hold chain. Together they are always `turns`.
    static func wound(_ level: Float) -> (fusee: Int, barrel: Int) {
        let fusee = Int((min(1, max(0, level)) * Float(turns)).rounded())
        return (fusee, turns - fusee)
    }

    private var chainColors: (ColorRGBA, ColorRGBA) {
        hot ? (F.mix(F.rustRed, F.rivetShadow, 0.2), F.rustBright) : (F.mix(HistoryMovement.blued, F.castIron, 0.5), F.mix(HistoryMovement.blued, F.ivory, 0.45))
    }

    // MARK: - Works

    func drawBase(_ out: inout PrimitiveEmitter) {
        let (top, bottom) = plates, a = frame.x + 3.5, b = frame.x + Self.width - 1
        for y in [top, bottom] { F.plate(&out, from: a, to: b, y: y) }
        for x in [a + 2.6, b - 2.6] { F.baluster(&out, x: x, from: top + 1.2, to: bottom - 1.2) }
    }

    var parts: [HistoryPart] {
        // The great wheel lies flat between the plates.
        [HistoryPart("power.wheel", height: 8.5, tilt: F.flat, about: wheelCenter) { drawGreatWheel(&$0) },
         HistoryPart("power.drums", height: 3) { drawDrums(&$0) },
         HistoryPart("power.chain", height: 4, shift: SIMD2(0, chainShift), glides: true) { drawChain(&$0) }]
    }

    /// The great wheel of the fusee drives the train. Its layer lies flat, so the teeth look closer together toward its two ends.
    static let wheelTeeth = 24
    static let wheelRadius: Float = 9.6
    var wheelCenter: Point2D { Point2D(x: fuseeX, y: foot + 2.6) }
    var barrelCenter: Point2D { Point2D(x: barrel.x, y: (plates.top + plates.bottom) * 0.5) }

    private func drawGreatWheel(_ out: inout PrimitiveEmitter) {
        let c = wheelCenter, r = Self.wheelRadius
        out.circle(.disk(c, r), fill: F.rivetShadow)
        if blurred {
            out.circle(.disk(c, r), fill: F.brassBright.opacity(0.5), ringWidth: 2)
        } else {
            out.rotating(about: c, rotor: rotor) { out in
                for i in 0..<Self.wheelTeeth {
                    let a = Float(i) * 2 * .pi / Float(Self.wheelTeeth)
                    out.line(from: .polar(c, r - 2.2, a), to: .polar(c, r - 0.5, a), color: F.mix(F.brassBright, F.ivory, 0.2), width: 1.4, glow: 0)
                }
            }
        }
        out.circle(.disk(c, r - 1.9), fill: F.brass)
        out.circle(.disk(c, r - 3.4), fill: F.brassDark)
    }

    private func drawDrums(_ out: inout PrimitiveEmitter) {
        let wound = Self.wound(level), n = Float(Self.turns), (top, bottom) = plates, width = lift / n + 0.5
        for x in [barrel.x, fuseeX] {
            F.rod(&out, Point2D(x: x, y: top + 1), Point2D(x: x, y: bottom - 1), gauge: 2.2)
        }
        // Barrel: the chain left on it lies above the running turn.
        let b = barrel
        F.hoop(&out, b.x, foot + 1.7, b.r + 1.5, F.brass, width: 2.4)
        for i in 0..<Self.turns {
            let y = height((Float(i) + 0.5) / n)
            if i >= wound.fusee { F.hoop(&out, b.x, y, b.r + 0.5, chainColors.0, light: chainColors.1, width: width, links: true) }
            else { F.hoop(&out, b.x, y, b.r, F.walnut, light: F.copper, width: width) }
        }
        F.lid(&out, b.x, height(1) - 0.6, b.r + 0.9)
        // Fusee: bare grooves above the running turn.
        for i in 0..<Self.turns {
            let turn = (Float(i) + 0.5) / n, y = height(turn), r = Self.fuseeRadius(turn)
            if i < wound.fusee { F.hoop(&out, fuseeX, y, r + 0.6, chainColors.0, light: chainColors.1, width: width, links: true) }
            else { F.hoop(&out, fuseeX, y, r, F.brassDark, light: F.brassBright, width: width - 0.6) }
        }
        F.lid(&out, fuseeX, height(1) - 0.6, Self.fuseeRadius(1) + 0.9)
        stopWork(&out)
    }

    /// The last turn of the chain lifts the stop iron into the beak of the fusee.
    private func stopWork(_ out: inout PrimitiveEmitter) {
        let engaged = level >= 0.97, pivot = Point2D(x: fuseeX + 9.5, y: plates.top + 1.6)
        let tip = Point2D(x: fuseeX + (engaged ? 2.2 : 5), y: height(1) + (engaged ? -0.8 : 2.4))
        for (color, width) in [(F.rivetShadow, Float(2)), (engaged ? F.verdigrisBright : HistoryMovement.steel, 1.1)] {
            out.line(from: pivot, to: tip, color: color, width: width, glow: 0)
        }
        F.rivet(&out, at: pivot, radius: 0.9, cap: F.brass)
    }

    /// The free run of the chain at its lowest turn. `chainShift` lifts its layer.
    private func drawChain(_ out: inout PrimitiveEmitter) {
        let r = Self.fuseeRadius(level), y = height(0)
        let a = Point2D(x: barrel.x, y: y + (barrel.r + 0.5) * F.sag), b = Point2D(x: fuseeX, y: y + r * F.sag)
        F.cast(&out, [a, b], width: 1.6, height: 2)
        for (color, width) in [(F.rivetShadow, Float(2.9)), (chainColors.0, 2)] { out.line(from: a, to: b, color: color, width: width, glow: 0) }
        let pitch: Float = 1.9, count = Int((b.x - a.x) / pitch)
        for i in 0...count {
            let x = a.x + Float(i) * pitch, t = (x - a.x) / (b.x - a.x)
            let p = Point2D(x: x, y: a.y + (b.y - a.y) * t - 0.2)
            out.line(from: p, to: Point2D(x: p.x + 0.9, y: p.y), color: chainColors.1, width: 0.8, glow: 0)
        }
    }

    // MARK: - 1:1 Split Caliber Laptop `BAT` Snapshot & Dual-Organ Renderers (Great Wheel + Mainspring Barrel)

    func drawStaticSnapshot(_ out: inout PrimitiveEmitter, includeGreatWheel: Bool, includeBarrel: Bool, contrast: Bool = false) {
        drawBase(&out)
        let (top, bottom) = plates
        if includeGreatWheel {
            drawHeroGreatWheel(&out, at: wheelCenter, contrast: contrast, still: true)
        }
        if includeBarrel {
            drawDrums(&out)
            var shifted = PrimitiveEmitter(bounds: out.bounds)
            drawChain(&shifted)
            out.emitTranslated(shifted, dx: 0, dy: chainShift)
        } else {
            // Keep the right fusee cone & stop-work seated on the `pwr` leaf while the left mainspring barrel
            // and bottom great wheel lift cleanly into the foreground!
            let wound = Self.wound(level), n = Float(Self.turns), width = lift / n + 0.5
            F.rod(&out, Point2D(x: fuseeX, y: top + 1), Point2D(x: fuseeX, y: bottom - 1), gauge: 2.2, shadows: false)
            for i in 0..<Self.turns {
                let turn = (Float(i) + 0.5) / n, y = height(turn), r = Self.fuseeRadius(turn)
                if i < wound.fusee {
                    F.hoop(&out, fuseeX, y, r + 0.6, contrast ? F.ivory : chainColors.0, light: chainColors.1, width: width, links: true)
                } else {
                    F.hoop(&out, fuseeX, y, r, contrast ? F.sootCharcoal : F.brassDark, light: F.brassBright, width: width - 0.6)
                }
            }
            F.lid(&out, fuseeX, height(1) - 0.6, Self.fuseeRadius(1) + 0.9)
            stopWork(&out)
        }
    }

    /// Exact 1:1 rigid 24-tooth brass Fusee Great Wheel (`r = 9.6 pt`, `scale == .one`).
    func drawHeroGreatWheel(_ out: inout PrimitiveEmitter, at c: Point2D, contrast: Bool, still: Bool) {
        let r = Self.wheelRadius
        out.circle(.disk(c, r + 0.8), fill: F.rivetShadow)
        let drawTeeth: (inout PrimitiveEmitter) -> Void = { em in
            for i in 0..<Self.wheelTeeth {
                let a = Float(i) * 2 * .pi / Float(Self.wheelTeeth)
                em.line(from: .polar(c, r - 2.2, a), to: .polar(c, r - 0.2, a),
                        color: contrast ? F.ivory : F.mix(F.brassBright, F.ivory, 0.2), width: 1.4, glow: 0)
            }
        }
        if !still && rotor.isSpinning {
            out.rotating(about: c, rotor: rotor, drawTeeth)
        } else {
            drawTeeth(&out)
        }
        out.circle(.disk(c, r - 1.9), fill: contrast ? F.sootCharcoal : F.brass)
        out.circle(.disk(c, r - 3.4), fill: contrast ? F.ivory : F.brassDark)
        F.jewel(&out, at: c, radius: 1.3)
    }

    /// Exact 1:1 rigid Mainspring Barrel drum (`r = 6.2 pt`, `scale == .one`) lifting coaxially into the opened barrel arbor.
    func drawHeroBarrel(_ out: inout PrimitiveEmitter, contrast: Bool) {
        let wound = Self.wound(level), n = Float(Self.turns), (top, bottom) = plates, width = lift / n + 0.5
        let b = barrel
        F.rod(&out, Point2D(x: b.x, y: top + 1), Point2D(x: b.x, y: bottom - 1), gauge: 2.2, shadows: false)
        F.hoop(&out, b.x, foot + 1.7, b.r + 1.5, contrast ? F.ivory : F.brass, width: 2.4)
        for i in 0..<Self.turns {
            let y = height((Float(i) + 0.5) / n)
            if i >= wound.fusee {
                F.hoop(&out, b.x, y, b.r + 0.5, contrast ? F.ivory : chainColors.0, light: chainColors.1, width: width, links: true)
            } else {
                F.hoop(&out, b.x, y, b.r, contrast ? F.sootCharcoal : F.walnut, light: F.copper, width: width)
            }
        }
        F.lid(&out, b.x, height(1) - 0.6, b.r + 0.9)
    }
}
