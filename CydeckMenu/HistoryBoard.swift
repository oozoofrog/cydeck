import CydeckCore
import Foundation
import Swiftal
import simd

/// The hardware DEM shows: `B1` (fan rotors and P/E core movements) above `B2` (the six die tiles).
/// Every rect is in points on one fixed stage, so the instruments keep their size on every panel width.
struct HistoryBoard: Equatable, Sendable {
    static let viewportID = "history.isometric"
    static let size = Size2D(width: 258, height: 236)
    static let bladeCount = 9
    /// Panel height while `CFG` is closed. The spare room holds the steam and the tilt (`maxTilt`).
    static let panelHeight: CGFloat = 280

    let rotors: [CGRect]
    /// P first, then E. Empty when the Mac reports no cluster load.
    let clusters: [CGRect]
    let packages: [MetricID: CGRect]

    init(_ sample: Snapshot?) {
        let fans = sample?.sensors?.fans.count ?? 0
        let measured = sample?.isAvailable("cpu") == true && HistoryCoreDial.Reading(percent: sample?.cpu.pCorePercent) != nil
            && HistoryCoreDial.Reading(percent: sample?.cpu.eCorePercent) != nil && fans <= 2
        let bounds = CGRect(x: 11, y: 11, width: CGFloat(Self.size.width) - 22, height: CGFloat(Self.size.height) - 22)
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
            .network: place(0.055, 0.79, 0.42, 0.16),
            .battery: place(0.525, 0.79, 0.42, 0.16)
        ]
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
    let pace: HistoryPace
    /// P first, then E.
    let cores: [HistoryMovement]

    init(state: SwiftalPanelState) {
        board = HistoryBoard(state.data.screen.sample)
        data = state.data
        readings = state.readings
        rotors = state.fanRotors
        options = state.theme.options
        trains = state.trains
        let pace = HistoryPace(state)
        self.pace = pace
        cores = zip(board.clusters, [readings.pCorePercent, readings.eCorePercent]).enumerated().compactMap { [board, trains] index, core in
            core.1.map {
                HistoryMovement(slot: core.0, isP: index == 0, percent: $0, rotor: board.rotors.first,
                                gait: index == 0 ? pace.p : pace.e, trains: trains)
            }
        }
    }

    /// `B1` is one spoken instrument. It holds no controls.
    var spokenReading: String {
        let fans = board.rotors.indices.map { "\(readings.fans[$0].rpm) RPM" }
        let cores = board.clusters.isEmpty ? [] : [("P", readings.pCorePercent), ("E", readings.eCorePercent)]
            .compactMap { name, value in value.map { name + " " + Format.percent($0) } }
        return (fans + cores).joined(separator: ", ")
    }

    var body: some SwiftalView {
        let size = HistoryBoard.size
        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        // Parallel edges keep near and far labels the same size.
        camera.orthographic = true
        return Viewport3D(id: HistoryBoard.viewportID, camera: camera, depthBuffer: .automatic) {
            Surface3D(id: PanelSpatial.coreLayer, transform: .identity) {
                ZStack(alignment: .topLeading) {
                    // The rear train lies in two planes behind the faces of the tiles, so they stand over it when the board tilts.
                    raised("rear.large", -34, brightness: 0.82) { rearPlate(&$0) }
                    raised("rear.small", -18) { rearTrain(&$0) }
                    layer { out in
                        for (i, frame) in board.rotors.enumerated() {
                            HistoryPhysicalLoad.drawExhaust(&out, frame: frame, fan: readings.fans[i],
                                                            heat: readings.thermalHeat, options: options)
                        }
                        HistoryPhysicalLoad.drawTileHeat(&out, board: board, readings: readings,
                                                         pressure: tiles.pressure, options: options)
                    }
                    Scene3D(id: "history.b1") { frame in solids(at: frame) }
                        .frame(width: size.width, height: size.height)
                    Scene3D(id: "history.b2") { frame in tiles.solids(at: frame) }
                        .frame(width: size.width, height: size.height)
                    layer { out in
                        traces(&out)
                        for (i, frame) in board.rotors.enumerated() { rotor(&out, frame, index: i) }
                        for id in MetricID.allCases { tiles.face(&out, id) }
                    }
                    tiles.works
                    ForEach(cores, id: \.isP) { movement($0) }
                    layer { HistoryPhysicalLoad.drawTileContacts(&$0, board: board, readings: readings, options: options) }
                    if let box = board.instruments { spoken("history.b1", spokenReading, in: box) }
                    ForEach(MetricID.allCases, id: \.self) { id in
                        spoken("history.b2." + id.rawValue, tiles.spokenReading(id, data), in: board.packages[id] ?? .zero)
                    }
                }.frame(width: size.width, height: size.height)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var tiles: HistoryDieTiles {
        .init(board: board, readings: readings, sample: data.screen.sample, options: options, trains: trains, gait: pace.rear)
    }

    // MARK: - Movement

    private func rearWheel(_ out: inout PrimitiveEmitter, _ w: HistoryCaliber.Wheel) {
        HistoryFoundry.wheel(&out, w, rotor: trains.rotor(.rear, teeth: w.teeth, forward: w.forward), blurred: pace.rear == .runaway, gloss: 0.35)
    }

    private func rearPlate(_ out: inout PrimitiveEmitter) {
        let caliber = HistoryCaliber(board), low = caliber.wheels.filter { $0.y > Float(board.tiles.minY) - 4 }
        // One plate under all tiles, cut along the outline of its wheels.
        for (grow, color) in [(Float(2.6), HistoryFoundry.brassDark), (1.9, HistoryFoundry.sootCharcoal)] {
            for w in low { out.circle(.disk(w.center, w.r + grow), fill: color) }
            for id in MetricID.allCases {
                if let box = board.packages[id] { out.roundedRect(Rect2D(box).expanded(5 + grow), fill: color, cornerRadius: 6) }
            }
        }
        for w in caliber.wheels where w.isLarge { rearWheel(&out, w) }
    }

    private func rearTrain(_ out: inout PrimitiveEmitter) {
        let caliber = HistoryCaliber(board)
        for w in caliber.wheels where !w.isLarge { rearWheel(&out, w) }
        for bridge in caliber.bridges { HistoryFoundry.bridge(&out, bridge.points, width: bridge.width) }
        for w in caliber.hubs { HistoryFoundry.jewel(&out, at: w.center, radius: w.r > 12 ? 1.6 : 1.2) }
        for (i, screw) in caliber.bridges.flatMap(\.screws).enumerated() { HistoryFoundry.screw(&out, at: screw, slot: Float(i) * 0.7) }
        // The tiles, rotors and dials stand high above the train.
        for id in MetricID.allCases {
            if let box = board.packages[id] { HistoryFoundry.cast(&out, Rect2D(box).expanded(1), cornerRadius: 4, height: 9, 0.85) }
        }
        for rect in board.rotors { HistoryFoundry.cast(&out, Rect2D(rect).center, Float(min(rect.width, rect.height)) / 2, height: 9, 0.85) }
        for core in cores { HistoryFoundry.cast(&out, core.axle, HistoryCoreDial.toothRadius, height: 9, 0.8) }
    }

    /// The layers of one core. A locked movement has no moving layer.
    private func movement(_ core: HistoryMovement) -> some SwiftalView {
        let size = HistoryBoard.size
        return ZStack(alignment: .topLeading) {
            layer { core.drawTrain(&$0) }
            part(.balance, core)
            part(.escape, core)
            part(.fork, core)
            raised(core.name + ".bridges", 5) { core.drawBridges(&$0) }
            part(.units, core)
            raised(core.name + ".ring", 7.5) { core.drawRing(&$0) }
            part(.tens, core)
            // Close above the units disc: at `maxTilt` a higher window would show the edge of the next numeral.
            raised(core.name + ".face", 9.5) { core.drawFace(&$0) }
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
            Surface3D(id: pose.id, transform: Transform3D(translation: pose.shift, rotationEuler: SIMD3(0, 0, pose.angle),
                                                          anchor: SIMD3(pose.pivot.x / size.width, pose.pivot.y / size.height, 0))) {
                layer { core.draw(part, &$0) }
            }.frame(width: size.width, height: size.height)
        }
    }

    private func spoken(_ id: String, _ label: String, in box: CGRect) -> some SwiftalView {
        Canvas(size: Size2D(width: Float(box.width), height: Float(box.height))) { _, _ in }
            .frame(width: Float(box.width), height: Float(box.height))
            .accessibility(identifier: id, label: label, role: .staticText)
            .padding(EdgeInsets(top: Float(box.minY), leading: Float(box.minX)))
    }

    private func layer(_ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        let size = HistoryBoard.size
        return Canvas(size: size) { f, out in
            var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            draw(&local)
            out.emitTranslated(local, dx: f.x, dy: f.y)
        }
    }

    /// A flat part at its own height, so it moves against its neighbors when the board tilts.
    private func raised(_ id: String, _ z: Float, brightness: Float = 1, _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        Surface3D(id: "history.height." + id, transform: Transform3D(translation: SIMD3(0, 0, z), depthBrightness: brightness)) {
            layer(draw)
        }.frame(width: HistoryBoard.size.width, height: HistoryBoard.size.height)
    }

    private func solids(at frame: Rect2D) -> Mesh3D {
        var mesh = Mesh3D()
        for rect in board.rotors {
            let d = Float(min(rect.width, rect.height)) - 6
            let mount = Rect2D(x: frame.x + Float(rect.midX) - d / 2, y: frame.y + Float(rect.midY) - d / 2, width: d, height: d)
            mesh.block(mount, cut: d * 0.29, bottom: -36, top: -0.4, face: HistoryFoundry.castIron,
                       wall: HistoryFoundry.rivetShadow, rim: HistoryFoundry.brass)
        }
        for core in cores {
            let r = HistoryCoreDial.ringRadius - 1
            mesh.block(Rect2D(x: frame.x + core.center.x - r, y: frame.y + core.center.y - r, width: 2 * r, height: 2 * r), cut: r * 0.58,
                       bottom: -30, top: -0.5, face: HistoryFoundry.sootCharcoal, wall: HistoryFoundry.castIron, rim: HistoryFoundry.brass)
        }
        return mesh.bakedLight()
    }

    // MARK: - Rotor

    private func rotor(_ out: inout PrimitiveEmitter, _ rect: CGRect, index: Int) {
        let box = rect.insetBy(dx: 2, dy: 2)
        let reading = readings.fans[index]
        let heat = readings.thermalHeat
        let heatRGB = CutawayReadings.thermalColor(for: heat)
        let color = SwiftalMacSchematic.fanBladeColor(readings: readings, fanIndex: index).rgba
        let edge = 1 + Float(reading.fraction) * 1.5
        let r = min(box.width, box.height) / 2
        func ring(_ f: CGFloat) -> Rect2D { Rect2D(box.midX - f * r, box.midY - f * r, 2 * f * r, 2 * f * r) }
        // The blades turn in a deep bowl.
        out.circle(ring(1), fill: .ground, gradient: HistoryFoundry.hollow(HistoryFoundry.rivetShadow, 0.7))
        if heat > 0.22 && !options.increaseContrast {
            out.roundedRect(ring(1), fill: heatRGB.rgba.opacity(Float(0.04 + heat * 0.14)), cornerRadius: Float(r),
                            border: heatRGB.rgba.opacity(Float(0.32 + heat * 0.58)), borderWidth: edge,
                            glow: options.gutterEffects ? Float(heat * 6.5) : 0)
        } else {
            out.circle(ring(1), fill: color, ringWidth: edge)
        }
        out.circle(ring(0.82), fill: color.opacity(0.6), ringWidth: 1)
        out.circle(ring(0.22), fill: options.increaseContrast ? Ink.cyan.rgba
            : Ink.cyan.rgb.toward(heatRGB, by: heat * 0.85).rgba, ringWidth: 1)
        let spin = rotors.indices.contains(index) ? rotors[index] : GPURotor()
        out.rotating(about: Point2D(x: Float(box.midX), y: Float(box.midY)), rotor: spin) { out in
            for i in 0..<HistoryBoard.bladeCount {
                let angle = CGFloat(i) * 2 * .pi / CGFloat(HistoryBoard.bladeCount)
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: box.midX + r * (x * cos(angle) - y * sin(angle)),
                            y: box.midY + r * (x * sin(angle) + y * cos(angle)))
                }
                out.trace([point(0.38, 0), point(0.66, 0.08), point(0.77, 0.32)], color, Float(r * 0.15))
            }
        }
        speed(&out, box, index: index)
        HistoryPhysicalLoad.drawBearing(&out, frame: rect, fan: reading, rotor: spin,
                                        rate: readings.rotorRate(at: index), options: options)
    }

    private func speed(_ out: inout PrimitiveEmitter, _ box: CGRect, index: Int) {
        let diameter = min(box.width, box.height)
        let number: CGRect, unit: CGRect
        if diameter >= 37 {
            let d = min(36, max(30, diameter * 0.62))
            let hub = CGRect(x: box.midX - d / 2, y: box.midY - d / 2, width: d, height: d)
            HistoryFoundry.cast(&out, Rect2D(hub).center, Float(d) / 2, height: 5, 0.85)
            out.circle(Rect2D(hub.insetBy(dx: -1, dy: -1)), fill: HistoryFoundry.rivetShadow)
            out.circle(Rect2D(hub), fill: HistoryFoundry.sootCharcoal, gradient: HistoryFoundry.lit(HistoryFoundry.sootCharcoal, 0.1, 0.5))
            out.circle(Rect2D(hub), fill: HistoryFoundry.brass, ringWidth: 1.6, gradient: HistoryFoundry.lit(HistoryFoundry.brass, 0.5))
            out.circle(Rect2D(hub.insetBy(dx: 2.5, dy: 2.5)), fill: HistoryFoundry.copper.opacity(0.65), ringWidth: 0.7)
            number = CGRect(x: hub.minX + 1, y: hub.midY - 10, width: d - 2, height: 11)
            unit = CGRect(x: hub.minX + 2, y: hub.midY + 1, width: d - 4, height: 10)
        } else if box.width >= 22 {
            // A narrow fan bank has spare height above and below each rotor.
            number = CGRect(x: box.minX - 2, y: box.minY - 1, width: box.width + 4, height: 12)
            unit = CGRect(x: box.minX - 2, y: box.maxY - 9, width: box.width + 4, height: 10)
        } else {
            // Alternate whole labels between the two rails so their columns cannot collide.
            let w = min(32, 2 * (box.width + 4))
            let y = index.isMultiple(of: 2) ? box.minY - 1 : box.maxY - 19
            number = CGRect(x: box.midX - w / 2, y: y, width: w, height: 10)
            unit = number.offsetBy(dx: 0, dy: 10)
        }
        label(&out, String(readings.fans[index].rpm), number, size: diameter < 22 ? 9 : diameter < 52 ? 10 : 11,
              color: HistoryFoundry.ivory)
        label(&out, "RPM", unit, size: 8, color: HistoryFoundry.parchment)
    }

    // MARK: - Drive rods

    /// Brass and verdigris rods from the P and E movements into the CPU tile.
    private func traces(_ out: inout PrimitiveEmitter) {
        guard let cpu = board.packages[.cpu] else { return }
        for core in cores {
            let a = core.outlet
            let c = Point2D(x: Float(core.isP ? cpu.minX + 6 : cpu.maxX - 6), y: Float(cpu.minY))
            let metal = core.isP ? HistoryFoundry.brass : HistoryFoundry.verdigrisBright
            HistoryFoundry.rod(&out, a, c, gauge: 3)
            out.line(from: a, to: c, color: metal, width: 1, glow: 0)
            HistoryFoundry.rivet(&out, at: c, radius: 2, cap: metal)
        }
    }

    private func label(_ out: inout PrimitiveEmitter, _ text: String, _ frame: CGRect, size: Float, color: ColorRGBA) {
        out.sheetText(text, Rect2D(frame.insetBy(dx: -0.5, dy: 0)), HistoryFoundry.instrumentFont(size, weight: .bold),
                      color, alignment: .center)
    }
}
