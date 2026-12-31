import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// `B2`: the six live die tiles below the rotors. They show readings and hold no controls.
/// Each tile holds the machine that does what its metric does:
/// - CPU computes: the stepped drum of a calculator (`HistoryCalculator`).
/// - GPU makes images: a film projector (`HistoryProjector`).
/// - MEM remembers: the cam stack of an automaton (`HistoryCamStack`).
/// - SSD stores: a crossbar switch (`HistoryCrossbar`).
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

    /// Speaks every measurement that the tile shows. One missing sensor hides no other reading.
    func spokenReading(_ id: MetricID, _ data: PanelData) -> String {
        let label = data.label(id), metric = readings.components[id].flatMap { $0.available ? $0 : nil }
        var parts = [label.tag, label.name, metric?.reading ?? L10n.text("metric.unavailable")]
        // The latches show the used part, and the number the free one.
        if id == .disk, let used = metric?.fraction { parts.append(L10n.text("disk.used", Format.percent(used * 100))) }
        if let celsius = temperature(id) { parts.append(String(format: L10n.text("metric.temp"), celsius)) }
        let causes = data.strain.causes(for: id).map(\.text)
        if metric != nil || !causes.isEmpty { parts.append(data.slotFault(id).label) }
        return (parts + causes).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: - Solids

    func solids(at frame: Rect2D, only ids: [MetricID] = MetricID.allCases) -> Mesh3D {
        var mesh = Mesh3D()
        func place(_ rect: CGRect) -> Rect2D {
            Rect2D(x: frame.x + Float(rect.minX), y: frame.y + Float(rect.minY), width: Float(rect.width), height: Float(rect.height))
        }
        // The recessed support lies inside the CPU and GPU footprints. It shows when the board tilts.
        for box in [MetricID.cpu, .gpu].filter(ids.contains).compactMap({ board.packages[$0].map(place) }) {
            let steel = F.castIron, rail = F.brass
            mesh.block(box, cut: 4, bottom: -34, top: -30, face: steel, wall: steel, rim: rail)
            mesh.block(box.expanded(-6), cut: 2, bottom: -38, top: -34, face: steel, wall: steel, rim: rail)
        }
        // The pins belong to MEM and SSD.
        let pins = (ids.contains(.memory) ? board.pins(left: true) : []) + (ids.contains(.disk) ? board.pins(left: false) : [])
        for (i, pin) in pins.enumerated() {
            mesh.append(.extrudedDie(rect: place(pin), baseZ: -11.8, height: 2.3,
                                     topColor: i.isMultiple(of: 2) ? F.copper : F.brass, sideColor: F.castIron))
        }
        for id in ids {
            guard let box = board.packages[id].map(place) else { continue }
            let load = level(id), heat = heat(id), temper = temper(id)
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

    /// Every reading that the drawings of a tile show.
    func look(_ id: MetricID) -> [Double] {
        let own: [Double] = switch id {
        case .cpu, .gpu: []
        case .memory: [pressure ?? -1]
        case .disk: [Double(readings.diskRead), Double(readings.diskWrite)]
        case .network: [Double(inlet ?? -1), Double(outlet ?? -1)]
        case .battery: [readings.systemWatts ?? -1]
        }
        return [Double(level(id)), heat(id), temperature(id) ?? -1, fault(id) == .none ? 0 : 1, gait == .runaway ? 1 : 0] + own
    }

    private func heat(_ id: MetricID) -> Double {
        HistoryPhysicalLoad.effectiveHeat(sensorHeat: readings.componentHeat(id), load: HistoryPhysicalLoad.drive(id, readings))
    }

    private func temper(_ id: MetricID) -> ColorRGBA { HistoryPhysicalLoad.temperColor(heat: heat(id), highContrast: options.increaseContrast) }

    /// The lit rim of a solid that has another colour in the `new` look. A mesh cannot fade, so while the board eases
    /// this rim fades out over it.
    func drawRim(_ out: inout PrimitiveEmitter, _ id: MetricID, over new: HistoryDieTiles) {
        guard temper(id) != new.temper(id), let box = board.packages[id].map(Rect2D.init) else { return }
        var mesh = Mesh3D()
        mesh.block(box.expanded(2), cut: 4, bottom: -30, top: -8, face: F.castIron, wall: F.rivetShadow, rim: temper(id))
        // The block has 8 vertices for its face, then a wall and a rim of 4 for each side.
        let vertices = mesh.bakedLight().vertices
        for side in 0..<8 {
            let rim = vertices[(12 + 8 * side)...].prefix(4).map(\.position), color = vertices[12 + 8 * side].color
            let (a, b) = ((rim[0] + rim[3]) / 2, (rim[1] + rim[2]) / 2)
            out.line(from: Point2D(x: a.x, y: a.y), to: Point2D(x: b.x, y: b.y), color: ColorRGBA(r: color.x, g: color.y, b: color.z), width: 1.6, glow: 0)
        }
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

    private func work(_ id: MetricID) -> HistoryWork? {
        guard let frame = board.packages[id].map(Rect2D.init), let metric = readings.components[id] else { return nil }
        let level = level(id), hot = isHot(id), known = metric.available ? metric.fraction.map { Float($0) } : nil
        func rear(_ teeth: Int) -> GPURotor { trains.rotor(.rear, teeth: teeth) }
        let blurred = gait == .runaway
        switch id {
        case .cpu: return .calculator(HistoryCalculator(frame: frame, level: level, hot: hot, rotor: trains.drum, blurred: blurred, still: options.still || !metric.available))
        case .gpu: return .projector(HistoryProjector(frame: frame, level: level, hot: hot, contrast: options.increaseContrast, film: trains.film, reels: trains.reels))
        case .memory: return .camStack(HistoryCamStack(frame: frame, level: level, hot: hot, pressure: pressure, rotor: rear(24)))
        case .disk:
            return .crossbar(HistoryCrossbar(frame: frame, level: known, hot: hot, read: readings.diskRead, write: readings.diskWrite,
                                             still: options.still, bars: trains.bars, signals: trains.signals))
        case .network: return .post(HistoryPost(frame: frame, inlet: inlet, outlet: outlet, still: options.still, belts: trains.mail))
        case .battery:
            return readings.hasBattery
                ? .fusee(HistoryFusee(frame: frame, level: level, hot: hot, rotor: rear(HistoryFusee.wheelTeeth), blurred: blurred))
                : .engine(HistoryEngine(frame: frame, level: known, hot: hot, rotor: trains.engine))
        }
    }

    /// Marks gliding layers of a tile whose reading is missing, so coming or going snaps the gauge at once.
    private func tileParts(_ id: MetricID) -> [HistoryPart] {
        guard let parts = work(id)?.parts else { return [] }
        let known = readings.components[id].map { $0.available && $0.fraction != nil } ?? false
        guard !known else { return parts }
        return parts.map { $0.glides ? $0.renamed("-." + $0.id) : $0 }
    }

    /// The parts of the mechanisms that stand above the faces.
    func works(_ ids: [MetricID]) -> [HistoryPart] { ids.flatMap(tileParts) + ids.flatMap(registers).flatMap(\.parts) }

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
        let label = label(work), contrast = options.increaseContrast
        F.ironPlate(&out, label.plates, contrast: contrast)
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

        F.nameplate(&out, title, label.name, alignment: label.alignment, metal: fault(id) != .none ? F.rustBright : hot ? F.copper : F.brass, contrast: contrast)
        // The mercury alone shows the temperature.
        if let box = label.heat, let temperature { F.thermometer(&out, box, celsius: temperature) }
        for register in registers(id) { register.drawWells(&out) }
    }

    /// Layer 2 (`z = HistoryRegister.height`): stationary wheel faces of one tile.
    func drawRegisterDigits(_ out: inout PrimitiveEmitter, _ id: MetricID) {
        for register in registers(id) { register.drawDigits(&out) }
    }

    /// Layer 3 (`z = HistoryRegister.bezelHeight`): cut-out opaque faceplate masks and engraved signs/units of one tile.
    func drawRegisterBezels(_ out: inout PrimitiveEmitter, _ id: MetricID) {
        for register in registers(id) { register.drawBezel(&out, contrast: options.increaseContrast) }
    }

    /// The name of a tile and its number wheels on one iron plate.
    struct Label {
        var plates: [Rect2D]
        var name: Rect2D
        var alignment = TextAlignment.leading
        /// A box for each figure.
        var wheels: [Rect2D]
        var size: Float = 7
        var heat: Rect2D?

        /// Name and wheels side by side.
        static func row(_ plate: Rect2D, name: Float, size: Float = 7.5) -> Label {
            let h = plate.height
            return Label(plates: [plate], name: Rect2D(x: plate.x + 1.4, y: plate.y + 1.2, width: name, height: h - 2.4),
                         wheels: [Rect2D(x: plate.x + 2 + name, y: plate.y + 0.4, width: plate.width - name - 3, height: h - 0.8)], size: size)
        }

        /// The name above the wheels.
        static func column(_ plate: Rect2D, size: Float = 7.5) -> Label {
            Label(plates: [plate], name: Rect2D(x: plate.x + 0.9, y: plate.y + 1.2, width: plate.width - 1.8, height: 8.4), alignment: .center,
                  wheels: [Rect2D(x: plate.x + 1, y: plate.maxY - 10.2, width: plate.width - 2, height: 9.6)], size: size)
        }
        static let columnHeight: Float = 20.4
    }

    func label(_ id: MetricID) -> Label? { work(id).map(label) }

    private func label(_ work: HistoryWork) -> Label {
        let r = work.frame
        /// Column to the right of a machine.
        func side(_ x: Float, y: Float) -> Label { .column(Rect2D(x: r.x + x, y: y, width: r.width - x - 2.4, height: Label.columnHeight)) }
        switch work {
        case let .calculator(work):
            var label = Label.row(work.label, name: 27)
            label.heat = Rect2D(x: r.midX - 14.5, y: work.label.midY - 2.2, width: 29, height: 4.4)
            return label
        case .projector:
            // The thermometer hangs below the plate.
            var label = side(HistoryProjector.width, y: r.midY - Label.columnHeight / 2 - 2.8)
            let plate = label.plates[0]
            label.heat = Rect2D(x: plate.x, y: plate.maxY + 1.8, width: plate.width - 1, height: 4.4)
            return label
        case let .post(work):
            // One casting: a column with the name, and an arm for each direction.
            let column = Rect2D(x: r.x + 2, y: work.row(0).register.y - 1.2, width: HistoryPost.width, height: work.row(1).register.maxY - work.row(0).register.y + 2.4)
            let arms = [0, 1].map { row in Rect2D(x: column.x, y: work.row(row).register.y - 1.2, width: work.row(row).register.maxX + 1.2 - column.x, height: work.row(row).register.height + 2.4) }
            return Label(plates: [column] + arms, name: Rect2D(x: column.x + 1, y: column.midY - 4.6, width: column.width - 2, height: 9.2), alignment: .center,
                         wheels: arms.indices.map { work.row($0).register })
        case let .crossbar(work):
            var label = Label.column(work.plate, size: 7)
            label.heat = Rect2D(x: r.x + 6, y: r.maxY - 8.3, width: r.width - 12, height: 4.4)
            return label
        case let .camStack(work):
            return .row(work.plate, name: 23.4)
        case .fusee: return side(HistoryFusee.width + 2, y: r.midY - Label.columnHeight / 2)
        case .engine: return side(HistoryEngine.width - 2.8, y: r.midY - Label.columnHeight / 2)
        }
    }

    private func registerSpec(_ id: MetricID, row: Int, text: String) -> HistoryRegister.Spec {
        switch id {
        case .cpu, .gpu, .memory: return .percent
        case .disk: return .storage
        case .network: return .rate(sign: row == 0 ? "↓" : "↑")
        case .battery:
            if readings.hasBattery { return .percent }
            if text == "AC" { return .badge }
            return .watts(digits: max(3, text.count(where: \.isNumber)))
        }
    }

    /// The figures of one tile on their fixed number wheels. A still board prints them without rolling layers.
    func registers(_ id: MetricID) -> [HistoryRegister] {
        guard let work = work(id) else { return [] }
        let label = label(work)
        return label.wheels.enumerated().compactMap { row, box in
            let key = HistoryFigures.key(id, row)
            guard let figure = figures[key] else { return nil }
            let color = options.increaseContrast ? F.ivory : id == .network && row == 0 ? F.steamBright : F.parchment
            return HistoryRegister(key, figure.text, box, size: label.size, color: color, spec: registerSpec(id, row: row, text: figure.text),
                                   alignment: label.alignment == .center && id != .network ? .center : .trailing,
                                   framed: false, turn: options.still ? nil : turns.turns[key])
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
            local.polyline(wheels.map(\.center), color: color, width: width, glow: 0)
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
