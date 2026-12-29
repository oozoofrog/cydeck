import Foundation
import Swiftal

/// Layout of the watch movement that carries the DEM board. Pure values, no drawing.
/// Every rear gear belongs to one of two strict Z planes (`deep = -34 pt`, `mid = -18 pt`).
/// Coplanar neighbors mesh at exact pitch-circle tangency with opposite spin; cross-plane handoffs
/// occur exclusively through coaxial wheel-and-pinion arbors seated on screw-anchored bridges.
struct HistoryCaliber: Equatable, Sendable {
    struct Wheel: Equatable, Sendable {
        enum Plane: Equatable, Sendable { case deep, mid }

        /// Tooth pitch in points. Exact pitch-derived radii eliminate integer truncation slip.
        static let pitch: Float = 3.4

        let x: Float, y: Float, r: Float
        let color: ColorRGBA
        let forward: Bool
        var plane: Plane = .mid
        var spokes = 4
        /// Round openings in the web of a large wheel.
        var holes = 0

        var center: Point2D { Point2D(x: x, y: y) }
        /// Deep-plane wheels lie at `z = -34 pt`; mid-plane wheels lie at `z = -18 pt`.
        var isLarge: Bool { plane == .deep }
        var teeth: Int { Int((2 * .pi * r / Self.pitch).rounded()) }

        static func radius(teeth: Int) -> Float { Float(teeth) * pitch / (2 * .pi) }

        static func meshed(x: Float, y: Float, teeth: Int, plane: Plane, color: ColorRGBA,
                           forward: Bool, spokes: Int = 4, holes: Int = 0) -> Wheel {
            Wheel(x: x, y: y, r: radius(teeth: teeth), color: color, forward: forward,
                  plane: plane, spokes: spokes, holes: holes)
        }

        /// Places a coplanar external meshing wheel tangent at `angleDegrees` (screen Y down) with opposite spin.
        func tangent(at angleDegrees: Float, teeth: Int, color: ColorRGBA,
                     spokes: Int = 4, holes: Int = 0) -> Wheel {
            let nextR = Self.radius(teeth: teeth)
            let rad = angleDegrees * .pi / 180
            return Wheel(x: x + (r + nextR) * cos(rad), y: y + (r + nextR) * sin(rad),
                         r: nextR, color: color, forward: !forward, plane: plane, spokes: spokes, holes: holes)
        }

        /// Places a coaxial compound-arbor wheel/pinion on the opposite Z plane sharing this arbor's spin.
        func coaxial(plane: Plane, teeth: Int, color: ColorRGBA, spokes: Int = 4, holes: Int = 0) -> Wheel {
            Wheel(x: x, y: y, r: Self.radius(teeth: teeth), color: color, forward: forward,
                  plane: plane, spokes: spokes, holes: holes)
        }
    }

    /// Center lines of a bridge. Its screws sit on the given points.
    struct Bridge: Equatable, Sendable {
        let points: [Point2D]
        let width: Float
        var screws: [Point2D] = []
    }

    static let warm = RGB(hex: 0x7A5F39).rgba, cool = RGB(hex: 0x2E5C46).rgba, red = RGB(hex: 0x8A5630).rgba

    /// In paint order. Every mid-plane wheel sits on a bridge and carries a ruby jewel hub.
    let wheels: [Wheel]
    let bridges: [Bridge]
    let hubs: [Wheel]

    init(_ board: HistoryBoard) {
        let (lower, sole) = Self.lower(board)
        let (upper, arches) = Self.upper(board)
        wheels = lower + upper
        bridges = sole + arches
        hubs = wheels.filter { $0.plane == .mid }
    }

    /// `B2`: Prime-mover input (`PWR`/`BAT`) → deep great-wheel bus (`z = -34`) → compound arbor →
    /// tangent mid-plane train (`z = -18`) spanning the sole arch, tile seam, and outer flanks.
    private static func lower(_ board: HistoryBoard) -> ([Wheel], [Bridge]) {
        guard let net = board.packages[.network].map(Rect2D.init) else { return ([], []) }
        let mid = HistoryBoard.size.width / 2, low = net.maxY

        // Deep plane (z = -34): PWR/BAT prime-mover input wheel drives center & flanking great wheels at exact tangency.
        let netMidDeep = Wheel.meshed(x: mid, y: net.midY, teeth: 36, plane: .deep, color: red, forward: false, spokes: 6)
        let pwrInput = netMidDeep.tangent(at: 0, teeth: 48, color: cool, spokes: 6, holes: 16)
        let netGreat = netMidDeep.tangent(at: 180, teeth: 48, color: warm, spokes: 6, holes: 16)
        let midBig = netMidDeep.tangent(at: -90, teeth: 74, color: red, spokes: 8)
        let memBigL = midBig.tangent(at: 180, teeth: 78, color: warm, spokes: 0, holes: 28)
        let memBigR = midBig.tangent(at: 0, teeth: 78, color: cool, spokes: 0, holes: 28)

        // Mid plane (z = -18): coaxial compound pinion on `netMidDeep` drives two unbroken tangent branches:
        // (1) Sole arch & outer flanks (`lowCen -> lowA..D -> corner -> edgeSeam -> edgeMem`),
        // (2) Horizontal GPU/NET seam train (`seamCen -> seamIn -> seamOut -> seamFlank`).
        let netMid = netMidDeep.coaxial(plane: .mid, teeth: 34, color: red, spokes: 6)
        let lowCen = netMid.tangent(at: 90, teeth: 14, color: warm, spokes: 4)
        let lowAL = lowCen.tangent(at: 174, teeth: 18, color: red, spokes: 4)
        let lowAR = lowCen.tangent(at: 6, teeth: 18, color: red, spokes: 4)
        let lowBL = lowAL.tangent(at: 188, teeth: 22, color: warm, spokes: 5)
        let lowBR = lowAR.tangent(at: -8, teeth: 22, color: cool, spokes: 5)
        let lowCL = lowBL.tangent(at: 194, teeth: 20, color: red, spokes: 4)
        let lowCR = lowBR.tangent(at: -14, teeth: 20, color: red, spokes: 4)
        let lowDL = lowCL.tangent(at: 198, teeth: 18, color: warm, spokes: 4)
        let lowDR = lowCR.tangent(at: -18, teeth: 18, color: cool, spokes: 4)
        let cornerL = lowDL.tangent(at: 194, teeth: 28, color: warm, spokes: 5)
        let cornerR = lowDR.tangent(at: -14, teeth: 28, color: cool, spokes: 5)
        let edgeSeamL = cornerL.tangent(at: -104, teeth: 15, color: red, spokes: 4)
        let edgeSeamR = cornerR.tangent(at: -76, teeth: 15, color: red, spokes: 4)
        let edgeMemL = edgeSeamL.tangent(at: -94, teeth: 13, color: warm, spokes: 3)
        let edgeMemR = edgeSeamR.tangent(at: -86, teeth: 13, color: cool, spokes: 3)

        let seamCen = netMid.tangent(at: -90, teeth: 15, color: red, spokes: 4)
        let seamInL = seamCen.tangent(at: 180, teeth: 13, color: warm, spokes: 3)
        let seamInR = seamCen.tangent(at: 0, teeth: 13, color: cool, spokes: 3)
        let seamOutL = seamInL.tangent(at: 180, teeth: 15, color: red, spokes: 4)
        let seamOutR = seamInR.tangent(at: 0, teeth: 15, color: red, spokes: 4)
        let seamFlankL = seamOutL.tangent(at: 180, teeth: 17, color: warm, spokes: 4)
        let seamFlankR = seamOutR.tangent(at: 0, teeth: 17, color: cool, spokes: 4)

        let wheels = [
            netMidDeep, pwrInput, netGreat, midBig, memBigL, memBigR,
            netMid, lowCen, lowAL, lowAR, lowBL, lowBR, lowCL, lowCR, lowDL, lowDR,
            cornerL, cornerR, edgeSeamL, edgeSeamR, edgeMemL, edgeMemR,
            seamCen, seamInL, seamInR, seamOutL, seamOutR, seamFlankL, seamFlankR
        ]

        // Screw-anchored bridges supporting 100% of mid-plane hubs plus the curved 6 o'clock sole arch.
        let soleArc = (0...12).map { i in
            let u = Float(i) / 6 - 1
            return Point2D(x: mid + u * 104, y: low + 14 - 4.5 * u * u)
        }
        let lowerTrainArch = [cornerL, lowDL, lowCL, lowBL, lowAL, lowCen, lowAR, lowBR, lowCR, lowDR, cornerR].map(\.center)
        let bridges = [
            Bridge(points: [seamFlankL, seamOutL, seamInL, seamCen, seamInR, seamOutR, seamFlankR].map(\.center),
                   width: 3.4, screws: [seamFlankL.center, seamFlankR.center]),
            Bridge(points: [lowCen.center, netMid.center, seamCen.center], width: 3.6),
            Bridge(points: [cornerL.center, edgeSeamL.center, edgeMemL.center], width: 3.4, screws: [edgeMemL.center]),
            Bridge(points: [cornerR.center, edgeSeamR.center, edgeMemR.center], width: 3.4, screws: [edgeMemR.center]),
            Bridge(points: lowerTrainArch, width: 3.8, screws: [lowBL.center, lowBR.center]),
            Bridge(points: [soleArc[0], cornerL.center], width: 4.0),
            Bridge(points: [soleArc[12], cornerR.center], width: 4.0),
            Bridge(points: soleArc, width: 4.2, screws: stride(from: 0, through: 12, by: 3).map { soleArc[$0] })
        ]
        return (wheels, bridges)
    }

    /// `B1`: Large wheels around the rotors and the center train between P and E.
    /// In 2-fan mode, `uFanL` (`deep`, `z = -34`) and `uFanR` (`mid`, `z = -18`) stagger across planes via a coaxial pinion
    /// so their bold `r ≈ 35 pt` silhouettes never interpenetrate on the same plane (ADR 0017).
    private static func upper(_ board: HistoryBoard) -> ([Wheel], [Bridge]) {
        guard board.clusters.count == 2 else { return bank(board.rotors.map(Rect2D.init), tiles: Float(board.tiles.minY)) }
        let mid = HistoryBoard.size.width / 2
        let y = HistoryCoreDial.center(in: board.clusters[0], isP: true, rotor: board.rotors.first).y
        func at(_ x: Float, _ dy: Float) -> Point2D { Point2D(x: mid + x, y: y + dy) }

        switch board.rotors.count {
        case 0:
            let uDeep = Wheel.meshed(x: mid, y: y, teeth: 56, plane: .deep, color: red, forward: true, spokes: 6, holes: 18)
            let uPin = uDeep.coaxial(plane: .mid, teeth: 20, color: warm, spokes: 4)
            let uTop = uPin.tangent(at: -90, teeth: 16, color: warm, spokes: 4)
            let uBot = uPin.tangent(at: 90, teeth: 13, color: red, spokes: 3)
            let arch = [at(-26, -27), at(0, -24), at(26, -27)]
            return ([uDeep, uPin, uTop, uBot],
                    [Bridge(points: arch, width: 4.4, screws: [at(-10, -25), at(10, -25)]),
                     Bridge(points: [arch[1], uTop.center, uPin.center, uBot.center], width: 3.4)])

        case 1:
            let uCen = Wheel.meshed(x: mid, y: y, teeth: 66, plane: .deep, color: red, forward: true, spokes: 0, holes: 24)
            let uPin = uCen.coaxial(plane: .mid, teeth: 32, color: red, spokes: 5)
            let uTopL = uPin.tangent(at: -142, teeth: 30, color: warm, spokes: 5)
            let uTopR = uPin.tangent(at: -38, teeth: 30, color: cool, spokes: 5)
            let uSideL = uTopL.tangent(at: 102, teeth: 15, color: warm, spokes: 4)
            let uSideR = uTopR.tangent(at: 78, teeth: 15, color: cool, spokes: 4)
            let uBotL = uSideL.tangent(at: 84, teeth: 22, color: warm, spokes: 5)
            let uBotR = uSideR.tangent(at: 96, teeth: 22, color: cool, spokes: 5)
            let arch = [at(-62, -31), at(-34, -36), at(0, -39), at(34, -36), at(62, -31)]
            return ([uCen, uPin, uTopL, uTopR, uSideL, uSideR, uBotL, uBotR],
                    [Bridge(points: arch, width: 4.6, screws: [at(-20, -37.5), at(20, -37.5)]),
                     Bridge(points: [uTopL.center, uPin.center, uTopR.center], width: 3.6),
                     Bridge(points: [arch[1], uTopL.center, uSideL.center, uBotL.center], width: 3.4),
                     Bridge(points: [arch[3], uTopR.center, uSideR.center, uBotR.center], width: 3.4)])

        default:
            let fan = mid - Float(board.rotors[0].midX)
            let uFanL = Wheel.meshed(x: mid - fan, y: y, teeth: 65, plane: .deep, color: warm, forward: true, spokes: 0, holes: 24)
            let uFanLPin = uFanL.coaxial(plane: .mid, teeth: 53, color: warm, spokes: 6)
            let uFanR = Wheel.meshed(x: mid + fan, y: y, teeth: 65, plane: .mid, color: cool, forward: false, spokes: 0, holes: 24)
            let uOutTL = uFanLPin.tangent(at: -135, teeth: 18, color: warm, spokes: 4)
            let uCenT = uFanLPin.tangent(at: -60, teeth: 16, color: red, spokes: 4)
            let uCenB = uFanLPin.tangent(at: 60, teeth: 16, color: red, spokes: 4)
            let uOutBL = uFanLPin.tangent(at: 132, teeth: 16, color: red, spokes: 4)
            let uOutTR = uFanR.tangent(at: -42, teeth: 16, color: cool, spokes: 4)
            let uOutBR = uFanR.tangent(at: 42, teeth: 15, color: red, spokes: 4)
            let arch = [at(-fan - 40, -34), at(-fan, -39.5), at(0, -41), at(fan, -39.5), at(fan + 40, -34)]
            return ([uFanL, uFanLPin, uFanR, uOutTL, uCenT, uCenB, uOutBL, uOutTR, uOutBR],
                    [Bridge(points: arch, width: 4.6,
                            screws: [at(-fan - 18, -37.2), at(-14, -40.5), at(14, -40.5), at(fan + 18, -37.2)]),
                     Bridge(points: [arch[2], uCenT.center, uFanLPin.center, uCenB.center], width: 3.4),
                     Bridge(points: [uOutTL.center, uFanLPin.center, uOutBL.center], width: 3.4),
                     Bridge(points: [uOutTR.center, uFanR.center, uOutBR.center], width: 3.4)])
        }
    }

    /// `B1` without core movements (3+ fans): large wheels alternate `deep`/`mid` across the bank with coaxial pinions
    /// so adjacent `r ≈ 35 pt` wheels couple cleanly without same-plane rim collisions.
    private static func bank(_ rotors: [Rect2D], tiles: Float) -> ([Wheel], [Bridge]) {
        guard rotors.count > 1 else { return ([], []) }
        let mid = HistoryBoard.size.width / 2, y = rotors[0].midY, pitch = rotors[1].midX - rotors[0].midX
        let radius = min(rotors[0].width, rotors[0].height) / 2, half = mid - rotors[0].midX + radius
        func color(_ i: Int) -> ColorRGBA { i.isMultiple(of: 2) ? warm : cool }
        let mainTeeth = min(80, max(24, Int((2 * .pi * (pitch / 2 + 3.4) / Wheel.pitch).rounded())))
        let mainR = Wheel.radius(teeth: mainTeeth)
        let pinTeeth = min(80, max(10, Int((2 * .pi * max(6, pitch - mainR) / Wheel.pitch).rounded())))

        var wheels: [Wheel] = []
        var bridges: [Bridge] = []
        var midAnchors: [Wheel] = []
        for (i, r) in rotors.enumerated() {
            let even = i.isMultiple(of: 2)
            let main = Wheel.meshed(x: r.midX, y: y, teeth: mainTeeth, plane: even ? .deep : .mid,
                                    color: color(i), forward: even, spokes: 0, holes: 24)
            wheels.append(main)
            if even {
                let pin = main.coaxial(plane: .mid, teeth: pinTeeth, color: color(i), spokes: 6)
                wheels.append(pin)
                midAnchors.append(pin)
            } else {
                midAnchors.append(main)
            }
        }
        // Notch idlers driven cleanly from alternating coaxial mid-plane pinions.
        var notchTops: [Wheel] = []
        for i in stride(from: 0, to: midAnchors.count, by: 2) {
            let anchor = midAnchors[i]
            if i + 1 < midAnchors.count {
                let nt = anchor.tangent(at: -45, teeth: 16, color: red, spokes: 4)
                let nb = anchor.tangent(at: 45, teeth: 16, color: red, spokes: 4)
                wheels += [nt, nb]
                notchTops.append(nt)
                bridges.append(Bridge(points: [nt.center, anchor.center, nb.center], width: 3.4))
            }
            if i > 0 {
                let nt = anchor.tangent(at: -135, teeth: 16, color: color(i), spokes: 4)
                let nb = anchor.tangent(at: 135, teeth: 16, color: color(i), spokes: 4)
                wheels += [nt, nb]
                notchTops.append(nt)
                bridges.append(Bridge(points: [nt.center, anchor.center, nb.center], width: 3.4))
            }
        }
        let top = radius + 12, foot = min(half + 7, mid - 6)
        let arch = (0...8).map { i in
            let u = Float(i) / 4 - 1
            return Point2D(x: mid + u * foot, y: y - top + 7 * u * u)
        }
        if midAnchors.count >= 2 {
            bridges.append(Bridge(points: midAnchors.map(\.center), width: 3.6))
        }
        for nt in notchTops {
            bridges.append(Bridge(points: [Point2D(x: nt.x, y: y - top + 2), nt.center], width: 3.2))
        }
        bridges += [arch[0], arch[8]].map { Bridge(points: [$0, Point2D(x: $0.x, y: tiles + 4)], width: 4.2) }
        bridges.append(Bridge(points: arch, width: 4.6, screws: [arch[1], arch[3], arch[5], arch[7]]))
        return (wheels, bridges)
    }

    /// Visible coplanar, pitch-tangent, opposing-spin gear-to-gear meshing contacts of the rear train.
    func meshPoints(in board: HistoryBoard) -> [HistoryGearMesh] {
        let tiles = Array(board.packages.values).map(Rect2D.init)
        let rotors = board.rotors.map(Rect2D.init)
        var candidates: [(mesh: HistoryGearMesh, priority: Float)] = []
        for i in wheels.indices {
            let a = wheels[i]
            for j in (i + 1)..<wheels.count {
                let b = wheels[j]
                // Strict coplanar & opposing-spin meshing law (ADR 0017): never spark across a 16 pt Z-gap.
                guard a.plane == b.plane, a.forward != b.forward else { continue }
                let dx = b.x - a.x, dy = b.y - a.y, dist = hypot(dx, dy)
                guard dist > 4 else { continue }
                let gap = dist - (a.r + b.r)
                guard (-0.6...0.6).contains(gap) else { continue }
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

    /// Exact pitch-tangent gear chain inside each open-worked tile (`0` rim overlap, `0` spin clash).
    /// The struts join their pivots in this order.
    static func inner(_ id: MetricID, _ rect: Rect2D) -> [Wheel] {
        let well = rect.expanded(-wellInset)
        func root(_ fx: Float, _ fy: Float, teeth: Int, color: ColorRGBA, forward: Bool,
                  spokes: Int = 5, holes: Int = 0) -> Wheel {
            Wheel.meshed(x: well.x + fx * well.width, y: well.y + fy * well.height,
                         teeth: teeth, plane: .mid, color: color, forward: forward, spokes: spokes, holes: holes)
        }
        switch id {
        case .memory, .disk:
            let left = id == .memory, main = left ? deepWarm : deepCool
            let w0 = root(0.62, 0.22, teeth: 24, color: main, forward: true, spokes: 5)
            let w1 = w0.tangent(at: 128, teeth: 20, color: deepRed, spokes: 4)
            let w2 = w1.tangent(at: 48, teeth: 22, color: main, spokes: 0, holes: 12)
            let w3 = w2.tangent(at: 126, teeth: 26, color: main, spokes: 6)
            let w4 = w3.tangent(at: 18, teeth: 16, color: deepRed, spokes: 4)
            let chain = [w0, w1, w2, w3, w4]
            guard !left else { return chain }
            return chain.map { w in
                Wheel(x: well.maxX - (w.x - well.x), y: w.y, r: w.r, color: w.color,
                      forward: !w.forward, plane: .mid, spokes: w.spokes, holes: w.holes)
            }
        case .cpu:
            let w0 = root(0.16, 0.42, teeth: 22, color: deepWarm, forward: true, spokes: 5)
            let w1 = w0.tangent(at: 22, teeth: 18, color: deepRed, spokes: 4)
            let w2 = w1.tangent(at: -24, teeth: 18, color: deepRed, spokes: 4)
            let w3 = w2.tangent(at: 24, teeth: 22, color: deepCool, spokes: 5)
            return [w0, w1, w2, w3]
        case .gpu:
            let w0 = root(0.78, 0.42, teeth: 24, color: deepRed, forward: true, spokes: 6)
            let w1 = w0.tangent(at: 162, teeth: 20, color: deepWarm, spokes: 5)
            let w2 = w1.tangent(at: 198, teeth: 18, color: deepCool, spokes: 4)
            let w3 = w2.tangent(at: 156, teeth: 16, color: deepWarm, spokes: 4)
            return [w0, w1, w2, w3]
        case .network:
            let w0 = root(0.18, 0.44, teeth: 22, color: deepWarm, forward: false, spokes: 5)
            let w1 = w0.tangent(at: 16, teeth: 20, color: deepRed, spokes: 5)
            let w2 = w1.tangent(at: -18, teeth: 22, color: deepWarm, spokes: 0, holes: 12)
            let w3 = w2.tangent(at: 18, teeth: 18, color: deepCool, spokes: 4)
            return [w0, w1, w2, w3]
        case .battery:
            let w0 = root(0.46, 0.36, teeth: 22, color: deepCool, forward: true, spokes: 5)
            let w1 = w0.tangent(at: 20, teeth: 24, color: deepRed, spokes: 6)
            let w2 = w1.tangent(at: -26, teeth: 18, color: deepCool, spokes: 4)
            let w3 = w0.tangent(at: 164, teeth: 18, color: deepWarm, spokes: 4)
            return [w3, w0, w1, w2]
        }
    }
}
