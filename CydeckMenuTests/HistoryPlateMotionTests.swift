import CoreGraphics
import Foundation
import Swiftal
import Testing

@testable import CydeckCore
@testable import CydeckMenu

/// The flaps, the drums and the gauges of the plate under the DEM board.
@MainActor
struct HistoryPlateMotionTests {
    private typealias Drive = HistoryPlateDrive

    /// The plate, its figures and its drive, as the panel runs them.
    private struct Plate {
        var figures = HistoryFigures()
        let drive = HistoryPlateDrive()
        var options = DisplayOptions()
        var cover = HistoryPlateCover()

        mutating func show(_ rows: [HistoryPlateRow], assembly: HistoryAssembly? = nil) async -> RenderScene {
            let screen = ScreenSnapshot()
            figures.update(HistoryFigures.current(CutawayReadings(screen, strain: PanelData(screen).strain, options: options), nil, plate: rows))
            return await scene(rows, assembly: assembly)
        }

        func scene(_ rows: [HistoryPlateRow], assembly: HistoryAssembly? = nil) async -> RenderScene {
            await SwiftalEngine(root: view(rows, assembly: assembly), viewport: HistoryTopProcessPlate.size, scale: 2, clearColor: .clear).buildScene()
        }

        func view(_ rows: [HistoryPlateRow], assembly: HistoryAssembly? = nil) -> HistoryPlateView {
            HistoryPlateView(rows: rows, cover: cover, figures: figures, options: options, assembly: assembly)
        }

        /// The bytes of the plate at rest: no flight is on the screen.
        func picture(_ rows: [HistoryPlateRow]) async throws -> Data {
            let image = try await SwiftalSnapshot.render(root: view(rows), viewport: HistoryTopProcessPlate.size, scale: 2, clearColor: .clear, animationClock: 0.4).image
            return try #require(image.dataProvider?.data) as Data
        }
    }

    private func row(_ name: String?, _ reading: String, _ value: Double, fraction: Float? = 0.4, ink: ColorRGBA = HistoryFoundry.ivory) -> HistoryPlateRow {
        HistoryPlateRow(tag: "CPU", name: name, reading: reading, value: value, fraction: fraction, ink: ink)
    }

    /// The letters of a layer from the left to the right.
    private func text(_ scene: RenderScene, _ id: String) -> String {
        guard let group = scene.spatialLayers.first(where: { $0.id == id })?.groupId else { return "" }
        return scene.textRuns.filter { $0.scrollGroup == UInt32(group) }.sorted { $0.frame.x < $1.frame.x }.map(\.text).joined()
    }

    private func moving(_ scene: RenderScene) -> [String] {
        scene.spatialLayers.map(\.id).filter { $0.hasPrefix(Drive.turn) || $0.hasPrefix(Drive.slide) }
    }

    // MARK: - Flaps

    @Test func onlyTheFlapsWithANewLetterFall() async throws {
        var plate = Plate()
        #expect(plate.drive.advance(await plate.show([row("node", "5%", 5)]), at: 0).allSatisfy { $0.timeline.duration == 0 })
        let scene = await plate.show([row("nova", "5%", 5)]), flights = plate.drive.advance(scene, at: 1)
        let leaves = Drive.turn + "0.name.1.out", comes = Drive.turn + "0.name.1.in"
        #expect(Set(flights.map(\.id)) == [leaves, comes])
        // "no" stays. The upper half of the old letters falls first, and then the lower half of the new ones comes round.
        #expect(text(scene, leaves).lowercased() == "de" && text(scene, comes).lowercased() == "va")
        let fall = try #require(flights.first { $0.id == leaves }), land = try #require(flights.first { $0.id == comes })
        #expect(fall.from.rotationEuler.x == 0 && abs(abs(fall.to.rotationEuler.x) - .pi / 2) < 1e-6)
        #expect(land.from.rotationEuler.x == -fall.to.rotationEuler.x && land.to.rotationEuler.x == 0)
        for flight in flights { #expect(flight.to == scene.spatialLayers.first { $0.id == flight.id }?.declared) }
        #expect(abs(land.timeline.startTime - fall.timeline.startTime - Double(Drive.fall)) < 1e-6)
        #expect(fall.from.anchor == land.to.anchor)
    }

    @Test func aNameThatIsNewOnlyBehindTheLastFlapTurnsNothing() async {
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([row("com.example.one", "5%", 5)]), at: 0)
        #expect(plate.drive.advance(await plate.show([row("com.example.onetwo", "5%", 5)]), at: 1).allSatisfy { !$0.id.contains(".name.") })
    }

    @Test func aNameFallsFromAndToTheDash() async {
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([row(nil, "—", 0, fraction: nil)]), at: 0)
        let first = Set(plate.drive.advance(await plate.show([row("node", "5%", 5)]), at: 1).map(\.id))
        #expect(first.isSuperset(of: [Drive.turn + "0.name.1.out", Drive.turn + "0.reading.1.in"]))
        let back = Set(plate.drive.advance(await plate.show([row(nil, "—", 0, fraction: nil)]), at: 2).map(\.id))
        #expect(back.isSuperset(of: [Drive.turn + "0.name.0.out", Drive.turn + "0.reading.0.in"]))
    }

    // MARK: - Drums

    @Test func onlyTheWheelsWithANewDigitTurnAndTheLoadDecidesTheirWay() async throws {
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([row("node", "52%", 52)]), at: 0)
        let more = await plate.show([row("node", "57%", 57)]), up = plate.drive.advance(more, at: 1)
        #expect(text(more, Drive.turn + "0.reading.1.out") == "2" && text(more, Drive.turn + "0.reading.1.in") == "7")
        let less = await plate.show([row("node", "51%", 51)]), down = plate.drive.advance(less, at: 2)
        #expect(text(less, Drive.turn + "0.reading.0.out") == "7" && text(less, Drive.turn + "0.reading.0.in") == "1")
        let a = try #require(up.first { $0.id.hasSuffix(Drive.leaves) }), b = try #require(down.first { $0.id.hasSuffix(Drive.leaves) })
        #expect(a.to.rotationEuler.x == -b.to.rotationEuler.x && a.to.rotationEuler.x != 0)
    }

    /// Every row has the same four digit wheels and a drum for the unit. A wheel with a light face counts tenths.
    @Test(arguments: [
        ("6.4G", ["", "", "6", "4", "G"], true), ("42G", ["", "", "4", "2", "G"], false), ("1200%", ["1", "2", "0", "0", "%"], false),
        ("1.1M/s", ["", "", "1", "1", "M/s"], true), ("999K/s", ["", "9", "9", "9", "K/s"], false), ("—", ["", "", "", "—", ""], false),
    ])
    func aLightWheelStandsInForTheDecimalPoint(_ reading: String, _ texts: [String], _ hasTenths: Bool) throws {
        for contrast in [false, true] {
            let drum = try #require(HistoryDrumCounter(Rect2D(x: 0, y: 0, width: 66, height: 13.6), ink: HistoryFoundry.ivory, rim: HistoryFoundry.brass, contrast: contrast))
            let face = drum.face(reading)
            #expect(face.map(\.text) == texts && face.map(\.isTenths) == [false, false, false, hasTenths, false] && drum.windows.count == face.count)
            var out = PrimitiveEmitter(bounds: Rect2D(width: 66, height: 13.6)), plain = PrimitiveEmitter(bounds: Rect2D(width: 66, height: 13.6))
            drum.draw(&out, reading)
            drum.draw(&plain, reading.replacingOccurrences(of: ".", with: ""))
            #expect(out.textRuns.map(\.text) == texts.filter { !$0.isEmpty })
            // Only the last digit has dark ink, and only then its wheel has a face of its own.
            #expect(out.textRuns.filter { $0.color == HistoryFoundry.tenthsInk }.map(\.text) == (hasTenths ? [texts[3]] : []))
            #expect((out.primitives.count > plain.primitives.count) == hasTenths)
            for (run, window) in zip(out.textRuns.reversed(), zip(face, drum.windows).filter { !$0.0.text.isEmpty }.map(\.1).reversed()) {
                #expect(run.font.width(of: run.text) <= window.width, "\(run.text)")
            }
        }
    }

    /// The light face turns with its digit when the last wheel stops or starts to count tenths.
    @Test func theLightFaceTurnsOnlyWhenTheLastWheelChangesItsMeaning() throws {
        let drum = try #require(HistoryDrumCounter(Rect2D(x: 0, y: 0, width: 66, height: 13.6), ink: HistoryFoundry.ivory, rim: HistoryFoundry.brass, contrast: false))
        let more = try #require(drum.turn(from: "9.5W", to: "10W")), less = try #require(drum.turn(from: "10G", to: "1.0G")), same = try #require(drum.turn(from: "9.5W", to: "9.7W"))
        #expect(more.wheels == [2, 3] && more.turnsFace)
        #expect(less.wheels == [3] && less.turnsFace, "the digits are the same, but the last one means tenths now")
        #expect(same.wheels == [3] && !same.turnsFace)
        #expect(drum.turn(from: "9.5W", to: "9.5W") == nil)
    }

    @Test func theOldDigitsLeaveInTheirOwnInk() async throws {
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([row("node", "82%", 82, ink: HistoryFoundry.amber)]), at: 0)
        let scene = await plate.show([row("node", "31%", 31)])
        func ink(_ id: String) throws -> ColorRGBA {
            let group = try #require(scene.spatialLayers.first { $0.id == id }?.groupId)
            return try #require(scene.textRuns.first { $0.scrollGroup == UInt32(group) }).color
        }
        let old = try ink(Drive.turn + "0.reading.1.out"), new = try ink(Drive.turn + "0.reading.1.in")
        #expect(old != new)
        #expect(old.b / old.r < new.b / new.r, "amber leaves and ivory comes")
    }

    // MARK: - Gauge

    @Test func aGaugeThatMovesStartsFromThePlaceWhereItIs() async throws {
        var plate = Plate()
        let id = Drive.slide + "0.collar"
        _ = plate.drive.advance(await plate.show([row("node", "5%", 5, fraction: 0.1)]), at: 0)
        let first = try #require(plate.drive.advance(await plate.show([row("node", "5%", 5, fraction: 0.9)]), at: 1).first { $0.id == id })
        #expect(first.to.translation.x > first.from.translation.x)
        let next = try #require(plate.drive.advance(await plate.show([row("node", "5%", 5, fraction: 0.3)]), at: 1.2).first { $0.id == id })
        #expect(next.from == first.transform(at: 1.2) && next.from != first.to)
        #expect(plate.drive.advance(await plate.show([row("node", "5%", 5, fraction: 0.3)]), at: 3).isEmpty)
    }

    // MARK: - Rest

    /// Between two readings the plate must look as if nothing had ever moved on it.
    @Test func aFinishedTurnLeavesNoTrace() async throws {
        let old = row("node", "10W", 10, fraction: 0.8, ink: HistoryFoundry.amber), new = row("clang", "9.5W", 9.5)
        /// The largest difference of a color between the plate after a turn and a plate that never turned.
        func trace(from first: HistoryPlateRow, to second: HistoryPlateRow) async throws -> Int {
            var turned = Plate(), fresh = Plate()
            _ = await turned.show([first])
            #expect(moving(await turned.show([second])).contains { $0.hasPrefix(Drive.turn) })
            _ = await fresh.show([second])
            return zip(try await turned.picture([second]), try await fresh.picture([second])).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
        }
        var drums = new
        drums.name = old.name
        #expect(try await trace(from: old, to: drums) == 0)
        // The edge of a flap lies twice on the hairline of a fin.
        #expect(try await trace(from: old, to: new) <= 25)
        var before = Plate(), after = Plate()
        (_, _) = (await before.show([old]), await after.show([new]))
        let change = zip(try await before.picture([old]), try await after.picture([new])).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
        #expect(change > 150, "the pictures show the figures")
    }

    /// Swiftal keeps the last place of a layer that has gone. So every part that returns must be put back at once.
    @Test func aPartThatComesBackSnapsToItsPlace() async throws {
        func settled(_ flights: [SpatialTransition], _ scene: RenderScene, _ ids: [String]) -> Bool {
            let places = Dictionary(uniqueKeysWithValues: scene.spatialLayers.map { ($0.id, $0.declared) })
            return Set(flights.map(\.id)) == Set(ids) && flights.allSatisfy { $0.timeline.duration == 0 && $0.to == places[$0.id] && $0.from == $0.to }
        }
        let calm = row("node", "5%", 5, fraction: 0.1), busy = row("clang", "80%", 80, fraction: 0.9)
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([calm]), at: 0)
        #expect(plate.drive.advance(await plate.show([busy]), at: 1).count == 6)
        // The row goes and returns.
        _ = plate.drive.advance(await plate.show([]), at: 1.1)
        let back = await plate.show([row("node", "5%", 5, fraction: 0.3)]), gauge = moving(back).filter { $0 != Drive.cover }
        #expect(gauge.count == 2 && settled(plate.drive.advance(back, at: 1.2), back, gauge))
        // The plate goes and returns while a figure has changed.
        _ = plate.drive.advance(await plate.show([busy]), at: 3)
        #expect(plate.drive.advance(RenderScene(), at: 3.1).isEmpty)
        let again = await plate.show([calm])
        #expect(moving(again).count == 7 && settled(plate.drive.advance(again, at: 3.2), again, moving(again) + [Drive.plate]))
    }

    @Test func motionThatIsAllowedAgainDoesNotPlayAnOldChange() async {
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([row("node", "5%", 5)]), at: 0)
        plate.options.reduceMotion = true
        let busy = row("clang", "80%", 80)
        _ = plate.drive.advance(await plate.show([busy]), at: 1)
        plate.options.reduceMotion = false
        #expect(plate.drive.advance(await plate.show([busy]), at: 2).allSatisfy { $0.timeline.duration == 0 })
    }

    /// The readings come further apart than a turn lasts. A change in the middle of a turn shows the whole new figure all the same.
    @Test func aTurnEndsBeforeTheNextReading() async {
        let longest = Duration.seconds(Double(Drive.wave + max(Drive.roll, 2 * Drive.fall)))
        #expect(longest < AppModel.zoneRescan && longest < .seconds(min(AppModel.refreshInterval, AppModel.overlayRefreshInterval)))
        var plate = Plate()
        for (step, load) in [52.0, 53, 64, 8].enumerated() {
            let scene = await plate.show([row("node", "\(Int(load))%", load)]), flights = plate.drive.advance(scene, at: Double(step) * 0.05)
            for flight in flights { #expect(flight.to == scene.spatialLayers.first { $0.id == flight.id }?.declared) }
            #expect(flights.allSatisfy { abs($0.from.rotationEuler.x) <= .pi / 2 + 1e-5 }, "no face shows its back")
        }
    }

    @Test(arguments: [DisplayOptions(reduceMotion: true), DisplayOptions(lowPower: true)])
    func aStillPlateHasNoMovingLayer(_ options: DisplayOptions) async {
        var plate = Plate()
        plate.options = options
        _ = plate.drive.advance(await plate.show([row("node", "5%", 5)]), at: 0)
        let scene = await plate.show([row("clang", "80%", 80, fraction: 0.8)])
        #expect(moving(scene).isEmpty && plate.drive.advance(scene, at: 1).isEmpty)
        #expect(scene.textRuns.contains { $0.text == "8" })
    }

    /// One drawing paints its texts after all its shapes, so a row under a cover that lies still must not draw its figures.
    @Test(arguments: [DisplayOptions(reduceMotion: true), .init(lowPower: true), .init()])
    func aCoverThatLiesStillHidesTheRow(_ options: DisplayOptions) async {
        var plate = Plate()
        (plate.options, plate.cover) = (options, HistoryPlateCover(title: "TOP", latch: "STOW", isDown: true))
        let scene = await plate.show([row("node", "42%", 42), row("clang", "80%", 80)], assembly: options.still ? nil : HistoryAssembly(stands: true))
        #expect(moving(scene).isEmpty)
        #expect(Set(scene.textRuns.map(\.text)) == ["CPU", "TOP", "STOW", "c", "l", "a", "n", "g", "8", "0", "%"])
    }

    /// Four wheels and the unit hold every reading whole.
    @Test func everyReadingFitsTheWheels() throws {
        let drum = try #require(HistoryDrumCounter(Rect2D(width: 40, height: 12), ink: .text, rim: .text, contrast: false))
        func wheels(_ zone: MetricID, _ value: Double, sockets: Bool = false) -> [String] {
            let text = HistoryTopProcessPlate.formattedValue(ZoneProcessRow(pid: 1, name: "a", fraction: 1, primaryValue: value, isSocketFallback: sockets), zone: zone)
            let shown = drum.face(text).map(\.text).joined()
            #expect(shown == text.filter { $0 != "." }, "\(zone) \(value): \(text) -> \(shown)")
            return drum.face(text).map(\.text)
        }
        for power in 0..<13 { for zone in [MetricID.memory, .disk, .network] { _ = wheels(zone, 9.999 * pow(10, Double(power))) } }
        for load in [0.1, 9.96, 99.9, 1200] { _ = wheels(.cpu, load) }
        for count in [1.0, 9999, 9999.6, 10_000, 99_999, 1_048_576] { _ = wheels(.network, count, sockets: true) }
        #expect(wheels(.network, 9999, sockets: true) == ["9", "9", "9", "9", "s"] && wheels(.network, 10_000, sockets: true) == ["", "", "1", "0", "Ks"])
        let many = ZoneProcessRow(pid: 1, name: "a", fraction: 1, primaryValue: 10_499, isSocketFallback: true)
        #expect(HistoryTopProcessPlate.spokenLabel(zone: .network, row: many, hasBattery: false).hasSuffix("10499s"))
    }

    // MARK: - On the panel

    /// The whole panel with one drive for the plate. The processes have names without a point.
    private struct Panel {
        var figures = HistoryFigures()
        let drive = HistoryPlateDrive()
        var screen: ScreenSnapshot
        var bay: HistoryBayState?
        var plinth: HistoryPlinthState?
        var assembly: HistoryAssembly?
        var options = DisplayOptions()
        /// What the last scene shows.
        var rows: [HistoryPlateRow] = []

        init() throws {
            screen = try PanelFixtures.screen(formFactor: .macMini)
            screen.panelAppearance = .dem
            screen.sample?.battery = nil
            load("node", 20)
        }

        mutating func load(_ process: String, _ load: Double) {
            func rows(_ value: Double) -> [ZoneProcessRow] {
                [ZoneProcessRow(pid: 1, name: process, fraction: load / 100, primaryValue: value), ZoneProcessRow(pid: 2, name: "Safari", fraction: 0.05, primaryValue: value / 4)]
            }
            screen.zoneProcesses = ZoneProcessSnapshot(observedAt: .now, rows: [.cpu: rows(load), .memory: rows(load * 1e8), .battery: rows(load / 10)], isPrimed: true)
        }

        mutating func scene() async -> RenderScene {
            let height = plinth.map { HistoryPlinth.panelHeight(screen: $0.screen, process: .init(), data: PanelData(screen)) } ?? HistoryBoard.panelHeight
            var state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options), size: .init(width: 360, height: height))
            (state.pinnedPhase, state.historyBay, state.historyPlinth, state.assembly) = (0, bay, plinth, assembly)
            rows = state.plateRows
            figures.update(HistoryFigures.current(state.readings, screen.sample, plate: rows))
            state.figures = figures
            return await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)), viewport: .init(width: 360, height: Float(height)),
                                       scale: 2, clearColor: .clear).buildScene()
        }

        /// The layers that do more than snap to their place.
        mutating func flights(at now: Double) async -> [String: SpatialTransition] {
            Dictionary(uniqueKeysWithValues: drive.advance(await scene(), at: now).filter { $0.timeline.duration > 0 }.map { ($0.id, $0) })
        }
    }

    @Test func theRowsOfThePanelTurn() async throws {
        var panel = try Panel()
        #expect(await panel.flights(at: 0).isEmpty)
        panel.load("clang", 80)
        let flights = Set(await panel.flights(at: 1).keys)
        #expect(flights.isSuperset(of: ["name.1.out", "name.1.in", "reading.1.out", "reading.1.in"].map { Drive.turn + "0." + $0 } + [Drive.slide + "0.sleeve", Drive.slide + "0.collar"]))
        #expect(!flights.contains { $0.contains(".tag.") || $0 == Drive.cover || $0 == Drive.plate })
    }

    @Test(arguments: [nil, MetricID.memory]) func noPointStandsOnTheBoardOrThePlate(_ zone: MetricID?) async throws {
        var panel = try Panel()
        panel.screen.sample?.disk?.availableBytes = 6_500_000_000
        panel.screen.sample?.network.receivedBytesPerSecond = 1_300_000
        panel.bay = zone.map { HistoryBayState(zone: $0) }
        let runs = await panel.scene().textRuns
        #expect(runs.filter { $0.text.contains(".") }.map(\.text).isEmpty)
        #expect(runs.filter { $0.color == HistoryFoundry.tenthsInk && $0.text.count == 1 && $0.text.allSatisfy(\.isNumber) }.count >= 3)
    }

    /// The texts that face the person in an area of the plate at a time: those that stand still, and those of the parts that turn.
    private func seen(_ scene: RenderScene, _ flights: [String: SpatialTransition], in area: Rect2D, at now: Double) -> [String] {
        guard let plate = scene.spatialLayers.first(where: { $0.id == Drive.plate }) else { return [] }
        func tilt(_ layer: SpatialLayerInfo) -> Float { (flights[layer.id]?.transform(at: now) ?? layer.declared).rotationEuler.x }
        let shown = scene.spatialLayers.filter { layer in
            layer.id == Drive.plate ? cos(tilt(plate)) > 0.5 : layer.parentGroup == plate.groupId && cos(tilt(plate) + tilt(layer)) > 0.5
        }
        let groups = Set(shown.map { UInt32($0.groupId) }), area = Rect2D(x: area.x + plate.frame.x, y: area.y + plate.frame.y, width: area.width, height: area.height)
        return scene.textRuns.filter { run in
            groups.contains(run.scrollGroup) && (area.x..<area.maxX).contains(run.frame.midX) && (area.y..<area.maxY).contains(run.frame.midY)
        }.sorted { $0.frame.midX < $1.frame.midX }.map(\.text)
    }

    /// The tag, the flaps and the drum of a row.
    private func areas(_ row: Int) -> [(name: String, area: Rect2D)] {
        let row = HistoryTopProcessPlate.rowRect(row)
        return [("tag", 0, 28), ("name", 29, 142), ("reading", 177, row.width)].map { name, from, to in
            (name, Rect2D(x: row.x + from, y: row.y, width: to - from, height: row.height))
        }
    }

    /// The plate of a zone is the same plate. Its tags, flaps and drums turn from one screen to the other one, and the cover
    /// with the title falls over the first row. So no part of a row is ever empty.
    @Test func aZoneTurnsThePlateWithoutAnEmptyMoment() async throws {
        var panel = try Panel()
        _ = await panel.flights(at: 0)
        for (start, zone) in [(10.0, MetricID.cpu), (20, .memory), (30, nil)] {
            panel.bay = zone.map { HistoryBayState(zone: $0) }
            let before = panel.rows
            let scene = await panel.scene(), all = panel.drive.advance(scene, at: start)
            let flights = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            if zone != .memory {
                let cover = try #require(flights[Drive.cover])
                #expect(cover.from == HistoryPlateCover.pose(isDown: zone == nil) && cover.to == HistoryPlateCover.pose(isDown: zone != nil))
            }
            #expect(all.allSatisfy { $0.from.opacity == 1 && $0.to.opacity == 1 } && flights[Drive.plate] == nil)
            // Only the bar of a gauge grows. Tags, flaps, drums and the cover are rigid.
            #expect(all.allSatisfy { $0.id.hasSuffix(".sleeve") || $0.from.scale == .one && $0.to.scale == .one })
            for row in 1..<6 where zone != .memory {
                #expect(all.contains { $0.id.hasPrefix(Drive.turn + "\(row).tag.") && $0.timeline.duration > 0 }, "tag \(row) does not turn")
            }
            var turned = (names: 0, readings: 0)
            for row in 1..<6 {
                func turns(_ figure: String) -> Bool { all.contains { $0.id.hasPrefix(Drive.turn + "\(row).\(figure).") && $0.timeline.duration > 0 } }
                let (old, new) = (before[row], panel.rows[row])
                if old.name != new.name { turned.names += 1; #expect(turns("name"), "name \(row) does not turn") }
                if old.reading != new.reading { turned.readings += 1; #expect(turns("reading"), "reading \(row) does not turn") }
            }
            #expect(zone == .memory ? turned.readings > 0 : turned.names > 0)
            for row in 1..<6 {
                for (name, area) in areas(row) {
                    for frame in 0...36 {
                        let now = start + Double(frame) / 60, texts = seen(scene, flights, in: area, at: now)
                        let isThere = name == "reading" ? texts.contains { $0.allSatisfy(\.isNumber) || $0 == "—" } : !texts.isEmpty
                        #expect(isThere, "row \(row) shows no \(name) \(now - start) s after \(zone?.rawValue ?? "the way back")")
                    }
                    let whole = name == "tag" ? panel.rows[row].tag : name == "name" ? panel.rows[row].name ?? "—" : panel.rows[row].reading.filter { $0 != "." }
                    // A flap that has come round covers the old half below it, so a name can have more letters here.
                    let letters = seen(scene, flights, in: area, at: start + 1).joined()
                    #expect(name == "name" ? Set(letters).isSuperset(of: whole) : name == "tag" ? [whole, whole + whole].contains(letters) : letters == whole, "row \(row) \(name)")
                }
            }
        }
    }

    /// From PROC, AGENT or ALERT a person can go straight to a zone. The plate stands at once with its new figures, also in
    /// the middle of a fold. Otherwise a part that rests on its edge would turn up again upside down.
    @Test(arguments: HistoryPlinthScreen.allCases, [nil, 0.05, 0.3]) func aZoneTakesThePlaceOfAScreenAtOnce(_ screen: HistoryPlinthScreen, _ closing: Double?) async throws {
        var panel = try Panel()
        _ = await panel.flights(at: 0)
        panel.load("clang", 80)
        _ = await panel.flights(at: 1)
        panel.plinth = HistoryPlinthState(screen: screen)
        _ = await panel.flights(at: 10)
        if closing != nil {
            panel.plinth?.phase = .closing
            _ = await panel.flights(at: 20)
        }
        (panel.plinth, panel.bay) = (nil, HistoryBayState(zone: .cpu))
        let now = 20 + (closing ?? 0), scene = await panel.scene(), all = panel.drive.advance(scene, at: now)
        let flights = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        #expect(flights[Drive.plate]?.to == HistoryAssembly.platePose(stands: true))
        #expect(all.allSatisfy { $0.timeline.duration == 0 && $0.from == $0.to })
        for id in moving(scene) { #expect(flights[id]?.to == scene.spatialLayers.first { $0.id == id }?.declared, "\(id)") }
        for row in 1..<6 { for (name, area) in areas(row) { #expect(!seen(scene, flights, in: area, at: now).joined().isEmpty, "row \(row) \(name)") } }
        // The next zone turns the plate as usual.
        panel.bay = HistoryBayState(zone: .memory)
        #expect(await panel.flights(at: now + 1).keys.contains { $0.hasPrefix(Drive.turn) })
    }

    /// PROC, AGENT and ALERT come out where the plate folds up on its top edge. It falls again behind them.
    @Test(arguments: HistoryPlinthScreen.allCases) func aScreenFoldsThePlateInItsPlace(_ screen: HistoryPlinthScreen) async throws {
        var panel = try Panel()
        let plinth = HistoryPlinthDrive(), up = HistoryAssembly.platePose(stands: false), down = HistoryAssembly.platePose(stands: true)
        _ = await panel.flights(at: 0)
        func advance(_ phase: HistoryPlinthState.Phase, at now: Double) async throws -> (plate: SpatialTransition, body: SpatialTransition) {
            panel.plinth = HistoryPlinthState(screen: screen, phase: phase)
            let scene = await panel.scene()
            #expect(moving(scene).isEmpty, "a part on its edge would turn up again with the plate")
            #expect(scene.spatialLayers.first { $0.id == Drive.plate }?.declared == down, "the plate does not go before its flight starts")
            let flights = panel.drive.advance(scene, at: now)
            #expect(flights.count == 1)
            return (try #require(flights.first), try #require(plinth.advance(scene, at: now).first { $0.id == HistoryPlinth.body }))
        }
        func isNeverEmpty(_ flights: (plate: SpatialTransition, body: SpatialTransition), from start: Double) -> Bool {
            (0...60).allSatisfy { frame in
                let now = start + Double(frame) / 60
                return [flights.plate, flights.body].contains { cos($0.transform(at: now).rotationEuler.x) > 0.1 }
            }
        }
        let open = try await advance(.open, at: 10)
        #expect(open.plate.from == down && open.plate.to == up && isNeverEmpty(open, from: 10))
        #expect(panel.drive.advance(await panel.scene(), at: 12).isEmpty, "a new reading starts nothing")
        let close = try await advance(.closing, at: 20)
        #expect(close.plate.from == up && close.plate.to == down && isNeverEmpty(close, from: 20))
        #expect(Drive.room + Drive.unfold <= HistoryPlinth.foldDuration)
        // Opened again half way, it turns back from where it is.
        let back = try await advance(.open, at: 20.3).plate
        #expect(back.from == close.plate.transform(at: 20.3) && back.from != up && back.from != down)
        _ = try await advance(.closing, at: 30)
        panel.plinth = nil
        #expect(await panel.flights(at: 31).isEmpty)
        // Without an animation the plate is not there at all.
        (panel.plinth, panel.options.reduceMotion) = (HistoryPlinthState(screen: screen), true)
        let still = await panel.scene()
        #expect(still.spatialLayers.first { $0.id == Drive.still }?.declared == up)
        #expect(panel.drive.advance(still, at: 40).isEmpty && plinth.advance(still, at: 40).isEmpty)
        // With an animation again the screen stays where it is, and the plate behind it stays folded.
        panel.options.reduceMotion = false
        let scene = await panel.scene(), plate = panel.drive.advance(scene, at: 50), leaves = plinth.advance(scene, at: 50)
        #expect((plate + leaves).allSatisfy { $0.from == $0.to && $0.timeline.duration == 0 })
        #expect(plate.first { $0.id == Drive.plate }?.to == up && HistoryPlinth.stands(leaves.first { $0.id == HistoryPlinth.body }?.to))
    }

    /// One screen makes room for another one: the body folds up, and the next one swings down from the same edge. The two
    /// share one layer, so a person sees its edge for one frame.
    @Test(arguments: HistoryPlinthScreen.allCases, HistoryPlinthScreen.allCases) func aScreenSwingsIntoThePlaceOfAnother(_ old: HistoryPlinthScreen, _ new: HistoryPlinthScreen) async throws {
        var panel = try Panel()
        let plinth = HistoryPlinthDrive(), swap = Double(HistoryPlinth.swapDuration)
        func body(_ screen: HistoryPlinthScreen, _ phase: HistoryPlinthState.Phase, at now: Double) async throws -> SpatialTransition {
            panel.plinth = HistoryPlinthState(screen: screen, phase: phase)
            let scene = await panel.scene()
            _ = panel.drive.advance(scene, at: now)
            return try #require(plinth.advance(scene, at: now).first { $0.id == HistoryPlinth.body })
        }
        func height(_ flight: SpatialTransition, _ now: Double) -> Float { cos(flight.transform(at: now).rotationEuler.x) }
        _ = await panel.flights(at: 0)
        _ = try await body(old, .open, at: 10)
        let leaves = try await body(old, .swapping, at: 20)
        if old == new {
            // The key of the first screen again brings it back from where it is.
            let back = try await body(old, .open, at: 20.2)
            #expect(back.from == leaves.transform(at: 20.2) && back.timeline.startTime == 20.2 && height(back, 20.2) > 0.1)
        } else {
            let comes = try await body(new, .open, at: 20 + swap)
            let empty = (0...60).map { 20 + Double($0) / 60 }.filter { height($0 < 20 + swap ? leaves : comes, $0) <= 0.1 }
            #expect(empty.count <= 1, "no body at \(empty)")
        }
    }

    /// A screen that is closed while it makes room is already on its way, so the plate comes back at once.
    @Test func thePlateComesBackFromASwap() async throws {
        for done in [0.02, 0.15, 0.2, 0.27] {
            var panel = try Panel()
            let plinth = HistoryPlinthDrive()
            var body: SpatialTransition?, plate: SpatialTransition?
            _ = await panel.flights(at: 0)
            for (phase, now) in [(HistoryPlinthState.Phase.open, 10.0), (.swapping, 20), (.closing, 20 + done)] {
                panel.plinth = HistoryPlinthState(screen: .trace, phase: phase)
                let scene = await panel.scene()
                plate = panel.drive.advance(scene, at: now).first ?? plate
                body = plinth.advance(scene, at: now).first { $0.id == HistoryPlinth.body }
            }
            let flights = try [#require(body), #require(plate)]
            let empty = (0...40).map { 20 + done + Double($0) / 60 }.filter { now in !flights.contains { cos($0.transform(at: now).rotationEuler.x) > 0.1 } }
            #expect(empty.count <= 1, "nothing at \(empty)")
        }
    }

    /// Any two keys after PROC, at any pace: below the board there is always a plate or a body to see, but for the one frame
    /// in which a body stands on its edge.
    @Test func nothingIsEmptyWhateverThePaceOfTheKeys() async throws {
        var panel = try Panel()
        _ = await panel.scene()
        let index = await panel.scene()
        var scenes: [String: RenderScene] = [:]
        for screen in HistoryPlinthScreen.allCases {
            for phase in [HistoryPlinthState.Phase.open, .swapping, .closing] {
                let state = HistoryPlinthState(screen: screen, phase: phase)
                panel.plinth = state
                scenes[HistoryPlinth.markerID(state)] = await panel.scene()
            }
        }

        /// The keys as `PanelHost.togglePlinth` handles them. Returns the longest time without anything to see, in frames.
        func longestGap(_ keys: [(time: Double, screen: HistoryPlinthScreen)]) -> Int {
            let drive = HistoryPlateDrive(), plinth = HistoryPlinthDrive()
            var state: HistoryPlinthState?, next: HistoryPlinthScreen?, due: Double?
            var shown: [(time: Double, body: Bool, plate: SpatialTransition?, swing: SpatialTransition?)] = [(-1, false, nil, nil)]
            _ = drive.advance(index, at: -1)
            func publish(at now: Double) {
                let scene = state.flatMap { scenes[HistoryPlinth.markerID($0)] } ?? index, last = shown[shown.count - 1]
                let plate = drive.advance(scene, at: now).last { $0.id == Drive.plate }
                let swing = plinth.advance(scene, at: now).last { $0.id == HistoryPlinth.body }
                shown.append((now, state != nil, plate ?? last.plate, swing ?? last.swing))
            }
            func show(_ screen: HistoryPlinthScreen, at now: Double) {
                let new = HistoryPlinthState(screen: screen)
                (state, next, due) = (new, nil, nil)
                publish(at: now)
            }
            func settle(until now: Double) {
                guard let end = due, end <= now else { return }
                due = nil
                if let next { show(next, at: end) } else { state = nil; publish(at: end) }
            }
            for (now, screen) in keys {
                settle(until: now)
                if let open = state, open.phase != .closing, (next ?? open.screen) == screen {
                    (state, next, due) = (HistoryPlinthState(screen: open.screen, phase: .closing), nil, now + Double(HistoryPlinth.foldDuration) + 0.02)
                    publish(at: now)
                } else if next != nil, state?.screen != screen {
                    next = screen
                } else if let open = state, open.phase != .closing, open.screen != screen, HistoryPlinth.stands(shown[shown.count - 1].swing?.transform(at: now)) {
                    (state, next, due) = (HistoryPlinthState(screen: open.screen, phase: .swapping), screen, now + Double(HistoryPlinth.swapDuration))
                    publish(at: now)
                } else {
                    show(screen, at: now)
                }
            }
            settle(until: 10)
            var gap = 0, longest = 0
            for frame in 0..<Int((keys[keys.count - 1].time + 1.2) * 60) {
                let now = Double(frame) / 60, picture = shown.last { $0.time <= now }!
                func height(_ flight: SpatialTransition?) -> Float { flight.map { cos($0.transform(at: now).rotationEuler.x) } ?? 1 }
                gap = height(picture.plate) > 0.1 || picture.body && height(picture.swing) > 0.1 ? 0 : gap + 1
                longest = max(longest, gap)
            }
            return longest
        }

        #expect(longestGap([(0, .trace)]) == 0 && longestGap([(0, .trace), (2, .trace)]) == 0)
        // The body has just begun to swing down after a swap.
        for late in [0.002, 0.01, 0.03, 0.08, 0.15, 0.17] {
            let gap = longestGap([(0, .trace), (1, .agents), (1 + Double(HistoryPlinth.swapDuration) + late, .agents)])
            #expect(gap <= 1, "closed \(late) s after a swap: nothing for \(gap) frames")
        }
        for second in stride(from: 0.02, to: 0.62, by: 0.05) {
            for third in stride(from: second + 0.03, to: second + 0.9, by: 0.06) {
                for (a, b) in [(HistoryPlinthScreen.agents, HistoryPlinthScreen.alerts), (.agents, .trace), (.agents, .agents), (.trace, .agents), (.trace, .trace)] {
                    let gap = longestGap([(0, .trace), (second, a), (third, b)])
                    #expect(gap <= 1, "PROC, \(a) at \(second) s, \(b) at \(third) s: nothing for \(gap) frames")
                }
            }
        }
    }

    /// A theme change builds the machine up with an open screen and has no plate. The plate that comes after it is folded already.
    @Test func thePlateStaysFoldedBehindAScreenThatStands() async throws {
        var panel = try Panel()
        panel.plinth = HistoryPlinthState(screen: .agents)
        panel.assembly = HistoryAssembly(stands: true)
        let rising = await panel.scene()
        #expect(!rising.spatialLayers.contains { $0.id == Drive.plate } && panel.drive.advance(rising, at: 0).isEmpty)
        panel.assembly = nil
        let flights = panel.drive.advance(await panel.scene(), at: 1), up = HistoryAssembly.platePose(stands: false)
        #expect(flights.map(\.id) == [Drive.plate] && flights.allSatisfy { $0.from == up && $0.to == up && $0.timeline.duration == 0 })
    }

    /// The plate swings up on its top edge when the machine folds, and back down at the end of the rise.
    @Test func thePlateFoldsWithTheMachine() async throws {
        let board = HistoryBoard(try PanelFixtures.screen(formFactor: .macBookPro).sample)
        for rising in [true, false] {
            let flight = try #require(HistoryAssembly.flights(rising: rising, board: board, bay: false, at: 10).first { $0.id == HistoryAssembly.plate })
            let (up, down) = rising ? (flight.from, flight.to) : (flight.to, flight.from)
            #expect(abs(up.rotationEuler.x - .pi / 2) < 1e-6 && up.anchor.y == 0 && down == Transform3D(anchor: down.anchor))
        }
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([row("node", "5%", 5)]), at: 0)
        // The figures of a plate that folds do not move, and the drive of the figures leaves it alone.
        let folding = await plate.show([row("clang", "80%", 80)], assembly: HistoryAssembly(stands: true))
        #expect(moving(folding).isEmpty && plate.drive.advance(folding, at: 1).isEmpty)
        #expect(folding.spatialLayers.contains { $0.id == HistoryAssembly.plate } && !folding.spatialLayers.contains { $0.id == Drive.plate })
    }
}

extension RenderScene {
    /// The runs without those on the cover of the plate, which stands on its edge until a zone is open.
    var shownRuns: [TextRun] {
        let cover = spatialLayers.first { $0.id == HistoryPlateDrive.cover && $0.declared == HistoryPlateCover.pose(isDown: false) }?.groupId
        return textRuns.filter { cover == nil || $0.scrollGroup != cover.map(UInt32.init) }
    }
}
