import AppKit
import Metal
import Swiftal
import simd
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
            case .cpu: #expect(texts == ["CPU", "23%", "101°C"])
            case .network: #expect(texts == ["NET"] + (networkAvailable ? ["↓99.5MB/s", "↑11.5KB/s"] : ["—"]))
            case .disk: #expect(texts.first == "SSD" && texts.dropFirst().first == "99.0GB")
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

    @Test func partsGlideToANewReadingOnTheGPU() throws {
        func board(_ cpu: Double) throws -> RenderScene { scene(try screen { $0.sample?.cpu.usagePercent = cpu }) }
        let pinion = "cpu.pinion", drive = HistoryGlideDrive()
        func place(_ scene: RenderScene) throws -> Float {
            try #require(scene.spatialLayers.first { $0.id.hasSuffix(pinion) }).declared.translation.x
        }
        let low = try board(20), high = try board(60)
        #expect(try place(high) > place(low))
        // The first scene snaps. An unchanged reading moves nothing.
        #expect(drive.advance(low, at: 0).allSatisfy { $0.timeline.duration == 0 })
        #expect(drive.advance(low, at: 0.5).isEmpty)
        let glide = try #require(drive.advance(high, at: 1).first { $0.id.hasSuffix(pinion) })
        #expect(try glide.from.translation.x == place(low) && glide.to.translation.x == place(high))
        #expect(glide.timeline.duration == HistoryGlideDrive.duration && !glide.timeline.repeats)
        // A drop during the glide starts from the visible place.
        #expect(drive.advance(low, at: 4).contains { $0.id.hasSuffix(pinion) })
        let turned = try #require(drive.advance(high, at: 4.05).first { $0.id.hasSuffix(pinion) })
        #expect(try turned.from.translation.x < place(high) && turned.from.translation.x > place(low))
        // Without its layer the part forgets its place, so it snaps when it returns.
        #expect(drive.advance(scene(try screen(), options: .init(reduceMotion: true)), at: 6).isEmpty)
        #expect(drive.advance(high, at: 7).allSatisfy { $0.timeline.duration == 0 })
    }

    /// The parts of one mechanism must not part when their tile gets a new height.
    @Test func aTileThatMovesSnapsAllItsParts() throws {
        let fan = try #require(try screen().sample?.sensors?.fans.first)
        func board(fans: Int) throws -> RenderScene {
            scene(try screen {
                $0.sample?.sensors?.fans = Array(repeating: fan, count: fans)
                $0.sample?.memory.totalBytes = 1000
                $0.sample?.memory.usedBytes = 1000
            })
        }
        let drive = HistoryGlideDrive(), one = try board(fans: 1), none = try board(fans: 0)
        _ = drive.advance(one, at: 0)
        for (scene, now) in [(none, 5.0), (one, 9)] {
            let flights = drive.advance(scene, at: now)
            for part in ["memory.spring", "memory.cam", "memory.finger", "cpu.pinion", "gpu.blade.0", "disk.drawer"] {
                let flight = try #require(flights.first { $0.id.hasSuffix(part) }, "\(part)")
                #expect(flight.transform(at: now) == flight.to, "\(part)")
            }
        }
    }

    /// The tile prints a dash at once, so its gauge must not still show the last load.
    @Test func aReadingThatComesOrGoesSnapsItsGauge() throws {
        func board(_ id: String, missing: Bool) throws -> RenderScene {
            scene(try screen {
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
            _ = drive.advance(try board(id, missing: false), at: 0)
            for (missing, now) in [(true, 5.0), (false, 9)] {
                let flight = try #require(drive.advance(try board(id, missing: missing), at: now).first { $0.id.hasSuffix(part) }, "\(part)")
                #expect(flight.transform(at: now) == flight.to, "\(part) missing: \(missing)")
            }
        }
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
        let cabinet = HistoryCabinet(frame: Rect2D(width: 49.6, height: 78), level: 0.5, hot: false, active: false, paper: .init())
        for i in 0..<HistoryCabinet.drawers {
            let slot = cabinet.slot(i)
            #expect(slot.x >= cabinet.body.x && slot.maxX <= cabinet.body.maxX && slot.y >= cabinet.body.y && slot.maxY <= cabinet.body.maxY)
            #expect(slot.height > 3)
        }
    }

    /// Reads the background from the rendered pixels, because lamp, beam, metal and screen lie under the glyphs.
    @Test(arguments: [DisplayOptions(), DisplayOptions(increaseContrast: true), DisplayOptions(reduceTransparency: true)])
    func textOverTheLanternAndTheDialsKeepsItsContrast(options: DisplayOptions) throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), renderer = try MetalBackgroundRenderer(device: device)
        func luminance(_ c: SIMD3<Double>) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.x) + 0.7152 * linear(c.y) + 0.0722 * linear(c.z)
        }
        func pixels(_ scene: RenderScene) throws -> [UInt8] {
            let image = try renderer.renderOffscreen(scene: scene), data = try #require(image.dataProvider?.data)
            return [UInt8](data as Data)
        }
        /// Color under the title of the GPU, by load.
        var screens: [SIMD3<Double>] = []
        for load in [0.0, 77, 100] {
            let full = scene(try screen {
                $0.sample?.gpu?.usagePercent = load
                $0.sample?.cpu.pCorePercent = 41
                $0.sample?.cpu.eCorePercent = 17
                $0.sample?.sensors?.gpuTempCelsius = 52
            }, options: options)
            var bare = full
            bare.textRuns = []
            let ground = try pixels(bare)
            // The dials do not follow the GPU.
            for text in ["GPU", "\(Int(load))%", "52°C"] + (load == 0 ? ["P", "E", "%"] : []) {
                // A fault adds a mark to the title.
                let runs = full.textRuns.filter { $0.text == text || $0.text == text + "!" }
                let color = try #require(runs.first, "\(text)").color, glyph = luminance(SIMD3(Double(color.r), Double(color.g), Double(color.b)))
                func painted(_ ink: ColorRGBA) throws -> [UInt8] {
                    var one = full
                    one.textRuns = runs.map { var run = $0; run.color = ink; return run }
                    return try pixels(one)
                }
                // White and black glyphs differ only where the glyph covers the pixel. The faint edge does not count.
                let white = try painted(ColorRGBA(r: 1, g: 1, b: 1, a: 1)), black = try painted(ColorRGBA(r: 0, g: 0, b: 0, a: 1))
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
                // The per cent sign touches the brass rim of its register with about 1 % of its pixels.
                let worst = ratios[ratios.count / 50]
                #expect(worst >= 4.5, "\(text) at \(load) %: \(worst)")
                if text == "GPU" { screens.append(under.sorted { luminance($0) < luminance($1) }[under.count / 2]) }
            }
        }
        // The light of the lamp reaches the screen only with the plain display options.
        let dark = try #require(screens.first), light = try #require(screens.last)
        if options == DisplayOptions() { #expect(luminance(light) > luminance(dark) + 0.01) } else { #expect(light == dark) }

        // Nor does a beam cross the gap between the lens and the screen.
        func gap(_ load: Double) throws -> [RenderPrimitive] {
            let tiles = tiles(try screen { $0.sample?.gpu?.usagePercent = load }, options: options), tile = Rect2D(try #require(tiles.board.packages[.gpu]))
            let lens = HistoryLantern(frame: tile, level: 0, hot: false, lit: false)
            var out = PrimitiveEmitter(bounds: tile)
            tiles.face(&out, .gpu)
            return out.primitives.filter { $0.frame.x >= lens.center.x + lens.radius * 0.85 && $0.frame.maxX <= lens.screen.x + 0.01 }
        }
        #expect(try (gap(70) == gap(0)) == (options != DisplayOptions()))
    }

    /// An idle cabinet shows a brass front for each started twentieth of the disk, and no other.
    @Test func anExactBoundaryShowsNoFrontForTheEmptyNextDrawer() throws {
        func cabinet(_ level: Float, active: Bool = false) -> HistoryCabinet {
            HistoryCabinet(frame: Rect2D(width: 49.6, height: 78), level: level, hot: false, active: active, paper: .init())
        }
        func fronts(_ level: Float) -> Int {
            // The knob is the only disk of this size on a front.
            func knobs(_ draw: (inout PrimitiveEmitter) -> Void) -> [SIMD2<Float>] {
                var out = PrimitiveEmitter(bounds: Rect2D(width: 49.6, height: 78))
                draw(&out)
                return out.primitives.filter { abs($0.frame.width - 1.7) < 0.01 && abs($0.frame.height - 1.7) < 0.01 }.map { SIMD2($0.frame.x, $0.frame.y) }
            }
            var places = knobs(cabinet(level).drawBase)
            for part in cabinet(level).parts {
                let shift = SIMD2(part.transform.translation.x, part.transform.translation.y)
                for knob in knobs(part.draw).map({ $0 + shift }) where !places.contains(where: { simd_distance($0, knob) < 0.5 }) { places.append(knob) }
            }
            return places.count
        }
        #expect([0, 0.5, 0.95, 1].map(fronts) == [0, 10, 19, 20])
        #expect(fronts(0.501) == 11)
        // A drawer in use is open, also when it is still empty.
        #expect(cabinet(0.5, active: true).parts.count == 1)
    }

    @Test func moreTrafficSendsMoreAndFasterCapsules() {
        #expect(HistoryPost.capsules(0) == 0 && HistoryPost.capsules(0.01) == 1 && HistoryPost.capsules(1) == 3)
        #expect(HistoryPost.pace(1) > HistoryPost.pace(0.2))
    }

    @Test func everyRateAndTemperatureMovesAnInstrument() throws {
        func rider(_ bytes: Double) throws -> Float {
            let scene = scene(try screen { $0.sample?.network.receivedBytesPerSecond = bytes })
            return try #require(scene.spatialLayers.first { $0.id.hasPrefix(HistoryGlideDrive.prefix) && $0.id.hasSuffix("network.rider.0") }).declared.translation.x
        }
        #expect(try rider(0) == 0 && rider(50_000) > rider(2_000) && rider(50_000_000) > rider(50_000))
        #expect(HistoryFoundry.mercury(20) == 0 && HistoryFoundry.mercury(60) == 0.5 && HistoryFoundry.mercury(130) == 1)
        // A mercury thread for each measured temperature, and none without a sensor.
        func threads(_ id: MetricID, _ edit: (inout ScreenSnapshot) -> Void = { _ in }) throws -> Int {
            var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
            tiles(try screen(edit)).face(&out, id)
            return out.primitives.count { $0.kind == .lineSegment && $0.fill == HistoryFoundry.amberWarm }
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
        #expect(HistoryEngine.spread(0.9) > HistoryEngine.spread(0.1) && HistoryEngine.spread(1) < .pi / 2)
        // The wheel needs three frames or more for one spoke at full power.
        #expect(Motion.loopFPS / (HistoryEngine.speed(1) * 6) >= 3)
        // The rod reaches the cylinder at both ends of its way.
        let engine = HistoryEngine(frame: Rect2D(width: 99, height: 34), level: 1, hot: false, rotor: .init())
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
