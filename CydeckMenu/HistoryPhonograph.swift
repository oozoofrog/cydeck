import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry

/// The SSD: a phonograph disc with a toothed edge. The used part of the disk is cut into grooves from the edge inwards,
/// and the bright metal inside them is the room that is left, like the figure below. Work turns the disc. The needle
/// takes the record out of the grooves, and the cutter cuts new ones where the bright metal begins.
struct HistoryPhonograph: HistoryWork {
    static let teeth = 26, pinionTeeth = 6

    let frame: Rect2D
    /// Used part of the disk on `0...1`. `nil` when it is unknown.
    let level: Float?
    let hot: Bool
    /// Read and write rate on `0...1` (`rate`). `0` lifts the arm off the disc.
    var read: Float = 0, write: Float = 0
    var still = false
    var disc = GPURotor(), pinion = GPURotor()
    /// Ways of the signals: from the needle to its pivot, then from the other pivot to the cutter.
    var signals = [GPURotor(), GPURotor()]

    // MARK: - Scale

    /// A rate from 1 MB/s to 4 GB/s on a logarithmic scale. Less is the idle murmur of the system.
    static func rate(_ bytesPerSecond: Double) -> Float {
        guard bytesPerSecond >= 1_000_000 else { return 0 }
        return Float(min(1, 0.02 + 0.98 * log10(bytesPerSecond / 1_000_000) / log10(4000)))
    }
    /// Turns of the disc per second. Equal steps of the scale are equal ratios of speed. The top is 78 per minute.
    static func speed(_ rate: Float) -> Double { rate <= 0 ? 0 : 0.06 * pow(1.3 / 0.06, Double(min(1, rate))) }
    /// Teeth that pass too quickly for a calm board are drawn as one band, so the disc never needs the full frame rate.
    static func blurs(_ rate: Float) -> Bool { speed(rate) * Double(teeth) * HistoryCadence.framesPerTooth > HistoryCadence.calmFPS }
    static func pace(_ rate: Float) -> Float { 0.5 + 1.5 * min(1, max(0, rate)) }
    static func count(_ rate: Float) -> Int { rate <= 0 ? 0 : 1 + Int(min(1, rate) * 2.99) }

    // MARK: - Layout

    static let textHeight: Float = 19
    var radius: Float { min(frame.width / 2 - 4.6, (frame.height - Self.textHeight - 16) / 2) }
    var center: Point2D {
        let room = frame.height - Self.textHeight - 3.6 - 2 * radius - 11.4
        return Point2D(x: frame.midX, y: frame.y + 3.6 + max(0, room) / 2 + radius)
    }
    var plate: Rect2D { Rect2D(x: frame.midX - 12, y: center.y + radius + 2.6, width: 24, height: 8.6) }
    /// Edge of the record and edge of the label.
    var edge: Float { radius - 2.8 }
    var label: Float { radius * 0.34 }
    /// The grooves cover the used part of the area between `edge` and `label`.
    func groove(_ level: Float) -> Float { (edge * edge - min(1, max(0, level)) * (edge * edge - label * label)).squareRoot() }

    private func pivot(_ side: Float) -> Point2D { Point2D(x: center.x + side * (frame.width / 2 - 7), y: plate.midY) }
    private var reach: Float { simd_distance(SIMD2(center.x, center.y), SIMD2(pivot(1).x, pivot(1).y)) }
    /// The point of an arm reaches the label.
    private var arm: Float { reach - label }
    /// Turn of an arm whose point stands `r` from the center. The arms are drawn towards the center.
    func swing(_ r: Float) -> Float { acos(min(1, max(-1, (arm * arm + reach * reach - r * r) / (2 * arm * reach)))) }
    /// Place of the needle: the middle of the grooves.
    var needle: Float { level.map { (edge + groove($0)) / 2 } ?? radius }
    var cutter: Float { level.map { groove($0) } ?? radius }

    // MARK: - Drawing

    func drawBase(_ out: inout PrimitiveEmitter) {
        F.cast(&out, center, radius, height: 5, 0.9)
        for side: Float in [-1, 1] {
            // Bracket of the arm.
            F.bridge(&out, [Point2D(x: frame.midX + side * 11, y: plate.midY), pivot(side)], width: 3.6)
        }
    }

    private func gear(_ out: inout PrimitiveEmitter, _ c: Point2D, _ r: Float, teeth: Int, rotor: GPURotor, color: ColorRGBA) {
        out.circle(.disk(c, r + 0.5), fill: F.rivetShadow)
        if Self.blurs(max(read, write)) {
            out.circle(.disk(c, r), fill: color.opacity(0.5), ringWidth: 2.4)
        } else {
            let width = 2 * .pi * r / Float(teeth) * 0.5
            out.rotating(about: c, rotor: rotor) { out in
                for i in 0..<teeth {
                    let a = Float(i) * 2 * .pi / Float(teeth)
                    out.line(from: .polar(c, r - 2.4, a), to: .polar(c, r - width / 2, a), color: color, width: width, glow: 0)
                }
            }
        }
        out.circle(.disk(c, r - 1.9), fill: color, gradient: F.lit(color, 0.45, 0.5))
    }

    private func drawDisc(_ out: inout PrimitiveEmitter) {
        let c = center, wax = F.mix(F.walnut, F.rivetShadow, 0.62), metal = hot ? F.copper : F.brass
        gear(&out, c, radius, teeth: Self.teeth, rotor: disc, color: F.brass)
        out.circle(.disk(c, edge), fill: F.rivetShadow)
        guard let level else { return hub(&out) }
        let inner = groove(level)
        out.circle(.disk(c, edge - 0.3), fill: wax)
        // The grooves shine in two sheaves where they face the lamp.
        let rings = Int((edge - inner) / 1.25)
        for i in 0..<max(0, rings) {
            let r = edge - 0.9 - Float(i) * 1.25
            out.circle(.disk(c, r), fill: F.mix(F.walnut, F.copper, 0.25), ringWidth: 0.45)
            for turn: Float in [-2.1, 1.04] {
                for (half, alpha) in [(Float(0.42), Float(0.22)), (0.2, 0.34)] {
                    out.path((0...4).map { .polar(c, r, turn + half * (Float($0) / 2 - 1)) }, color: F.parchment.opacity(alpha), width: 0.7)
                }
            }
        }
        if inner > label + 0.4 {
            // The cut has a bright lip.
            out.circle(.disk(c, inner), fill: metal, gradient: F.lit(metal, 0.7, 0.25))
            out.circle(.disk(c, inner), fill: F.mix(metal, F.ivory, 0.55), ringWidth: 0.6)
        }
        // Louder places of the record show the turn.
        out.rotating(about: c, rotor: disc) { out in
            for i in 0..<16 {
                let r = edge - 1.5 - Float(i * 5 % 16) / 16 * (edge - 2 - label), a = Float(i) * 2.4
                guard r > inner + 0.8 else { continue }
                out.line(from: .polar(c, r, a), to: .polar(c, r, a + 1.6 / r), color: F.parchment.opacity(0.8), width: 0.8, glow: 0)
            }
        }
        hub(&out)
    }

    /// Label with three windows, so an even or a bare disc also shows its turn.
    private func hub(_ out: inout PrimitiveEmitter) {
        let c = center
        out.circle(.disk(c, label + 0.5), fill: F.rivetShadow)
        out.circle(.disk(c, label), fill: F.verdigris, gradient: F.lit(F.verdigris, 0.35, 0.45))
        out.rotating(about: c, rotor: disc) { out in
            for i in 0..<3 {
                let a = Float(i) * 2 * .pi / 3
                out.line(from: .polar(c, label * 0.68, a - 0.36), to: .polar(c, label * 0.68, a + 0.36), color: F.rivetShadow, width: 2.1, glow: 0)
            }
        }
        F.jewel(&out, at: c, radius: 1.5)
    }

    /// The arm at rest points to the center. Its head shines while it works.
    private func drawArm(_ out: inout PrimitiveEmitter, side: Float, rate: Float, lamp: ColorRGBA) {
        let p = pivot(side), way = simd_normalize(SIMD2(center.x - p.x, center.y - p.y)), works = rate > 0
        func at(_ d: Float) -> Point2D { Point2D(x: p.x + way.x * d, y: p.y + way.y * d) }
        F.cast(&out, [at(0), at(arm - 2)], width: 2, height: works ? 2.4 : 5)
        for (color, width) in [(F.rivetShadow, Float(3.2)), (F.brass, 2.1)] { out.line(from: at(-3.4), to: at(arm - 2), color: color, width: width, glow: 0) }
        out.line(from: at(-3), to: at(arm - 3), color: F.mix(F.brassBright, F.ivory, 0.5), width: 0.6, glow: 0)
        // Counterweight.
        out.line(from: at(-4.4), to: at(-2.8), color: F.castIron, width: 4, glow: 0)
        out.circle(.disk(at(arm - 2), 2.9), fill: F.rivetShadow)
        out.circle(.disk(at(arm - 2), 2.4), fill: works ? lamp : F.mix(lamp, F.castIron, 0.75), gradient: F.lit(works ? lamp : F.mix(lamp, F.castIron, 0.75), 0.5, 0.35))
        out.line(from: at(arm - 0.6), to: at(arm + 0.3), color: F.ivory, width: 0.9, glow: 0)
        if works && !still {
            let rotor = signals[side < 0 ? 0 : 1], span = arm - 7, sign: Float = side < 0 ? -1 : 1
            for i in 0..<Self.count(rate) {
                out.flowPoint(at: at(1.5 + span / 2), travel: way * span * sign, rate: rotor.rate, phase: rotor.phase + Float(i) / Float(Self.count(1)),
                              color: F.mix(lamp, .white, 0.35), diameter: 1.7, trail: 0.16)
            }
        }
        F.jewel(&out, at: p, radius: 1.3)
    }

    var parts: [HistoryPart] {
        let small = radius * Float(Self.pinionTeeth) / Float(Self.teeth), c = center
        let drive = Point2D.polar(c, radius + small - 1.6, -.pi / 4)
        /// Beside the grooves the arm rests over the teeth.
        func turn(_ side: Float, _ rate: Float, _ r: Float) -> Float { side * swing(rate > 0 ? r : radius + 0.6) }
        return [
            HistoryPart("disk.pinion", height: 1.6) { out in
                gear(&out, drive, small, teeth: Self.pinionTeeth, rotor: pinion, color: F.copper)
                F.jewel(&out, at: drive, radius: 1)
            },
            HistoryPart("disk.disc", height: 2) { drawDisc(&$0) },
            HistoryPart("disk.cutter", height: write > 0 ? 5 : 6.5, turn: turn(1, write, cutter), about: pivot(1), glides: true) {
                drawArm(&$0, side: 1, rate: write, lamp: F.amber)
            },
            HistoryPart("disk.needle", height: read > 0 ? 5 : 6.5, turn: turn(-1, read, needle), about: pivot(-1), glides: true) {
                drawArm(&$0, side: -1, rate: read, lamp: F.steamBright)
            }
        ]
    }
}
