import AppKit
import Swiftal
import Testing

@testable import CydeckCore
@testable import CydeckMenu

/// `B2`: the six die tiles of the DEM board.
@MainActor
struct HistoryDieTilesTests {
    private func screen(_ edit: (inout ScreenSnapshot) -> Void = { _ in }) throws -> ScreenSnapshot {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        edit(&screen)
        return screen
    }

    private func tiles(_ screen: ScreenSnapshot, options: DisplayOptions = .init()) -> HistoryDieTiles {
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: HistoryBoard.panelHeight))
        return HistoryDieTiles(board: HistoryBoard(screen.sample), readings: state.readings, sample: screen.sample, options: options,
                               trains: state.trains, gait: .still)
    }

    private func scene(_ screen: ScreenSnapshot, options: DisplayOptions = .init()) -> RenderScene {
        let size = CGSize(width: 360, height: HistoryBoard.panelHeight)
        let state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options), size: size, pinnedPhase: 0)
        return SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                             viewport: .init(width: 360, height: Float(size.height)), scale: 2, clearColor: .clear).buildSceneSync()
    }

    private func labels(_ tiles: HistoryDieTiles, _ id: MetricID) throws -> [TextRun] {
        var out = PrimitiveEmitter(bounds: Rect2D(try #require(tiles.board.packages[id])))
        tiles.face(&out, id)
        guard id == .cpu else { return out.textRuns }
        // The dial of the CPU has its own layer.
        let layers = SwiftalEngine(root: tiles.movement, viewport: HistoryBoard.size).buildSceneSync()
        return out.textRuns + layers.textRuns
    }

    // MARK: - Readings

    @Test(arguments: [true, false])
    func everyReadingFitsItsTile(networkAvailable: Bool) throws {
        let tiles = tiles(try screen {
            $0.sample?.network.receivedBytesPerSecond = 99.5 * 1_048_576
            $0.sample?.network.sentBytesPerSecond = 11.5 * 1024
            $0.sample?.disk?.availableBytes = 99 * 1_073_741_824
            $0.sample?.sensors?.cpuTempCelsius = 101
            $0.sample?.battery = nil
            $0.sample?.sensors?.systemWatts = 125
            $0.sample?.unavailable = networkAvailable ? [] : ["network"]
        })
        for id in MetricID.allCases {
            let runs = try labels(tiles, id), texts = runs.map(\.text)
            switch id {
            case .cpu: #expect(texts == ["CPU", "23%", "101°C"])
            case .network: #expect(texts == ["NET"] + (networkAvailable ? ["↓99.5MB/s", "↑11.5KB/s"] : ["—"]))
            case .disk: #expect(texts.contains("99.0") && texts.contains("GB"))
            case .battery: #expect(texts == ["PWR", "125W"])
            default: #expect(texts.count >= 2)
            }
            let tile = Rect2D(try #require(tiles.board.packages[id]))
            for run in runs {
                #expect(CoreTextMeasurer.shared.measure(run.text, font: run.font).width <= run.frame.width + 0.1, "\(run.text)")
                #expect(run.frame.x >= tile.x && run.frame.maxX <= tile.maxX, "\(run.text)")
                #expect(run.frame.y >= tile.y && run.frame.maxY <= tile.maxY, "\(run.text)")
            }
        }
    }

    @Test func missingReadingsStayMissing() throws {
        var missing = try screen { $0.sample?.unavailable = ["cpu", "gpu", "memory", "memoryPressure", "disk", "network"] }
        missing.sample?.sensors = nil
        missing.sample?.battery = nil
        let state = SwiftalPanelState(data: PanelData(missing), size: .init(width: 360, height: HistoryBoard.panelHeight))
        let tiles = tiles(missing)
        #expect(tiles.pressure == nil && tiles.inlet == nil && tiles.outlet == nil)
        for id in [MetricID.cpu, .gpu, .memory, .disk, .network] {
            #expect(try labels(tiles, id).contains { $0.text == "—" }, "\(id)")
            #expect(tiles.spokenReading(id, state.data).hasSuffix(L10n.text("metric.unavailable")), "\(id)")
        }
    }

    @Test func tilesNeitherOverlapNorLeaveTheBoard() throws {
        let fan = try #require(try screen().sample?.sensors?.fans.first)
        for count in [0, 1, 2, 5, 10] {
            for clusters in [true, false] {
                let board = HistoryBoard(try screen {
                    $0.sample?.sensors?.fans = Array(repeating: fan, count: count)
                    if !clusters { $0.sample?.cpu.pCorePercent = nil }
                }.sample)
                let bounds = CGRect(x: 0, y: 0, width: CGFloat(HistoryBoard.size.width), height: CGFloat(HistoryBoard.size.height))
                #expect(board.packages.count == MetricID.allCases.count)
                let parts = board.rotors + board.clusters + Array(board.packages.values)
                for (index, part) in parts.enumerated() {
                    #expect(bounds.contains(part), "\(count) fans")
                    for other in parts.prefix(index) {
                        let common = part.intersection(other)
                        #expect(common.isNull || common.width < 0.01 || common.height < 0.01, "\(count) fans \(part) \(other)")
                    }
                }
            }
        }
    }

    // MARK: - Needles

    @Test func needlesSweepSettleAndTrembleOnTheGPU() throws {
        func board(cpu: Double, options: DisplayOptions = .init()) throws -> RenderScene {
            scene(try screen { $0.sample?.cpu.usagePercent = cpu }, options: options)
        }
        let drive = HistoryNeedleDrive()
        let cpu = HistoryNeedleDrive.prefix + "cpu", hot = cpu + HistoryNeedleDrive.hot
        // The first scene snaps. An unchanged reading moves nothing.
        #expect(drive.advance(try board(cpu: 25), at: 0).allSatisfy { $0.timeline.duration == 0 })
        #expect(drive.advance(try board(cpu: 25), at: 0.5).allSatisfy { !$0.id.hasPrefix(cpu) })

        // The gauge enters its danger zone and continues from the old angle in its hot layer.
        let sweep = drive.advance(try board(cpu: 85), at: 1)
        let needle = try #require(sweep.first { $0.id == hot })
        let settle = try #require(sweep.first { $0.id == hot + HistoryNeedleDrive.settle })
        #expect(abs(needle.from.rotationEuler.z + .pi / 4) < 0.001 && needle.to.rotationEuler.z > 1)
        #expect(settle.from.rotationEuler.z > 0.01 && settle.to.rotationEuler.z == 0)
        #expect(!needle.timeline.repeats && !settle.timeline.repeats)

        let tremble = try #require(drive.advance(try board(cpu: 85), at: 2).first { $0.id == hot + HistoryNeedleDrive.settle })
        #expect(tremble.timeline.repeats && tremble.from.rotationEuler.z == -tremble.to.rotationEuler.z)
        #expect(drive.advance(try board(cpu: 85), at: 3).allSatisfy { !$0.id.hasPrefix(cpu) })
    }

    @Test(arguments: [DisplayOptions(reduceMotion: true), DisplayOptions(load: .stasis, lowPower: true)])
    func stillBoardPrintsItsNeedles(_ options: DisplayOptions) throws {
        let live = scene(try screen()), still = scene(try screen(), options: options)
        #expect(live.spatialLayers.contains { $0.id.hasPrefix(HistoryNeedleDrive.prefix) })
        #expect(!still.spatialLayers.contains { $0.id.hasPrefix(HistoryNeedleDrive.prefix) })
        #expect(!still.primitives.contains { $0.motion.isAnimated })
        #expect(HistoryNeedleDrive().advance(still, at: 0).isEmpty)
        #expect(still.textRuns.map(\.text) == live.textRuns.map(\.text))
    }

    // MARK: - CPU movement

    @Test func theChainIsSharedBetweenTheBarrelAndTheFusee() throws {
        var previous: Float = 1
        for percent in 0...100 {
            let level = Float(percent) / 100, wound = HistoryFusee.wound(level)
            #expect(wound.fusee + wound.barrel == HistoryFusee.turns && wound.fusee >= 0 && wound.barrel >= 0)
            let movement = HistoryFusee(Rect2D(width: 97, height: 41), level: level, hot: false)
            // The free run of the chain lies on the turn that is being wound, between the plates.
            let y = movement.height(0) + movement.chainShift
            #expect(abs(y - movement.height(level)) < 0.001)
            #expect(y > movement.plates.top && y < movement.plates.bottom)
            // A more tightly wound spring pulls on a shorter arm.
            let arm = HistoryFusee.fuseeRadius(level)
            #expect(percent == 0 || arm < previous)
            previous = arm
        }
        #expect(HistoryFusee.wound(0) == (0, HistoryFusee.turns) && HistoryFusee.wound(1) == (HistoryFusee.turns, 0))
        let half = 1 / HistoryFusee.fuseeRadius(0.5), ends = 1 / HistoryFusee.fuseeRadius(0) + 1 / HistoryFusee.fuseeRadius(1)
        #expect(abs(half - ends / 2) < 0.0001, "torque must stay even along the fusee")
    }

    @Test func theChainClimbsWithTheNeedle() throws {
        func board(_ cpu: Double) throws -> RenderScene { scene(try screen { $0.sample?.cpu.usagePercent = cpu }) }
        func layer(_ scene: RenderScene) throws -> Float {
            try #require(scene.spatialLayers.first { $0.id == HistoryFusee.chainLayer }).declared.translation.y
        }
        let low = try board(20), high = try board(60), drive = HistoryNeedleDrive()
        #expect(try layer(high) < layer(low))
        #expect(!drive.advance(low, at: 0).contains { $0.id == HistoryFusee.chainLayer })
        let changes = drive.advance(high, at: 1)
        let climb = try #require(changes.first { $0.id == HistoryFusee.chainLayer })
        let needle = try #require(changes.first { $0.id == HistoryNeedleDrive.prefix + "cpu" })
        #expect(climb.timeline == needle.timeline && !climb.timeline.repeats)
        #expect(try climb.from.translation.y == layer(low) && climb.to.translation.y == layer(high))
        // An unchanged load leaves the chain at rest, and a drop during the climb starts from the visible place.
        #expect(!drive.advance(high, at: 3).contains { $0.id == HistoryFusee.chainLayer })
        #expect(drive.advance(low, at: 4).contains { $0.id == HistoryFusee.chainLayer })
        let turned = try #require(drive.advance(high, at: 4.05).first { $0.id == HistoryFusee.chainLayer })
        #expect(try turned.from.translation.y > layer(high) && turned.from.translation.y < layer(low))
    }

    @Test(arguments: [0, 1, 2])
    func theCPUMovementFitsItsTile(fans: Int) throws {
        let fan = try #require(try screen().sample?.sensors?.fans.first)
        let board = HistoryBoard(try screen { $0.sample?.sensors?.fans = Array(repeating: fan, count: fans) }.sample)
        let tile = Rect2D(try #require(board.packages[.cpu])), movement = HistoryFusee(tile, level: 0.5, hot: false)
        let (center, radius) = movement.dial
        #expect(center.y - radius >= tile.y && center.y + radius <= tile.maxY)
        // The chain runs free on both sides of the dial.
        #expect(movement.barrel.x + movement.barrel.r + 4 < center.x - radius)
        #expect(movement.fuseeX - HistoryFusee.fuseeRadius(0) - 4 > center.x + radius)
        for plate in [movement.title, movement.value] {
            #expect(plate.y > movement.plates.bottom && plate.maxY <= tile.maxY - 2 && plate.x >= tile.x && plate.maxX <= tile.maxX)
        }
        #expect(movement.title.maxX <= center.x - 14 && movement.value.x >= center.x + 14)
    }

    // MARK: - Review renders

    /// Writes the board under the loads, Macs and options that change its layout.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"] != nil))
    func renderBoardSnapshots() throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"]))
        func write(_ name: String, _ screen: ScreenSnapshot, width: CGFloat, _ language: L10n.Language = .ko,
                   options: DisplayOptions = .init(), zones: Bool = false) throws {
            var screen = screen
            screen.panelAppearance = .dem
            screen.debugZoneLabelsEnabled = zones
            let state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                          size: .init(width: width, height: HistoryBoard.panelHeight), language: language)
            let image = try PanelFixtures.renderPanel(state, animationClock: 0.4)
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("dem-board-\(name).png"), options: .atomic)
        }
        try write("overload-320", try PanelFixtures.cyberpsychosisScreen(), width: 320)
        try write("zones-380-ko", try PanelFixtures.screen(formFactor: .macBookPro), width: 380, zones: true)
        try write("low-power-360", try PanelFixtures.screen(formFactor: .macBookPro), width: 360,
                  options: .init(load: .stasis, lowPower: true))
        try write("contrast-320-en", try PanelFixtures.screen(formFactor: .macStudio), width: 320, .en,
                  options: .init(increaseContrast: true), zones: true)
        var air = try PanelFixtures.screen(formFactor: .macBookAir)
        try write("no-fan-360", air, width: 360)
        air.sample?.unavailable = ["cpu", "gpu", "memory", "memoryPressure", "disk", "network"]
        air.sample?.sensors = nil
        air.sample?.battery = nil
        try write("missing-360", air, width: 360)
    }
}
