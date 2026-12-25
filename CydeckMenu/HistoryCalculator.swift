import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The CPU: the stepped drum of the calculator that Leibniz showed in 1673.
///
/// The drum has nine teeth, each a ninth longer than the one before. A pinion slides along its shaft, and its place
/// decides how many teeth it meets in one turn. The place of the pinion is the load, so more load engages more teeth.
struct HistoryCalculator: HistoryWork {
    static let teeth = 9
    /// The drum has room for ten teeth. The gap marks one full turn.
    static let pitches = 10

    let frame: Rect2D
    /// Place of the pinion on `0...1`.
    let level: Float
    let hot: Bool
    let rotor: GPURotor
    let blurred: Bool
    var still = false

    /// Turns per second of the drum at a load on `0...1`.
    static func speed(_ level: Double) -> Double { 0.06 + 1.5 * min(1, max(0, level)) }

    // MARK: - Layout

    /// Plate of the name, the thermometer and the figure.
    var label: Rect2D { Rect2D(x: frame.x + 3, y: frame.maxY - 13.4, width: frame.width - 6, height: 10.6) }
    private var zone: (top: Float, bottom: Float) {
        let top = frame.y + 2.4, bottom = label.y - 0.6, spare = max(0, bottom - top - 32)
        return (top + spare / 2, bottom - spare / 2)
    }
    var drumRadius: Float { min(10, (zone.bottom - zone.top + 0.4) / 3.16) }
    var pinionRadius: Float { drumRadius * 0.58 }
    var drumY: Float { zone.bottom - drumRadius - 0.6 }
    /// The teeth of the pinion reach just into those of the drum.
    var shaftY: Float { drumY - drumRadius - pinionRadius + 1 }
    /// The run of the pinion.
    var run: (from: Float, to: Float) { (frame.x + 21, frame.maxX - 17) }
    var travel: Float { (run.to - run.from) * level }

    /// Teeth that the pinion meets at a load.
    static func engaged(_ level: Float) -> Int { Int((min(1, max(0, level)) * Float(teeth)).rounded()) }
    /// Where a tooth starts. All teeth end at the right rim.
    func start(ofTooth k: Int) -> Float { run.from + (run.to - run.from) * (Float(k) - 0.5) / Float(Self.teeth) }

    // MARK: - Works

    func drawBase(_ out: inout PrimitiveEmitter) {
        F.consoles(&out, frame)
        for x in [frame.x + 7, frame.maxX - 7] { F.baluster(&out, x: x, from: shaftY - 2, to: zone.bottom) }
        F.plate(&out, from: frame.x + 4, to: frame.maxX - 4, y: zone.bottom + 0.4)
    }

    var parts: [HistoryPart] {
        [HistoryPart("cpu.drum", height: 3) { drawDrum(&$0) },
         // The shaft is hot as far as the pinion.
         HistoryPart("cpu.heat", height: 4, widen: max(0.001, level), about: Point2D(x: run.from, y: shaftY), glides: true) { out in
             out.roundedRect(Rect2D(x: run.from, y: shaftY - 1.6, width: run.to - run.from, height: 3.2), fill: F.glow(level), cornerRadius: 0.4)
         },
         HistoryPart("cpu.pinion", height: 6, shift: SIMD2(travel, 0), glides: true) { drawPinion(&$0) }]
    }

    /// A row of points turns with the drum. A point fades as it passes behind.
    private func tooth(_ out: inout PrimitiveEmitter, x: Float, y: Float, radius: Float, turn: Float, rotor: GPURotor, color: ColorRGBA, width: Float) {
        let a = turn * 2 * .pi
        out.spinningPoint(SIMD3(0, radius * sin(a), radius * cos(a)), about: Point2D(x: x, y: y), axis: SIMD3(1, 0, 0),
                          rate: Double(rotor.rate), phase: rotor.phase, focalDistance: radius * 4, color: color, diameter: width)
    }

    private func drawDrum(_ out: inout PrimitiveEmitter) {
        let r = drumRadius, y = drumY, left = run.from - 3, right = run.to + 4, engaged = Self.engaged(level)
        F.rod(&out, Point2D(x: frame.x + 8, y: y), Point2D(x: frame.maxX - 8, y: y), gauge: 2.6)
        F.cast(&out, Rect2D(x: left, y: y - r, width: right - left, height: 2 * r), cornerRadius: 1, height: 3)
        F.barrel(&out, Rect2D(x: left, y: y - r + 0.8, width: right - left, height: 2 * r - 1.6), F.castIron)
        let bright = F.mix(F.glow(level), F.ivory, 0.35), idle = F.mix(F.brassDark, F.castIron, 0.45)
        for k in 1...Self.teeth {
            let from = start(ofTooth: k), color = k <= engaged ? bright : idle
            if blurred {
                // A runaway blurs the teeth. The band is densest where all nine pass.
                out.roundedRect(Rect2D(x: from, y: y - r, width: right - 2 - from, height: 2 * r), fill: color.opacity(0.13))
            } else {
                let count = max(1, Int((right - 2 - from) / 1.3))
                for i in 0...count {
                    tooth(&out, x: from + (right - 2 - from) * Float(i) / Float(count), y: y, radius: r, turn: Float(k) / Float(Self.pitches),
                          rotor: rotor, color: color, width: 2.3)
                }
            }
        }
        // Rims of the drum, and the wheel that brings the power.
        for x in [left, right] { F.barrel(&out, Rect2D(x: x - 1, y: y - r - 0.6, width: 2, height: 2 * r + 1.2), F.brass) }
        wheel(&out, x: frame.x + 13, y: y, radius: r + 1, width: 3.4, teeth: Self.pitches, rotor: rotor)
        // Square shaft of the pinion with one notch for each tenth.
        F.rod(&out, Point2D(x: frame.x + 7, y: shaftY), Point2D(x: frame.maxX - 7, y: shaftY), gauge: 3)
        for i in 0...10 {
            let x = run.from + (run.to - run.from) * Float(i) / 10
            out.line(from: Point2D(x: x, y: shaftY - 2.6), to: Point2D(x: x, y: shaftY - (i.isMultiple(of: 5) ? 5 : 4)),
                     color: i >= 8 ? F.rustBright : F.parchment, width: 0.7, glow: 0)
        }
    }

    /// Spur wheel seen from its edge.
    private func wheel(_ out: inout PrimitiveEmitter, x: Float, y: Float, radius: Float, width: Float, teeth: Int, rotor: GPURotor) {
        F.barrel(&out, Rect2D(x: x - width / 2, y: y - radius, width: width, height: 2 * radius), F.brass)
        guard !blurred else { return }
        for i in 0..<teeth {
            for dx in [-width / 4, width / 4] {
                tooth(&out, x: x + dx, y: y, radius: radius - 0.4, turn: Float(i) / Float(teeth), rotor: rotor, color: F.rivetShadow, width: 1)
            }
        }
    }

    private func drawPinion(_ out: inout PrimitiveEmitter) {
        let x = run.from, r = pinionRadius
        F.cast(&out, Rect2D(x: x - 2.2, y: shaftY - r, width: 4.4, height: 2 * r), cornerRadius: 1, height: 3)
        F.barrel(&out, Rect2D(x: x - 4.2, y: shaftY - 2.1, width: 8.4, height: 4.2), HistoryMovement.blued)
        wheel(&out, x: x, y: shaftY, radius: r, width: 4.4, teeth: Self.pitches, rotor: GPURotor(rate: -rotor.rate, phase: -rotor.phase))
        if hot { out.roundedRect(Rect2D(x: x - 2.2, y: shaftY - r, width: 4.4, height: 2 * r), fill: F.rustBright.opacity(0.45), cornerRadius: 0.6) }
        // Friction sparks & embers right where the sliding pinion bites into the spinning Leibniz drum teeth.
        let nip = HistoryGearMesh(point: Point2D(x: x, y: shaftY + r - 0.5), tangent: SIMD2(0.82, -0.57), seed: 409)
        let pace = Float(Self.speed(Double(level))) * 1.3
        HistoryPhysicalLoad.drawGearSparks(&out, meshes: [nip], load: Double(level), pace: pace,
                                           still: still, runaway: blurred, maxEmberHotspots: 1)
    }
}
