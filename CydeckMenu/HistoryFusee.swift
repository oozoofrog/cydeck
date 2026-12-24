import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The CPU tile: the going train of a baroque table clock, seen from the side.
///
/// The spring barrel on the left pulls a chain, and the chain winds the fusee on the right. The load is the wound part
/// of the fusee, so one length of chain is always shared between the two drums. The needle, the chain and the drums
/// show the same number. Every ornament is a part that carries something: the balusters hold the plates apart, the
/// pierced cock holds the dial, and the corner scrolls hold the tile on the board.
struct HistoryFusee: Equatable, Sendable {
    static let chainLayer = "history.fusee.chain"
    static let turns = 6
    /// Depth of a horizontal circle on the screen, for an eye slightly above the plates.
    static let sag: Float = 0.28
    /// Heights of the layers above the face of the tile.
    static let wheelHeight: Float = 8.5, drumHeight: Float = 3, chainHeight: Float = 4, dialHeight: Float = 7

    let frame: Rect2D
    /// Wound part of the fusee on `0...1`.
    let level: Float
    let hot: Bool

    init(_ frame: Rect2D, level: Float, hot: Bool) {
        self.frame = frame
        self.level = min(1, max(0, level))
        self.hot = hot
    }

    // MARK: - Layout

    var dial: (center: Point2D, radius: Float) {
        let r = min(frame.height / 2 - 1.5, frame.width * 0.18)
        return (Point2D(x: frame.midX, y: frame.midY - 1.5), r)
    }
    private var wing: Float { frame.width / 2 - dial.radius }
    var title: Rect2D { Rect2D(x: frame.x + 4, y: frame.maxY - 13.6, width: wing - 5, height: 10) }
    var value: Rect2D { Rect2D(x: frame.maxX - wing + 1, y: title.y, width: wing - 5, height: 10) }

    /// The two plates that hold the drums.
    var plates: (top: Float, bottom: Float) {
        let top = frame.y + 6, bottom = title.y - 2, spare = max(0, bottom - top - 28)
        return (top + spare / 2, bottom - spare / 2)
    }
    var barrel: (x: Float, r: Float) { (frame.x + 17.5, 6.2) }
    var fuseeX: Float { frame.maxX - 17.5 }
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

    /// Plates, balusters and nameplates, on the face of the tile.
    func drawPlates(_ out: inout PrimitiveEmitter) {
        let (top, bottom) = plates, a = frame.x + 3.5, b = frame.maxX - 3.5
        for y in [top, bottom] {
            F.cast(&out, [Point2D(x: a, y: y), Point2D(x: b, y: y)], width: 2, height: 2.6)
            for (color, width, dy) in [(F.rivetShadow, Float(3), Float(0)), (F.brassDark, 2.2, 0), (F.brass, 1.4, -0.3), (F.parchment, 0.4, -0.8)] {
                out.line(from: Point2D(x: a, y: y + dy), to: Point2D(x: b, y: y + dy), color: color, width: width, glow: 0)
            }
        }
        for x in [frame.x + 6.5, frame.maxX - 6.5] { baluster(&out, x: x, from: top + 1.2, to: bottom - 1.2) }
        for plate in [title, value] { cartouche(&out, plate, fill: F.sootCharcoal) }
    }

    /// Turned pillar: capital, neck, vase and plinth.
    private func baluster(_ out: inout PrimitiveEmitter, x: Float, from top: Float, to bottom: Float) {
        let profile: [Float] = [2.5, 2.3, 1.2, 1.7, 1.0, 1.1, 1.4, 1.8, 2.2, 2.4, 2.2, 1.5, 1.0, 1.9, 1.3, 2.4, 2.6]
        let slices = 34, step = (bottom - top) / Float(slices)
        func half(_ slice: Int) -> Float {
            let t = (Float(slice) + 0.5) / Float(slices) * Float(profile.count - 1), i = min(Int(t), profile.count - 2)
            return profile[i] + (profile[i + 1] - profile[i]) * (t - Float(i))
        }
        F.cast(&out, [Point2D(x: x, y: top), Point2D(x: x, y: bottom)], width: 3, height: 2.6)
        for (scale, dx, color) in [(Float(1.22), Float(0), F.rivetShadow), (1, 0, F.brassDark), (0.68, -0.3, F.brass), (0.24, -0.7, F.parchment)] {
            for i in 0..<slices {
                let r = half(i), w = r * 2 * scale
                out.roundedRect(Rect2D(x: x + dx * r / 2 - w / 2, y: top + Float(i) * step, width: w, height: step + 0.25), fill: color)
            }
        }
    }

    /// The great wheel of the fusee drives the train. Its layer lies flat, so the teeth look closer together toward its two ends.
    static let wheelTeeth = 24
    static let wheelRadius: Float = 9.6
    var wheelCenter: Point2D { Point2D(x: fuseeX, y: foot + 2.6) }

    func drawGreatWheel(_ out: inout PrimitiveEmitter, rotor: GPURotor, blurred: Bool) {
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

    func drawDrums(_ out: inout PrimitiveEmitter) {
        let wound = Self.wound(level), n = Float(Self.turns), (top, bottom) = plates, width = lift / n + 0.5
        for x in [barrel.x, fuseeX] {
            F.rod(&out, Point2D(x: x, y: top + 1), Point2D(x: x, y: bottom - 1), gauge: 2.2)
        }
        // Barrel: the chain left on it lies above the running turn.
        let b = barrel
        hoop(&out, b.x, foot + 1.7, b.r + 1.5, F.brass, width: 2.4)
        for i in 0..<Self.turns {
            let y = height((Float(i) + 0.5) / n)
            if i >= wound.fusee { hoop(&out, b.x, y, b.r + 0.5, chainColors.0, light: chainColors.1, width: width, links: true) }
            else { hoop(&out, b.x, y, b.r, F.walnut, light: F.copper, width: width) }
        }
        lid(&out, b.x, height(1) - 0.6, b.r + 0.9)
        // Fusee: bare grooves above the running turn.
        for i in 0..<Self.turns {
            let turn = (Float(i) + 0.5) / n, y = height(turn), r = Self.fuseeRadius(turn)
            if i < wound.fusee { hoop(&out, fuseeX, y, r + 0.6, chainColors.0, light: chainColors.1, width: width, links: true) }
            else { hoop(&out, fuseeX, y, r, F.brassDark, light: F.brassBright, width: width - 0.6) }
        }
        lid(&out, fuseeX, height(1) - 0.6, Self.fuseeRadius(1) + 0.9)
        stopWork(&out)
    }

    /// Front half of a horizontal turn, lit from the left.
    private func hoop(_ out: inout PrimitiveEmitter, _ x: Float, _ y: Float, _ r: Float, _ color: ColorRGBA, light: ColorRGBA = F.brassBright,
                      width: Float, links: Bool = false) {
        func arc(_ from: Float, _ to: Float, _ steps: Int) -> [Point2D] {
            (0...steps).map { i in
                let a = (from + (to - from) * Float(i) / Float(steps)) * .pi
                return Point2D(x: x - r * cos(a), y: y + r * Self.sag * sin(a))
            }
        }
        out.path(arc(0, 1, 7), color: F.rivetShadow, width: width + 0.7)
        out.path(arc(0.02, 0.98, 7), color: F.mix(color, F.rivetShadow, 0.45), width: width - 0.2)
        out.path(arc(0.08, 0.7, 5), color: color, width: width - 0.3)
        if links {
            // Link plates: a bright edge cut by the gaps between the links.
            for i in 0..<6 {
                let a = 0.1 + Float(i) * 0.13
                out.path(arc(a, a + 0.075, 1), color: i < 4 ? light : F.mix(light, color, 0.5), width: width * 0.3)
            }
        } else {
            out.path(arc(0.2, 0.42, 2), color: light, width: width * 0.4)
        }
    }

    /// A horizontal disk is an ellipse. Thin bars draw it without a layer of its own.
    private func lid(_ out: inout PrimitiveEmitter, _ x: Float, _ y: Float, _ r: Float) {
        for (grow, dy, color) in [(Float(0.7), Float(0.9), F.rivetShadow), (0, 0.7, F.brassDark), (0, 0, F.brass), (-1.3, -0.05, F.mix(F.brass, F.parchment, 0.45))] {
            let rx = r + grow, ry = rx * Self.sag, bars = 7, step = 2 * ry / Float(bars)
            for k in 0..<bars {
                let v = (Float(k) + 0.5) / Float(bars) * 2 - 1, half = rx * (1 - v * v).squareRoot()
                out.roundedRect(Rect2D(x: x - half, y: y + dy + v * ry - step / 2, width: 2 * half, height: step + 0.2), fill: color)
            }
        }
    }

    /// The last turn of the chain lifts the stop iron into the beak of the fusee.
    private func stopWork(_ out: inout PrimitiveEmitter) {
        let engaged = level >= 0.97, pivot = Point2D(x: frame.maxX - 8.6, y: plates.top + 1.6)
        let tip = Point2D(x: fuseeX + (engaged ? 2.2 : 5), y: height(1) + (engaged ? -0.8 : 2.4))
        for (color, width) in [(F.rivetShadow, Float(2)), (engaged ? F.rustBright : HistoryMovement.steel, 1.1)] {
            out.line(from: pivot, to: tip, color: color, width: width, glow: 0)
        }
        F.rivet(&out, at: pivot, radius: 0.9, cap: engaged ? F.rustBright : F.brass)
    }

    /// The free run of the chain at its lowest turn. `chainShift` lifts its layer.
    func drawChain(_ out: inout PrimitiveEmitter) {
        let r = Self.fuseeRadius(level), y = height(0)
        let a = Point2D(x: barrel.x, y: y + (barrel.r + 0.5) * Self.sag), b = Point2D(x: fuseeX, y: y + r * Self.sag)
        F.cast(&out, [a, b], width: 1.6, height: 2)
        for (color, width) in [(F.rivetShadow, Float(2.9)), (chainColors.0, 2)] { out.line(from: a, to: b, color: color, width: width, glow: 0) }
        let pitch: Float = 1.9, count = Int((b.x - a.x) / pitch)
        for i in 0...count {
            let x = a.x + Float(i) * pitch, t = (x - a.x) / (b.x - a.x)
            // The dial covers the middle.
            guard abs(x - frame.midX) > dial.radius * 0.6 else { continue }
            let p = Point2D(x: x, y: a.y + (b.y - a.y) * t - 0.2)
            out.line(from: p, to: Point2D(x: p.x + 0.9, y: p.y), color: chainColors.1, width: 0.8, glow: 0)
        }
    }

    // MARK: - Dial

    static func angle(_ level: Float) -> Float { (level - 0.5) * .pi }

    /// Enamel dial with a beaded bezel and an arcaded chapter ring, held by the pierced cock.
    func drawDial(_ out: inout PrimitiveEmitter, temperature: String) {
        let (c, r) = dial
        cock(&out)
        F.cast(&out, c, r, height: 5)
        out.circle(.disk(c, r), fill: F.rivetShadow)
        out.circle(.disk(c, r - 0.5), fill: F.brass, gradient: F.lit(F.brass, 0.55, 0.6))
        let beads = 44
        for i in 0..<beads { out.circle(.disk(.polar(c, r - 1.35, Float(i) * 2 * .pi / Float(beads)), 0.72), fill: F.parchment) }
        out.circle(.disk(c, r - 2.4), fill: F.walnut)
        out.circle(.disk(c, r - 3), fill: F.ivory, gradient: LinearGradient(startColor: F.mix(F.ivory, F.walnut, 0.28), endColor: F.ivory, angleRadians: F.lightAngle))
        // The arcade of the chapter ring: one arch for each tenth.
        for j in 0..<10 {
            let a = Self.angle((Float(j) + 0.5) / 10) - .pi / 2, danger = j >= 8
            let arch = (0...4).map { k -> Point2D in
                let u = Float(k) / 4
                return .polar(c, r - 7.4 + 1.5 * sin(u * .pi), a + (u - 0.5) * .pi / 10)
            }
            out.path(arch, color: danger ? F.rustRed : F.brassDark, width: 0.55)
        }
        for j in 0...20 {
            let a = Self.angle(Float(j) / 20) - .pi / 2, major = j.isMultiple(of: 2)
            out.line(from: .polar(c, r - 3.7, a), to: .polar(c, r - (major ? 6.2 : 4.9), a), color: j >= 16 ? F.rustRed : F.castIron,
                     width: major ? 0.85 : 0.5, glow: 0)
        }
        let window = Rect2D(x: c.x - 14, y: c.y + 3.2, width: 28, height: 10)
        cartouche(&out, window, fill: F.ivory)
        out.sheetText(temperature, window, F.instrumentFont(8.5), F.sootCharcoal, alignment: .center)
    }

    /// Pierced hand of blued steel, drawn at 12 o'clock. `angle` turns it for a still board.
    func drawHand(_ out: inout PrimitiveEmitter, angle: Float) {
        let (c, r) = dial, reach = r - 5, steel = hot ? F.rustRed : F.mix(HistoryMovement.blued, F.rivetShadow, 0.55)
        func at(_ along: Float, _ across: Float) -> Point2D {
            Point2D(x: c.x + sin(angle) * along + cos(angle) * across, y: c.y - cos(angle) * along + sin(angle) * across)
        }
        out.line(from: at(-3, 0), to: at(reach * 0.42, 0), color: steel, width: 1.3, glow: 0)
        // Two mirrored bows leave the opening of a beetle hand.
        for side: Float in [-1, 1] {
            out.path([at(reach * 0.4, 0), at(reach * 0.52, 1.9 * side), at(reach * 0.68, 1.5 * side), at(reach * 0.8, 0)], color: steel, width: 0.95)
        }
        out.line(from: at(reach * 0.78, 0), to: at(reach, 0), color: steel, width: 0.9, glow: 0)
        F.jewel(&out, at: c, radius: 1.5)
    }

    // MARK: - Ornament

    /// The bridge of the dial: two leafed scrolls spring from a shell and end on their screws.
    private func cock(_ out: inout PrimitiveEmitter) {
        let (c, r) = dial, y = plates.top
        for side: Float in [-1, 1] {
            func mirror(_ p: Point2D) -> Point2D { Point2D(x: c.x + side * (p.x - c.x), y: p.y) }
            let stem = F.curl(from: Point2D(x: c.x + r * 0.32, y: c.y - r * 0.9), heading: -0.5, length: 27, bend: (0.055, -0.03), steps: 14)
            let end = stem[stem.count - 1]
            let volute = F.curl(from: end.point, heading: end.heading, length: 15, bend: (-0.12, -0.95), steps: 16)
            let back = F.curl(from: stem[7].point, heading: stem[7].heading, length: 9, bend: (0.1, 1.1), steps: 10)
            F.scroll(&out, stem.map { mirror($0.point) }, width: (2.6, 1.9), height: 3)
            F.scroll(&out, volute.map { mirror($0.point) }, width: (1.9, 0.9), height: 2)
            F.scroll(&out, back.map { mirror($0.point) }, width: (1.6, 0.8), height: 2)
            for (i, lean) in [(3, Float(-1)), (6, -1), (10, -1)] {
                F.leaf(&out, from: mirror(stem[i].point), heading: side > 0 ? stem[i].heading + lean * 0.75 : .pi - stem[i].heading - lean * 0.75,
                       length: 4.6 - Float(i) * 0.12, bend: -lean * side * 0.22)
            }
            F.screw(&out, at: Point2D(x: c.x + side * (r + 3.4), y: y + 0.2), slot: side * 0.6)
        }
        // Shell over the dial.
        let base = Point2D(x: c.x, y: c.y - r + 1.5)
        for i in -3...3 {
            let a = -Float.pi / 2 + Float(i) * 0.42
            F.scroll(&out, [base, .polar(base, 6.6 - abs(Float(i)) * 0.75, a)], width: (1.1, 2.1), height: 1.5)
        }
        F.jewel(&out, at: Point2D(x: base.x, y: base.y - 0.6), radius: 1.1)
    }

    /// Consoles at the corners of the tile. They hold it on the board.
    func drawConsoles(_ out: inout PrimitiveEmitter) {
        for sx: Float in [-1, 1] {
            for sy: Float in [-1, 1] {
                let corner = Point2D(x: sx < 0 ? frame.x : frame.maxX, y: sy < 0 ? frame.y : frame.maxY)
                func place(_ p: Point2D) -> Point2D { Point2D(x: corner.x + sx * p.x, y: corner.y + sy * p.y) }
                let side = F.curl(from: Point2D(x: 0.6, y: -14), heading: 1.35, length: 22, bend: (0.06, -0.85), steps: 22)
                F.scroll(&out, side.map { place($0.point) }, width: (1.2, 2), height: 2.4)
            }
        }
    }

    /// Nameplate with a scrolled end on each side.
    private func cartouche(_ out: inout PrimitiveEmitter, _ rect: Rect2D, fill: ColorRGBA) {
        F.cast(&out, rect, cornerRadius: 2, height: 1.6)
        out.roundedRect(rect.expanded(0.9), fill: F.rivetShadow, cornerRadius: 2.6)
        out.roundedRect(rect, fill: fill, cornerRadius: 2, border: F.brass, borderWidth: 0.8)
        for x in [rect.x - 0.3, rect.maxX + 0.3] {
            for y in [rect.y + 1.6, rect.maxY - 1.6] {
                out.circle(.disk(Point2D(x: x, y: y), 1.5), fill: F.rivetShadow)
                out.circle(.disk(Point2D(x: x, y: y), 1.1), fill: F.brass, gradient: F.lit(F.brass, 0.6))
            }
        }
    }
}

extension HistoryFoundry {
    // MARK: - Scrollwork

    /// A curve whose bend grows evenly along its length. A small bend gives a stem, a growing one ends in a volute.
    /// Radians per point; positive turns clockwise on the screen.
    static func curl(from start: Point2D, heading: Float, length: Float, bend: (Float, Float), steps: Int) -> [(point: Point2D, heading: Float)] {
        var p = start, a = heading
        let step = length / Float(steps)
        var points = [(point: p, heading: a)]
        for i in 0..<steps {
            let k = bend.0 + (bend.1 - bend.0) * (Float(i) + 0.5) / Float(steps)
            a += k * step / 2
            p = Point2D(x: p.x + cos(a) * step, y: p.y + sin(a) * step)
            a += k * step / 2
            points.append((p, a))
        }
        return points
    }

    /// Gilt strap that tapers along its path: shadow, edge, metal and the light on its upper bevel.
    static func scroll(_ out: inout PrimitiveEmitter, _ points: [Point2D], width: (Float, Float), height: Float) {
        guard points.count > 1 else { return }
        cast(&out, points, width: (width.0 + width.1) / 2, height: height)
        let last = Float(points.count - 1)
        for (grow, scale, shift, color) in [(Float(1.1), Float(1), Float(0), rivetShadow), (0, 1, 0, brass), (0, 0.38, -0.22, mix(brassBright, ivory, 0.45))] {
            for i in 1..<points.count {
                let w = width.0 + (width.1 - width.0) * (Float(i) - 0.5) / last
                let d = shift * w
                out.line(from: Point2D(x: points[i - 1].x + d * 0.6, y: points[i - 1].y + d), to: Point2D(x: points[i].x + d * 0.6, y: points[i].y + d),
                         color: color, width: w * scale + grow, glow: 0)
            }
        }
    }

    /// Acanthus leaf that curls away from its stem.
    static func leaf(_ out: inout PrimitiveEmitter, from p: Point2D, heading: Float, length: Float, bend: Float) {
        scroll(&out, curl(from: p, heading: heading, length: length, bend: (bend, bend * 2), steps: 5).map(\.point), width: (2, 0.6), height: 1.5)
    }
}
