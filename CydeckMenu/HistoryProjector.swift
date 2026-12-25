import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The GPU: a film projector. It makes images one after another, and more load passes more of them through the gate.
///
/// Eight blades turn on eight pins in the housing. Together they open one hole, whose width is the load. The ring that
/// turns them carries a pointer over a scale. The film runs from reel to reel past the lit gate.
struct HistoryProjector: HistoryWork {
    static let blades = 8
    /// Sizes as parts of the housing radius. With these the closed blades leave no gap in front of the lamp.
    static let bladeWidth: Float = 0.38, pinRadius: Float = 0.79, bladeSpan: Float = 130 * .pi / 180
    static let opening = pinRadius - bladeWidth / 2

    let frame: Rect2D
    /// Width of the hole on `0...1`.
    let level: Float
    let hot: Bool
    let contrast: Bool
    /// Way of the film between the reels: one cycle is `frames` pictures. Then the turn of the reels.
    var film = GPURotor(), reels = GPURotor()

    var radius: Float { min(frame.height / 2 - 2, 14) }
    var center: Point2D { Point2D(x: frame.x + radius + 5, y: frame.midY) }
    var screen: Rect2D {
        let x = center.x + radius + 9
        return Rect2D(x: x, y: frame.y + 3, width: frame.maxX - 4 - x, height: frame.height - 6)
    }

    // MARK: - Film

    /// Pictures between the two reels.
    static let frames = 7
    /// Pictures per second at a load on `0...1`. Equal steps of load are equal ratios of speed. The top leaves a calm
    /// board three frames for each picture.
    static func speed(_ load: Double) -> Double { 0.5 * pow(19, min(1, max(0, load))) }
    /// Turns of a reel for one picture.
    static let reelTurn = 0.24

    /// The film with its reels. The strip below it holds the name, the figure and the thermometer.
    var strip: Rect2D {
        let room = screen.height - 14.6, height = min(16, room)
        return Rect2D(x: screen.x + 1.4, y: screen.y + 0.7 + (room - height) / 2, width: screen.width - 2.8, height: height)
    }
    private var pitch: Float { strip.width / Float(Self.frames) }
    var gate: Rect2D { Rect2D(x: strip.midX - pitch * 0.62, y: strip.y, width: pitch * 1.24, height: strip.height) }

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
             HistoryPart("gpu.film", height: 0.8) { drawFilm(&$0) },
             HistoryPart("gpu.gate", height: 2.4) { drawGate(&$0) },
             HistoryPart("gpu.pointer", height: 4.2, turn: Self.sweep(level), about: center, glides: true) { drawPointer(&$0) }]
    }

    /// Only the perforation and the lines between the pictures move. Both have the pitch of a picture. They fade out
    /// under the reels.
    private func drawFilm(_ out: inout PrimitiveEmitter) {
        let s = strip, band = Rect2D(x: s.x + 2, y: s.y + s.height * 0.08, width: s.width - 4, height: s.height * 0.84), g = gate
        let edge = band.height * 0.2, light = contrast ? F.ivory : F.mix(lamp, F.ivory, 0.35 + 0.4 * level)
        let picture = F.mix(F.mix(F.walnut, F.amberWarm, 0.35), light, 0.25 * level)
        F.cast(&out, band, cornerRadius: 0.5, height: 1.6)
        out.roundedRect(band, fill: F.mix(F.rivetShadow, F.walnut, 0.25), cornerRadius: 0.5)
        let row = Rect2D(x: band.x, y: band.y + edge, width: band.width, height: band.height - 2 * edge)
        out.roundedRect(row, fill: picture, cornerRadius: 0)
        // The lamp behind the gate.
        if !contrast { out.roundedRect(Rect2D(x: g.x - 1.4, y: row.y, width: g.width + 2.8, height: row.height), fill: light.opacity(0.35), cornerRadius: 1) }
        out.roundedRect(Rect2D(x: g.x, y: row.y, width: g.width, height: row.height), fill: light, cornerRadius: 0.4)
        let line = pitch * 0.17, dots = max(2, Int((row.height / (line * 0.55)).rounded(.up)))
        for i in 0..<Self.frames {
            let phase = film.phase + Float(i) / Float(Self.frames)
            func move(_ y: Float, _ shift: Float, _ color: ColorRGBA, _ width: Float) {
                out.flowPoint(at: Point2D(x: s.midX, y: y), travel: SIMD2(s.width, 0), rate: film.rate, phase: phase + shift, color: color, diameter: width)
            }
            for k in 0..<dots {
                move(row.y + line / 2 + (row.height - line) * Float(k) / Float(dots - 1), 0, F.rivetShadow, line)
            }
            for y in [band.y + edge / 2, band.maxY - edge / 2] {
                for shift: Float in [-0.012, 0.012] { move(y, 0.5 / Float(Self.frames) + shift, light, edge * 0.72) }
            }
        }
    }

    /// The gate, and the reels that pull the film through it.
    private func drawGate(_ out: inout PrimitiveEmitter) {
        let s = strip, g = gate, r = s.height / 2
        for (grow, color, width) in [(Float(0.5), F.rivetShadow, Float(2.4)), (0, hot ? F.rustBright : F.brass, 1.4)] {
            out.roundedRect(g.expanded(grow), fill: .clear, cornerRadius: 1.2, border: color, borderWidth: width)
        }
        for x in [s.x + r - 0.4, s.maxX - r + 0.4] {
            let c = Point2D(x: x, y: s.midY)
            F.cast(&out, c, r, height: 2)
            out.circle(.disk(c, r + 0.4), fill: F.rivetShadow)
            out.circle(.disk(c, r), fill: F.brass, gradient: F.lit(F.brass, 0.45, 0.5))
            out.rotating(about: c, rotor: reels) { out in
                for i in 0..<3 { out.circle(.disk(.polar(c, r * 0.56, Float(i) * 2 * .pi / 3), r * 0.29), fill: F.rivetShadow) }
            }
            F.jewel(&out, at: c, radius: max(0.8, r * 0.14))
        }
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
