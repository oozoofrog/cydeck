import AppKit
import Combine
@_spi(Fixtures) import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor @Suite(.serialized) struct HistoryInfiniteClockworkTests {
    private static func overheatScreen() throws -> ScreenSnapshot {
        var screen = try PanelFixtures.cyberpsychosisScreen()
        screen.panelAppearance = .his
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

        // 100-cycle Deus Ex (`panelAppearance == .his`) open -> render -> close retains 0 B GPU memory.
        try await SharedGPUBaseline.exclusive {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-clockwork-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            let sample = try #require(panelState.data.screen.sample)
            let model = AppModel(directory: directory, lanes: .init(fast: { sample }, processes: { _ in .init() }))
            let panel = PanelHost(id: "clockwork-retention", model: model, theme: Theme(), confirm: { _, _ in })
            defer { panel.close() }
            var screen = panelState.data.screen
            screen.panelAppearance = .his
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
