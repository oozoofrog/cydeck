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

    private func screen(_ appearance: PanelAppearance = .cydeck, richProcesses: Bool = false) throws -> ScreenSnapshot {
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

    @Test func lowPowerViewsUseZero3DZeroEffectsAndFewerPrimitives() async throws {
        let snapshot = try screen(richProcesses: true)
        let streams = SwiftalPanelChartStreams(snapshot)
        let lowOpts = lowPowerOptions()
        let activeOpts = DisplayOptions()

        // Main Panel comparison across 320 / 360 / 380 pt
        for width: CGFloat in [320, 360, 380] {
            let size = CGSize(width: width, height: S.panelHeight)
            let vp = Size2D(width: Float(size.width), height: Float(size.height))
            let lowState = SwiftalPanelState(data: PanelData(snapshot), theme: Theme(options: lowOpts), size: size, language: .ko)
            let activeState = SwiftalPanelState(data: PanelData(snapshot), theme: Theme(options: activeOpts), size: size, language: .ko)
            let lowScene = await SwiftalEngine(root: SwiftalMainPanelView(state: lowState, streams: streams), viewport: vp).buildScene()
            let activeScene = await SwiftalEngine(root: SwiftalMainPanelView(state: activeState, streams: streams), viewport: vp).buildScene()
            assertPureFlat2D(lowScene, label: "panel \(Int(width))pt")
            #expect(lowScene.primitives.count < activeScene.primitives.count,
                    "panel \(Int(width))pt: low=\(lowScene.primitives.count) active=\(activeScene.primitives.count)")
            if width == 360 {
                print("LOWPOWER_STATS panel: active=\(activeScene.primitives.count)prims/\(activeScene.meshes3D.count)meshes/\(activeScene.spatialLayers.count)layers -> low=\(lowScene.primitives.count)prims/0meshes/0layers")
            }
        }

        // Compact HUD comparison (single-row 248×32 mini bar)
        let lowPres = OverlayPresentation(screen: snapshot, agentActiveRecently: true, options: lowOpts)
        #expect(lowPres.isLowPower)
        #expect(lowPres.estimatedSize() == CGSize(width: 248, height: 32))
        let lowHUD = SwiftalOverlayState(presentation: lowPres, theme: Theme(options: lowOpts), language: .ko)
        let lowHUDScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: lowHUD), viewport: lowHUD.viewport).buildScene()
        assertPureFlat2D(lowHUDScene, label: "hud")

        let activePres = OverlayPresentation(screen: snapshot, agentActiveRecently: true, options: activeOpts)
        let activeHUD = SwiftalOverlayState(presentation: activePres, theme: Theme(options: activeOpts), language: .ko)
        let activeHUDScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: activeHUD), viewport: activeHUD.viewport).buildScene()
        #expect(lowHUD.viewport.height < activeHUD.viewport.height)
        #expect(lowHUDScene.primitives.count < activeHUDScene.primitives.count,
                "hud: low=\(lowHUDScene.primitives.count) active=\(activeHUDScene.primitives.count)")
        print("LOWPOWER_STATS hud: active=\(activeHUDScene.primitives.count)prims/\(activeHUD.viewport.width)x\(activeHUD.viewport.height) -> low=\(lowHUDScene.primitives.count)prims/\(lowHUD.viewport.width)x\(lowHUD.viewport.height)")
    }

    @Test func lowPowerMainPanelSupportsAllThreeTabsAndUpdates() async throws {
        let snapshot = try screen(richProcesses: true)
        let streams = SwiftalPanelChartStreams(snapshot)
        let theme = Theme(options: lowPowerOptions())

        for width: CGFloat in [320, 380] {
            let size = CGSize(width: width, height: S.panelHeight)
            let vp = Size2D(width: Float(size.width), height: Float(size.height))
            for lang in [L10n.Language.ko, .en] {
                for stratum in PanelStratum.allCases {
                    let state = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, stratum: stratum, language: lang)
                    let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: streams), viewport: vp).buildScene()
                    assertPureFlat2D(scene, label: "\(stratum) \(lang) \(Int(width))pt")
                    for tab in PanelStratum.allCases {
                        #expect(scene.accessibilityNodes.contains { $0.identifier == tab.focusID })
                    }
                    #expect(scene.accessibilityNodes.contains { $0.identifier == PanelFocus.menuBarToggle.id })
                    #expect(scene.accessibilityNodes.contains { $0.identifier == PanelFocus.quit.id })
                }

                // Updates: downloading -> inline status, ready -> static clickable install button
                let downloading = UpdateNotice(phase: .downloading(45), release: offer, signalAt: 1)
                let dlState = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, softwareUpdate: downloading, language: lang)
                let dlScene = await SwiftalEngine(root: SwiftalMainPanelView(state: dlState, streams: streams), viewport: vp).buildScene()
                assertPureFlat2D(dlScene, label: "dl \(lang) \(Int(width))pt")
                #expect(dlScene.accessibilityNodes.contains { $0.identifier == "update.status" && $0.frame.height == UpdateStatus.height })

                let ready = UpdateNotice(phase: .ready, release: offer, verifiedAt: 2, signalAt: 1)
                let rdState = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, softwareUpdate: ready, language: lang)
                let rdScene = await SwiftalEngine(root: SwiftalMainPanelView(state: rdState, streams: streams), viewport: vp).buildScene()
                assertPureFlat2D(rdScene, label: "ready \(lang) \(Int(width))pt")
                #expect(rdScene.accessibilityNodes.contains { $0.identifier == "update.install" })
            }
        }

        // Mini HUD update states
        let hudPres = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: lowPowerOptions())
        let dlHUD = SwiftalOverlayState(presentation: hudPres, theme: theme,
                                        update: UpdateNotice(phase: .downloading(45), release: offer, signalAt: 1), language: .ko)
        let dlHUDScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: dlHUD), viewport: dlHUD.viewport).buildScene()
        assertPureFlat2D(dlHUDScene, label: "hud dl")
        #expect(dlHUDScene.accessibilityNodes.contains { $0.identifier == "update.status" })

        let rdHUD = SwiftalOverlayState(presentation: hudPres, theme: theme,
                                        update: UpdateNotice(phase: .ready, release: offer, verifiedAt: 2, signalAt: 1), language: .ko)
        let rdHUDScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: rdHUD), viewport: rdHUD.viewport).buildScene()
        assertPureFlat2D(rdHUDScene, label: "hud ready")
        #expect(rdHUDScene.accessibilityNodes.contains { $0.identifier == "update.install" })
    }

    @Test func reduceMotionAloneKeepsFullStaticLayoutWhileLowPowerUsesDedicatedViews() async throws {
        let snapshot = try screen()
        var reduceOnly = DisplayOptions()
        reduceOnly.reduceMotion = true
        let reducePres = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: reduceOnly)
        #expect(!reducePres.isLowPower)
        #expect(reducePres.estimatedSize().height > 32)
        let reduceState = SwiftalOverlayState(presentation: reducePres, theme: Theme(options: reduceOnly), language: .ko)
        let reduceScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: reduceState), viewport: reduceState.viewport).buildScene()

        let lowOpts = lowPowerOptions()
        let lowPres = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: lowOpts)
        #expect(lowPres.isLowPower)
        #expect(lowPres.estimatedSize() == CGSize(width: 248, height: 32))
        let lowState = SwiftalOverlayState(presentation: lowPres, theme: Theme(options: lowOpts), language: .ko)
        let lowScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: lowState), viewport: lowState.viewport).buildScene()
        assertPureFlat2D(lowScene, label: "low-power vs reduceMotion")
        #expect(reduceScene.primitives.count > lowScene.primitives.count)
    }

    @Test(arguments: PanelAppearance.allCases)
    func panelHostLowPowerUsesOnDemandAndDisablesCRT(_ appearance: PanelAppearance) async throws {
        _ = NSApplication.shared
        let fixture = try ThemeHostFixture(appearance)
        defer { fixture.tearDown() }
        let panel = PanelHost(id: "lp-host", model: fixture.model, theme: Theme(), environment: [:], confirm: { _, _ in })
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
        let scene = try #require(host.engine.latestScene)
        if appearance == .dem {
            // DEM keeps its board, at rest.
            let ids = scene.accessibilityNodes.compactMap(\.identifier)
            #expect(ids == DeusExBoardTests.identifiers, "\(ids)")
            #expect(!scene.primitives.contains { $0.motion.isAnimated })
        } else { assertPureFlat2D(scene, label: "host lowPower") }

        panel.lowPower = false
        #expect(panel.loadTier == .active)
        #expect(!host.animationSuspended)
        #expect(host.frameRatePolicy == .capped(30))
    }

    @Test func lowPowerPaletteHonorsIncreaseContrastAndReduceTransparency() async throws {
        // Default options keep canonical tokens unchanged.
        let defaultCydeck = LowPowerPalette()
        #expect(!defaultCydeck.highContrast && !defaultCydeck.opaqueBackdrop)
        #expect(defaultCydeck.frameFill == Ink.ground.rgba)
        #expect(defaultCydeck.border == Ink.muted.rgba)
        #expect(defaultCydeck.activeBorder == Ink.cyan.rgba)
        #expect(defaultCydeck.muted == Ink.muted.rgba)
        #expect(defaultCydeck.buttonFill == Ink.surface.rgba)
        #expect(defaultCydeck.borderWidth == 1.0)
        #expect(defaultCydeck.activeBorderWidth == 1.4)
        #expect(defaultCydeck.badgeBorderWidth == 0.8)
        #expect(defaultCydeck.focusRing == Ink.focus.rgba)
        #expect(defaultCydeck.focusKnockout == Ink.ground.rgba)

        // Reduce Transparency without Increase Contrast: opaque backdrop, standard border widths.
        var rtOpts = lowPowerOptions()
        rtOpts.reduceTransparency = true
        let rtCydeck = LowPowerPalette(options: rtOpts)
        #expect(!rtCydeck.highContrast && rtCydeck.opaqueBackdrop)
        #expect(rtCydeck.frameFill == Ink.ground.rgba)
        #expect(rtCydeck.borderWidth == 1.0)

        // Increase Contrast: elevated contrast tokens & >= 2pt plate strokes.
        var hcOpts = lowPowerOptions()
        hcOpts.increaseContrast = true
        let hcCydeck = LowPowerPalette(options: hcOpts)
        #expect(hcCydeck.highContrast && hcCydeck.opaqueBackdrop)
        #expect(hcCydeck.muted == Ink.text.rgba)
        #expect(hcCydeck.border == Ink.focus.rgba)
        #expect(hcCydeck.activeBorder == Ink.focus.rgba)
        #expect(hcCydeck.buttonFill == Ink.ground.rgba)
        #expect(hcCydeck.borderWidth == 2.0)
        #expect(hcCydeck.activeBorderWidth == 2.2)
        #expect(hcCydeck.badgeBorderWidth == 1.6)

        // Scene verification: thick HC strokes.
        let size = CGSize(width: 360, height: S.panelHeight)
        let vp = Size2D(width: Float(size.width), height: Float(size.height))
        let snap = try screen(richProcesses: true)
        let streams = SwiftalPanelChartStreams(snap)
        let rtState = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: rtOpts), size: size, language: .ko)
        let hcState = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: hcOpts), size: size, language: .ko)

        let rtScene = await SwiftalEngine(root: SwiftalMainPanelView(state: rtState, streams: streams), viewport: vp).buildScene()
        let hcScene = await SwiftalEngine(root: SwiftalMainPanelView(state: hcState, streams: streams), viewport: vp).buildScene()
        assertPureFlat2D(rtScene, label: "rt panel")
        assertPureFlat2D(hcScene, label: "hc panel")

        let hcBorders = hcScene.primitives.filter { $0.kind == .chamferRect && $0.borderWidth > 0 }
        #expect(!hcBorders.isEmpty)
        // Every structural HC chamfer border uses badgeBorderWidth (1.6), borderWidth (2.0), or activeBorderWidth (2.2)
        // except the intentional 1.2pt inner knockout border on selected .cydeck buttons.
        #expect(hcBorders.allSatisfy { $0.borderWidth >= 1.6 || abs($0.borderWidth - 1.2) < 0.01 })
        #expect(hcBorders.contains { $0.borderWidth == 2.0 })
        #expect(hcBorders.contains { $0.borderWidth == 2.2 })

        // Low-Power HUD under HC uses 2.0pt chrome and 1.6pt badge borders.
        let hudPres = OverlayPresentation(screen: snap, agentActiveRecently: false, options: hcOpts)
        let hudState = SwiftalOverlayState(presentation: hudPres, theme: Theme(options: hcOpts), language: .ko)
        let hudScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: hudState), viewport: hudState.viewport).buildScene()
        assertPureFlat2D(hudScene, label: "hc hud")
        #expect(hudScene.primitives.contains { $0.kind == .chamferRect && $0.borderWidth == 2.0 })
        #expect(hudScene.primitives.contains { $0.kind == .chamferRect && $0.borderWidth == 1.6 })
    }

    @Test func lowPowerFocusSignifiersRenderNonColorCueAndTwoPointStroke() async throws {
        let snap = try screen(richProcesses: true)
        let data = PanelData(snap)
        let firstPID = try #require(data.processRows.first?.pid)
        let streams = SwiftalPanelChartStreams(snap)
        let size = CGSize(width: 360, height: S.panelHeight)
        let vp = Size2D(width: Float(size.width), height: Float(size.height))
        let retryNotice = UpdateNotice(phase: .failed(.install), release: offer, signalAt: 1)
        #expect(retryNotice.retryAction != nil)

        var hcOpts = lowPowerOptions()
        hcOpts.increaseContrast = true
        let optionSets: [(String, DisplayOptions, Float)] = [
            ("default", lowPowerOptions(), 2.0),
            ("hc", hcOpts, 2.5),
        ]

        let cases: [(name: String, stratum: PanelStratum, update: UpdateNotice?, focusID: String)] = [
            ("iconButton", .system, nil, PanelFocus.menuBarToggle.id),
            ("tabSegment", .system, nil, PanelStratum.system.focusID),
            ("metricCard", .system, nil, PanelFocus.metric(.cpu).id),
            ("processLine", .system, nil, "lowPower.process.\(firstPID)"),
            ("starButton", .system, nil, PanelFocus.starGitHub.id),
            ("quitButton", .system, nil, PanelFocus.quit.id),
            ("agentCard", .agents, nil, PanelFocus.row(.claudeCode).id),
            ("updateRetry", .system, retryNotice, "update.retry"),
            ("selectedButton", .system, UpdateNotice(phase: .ready, release: offer, signalAt: 1), "update.install"),
        ]
        #expect(!cases.isEmpty)

        for (optLabel, opts, expectedRingWidth) in optionSets {
            let palette = LowPowerPalette(options: opts)
            let theme = Theme(options: opts)
            for item in cases {
                let unfocused = SwiftalPanelState(
                    data: data, theme: theme, size: size, stratum: item.stratum,
                    focusedID: nil, softwareUpdate: item.update, language: .en
                )
                let focused = SwiftalPanelState(
                    data: data, theme: theme, size: size, stratum: item.stratum,
                    focusedID: item.focusID, softwareUpdate: item.update, language: .en
                )
                let baseScene = await SwiftalEngine(root: SwiftalMainPanelView(state: unfocused, streams: streams), viewport: vp).buildScene()
                let focusScene = await SwiftalEngine(root: SwiftalMainPanelView(state: focused, streams: streams), viewport: vp).buildScene()
                assertPureFlat2D(focusScene, label: "\(optLabel) \(item.name)")

                // Agent card must be focusable in the scene's focus order.
                if item.name == "agentCard" {
                    #expect(focusScene.accessibilityNodes.contains { $0.focusID == item.focusID })
                }

                // Selected .cydeck button keeps a 1.2pt Ink.ground inset border even when unfocused.
                if item.name == "selectedButton" {
                    let node = try #require(baseScene.accessibilityNodes.first { $0.identifier == item.focusID })
                    let hasInset = baseScene.primitives.contains { p in
                        p.kind == .chamferRect && p.borderColor == Ink.ground.rgba && abs(p.borderWidth - 1.2) < 0.01
                            && p.frame.minX >= node.frame.minX && p.frame.maxX <= node.frame.maxX
                            && p.frame.minY >= node.frame.minY && p.frame.maxY <= node.frame.maxY
                    }
                    #expect(hasInset, "selected .cydeck button must draw 1.2pt Ink.ground inset border")
                }

                // Non-color cue: 4 corner L-brackets = 8 lineSegment primitives with glow == 0.
                let baseLines = baseScene.primitives.filter { $0.kind == .lineSegment }.count
                let focusLines = focusScene.primitives.filter { $0.kind == .lineSegment }
                #expect(focusLines.count - baseLines == 8, "\(optLabel) \(item.name): expected 8 bracket lines")
                let expectedBracketColor = palette.focusRing
                #expect(focusLines.suffix(8).allSatisfy { $0.fill == expectedBracketColor && $0.glowRadius == 0 })

                // Outer focus ring (>= 2.0pt) + inner knockout inset border (1.2pt).
                let hasRing = focusScene.primitives.contains { p in
                    p.kind == .chamferRect && p.borderColor == palette.focusRing && p.borderWidth == expectedRingWidth && p.glowRadius == 0
                }
                let hasKnockout = focusScene.primitives.contains { p in
                    p.kind == .chamferRect && p.borderColor == palette.focusKnockout && abs(p.borderWidth - 1.2) < 0.01 && p.glowRadius == 0
                }
                #expect(hasRing, "\(optLabel) \(item.name): missing \(expectedRingWidth)pt focusRing")
                #expect(hasKnockout, "\(optLabel) \(item.name): missing 1.2pt focusKnockout")
            }
        }
    }

    @Test func lowPowerHeaderAndFooterFit320And380InENAndKO() async throws {
        let snap = try screen(richProcesses: true)
        let streams = SwiftalPanelChartStreams(snap)
        let theme = Theme(options: lowPowerOptions())

        for width: CGFloat in [320, 380] {
            let size = CGSize(width: width, height: S.panelHeight)
            let vp = Size2D(width: Float(size.width), height: Float(size.height))
            for lang in [L10n.Language.ko, .en] {
                let data = PanelData(snap)

                // System view with back button + standalone header + footer star states.
                let expectedBackLabel = L10n.withLocale(lang.rawValue) { L10n.text("rail.back") }
                for starState in [GitHubStarState.idle, .starring, .starred] {
                    let state = SwiftalPanelState(
                        data: data, theme: theme, size: size, stratum: .system,
                        canGoBack: true, standalone: true, gitHubStarState: starState, language: lang
                    )
                    let actions = SwiftalPanelActions(onClose: {})
                    let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, actions: actions, streams: streams), viewport: vp).buildScene()
                    assertPureFlat2D(scene, label: "sys \(lang) \(Int(width))pt \(starState)")

                    let backNode = try #require(scene.accessibilityNodes.first { $0.identifier == "panel.back" })
                    #expect(backNode.label == expectedBackLabel)
                    #expect(backNode.label != "action.back")
                    #expect(abs(backNode.frame.width - 28) < 0.5)

                    // Header flush right with innerWidth (width - 10).
                    let closeNode = try #require(scene.accessibilityNodes.first { $0.identifier == "panel.close" })
                    #expect(abs(closeNode.frame.maxX - (Float(width) - 10)) <= 1.0)

                    // Non-overlapping footer: status | GitHubStar | quit.
                    let statusNode = try #require(scene.accessibilityNodes.first { $0.identifier == "panel.status" })
                    let starNode = try #require(scene.accessibilityNodes.first { $0.identifier == PanelFocus.starGitHub.id })
                    let quitNode = try #require(scene.accessibilityNodes.first { $0.identifier == PanelFocus.quit.id })
                    #expect(statusNode.frame.width >= 60)
                    #expect(abs(starNode.frame.width - 74) < 0.5)
                    #expect(abs(quitNode.frame.width - 62) < 0.5)
                    #expect(statusNode.frame.maxX < starNode.frame.minX)
                    #expect(starNode.frame.maxX < quitNode.frame.minX)
                    #expect(quitNode.frame.maxX <= Float(width) + 0.5)

                    // Every textRun lies within [0, width] without horizontal overflow or clipping.
                    #expect(!scene.textRuns.isEmpty)
                    for run in scene.textRuns {
                        #expect(run.frame.minX >= -0.5 && run.frame.maxX <= Float(width) + 0.5,
                                "sys \(lang) \(Int(width))pt: run '\(run.text)' out of bounds \(run.frame)")
                        let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                        #expect(measured <= run.frame.width + 1.0,
                                "sys \(lang) \(Int(width))pt: run '\(run.text)' clipped (\(measured) > \(run.frame.width))")
                    }
                }

            }
        }
    }

    @Test func lowPowerNumericStreamsInvalidateLayoutAndSyncColors() async throws {
        let streams = CydeckNumericStreams()
        let baseOpts = lowPowerOptions()
        var hcOpts = baseOpts
        hcOpts.increaseContrast = true
        var rtOpts = baseOpts
        rtOpts.reduceTransparency = true
        var pacedOpts = baseOpts
        pacedOpts.pace = 2

        // 1. Color sync for HUD and Panel numeric streams & increaseContrast.
        let snap = try screen(richProcesses: true)
        let basePres = OverlayPresentation(screen: snap, agentActiveRecently: false, options: baseOpts)
        let hcPres = OverlayPresentation(screen: snap, agentActiveRecently: false, options: hcOpts)
        streams.update(hud: basePres, options: baseOpts)
        #expect(streams.lowPowerLoad.colorOverride == LowPowerPalette(options: baseOpts).text)
        streams.update(hud: hcPres, options: hcOpts)
        #expect(streams.lowPowerLoad.colorOverride == LowPowerPalette(options: hcOpts).text)

        let size = CGSize(width: 360, height: S.panelHeight)
        let basePanel = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: baseOpts), size: size, language: .en)
        let hcPanel = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: hcOpts), size: size, language: .en)
        streams.update(panel: basePanel)
        #expect(streams.panelTelemetry.colorOverride == LowPowerPalette(options: baseOpts).muted)
        streams.update(panel: hcPanel)
        #expect(streams.panelTelemetry.colorOverride == LowPowerPalette(options: hcOpts).muted)
        #expect(LowPowerPalette(options: baseOpts).muted != LowPowerPalette(options: hcOpts).muted)

        // 2. Panel layout skip guards: pace is ignored; HC, RT, focusedID, and gitHubStarState MUST invalidate.
        let p0 = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: baseOpts), size: size, language: .en)
        let pPaced = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: pacedOpts), size: size, language: .en)
        let pHC = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: hcOpts), size: size, language: .en)
        let pRT = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: rtOpts), size: size, language: .en)
        var pFocused = p0
        pFocused.focusedID = PanelFocus.quit.id
        var pStarred = p0
        pStarred.gitHubStarState = .starred

        #expect(CydeckNumericStreams.canSkipLowPowerPanelLayout(from: p0, to: p0, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipLowPowerPanelLayout(from: p0, to: p0, voiceOverEnabled: true))
        #expect(CydeckNumericStreams.canSkipLowPowerPanelLayout(from: p0, to: pPaced, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipLowPowerPanelLayout(from: p0, to: pHC, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipLowPowerPanelLayout(from: p0, to: pRT, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipLowPowerPanelLayout(from: p0, to: pFocused, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipLowPowerPanelLayout(from: p0, to: pStarred, voiceOverEnabled: false))

        // 3. Compact Low-Power HUD layout skip guards: hold GPU at warning so worstFault & tier stay constant
        // while isolating individual CPU / MEM fault transitions and stream overflow.
        var normalSnap = try screen()
        if var sample = normalSnap.sample {
            sample.cpu.usagePercent = 25
            sample.gpu?.usagePercent = 96
            sample.memory.usedBytes = 10 * 1_073_741_824
            sample.memory.pressure = "normal"
            normalSnap.sample = sample
        }
        var cpuWarnSnap = normalSnap
        if var sample = cpuWarnSnap.sample {
            sample.cpu.usagePercent = 96
            cpuWarnSnap.sample = sample
        }
        var memWarnSnap = normalSnap
        if var sample = memWarnSnap.sample {
            sample.memory.pressure = "warning"
            memWarnSnap.sample = sample
        }
        var overflowSnap = normalSnap
        if var sample = overflowSnap.sample {
            sample.cpu.usagePercent = 123_456
            overflowSnap.sample = sample
        }

        func hudLayer(_ s: ScreenSnapshot, options: DisplayOptions) -> SwiftalDeckLayer {
            let pres = OverlayPresentation(screen: s, agentActiveRecently: false, options: options)
            let state = SwiftalOverlayState(presentation: pres, theme: Theme(options: options),
                                            availableWidth: pres.estimatedSize().width, language: .en)
            return SwiftalDeckLayer(expansion: 0, hud: state, corner: .bottomRight)
        }

        let h0 = hudLayer(normalSnap, options: baseOpts)
        let hRT = hudLayer(normalSnap, options: rtOpts)
        let hCPUWarn = hudLayer(cpuWarnSnap, options: baseOpts)
        let hMemWarn = hudLayer(memWarnSnap, options: baseOpts)
        let hOverflow = hudLayer(overflowSnap, options: baseOpts)

        // Non-vacuous isolation preconditions: keep worstFault and strain.tier constant across fault-only checks.
        let p0HUD = try #require(h0.hud?.presentation)
        let pCPUHUD = try #require(hCPUWarn.hud?.presentation)
        let pMemHUD = try #require(hMemWarn.hud?.presentation)
        let pOverHUD = try #require(hOverflow.hud?.presentation)
        #expect(p0HUD.worstFault == pCPUHUD.worstFault && p0HUD.strain.tier == pCPUHUD.strain.tier)
        #expect(p0HUD.strain.faults[.cpu] != pCPUHUD.strain.faults[.cpu])
        #expect(p0HUD.worstFault == pMemHUD.worstFault && p0HUD.strain.tier == pMemHUD.strain.tier)
        #expect(p0HUD.strain.faults[.memory] != pMemHUD.strain.faults[.memory])
        #expect(p0HUD.worstFault == pOverHUD.worstFault)

        #expect(CydeckNumericStreams.canSkipCompactHUDLayout(from: h0, to: h0, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipCompactHUDLayout(from: h0, to: h0, voiceOverEnabled: true))
        #expect(!CydeckNumericStreams.canSkipCompactHUDLayout(from: h0, to: hRT, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipCompactHUDLayout(from: h0, to: hCPUWarn, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipCompactHUDLayout(from: h0, to: hMemWarn, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipCompactHUDLayout(from: h0, to: hOverflow, voiceOverEnabled: false))
        #expect(!CydeckNumericStreams.canSkipCompactHUDLayout(from: hOverflow, to: h0, voiceOverEnabled: false))

        // 4. Low-Power HUD falls back from numericText to fitted text when a reading exceeds maxSlots.
        let overflowState = try #require(hOverflow.hud)
        let overflowScene = await SwiftalEngine(
            root: SwiftalLowPowerHUDView(state: overflowState, numericStreams: streams),
            viewport: overflowState.viewport
        ).buildScene()
        assertPureFlat2D(overflowScene, label: "lowPower hud overflow fallback")
        // Load + MEM remain streamed (2 slots), while overflowing CPU falls back to a TextRun.
        #expect(overflowScene.numericTextSlots.count == 2)
        let cpuReading = overflowState.presentation.cutaway.components[.cpu].map { $0.compactReading ?? $0.reading } ?? ""
        #expect(!CydeckNumericStreams.supportsStream(cpuReading, maxSlots: streams.lowPowerCPU.maxSlots))
        #expect(overflowScene.textRuns.contains { $0.text == cpuReading })
    }

    @Test func panelHostPropagatesLiveKeyboardFocusIntoLowPowerScene() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let panel = PanelHost(id: "lp-focus", model: AppModel(directory: dir), theme: Theme(), confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try screen())
        panel.open(on: nil)
        panel.crt.snapOpen()
        panel.lowPower = true
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { panel.close() }
        let deadline = ContinuousClock.now + .seconds(10)
        while panel.appliedData == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let host = try #require(panel.swiftalHostView)
        await host.engine.waitUntilIdle()
        let unfocusedCount = try #require(host.engine.latestScene).primitives.count

        panel.setFocus(PanelFocus.quit.id)
        await host.engine.waitUntilIdle()
        let focusedScene = try #require(host.engine.latestScene)
        assertPureFlat2D(focusedScene, label: "host live focus")
        #expect(host.focusedID == PanelFocus.quit.id)
        #expect(focusedScene.primitives.count >= unfocusedCount + 9)
    }

    @Test func lowPowerPanelCapturesLocalizedCallsAndEmptyProcessStateAcrossLocales() async throws {
        try await L10n.withLocale("en") {
            let now = Date(timeIntervalSince1970: 650_000_000)
            var snapshot = try screen(richProcesses: false)
            snapshot.topProcesses = []
            snapshot.tree = nil
            snapshot.recentCalls = [
                .init(date: now, agent: "claude-code", tool: "get_process_tree"),
                .init(date: now.addingTimeInterval(-1), agent: "codex", tool: "get_simulator_usage"),
                .init(date: now.addingTimeInterval(-2), agent: "codex", tool: "get_developer_storage"),
                .init(date: now.addingTimeInterval(-3), agent: "claude-code", tool: "get_orphan_processes"),
                .init(date: now.addingTimeInterval(-4), agent: "antigravity", tool: "get_agent_sessions"),
            ]
            let expectedKorean = ["프로세스 계보", "시뮬레이터 사용량", "개발자 저장 공간", "남은 프로세스 조회", "에이전트 세션"]
            let forbiddenEnglish = ["Process tree", "Simulator usage", "Developer storage", "Orphaned processes", "Agent sessions"]
            let streams = SwiftalPanelChartStreams(snapshot)
            let theme = Theme(options: lowPowerOptions())

            for width: CGFloat in [320, 380] {
                let size = CGSize(width: width, height: S.panelHeight)
                let vp = Size2D(width: Float(width), height: Float(S.panelHeight))

                let agentsState = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, stratum: .agents, language: .ko)
                let agentsTexts = await SwiftalEngine(root: SwiftalMainPanelView(state: agentsState, streams: streams), viewport: vp)
                    .buildScene().textRuns.map(\.text)
                for label in expectedKorean {
                    #expect(agentsTexts.contains { $0.contains(label) }, "missing \(label) at \(Int(width))pt: \(agentsTexts)")
                }
                for label in forbiddenEnglish {
                    #expect(!agentsTexts.contains { $0.contains(label) }, "leaked English \(label) at \(Int(width))pt: \(agentsTexts)")
                }

                for stratum in [PanelStratum.system, .processes] {
                    let state = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size, stratum: stratum, language: .ko)
                    let texts = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: streams), viewport: vp)
                        .buildScene().textRuns.map(\.text)
                    #expect(texts.contains("프로세스 계보를 읽는 중…"), "\(stratum) \(Int(width))pt: \(texts)")
                    #expect(!texts.contains("Reading process tree…"), "\(stratum) \(Int(width))pt: \(texts)")
                }

                let ready = UpdateNotice(phase: .ready, release: offer, verifiedAt: 2, signalAt: 1)
                let readyState = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size,
                                                   softwareUpdate: ready, language: .ko)
                let readyTexts = await SwiftalEngine(root: SwiftalMainPanelView(state: readyState, streams: streams), viewport: vp)
                    .buildScene().textRuns.map(\.text)
                #expect(readyTexts.contains { $0.contains("설치 준비 완료") }, "missing Korean ready title at \(Int(width))pt: \(readyTexts)")
                #expect(!readyTexts.contains { $0.contains("Ready to install") }, "leaked English ready title at \(Int(width))pt: \(readyTexts)")
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_LOW_POWER_SHOTS"] != nil))
    func renderLowPowerVerificationShots() async throws {
        let outDir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_LOW_POWER_SHOTS"]))
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let renderer = try MetalBackgroundRenderer()

        func save(_ scene: RenderScene, name: String) async throws {
            let image = try await renderer.renderOffscreen(scene: scene, animationClock: 0)
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: outDir.appendingPathComponent(name))
        }

        let theme = Theme(options: lowPowerOptions())
        let size = CGSize(width: S.panelWidth, height: S.panelHeight)
        let vp = Size2D(width: Float(size.width), height: Float(size.height))
        try await L10n.withLocale("ko") {
            let snapshot = try screen(richProcesses: true)
            let streams = SwiftalPanelChartStreams(snapshot)
            for (suffix, stratum) in [("sys", PanelStratum.system),
                                                 ("proc", .processes),
                                                 ("agt", .agents)] {
                let state = SwiftalPanelState(data: PanelData(snapshot), theme: theme, size: size,
                                              stratum: stratum, language: .ko)
                let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: streams),
                                          viewport: vp, scale: 2, clearColor: .clear).buildScene()
                try await save(scene, name: "cydeck-panel-\(suffix).png")
            }
            let pres = OverlayPresentation(screen: snapshot, agentActiveRecently: true, options: lowPowerOptions())
            let hud = SwiftalOverlayState(presentation: pres, theme: theme, language: .ko)
            let hudScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: hud),
                                         viewport: hud.viewport, scale: 2, clearColor: .clear).buildScene()
            try await save(hudScene, name: "cydeck-hud.png")
        }
    }
}
