import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// What one row of the plate under the board shows.
struct HistoryPlateRow: Equatable, Sendable {
    var tag: String
    /// `nil` shows a dash on dim flaps.
    var name: String?
    var reading: String
    /// Decides the way the drums turn.
    var value = 0.0
    /// `nil` parks the gauge.
    var fraction: Float?
    /// Metal of the tag and of the frames around the flaps and the drums. `nil` is brass.
    var accent: ColorRGBA?
    /// Ink of the reading.
    var ink: ColorRGBA = HistoryFoundry.ivory
    /// The row stands out: its shell and its gauge are amber.
    var isActive = false
    var isFocused = false
}

/// A part of a row that the GPU moves. Its layer is as large as the plate.
struct HistoryPlatePart: Sendable {
    let id: String
    let transform: Transform3D
    let draw: @Sendable (inout PrimitiveEmitter) -> Void
}

/// One full-width cast-iron cartridge: a stamped tag, twelve flaps, a vernier gauge and a drum counter.
/// The plate draws what stands still. A flap that falls, a wheel that turns and the slide of the gauge are `parts`.
struct HistoryCartridge: Sendable {
    let row: HistoryPlateRow
    let rect: Rect2D
    let index: Int
    let contrast: Bool, lowPower: Bool
    /// `false` draws every part at rest and has no `parts`.
    let moves: Bool
    private let name: HistoryFigures.Turn?, reading: HistoryFigures.Turn?
    private let bank: HistoryFlapBank?, drum: HistoryDrumCounter?
    private let gauge: Rect2D

    init(_ row: HistoryPlateRow, index: Int, figures: HistoryFigures, contrast: Bool, lowPower: Bool, moves: Bool) {
        (self.row, self.index, self.contrast, self.lowPower, self.moves) = (row, index, contrast, lowPower, moves)
        rect = HistoryTopProcessPlate.rowRect(index)
        func turn(_ figure: HistoryFigures.Plate, _ text: String) -> HistoryFigures.Turn? {
            guard moves, let turn = figures.turns[HistoryFigures.key(plate: index, figure)], turn.previous != nil, turn.figure.text == text else { return nil }
            return turn
        }
        name = turn(.name, HistoryFigures.text(row.name))
        reading = turn(.reading, row.reading)
        let metal = row.accent ?? F.brass
        let flaps = Rect2D(x: rect.x + 29.5, y: rect.y + 3.2, width: 112, height: rect.height - 6.4)
        gauge = Rect2D(x: flaps.maxX + 2.5, y: rect.y + 5.8, width: 33, height: rect.height - 11.6)
        let wheels = Rect2D(x: gauge.maxX + 2.5, y: flaps.y, width: max(36, rect.maxX - 5.5 - gauge.maxX), height: flaps.height)
        bank = HistoryFlapBank(flaps, cells: HistoryTopProcessPlate.flapCells, ink: contrast ? F.ivory : F.parchment, rim: metal, contrast: contrast)
        drum = HistoryDrumCounter(wheels, ink: contrast ? F.ivory : row.ink, rim: metal, contrast: contrast)
    }

    /// The flaps that fall. A name that is new only behind its twelfth letter turns none.
    private var falling: (old: String?, cells: [Int])? {
        guard let bank, let old = name?.previous else { return nil }
        let text = HistoryFigures.name(old), cells = bank.turning(from: text, to: row.name).sorted()
        return cells.isEmpty ? nil : (text, cells)
    }

    /// The wheels that turn.
    private var rolling: HistoryDrumCounter.Turn? { reading?.previous.flatMap { drum?.turn(from: $0, to: row.reading) } }

    /// Everything that stands still.
    func draw(_ out: inout PrimitiveEmitter) {
        HistoryTopProcessPlate.drawCartridgeShell(&out, rect: rect, isFocused: row.isFocused, isActive: row.isActive, contrast: contrast)
        F.nameplate(&out, row.tag, Rect2D(x: rect.x + 3, y: rect.y + 3, width: 24, height: rect.height - 6), alignment: .center,
                    metal: row.accent ?? F.brass, contrast: contrast, shadows: !lowPower)
        if let bank {
            bank.drawHousing(&out)
            if let falling {
                bank.drawFlaps(&out, row.name, (0..<bank.count).filter { !falling.cells.contains($0) })
                // The new character waits behind the half that falls. The old one stays below until the half has come round.
                bank.drawFlaps(&out, row.name, falling.cells, half: .upper)
                bank.drawFlaps(&out, falling.old, falling.cells, half: .lower)
            } else {
                bank.drawFlaps(&out, row.name, 0..<bank.count)
            }
            bank.drawFins(&out)
        }
        if moves, row.fraction != nil {
            HistoryTopProcessPlate.drawVernierScale(&out, in: gauge, contrast: contrast)
        } else {
            HistoryTopProcessPlate.drawVernierGauge(&out, in: gauge, fraction: row.fraction, isActive: row.isActive, contrast: contrast)
        }
        if let drum {
            let face = drum.face(row.reading), rolling = rolling, turning = rolling?.comes ?? []
            drum.drawHousing(&out)
            drum.drawWells(&out, face)
            if rolling?.point != true { drum.drawPoint(&out, face, row.ink) }
            drum.drawFigures(&out, face, face.wheels.indices.filter { !turning.contains($0) }, row.ink)
        }
    }

    /// The layers that `HistoryPlateDrive` moves, from the back to the front. They are declared where they come to rest.
    var parts: [HistoryPlatePart] {
        guard moves else { return [] }
        let size = HistoryTopProcessPlate.size, contrast = contrast, row = row
        func anchor(_ p: Point2D, depth: Float = 0) -> SIMD3<Float> { SIMD3(p.x / size.width, p.y / size.height, -depth) }
        var parts: [HistoryPlatePart] = []
        if let fraction = row.fraction {
            let gauge = gauge, slide = HistoryTopProcessPlate.vernierSlide(in: gauge, fraction: fraction), name = HistoryPlateDrive.slide + "\(index)"
            parts.append(HistoryPlatePart(id: name + ".sleeve", transform: Transform3D(scale: SIMD3(slide.share, 1, 1), anchor: anchor(slide.start))) { out in
                HistoryTopProcessPlate.drawVernierSleeve(&out, in: gauge, fraction: fraction, isActive: row.isActive, contrast: contrast)
            })
            parts.append(HistoryPlatePart(id: name + ".collar", transform: Transform3D(translation: SIMD3(slide.travel, 0, 0), anchor: anchor(slide.start))) { out in
                HistoryTopProcessPlate.drawVernierCollar(&out, in: gauge, contrast: contrast)
            })
        }
        /// Two pairs of layers take turns, so a change is always a pair that was not on the plate (`HistoryFigures.Turn`).
        func pair(_ figure: HistoryFigures.Plate, _ serial: Int, _ away: Transform3D,
                  _ leaves: @escaping @Sendable (inout PrimitiveEmitter) -> Void, _ comes: @escaping @Sendable (inout PrimitiveEmitter) -> Void) {
            let name = HistoryPlateDrive.turn + "\(index).\(figure.rawValue).\(serial % 2)"
            parts.append(HistoryPlatePart(id: name + HistoryPlateDrive.leaves, transform: away, draw: leaves))
            parts.append(HistoryPlatePart(id: name + HistoryPlateDrive.comes, transform: Transform3D(anchor: away.anchor), draw: comes))
        }
        if let bank, let name, let falling {
            let away = Transform3D(rotationEuler: SIMD3(-.pi / 2, 0, 0), anchor: anchor(Point2D(x: rect.midX, y: bank.axle)), depthBrightness: 0.45)
            pair(.name, name.serial, away, { bank.drawFlaps(&$0, falling.old, falling.cells, half: .upper) },
                 { bank.drawFlaps(&$0, row.name, falling.cells, half: .lower) })
        }
        if let drum, let reading, let rolling {
            let way: Float = reading.forward ? 1 : -1
            let away = Transform3D(rotationEuler: SIMD3(way * .pi / 2, 0, 0), anchor: anchor(drum.axle, depth: drum.radius), depthBrightness: 0.3)
            func side(_ face: HistoryDrumCounter.Face, _ wheels: [Int], _ ink: ColorRGBA) -> @Sendable (inout PrimitiveEmitter) -> Void {
                { out in
                    if rolling.point { drum.drawPoint(&out, face, ink) }
                    drum.drawFigures(&out, face, wheels, ink)
                }
            }
            // The old figures leave in their own ink.
            pair(.reading, reading.serial, away, side(rolling.old, rolling.leaves, reading.previousInk ?? row.ink), side(rolling.new, rolling.comes, row.ink))
        }
        return parts
    }
}

/// The drawing of the plate under the board: the chassis, its rows and the parts that move. It lies in a space of its own,
/// so that it folds with the machine when the theme changes (`HistoryAssembly.plate`). The controls lie over it.
/// Every screen of the plate uses the same rows, so the flaps and the drums turn from one screen to the next one.
struct HistoryPlateView: SwiftalView {
    /// By their place from the top. `nil` leaves the place to `more`.
    let rows: [HistoryPlateRow?]
    let figures: HistoryFigures
    let options: DisplayOptions
    /// Set while a theme change builds the machine up or folds it.
    let assembly: HistoryAssembly?
    /// What the screen adds to the rows.
    var more: (@Sendable (inout PrimitiveEmitter) -> Void)?

    var body: some SwiftalView {
        let size = HistoryTopProcessPlate.size, contrast = options.increaseContrast, lowPower = options.lowPower, more = more
        // A plate that folds shows its figures at rest.
        let moves = !options.still && assembly == nil
        let cartridges = rows.enumerated().compactMap { index, row in
            row.map { HistoryCartridge($0, index: index, figures: figures, contrast: contrast, lowPower: lowPower, moves: moves) }
        }
        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true
        // Nothing on the plate stands before anything else, so the paint order is enough.
        return Viewport3D(id: "history.plate", camera: camera, depthBuffer: .off) {
            Surface3D(id: assembly != nil ? HistoryAssembly.plate : moves ? HistoryPlateDrive.plate : HistoryPlateDrive.still,
                      transform: HistoryAssembly.platePose(stands: assembly?.stands ?? true)) {
                ZStack(alignment: .topLeading) {
                    layer { out in
                        HistoryTopProcessPlate.drawChassis(&out, size: size, contrast: contrast, lowPower: lowPower)
                        for cartridge in cartridges { cartridge.draw(&out) }
                        more?(&out)
                    }
                    ForEach(cartridges.flatMap(\.parts), id: \.id) { part in
                        Surface3D(id: part.id, transform: part.transform) { layer(part.draw) }
                            .frame(width: size.width, height: size.height)
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    private func layer(_ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        Canvas(size: HistoryTopProcessPlate.size) { frame, out in out.translated(by: frame.origin) { draw(&$0) } }
    }
}

/// Turns the flaps and the drums of the plate to a new figure, and slides its gauges, on the GPU. A new scene declares
/// where a part comes to rest, and one flight brings it there. Uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryPlateDrive: @unchecked Sendable {
    /// The layer that holds the whole plate. A plate that must not move has another name, so its next change is not a turn.
    static let plate = "history.height.plate", still = plate + ".still"
    static let slide = "history.plate.slide.", turn = "history.plate.turn."
    /// The two layers of one turn.
    static let comes = ".in", leaves = ".out"
    /// One half of the way of a flap, the turn of a drum and the way of a gauge.
    static let fall: Float = 0.14, roll: Float = 0.3, glide: Float = 0.45
    /// A change runs down the plate from the first row to the last one. It ends before the plate can change again (`AppModel.zoneRescan`).
    static let wave: Float = 0.08

    /// `nil` until the plate has been on the screen.
    private var turns: Set<String>?
    private var rests: [String: Transform3D] = [:]
    private var slides: [String: SpatialTransition] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        guard scene.spatialLayers.contains(where: { $0.id == Self.plate }) else {
            (turns, rests, slides) = (nil, [:], [:])
            return []
        }
        let layers = Dictionary(scene.spatialLayers.lazy.filter { $0.id.hasPrefix(Self.turn) || $0.id.hasPrefix(Self.slide) }.map { ($0.id, $0) }) { $1 }
        let old = turns
        turns = Set(layers.keys.filter { $0.hasPrefix(Self.turn) })
        (rests, slides) = (rests.filter { layers[$0.key] != nil }, slides.filter { layers[$0.key] != nil })
        func snap(_ id: String, _ place: Transform3D) -> SpatialTransition {
            SpatialTransition(id: id, from: place, to: place, timeline: GPUTimeline(startTime: now, duration: 0))
        }
        return layers.sorted { $0.key < $1.key }.flatMap { id, layer -> [SpatialTransition] in
            let place = layer.declared
            if id.hasPrefix(Self.slide) {
                let previous = rests.updateValue(place, forKey: id)
                guard previous != place else { return [] }
                // A gauge that returns may still hold its last flight. It snaps to its place.
                guard let previous else { return [snap(id, place)] }
                // A new reading during a flight takes the part from the place where it is.
                let flight = SpatialTransition(id: id, from: slides[id]?.transform(at: now) ?? previous, to: place,
                                               timeline: GPUTimeline(startTime: now, duration: Self.glide, curve: .easeInOut))
                slides[id] = flight
                return [flight]
            }
            // A plate that comes back shows its figures at rest. Its layers may still hold the flight that they had before.
            guard let old else { return [snap(id, place)] }
            guard id.hasSuffix(Self.leaves), !old.contains(id) else { return [] }
            let other = String(id.dropLast(Self.leaves.count) + Self.comes)
            guard let rest = layers[other] else { return [] }
            return turn(id, place, other, rest.declared, at: now)
        }
    }

    /// The flights of one change. A turn has ended before the next reading. When a person goes through the screens of the
    /// plate faster than that, a turn starts from the figure that was on its way.
    private func turn(_ id: String, _ gone: Transform3D, _ other: String, _ rest: Transform3D, at now: Double) -> [SpatialTransition] {
        let start = now + Double(gone.anchor.y * Self.wave), falls = id.contains("." + HistoryFigures.Plate.name.rawValue + ".")
        var back = gone
        back.rotationEuler.x = -gone.rotationEuler.x
        func flight(_ id: String, _ from: Transform3D, _ to: Transform3D, after delay: Float, _ duration: Float, _ curve: GPUTimingCurve) -> SpatialTransition {
            SpatialTransition(id: id, from: from, to: to, timeline: GPUTimeline(startTime: start + Double(delay), duration: duration, curve: curve))
        }
        // The upper half of a flap falls to the axle. Then the lower half comes round it. Both faces of a drum turn together.
        return falls ? [flight(id, rest, gone, after: 0, Self.fall, .linear), flight(other, back, rest, after: Self.fall, Self.fall, .easeOut)]
            : [flight(id, rest, gone, after: 0, Self.roll, .easeInOut), flight(other, back, rest, after: 0, Self.roll, .easeInOut)]
    }
}
