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
        return out.textRuns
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
            case .cpu: #expect(texts == ["CPU", "101°C", "23%"])
            case .network: #expect(texts.filter { !["K", "M"].contains($0) } == ["NET"] + (networkAvailable ? ["↓99.5MB/s", "↑11.5KB/s"] : ["—"]))
            case .disk: #expect(texts.first == "SSD" && texts.last == "99.0GB")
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

    // MARK: - Motion

    @Test func partsGlideToANewReadingOnTheGPU() throws {
        func board(_ cpu: Double) throws -> RenderScene { scene(try screen { $0.sample?.cpu.usagePercent = cpu }) }
        let pinion = HistoryGlideDrive.prefix + "cpu.pinion", drive = HistoryGlideDrive()
        func place(_ scene: RenderScene) throws -> Float {
            try #require(scene.spatialLayers.first { $0.id == pinion }).declared.translation.x
        }
        let low = try board(20), high = try board(60)
        #expect(try place(high) > place(low))
        // The first scene snaps. An unchanged reading moves nothing.
        #expect(drive.advance(low, at: 0).allSatisfy { $0.timeline.duration == 0 })
        #expect(drive.advance(low, at: 0.5).isEmpty)
        let glide = try #require(drive.advance(high, at: 1).first { $0.id == pinion })
        #expect(try glide.from.translation.x == place(low) && glide.to.translation.x == place(high))
        #expect(glide.timeline.duration == HistoryGlideDrive.duration && !glide.timeline.repeats)
        // A drop during the glide starts from the visible place.
        #expect(drive.advance(low, at: 4).contains { $0.id == pinion })
        let turned = try #require(drive.advance(high, at: 4.05).first { $0.id == pinion })
        #expect(try turned.from.translation.x < place(high) && turned.from.translation.x > place(low))
        // Without its layer the part forgets its place, so it snaps when it returns.
        #expect(drive.advance(scene(try screen(), options: .init(reduceMotion: true)), at: 6).isEmpty)
        #expect(drive.advance(high, at: 7).allSatisfy { $0.timeline.duration == 0 })
    }

    @Test(arguments: [DisplayOptions(reduceMotion: true), DisplayOptions(load: .stasis, lowPower: true)])
    func aStillBoardShowsTheSamePartsWithoutMotion(_ options: DisplayOptions) throws {
        func parts(_ scene: RenderScene) -> Set<String> {
            Set(scene.spatialLayers.map { $0.id.replacingOccurrences(of: HistoryGlideDrive.prefix, with: "history.part.") }.filter { $0.hasPrefix("history.part.") })
        }
        for battery in [true, false] {
            let screen = try screen { if !battery { $0.sample?.battery = nil } }
            let live = scene(screen), still = scene(screen, options: options)
            #expect(parts(live) == parts(still) && !parts(still).isEmpty)
            #expect(!still.spatialLayers.contains { $0.id.hasPrefix(HistoryGlideDrive.prefix) })
            #expect(!still.primitives.contains { $0.motion.isAnimated })
            #expect(still.textRuns.map(\.text) == live.textRuns.map(\.text))
        }
    }

    @Test func numberWheelsTurnFromTheOldDigitToTheNewOne() throws {
        var figures = HistoryFigures()
        func board(_ cpu: Double) throws -> RenderScene {
            let screen = try screen { $0.sample?.cpu.usagePercent = cpu }
            var state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: HistoryBoard.panelHeight), pinnedPhase: 0)
            figures.update(HistoryFigures.current(state.readings, screen.sample))
            state.figures = figures
            return SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                 viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight)), scale: 2, clearColor: .clear).buildSceneSync()
        }
        func wheels(_ scene: RenderScene) -> [String] { scene.spatialLayers.map(\.id).filter { $0.hasPrefix(HistoryGlideDrive.roll) } }
        let drive = HistoryGlideDrive(), first = try board(23)
        #expect(wheels(first).isEmpty && first.textRuns.contains { $0.text == "23%" })
        _ = drive.advance(first, at: 0)

        // Only the last digit turns. The wheel shows one old and one new digit, and nothing between them.
        let up = try board(28), out = "history.roll.cpu.1.out", into = "history.roll.cpu.1.in"
        #expect(Set(wheels(up)) == [out, into])
        let texts = up.textRuns.map(\.text)
        #expect(texts.contains("2 %") && texts.contains(" 3 ") && texts.contains(" 8 ") && !texts.contains("28%"))
        let turn = drive.advance(up, at: 1).filter { $0.id.hasPrefix(HistoryGlideDrive.roll) }
        let leaves = try #require(turn.first { $0.id == out }), comes = try #require(turn.first { $0.id == into })
        #expect(leaves.from.rotationEuler.x == 0 && leaves.to.rotationEuler.x == .pi / 2 && leaves.to.opacity == 0)
        #expect(comes.from.rotationEuler.x == -.pi / 2 && comes.to.rotationEuler.x == 0 && comes.to.opacity == 1)
        #expect(leaves.to.anchor.z < 0, "the axle lies behind the window")
        // The same reading does not turn them again.
        #expect(!drive.advance(try board(28), at: 2).contains { $0.id.hasPrefix(HistoryGlideDrive.roll) })
        // A lower figure turns back.
        let down = drive.advance(try board(23), at: 3)
        #expect(try #require(down.first { $0.id == "history.roll.cpu.2.out" }).to.rotationEuler.x == -.pi / 2)
        // Another length turns every wheel, and the unit stands still.
        let full = try board(100)
        #expect(full.textRuns.contains { $0.text == "100 " } && full.textRuns.contains { $0.text == "   %" })
        // A board that comes back shows its figures at rest.
        #expect(!HistoryGlideDrive().advance(full, at: 5).contains { $0.id.hasPrefix(HistoryGlideDrive.roll) })
    }

    @Test func aFigureWithoutDigitsDoesNotTurn() {
        var figures = HistoryFigures()
        for text in ["—", "12%", "—"] {
            figures.update(["cpu": .init(text: text, value: 0)])
            #expect(figures.turns["cpu"]?.previous == nil)
        }
        figures.update([:])
        #expect(figures.turns.isEmpty)
    }

    // MARK: - Mechanisms

    @Test(arguments: [true, false])
    func everyMetricDrivesItsOwnMechanism(battery: Bool) throws {
        let ids = scene(try screen { if !battery { $0.sample?.battery = nil } }).spatialLayers.map(\.id)
        for part in ["cpu.pinion", "gpu.blade.0", "memory.finger", "disk.drawer", "network.tubes", battery ? "power.chain" : "power.piston"] {
            #expect(ids.contains { $0.hasSuffix(part) }, "\(part)")
        }
        #expect(ids.contains { $0.hasSuffix("power.chain") } == battery)
    }

    @Test func morePinionTravelEngagesMoreTeeth() {
        #expect(HistoryCalculator.engaged(0) == 0 && HistoryCalculator.engaged(1) == HistoryCalculator.teeth)
        for percent in 0...100 where percent % 9 != 5 {
            let level = Float(percent) / 100
            let drum = HistoryCalculator(frame: Rect2D(width: 97, height: 41), level: level, hot: false, rotor: .init(), blurred: false)
            let pinion = drum.run.from + drum.travel
            // The pinion stands over exactly the teeth that count as engaged.
            #expect((1...HistoryCalculator.teeth).filter { drum.start(ofTooth: $0) <= pinion + 0.001 }.count == HistoryCalculator.engaged(level), "\(percent) %")
        }
    }

    @Test func theIrisOpensWithTheLoadAndLeaksNoLight() {
        let q = HistoryLantern.pinRadius, half = HistoryLantern.bladeWidth / 2
        for percent in stride(from: 0, through: 100, by: 20) {
            let level = Float(percent) / 100, turn = HistoryLantern.turn(level), hole = HistoryLantern.opening * level
            func covered(_ x: Float, _ y: Float) -> Bool {
                (0..<HistoryLantern.blades).contains { k in
                    let a = Float(k) * 2 * .pi / Float(HistoryLantern.blades), px = q * cos(a), py = q * sin(a)
                    // Turn the point back into the open pose of the blade.
                    let bx = px + (x - px) * cos(turn) + (y - py) * sin(turn), by = py - (x - px) * sin(turn) + (y - py) * cos(turn)
                    let along = (atan2(by, bx) - a + 4 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
                    return abs((bx * bx + by * by).squareRoot() - q) <= half && along <= HistoryLantern.bladeSpan
                }
            }
            for i in 0..<48 {
                let a = Float(i) * .pi / 24
                #expect(!(hole > 0.03 && covered((hole - 0.02) * cos(a), (hole - 0.02) * sin(a))), "the hole at \(percent) %")
                for r in stride(from: hole + 0.03, through: HistoryLantern.opening, by: 0.05) {
                    #expect(covered(r * cos(a), r * sin(a)), "a gap at \(percent) %")
                }
            }
        }
    }

    @Test(arguments: [49.6, 60] as [Float], [78, 102, 142] as [Float])
    func theSpringFillsTheRoomAboveTheCams(width: Float, height: Float) {
        for percent in stride(from: 0, through: 100, by: 5) {
            let level = Float(percent) / 100
            let stack = HistoryCamStack(frame: Rect2D(width: width, height: height), level: level, hot: false, pressure: nil, rotor: .init())
            #expect(stack.travel > 20 && stack.springScale > 0 && stack.springScale <= 1)
            #expect(stack.foot + stack.shift > stack.frame.y + 8 && stack.foot < height - HistoryCamStack.textHeight)
            let pitch = stack.travel / Float(HistoryCamStack.cams)
            #expect(Float(HistoryCamStack.complete(level)) * pitch <= -stack.shift + 0.001)
        }
    }

    @Test func theDrawersHoldTheUsedPartOfTheDisk() {
        for percent in 0...100 {
            let (full, part) = HistoryCabinet.filled(Float(percent) / 100)
            #expect(abs((Float(full) + part) / Float(HistoryCabinet.drawers) - Float(percent) / 100) < 0.001 && full <= HistoryCabinet.drawers)
        }
        let cabinet = HistoryCabinet(frame: Rect2D(width: 49.6, height: 78), level: 0.5, hot: false, active: false, still: false)
        for i in 0..<HistoryCabinet.drawers {
            let slot = cabinet.slot(i)
            #expect(slot.x >= cabinet.body.x && slot.maxX <= cabinet.body.maxX && slot.y >= cabinet.body.y && slot.maxY <= cabinet.body.maxY)
            #expect(slot.height > 3)
        }
    }

    @Test func moreTrafficSendsMoreAndFasterCapsules() {
        #expect(HistoryPost.capsules(0) == 0 && HistoryPost.capsules(0.01) == 1 && HistoryPost.capsules(1) == 3)
        #expect(HistoryPost.pace(1) > HistoryPost.pace(0.2))
    }

    @Test func everyRateAndTemperatureMovesAnInstrument() throws {
        func rider(_ bytes: Double) throws -> Float {
            let scene = scene(try screen { $0.sample?.network.receivedBytesPerSecond = bytes })
            return try #require(scene.spatialLayers.first { $0.id == HistoryGlideDrive.prefix + "network.rider.0" }).declared.translation.x
        }
        #expect(try rider(0) == 0 && rider(50_000) > rider(2_000) && rider(50_000_000) > rider(50_000))
        #expect(HistoryFoundry.mercury(20) == 0 && HistoryFoundry.mercury(60) == 0.5 && HistoryFoundry.mercury(130) == 1)
        // A mercury thread for each measured temperature, and none without a sensor.
        func threads(_ id: MetricID, _ edit: (inout ScreenSnapshot) -> Void = { _ in }) throws -> Int {
            var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
            tiles(try screen(edit)).face(&out, id)
            return out.primitives.count { $0.kind == .lineSegment && [HistoryFoundry.amberWarm, HistoryFoundry.rustBright].contains($0.fill) && $0.borderWidth > 2 }
        }
        for id in [MetricID.cpu, .gpu, .disk] {
            #expect(try threads(id) == 1, "\(id)")
            #expect(try threads(id) { $0.sample?.sensors = nil } == 0, "\(id)")
        }
    }

    @Test func theEngineFollowsTheMeasuredPower() throws {
        var trains = HistoryTrains()
        let pace = HistoryPace(p: 20, e: 20, options: .init())
        trains.update(pace, level: 0, power: 0.1, at: 10)
        let slow = trains.engine
        trains.update(pace, level: 0, power: 0.9, at: 20)
        #expect(trains.engine.rate > slow.rate && slow.isSpinning)
        #expect(abs((trains.engine.cycles(at: 20) - slow.cycles(at: 20)).remainder(dividingBy: 1)) < 1e-4)
        trains.update(pace, level: 0, power: nil, at: 30)
        #expect(!trains.engine.isSpinning)
        // Equal steps of power lift the sleeve by equal steps.
        #expect(abs(cos(HistoryEngine.spread(0.5)) * 2 - cos(HistoryEngine.spread(0)) - cos(HistoryEngine.spread(1))) < 0.0001)
        #expect(HistoryEngine.spread(1) > HistoryEngine.spread(0) && HistoryEngine.spread(1) < .pi / 2)
        // The wheel needs three frames or more for one spoke at full power.
        #expect(Motion.loopFPS / (HistoryEngine.speed(1) * 6) >= 3)
        // The rod reaches the cylinder at both ends of its way.
        let engine = HistoryEngine(frame: Rect2D(width: 99, height: 39), level: 1, hot: false, rotor: .init())
        #expect(engine.wheel.center.x + engine.wheel.radius < engine.cylinder.x)
    }

    @Test func theChainIsSharedBetweenTheBarrelAndTheFusee() {
        var previous: Float = 1
        for percent in 0...100 {
            let level = Float(percent) / 100, wound = HistoryFusee.wound(level)
            #expect(wound.fusee + wound.barrel == HistoryFusee.turns && wound.fusee >= 0 && wound.barrel >= 0)
            let movement = HistoryFusee(frame: Rect2D(width: 99, height: 34), level: level, hot: false, rotor: .init(), blurred: false)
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

    @Test(arguments: [0, 1, 2])
    func theCalculatorFitsItsTile(fans: Int) throws {
        let fan = try #require(try screen().sample?.sensors?.fans.first)
        let board = HistoryBoard(try screen { $0.sample?.sensors?.fans = Array(repeating: fan, count: fans) }.sample)
        let tile = Rect2D(try #require(board.packages[.cpu]))
        let work = HistoryCalculator(frame: tile, level: 1, hot: false, rotor: .init(), blurred: false), labels = work.labels
        #expect(work.shaftY - work.pinionRadius >= tile.y && work.drumY + work.drumRadius < labels.title.y)
        #expect(work.run.from + work.travel < tile.maxX - 12)
        #expect(labels.title.maxX < labels.temperature.x && labels.temperature.maxX < labels.value.x)
        #expect(labels.title.x >= tile.x && labels.value.maxX <= tile.maxX && labels.value.maxY <= tile.maxY - 2)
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
