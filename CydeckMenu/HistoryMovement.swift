import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry
private typealias D = HistoryCoreDial

/// The watch movement of one core. Two ivory rings print the load, and the mainspring winds with it. A balance, a
/// pallet fork and an escape wheel keep the train in step. At `100 %` the fork lets go and everything runs away.
/// Every part is drawn at rest. `HistoryMovementDrive` turns the parts that have a layer of their own.
struct HistoryMovement: Equatable, Sendable {
    /// Parts with their own layer, in paint order.
    enum Part: String, CaseIterable, Sendable { case balance, escape, fork, units, tens }

    struct Arbor: Equatable, Sendable { let x: Float, y: Float, r: Float }

    let center: SIMD2<Float>
    let isP: Bool
    let percent: Double
    let gait: HistoryPace.Gait
    let trains: HistoryTrains
    let contrast: Bool
    let barrel, balance, escape, fork, fourth, third: Arbor
    let extras: [Arbor]
    private let wide: Bool

    static let blued = RGB(hex: 0x4A6C9B).rgba, steel = RGB(hex: 0x9C968A).rgba
    static let escapeTeeth = 15
    /// Swing of the fork between its two banking pins, to each side.
    static let forkSwing: Float = 0.13

    init(slot: CGRect, isP: Bool, percent: Double, rotor: CGRect?, gait: HistoryPace.Gait, trains: HistoryTrains, contrast: Bool = false) {
        let center = D.center(in: slot, isP: isP, rotor: rotor)
        (self.center, self.isP, self.percent, self.gait, self.trains, self.contrast, wide) = (center, isP, percent, gait, trains, contrast, rotor == nil)
        // The outer side mirrors between P and E. The dial does not.
        func at(_ x: Float, _ y: Float, _ r: Float) -> Arbor { Arbor(x: center.x + (isP ? x : -x), y: center.y + y, r: r) }
        if rotor == nil {
            // Without fans the movement lies beside the dial.
            (barrel, balance, escape) = (at(-35.5, 3, 13.5), at(-76, -2, 12.5), at(-53, -9.5, 7.5))
            (fork, fourth, third) = (at(-60.5, -3.2, 1.6), at(-52, 13, 6), at(24.5, 17, 7))
            extras = [at(-64.52, 15.66, 6.8), at(-27, -15.5, 6.5), at(19, -21, 7)]
        } else {
            (barrel, balance, escape) = (at(-22, 25.5, 13), at(-23, -27.5, 12.5), at(3.5, -31.5, 8))
            (fork, fourth, third) = (at(-5.2, -36, 1.6), at(-29.5, -1, 7), at(11, 29, 8.6))
            extras = [at(17.5, -25.5, 7), at(-3.73, 32.32, 6.5), at(-32.23, 10.69, 5), at(-31.58, -12.82, 5)]
        }
    }

    var reading: HistoryCoreDial.Reading? { D.Reading(percent: percent) }
    /// The drive rod to the CPU tile leaves the train here.
    var outlet: Point2D { point(third) }
    var wheels: [Arbor] { [barrel, balance, escape, fourth, third] + extras }
    /// The way of the load around the dial. It enters at the drive rod.
    var stations: [Arbor] {
        wide ? [third, barrel, fourth, extras[0], balance, escape, extras[1], extras[2]]
            : [third, extras[1], barrel, extras[2], fourth, extras[3], balance, escape, extras[0]]
    }
    private var load: Float { Float(min(1, max(0, percent / 100))) }
    /// Light behind a wheel on `0...1`. The wheels light up one after the other, so their number is the load.
    func light(_ w: Arbor) -> Float {
        guard let i = stations.firstIndex(of: w) else { return 0 }
        return min(1, max(0, load * Float(stations.count) - Float(i)))
    }
    private func lit(_ metal: ColorRGBA, _ w: Arbor) -> ColorRGBA { F.mix(F.mix(metal, F.rivetShadow, 0.3 * (1 - light(w))), fire, 0.8 * light(w)) }
    /// Brass is the color of half load, so the fire starts above it.
    private var fire: ColorRGBA { F.glow(0.35 + 0.65 * load) }

    var name: String { isP ? "P" : "E" }
    private var isHot: Bool { percent >= 78 }
    private var alloy: ColorRGBA { isP ? F.brass : F.verdigris }
    private var dim: ColorRGBA { RGB(hex: isP ? 0x8A6C41 : 0x2F6148).rgba }
    var axle: Point2D { Point2D(x: center.x, y: center.y) }
    private var unitsAxle: Point2D { Point2D(x: center.x + D.eccentricity, y: center.y) }

    // MARK: - Layers

    /// Resting pose of a layer in radians or, for a released fork, points.
    struct Pose: Equatable, Sendable {
        let id: String
        let pivot: Point2D
        var angle: Float = 0
        /// Offset of a part that has let go, and its height above the plate.
        var shift = SIMD3<Float>.zero
    }

    func pose(_ part: Part) -> Pose {
        let id = HistoryMovementDrive.prefix + name + "." + part.rawValue + (gait == .runaway ? HistoryMovementDrive.run : "")
        let digits = digits
        switch part {
        case .balance: return Pose(id: id, pivot: point(balance), shift: SIMD3(0, 0, 3))
        case .escape: return Pose(id: id, pivot: point(escape), shift: SIMD3(0, 0, 2))
        case .fork:
            // Swiss lever fork sits at z = 2.5 between the escape wheel (2.0) and balance wheel (3.0) to engage the impulse roller.
            guard gait == .runaway else { return Pose(id: id, pivot: point(fork), shift: SIMD3(0, 0, 2.5)) }
            let away = simd_normalize(SIMD2(fork.x - escape.x, fork.y - escape.y)) * 3.6
            return Pose(id: id, pivot: point(fork), shift: SIMD3(away, 2.5))
        case .units: return Pose(id: id, pivot: unitsAxle, angle: D.rest(digits.units), shift: SIMD3(0, 0, 7.8))
        case .tens: return Pose(id: id, pivot: axle, angle: D.rest(digits.tens), shift: SIMD3(0, 0, 8.3))
        }
    }

    /// `100 %` has no digits, so both wheels rest at zero.
    private var digits: (tens: Int, units: Int) {
        guard case let .number(tens, units) = reading else { return (0, 0) }
        return (tens, units)
    }

    // MARK: - Tools

    private func point(_ a: Arbor) -> Point2D { Point2D(x: a.x, y: a.y) }

    /// One wheel of the work train. Its body and its cap lie still. Its spokes turn in a layer of their own.
    struct Gear {
        let arbor: Arbor
        let metal: ColorRGBA
        let spokes: Int
        let forward: Bool
    }

    /// In paint order. The spin alternates along the `z = 0` work chain, mirrored identically on P and E.
    var gears: [Gear] {
        [Gear(arbor: third, metal: alloy, spokes: 4, forward: isP),
         Gear(arbor: fourth, metal: dim, spokes: 3, forward: wide != isP)]
            + extras.enumerated().map { Gear(arbor: $1, metal: dim, spokes: 3, forward: ($0 == 0) == isP) }
            + [Gear(arbor: barrel, metal: alloy, spokes: 0, forward: isP)]
    }

    private func teeth(_ w: Arbor) -> Int {
        let count = 2 * .pi * w.r / HistoryCaliber.Wheel.pitch
        return Int(w == barrel ? count.rounded() : count)
    }

    /// Shadow, web and the light on them. They do not turn.
    func drawBody(_ out: inout PrimitiveEmitter, _ gear: Gear) {
        let w = gear.arbor, c = point(w), color = lit(gear.metal, w)
        F.cast(&out, c, w.r, height: w == barrel ? 3.5 : 2.5)
        if gait == .runaway { out.circle(.disk(c, w.r), fill: color.opacity(0.45), ringWidth: w == barrel ? 2 : w.r * 0.2) }
        if w == barrel {
            out.circle(.disk(c, w.r - 1.6), fill: color, gradient: F.lit(color, 0.4))
            out.circle(.disk(c, w.r - 2.7), fill: F.rivetShadow, gradient: F.hollow(F.rivetShadow, 0.6))
        } else {
            out.circle(.disk(c, w.r * 0.84), fill: color, ringWidth: max(1.1, w.r * 0.17), gradient: F.lit(color))
        }
    }

    /// Teeth and spokes. The teeth end at the rim of the web.
    func drawSpokes(_ out: inout PrimitiveEmitter, _ gear: Gear) {
        let w = gear.arbor, c = point(w), color = lit(gear.metal, w), teeth = teeth(w)
        out.rotating(about: c, rotor: trains.rotor(isP ? .p : .e, teeth: teeth, forward: gear.forward)) { out in
            for i in 0..<(gait == .runaway ? 0 : teeth) {
                let a = Float(i) * 2 * .pi / Float(teeth)
                out.line(from: .polar(c, w == barrel ? w.r - 1.2 : w.r * 0.88, a), to: .polar(c, w.r - 0.5, a), color: color,
                         width: w == barrel ? 1.5 : w.r * 2.3 / Float(teeth), glow: 0)
            }
            guard w != barrel else {
                // The spring holds its ratchet tension until runaway lets it uncoil.
                if gait == .runaway { drawSpring(&out) }
                return
            }
            for i in 0..<gear.spokes {
                out.line(from: c, to: .polar(c, w.r * 0.72, Float(i) * 2 * .pi / Float(gear.spokes)), color: color, width: max(0.9, w.r * 0.11), glow: 0)
            }
            for i in 0..<8 { out.line(from: c, to: .polar(c, w.r * 0.46, Float(i) * .pi / 4), color: pinion(w), width: 1, glow: 0) }
        }
    }

    func drawCap(_ out: inout PrimitiveEmitter, _ gear: Gear) {
        let w = gear.arbor, c = point(w), pinion = pinion(w)
        guard w != barrel else {
            if gait != .runaway { drawSpring(&out) }
            return
        }
        out.circle(.disk(c, w.r * 0.36), fill: pinion, gradient: F.lit(pinion, 0.4))
        F.jewel(&out, at: c, radius: w.r > 6.5 ? 1.2 : 0.9)
    }

    private func pinion(_ w: Arbor) -> ColorRGBA { w == third ? F.brassBright : F.brass }

    private func spiral(_ out: inout PrimitiveEmitter, _ c: Point2D, from inner: Float, to outer: Float, turns: Float, phase: Float,
                        color: ColorRGBA, width: Float) {
        let n = Int(turns * 16)
        let points = (0...n).map { Point2D.polar(c, inner + (outer - inner) * Float($0) / Float(n), phase + Float($0) * .pi / 8) }
        out.polyline(points, color: color, width: width, glow: 0)
    }

    /// Coplanar (`z = 0`) opposing-spin gear-to-gear meshing nips of this core's work train (ADR 0017).
    /// Excludes elevated `z = 8.3` `tens` ring and `z = 2` constant-beat `escape` wheel so sparks never jump Z planes.
    var meshPoints: [HistoryGearMesh] {
        // Each tuple encodes (wheelA, wheelB, baseForwardOfA on P-core). Effective spin mirrors cleanly on E-core.
        let pairs: [(Arbor, Arbor, Bool)] = wide
            ? [(barrel, fourth, true), (fourth, extras[0], false), (barrel, extras[1], true)]
            : [(third, extras[1], true), (barrel, extras[1], true), (barrel, extras[2], true),
               (fourth, extras[2], true), (fourth, extras[3], true)]
        return pairs.enumerated().compactMap { idx, pair in
            let (a, b, baseForward) = pair
            let dx = b.x - a.x, dy = b.y - a.y, dist = hypot(dx, dy)
            guard dist > 1 else { return nil }
            let ratio = a.r / (a.r + b.r)
            let p = Point2D(x: a.x + dx * ratio, y: a.y + dy * ratio)
            let ux = dx / dist, uy = dy / dist
            let effectiveForward = baseForward == isP
            let sign: Float = effectiveForward ? 1 : -1
            let seed = UInt32((isP ? 101 : 211) + idx * 37)
            return HistoryGearMesh(point: p, tangent: SIMD2(-uy * sign, ux * sign), seed: seed)
        }
    }

    // MARK: - Plate, train and mainspring

    func drawPlate(_ out: inout PrimitiveEmitter) {
        // Contoured main plate: every part casts the outline of its own wheel.
        for (grow, color) in [(Float(2.6), F.brassDark), (1.9, F.sootCharcoal)] {
            func web(_ a: Arbor, _ b: Point2D, _ width: Float) { out.line(from: point(a), to: b, color: color, width: width + 2 * grow, glow: 0) }
            for w in wheels {
                out.circle(.disk(point(w), w.r + grow), fill: color)
                if !wide { web(w, axle, min(14, 2 * w.r)) }
            }
            web(balance, point(escape), 12)
            if wide {
                web(balance, point(fourth), 8)
                web(escape, axle, 12)
            }
        }
        // Fire behind the wheels that carry the load.
        for w in stations where light(w) > 0 {
            for (grow, alpha) in [(Float(2.4), Float(0.45)), (0.4, 0.85)] { out.circle(.disk(point(w), w.r + grow), fill: fire.opacity(alpha * light(w))) }
        }
    }

    /// Sparks at the meshes. Their layer brings them in and out (`sparkOpacity`).
    func drawSparks(_ out: inout PrimitiveEmitter) {
        let speedPace = Float(min(2.2, max(0.55, HistoryTrains.speed(Double(load)) / 4.5)))
        HistoryPhysicalLoad.drawGearSparks(&out, meshes: meshPoints, load: trains.sparkLoad(isP ? .p : .e, Double(load)), pace: speedPace,
                                           still: gait == .still, highContrast: contrast,
                                           runaway: gait == .runaway, maxEmberHotspots: 2)
    }

    var sparkOpacity: Float { HistoryPhysicalLoad.sparkOpacity(load: Double(load), runaway: gait == .runaway) }

    /// The whole train in one picture. The leaves of an open bay carry it.
    func drawTrain(_ out: inout PrimitiveEmitter) {
        drawPlate(&out)
        for gear in gears {
            drawBody(&out, gear)
            drawSpokes(&out, gear)
            drawCap(&out, gear)
        }
        if sparkOpacity > 0 { drawSparks(&out) }
    }

    /// The mainspring winds around its arbor with load while the teeth of the barrel turn with the work train.
    private func drawSpring(_ out: inout PrimitiveEmitter) {
        let c = point(barrel), wall = barrel.r - 3.2, arbor: Float = 2.4, pack: Float = 2.8
        let inner = wall - pack - (wall - pack - arbor) * load
        let color = F.mix(Self.steel, F.glow(load), load)
        spiral(&out, c, from: inner, to: inner + pack, turns: 3, phase: 0, color: color, width: 0.95)
        if inner - arbor > 0.4 { spiral(&out, c, from: 1.6, to: inner, turns: 0.75, phase: 0.5 * .pi, color: color, width: 0.75) }
        if wall - inner - pack > 0.4 { spiral(&out, c, from: inner + pack, to: wall, turns: 0.75, phase: 0, color: color, width: 0.75) }
    }

    // MARK: - Escapement

    func draw(_ part: Part, _ out: inout PrimitiveEmitter) {
        switch part {
        case .balance: drawBalance(&out)
        case .escape: drawEscapeWheel(&out)
        case .fork: drawFork(&out)
        case .units: drawUnits(&out)
        case .tens: drawTens(&out)
        }
    }

    /// The layer swings the balance ahead of this counter-rotation, and the difference of both is its beat.
    private func drawBalance(_ out: inout PrimitiveEmitter) {
        let c = point(balance), r = balance.r
        let rotor = switch gait {
        case .still: GPURotor()
        case .calm: trains.balance
        case .runaway: GPURotor(rate: 2)
        }
        F.cast(&out, c, r - 1, height: 3, 0.6)
        out.circle(.disk(c, r - 1.2), fill: lit(F.brassBright, balance), ringWidth: 1.5 + 0.7 * light(balance))
        out.rotating(about: c, rotor: rotor) { out in
            for i in 0..<10 {
                let screw = Point2D.polar(c, r - 0.8, 0.5 + Float(i) * .pi / 5)
                out.line(from: screw, to: screw, color: F.brassBright, width: 1.9, glow: 0)
            }
            for i in 0..<2 { out.line(from: c, to: .polar(c, r - 2, 0.5 + Float(i) * .pi), color: F.brassBright, width: 1.4, glow: 0) }
            // A turning spiral seems to breathe like a hairspring.
            spiral(&out, c, from: 1.8, to: 7.4, turns: 3, phase: 0, color: Self.blued, width: 0.6)
            // Central impulse roller table & ruby roller jewel engaged by the pallet fork notch.
            out.circle(.disk(c, r * 0.20), fill: Self.steel, ringWidth: 0.8)
            out.circle(.disk(.polar(c, r * 0.18, 0), 0.75), fill: F.rustBright)
        }
    }

    private func drawEscapeWheel(_ out: inout PrimitiveEmitter) {
        let c = point(escape), r = escape.r, step = 2 * Float.pi / Float(Self.escapeTeeth), steel = lit(Self.steel, escape)
        out.circle(.disk(c, r * 0.84), fill: steel, ringWidth: 1.4)
        if gait == .runaway {
            out.circle(.disk(c, r), fill: steel.opacity(0.45), ringWidth: r * 0.2)
            out.rotating(about: c, rate: 3) { out in
                for i in 0..<4 { out.line(from: c, to: .polar(c, r * 0.72, Float(i) * .pi / 2), color: Self.steel, width: 0.9, glow: 0) }
            }
        } else {
            // Every tooth looks alike, so a step of one tooth repeats without a seam. Spokes would betray it.
            for i in 0..<Self.escapeTeeth {
                let a = Float(i) * step
                out.line(from: .polar(c, r * 0.8, a), to: .polar(c, r - 0.5, a + 0.24), color: steel, width: 1, glow: 0)
                let bore = Point2D.polar(c, r * 0.52, a)
                out.line(from: bore, to: bore, color: Self.steel, width: 0.9, glow: 0)
            }
        }
    }

    /// Length of the pallet fork lever stem from pivot to the balance wheel's central impulse roller.
    var forkLeverLength: Float {
        max(6, hypot(balance.x - fork.x, balance.y - fork.y) - balance.r * 0.20)
    }

    private func drawFork(_ out: inout PrimitiveEmitter) {
        let f = point(fork), toWheel = atan2(escape.y - fork.y, escape.x - fork.x), toStaff = atan2(balance.y - fork.y, balance.x - fork.x)
        let tip = Point2D.polar(f, forkLeverLength, toStaff)
        out.line(from: f, to: tip, color: Self.steel, width: 1.2, glow: 0)
        // Twin fork-horn notch embracing the balance impulse roller jewel.
        for side: Float in [-1, 1] {
            let horn = Point2D.polar(tip, 2.2, toStaff + side * 0.55)
            out.line(from: tip, to: horn, color: Self.steel, width: 0.9, glow: 0)
        }
        for side: Float in [-1, 1] {
            let pallet = Point2D.polar(f, 5.2, toWheel + side * 0.85)
            out.line(from: f, to: pallet, color: Self.steel, width: 1.3, glow: 0)
            out.circle(.disk(pallet, 1), fill: F.rustBright)
        }
        F.jewel(&out, at: f, radius: 0.9)
    }

    /// Cocks and jewels over the escapement and the barrel, then the resting parts of the dial below its rings.
    func drawBridges(_ out: inout PrimitiveEmitter) {
        let c = point(balance), side: Float = isP ? 1 : -1, b = point(barrel)
        let foot = wide ? Point2D(x: c.x - side * 6, y: c.y + balance.r + 1) : Point2D(x: c.x - side * 9, y: c.y + balance.r - 1.5)
        F.bridge(&out, [foot, Point2D(x: (foot.x + c.x) / 2 - side * 1.6, y: (foot.y + c.y) / 2), c], width: 3.6)
        F.screw(&out, at: foot, slot: 0.6)
        F.jewel(&out, at: c, radius: 1.7)
        F.jewel(&out, at: point(escape), radius: 1.2)
        let sweep: Float = side * 0.62 * .pi
        F.bridge(&out, (0...10).map { .polar(b, barrel.r + 0.4, 0.5 * .pi + sweep * Float($0) / 10) }, width: 3.4)
        for end: Float in [0.04, 0.96] { F.screw(&out, at: .polar(b, barrel.r + 0.4, 0.5 * .pi + sweep * end), slot: end) }
        out.circle(.disk(b, 2.2), fill: F.rivetShadow)
        out.circle(.disk(b, 1.8), fill: F.brassBright)
        out.roundedRect(Rect2D(x: b.x - 0.7, y: b.y - 0.7, width: 1.4, height: 1.4), fill: F.rivetShadow, cornerRadius: 0.2)

        // Stationary recessed dial well and outer case flange (holds the bridge feet and outer pawl lug).
        F.cast(&out, axle, D.toothRadius, height: 6, 0.8)
        out.circle(.disk(axle, D.toothRadius + 0.7), fill: F.rivetShadow)
        out.circle(.disk(axle, D.toothRadius + 0.1), fill: F.castIron)
        out.circle(.disk(axle, D.rimRadius), fill: F.rivetShadow, gradient: F.hollow(F.rivetShadow, 0.5))
    }

    // MARK: - Dial

    /// Printed in full ink directly on each rigid rotating ivory wheel.
    private func numerals(_ out: inout PrimitiveEmitter, axle: Point2D, radius: Float, dot: Bool) {
        // A running wheel smears its numerals.
        let copies: [(Float, Float)] = gait == .runaway ? [(-0.11, 0.35), (0, 0.55), (0.11, 0.35)] : [(0, 1)]
        for (offset, alpha) in copies {
            let ink = F.sootCharcoal.opacity(alpha)
            for digit in 0..<D.sectors {
                func at(_ p: SIMD2<Float>) -> Point2D {
                    let q = D.engraved(p, sector: Float(digit) + offset, radius: radius)
                    return Point2D(x: axle.x + q.x, y: axle.y + q.y)
                }
                if dot && digit == 0 {
                    out.line(from: at(.zero), to: at(.zero), color: ink, width: 2, glow: 0)
                } else {
                    for path in D.paths(digit) { out.polyline(path.map(at), color: ink, width: D.stroke, glow: 0) }
                }
            }
        }
    }

    /// Rigid eccentric units disc: ivory annulus, inner brass rim, 5 alloy spokes and engraved numerals rotate as one piece.
    private func drawUnits(_ out: inout PrimitiveEmitter) {
        for i in 0..<5 { out.line(from: unitsAxle, to: .polar(unitsAxle, D.openWork, Float(i) * 0.4 * .pi), color: alloy, width: 2, glow: 0) }
        out.circle(.disk(unitsAxle, D.unitsOuterRadius), fill: F.ivory, ringWidth: D.unitsOuterRadius - D.openWork)
        out.circle(.disk(unitsAxle, D.openWork + 0.4), fill: F.brass, ringWidth: 0.7)
        numerals(&out, axle: unitsAxle, radius: D.unitsRadius, dot: false)
    }

    /// Rigid tens gear ring: 40 brass gear teeth (blurred band at 100 %), cast-iron shoulder, ivory ring, inner brass lip
    /// and engraved numerals rotate as one piece.
    private func drawTens(_ out: inout PrimitiveEmitter) {
        if gait == .runaway {
            out.circle(.disk(axle, D.toothRadius), fill: alloy.opacity(0.45), ringWidth: D.toothRadius - D.rimRadius + 0.5)
        } else {
            for i in 0..<D.rimTeeth {
                let a = Float(i) * 2 * .pi / Float(D.rimTeeth)
                out.line(from: .polar(axle, D.rimRadius - 0.5, a), to: .polar(axle, D.toothRadius - 0.1, a), color: alloy, width: 1.7, glow: 0)
            }
        }
        out.circle(.disk(axle, D.rimRadius), fill: F.castIron, ringWidth: D.rimRadius - D.ringRadius + 0.4)
        out.circle(.disk(axle, D.ringRadius), fill: F.ivory, ringWidth: D.ringRadius - D.holeRadius)
        out.circle(.disk(axle, D.holeRadius + 0.8), fill: F.rivetShadow.opacity(0.55), ringWidth: 0.9)
        out.circle(.disk(axle, D.holeRadius + 0.4), fill: F.brass, ringWidth: 0.5)
        numerals(&out, axle: axle, radius: D.tensRadius, dot: true)
    }

    /// Subtle smoked-mineral tint over the non-reading sector of the dial. Keeps the open aperture clear ivory
    /// and leaves the central openwork cavity crystal clear.
    private func frostedCover(_ rest: ColorRGBA) -> ColorRGBA {
        F.mix(rest, F.glow(load), 0.35 * load).opacity(0.76)
    }

    private static let ringCoverTint = RGB(hex: 0xC5AD87).rgba
    private static let discCoverTint = RGB(hex: 0xAF966F).rgba

    /// Smoked cover over the non-reading arc of the units disc, painted between `units` (`z = 7.8`) and `tens` (`z = 8.3`)
    /// so the tens ring cleanly occludes its 3 o'clock overlap while the central openwork cavity stays crisp and open.
    func drawUnitsCover(_ out: inout PrimitiveEmitter) {
        veil(&out) { out in
            out.circle(.disk(unitsAxle, D.unitsOuterRadius), fill: frostedCover(Self.discCoverTint),
                       ringWidth: D.unitsOuterRadius - D.openWork)
            for (width, alpha) in [(Float(3.0), Float(0.22)), (1.6, 0.28)] {
                out.circle(.disk(Point2D(x: axle.x + 0.5, y: axle.y + 0.8), D.holeRadius),
                           fill: ColorRGBA.black.opacity(alpha), ringWidth: width)
            }
        }
    }

    /// Draws `body` everywhere outside the cut bridge aperture. The clip boundary sits 1.4 pt behind the 2 pt bridge rail,
    /// so even at 7° tilt the cover never enters the open reading windows.
    private func veil(_ out: inout PrimitiveEmitter, _ body: (inout PrimitiveEmitter) -> Void) {
        var local = PrimitiveEmitter(bounds: out.bounds)
        body(&local)
        let r = D.toothRadius + 2, half = D.bridgeHalf - 0.6
        for clip in [Rect2D(x: axle.x - r, y: axle.y - r, width: 2 * r, height: r - half),
                     Rect2D(x: axle.x - r, y: axle.y + half, width: 2 * r, height: r - half),
                     Rect2D(x: axle.x + 8, y: axle.y - half, width: r - 8, height: 2 * half)] {
            for var p in local.primitives {
                p.clipRect = clip
                out.emit(p)
            }
        }
    }

    /// Framed frosted mineral chapter cover, anchored bridge with left/right bezel feet and screws, outer-case pawl,
    /// and hinged overflow shutter for Reduce Motion `100 %`.
    func drawFace(_ out: inout PrimitiveEmitter) {
        let c = axle, half = D.slitHeight / 2, bar = D.bridgeHalf - half
        // Framed smoked mineral crystal ring covering the non-reading tens numerals (`z = 9.3`, flush with bridge).
        veil(&out) { out in
            out.circle(.disk(c, D.ringRadius), fill: frostedCover(Self.ringCoverTint), ringWidth: D.ringRadius - D.holeRadius - 0.3)
            out.circle(.disk(c, D.ringRadius), fill: F.brass.opacity(0.85), ringWidth: 0.7)
            let arc = (0...8).map { Point2D.polar(c, D.ringRadius - 1.4, -.pi * 0.88 + Float($0) * .pi * 0.06) }
            out.polyline(arc, color: F.ivory.opacity(0.24), width: 0.75, glow: 0)
        }

        // Left and right structural bridge feet bolted to stationary outer bezel lugs outside `toothRadius`.
        // Rectangular lugs stop strictly outside `cells[0]` / `collar` so no round line cap ever intrudes into the reading window.
        let leftFoot = Point2D(x: c.x - D.toothRadius - 1.3, y: c.y)
        let rightFoot = Point2D(x: c.x + D.toothRadius + 1.3, y: c.y)
        let left = c.x - D.ringRadius - 0.3, right = c.x + 8.6
        let cells = D.cells.map { Rect2D(x: c.x + $0.x, y: c.y + $0.y, width: $0.width, height: $0.height) }
        let frame = Rect2D(x: left, y: c.y - D.bridgeHalf, width: right - left, height: 2 * D.bridgeHalf), collar = Point2D(x: right, y: c.y)

        let leftArm = Rect2D(x: leftFoot.x, y: c.y - 2.1, width: left - leftFoot.x + 0.5, height: 4.2)
        let rightArm = Rect2D(x: collar.x + D.bridgeHalf - 1.0, y: c.y - 1.9, width: rightFoot.x - (collar.x + D.bridgeHalf - 1.0), height: 3.8)
        for arm in [leftArm, rightArm] {
            F.cast(&out, arm, cornerRadius: 0.8, height: 3.2, 0.55)
            out.roundedRect(arm.expanded(0.5), fill: F.rivetShadow, cornerRadius: 1.0)
            out.roundedRect(arm, fill: F.castIron, cornerRadius: 0.7, border: F.brass, borderWidth: 0.55)
        }
        for foot in [leftFoot, rightFoot] {
            out.circle(.disk(foot, 2.4), fill: F.rivetShadow)
            out.circle(.disk(foot, 2.0), fill: F.brass, gradient: F.lit(F.brass, 0.45))
            F.screw(&out, at: foot, slot: foot.x < c.x ? 0.4 : -0.5)
        }

        veil(&out) { F.cast(&$0, frame, cornerRadius: bar, height: 3.5, 0.6) }
        // The bridge is cut from pieces around the open reading windows.
        for piece in [Rect2D(x: frame.x + 0.5, y: frame.y, width: frame.width, height: bar), Rect2D(x: frame.x + 0.5, y: c.y + half, width: frame.width, height: bar),
                      Rect2D(x: frame.x, y: frame.y + 1, width: cells[0].x - frame.x, height: frame.height - 2),
                      Rect2D(x: cells[0].maxX, y: c.y - half, width: cells[1].x - cells[0].maxX, height: D.slitHeight),
                      Rect2D(x: cells[1].maxX, y: c.y - half, width: right - cells[1].maxX, height: D.slitHeight)] {
            out.roundedRect(piece, fill: F.castIron)
        }
        out.roundedRect(frame, fill: .clear, cornerRadius: bar, border: F.brass, borderWidth: 0.6)
        F.cast(&out, collar, D.bridgeHalf, height: 2, 0.5)
        out.circle(.disk(collar, D.bridgeHalf), fill: F.castIron)
        out.circle(.disk(collar, D.bridgeHalf), fill: F.brass, ringWidth: 0.6)
        if reading == .full && gait != .runaway { printFull(&out, in: cells) }
        for cell in cells {
            out.line(from: Point2D(x: cell.x + 0.4, y: cell.y + 0.3), to: Point2D(x: cell.maxX - 0.4, y: cell.y + 0.3), color: F.rivetShadow.opacity(0.5), width: 0.6, glow: 0)
        }
        let boss = D.bridgeHalf - 0.9
        out.fitted("%", Rect2D(x: cells[1].maxX - 1.2, y: c.y - 6, width: collar.x - boss - cells[1].maxX + 2.6, height: 12),
                      F.instrumentFont(9), F.parchment, alignment: .center)
        // The metal under the letter only turns away from its ink: bright brass under dark P, dark verdigris under ivory E.
        out.circle(.disk(collar, boss), fill: alloy, gradient: isP ? F.lit(alloy, 0.3, 0.1) : F.lit(alloy, 0, 0.5))
        out.circle(.disk(collar, boss), fill: F.rivetShadow.opacity(0.6), ringWidth: 0.5)
        out.fitted(name, Rect2D(x: collar.x - 7, y: collar.y - 7, width: 14, height: 14), F.displayFont(10),
                      isP ? F.sootCharcoal : F.ivory, alignment: .center)
        for y in [c.y - half - bar / 2, c.y + half + bar / 2] {
            let ruby = Point2D(x: cells[0].maxX + 0.3, y: y)
            out.circle(.disk(ruby, 1.25), fill: F.brassBright)
            out.circle(.disk(ruby, 0.85), fill: isHot ? F.rustBright : F.rustRed)
        }
        // Stationary outer-case pawl lug outside `toothRadius` (`r = 24.8 > 23.0`). The pawl spring never intersects
        // the rotating tens ring and lifts cleanly outside `toothRadius` when running away.
        let temper = isHot ? HistoryPhysicalLoad.temperColor(heat: 0.85) : F.brass, lift: Float = gait == .runaway ? 1.8 : 0
        let foot = Point2D.polar(c, D.toothRadius + 1.8, .pi * 0.17)
        let lugBase = Point2D.polar(c, D.toothRadius + 0.5, .pi * 0.17)
        F.bridge(&out, [lugBase, foot], width: 3.2)
        out.circle(.disk(foot, 2.2), fill: F.rivetShadow)
        out.circle(.disk(foot, 1.8), fill: F.castIron)
        let spring = [foot] + (0...4).map { Point2D.polar(c, D.toothRadius + 1.4 + lift * Float($0) / 4, .pi * (0.14 - 0.065 * Float($0))) }
            + [.polar(c, D.toothRadius - 1.2 + lift, -.pi * 0.15)]
        out.polyline(spring, color: F.rivetShadow, width: 2, glow: 0)
        out.polyline(spring, color: temper, width: 1.15, glow: 0)
        F.rivet(&out, at: foot, radius: 1.3, cap: temper)
    }

    /// Physical hinged brass-framed overflow shutter flag dropped over the window under Reduce Motion (`100 %`).
    private func printFull(_ out: inout PrimitiveEmitter, in cells: [Rect2D]) {
        let plate = Rect2D(x: cells[0].x - 0.4, y: cells[0].y - 0.3, width: cells[1].maxX - cells[0].x + 0.8, height: D.slitHeight + 0.6)
        F.cast(&out, plate, cornerRadius: 0.9, height: 1.4, 0.65)
        out.chamferRect(plate, cut: 1.0, fill: F.brass, gradient: F.lit(F.brass, 0.35, 0.35))
        let face = plate.expanded(-0.7)
        out.roundedRect(face, fill: F.ivory, cornerRadius: 0.4)
        // Top hinge pins anchoring the drop shutter to the upper bridge rail.
        for hx in [plate.x + 2.2, plate.maxX - 2.2] {
            F.rivet(&out, at: Point2D(x: hx, y: plate.y + 0.1), radius: 0.75, cap: F.brassBright)
        }
        for (digit, x, width) in [(1, Float(-4.3), Float(2.4)), (0, -0.5, 3.8), (0, 3.9, 3.8)] {
            for path in D.paths(digit, size: SIMD2(width, D.glyph.y - 0.6)) {
                out.polyline(path.map { Point2D(x: face.midX + x + $0.x, y: face.midY + $0.y) }, color: F.sootCharcoal, width: D.stroke, glow: 0)
            }
        }
    }
}

extension Point2D {
    static func polar(_ c: Point2D, _ r: Float, _ angle: Float) -> Point2D { Point2D(x: c.x + r * cos(angle), y: c.y + r * sin(angle)) }
}

extension Rect2D {
    static func disk(_ c: Point2D, _ r: Float) -> Rect2D { Rect2D(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }
}
