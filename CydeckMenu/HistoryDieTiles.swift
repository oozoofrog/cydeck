import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// `B2`: the six live die tiles below the rotors. They show readings and hold no controls.
/// Each tile holds the machine that does what its metric does:
/// - CPU computes: the stepped drum of a calculator (`HistoryCalculator`).
/// - GPU makes images: a magic lantern (`HistoryLantern`).
/// - MEM remembers: the cam stack of an automaton (`HistoryCamStack`).
/// - SSD stores: a cabinet of drawers (`HistoryCabinet`).
/// - NET sends and receives: a pneumatic post (`HistoryPost`).
/// - PWR supplies power: a steam engine (`HistoryEngine`), or the mainspring of a battery (`HistoryFusee`).
struct HistoryDieTiles {
    let board: HistoryBoard
    let readings: CutawayReadings
    let options: DisplayOptions
    let trains: HistoryTrains
    /// Text of each figure, and the change that its wheels show.
    let figures: [String: HistoryFigures.Figure]
    let turns: HistoryFigures
    /// Gait of the rear train, which also fills the open-worked tiles.
    let gait: HistoryPace.Gait
    /// Memory pressure and network rates on `0...1`. `nil` when the sample does not carry them.
    let pressure: Double?
    let inlet: Float?
    let outlet: Float?

    init(board: HistoryBoard, readings: CutawayReadings, sample: Snapshot?, options: DisplayOptions,
         trains: HistoryTrains, turns: HistoryFigures = .init(), gait: HistoryPace.Gait) {
        self.board = board
        self.trains = trains
        self.turns = turns
        figures = HistoryFigures.current(readings, sample)
        self.gait = gait
        self.readings = readings
        self.options = options
        let levels = ["normal": 0, "warning": 0.5, "critical": 1.0]
        pressure = sample.flatMap { $0.isAvailable("memoryPressure") ? levels[$0.memory.pressure] : nil }
        func lift(_ rate: Double?) -> Float? {
            guard let rate, rate.isFinite, rate >= 0 else { return nil }
            return HistoryPost.level(rate)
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
        // The tile shows the temperature only as mercury.
        let heat = temperature(id).map { [String(format: "%.0f°C", $0)] } ?? []
        return ([label.tag, label.name, metric.reading] + heat + status).filter { !$0.isEmpty }.joined(separator: ", ")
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
            let accent = isHot(id) || heat >= 0.65 ? temper : F.verdigrisBright
            // The SSD tile speaks of the room that is left.
            let band = Rect2D(x: box.x + 5, y: box.maxY - 0.6, width: (box.width - 10) * (id == .disk ? 1 - load : load), height: 1.2)
            mesh.append(.extrudedDie(rect: band, baseZ: -7, height: 4, topColor: accent, sideColor: accent, emissive: 0.85))
        }
        return mesh.bakedLight()
    }

    private func fault(_ id: MetricID) -> ComponentFault { readings.faults[id] ?? .none }

    private func temperature(_ id: MetricID) -> Double? {
        switch id {
        case .cpu: readings.cpuTempCelsius
        case .gpu: readings.gpuTempCelsius
        case .disk: readings.ssdTempCelsius
        default: nil
        }
    }

    private func level(_ id: MetricID) -> Float {
        guard let metric = readings.components[id], metric.available else { return 0 }
        return Float(min(1, max(0, metric.fraction ?? 0)))
    }

    /// A full battery is no danger, so only a fault heats it.
    private func isHot(_ id: MetricID) -> Bool {
        fault(id) != .none || (id == .battery ? !readings.hasBattery && level(id) >= 0.92 : level(id) >= 0.78)
    }

    // MARK: - Mechanisms

    private func work(_ id: MetricID) -> (any HistoryWork)? {
        guard let frame = board.packages[id].map(Rect2D.init), let metric = readings.components[id] else { return nil }
        let level = level(id), hot = isHot(id), known = metric.available ? metric.fraction.map { Float($0) } : nil
        func rear(_ teeth: Int) -> GPURotor { trains.rotor(.rear, teeth: teeth) }
        let blurred = gait == .runaway
        switch id {
        case .cpu: return HistoryCalculator(frame: frame, level: level, hot: hot, rotor: trains.drum, blurred: blurred)
        case .gpu: return HistoryLantern(frame: frame, level: level, hot: hot, contrast: options.increaseContrast)
        case .memory: return HistoryCamStack(frame: frame, level: level, hot: hot, pressure: pressure, rotor: rear(24))
        case .disk: return HistoryCabinet(frame: frame, level: known, hot: hot, active: readings.diskThroughputActive, still: options.still)
        case .network: return HistoryPost(frame: frame, inlet: inlet, outlet: outlet, still: options.still, belts: trains.mail)
        case .battery:
            return readings.hasBattery
                ? HistoryFusee(frame: frame, level: level, hot: hot, rotor: rear(HistoryFusee.wheelTeeth), blurred: blurred)
                : HistoryEngine(frame: frame, level: known, hot: hot, rotor: trains.engine)
        }
    }

    /// The parts of the mechanisms that stand above the faces.
    var works: some SwiftalView {
        HistoryPartLayers(parts: MetricID.allCases.compactMap(work).flatMap(\.parts) + MetricID.allCases.flatMap(registers).flatMap(\.parts), still: options.still)
    }

    // MARK: - Faces

    func face(_ out: inout PrimitiveEmitter, _ id: MetricID) {
        guard let work = work(id) else { return }
        let r = work.frame
        let hot = isHot(id)
        F.rivetedPlate(&out, r, cut: 3, rim: hot ? F.rustRed : F.brass, doubleHairline: false, rivets: false)
        if !options.increaseContrast {
            opening(&out, id, r)
            furnace(&out, id, r)
        }
        work.drawBase(&out)

        let tag = switch id {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .disk: "SSD"
        case .network: "NET"
        case .battery: readings.hasBattery ? "BAT" : "PWR"
        }
        let temperature = temperature(id)
        let title = tag + (fault(id) == .none ? "" : "!")
        let accent = options.increaseContrast || hot ? F.ivory : F.verdigrisBright

        func line(_ text: String, _ x: Float, _ y: Float, _ w: Float, _ h: Float, _ size: Float,
                  _ color: ColorRGBA, _ alignment: TextAlignment = .center, serif: Bool = false) {
            out.sheetText(text, Rect2D(x: x, y: y, width: w, height: h), serif ? F.displayFont(size) : F.instrumentFont(size), color, alignment: alignment)
        }

        /// The mercury alone shows the temperature.
        func heat(_ box: Rect2D) {
            guard let temperature else { return }
            F.thermometer(&out, Rect2D(x: box.x, y: box.midY - 2.2, width: box.width, height: 4.4), celsius: temperature)
        }

        switch work {
        case let work as HistoryCalculator:
            line(title, work.labels.title.x, work.labels.title.y, work.labels.title.width, work.labels.title.height, 8, accent, .leading, serif: true)
            heat(work.labels.temperature)
        case let work as HistoryLantern:
            let s = work.screen
            line(title, s.x + 1.5, s.maxY - 14, 28, 9, 8, accent, .leading, serif: true)
            heat(Rect2D(x: s.x + 2, y: s.maxY - 4.8, width: s.width - 4, height: 5))
        case is HistoryPost:
            line(title, r.x + 2.5, r.midY - 5.5, HistoryPost.width - 2, 11, 8, F.steamBright, serif: true)
        case is HistoryCabinet:
            line(title, r.x + 4, r.maxY - HistoryCabinet.textHeight, 18, 9, 8, accent, .leading, serif: true)
            heat(Rect2D(x: r.x + 6, y: r.maxY - 8.6, width: r.width - 12, height: 5))
        case is HistoryCamStack:
            line(title, r.x + 4, r.maxY - HistoryCamStack.textHeight, 23, 10, 8, accent, .leading, serif: true)
        default:
            let x = r.x + (readings.hasBattery ? HistoryFusee.width : HistoryEngine.width)
            line(title, x - 1, r.midY - 10, r.maxX - x - 1, 10, 8, accent, serif: true)
        }
        for register in registers(id) { register.draw(&out) }
    }

    /// The figures of one tile on their number wheels. A still board prints them.
    private func registers(_ id: MetricID) -> [HistoryRegister] {
        guard let work = work(id) else { return [] }
        let r = work.frame, hot = isHot(id)
        func register(_ box: Rect2D, _ size: Float, _ color: ColorRGBA? = nil, _ alignment: TextAlignment = .center, row: Int = 0) -> [HistoryRegister] {
            let key = HistoryFigures.key(id, row)
            guard let figure = figures[key] else { return [] }
            return [HistoryRegister(key, figure.text, box, size: size, color: options.increaseContrast ? F.ivory : color ?? F.parchment, alignment: alignment, turn: options.still ? nil : turns.turns[key])]
        }
        switch work {
        case let work as HistoryCalculator: return register(work.labels.value, 7.5, nil, .trailing)
        case let work as HistoryLantern:
            let s = work.screen
            return register(Rect2D(x: s.maxX - 21, y: s.maxY - 13.4, width: 19, height: 8), 7, nil, .trailing)
        case let work as HistoryPost:
            return register(work.row(0).register, 7, F.steamBright, .trailing) + register(work.row(1).register, 7, nil, .trailing, row: 1)
        case is HistoryCabinet: return register(Rect2D(x: r.x + 21, y: r.maxY - HistoryCabinet.textHeight + 0.6, width: r.width - 25, height: 8), 7, nil, .trailing)
        case is HistoryCamStack: return register(Rect2D(x: r.x + 25, y: r.maxY - HistoryCamStack.textHeight + 0.6, width: r.width - 29, height: 9), 7.5, nil, .trailing)
        default:
            let x = r.x + (readings.hasBattery ? HistoryFusee.width : HistoryEngine.width)
            return register(Rect2D(x: x - 1, y: r.midY + 1, width: r.maxX - x - 1, height: 9), 7.5)
        }
    }

    /// Fire under the works. It climbs and glows with the load of the tile. What is stored is no load, so the SSD and
    /// the battery have none, and the network shows its load in the tubes.
    private func furnace(_ out: inout PrimitiveEmitter, _ id: MetricID, _ rect: Rect2D) {
        let load = level(id), well = rect.expanded(-HistoryCaliber.wellInset)
        guard load > 0, [.cpu, .gpu, .memory].contains(id) || id == .battery && !readings.hasBattery else { return }
        let height = well.height * (0.3 + 0.7 * load), color = F.glow(load)
        out.linearGradient(Rect2D(x: well.x, y: well.maxY - height, width: well.width, height: height), startColor: color.opacity(0), endColor: color.opacity(0.75 * load),
                           angleRadians: .pi / 2, cornerRadius: 3)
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
}
