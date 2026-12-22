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

    @Test func lowPowerPaletteHonorsIncreaseContrastAndReduceTransparency() throws {
        // Default options keep canonical tokens unchanged for both themes.
        let defaultCydeck = LowPowerPalette(.cydeck)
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

        let defaultHis = LowPowerPalette(.his)
        #expect(!defaultHis.highContrast && !defaultHis.opaqueBackdrop)
        #expect(defaultHis.frameFill == nil)
        #expect(defaultHis.border == HistoryFoundry.brass)
        #expect(defaultHis.muted == HistoryFoundry.parchment)
        #expect(defaultHis.buttonFill == HistoryFoundry.castIron)
        #expect(defaultHis.borderWidth == 1.0)
        #expect(defaultHis.activeBorderWidth == 1.4)
        #expect(defaultHis.badgeBorderWidth == 0.8)
        #expect(defaultHis.focusRing == HistoryFoundry.ivory)
        #expect(defaultHis.focusKnockout == HistoryFoundry.rivetShadow)

        // Reduce Transparency without Increase Contrast: opaque backdrop on Deus Ex, standard border widths.
        var rtOpts = lowPowerOptions()
        rtOpts.reduceTransparency = true
        let rtHis = LowPowerPalette(.his, options: rtOpts)
        #expect(!rtHis.highContrast && rtHis.opaqueBackdrop)
        #expect(rtHis.frameFill == HistoryFoundry.rivetShadow)
        #expect(rtHis.border == HistoryFoundry.brass)
        #expect(rtHis.borderWidth == 1.0)
        let rtCydeck = LowPowerPalette(.cydeck, options: rtOpts)
        #expect(!rtCydeck.highContrast && rtCydeck.opaqueBackdrop)
        #expect(rtCydeck.frameFill == Ink.ground.rgba)
        #expect(rtCydeck.borderWidth == 1.0)

        // Increase Contrast: elevated contrast tokens & >= 2pt plate strokes for both themes.
        var hcOpts = lowPowerOptions()
        hcOpts.increaseContrast = true
        let hcCydeck = LowPowerPalette(.cydeck, options: hcOpts)
        #expect(hcCydeck.highContrast && hcCydeck.opaqueBackdrop)
        #expect(hcCydeck.muted == Ink.text.rgba)
        #expect(hcCydeck.border == Ink.focus.rgba)
        #expect(hcCydeck.activeBorder == Ink.focus.rgba)
        #expect(hcCydeck.buttonFill == Ink.ground.rgba)
        #expect(hcCydeck.borderWidth == 2.0)
        #expect(hcCydeck.activeBorderWidth == 2.2)
        #expect(hcCydeck.badgeBorderWidth == 1.6)

        let hcHis = LowPowerPalette(.his, options: hcOpts)
        #expect(hcHis.highContrast && hcHis.opaqueBackdrop)
        #expect(hcHis.frameFill == HistoryFoundry.rivetShadow)
        #expect(hcHis.muted == HistoryFoundry.ivory)
        #expect(hcHis.border == HistoryFoundry.brassBright)
        #expect(hcHis.buttonFill == HistoryFoundry.sootCharcoal)
        #expect(hcHis.borderWidth == 2.0)
        #expect(hcHis.activeBorderWidth == 2.2)
        #expect(hcHis.badgeBorderWidth == 1.6)

        // Scene verification: opaque frame on .his under RT/HC, thick HC strokes, opaque .his sectionHeader.
        let size = CGSize(width: 360, height: S.panelHeight)
        let vp = Size2D(width: Float(size.width), height: Float(size.height))
        let fullFrame = Rect2D(x: 0, y: 0, width: vp.width, height: vp.height)
        for appearance in PanelAppearance.allCases {
            let snap = try screen(appearance, richProcesses: true)
            let streams = SwiftalPanelChartStreams(snap)
            let baseState = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: lowPowerOptions()), size: size, language: .ko)
            let rtState = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: rtOpts), size: size, language: .ko)
            let hcState = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: hcOpts), size: size, language: .ko)

            let baseScene = SwiftalEngine(root: SwiftalMainPanelView(state: baseState, streams: streams), viewport: vp).buildSceneSync()
            let rtScene = SwiftalEngine(root: SwiftalMainPanelView(state: rtState, streams: streams), viewport: vp).buildSceneSync()
            let hcScene = SwiftalEngine(root: SwiftalMainPanelView(state: hcState, streams: streams), viewport: vp).buildSceneSync()
            assertPureFlat2D(rtScene, label: "\(appearance) rt panel")
            assertPureFlat2D(hcScene, label: "\(appearance) hc panel")

            if appearance == .his {
                #expect(!baseScene.primitives.contains { $0.frame == fullFrame && $0.fill == HistoryFoundry.rivetShadow })
                #expect(rtScene.primitives.contains { $0.frame == fullFrame && $0.fill == HistoryFoundry.rivetShadow })
                #expect(hcScene.primitives.contains { $0.frame == fullFrame && $0.fill == HistoryFoundry.rivetShadow })
                // Opaque sectionHeader border on .his (no 0.75 opacity regression).
                let borderedChamfers = baseScene.primitives.filter { $0.kind == .chamferRect && $0.borderWidth > 0 }
                #expect(!borderedChamfers.isEmpty)
                #expect(borderedChamfers.allSatisfy { $0.borderColor.a == 1.0 })
            }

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
            let hudScene = SwiftalEngine(root: SwiftalOverlayHUDView(state: hudState), viewport: hudState.viewport).buildSceneSync()
            assertPureFlat2D(hudScene, label: "\(appearance) hc hud")
            #expect(hudScene.primitives.contains { $0.kind == .chamferRect && $0.borderWidth == 2.0 })
            #expect(hudScene.primitives.contains { $0.kind == .chamferRect && $0.borderWidth == 1.6 })
        }
    }

    @Test(arguments: PanelAppearance.allCases)
    func lowPowerFocusSignifiersRenderNonColorCueAndTwoPointStroke(_ appearance: PanelAppearance) throws {
        let snap = try screen(appearance, richProcesses: true)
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

        let cases: [(name: String, stratum: PanelStratum, settings: Bool, update: UpdateNotice?, focusID: String)] = [
            ("iconButton", .system, false, nil, PanelFocus.menuBarToggle.id),
            ("tabSegment", .system, false, nil, PanelStratum.system.focusID),
            ("metricCard", .system, false, nil, PanelFocus.metric(.cpu).id),
            ("processLine", .system, false, nil, "lowPower.process.\(firstPID)"),
            ("starButton", .system, false, nil, PanelFocus.starGitHub.id),
            ("quitButton", .system, false, nil, PanelFocus.quit.id),
            ("agentCard", .agents, false, nil, PanelFocus.row(.claudeCode).id),
            ("updateRetry", .system, false, retryNotice, "update.retry"),
            ("selectedButton", .system, true, nil, "lowPower.settings.done"),
        ]
        #expect(!cases.isEmpty)

        for (optLabel, opts, expectedRingWidth) in optionSets {
            let palette = LowPowerPalette(appearance, options: opts)
            let theme = Theme(options: opts)
            for item in cases {
                let unfocused = SwiftalPanelState(
                    data: data, theme: theme, size: size, stratum: item.stratum,
                    showSettingsSheet: item.settings, focusedID: nil, softwareUpdate: item.update, language: .en
                )
                let focused = SwiftalPanelState(
                    data: data, theme: theme, size: size, stratum: item.stratum,
                    showSettingsSheet: item.settings, focusedID: item.focusID, softwareUpdate: item.update, language: .en
                )
                let baseScene = SwiftalEngine(root: SwiftalMainPanelView(state: unfocused, streams: streams), viewport: vp).buildSceneSync()
                let focusScene = SwiftalEngine(root: SwiftalMainPanelView(state: focused, streams: streams), viewport: vp).buildSceneSync()
                assertPureFlat2D(focusScene, label: "\(appearance) \(optLabel) \(item.name)")

                // Agent card must be focusable in the scene's focus order.
                if item.name == "agentCard" {
                    #expect(focusScene.accessibilityNodes.contains { $0.focusID == item.focusID })
                }

                // Selected .cydeck button keeps a 1.2pt Ink.ground inset border even when unfocused.
                if appearance == .cydeck && item.name == "selectedButton" {
                    let doneNode = try #require(baseScene.accessibilityNodes.first { $0.identifier == "lowPower.settings.done" })
                    let hasInset = baseScene.primitives.contains { p in
                        p.kind == .chamferRect && p.borderColor == Ink.ground.rgba && abs(p.borderWidth - 1.2) < 0.01
                            && p.frame.minX >= doneNode.frame.minX && p.frame.maxX <= doneNode.frame.maxX
                            && p.frame.minY >= doneNode.frame.minY && p.frame.maxY <= doneNode.frame.maxY
                    }
                    #expect(hasInset, "selected .cydeck button must draw 1.2pt Ink.ground inset border")
                }

                // Non-color cue: 4 corner L-brackets = 8 lineSegment primitives with glow == 0.
                let baseLines = baseScene.primitives.filter { $0.kind == .lineSegment }.count
                let focusLines = focusScene.primitives.filter { $0.kind == .lineSegment }
                #expect(focusLines.count - baseLines == 8, "\(appearance) \(optLabel) \(item.name): expected 8 bracket lines")
                let expectedBracketColor = appearance == .his ? HistoryFoundry.amber : palette.focusRing
                #expect(focusLines.suffix(8).allSatisfy { $0.fill == expectedBracketColor && $0.glowRadius == 0 })

                // Outer focus ring (>= 2.0pt) + inner knockout inset border (1.2pt).
                let hasRing = focusScene.primitives.contains { p in
                    p.kind == .chamferRect && p.borderColor == palette.focusRing && p.borderWidth == expectedRingWidth && p.glowRadius == 0
                }
                let hasKnockout = focusScene.primitives.contains { p in
                    p.kind == .chamferRect && p.borderColor == palette.focusKnockout && abs(p.borderWidth - 1.2) < 0.01 && p.glowRadius == 0
                }
                #expect(hasRing, "\(appearance) \(optLabel) \(item.name): missing \(expectedRingWidth)pt focusRing")
                #expect(hasKnockout, "\(appearance) \(optLabel) \(item.name): missing 1.2pt focusKnockout")
            }
        }
    }

    @Test(arguments: PanelAppearance.allCases)
    func lowPowerSettingsAndFooterParityFit320And380InENAndKO(_ appearance: PanelAppearance) throws {
        var snap = try screen(appearance, richProcesses: true)
        snap.overlayOptions.isEnabled = true
        snap.launchAtLogin = LaunchAtLoginState(
            status: .requiresApproval,
            message: L10n.text("login.approval"),
            messageIsError: false,
            offerSettings: true
        )
        let streams = SwiftalPanelChartStreams(snap)
        let theme = Theme(options: lowPowerOptions())

        for width: CGFloat in [320, 380] {
            let size = CGSize(width: width, height: S.panelHeight)
            let vp = Size2D(width: Float(size.width), height: Float(size.height))
            for lang in [L10n.Language.ko, .en] {
                var localizedSnap = snap
                localizedSnap.launchAtLogin.message = L10n.withLocale(lang.rawValue) { L10n.text("login.approval") }
                let data = PanelData(localizedSnap)

                // System view with back button + standalone header + footer star states.
                let expectedBackLabel = L10n.withLocale(lang.rawValue) { L10n.text("rail.back") }
                for starState in [GitHubStarState.idle, .starring, .starred] {
                    let state = SwiftalPanelState(
                        data: data, theme: theme, size: size, stratum: .system,
                        canGoBack: true, standalone: true, gitHubStarState: starState, language: lang
                    )
                    let actions = SwiftalPanelActions(onClose: {})
                    let scene = SwiftalEngine(root: SwiftalMainPanelView(state: state, actions: actions, streams: streams), viewport: vp).buildSceneSync()
                    assertPureFlat2D(scene, label: "\(appearance) sys \(lang) \(Int(width))pt \(starState)")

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
                                "\(appearance) sys \(lang) \(Int(width))pt: run '\(run.text)' out of bounds \(run.frame)")
                        let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                        #expect(measured <= run.frame.width + 1.0,
                                "\(appearance) sys \(lang) \(Int(width))pt: run '\(run.text)' clipped (\(measured) > \(run.frame.width))")
                    }
                }

                // Settings parity: OverlayStyle, SurfaceLock, adaptive OverlayCorner (4-col KO / 2-col EN), ICE, login message & settings.
                let cfgState = SwiftalPanelState(
                    data: data, theme: theme, size: size, showSettingsSheet: true, language: lang
                )
                let cfgScene = SwiftalEngine(root: SwiftalMainPanelView(state: cfgState, streams: streams), viewport: vp).buildSceneSync()
                assertPureFlat2D(cfgScene, label: "\(appearance) cfg \(lang) \(Int(width))pt")

                let ids = Set(cfgScene.accessibilityNodes.map(\.identifier))
                if appearance == .cydeck {
                    for style in OverlayStyle.allCases {
                        #expect(ids.contains("cydeck.overlayStyle." + style.rawValue))
                    }
                } else {
                    #expect(!ids.contains("cydeck.overlayStyle.strip"))
                    #expect(!ids.contains("cydeck.overlayStyle.xray"))
                }
                for lock in DeckSurfaceLock.allCases {
                    #expect(ids.contains("cydeck.surfaceLock." + lock.rawValue))
                }
                for level in ICEShieldLevel.allCases {
                    #expect(ids.contains("cydeck.ice." + level.rawValue))
                }
                #expect(ids.contains("login.message"))
                #expect(ids.contains("cydeck.loginSettings"))

                let cornerNodes = OverlayCorner.allCases.compactMap { corner in
                    cfgScene.accessibilityNodes.first { $0.identifier == "cydeck.overlayCorner." + corner.rawValue }
                }
                #expect(cornerNodes.count == OverlayCorner.allCases.count)
                let distinctRows = Set(cornerNodes.map { Int($0.frame.minY.rounded()) })
                if lang == .ko {
                    #expect(distinctRows.count == 1, "\(appearance) KO \(Int(width))pt expected 4-col (1 row), got \(distinctRows)")
                } else if width == 320 {
                    #expect(distinctRows.count == 2, "\(appearance) EN 320pt expected 2-col (2 rows), got \(distinctRows)")
                } else {
                    #expect(distinctRows.count == 1 || distinctRows.count == 2,
                            "\(appearance) EN \(Int(width))pt expected 1 or 2 rows, got \(distinctRows)")
                }

                // Zero horizontal clipping across every textRun in Settings.
                #expect(!cfgScene.textRuns.isEmpty)
                for run in cfgScene.textRuns {
                    #expect(run.frame.minX >= -0.5 && run.frame.maxX <= Float(width) + 0.5,
                            "\(appearance) cfg \(lang) \(Int(width))pt: run '\(run.text)' out of bounds \(run.frame)")
                    let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                    #expect(measured <= run.frame.width + 2.0,
                            "\(appearance) cfg \(lang) \(Int(width))pt: run '\(run.text)' clipped (\(measured) > \(run.frame.width))")
                }
            }
        }
    }

    @Test func lowPowerNumericStreamsInvalidateLayoutAndSyncColors() throws {
        let streams = CydeckNumericStreams()
        let baseOpts = lowPowerOptions()
        var hcOpts = baseOpts
        hcOpts.increaseContrast = true
        var rtOpts = baseOpts
        rtOpts.reduceTransparency = true
        var pacedOpts = baseOpts
        pacedOpts.pace = 2

        // 1. Color sync for HUD and Panel numeric streams across themes & increaseContrast.
        for appearance in PanelAppearance.allCases {
            let snap = try screen(appearance, richProcesses: true)
            let basePres = OverlayPresentation(screen: snap, agentActiveRecently: false, options: baseOpts)
            let hcPres = OverlayPresentation(screen: snap, agentActiveRecently: false, options: hcOpts)
            streams.update(hud: basePres, options: baseOpts)
            #expect(streams.lowPowerLoad.colorOverride == LowPowerPalette(appearance, options: baseOpts).text)
            streams.update(hud: hcPres, options: hcOpts)
            #expect(streams.lowPowerLoad.colorOverride == LowPowerPalette(appearance, options: hcOpts).text)

            let size = CGSize(width: 360, height: S.panelHeight)
            let basePanel = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: baseOpts), size: size, language: .en)
            let hcPanel = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: hcOpts), size: size, language: .en)
            streams.update(panel: basePanel)
            #expect(streams.panelTelemetry.colorOverride == LowPowerPalette(appearance, options: baseOpts).muted)
            streams.update(panel: hcPanel)
            #expect(streams.panelTelemetry.colorOverride == LowPowerPalette(appearance, options: hcOpts).muted)
            #expect(LowPowerPalette(appearance, options: baseOpts).muted != LowPowerPalette(appearance, options: hcOpts).muted)
        }

        // 2. Panel layout skip guards: pace is ignored; HC, RT, focusedID, and gitHubStarState MUST invalidate.
        let snap = try screen(.cydeck, richProcesses: true)
        let size = CGSize(width: 360, height: S.panelHeight)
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
        var normalSnap = try screen(.his)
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
        let overflowScene = SwiftalEngine(
            root: SwiftalLowPowerHUDView(state: overflowState, numericStreams: streams),
            viewport: overflowState.viewport
        ).buildSceneSync()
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
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try screen(.cydeck))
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

    @Test func increaseContrastDisabledSelectedButtonKeepsReadableContrast() throws {
        var opts = lowPowerOptions()
        opts.increaseContrast = true
        var snap = try screen(.cydeck)
        snap.launchAtLogin.status = .enabled
        snap.launchAtLogin.busy = true
        let state = SwiftalPanelState(data: PanelData(snap), theme: Theme(options: opts),
                                      size: CGSize(width: 360, height: S.panelHeight),
                                      showSettingsSheet: true, language: .en)
        let scene = SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: SwiftalPanelChartStreams(snap)),
                                  viewport: Size2D(width: 360, height: Float(S.panelHeight))).buildSceneSync()
        assertPureFlat2D(scene, label: "increaseContrast disabled selected button")
        let loginNode = try #require(scene.accessibilityNodes.first { $0.identifier == "cydeck.launchAtLogin" })
        #expect(loginNode.isSelected && !loginNode.isEnabled)
        let plate = try #require(scene.primitives.first {
            $0.kind == .chamferRect && abs($0.frame.x - loginNode.frame.x) < 1 && abs($0.frame.y - loginNode.frame.y) < 1
        })
        let textRun = try #require(scene.textRuns.first {
            $0.frame.minY >= loginNode.frame.minY && $0.frame.maxY <= loginNode.frame.maxY
        })
        #expect(plate.fill != Ink.cyan.rgba)
        #expect(textRun.color != plate.fill)
        func lum(_ c: ColorRGBA) -> Double {
            func ch(_ v: Float) -> Double {
                let d = Double(v)
                return d <= 0.04045 ? d / 12.92 : pow((d + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
        }
        let l1 = max(lum(textRun.color), lum(plate.fill))
        let l2 = min(lum(textRun.color), lum(plate.fill))
        let ratio = (l1 + 0.05) / (l2 + 0.05)
        #expect(ratio >= 4.5, "Expected contrast >= 4.5:1 on disabled selected button, got \(ratio)")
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
