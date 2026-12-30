import Foundation
import Swiftal
import simd
import Testing

@testable import CydeckCore
@testable import CydeckMenu

/// The clock of the DEM board: its count of minutes, its place and its hands.
@MainActor
struct HistoryClockTests {
    private func state(fans: Int = 2, clusters: Bool = true, minute: Int = 608, options: DisplayOptions = .init()) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        let fan = try #require(screen.sample?.sensors?.fans.first)
        screen.sample?.sensors?.fans = Array(repeating: fan, count: fans)
        if !clusters { screen.sample?.cpu.pCorePercent = nil }
        var state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight), language: .en)
        state.minute = minute
        return state
    }

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                      viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight))).buildScene()
    }

    private func clock(_ minute: Int) -> HistoryClock { HistoryClock(center: Point2D(x: 20, y: 20), radius: 16, minute: minute) }

    @Test func theMinutesFollowTheLocalClockAndNeverTurnBackAtMidnight() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Seoul"))
        func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
        let start = try date("2026-12-25T14:40:00+09:00")
        func minute(_ text: String) throws -> Int { HistoryClock.minute(at: try date(text), since: start, zone: zone) }
        #expect(try minute("2026-12-25T00:00:00+09:00") == 0)
        #expect(try minute("2026-12-25T14:40:59+09:00") == 880)
        #expect(try minute("2026-12-25T23:59:59+09:00") == 1439 && minute("2026-12-26T00:00:00+09:00") == 1440)
        // Summer time moves the hands with the local clock.
        let york = try #require(TimeZone(identifier: "America/New_York")), before = try date("2026-03-08T01:59:00-05:00")
        #expect(HistoryClock.minute(at: before, since: before, zone: york) == 119)
        #expect(HistoryClock.minute(at: before.addingTimeInterval(60), since: before, zone: york) == 180)
        #expect(clock(1440 + 65).spoken == "1:05" && clock(-1).spoken == "23:59")
        #expect(HistoryClock.seconds(at: try date("2026-12-25T14:40:17+09:00")) == 17)
    }

    @Test func theHandsPointToTheTime() {
        func turned(_ angle: Float, _ expected: Float) -> Bool { abs((angle - expected * 2 * .pi).remainder(dividingBy: 2 * .pi)) < 1e-3 }
        #expect(turned(clock(180).hourHand, 0.25) && turned(clock(180).minuteHand, 0))
        #expect(turned(clock(570).hourHand, 9.5 / 12) && turned(clock(570).minuteHand, 0.5))
        #expect(turned(clock(1440 * 30 + 15).minuteHand, 0.25))
    }

    /// A layer cannot draw outside the stage.
    @Test(arguments: [0, 1, 2, 3, 4, 5, 6, 10], [true, false])
    func theClockCoversNoInstrument(fans: Int, clusters: Bool) throws {
        let board = HistoryBoard(try state(fans: fans, clusters: clusters).data.screen.sample), (c, r) = board.clock
        #expect(c.x - r > 0 && c.x + r < HistoryBoard.size.width && c.y - r >= 3)
        for rotor in board.rotors {
            let rim = Float(min(rotor.width, rotor.height)) / 2
            #expect(simd_length(SIMD2(c.x - Float(rotor.midX), c.y - Float(rotor.midY))) >= r + rim, "\(fans) fans")
        }
        for (i, slot) in board.clusters.enumerated() {
            let dial = HistoryCoreDial.center(in: slot, isP: i == 0, rotor: board.rotors.first)
            #expect(simd_length(SIMD2(c.x, c.y) - dial) >= r + HistoryCoreDial.toothRadius, "\(fans) fans")
        }
        for tile in board.packages.values { #expect(c.y + r <= Float(tile.minY)) }
    }

    @Test func theSecondHandTurnsOnceAMinuteWithoutNewFlights() async throws {
        let drive = HistoryClockDrive(), board = await scene(try state())
        let flight = try #require(drive.advance(board, at: 100, seconds: 15).first)
        #expect(flight.id == HistoryClock.second && flight.timeline.repeats && flight.timeline.duration == 60 && flight.timeline.curve == .linear)
        #expect(abs(flight.transform(at: 100).rotationEuler.z - .pi / 2) < 1e-3)
        #expect(drive.advance(board, at: 102, seconds: 17.1).isEmpty && drive.advance(board, at: 160, seconds: 15.2).isEmpty)
        // The system clock was set.
        let woken = try #require(drive.advance(board, at: 170, seconds: 50).first)
        #expect(abs(woken.transform(at: 170).rotationEuler.z - 50 / 60 * 2 * .pi) < 1e-3)
        // A new fan count moves the clock, and Swiftal then drops the flight.
        #expect(drive.advance(await scene(try state(fans: 1)), at: 171, seconds: 51).count == 1)
        // The loop ends with its layer.
        let still = await scene(try state(options: .init(reduceMotion: true)))
        #expect(drive.advance(still, at: 172, seconds: 52).map(\.timeline.repeats) == [false])
        #expect(drive.advance(still, at: 173, seconds: 53).isEmpty)
    }

    @Test(arguments: [DisplayOptions(), DisplayOptions(reduceMotion: true), DisplayOptions(load: .stasis, lowPower: true)])
    func everyBoardShowsAndSpeaksTheTime(_ options: DisplayOptions) async throws {
        let first = await scene(try state(minute: 608, options: options)), next = await scene(try state(minute: 609, options: options))
        func hand(_ scene: RenderScene) throws -> Float {
            try #require(scene.spatialLayers.first { $0.id.hasSuffix("clock.minute") }).declared.rotationEuler.z
        }
        #expect(try abs(hand(next) - hand(first) - 2 * .pi / 60) < 1e-3)
        #expect(first.spatialLayers.contains { $0.id == HistoryClock.second } == !options.still)
        #expect(first.accessibilityNodes.first { $0.identifier == "history.b1" }?.label?.hasSuffix("10:08") == true)
        #expect(try state(minute: 608) != state(minute: 609))
        // Even on a fanless Mac without per-core telemetry, VoiceOver still speaks the clock time.
        let bare = await scene(try state(fans: 0, clusters: false, minute: 608, options: options))
        let spoken = try #require(bare.accessibilityNodes.first { $0.identifier == "history.b1" })
        #expect(spoken.label == "10:08" && spoken.frame.width > 0 && spoken.frame.height > 0)
    }
}
