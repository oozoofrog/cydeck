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
    /// The machine in the part whose wheels take up a new speed (`HistoryTrains.leads`).
    let turns: HistoryTrains.Machine?
    let transform: Transform3D
    let draw: @Sendable (inout PrimitiveEmitter) -> Void

    init(_ id: String, height: Float, shift: SIMD2<Float> = .zero, tilt: Float = 0, turn: Float = 0, stretch: Float = 1, widen: Float = 1,
         about pivot: Point2D = Point2D(x: 0, y: 0), depth: Float = 0, opacity: Float = 1,
         glides: Bool = false, rolls: Bool = false, turns: HistoryTrains.Machine? = nil, draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) {
        let size = HistoryBoard.size
        self.id = id
        self.glides = glides
        self.rolls = rolls
        self.turns = turns
        self.draw = draw
        transform = Transform3D(translation: SIMD3(shift.x, shift.y, height), rotationEuler: SIMD3(tilt, 0, turn),
                                scale: SIMD3(widen, stretch, 1), anchor: SIMD3(pivot.x / size.width, pivot.y / size.height, -depth), opacity: opacity)
    }

    private init(id: String, glides: Bool, rolls: Bool, turns: HistoryTrains.Machine?, transform: Transform3D, draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) {
        (self.id, self.glides, self.rolls, self.turns, self.transform, self.draw) = (id, glides, rolls, turns, transform, draw)
    }

    func renamed(_ id: String) -> Self { Self(id: id, glides: glides, rolls: rolls, turns: turns, transform: transform, draw: draw) }
}

/// One layer for each part, from low to high. A still board has no gliding layer.
struct HistoryPartLayers: SwiftalView {
    let parts: [HistoryPart]
    let still: Bool
    /// The parts that have another look in the board that fades out, and the place of the first part in the paint order.
    var olds: [[HistoryPart]] = []
    var ease = HistoryEase()
    var z: Int32 = 0

    var body: some SwiftalView {
        let size = HistoryBoard.size
        return ZStack(alignment: .topLeading) {
            ForEach(Array(parts.enumerated()), id: \.element.id) { i, part in
                let looks = [part] + (part.rolls ? [] : olds.compactMap { $0.first { $0.id == part.id } })
                Surface3D(id: (part.rolls ? HistoryGlideDrive.roll : part.glides && !still ? HistoryGlideDrive.prefix : "history.part.") + part.id, transform: part.transform) {
                    HistoryPictures(name: part.id, looks: looks.enumerated().map { [HistoryPicture(look: [Double($0)], turns: $1.turns, draw: $1.draw)] }, ease: ease)
                }.frame(width: size.width, height: size.height).zIndex(ease.isOver ? 0 : (z + Int32(i)) << 16)
            }
        }.frame(width: size.width, height: size.height)
    }
}

/// A drawing on the board.
struct HistoryPicture: Sendable {
    /// Place in the paint order while the board eases.
    var z: Int32 = 0
    /// The readings behind the colours and the light in the drawing. With the same readings it cannot change.
    var look: [Double] = []
    /// The machine in the drawing whose wheels take up a new speed (`HistoryTrains.leads`).
    var turns: HistoryTrains.Machine?
    let draw: @Sendable (inout PrimitiveEmitter) -> Void
}

/// What the board eases now (`HistoryChange`).
struct HistoryEase: Sendable {
    /// Times at which the looks changed, the last one first.
    var starts: [Double] = []
    var leads: [HistoryTrains.Machine: HistoryTrains.Leads] = [:]
    var isOver: Bool { starts.isEmpty && leads.isEmpty }
}

/// The pictures of one layer. While a new load eases in, the shapes that differ between the looks have layers of their own.
struct HistoryPictures: SwiftalView {
    /// Layer that a shape needs: the wheel that turns it, and the change of look that moves it.
    private struct Place: Hashable {
        var wheel: Int?, change: HistoryChange?, look = 0
    }

    let name: String
    let ease: HistoryEase
    private var still: [HistoryPicture] = []
    private var stands: [RenderPrimitive] = []
    private var shapes: [Place: [RenderPrimitive]] = [:]
    private var text: [TextRun] = []
    private var wheels: [(pivot: Point2D, rotor: GPURotor, lead: (turns: Double, start: Double))] = []

    /// `looks` holds the same pictures in each look of the board, the new look first.
    init(name: String, looks: [[HistoryPicture]], ease: HistoryEase) {
        (self.name, self.ease) = (name, ease)
        for (n, picture) in looks[0].enumerated() {
            let changes = looks.contains { $0[n].look != picture.look }, leads = picture.turns.flatMap { ease.leads[$0] } ?? [:]
            guard changes || !leads.isEmpty else {
                still.append(picture)
                continue
            }
            let z = picture.z << 16
            let drawn = (changes ? looks : [looks[0]]).map { look in
                var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
                look[n].draw(&out)
                return out
            }
            // Only the new look has text, on top of its picture.
            for var run in drawn[0].textRuns {
                run.zIndex = z + 0xFFFF
                text.append(run)
            }
            weave(drawn.map(\.primitives), z, leads)
        }
    }

    /// Keeps the shapes that all looks share. A solid shape with a new colour stands at once under its old self. A shape that is new or lets light through comes.
    private mutating func weave(_ looks: [[RenderPrimitive]], _ z: Int32, _ leads: HistoryTrains.Leads) {
        let last = looks.count - 1, pairs = (0..<last).map { Self.pairs(looks[$0], looks[$0 + 1]) }
        // The change with which each shape came. `0` has always been there.
        var came = looks.map { Array(repeating: 0, count: $0.count) }, stays = looks.map { Array(repeating: false, count: $0.count) }
        for k in (0..<last).reversed() {
            for i in looks[k].indices {
                guard let old = pairs[k][i] else {
                    came[k][i] = k + 1
                    continue
                }
                if Self.differ(looks[k][i], looks[k + 1][old]) {
                    if came[k + 1][old] > 0 || min(Self.light(looks[k][i]).least, Self.light(looks[k + 1][old]).least) < 0.99 { came[k][i] = k + 1 }
                } else {
                    (came[k][i], stays[k + 1][old]) = (came[k + 1][old], true)
                }
            }
        }
        for i in looks[0].indices {
            let k = came[0][i]
            add(looks[0][i], k == 0 ? nil : Self.arrival(looks[0][i]), k, z + Int32(i + 1) * 4, leads)
        }
        // Each old shape lies right above its new self, or above the shape before it.
        var slots = Array(looks[0].indices)
        for k in 1..<looks.count {
            var next = Array(repeating: -1, count: looks[k].count)
            for (i, old) in pairs[k - 1].enumerated() { if let old { next[old] = slots[i] } }
            for i in next.indices {
                if next[i] < 0, i > 0 { next[i] = next[i - 1] }
                guard !stays[k][i] else { continue }
                var shape = looks[k][i]
                // A change during a change: the shape goes from the light that it had reached.
                if came[k][i] > 0 { shape.opacity *= Self.arrival(shape).progress(ease.starts[k - 1] - ease.starts[came[k][i] - 1]) }
                add(shape, .fade, k, z + Int32(next[i] + 1) * 4 + Int32(k), leads)
            }
            slots = next
        }
    }

    private mutating func add(_ shape: RenderPrimitive, _ change: HistoryChange?, _ look: Int, _ z: Int32, _ leads: HistoryTrains.Leads) {
        var shape = shape, wheel: Int?
        shape.zIndex = z
        if !leads.isEmpty, shape.motion != .none {
            let motion = shape.motion, rotor = GPURotor(rate: motion.rate, phase: motion.phase)
            if let lead = leads[rotor] {
                wheel = wheels.firstIndex { $0.pivot == motion.pivot && $0.rotor == rotor } ?? wheels.count
                if wheel == wheels.count { wheels.append((motion.pivot, rotor, lead)) }
            }
        }
        if wheel == nil, change == nil {
            stands.append(shape)
        } else {
            shapes[Place(wheel: wheel, change: change, look: change == nil ? 0 : look), default: []].append(shape)
        }
    }

    /// For each shape the old one with the same outline and motion, in the same order.
    private static func pairs(_ new: [RenderPrimitive], _ old: [RenderPrimitive]) -> [Int?] {
        func same(_ a: RenderPrimitive, _ b: RenderPrimitive) -> Bool {
            a.kind == b.kind && a.frame == b.frame && a.param0 == b.param0 && a.param1 == b.param1 && a.param2 == b.param2 && a.param3 == b.param3
                && a.cornerRadius == b.cornerRadius && a.borderWidth == b.borderWidth && a.glowRadius == b.glowRadius && a.motion == b.motion
                && a.clipRect == b.clipRect && a.effect == b.effect && a.isFlowPoint == b.isFlowPoint && a.isSpinningPoint == b.isSpinningPoint
                && a.gradient?.angleRadians == b.gradient?.angleRadians
        }
        var next = 0
        return new.map { shape in
            guard let match = (next..<min(old.count, next + 64)).first(where: { same(shape, old[$0]) }) else { return nil }
            next = match + 1
            return match
        }
    }

    /// The eye sees no step of `3/255`.
    private static func differ(_ a: RenderPrimitive, _ b: RenderPrimitive) -> Bool {
        func far(_ a: ColorRGBA, _ b: ColorRGBA) -> Bool { a != b && max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b), abs(a.a - b.a)) > 0.012 }
        return far(a.fill, b.fill) || far(a.borderColor, b.borderColor) || abs(a.opacity - b.opacity) > 0.012
            || far(a.gradient?.endColor ?? a.fill, b.gradient?.endColor ?? b.fill)
    }

    /// Least and most opacity in a shape.
    private static func light(_ p: RenderPrimitive) -> (least: Float, most: Float) {
        let end = p.gradient?.endColor.a ?? p.fill.a, border = p.borderWidth > 0 ? p.borderColor.a : 0
        return (p.opacity * max(border, min(p.fill.a, end)), p.opacity * max(border, p.fill.a, end))
    }

    private static func arrival(_ p: RenderPrimitive) -> HistoryChange { light(p).most < 0.7 ? .rise : .flood }

    var body: some SwiftalView {
        let size = HistoryBoard.size
        if ease.isOver {
            Canvas(size: size) { f, out in
                out.translated(by: f.origin) { out in for picture in still { picture.draw(&out) } }
            }
        } else {
            ForEach(Array(still.enumerated()), id: \.offset) { _, picture in
                Canvas(size: size) { f, out in out.translated(by: f.origin) { picture.draw(&$0) } }.zIndex(picture.z << 16)
            }
            if !stands.isEmpty || !text.isEmpty { canvas(stands, text) }
            layers(nil)
            ForEach(Array(wheels.enumerated()), id: \.offset) { i, wheel in
                Surface3D(id: HistoryChange.spin.layer("\(name).\(i)"), transform: HistoryChange.spin.declared(at: wheel.lead.start, about: wheel.pivot, turns: wheel.lead.turns)) {
                    ZStack(alignment: .topLeading) {
                        canvas(shapes[Place(wheel: i)] ?? [], [])
                        layers(i)
                    }
                }.frame(width: size.width, height: size.height)
            }
        }
    }

    /// A layer for each change of the shapes on the board, or on one wheel.
    @Swiftal.ViewBuilder
    private func layers(_ wheel: Int?) -> some SwiftalView {
        let size = HistoryBoard.size
        ForEach([HistoryChange.rise, .flood, .fade], id: \.self) { change in
            ForEach(Array(ease.starts.indices), id: \.self) { k in
                if let shapes = shapes[Place(wheel: wheel, change: change, look: k + 1)] {
                    Surface3D(id: change.layer((wheel.map { "\(name).\($0)" } ?? name) + "-\(k)"), transform: change.declared(at: ease.starts[k])) { canvas(shapes, []) }
                        .frame(width: size.width, height: size.height)
                }
            }
        }
    }

    private func canvas(_ shapes: [RenderPrimitive], _ text: [TextRun]) -> some SwiftalView {
        Canvas(size: HistoryBoard.size) { f, out in
            out.translated(by: f.origin) { out in
                for shape in shapes { out.emit(shape) }
                for run in text { out.emit(run) }
            }
        }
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
