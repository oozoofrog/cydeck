import AppKit
import Combine
import CydeckCore
import Foundation
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor
struct LowPowerViewTests {
    private let offer = UpdateRelease(version: "1.10.0", bytes: 13_100_000, digest: "sha256:" + String(repeating: "b", count: 64))

    private func screen(_ appearance: PanelAppearance, richProcesses: Bool = false) throws -> ScreenSnapshot {
        var snapshot = richProcesses ? try PanelFixtures.processScreen() : try PanelFixtures.screen()
        snapshot.panelAppearance = appearance
        snapshot.overlayOptions.isEnabled = true
        return snapshot
    }

    private func lowPowerOptions() -> DisplayOptions {
        var options = DisplayOptions()
        options.lowPower = true
        options.load = .stasis
        return options
    }

    private func assertPureFlat2D(_ scene: RenderScene, label: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(scene.meshes3D.isEmpty, "\(label): unexpected 3D meshes (\(scene.meshes3D.count))", sourceLocation: sourceLocation)
        #expect(scene.viewports3D.isEmpty, "\(label): unexpected 3D viewports (\(scene.viewports3D.count))", sourceLocation: sourceLocation)
        #expect(scene.spatialLayers.isEmpty, "\(label): unexpected spatial layers (\(scene.spatialLayers.count))", sourceLocation: sourceLocation)
        #expect(scene.particleAttraction == nil, "\(label): unexpected particle attraction", sourceLocation: sourceLocation)
        #expect(!scene.primitives.contains { $0.motion.isAnimated }, "\(label): unexpected animated primitive", sourceLocation: sourceLocation)
        #expect(!scene.primitives.contains { $0.effect != nil }, "\(label): unexpected GPU effect descriptor", sourceLocation: sourceLocation)
        #expect(!scene.primitives.contains { $0.glowRadius > 0 }, "\(label): unexpected glow primitive", sourceLocation: sourceLocation)
    }

    @Test(arguments: PanelAppearance.allCases)
    func lowPowerViewsUseZero3DZeroEffectsAndFewerPrimitives(_ appearance: PanelAppearance) throws {
        let snapshot = try screen(appearance, richProcesses: true)
        let streams = SwiftalPanelChartStreams(snapshot)
        let lowOpts = lowPowerOptions()
        let activeOpts = DisplayOptions()

        // Main Panel comparison across 320 / 360 / 380 pt
        for width: CGFloat in [320, 360, 380] {
            let size = CGSize(width: width, height: S.panelHeight)
            let vp = Size2D(width: Float(size.width), height: Float(size.height))
            let lowState = SwiftalPanelState(data: PanelData(snapshot), theme: Theme(options: lowOpts), size: size, language: .ko)
            let activeState = SwiftalPanelState(data: PanelData(snapshot), theme: Theme(options: activeOpts), size: size, language: .ko)
            let lowScene = SwiftalEngine(root: SwiftalMainPanelView(state: lowState, streams: streams), viewport: vp).buildSceneSync()
            let activeScene = SwiftalEngine(root: SwiftalMainPanelView(state: activeState, streams: streams), viewport: vp).buildSceneSync()
            assertPureFlat2D(lowScene, label: "\(appearance) panel \(Int(width))pt")
            #expect(lowScene.primitives.count < activeScene.primitives.count,
                    "\(appearance) panel \(Int(width))pt: low=\(lowScene.primitives.count) active=\(activeScene.primitives.count)")
            if width == 360 {
                print("LOWPOWER_STATS panel \(appearance): active=\(activeScene.primitives.count)prims/\(activeScene.meshes3D.count)meshes/\(activeScene.spatialLayers.count)layers -> low=\(lowScene.primitives.count)prims/0meshes/0layers")
            }
        }

        // Compact HUD comparison (single-row 248×32 mini bar)
        let lowPres = OverlayPresentation(screen: snapshot, agentActiveRecently: true, options: lowOpts)
        #expect(lowPres.isLowPower)
        #expect(lowPres.estimatedSize() == CGSize(width: 248, height: 32))
        let lowHUD = SwiftalOverlayState(presentation: lowPres, theme: Theme(options: lowOpts), language: .ko)
        let lowHUDScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: lowHUD), viewport: lowHUD.viewport).buildSceneSync()
        assertPureFlat2D(lowHUDScene, label: "\(appearance) hud")

        let activePres = OverlayPresentation(screen: snapshot, agentActiveRecently: true, options: activeOpts)
        let activeHUD = SwiftalOverlayState(presentation: activePres, theme: Theme(options: activeOpts), language: .ko)
        let activeHUDScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: activeHUD), viewport: activeHUD.viewport).buildSceneSync()
        #expect(lowHUD.viewport.height < activeHUD.viewport.height)
        #expect(lowHUDScene.primitives.count < activeHUDScene.primitives.count,
                "\(appearance) hud: low=\(lowHUDScene.primitives.count) active=\(activeHUDScene.primitives.count)")
        print("LOWPOWER_STATS hud \(appearance): active=\(activeHUDScene.primitives.count)prims/\(activeHUD.viewport.width)x\(activeHUD.viewport.height) -> low=\(lowHUDScene.primitives.count)prims/\(lowHUD.viewport.width)x\(lowHUD.viewport.height)")
    }

    @Test(arguments: PanelAppearance.allCases)
    func lowPowerMainPanelSupportsAllThreeTabsSettingsAndUpdates(_ appearance: PanelAppearance) throws {
        let snapshot = try screen(appearance, richProcesses: true)
        let streams = SwiftalPanelChartStreams(snapshot)
        let theme = Theme(options: lowPowerOptions())

        for width: CGFloat in [320, 380] {
            let size = CGSize(width: width, height: S.panelHeight)
            let vp = Size2D(width: Float(size.width), height: Float(size.height))
            for lang in [L10n.Language.ko, .en] {
                for stratum in PanelStratum.allCases {
                    let state = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, stratum: stratum, language: lang)
                    let scene = SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: streams), viewport: vp).buildSceneSync()
                    assertPureFlat2D(scene, label: "\(appearance) \(stratum) \(lang) \(Int(width))pt")
                    for tab in PanelStratum.allCases {
                        #expect(scene.accessibilityNodes.contains { $0.identifier == tab.focusID })
                    }
                    #expect(scene.accessibilityNodes.contains { $0.identifier == PanelFocus.menuBarToggle.id })
                    #expect(scene.accessibilityNodes.contains { $0.identifier == PanelFocus.quit.id })
                }

                // Settings sheet
                let cfg = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, showSettingsSheet: true, language: lang)
                let cfgScene = SwiftalEngine(root: SwiftalMainPanelView(state: cfg, streams: streams), viewport: vp).buildSceneSync()
                assertPureFlat2D(cfgScene, label: "\(appearance) cfg \(lang) \(Int(width))pt")
                #expect(cfgScene.accessibilityNodes.contains { $0.identifier == "cydeck.theme.cydeck" })
                #expect(cfgScene.accessibilityNodes.contains { $0.identifier == "cydeck.theme.his" })
                #expect(cfgScene.accessibilityNodes.contains { $0.identifier == "cydeck.overlayHUD" })
                #expect(cfgScene.accessibilityNodes.contains { $0.identifier == "lowPower.settings.done" })

                // Updates: downloading -> inline status, ready -> static clickable install button
                let downloading = UpdateNotice(phase: .downloading(45), release: offer, signalAt: 1)
                let dlState = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, softwareUpdate: downloading, language: lang)
                let dlScene = SwiftalEngine(root: SwiftalMainPanelView(state: dlState, streams: streams), viewport: vp).buildSceneSync()
                assertPureFlat2D(dlScene, label: "\(appearance) dl \(lang) \(Int(width))pt")
                #expect(dlScene.accessibilityNodes.contains { $0.identifier == "update.status" && $0.frame.height == UpdateStatus.height })

                let ready = UpdateNotice(phase: .ready, release: offer, verifiedAt: 2, signalAt: 1)
                let rdState = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, softwareUpdate: ready, language: lang)
                let rdScene = SwiftalEngine(root: SwiftalMainPanelView(state: rdState, streams: streams), viewport: vp).buildSceneSync()
                assertPureFlat2D(rdScene, label: "\(appearance) ready \(lang) \(Int(width))pt")
                #expect(rdScene.accessibilityNodes.contains { $0.identifier == "update.install" })
            }
        }

        // Mini HUD update states
        let hudPres = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: lowPowerOptions())
        let dlHUD = SwiftalOverlayState(presentation: hudPres, theme: theme,
                                        update: UpdateNotice(phase: .downloading(45), release: offer, signalAt: 1), language: .ko)
        let dlHUDScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: dlHUD), viewport: dlHUD.viewport).buildSceneSync()
        assertPureFlat2D(dlHUDScene, label: "\(appearance) hud dl")
        #expect(dlHUDScene.accessibilityNodes.contains { $0.identifier == "update.status" })

        let rdHUD = SwiftalOverlayState(presentation: hudPres, theme: theme,
                                        update: UpdateNotice(phase: .ready, release: offer, verifiedAt: 2, signalAt: 1), language: .ko)
        let rdHUDScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: rdHUD), viewport: rdHUD.viewport).buildSceneSync()
        assertPureFlat2D(rdHUDScene, label: "\(appearance) hud ready")
        #expect(rdHUDScene.accessibilityNodes.contains { $0.identifier == "update.install" })
    }

    @Test func reduceMotionAloneKeepsFullStaticLayoutWhileLowPowerUsesDedicatedViews() throws {
        let snapshot = try screen(.his)
        var reduceOnly = DisplayOptions()
        reduceOnly.reduceMotion = true
        let reducePres = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: reduceOnly)
        #expect(!reducePres.isLowPower)
        #expect(reducePres.estimatedSize().height == CGFloat(HistorySheet.stageHeight))
        let reduceState = SwiftalOverlayState(presentation: reducePres, theme: Theme(options: reduceOnly), language: .ko)
        let reduceScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: reduceState), viewport: reduceState.viewport).buildSceneSync()
        #expect(reduceScene.spatialLayers.contains { $0.id == "his.train.still" })

        let lowOpts = lowPowerOptions()
        let lowPres = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: lowOpts)
        #expect(lowPres.isLowPower)
        #expect(lowPres.estimatedSize() == CGSize(width: 248, height: 32))
        let lowState = SwiftalOverlayState(presentation: lowPres, theme: Theme(options: lowOpts), language: .ko)
        let lowScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: lowState), viewport: lowState.viewport).buildSceneSync()
        assertPureFlat2D(lowScene, label: "his low-power vs reduceMotion")
    }

    @Test(arguments: PanelAppearance.allCases)
    func panelHostLowPowerUsesOnDemandAndDisablesCRT(_ appearance: PanelAppearance) async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let panel = PanelHost(id: "lp-host", model: AppModel(directory: dir), theme: Theme(), confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try screen(appearance))
        panel.open(on: nil)
        panel.crt.snapOpen()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { panel.close() }
        let deadline = ContinuousClock.now + .seconds(10)
        while panel.appliedData == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let host = try #require(panel.swiftalHostView)
        panel.lowPower = true
        #expect(panel.loadTier == .stasis)
        #expect(host.animationSuspended)
        #expect(host.frameRatePolicy == .onDemand)
        await host.engine.waitUntilIdle()
        assertPureFlat2D(try #require(host.engine.latestScene), label: "\(appearance) host lowPower")

        panel.lowPower = false
        #expect(panel.loadTier == .active)
        #expect(!host.animationSuspended)
        #expect(host.frameRatePolicy == .capped(Int(Motion.loopFPS)))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_LOW_POWER_SHOTS"] != nil))
    func renderLowPowerVerificationShots() throws {
        let outDir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_LOW_POWER_SHOTS"]))
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let renderer = try MetalBackgroundRenderer()
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let tokyoURL = URL(fileURLWithPath: "/Volumes/InternalFast/build/cydeck/unit/clutter/tokyo.jpg")
        let tokyo = (try? Data(contentsOf: tokyoURL)).flatMap { NSBitmapImageRep(data: $0)?.cgImage }

        func save(_ scene: RenderScene, name: String, overPhoto: Bool) throws {
            let fg = try renderer.renderOffscreen(scene: scene, animationClock: 0)
            let finalImage: CGImage
            if overPhoto, let tokyo {
                let w = fg.width, h = fg.height
                let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                 space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let factor = max(CGFloat(w) / CGFloat(tokyo.width), CGFloat(h) / CGFloat(tokyo.height))
                let pw = CGFloat(tokyo.width) * factor, ph = CGFloat(tokyo.height) * factor
                ctx.draw(tokyo, in: CGRect(x: (CGFloat(w) - pw) * 0.5, y: (CGFloat(h) - ph) * 0.5, width: pw, height: ph))
                ctx.draw(fg, in: CGRect(x: 0, y: 0, width: w, height: h))
                finalImage = try #require(ctx.makeImage())
            } else {
                finalImage = fg
            }
            let data = try #require(NSBitmapImageRep(cgImage: finalImage).representation(using: .png, properties: [:]))
            try data.write(to: outDir.appendingPathComponent(name))
        }

        let theme = Theme(options: lowPowerOptions())
        let size = CGSize(width: S.panelWidth, height: S.panelHeight)
        let vp = Size2D(width: Float(size.width), height: Float(size.height))
        try L10n.withLocale("ko") {
            for appearance in PanelAppearance.allCases {
                let prefix = appearance == .his ? "his" : "cydeck"
                let overPhoto = appearance == .his
                let snapshot = try screen(appearance, richProcesses: true)
                let streams = SwiftalPanelChartStreams(snapshot)
                for (suffix, stratum, settings) in [("sys", PanelStratum.system, false),
                                                     ("proc", .processes, false),
                                                     ("agt", .agents, false),
                                                     ("cfg", .system, true)] {
                    let state = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size,
                                                  stratum: stratum, showSettingsSheet: settings, language: .ko)
                    let scene = SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: streams),
                                              viewport: vp, scale: 2, clearColor: .clear).buildSceneSync()
                    try save(scene, name: "\(prefix)-panel-\(suffix).png", overPhoto: overPhoto)
                }
                let pres = OverlayPresentation(screen: snapshot, agentActiveRecently: true, options: lowPowerOptions())
                let hud = SwiftalOverlayState(presentation: pres, theme: theme, language: .ko)
                let hudScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: hud),
                                             viewport: hud.viewport, scale: 2, clearColor: .clear).buildSceneSync()
                try save(hudScene, name: "\(prefix)-hud.png", overPhoto: overPhoto)
            }
        }
    }
}
