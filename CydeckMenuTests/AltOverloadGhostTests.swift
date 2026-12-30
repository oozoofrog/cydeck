import AppKit
import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor
struct AltOverloadGhostTests {
    private static let panelSize = CGSize(width: 380, height: 760)
    private static let panelViewport = Size2D(width: 380, height: 760)

    private static func meltdownPanelState(ice: ICEShieldLevel = .standard,
                                           options: DisplayOptions = .init(),
                                           update: UpdateNotice? = nil) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.cyberpsychosisScreen()
        screen.iceShield = ice
        var state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                      size: panelSize, standalone: true)
        state.softwareUpdate = update
        return state
    }

    @Test func meltdownMountsVoidPreservingNonInteractiveGhostBehindCards() async throws {
        let state = try Self.meltdownPanelState(ice: .standard)
        try #require(state.overloadVFX.stage == 4 && state.altGhostBudget.isMounted)
        let scene = await SwiftalEngine(
            root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
            viewport: Self.panelViewport
        ).buildScene()

        // Distinct identifiers — never update identifiers, no cube, no ParticleAttraction, no update.install hit region.
        let ghostLayer = try #require(scene.spatialLayers.first { $0.id == AltOverloadGhostView.ghostLayerID })
        #expect(ghostLayer.viewportID == AltOverloadGhostView.viewportID)
        #expect(!ghostLayer.declared.interactive)
        #expect(ghostLayer.declared.opacity > 0 && ghostLayer.declared.opacity <= AltGhostBudget.maxRawOpacity)

        let mesh = try #require(scene.meshes3D.first { $0.id == AltOverloadGhostView.meshID })
        #expect(mesh.mesh.reliefInk?.glyphSurfaceOpacity == nil, "void between red glyphs must stay 100% transparent")
        #expect(mesh.mesh.reliefInk?.glyphMotion != nil)
        #expect(mesh.mesh.vertices.allSatisfy { $0.color.z < 0.45 }, "no blue update-cube reflection in overload ghost")

        #expect(!scene.meshes3D.contains { $0.id == UpdateRelief.meshID })
        #expect(!scene.spatialLayers.contains { $0.id == "update.cube" })
        #expect(scene.particleAttraction == nil)
        #expect(!scene.accessibilityNodes.contains { $0.identifier == "update.install" })

        // Background depth layering: grid layer comes first, ghost sits behind z=0 cards.
        let gridIndex = try #require(scene.spatialLayers.firstIndex { $0.id == PanelSpatial.gridLayer })
        let ghostIndex = try #require(scene.spatialLayers.firstIndex { $0.id == AltOverloadGhostView.ghostLayerID })
        #expect(ghostIndex > gridIndex)
        #expect(abs(ghostLayer.declared.translation.z - AltOverloadGhostView.panelZ) < 0.01)
    }

    @Test func activeUpdateAndAccessibilityGatesCompletelyUnmountAltGhost() async throws {
        // 1. Software update active -> strict mutual exclusion (no overload ghost mounted).
        let withUpdate = try Self.meltdownPanelState(update: UpdateNotice(phase: .ready, release: nil, verifiedAt: 0))
        #expect(!withUpdate.altGhostBudget.isMounted)
        let updateScene = await SwiftalEngine(
            root: SwiftalMainPanelView(state: withUpdate, streams: .init(withUpdate.data.screen)),
            viewport: Self.panelViewport
        ).buildScene()
        #expect(!updateScene.meshes3D.contains { $0.id == AltOverloadGhostView.meshID })
        #expect(!updateScene.spatialLayers.contains { $0.id == AltOverloadGhostView.ghostLayerID })

        // 2. ICE .seal, Reduce Motion, Increase Contrast, Reduce Transparency, Low Power -> never mounted.
        let blockedConfigs: [(ICEShieldLevel, DisplayOptions)] = [
            (.seal, DisplayOptions()),
            (.raw, DisplayOptions(reduceMotion: true)),
            (.raw, DisplayOptions(increaseContrast: true)),
            (.raw, DisplayOptions(reduceTransparency: true)),
            (.raw, DisplayOptions(lowPower: true)),
        ]
        for (ice, opts) in blockedConfigs {
            let blocked = try Self.meltdownPanelState(ice: ice, options: opts)
            #expect(!blocked.altGhostBudget.isMounted, "\(ice) \(opts)")
            let scene = await SwiftalEngine(
                root: SwiftalMainPanelView(state: blocked, streams: .init(blocked.data.screen)),
                viewport: Self.panelViewport
            ).buildScene()
            #expect(!scene.meshes3D.contains { $0.id == AltOverloadGhostView.meshID }, "\(ice) \(opts)")
        }

        // 3. `.raw` clamps ghost opacity at 0.52.
        let rawState = try Self.meltdownPanelState(ice: .raw)
        #expect(rawState.altGhostBudget.peakOpacity <= AltGhostBudget.maxRawOpacity)
        #expect(rawState.altGhostBudget.baseOpacity <= AltGhostBudget.maxRawOpacity)
    }

    @Test func xrayHUDMountsHandsSilhouetteOnlyWhileMinimalHUDNeverMountsAltGhost() async throws {
        var screen = try PanelFixtures.cyberpsychosisScreen()
        screen.iceShield = .standard

        // X-Ray HUD at Stage 4 mounts crimson hands ghost behind the cutaway (`opacity <= 0.22`).
        screen.overlayOptions.style = .xray
        let xrayPres = OverlayPresentation(screen: screen, agentActiveRecently: false, options: .init())
        let xrayState = SwiftalOverlayState(presentation: xrayPres, theme: Theme())
        #expect(xrayState.altGhostBudget.isMounted && xrayState.altGhostBudget.hudOpacity <= AltGhostBudget.maxHUDStage4Opacity)
        let xrayScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: xrayState),
                                            viewport: xrayState.viewport).buildScene()
        let hudGhost = try #require(xrayScene.spatialLayers.first { $0.id == AltOverloadGhostView.hudGhostLayerID })
        #expect(!hudGhost.declared.interactive && hudGhost.declared.opacity <= AltGhostBudget.maxHUDStage4Opacity)
        let hudMesh = try #require(xrayScene.meshes3D.first { $0.id == AltOverloadGhostView.hudMeshID })
        #expect(hudMesh.mesh.reliefInk?.glyphSurfaceOpacity == nil)

        // Minimal HUD MUST NEVER mount the Alt ghost.
        screen.overlayOptions.style = .strip
        let stripPres = OverlayPresentation(screen: screen, agentActiveRecently: false, options: .init())
        let stripState = SwiftalOverlayState(presentation: stripPres, theme: Theme())
        #expect(!stripState.altGhostBudget.isMounted)
        let stripScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: stripState),
                                             viewport: stripState.viewport).buildScene()
        #expect(!stripScene.meshes3D.contains { $0.id == AltOverloadGhostView.hudMeshID })
    }

    @Test func altGhostTransitionsRunZeroLayoutAndRetireReleasesZeroGPUBytes() async throws {
        let state = try Self.meltdownPanelState(ice: .standard)
        let context = try SwiftalMetalContext(device: try #require(MTLCreateSystemDefaultDevice()))
        do {
            let view = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
            let mounted = try view.makeHost(context: context)
            _ = await mounted.engine.buildScene()
            let passes = mounted.engine.layoutPassCount

            // Playing GPU SpatialTransition on `overload.altGhost` triggers 0 layout passes.
            let move = try #require(AltOverloadGhostView.panelTransition(
                for: state.altGhostBudget, size: Self.panelViewport, startTime: GPUMotionClock.now()))
            mounted.playSpatialTransition(move)
            await mounted.engine.waitUntilIdle()
            #expect(mounted.engine.layoutPassCount == passes)

            // Offscreen render verifies the mounted mesh compiles & draws cleanly, then retire releases to 0 bytes.
            let scene = try #require(mounted.engine.latestScene)
            _ = try await mounted.metalView.renderer.renderOffscreen(scene: scene, animationClock: GPUMotionClock.now())
            mounted.retire()
        }
        try await waitUntil(seconds: 5) {
            let snap = await context.resourceSnapshot()
            return snap.activeRendererCount == 0 && snap.meshBufferBytes == 0 && snap.depthTextureBytes == 0 && snap.atlasBytes == 0
        }
    }

    /// Opt-in Metal offscreen visual inspection capture (`CYDECK_LOAD_VFX_CAPTURE=<dir>`).
    /// Renders Main Panel (Stage 0/3/4, ICE seal/standard/raw, update mutual-exclusion), 6 standalone device
    /// signatures, and X-Ray / Minimal HUD Stage 4 through the real Swiftal 0.26.1 Metal pipeline.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_LOAD_VFX_CAPTURE"] != nil))
    func captureLoadVFXVisualInspectionScenarios() async throws {
        let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_LOAD_VFX_CAPTURE"]))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let renderer = try MetalBackgroundRenderer()
        let clock = 250.0

        func save(_ image: CGImage, named name: String) throws {
            let rep = NSBitmapImageRep(cgImage: image)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent(name))
        }

        func renderPanel(_ state: SwiftalPanelState, crt: Bool = true, named name: String) async throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let engine = SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: streams),
                                       viewport: Self.panelViewport, scale: 2, clearColor: .clear)
            let scene = await engine.buildScene()
            let tear = PanelHost.schematicTearRect(scene: scene, size: Self.panelSize, scrollOffset: 0)
            let effect: CRTScreenEffect = crt
                ? .panel(options: state.theme.options, launching: false,
                         overdrive: state.data.strain.tier == .cyberpsychosis,
                         strain: state.data.strain, tearRect: tear,
                         ice: state.data.screen.iceShield,
                         overload: state.overloadVFX.cascade)
                : .off
            let image = try await renderer.renderOffscreen(
                scene: scene, streams: [streams.cpu, streams.gpu],
                screenEffect: effect, animationClock: clock)
            try save(image, named: name)
        }

        // 1. Calm baseline (Stage 0)
        var calmScreen = try PanelFixtures.screen(formFactor: .macBookPro)
        calmScreen.crtEffectEnabled = true
        let calmState = SwiftalPanelState(data: PanelData(calmScreen), size: Self.panelSize, standalone: true)
        try await renderPanel(calmState, named: "01_panel_calm_stage0.png")

        // 2. Single CPU runaway promoted to Stage 3 (amber->fury + z=-18 Alt deepBleed)
        var cpuScreen = try PanelFixtures.screen(formFactor: .macStudio)
        cpuScreen.crtEffectEnabled = true
        cpuScreen.sample?.battery = nil
        cpuScreen.sample?.sensors?.systemWatts = 45
        cpuScreen.sample?.cpu.usagePercent = 100
        cpuScreen.sample?.cpu.pCorePercent = 100
        cpuScreen.sample?.cpu.eCorePercent = 96
        cpuScreen.sample?.sensors?.cpuTempCelsius = 101.4
        cpuScreen.sample?.thermalState = "critical"
        cpuScreen.sample?.gpu = nil
        if let total = cpuScreen.sample?.memory.totalBytes {
            cpuScreen.sample?.memory.usedBytes = UInt64(Double(total) * 0.92)
        }
        let cpuData = PanelData(cpuScreen)
        let cpuDyn = OverloadDynamicsSnapshot(
            faults: [.cpu: .critical],
            cascade: OverloadCascade(faults: [.cpu: .critical], effectiveStage: 3),
            effectiveStage: 3,
            spike: OverloadSpikeEvent(device: .cpu, epoch: clock - 0.14, duration: 0.45,
                                      triggersImpact: true, triggersAltFlicker: false, triggersAltBreachPulse: false),
            dieCooldowns: [:], gridCooldownEpoch: nil, altDissolveEpoch: nil,
            altFlickerEpoch: nil, altBreachPulseEpoch: nil,
            lowBatteryFault: false, highPowerFault: false, lowDiskSpaceFault: false,
            memoryCompressionRatio: 0.2, swapActive: false)
        var cpuState = SwiftalPanelState(data: cpuData, size: Self.panelSize, standalone: true)
        cpuState.overloadDynamics = cpuDyn
        cpuState.overloadClock = clock
        try await renderPanel(cpuState, named: "02_panel_single_cpu_runaway_stage3.png")

        // 3. Stage 4 Total Meltdown: Standard, Seal, Raw
        for (ice, suffix) in [(ICEShieldLevel.standard, "03_panel_meltdown_stage4_standard.png"),
                              (.seal, "04_panel_meltdown_stage4_seal.png"),
                              (.raw, "05_panel_meltdown_stage4_raw.png")] {
            var s = try PanelFixtures.cyberpsychosisScreen()
            s.crtEffectEnabled = true
            s.iceShield = ice
            var st = SwiftalPanelState(data: PanelData(s), size: Self.panelSize, standalone: true)
            st.overloadClock = clock
            try await renderPanel(st, named: suffix)
        }

        // 3b. Stage 4 Meltdown on Z1 PROC (cutaway hidden -> glass background reveals Alt ghost behind process list)
        var procScreen = try PanelFixtures.cyberpsychosisScreen()
        procScreen.crtEffectEnabled = true
        var procState = SwiftalPanelState(data: PanelData(procScreen), size: Self.panelSize, stratum: .processes, standalone: true)
        procState.overloadClock = clock
        try await renderPanel(procState, named: "03b_panel_z1_proc_stage4_alt.png")

        // 4. Stage 4 Meltdown WITH software update active (mutual exclusion proof)
        var updScreen = try PanelFixtures.cyberpsychosisScreen()
        updScreen.crtEffectEnabled = true
        var updState = SwiftalPanelState(data: PanelData(updScreen), size: Self.panelSize, standalone: true)
        updState.softwareUpdate = UpdateNotice(phase: .ready, release: nil, verifiedAt: clock - 15)
        updState.overloadClock = clock
        try await renderPanel(updState, named: "06_panel_meltdown_update_exclusion.png")

        // 5. Six standalone device signatures (cutaway canvas at 2x)
        let devSize = CGSize(width: 172, height: 224)
        let devViewport = Size2D(width: Float(devSize.width), height: Float(devSize.height))
        var mbp = try PanelFixtures.screen(formFactor: .macBookPro)
        mbp.sample?.sensors?.cpuTempCelsius = 48
        let mbpData = PanelData(mbp)
        let mbpLayout = MacAnatomyLayout(.macBookPro)
        for id in OverloadCascade.devices {
            var readings = CutawayReadings(mbp, strain: mbpData.strain, options: .init(), metrics: mbpData.metrics)
            readings.faults = [id: .critical]
            let dyn = OverloadDynamicsSnapshot(
                faults: [id: .critical],
                cascade: OverloadCascade(faults: [id: .critical], effectiveStage: 2),
                effectiveStage: 2,
                spike: OverloadSpikeEvent(device: id, epoch: clock - 0.16, duration: 0.45,
                                          triggersImpact: false, triggersAltFlicker: false, triggersAltBreachPulse: false),
                dieCooldowns: [:], gridCooldownEpoch: nil, altDissolveEpoch: nil,
                altFlickerEpoch: nil, altBreachPulseEpoch: nil,
                lowBatteryFault: id == .battery, highPowerFault: false,
                lowDiskSpaceFault: id == .disk, memoryCompressionRatio: 0.7, swapActive: id == .memory)
            let view = ZStack(alignment: .topLeading) {
                Canvas(size: devViewport) { f, out in
                    out.roundedRect(f, fill: Ink.ground.rgba, cornerRadius: 8)
                }
                SwiftalMacSchematic(layout: mbpLayout, readings: readings, selection: id, options: .init(),
                                    phase: 0.37, proceduralSparks: true, strainTier: .cyberpsychosis, strainScore: 90,
                                    ice: .standard, dynamics: dyn)
                    .frame(width: devViewport.width, height: devViewport.height)
            }.frame(width: devViewport.width, height: devViewport.height)
            let scene = await SwiftalEngine(root: view, viewport: devViewport, scale: 2, clearColor: .clear).buildScene()
            let image = try await renderer.renderOffscreen(scene: scene, animationClock: clock)
            try save(image, named: "07_device_\(id.rawValue).png")
        }

        // 6. X-Ray HUD & Minimal HUD at Stage 4
        for (style, name) in [(OverlayStyle.xray, "08_hud_xray_stage4.png"),
                              (.strip, "09_hud_minimal_stage4.png")] {
            var hs = try PanelFixtures.cyberpsychosisScreen()
            hs.crtEffectEnabled = true
            hs.overlayOptions.style = style
            let pres = OverlayPresentation(screen: hs, agentActiveRecently: true, options: .init())
            let hState = SwiftalOverlayState(presentation: pres, theme: Theme())
            let scene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: hState),
                                            viewport: hState.viewport, scale: 2, clearColor: .clear).buildScene()
            let tear = style == .xray
                ? DeckHost.schematicTearRect(viewport: CGSize(width: CGFloat(hState.viewport.width), height: CGFloat(hState.viewport.height)))
                : .zero
            var fx = CRTScreenEffect.overlay(options: .init(), launching: false, overdrive: true,
                                             strain: pres.strain, tearRect: tear, ice: .standard,
                                             overload: hState.overloadVFX.cascade)
            if style == .xray && fx.furyVignette > 0.45 { fx.furyVignette = 0.45 }
            let image = try await renderer.renderOffscreen(scene: scene, screenEffect: fx, animationClock: clock)
            try save(image, named: name)
        }
    }
}
