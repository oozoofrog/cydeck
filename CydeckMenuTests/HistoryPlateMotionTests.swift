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

        mutating func show(_ rows: [HistoryPlateRow?], assembly: HistoryAssembly? = nil) async -> RenderScene {
            let screen = ScreenSnapshot()
            figures.update(HistoryFigures.current(CutawayReadings(screen, strain: PanelData(screen).strain, options: options), nil, plate: rows))
            return await scene(rows, assembly: assembly)
        }

        func scene(_ rows: [HistoryPlateRow?], assembly: HistoryAssembly? = nil) async -> RenderScene {
            await SwiftalEngine(root: view(rows, assembly: assembly), viewport: HistoryTopProcessPlate.size, scale: 2, clearColor: .clear).buildScene()
        }

        func view(_ rows: [HistoryPlateRow?], assembly: HistoryAssembly? = nil) -> HistoryPlateView {
            HistoryPlateView(rows: rows, figures: figures, options: options, assembly: assembly)
        }

        /// The bytes of the plate at rest: no flight is on the screen.
        func picture(_ rows: [HistoryPlateRow?]) async throws -> Data {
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

    /// "10W" and "9.5W" have the same number of wheels. The point belongs to the new digits, or the drum reads "1.0W" on its way.
    @Test func theDecimalPointTurnsWithItsDigits() throws {
        let drum = try #require(HistoryDrumCounter(Rect2D(x: 0, y: 0, width: 46, height: 13.6), ink: HistoryFoundry.ivory, rim: HistoryFoundry.brass, contrast: false))
        #expect(try #require(drum.turn(from: "10W", to: "9.5W")).point)
        #expect(try #require(drum.turn(from: "9.5W", to: "10W")).point)
        #expect(try #require(drum.turn(from: "9.5W", to: "9.7W")).point == false)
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
        func settled(_ flights: [SpatialTransition], _ scene: RenderScene) -> Bool {
            let places = Dictionary(uniqueKeysWithValues: scene.spatialLayers.map { ($0.id, $0.declared) })
            return Set(flights.map(\.id)) == Set(moving(scene)) && flights.allSatisfy { $0.timeline.duration == 0 && $0.to == places[$0.id] && $0.from == $0.to }
        }
        let calm = row("node", "5%", 5, fraction: 0.1), busy = row("clang", "80%", 80, fraction: 0.9)
        var plate = Plate()
        _ = plate.drive.advance(await plate.show([calm]), at: 0)
        #expect(plate.drive.advance(await plate.show([busy]), at: 1).count == 6)
        // The row goes and returns.
        _ = plate.drive.advance(await plate.show([nil]), at: 1.1)
        let back = await plate.show([row("node", "5%", 5, fraction: 0.3)])
        #expect(moving(back).count == 2 && settled(plate.drive.advance(back, at: 1.2), back))
        // The plate goes and returns while a figure has changed.
        _ = plate.drive.advance(await plate.show([busy]), at: 3)
        #expect(plate.drive.advance(RenderScene(), at: 3.1).isEmpty)
        let again = await plate.show([calm])
        #expect(moving(again).count == 6 && settled(plate.drive.advance(again, at: 3.2), again))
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

    // MARK: - On the panel

    @Test func theRowsOfThePanelTurn() async throws {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        var figures = HistoryFigures()
        let drive = HistoryPlateDrive()
        /// The layers that do more than snap to their place.
        func advance(_ process: String, _ load: Double, at now: Double) async throws -> Set<String> {
            var loaded = screen
            loaded.zoneProcesses = ZoneProcessSnapshot(observedAt: .now, rows: [.cpu: [ZoneProcessRow(pid: 1, name: process, fraction: load / 100, primaryValue: load)]],
                                                       isPrimed: true)
            var state = SwiftalPanelState(data: PanelData(loaded), size: .init(width: 360, height: HistoryBoard.panelHeight))
            state.pinnedPhase = 0
            figures.update(HistoryFigures.current(state.readings, loaded.sample, plate: HistoryTopProcessPlate.rows(loaded.zoneProcesses, hasBattery: state.readings.hasBattery)))
            state.figures = figures
            let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(loaded)),
                                      viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight)), scale: 2, clearColor: .clear).buildScene()
            return Set(drive.advance(scene, at: now).filter { $0.timeline.duration > 0 }.map(\.id))
        }
        #expect(try await advance("node", 20, at: 0).isEmpty)
        let turns = ["name.1.out", "name.1.in", "reading.1.out", "reading.1.in"].map { Drive.turn + "0." + $0 }
        #expect(try await advance("clang", 80, at: 1) == Set(turns + [Drive.slide + "0.sleeve", Drive.slide + "0.collar"]))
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
