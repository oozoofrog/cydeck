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
    let barrel, balance, escape, fork, fourth, third: Arbor
    let extras: [Arbor]
    private let wide: Bool

    static let blued = RGB(hex: 0x4A6C9B).rgba, steel = RGB(hex: 0x9C968A).rgba
    static let escapeTeeth = 15
    /// Swing of the fork between its two banking pins, to each side.
    static let forkSwing: Float = 0.13

    init(slot: CGRect, isP: Bool, percent: Double, rotor: CGRect?, gait: HistoryPace.Gait, trains: HistoryTrains) {
        let center = D.center(in: slot, isP: isP, rotor: rotor)
        (self.center, self.isP, self.percent, self.gait, self.trains, wide) = (center, isP, percent, gait, trains, rotor == nil)
        // The outer side mirrors between P and E. The dial does not.
        func at(_ x: Float, _ y: Float, _ r: Float) -> Arbor { Arbor(x: center.x + (isP ? x : -x), y: center.y + y, r: r) }
        if rotor == nil {
            // Without fans the movement lies beside the dial.
            (barrel, balance, escape) = (at(-35.5, 3, 13.5), at(-76, -2, 12.5), at(-53, -9.5, 7.5))
            (fork, fourth, third) = (at(-60.5, -3.2, 1.6), at(-52, 13, 6), at(24.5, 17, 7))
            extras = [at(-69, 15, 7), at(-27, -15.5, 6.5), at(19, -21, 7)]
        } else {
            (barrel, balance, escape) = (at(-22, 25.5, 13), at(-23, -27.5, 12.5), at(3.5, -31.5, 8))
            (fork, fourth, third) = (at(-5.2, -36, 1.6), at(-29.5, -1, 7), at(11, 29, 8.6))
            extras = [at(17.5, -25.5, 7), at(-5, 32.5, 7), at(-31.2, 10.5, 5), at(-31.2, -12, 5)]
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
            guard gait == .runaway else { return Pose(id: id, pivot: point(fork), shift: SIMD3(0, 0, 3.5)) }
            let away = simd_normalize(SIMD2(fork.x - escape.x, fork.y - escape.y)) * 3.6
            return Pose(id: id, pivot: point(fork), shift: SIMD3(away, 3.5))
        case .units: return Pose(id: id, pivot: unitsAxle, angle: D.rest(digits.units), shift: SIMD3(0, 0, 7))
        case .tens: return Pose(id: id, pivot: axle, angle: D.rest(digits.tens), shift: SIMD3(0, 0, 7.5))
        }
    }

    /// `100 %` has no digits, so both wheels rest at zero.
    private var digits: (tens: Int, units: Int) {
        guard case let .number(tens, units) = reading else { return (0, 0) }
        return (tens, units)
    }

    // MARK: - Tools

    private func point(_ a: Arbor) -> Point2D { Point2D(x: a.x, y: a.y) }

    private func gear(_ out: inout PrimitiveEmitter, _ w: Arbor, color metal: ColorRGBA, spokes: Int, forward: Bool) {
        let color = lit(metal, w)
        let c = point(w), teeth = Int(2 * .pi * w.r / HistoryCaliber.Wheel.pitch), rotor = trains.rotor(isP ? .p : .e, teeth: teeth, forward: forward)
        F.cast(&out, c, w.r, height: 2.5)
        if gait == .runaway {
            out.circle(.disk(c, w.r), fill: color.opacity(0.45), ringWidth: w.r * 0.2)
        } else {
            out.rotating(about: c, rotor: rotor) { out in
                for i in 0..<teeth {
                    let a = Float(i) * 2 * .pi / Float(teeth)
                    out.line(from: .polar(c, w.r * 0.8, a), to: .polar(c, w.r - 0.5, a), color: color, width: w.r * 2.3 / Float(teeth), glow: 0)
                }
            }
        }
        out.circle(.disk(c, w.r * 0.84), fill: color, ringWidth: max(1.1, w.r * 0.17), gradient: F.lit(color))
        let pinion = w == third ? F.brassBright : F.brass
        out.rotating(about: c, rotor: rotor) { out in
            for i in 0..<spokes {
                out.line(from: c, to: .polar(c, w.r * 0.72, Float(i) * 2 * .pi / Float(spokes)), color: color, width: max(0.9, w.r * 0.11), glow: 0)
            }
            for i in 0..<8 { out.line(from: c, to: .polar(c, w.r * 0.46, Float(i) * .pi / 4), color: pinion, width: 1, glow: 0) }
        }
        out.circle(.disk(c, w.r * 0.36), fill: pinion, gradient: F.lit(pinion, 0.4))
        F.jewel(&out, at: c, radius: w.r > 6.5 ? 1.2 : 0.9)
    }

    private func spiral(_ out: inout PrimitiveEmitter, _ c: Point2D, from inner: Float, to outer: Float, turns: Float, phase: Float,
                        color: ColorRGBA, width: Float) {
        let n = Int(turns * 16)
        let points = (0...n).map { Point2D.polar(c, inner + (outer - inner) * Float($0) / Float(n), phase + Float($0) * .pi / 8) }
        out.path(points, color: color, width: width)
    }

    // MARK: - Plate, train and mainspring

    func drawTrain(_ out: inout PrimitiveEmitter) {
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
        gear(&out, third, color: alloy, spokes: 4, forward: false)
        gear(&out, fourth, color: dim, spokes: 3, forward: true)
        for w in extras { gear(&out, w, color: dim, spokes: 3, forward: false) }
        drawBarrel(&out)
    }

    /// The mainspring lies against the drum at `0 %` and winds around its arbor with the load.
    private func drawBarrel(_ out: inout PrimitiveEmitter) {
        let c = point(barrel), r = barrel.r, alloy = lit(self.alloy, barrel)
        F.cast(&out, c, r, height: 3.5)
        if gait == .runaway {
            out.circle(.disk(c, r), fill: alloy.opacity(0.45), ringWidth: 2)
        } else {
            for i in 0..<26 {
                let a = Float(i) * 2 * .pi / 26
                out.line(from: .polar(c, r * 0.86, a), to: .polar(c, r - 0.5, a), color: alloy, width: 1.5, glow: 0)
            }
        }
        out.circle(.disk(c, r - 1.6), fill: alloy, gradient: F.lit(alloy, 0.4))
        out.circle(.disk(c, r - 2.7), fill: F.rivetShadow, gradient: F.hollow(F.rivetShadow, 0.6))
        let wall = r - 3.2, arbor: Float = 2.4, pack: Float = 2.8
        let inner = wall - pack - (wall - pack - arbor) * load
        let color = F.mix(Self.steel, F.glow(load), load)
        func draw(_ out: inout PrimitiveEmitter) {
            spiral(&out, c, from: inner, to: inner + pack, turns: 3, phase: 0, color: color, width: 0.95)
            if inner - arbor > 0.4 { spiral(&out, c, from: 1.6, to: inner, turns: 0.75, phase: 0.5 * .pi, color: color, width: 0.75) }
            if wall - inner - pack > 0.4 { spiral(&out, c, from: inner + pack, to: wall, turns: 0.75, phase: 0, color: color, width: 0.75) }
        }
        // The spring holds its tension. Only a runaway lets it turn.
        if gait == .runaway {
            out.rotating(about: c, rotor: trains.rotor(isP ? .p : .e, teeth: 22), draw)
        } else {
            draw(&out)
        }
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

    private func drawFork(_ out: inout PrimitiveEmitter) {
        let f = point(fork), toWheel = atan2(escape.y - fork.y, escape.x - fork.x), toStaff = atan2(balance.y - fork.y, balance.x - fork.x)
        out.line(from: f, to: .polar(f, 8, toStaff), color: Self.steel, width: 1.2, glow: 0)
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

        F.cast(&out, axle, D.toothRadius, height: 6, 0.8)
        out.circle(.disk(axle, D.toothRadius), fill: alloy, ringWidth: 1.6, gradient: F.lit(alloy, 0.45))
        out.circle(.disk(axle, D.rimRadius), fill: F.castIron)
        out.circle(.disk(axle, D.holeRadius + 0.5), fill: F.ivory, gradient: Self.enamel)
        out.circle(.disk(unitsAxle, D.openWork), fill: F.rivetShadow, gradient: F.hollow(F.rivetShadow, 0.5))
    }

    // MARK: - Dial

    /// Printed in full ink. A veil outside the window turns the other numerals into a faint engraving.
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
                    for path in D.paths(digit) { out.path(path.map(at), color: ink, width: D.stroke) }
                }
            }
        }
    }

    private func drawUnits(_ out: inout PrimitiveEmitter) {
        for i in 0..<5 { out.line(from: unitsAxle, to: .polar(unitsAxle, D.openWork, Float(i) * 0.4 * .pi), color: alloy, width: 2, glow: 0) }
        numerals(&out, axle: unitsAxle, radius: D.unitsRadius, dot: false)
    }

    /// The tens ring lies over the edge of the units disc.
    func drawRing(_ out: inout PrimitiveEmitter) {
        veil(&out) { $0.circle(.disk(unitsAxle, D.unitsRadius + D.glyph.x / 2 + 1), fill: tinted(Self.discVeil), ringWidth: D.unitsRadius + D.glyph.x / 2 + 1 - D.openWork) }
        out.circle(.disk(unitsAxle, D.openWork + 0.4), fill: F.brass, ringWidth: 0.7)
        out.circle(.disk(axle, D.rimRadius), fill: F.castIron, ringWidth: D.rimRadius - D.ringRadius + 0.3)
        // The tens ring stands above the units disc and shades its edge.
        veil(&out) { out in
            for (width, alpha) in [(Float(3.4), Float(0.22)), (1.8, 0.3)] {
                out.circle(.disk(Point2D(x: axle.x + 0.6, y: axle.y + 1), D.holeRadius), fill: ColorRGBA.black.opacity(alpha), ringWidth: width)
            }
        }
        out.circle(.disk(axle, D.ringRadius), fill: F.ivory, ringWidth: D.ringRadius - D.holeRadius, gradient: Self.enamel)
        out.circle(.disk(axle, D.holeRadius + 0.8), fill: F.rivetShadow.opacity(0.55), ringWidth: 0.9)
        out.circle(.disk(axle, D.holeRadius + 0.4), fill: F.brass, ringWidth: 0.5)
    }

    private func drawTens(_ out: inout PrimitiveEmitter) {
        numerals(&out, axle: axle, radius: D.tensRadius, dot: true)
        guard gait != .runaway else { return }
        for i in 0..<D.rimTeeth {
            let a = (Float(i) + 0.5) * 2 * .pi / Float(D.rimTeeth)
            out.line(from: .polar(axle, D.rimRadius - 0.3, a), to: .polar(axle, D.toothRadius - 0.7, a), color: F.rivetShadow, width: 1.2, glow: 0)
        }
    }

    private static let enamel = F.lit(F.ivory, 0, 0.3)
    /// The rings glow with the load of their core.
    private func tinted(_ rest: ColorRGBA) -> ColorRGBA {
        F.mix(rest, F.glow(load), 0.75 * load).opacity(0.8)
    }

    private static let ringVeil = RGB(hex: 0xC5AD87).rgba.opacity(0.8), discVeil = RGB(hex: 0xAF966F).rgba.opacity(0.8)

    /// Draws `body` everywhere but in the bridge, whose window must stay clear.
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

    /// Veil, cut bridge with its window, unit, collar and pawl.
    func drawFace(_ out: inout PrimitiveEmitter) {
        veil(&out) { $0.circle(.disk(axle, D.ringRadius), fill: tinted(Self.ringVeil), ringWidth: D.ringRadius - D.holeRadius - 0.4) }
        let c = axle, half = D.slitHeight / 2, bar = D.bridgeHalf - half, left = c.x - D.ringRadius - 0.3, right = c.x + 8.6
        let cells = D.cells.map { Rect2D(x: c.x + $0.x, y: c.y + $0.y, width: $0.width, height: $0.height) }
        let frame = Rect2D(x: left, y: c.y - D.bridgeHalf, width: right - left, height: 2 * D.bridgeHalf), collar = Point2D(x: right, y: c.y)
        veil(&out) { F.cast(&$0, frame, cornerRadius: bar, height: 3.5, 0.6) }
        // The bridge is cut from pieces around the window, because the rings turn below it.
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
        out.sheetText("%", Rect2D(x: cells[1].maxX - 1.2, y: c.y - 6, width: collar.x - boss - cells[1].maxX + 2.6, height: 12),
                      F.instrumentFont(9), F.parchment, alignment: .center)
        // The metal under the letter only turns away from its ink: bright brass under dark P, dark verdigris under ivory E.
        out.circle(.disk(collar, boss), fill: alloy, gradient: isP ? F.lit(alloy, 0.3, 0.1) : F.lit(alloy, 0, 0.5))
        out.circle(.disk(collar, boss), fill: F.rivetShadow.opacity(0.6), ringWidth: 0.5)
        out.sheetText(name, Rect2D(x: collar.x - 7, y: collar.y - 7, width: 14, height: 14), F.displayFont(10),
                      isP ? F.sootCharcoal : F.ivory, alignment: .center)
        for y in [c.y - half - bar / 2, c.y + half + bar / 2] {
            let ruby = Point2D(x: cells[0].maxX + 0.3, y: y)
            out.circle(.disk(ruby, 1.25), fill: F.brassBright)
            out.circle(.disk(ruby, 0.85), fill: isHot ? F.rustBright : F.rustRed)
        }
        // The pawl holds the tens ring. It lifts when the ring runs away.
        let temper = isHot ? HistoryPhysicalLoad.temperColor(heat: 0.85) : F.brass, lift: Float = gait == .runaway ? 1.8 : 0
        let foot = Point2D.polar(c, 18.5, .pi * 0.2)
        let spring = [foot] + (0...4).map { Point2D.polar(c, D.toothRadius + 1 + lift * Float($0) / 4, .pi * (0.13 - 0.06 * Float($0))) }
            + [.polar(c, D.toothRadius - 1.4 + lift, -.pi * 0.15)]
        out.path(spring, color: F.rivetShadow, width: 2)
        out.path(spring, color: temper, width: 1.15)
        F.rivet(&out, at: foot, radius: 1.4, cap: temper)
    }

    /// Locked rings cannot run, so the window prints the number itself.
    private func printFull(_ out: inout PrimitiveEmitter, in cells: [Rect2D]) {
        let window = Rect2D(x: cells[0].x, y: cells[0].y, width: cells[1].maxX - cells[0].x, height: D.slitHeight)
        out.roundedRect(window, fill: F.ivory, cornerRadius: 0.6)
        for (digit, x, width) in [(1, Float(-4.6), Float(2.6)), (0, -0.6, 4.2), (0, 4.2, 4.2)] {
            for path in D.paths(digit, size: SIMD2(width, D.glyph.y)) {
                out.path(path.map { Point2D(x: window.midX + x + $0.x, y: window.midY + $0.y) }, color: F.sootCharcoal, width: D.stroke)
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

extension PrimitiveEmitter {
    mutating func path(_ points: [Point2D], color: ColorRGBA, width: Float) {
        for (a, b) in zip(points, points.dropFirst()) { line(from: a, to: b, color: color, width: width, glow: 0) }
    }
}
