import CydeckCore
import Foundation
import Swiftal
import simd

/// The hardware DEM shows: `B1` (fan rotors and P/E core movements) above `B2` (the six die tiles).
/// Every rect is in points on one fixed stage, so the instruments keep their size on every panel width.
struct HistoryBoard: Equatable, Sendable {
    static let viewportID = "history.isometric"
    static let size = Size2D(width: 258, height: 248)
    static let bladeCount = 9
    /// Panel height. The spare room holds the steam and the tilt (`maxTilt`).
    static let panelHeight: CGFloat = 280

    let rotors: [CGRect]
    /// P first, then E. Empty when the Mac reports no cluster load.
    let clusters: [CGRect]
    let packages: [MetricID: CGRect]
    /// Center and radius of the clock.
    let clock: (center: Point2D, radius: Float)

    static func == (a: Self, b: Self) -> Bool {
        a.rotors == b.rotors && a.clusters == b.clusters && a.packages == b.packages && a.clock == b.clock
    }

    init(packages: [MetricID: CGRect], base: HistoryBoard) {
        self.rotors = base.rotors
        self.clusters = base.clusters
        self.packages = packages
        self.clock = base.clock
    }

    init(_ sample: Snapshot?) {
        let fans = sample?.sensors?.fans.count ?? 0
        let measured = sample?.isAvailable("cpu") == true && HistoryCoreDial.Reading(percent: sample?.cpu.pCorePercent) != nil
            && HistoryCoreDial.Reading(percent: sample?.cpu.eCorePercent) != nil && fans <= 2
        // The clock stands above the instruments, and a layer cannot draw outside the stage.
        let bounds = CGRect(x: 11, y: 23, width: CGFloat(Self.size.width) - 22, height: CGFloat(Self.size.height) - 34)
        func place(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height,
                   width: width * bounds.width, height: height * bounds.height)
        }
        let pitch = min(0.27, 0.925 / CGFloat(max(1, fans)))
        rotors = (0..<fans).map { index in
            let center = 0.5 + (CGFloat(index) - CGFloat(fans - 1) / 2) * pitch
            return place(center - pitch * 0.455, 0.026, pitch * 0.91, 0.293)
        }
        // The core movements flank the rotors, so they narrow as the bank widens.
        let (margin, width, y): (CGFloat, CGFloat, CGFloat) = fans == 0 ? (0.07, 0.38, 0.052)
            : fans == 1 ? (0.04, 0.265, 0.09) : (0.025, 0.19, 0.09)
        clusters = measured ? [margin, 1 - margin - width].map { place($0, y, width, 0.16) } : []
        clock = Self.clock(rotors, dials: measured)
        // The tiles take the room a missing `B1` leaves.
        let top: CGFloat = fans > 0 ? 0.37 : measured ? 0.26 : 0.07
        let bottom: CGFloat = 0.735
        // The CPU movement needs more height than the GPU gauge.
        let cpu = (bottom - top) * 0.53, gpu = (bottom - top) * 0.393
        packages = [
            .cpu: place(0.295, top, 0.41, cpu),
            .gpu: place(0.295, bottom - gpu, 0.41, gpu),
            .memory: place(0.035, top, 0.21, bottom - top),
            .disk: place(0.755, top, 0.21, bottom - top),
            .network: place(0.055, 0.771, 0.42, 0.182),
            .battery: place(0.525, 0.771, 0.42, 0.182)
        ]
    }

    /// The clock stands in the notch between two round instruments, as low as it can. A Mac without `B1` has its tiles
    /// there, so a smaller clock stands above them.
    private static func clock(_ rotors: [CGRect], dials: Bool) -> (center: Point2D, radius: Float) {
        let mid = size.width / 2, large: Float = 16
        switch rotors.count {
        case 0 where !dials: return (Point2D(x: mid, y: 17.5), 13)
        case 0: return (Point2D(x: mid, y: 22), large)
        case 1: return (Point2D(x: mid - 30, y: 24), large)
        default:
            let pitch = Float(rotors[1].midX - rotors[0].midX), reach = Float(min(rotors[0].width, rotors[0].height)) / 2 + large + 3
            let x = rotors.count.isMultiple(of: 2) ? mid : mid - pitch / 2
            return (Point2D(x: x, y: Float(rotors[0].midY) - (reach * reach - pitch * pitch / 4).squareRoot()), large)
        }
    }

    /// `nil` on a Mac without fans or cluster load.
    var instruments: CGRect? { (rotors + clusters).reduce(nil) { $0?.union($1) ?? $1 } }
    var tiles: CGRect { packages.values.reduce(.null) { $0.union($1) } }

    /// Eight bus pins from the CPU column to MEM on the left or SSD on the right.
    func pins(left: Bool) -> [CGRect] {
        guard let cpu = packages[.cpu], let side = packages[.memory] else { return [] }
        return (0..<8).map { i in
            CGRect(x: left ? side.maxX : cpu.maxX, y: side.minY + (CGFloat(i) + 0.5) * side.height / 8,
                   width: cpu.minX - side.maxX, height: 1.7)
        }
    }

    /// Largest angle in degrees at which the board follows the pointer.
    static let maxTilt: Float = 7

    static func pulledPose(from rest: Transform3D, toward pointer: Point2D, in frame: Rect2D) -> Transform3D {
        let offset = SIMD2(pointer.x - frame.midX, pointer.y - frame.midY)
        let distance = simd_length(offset)
        let radius = min(frame.width, frame.height) / 2
        guard distance > 0, radius > 0 else { return rest }

        // A quarter sine reaches `maxTilt` with zero slope at the edge of the inscribed circle.
        let progress = min(distance / radius, 1)
        let angle = (maxTilt * Float.pi / 180) * sin(progress * Float.pi / 2)
        // Aim one surface normal so diagonals have the same tilt as the axes.
        // Swiftal applies pitch before yaw, with positive screen Y pointing down.
        let direction = offset / distance
        let normal = direction * sin(angle)
        var pose = rest
        pose.rotationEuler = SIMD3(-asin(normal.y), atan2(normal.x, cos(angle)), 0)

        // Keep stretching beyond the tilt limit, with progressively more resistance.
        let pull = 10 * distance / (radius + distance)
        pose.translation += SIMD3(direction * pull, 0)
        return pose
    }
}

extension Rect2D {
    var center: Point2D { Point2D(x: midX, y: midY) }

    func expanded(_ d: Float) -> Rect2D {
        Rect2D(x: x - d, y: y - d, width: width + 2 * d, height: height + 2 * d)
    }

    func corners(_ cut: Float, z: Float) -> [SIMD3<Float>] {
        let c = min(cut, min(width, height) * 0.45)
        return [SIMD3(x + c, y, z), SIMD3(maxX - c, y, z), SIMD3(maxX, y + c, z),
                SIMD3(maxX, maxY - c, z), SIMD3(maxX - c, maxY, z), SIMD3(x + c, maxY, z),
                SIMD3(x, maxY - c, z), SIMD3(x, y + c, z)]
    }
}

extension Mesh3D {
    /// Hard edges use per-face normals so each bevel catches the directional light separately.
    mutating func block(_ rect: Rect2D, cut: Float, bottom: Float, top: Float,
                        face: ColorRGBA, wall: ColorRGBA, rim: ColorRGBA) {
        let bevel: Float = 1.6
        let cap = rect.expanded(-bevel).corners(cut - 0.8, z: top)
        let shoulder = rect.corners(cut, z: top - bevel)
        let foot = rect.corners(cut, z: bottom)
        let first = UInt32(vertices.count)
        for point in cap {
            vertices.append(Vertex3D(position: point, normal: SIMD3(0, 0, 1), color: face, emissive: 0.75))
        }
        for i in 1...6 { indices += [first, first + UInt32(i), first + UInt32(i + 1)] }
        for i in 0..<8 {
            let j = (i + 1) % 8
            facet(foot[i], foot[j], shoulder[j], shoulder[i], wall)
            facet(shoulder[i], shoulder[j], cap[j], cap[i], rim)
        }
    }

    /// Bakes the lamp into the colors. The mesh shader would add a cyan edge to every wall seen at a small angle, and
    /// at `HistoryBoard.maxTilt` all walls of the board are seen that way.
    func bakedLight() -> Mesh3D {
        let key = simd_normalize(SIMD3<Float>(-0.45, -0.75, 0.55)), fill = simd_normalize(SIMD3<Float>(0.65, 0.3, 0.4))
        var mesh = self
        for i in mesh.vertices.indices {
            let n = mesh.vertices[i].normal, c = mesh.vertices[i].color, glow = min(1, max(0, mesh.vertices[i].emissive))
            let light = 0.3 + 0.75 * max(0, simd_dot(n, key)) + 0.24 * max(0, simd_dot(n, fill))
            func shade(_ v: Float) -> Float { min(1, v * light * (1 - glow) + (v * 1.35 + 0.12) * glow) }
            mesh.vertices[i].color = SIMD4(shade(c.x), shade(c.y), shade(c.z), c.w)
            mesh.vertices[i].isUnlit = true
        }
        return mesh
    }

    mutating func facet(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ color: ColorRGBA) {
        let normal = simd_normalize(simd_cross(b - a, d - a))
        let i = UInt32(vertices.count)
        for p in [a, b, c, d] { vertices.append(Vertex3D(position: p, normal: normal, color: color)) }
        indices += [i, i + 1, i + 2, i, i + 2, i + 3]
    }
}

/// The board in its own orthographic viewport. The pointer tilts the whole surface on the GPU.
struct HistoryBoardView: SwiftalView {
    let board: HistoryBoard
    let data: PanelData
    let readings: CutawayReadings
    let rotors: [GPURotor]
    let options: DisplayOptions
    let trains: HistoryTrains
    let figures: HistoryFigures
    let pace: HistoryPace
    /// P first, then E.
    let cores: [HistoryMovement]
    let clock: HistoryClock
    let bay: HistoryBayState?
    let plinth: HistoryPlinthState?
    /// Set while a theme change builds the machine up or folds it.
    let assembly: HistoryAssembly?
    let zoneProcesses: ZoneProcessSnapshot
    let focusedID: String?
    let language: L10n.Language
    let onToggleZone: @Sendable (MetricID) -> Void
    let onCloseBay: @Sendable () -> Void

    init(state: SwiftalPanelState, actions: SwiftalPanelActions = .init()) {
        board = HistoryBoard(state.data.screen.sample)
        data = state.data
        readings = state.readings
        rotors = state.fanRotors
        options = state.theme.options
        trains = state.trains
        figures = state.figures
        clock = HistoryClock(center: board.clock.center, radius: board.clock.radius, minute: state.minute)
        let pace = HistoryPace(state)
        self.pace = pace
        cores = zip(board.clusters, [readings.pCorePercent, readings.eCorePercent]).enumerated().compactMap { [board, trains, options] index, core in
            core.1.map {
                HistoryMovement(slot: core.0, isP: index == 0, percent: $0, rotor: board.rotors.first,
                                gait: index == 0 ? pace.p : pace.e, trains: trains, contrast: options.increaseContrast)
            }
        }
        bay = state.historyBay
        plinth = state.historyPlinth
        assembly = state.assembly
        zoneProcesses = state.data.screen.zoneProcesses
        focusedID = state.focusedID
        language = state.language
        onToggleZone = actions.onToggleHistoryZone
        onCloseBay = actions.onCloseHistoryBay
    }

    /// `B1` is one spoken instrument. It holds no controls.
    var spokenReading: String {
        let fans = board.rotors.indices.map { readings.fans[$0].isKnown ? "\(readings.fans[$0].rpm) RPM" : L10n.text("metric.unavailable") }
        let cores = board.clusters.isEmpty ? [] : [("P", readings.pCorePercent), ("E", readings.eCorePercent)]
            .compactMap { name, value in value.map { name + " " + Format.percent($0) } }
        return (fans + cores + [clock.spoken]).joined(separator: ", ")
    }

    private var morphTarget: HistoryMorphTarget? {
        if let bay { return .zone(bay.zone) }
        if let plinth { return .pod(plinth.screen) }
        return nil
    }

    private var morphClosing: Bool {
        if let bay { return bay.phase != .open }
        if let plinth { return plinth.phase != .open }
        return false
    }

    var body: some SwiftalView {
        // The movement caliber stays at its fixed 258×248 stage inside the stationary Gimbal Cradle;
        // when any B2 tile or outer pod is selected, the caliber parts on GPU and the selected panel transforms in-place.
        let stage = HistoryBoard.size
        var camera = PanelSpatial.nestedCamera(stage, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        // Parallel edges keep near and far labels the same size.
        camera.orthographic = true
        return L10n.withLocale(language.rawValue) {
            Viewport3D(id: HistoryBoard.viewportID, camera: camera, depthBuffer: .automatic) {
                Surface3D(id: PanelSpatial.coreLayer, transform: .identity) {
                    ZStack(alignment: .topLeading) {
                        if let assembly {
                            pieces(assembly, stage)
                        } else if let bay, !options.still,
                                  HistorySplitCaliber.isActive(zone: bay.zone, hasBattery: readings.hasBattery) {
                            HistorySplitCaliberView(
                                bay: bay,
                                board: board,
                                data: data,
                                readings: readings,
                                rotors: rotors,
                                trains: trains,
                                figures: figures,
                                pace: pace,
                                cores: cores,
                                clock: clock,
                                zoneProcesses: zoneProcesses,
                                options: options,
                                focusedID: focusedID,
                                language: language,
                                onClose: onCloseBay
                            ).frame(width: stage.width, height: stage.height)
                        } else if let target = morphTarget {
                            partedLayers(target: target, closing: morphClosing, stage: stage)
                            if let bay {
                                processBay(bay, stage: stage)
                            }
                        } else {
                            layers(.whole(board))
                        }
                    }.frame(width: stage.width, height: stage.height)
                }
            }
            .frame(width: stage.width, height: stage.height)
        }
    }

    /// In-place full-caliber B2 machine sharing `HistoryBoard.viewportID`'s hardware depth buffer so the parting
    /// watch dial shutters (`z >= 0.0`) physically occlude the recessed caliber cavity (`z in [-27.5, -0.5]`) with
    /// zero cross-viewport popping or solid-through-solid Z-interpenetration.
    private func processBay(_ bay: HistoryBayState, stage: Size2D) -> some SwiftalView {
        let pressure: Double? = switch data.screen.sample?.memory.pressure {
        case "critical": 0.9
        case "warn": 0.5
        case "normal": 0.1
        default: nil
        }
        return HistoryProcessBayView(
            bay: bay,
            board: board,
            readings: readings,
            snapshot: zoneProcesses,
            pressure: pressure,
            options: options,
            focusedID: focusedID,
            language: language,
            onClose: onCloseBay
        ).frame(width: stage.width, height: stage.height)
    }

    /// Physically parts the watch into `rear`, `B1`, and 6 independent `B2` tile rigid bodies on GPU
    /// so the selected panel transforms in-place inside the central caliber workbench.
    private func partedLayers(target: HistoryMorphTarget, closing: Bool, stage: Size2D) -> some SwiftalView {
        let still = options.still
        func partSurface(_ part: HistoryPartingLayer, _ section: HistorySection) -> some SwiftalView {
            let pose = HistoryCaliberParting.boardTransform(for: part, target: target, board: board, closing: closing)
            let id = still ? ("history.height.part." + part.id.dropFirst(HistoryPartingLayer.prefix.count)) : part.id
            return Surface3D(id: id, transform: pose) {
                layers(section).frame(width: stage.width, height: stage.height, alignment: .topLeading)
            }.frame(width: stage.width, height: stage.height)
        }
        return ZStack(alignment: .topLeading) {
            partSurface(.rear, HistorySection(id: "rear", train: true))
            partSurface(.b1, HistorySection(id: "b1", rotors: Array(board.rotors.indices), dials: true))
            ForEach(MetricID.allCases, id: \.self) { id in
                partSurface(.tile(id), HistorySection(id: id.rawValue, tiles: [id]))
            }
            Canvas(size: Size2D(width: 8, height: 8)) { _, _ in }
                .frame(width: 8, height: 8)
                .accessibility(identifier: HistoryCaliberParting.markerID(target: target, closing: closing),
                               label: "", role: .group)
        }.frame(width: stage.width, height: stage.height)
    }

    /// The same board in the sections that a theme change moves.
    private func pieces(_ assembly: HistoryAssembly, _ stage: Size2D) -> some SwiftalView {
        func light(_ id: String, cool: Bool) -> some SwiftalView {
            Surface3D(id: id, transform: HistoryAssembly.light(board, stage: stage, stands: assembly.stands)) {
                layer { HistoryAssembly.drawLight(&$0, at: board.shaft, cool: cool) }
            }.frame(width: stage.width, height: stage.height, alignment: .topLeading)
        }
        return ZStack(alignment: .topLeading) {
            ForEach(HistoryAssembly.sections(board, bay: false), id: \.id) { section in
                Surface3D(id: HistoryAssembly.frameID(section),
                          transform: HistoryAssembly.frame(section, board, stage: stage, stands: assembly.stands)) {
                    Surface3D(id: HistoryAssembly.seatID(section),
                              transform: HistoryAssembly.seat(section, board, stage: stage, stands: assembly.stands)) {
                        layers(section).frame(width: stage.width, height: stage.height, alignment: .topLeading)
                    }.frame(width: stage.width, height: stage.height)
                }.frame(width: stage.width, height: stage.height)
                if section.train { light(HistoryAssembly.ember, cool: false) }
            }
            ForEach(MetricID.allCases, id: \.self) { id in
                Surface3D(id: HistoryAssembly.sparksID(id),
                          transform: HistoryAssembly.sparks(id, board, stage: stage, stands: assembly.stands)) {
                    layer { HistoryAssembly.drawSparks(&$0, id, board) }
                }.frame(width: stage.width, height: stage.height, alignment: .topLeading)
            }
            light(HistoryAssembly.spark, cool: true)
        }.frame(width: stage.width, height: stage.height)
    }

    /// All layers of a section, from the back to the front.
    private func layers(_ s: HistorySection) -> some SwiftalView {
        let size = HistoryBoard.size, tail = s.id.isEmpty ? "" : "." + s.id
        return ZStack(alignment: .topLeading) {
            // The rear train lies in two planes behind the faces of the tiles, so they stand over it when the board tilts.
            if s.train { rearPlane(large: true, s, tail) }
            if s.train || morphTarget == nil { rearPlane(large: false, s, tail) }
            HistoryPartLayers(parts: s.rotors.map { HistoryPhysicalLoad.fanHalo($0, frame: Rect2D(board.rotors[$0]), heat: fanHeat($0), options: options) }
                + tiles.edges(s.tiles), still: options.still)
            layer { out in
                for i in s.rotors { HistoryPhysicalLoad.drawValve(&out, at: exhaust(i), heat: fanHeat(i), options: options) }
                if s.tiles.contains(.cpu) { tiles.drawValve(&out) }
                HistoryPhysicalLoad.drawPins(&out, board: board, tiles: s.tiles, readings: readings, pressure: tiles.pressure, options: options)
            }
            HistoryPartLayers(parts: s.rotors.map { HistoryPhysicalLoad.steam("fan.steam.\($0)", at: exhaust($0), heat: fanHeat($0), valve: true, options: options) }
                + tiles.steams(s.tiles), still: options.still)
            Scene3D(id: "history.b1" + tail) { frame in solids(at: frame, s) }
                .frame(width: size.width, height: size.height)
            Scene3D(id: "history.b2" + tail) { frame in tiles.solids(at: frame, only: s.tiles) }
                .frame(width: size.width, height: size.height)
            layer { out in
                if s.dials { traces(&out) }
                for i in s.rotors { rotor(&out, index: i) }
                for id in s.tiles { tiles.plate(&out, id) }
            }
            HistoryPartLayers(parts: s.rotors.map(blades) + tiles.fires(s.tiles), still: options.still)
            layer { out in
                if s.dials { for (i, frame) in board.rotors.enumerated() { speedometer(&out, frame, index: i) } }
                for id in s.tiles { tiles.mechanism(&out, id) }
                if let activeZone = bay?.zone, s.tiles.contains(activeZone), let box = board.packages[activeZone] {
                    let rim = options.increaseContrast ? HistoryFoundry.ivory : HistoryFoundry.amber
                    out.chamferRect(Rect2D(box).expanded(1.4), cut: 4.5, fill: .clear,
                                    border: rim.opacity(0.92), borderWidth: 1.4)
                }
            }
            raised("registers.still" + tail, HistoryRegister.height) { out in
                for id in s.tiles { tiles.drawRegisterDigits(&out, id) }
                if s.dials { for i in board.rotors.indices { tachometer(i).register.drawDigits(&out) } }
            }
            tiles.works(s.tiles)
            if s.dials { HistoryPartLayers(parts: board.rotors.indices.flatMap { tachometer($0).parts }, still: options.still) }
            raised("registers.bezel" + tail, HistoryRegister.bezelHeight) { out in
                for id in s.tiles { tiles.drawRegisterBezels(&out, id) }
                if s.dials { for i in board.rotors.indices { tachometer(i).drawBezel(&out) } }
            }
            if s.dials {
                ForEach(cores, id: \.isP) { movement($0) }
                raised("clock", 8) { clock.drawCase(&$0) }
                HistoryPartLayers(parts: clock.parts, still: options.still)
                secondHand
            }
            layer { HistoryPhysicalLoad.drawTileContacts(&$0, board: board, tiles: s.tiles, readings: readings, options: options) }
            if s.dials {
                let b1 = board.instruments ?? CGRect(x: CGFloat(clock.center.x - clock.radius), y: CGFloat(clock.center.y - clock.radius),
                                                     width: CGFloat(clock.radius * 2), height: CGFloat(clock.radius * 2))
                spoken("history.b1", spokenReading, in: b1)
            }
            ForEach(s.tiles, id: \.self) { id in
                tileTarget(id, label: tiles.spokenReading(id, data), in: board.packages[id] ?? .zero)
            }
        }
    }

    /// A still board has no second hand, because a hand that stands would show a wrong time.
    @Swiftal.ViewBuilder
    private var secondHand: some SwiftalView {
        let size = HistoryBoard.size, height: Float = 10.6
        if options.still {
            raised("clock.pin", height) { clock.drawPin(&$0) }
        } else {
            Surface3D(id: HistoryClock.second, transform: Transform3D(translation: SIMD3(0, 0, height),
                                                                      anchor: SIMD3(clock.center.x / size.width, clock.center.y / size.height, 0))) {
                layer { clock.drawSecond(&$0) }
            }.frame(width: size.width, height: size.height)
        }
    }

    private var tiles: HistoryDieTiles {
        .init(board: board, readings: readings, sample: data.screen.sample, options: options, trains: trains, turns: figures, gait: pace.rear)
    }

    // MARK: - Movement

    /// One plane of the rear train. Each wheel has a body that lies still and spokes that turn in a layer of their own.
    private func rearPlane(large: Bool, _ s: HistorySection, _ tail: String) -> some SwiftalView {
        let size = HistoryBoard.size, caliber = HistoryCaliber(board), name = large ? "rear.large" : "rear.small", blurred = pace.rear == .runaway
        let wheels = s.train ? caliber.wheels.enumerated().filter { $1.isLarge == large } : []
        return Surface3D(id: "history.height." + name + tail,
                         transform: Transform3D(translation: SIMD3(0, 0, large ? -34 : -18), depthBrightness: large ? 0.82 : 1)) {
            ZStack(alignment: .topLeading) {
                if large { layer { rearPlate(&$0, caliber) } }
                ForEach(wheels, id: \.offset) { i, w in
                    layer { HistoryFoundry.wheelBody(&$0, w, blurred: blurred, gloss: 0.35) }
                    HistoryPartLayers(parts: [HistoryPart("\(name).\(i)", height: 0, about: w.center, spins: true) {
                        HistoryFoundry.wheelSpokes(&$0, w, rotor: trains.rotor(.rear, teeth: w.teeth, forward: w.forward), blurred: blurred)
                    }], still: options.still)
                }
                if !large { layer { rearBridges(&$0, s, caliber) } }
                if !large, s.train { HistoryPartLayers(parts: [rearSparks(caliber)], still: options.still) }
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    private func rearPlate(_ out: inout PrimitiveEmitter, _ caliber: HistoryCaliber) {
        let waistTop = board.instruments.map { Float($0.maxY) - 10 } ?? Float(board.tiles.minY)
        let waistBottom = Float(board.tiles.minY) + 12
        let waist = Rect2D(x: 20, y: min(waistTop, waistBottom), width: HistoryBoard.size.width - 40,
                           height: max(12, waistBottom - min(waistTop, waistBottom)))
        // Single unified contoured mainplate + machined brass movement bezel wrapping B1 (rotors, cores, clock)
        // and B2 (six die tiles + rear gear train) into one rigid horological caliber inside the Gimbal Cradle.
        for (grow, color) in [(Float(2.8), HistoryFoundry.brassDark), (1.9, HistoryFoundry.sootCharcoal)] {
            out.roundedRect(waist.expanded(grow), fill: color, cornerRadius: 8)
            for w in caliber.wheels { out.circle(.disk(w.center, w.r + grow), fill: color) }
            for rect in board.rotors {
                let r = Rect2D(rect)
                out.circle(.disk(r.center, min(r.width, r.height) / 2 + 2 + grow), fill: color)
            }
            out.circle(.disk(board.clock.center, board.clock.radius + 2 + grow), fill: color)
            for id in MetricID.allCases {
                if let box = board.packages[id] { out.roundedRect(Rect2D(box).expanded(5 + grow), fill: color, cornerRadius: 6) }
            }
        }
        // 9 o'clock & 3 o'clock machined brass trunnion pivot pins suspending this tilting movement inside the outer Gimbal Cradle.
        let trunnionY: Float = 124
        for (pinX, collarX) in [(Float(5.5), Float(13.5)), (HistoryBoard.size.width - 13.5, HistoryBoard.size.width - 17.5)] {
            let pin = Rect2D(x: pinX, y: trunnionY - 2.6, width: 8.0, height: 5.2)
            out.chamferRect(pin.expanded(0.45), cut: 0.9, fill: HistoryFoundry.rivetShadow)
            out.chamferRect(pin, cut: 0.8, fill: HistoryFoundry.brass,
                            border: HistoryFoundry.brassBright, borderWidth: 0.6,
                            gradient: HistoryFoundry.lit(HistoryFoundry.brass, 0.35, 0.45))
            let collar = Rect2D(x: collarX, y: trunnionY - 4.2, width: 4.0, height: 8.4)
            out.chamferRect(collar, cut: 0.8, fill: HistoryFoundry.castIron,
                            border: HistoryFoundry.brassDark, borderWidth: 0.6)
        }
        // 6 o'clock PTO output boss aligned coaxially with the stationary 6 o'Clock PTO Docking Manifold (`x = 129, y = 239`).
        let ptoBoss = Rect2D(x: HistoryBoard.size.width / 2 - 9.0, y: 235.5, width: 18.0, height: 7.5)
        out.chamferRect(ptoBoss.expanded(0.4), cut: 1.2, fill: HistoryFoundry.rivetShadow)
        out.chamferRect(ptoBoss, cut: 1.0, fill: HistoryFoundry.castIron,
                        border: HistoryFoundry.brass, borderWidth: 0.65)
    }

    private func rearBridges(_ out: inout PrimitiveEmitter, _ s: HistorySection, _ caliber: HistoryCaliber) {
        if s.train {
            for bridge in caliber.bridges { HistoryFoundry.bridge(&out, bridge.points, width: bridge.width) }
            for w in caliber.hubs { HistoryFoundry.jewel(&out, at: w.center, radius: w.r > 12 ? 1.6 : 1.2) }
            for (i, screw) in caliber.bridges.flatMap(\.screws).enumerated() { HistoryFoundry.screw(&out, at: screw, slot: Float(i) * 0.7) }
        }
        // The tiles, rotors and dials stand high above the train.
        for id in s.tiles {
            if let box = board.packages[id] { HistoryFoundry.cast(&out, Rect2D(box).expanded(1), cornerRadius: 4, height: 9, 0.85) }
        }
        for rect in s.rotors.map({ board.rotors[$0] }) {
            HistoryFoundry.cast(&out, Rect2D(rect).center, Float(min(rect.width, rect.height)) / 2, height: 9, 0.85)
        }
        if s.dials { for core in cores { HistoryFoundry.cast(&out, core.axle, HistoryCoreDial.toothRadius, height: 9, 0.8) } }
    }

    /// Sparks & embers erupt from visible rear-train gear-mesh contacts as active system load climbs.
    private func rearSparks(_ caliber: HistoryCaliber) -> HistoryPart {
        let pressureBoost: Double = (tiles.pressure ?? 0) >= 0.9 ? 0.92 : (tiles.pressure ?? 0) >= 0.4 ? 0.65 : 0
        let rearLoad = max(
            HistoryPhysicalLoad.drive(.cpu, readings),
            max(HistoryPhysicalLoad.drive(.gpu, readings),
                max(HistoryPhysicalLoad.drive(.battery, readings),
                    max(pressureBoost, max(pace.loads.p, pace.loads.e))))
        )
        let rearPace = Float(LoadPace.rate(level: options.pace)), gait = pace.rear, meshes = caliber.meshPoints(in: board)
        return HistoryPart("rear.sparks", height: 0, opacity: HistoryPhysicalLoad.sparkOpacity(load: rearLoad, runaway: gait == .runaway), glides: true) {
            HistoryPhysicalLoad.drawGearSparks(&$0, meshes: meshes, load: trains.sparkLoad(.rear, rearLoad), pace: rearPace,
                                               still: gait == .still, highContrast: options.increaseContrast,
                                               runaway: gait == .runaway, maxEmberHotspots: 3)
        }
    }

    /// The layers of one core. A locked movement has no moving layer.
    private func movement(_ core: HistoryMovement) -> some SwiftalView {
        let size = HistoryBoard.size
        return ZStack(alignment: .topLeading) {
            layer { core.drawPlate(&$0) }
            ForEach(Array(core.gears.enumerated()), id: \.offset) { i, gear in
                layer { core.drawBody(&$0, gear) }
                HistoryPartLayers(parts: [HistoryPart("core.\(core.name).\(i)", height: 0, about: Point2D(x: gear.arbor.x, y: gear.arbor.y), spins: true) {
                    core.drawSpokes(&$0, gear)
                }], still: options.still)
                layer { core.drawCap(&$0, gear) }
            }
            HistoryPartLayers(parts: [HistoryPart("core.\(core.name).sparks", height: 0, opacity: core.sparkOpacity, glides: true) { core.drawSparks(&$0) }],
                              still: options.still)
            part(.balance, core)
            part(.escape, core)
            part(.fork, core)
            raised(core.name + ".bridges", 5) { core.drawBridges(&$0) }
            part(.units, core)
            raised(core.name + ".cover", 8.05) { core.drawUnitsCover(&$0) }
            part(.tens, core)
            // Unified faceplate (frosted mineral cover + anchored bridge + outer pawl) close above the rings (`7°` safe).
            raised(core.name + ".face", 9.3) { core.drawFace(&$0) }
        }.frame(width: size.width, height: size.height)
    }

    @Swiftal.ViewBuilder
    private func part(_ part: HistoryMovement.Part, _ core: HistoryMovement) -> some SwiftalView {
        let size = HistoryBoard.size, pose = core.pose(part)
        if core.gait == .still {
            raised(core.name + "." + part.rawValue, pose.shift.z) { out in
                out.rotating(about: pose.pivot, rate: 0, phase: pose.angle / (2 * .pi)) { core.draw(part, &$0) }
            }
        } else {
            let pivot = SIMD3(pose.pivot.x / size.width, pose.pivot.y / size.height, 0)
            let wheel = Surface3D(id: pose.id, transform: Transform3D(translation: pose.shift, rotationEuler: SIMD3(0, 0, pose.angle), anchor: pivot)) {
                layer { core.draw(part, &$0) }
            }.frame(width: size.width, height: size.height)
            if part == .units || part == .tens {
                // Holds a number ring back while it gathers speed.
                Surface3D(id: HistoryMovementDrive.start(core.name, part), transform: Transform3D(anchor: pivot)) { wheel }
                    .frame(width: size.width, height: size.height)
            } else {
                wheel
            }
        }
    }

    private func spoken(_ id: String, _ label: String, in box: CGRect) -> some SwiftalView {
        Canvas(size: Size2D(width: Float(box.width), height: Float(box.height))) { _, _ in }
            .frame(width: Float(box.width), height: Float(box.height))
            .accessibility(identifier: id, label: label, role: .staticText)
            .padding(EdgeInsets(top: Float(box.minY), leading: Float(box.minX)))
    }

    @Swiftal.ViewBuilder
    private func tileTarget(_ id: MetricID, label: String, in box: CGRect) -> some SwiftalView {
        let nodeID = "history.b2." + id.rawValue
        let selected = bay?.zone == id
        let parted = morphTarget != nil
        let toggle = onToggleZone
        if parted {
            // While parted behind an in-place transformed panel, keep a11y/geometry node non-interactive
            // so foreground row clicks never fall through to background tiles.
            Canvas(size: Size2D(width: Float(box.width), height: Float(box.height))) { _, _ in }
                .frame(width: Float(box.width), height: Float(box.height))
                .accessibility(identifier: nodeID, label: label, role: .button, isSelected: selected, isEnabled: false)
                .padding(EdgeInsets(top: Float(box.minY), leading: Float(box.minX)))
        } else {
            Canvas(size: Size2D(width: Float(box.width), height: Float(box.height))) { _, _ in }
                .frame(width: Float(box.width), height: Float(box.height))
                .onTap { toggle(id) }
                .focusable(id: nodeID, action: { toggle(id) })
                .cursor(.pointingHand)
                .accessibility(identifier: nodeID, label: label, help: L10n.text("bay.tileHelp"),
                               role: .button, isSelected: selected)
                .padding(EdgeInsets(top: Float(box.minY), leading: Float(box.minX)))
        }
    }

    private func layer(_ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        let size = HistoryBoard.size
        return Canvas(size: size) { f, out in
            out.translated(by: f.origin) { draw(&$0) }
        }
    }

    /// A flat part at its own height, so it moves against its neighbors when the board tilts.
    private func raised(_ id: String, _ z: Float, brightness: Float = 1, _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        Surface3D(id: "history.height." + id, transform: Transform3D(translation: SIMD3(0, 0, z), depthBrightness: brightness)) {
            layer(draw)
        }.frame(width: HistoryBoard.size.width, height: HistoryBoard.size.height)
    }

    private func solids(at frame: Rect2D, _ s: HistorySection) -> Mesh3D {
        var mesh = Mesh3D()
        for (i, rect) in board.rotors.enumerated() {
            if s.rotors.contains(i) {
                let d = Float(min(rect.width, rect.height)) - 6
                let mount = Rect2D(x: frame.x + Float(rect.midX) - d / 2, y: frame.y + Float(rect.midY) - d / 2, width: d, height: d)
                mesh.block(mount, cut: d * 0.29, bottom: -36, top: -0.4, face: HistoryFoundry.castIron,
                           wall: HistoryFoundry.rivetShadow, rim: HistoryFoundry.brass)
            }
            let tacho = tachometer(i)
            if s.dials, tacho.hub == nil {
                // Solid backing block under hanging tachometer registers on narrow fan banks so Pass 1 depth-clips departing digits.
                let reg = tacho.register.frame.expanded(1.4)
                let shifted = Rect2D(x: frame.x + reg.x, y: frame.y + reg.y, width: reg.width, height: reg.height)
                mesh.block(shifted, cut: 1.5, bottom: -16, top: -0.4, face: HistoryFoundry.castIron,
                           wall: HistoryFoundry.rivetShadow, rim: HistoryFoundry.brass)
            }
        }
        for core in s.dials ? cores : [] {
            let r = HistoryCoreDial.ringRadius - 1
            mesh.block(Rect2D(x: frame.x + core.center.x - r, y: frame.y + core.center.y - r, width: 2 * r, height: 2 * r), cut: r * 0.58,
                       bottom: -30, top: -0.5, face: HistoryFoundry.sootCharcoal, wall: HistoryFoundry.castIron, rim: HistoryFoundry.brass)
        }
        return mesh.bakedLight()
    }

    // MARK: - Rotor

    private func tachometer(_ index: Int) -> HistoryTachometer {
        HistoryTachometer(index: index, fan: readings.fans[index], slot: board.rotors[index],
                          turn: options.still ? nil : figures.turns[HistoryFigures.key(fan: index)], contrast: options.increaseContrast)
    }

    private func fanHeat(_ index: Int) -> Double { HistoryPhysicalLoad.fanHeat(readings.fans[index], sensorHeat: readings.thermalHeat) }

    /// Seat of the relief valve on the ring of a rotor.
    private func exhaust(_ index: Int) -> Point2D {
        let frame = Rect2D(board.rotors[index])
        return Point2D(x: frame.midX, y: frame.midY - min(frame.width, frame.height) / 2)
    }

    /// The blades glow like every other metal of the board: brass, bronze, cherry red and amber.
    private func bladeMetal(_ index: Int) -> ColorRGBA {
        HistoryPhysicalLoad.bladeColor(heat: fanHeat(index), highContrast: options.increaseContrast)
    }

    private func rotor(_ out: inout PrimitiveEmitter, index: Int) {
        let box = board.rotors[index].insetBy(dx: 2, dy: 2)
        let reading = readings.fans[index], heat = fanHeat(index), metal = bladeMetal(index)
        let r = min(box.width, box.height) / 2
        func ring(_ f: CGFloat) -> Rect2D { Rect2D(box.midX - f * r, box.midY - f * r, 2 * f * r, 2 * f * r) }
        // The blades turn in a deep bowl. A hot rotor lights its floor.
        out.circle(ring(1), fill: .ground, gradient: HistoryFoundry.hollow(HistoryFoundry.rivetShadow, 0.7))
        if !options.increaseContrast { out.circle(ring(0.84), fill: metal.opacity(Float(0.04 + 0.2 * heat))) }
        out.circle(ring(1), fill: metal, ringWidth: 1 + Float(reading.fraction) * 1.5)
        out.circle(ring(0.22), fill: HistoryFoundry.brass, ringWidth: 1)
    }

    private func blades(_ index: Int) -> HistoryPart {
        let box = board.rotors[index].insetBy(dx: 2, dy: 2), metal = bladeMetal(index)
        let r = min(box.width, box.height) / 2, center = Point2D(x: Float(box.midX), y: Float(box.midY))
        let spin = rotors.indices.contains(index) ? rotors[index] : GPURotor()
        return HistoryPart("fan.blades.\(index)", height: 0, about: center, spins: true) { out in
            out.rotating(about: center, rotor: spin) { out in
                for i in 0..<HistoryBoard.bladeCount {
                    let angle = CGFloat(i) * 2 * .pi / CGFloat(HistoryBoard.bladeCount)
                    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                        CGPoint(x: box.midX + r * (x * cos(angle) - y * sin(angle)),
                                y: box.midY + r * (x * sin(angle) + y * cos(angle)))
                    }
                    let blade = [point(0.38, 0), point(0.66, 0.08), point(0.77, 0.32)]
                    out.trace(blade, HistoryFoundry.rivetShadow, Float(r * 0.15) + 1)
                    out.trace(blade, metal, Float(r * 0.15))
                    // The leading edge is thin and shines.
                    out.trace([point(0.38, -0.045), point(0.68, 0.04), point(0.81, 0.3)], HistoryFoundry.mix(metal, HistoryFoundry.ivory, 0.45), Float(r * 0.03))
                }
            }
        }
    }

    /// The speedometer on a rotor. It does not turn with the blades.
    private func speedometer(_ out: inout PrimitiveEmitter, _ rect: CGRect, index: Int) {
        tachometer(index).drawScale(&out)
        tachometer(index).drawHousing(&out)
        HistoryPhysicalLoad.drawBearing(&out, frame: rect, fan: readings.fans[index],
                                        rotor: rotors.indices.contains(index) ? rotors[index] : GPURotor(),
                                        rate: readings.rotorRate(at: index), options: options)
    }

    // MARK: - Drive rods

    /// Brass and verdigris summing rods from P and E `third` arbors into bell-crank yokes on the CPU upper rail.
    private func traces(_ out: inout PrimitiveEmitter) {
        guard let cpu = board.packages[.cpu] else { return }
        let leftYoke = Point2D(x: Float(cpu.minX + 13), y: Float(cpu.minY))
        let rightYoke = Point2D(x: Float(cpu.maxX - 13), y: Float(cpu.minY))
        // Summing tie-bar linking the P and E bell-cranks along the CPU upper rail (drives the sliding pinion carriage).
        if cores.count == 2 {
            HistoryFoundry.rod(&out, leftYoke, rightYoke, gauge: 2.2)
            out.line(from: leftYoke, to: rightYoke, color: HistoryFoundry.brassDark, width: 0.9, glow: 0)
        }
        for core in cores {
            let a = core.outlet
            let c = core.isP ? leftYoke : rightYoke
            let metal = core.isP ? HistoryFoundry.brass : HistoryFoundry.verdigrisBright
            HistoryFoundry.rod(&out, a, c, gauge: 3)
            out.line(from: a, to: c, color: metal, width: 1, glow: 0)
            // Machined bell-crank collar seated directly on the CPU upper frame aligned with the drum/pinion axis.
            let collar = Rect2D(x: c.x - 3.2, y: c.y - 2.2, width: 6.4, height: 4.4)
            out.chamferRect(collar.expanded(0.35), cut: 0.9, fill: HistoryFoundry.rivetShadow)
            out.chamferRect(collar, cut: 0.8, fill: HistoryFoundry.castIron, border: metal, borderWidth: 0.65)
            HistoryFoundry.rivet(&out, at: c, radius: 1.5, cap: metal)
        }
    }
}
