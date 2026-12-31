import Foundation
import Swiftal
import Testing

@testable import CydeckCore
@testable import CydeckMenu

/// The speed of the fans on the DEM board.
@MainActor
struct HistoryTachometerTests {
    private func state(_ rpm: Double, limit: Double? = 4900, fans: Int = 1, options: DisplayOptions = .init()) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen(formFactor: .macMini)
        screen.panelAppearance = .dem
        var fan = try #require(screen.sample?.sensors?.fans.first)
        (fan.rpm, fan.maxRPM) = (rpm, limit)
        screen.sample?.sensors?.fans = Array(repeating: fan, count: fans)
        return SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options), size: .init(width: 360, height: HistoryBoard.panelHeight), pinnedPhase: 0)
    }

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                      viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight)), scale: 2, clearColor: .clear).buildScene()
    }

    private func dial(_ state: SwiftalPanelState) throws -> HistoryTachometer {
        HistoryTachometer(index: 0, fan: state.readings.fans[0], slot: try #require(HistoryBoard(state.data.screen.sample).rotors.first), turn: nil, contrast: false)
    }

    @Test func aLongMarkStandsForAThousandRPM() throws {
        // The pointer stands on the second long mark at 2000 RPM, whatever the highest speed is.
        for limit in [4900.0, 6550, nil] {
            let dial = try dial(try state(2000, limit: limit)), long = dial.marks.filter(\.major)
            #expect(long.count == Int((limit ?? 5000) / 1000) + 1)
            #expect(abs(long[2].fraction - dial.fan.fraction) < 1e-9)
            #expect(dial.marks.allSatisfy { (0...1).contains($0.fraction) })
        }
        let still = try dial(try state(0)), full = try dial(try state(9000))
        #expect(still.parts[0].transform.rotationEuler.z == -0.75 * .pi && full.parts[0].transform.rotationEuler.z == 0.75 * .pi)
    }

    @Test func thePointerGlidesAndTheWheelsTurnWithTheSpeed() async throws {
        var figures = HistoryFigures()
        func board(_ rpm: Double) async throws -> RenderScene {
            var state = try state(rpm)
            figures.update(HistoryFigures.current(state.readings, state.data.screen.sample))
            state.figures = figures
            return await scene(state)
        }
        let drive = HistoryGlideDrive()
        _ = drive.advance(try await board(2275), at: 0)
        let next = try await board(2310), flights = drive.advance(next, at: 1)
        #expect(Set(flights.map(\.id)) == ["history.glide.fan.pointer.0", "history.glide.fan.halo.0", "history.glide.fan.steam.0", "history.roll.fan.0.1.out", "history.roll.fan.0.1.in"])
        func layerText(_ id: String) -> String {
            guard let group = next.spatialLayers.first(where: { $0.id == id })?.groupId else { return "" }
            return next.textRuns.filter { $0.scrollGroup == UInt32(group) }.sorted { $0.frame.x < $1.frame.x }.map(\.text).joined()
        }
        #expect(layerText("history.roll.fan.0.1.out") == "275" && layerText("history.roll.fan.0.1.in") == "310")
        #expect(next.textRuns.filter { $0.text == "RPM" }.count == 1)
    }

    @Test(arguments: [DisplayOptions(reduceMotion: true), DisplayOptions(increaseContrast: true)])
    func theFigureAndTheScaleStayWithOtherDisplayOptions(_ options: DisplayOptions) async throws {
        let scene = await scene(try state(2275, options: options))
        let fanDigits = scene.textRuns.filter { $0.frame.y < 90 && $0.text.count == 1 && $0.text.first?.isNumber == true }
            .sorted { $0.frame.x < $1.frame.x }.map(\.text).joined()
        #expect(fanDigits == "2275")
        #expect(scene.spatialLayers.contains { $0.id.hasSuffix("fan.pointer.0") })
        #expect(!options.reduceMotion || !scene.spatialLayers.contains { $0.id.hasPrefix(HistoryGlideDrive.prefix) })
    }

    @Test(arguments: [Double.nan, .infinity, 1e300, -1e300])
    func aSensorWithoutANumberShowsADash(_ rpm: Double) async throws {
        let state = try state(rpm), fan = state.readings.fans[0]
        #expect(!fan.isKnown && fan.rpm == 0 && fan.fraction == 0)
        let scene = await scene(state), tacho = try dial(state)
        let originX = (360 - HistoryBoard.size.width) / 2, originY = (Float(HistoryBoard.panelHeight) - HistoryBoard.size.height) / 2
        let shifted = Rect2D(x: tacho.register.frame.x + originX - 1, y: tacho.register.frame.y + originY - 1,
                             width: tacho.register.frame.width + 2, height: tacho.register.frame.height + 2)
        let fanRuns = scene.textRuns.filter { shifted.contains(Point2D(x: $0.frame.midX, y: $0.frame.midY)) }
        #expect(fanRuns.map(\.text) == ["—"])
        #expect(try self.state(2000, limit: rpm).readings.fans[0].limit.isFinite)
    }

    /// A narrow rotor carries its figure in the gap of the scale. Neighbors never touch.
    @Test(arguments: [5, 6, 7, 8])
    func theFigureOfANarrowRotorHangsInTheGapOfTheScale(fans: Int) throws {
        let state = try state(2450, fans: fans), board = HistoryBoard(state.data.screen.sample)
        let dials = board.rotors.enumerated().map { HistoryTachometer(index: $0, fan: state.readings.fans[$0], slot: $1, turn: nil, contrast: false) }
        for (a, b) in zip(dials, dials.dropFirst()) { #expect(a.register.frame.maxX < b.register.frame.x, "\(fans) fans") }
        let dial = dials[0], frame = dial.register.frame
        #expect(dial.hub == nil && frame.maxY + 6 < Float(board.tiles.minY))
        // The blades and the ends of the scale stay free.
        #expect(frame.y > dial.center.y + dial.radius * HistoryTachometer.band.lowerBound - 1)
        let end = Point2D.polar(dial.center, dial.radius, HistoryTachometer.sweep(0) - .pi / 2)
        #expect(end.x < frame.x || end.y < frame.y)
    }

    @Test(arguments: 1...4)
    func theScaleClearsTheBladesAndTheHub(fans: Int) throws {
        let state = try state(2275, fans: fans)
        for (index, slot) in HistoryBoard(state.data.screen.sample).rotors.enumerated() {
            let dial = HistoryTachometer(index: index, fan: state.readings.fans[index], slot: slot, turn: nil, contrast: false)
            let hub = try #require(dial.hub), window = dial.register.frame
            #expect(hub.width / 2 < dial.radius * HistoryTachometer.band.lowerBound)
            // The window lies inside the round dial.
            for x in [window.x, window.maxX] {
                for y in [window.y, window.maxY] { #expect(hypot(x - dial.center.x, y - dial.center.y) < hub.width / 2) }
            }
            // Fixed brass housing never expands or shrinks between 0, 800, 2275, 5500, and unknown readings.
            for rpm in [0.0, 800, 5500, .nan] {
                let otherState = try self.state(rpm, fans: fans)
                let other = HistoryTachometer(index: index, fan: otherState.readings.fans[index], slot: slot, turn: nil, contrast: false)
                #expect(other.register.frame == dial.register.frame && other.register.digitWindows == dial.register.digitWindows)
            }
        }
    }
}
