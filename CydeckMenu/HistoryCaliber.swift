import Foundation
import Swiftal

/// Layout of the watch movement that carries the DEM board. Pure values, no drawing.
/// The rear train lies under the rotors and tiles, a second train fills the open-worked tiles, and each core has its
/// own movement around its dial.
struct HistoryCaliber: Equatable, Sendable {
    struct Wheel: Equatable, Sendable {
        /// Tooth pitch in points. One pitch for every wheel lets any two of them mesh.
        static let pitch: Float = 3.4

        let x: Float, y: Float, r: Float
        let color: ColorRGBA
        let forward: Bool
        var spokes = 4
        /// Round openings in the web of a large wheel.
        var holes = 0

        var center: Point2D { Point2D(x: x, y: y) }
        /// Large wheels lie in the lower of the two rear planes.
        var isLarge: Bool { r > 20 }
        var teeth: Int { Int(2 * .pi * r / Self.pitch) }
    }

    /// Center lines of a bridge. Its screws sit on the given points.
    struct Bridge: Equatable, Sendable {
        let points: [Point2D]
        let width: Float
        var screws: [Point2D] = []
    }

    static let warm = RGB(hex: 0x7A5F39).rgba, cool = RGB(hex: 0x2E5C46).rgba, red = RGB(hex: 0x8A5630).rgba

    /// In paint order. A wheel with a hub has its jewel above the bridges.
    let wheels: [Wheel]
    let bridges: [Bridge]
    let hubs: [Wheel]

    init(_ board: HistoryBoard) {
        let (lower, sole) = Self.lower(board)
        let (upper, arches) = Self.upper(board)
        wheels = lower + upper
        bridges = sole + arches
        // The rotors cover the hub of the wheel behind them, and the tiles cover the two large side wheels.
        hubs = wheels.filter { !$0.isLarge }
    }

    /// `B2`: wheels in the gaps between the tiles and along the edges of the board.
    private static func lower(_ board: HistoryBoard) -> ([Wheel], [Bridge]) {
        guard let mem = board.packages[.memory].map(Rect2D.init), let ssd = board.packages[.disk].map(Rect2D.init),
              let gpu = board.packages[.gpu].map(Rect2D.init), let net = board.packages[.network].map(Rect2D.init),
              let bat = board.packages[.battery].map(Rect2D.init) else { return ([], []) }
        let mid = HistoryBoard.size.width / 2, seam = (gpu.maxY + net.y) / 2, low = net.maxY
        /// The same wheel on both sides of the board, turning in opposite directions.
        func pair(_ x: Float, _ y: Float, _ r: Float, _ left: ColorRGBA, _ right: ColorRGBA, _ forward: Bool,
                  spokes: Int = 4, holes: Int = 0) -> [Wheel] {
            [Wheel(x: x, y: y, r: r, color: left, forward: forward, spokes: spokes, holes: holes),
             Wheel(x: 2 * mid - x, y: y, r: r, color: right, forward: !forward, spokes: spokes, holes: holes)]
        }
        let corner = pair(net.x - 1, net.midY + 2, 17, warm, cool, false, spokes: 5)
        let wheels = pair(mem.midX, mem.midY, 41, warm, cool, true, spokes: 0, holes: 28)
            + [Wheel(x: mid, y: mem.midY + 3, r: 36, color: red, forward: false, spokes: 8)]
            + corner + [Wheel(x: mid, y: net.midY, r: 18.5, color: red, forward: true, spokes: 6)]
            + pair(net.midX - 14, low - 1, 13, warm, cool, true, spokes: 5)
            + pair(net.midX + 15, low + 3, 9.5, red, red, false)
            + pair(10.5, seam - 3, 7.5, red, red, true) + pair(8.5, mem.y + 7, 6, red, red, false)
            + pair(mem.maxX + 6, mem.y - 2, 7, red, red, false)
            + [Wheel(x: mid, y: low + 4, r: 7, color: warm, forward: false)]
            + pair(net.x + 14, low + 4, 7, red, red, true) + pair(mid - 22, seam, 7, warm, cool, true)
            + pair(mem.maxX + 6, seam, 9, red, red, true)
        let sole = (0...12).map { i in
            let u = Float(i) / 6 - 1
            return Point2D(x: mid + u * 104, y: low + 14 - 4.5 * u * u)
        }
        return (wheels, [Bridge(points: [sole[0], corner[0].center], width: 4.2),
                         Bridge(points: [sole[12], corner[1].center], width: 4.2),
                         Bridge(points: sole, width: 4.2, screws: stride(from: 0, through: 12, by: 3).map { sole[$0] })])
    }

    /// `B1`: large wheels around the rotors and the center train between P and E.
    private static func upper(_ board: HistoryBoard) -> ([Wheel], [Bridge]) {
        guard board.clusters.count == 2 else { return bank(board.rotors.map(Rect2D.init), tiles: Float(board.tiles.minY)) }
        let mid = HistoryBoard.size.width / 2
        let y = HistoryCoreDial.center(in: board.clusters[0], isP: true, rotor: board.rotors.first).y
        func at(_ x: Float, _ dy: Float) -> Point2D { Point2D(x: mid + x, y: y + dy) }
        func pair(_ x: Float, _ dy: Float, _ r: Float, _ left: ColorRGBA, _ right: ColorRGBA, _ forward: Bool, spokes: Int = 4) -> [Wheel] {
            [Wheel(x: mid - x, y: y + dy, r: r, color: left, forward: forward, spokes: spokes),
             Wheel(x: mid + x, y: y + dy, r: r, color: right, forward: !forward, spokes: spokes)]
        }
        switch board.rotors.count {
        case 0:
            return ([Wheel(x: mid, y: y, r: 31, color: red, forward: true, spokes: 6, holes: 18),
                     Wheel(x: mid, y: y - 7, r: 12.5, color: warm, forward: false),
                     Wheel(x: mid, y: y + 13, r: 7, color: red, forward: true, spokes: 3)],
                    [Bridge(points: [at(-26, -27), at(0, -24), at(26, -27)], width: 4.4, screws: [at(-10, -25), at(10, -25)]),
                     Bridge(points: [at(0, -24), at(0, -7)], width: 3.4)])
        case 1:
            return (pair(34, -24, 17, warm, cool, false, spokes: 5) + pair(35, 25, 14, warm, cool, true, spokes: 5)
                        + [Wheel(x: mid, y: y, r: 36, color: red, forward: true, spokes: 0, holes: 24)]
                        + pair(41, 0, 7.5, warm, cool, false),
                    [Bridge(points: [at(-62, -31), at(-34, -36), at(0, -39), at(34, -36), at(62, -31)], width: 4.6,
                            screws: [at(-20, -37.5), at(20, -37.5)])]
                        + [-34, 34].map { Bridge(points: [at($0, -36), at($0, -24)], width: 3.6) })
        default:
            let fan = mid - Float(board.rotors[0].midX)
            return ([Wheel(x: mid + fan, y: y, r: 35.5, color: cool, forward: false, spokes: 0, holes: 24),
                     Wheel(x: mid - fan, y: y, r: 35.5, color: warm, forward: true, spokes: 0, holes: 24)]
                        + pair(57, -33, 8.5, warm, cool, false) + pair(66, 32, 8.5, red, red, true)
                        + pair(17, -34, 8, warm, cool, false) + pair(17, 34, 8, warm, cool, true)
                        + [Wheel(x: mid, y: y - 27, r: 11, color: red, forward: false), Wheel(x: mid, y: y + 27, r: 11, color: red, forward: true)],
                    [Bridge(points: [at(-fan - 40, -34), at(-fan, -39.5), at(0, -41), at(fan, -39.5), at(fan + 40, -34)], width: 4.6,
                            screws: [at(-fan - 18, -37.2), at(-14, -40.5), at(14, -40.5), at(fan + 18, -37.2)]),
                     Bridge(points: [at(0, -41), at(0, -27)], width: 3.6)])
        }
    }

    /// `B1` without core movements: one large wheel behind each rotor, small ones in the notches, and an arch on two posts.
    private static func bank(_ rotors: [Rect2D], tiles: Float) -> ([Wheel], [Bridge]) {
        guard rotors.count > 1 else { return ([], []) }
        let mid = HistoryBoard.size.width / 2, y = rotors[0].midY, pitch = rotors[1].midX - rotors[0].midX
        let radius = min(rotors[0].width, rotors[0].height) / 2, half = mid - rotors[0].midX + radius
        func color(_ i: Int) -> ColorRGBA { i.isMultiple(of: 2) ? warm : cool }
        // Neighbors turn against each other, and the wheels in a notch against the one on their left.
        let large = rotors.enumerated().map { i, r in
            Wheel(x: r.midX, y: y, r: pitch / 2 + 3.6, color: color(i), forward: i.isMultiple(of: 2), spokes: 0, holes: 24)
        }
        let notches = rotors.dropLast().map { $0.midX + pitch / 2 }
        let rise = pitch * 0.42, small = max(5, pitch * 0.17)
        let between = notches.enumerated().flatMap { i, x in
            [-rise, rise].map { Wheel(x: x, y: y + $0, r: small, color: i.isMultiple(of: 2) ? red : color(i), forward: !i.isMultiple(of: 2)) }
        }
        let ends: [Wheel] = [-1, 1].flatMap { (side: Float) in
            [(-0.62, Float(8)), (0.62, 7)].map { (dy: Float, r: Float) in
                Wheel(x: mid + side * (half + 2), y: y + dy * radius - 2, r: r, color: dy < 0 ? (side < 0 ? warm : cool) : red, forward: (side < 0) == (dy < 0))
            }
        }
        // The arch clears the rotors, and the clock hangs on it.
        let top = radius + 12, foot = min(half + 7, mid - 6)
        let arch = (0...8).map { i in
            let u = Float(i) / 4 - 1
            return Point2D(x: mid + u * foot, y: y - top + 7 * u * u)
        }
        return (large + between + ends,
                notches.map { Bridge(points: [Point2D(x: $0, y: y - top + 1), Point2D(x: $0, y: y - rise)], width: 3.4) }
                    + [arch[0], arch[8]].map { Bridge(points: [$0, Point2D(x: $0.x, y: tiles + 4)], width: 4.2) }
                    + [Bridge(points: arch, width: 4.6, screws: [arch[1], arch[3], arch[5], arch[7]])])
    }

    /// Visible gear-to-gear meshing contact points of the rear train, ordered by contact radius (primary drive gears first).
    func meshPoints(in board: HistoryBoard) -> [HistoryGearMesh] {
        let tiles = Array(board.packages.values).map(Rect2D.init)
        let rotors = board.rotors.map(Rect2D.init)
        var candidates: [(mesh: HistoryGearMesh, priority: Float)] = []
        for i in wheels.indices {
            let a = wheels[i]
            for j in (i + 1)..<wheels.count {
                let b = wheels[j]
                guard a.forward != b.forward else { continue }
                let dx = b.x - a.x, dy = b.y - a.y, dist = hypot(dx, dy)
                guard dist > 4 else { continue }
                let gap = dist - (a.r + b.r)
                guard (-2.8...1.6).contains(gap) else { continue }
                let ratio = a.r / (a.r + b.r)
                let point = Point2D(x: a.x + dx * ratio, y: a.y + dy * ratio)
                guard point.x >= 6, point.x <= HistoryBoard.size.width - 6,
                      point.y >= 16, point.y <= HistoryBoard.size.height - 6 else { continue }
                // Skip nips buried behind opaque B2 tiles or fan rotors.
                let insideTile = tiles.contains {
                    point.x > $0.x + 1.5 && point.x < $0.maxX - 1.5 && point.y > $0.y + 1.5 && point.y < $0.maxY - 1.5
                }
                let insideRotor = rotors.contains {
                    hypot(point.x - $0.midX, point.y - $0.midY) < min($0.width, $0.height) / 2 - 1
                }
                guard !insideTile, !insideRotor else { continue }
                let ux = dx / dist, uy = dy / dist
                let sign: Float = a.forward ? 1 : -1
                let tangent = SIMD2(-uy * sign, ux * sign)
                let seed = UInt32((i &+ 1) &* 73 &+ (j &+ 1) &* 19)
                candidates.append((HistoryGearMesh(point: point, tangent: tangent, seed: seed), a.r + b.r))
            }
        }
        // Keep primary largest-gear contacts first and deduplicate tightly clustered nips (< 8 pt apart).
        var result: [HistoryGearMesh] = []
        for item in candidates.sorted(by: { $0.priority > $1.priority }) {
            if result.allSatisfy({ hypot($0.point.x - item.mesh.point.x, $0.point.y - item.mesh.point.y) >= 8 }) {
                result.append(item.mesh)
            }
        }
        return result
    }

    // MARK: - Open-worked tiles

    static let wellInset: Float = 3
    /// Dark enough for every reading: each text color keeps `4.5 : 1` on each of these.
    static let deepWarm = RGB(hex: 0x3D2F1C).rgba, deepCool = RGB(hex: 0x1A382A).rgba, deepRed = RGB(hex: 0x4A2A17).rgba
    static let deepStrut = RGB(hex: 0x2A231C).rgba, deepEdge = RGB(hex: 0x40311D).rgba, deepJewel = RGB(hex: 0x5C1C11).rgba

    /// Wheels inside one tile. The struts join their pivots in this order.
    static func inner(_ id: MetricID, _ rect: Rect2D) -> [Wheel] {
        let well = rect.expanded(-wellInset)
        func wheel(_ x: Float, _ y: Float, _ r: Float, _ color: ColorRGBA, _ forward: Bool, _ spokes: Int = 4, holes: Int = 0) -> Wheel {
            Wheel(x: well.x + x * well.width, y: well.y + y * well.height, r: r, color: color, forward: forward, spokes: spokes, holes: holes)
        }
        switch id {
        case .memory, .disk:
            // SSD mirrors MEM.
            let left = id == .memory, main = left ? deepWarm : deepCool
            func side(_ x: Float, _ y: Float, _ r: Float, _ color: ColorRGBA, _ forward: Bool, _ spokes: Int = 4, holes: Int = 0) -> Wheel {
                wheel(left ? x : 1 - x, y, r, color, forward == left, spokes, holes: holes)
            }
            return [side(0.72, 0.16, 17, main, true, 5), side(0.30, 0.42, 13, deepRed, false), side(0.86, 0.56, 15, main, true, 0, holes: 14),
                    side(0.42, 0.86, 18, main, false, 6), side(0.92, 0.92, 9, deepRed, true), side(0.28, 0.10, 8, deepRed, false, 3)]
        case .cpu:
            return [wheel(0.10, 0.12, 13, deepWarm, true, 5), wheel(0.26, 0.96, 10, deepRed, false),
                    wheel(0.74, 0.96, 10, deepRed, true), wheel(0.90, 0.12, 13, deepCool, false, 5)]
        case .gpu:
            return [wheel(0.80, 0.34, 18, deepRed, true, 6), wheel(0.52, 0.72, 14, deepWarm, false, 5), wheel(0.95, 0.94, 10, deepCool, true),
                    wheel(0.40, 0.12, 9, deepCool, true), wheel(0.08, 0.95, 9, deepWarm, false), wheel(0.06, 0.06, 9, deepRed, true)]
        case .network:
            return [wheel(0.14, 0.30, 14, deepWarm, false, 5), wheel(0.42, 0.75, 14, deepRed, true, 5),
                    wheel(0.68, 0.22, 13, deepWarm, false, 0, holes: 12), wheel(0.90, 0.80, 12, deepCool, true)]
        case .battery:
            return [wheel(0.50, 0.28, 13, deepCool, true, 5), wheel(0.74, 0.74, 15, deepRed, false, 6),
                    wheel(0.95, 0.20, 11, deepCool, true), wheel(0.06, 0.92, 9, deepWarm, true)]
        }
    }
}
