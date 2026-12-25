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
            let accent = isHot(id) || heat >= 0.65 ? temper : F.verdigrisBright
            // The SSD tile speaks of the room that is left.
            let band = Rect2D(x: box.x + 5, y: box.maxY - 0.6, width: (box.width - 10) * (id == .disk ? 1 - load : load), height: 1.2)
            mesh.append(.extrudedDie(rect: band, baseZ: -7, height: 4, topColor: accent, sideColor: accent, emissive: 0.85))
        }
        return mesh.bakedLight()
    }

    private func fault(_ id: MetricID) -> ComponentFault { readings.faults[id] ?? .none }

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
        case .cpu: return HistoryCalculator(frame: frame, level: level, hot: hot, rotor: rear(HistoryCalculator.pitches), blurred: blurred)
        case .gpu: return HistoryLantern(frame: frame, level: level, hot: hot, contrast: options.increaseContrast)
        case .memory: return HistoryCamStack(frame: frame, level: level, hot: hot, pressure: pressure, rotor: rear(24))
        case .disk: return HistoryCabinet(frame: frame, level: known, hot: hot, active: readings.diskThroughputActive, still: options.still)
        case .network: return HistoryPost(frame: frame, inlet: inlet, outlet: outlet, still: options.still)
        case .battery:
            return readings.hasBattery
                ? HistoryFusee(frame: frame, level: level, hot: hot, rotor: rear(HistoryFusee.wheelTeeth), blurred: blurred)
                : HistoryEngine(frame: frame, level: known, hot: hot, rotor: trains.engine)
        }
    }

    /// The parts of the mechanisms that stand above the faces. A still board has no gliding layer.
    var works: some SwiftalView {
        let size = HistoryBoard.size, still = options.still
        let parts = MetricID.allCases.compactMap(work).flatMap(\.parts) + MetricID.allCases.flatMap(registers).flatMap(\.parts)
        return ZStack(alignment: .topLeading) {
            ForEach(parts, id: \.id) { part in
                Surface3D(id: (part.rolls ? HistoryGlideDrive.roll : part.glides && !still ? HistoryGlideDrive.prefix : "history.part.") + part.id, transform: part.transform) {
                    Canvas(size: size) { f, out in
                        var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
                        part.draw(&local)
                        out.emitTranslated(local, dx: f.x, dy: f.y)
                    }
                }.frame(width: size.width, height: size.height)
            }
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - Faces

    func face(_ out: inout PrimitiveEmitter, _ id: MetricID) {
        guard let work = work(id) else { return }
        let r = work.frame
        let hot = isHot(id)
        F.rivetedPlate(&out, r, cut: 3, rim: hot ? F.rustRed : F.brass, doubleHairline: false, rivets: false)
        if !options.increaseContrast { opening(&out, id, r) }
        work.drawBase(&out)

        let tag: String, temperature: Double?
        switch id {
        case .cpu: (tag, temperature) = ("CPU", readings.cpuTempCelsius)
        case .gpu: (tag, temperature) = ("GPU", readings.gpuTempCelsius)
        case .memory: (tag, temperature) = ("MEM", nil)
        case .disk: (tag, temperature) = ("SSD", readings.ssdTempCelsius)
        case .network: (tag, temperature) = ("NET", nil)
        case .battery: (tag, temperature) = (readings.hasBattery ? "BAT" : "PWR", nil)
        }
        let title = tag + (fault(id) == .none ? "" : "!")
        let temp = temperature.map { String(format: "%.0f°C", $0) }
        let accent = options.increaseContrast ? F.ivory : hot ? F.rustBright : F.verdigrisBright

        func line(_ text: String, _ x: Float, _ y: Float, _ w: Float, _ h: Float, _ size: Float,
                  _ color: ColorRGBA, _ alignment: TextAlignment = .center, serif: Bool = false) {
            out.sheetText(text, Rect2D(x: x, y: y, width: w, height: h), serif ? F.displayFont(size) : F.instrumentFont(size), color, alignment: alignment)
        }

        /// The temperature stands above its thermometer.
        func heat(_ box: Rect2D) {
            guard let temperature, let temp else { return line("—", box.x, box.y, box.width, box.height, 8.5, F.parchment) }
            line(temp, box.x, box.y - 0.9, box.width, box.height - 2.6, 8, F.parchment)
            F.thermometer(&out, Rect2D(x: box.x + 0.4, y: box.maxY - 3.6, width: box.width - 0.8, height: 3.6), celsius: temperature)
        }

        switch work {
        case let work as HistoryCalculator:
            out.sheetText(title, work.labels.title, F.displayFont(9), F.ivory, alignment: .center)
            heat(work.labels.temperature.expanded(-0.8))
        case let work as HistoryLantern:
            let s = work.screen
            line(title, s.x + 1, s.y + 0.5, 27, 11, 9.5, accent, .leading, serif: true)
            if temperature != nil { heat(Rect2D(x: s.maxX - 27.5, y: s.y + 0.8, width: 26, height: 11)) }
        case is HistoryPost:
            line(title, r.x + 4, r.midY - 5.5, HistoryPost.width - 6, 11, 9.5, F.steamBright, serif: true)
        case is HistoryCabinet:
            line(title, r.x + 3, r.maxY - HistoryCabinet.textHeight, r.width - 6, 11, 9.5, accent, serif: true)
            if temperature != nil { heat(Rect2D(x: r.x + 7, y: r.maxY - 14.6, width: r.width - 14, height: 11.4)) }
        case is HistoryCamStack:
            line(title, r.x + 3, r.maxY - HistoryCamStack.textHeight, r.width - 6, 12, 9.5, accent, serif: true)
        default:
            let x = r.x + (readings.hasBattery ? HistoryFusee.width : HistoryEngine.width)
            line(title, x, r.midY - 14.5, r.maxX - x - 3, 12, 9.5, accent, serif: true)
        }
        for register in registers(id) { register.draw(&out) }
    }

    /// The figures of one tile on their number wheels. A still board prints them.
    private func registers(_ id: MetricID) -> [HistoryRegister] {
        guard let work = work(id) else { return [] }
        let r = work.frame, hot = isHot(id)
        func register(_ box: Rect2D, _ size: Float, _ color: ColorRGBA = F.ivory, _ alignment: TextAlignment = .center, row: Int = 0) -> [HistoryRegister] {
            let key = HistoryFigures.key(id, row)
            guard let figure = figures[key] else { return [] }
            return [HistoryRegister(key, figure.text, box, size: size, color: color, alignment: alignment, turn: options.still ? nil : turns.turns[key])]
        }
        switch work {
        case let work as HistoryCalculator: return register(work.labels.value, 10, hot ? F.amber : F.ivory)
        case let work as HistoryLantern:
            let s = work.screen
            return register(Rect2D(x: s.x + 2, y: s.y + 13, width: s.width - 4, height: s.height - 14), 11, F.ivory, .trailing)
        case let work as HistoryPost:
            return register(work.row(0).register, 10, F.steamBright, .trailing) + register(work.row(1).register, 10, F.ivory, .trailing, row: 1)
        case is HistoryCabinet: return register(Rect2D(x: r.x + 3, y: r.maxY - HistoryCabinet.textHeight + 11, width: r.width - 6, height: 11.6), 10.5)
        case is HistoryCamStack: return register(Rect2D(x: r.x + 3, y: r.maxY - HistoryCamStack.textHeight + 12, width: r.width - 6, height: 15), 13.5)
        default:
            let x = r.x + (readings.hasBattery ? HistoryFusee.width : HistoryEngine.width)
            return register(Rect2D(x: x, y: r.midY - 1, width: r.maxX - x - 3, height: 14), 12)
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
}
