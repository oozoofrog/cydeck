import CydeckCore
import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry

// MARK: - DEM Physical Target Mapping

/// Physical horological target on the Deus Ex Machina board or outer Gimbal Cradle pods
/// (`docs/design/DEUS_EX_AGENT_REQUEST.md` v2.0).
enum HistoryRequestTarget: Hashable, Sendable {
    /// One of the six `B2` die tiles.
    case tile(MetricID)
    /// Whole `B2` movement swept by the upper/lower toothed-rack pinion bridge (`> 3` simultaneous `B2` tiles).
    case sweep
    /// 9 o'clock `PROC` cantilevered plumb-scale pod.
    case procPod
    /// 2 o'clock `ALERT` minute-repeater bell turret.
    case alertPod
    /// 3 o'clock `AGENT` winding crown & clutch coupler pod itself.
    case agentPod
    /// `B1` core & fan movement zone (falls back to `.clock` when the Mac has neither fans nor core dials).
    case b1
    /// 12 o'clock analog clock & mainplate upper bezel.
    case clock
    /// Central `NET`–`PWR` coupling bridge for external device queries.
    case bridge

    var isB2Tile: Bool {
        if case .tile = self { return true }
        return false
    }

    var tileID: MetricID? {
        if case .tile(let id) = self { return id }
        return nil
    }

    static func place(for target: AgentRequestTarget, hasB1: Bool) -> Self {
        switch target {
        case .metric(let id): .tile(id)
        case .processes: .procPod
        case .alerts: .alertPod
        case .agents: .agentPod
        case .overview: hasB1 ? .b1 : .clock
        case .hardware: .clock
        case .implants: .bridge
        }
    }
}

// MARK: - DEM Repeater Marks & Timing

/// One active mechanical inspection on the GPU clock (6-stage repeater kinematics, `0.00–1.60 s`).
struct HistoryRequestAim: Hashable, Sendable {
    var place: HistoryRequestTarget
    var start: Double
    /// When the verdigris return shutter opens and coil springs drive the linkage home. `nil` while waiting (`wait_for`).
    var answer: Double?
    /// `wait_for` hold — keeps the camshaft engaged, calipers clamped, and vernier oscillating until resolved.
    var held: Bool
    /// `true` for the full 6-stage bare-board repeater sequence (`0.56 s` arrival + `0.35 s` read + `0.69 s` return).
    var fullSequence: Bool

    /// Stage 1: 3 o'clock crown stem inward stroke (`0.00...0.10`) and coil spring rebound (`0.10...0.20`).
    static let crownIn: Double = 0.10
    static let crownOut: Double = 0.10
    /// Stage 2: 90° bevel gearbox & vertical distribution camshaft rotation (`0.18...0.36`).
    static let camStartOffset: Double = 0.18
    static let camDuration: Double = 0.18
    /// Stage 3: Guided pushrod slide & bellcrank throw (`0.36...0.56`), or twin-rack bridge travel.
    static let rodStartOffset: Double = 0.36
    static let rodDuration: Double = 0.20
    static let bridgeStartOffset: Double = 0.34
    static let bridgeDuration: Double = 0.44
    /// Stage 4: Hinged feeler caliper clamp (`0.54...0.68`) & vernier rail reading (`0.58...0.88`).
    static let clampStartOffset: Double = 0.54
    static let clampDuration: Double = 0.14
    static let vernierStartOffset: Double = 0.58
    static let vernierDuration: Double = 0.30
    static let waitBeatDuration: Double = 1.60
    /// Mechanical trip instant when the hinged 60-second memory drop-flag flips up `0° -> 90°`.
    static let tripOffset: Double = 0.66
    static let flagFlipDuration: Double = 0.08
    /// Stage 5–6: Verdigris shutter open, spring return stroke, and 3 o'clock escapement stamp.
    static let shutterDuration: Double = 0.04
    static let unclampDuration: Double = 0.14
    static let returnDuration: Double = 0.34
    static let bridgeReturnDuration: Double = 0.46
    static let stampDelay: Double = 0.30
    static let stampDuration: Double = 0.30

    var scan: Double { start + (fullSequence ? AgentRequest.arrival(true) : AgentRequest.arrival(false)) }
    var tripped: Double { fullSequence ? start + Self.tripOffset : scan }
    var rodStart: Double { fullSequence ? start + Self.rodStartOffset : start + 0.06 }
    var rodEnd: Double { rodStart + (fullSequence ? Self.rodDuration : 0.16) }
    var clampStart: Double { fullSequence ? start + Self.clampStartOffset : scan }
    var vernierStart: Double { fullSequence ? start + Self.vernierStartOffset : scan }
    var end: Double {
        guard let answer else { return .infinity }
        return answer + (fullSequence ? (AgentRequest.give + AgentRequest.hold + AgentRequest.back) : AgentRequest.back)
    }
}

/// Board deployment mode that governs how much of the DEM repeater hardware runs.
enum HistoryRequestMode: Equatable, Sendable {
    /// Closed bare DEM caliber — full 6-stage repeater kinematics.
    case bareBoard
    /// `B2` Split Caliber is open on `zone` — matching zone gets bezel calipers/vernier; others tick 3 o'clock pod only.
    case splitCaliber(MetricID)
    /// `AGENT` clutch bay is open — active agent row clutch accelerates + teleprinter hammer stamps.
    case agentBay
    /// `PROC` or `ALERT` bay is open — matching bay header clamps; others tick 3 o'clock pod only.
    case plinth(HistoryPlinthScreen)
    /// 6 o'clock update bay is open — 3 o'clock `AGENT` pod crown/clutch only (zero board traversal).
    case updateBay
    /// Theme shift (`HistoryAssembly`) — suppressed completely.
    case suppressed
}

/// Projected DEM repeater inspection marks derived from `AgentRequests`.
struct HistoryRequestMarks: Equatable, Sendable {
    static let tileLimit = 3
    static let consecutiveMergeGap: Double = 0.20

    let mode: HistoryRequestMode
    private(set) var aims: [HistoryRequestAim] = []
    /// 60-second bi-stable hinged drop-flag states (`0` = already raised before attach; `> 0` = GPU flip timestamp).
    private(set) var traces: [HistoryRequestTarget: Double] = [:]
    /// Distinct request start timestamps triggering 3 o'clock winding crown push strokes.
    private(set) var crownStrokes: [Double] = []
    /// Agent targets currently driving active requests (used to boost per-row clutch gears when `AGENT` bay is open).
    private(set) var activeAgentTargets: Set<AgentTarget> = []

    var hasActiveRequests: Bool { !aims.isEmpty }
    var usesBoardLinkages: Bool { mode == .bareBoard && hasActiveRequests }
    var hasSweep: Bool { aims.contains { $0.place == .sweep } }

    /// Continuous 3 o'clock distribution camshaft engagement window across consecutive/overlapping requests.
    var camshaftPresence: (since: Double, until: Double)? {
        guard mode == .bareBoard else { return nil }
        let ordered = aims.sorted { $0.start < $1.start }
        return ordered.reduce(nil) { acc, aim in
            let since = aim.start + HistoryRequestAim.camStartOffset
            let until = aim.answer.map { $0 + HistoryRequestAim.returnDuration } ?? .infinity
            guard let acc else { return (since, until) }
            if since <= acc.until + Self.consecutiveMergeGap {
                return (acc.since, max(acc.until, until))
            }
            return (since, until)
        }
    }

    init(_ requests: AgentRequests, mode: HistoryRequestMode, hasB1: Bool, animated: Bool) {
        self.mode = mode
        guard mode != .suppressed else { return }

        // 60-second hinged memory drop-flags always populate (including static / Reduce Motion / Low Power / IC).
        for target in requests.traces.keys {
            let place = HistoryRequestTarget.place(for: target, hasB1: hasB1)
            traces[place] = 0
        }

        guard animated else { return }

        var waits: Set<HistoryRequestTarget> = []
        var strokes: [Double] = []

        for request in requests.active {
            if let resolved = AppModel.target(client: request.call.agent) {
                activeAgentTargets.insert(resolved)
            }
            if !strokes.contains(where: { abs($0 - request.start) < 0.01 }) {
                strokes.append(request.start)
            }

            var places: [HistoryRequestTarget] = []
            for target in request.targets {
                let place = HistoryRequestTarget.place(for: target, hasB1: hasB1)
                if !places.contains(place) { places.append(place) }
            }

            let full = mode == .bareBoard
            func makeAim(_ place: HistoryRequestTarget) -> HistoryRequestAim {
                HistoryRequestAim(place: place, start: request.start, answer: request.answer,
                                  held: request.held, fullSequence: full)
            }

            for place in places where traces[place] == 0 {
                traces[place] = makeAim(place).tripped
            }

            if mode == .bareBoard {
                let b2Places = places.filter(\.isB2Tile)
                if b2Places.count > Self.tileLimit {
                    places.removeAll(where: \.isB2Tile)
                    places.insert(.sweep, at: 0)
                }
            }

            if request.held { waits.formUnion(places) }
            for place in places { Self.join(makeAim(place), to: &aims) }
        }

        // Across overlapping calls on bare board, > 3 passing B2 tile targets collapse into one twin-rack bridge sweep
        // while wait_for tiles and outer pods keep their own clamps.
        if mode == .bareBoard {
            let passingTiles = aims.filter { $0.place.isB2Tile && !waits.contains($0.place) }
            if passingTiles.count > Self.tileLimit {
                var sweep: [HistoryRequestAim] = []
                for var aim in passingTiles {
                    aims.removeAll { $0.place == aim.place }
                    aim.place = .sweep
                    Self.join(aim, to: &sweep)
                }
                aims = sweep + aims
            }
        }

        for aim in aims where traces[aim.place] != nil {
            traces[aim.place] = aim.tripped
        }
        crownStrokes = strokes.sorted()
    }

    private static func join(_ older: HistoryRequestAim, to list: inout [HistoryRequestAim]) {
        guard let same = list.firstIndex(where: { $0.place == older.place }) else {
            list.append(older)
            return
        }
        guard list[same].start < older.answer ?? .infinity else { return }
        if older.start < list[same].start {
            list[same].start = older.start
            list[same].fullSequence = list[same].fullSequence || older.fullSequence
        }
        list[same].held = list[same].held || older.held
        list[same].answer = list[same].answer.flatMap { last in older.answer.map { max(last, $0) } }
    }

    /// Deterministic signature for `PanelHost` so GPU transitions replay only on actual state changes (0 redundant wakes).
    var transitionSignature: String {
        guard !aims.isEmpty else { return "" }
        return aims.map { aim in
            "\(aim.place)|\(aim.start)|\(aim.answer ?? -1)|\(aim.held ? 1 : 0)|\(aim.fullSequence ? 1 : 0)"
        }.joined(separator: ";") + "#\(mode)"
    }

    func aim(for place: HistoryRequestTarget) -> HistoryRequestAim? {
        aims.first { $0.place == place }
    }

    /// Combined stroke window for a shared mechanical channel driven by one or more targets.
    func channelWindow(for targets: [HistoryRequestTarget]) -> HistoryRequestAim? {
        let matched = aims.filter { targets.contains($0.place) }
        guard !matched.isEmpty else { return nil }
        let start = matched.map(\.start).min() ?? 0
        let held = matched.contains(where: \.held)
        let answer: Double? = matched.contains(where: { $0.answer == nil }) ? nil : matched.compactMap(\.answer).max()
        let full = matched.contains(where: \.fullSequence)
        return HistoryRequestAim(place: targets[0], start: start, answer: answer, held: held, fullSequence: full)
    }
}

extension SwiftalPanelState {
    var historyRequestMode: HistoryRequestMode {
        guard isHistoryScreen else { return .suppressed }
        if assembly != nil { return .suppressed }
        if demUpdate != nil && historyPlinth == nil && historyBay == nil { return .updateBay }
        if let bay = historyBay { return .splitCaliber(bay.zone) }
        if let plinth = historyPlinth {
            return plinth.screen == .agents ? .agentBay : .plinth(plinth.screen)
        }
        return .bareBoard
    }

    /// Resolved DEM mechanical repeater inspection marks for the current panel state.
    /// Deliberately independent of `ICE Shield` (`DEUS_EX_AGENT_REQUEST.md` §5).
    var demRequestMarks: HistoryRequestMarks {
        let board = HistoryBoard(data.screen.sample)
        let animated = !CollaborationPresentation.usesStatic(theme.options)
        return HistoryRequestMarks(requests, mode: historyRequestMode,
                                   hasB1: board.instruments != nil, animated: animated)
    }
}

// MARK: - Non-Intersecting Board Linkage Geometry

/// Exact board-local (`258 × 248 pt`) mechanical channel geometry derived from `HistoryBoard`.
/// Every pushrod, shaft, and toothed rack runs strictly inside unobstructed inter-tile gutters (`0` solid tile crossings).
struct HistoryRequestGeometry: Sendable {
    let board: HistoryBoard
    let tiles: [MetricID: Rect2D]

    /// Vertical steel distribution camshaft inside the right bezel edge (`254.5 pt`, clear of `SSD` maxX `~239.7`).
    let camShaftX: Float
    let camShaftTopY: Float
    let camShaftBottomY: Float
    let agentStemY: Float

    /// Completely unobstructed horizontal bus gutter between upper 4 tiles (`MEM`/`CPU`/`GPU`/`SSD`) and lower `NET`/`PWR`.
    let midLowY: Float
    /// Vertical gutter between `CPU`/`GPU` and `SSD` (`midLowY` up to `CPU` top).
    let gapSCX: Float
    /// Vertical gutter between `MEM` and `CPU`/`GPU` (`midLowY` up to `MEM` top).
    let gapMCX: Float
    /// Horizontal midpoint between `CPU` and `GPU` (used for saddle guide placement on `gapSC`/`gapMC`).
    let midCGY: Float

    /// Permanent upper & lower toothed brass racks spanning `B2` for the `4+` pinion-driven traversing bridge.
    let rackTopY: Float
    let rackBotY: Float
    let rackLeftX: Float
    let rackRightX: Float
    let pinionRadius: Float

    static let rodStroke: Float = 3.2
    static let ssdRodStroke: Float = 2.4
    static let crownStroke: Float = 2.4
    static let bellcrankAngle: Float = 0.28 // ~16 deg
    static let feelerOpenAngle: Float = 0.32 // ~18.3 deg
    static let camAngle: Float = .pi / 4 // 45 deg

    init(_ board: HistoryBoard) {
        self.board = board
        var rects: [MetricID: Rect2D] = [:]
        for (id, cg) in board.packages { rects[id] = Rect2D(cg) }
        self.tiles = rects

        let cpu = rects[.cpu] ?? Rect2D(x: 80, y: 100, width: 96, height: 42)
        let gpu = rects[.gpu] ?? Rect2D(x: 80, y: 148, width: 96, height: 32)
        let mem = rects[.memory] ?? Rect2D(x: 19, y: 100, width: 49, height: 80)
        let ssd = rects[.disk] ?? Rect2D(x: 189, y: 100, width: 49, height: 80)
        let net = rects[.network] ?? Rect2D(x: 24, y: 188, width: 99, height: 39)
        let pwr = rects[.battery] ?? Rect2D(x: 135, y: 188, width: 99, height: 39)

        camShaftX = HistoryBoard.size.width - 3.5 // 254.5
        camShaftTopY = 54
        camShaftBottomY = 238
        agentStemY = 169 // aligns with `agentPod.midY` (`boardTop + 132 + 37 = 185` -> board-local `169`)

        let upperBottom = max(gpu.maxY, max(mem.maxY, ssd.maxY))
        let lowerTop = min(net.y, pwr.y)
        midLowY = (upperBottom + lowerTop) * 0.5
        gapSCX = (cpu.maxX + ssd.x) * 0.5
        gapMCX = (mem.maxX + cpu.x) * 0.5
        midCGY = (cpu.maxY + gpu.y) * 0.5

        rackTopY = min(cpu.y, min(mem.y, ssd.y)) - 4.2
        rackBotY = max(net.maxY, pwr.maxY) + 4.2
        rackLeftX = mem.x - 1.0
        rackRightX = ssd.maxX + 3.0
        pinionRadius = 3.8
    }

    var bridgeTravel: Float { max(1, (rackRightX - 2) - (rackLeftX + 2)) }
    var bridgePinionTurnsRadians: Float { -bridgeTravel / pinionRadius }

    /// Every rigid pushrod, camshaft, and rack segment in board-local coordinates for geometric non-intersection tests.
    var mechanicalSegments: [(name: String, a: Point2D, b: Point2D)] {
        guard let cpu = tiles[.cpu], let mem = tiles[.memory], let ssd = tiles[.disk] else { return [] }
        return [
            ("midLow.bus", Point2D(x: 9.0, y: midLowY), Point2D(x: camShaftX - 2.0, y: midLowY)),
            ("gapSC.rod", Point2D(x: gapSCX, y: cpu.y + 10.0), Point2D(x: gapSCX, y: midLowY)),
            ("gapMC.rod", Point2D(x: gapMCX, y: mem.y + 12.0), Point2D(x: gapMCX, y: midLowY)),
            ("ssd.direct", Point2D(x: ssd.maxX + 1.4, y: agentStemY), Point2D(x: camShaftX - 1.4, y: agentStemY)),
            ("camshaft", Point2D(x: camShaftX, y: camShaftTopY), Point2D(x: camShaftX, y: camShaftBottomY)),
            ("rack.top", Point2D(x: rackLeftX, y: rackTopY), Point2D(x: rackRightX, y: rackTopY)),
            ("rack.bot", Point2D(x: rackLeftX, y: rackBotY), Point2D(x: rackRightX, y: rackBotY)),
        ]
    }

    func targetRect(_ place: HistoryRequestTarget) -> Rect2D? {
        switch place {
        case .tile(let id): return tiles[id]
        case .sweep:
            return Rect2D(x: rackLeftX, y: rackTopY + 3, width: rackRightX - rackLeftX, height: rackBotY - rackTopY - 6)
        case .b1:
            if let inst = board.instruments { return Rect2D(inst) }
            return clockRect
        case .clock: return clockRect
        case .bridge:
            guard let net = tiles[.network], let pwr = tiles[.battery] else { return nil }
            return Rect2D(x: net.maxX - 4, y: net.y + 4, width: max(12, pwr.x - net.maxX + 8), height: net.height - 8)
        case .procPod, .alertPod, .agentPod:
            return nil
        }
    }

    private var clockRect: Rect2D {
        let c = board.clock.center, r = board.clock.radius + 1.5
        return Rect2D(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }
}

// MARK: - Real Mechanical Horological Drawing (Zero Glow, Single Upper-Left Lamp)

enum HistoryRequestDrawing {
    static let blued = HistoryMovement.blued
    static let steel = HistoryMovement.steel

    /// Helical coil spring drawn between `a` and `b` with back/front wire turns and specular highlights (`glow = 0`).
    static func coilSpring(_ out: inout PrimitiveEmitter, from a: Point2D, to b: Point2D,
                           radius: Float = 1.45, coils: Int = 4, color: ColorRGBA = steel, width: Float = 0.72) {
        let dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy)
        guard len >= 0.8, coils >= 1 else { return }
        let ux = dx / len, uy = dy / len, nx = -uy, ny = ux
        let step = len / Float(coils)
        let backColor = F.mix(color, F.rivetShadow, 0.55)
        let specColor = F.mix(color, F.ivory, 0.6)
        for i in 0..<coils {
            let fi = Float(i)
            let p1 = Point2D(x: a.x + ux * (fi + 0.5) * step + nx * radius, y: a.y + uy * (fi + 0.5) * step + ny * radius)
            let p2 = Point2D(x: a.x + ux * (fi + 1.0) * step - nx * radius, y: a.y + uy * (fi + 1.0) * step - ny * radius)
            out.line(from: p1, to: p2, color: backColor, width: width, glow: 0)
        }
        for i in 0..<coils {
            let fi = Float(i)
            let p1 = Point2D(x: a.x + ux * fi * step - nx * radius, y: a.y + uy * fi * step - ny * radius)
            let p2 = Point2D(x: a.x + ux * (fi + 0.5) * step + nx * radius, y: a.y + uy * (fi + 0.5) * step + ny * radius)
            out.line(from: p1, to: p2, color: F.rivetShadow, width: width + 0.5, glow: 0)
            out.line(from: p1, to: p2, color: color, width: width, glow: 0)
            let mid = Point2D(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5)
            out.line(from: p1, to: mid, color: specColor, width: width * 0.36, glow: 0)
        }
    }

    /// Riveted cast-iron saddle guide bracket holding a pushrod in its inter-tile channel.
    static func saddleGuide(_ out: inout PrimitiveEmitter, at p: Point2D, horizontal: Bool, contrast: Bool) {
        let w: Float = horizontal ? 4.4 : 5.0
        let h: Float = horizontal ? 5.0 : 4.4
        let box = Rect2D(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
        out.roundedRect(box, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.8,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.55)
        if !contrast {
            let off: Float = 1.65
            if horizontal {
                F.rivet(&out, at: Point2D(x: p.x, y: p.y - off), radius: 0.58, cap: F.brass)
                F.rivet(&out, at: Point2D(x: p.x, y: p.y + off), radius: 0.58, cap: F.brass)
            } else {
                F.rivet(&out, at: Point2D(x: p.x - off, y: p.y), radius: 0.58, cap: F.brass)
                F.rivet(&out, at: Point2D(x: p.x + off, y: p.y), radius: 0.58, cap: F.brass)
            }
        }
    }

    /// Machined cylindrical metal pushrod with dark edge and specular upper-left highlight.
    static func pushrod(_ out: inout PrimitiveEmitter, from a: Point2D, to b: Point2D,
                        width: Float = 1.45, color: ColorRGBA) {
        let dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy)
        guard len >= 0.4 else { return }
        let nx = -dy / len, ny = dx / len
        out.line(from: a, to: b, color: F.rivetShadow, width: width + 0.85, glow: 0)
        out.line(from: a, to: b, color: F.mix(color, F.rivetShadow, 0.32), width: width, glow: 0)
        out.line(from: a, to: b, color: color, width: width * 0.65, glow: 0)
        out.line(from: Point2D(x: a.x + nx * width * 0.18, y: a.y + ny * width * 0.18),
                 to: Point2D(x: b.x + nx * width * 0.18, y: b.y + ny * width * 0.18),
                 color: F.mix(color, F.ivory, 0.62), width: width * 0.22, glow: 0)
    }

    /// L-shaped brass bellcrank pivoted on a blued-steel screw at `pivot`.
    static func bellcrank(_ out: inout PrimitiveEmitter, pivot: Point2D, arm1Angle: Float, arm2Angle: Float,
                          length: Float = 4.6, color: ColorRGBA, contrast: Bool) {
        let p1 = Point2D.polar(pivot, length, arm1Angle)
        let p2 = Point2D.polar(pivot, length, arm2Angle)
        let pts = [p1, pivot, p2]
        out.polyline(pts, color: F.rivetShadow, width: 2.8, glow: 0)
        out.polyline(pts, color: contrast ? F.ivory : color, width: 1.8, glow: 0)
        if !contrast {
            out.polyline(pts, color: F.ivory.opacity(0.42), width: 0.5, glow: 0)
        }
        F.screw(&out, at: pivot, slot: arm1Angle + 0.65)
        out.circle(.disk(p1, 0.95), fill: contrast ? F.ivory : blued)
        out.circle(.disk(p2, 0.95), fill: contrast ? F.ivory : blued)
    }

    /// Mechanical verdigris enamel return shutter recess (underneath a sliding brass cover plate, `opacity == 1`).
    static func returnShutterWell(_ out: inout PrimitiveEmitter, center: Point2D, horizontal: Bool) {
        let w: Float = horizontal ? 7.2 : 3.2
        let h: Float = horizontal ? 3.2 : 7.2
        let box = Rect2D(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        out.roundedRect(box, fill: F.rivetShadow, cornerRadius: 0.75, border: F.brassDark, borderWidth: 0.65)
        out.roundedRect(box.expanded(-0.75), fill: F.verdigrisBright, cornerRadius: 0.35)
    }

    /// Solid sliding brass cover lid that conceals the verdigris return shutter at rest and physically slides open on `answer`.
    static func returnShutterCover(_ out: inout PrimitiveEmitter, center: Point2D, horizontal: Bool) {
        let w: Float = horizontal ? 6.0 : 2.2
        let h: Float = horizontal ? 2.2 : 6.0
        let box = Rect2D(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        out.roundedRect(box, fill: F.brass, cornerRadius: 0.4, border: F.rivetShadow, borderWidth: 0.4)
        out.circle(.disk(center, 0.55), fill: F.brassBright)
    }

    /// Permanent non-moving mechanical infrastructure drawn on the board's channel layer (`z = -1.2 pt`).
    /// Omits moving parts currently replaced by active GPU `Surface3D` layers.
    static func drawStaticChannels(_ out: inout PrimitiveEmitter, geo: HistoryRequestGeometry,
                                   activeBus: Bool, activeSC: Bool, activeMC: Bool, activeSSD: Bool,
                                   activeCam: Bool, contrast: Bool) {
        // 1) Right-bezel vertical steel distribution camshaft + 3 ruby-jeweled pillow blocks + 3 o'clock bevel gearbox.
        pushrod(&out, from: Point2D(x: geo.camShaftX, y: geo.camShaftTopY),
                to: Point2D(x: geo.camShaftX, y: geo.camShaftBottomY),
                width: 1.6, color: contrast ? F.ivory : steel)
        for py in [geo.camShaftTopY + 12, geo.agentStemY - 22, geo.camShaftBottomY - 14] {
            let block = Rect2D(x: geo.camShaftX - 3.2, y: py - 2.4, width: 6.4, height: 4.8)
            out.roundedRect(block, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.9,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.55)
            if !contrast { F.jewel(&out, at: Point2D(x: geo.camShaftX, y: py), radius: 1.05) }
        }
        // 90° bevel gearbox housing at 3 o'clock.
        let gb = Rect2D(x: geo.camShaftX - 4.8, y: geo.agentStemY - 5.2, width: 9.6, height: 10.4)
        out.chamferRect(gb, cut: 1.6, fill: contrast ? F.rivetShadow : F.castIron,
                        border: contrast ? F.ivory : (activeCam ? F.brassBright : F.brass), borderWidth: 0.75)
        if !activeCam {
            for dy: Float in [-2.6, 0, 2.6] {
                out.line(from: Point2D(x: geo.camShaftX - 3.2, y: geo.agentStemY + dy),
                         to: Point2D(x: geo.camShaftX + 1.0, y: geo.agentStemY + dy),
                         color: contrast ? F.ivory : F.brass, width: 0.75, glow: 0)
            }
            if !contrast { F.jewel(&out, at: Point2D(x: geo.camShaftX - 1.0, y: geo.agentStemY), radius: 1.2) }
        }

        // 2) Main horizontal bus channel (`midLowY`) stop-block, saddle guides, and resting rod/spring.
        let busStop = Rect2D(x: 2.5, y: geo.midLowY - 2.4, width: 2.0, height: 4.8)
        out.roundedRect(busStop, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.4,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.5)
        if !activeBus {
            pushrod(&out, from: Point2D(x: geo.camShaftX - 2.0, y: geo.midLowY),
                    to: Point2D(x: 9.2, y: geo.midLowY), width: 1.35, color: contrast ? F.ivory.opacity(0.6) : F.brassDark)
            coilSpring(&out, from: Point2D(x: 4.5, y: geo.midLowY), to: Point2D(x: 9.2, y: geo.midLowY),
                       radius: 1.35, coils: 4, color: contrast ? F.ivory : F.brassDark, width: 0.6)
            if !contrast {
                let mid = Point2D(x: HistoryBoard.size.width * 0.5 + 14.0, y: geo.midLowY)
                returnShutterWell(&out, center: mid, horizontal: true)
                returnShutterCover(&out, center: mid, horizontal: true)
            }
        }
        if let ssd = geo.tiles[.disk], let mem = geo.tiles[.memory] {
            saddleGuide(&out, at: Point2D(x: ssd.x + 14, y: geo.midLowY), horizontal: true, contrast: contrast)
            saddleGuide(&out, at: Point2D(x: HistoryBoard.size.width * 0.5, y: geo.midLowY), horizontal: true, contrast: contrast)
            saddleGuide(&out, at: Point2D(x: mem.x + 14, y: geo.midLowY), horizontal: true, contrast: contrast)
        }

        // 3) Right vertical gutter (`gapSCX`) -> CPU & GPU.
        if let cpu = geo.tiles[.cpu] {
            let scStop = Rect2D(x: geo.gapSCX - 2.2, y: cpu.y + 4.0, width: 4.4, height: 2.0)
            out.roundedRect(scStop, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.4,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.5)
            if !activeSC {
                pushrod(&out, from: Point2D(x: geo.gapSCX, y: geo.midLowY),
                        to: Point2D(x: geo.gapSCX, y: cpu.y + 11.0), width: 1.25, color: contrast ? F.ivory.opacity(0.6) : F.brassDark)
                coilSpring(&out, from: Point2D(x: geo.gapSCX, y: cpu.y + 6.0),
                           to: Point2D(x: geo.gapSCX, y: cpu.y + 11.0), radius: 1.2, coils: 4,
                           color: contrast ? F.ivory : F.brassDark, width: 0.55)
                bellcrank(&out, pivot: Point2D(x: geo.gapSCX, y: geo.midLowY), arm1Angle: 0, arm2Angle: -.pi / 2,
                          length: 4.4, color: F.brassDark, contrast: contrast)
            }
            saddleGuide(&out, at: Point2D(x: geo.gapSCX, y: geo.midCGY), horizontal: false, contrast: contrast)
        }

        // 4) Left vertical gutter (`gapMCX`) -> MEM.
        if let mem = geo.tiles[.memory] {
            let mcStop = Rect2D(x: geo.gapMCX - 2.2, y: mem.y + 6.0, width: 4.4, height: 2.0)
            out.roundedRect(mcStop, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.4,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.5)
            if !activeMC {
                pushrod(&out, from: Point2D(x: geo.gapMCX, y: geo.midLowY),
                        to: Point2D(x: geo.gapMCX, y: mem.y + 13.0), width: 1.25, color: contrast ? F.ivory.opacity(0.6) : F.brassDark)
                coilSpring(&out, from: Point2D(x: geo.gapMCX, y: mem.y + 8.0),
                           to: Point2D(x: geo.gapMCX, y: mem.y + 13.0), radius: 1.2, coils: 4,
                           color: contrast ? F.ivory : F.brassDark, width: 0.55)
                bellcrank(&out, pivot: Point2D(x: geo.gapMCX, y: geo.midLowY), arm1Angle: 0, arm2Angle: -.pi / 2,
                          length: 4.4, color: F.brassDark, contrast: contrast)
            }
            saddleGuide(&out, at: Point2D(x: geo.gapMCX, y: geo.midCGY), horizontal: false, contrast: contrast)
        }

        // 5) Direct 3 o'clock short pushrod -> SSD.
        if let ssd = geo.tiles[.disk], !activeSSD {
            let ssdEdgeX = ssd.maxX + 1.4
            pushrod(&out, from: Point2D(x: geo.camShaftX - 1.4, y: geo.agentStemY),
                    to: Point2D(x: ssdEdgeX + 2.4, y: geo.agentStemY), width: 1.3,
                    color: contrast ? F.ivory.opacity(0.6) : F.brassDark)
            coilSpring(&out, from: Point2D(x: ssdEdgeX, y: geo.agentStemY),
                       to: Point2D(x: ssdEdgeX + 2.6, y: geo.agentStemY), radius: 1.15, coils: 3,
                       color: contrast ? F.ivory : F.brassDark, width: 0.55)
        }
    }

    /// Permanent upper & lower machined toothed brass racks + parked traversing bridge at 3 o'clock (`z = +6.8 pt`).
    static func drawStaticRacks(_ out: inout PrimitiveEmitter, geo: HistoryRequestGeometry,
                                bridgeActive: Bool, contrast: Bool) {
        let rackW = geo.rackRightX - geo.rackLeftX
        let pitch: Float = 3.2
        for (ry, dir): (Float, Float) in [(geo.rackTopY, 1), (geo.rackBotY, -1)] {
            let bar = Rect2D(x: geo.rackLeftX, y: ry - 1.0, width: rackW, height: 2.0)
            out.roundedRect(bar, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.45,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.5)
            var tx = geo.rackLeftX + 2.0
            while tx < geo.rackRightX - 2.0 {
                out.line(from: Point2D(x: tx, y: ry + dir * 0.5),
                         to: Point2D(x: tx, y: ry + dir * 1.9),
                         color: contrast ? F.ivory : F.brass, width: 1.05, glow: 0)
                tx += pitch
            }
            if !contrast {
                F.screw(&out, at: Point2D(x: geo.rackLeftX + 2.0, y: ry), slot: 0.3)
                F.screw(&out, at: Point2D(x: geo.rackRightX - 2.0, y: ry), slot: 0.9)
            }
        }
        guard !bridgeActive else { return }
        let parkX = geo.rackRightX - 2.0
        let spar = Rect2D(x: parkX - 1.1, y: geo.rackTopY + 3.0, width: 2.2, height: geo.rackBotY - geo.rackTopY - 6.0)
        out.roundedRect(spar, fill: contrast ? F.sootCharcoal : F.brassDark, cornerRadius: 0.6,
                        border: F.rivetShadow, borderWidth: 0.45)
        drawPinion(&out, center: Point2D(x: parkX, y: geo.rackTopY + 4.3), radius: geo.pinionRadius, contrast: contrast)
        drawPinion(&out, center: Point2D(x: parkX, y: geo.rackBotY - 4.3), radius: geo.pinionRadius, contrast: contrast)
    }

    /// 8-tooth blued-steel pinion meshing directly with the upper/lower toothed brass racks.
    static func drawPinion(_ out: inout PrimitiveEmitter, center: Point2D, radius: Float, contrast: Bool) {
        let teeth = 8
        let col = contrast ? F.ivory : blued
        out.circle(.disk(center, radius - 0.8), fill: F.rivetShadow)
        for i in 0..<teeth {
            let a = Float(i) * 2 * .pi / Float(teeth)
            out.line(from: .polar(center, radius - 1.3, a), to: .polar(center, radius, a),
                     color: col, width: 1.15, glow: 0)
        }
        out.circle(.disk(center, radius - 1.1), fill: col, gradient: contrast ? nil : F.lit(col, 0.35, 0.45))
        if !contrast { F.jewel(&out, at: center, radius: 1.0) }
    }

    /// Skeletonized baroque brass traversing inspection bridge (drawn at its parked 3 o'clock coordinate;
    /// translated across `B2` on GPU by `SpatialTransition`).
    static func drawTraversingBridgeBody(_ out: inout PrimitiveEmitter, geo: HistoryRequestGeometry, contrast: Bool) {
        let x = geo.rackRightX - 2.0
        let y0 = geo.rackTopY + 4.0, y1 = geo.rackBotY - 4.0
        let col = contrast ? F.ivory : F.brassBright
        out.line(from: Point2D(x: x, y: y0), to: Point2D(x: x, y: y1), color: F.rivetShadow, width: 4.4, glow: 0)
        out.line(from: Point2D(x: x - 1.3, y: y0), to: Point2D(x: x - 1.3, y: y1), color: col, width: 1.3, glow: 0)
        out.line(from: Point2D(x: x + 1.3, y: y0), to: Point2D(x: x + 1.3, y: y1), color: col, width: 1.3, glow: 0)
        var y = y0 + 6.0
        while y < y1 - 6.0 {
            out.line(from: Point2D(x: x - 1.3, y: y), to: Point2D(x: x + 1.3, y: y + 4.5),
                     color: F.brassDark, width: 0.75, glow: 0)
            y += 9.0
        }
        let midY = (y0 + y1) * 0.5
        returnShutterWell(&out, center: Point2D(x: x, y: midY), horizontal: false)
    }

    /// Permanent machined mini vernier guide rail on a tile's top bezel edge (strictly outside nameplate & registers).
    static func drawVernierGuideRail(_ out: inout PrimitiveEmitter, box: Rect2D, contrast: Bool) {
        let x0 = box.x + 6.0, x1 = box.maxX - 11.0, y = box.y - 0.6
        guard x1 > x0 + 6 else { return }
        out.line(from: Point2D(x: x0, y: y), to: Point2D(x: x1, y: y),
                 color: contrast ? F.ivory.opacity(0.6) : F.brassDark, width: 0.95, glow: 0)
        if !contrast {
            F.rivet(&out, at: Point2D(x: x0, y: y), radius: 0.65, cap: F.brass)
            F.rivet(&out, at: Point2D(x: x1, y: y), radius: 0.65, cap: F.brass)
        }
    }

    /// Permanent blued-steel & brass vernier carriage parked at the left stop of the bezel guide rail (`opacity == 1`).
    static func drawVernierCarriage(_ out: inout PrimitiveEmitter, box: Rect2D, active: Bool, contrast: Bool) {
        let vx = box.x + 7.5, vy = box.y - 0.6
        let bodyCol = contrast ? F.ivory : (active ? blued : F.mix(blued, F.castIron, 0.45))
        let rimCol = contrast ? F.rivetShadow : (active ? F.brassBright : F.brassDark)
        out.roundedRect(Rect2D(x: vx - 2.2, y: vy - 1.5, width: 4.4, height: 3.0),
                        fill: bodyCol, cornerRadius: 0.65, border: rimCol, borderWidth: 0.6)
        out.line(from: Point2D(x: vx, y: vy + 1.3), to: Point2D(x: vx, y: vy + 2.8),
                 color: active ? F.brassBright : F.brass, width: 0.95, glow: 0)
    }

    /// Permanent folded corner feeler pawls seated flush on each tile's corner hinge screws (`opacity == 1`, zero pop-in).
    static func drawRestingFeelerJaws(_ out: inout PrimitiveEmitter, box: Rect2D, contrast: Bool) {
        for jaw in feelerPivots(for: box, prefix: "rest") {
            let openA = jaw.baseAngle + jaw.sign * HistoryRequestGeometry.feelerOpenAngle
            drawFeelerJaw(&out, pivot: jaw.pivot, baseAngle: openA, sign: jaw.sign, armLength: jaw.armLength,
                          color: contrast ? F.ivory.opacity(0.65) : F.brassDark,
                          tipColor: contrast ? F.ivory : F.mix(blued, F.castIron, 0.4))
        }
    }

    /// Bi-stable hinged 60-second memory drop-flag mounted on a tile/pod top-right bezel lug.
    static func drawDropFlag(_ out: inout PrimitiveEmitter, box: Rect2D, raised: Bool, contrast: Bool) {
        let hx = box.maxX - 2.2, hy = box.y - 0.8
        if !contrast { F.screw(&out, at: Point2D(x: hx, y: hy), slot: 0.4) }
        if raised {
            let vane = Rect2D(x: hx - 6.6, y: hy - 3.4, width: 6.6, height: 2.8)
            out.roundedRect(vane.expanded(0.45), fill: F.rivetShadow, cornerRadius: 0.7)
            out.roundedRect(vane, fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.6,
                            border: F.rivetShadow, borderWidth: 0.45)
            out.roundedRect(Rect2D(x: vane.x + 0.5, y: vane.y + 0.5, width: 2.1, height: vane.height - 1.0),
                            fill: contrast ? F.verdigrisBright : blued, cornerRadius: 0.25)
        } else {
            out.roundedRect(Rect2D(x: hx - 5.0, y: hy - 0.8, width: 4.4, height: 1.5),
                            fill: contrast ? F.sootCharcoal : F.brassDark, cornerRadius: 0.4)
        }
    }

    /// One hinged brass feeler caliper jaw anchored at `pivot` (`baseAngle` is clamped flush onto the bezel).
    static func drawFeelerJaw(_ out: inout PrimitiveEmitter, pivot: Point2D, baseAngle: Float, sign: Float,
                              armLength: Float, color: ColorRGBA, tipColor: ColorRGBA) {
        let tip = Point2D.polar(pivot, armLength, baseAngle)
        let elbow = Point2D.polar(pivot, armLength * 0.58, baseAngle - sign * 0.22)
        let pts = [pivot, elbow, tip]
        out.polyline(pts, color: F.rivetShadow, width: 2.7, glow: 0)
        out.polyline(pts, color: color, width: 1.7, glow: 0)
        out.line(from: pivot, to: elbow, color: F.ivory.opacity(0.5), width: 0.45, glow: 0)
        out.circle(.disk(tip, 1.1), fill: tipColor)
        F.screw(&out, at: pivot, slot: baseAngle)
    }

    struct JawPivot: Sendable {
        let id: String
        let pivot: Point2D
        let baseAngle: Float
        let sign: Float
        let armLength: Float
    }

    static func feelerPivots(for box: Rect2D, prefix: String) -> [JawPivot] {
        let arm = min(10.5, min(box.width, box.height) * 0.28)
        return [
            JawPivot(id: prefix + ".tr", pivot: Point2D(x: box.maxX + 1.2, y: box.y + 4.5), baseAngle: -.pi * 0.78, sign: -1, armLength: arm),
            JawPivot(id: prefix + ".br", pivot: Point2D(x: box.maxX + 1.2, y: box.maxY - 4.5), baseAngle: .pi * 0.78, sign: 1, armLength: arm),
            JawPivot(id: prefix + ".tl", pivot: Point2D(x: box.x - 1.2, y: box.y + 4.5), baseAngle: -.pi * 0.22, sign: 1, armLength: arm),
            JawPivot(id: prefix + ".bl", pivot: Point2D(x: box.x - 1.2, y: box.maxY - 4.5), baseAngle: .pi * 0.22, sign: -1, armLength: arm),
        ]
    }
}

// MARK: - GPU Layer IDs & Nested Forward/Return Transitions

/// Builds 1:1 GPU `SpatialTransition` pairs (`fwd` + `ret`) for every active DEM repeater layer (`history.req.*`).
/// Zero layout passes and zero main-thread timers between request start, answer, and end.
enum HistoryRequestDrive {
    static let prefix = "history.req."

    static func fwd(_ name: String) -> String { prefix + name + ".fwd" }
    static func ret(_ name: String) -> String { prefix + name + ".ret" }
    static func flip(_ name: String) -> String { prefix + name + ".flip" }

    private static func anchor(_ p: Point2D, in size: Size2D) -> SIMD3<Float> {
        SIMD3(p.x / max(1, size.width), p.y / max(1, size.height), 0)
    }

    private static func pair(name: String, z: Float = 0, anchor: SIMD3<Float> = SIMD3(0.5, 0.5, 0),
                             displaced: Transform3D, inverse: Transform3D,
                             fwdStart: Double, fwdDuration: Float,
                             retStart: Double?, retDuration: Float,
                             curve: GPUTimingCurve = .easeInOut) -> [SpatialTransition] {
        var base = Transform3D(translation: SIMD3(0, 0, z), anchor: anchor)
        base.interactive = false
        var toFwd = displaced
        toFwd.anchor = anchor
        toFwd.interactive = false
        var toRet = inverse
        toRet.translation.z = z
        toRet.anchor = anchor
        toRet.interactive = false

        var result = [
            SpatialTransition(id: fwd(name), from: Transform3D(anchor: anchor, interactive: false), to: toFwd,
                              timeline: GPUTimeline(startTime: fwdStart, duration: fwdDuration, curve: curve))
        ]
        if let retStart {
            result.append(SpatialTransition(id: ret(name), from: base, to: toRet,
                                            timeline: GPUTimeline(startTime: retStart, duration: retDuration, curve: curve)))
        } else {
            result.append(SpatialTransition(id: ret(name), from: base, to: base,
                                            timeline: GPUTimeline(startTime: fwdStart, duration: 0, curve: .linear)))
        }
        return result
    }

    /// Generates all GPU `SpatialTransition`s for the active DEM board + outer pod mechanical repeater layers.
    static func transitions(for marks: HistoryRequestMarks, board: HistoryBoard,
                            podLayout: HistoryCasePodsLayout, podStageSize: Size2D) -> [SpatialTransition] {
        guard marks.hasActiveRequests else { return [] }
        let geo = HistoryRequestGeometry(board)
        let stage = HistoryBoard.size
        var list: [SpatialTransition] = []

        // 1) 3 o'clock AGENT winding crown push (-2.4 pt) + neck coil spring compression (all active modes except suppressed).
        if let lastStroke = marks.crownStrokes.last {
            let crownIn = Float(HistoryRequestAim.crownIn)
            let crownOut = Float(HistoryRequestAim.crownOut)
            list += pair(name: "crown",
                         displaced: Transform3D(translation: SIMD3(-HistoryRequestGeometry.crownStroke, 0, 0)),
                         inverse: Transform3D(translation: SIMD3(HistoryRequestGeometry.crownStroke, 0, 0)),
                         fwdStart: lastStroke, fwdDuration: crownIn,
                         retStart: lastStroke + Double(crownIn), retDuration: crownOut)

            let bodyRight = podLayout.agentPod.x + (podLayout.agentPod.width - podLayout.agentCrownWidth + 1.5)
            let springAnchor = anchor(Point2D(x: bodyRight, y: podLayout.agentPod.midY), in: podStageSize)
            list += pair(name: "crownSpring", anchor: springAnchor,
                         displaced: Transform3D(scale: SIMD3(0.45, 1, 1)),
                         inverse: Transform3D(scale: SIMD3(1.0 / 0.45, 1, 1)),
                         fwdStart: lastStroke, fwdDuration: crownIn,
                         retStart: lastStroke + Double(crownIn), retDuration: crownOut)
        }

        // Only bare board drives the inter-tile camshaft, pushrods, bellcranks, and traversing bridge.
        if marks.mode == .bareBoard {
            // 2) 3 o'clock vertical distribution camshaft + bevel lobe rotation (holds across consecutive bursts).
            if let pres = marks.camshaftPresence {
                let camAnchor = anchor(Point2D(x: geo.camShaftX, y: geo.agentStemY), in: stage)
                let retAt: Double? = pres.until.isFinite ? pres.until : nil
                list += pair(name: "cam", z: -1.1, anchor: camAnchor,
                             displaced: Transform3D(rotationEuler: SIMD3(0, 0, HistoryRequestGeometry.camAngle)),
                             inverse: Transform3D(rotationEuler: SIMD3(0, 0, -HistoryRequestGeometry.camAngle)),
                             fwdStart: pres.since, fwdDuration: Float(HistoryRequestAim.camDuration),
                             retStart: retAt, retDuration: 0.24)
            }

            // 3) Shared horizontal bus pushrod (`midLowY`) + left stop-block coil spring + verdigris shutter.
            if let bus = marks.channelWindow(for: [.tile(.cpu), .tile(.gpu), .tile(.memory), .tile(.network), .tile(.battery), .procPod, .bridge]) {
                let dFwd = Float(bus.rodEnd - bus.rodStart), dRet = Float(HistoryRequestAim.returnDuration)
                list += pair(name: "bus", z: -1.2,
                             displaced: Transform3D(translation: SIMD3(-HistoryRequestGeometry.rodStroke, 0, 0)),
                             inverse: Transform3D(translation: SIMD3(HistoryRequestGeometry.rodStroke, 0, 0)),
                             fwdStart: bus.rodStart, fwdDuration: dFwd, retStart: bus.answer, retDuration: dRet)
                let sprAnchor = anchor(Point2D(x: 4.5, y: geo.midLowY), in: stage)
                list += pair(name: "busSpring", z: -1.2, anchor: sprAnchor,
                             displaced: Transform3D(scale: SIMD3(0.45, 1, 1)),
                             inverse: Transform3D(scale: SIMD3(1.0 / 0.45, 1, 1)),
                             fwdStart: bus.rodStart, fwdDuration: dFwd, retStart: bus.answer, retDuration: dRet)
                // Sliding brass cover lid physically translates (+4.4 pt) to expose the recessed verdigris enamel return bar.
                if let ans = bus.answer {
                    list += pair(name: "busShutter", z: -1.12,
                                 displaced: Transform3D(translation: SIMD3(4.4, 0, 0)),
                                 inverse: Transform3D(translation: SIMD3(-4.4, 0, 0)),
                                 fwdStart: ans, fwdDuration: Float(HistoryRequestAim.shutterDuration),
                                 retStart: ans + HistoryRequestAim.returnDuration, retDuration: Float(HistoryRequestAim.shutterDuration))
                }
            }

            // 4) Right vertical gutter (`gapSCX`) pushrod + coil spring + pivoted L-bellcrank -> CPU & GPU.
            if let sc = marks.channelWindow(for: [.tile(.cpu), .tile(.gpu)]), let cpu = geo.tiles[.cpu] {
                let dFwd = Float(sc.rodEnd - sc.rodStart), dRet = Float(HistoryRequestAim.returnDuration)
                list += pair(name: "gapSC", z: -1.2,
                             displaced: Transform3D(translation: SIMD3(0, -HistoryRequestGeometry.rodStroke, 0)),
                             inverse: Transform3D(translation: SIMD3(0, HistoryRequestGeometry.rodStroke, 0)),
                             fwdStart: sc.rodStart, fwdDuration: dFwd, retStart: sc.answer, retDuration: dRet)
                let sprAnchor = anchor(Point2D(x: geo.gapSCX, y: cpu.y + 6.0), in: stage)
                list += pair(name: "gapSCSpring", z: -1.2, anchor: sprAnchor,
                             displaced: Transform3D(scale: SIMD3(1, 0.45, 1)),
                             inverse: Transform3D(scale: SIMD3(1, 1.0 / 0.45, 1)),
                             fwdStart: sc.rodStart, fwdDuration: dFwd, retStart: sc.answer, retDuration: dRet)
                let bcAnchor = anchor(Point2D(x: geo.gapSCX, y: geo.midLowY), in: stage)
                list += pair(name: "bcSC", z: -1.1, anchor: bcAnchor,
                             displaced: Transform3D(rotationEuler: SIMD3(0, 0, HistoryRequestGeometry.bellcrankAngle)),
                             inverse: Transform3D(rotationEuler: SIMD3(0, 0, -HistoryRequestGeometry.bellcrankAngle)),
                             fwdStart: sc.rodStart, fwdDuration: dFwd, retStart: sc.answer, retDuration: dRet)
            }

            // 5) Left vertical gutter (`gapMCX`) pushrod + coil spring + pivoted L-bellcrank -> MEM.
            if let mc = marks.aim(for: .tile(.memory)), let mem = geo.tiles[.memory] {
                let dFwd = Float(mc.rodEnd - mc.rodStart), dRet = Float(HistoryRequestAim.returnDuration)
                list += pair(name: "gapMC", z: -1.2,
                             displaced: Transform3D(translation: SIMD3(0, -HistoryRequestGeometry.rodStroke, 0)),
                             inverse: Transform3D(translation: SIMD3(0, HistoryRequestGeometry.rodStroke, 0)),
                             fwdStart: mc.rodStart, fwdDuration: dFwd, retStart: mc.answer, retDuration: dRet)
                let sprAnchor = anchor(Point2D(x: geo.gapMCX, y: mem.y + 8.0), in: stage)
                list += pair(name: "gapMCSpring", z: -1.2, anchor: sprAnchor,
                             displaced: Transform3D(scale: SIMD3(1, 0.45, 1)),
                             inverse: Transform3D(scale: SIMD3(1, 1.0 / 0.45, 1)),
                             fwdStart: mc.rodStart, fwdDuration: dFwd, retStart: mc.answer, retDuration: dRet)
                let bcAnchor = anchor(Point2D(x: geo.gapMCX, y: geo.midLowY), in: stage)
                list += pair(name: "bcMC", z: -1.1, anchor: bcAnchor,
                             displaced: Transform3D(rotationEuler: SIMD3(0, 0, HistoryRequestGeometry.bellcrankAngle)),
                             inverse: Transform3D(rotationEuler: SIMD3(0, 0, -HistoryRequestGeometry.bellcrankAngle)),
                             fwdStart: mc.rodStart, fwdDuration: dFwd, retStart: mc.answer, retDuration: dRet)
            }

            // 6) Direct 3 o'clock short pushrod + coil spring -> SSD.
            if let ssdAim = marks.aim(for: .tile(.disk)), let ssd = geo.tiles[.disk] {
                let dFwd = Float(ssdAim.rodEnd - ssdAim.rodStart), dRet = Float(HistoryRequestAim.returnDuration)
                list += pair(name: "ssdRod", z: -1.2,
                             displaced: Transform3D(translation: SIMD3(-HistoryRequestGeometry.ssdRodStroke, 0, 0)),
                             inverse: Transform3D(translation: SIMD3(HistoryRequestGeometry.ssdRodStroke, 0, 0)),
                             fwdStart: ssdAim.rodStart, fwdDuration: dFwd, retStart: ssdAim.answer, retDuration: dRet)
                let sprAnchor = anchor(Point2D(x: ssd.maxX + 1.4, y: geo.agentStemY), in: stage)
                list += pair(name: "ssdSpring", z: -1.2, anchor: sprAnchor,
                             displaced: Transform3D(scale: SIMD3(0.45, 1, 1)),
                             inverse: Transform3D(scale: SIMD3(1.0 / 0.45, 1, 1)),
                             fwdStart: ssdAim.rodStart, fwdDuration: dFwd, retStart: ssdAim.answer, retDuration: dRet)
            }

            // 7) Whole-B2 4+ twin-rack pinion-driven traversing bridge (exact no-slip rotation theta = -dx / r).
            if let sweep = marks.aim(for: .sweep) {
                let dx = geo.bridgeTravel
                let theta = geo.bridgePinionTurnsRadians
                let fwdStart = sweep.start + HistoryRequestAim.bridgeStartOffset
                let dFwd = Float(HistoryRequestAim.bridgeDuration)
                let dRet = Float(HistoryRequestAim.bridgeReturnDuration)
                list += pair(name: "bridge", z: 6.8,
                             displaced: Transform3D(translation: SIMD3(-dx, 0, 0)),
                             inverse: Transform3D(translation: SIMD3(dx, 0, 0)),
                             fwdStart: fwdStart, fwdDuration: dFwd, retStart: sweep.answer, retDuration: dRet)
                let parkX = geo.rackRightX - 2.0
                let topAnchor = anchor(Point2D(x: parkX, y: geo.rackTopY + 4.3), in: stage)
                let botAnchor = anchor(Point2D(x: parkX, y: geo.rackBotY - 4.3), in: stage)
                list += pair(name: "pinionTop", anchor: topAnchor,
                             displaced: Transform3D(rotationEuler: SIMD3(0, 0, theta)),
                             inverse: Transform3D(rotationEuler: SIMD3(0, 0, -theta)),
                             fwdStart: fwdStart, fwdDuration: dFwd, retStart: sweep.answer, retDuration: dRet)
                list += pair(name: "pinionBot", anchor: botAnchor,
                             displaced: Transform3D(rotationEuler: SIMD3(0, 0, -theta)),
                             inverse: Transform3D(rotationEuler: SIMD3(0, 0, theta)),
                             fwdStart: fwdStart, fwdDuration: dFwd, retStart: sweep.answer, retDuration: dRet)
                if let ans = sweep.answer {
                    list += pair(name: "bridgeShutter",
                                 displaced: Transform3D(translation: SIMD3(0, 4.4, 0)),
                                 inverse: Transform3D(translation: SIMD3(0, -4.4, 0)),
                                 fwdStart: ans, fwdDuration: Float(HistoryRequestAim.shutterDuration),
                                 retStart: ans + HistoryRequestAim.bridgeReturnDuration, retDuration: Float(HistoryRequestAim.shutterDuration))
                }
            }

            // 8) Target hinged feeler calipers + rail-guided vernier slider + hinged 60s drop-flag.
            for aim in marks.aims {
                guard let box = geo.targetRect(aim.place), aim.place != .sweep else { continue }
                let key = Self.targetKey(aim.place)
                let clampZ: Float = aim.place == .b1 || aim.place == .clock ? 9.5 : 0.55
                for jaw in HistoryRequestDrawing.feelerPivots(for: box, prefix: "jaw." + key) {
                    let jAnchor = anchor(jaw.pivot, in: stage)
                    let openDelta = jaw.sign * HistoryRequestGeometry.feelerOpenAngle
                    list += pair(name: jaw.id, z: clampZ, anchor: jAnchor,
                                 displaced: Transform3D(rotationEuler: SIMD3(0, 0, -openDelta)),
                                 inverse: Transform3D(rotationEuler: SIMD3(0, 0, openDelta)),
                                 fwdStart: aim.clampStart, fwdDuration: Float(HistoryRequestAim.clampDuration),
                                 retStart: aim.answer, retDuration: Float(HistoryRequestAim.unclampDuration))
                }
                if aim.place.isB2Tile {
                    let railSpan = max(4, (box.maxX - 12.5) - (box.x + 7.5))
                    if aim.answer == nil {
                        // wait_for: continuous horological escapement beat along the bezel guide rail.
                        let rest = Transform3D(translation: SIMD3(0, 0, clampZ + 0.05), interactive: false)
                        let far = Transform3D(translation: SIMD3(railSpan, 0, clampZ + 0.05), interactive: false)
                        list.append(SpatialTransition(id: fwd("vernier." + key), from: rest, to: far,
                                                      timeline: GPUTimeline(startTime: aim.vernierStart,
                                                                            duration: Float(HistoryRequestAim.waitBeatDuration),
                                                                            curve: .easeInOut, repeats: true)))
                    } else {
                        list += pair(name: "vernier." + key, z: clampZ + 0.05,
                                     displaced: Transform3D(translation: SIMD3(railSpan, 0, 0)),
                                     inverse: Transform3D(translation: SIMD3(-railSpan, 0, 0)),
                                     fwdStart: aim.vernierStart, fwdDuration: Float(HistoryRequestAim.vernierDuration),
                                     retStart: aim.answer, retDuration: Float(HistoryRequestAim.unclampDuration))
                    }
                    // Hinged bi-stable drop-flag physically rotates 90° around its blued-steel corner pin (opacity == 1 always).
                    let flagAnchor = anchor(Point2D(x: box.maxX - 2.2, y: box.y - 0.8), in: stage)
                    let folded = Transform3D(translation: SIMD3(0, 0, clampZ + 0.08),
                                             rotationEuler: SIMD3(0, 0, -.pi / 2), anchor: flagAnchor,
                                             opacity: 1, interactive: false)
                    let upright = Transform3D(translation: SIMD3(0, 0, clampZ + 0.08),
                                              rotationEuler: .zero, anchor: flagAnchor,
                                              opacity: 1, interactive: false)
                    list.append(SpatialTransition(id: flip("flag." + key), from: folded, to: upright,
                                                  timeline: GPUTimeline(startTime: aim.tripped,
                                                                        duration: Float(HistoryRequestAim.flagFlipDuration),
                                                                        curve: .easeOut)))
                }
            }
        }

        // 9) Outer pod clamps (`PROC` / `ALERT`) in `HistoryCasePodsView` coordinates when bare board.
        if marks.mode == .bareBoard {
            for (place, rect) in [(HistoryRequestTarget.procPod, podLayout.procPod),
                                  (HistoryRequestTarget.alertPod, podLayout.alertPod)] {
                guard let aim = marks.aim(for: place) else { continue }
                let key = Self.targetKey(place)
                for jaw in HistoryRequestDrawing.feelerPivots(for: rect, prefix: "podjaw." + key) {
                    let jAnchor = anchor(jaw.pivot, in: podStageSize)
                    let openDelta = jaw.sign * HistoryRequestGeometry.feelerOpenAngle
                    list += pair(name: jaw.id, anchor: jAnchor,
                                 displaced: Transform3D(rotationEuler: SIMD3(0, 0, -openDelta)),
                                 inverse: Transform3D(rotationEuler: SIMD3(0, 0, openDelta)),
                                 fwdStart: aim.clampStart, fwdDuration: Float(HistoryRequestAim.clampDuration),
                                 retStart: aim.answer, retDuration: Float(HistoryRequestAim.unclampDuration))
                }
            }
        }

        // 10) Open Split Caliber bezel calipers for matching B2 zone.
        if case .splitCaliber(let zone) = marks.mode, let aim = marks.aim(for: .tile(zone)) {
            let box = HistoryCaliberMachines.frame
            for jaw in HistoryRequestDrawing.feelerPivots(for: box, prefix: "scjaw." + zone.rawValue) {
                let jAnchor = anchor(jaw.pivot, in: stage)
                let openDelta = jaw.sign * HistoryRequestGeometry.feelerOpenAngle
                list += pair(name: jaw.id, z: 72, anchor: jAnchor,
                             displaced: Transform3D(rotationEuler: SIMD3(0, 0, -openDelta)),
                             inverse: Transform3D(rotationEuler: SIMD3(0, 0, openDelta)),
                             fwdStart: aim.clampStart, fwdDuration: Float(HistoryRequestAim.clampDuration),
                             retStart: aim.answer, retDuration: Float(HistoryRequestAim.unclampDuration))
            }
        }

        return list
    }

    static func targetKey(_ place: HistoryRequestTarget) -> String {
        switch place {
        case .tile(let id): id.rawValue
        case .sweep: "sweep"
        case .procPod: "proc"
        case .alertPod: "alert"
        case .agentPod: "agent"
        case .b1: "b1"
        case .clock: "clock"
        case .bridge: "bridge"
        }
    }
}

// MARK: - Board Mechanical Repeater View Layers

/// Renders DEM's permanent static repeater channels + on-demand animated GPU `Surface3D` mechanical subassemblies
/// inside `HistoryBoardView`. Zero extra `Surface3D` layers when idle or static.
struct HistoryBoardRequestView: SwiftalView {
    let board: HistoryBoard
    let marks: HistoryRequestMarks
    let options: DisplayOptions
    var paintOrder: Int32 = 0

    private var stage: Size2D { HistoryBoard.size }
    private var contrast: Bool { options.increaseContrast }
    private var animated: Bool { !CollaborationPresentation.usesStatic(options) && marks.mode == .bareBoard && marks.hasActiveRequests }

    private func anchor(_ p: Point2D) -> SIMD3<Float> {
        SIMD3(p.x / stage.width, p.y / stage.height, 0)
    }

    private func nestedLayer(name: String, z: Float = 0, anchor: SIMD3<Float> = SIMD3(0.5, 0.5, 0),
                             _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        let size = stage
        return AnySwiftalView(
            Surface3D(id: HistoryRequestDrive.ret(name), transform: Transform3D(translation: SIMD3(0, 0, z), anchor: anchor, interactive: false)) {
                Surface3D(id: HistoryRequestDrive.fwd(name), transform: Transform3D(anchor: anchor, interactive: false)) {
                    Canvas(size: size) { f, out in
                        out.translated(by: f.origin) { draw(&$0) }
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height).zIndex(paintOrder)
        )
    }

    var body: some SwiftalView {
        let geo = HistoryRequestGeometry(board)
        let size = stage
        let contrast = self.contrast
        let activeBus = animated && marks.channelWindow(for: [.tile(.cpu), .tile(.gpu), .tile(.memory), .tile(.network), .tile(.battery), .procPod, .bridge]) != nil
        let activeSC = animated && marks.channelWindow(for: [.tile(.cpu), .tile(.gpu)]) != nil
        let activeMC = animated && marks.aim(for: .tile(.memory)) != nil
        let activeSSD = animated && marks.aim(for: .tile(.disk)) != nil
        let activeCam = animated && marks.camshaftPresence != nil
        let activeBridge = animated && marks.hasSweep

        return ZStack(alignment: .topLeading) {
            // Static channels & camshaft infrastructure (`z = -1.2`, 1 fixed height layer).
            Surface3D(id: "history.height.req.channels", transform: Transform3D(translation: SIMD3(0, 0, -1.2), interactive: false)) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        HistoryRequestDrawing.drawStaticChannels(&local, geo: geo,
                                                                 activeBus: activeBus, activeSC: activeSC,
                                                                 activeMC: activeMC, activeSSD: activeSSD,
                                                                 activeCam: activeCam, contrast: contrast)
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height).zIndex(paintOrder)

            // Static bezel rails + permanent resting feeler pawls + parked vernier carriages + 60-second drop-flags (`z = +0.55`).
            // Every mechanical part is physically mounted at rest (zero pop-in, zero opacity fades).
            Surface3D(id: "history.height.req.bezel", transform: Transform3D(translation: SIMD3(0, 0, 0.55), interactive: false)) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        for id in MetricID.allCases {
                            guard let box = geo.tiles[id] else { continue }
                            let isActiveTile = animated && marks.aim(for: .tile(id)) != nil
                            HistoryRequestDrawing.drawVernierGuideRail(&local, box: box, contrast: contrast)
                            if !isActiveTile {
                                HistoryRequestDrawing.drawVernierCarriage(&local, box: box, active: false, contrast: contrast)
                                HistoryRequestDrawing.drawRestingFeelerJaws(&local, box: box, contrast: contrast)
                                let traceTime = marks.traces[.tile(id)]
                                let raisedStatic = traceTime == 0 || (traceTime != nil && !animated)
                                HistoryRequestDrawing.drawDropFlag(&local, box: box, raised: raisedStatic, contrast: contrast)
                            }
                        }
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height).zIndex(paintOrder)

            // Permanent upper & lower toothed brass racks + parked bridge (`z = +6.8`).
            Surface3D(id: "history.height.req.racks", transform: Transform3D(translation: SIMD3(0, 0, 6.8), interactive: false)) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        HistoryRequestDrawing.drawStaticRacks(&local, geo: geo, bridgeActive: activeBridge, contrast: contrast)
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height).zIndex(paintOrder)

            // On-demand animated GPU mechanical layers (mounted ONLY while a request is actively running!).
            if animated {
                if activeCam {
                    nestedLayer(name: "cam", z: -1.1, anchor: anchor(Point2D(x: geo.camShaftX, y: geo.agentStemY))) { out in
                        let c = Point2D(x: geo.camShaftX, y: geo.agentStemY)
                        let tip = Point2D.polar(c, 3.6, .pi)
                        out.line(from: c, to: tip, color: F.rivetShadow, width: 3.0, glow: 0)
                        out.line(from: c, to: tip, color: F.brassBright, width: 1.8, glow: 0)
                        F.jewel(&out, at: c, radius: 1.25)
                    }
                }
                if activeBus {
                    let shutterCenter = Point2D(x: size.width * 0.5 + 14.0, y: geo.midLowY)
                    nestedLayer(name: "bus", z: -1.2) { out in
                        HistoryRequestDrawing.pushrod(&out, from: Point2D(x: geo.camShaftX - 2.0, y: geo.midLowY),
                                                      to: Point2D(x: 9.2, y: geo.midLowY), width: 1.45, color: F.brassBright)
                        HistoryRequestDrawing.returnShutterWell(&out, center: shutterCenter, horizontal: true)
                    }
                    nestedLayer(name: "busSpring", z: -1.2, anchor: anchor(Point2D(x: 4.5, y: geo.midLowY))) { out in
                        HistoryRequestDrawing.coilSpring(&out, from: Point2D(x: 4.5, y: geo.midLowY),
                                                         to: Point2D(x: 9.2, y: geo.midLowY), radius: 1.45, coils: 4,
                                                         color: HistoryRequestDrawing.steel, width: 0.68)
                    }
                    nestedLayer(name: "busShutter", z: -1.12) { out in
                        HistoryRequestDrawing.returnShutterCover(&out, center: shutterCenter, horizontal: true)
                    }
                }
                if activeSC, let cpu = geo.tiles[.cpu] {
                    nestedLayer(name: "gapSC", z: -1.2) { out in
                        HistoryRequestDrawing.pushrod(&out, from: Point2D(x: geo.gapSCX, y: geo.midLowY),
                                                      to: Point2D(x: geo.gapSCX, y: cpu.y + 11.0), width: 1.35, color: F.brassBright)
                    }
                    nestedLayer(name: "gapSCSpring", z: -1.2, anchor: anchor(Point2D(x: geo.gapSCX, y: cpu.y + 6.0))) { out in
                        HistoryRequestDrawing.coilSpring(&out, from: Point2D(x: geo.gapSCX, y: cpu.y + 6.0),
                                                         to: Point2D(x: geo.gapSCX, y: cpu.y + 11.0), radius: 1.25, coils: 4,
                                                         color: HistoryRequestDrawing.steel, width: 0.6)
                    }
                    nestedLayer(name: "bcSC", z: -1.1, anchor: anchor(Point2D(x: geo.gapSCX, y: geo.midLowY))) { out in
                        HistoryRequestDrawing.bellcrank(&out, pivot: Point2D(x: geo.gapSCX, y: geo.midLowY),
                                                        arm1Angle: 0, arm2Angle: -.pi / 2, length: 4.5,
                                                        color: F.brassBright, contrast: false)
                    }
                }
                if activeMC, let mem = geo.tiles[.memory] {
                    nestedLayer(name: "gapMC", z: -1.2) { out in
                        HistoryRequestDrawing.pushrod(&out, from: Point2D(x: geo.gapMCX, y: geo.midLowY),
                                                      to: Point2D(x: geo.gapMCX, y: mem.y + 13.0), width: 1.35, color: F.brassBright)
                    }
                    nestedLayer(name: "gapMCSpring", z: -1.2, anchor: anchor(Point2D(x: geo.gapMCX, y: mem.y + 8.0))) { out in
                        HistoryRequestDrawing.coilSpring(&out, from: Point2D(x: geo.gapMCX, y: mem.y + 8.0),
                                                         to: Point2D(x: geo.gapMCX, y: mem.y + 13.0), radius: 1.25, coils: 4,
                                                         color: HistoryRequestDrawing.steel, width: 0.6)
                    }
                    nestedLayer(name: "bcMC", z: -1.1, anchor: anchor(Point2D(x: geo.gapMCX, y: geo.midLowY))) { out in
                        HistoryRequestDrawing.bellcrank(&out, pivot: Point2D(x: geo.gapMCX, y: geo.midLowY),
                                                        arm1Angle: 0, arm2Angle: -.pi / 2, length: 4.5,
                                                        color: F.brassBright, contrast: false)
                    }
                }
                if activeSSD, let ssd = geo.tiles[.disk] {
                    let ssdEdgeX = ssd.maxX + 1.4
                    nestedLayer(name: "ssdRod", z: -1.2) { out in
                        HistoryRequestDrawing.pushrod(&out, from: Point2D(x: geo.camShaftX - 1.4, y: geo.agentStemY),
                                                      to: Point2D(x: ssdEdgeX + 2.4, y: geo.agentStemY), width: 1.4, color: F.brassBright)
                    }
                    nestedLayer(name: "ssdSpring", z: -1.2, anchor: anchor(Point2D(x: ssdEdgeX, y: geo.agentStemY))) { out in
                        HistoryRequestDrawing.coilSpring(&out, from: Point2D(x: ssdEdgeX, y: geo.agentStemY),
                                                         to: Point2D(x: ssdEdgeX + 2.6, y: geo.agentStemY), radius: 1.2, coils: 3,
                                                         color: HistoryRequestDrawing.steel, width: 0.6)
                    }
                }
                if activeBridge {
                    let parkX = geo.rackRightX - 2.0
                    let topCenter = Point2D(x: parkX, y: geo.rackTopY + 4.3)
                    let botCenter = Point2D(x: parkX, y: geo.rackBotY - 4.3)
                    let midY = (geo.rackTopY + geo.rackBotY) * 0.5
                    Surface3D(id: HistoryRequestDrive.ret("bridge"),
                              transform: Transform3D(translation: SIMD3(0, 0, 6.8), interactive: false)) {
                        Surface3D(id: HistoryRequestDrive.fwd("bridge"), transform: Transform3D(interactive: false)) {
                            ZStack(alignment: .topLeading) {
                                Canvas(size: size) { f, out in
                                    out.translated(by: f.origin) {
                                        HistoryRequestDrawing.drawTraversingBridgeBody(&$0, geo: geo, contrast: false)
                                    }
                                }.frame(width: size.width, height: size.height)
                                nestedLayer(name: "bridgeShutter") { out in
                                    HistoryRequestDrawing.returnShutterCover(&out, center: Point2D(x: parkX, y: midY), horizontal: false)
                                }
                                nestedLayer(name: "pinionTop", anchor: anchor(topCenter)) { out in
                                    HistoryRequestDrawing.drawPinion(&out, center: topCenter, radius: geo.pinionRadius, contrast: false)
                                }
                                nestedLayer(name: "pinionBot", anchor: anchor(botCenter)) { out in
                                    HistoryRequestDrawing.drawPinion(&out, center: botCenter, radius: geo.pinionRadius, contrast: false)
                                }
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height).zIndex(paintOrder)
                }

                // Target hinged feeler calipers, vernier sliders, and animated 60s drop-flags.
                ForEach(marks.aims, id: \.place) { aim in
                    if let box = geo.targetRect(aim.place), aim.place != .sweep {
                        let key = HistoryRequestDrive.targetKey(aim.place)
                        let clampZ: Float = aim.place == .b1 || aim.place == .clock ? 9.5 : 0.55
                        let pivots = HistoryRequestDrawing.feelerPivots(for: box, prefix: "jaw." + key)
                        ZStack(alignment: .topLeading) {
                            ForEach(pivots, id: \.id) { jaw in
                                nestedLayer(name: jaw.id, z: clampZ, anchor: anchor(jaw.pivot)) { out in
                                    let openA = jaw.baseAngle + jaw.sign * HistoryRequestGeometry.feelerOpenAngle
                                    HistoryRequestDrawing.drawFeelerJaw(&out, pivot: jaw.pivot, baseAngle: openA,
                                                                        sign: jaw.sign, armLength: jaw.armLength,
                                                                        color: F.brassBright, tipColor: HistoryRequestDrawing.blued)
                                }
                            }
                            if aim.place.isB2Tile {
                                nestedLayer(name: "vernier." + key, z: clampZ + 0.05) { out in
                                    HistoryRequestDrawing.drawVernierCarriage(&out, box: box, active: true, contrast: false)
                                }
                                let flagAnchor = anchor(Point2D(x: box.maxX - 2.2, y: box.y - 0.8))
                                Surface3D(id: HistoryRequestDrive.flip("flag." + key),
                                          transform: Transform3D(translation: SIMD3(0, 0, clampZ + 0.08),
                                                                 rotationEuler: SIMD3(0, 0, -.pi / 2),
                                                                 anchor: flagAnchor, opacity: 1, interactive: false)) {
                                    Canvas(size: size) { f, out in
                                        out.translated(by: f.origin) {
                                            HistoryRequestDrawing.drawDropFlag(&$0, box: box, raised: true, contrast: false)
                                        }
                                    }.frame(width: size.width, height: size.height)
                                }.frame(width: size.width, height: size.height).zIndex(paintOrder)
                            }
                        }.frame(width: size.width, height: size.height)
                    }
                }
            }
        }.frame(width: size.width, height: size.height)
    }
}

/// Overlay mounted inside `HistoryCasePodsView` for the 3 o'clock `AGENT` winding crown push + neck coil spring
/// and 9시 `PROC` / 2시 `ALERT` pod hinged feeler calipers. Zero extra layers at rest.
struct HistoryPodsRequestOverlay: SwiftalView {
    let marks: HistoryRequestMarks
    let layout: HistoryCasePodsLayout
    let size: Size2D
    let contrast: Bool
    let still: Bool

    private func anchor(_ p: Point2D) -> SIMD3<Float> {
        SIMD3(p.x / max(1, size.width), p.y / max(1, size.height), 0)
    }

    private func nestedLayer(name: String, anchor: SIMD3<Float> = SIMD3(0.5, 0.5, 0),
                             _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        let s = size
        return AnySwiftalView(
            Surface3D(id: HistoryRequestDrive.ret(name), transform: Transform3D(anchor: anchor, interactive: false)) {
                Surface3D(id: HistoryRequestDrive.fwd(name), transform: Transform3D(anchor: anchor, interactive: false)) {
                    Canvas(size: s) { f, out in
                        out.translated(by: f.origin) { draw(&$0) }
                    }.frame(width: s.width, height: s.height)
                }.frame(width: s.width, height: s.height)
            }.frame(width: s.width, height: s.height)
        )
    }

    var body: some SwiftalView {
        let animated = !still && !contrast && marks.hasActiveRequests
        let ag = layout.agentPod
        let crownW = layout.agentCrownWidth
        let bodyRight = ag.x + ag.width - crownW + 1.5
        let crownH: Float = layout.compact ? 24.0 : 28.0
        let crownRect = Rect2D(x: bodyRight - 1.5, y: ag.y + 13.0, width: crownW + 1.5, height: crownH)
        let springY = ag.midY

        return ZStack(alignment: .topLeading) {
            // 60-second static drop-flags on outer PROC and ALERT pods.
            Canvas(size: size) { f, out in
                out.translated(by: f.origin) { local in
                    if marks.traces[.procPod] != nil {
                        HistoryRequestDrawing.drawDropFlag(&local, box: layout.procPod, raised: true, contrast: contrast)
                    }
                    if marks.traces[.alertPod] != nil {
                        HistoryRequestDrawing.drawDropFlag(&local, box: layout.alertPod, raised: true, contrast: contrast)
                    }
                }
            }.frame(width: size.width, height: size.height)

            if animated {
                // Visible helical coil return spring on AGENT winding crown neck (compresses during Stage 1).
                nestedLayer(name: "crownSpring", anchor: anchor(Point2D(x: bodyRight, y: springY))) { out in
                    HistoryRequestDrawing.coilSpring(&out, from: Point2D(x: bodyRight - 0.5, y: springY),
                                                     to: Point2D(x: crownRect.maxX - 2.0, y: springY),
                                                     radius: 2.2, coils: 4, color: F.brassBright, width: 0.72)
                }
                // Animated knurled winding crown pushing inward (-2.4 pt) on request arrival.
                nestedLayer(name: "crown") { out in
                    out.chamferRect(crownRect.expanded(0.45), cut: 1.5, fill: F.rivetShadow)
                    out.chamferRect(crownRect, cut: 1.3, fill: F.brassBright,
                                    border: F.ivory.opacity(0.65), borderWidth: 0.65)
                    let ridges = layout.compact ? 5 : 6
                    for ridge in 0..<ridges {
                        let ry = crownRect.y + 3.2 + Float(ridge) * (crownH - 6.4) / Float(max(1, ridges - 1))
                        out.line(from: Point2D(x: crownRect.x + 1.1, y: ry), to: Point2D(x: crownRect.maxX - 1.0, y: ry),
                                 color: F.brassDark, width: 0.95, glow: 0)
                    }
                }

                // Hinged feeler calipers on 9시 PROC & 2시 ALERT pods when targeted on bare board.
                if marks.mode == .bareBoard {
                    if marks.aim(for: .procPod) != nil {
                        ForEach(HistoryRequestDrawing.feelerPivots(for: layout.procPod, prefix: "podjaw.proc"), id: \.id) { jaw in
                            nestedLayer(name: jaw.id, anchor: anchor(jaw.pivot)) { out in
                                let openA = jaw.baseAngle + jaw.sign * HistoryRequestGeometry.feelerOpenAngle
                                HistoryRequestDrawing.drawFeelerJaw(&out, pivot: jaw.pivot, baseAngle: openA,
                                                                    sign: jaw.sign, armLength: jaw.armLength,
                                                                    color: F.brassBright, tipColor: HistoryRequestDrawing.blued)
                            }
                        }
                    }
                    if marks.aim(for: .alertPod) != nil {
                        ForEach(HistoryRequestDrawing.feelerPivots(for: layout.alertPod, prefix: "podjaw.alert"), id: \.id) { jaw in
                            nestedLayer(name: jaw.id, anchor: anchor(jaw.pivot)) { out in
                                let openA = jaw.baseAngle + jaw.sign * HistoryRequestGeometry.feelerOpenAngle
                                HistoryRequestDrawing.drawFeelerJaw(&out, pivot: jaw.pivot, baseAngle: openA,
                                                                    sign: jaw.sign, armLength: jaw.armLength,
                                                                    color: F.brassBright, tipColor: HistoryRequestDrawing.blued)
                            }
                        }
                    }
                }
            }
        }.frame(width: size.width, height: size.height)
    }
}

/// Bezel caliper overlay mounted inside `HistorySplitCaliberView` when the open B2 zone receives a request.
struct HistorySplitCaliberRequestOverlay: SwiftalView {
    let zone: MetricID
    let marks: HistoryRequestMarks
    let options: DisplayOptions

    var body: some SwiftalView {
        let size = HistoryBoard.size
        let box = HistoryCaliberMachines.frame
        let animated = !CollaborationPresentation.usesStatic(options) && marks.aim(for: .tile(zone)) != nil
        return ZStack(alignment: .topLeading) {
            if animated {
                ForEach(HistoryRequestDrawing.feelerPivots(for: box, prefix: "scjaw." + zone.rawValue), id: \.id) { jaw in
                    let anc = SIMD3(jaw.pivot.x / size.width, jaw.pivot.y / size.height, 0)
                    Surface3D(id: HistoryRequestDrive.ret(jaw.id),
                              transform: Transform3D(translation: SIMD3(0, 0, 72), anchor: anc, interactive: false)) {
                        Surface3D(id: HistoryRequestDrive.fwd(jaw.id), transform: Transform3D(anchor: anc, interactive: false)) {
                            Canvas(size: size) { f, out in
                                out.translated(by: f.origin) {
                                    let openA = jaw.baseAngle + jaw.sign * HistoryRequestGeometry.feelerOpenAngle
                                    HistoryRequestDrawing.drawFeelerJaw(&$0, pivot: jaw.pivot, baseAngle: openA,
                                                                        sign: jaw.sign, armLength: jaw.armLength,
                                                                        color: F.brassBright, tipColor: HistoryRequestDrawing.blued)
                                }
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height)
                }
            }
        }.frame(width: size.width, height: size.height)
    }
}
