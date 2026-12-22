import AVFoundation
import AppKit
import Combine
@_spi(Fixtures) import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor @Suite(.serialized) struct HistoryInfiniteClockworkTests {
    private static func overheatScreen() throws -> ScreenSnapshot {
        var screen = try PanelFixtures.cyberpsychosisScreen()
        screen.panelAppearance = .dem
        screen.overlayOptions.isEnabled = true
        guard var sample = screen.sample else { return screen }
        sample.cpu.usagePercent = 98
        sample.cpu.userPercent = 76
        sample.cpu.systemPercent = 22
        sample.cpu.pCorePercent = 99
        sample.cpu.eCorePercent = 92
        sample.sensors?.cpuTempCelsius = 95
        sample.sensors?.gpuTempCelsius = 92
        sample.sensors?.systemWatts = 88
        sample.thermalState = "critical"
        sample.memory.pressure = "critical"
        sample.memory.usedBytes = UInt64(Double(sample.memory.totalBytes) * 0.94)
        if let fan = sample.sensors?.fans.first {
            var hotFan = fan
            hotFan.rpm = max(fan.maxRPM ?? 5400, 5400)
            sample.sensors?.fans = [hotFan, hotFan]
        }
        screen.sample = sample
        return screen
    }

    private static func renderComposited(
        root: some SwiftalView,
        viewport: Size2D,
        spatialTransitions: [SpatialTransition] = [],
        clock: Double = 0,
        backgroundHex: UInt32 = 0x0F1115
    ) throws -> (raw: CGImage, composited: CGImage) {
        let host = try SwiftalHostView(root: root, clearColor: .clear, context: SwiftalMetalContext.shared())
        let scene = host.engine.buildSceneSync(viewport: viewport, scale: 2)
        let raw = try host.metalView.renderer.renderOffscreen(
            scene: scene,
            animationClock: clock,
            spatialTransitions: spatialTransitions
        )
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: nil,
            width: raw.width,
            height: raw.height,
            bitsPerComponent: 8,
            bytesPerRow: raw.width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let r = CGFloat((backgroundHex >> 16) & 0xFF) / 255
        let g = CGFloat((backgroundHex >> 8) & 0xFF) / 255
        let b = CGFloat(backgroundHex & 0xFF) / 255
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
        ctx.draw(raw, in: CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
        let composited = try #require(ctx.makeImage())
        return (raw, composited)
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: image)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    @Test func depthLayersMountNonInteractiveWithDistinctZDepths() throws {
        let state = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, language: .ko)
        let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
        let viewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
        let scene = SwiftalEngine(root: root, viewport: viewport).buildSceneSync()

        let expected: [(String, Float)] = [
            (HistoryDepthLayerID.abyss, HistoryDepthLayerID.abyssZ),
            (HistoryDepthLayerID.roseWheel, HistoryDepthLayerID.roseWheelZ),
            (HistoryDepthLayerID.vault, HistoryDepthLayerID.vaultZ),
            (HistoryDepthLayerID.flywheel, HistoryDepthLayerID.flywheelZ),
            (HistoryDepthLayerID.gallery, HistoryDepthLayerID.galleryZ),
            (HistoryDepthLayerID.alcoves, HistoryDepthLayerID.alcovesZ),
            (HistoryDepthLayerID.shutter, HistoryDepthLayerID.shutterZ)
        ]
        #expect(expected.map(\.1) == [-92, -84, -56, -52, -32, -10, -4])

        for (id, z) in expected {
            let matches = scene.spatialLayers.filter { $0.id == id }
            #expect(matches.count == 1, "Expected exactly 1 layer for \(id)")
            let layer = try #require(matches.first)
            #expect(layer.declared.interactive == false, "\(id) must be non-interactive")
            #expect(abs(layer.declared.translation.z - z) < 0.001, "\(id) expected z=\(z), got \(layer.declared.translation.z)")
            #expect(layer.viewportID == PanelSpatial.viewportID, "\(id) must mount under \(PanelSpatial.viewportID)")
        }

        // Existing Deus Ex clockwork assemblies + 5 recessed depth planes (`296` layers measured on M4 Pro fixture).
        #expect(scene.spatialLayers.count >= 5 && scene.spatialLayers.count <= 360,
                "Unexpected spatial layer count: \(scene.spatialLayers.count)")
    }

    @Test(arguments: [0, 4, LoadPace.nominal])
    func depthAbyssAndVaultPaceWithLoadLevelAndFreezeWhenReduced(level: Int) throws {
        var state = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, language: .en)
        state.theme.options.load = .active
        state.theme.options.pace = level
        let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
        let viewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
        let scene = SwiftalEngine(root: root, viewport: viewport).buildSceneSync()

        var drive = HistoryDrive()
        let flights = drive.advance(scene, at: 10)
        let byID = Dictionary(uniqueKeysWithValues: flights.map { ($0.id, $0) })

        let roseWheel = try #require(byID[HistoryDepthLayerID.roseWheel])
        let flywheel = try #require(byID[HistoryDepthLayerID.flywheel])
        // Structural piers/arches (`abyss`, `vault`) must NEVER cartwheel around the panel center.
        #expect(byID[HistoryDepthLayerID.abyss] == nil)
        #expect(byID[HistoryDepthLayerID.vault] == nil)
        let rate = LoadPace.rate(level: level)

        let expectedRose = Float(72) * HistoryDrive.secondsPerTooth / rate
        let expectedFly = Float(54) * HistoryDrive.secondsPerTooth / rate
        #expect(roseWheel.timeline.repeats == true)
        #expect(flywheel.timeline.repeats == true)
        #expect(abs(roseWheel.timeline.duration - expectedRose) < 0.01,
                "roseWheel duration \(roseWheel.timeline.duration) != \(expectedRose) for pace \(level)")
        #expect(abs(flywheel.timeline.duration - expectedFly) < 0.01,
                "flywheel duration \(flywheel.timeline.duration) != \(expectedFly) for pace \(level)")

        // Verify LoadTier.stasis stops cleanly.
        var stasisState = state
        stasisState.theme.options.load = .stasis
        let stasisScene = SwiftalEngine(
            root: SwiftalMainPanelView(state: stasisState, streams: .init(stasisState.data.screen)),
            viewport: viewport
        ).buildSceneSync()
        var stasisDrive = HistoryDrive()
        let stasisFlights = stasisDrive.advance(stasisScene, at: 10)
        for id in [HistoryDepthLayerID.roseWheel, HistoryDepthLayerID.flywheel] {
            let f = try #require(stasisFlights.first { $0.id == id })
            #expect(f.timeline.repeats == false && f.timeline.duration == 0)
        }

        // Verify Reduce Motion stops cleanly as well.
        var reducedState = state
        reducedState.theme.options.load = .active
        reducedState.theme.options.reduceMotion = true
        let reducedScene = SwiftalEngine(
            root: SwiftalMainPanelView(state: reducedState, streams: .init(reducedState.data.screen)),
            viewport: viewport
        ).buildSceneSync()
        var reducedDrive = HistoryDrive()
        let reducedFlights = reducedDrive.advance(reducedScene, at: 10)
        for id in [HistoryDepthLayerID.roseWheel, HistoryDepthLayerID.flywheel] {
            let f = try #require(reducedFlights.first { $0.id == id })
            #expect(f.timeline.repeats == false && f.timeline.duration == 0)
        }
    }

    @Test func mechanicalImpulsesAreOneShotPreserveScaleAndSuppressUnderReduceMotion() throws {
        let state = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, language: .ko)
        let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
        let viewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
        let host = try SwiftalHostView(root: root, clearColor: .clear, context: SwiftalMetalContext.shared())
        let scene = host.engine.buildSceneSync(viewport: viewport, scale: 2)
        let baselineLayers = scene.spatialLayers.map(\.declared)

        var drive = HistoryDrive()
        _ = drive.advance(scene, at: 0)

        let events: [HistoryMechanicalImpulse] = [
            .buttonPress(detentSign: 1),
            .stratumSwitch(from: .system, to: .processes),
            .settingsToggle(opening: true),
            .memoryToggle(opening: true),
            .metricSelect(.gpu),
            .timelineStep(deltaBins: 2, pinned: true),
            .valueSurge(metric: .cpu, delta: 18)
        ]

        for event in events {
            let flights = drive.impulse(event, in: scene, reduced: false, at: 1.0)
            #expect(!flights.isEmpty, "Expected impulse transitions for \(event)")
            for flight in flights {
                #expect(flight.timeline.repeats == false, "\(event) emitted repeating flight \(flight.id)")
                #expect(flight.timeline.duration > 0 && flight.timeline.duration <= 0.4,
                        "\(event) emitted out-of-range duration \(flight.timeline.duration) on \(flight.id)")
                #expect(flight.from.scale == flight.to.scale,
                        "\(event) altered scale on \(flight.id): \(flight.from.scale) -> \(flight.to.scale)")
                #expect(flight.id != HistoryDepthLayerID.roseWheel && flight.id != HistoryDepthLayerID.flywheel,
                        "\(event) must not override continuous loop on \(flight.id)")
                host.engine.playSpatialTransition(flight)
            }
            // Playing impulse transitions must never emit a layout rebuild or alter declared rest frames.
            #expect(host.engine.latestScene?.spatialLayers.map(\.declared) == baselineLayers)
            #expect(drive.impulse(event, in: scene, reduced: true, at: 1.0).isEmpty,
                    "\(event) must return [] under Reduce Motion")
        }
    }

    @Test func criticalOverheatUsesPhysicalLoadWithZeroGenericArcLightning() throws {
        let screen = try Self.overheatScreen()
        var options = DisplayOptions()
        options.load = .active
        let state = SwiftalPanelState(
            data: PanelData(screen),
            theme: Theme(options: options),
            size: CGSize(width: S.panelWidth, height: S.panelHeight),
            selectedMetric: .cpu,
            stratum: .system,
            language: .en
        )
        let root = SwiftalMainPanelView(state: state, streams: .init(screen))
        let viewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
        let scene = SwiftalEngine(root: root, viewport: viewport).buildSceneSync()

        // Verify strictly zero `.arc` lightning primitives anywhere on the Deus Ex panel (including `HistoryDeviceSurface`).
        let arcPrimitives = scene.primitives.filter { $0.effect?.kind == .arc }
        #expect(arcPrimitives.isEmpty, "Deus Ex panel must have zero generic .arc lightning primitives, found \(arcPrimitives.count)")

        // Confirm real 4-channel physical load accents are rendered (`flowPoint` convection/friction + `spinningPoint` governor).
        let flowPoints = scene.primitives.filter(\.isFlowPoint)
        let spinPoints = scene.primitives.filter(\.isSpinningPoint)
        #expect(!flowPoints.isEmpty, "Expected flowPoint convection/friction/commutator accents under overheat")
        #expect(!spinPoints.isEmpty, "Expected spinningPoint governor/flywheel accents under overheat")

        // Also directly probe `HistoryPhysicalLoad.drawBoardLoad` for zero `.arc` effects and positive physical cues.
        var direct = PrimitiveEmitter(bounds: Rect2D(width: 260, height: 236))
        HistoryPhysicalLoad.drawBoardLoad(&direct, layout: state.anatomyLayout,
                                          size: CGSize(width: 260, height: 236),
                                          readings: state.readings, strainScore: state.data.strain.score,
                                          options: options)
        let directArcs = direct.primitives.filter { $0.effect?.kind == .arc }
        #expect(directArcs.isEmpty)
        let directFlows = direct.primitives.filter(\.isFlowPoint)
        let directSpins = direct.primitives.filter(\.isSpinningPoint)
        #expect(!directFlows.isEmpty)
        #expect(!directSpins.isEmpty)

        // Verify temper curve shifts strongly warm at 95°C.
        let cold = HistoryPhysicalLoad.temperColor(heat: 0.05)
        let hot = HistoryPhysicalLoad.temperColor(heat: 0.92)
        #expect(hot.r > cold.r + 0.4)
    }

    @Test func transparentOuterCornerAndHundredCycleZeroByteRetention() async throws {
        let panelState = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, language: .ko)
        let panelViewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
        let panelRoot = SwiftalMainPanelView(state: panelState, streams: .init(panelState.data.screen))
        let panelScene = SwiftalEngine(root: panelRoot, viewport: panelViewport).buildSceneSync()
        var midDrive = HistoryDrive()
        let midTransitions = midDrive.advance(panelScene, at: 0)
        // Render mid-flight at clock = 4.5s to ensure hub-centered rotating wheels never spill past outer margins.
        let panelShot = try Self.renderComposited(
            root: panelRoot,
            viewport: panelViewport,
            spatialTransitions: midTransitions,
            clock: 4.5
        )
        let panelBitmap = NSBitmapImageRep(cgImage: panelShot.raw)
        #expect(panelBitmap.colorAt(x: 2, y: 2)?.alphaComponent == 0, "SYS panel outer corner (2, 2) must stay transparent at t=4.5s")
        #expect(panelBitmap.colorAt(x: panelBitmap.pixelsWide - 3, y: 2)?.alphaComponent == 0, "SYS panel top-right corner must stay transparent at t=4.5s")

        let hudPresentation = OverlayPresentation(
            screen: panelState.data.screen,
            agentActiveRecently: true,
            options: .init(),
            panelWidth: S.panelWidth
        )
        let hudState = SwiftalOverlayState(presentation: hudPresentation, theme: Theme(), language: .ko)
        let hudShot = try Self.renderComposited(
            root: SwiftalOverlayHUDView(state: hudState),
            viewport: hudState.viewport
        )
        let hudBitmap = NSBitmapImageRep(cgImage: hudShot.raw)
        #expect(hudBitmap.colorAt(x: 2, y: 2)?.alphaComponent == 0, "Compact HUD outer corner (2, 2) must be transparent")

        // 100-cycle Deus Ex (`panelAppearance == .dem`) open -> render -> close retains 0 B GPU memory.
        try await SharedGPUBaseline.exclusive {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-clockwork-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            let sample = try #require(panelState.data.screen.sample)
            let model = AppModel(directory: directory, lanes: .init(fast: { sample }, processes: { _ in .init() }))
            let panel = PanelHost(id: "clockwork-retention", model: model, theme: Theme(), confirm: { _, _ in })
            defer { panel.close() }
            var screen = panelState.data.screen
            screen.panelAppearance = .dem
            let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
            let context = try SwiftalMetalContext.shared()
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline {
                let snap = context.resourceSnapshot()
                if snap.activeRendererCount == 0 && snap.atlasBytes == 0 { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            let baseline = context.resourceSnapshot()
            for _ in 0..<100 {
                weak var retired: SwiftalHostView?
                try autoreleasepool {
                    panel.open(on: nil)
                    panel.crt.snapOpen()
                    panel.attachExposedContent(from: source.eraseToAnyPublisher())
                    let host = try #require(panel.swiftalHostView)
                    retired = host
                    source.send(screen)
                    let scene = host.engine.buildSceneSync()
                    var drive = HistoryDrive()
                    let transitions = drive.advance(scene, at: 0)
                    _ = try host.metalView.renderer.renderOffscreen(scene: scene, spatialTransitions: transitions)
                    panel.close()
                    #expect(panel.swiftalHostView == nil)
                }
                let cycleDeadline = Date().addingTimeInterval(5)
                while Date() < cycleDeadline {
                    if retired == nil && context.resourceSnapshot() == baseline { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                #expect(retired == nil)
            }
            let settled = context.resourceSnapshot()
            #expect(settled == baseline && settled.depthTextureBytes == 0 && settled.meshBufferBytes == 0 && settled.atlasBytes == 0)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_CLOCKWORK_SHOTS"] != nil))
    func exportClockworkVerificationScreenshots() throws {
        let dirPath = try #require(ProcessInfo.processInfo.environment["CYDECK_CLOCKWORK_SHOTS"])
        let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let viewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))

        func savePanel(_ filename: String, _ state: SwiftalPanelState, clock: Double = 0) throws {
            let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
            let host = try SwiftalHostView(root: root, clearColor: .clear, context: SwiftalMetalContext.shared())
            let scene = host.engine.buildSceneSync(viewport: viewport, scale: 2)
            var drive = HistoryDrive()
            let transitions = drive.advance(scene, at: 0)
            let shot = try Self.renderComposited(root: root, viewport: viewport, spatialTransitions: transitions, clock: clock)
            try Self.writePNG(shot.composited, to: dir.appendingPathComponent(filename))
        }

        try savePanel("sys-live.png", DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, language: .ko))
        try savePanel("sys-overheat.png", DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, stressed: true, language: .ko), clock: 0.4)
        try savePanel("proc.png", DeusExPreviewFixtures.panelState(stratum: .processes, language: .ko))
        try savePanel("agt.png", DeusExPreviewFixtures.panelState(stratum: .agents, language: .ko))
        try savePanel("memory.png", DeusExPreviewFixtures.panelState(metric: .memory, memoryPanel: .details, stressed: true, language: .ko))
        try savePanel("settings.png", DeusExPreviewFixtures.panelState(showSettingsSheet: true, language: .ko))

        let hudPanel = try DeusExPreviewFixtures.panelState(includeBattery: true, language: .ko)
        let hudPres = OverlayPresentation(screen: hudPanel.data.screen, agentActiveRecently: true, options: .init(), panelWidth: S.panelWidth)
        let hudState = SwiftalOverlayState(presentation: hudPres, theme: Theme(), language: .ko)
        let hudShot = try Self.renderComposited(root: SwiftalOverlayHUDView(state: hudState), viewport: hudState.viewport)
        try Self.writePNG(hudShot.composited, to: dir.appendingPathComponent("hud.png"))
    }
}

extension HistoryInfiniteClockworkTests {
    // Only the instrument inputs are scripted. The recorder, gears, depth planes and hands
    // all use the live panel's layout and drive.
    private func proofState(_ base: SwiftalPanelState, frame: Int) throws -> SwiftalPanelState {
        var state = base
        var screen = state.data.screen
        var sample = try #require(screen.sample)
        try #require(sample.sensors?.fans.isEmpty == false)
        let t = Double(max(0, frame - 270)) / 329
        let calm = frame < 270
        let cpu = calm ? 22 : 18 + 78*t
        let temperature = calm ? 64 : 62 + 36*t
        sample.cpu.usagePercent = cpu
        sample.cpu.userPercent = cpu * 0.75
        sample.cpu.systemPercent = cpu * 0.25
        sample.cpu.pCorePercent = cpu + 2
        sample.cpu.eCorePercent = cpu - 4
        sample.gpu?.usagePercent = cpu * 0.94
        sample.sensors?.cpuTempCelsius = temperature
        sample.sensors?.gpuTempCelsius = temperature - 4
        sample.sensors?.systemWatts = calm ? 22 : 20 + 72*t
        sample.sensors?.fans[0].rpm = calm ? 1550 : 1450 + 3750*t
        sample.sensors?.fans[0].maxRPM = 5400
        sample.memory.pressure = t > 0.9 ? "critical" : t > 0.65 ? "warning" : "normal"
        sample.memory.usedBytes = UInt64(Double(sample.memory.totalBytes) * (0.35 + 0.59*t))
        sample.network.receivedBytesPerSecond = 24_000_000 + t * 80_000_000
        screen.sample = sample
        state.data = PanelData(screen)
        state.theme.options.load = .active
        state.theme.options.pace = LoadPace.target(score: state.data.strain.score)
        let history = try #require(base.history)
        let previous = history.window.bins.dropLast().map { bin in
            var point = HistoryPoint(snapshot: sample)
            point.t = bin.start
            point.cpuPercent = bin.cpu.peak
            point.gpuPercent = bin.gpu.peak
            point.memoryPressure = bin.pressure?.rawValue ?? "normal"
            return point
        }
        let window = HistoryWindow(points: previous + [HistoryPoint(snapshot: sample)],
                                   span: .quarterHour, through: sample.timestamp)
        state.history = HistoryDisplay(window: window, pinned: nil, activity: history.activity)
        return state
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_CLOCKWORK_VIDEO"] != nil))
    func exportClockworkSixtyFPSVideo() throws {
        let path = try #require(ProcessInfo.processInfo.environment["CYDECK_CLOCKWORK_VIDEO"])
        let destination = URL(fileURLWithPath: path)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let movie = try ClockworkMovie(url: temporary)
        let viewport = Size2D(width: 360, height: 690)
        let base = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, width: 360, language: .ko)
        let procBase = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .processes, width: 360, language: .ko)
        let renderer = try MetalBackgroundRenderer(context: SwiftalMetalContext.shared())
        var drive = HistoryDrive()
        var bank = FanRotorBank()
        var pace = LoadPace()
        let events: [Int: HistoryMechanicalImpulse] = [
            150: .buttonPress(detentSign: 1), 177: .metricSelect(.gpu),
            204: .stratumSwitch(from: .system, to: .processes),
            246: .stratumSwitch(from: .processes, to: .system), 268: .metricSelect(.cpu)
        ]
        var irisActive = false
        let shotFrames: [Int: String] = [
            45: "v3-01-depth-parallax.png",
            210: "v3-02-louver-mid-wave.png",
            216: "v3-03-louver-locked-opaque.png",
            232: "v3-04-proc-open.png",
            595: "v3-05-peak-load-96.png"
        ]
        let shotDir = destination.deletingLastPathComponent()
        var scene: RenderScene?
        var flights: [String: SpatialTransition] = [:]
        var timings: [Double] = []
        for frame in 0..<600 {
            try autoreleasepool {
                let clock = Double(frame) / 60
                if frame == 0 || frame == 216 || frame == 258 || frame >= 270 {
                    var state: SwiftalPanelState
                    if frame == 216 {
                        state = procBase
                    } else if frame == 258 {
                        state = try proofState(base, frame: 0)
                    } else {
                        state = try proofState(base, frame: frame)
                    }
                    state.theme.options.pace = pace.update(score: state.data.strain.score, at: clock)
                    bank.update(fanCount: state.readings.fans.count, readings: state.readings, allowMotion: true, at: clock)
                    state.fanRotors = bank.rotors
                    let panel = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
                    let next = SwiftalEngine(root: panel, viewport: viewport, scale: 2, clearColor: .clear).buildSceneSync()
                    _ = drive.advance(next, at: clock)
                    // Preserve active louver shutter & cam flights across the locked-curtain swaps at frames 216 & 258.
                    let activeIris = flights.filter { HistoryIrisShutter.owns($0.key) }
                    flights = drive.flights
                    if irisActive {
                        for (k, v) in activeIris { flights[k] = v }
                    }
                    scene = next
                }
                let current = try #require(scene)
                if let event = events[frame] {
                    let kicks = drive.impulse(event, in: current, reduced: false, at: clock)
                    try #require(!kicks.isEmpty)
                    for kick in kicks { flights[kick.id] = kick }
                    if event.isScreenTransition { irisActive = true }
                }
                let angle = Float(min(1, clock / 2.5)) * 2 * Float.pi
                let offset = SIMD2(sin(angle), 0.4 * (1 - cos(angle))) * PanelSpatial.maxParallax
                let cam = PanelSpatial.panelCamera(viewport).withParallax(offset)
                let start = CACurrentMediaTime()
                let image = try renderer.renderOffscreen(scene: current, animationClock: clock,
                                                         cameras: [PanelSpatial.viewportID: cam],
                                                         spatialTransitions: Array(flights.values))
                timings.append((CACurrentMediaTime() - start) * 1000)
                if let shotName = shotFrames[frame] {
                    let composited = try Self.compositeOnDarkBackdrop(image)
                    try Self.writePNG(composited, to: shotDir.appendingPathComponent(shotName))
                }
                try movie.append(image, frame: frame)
            }
        }
        try movie.finish()
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        timings.sort()
        print(String(format: "Clockwork %d frames, Metal render median %.2f ms/frame, p95 %.2f ms/frame",
                     timings.count, (timings[299] + timings[300])/2, timings[569]))
    }
}

private final class ClockworkMovie {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 720, AVVideoHeightKey: 1380,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000, AVVideoExpectedSourceFrameRateKey: 60]
        ])
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 720, kCVPixelBufferHeightKey as String: 1380,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        try #require(writer.canAdd(input))
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ image: CGImage, frame: Int) throws {
        try #require(image.width == 720 && image.height == 1380)
        let deadline = CACurrentMediaTime() + 15
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing, CACurrentMediaTime() < deadline else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
        let pool = try #require(adaptor.pixelBufferPool)
        var storage: CVPixelBuffer?
        try #require(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &storage) == kCVReturnSuccess)
        let buffer = try #require(storage)
        do {
            try #require(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            let context = try #require(CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                                 width: 720, height: 1380, bitsPerComponent: 8,
                                                 bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                                 bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                                    CGImageAlphaInfo.premultipliedFirst.rawValue))
            let rect = CGRect(x: 0, y: 0, width: 720, height: 1380)
            context.setFillColor(red: 11/255, green: 14/255, blue: 20/255, alpha: 1)
            context.fill(rect)
            context.draw(image, in: rect)
        }
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 60)) else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
    }

    func finish() throws {
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 600, timescale: 60))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout: .now() + 60) == .success, writer.status == .completed else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
    }
}

extension HistoryInfiniteClockworkTests {
    @Test(arguments: [CGFloat(320), 360, 380])
    func physicalContactsClearTheEngravings(width: CGFloat) throws {
        let base = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, width: width, language: .en)
        var spread: Float = 0
        // The live wheel plan is randomized. Some seeds tuck every contact behind a
        // faceplate. Use the same known, exposed mesh for both density measurements.
        let plan = HistoryWorksPlan(seed: 42)
        var sparkCount = 0
        for frame in [0, 365, 599] {
            let state = try proofState(base, frame: frame)
            let layout = state.anatomyLayout
            let size = CGSize(width: CGFloat(state.historyWidth), height: CGFloat(HistorySheet.stageHeight))
            let bounds = Rect2D(width: Float(size.width), height: Float(size.height))
            let anchors = HistoryParts.boardAnchors(for: layout, in: size)
            let options = state.theme.options
            let readings = state.readings
            let score = state.data.strain.score
            let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
            let viewport = Size2D(width: Float(width), height: 690)
            let scene = SwiftalEngine(root: root, viewport: viewport).buildSceneSync()
            #expect(scene.primitives.contains { $0.isSpinningPoint })
            #expect(scene.primitives.contains { $0.isFlowPoint })
            #expect(!scene.primitives.contains { p in
                p.effect?.kind == .arc || p.effect?.kind == .shockwave || p.effect?.kind == .ember
            })

            var surface = PrimitiveEmitter(bounds: bounds)
            HistoryPhysicalLoad.drawBoardSurfaceLoad(&surface, layout: layout, size: size, readings: readings,
                                                     strainScore: score, options: options)
            let flows = surface.primitives.filter(\.isFlowPoint)
            let spins = surface.primitives.filter(\.isSpinningPoint)
            try #require(!flows.isEmpty && !spins.isEmpty)
            #expect(spins.allSatisfy { $0.motion.rate < 0 })
            let fan = try #require(anchors.fans.first)
            let collar = try #require(spins.first { $0.motion.pivot == fan.center })
            #expect(collar.motion.rate == GPUMotionClock.quantize(rate: readings.rotorRate(at: 0)))
            let weights = spins.filter { $0.borderWidth == 2.8 }
            try #require(weights.count == 2)
            let radius = abs(weights[0].param0 - weights[0].motion.pivot.x)
            #expect(radius > spread)
            spread = radius
            let net = try #require(anchors.packages[.network])
            let posts = net.busTerminals
            let tick = try #require(flows.first { $0.motion.pivot.y == posts[0].y && $0.motion.pivot.x < posts[1].x })
            #expect(tick.frame.x > posts[0].x && tick.frame.maxX < posts[1].x)
            for id in [MetricID.cpu, .gpu, .battery] {
                let package = try #require(anchors.packages[id])
                for lug in package.busTerminals {
                    #expect(flows.contains { $0.motion.pivot == lug })
                }
            }
            var mesh = PrimitiveEmitter(bounds: bounds)
            HistoryPhysicalLoad.drawGearFriction(&mesh, plan: plan, size: size, occupied: anchors.occupied,
                                                 load: readings.components[.cpu]?.fraction ?? 0, pace: 1, alpha: 1)
            if frame > 0 {
                let sparks = mesh.primitives.filter(\.isFlowPoint)
                try #require(!sparks.isEmpty)
                #expect(sparks.count > sparkCount)
                #expect(sparks.allSatisfy { (1.1...1.7).contains($0.borderWidth) })
                sparkCount = sparks.count
            }
            // Swiftal includes both head diameter and trail in the flow primitive's bounds.
            for p in surface.primitives + mesh.primitives {
                let f = p.frame
                let box = CGRect(x: CGFloat(f.x), y: CGFloat(f.y), width: CGFloat(f.width), height: CGFloat(f.height))
                #expect(!anchors.packages.values.contains { box.intersects($0.rect) })
                #expect(!anchors.clusters.contains { box.intersects($0) })
            }
            var cavity = PrimitiveEmitter(bounds: bounds)
            HistoryPhysicalLoad.drawBoardCavityLoad(&cavity, layout: layout, size: size, readings: readings,
                                                    strainScore: score, options: options)
            #expect(cavity.primitives.contains { $0.isFlowPoint && $0.borderColor.g < 0 })
            #expect(cavity.primitives.contains { $0.isFlowPoint && $0.borderColor.r < 0 && $0.borderColor.g == 0 })
            var contrast = PrimitiveEmitter(bounds: bounds)
            HistoryPhysicalLoad.drawBoardSurfaceLoad(&contrast, layout: layout, size: size, readings: readings,
                                                     strainScore: score, options: DisplayOptions(increaseContrast: true))
            let damped = contrast.primitives.filter(\.isFlowPoint)
            #expect(damped.count == flows.count)
            for (a, b) in zip(flows, damped) {
                #expect(abs(b.fill.a - a.fill.a * 0.55) < 0.001)
            }
            for still in [DisplayOptions(reduceMotion: true), DisplayOptions(load: .stasis)] {
                var frozen = PrimitiveEmitter(bounds: bounds)
                HistoryPhysicalLoad.drawBoardLoad(&frozen, layout: layout, size: size, readings: readings,
                                                  strainScore: score, options: still)
                // Swiftal flattens zero-rate flows to stationary line segments.
                #expect(frozen.primitives.count == surface.primitives.count + cavity.primitives.count)
                #expect(frozen.primitives.allSatisfy { $0.motion.rate == 0 })
            }
        }
    }

    private static func compositeOnDarkBackdrop(_ raw: CGImage) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: nil, width: raw.width, height: raw.height, bitsPerComponent: 8, bytesPerRow: raw.width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 11/255, green: 14/255, blue: 20/255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
        ctx.draw(raw, in: CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
        return try #require(ctx.makeImage())
    }

    @Test func irisShutterEmitsThirteenNonRepeatingFlightsAndKeepsOuterCornersClear() throws {
        let state = try DeusExPreviewFixtures.panelState(metric: .cpu, stratum: .system, language: .ko)
        let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
        let viewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
        let scene = SwiftalEngine(root: root, viewport: viewport).buildSceneSync()

        let irisLayers = scene.spatialLayers.filter { $0.id.hasPrefix("dem.iris.") }
        #expect(irisLayers.count == 13, "Expected 1 rack + 12 louver slats, found \(irisLayers.count)")
        for layer in irisLayers {
            #expect(layer.declared.interactive == false)
            if layer.id == HistoryIrisShutter.ringID {
                #expect(layer.declared.opacity == 1)
            } else {
                #expect(layer.declared.opacity == 0)
            }
        }

        var drive = HistoryDrive()
        _ = drive.advance(scene, at: 0)
        let flights = drive.impulse(.stratumSwitch(from: .system, to: .processes), in: scene, reduced: false, at: 1.0)
        let irisFlights = flights.filter { $0.id.hasPrefix("dem.iris.") }
        #expect(irisFlights.count == 13, "Expected 13 named shutter flights on stratum switch, found \(irisFlights.count)")
        let allShutterFlights = flights.filter { HistoryIrisShutter.owns($0.id) }
        #expect(allShutterFlights.count == 26, "Expected 26 paired cam+slat/rack flights, found \(allShutterFlights.count)")
        for flight in allShutterFlights {
            #expect(flight.timeline.repeats == false)
            #expect(flight.from.scale == flight.to.scale)
            #expect(flight.timeline.duration > 0 && flight.timeline.duration <= 0.4)
        }
        // Verify full 100% opaque lock and strictly transparent outer corners at peak shutter closure.
        let peakClock = 1.0 + Double(HistoryIrisShutter.closingDuration) + Double(HistoryIrisShutter.lockDuration) * 0.5
        #expect(HistoryIrisShutter.closure(of: allShutterFlights, at: peakClock) == 1)
        let shot = try Self.renderComposited(root: root, viewport: viewport, spatialTransitions: flights, clock: peakClock)
        let bmp = NSBitmapImageRep(cgImage: shot.raw)
        #expect(bmp.colorAt(x: 2, y: 2)?.alphaComponent == 0)
        #expect(bmp.colorAt(x: bmp.pixelsWide - 3, y: 2)?.alphaComponent == 0)
        #expect(bmp.colorAt(x: bmp.pixelsWide / 2, y: bmp.pixelsHigh / 2)?.alphaComponent == 1)
    }

    @Test func missingPowerAndNetworkCannotEnergizeContacts() throws {
        var screen = try Self.overheatScreen()
        screen.sample?.battery = nil
        screen.sample?.sensors?.systemWatts = nil
        screen.sample?.unavailable = ["network"]
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: 690))
        let snapshot = HistoryLoadSnapshot(panel: state)
        #expect(snapshot.powerWatts == 0 && snapshot.networkLoad == 0)
        let size = CGSize(width: 260, height: 236)
        let anchors = HistoryParts.boardAnchors(for: state.anatomyLayout, in: size)
        let gpu = try #require(anchors.packages[.gpu])
        var surface = PrimitiveEmitter(bounds: .init(width: 260, height: 236))
        HistoryPhysicalLoad.drawBoardSurfaceLoad(&surface, layout: state.anatomyLayout, size: size,
                                                 readings: state.readings, strainScore: 100, options: .init())
        let ticks = surface.primitives.filter { $0.isFlowPoint && $0.cornerRadius == 0.15 }
        #expect(ticks.count == 4)
        #expect(ticks.allSatisfy { $0.motion.pivot.y <= gpu.busTerminals[0].y })
        #expect(!surface.primitives.contains { $0.isFlowPoint && $0.cornerRadius == 0.12 })
    }
}
