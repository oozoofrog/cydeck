import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The GPU: a film projector. It makes images one after another, and more load passes more of them through the gate.
///
/// The iris is the gate of the film. Eight blades turn on eight pins in the housing. Together they open one hole, whose
/// width is the load. The ring that turns them carries a pointer over a scale. The film runs from reel to reel behind the
/// blades, so the pictures pass through the hole. A busy GPU opens a wide, bright hole on a fast film.
struct HistoryProjector: Sendable {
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
    var center: Point2D { Point2D(x: frame.x + 35, y: frame.midY) }
    /// Left part of the tile. The name and the figure stand to the right of it.
    static let width: Float = 69
    static let reelRadius: Float = 6.6

    // MARK: - Film

    /// Pictures between the two reels.
    static let frames = 7
    /// Pictures per second at a load on `0...1`. Equal steps of load are equal ratios of speed. The top leaves a calm
    /// board three frames for each picture.
    static func speed(_ load: Double) -> Double { 0.5 * pow(19, min(1, max(0, load))) }
    /// Turns of a reel for one picture.
    static let reelTurn = 0.24

    /// The film between the axles of its reels.
    var strip: Rect2D { Rect2D(x: center.x - 25.6, y: center.y - 6.4, width: 51.2, height: 12.8) }
    private var pitch: Float { strip.width / Float(Self.frames) }

    /// Turn of each blade about its pin. `0` hides the blade behind the housing.
    static func turn(_ level: Float) -> Float { 2 * asin(opening * (1 - min(1, max(0, level))) / (2 * pinRadius)) }

    private var lamp: ColorRGBA {
        level < 0.5 ? F.mix(F.walnut, F.amberWarm, level * 2) : F.mix(F.amberWarm, F.ivory, level * 2 - 1)
    }

    func drawBase(_ out: inout PrimitiveEmitter) {
        let c = center, r = radius
        // Scrolls hold the arms of the reels on the housing.
        for (x, y) in [(Float(-1), Float(-1)), (1, -1), (-1, 1), (1, 1)] {
            let stem = F.curl(from: Point2D(x: r * 0.7, y: r * 0.78), heading: 0.1, length: 20, bend: (0.02, -0.5), steps: 18)
            F.scroll(&out, stem.map { Point2D(x: c.x + x * $0.point.x, y: c.y + y * $0.point.y) }, width: (2, 1), height: 2)
        }
        // Housing and lamp.
        F.cast(&out, c, r, height: 4)
        out.circle(.disk(c, r), fill: F.rivetShadow)
        out.circle(.disk(c, r * (Self.opening + 0.02)), fill: lamp)
        out.circle(.disk(c, r * Self.opening * 0.55), fill: F.mix(lamp, F.ivory, 0.6 * level))
    }

    /// Static snapshot helper used by Split Caliber closed front face (`includeIris: false` lifts the exact rigid
    /// 8-blade Leica optical iris cartridge onto the foreground Hero Carriage with `0.00 px` jump while preserving
    /// the baroque scrolls, 35mm film strip, and BOTH spoked brass cinema reels!).
    func drawStaticSnapshot(_ out: inout PrimitiveEmitter, includeIris: Bool) {
        let c = center, r = radius
        for (x, y) in [(Float(-1), Float(-1)), (1, -1), (-1, 1), (1, 1)] {
            let stem = F.curl(from: Point2D(x: r * 0.7, y: r * 0.78), heading: 0.1, length: 20, bend: (0.02, -0.5), steps: 18)
            F.scroll(&out, stem.map { Point2D(x: c.x + x * $0.point.x, y: c.y + y * $0.point.y) }, width: (2, 1), height: 2)
        }
        // Film strip & static sprocket frames behind the housing
        let band = strip, edge = band.height * 0.17
        let light = contrast ? F.ivory : F.mix(lamp, F.ivory, 0.35 + 0.4 * level)
        let picture = F.mix(F.mix(F.walnut, F.amberWarm, 0.35), light, 0.25 * level)
        out.roundedRect(band, fill: F.mix(F.rivetShadow, F.walnut, 0.25), cornerRadius: 0.5)
        out.roundedRect(Rect2D(x: band.x, y: band.y + edge, width: band.width, height: band.height - 2 * edge),
                        fill: picture, cornerRadius: 0)
        // Recessed lamp well awaiting/holding the 8-blade iris barrel
        out.circle(.disk(c, r + 0.6), fill: F.rivetShadow)
        out.circle(.disk(c, r * (Self.opening + 0.02)), fill: lamp)
        // Left & right brass cinema reels
        let rr = Self.reelRadius
        for x in [strip.x, strip.maxX] {
            let rc = Point2D(x: x, y: strip.midY)
            out.circle(.disk(rc, rr + 0.5), fill: F.rivetShadow)
            out.circle(.disk(rc, rr), fill: contrast ? F.ivory : F.brass, gradient: contrast ? nil : F.lit(F.brass, 0.45, 0.5))
            for i in 0..<3 {
                out.circle(.disk(.polar(rc, rr * 0.56, Float(i) * 2 * .pi / 3), rr * 0.29), fill: F.rivetShadow)
            }
            F.jewel(&out, at: rc, radius: 0.9)
        }
        if includeIris {
            drawHeroIris(&out, at: c, radius: r)
        }
    }

    /// Rigid 1:1 8-blade Leica optical iris cartridge (`radius = proj.radius`, `scale == .one`, `0 px` Frame-0 jump!)
    /// shared identically between the closed Main Panel `GPU` tile and the Split Caliber foreground Hero Carriage,
    /// bayonet-locking coaxially into the opened `GPU` condenser turret (`innerMountR = radius + 1.4`)!
    func drawHeroIris(_ out: inout PrimitiveEmitter, at c: Point2D, radius r: Float) {
        let fLoad = min(1, max(0, level))
        let aperture = r * (0.18 + 0.42 * fLoad)
        let bladeW = max(2.8, r * 0.28)
        // 4 subtle exterior PL-mount bayonet index lugs
        for k in 0..<4 {
            let a = Float(k) * (.pi / 2) + .pi / 4
            out.line(from: .polar(c, r - 0.3, a), to: .polar(c, r + 1.5, a),
                     color: contrast ? F.ivory : F.brassBright, width: 2.0, glow: 0)
        }
        // Hollow interior so warm tungsten condenser light shines right through the live iris aperture!
        for k in 0..<Self.blades {
            let a0 = Float(k) * (2 * .pi / Float(Self.blades)) + fLoad * 0.48
            let pts = (0...6).map { step -> Point2D in
                let t = Float(step) / 6.0
                let rad = aperture + (r * 0.86 - aperture) * t
                let ang = a0 + t * 0.76
                return .polar(c, rad, ang)
            }
            let metal = contrast ? F.sootCharcoal : F.mix(HistoryMovement.steel, F.castIron, k.isMultiple(of: 2) ? 0.30 : 0.48)
            out.polyline(pts, color: F.rivetShadow, width: bladeW + 0.8, glow: 0)
            out.polyline(pts, color: hot ? F.mix(metal, F.rustRed, 0.35) : metal, width: bladeW, glow: 0)
            out.polyline(pts, color: contrast ? F.ivory.opacity(0.8) : F.mix(HistoryMovement.steel, F.ivory, 0.42), width: 0.55, glow: 0)
        }
        // Graduated brass aperture bezel + 20 tick marks + bottom blued screw + aperture pointer
        out.circle(.disk(c, r + 0.6), fill: F.rivetShadow, ringWidth: r * 0.2 + 1.2)
        out.circle(.disk(c, r), fill: contrast ? F.ivory : F.brass, ringWidth: r * 0.2,
                   gradient: contrast ? nil : F.lit(F.brass, 0.55, 0.6))
        out.circle(.disk(c, r * 0.83), fill: hot ? F.rustBright : (contrast ? F.ivory : F.brassDark), ringWidth: 0.7)
        for i in 0...20 {
            let a = Self.sweep(Float(i) / 20) - .pi / 2, major = i.isMultiple(of: 2)
            out.line(from: .polar(c, r * 0.97, a), to: .polar(c, r * (major ? 0.83 : 0.9), a),
                     color: i >= 16 && !contrast ? F.rustRed : F.rivetShadow, width: major ? 0.85 : 0.45, glow: 0)
        }
        if !contrast {
            F.screw(&out, at: Point2D(x: c.x, y: c.y + r * 0.9), slot: 0.5)
        }
        let ptrA = Self.sweep(fLoad) - .pi / 2
        out.line(from: .polar(c, r * 0.68, ptrA), to: .polar(c, r * 1.06, ptrA), color: F.rivetShadow, width: 2.6, glow: 0)
        out.line(from: .polar(c, r * 0.68, ptrA), to: .polar(c, r * 1.03, ptrA),
                 color: hot ? F.rustBright : F.ivory, width: 1.5, glow: 0)
    }

    var parts: [HistoryPart] {
        // The film lies behind the blades, so it comes first.
        [HistoryPart("gpu.film", height: 0.8) { drawFilm(&$0) }] + (0..<Self.blades).map { k in
            let pin = pin(k)
            return HistoryPart("gpu.blade.\(k)", height: 1 + Float(k) * 0.1, turn: Self.turn(level), about: pin, glides: true) { drawBlade(&$0, k) }
        } + [HistoryPart("gpu.housing", height: 3.5) { drawHousing(&$0) },
             HistoryPart("gpu.reels", height: 2) { drawReels(&$0) }] + reelAxles.enumerated().map { i, c in
            HistoryPart("gpu.reel.\(i)", height: 2, about: c, spins: true) { out in
                out.rotating(about: c, rotor: reels) { out in
                    for i in 0..<3 { out.circle(.disk(.polar(c, Self.reelRadius * 0.56, Float(i) * 2 * .pi / 3), Self.reelRadius * 0.29), fill: F.rivetShadow) }
                }
            }
        } + [HistoryPart("gpu.pointer", height: 4.2, turn: Self.sweep(level), about: center, glides: true) { drawPointer(&$0) }]
    }

    /// Only the perforation and the lines between the pictures move. Both have the pitch of a picture. They fade out
    /// under the reels.
    private func drawFilm(_ out: inout PrimitiveEmitter) {
        let band = strip, edge = band.height * 0.17, light = contrast ? F.ivory : F.mix(lamp, F.ivory, 0.35 + 0.4 * level)
        let picture = F.mix(F.mix(F.walnut, F.amberWarm, 0.35), light, 0.25 * level)
        F.cast(&out, band, cornerRadius: 0.5, height: 1.6)
        out.roundedRect(band, fill: F.mix(F.rivetShadow, F.walnut, 0.25), cornerRadius: 0.5)
        let row = Rect2D(x: band.x, y: band.y + edge, width: band.width, height: band.height - 2 * edge)
        out.roundedRect(row, fill: picture, cornerRadius: 0)
        // The lamp shines through the pictures behind the iris.
        let half = radius * Self.opening
        out.roundedRect(Rect2D(x: center.x - half, y: row.y, width: 2 * half, height: row.height), fill: light, cornerRadius: 0)
        let line = pitch * 0.15, dots = max(2, Int((row.height / (line * 0.55)).rounded(.up)))
        for i in 0..<Self.frames {
            let phase = film.phase + Float(i) / Float(Self.frames)
            func move(_ y: Float, _ shift: Float, _ color: ColorRGBA, _ width: Float) {
                out.flowPoint(at: Point2D(x: band.midX, y: y), travel: SIMD2(band.width, 0), rate: film.rate, phase: phase + shift, color: color, diameter: width)
            }
            for k in 0..<dots {
                move(row.y + line / 2 + (row.height - line) * Float(k) / Float(dots - 1), 0, F.rivetShadow, line)
            }
            for y in [band.y + edge / 2, band.maxY - edge / 2] {
                for shift: Float in [-0.25, 0.25] { move(y, (0.5 + shift) / Float(Self.frames), light, edge * 0.7) }
            }
        }
    }

    private var reelAxles: [Point2D] { [strip.x, strip.maxX].map { Point2D(x: $0, y: strip.midY) } }

    /// The reels pull the film through the iris. Their holes turn in layers of their own.
    private func drawReels(_ out: inout PrimitiveEmitter) {
        let r = Self.reelRadius
        for c in reelAxles {
            F.cast(&out, c, r, height: 2)
            out.circle(.disk(c, r + 0.5), fill: F.rivetShadow)
            out.circle(.disk(c, r), fill: F.brass, gradient: F.lit(F.brass, 0.45, 0.5))
            F.jewel(&out, at: c, radius: 0.9)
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
        out.polyline(blade, color: F.rivetShadow, width: width, glow: 0)
        out.polyline(blade, color: hot ? F.mix(metal, F.rustRed, 0.35) : metal, width: width - 0.8, glow: 0)
        out.polyline(arc(r * (Self.opening + 0.05), 0.1, Self.bladeSpan - cap), color: F.mix(HistoryMovement.steel, F.ivory, 0.35), width: 0.5, glow: 0)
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
