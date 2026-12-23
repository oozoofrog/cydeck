import CydeckCore
import Foundation
import Swiftal
import simd

/// The hardware DEM shows: `B1` (fan rotors and P/E core meters) above `B2` (the six die tiles).
/// Every rect is in points on one fixed stage, so the instruments keep their size on every panel width.
struct HistoryBoard: Equatable, Sendable {
    static let viewportID = "history.isometric"
    static let size = Size2D(width: 258, height: 236)
    static let bladeCount = 9
    /// Panel height while `CFG` is closed. The spare room holds the steam and the 35° tilt.
    static let panelHeight: CGFloat = 280

    let rotors: [CGRect]
    /// P first, then E. Empty when the Mac reports no cluster load.
    let clusters: [CGRect]
    let packages: [MetricID: CGRect]

    init(_ sample: Snapshot?) {
        let fans = sample?.sensors?.fans.count ?? 0
        let measured = sample?.isAvailable("cpu") == true && sample?.cpu.pCorePercent != nil
            && sample?.cpu.eCorePercent != nil && fans <= 2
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
        // The meters flank the rotors, so they narrow as the bank widens.
        let (margin, width, y): (CGFloat, CGFloat, CGFloat) = fans == 0 ? (0.07, 0.38, 0.052)
            : fans == 1 ? (0.04, 0.265, 0.09) : (0.025, 0.19, 0.09)
        clusters = measured ? [margin, 1 - margin - width].map { place($0, y, width, 0.16) } : []
        // The tiles take the room a missing `B1` leaves.
        let top: CGFloat = fans > 0 ? 0.37 : measured ? 0.26 : 0.07
        let bottom: CGFloat = 0.735
        let height = (bottom - top - 0.05) / 2
        packages = [
            .cpu: place(0.295, top, 0.41, height),
            .gpu: place(0.295, bottom - height, 0.41, height),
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

    static func pulledPose(from rest: Transform3D, toward pointer: Point2D, in frame: Rect2D) -> Transform3D {
        let offset = SIMD2(pointer.x - frame.midX, pointer.y - frame.midY)
        let distance = simd_length(offset)
        let radius = min(frame.width, frame.height) / 2
        guard distance > 0, radius > 0 else { return rest }

        // A quarter sine reaches 35° with zero slope at the edge of the inscribed circle.
        let progress = min(distance / radius, 1)
        let angle = (35 * Float.pi / 180) * sin(progress * Float.pi / 2)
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

    init(state: SwiftalPanelState) {
        board = HistoryBoard(state.data.screen.sample)
        data = state.data
        readings = state.readings
        rotors = state.fanRotors
        options = state.theme.options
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
                        for (frame, core) in zip(board.clusters, [("P", readings.pCorePercent), ("E", readings.eCorePercent)]) {
                            if let value = core.1 { meter(&out, frame, name: core.0, percent: value) }
                        }
                        for id in MetricID.allCases { tiles.face(&out, id) }
                    }
                    if !options.still { tiles.needles }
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

    private var tiles: HistoryDieTiles { .init(board: board, readings: readings, sample: data.screen.sample, options: options) }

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

    private func solids(at frame: Rect2D) -> Mesh3D {
        var mesh = Mesh3D()
        for rect in board.rotors {
            let d = Float(min(rect.width, rect.height))
            let mount = Rect2D(x: frame.x + Float(rect.midX) - d / 2, y: frame.y + Float(rect.midY) - d / 2, width: d, height: d)
            mesh.block(mount, cut: d * 0.24, bottom: -18, top: -0.4, face: HistoryFoundry.castIron,
                       wall: HistoryFoundry.rivetShadow, rim: HistoryFoundry.brass)
        }
        for rect in board.clusters {
            let r = Rect2D(rect.insetBy(dx: -1, dy: 1))
            mesh.block(Rect2D(x: frame.x + r.x, y: frame.y + r.y, width: r.width, height: r.height),
                       cut: 3, bottom: -6, top: -0.5, face: HistoryFoundry.sootCharcoal,
                       wall: HistoryFoundry.castIron, rim: HistoryFoundry.brass)
        }
        return mesh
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
        out.circle(ring(1), fill: .ground)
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
            out.circle(Rect2D(hub.insetBy(dx: -1, dy: -1)), fill: HistoryFoundry.rivetShadow)
            out.circle(Rect2D(hub), fill: HistoryFoundry.sootCharcoal)
            out.circle(Rect2D(hub), fill: HistoryFoundry.brass, ringWidth: 1.3)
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

    // MARK: - Core meter

    /// Brass and verdigris rods from the P and E meters into the CPU tile.
    private func traces(_ out: inout PrimitiveEmitter) {
        guard let cpu = board.packages[.cpu] else { return }
        for (index, rect) in board.clusters.enumerated() {
            let r = rect.insetBy(dx: 1, dy: 2)
            let a = Point2D(x: Float(r.midX), y: Float(r.maxY))
            let b = Point2D(x: a.x, y: a.y + min(10, Float(cpu.minY - r.maxY) * 0.5))
            let c = Point2D(x: Float(index == 0 ? cpu.minX + 6 : cpu.maxX - 6), y: Float(cpu.minY))
            let metal = index == 0 ? HistoryFoundry.brass : HistoryFoundry.verdigrisBright
            for (p, q) in [(a, b), (b, c)] {
                HistoryFoundry.rod(&out, p, q, gauge: 3)
                out.line(from: p, to: q, color: metal, width: 1, glow: 0)
            }
            for p in [b, c] { HistoryFoundry.rivet(&out, at: p, radius: 2, cap: metal) }
        }
    }

    /// Riveted cast-iron housing with a horizontal mercury sight-tube.
    private func meter(_ out: inout PrimitiveEmitter, _ rect: CGRect, name: String, percent: Double) {
        let r = rect.insetBy(dx: 1, dy: 2)
        HistoryFoundry.rivetedPlate(&out, Rect2D(r.insetBy(dx: -1, dy: -1)), cut: 2.5, doubleHairline: false,
                                    rivets: r.width >= 38)
        let fraction = Float(min(1, max(0, percent / 100)))
        let fluid = fraction >= 0.80 ? HistoryFoundry.rustBright
            : fraction >= 0.55 ? HistoryFoundry.amber : HistoryFoundry.verdigrisBright
        label(&out, name + " " + Format.percent(percent),
              CGRect(x: r.minX + 2, y: r.minY + 1, width: r.width - 4, height: r.height - 9),
              size: 11, color: HistoryFoundry.ivory)
        HistoryFoundry.mercuryTube(&out, rect: Rect2D(x: Float(r.minX) + 3, y: Float(r.maxY) - 7.5,
                                                      width: Float(r.width) - 6, height: 6),
                                   fraction: fraction, fluidColor: fluid,
                                   vertical: false, contrast: options.increaseContrast)
    }

    private func label(_ out: inout PrimitiveEmitter, _ text: String, _ frame: CGRect, size: Float, color: ColorRGBA) {
        out.sheetText(text, Rect2D(frame.insetBy(dx: -0.5, dy: 0)), HistoryFoundry.instrumentFont(size, weight: .bold),
                      color, alignment: .center)
    }
}
