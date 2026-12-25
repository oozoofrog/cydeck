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
        let traffic = HistoryPost.traffic(sample)
        (inlet, outlet) = (traffic[0], traffic[1])
    }

    /// Speaks every measurement that the tile shows. One missing sensor hides no other reading.
    func spokenReading(_ id: MetricID, _ data: PanelData) -> String {
        let label = data.label(id), metric = readings.components[id].flatMap { $0.available ? $0 : nil }
        var parts = [label.tag, label.name, metric?.reading ?? L10n.text("metric.unavailable")]
        // The drawers show the used part, and the number the free one.
        if id == .disk, let used = metric?.fraction { parts.append(L10n.text("disk.used", Format.percent(used * 100))) }
        if let celsius = temperature(id) { parts.append(String(format: L10n.text("metric.temp"), celsius)) }
        let causes = data.strain.causes(for: id).map(\.text)
        if metric != nil || !causes.isEmpty { parts.append(data.slotFault(id).label) }
        return (parts + causes).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func temperature(_ id: MetricID) -> Double? {
        switch id {
        case .cpu: readings.cpuTempCelsius
        case .gpu: readings.gpuTempCelsius
        case .disk: readings.ssdTempCelsius
        case .memory, .network, .battery: nil
        }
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
        case .gpu: return HistoryLantern(frame: frame, level: level, hot: hot, lit: options.gutterEffects)
        case .memory: return HistoryCamStack(frame: frame, level: level, hot: hot, pressure: pressure, rotor: rear(24))
        case .disk: return HistoryCabinet(frame: frame, level: known, hot: hot, active: readings.diskThroughputActive, paper: trains.paper)
        case .network: return HistoryPost(frame: frame, inlet: inlet, outlet: outlet, rotors: trains.capsules)
        case .battery:
            return readings.hasBattery
                ? HistoryFusee(frame: frame, level: level, hot: hot, rotor: rear(HistoryFusee.wheelTeeth), blurred: blurred)
                : HistoryEngine(frame: frame, level: known, hot: hot, rotor: trains.engine)
        }
    }

    /// Names the layers of a tile after its place and the presence of its reading. After a change of either, the layers are
    /// new to `HistoryGlideDrive`, so all parts of the tile snap together.
    private func seat(_ id: MetricID) -> String {
        let box = board.packages[id] ?? .zero, known = readings.components[id].map { $0.available && $0.fraction != nil } ?? false
        return "\(Int(box.minY * 10))x\(Int(box.height * 10))\(known ? "" : "-")."
    }

    /// The parts of the mechanisms that stand above the faces. A still board has no gliding layer.
    var works: some SwiftalView {
        let size = HistoryBoard.size, still = options.still
        let parts = MetricID.allCases.flatMap { id in (work(id)?.parts ?? []).map { (id: seat(id) + $0.id, part: $0) } }
        return ZStack(alignment: .topLeading) {
            ForEach(parts, id: \.id) { id, part in
                Surface3D(id: (part.glides && !still ? HistoryGlideDrive.prefix : "history.part.") + id, transform: part.transform) {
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
        guard let r = board.packages[id], let metric = readings.components[id], let work = work(id) else { return }
        let hot = isHot(id)
        F.rivetedPlate(&out, Rect2D(r), cut: 3, rim: hot ? F.rustRed : F.brass, doubleHairline: false, rivets: false)
        if !options.increaseContrast { opening(&out, id, Rect2D(r)) }
        work.drawBase(&out)

        let temperature = temperature(id), tag = switch id {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .disk: "SSD"
        case .network: "NET"
        case .battery: readings.hasBattery ? "BAT" : "PWR"
        }
        let title = tag + (fault(id) == .none ? "" : "!")
        let value = metric.available ? (metric.compactReading ?? metric.reading) : "—"
        let temp = temperature.map { String(format: "%.0f°C", $0) }
        let accent = options.increaseContrast ? F.ivory : hot ? F.rustBright : F.verdigrisBright

        func line(_ text: String, _ x: Float, _ y: Float, _ w: Float, _ h: Float, _ size: Float,
                  _ color: ColorRGBA, _ alignment: TextAlignment = .center, serif: Bool = false) {
            out.sheetText(text, Rect2D(x: x, y: y, width: w, height: h), serif ? F.displayFont(size) : F.instrumentFont(size), color, alignment: alignment)
        }

        /// The temperature stands above its thermometer.
        func heat(_ box: Rect2D, _ size: Float) {
            out.sheetText(temp ?? "—", Rect2D(x: box.x, y: box.y - 0.8, width: box.width, height: box.height - 2), F.instrumentFont(size), F.amberWarm, alignment: .center)
            if let temperature { F.thermometer(&out, Rect2D(x: box.x + 0.6, y: box.maxY - 2, width: box.width - 1.2, height: 1.9), celsius: temperature) }
        }

        let r2 = Rect2D(r)
        switch work {
        case let work as HistoryCalculator:
            let labels = work.labels
            out.sheetText(title, labels.title, F.displayFont(9), F.ivory, alignment: .center)
            F.register(&out, value, labels.value, size: 10, color: hot ? F.amber : F.ivory)
            heat(labels.temperature.expanded(-0.8), 8.5)
        case let work as HistoryLantern:
            let s = work.screen
            line(title, s.x + 1, s.y + 0.5, 27, 11, 9.5, work.title ?? accent, .leading, serif: true)
            if temperature != nil { heat(Rect2D(x: s.maxX - 27, y: s.y + 1, width: 25, height: 11), 8.5) }
            F.register(&out, value, Rect2D(x: s.x + 2, y: s.y + 13, width: s.width - 4, height: s.height - 14), size: 11, color: F.ivory, alignment: .trailing)
        case let work as HistoryPost:
            line(title, r2.x + 4, r2.midY - 5.5, HistoryPost.width - 6, 11, 9.5, F.steamBright, serif: true)
            let rates = metric.available ? metric.reading.split(separator: "\n") : []
            guard rates.count == 2 else { return F.register(&out, value, work.row(0).register, size: 10, color: F.ivory, alignment: .trailing) }
            for (i, rate) in rates.enumerated() {
                F.register(&out, rate.replacingOccurrences(of: " ", with: ""), work.row(i).register, size: 10,
                           color: i == 0 ? F.steamBright : F.ivory, alignment: .trailing)
            }
        case is HistoryCabinet:
            let y = r2.maxY - HistoryCabinet.textHeight, x = r2.x + 3, w = r2.width - 6
            line(title, x, y, w, 11, 9.5, accent, serif: true)
            F.register(&out, value.replacingOccurrences(of: " ", with: ""), Rect2D(x: x, y: y + 10.8, width: w, height: 11.6), size: 10.5, color: F.ivory)
            if temperature != nil { heat(Rect2D(x: x + 5, y: y + 23.2, width: w - 10, height: 10.8), 8.5) }
        case is HistoryCamStack:
            let y = r2.maxY - HistoryCamStack.textHeight, x = r2.x + 3, w = r2.width - 6
            line(title, x, y, w, 12, 9.5, accent, serif: true)
            F.register(&out, value, Rect2D(x: x, y: y + 12, width: w, height: 15), size: 13.5, color: F.ivory)
        default:
            let x = r2.x + (readings.hasBattery ? HistoryFusee.width : HistoryEngine.width), w = r2.maxX - x - 3
            line(title, x, r2.midY - 14, w, 12, 9.5, accent, serif: true)
            F.register(&out, value, Rect2D(x: x, y: r2.midY - 1, width: w, height: 14), size: 12, color: F.ivory)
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
