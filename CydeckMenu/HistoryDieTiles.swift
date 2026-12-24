import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// `B2`: the six live die tiles below the rotors. They show readings and hold no controls.
/// - CPU: spring barrel, chain and fusee behind an enamel dial (`HistoryFusee`).
/// - GPU / BAT: pressure dial with a GPU needle and an engraved readout.
/// - MEM: vertical glass sight-tube. SSD: sight-tube with a recessed unit shutter.
/// - NET: both measured rates with independent flow bars.
struct HistoryDieTiles {
    let board: HistoryBoard
    let readings: CutawayReadings
    let options: DisplayOptions
    let trains: HistoryTrains
    /// Gait of the rear train, which also fills the open-worked tiles.
    let gait: HistoryPace.Gait
    /// Memory pressure and network rates on `0...1`. `nil` when the sample does not carry them.
    let pressure: Double?
    let inlet: Float?
    let outlet: Float?

    init(board: HistoryBoard, readings: CutawayReadings, sample: Snapshot?, options: DisplayOptions,
         trains: HistoryTrains, gait: HistoryPace.Gait) {
        self.board = board
        self.trains = trains
        self.gait = gait
        self.readings = readings
        self.options = options
        let levels = ["normal": 0, "warning": 0.5, "critical": 1.0]
        pressure = sample.flatMap { $0.isAvailable("memoryPressure") ? levels[$0.memory.pressure] : nil }
        func lift(_ rate: Double?) -> Float? {
            guard let rate, rate.isFinite, rate >= 0 else { return nil }
            return Float(min(1, log1p(rate / 1024) / log1p(SystemStrain.saturatedNetworkBytesPerSecond / 1024)))
        }
        let network = sample?.isAvailable("network") == true ? sample?.network : nil
        inlet = lift(network?.receivedBytesPerSecond)
        outlet = lift(network?.sentBytesPerSecond)
    }

    func spokenReading(_ id: MetricID, _ data: PanelData) -> String {
        let label = data.label(id)
        guard let metric = readings.components[id], metric.available else {
            return [label.tag, label.name, L10n.text("metric.unavailable")].joined(separator: ", ")
        }
        let status = [data.slotFault(id).label] + data.strain.causes(for: id).map(\.text)
        return ([label.tag, label.name, metric.reading] + status).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: - Solids

    func solids(at frame: Rect2D) -> Mesh3D {
        var mesh = Mesh3D()
        func place(_ rect: CGRect) -> Rect2D {
            Rect2D(x: frame.x + Float(rect.minX), y: frame.y + Float(rect.minY), width: Float(rect.width), height: Float(rect.height))
        }
        // The recessed support lies inside the CPU and GPU footprints. It shows when the board tilts.
        for box in [MetricID.cpu, .gpu].compactMap({ board.packages[$0].map(place) }) {
            let steel = F.castIron, rail = F.brass
            mesh.block(box, cut: 4, bottom: -34, top: -30, face: steel, wall: steel, rim: rail)
            mesh.block(box.expanded(-6), cut: 2, bottom: -38, top: -34, face: steel, wall: steel, rim: rail)
        }
        for (i, pin) in (board.pins(left: true) + board.pins(left: false)).enumerated() {
            mesh.append(.extrudedDie(rect: place(pin), baseZ: -11.8, height: 2.3,
                                     topColor: i.isMultiple(of: 2) ? F.copper : F.brass, sideColor: F.castIron))
        }
        for id in MetricID.allCases {
            guard let box = board.packages[id].map(place) else { continue }
            let load = level(id)
            let heat = HistoryPhysicalLoad.effectiveHeat(sensorHeat: readings.componentHeat(id),
                                                         load: HistoryPhysicalLoad.drive(id, readings))
            let temper = HistoryPhysicalLoad.temperColor(heat: heat, highContrast: options.increaseContrast)
            mesh.block(box.expanded(2), cut: 4, bottom: -30, top: -8, face: F.castIron, wall: F.rivetShadow, rim: temper)
            mesh.block(box, cut: 3, bottom: -8, top: -0.35, face: F.sootCharcoal, wall: temper, rim: temper)
            guard load > 0 else { continue }
            let accent = fault(id) != .none || load >= 0.80 || heat >= 0.65 ? temper : F.verdigrisBright
            let band = Rect2D(x: box.x + 5, y: box.maxY - 0.6, width: (box.width - 10) * load, height: 1.2)
            mesh.append(.extrudedDie(rect: band, baseZ: -7, height: 4, topColor: accent, sideColor: accent, emissive: 0.85))
        }
        return mesh.bakedLight()
    }

    private func fault(_ id: MetricID) -> ComponentFault { readings.faults[id] ?? .none }

    private func level(_ id: MetricID) -> Float {
        guard let metric = readings.components[id], metric.available else { return 0 }
        return Float(min(1, max(0, metric.fraction ?? 0)))
    }

    // MARK: - Needles

    private struct Dial { let center: Point2D, radius: Float, angle: Float }

    /// Only the pressure gauges and the CPU dial have a needle. A tile too small for a dial prints its reading alone.
    private func dial(_ id: MetricID) -> Dial? {
        guard let r = board.packages[id].map(Rect2D.init) else { return nil }
        switch id {
        case .cpu:
            guard let face = fusee?.dial else { return nil }
            return Dial(center: face.center, radius: face.radius, angle: HistoryFusee.angle(level(id)))
        case .gpu, .battery:
            let radius = min(r.height * 0.39, min(r.width * 0.17, 13.5))
            guard radius >= 9 else { return nil }
            return Dial(center: Point2D(x: r.x + radius + 4, y: r.midY), radius: radius, angle: F.bourdonAngle(fraction: level(id)))
        default: return nil
        }
    }

    private func isHot(_ id: MetricID) -> Bool { fault(id) != .none || level(id) >= (id == .battery ? 0.92 : 0.78) }

    /// Each needle turns in its own layer, inside a second layer that carries the overshoot. `HistoryNeedleDrive`
    /// moves both on the GPU. A still board prints the needles in `face(_:_:)` and `movement` instead.
    var needles: some SwiftalView {
        let size = HistoryBoard.size
        return ZStack(alignment: .topLeading) {
            ForEach(MetricID.allCases.filter { dial($0) != nil }, id: \.self) { id in
                needle(id, dial(id)!)
            }
        }.frame(width: size.width, height: size.height)
    }

    private func needle(_ id: MetricID, _ dial: Dial) -> some SwiftalView {
        let size = HistoryBoard.size, hot = isHot(id)
        let anchor = SIMD3(dial.center.x / size.width, dial.center.y / size.height, 0)
        let key = HistoryNeedleDrive.prefix + id.rawValue + (hot ? HistoryNeedleDrive.hot : "")
        let fusee = id == .cpu ? fusee : nil, height = (fusee == nil ? 0 : HistoryFusee.dialHeight) + 1.2
        return Surface3D(id: key + HistoryNeedleDrive.settle, transform: Transform3D(translation: SIMD3(0, 0, height), anchor: anchor)) {
            Surface3D(id: key, transform: Transform3D(rotationEuler: SIMD3(0, 0, dial.angle), anchor: anchor)) {
                // Drawn at 12 o'clock. The layer turns it.
                Canvas(size: size) { f, out in
                    if let fusee {
                        var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
                        fusee.drawHand(&local, angle: 0)
                        return out.emitTranslated(local, dx: f.x, dy: f.y)
                    }
                    F.bourdonNeedle(&out, center: Point2D(x: f.x + dial.center.x, y: f.y + dial.center.y),
                                    radius: dial.radius, angle: 0, hot: hot)
                }
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - Faces

    func face(_ out: inout PrimitiveEmitter, _ id: MetricID) {
        guard let r = board.packages[id], let metric = readings.components[id] else { return }
        let fault = fault(id), level = Float(min(1, max(0, metric.fraction ?? 0)))
        F.rivetedPlate(&out, Rect2D(r), cut: 3, rim: fault != .none || level >= 0.80 ? F.rustRed : F.brass,
                       doubleHairline: false, rivets: id != .cpu && r.width >= 42 && r.height >= 28, rivetInset: 2.6, rivetRadius: 1.15)
        if !options.increaseContrast { opening(&out, id, Rect2D(r)) }
        let tag: String, temperature: Double?
        switch id {
        case .cpu: (tag, temperature) = ("CPU", readings.cpuTempCelsius)
        case .gpu: (tag, temperature) = ("GPU", readings.gpuTempCelsius)
        case .memory: (tag, temperature) = ("MEM", nil)
        case .disk: (tag, temperature) = ("SSD", readings.ssdTempCelsius)
        case .network: (tag, temperature) = ("NET", nil)
        case .battery: (tag, temperature) = (readings.hasBattery ? "BAT" : "PWR", nil)
        }
        let title = tag + (fault == .none ? "" : "!")
        let value = metric.available ? (metric.compactReading ?? metric.reading) : "—"
        let temp = temperature.map { String(format: "%.0f°C", $0) }
        let hot = fault != .none || level >= 0.78
        let accent = options.increaseContrast ? F.ivory : hot ? F.rustBright : F.verdigrisBright

        func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ size: Float,
                  _ color: ColorRGBA, _ alignment: TextAlignment = .center, serif: Bool = false) {
            // `sheetText` keeps 2 pt free. The plate already holds that margin, so 1 pt is enough here.
            out.sheetText(text, Rect2D(CGRect(x: x, y: y, width: w, height: h).insetBy(dx: alignment == .center ? -0.5 : 0, dy: 0)),
                          serif ? F.displayFont(size) : F.instrumentFont(size), color, alignment: alignment)
        }

        switch id {
        case .cpu:
            guard let fusee else { return }
            fusee.drawConsoles(&out)
            fusee.drawPlates(&out)
            out.sheetText(title, fusee.title, F.displayFont(9), F.ivory, alignment: .center)
            out.sheetText(value, fusee.value, F.instrumentFont(10), hot ? F.amber : F.ivory, alignment: .center)
        case .network:
            let rates = metric.available ? metric.reading.split(separator: "\n") : []
            guard rates.count == 2 else {
                let w = min(26, r.width * 0.39)
                line(title, r.minX + 4, r.midY - 7, w, 14, 10.5, accent, serif: true)
                line(value, r.minX + 5 + w, r.midY - 10, r.width - 10 - w, 20, 11.5, F.ivory, .trailing)
                return
            }
            let tagWidth: CGFloat = 26, x = r.minX + tagWidth + 5, barWidth = Float(tagWidth) - 4
            line(title, r.minX + 3, r.midY - 9, tagWidth, 12, 10, F.steamBright, serif: true)
            for (y, flow, color) in [(Float(4), inlet, F.steamBright), (8, outlet, F.amber)] {
                let bar = Rect2D(x: Float(r.minX) + 4, y: Float(r.midY) + y, width: barWidth, height: 2.5)
                out.roundedRect(bar, fill: F.castIron)
                out.roundedRect(Rect2D(x: bar.x, y: bar.y, width: barWidth * min(1, max(0.08, flow ?? 0)), height: 2.5), fill: color)
            }
            out.line(from: Point2D(x: Float(x), y: Float(r.midY)), to: Point2D(x: Float(r.maxX) - 3, y: Float(r.midY)),
                     color: F.brass.opacity(0.42), width: 0.7, glow: 0)
            for (i, rate) in rates.enumerated() {
                line(rate.replacingOccurrences(of: " ", with: ""), x, r.midY + (i == 0 ? -14 : 1), r.maxX - x - 5, 13, 10.5,
                     i == 0 ? F.steamBright : F.ivory, .trailing)
            }
        case .disk where metric.available && value.contains(" "):
            // The recessed unit shutter keeps the digit baseline fixed.
            let parts = value.split(separator: " ", maxSplits: 1).map(String.init)
            let top = r.midY - (temp == nil ? 22 : 28), x = r.minX + 3, w = r.width - 12
            line(title, x, top, w, 13, 10, accent, serif: true)
            line(parts[0], x, top + 13, w, 17, 13.5, F.ivory)
            F.unitShutter(&out, Rect2D(x: Float(x) + 3, y: Float(top) + 31, width: Float(w) - 6, height: 12))
            line(parts[1], x, top + 31, w, 12, 9.5, F.parchment)
            if let temp { line(temp, x, top + 44, w, 12, 9.5, F.amberWarm) }
            F.mercuryTube(&out, rect: Rect2D(x: Float(r.maxX) - 8, y: Float(r.minY) + 7, width: 6, height: Float(r.height) - 14),
                          fraction: level, fluidColor: hot ? F.rustBright : F.brassBright,
                          vertical: true, contrast: options.increaseContrast)
        case .memory, .disk:
            let fluid = fault == .critical ? F.rustBright : fault == .warning || level >= 0.72 ? F.amber : F.verdigrisBright
            F.mercuryTube(&out, rect: Rect2D(x: Float(r.minX) + 3, y: Float(r.minY) + 7, width: 7, height: Float(r.height) - 14),
                          fraction: level, fluidColor: fluid, vertical: true, contrast: options.increaseContrast)
            let x = r.minX + 12, w = r.maxX - x - 5, shift: CGFloat = temp == nil ? 0 : 6
            line(title, x, r.midY - 16 - shift, w, 13, 10, accent, serif: true)
            line(value, x, r.midY - 2 - shift, w, 18, id == .disk ? 11.5 : 14, F.ivory)
            if let temp { line(temp, x, r.midY + 11, w, 12, 9.5, F.amberWarm) }
        case .gpu, .battery:
            guard let dial = dial(id) else { return }
            F.bourdonDial(&out, center: dial.center, radius: dial.radius, fraction: metric.available ? level : 0,
                          dangerFrom: id == .battery ? 0.92 : 0.78, accent: id == .gpu ? F.steamBright : F.verdigrisBright,
                          contrast: options.increaseContrast, drawNeedle: options.still)
            let left = CGFloat(dial.center.x + dial.radius) + 3, w = r.maxX - left - 5
            let tagWidth = temp == nil ? w : min(24, w * 0.44)
            line(title, left, r.minY + 4, tagWidth, 13, 10, accent, .leading, serif: true)
            if let temp { line(temp, left + tagWidth, r.minY + 4, w - tagWidth, 13, 9.5, F.amberWarm, .trailing) }
            line(value, left, r.midY, w, max(13, r.height * 0.44), 14.5, F.ivory, .trailing)
        }
    }

    /// Cuts the face open over a dark train. Increase Contrast keeps the plain plate.
    private func opening(_ out: inout PrimitiveEmitter, _ id: MetricID, _ rect: Rect2D) {
        let well = rect.expanded(-HistoryCaliber.wellInset), wheels = HistoryCaliber.inner(id, rect)
        var local = PrimitiveEmitter(bounds: out.bounds)
        local.roundedRect(well, fill: F.rivetShadow, cornerRadius: 3)
        for w in wheels { F.wheel(&local, w, rotor: trains.rotor(.rear, teeth: w.teeth, forward: w.forward), blurred: gait == .runaway, gloss: 0) }
        for (color, width) in [(HistoryCaliber.deepEdge, Float(3.4)), (HistoryCaliber.deepStrut, 2.4)] {
            local.path(wheels.map(\.center), color: color, width: width)
        }
        for w in wheels {
            local.circle(.disk(w.center, 2.3), fill: HistoryCaliber.deepEdge)
            local.circle(.disk(w.center, 1.3), fill: HistoryCaliber.deepJewel)
        }
        // The edges of the face throw their shadow into the well.
        let clear = ColorRGBA.black.opacity(0), dark = ColorRGBA.black.opacity(0.8)
        local.linearGradient(Rect2D(x: well.x, y: well.y, width: well.width, height: 9), startColor: dark, endColor: clear, angleRadians: .pi / 2)
        local.linearGradient(Rect2D(x: well.x, y: well.y, width: 6, height: well.height), startColor: dark, endColor: clear)
        for var p in local.primitives {
            p.clipRect = well
            out.emit(p)
        }
        out.roundedRect(well, fill: .clear, cornerRadius: 3, border: F.brassDark.opacity(0.8), borderWidth: 0.7)
    }

    // MARK: - CPU movement

    private var fusee: HistoryFusee? {
        board.packages[.cpu].map { HistoryFusee(Rect2D($0), level: level(.cpu), hot: isHot(.cpu)) }
    }

    /// The parts of the CPU tile that stand above its face, from the drums up to the dial.
    @Swiftal.ViewBuilder
    var movement: some SwiftalView {
        if let fusee {
            let size = HistoryBoard.size, c = fusee.wheelCenter
            let rotor = trains.rotor(.rear, teeth: HistoryFusee.wheelTeeth), blurred = gait == .runaway
            // The great wheel lies flat between the plates.
            part("history.fusee.wheel", Transform3D(translation: SIMD3(0, 0, HistoryFusee.wheelHeight),
                                                    rotationEuler: SIMD3(.pi / 2 - asin(HistoryFusee.sag), 0, 0),
                                                    anchor: SIMD3(c.x / size.width, c.y / size.height, 0))) {
                fusee.drawGreatWheel(&$0, rotor: rotor, blurred: blurred)
            }
            part("history.fusee.drums", Transform3D(translation: SIMD3(0, 0, HistoryFusee.drumHeight))) { fusee.drawDrums(&$0) }
            part(HistoryFusee.chainLayer, Transform3D(translation: SIMD3(0, fusee.chainShift, HistoryFusee.chainHeight))) { fusee.drawChain(&$0) }
            part("history.fusee.dial", Transform3D(translation: SIMD3(0, 0, HistoryFusee.dialHeight))) { [temperature, options] out in
                fusee.drawDial(&out, temperature: temperature)
                if options.still { fusee.drawHand(&out, angle: HistoryFusee.angle(fusee.level)) }
            }
        }
    }

    private var temperature: String { readings.cpuTempCelsius.map { String(format: "%.0f°C", $0) } ?? "—" }

    private func part(_ id: String, _ transform: Transform3D, _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        let size = HistoryBoard.size
        return Surface3D(id: id, transform: transform) {
            Canvas(size: size) { f, out in
                var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
                draw(&local)
                out.emitTranslated(local, dx: f.x, dy: f.y)
            }
        }.frame(width: size.width, height: size.height)
    }
}

/// Moves the `B2` needles on the GPU when a published scene declares a new angle: a sweep, then a damped overshoot.
/// A gauge in its danger zone trembles. Uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryNeedleDrive: @unchecked Sendable {
    static let prefix = "history.needle."
    static let hot = ".hot"
    static let settle = ".settle"
    private static let sweepDuration: Float = 0.22
    private static let settleDuration: Float = 0.14
    private static let tremble: Float = 1.4 * .pi / 180

    private var angles: [String: Float] = [:]
    private var flights: [String: SpatialTransition] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let layers = scene.spatialLayers.filter { $0.id.hasPrefix(Self.prefix) }
        guard !layers.isEmpty else {
            // CFG, CYDECK or a still board: the next needle starts from its own reading.
            (angles, flights) = ([:], [:])
            return []
        }
        let rests = Dictionary(uniqueKeysWithValues: (layers + scene.spatialLayers.filter { $0.id == HistoryFusee.chainLayer }).map { ($0.id, $0.declared) })
        var changes: [SpatialTransition] = []
        // The chain climbs the fusee together with the needle.
        if let chain = rests[HistoryFusee.chainLayer] {
            let y = chain.translation.y
            if let previous = angles.updateValue(y, forKey: HistoryFusee.chainLayer), abs(y - previous) > 0.01 {
                var from = chain
                from.translation.y = flights[HistoryFusee.chainLayer]?.transform(at: now).translation.y ?? previous
                let climb = SpatialTransition(id: HistoryFusee.chainLayer, from: from, to: chain,
                                              timeline: GPUTimeline(startTime: now, duration: Self.sweepDuration, curve: .easeOut))
                flights[HistoryFusee.chainLayer] = climb
                changes.append(climb)
            }
        }
        func turned(_ pose: Transform3D, _ angle: Float) -> Transform3D {
            var pose = pose
            pose.rotationEuler.z = angle
            return pose
        }
        for (id, target) in rests.sorted(by: { $0.key < $1.key }) where id.hasPrefix(Self.prefix) && !id.hasSuffix(Self.settle) {
            let settleID = id + Self.settle
            guard let rest = rests[settleID] else { continue }
            let isHot = id.hasSuffix(Self.hot), gauge = isHot ? String(id.dropLast(Self.hot.count)) : id
            let angle = target.rotationEuler.z, previous = angles.updateValue(angle, forKey: gauge)
            let trembles = flights[settleID]?.timeline.repeats == true
            if let previous, abs(angle - previous) > 0.004 {
                // Continue from the displayed angle, also when the gauge has just changed to its hot layer.
                let current = flights[gauge]?.transform(at: now).rotationEuler.z ?? previous
                let overshoot = min(0.14, max(-0.14, (angle - current) * 0.12))
                changes.append(.init(id: id, from: turned(target, current), to: target,
                                     timeline: GPUTimeline(startTime: now, duration: Self.sweepDuration, curve: .easeOut)))
                changes.append(.init(id: settleID, from: turned(rest, overshoot), to: rest,
                                     timeline: GPUTimeline(startTime: now + Double(Self.sweepDuration * 0.72),
                                                           duration: Self.settleDuration, curve: .easeInOut)))
                flights[gauge] = changes[changes.count - 2]
                flights[settleID] = changes[changes.count - 1]
            } else if previous == nil {
                // A layer that returns may still hold its last flight.
                for (layer, pose) in [(id, target), (settleID, rest)] {
                    changes.append(.init(id: layer, from: pose, to: pose,
                                         timeline: GPUTimeline(startTime: now, duration: 0, curve: .linear)))
                }
            } else if isHot, !trembles {
                let flight = SpatialTransition(id: settleID, from: turned(rest, -Self.tremble), to: turned(rest, Self.tremble),
                                               timeline: GPUTimeline(startTime: now, duration: 0.085, curve: .easeInOut, repeats: true))
                changes.append(flight)
                flights[settleID] = flight
            }
        }
        return changes
    }
}
