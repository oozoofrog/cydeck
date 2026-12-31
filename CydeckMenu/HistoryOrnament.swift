import Foundation
import Swiftal

/// One mechanism of a `B2` tile. The metric decides what it is, and its position is the reading.
enum HistoryWork: Sendable {
    case calculator(HistoryCalculator), projector(HistoryProjector), camStack(HistoryCamStack), crossbar(HistoryCrossbar)
    case post(HistoryPost), fusee(HistoryFusee), engine(HistoryEngine)

    var frame: Rect2D {
        switch self {
        case let .calculator(work): work.frame
        case let .projector(work): work.frame
        case let .camStack(work): work.frame
        case let .crossbar(work): work.frame
        case let .post(work): work.frame
        case let .fusee(work): work.frame
        case let .engine(work): work.frame
        }
    }

    /// Everything that lies on the face of the tile and does not follow the reading on its own.
    func drawBase(_ out: inout PrimitiveEmitter) {
        switch self {
        case let .calculator(work): work.drawBase(&out)
        case let .projector(work): work.drawBase(&out)
        case let .camStack(work): work.drawBase(&out)
        case let .crossbar(work): work.drawBase(&out)
        case let .post(work): work.drawBase(&out)
        case let .fusee(work): work.drawBase(&out)
        case let .engine(work): work.drawBase(&out)
        }
    }

    /// Parts that stand above the face, from low to high.
    var parts: [HistoryPart] {
        switch self {
        case let .calculator(work): work.parts
        case let .projector(work): work.parts
        case let .camStack(work): work.parts
        case let .crossbar(work): work.parts
        case let .post(work): work.parts
        case let .fusee(work): work.parts
        case let .engine(work): work.parts
        }
    }
}

/// One layer of a mechanism.
struct HistoryPart: Sendable {
    let id: String
    /// The transform follows the reading. `HistoryGlideDrive` carries the part to its new place on the GPU.
    let glides: Bool
    /// The part turns a number wheel once (`HistoryRegister`).
    let rolls: Bool
    /// Everything in the part turns with one rotor about its pivot. `HistoryRotorDrive` eases a change of its speed.
    /// Shadows and light do not turn, so they belong to another part.
    let spins: Bool
    let transform: Transform3D
    let draw: @Sendable (inout PrimitiveEmitter) -> Void

    init(_ id: String, height: Float, shift: SIMD2<Float> = .zero, tilt: Float = 0, turn: Float = 0, stretch: Float = 1, widen: Float = 1,
         about pivot: Point2D = Point2D(x: 0, y: 0), depth: Float = 0, opacity: Float = 1,
         glides: Bool = false, rolls: Bool = false, spins: Bool = false, draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) {
        let size = HistoryBoard.size
        self.id = id
        self.glides = glides
        self.rolls = rolls
        self.spins = spins
        self.draw = draw
        transform = Transform3D(translation: SIMD3(shift.x, shift.y, height), rotationEuler: SIMD3(tilt, 0, turn),
                                scale: SIMD3(widen, stretch, 1), anchor: SIMD3(pivot.x / size.width, pivot.y / size.height, -depth), opacity: opacity)
    }

    private init(id: String, glides: Bool, rolls: Bool, spins: Bool, transform: Transform3D, draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) {
        (self.id, self.glides, self.rolls, self.spins, self.transform, self.draw) = (id, glides, rolls, spins, transform, draw)
    }

    func renamed(_ id: String) -> Self { Self(id: id, glides: glides, rolls: rolls, spins: spins, transform: transform, draw: draw) }

    /// Name of the layer. Its first words tell which drive moves it. No drive moves a part of a still board.
    func layer(still: Bool) -> String {
        (rolls ? HistoryGlideDrive.roll : still ? "history.part." : glides ? HistoryGlideDrive.prefix : spins ? HistoryRotorDrive.prefix : "history.part.") + id
    }
}

/// One layer for each part, from low to high. A still board has no gliding or turning layer.
struct HistoryPartLayers: SwiftalView {
    let parts: [HistoryPart]
    let still: Bool

    var body: some SwiftalView {
        let size = HistoryBoard.size
        return ZStack(alignment: .topLeading) {
            ForEach(parts, id: \.id) { part in
                Surface3D(id: part.layer(still: still), transform: part.transform) {
                    Canvas(size: size) { f, out in
                        out.translated(by: f.origin) { part.draw(&$0) }
                    }
                }.frame(width: size.width, height: size.height)
            }
        }.frame(width: size.width, height: size.height)
    }
}

/// Parts and scrollwork that the mechanisms of the tiles share.
extension HistoryFoundry {
    /// Depth of a horizontal circle on the screen, for an eye slightly above the works.
    static let sag: Float = 0.28
    /// Tilt of a layer that lies flat for the same eye.
    static let flat: Float = .pi / 2 - asin(sag)

    // MARK: - Turned and cast parts

    /// Front half of a horizontal turn, lit from the left. `links` draws a chain instead of plain metal.
    static func hoop(_ out: inout PrimitiveEmitter, _ x: Float, _ y: Float, _ r: Float, _ color: ColorRGBA, light: ColorRGBA = brassBright,
                     width: Float, links: Bool = false) {
        func arc(_ from: Float, _ to: Float, _ steps: Int) -> [Point2D] {
            (0...steps).map { i in
                let a = (from + (to - from) * Float(i) / Float(steps)) * .pi
                return Point2D(x: x - r * cos(a), y: y + r * sag * sin(a))
            }
        }
        out.polyline(arc(0, 1, 7), color: rivetShadow, width: width + 0.7, glow: 0)
        out.polyline(arc(0.02, 0.98, 7), color: mix(color, rivetShadow, 0.45), width: width - 0.2, glow: 0)
        out.polyline(arc(0.08, 0.7, 5), color: color, width: width - 0.3, glow: 0)
        if links {
            // Link plates: a bright edge cut by the gaps between the links.
            for i in 0..<6 {
                let a = 0.1 + Float(i) * 0.13
                out.polyline(arc(a, a + 0.075, 1), color: i < 4 ? light : mix(light, color, 0.5), width: width * 0.3, glow: 0)
            }
        } else {
            out.polyline(arc(0.2, 0.42, 2), color: light, width: width * 0.4, glow: 0)
        }
    }

    /// A horizontal disk is an ellipse. Thin bars draw it without a layer of its own.
    static func lid(_ out: inout PrimitiveEmitter, _ x: Float, _ y: Float, _ r: Float, _ color: ColorRGBA = brass) {
        for (grow, dy, color) in [(Float(0.7), Float(0.9), rivetShadow), (0, 0.7, mix(color, rivetShadow, 0.45)), (0, 0, color),
                                  (-1.3, -0.05, mix(color, parchment, 0.45))] {
            let rx = r + grow, ry = rx * sag, bars = 7, step = 2 * ry / Float(bars)
            for k in 0..<bars {
                let v = (Float(k) + 0.5) / Float(bars) * 2 - 1, half = rx * (1 - v * v).squareRoot()
                out.roundedRect(Rect2D(x: x - half, y: y + dy + v * ry - step / 2, width: 2 * half, height: step + 0.2), fill: color)
            }
        }
    }

    /// Horizontal plate that holds the works, seen from its edge.
    static func plate(_ out: inout PrimitiveEmitter, from a: Float, to b: Float, y: Float) {
        cast(&out, [Point2D(x: a, y: y), Point2D(x: b, y: y)], width: 2, height: 2.6)
        for (color, width, dy) in [(rivetShadow, Float(3), Float(0)), (brassDark, 2.2, 0), (brass, 1.4, -0.3), (parchment, 0.4, -0.8)] {
            out.line(from: Point2D(x: a, y: y + dy), to: Point2D(x: b, y: y + dy), color: color, width: width, glow: 0)
        }
    }

    /// Turned pillar: capital, neck, vase and plinth.
    static func baluster(_ out: inout PrimitiveEmitter, x: Float, from top: Float, to bottom: Float) {
        let profile: [Float] = [2.5, 2.3, 1.2, 1.7, 1.0, 1.1, 1.4, 1.8, 2.2, 2.4, 2.2, 1.5, 1.0, 1.9, 1.3, 2.4, 2.6]
        let slices = 34, step = (bottom - top) / Float(slices)
        func half(_ slice: Int) -> Float {
            let t = (Float(slice) + 0.5) / Float(slices) * Float(profile.count - 1), i = min(Int(t), profile.count - 2)
            return profile[i] + (profile[i + 1] - profile[i]) * (t - Float(i))
        }
        cast(&out, [Point2D(x: x, y: top), Point2D(x: x, y: bottom)], width: 3, height: 2.6)
        for (scale, dx, color) in [(Float(1.22), Float(0), rivetShadow), (1, 0, brassDark), (0.68, -0.3, brass), (0.24, -0.7, parchment)] {
            for i in 0..<slices {
                let r = half(i), w = r * 2 * scale
                out.roundedRect(Rect2D(x: x + dx * r / 2 - w / 2, y: top + Float(i) * step, width: w, height: step + 0.25), fill: color)
            }
        }
    }

    /// Cylinder that lies on its side, lit from above.
    static func barrel(_ out: inout PrimitiveEmitter, _ rect: Rect2D, _ color: ColorRGBA, cornerRadius: Float = 0.6) {
        out.roundedRect(rect.expanded(0.6), fill: rivetShadow, cornerRadius: cornerRadius + 0.4)
        out.roundedRect(rect, fill: color, cornerRadius: cornerRadius,
                        gradient: LinearGradient(startColor: mix(color, ivory, 0.35), endColor: mix(color, rivetShadow, 0.75), angleRadians: .pi / 2))
    }

    /// Nameplate with a scrolled end on each side.
    static func cartouche(_ out: inout PrimitiveEmitter, _ rect: Rect2D, fill: ColorRGBA) {
        cast(&out, rect, cornerRadius: 2, height: 1.6)
        out.roundedRect(rect.expanded(0.9), fill: rivetShadow, cornerRadius: 2.6)
        out.roundedRect(rect, fill: fill, cornerRadius: 2, border: brass, borderWidth: 0.8)
        for x in [rect.x - 0.3, rect.maxX + 0.3] {
            for y in [rect.y + 1.6, rect.maxY - 1.6] {
                out.circle(.disk(Point2D(x: x, y: y), 1.5), fill: rivetShadow)
                out.circle(.disk(Point2D(x: x, y: y), 1.1), fill: brass, gradient: lit(brass, 0.6))
            }
        }
    }

    // MARK: - Load

    /// The one color of load on the board: patina at rest, brass at half load, cherry red near the limit, amber at the limit.
    static func glow(_ level: Float) -> ColorRGBA { HistoryPhysicalLoad.temperColor(heat: Double(level)) }

    /// Metal that takes the color of its load.
    static func heated(_ metal: ColorRGBA, _ level: Float) -> ColorRGBA { mix(metal, glow(level), 0.35 + 0.5 * min(1, max(0, level))) }

    // MARK: - Instruments for numbers

    /// Part of the thermometer that the mercury fills. The scale runs from 20 to 100 °C.
    static func mercury(_ celsius: Double) -> Float { Float(min(1, max(0, (celsius - 20) / 80))) }

    /// Lying mercury thermometer with one mark for each 20 degrees.
    static func thermometer(_ out: inout PrimitiveEmitter, _ rect: Rect2D, celsius: Double) {
        let y = rect.midY, bulb = rect.height * 0.62, from = rect.x + 2 * bulb, to = rect.maxX - 0.6, fill = mercury(celsius)
        let metal = celsius >= 80 ? rustBright : amberWarm
        out.roundedRect(Rect2D(x: rect.x + bulb, y: rect.y, width: rect.maxX - rect.x - bulb, height: rect.height).expanded(0.4), fill: brass, cornerRadius: rect.height / 2 + 0.4)
        out.roundedRect(Rect2D(x: rect.x + bulb, y: rect.y, width: rect.maxX - rect.x - bulb, height: rect.height), fill: rivetShadow, cornerRadius: rect.height / 2)
        out.line(from: Point2D(x: rect.x + bulb, y: y), to: Point2D(x: from + (to - from) * fill, y: y), color: metal, width: rect.height * 0.62, glow: 0)
        for i in 0...4 {
            let x = from + (to - from) * Float(i) / 4
            out.line(from: Point2D(x: x, y: rect.y), to: Point2D(x: x, y: rect.y + rect.height * 0.4), color: i >= 3 ? rustBright : parchment, width: 0.45, glow: 0)
        }
        out.circle(.disk(Point2D(x: rect.x + bulb, y: y), bulb + 0.5), fill: brass)
        out.circle(.disk(Point2D(x: rect.x + bulb, y: y), bulb), fill: metal)
        out.circle(.disk(Point2D(x: rect.x + bulb * 0.75, y: y - bulb * 0.3), bulb * 0.3), fill: ivory)
    }

    // MARK: - Scrollwork

    /// Consoles at the corners of a tile. They hold it on the board.
    static func consoles(_ out: inout PrimitiveEmitter, _ frame: Rect2D) {
        for sx: Float in [-1, 1] {
            for sy: Float in [-1, 1] {
                let corner = Point2D(x: sx < 0 ? frame.x : frame.maxX, y: sy < 0 ? frame.y : frame.maxY)
                let side = curl(from: Point2D(x: 0.6, y: -14), heading: 1.35, length: 22, bend: (0.06, -0.85), steps: 22)
                scroll(&out, side.map { Point2D(x: corner.x + sx * $0.point.x, y: corner.y + sy * $0.point.y) }, width: (1.2, 2), height: 2.4)
            }
        }
    }

    /// A curve whose bend changes evenly along its length. A small bend gives a stem, a growing one ends in a volute.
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
