import AppKit
import Metal
import Swiftal
import Testing
import simd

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

    /// Every tile of a Mac without a battery at one load. The band of the SSD tile shows the free part.
    private func screen(load: Double, _ edit: (inout ScreenSnapshot) -> Void = { _ in }) throws -> ScreenSnapshot {
        try screen {
            $0.sample?.battery = nil
            $0.sample?.sensors?.systemWatts = load
            $0.sample?.cpu.usagePercent = load
            $0.sample?.cpu.pCorePercent = load
            $0.sample?.cpu.eCorePercent = load
            $0.sample?.gpu?.usagePercent = load
            $0.sample?.memory.totalBytes = 100
            $0.sample?.memory.usedBytes = UInt64(load)
            $0.sample?.disk?.totalBytes = 100
            $0.sample?.disk?.availableBytes = UInt64(load)
            $0.sample?.network.receivedBytesPerSecond = load / 100 * SystemStrain.saturatedNetworkBytesPerSecond
            $0.sample?.network.sentBytesPerSecond = 0
            edit(&$0)
        }
    }

    private func tiles(_ screen: ScreenSnapshot, options: DisplayOptions = .init()) -> HistoryDieTiles {
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: HistoryBoard.panelHeight))
        return HistoryDieTiles(board: HistoryBoard(screen.sample), readings: state.readings, sample: screen.sample, options: options,
                               trains: state.trains, gait: .still)
    }

    private func scene(_ screen: ScreenSnapshot, options: DisplayOptions = .init(), scale: Float = 2) async -> RenderScene {
        let size = CGSize(width: 360, height: HistoryBoard.panelHeight)
        let state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options), size: size, pinnedPhase: 0)
        return await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                             viewport: .init(width: 360, height: Float(size.height)), scale: scale, clearColor: .clear).buildScene()
    }

    private func labels(_ tiles: HistoryDieTiles, _ id: MetricID) throws -> [TextRun] {
        var out = PrimitiveEmitter(bounds: Rect2D(try #require(tiles.board.packages[id])))
        tiles.face(&out, id)
        tiles.drawRegisterDigits(&out, id)
        tiles.drawRegisterBezels(&out, id)
        // An engraved name is printed twice: the lit edge, then the letter.
        return out.textRuns.filter { $0.color != HistoryFoundry.engravedEdge }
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
            let regs = tiles.registers(id)
            switch id {
            case .cpu: #expect(texts == ["CPU", "2", "3", "%"])
            case .network:
                #expect(texts.filter { !["K", "M"].contains($0) } == ["NET"]
                    + (networkAvailable ? ["9", "9", "5", "MB/s", "1", "1", "5", "KB/s", "↓", "↑"] : ["—", "—", "↓", "↑"]))
                #expect(regs.count == 2 && regs[0].slots.hasTenths == networkAvailable && regs[1].slots.hasTenths == networkAvailable)
            case .disk:
                #expect(texts == ["SSD", "9", "9", "0", "GB"] && regs.first?.slots.hasTenths == true)
            case .battery:
                #expect(texts == ["PWR", "1", "2", "5", "W"])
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

    /// VoiceOver gets each measurement of a tile, whichever other one is missing.
    @Test func everyAvailableMeasurementIsSpokenOnItsOwn() throws {
        func spoken(_ id: MetricID, _ edit: (inout ScreenSnapshot) -> Void) throws -> String {
            var screen = try screen {
                $0.sample?.cpu.usagePercent = 23
                $0.sample?.gpu?.usagePercent = 41
                $0.sample?.sensors?.cpuTempCelsius = 51
                $0.sample?.sensors?.gpuTempCelsius = 52
                $0.sample?.sensors?.ssdTempCelsius = 53
                $0.sample?.disk?.totalBytes = 1000 * 1_073_741_824
                $0.sample?.disk?.availableBytes = 250 * 1_073_741_824
            }
            edit(&screen)
            let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: HistoryBoard.panelHeight))
            return tiles(screen).spokenReading(id, state.data)
        }
        try L10n.withLocale("en") {
            for (id, load, heat) in [(MetricID.cpu, "23%", "51.0°C"), (.gpu, "41%", "52.0°C"), (.disk, "75% used", "53.0°C")] {
                let both = try spoken(id) { _ in }
                #expect(both.contains(load) && both.contains(heat), "\(both)")
                let cold = try spoken(id) { $0.sample?.sensors = nil }
                #expect(cold.contains(load) && !cold.contains("°C"), "\(cold)")
                let idle = try spoken(id) { $0.sample?.unavailable = [id.rawValue] }
                #expect(idle.contains("Unavailable") && idle.contains(heat) && !idle.contains(load), "\(idle)")
            }
            #expect(try spoken(.disk) { _ in }.contains("250"))
            // The pressure has its own sensor, and the spring shows it without the load.
            let pressed = try spoken(.memory) {
                $0.sample?.unavailable = ["memory"]
                $0.sample?.memory.pressure = "critical"
            }
            #expect(pressed.contains("Unavailable") && pressed.contains("Critical memory pressure"), "\(pressed)")
            let battery = try #require(try screen().sample?.battery)
            #expect(try spoken(.battery) { _ in }.hasPrefix("BAT, Battery, \(battery.percent)%"))
            let watts = try spoken(.battery) { $0.sample?.battery = nil; $0.sample?.sensors?.systemWatts = 37 }
            #expect(watts.hasPrefix("PWR, Power, 37W"), "\(watts)")
            let plug = try spoken(.battery) { $0.sample?.battery = nil; $0.sample?.sensors = nil }
            #expect(plug.hasPrefix("PWR, Power, " + L10n.text("power.ac")), "\(plug)")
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

    @Test func partsGlideToANewReadingOnTheGPU() async throws {
        func board(_ cpu: Double) async throws -> RenderScene { await scene(try screen { $0.sample?.cpu.usagePercent = cpu }) }
        let pinion = "cpu.pinion", drive = HistoryGlideDrive()
        func place(_ scene: RenderScene) throws -> Float {
            try #require(scene.spatialLayers.first { $0.id.hasSuffix(pinion) }).declared.translation.x
        }
        let low = try await board(20), high = try await board(60)
        #expect(try place(high) > place(low))
        // The first scene snaps. An unchanged reading moves nothing.
        #expect(drive.advance(low, at: 0).allSatisfy { $0.timeline.duration == 0 })
        #expect(drive.advance(low, at: 0.5).isEmpty)
        let glide = try #require(drive.advance(high, at: 1).first { $0.id.hasSuffix(pinion) })
        #expect(try glide.from.translation.x == place(low) && glide.to.translation.x == place(high))
        #expect(glide.timeline.duration == HistoryGlideDrive.duration && glide.timeline.curve == .easeInOut && !glide.timeline.repeats)
        // A drop during the glide starts from the visible place.
        #expect(drive.advance(low, at: 4).contains { $0.id.hasSuffix(pinion) })
        let turned = try #require(drive.advance(high, at: 4.05).first { $0.id.hasSuffix(pinion) })
        #expect(try turned.from.translation.x < place(high) && turned.from.translation.x > place(low))
        // Without its layer the part forgets its place, so it snaps when it returns.
        #expect(drive.advance(await scene(try screen(), options: .init(reduceMotion: true)), at: 6).isEmpty)
        #expect(drive.advance(high, at: 7).allSatisfy { $0.timeline.duration == 0 })
    }

    /// Light parts are quick. The heavy works take longer.
    @Test func heavyWorksEaseWithTheirMass() async throws {
        let drive = HistoryGlideDrive(), hot = await scene(try screen(load: 82)), cool = await scene(try screen(load: 10))
        _ = drive.advance(hot, at: 0)
        for (scene, now) in [(cool, 2.0), (hot, 5)] {
            let flights = drive.advance(scene, at: now)
            for (part, duration) in [("cpu.pinion", HistoryGlideDrive.duration), ("gpu.blade.0", HistoryGlideDrive.duration), ("memory.finger", HistoryGlideDrive.heavyDuration)] {
                let flight = try #require(flights.first { $0.id == HistoryGlideDrive.prefix + part }, "\(part)")
                #expect(flight.timeline.duration == duration && flight.timeline.curve == .easeInOut && flight.from != flight.to, "\(part)")
            }
        }
    }

    private func panel(_ load: Double, contrast: Bool = false, _ edit: (inout ScreenSnapshot) -> Void = { _ in }) throws -> SwiftalPanelState {
        SwiftalPanelState(data: PanelData(try screen(load: load, edit)), theme: Theme(options: .init(increaseContrast: contrast)),
                          size: .init(width: 360, height: HistoryBoard.panelHeight), pinnedPhase: 0)
    }

    /// Hot metal is red, and cold metal is grey, brass and green. So red minus blue is the heat that the eye sees.
    private func heat(_ picture: ShownBoard.Picture) -> Double {
        var sum = 0
        for y in 0..<picture.height { for x in 0..<picture.width { let c = picture[x, y]; sum += c.x - c.z } }
        return Double(sum) / Double(picture.width * picture.height)
    }

    @Test(arguments: [(10.0, 82.0), (82, 10), (45, 70), (100, 5)], [false, true])
    func heatEasesFromTheOldLookToTheNewOne(_ loads: (Double, Double), contrast: Bool) async throws {
        let board = ShownBoard()
        await board.show(try panel(loads.0, contrast: contrast), at: 10)
        let old = heat(try await board.picture(at: 12))
        await board.show(try panel(loads.1, contrast: contrast), at: 12)
        var steps: [Double] = []
        for age in stride(from: 0, through: 0.8, by: 0.05) { steps.append(heat(try await board.picture(at: 12 + age))) }
        let end = try await board.picture(at: 12.9)
        // A board that rests at the new load draws the same picture without the layers.
        await board.show(try panel(loads.1, contrast: contrast), at: 12.9)
        #expect(!board.scene.spatialLayers.contains { $0.id.hasPrefix(HistoryChange.prefix) })
        let rest = try await board.picture(at: 12.9), new = heat(rest)
        #expect(end.largestDifference(to: rest).value == 0)
        // The figures and the red of an alert are new at once. All heat starts and stops gently.
        let ways = steps.map { ($0 - old) / (new - old) }
        #expect(abs(ways[0]) < 0.1 && ways[1] - ways[0] < 0.05 && ways[8] > 0.35 && ways[8] < 0.75 && abs(ways[16] - 1) < 0.02, "\(ways)")
        #expect(zip(ways, ways.dropFirst()).allSatisfy { $1 - $0 < 0.14 }, "\(ways)")
    }

    /// The next change can come before the last one is over.
    @Test func heatTurnsBackOnTheWayWithoutAJump() async throws {
        let board = ShownBoard()
        await board.show(try panel(10), at: 10)
        let cold = heat(try await board.picture(at: 12))
        await board.show(try panel(82), at: 12)
        let hot = heat(try await board.picture(at: 12.9)), before = heat(try await board.picture(at: 12.35))
        #expect((before - cold) / (hot - cold) > 0.4)
        await board.show(try panel(10), at: 12.35)
        let after = heat(try await board.picture(at: 12.35)), later = heat(try await board.picture(at: 12.75))
        #expect(abs(after - before) < 0.1 * (hot - cold), "\(before) -> \(after)")
        #expect(later < after && later > cold)
        #expect(abs(heat(try await board.picture(at: 13.25)) - cold) < 0.02 * (hot - cold))
    }

    /// An alert is red at once. When it goes, its rim goes on from full red, also when it lasted for a moment only.
    /// The heat of the Mac can raise an alert on a tile with little load.
    @Test(arguments: [(95.0, 80.0), (95, 15), (15, 15)], [0.2, 2]) func anAlertIsRedAtOnceAndLeavesFromRed(_ loads: (Double, Double), _ length: Double) async throws {
        let board = ShownBoard(), after = loads.1, hot = try panel(loads.0) { if loads.0 == 15 { $0.sample?.thermalState = "serious" } }
        await board.show(try panel(15), at: 10)
        #expect(try hot.data.slotFault(.cpu) != .none && panel(after).data.slotFault(.cpu) == .none)
        let box = Rect2D(try #require(HistoryBoard(try screen().sample).packages[.cpu]))
        let origin = try #require(board.scene.spatialLayers.first { $0.id == "history.height.registers.still" }).frame.origin
        /// The most red on the way through the left rim of the tile.
        func red(at now: Double) async throws -> Int {
            let picture = try await board.picture(at: now), y = Int((origin.y + box.midY) * 2)
            return (Int((origin.x + box.x) * 2)...Int((origin.x + box.x + 3) * 2)).map { picture[$0, y].x - picture[$0, y].z }.max() ?? 0
        }
        let brass = try await red(at: 12)
        await board.show(hot, at: 12)
        let alert = try await red(at: 12)
        await board.show(try panel(after), at: 12 + length)
        var steps: [Int] = []
        for age in [0, 0.1, 0.2, 0.3, 0.4, 0.6, 0.81] { steps.append(try await red(at: 12 + length + age)) }
        #expect(alert > brass + 40 && steps[0] == alert, "\(brass) \(alert) \(steps)")
        // Metal that is still hot stays red.
        if after == 80 {
            #expect(steps.allSatisfy { $0 == alert }, "\(steps)")
        } else {
            #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 > $1 } && steps.last == brass, "\(steps)")
        }
    }

    /// An alert that comes or goes with the load must not stop the glides of its tile.
    @Test func anAlertLetsThePartsOfItsTileGlide() async throws {
        let calm = try screen(load: 15), alert = try screen(load: 95), drive = HistoryGlideDrive()
        #expect(PanelData(alert).slotFault(.cpu) != .none && PanelData(calm).slotFault(.cpu) == .none)
        _ = drive.advance(await scene(calm), at: 0)
        for (screen, now) in [(alert, 2.0), (calm, 4)] {
            let flights = drive.advance(await scene(screen), at: now)
            for part in ["cpu.pinion", "cpu.heat", "gpu.blade.0"] {
                #expect(flights.contains { $0.id == HistoryGlideDrive.prefix + part && $0.timeline.duration > 0 && $0.from != $0.to }, "\(part) at \(now) s")
            }
        }
    }

    /// Sleeve, arms and balls of the governor are one linkage. A new power moves them all at once, and no old one fades over the new one.
    @Test(arguments: [(10.0, 90.0), (90, 10)]) func theGovernorStaysJoinedWhileThePowerChanges(_ loads: (Double, Double)) async throws {
        let part = "power.governor", board = ShownBoard(), rest = ShownBoard()
        func shapes(_ scene: RenderScene) throws -> [Rect2D] {
            let layers = scene.spatialLayers.filter { $0.id.contains(part) || $0.id.contains("power.sleeve") }
            #expect(layers.map(\.id) == ["history.part." + part])
            let group = UInt32(try #require(layers.first).groupId)
            return scene.primitives.filter { $0.scrollGroup == group }.map(\.frame)
        }
        await board.show(try panel(loads.0), at: 10)
        let old = try shapes(board.scene)
        await board.show(try panel(loads.1), at: 12)
        await rest.show(try panel(loads.1), at: 12)
        // The flywheel beside it eases its heat.
        #expect(board.scene.spatialLayers.contains { $0.id.hasPrefix(HistoryChange.fade.layer("power.")) })
        #expect(try shapes(board.scene) == shapes(rest.scene) && shapes(board.scene) != old)
    }

    /// The hot part of the shaft is squeezed to a low reading. It must stay a thin bar and must not run out over the board.
    @Test(arguments: [0.0, 1, 5, 15, 50], [false, true]) func aSqueezedGaugeChangesNoPixelOutsideItself(_ load: Double, _ contrast: Bool) async throws {
        for scale in [Float(1), 2] {
            let reaches = try await scene(try screen(load: load), options: .init(increaseContrast: contrast), scale: scale).reachOfSqueezedLayers()
            #expect(reaches[HistoryGlideDrive.prefix + "cpu.heat"] != nil)
            for (id, reach) in reaches.sorted(by: { $0.key < $1.key }) { #expect(reach <= 0.75, "\(id) runs \(reach) pt out at \(load) %, \(scale)x") }
        }
    }

    /// The parts of one mechanism must not part when their tile gets a new height.
    @Test func aTileThatMovesSnapsAllItsParts() async throws {
        let fan = try #require(try screen().sample?.sensors?.fans.first)
        func board(fans: Int) async throws -> RenderScene {
            await scene(try screen {
                $0.sample?.sensors?.fans = Array(repeating: fan, count: fans)
                $0.sample?.memory.totalBytes = 1000
                $0.sample?.memory.usedBytes = 1000
            })
        }
        let drive = HistoryGlideDrive(), one = try await board(fans: 1), none = try await board(fans: 0)
        _ = drive.advance(one, at: 0)
        for (scene, now) in [(none, 5.0), (one, 9)] {
            let flights = drive.advance(scene, at: now)
            for part in ["memory.spring", "memory.cam", "memory.finger", "cpu.pinion", "gpu.blade.0"] {
                let flight = try #require(flights.first { $0.id.hasSuffix(part) }, "\(part)")
                #expect(flight.transform(at: now) == flight.to, "\(part)")
            }
        }
    }

    /// The tile prints a dash at once, so its gauge must not still show the last load.
    @Test func aReadingThatComesOrGoesSnapsItsGauge() async throws {
        func board(_ id: String, missing: Bool) async throws -> RenderScene {
            await scene(try screen {
                $0.sample?.gpu?.usagePercent = 100
                $0.sample?.cpu.usagePercent = 100
                $0.sample?.memory.totalBytes = 1000
                $0.sample?.memory.usedBytes = 1000
                if missing { $0.sample?.unavailable = [id] }
            })
        }
        for (id, part) in [("gpu", "gpu.blade.3"), ("cpu", "cpu.pinion"), ("memory", "memory.finger")] {
            let drive = HistoryGlideDrive()
            // Losing `cpu` also takes the core dials, and the tiles move. The other two stay in place.
            _ = drive.advance(try await board(id, missing: false), at: 0)
            for (missing, now) in [(true, 5.0), (false, 9)] {
                let flight = try #require(drive.advance(try await board(id, missing: missing), at: now).first { $0.id.hasSuffix(part) }, "\(part)")
                #expect(flight.transform(at: now) == flight.to, "\(part) missing: \(missing)")
            }
        }
    }

    @Test(arguments: [DisplayOptions(reduceMotion: true), DisplayOptions(load: .stasis, lowPower: true)])
    func aStillBoardShowsTheSamePartsWithoutMotion(_ options: DisplayOptions) async throws {
        func parts(_ scene: RenderScene) -> Set<String> {
            Set(scene.spatialLayers.map { $0.id.replacingOccurrences(of: HistoryGlideDrive.prefix, with: "history.part.") }.filter { $0.hasPrefix("history.part.") })
        }
        for battery in [true, false] {
            let screen = try screen { if !battery { $0.sample?.battery = nil } }
            let live = await scene(screen), still = await scene(screen, options: options)
            #expect(parts(live) == parts(still) && !parts(still).isEmpty)
            #expect(!still.spatialLayers.contains { $0.id.hasPrefix(HistoryGlideDrive.prefix) || $0.id.hasPrefix(HistoryChange.prefix) })
            #expect(!still.primitives.contains { $0.motion.isAnimated })
            #expect(still.textRuns.map(\.text) == live.shownRuns.map(\.text))
        }
    }

    @Test func numberWheelsTurnFromTheOldDigitToTheNewOne() async throws {
        var figures = HistoryFigures()
        func board(_ cpu: Double) async throws -> RenderScene {
            let screen = try screen { $0.sample?.cpu.usagePercent = cpu }
            var state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: HistoryBoard.panelHeight), pinnedPhase: 0)
            figures.update(HistoryFigures.current(state.readings, screen.sample))
            state.figures = figures
            return await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                 viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight)), scale: 2, clearColor: .clear).buildScene()
        }
        func wheels(_ scene: RenderScene) -> [String] { scene.spatialLayers.map(\.id).filter { $0.hasPrefix(HistoryGlideDrive.roll) } }
        func layerText(_ scene: RenderScene, _ id: String) -> String {
            guard let group = scene.spatialLayers.first(where: { $0.id == id })?.groupId else { return "" }
            return scene.textRuns.filter { $0.scrollGroup == UInt32(group) }.sorted { $0.frame.x < $1.frame.x }.map(\.text).joined()
        }
        let drive = HistoryGlideDrive(), first = try await board(23)
        #expect(wheels(first).isEmpty)
        // Stationary digits and rolling digits share the exact same z-plane, behind the opaque cut-out bezel.
        let stillZ = try #require(first.spatialLayers.first { $0.id == "history.height.registers.still" }).declared.translation.z
        let bezelZ = try #require(first.spatialLayers.first { $0.id == "history.height.registers.bezel" }).declared.translation.z
        #expect(stillZ == HistoryRegister.height && bezelZ == HistoryRegister.bezelHeight && bezelZ > stillZ)
        _ = drive.advance(first, at: 0)

        // Only the last digit turns. The wheel shows one old and one new digit, and nothing between them.
        let up = try await board(28), out = "history.roll.cpu.1.out", into = "history.roll.cpu.1.in"
        #expect(Set(wheels(up)) == [out, into])
        #expect(layerText(up, out) == "3" && layerText(up, into) == "8")
        let turn = drive.advance(up, at: 1).filter { $0.id.hasPrefix(HistoryGlideDrive.roll) }
        let leaves = try #require(turn.first { $0.id == out }), comes = try #require(turn.first { $0.id == into })
        #expect(leaves.from.rotationEuler.x == 0 && abs(leaves.to.rotationEuler.x - HistoryRegister.stepAngle) < 1e-5)
        #expect(abs(comes.from.rotationEuler.x + HistoryRegister.stepAngle) < 1e-5 && comes.to.rotationEuler.x == 0)
        #expect(comes.to.translation.z == stillZ, "arriving digits rest on the exact same plane as stationary digits")
        #expect(leaves.to.anchor.z < -7, "10-digit decagonal drum axle lies ~1.54*H behind the window")
        // The same reading does not turn them again.
        #expect(!drive.advance(try await board(28), at: 2).contains { $0.id.hasPrefix(HistoryGlideDrive.roll) })
        // A lower figure turns back.
        let down = drive.advance(try await board(23), at: 3)
        #expect(abs(try #require(down.first { $0.id == "history.roll.cpu.0.out" }).to.rotationEuler.x + HistoryRegister.stepAngle) < 1e-5)
        // Digit count increase (23 -> 100) and decrease (100 -> 99) both roll cleanly inside the same fixed 3-wheel counter.
        let full = try await board(100)
        #expect(layerText(full, "history.roll.cpu.1.out") == "23" && layerText(full, "history.roll.cpu.1.in") == "100")
        let backDown = try await board(99)
        #expect(layerText(backDown, "history.roll.cpu.0.out") == "100" && layerText(backDown, "history.roll.cpu.0.in") == "99")
        // A board that comes back shows its figures at rest.
        #expect(HistoryGlideDrive().advance(full, at: 5).allSatisfy { $0.timeline.duration == 0 && $0.from == $0.to })
    }

    /// A board with one CPU load after another.
    private func cpuBoards(_ loads: [Double]) async throws -> [RenderScene] {
        var figures = HistoryFigures()
        var result: [RenderScene] = []
        for cpu in loads {
            let screen = try screen { $0.sample?.cpu.usagePercent = cpu }
            var state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: HistoryBoard.panelHeight), pinnedPhase: 0)
            figures.update(HistoryFigures.current(state.readings, screen.sample))
            state.figures = figures
            result.append(await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                 viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight)), scale: 2, clearColor: .clear).buildScene())
        }
        return result
    }

    /// Swiftal keeps a record of every layer that ever flew, so the names must not grow with the session.
    @Test func turnsReuseTheSameLayers() async throws {
        let drive = HistoryGlideDrive()
        var names = Set<String>(), turns = 0
        for (i, board) in try await cpuBoards((0..<12).map { 20 + Double($0) }).enumerated() {
            let rolls = drive.advance(board, at: Double(i)).filter { $0.id.hasPrefix(HistoryGlideDrive.roll) }
            names.formUnion(rolls.map(\.id))
            turns += rolls.count / 2
        }
        #expect(turns == 11 && names.count == 4)
    }

    @Test func aChangeDuringATurnLeavesFromTheVisiblePlace() async throws {
        let boards = try await cpuBoards([23, 28, 29]), drive = HistoryGlideDrive()
        _ = drive.advance(boards[0], at: 0)
        let first = try #require(drive.advance(boards[1], at: 1).first { $0.id == "history.roll.cpu.1.in" })
        let second = drive.advance(boards[2], at: 1.09)
        let leaves = try #require(second.first { $0.id == "history.roll.cpu.0.out" })
        let comes = try #require(second.first { $0.id == "history.roll.cpu.0.in" })
        #expect(leaves.from.rotationEuler.x == first.transform(at: 1.09).rotationEuler.x)
        #expect(leaves.from.rotationEuler.x < 0)
        // Rigid drum spacing: incoming face starts exactly `stepAngle` behind the outgoing face (never overlaps at 45°).
        #expect(abs((leaves.from.rotationEuler.x - comes.from.rotationEuler.x) - HistoryRegister.stepAngle) < 1e-5)

        // Direction reversal mid-roll (23 -> 28 -> 23) rebounds smoothly along the same rigid drum separation.
        let revBoards = try await cpuBoards([23, 28, 23]), revDrive = HistoryGlideDrive()
        _ = revDrive.advance(revBoards[0], at: 0)
        let revFirst = try #require(revDrive.advance(revBoards[1], at: 1).first { $0.id == "history.roll.cpu.1.in" })
        let revSecond = revDrive.advance(revBoards[2], at: 1.09)
        let revOut = try #require(revSecond.first { $0.id == "history.roll.cpu.0.out" })
        let revIn = try #require(revSecond.first { $0.id == "history.roll.cpu.0.in" })
        #expect(abs(revOut.from.rotationEuler.x - revFirst.transform(at: 1.09).rotationEuler.x) < 1e-5)
        #expect(abs((revIn.from.rotationEuler.x - revOut.from.rotationEuler.x) - HistoryRegister.stepAngle) < 1e-5)

        // Widening the turning digit set mid-roll must not pull a previously stationary digit to the arriving digit's pose.
        let widened = try await cpuBoards([23, 28, 30]), widenDrive = HistoryGlideDrive()
        _ = widenDrive.advance(widened[0], at: 0)
        _ = widenDrive.advance(widened[1], at: 1)
        let widenedTurn = widenDrive.advance(widened[2], at: 1.09)
        let widenedOut = try #require(widenedTurn.first { $0.id == "history.roll.cpu.0.out" })
        #expect(widenedOut.from.rotationEuler.x == 0 && widenedOut.from.opacity >= 1)

        // Clearing a roll across an unavailable reading drops stale arrival state even when the same digit slot turns next.
        var figures = HistoryFigures()
        func cpuBoard(_ percent: Double?) async throws -> RenderScene {
            let s = try screen {
                if let percent { $0.sample?.cpu.usagePercent = percent }
                else { $0.sample?.unavailable = ["cpu"] }
            }
            var state = SwiftalPanelState(data: PanelData(s), size: .init(width: 360, height: HistoryBoard.panelHeight), pinnedPhase: 0)
            figures.update(HistoryFigures.current(state.readings, s.sample))
            state.figures = figures
            return await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(s)),
                                 viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight)), scale: 2, clearColor: .clear).buildScene()
        }
        let resetDrive = HistoryGlideDrive()
        _ = resetDrive.advance(try await cpuBoard(23), at: 0)
        _ = resetDrive.advance(try await cpuBoard(28), at: 1.0)
        _ = resetDrive.advance(try await cpuBoard(nil), at: 1.05)
        _ = resetDrive.advance(try await cpuBoard(29), at: 1.10)
        let afterGap = resetDrive.advance(try await cpuBoard(28), at: 1.15)
        let afterOut = try #require(afterGap.first { $0.id.hasPrefix(HistoryGlideDrive.roll + "cpu.") && $0.id.hasSuffix(HistoryGlideDrive.leaves) })
        #expect(afterOut.from.rotationEuler.x == 0 && afterOut.from.opacity >= 1)
    }

    /// A face is solid while its digit stands in the window, and clear before it would come out under the bezel. So it is
    /// when the next change comes on the way: a digit that has not come yet stays clear, and one that shows leaves solid.
    @Test(arguments: [(1.04, false), (1.2, true), (1.25, true)]) func aFaceIsClearOutsideItsWindow(_ next: Double, _ shows: Bool) async throws {
        let boards = try await cpuBoards([23, 28, 29]), drive = HistoryGlideDrive()
        _ = drive.advance(boards[0], at: 0)
        var turns = 0
        for (board, now) in [(boards[1], 1.0), (boards[2], next)] {
            for flight in drive.advance(board, at: now) where flight.id.hasPrefix(HistoryGlideDrive.roll) {
                turns += 1
                let hidden = !shows && now == next && flight.id.hasSuffix(HistoryGlideDrive.leaves)
                for step in 0...100 {
                    let pose = flight.transform(at: now + Double(step) * 0.005), angle = abs(pose.rotationEuler.x) * 180 / .pi
                    if angle > 30.1 || hidden { #expect(pose.opacity <= 0, "\(flight.id) at \(angle)°") }
                    if angle < 23.9, !hidden { #expect(pose.opacity >= 1, "\(flight.id) at \(angle)°") }
                }
            }
        }
        #expect(turns == 4)
    }

    /// The digits of every number wheel show in their window only, from the start of a roll to its end and after it. No metal
    /// lies in front of a digit that has left under the CPU or the NET tile.
    @Test(arguments: [(62.0, 6.0), (6, 62)], [1, 5]) func noDigitShowsOutsideItsWindow(_ loads: (Double, Double), _ fans: Int) async throws {
        func panel(_ load: Double) throws -> SwiftalPanelState {
            try self.panel(load) {
                $0.sample?.sensors?.fans = Array(repeating: .init(rpm: 1200 + load * 45, minRPM: 1200, maxRPM: 5777), count: fans)
                // "186" and "6.0": the light face of the tenths turns too.
                $0.sample?.network.sentBytesPerSecond = (load > 50 ? 3 : 1) * load * 1_048_576
                $0.sample?.disk?.availableBytes = UInt64((load > 50 ? 3 : 1) * load * 1_073_741_824)
            }
        }
        let board = ShownBoard(), last = try panel(loads.1)
        await board.show(try panel(loads.0), at: 10)
        await board.show(last, at: 12)
        let tiles = tiles(last.data.screen), layers = board.scene.spatialLayers.map(\.id).filter { $0.hasPrefix(HistoryGlideDrive.roll) }
        let keys = MetricID.allCases.map { HistoryFigures.key($0) } + [HistoryFigures.key(.network, 1)] + (0..<fans).map { HistoryFigures.key(fan: $0) }
        #expect(Set(layers) == Set(keys.flatMap { ["history.roll.\($0).1.out", "history.roll.\($0).1.in"] }))
        let origin = try #require(board.scene.spatialLayers.first { $0.id == "history.height.registers.still" }).frame.origin
        let dials = (0..<fans).map { HistoryTachometer(index: $0, fan: tiles.readings.fans[$0], slot: tiles.board.rotors[$0], turn: nil, contrast: false).register }
        let frames = (MetricID.allCases.flatMap(tiles.registers) + dials).map(\.frame)
        func isOutside(_ x: Int, _ y: Int) -> Bool {
            let p = Point2D(x: (Float(x) + 0.5) / 2 - origin.x, y: (Float(y) + 0.5) / 2 - origin.y)
            return !frames.contains { $0.expanded(1).contains(p) }
        }
        for age in [0, 0.1, 0.3, 0.42, 1] {
            let seen = try await board.picture(at: 12 + age), bare = try await board.picture(at: 12 + age) { $0.hasPrefix(HistoryGlideDrive.roll) }
            #expect(seen.largestDifference(to: bare).value > 100, "the wheels show at \(age) s")
            let most = seen.largestDifference(to: bare, where: isOutside)
            #expect(most.value <= 2, "\(most) at \(age) s")
        }
    }

    /// Fixed-slot counters keep identical window, sign, and unit geometry across every reading,
    /// rolling symmetrically when digit counts either grow or shrink.
    @Test(arguments: [
        ("100%", "99%", HistoryRegister.Spec.percent, TextAlignment.center),
        ("100%", "99%", .percent, .trailing),
        ("9%", "10%", .percent, .center),
        ("1000", "999", .fan(digits: 4), .center),
        ("99.9GB", "100GB", .storage, .center),
        ("↓11.5KB/s", "↓500B/s", .rate(sign: "↓"), .trailing),
        ("↓11.5KB/s", "↓99.5B/s", .rate(sign: "↓"), .trailing),
    ])
    func fixedCountersKeepImmutableWindowsAndRollSymmetrically(old: String, new: String, spec: HistoryRegister.Spec, alignment: TextAlignment) {
        let box = Rect2D(width: 40, height: 9.6)
        var figures = HistoryFigures()
        figures.update(["a": .init(text: old, value: 2)])
        let before = HistoryRegister("a", old, box, size: 7, color: .text, spec: spec, alignment: alignment, framed: false)
        figures.update(["a": .init(text: new, value: 1)])
        let after = HistoryRegister("a", new, box, size: 7, color: .text, spec: spec, alignment: alignment, framed: false, turn: figures.turns["a"])
        #expect(before.frame == after.frame)
        #expect(before.digitWindows == after.digitWindows)
        #expect(before.engravedSignFrame == after.engravedSignFrame)
        #expect(before.engravedUnitFrame == after.engravedUnitFrame)
        #expect(before.unitDrumWindow == after.unitDrumWindow)
        #expect(after.parts.count == 2, "fixed-slot counters roll symmetrically even when digit counts decrease")
    }

    /// The last wheel has a light face while it counts tenths. The face turns with its digit when that changes, and stands
    /// still behind the digits otherwise.
    @Test(arguments: [("99.9GB", "100GB", true), ("100GB", "99.9GB", true), ("10GB", "1.0GB", true), ("99.8GB", "99.9GB", false), ("↓9.5KB/s", "↓9.7KB/s", false)])
    func theLightFaceOfTheTenthsTurnsWithItsDigit(old: String, new: String, turnsFace: Bool) throws {
        for contrast in [false, true] {
            var figures = HistoryFigures()
            figures.update(["a": .init(text: old, value: 1)])
            figures.update(["a": .init(text: new, value: 2)])
            let register = HistoryRegister("a", new, Rect2D(width: 40, height: 9.6), size: 7, color: .text, spec: new.hasPrefix("↓") ? .rate(sign: "↓") : .storage,
                                           framed: false, turn: figures.turns["a"], contrast: contrast)
            func drawn(_ draw: (inout PrimitiveEmitter) -> Void) -> (shapes: Int, dark: [String]) {
                var out = PrimitiveEmitter(bounds: Rect2D(width: 40, height: 9.6))
                draw(&out)
                return (out.primitives.count, out.textRuns.filter { $0.color == HistoryFoundry.tenthsInk }.map(\.text))
            }
            let leaves = drawn(register.parts[0].draw), comes = drawn(register.parts[1].draw)
            #expect((leaves.shapes > 0) == (turnsFace && old.contains(".")) && (comes.shapes > 0) == (turnsFace && new.contains(".")))
            #expect(leaves.dark.isEmpty != old.contains(".") && comes.dark.isEmpty != new.contains("."))
            // An old drawing of the wells fades behind the new figure, so it must not hold the light face.
            func rest(_ text: String) -> HistoryRegister {
                HistoryRegister("a", text, Rect2D(width: 40, height: 9.6), size: 7, color: .text, spec: register.spec, framed: false, contrast: contrast)
            }
            #expect(drawn(rest(old).drawWells).shapes == drawn(rest(new).drawWells).shapes)
            #expect((drawn(rest(new).drawDigits).shapes > 0) == new.contains("."))
        }
    }

    @Test func aReturningBoardEndsTheTurnItHad() async throws {
        let boards = try await cpuBoards([23, 28]), drive = HistoryGlideDrive()
        _ = drive.advance(boards[0], at: 0)
        _ = drive.advance(boards[1], at: 1)
        _ = drive.advance(await scene(try screen { $0.sample?.cpu.usagePercent = 28 }, options: .init(reduceMotion: true)), at: 1.1)
        let back = drive.advance(boards[1], at: 1.2).filter { $0.id.hasPrefix(HistoryGlideDrive.roll) }
        #expect(back.count == 2 && back.allSatisfy { $0.timeline.duration == 0 && $0.to.opacity == ($0.id.hasSuffix(HistoryGlideDrive.leaves) ? 0 : 1) })
    }

    /// A rotating unit drum (SSD/NET) turns together with all occupied digits; a permanently engraved `%` never turns.
    @Test(arguments: [
        ("↓11.5KB/s", "↓99.5MB/s", HistoryRegister.Spec.rate(sign: "↓"), true),
        ("999MB", "1.2GB", .storage, true),
        ("↓9.5KB/s", "↓9.7KB/s", .rate(sign: "↓"), false),
        ("9%", "11%", .percent, false),
    ])
    func theUnitTurnsWithAllItsDigits(old: String, new: String, spec: HistoryRegister.Spec, turns: Bool) throws {
        var figures = HistoryFigures()
        figures.update(["a": .init(text: old, value: 1)])
        figures.update(["a": .init(text: new, value: 2)])
        #expect(figures.turns["a"]?.previous == old)
        let register = HistoryRegister("a", new, Rect2D(width: 40, height: 9.6), size: 7, color: .text, spec: spec, framed: false, turn: figures.turns["a"])
        func texts(_ draw: (inout PrimitiveEmitter) -> Void) -> [String] {
            var out = PrimitiveEmitter(bounds: Rect2D(width: 40, height: 9.6))
            draw(&out)
            return out.textRuns.map(\.text)
        }
        let a = HistoryRegister.Parts(old), b = HistoryRegister.Parts(new)
        let still = texts { register.draw(&$0) }
        let leaves = texts(register.parts[0].draw), comes = texts(register.parts[1].draw)
        #expect(still.contains(b.unit) != turns && leaves.contains(a.unit) == turns && comes.contains(b.unit) == turns)
        if turns {
            #expect(still == [spec.sign].filter { !$0.isEmpty })
            #expect(comes.filter { $0 != b.unit }.joined() == b.digits.filter { $0 != "." })
        }
    }

    /// The wheels of a smaller number cannot hold the larger one, so that change shows no wrong digits on its way.
    @Test func aNumberThatLosesAWheelDoesNotTurn() {
        for (old, new, turns) in [("1000W", "999W", false), ("999W", "998W", true)] {
            var figures = HistoryFigures()
            figures.update(["a": .init(text: old, value: 2)])
            figures.update(["a": .init(text: new, value: 1)])
            let register = HistoryRegister("a", new, Rect2D(width: 40, height: 9.6), size: 7, color: .text, spec: .watts(), framed: false, turn: figures.turns["a"])
            #expect(register.parts.isEmpty != turns, "\(old) -> \(new)")
        }
    }

    /// Every figure stands inside its fixed frame with its sign and its unit, and the frame inside its box.
    /// Static badges (`AC`) emit zero digit windows rather than pretending letters sit on numeric wheels.
    @Test func aFrameHoldsTheWholeFigure() {
        let cases: [(String, HistoryRegister.Spec)] = [
            ("8%", .percent), ("100%", .percent), ("104GB", .storage), ("1.2TB", .storage),
            ("↓1.1MB/s", .rate(sign: "↓")), ("↑82.0KB/s", .rate(sign: "↑")), ("60W", .watts()), ("AC", .badge), ("—", .percent),
        ]
        for (text, spec) in cases {
            for alignment in [TextAlignment.leading, .center, .trailing] {
                let box = Rect2D(x: 10, y: 10, width: 38, height: 9.6)
                let register = HistoryRegister("a", text, box, size: 7, color: .text, spec: spec, alignment: alignment, framed: false)
                #expect(register.frame.x >= box.x - 0.01 && register.frame.maxX <= box.maxX + 0.01, "\(text)")
                #expect(register.digitWindows.count == spec.digits, "\(text)")
                var out = PrimitiveEmitter(bounds: box)
                register.draw(&out)
                for run in out.textRuns {
                    let width = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                    let x = run.alignment == .center ? run.frame.midX - width / 2 : run.frame.x
                    #expect(x >= register.frame.x - 0.5 && x + width <= register.frame.maxX + 0.5, "\(text): \(run.text)")
                }
                let assembled = out.textRuns.sorted { $0.frame.x < $1.frame.x }.map(\.text).joined()
                let expected = text == "—" && !spec.fixedUnit.isEmpty ? "—%" : text.filter { $0 != "." }
                #expect(assembled == expected, "\(text) -> \(assembled)")
            }
        }
    }

    /// One iron plate holds the name and the wheels of a tile, and stays inside the tile.
    @Test(arguments: [true, false])
    func thePlateHoldsTheNameAndTheWheels(battery: Bool) throws {
        let fan = try #require(try screen().sample?.sensors?.fans.first)
        for fans in [0, 2, 6] {
            let tiles = tiles(try screen {
                $0.sample?.sensors?.fans = Array(repeating: fan, count: fans)
                $0.sample?.cpu.usagePercent = 100
                if !battery {
                    $0.sample?.battery = nil
                    $0.sample?.sensors?.systemWatts = 125
                }
            })
            for id in MetricID.allCases {
                let label = try #require(tiles.label(id)), tile = Rect2D(try #require(tiles.board.packages[id])), registers = tiles.registers(id)
                func holds(_ outer: Rect2D, _ inner: Rect2D) -> Bool {
                    inner.x >= outer.x && inner.maxX <= outer.maxX && inner.y >= outer.y && inner.maxY <= outer.maxY
                }
                #expect(label.plates.allSatisfy { holds(tile, $0) } && registers.count == (id == .network ? 2 : 1), "\(id), \(fans) fans")
                for part in [label.name] + registers.map({ $0.frame }) {
                    #expect(label.plates.contains { holds($0, part) }, "\(id), \(fans) fans: \(part)")
                }
                #expect(registers.allSatisfy { $0.frame.y >= label.name.maxY || $0.frame.x >= label.name.maxX }, "\(id), \(fans) fans")
            }
        }
    }

    /// Without a fan the tiles grow. The spring, the cam and the finger must move as one, even mid-glide to 0 %.
    @Test func aMovedTileCarriesAllItsPartsAtOnce() async throws {
        let drive = HistoryGlideDrive()
        _ = drive.advance(await scene(try screen()), at: 0)
        let moved = drive.advance(await scene(try screen { $0.sample?.sensors?.fans = [] }), at: 1).filter { $0.id.contains(".memory.") }
        #expect(moved.count == 3 && moved.allSatisfy { $0.timeline.duration == 0 })

        let fan = try #require(try screen().sample?.sensors?.fans.first)
        func memBoard(fans: Int, used: UInt64) async throws -> RenderScene {
            await scene(try screen {
                $0.sample?.sensors?.fans = Array(repeating: fan, count: fans)
                $0.sample?.memory.totalBytes = 1000
                $0.sample?.memory.usedBytes = used
            })
        }
        let midDrive = HistoryGlideDrive()
        _ = midDrive.advance(try await memBoard(fans: 1, used: 500), at: 0)
        _ = midDrive.advance(try await memBoard(fans: 1, used: 0), at: 1.0)
        let snapped = midDrive.advance(try await memBoard(fans: 0, used: 0), at: 1.05).filter { $0.id.contains(".memory.") }
        #expect(snapped.count == 3 && snapped.allSatisfy { $0.timeline.duration == 0 && $0.from == $0.to })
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
    func everyMetricDrivesItsOwnMechanism(battery: Bool) async throws {
        let ids = await scene(try screen { if !battery { $0.sample?.battery = nil } }).spatialLayers.map(\.id)
        for part in ["cpu.pinion", "gpu.blade.0", "gpu.film", "memory.finger", "disk.latches", "network.tubes", battery ? "power.chain" : "power.piston"] {
            #expect(ids.contains { $0.hasSuffix(part) }, "\(part)")
        }
        #expect(ids.contains { $0.hasSuffix("power.chain") } == battery)
    }

    /// A hot blade is glowing metal, never pink: red leads and blue stays far behind at every heat.
    @Test func theBladesOfAFanGlowLikeMetal() {
        for contrast in [false, true] {
            var colors: [ColorRGBA] = []
            for percent in 0...100 {
                let color = HistoryPhysicalLoad.bladeColor(heat: Double(percent) / 100, highContrast: contrast)
                #expect(color.r > color.g && color.g >= color.b && color.b < 0.55 * color.r, "\(percent)")
                if percent.isMultiple(of: 20) { colors.append(color) }
            }
            // Bare brass up to the middle, and another color at every step above it.
            for (a, b) in zip(colors[2...], colors[3...]) { #expect(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) > 0.15) }
        }
    }

    /// The load must be plain without the figures: a warmer color, a faster machine and a longer way at every step.
    @Test func theMachinesSayTheLoadWithoutTheFigures() throws {
        let steps: [Float] = [0.08, 0.35, 0.6, 0.85, 1]
        for (low, high) in zip(steps, steps.dropFirst()) {
            let a = HistoryFoundry.glow(low), b = HistoryFoundry.glow(high)
            #expect(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) > 0.15, "\(low) and \(high)")
            #expect(HistoryCalculator.speed(Double(high)) > HistoryCalculator.speed(Double(low)) * 1.15)
            #expect(HistoryProjector.turn(high) < HistoryProjector.turn(low))
        }
        // The drum and its drive wheel need three frames or more for one tooth at full load (60 fps) and on a calm board (30 fps).
        #expect(Motion.loopFPS / (HistoryCalculator.speed(1) * Double(HistoryCalculator.pitches)) >= 3)
        let calc = HistoryCalculator(frame: Rect2D(width: 97, height: 41), level: 0.5, hot: false, rotor: .init(), blurred: false)
        var drumOut = PrimitiveEmitter(bounds: calc.frame)
        try #require(calc.parts.first { $0.id == "cpu.drum" }).draw(&drumOut)
        // Drive wheel sits at frame.x + 13 and emits 2 spinning points per tooth (left and right rim).
        let drivePoints = drumOut.primitives.filter { $0.isSpinningPoint && abs($0.param0 - (calc.frame.x + 13)) < 2.5 }
        #expect(drivePoints.count == 2 * HistoryCalculator.pitches)
        // A faster drum goes on from the angle it had, and stands without a reading.
        var trains = HistoryTrains()
        let pace = HistoryPace(p: 20, e: 20, options: .init())
        trains.update(pace, level: 0, cpu: 0.1, at: 10)
        let slow = trains.drum
        trains.update(pace, level: 0, cpu: 0.9, at: 20)
        #expect(trains.drum.rate > slow.rate)
        #expect(abs((trains.drum.cycles(at: 20) - slow.cycles(at: 20)).remainder(dividingBy: 1)) < 1e-4)
        trains.update(pace, level: 0, at: 30)
        #expect(!trains.drum.isSpinning)
    }

    /// More load passes more pictures through the gate, and a calm board can still show each of them.
    @Test func moreLoadRunsTheFilmFaster() {
        let speeds = stride(from: 0.0, through: 1, by: 0.1).map(HistoryProjector.speed)
        #expect(zip(speeds, speeds.dropFirst()).allSatisfy { $1 > $0 * 1.25 } && speeds[0] > 0)
        #expect(HistoryProjector.speed(1) * HistoryCadence.framesPerTooth <= HistoryCadence.calmFPS)
        var trains = HistoryTrains()
        let pace = HistoryPace(p: 20, e: 20, options: .init())
        trains.update(pace, level: 0, gpu: 0.2, at: 10)
        let slow = trains
        trains.update(pace, level: 0, gpu: 0.9, at: 13.7)
        #expect(trains.film.rate > slow.film.rate && trains.reels.rate > slow.reels.rate)
        for (old, new) in [(slow.film, trains.film), (slow.reels, trains.reels)] {
            #expect(abs((new.cycles(at: 13.7) - old.cycles(at: 13.7)).remainder(dividingBy: 1)) < 1e-4)
        }
        trains.freeze(at: 15)
        #expect(!trains.film.isSpinning && !trains.reels.isSpinning)
        trains.update(pace, level: 0, at: 20)
        #expect(!trains.film.isSpinning, "no reading, no film")
    }

    /// The film runs behind the iris. The open iris shows whole pictures, the reels stand clear of it, and nothing
    /// reaches the plate of the name.
    @Test(arguments: [30.7, 41, 57] as [Float])
    func theFilmRunsThroughTheIris(height: Float) {
        let work = HistoryProjector(frame: Rect2D(width: 97, height: height), level: 1, hot: false, contrast: false), film = work.strip, reel = HistoryProjector.reelRadius
        #expect(film.midX == work.center.x && film.midY == work.center.y)
        #expect(2 * work.radius * HistoryProjector.opening > 1.5 * film.width / Float(HistoryProjector.frames))
        #expect(work.center.x - work.radius - (film.x + reel) > 3 && film.x - reel > 2 && film.maxX + reel < HistoryProjector.width)
    }

    @Test func theFiguresStaySmallerThanTheMachines() throws {
        let tiles = tiles(try screen())
        for id in MetricID.allCases {
            let runs = try labels(tiles, id)
            #expect(!runs.isEmpty && runs.allSatisfy { $0.font.size <= 8 }, "\(id)")
        }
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
        let q = HistoryProjector.pinRadius, half = HistoryProjector.bladeWidth / 2
        for percent in stride(from: 0, through: 100, by: 20) {
            let level = Float(percent) / 100, turn = HistoryProjector.turn(level), hole = HistoryProjector.opening * level
            // The corners of the blade as it is drawn. A stroke covers everything within half its width.
            let corners = HistoryProjector.blade.map { SIMD2(q * cos($0), q * sin($0)) }
            func covered(_ x: Float, _ y: Float) -> Bool {
                (0..<HistoryProjector.blades).contains { k in
                    let a = Float(k) * 2 * .pi / Float(HistoryProjector.blades), px = q * cos(a), py = q * sin(a)
                    // Turn the point back into the open pose of the blade.
                    let bx = px + (x - px) * cos(turn) + (y - py) * sin(turn), by = py - (x - px) * sin(turn) + (y - py) * cos(turn)
                    let p = SIMD2(bx * cos(a) + by * sin(a), by * cos(a) - bx * sin(a))
                    return zip(corners, corners.dropFirst()).contains { from, to in
                        let way = to - from, along = min(1, max(0, simd_dot(p - from, way) / simd_dot(way, way)))
                        return simd_distance(p, from + way * along) <= half
                    }
                }
            }
            for i in 0..<48 {
                let a = Float(i) * .pi / 24
                #expect(!(hole > 0.03 && covered((hole - 0.02) * cos(a), (hole - 0.02) * sin(a))), "the hole at \(percent) %")
                for r in stride(from: hole + 0.03, through: HistoryProjector.opening, by: 0.05) {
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

    /// Heights of the SSD tile with fans, without fans and without `B1`.
    private static let diskHeights: [Float] = [78, 101, 142]

    @Test(arguments: diskHeights)
    func theLyingLatchesAreTheUsedPart(height: Float) {
        func grid(_ level: Float?) -> HistoryCrossbar { HistoryCrossbar(frame: Rect2D(width: 49.6, height: height), level: level, hot: false) }
        let all = grid(0).rows * HistoryCrossbar.columns
        #expect(grid(nil).used == 0 && grid(0).used == 0 && grid(1).used == all)
        // Only an empty disk has no lying latch, and only a full one has no upright latch.
        #expect(grid(0.001).used == 1 && grid(0.999).used == all - 1)
        for percent in 1..<100 { #expect(abs(Float(grid(Float(percent) / 100).used) / Float(all) - Float(percent) / 100) < 0.022, "\(percent)") }
        // The grid stands between the frame and the name, and the name above the figure.
        let work = grid(0.5), low = work.cell(0, 0), high = work.cell(work.rows - 1, HistoryCrossbar.columns - 1)
        #expect(high.y > work.well.y && low.y < work.well.maxY && low.x > work.well.x && high.x < work.well.maxX)
        #expect(work.well.y >= 3 && work.well.maxY < work.plate.y && work.plate.maxY <= height - 8.4)
    }

    /// A still grid draws one line for each latch, so its colors can be counted.
    @Test func onlyFreeLatchesAreBright() {
        func count(_ level: Float?, _ color: ColorRGBA) -> Int {
            let work = HistoryCrossbar(frame: Rect2D(width: 49.6, height: 78), level: level, hot: false)
            var out = PrimitiveEmitter(bounds: work.frame)
            work.parts.first { $0.id == "disk.latches" }!.draw(&out)
            return out.primitives.count { $0.kind == .lineSegment && $0.fill == color }
        }
        for level: Float in [0, 0.2, 0.5, 0.8, 1] {
            let work = HistoryCrossbar(frame: Rect2D(width: 49.6, height: 78), level: level, hot: false)
            #expect(count(level, HistoryCrossbar.free) == work.rows * HistoryCrossbar.columns - work.used, "\(level)")
            #expect(count(level, HistoryCrossbar.taken) == work.used, "\(level)")
        }
        #expect(count(nil, HistoryCrossbar.free) == 0 && count(nil, HistoryCrossbar.taken) == 0)
        let free = HistoryCrossbar.free, taken = HistoryCrossbar.taken
        #expect(free.r + free.g + free.b > 2 * (taken.r + taken.g + taken.b))
    }

    /// Reads the background from the rendered pixels, because metal gradients and shadows lie under the glyphs.
    @Test(arguments: [DisplayOptions(), DisplayOptions(increaseContrast: true), DisplayOptions(reduceTransparency: true)])
    func textOverThePlatesAndTheDialsKeepsItsContrast(options: DisplayOptions) async throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), renderer = try MetalBackgroundRenderer(device: device)
        func luminance(_ c: SIMD3<Double>) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.x) + 0.7152 * linear(c.y) + 0.0722 * linear(c.z)
        }
        func pixels(_ scene: RenderScene) async throws -> [UInt8] {
            let image = try await renderer.renderOffscreen(scene: scene), data = try #require(image.dataProvider?.data)
            return [UInt8](data as Data)
        }
        for load in [0.0, 77, 100] {
            let full = await scene(try screen {
                $0.sample?.gpu?.usagePercent = load
                $0.sample?.cpu.pCorePercent = 41
                $0.sample?.cpu.eCorePercent = 17
                $0.sample?.sensors?.gpuTempCelsius = 52
            }, options: options)
            var bare = full
            bare.textRuns = []
            let ground = try await pixels(bare)
            // The dials do not follow the GPU. Check GPU title, each distinct digit of `load`, and the dial/register symbols.
            let loadDigits = Array(Set(String(Int(load)).map(String.init))).sorted()
            for text in ["GPU"] + loadDigits + (load == 0 ? ["P", "E", "%"] : []) {
                // Engraved names also emit a lit bevel run; measure contrast for the actual ink runs.
                // A digit of the tenths has dark ink on a light wheel, so each ink is measured on its own ground.
                let named = full.textRuns.filter { ($0.text == text || $0.text == text + "!") && $0.color != HistoryFoundry.engravedEdge }
                let first = try #require(named.first, "\(text)").color, inks = [first] + (named.contains { $0.color == HistoryFoundry.tenthsInk } && first != HistoryFoundry.tenthsInk ? [HistoryFoundry.tenthsInk] : [])
                for color in inks {
                    let runs = named.filter { $0.color == color }, glyph = luminance(SIMD3(Double(color.r), Double(color.g), Double(color.b)))
                    func painted(_ ink: ColorRGBA) async throws -> [UInt8] {
                        var one = full
                        one.textRuns = runs.map { var run = $0; run.color = ink; return run }
                        return try await pixels(one)
                    }
                    // White and black glyphs differ only where the glyph covers the pixel. The faint edge does not count.
                    let white = try await painted(ColorRGBA(r: 1, g: 1, b: 1, a: 1)), black = try await painted(ColorRGBA(r: 0, g: 0, b: 0, a: 1))
                    var under: [SIMD3<Double>] = []
                    for i in stride(from: 0, to: ground.count, by: 4) where Int(white[i]) - Int(black[i]) >= 128 {
                        let blue = Double(ground[i]), green = Double(ground[i + 1]), red = Double(ground[i + 2])
                        under.append(SIMD3(red, green, blue) / 255)
                    }
                    try #require(under.count > 8, "\(text)")
                    let ratios: [Double] = under.map { (ground: SIMD3<Double>) -> Double in
                        let back = luminance(ground)
                        return (max(glyph, back) + 0.05) / (min(glyph, back) + 0.05)
                    }.sorted()
                    // The per cent sign touches the rim of its register with a few edge pixels.
                    let worst = ratios[ratios.count / 50]
                    #expect(worst >= 4.5, "\(text) at \(load) %: \(worst)")
                }
            }
        }
    }

    @Test func moreDiskWorkMovesMoreRowsFaster() {
        let rates = [0, 999_999, 1e6, 40e6, 400e6, 4e9, 9e9].map(HistoryCrossbar.rate)
        #expect(rates[0] == 0 && rates[1] == 0 && rates[2] > 0 && rates[5] == 1 && rates[6] == 1)
        #expect(rates.map(HistoryCrossbar.count) == [0, 0, 1, 2, 3, 4, 4])
        for (low, high) in zip(rates[2...4], rates[3...5]) {
            #expect(HistoryCrossbar.swing(high) > HistoryCrossbar.swing(low) * 1.3 && HistoryCrossbar.pace(high) > HistoryCrossbar.pace(low))
        }
        // A calm board gives every swing enough frames.
        #expect(HistoryCrossbar.swing(1) * 2 * HistoryCadence.framesPerTooth <= HistoryCadence.calmFPS)
        // The bars go on from the place they had, and stand without work.
        var trains = HistoryTrains()
        let pace = HistoryPace(p: 20, e: 20, options: .init())
        trains.update(pace, level: 0, disk: [0.2, 0], at: 10)
        let slow = trains
        trains.update(pace, level: 0, disk: [0.6, 0.9], at: 13.3)
        #expect(trains.bars[0].rate > slow.bars[0].rate && !slow.bars[1].isSpinning && trains.bars[1].isSpinning && trains.signals[1].isSpinning)
        for (old, new) in zip(slow.bars + slow.signals, trains.bars + trains.signals) {
            #expect(abs((new.cycles(at: 13.3) - old.cycles(at: 13.3)).remainder(dividingBy: 1)) < 1e-4)
        }
        trains.update(pace, level: 0, at: 20)
        let turning = (trains.bars + trains.signals).filter(\.isSpinning)
        #expect(turning.isEmpty)
    }

    /// A read and a write never share a row, and a change of one rate never moves the rows of the other.
    @Test(arguments: diskHeights)
    func readsAndWritesHaveTheirOwnRows(height: Float) {
        for percent in stride(from: 0, through: 100, by: 5) {
            func grid(_ read: Float, _ write: Float) -> HistoryCrossbar {
                HistoryCrossbar(frame: Rect2D(width: 49.6, height: height), level: Float(percent) / 100, hot: false, read: read, write: write)
            }
            let full = grid(1, 1), rows = full.readRows + full.writes.map(\.row)
            #expect(Set(rows).count == 2 * HistoryCrossbar.most && Set(rows).isSubset(of: 0..<full.rows), "\(percent)")
            let slow = grid(0.1, 0.1)
            #expect(slow.readRows == Array(full.readRows.prefix(1)) && slow.writes.count == 1 && slow.writes[0] == full.writes[0])
            #expect(grid(0, 0).readRows.isEmpty && grid(0, 0).writes.isEmpty)
            // The first write takes the next free latch.
            if percent < 100 { #expect(full.writes[0].row * HistoryCrossbar.columns + full.writes[0].column == full.used, "\(percent)") }
        }
    }

    /// A name is dark on metal. The ink must stand out from the darker end of its plate.
    @Test func engravedNamesStandOutFromTheirPlates() throws {
        func luminance(_ c: ColorRGBA) -> Double {
            func linear(_ v: Float) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
        }
        for metal in [HistoryFoundry.brass, HistoryFoundry.copper, HistoryFoundry.rustBright] {
            var out = PrimitiveEmitter(bounds: Rect2D(width: 40, height: 12))
            HistoryFoundry.nameplate(&out, "MEM", Rect2D(width: 40, height: 9), alignment: .center, metal: metal, contrast: false)
            let plate = try #require(out.primitives.compactMap(\.gradient).last), ink = try #require(out.textRuns.last).color
            for end in [plate.startColor, plate.endColor] {
                #expect((luminance(end) + 0.05) / (luminance(ink) + 0.05) >= 4.5, "\(metal)")
            }
        }
        var plain = PrimitiveEmitter(bounds: Rect2D(width: 40, height: 12))
        HistoryFoundry.nameplate(&plain, "MEM", Rect2D(width: 40, height: 9), alignment: .center, metal: HistoryFoundry.brass, contrast: true)
        #expect(plain.textRuns.map(\.color) == [HistoryFoundry.ivory])
    }

    @Test func moreTrafficSendsMoreAndFasterCapsules() {
        #expect(HistoryPost.capsules(0) == 0 && HistoryPost.capsules(0.01) == 1 && HistoryPost.capsules(1) == 6)
        #expect(HistoryPost.pace(1) > HistoryPost.pace(0.2) && Set(HistoryPost.places).count == HistoryPost.capsules(1))
        // Another rate changes the speed of a capsule, not its place.
        var trains = HistoryTrains()
        let pace = HistoryPace(p: 20, e: 20, options: .init())
        trains.update(pace, level: 0, mail: [0.2, 0], at: 10)
        let slow = trains.mail
        trains.update(pace, level: 0, mail: [0.7, 0], at: 13.3)
        #expect(trains.mail[0].rate > slow[0].rate && !trains.mail[1].isSpinning)
        #expect(abs((trains.mail[0].cycles(at: 13.3) - slow[0].cycles(at: 13.3)).remainder(dividingBy: 1)) < 1e-4)
        trains.freeze(at: 15)
        #expect(!trains.mail[0].isSpinning)
    }

    @Test func everyRateAndTemperatureMovesAnInstrument() async throws {
        func rider(_ bytes: Double) async throws -> Float {
            let scene = await scene(try screen { $0.sample?.network.receivedBytesPerSecond = bytes })
            return try #require(scene.spatialLayers.first { $0.id.hasPrefix(HistoryGlideDrive.prefix) && $0.id.hasSuffix("network.rider.0") }).declared.translation.x
        }
        let r0 = try await rider(0)
        let r2k = try await rider(2_000)
        let r50k = try await rider(50_000)
        let r50m = try await rider(50_000_000)
        #expect(r0 == 0 && r50k > r2k && r50m > r50k)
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
        var out = PrimitiveEmitter(bounds: engine.frame)
        try #require(engine.parts.first { $0.id == "power.piston" }).draw(&out)
        // The points of the rod are recorded at the right end of their way. The last one stands in the gland or the cylinder at both ends.
        let end = try #require(out.primitives.filter { $0.isSpinningPoint && abs($0.param1 - engine.cylinder.midY) < 0.1 }.map(\.param0).max())
        #expect(end - 2 * HistoryEngine.crank >= engine.cylinder.x - 3 && end <= engine.cylinder.maxX)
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
        let work = HistoryCalculator(frame: tile, level: 1, hot: false, rotor: .init(), blurred: false), plate = work.label
        #expect(work.shaftY - work.pinionRadius >= tile.y && work.drumY + work.drumRadius < plate.y)
        #expect(work.run.from + work.travel < tile.maxX - 12)
        #expect(plate.x >= tile.x + 2 && plate.maxX <= tile.maxX - 2 && plate.maxY <= tile.maxY - 2)
    }

    // MARK: - Review renders

    /// Writes the board under the loads, Macs and options that change its layout.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"] != nil))
    func renderBoardSnapshots() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"]))
        func write(_ name: String, _ screen: ScreenSnapshot, width: CGFloat, _ language: L10n.Language = .ko,
                   options: DisplayOptions = .init(), zones: Bool = false) async throws {
            var screen = screen
            screen.panelAppearance = .dem
            screen.debugZoneLabelsEnabled = zones
            let state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                          size: .init(width: width, height: HistoryBoard.panelHeight), language: language)
            let image = try await PanelFixtures.renderPanel(state, animationClock: 0.4)
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("dem-board-\(name).png"), options: .atomic)
        }
        try await write("overload-320", try PanelFixtures.cyberpsychosisScreen(), width: 320)
        try await write("zones-380-ko", try PanelFixtures.screen(formFactor: .macBookPro), width: 380, zones: true)
        try await write("low-power-360", try PanelFixtures.screen(formFactor: .macBookPro), width: 360,
                  options: .init(load: .stasis, lowPower: true))
        try await write("contrast-320-en", try PanelFixtures.screen(formFactor: .macStudio), width: 320, .en,
                  options: .init(increaseContrast: true), zones: true)
        for load in [0.0, 5, 15] { try await write("load-\(Int(load))-360", try screen(load: load), width: 360) }
        var air = try PanelFixtures.screen(formFactor: .macBookAir)
        try await write("no-fan-360", air, width: 360)
        air.sample?.unavailable = ["cpu", "gpu", "memory", "memoryPressure", "disk", "network"]
        air.sample?.sensors = nil
        air.sample?.battery = nil
        try await write("missing-360", air, width: 360)
    }

    /// Writes both themes at several moments of a rising and a falling load.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"] != nil))
    func renderLoadChanges() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"]))
        func state(_ load: Double, _ appearance: PanelAppearance) throws -> SwiftalPanelState {
            let screen = try screen(load: load) { $0.panelAppearance = appearance }
            return SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: appearance == .dem ? HistoryBoard.panelHeight : 760))
        }
        for (name, from, to) in [("rise", 15.0, 85.0), ("fall", 85, 15)] {
            let board = ShownBoard()
            var rising = PanelTransitionTimeline()
            for (load, now) in [(from, 10.0), (to, 12)] { await board.show(try state(load, .dem), at: now) }
            rising.start(.telemetry, from: 0, to: 1, at: 12)
            for step in [0, 0.1, 0.225, 0.4, 0.6, 0.8, 1.2] {
                let now = 12 + step, share = rising.value(.telemetry, at: now) ?? 1, old = PanelHost.fractions(try state(from, .cydeck).data)
                var panel = try state(to, .cydeck)
                panel.transitions.smoothedFractions = PanelHost.fractions(panel.data).reduce(into: [:]) { $0[$1.key] = (old[$1.key] ?? $1.value) * (1 - share) + $1.value * share }
                let streams = SwiftalPanelChartStreams(panel.data.screen)
                let deck = try await SwiftalSnapshot.render(root: SwiftalMainPanelView(state: panel, streams: streams),
                                                            viewport: .init(width: Float(panel.size.width), height: Float(panel.size.height)),
                                                            clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: now).image
                for (label, image) in [("dem", try await board.image(at: now)), ("cydeck", deck)] {
                    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try png.write(to: directory.appendingPathComponent("load-\(label)-\(name)-\(Int(step * 1000)).png"), options: .atomic)
                }
            }
        }
    }
}

/// The DEM board with the flights that the host plays. Each state eases from the one before.
@MainActor
final class ShownBoard {
    private(set) var state: SwiftalPanelState?
    private(set) var scene = RenderScene(), shownAt = 0.0
    private var fans = FanRotorBank(), trains = HistoryTrains(), figures = HistoryFigures(), flights: [String: SpatialTransition] = [:]
    private let glides = HistoryGlideDrive(), movements = HistoryMovementDrive()

    func show(_ next: SwiftalPanelState, at now: Double, eases: Bool = true) async {
        var next = next
        func load(_ id: MetricID) -> Double? { next.readings.components[id].flatMap { $0.available ? $0.fraction : nil } }
        fans.update(fanCount: next.readings.fans.count, readings: next.readings, allowMotion: true, blades: HistoryBoard.bladeCount, at: now)
        next.fanRotors = fans.rotors
        trains.update(HistoryPace(next), level: next.theme.options.pace, power: load(.battery), cpu: load(.cpu), gpu: load(.gpu),
                      fans: next.fanRotors, eases: eases && state != nil, at: now)
        trains.settle(at: now)
        next.trains = trains
        figures.update(HistoryFigures.current(next.readings, next.data.screen.sample))
        next.figures = figures
        if eases, let state { next.looks = HistoryLook.next(after: state, for: next, at: now) }
        (state, shownAt) = (next, now)
        scene = await SwiftalEngine(root: SwiftalMainPanelView(state: next, streams: .init(next.data.screen)),
                                    viewport: .init(width: Float(next.size.width), height: Float(next.size.height)), scale: 2, clearColor: .clear).buildScene()
        for flight in glides.advance(scene, at: now) + HistoryChange.flights(scene, at: now) + movements.advance(scene, at: now) { flights[flight.id] = flight }
    }

    /// `hidden` layers are fully clear.
    func image(at now: Double, hiding hidden: (String) -> Bool = { _ in false }) async throws -> CGImage {
        let state = try #require(state), streams = SwiftalPanelChartStreams(state.data.screen)
        return try await SwiftalSnapshot.render(root: SwiftalMainPanelView(state: state, streams: streams),
                                                viewport: .init(width: Float(state.size.width), height: Float(state.size.height)),
                                                clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: now,
                                                spatialTransforms: Dictionary(uniqueKeysWithValues: flights.map { id, flight in
                                                    var pose = flight.transform(at: now)
                                                    if hidden(id) { pose.opacity = 0 }
                                                    return (id, pose)
                                                })).image
    }

    func picture(at now: Double, hiding hidden: (String) -> Bool = { _ in false }) async throws -> Picture {
        try Picture(await image(at: now, hiding: hidden))
    }

    /// The pixels of an image, as `0...255` for red, green and blue.
    struct Picture {
        let bytes: [UInt8], row: Int, width: Int, height: Int, red: Int

        init(_ image: CGImage) throws {
            let data = try #require(image.dataProvider?.data)
            (bytes, row, width, height) = ([UInt8](data as Data), image.bytesPerRow, image.width, image.height)
            red = image.bitmapInfo.contains(.byteOrder32Little) ? 2 : 0
        }

        subscript(_ x: Int, _ y: Int) -> SIMD3<Int> {
            let k = y * row + 4 * x
            return SIMD3(Int(bytes[k + red]), Int(bytes[k + 1]), Int(bytes[k + 2 - red]))
        }

        /// Largest difference of one color channel, and its place in pixels.
        func largestDifference(to other: Picture, where counts: (Int, Int) -> Bool = { _, _ in true }) -> (value: Int, x: Int, y: Int) {
            var most = (value: 0, x: 0, y: 0)
            for y in 0..<height {
                for x in 0..<width where counts(x, y) {
                    let d = self[x, y] &- other[x, y], value = max(abs(d.x), abs(d.y), abs(d.z))
                    if value > most.value { most = (value, x, y) }
                }
            }
            return most
        }
    }
}

extension RenderScene {
    /// How far the pixels of each layer that is scaled along one axis reach past its shapes, in points. Swiftal smooths an
    /// edge by one length for both axes, so a thin shape in a squeezed layer can run out along the axis that is not squeezed.
    @MainActor func reachOfSqueezedLayers() async throws -> [String: Float] {
        let renderer = try MetalBackgroundRenderer(device: #require(MTLCreateSystemDefaultDevice()))
        func picture(_ scene: RenderScene) async throws -> (bytes: [UInt8], row: Int, width: Int, height: Int) {
            let image = try await renderer.renderOffscreen(scene: scene), data = try #require(image.dataProvider?.data)
            return ([UInt8](data as Data), image.bytesPerRow, image.width, image.height)
        }
        func place(_ point: SIMD2<Float>, _ layer: SpatialLayerInfo) -> SIMD2<Float> {
            let pose = layer.declared, scale = SIMD2(pose.scale.x, pose.scale.y)
            let pivot = SIMD2(layer.frame.x + pose.anchor.x * layer.frame.width, layer.frame.y + pose.anchor.y * layer.frame.height)
            let moved = pivot + (point - pivot) * scale + SIMD2(pose.translation.x, pose.translation.y)
            return spatialLayers.first { $0.groupId == layer.parentGroup && layer.parentGroup != 0 }.map { place(moved, $0) } ?? moved
        }
        let full = try await picture(self), points = Float(full.width) / viewport.width
        var reaches: [String: Float] = [:]
        for (i, layer) in spatialLayers.enumerated() where layer.declared.scale.x != layer.declared.scale.y {
            var low = SIMD2<Float>(repeating: .infinity), high = -low
            for shape in primitives where shape.scrollGroup == UInt32(layer.groupId) {
                var box = shape.frame.intersected(with: shape.clipRect)
                if shape.kind == .lineSegment {
                    box = Rect2D(x: min(shape.param0, shape.param2), y: min(shape.param1, shape.param3), width: abs(shape.param0 - shape.param2),
                                 height: abs(shape.param1 - shape.param3)).expanded(shape.borderWidth / 2)
                }
                let corners = [place(SIMD2(box.x, box.y), layer), place(SIMD2(box.maxX, box.maxY), layer)]
                (low, high) = (simd_min(low, corners[0]), simd_max(high, corners[1]))
            }
            var bare = self
            bare.spatialLayers[i].declared.opacity = 0
            let without = try await picture(bare)
            var reach: Float = 0
            for y in 0..<full.height {
                for x in 0..<full.width {
                    let k = y * full.row + 4 * x
                    guard (0..<3).contains(where: { abs(Int(full.bytes[k + $0]) - Int(without.bytes[k + $0])) > 2 }) else { continue }
                    let at = SIMD2(Float(x) + 0.5, Float(y) + 0.5) / points, out = simd_max(low - at, at - high)
                    reach = max(reach, out.x, out.y)
                }
            }
            reaches[layer.id] = reach
        }
        return reaches
    }
}
