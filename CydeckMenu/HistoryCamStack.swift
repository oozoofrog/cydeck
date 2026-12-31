import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The memory: a Babbage–Zuse 8-bank slotted mechanical memory magazine (`HistoryCamStack`).
///
/// Computer RAM is represented as a fixed-capacity 8-slot cast-iron & brass magazine aligned 1-to-1 with the
/// 8 horizontal `MEM ↔ CPU` bus pins:
/// - **Occupied slots** (`0..<complete(level)`): machined horizontal brass/bronze sliding memory slugs pushed
///   rightward through the slotted bus wall to engage the `CPU` bus rail, engraved with fine page-allocation notches.
/// - **Free slots** (`complete(level)..<8`): dark recessed empty magazine channels exposing the horizontal shelf rails.
/// - **Memory pressure**: a pressure-colored 3D helical compression spring (`verdigris → amber → crimson`) presses a
///   bolted headroom clamp down onto the occupied stack.
/// - **Address selector**: a live rotating 12-tooth brass address-index wheel (`r = 8.4 pt`) and slotted-bushing
///   lead-screw shuttle ride at the active allocation watermark, forming the exact Hero Organ of the opened `MEM` bay.
struct HistoryCamStack: Sendable {
    static let cams = 8
    /// Rigid outer radius of the brass address-selector wheel (shared 1:1 by Main Panel & Split Caliber Hero Organ).
    static let pressWheelRadius: Float = 6.2

    let frame: Rect2D
    /// Fraction of physical RAM banks currently occupied (`0...1`).
    let level: Float
    let hot: Bool
    /// `nil` when the sample does not carry the memory pressure.
    let pressure: Double?
    let rotor: GPURotor

    // MARK: - Layout

    static let textHeight: Float = 13
    /// Plate of the name and the figure.
    var plate: Rect2D { Rect2D(x: frame.x + 2, y: frame.maxY - Self.textHeight - 0.4, width: frame.width - 4, height: 11) }
    /// Top bolted magazine head bolster Y.
    var top: Float { frame.y + 6.5 }
    /// Bottom bolted magazine floor bolster Y.
    var bottom: Float { frame.maxY - Self.textHeight - 2.5 }
    /// Left notched address rack wall X.
    var leftColX: Float { frame.x + 4.8 }
    /// Right slotted bus-coupler wall X (8 contact apertures directly facing `CPU`'s 8 horizontal bus pins).
    var rightColX: Float { frame.maxX - 11.4 }
    /// Central vertical compression-clamp & index-wheel guide arbor X.
    var shaftX: Float { (leftColX + rightColX) * 0.5 }
    /// Right vertical threaded lead-screw address selector shaft X.
    var postX: Float { frame.maxX - 6.6 }
    /// Lowest resting Y of the horizontal headroom clamp jaw (sits directly on top of the highest occupied bank).
    var foot: Float { bottom - 4.5 }
    /// Full 8-bank vertical travel leaving dedicated headroom above the clamp jaw for the wheel saddle & spring.
    var travel: Float { foot - top - 20.0 }
    var shift: Float { -min(1, max(0, level)) * travel }
    /// Vertical offset from the horizontal clamp jaw to the wheel saddle hub (wheel sits cleanly ABOVE clamp jaw,
    /// NEVER colliding with occupied bank bars below or spring coils above!).
    static let wheelAboveJaw: Float = 6.8
    /// Current live center of the rotating brass address-selector wheel (exact origin for Split Caliber hero lift).
    var liveWheelCenter: Point2D { Point2D(x: shaftX, y: foot + shift - Self.wheelAboveJaw) }
    private var springTop: Float { top + 2.6 }
    private var springBottomAtRest: Float { foot - Self.wheelAboveJaw - Self.pressWheelRadius - 1.2 }
    private var springLength: Float { max(6, springBottomAtRest - springTop) }
    /// The headroom compression spring always sits strictly ABOVE the wheel saddle with zero coil-wheel overlap.
    var springScale: Float { max(0.08, (springLength + shift) / springLength) }

    /// Number of occupied address banks (`0...8`) sitting below the headroom clamp.
    static func complete(_ level: Float) -> Int { Int(min(1, max(0, level)) * Float(cams)) }
    private static let metals = [F.amberWarm, F.copper, F.brass, F.verdigris]

    // MARK: - Works

    func drawBase(_ out: inout PrimitiveEmitter) {
        let cageL = leftColX - 2.0
        let cageR = rightColX + 2.0
        let cageW = cageR - cageL

        // 1. Dark recessed fixed-capacity magazine interior chamber
        let cavity = Rect2D(x: leftColX + 1.0, y: top + 2.2,
                            width: max(6, rightColX - leftColX - 2.0),
                            height: max(6, bottom - top - 4.4))
        out.roundedRect(cavity, fill: F.rivetShadow, cornerRadius: 1.0)

        // 2. Fixed 8-bank horizontal address shelf rails (always visible in free slots so headroom is readable!)
        let pitch = travel / Float(Self.cams)
        let occupied = Self.complete(level)
        for i in 0..<Self.cams {
            let bayBot = foot - Float(i) * pitch + 0.6
            let bayH = max(2.4, pitch - 0.75)
            let bayY = bayBot - bayH
            let midY = bayY + bayH * 0.5

            // Horizontal dark shelf divider & left rack address tick
            out.line(from: Point2D(x: leftColX + 1.2, y: bayBot + 0.2),
                     to: Point2D(x: rightColX - 1.2, y: bayBot + 0.2),
                     color: F.castIron.opacity(0.9), width: 0.55, glow: 0)
            // Left address rack index tooth
            out.line(from: Point2D(x: leftColX + 1.1, y: midY),
                     to: Point2D(x: leftColX + 2.5, y: midY),
                     color: F.brass.opacity(0.6), width: 0.75, glow: 0)
            // Right bus-wall port recess facing the 8 `MEM ↔ CPU` pins
            out.roundedRect(Rect2D(x: rightColX - 1.0, y: midY - 0.95, width: 2.2, height: 1.9),
                            fill: F.rivetShadow, cornerRadius: 0.3)

            if i < occupied {
                // OCCUPIED BANK: Machined Zuse sliding brass/bronze memory cartridge slid RIGHTWARD into bus port!
                let slugX = leftColX + 2.6
                let slugW = max(8, (rightColX - slugX) - 0.9)
                let slug = Rect2D(x: slugX, y: bayY, width: slugW, height: bayH)
                let metal = F.heated(Self.metals[i % Self.metals.count], level * 0.30)
                out.roundedRect(slug.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.85)
                F.barrel(&out, slug, metal, cornerRadius: 0.75)
                // Engraved vertical page-allocation notches across the cartridge face
                for n in 1...3 {
                    let nx = slug.x + slug.width * Float(n) / 4.0
                    out.line(from: Point2D(x: nx, y: slug.y + 0.5), to: Point2D(x: nx, y: slug.maxY - 0.5),
                             color: F.rivetShadow.opacity(0.65), width: 0.55, glow: 0)
                }
                // Crisp specular top bevel
                out.line(from: Point2D(x: slug.x + 0.8, y: slug.y + 0.45),
                         to: Point2D(x: slug.maxX - 0.8, y: slug.y + 0.45),
                         color: F.mix(metal, F.ivory, 0.62), width: 0.55, glow: 0)
                // Gleaming brass bus-contact tongue seated INTO right bus wall toward `CPU`!
                out.line(from: Point2D(x: slug.maxX, y: midY), to: Point2D(x: rightColX + 2.3, y: midY),
                         color: F.brassBright, width: 1.45, glow: 0)
            } else {
                // FREE BANK: Exposed recessed shelf guide slot (clearly shows unallocated memory headroom!)
                out.line(from: Point2D(x: leftColX + 2.8, y: midY),
                         to: Point2D(x: rightColX - 2.4, y: midY),
                         color: F.brassDark.opacity(0.38), width: 0.65, glow: 0)
            }
        }

        // 3. Left notched brass address rack rail & right slotted cast-iron bus wall
        drawRackWall(&out, x: leftColX, from: top + 2.0, to: bottom - 2.0, notchedLeft: true)
        drawRackWall(&out, x: rightColX, from: top + 2.0, to: bottom - 2.0, notchedLeft: false)
        // Central steel clamp guide rod
        F.rod(&out, Point2D(x: shaftX, y: frame.y + 2.0), Point2D(x: shaftX, y: bottom + 1.2), gauge: 1.8, shadows: false)

        // 4. Right vertical threaded lead-screw address selector shaft + 0..10 capacity ticks
        F.rod(&out, Point2D(x: postX, y: top + 0.5), Point2D(x: postX, y: bottom - 0.5), gauge: 1.7, shadows: false)
        for i in 0...10 {
            let y = foot - travel * Float(i) / 10
            out.line(from: Point2D(x: postX + 1.6, y: y),
                     to: Point2D(x: postX + (i.isMultiple(of: 5) ? 4.5 : 3.2), y: y),
                     color: i >= 8 ? F.rustBright : F.ivory.opacity(0.85), width: i.isMultiple(of: 5) ? 0.85 : 0.65, glow: 0)
        }

        // 5. Bolted cast-iron top magazine crosshead + lead-screw tension cap + bottom magazine floor
        let crosshead = Rect2D(x: cageL, y: top - 2.3, width: cageW, height: 4.6)
        out.chamferRect(crosshead.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(crosshead, cut: 0.8, fill: F.castIron, border: F.brass, borderWidth: 0.65,
                        gradient: F.lit(F.castIron, 0.25, 0.48))
        F.barrel(&out, Rect2D(x: shaftX - 5.8, y: frame.y + 1.4, width: 11.6, height: 2.8), F.brassBright, cornerRadius: 0.5)
        F.jewel(&out, at: Point2D(x: shaftX, y: top), radius: 1.15)

        let floor = Rect2D(x: cageL, y: bottom - 2.3, width: cageW, height: 4.6)
        out.chamferRect(floor.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(floor, cut: 0.8, fill: F.castIron, border: F.brass, borderWidth: 0.65,
                        gradient: F.lit(F.castIron, 0.22, 0.50))
        for rx in [leftColX, rightColX] {
            F.rivet(&out, at: Point2D(x: rx, y: top), radius: 0.95, cap: F.brassBright)
            F.rivet(&out, at: Point2D(x: rx, y: bottom), radius: 0.95, cap: F.brassBright)
        }
    }

    /// Static snapshot helper used by Split Caliber closed front face (`includeWheel: false` lifts the Hero wheel!).
    func drawStaticSnapshot(_ out: inout PrimitiveEmitter, includeWheel: Bool) {
        drawBase(&out)
        drawSpringCompressed(&out)
        drawFingerAt(&out, y: foot + shift)
        if includeWheel {
            drawPressWheel(&out, at: liveWheelCenter, radius: Self.pressWheelRadius, rotating: false)
        }
    }

    var parts: [HistoryPart] {
        let wheelPivot = Point2D(x: shaftX, y: foot - Self.wheelAboveJaw)
        let lift = SIMD2(0, shift)
        return [
            HistoryPart("memory.spring", height: 2.5, stretch: springScale, about: Point2D(x: shaftX, y: springTop), glides: true) { drawSpring(&$0) },
            HistoryPart("memory.finger", height: 5, shift: lift, glides: true) { drawFingerAt(&$0, y: foot) },
            HistoryPart("memory.cam", height: 9, shift: lift, about: wheelPivot, glides: true) { drawPressWheel(&$0, at: wheelPivot, radius: Self.pressWheelRadius, rotating: true) }
        ]
    }

    var springColor: ColorRGBA {
        guard let pressure else { return F.verdigrisBright }
        return pressure >= 0.9 ? F.rustBright : pressure >= 0.4 ? F.amberWarm : F.verdigrisBright
    }

    private func drawSpring(_ out: inout PrimitiveEmitter) {
        // A pressed spring is squeezed. The clip keeps its smoothed edges from running out sideways (`F.squeezedBar`).
        out.translated(by: Point2D(x: 0, y: 0), clip: Rect2D(x: shaftX - 5.7, y: springTop - 100, width: 11.4, height: springLength + 200)) {
            drawHelicalSpring(&$0, from: springTop, to: springTop + springLength)
        }
    }

    private func drawSpringCompressed(_ out: inout PrimitiveEmitter) {
        let bottomY = max(springTop + 2.4, springTop + springLength * springScale)
        drawHelicalSpring(&out, from: springTop, to: bottomY)
    }

    private func drawHelicalSpring(_ out: inout PrimitiveEmitter, from y0: Float, to y1: Float) {
        let turns = 5
        let pitch = max(0.75, (y1 - y0) / Float(turns))
        let half: Float = 4.6
        for i in 0..<turns {
            let y = y0 + Float(i) * pitch
            let a = Point2D(x: shaftX + half, y: y)
            let b = Point2D(x: shaftX - half, y: y + pitch * 0.42)
            let c = Point2D(x: shaftX + half, y: y + pitch)
            out.line(from: a, to: b, color: F.mix(springColor, F.rivetShadow, 0.62), width: 1.0, glow: 0)
            out.line(from: b, to: c, color: F.rivetShadow, width: 2.1, glow: 0)
            out.line(from: b, to: c, color: springColor, width: 1.25, glow: 0)
        }
    }

    /// Front-facing machined 12-tooth brass address-selector index wheel (`r = 6.2 pt`).
    /// Identical rigid Hero Organ that lifts off the Main Panel clamp saddle onto the toothed transfer rail!
    func drawPressWheel(_ out: inout PrimitiveEmitter, at c: Point2D, radius r: Float, rotating: Bool) {
        let rimColor = springColor
        let drawBody: (inout PrimitiveEmitter) -> Void = { emitter in
            for i in 0..<12 {
                let a = Float(i) * (2 * .pi / 12.0)
                emitter.line(from: .polar(c, r - 0.4, a), to: .polar(c, r + 1.15, a),
                             color: F.rivetShadow, width: 1.55, glow: 0)
                emitter.line(from: .polar(c, r - 0.15, a), to: .polar(c, r + 0.95, a),
                             color: F.brassBright, width: 0.8, glow: 0)
            }
            emitter.circle(.disk(c, r + 0.4), fill: F.rivetShadow)
            emitter.circle(.disk(c, r), fill: F.castIron, gradient: F.lit(F.castIron, 0.35, 0.50))
            emitter.circle(.disk(c, r * 0.72), fill: F.brass, gradient: F.lit(F.brass, 0.44, 0.50))
            emitter.circle(.disk(c, r * 0.38), fill: F.rivetShadow)
            for k in 0..<4 {
                let a = Float(k) * (.pi / 2)
                emitter.line(from: .polar(c, 1.6, a), to: .polar(c, r - 0.9, a),
                             color: F.ivory.opacity(0.82), width: 1.05, glow: 0)
            }
            emitter.circle(.disk(c, r), fill: rimColor, ringWidth: 1.35)
            F.jewel(&emitter, at: c, radius: 1.35)
        }
        if rotating {
            out.rotating(about: c, rotor: rotor, drawBody)
        } else {
            drawBody(&out)
        }
    }

    /// Horizontal headroom clamp jaw + cast-iron wheel bearing saddle (top anvil pad catches spring!) +
    /// slotted bus-wall guide bushing + lead-screw address shuttle pointer.
    private func drawFingerAt(_ out: inout PrimitiveEmitter, y: Float) {
        let wheelY = y - Self.wheelAboveJaw
        let saddleR = Self.pressWheelRadius + 1.25

        // Cast-iron wheel bearing saddle cradling the 12-tooth wheel ABOVE the clamp jaw, with flat top spring-anvil pad
        let anvilPad = Rect2D(x: shaftX - 6.2, y: wheelY - saddleR - 1.1, width: 12.4, height: 2.0)
        F.barrel(&out, anvilPad, F.brass, cornerRadius: 0.45)
        out.circle(.disk(Point2D(x: shaftX, y: wheelY), saddleR), fill: F.castIron)
        out.circle(.disk(Point2D(x: shaftX, y: wheelY), saddleR), fill: F.brassDark, ringWidth: 0.75)

        // Horizontal headroom clamp jaw spanning across the magazine directly on top of the highest occupied slug
        let jaw = Rect2D(x: leftColX + 1.6, y: y - 1.4, width: max(6, rightColX - leftColX - 3.2), height: 2.8)
        F.barrel(&out, jaw, F.castIron, cornerRadius: 0.5)
        out.line(from: Point2D(x: jaw.x + 1, y: jaw.y + 0.5), to: Point2D(x: jaw.maxX - 1, y: jaw.y + 0.5),
                 color: springColor, width: 0.85, glow: 0)

        // Slotted bronze guide bushing seated cleanly ON `rightColX`
        F.barrel(&out, Rect2D(x: rightColX - 1.9, y: y - 2.0, width: 3.8, height: 4.0), F.brassBright, cornerRadius: 0.5)
        out.roundedRect(Rect2D(x: rightColX - 1.0, y: y - 0.65, width: 2.0, height: 1.3), fill: F.rivetShadow, cornerRadius: 0.3)

        // Lead-screw address shuttle carriage on `postX` + scale needle
        let carriagePt = Point2D(x: postX, y: y)
        out.line(from: Point2D(x: rightColX + 1.4, y: y), to: carriagePt, color: F.rivetShadow, width: 2.1, glow: 0)
        out.line(from: Point2D(x: rightColX + 1.4, y: y), to: carriagePt, color: F.brassBright, width: 1.05, glow: 0)
        out.roundedRect(Rect2D(x: postX - 2.3, y: y - 2.3, width: 4.6, height: 4.6),
                        fill: F.castIron, cornerRadius: 0.7, border: F.brassBright, borderWidth: 0.65)
        F.jewel(&out, at: carriagePt, radius: 1.1)
        out.line(from: Point2D(x: postX + 2.0, y: y), to: Point2D(x: postX + 4.8, y: y),
                 color: hot ? F.rustBright : F.ivory, width: 1.15, glow: 0)
    }

    private func drawRackWall(_ out: inout PrimitiveEmitter, x: Float, from y0: Float, to y1: Float, notchedLeft: Bool) {
        guard y1 > y0 + 2 else { return }
        out.line(from: Point2D(x: x, y: y0), to: Point2D(x: x, y: y1), color: F.rivetShadow, width: 3.4, glow: 0)
        out.line(from: Point2D(x: x, y: y0), to: Point2D(x: x, y: y1), color: F.castIron, width: 2.4, glow: 0)
        let edgeDx: Float = notchedLeft ? -0.55 : 0.55
        out.line(from: Point2D(x: x + edgeDx, y: y0), to: Point2D(x: x + edgeDx, y: y1), color: F.brass, width: 0.9, glow: 0)
    }
}
