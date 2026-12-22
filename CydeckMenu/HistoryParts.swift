import Foundation
import Swiftal

/// A component keeps one local frame for its solid, ink, live measurement and rotor.
/// Only the mounting transform changes when the board opens.
enum HistoryPart: Hashable, Sendable {
    case socket, chip(MetricID), fan(Int), cluster(Int), pin(Int)

    var key: String {
        switch self {
        case .socket: "board"
        case .chip(let id): id.rawValue
        case .fan(let i): "fan.\(i)"
        case .cluster(let i): "cluster.\(i)"
        case .pin(let i): "pin.\(i)"
        }
    }
}

extension HistoryBoard {
    var parts: [HistoryPart] {
        [.socket] + (0..<16).map(HistoryPart.pin) + MetricID.allCases.map(HistoryPart.chip)
            + rotors.indices.map(HistoryPart.fan) + clusters.indices.map(HistoryPart.cluster)
    }
}

/// Shared physical-load anchor coordinates derived from the exact `HistoryParts` board layout.
struct HistoryBoardAnchors: Sendable {
    struct PackageAnchor: Sendable {
        let rect: CGRect
        let exhaustVent: Point2D
        let busTerminals: [Point2D]
    }

    struct FanAnchor: Sendable {
        let rect: CGRect
        let center: Point2D
    }

    let packages: [MetricID: PackageAnchor]
    let clusters: [CGRect]
    let fans: [FanAnchor]

    // Reserve whole faceplates, including the two P/E meters and the fan RPM rails.
    var occupied: [CGRect] {
        packages.values.map(\.rect) + clusters + fans.map { fan in
            // Narrow fan banks alternate labels spanning two columns.
            let extra = fan.rect.width < 26 ? min(16, fan.rect.width) - fan.rect.width/2 : 0
            return fan.rect.insetBy(dx: -extra, dy: 0)
        }
    }
    let leftPins: [CGRect]
    let rightPins: [CGRect]
}

struct HistoryParts: SwiftalView {
    let scene: SwiftalMacSchematic
    let size: Size2D
    var exchange: HistoryPlacement? = nil
    var idPrefix: String? = nil
    var transformPose: (@Sendable (HistoryPart, Rect2D) -> Transform3D)? = nil

    /// Use the component transform for both the recessed vents and the exposed flange contacts.
    static func boardAnchors(for layout: MacAnatomyLayout, in size: CGSize) -> HistoryBoardAnchors {
        let map = layout.transform(in: size)
        var packages: [MetricID: HistoryBoardAnchors.PackageAnchor] = [:]
        for id in MetricID.allCases {
            guard let raw = layout.components[id]?.first else { continue }
            let rect = raw.applying(map)
            let exhaust = Point2D(x: Float(rect.midX), y: Float(rect.minY))
            let terminals: [Point2D]
            if id == .network {
                let inset = min(Float(rect.width) * 0.22, 16)
                terminals = [
                    Point2D(x: Float(rect.midX) - inset, y: Float(rect.maxY) + 2.5),
                    Point2D(x: Float(rect.midX) + inset, y: Float(rect.maxY) + 2.5)
                ]
            } else {
                terminals = [
                    Point2D(x: Float(rect.minX) + 5.5, y: Float(rect.maxY) + 2.5),
                    Point2D(x: Float(rect.maxX) - 5.5, y: Float(rect.maxY) + 2.5)
                ]
            }
            packages[id] = .init(rect: rect, exhaustVent: exhaust, busTerminals: terminals)
        }
        let fans = layout.fans.map { raw in
            let rect = raw.applying(map)
            return HistoryBoardAnchors.FanAnchor(rect: rect, center: Point2D(x: Float(rect.midX), y: Float(rect.midY)))
        }
        var leftPins: [CGRect] = []
        var rightPins: [CGRect] = []
        if let cpu = layout.components[.cpu]?.first?.applying(map),
           let side = layout.components[.memory]?.first?.applying(map) {
            let span = max(1, cpu.minX - side.maxX)
            for i in 0..<8 {
                let y = side.minY + (CGFloat(i) + 0.5) * side.height / 8
                leftPins.append(CGRect(x: side.maxX, y: y, width: span, height: 1.7))
                rightPins.append(CGRect(x: cpu.maxX, y: y, width: span, height: 1.7))
            }
        }
        let clusters = layout.historyBoard?.clusters.map { $0.applying(map) } ?? []
        return HistoryBoardAnchors(packages: packages, clusters: clusters, fans: fans, leftPins: leftPins, rightPins: rightPins)
    }

    var body: some SwiftalView {
        let area = CGSize(width: CGFloat(size.width), height: CGFloat(size.height))
        let board = scene.layout.historyBoard
        let map = scene.layout.transform(in: area)
        return ZStack(alignment: .topLeading) {
            ForEach(board?.parts ?? [], id: \.self) { part in
                HistoryComponent(part: part, scene: scene, size: size, map: map,
                                 exchange: exchange, idPrefix: idPrefix, transformPose: transformPose)
            }
        }.frame(width: size.width, height: size.height)
    }
}

private struct HistoryComponent: SwiftalView {
    let part: HistoryPart
    let scene: SwiftalMacSchematic
    let size: Size2D
    let map: CGAffineTransform
    let exchange: HistoryPlacement?
    let idPrefix: String?
    let transformPose: (@Sendable (HistoryPart, Rect2D) -> Transform3D)?

    var id: String { (idPrefix ?? (exchange == nil ? "history." : "dem.update.")) + part.key }

    func package(_ key: MetricID) -> CGRect {
        scene.layout.components[key]?.first?.applying(map) ?? .zero
    }

    var box: CGRect {
        switch part {
        case .chip(let key): return package(key)
        case .socket: return package(.cpu).union(package(.gpu))
        case .fan(let i): return scene.layout.fans[i].applying(map)
        case .cluster(let i): return scene.layout.historyBoard?.clusters[i].applying(map) ?? .zero
        case .pin(let i):
            let cpu = package(.cpu), side = package(.memory)
            let y = side.minY + (CGFloat(i % 8) + 0.5) * side.height / 8
            return CGRect(x: i < 8 ? side.maxX : cpu.maxX, y: y, width: cpu.minX - side.maxX, height: 1.7)
        }
    }

    var body: some SwiftalView {
        let face = Rect2D(box)
        let needle = bourdonNeedleOverlay()
        let content = ZStack(alignment: .topLeading) {
            Scene3D(id: id) { frame in
                solid(Rect2D(x: face.x + frame.x, y: face.y + frame.y, width: face.width, height: face.height))
            }.frame(width: size.width, height: size.height)
            switch part {
            case .pin, .socket: EmptyView()
            default:
                // Live rapidly fluctuating board telemetry uses analog Bourdon gauges, glass
                // mercury sight-tubes, and fixed engraved tabular faces rather than unidirectional flaps.
                HistoryCounter(id: part.key, size: size, exposed: false, mechanical: false) { legends(&$0) }
            }
            if let needle { needle }
        }.frame(width: size.width, height: size.height)
        if case .socket = part, exchange == nil, transformPose == nil { return AnySwiftalView(content) }
        let pose = transformPose?(part, face) ?? exchange?.transform(part, face) ?? .identity
        return AnySwiftalView(Surface3D(id: id + ".mount", transform: pose) { content }
            .frame(width: size.width, height: size.height))
    }

    /// Independent GPU-rotated Bourdon pointer needle for CPU, GPU, and BAT/PWR pressure gauges.
    /// `HistoryDrive` detects changes to `rotationEuler.z` and applies damped spring overshoot +
    /// high-load harmonic micro-jitter with zero layout passes and zero main-thread timers.
    private func bourdonNeedleOverlay() -> AnySwiftalView? {
        guard case let .chip(key) = part,
              let dial = SwiftalMacSchematic.bourdonDialGeometry(in: box, id: key),
              let metric = scene.readings.components[key] else { return nil }
        let level = Float(min(1, max(0, metric.available ? (metric.fraction ?? 0) : 0)))
        let fault = scene.readings.faults[key] ?? .none
        let hot = fault != .none || level >= (key == .battery ? 0.92 : 0.78)
        let angle = key == .cpu ? HistoryCPUEngine.boardAngle(level) : HistoryFoundry.bourdonAngle(fraction: level)
        let anchor = SIMD3(dial.center.x / max(1, size.width), dial.center.y / max(1, size.height), 0)
        let needleID = (idPrefix ?? "dem.") + "bourdon.\(key.rawValue)" + (hot ? ".hot" : "")
        let settleID = needleID + ".settle"
        return AnySwiftalView(
            Surface3D(id: settleID, transform: Transform3D(translation: SIMD3(0, 0, 1.2), anchor: anchor)) {
                Surface3D(id: needleID, transform: Transform3D(rotationEuler: SIMD3(0, 0, angle), anchor: anchor)) {
                    Canvas(size: size) { f, out in
                        let c = Point2D(x: f.x + dial.center.x, y: f.y + dial.center.y)
                        // Drawn at 12 o'clock (`angle = 0`); Surface3D rotates it cleanly on the GPU.
                        HistoryFoundry.bourdonNeedle(&out, center: c, radius: dial.radius, angle: 0, hot: hot)
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        )
    }

    private func solid(_ box: Rect2D) -> Mesh3D {
        var mesh = Mesh3D()
        let rail = HistorySheet.rule, steel = HistorySheet.detail
        switch part {
        case .socket:
            if exchange != nil {
                // Contacts stay on the recessed socket as each die lifts away.
                let d = min(box.width, box.height)
                let bed = Rect2D(x: box.midX-d/2, y: box.midY-d/2, width: d, height: d)
                mesh.block(bed, cut: d*0.19, bottom: -17, top: -13, face: HistoryMechanism.bronze,
                           wall: steel, rim: HistoryMechanism.brass)
                mesh.block(bed.expanded(-2), cut: d*0.18, bottom: -14, top: -12,
                           face: HistoryMechanism.enamel, wall: rail, rim: rail)
                let pitch = d/10
                for i in -3...3 {
                    for j in -3...3 where abs(i)+abs(j) <= 5 {
                        let pin = Rect2D(x: box.midX+(Float(i)-0.2)*pitch, y: box.midY+(Float(j)-0.2)*pitch,
                                         width: pitch*0.4, height: pitch*0.4)
                        mesh.append(.extrudedDie(rect: pin, baseZ: -12, height: 1,
                                                 topColor: HistoryMechanism.brass, sideColor: steel))
                    }
                }
                break
            }
            // The support lies inside the two die footprints.
            for id in [MetricID.cpu, .gpu] {
                let r = Rect2D(package(id))
                let inner = Rect2D(x: box.x, y: box.y + r.y - Float(self.box.minY), width: r.width, height: r.height)
                mesh.block(inner, cut: 4, bottom: -16, top: -12, face: steel, wall: steel, rim: rail)
                mesh.block(inner.expanded(-6), cut: 2, bottom: -20, top: -16, face: steel, wall: steel, rim: rail)
            }
        case .chip(let key):
            let reading = scene.readings.components[key]
            let active = key == scene.selection
            let load = Double(min(1, max(0, reading?.available == true ? (reading?.fraction ?? 0) : 0)))
            let drive = key == .battery ? HistoryPhysicalLoad.powerFraction(scene.readings.systemWatts) : load
            let heat = HistoryPhysicalLoad.effectiveHeat(sensorHeat: scene.readings.componentHeat(key), load: drive)
            let hot = (scene.readings.faults[key] ?? .none) != .none || load >= 0.80 || heat >= 0.65
            let temper = HistoryPhysicalLoad.temperColor(heat: heat, highContrast: scene.options.increaseContrast)
            let accent = active ? HistoryFoundry.amber
                : (hot ? temper : HistoryFoundry.verdigrisBright)
            let side = active ? HistoryFoundry.amberWarm : temper
            let fill = active ? RGB(hex: 0x361E16).rgba : HistoryFoundry.sootCharcoal
            mesh.block(box.expanded(2), cut: 4, bottom: -12, top: -8, face: HistoryFoundry.castIron, wall: HistoryFoundry.rivetShadow, rim: temper)
            mesh.block(box, cut: 3, bottom: -8, top: -0.35, face: fill, wall: side, rim: side)
            let level = Float(min(1, max(0, reading?.fraction ?? 0)))
            if level > 0, reading?.available == true {
                let band = Rect2D(x: box.x + 5, y: box.maxY - 0.6, width: (box.width - 10)*level, height: 1.2)
                mesh.append(.extrudedDie(rect: band, baseZ: -7, height: 4,
                                         topColor: accent, sideColor: accent, emissive: 0.85))
            }
        case .fan:
            let d = min(box.width, box.height)
            let mount = Rect2D(x: box.midX - d/2, y: box.midY - d/2, width: d, height: d)
            mesh.block(mount, cut: d*0.24, bottom: -18, top: -0.4, face: HistoryFoundry.castIron, wall: HistoryFoundry.rivetShadow, rim: HistoryFoundry.brass)
        case .pin(let i):
            mesh.append(.extrudedDie(rect: box, baseZ: -11.8, height: 2.3,
                                     topColor: i.isMultiple(of: 2) ? HistoryFoundry.copper : HistoryFoundry.brass, sideColor: HistoryFoundry.castIron))
        case .cluster:
            let meter = Rect2D(x: box.x-1, y: box.y+1, width: box.width+2, height: box.height-2)
            mesh.block(meter, cut: 3, bottom: -6, top: -0.5, face: HistoryFoundry.sootCharcoal, wall: HistoryFoundry.castIron, rim: HistoryFoundry.brass)
        }
        return mesh
    }

    private func legends(_ out: inout PrimitiveEmitter) {
        switch part {
        case .chip(let key):
            let hasGPUNeedle = SwiftalMacSchematic.bourdonDialGeometry(in: box, id: key) != nil
            scene.packages(&out, transform: map, miniature: false, scale: 1, only: key, drawNeedles: !hasGPUNeedle)
        case .fan(let i):
            scene.fanAssembly(&out, box.insetBy(dx: 2, dy: 2), index: i, scale: 1)
        case .cluster(let i):
            if let board = scene.layout.historyBoard {
                scene.clusterMeters(&out, board: board, transform: map, only: i, traces: exchange == nil)
            }
        case .socket, .pin: break
        }
    }
}
