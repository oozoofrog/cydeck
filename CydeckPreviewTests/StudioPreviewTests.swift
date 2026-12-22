import AppKit
import Swiftal
import Testing
@testable import CydeckMenu
@testable import CydeckPreview

@MainActor extension CydeckStudioController {
    func selectPreviewWidth(_ width: Int) throws {
        let controls = view.subviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
        let sizes = try #require(controls.compactMap { $0 as? NSSegmentedControl }.first {
            $0.accessibilityIdentifier() == "studio.width"
        })
        let labels = (0..<sizes.segmentCount).compactMap { sizes.label(forSegment: $0) }
        #expect(labels == ["320", String(Int(S.panelWidth)), "380"])
        #expect(sizes.selectedSegment == 1)
        let frame = sizes.convert(sizes.bounds, to: view)
        #expect(frame.width > 0 && frame.minX >= 0 && frame.maxX <= view.bounds.width)
        sizes.selectedSegment = try #require(labels.firstIndex(of: String(width)))
        let action = try #require(sizes.action)
        try #require(sizes.sendAction(action, to: sizes.target))
        view.layoutSubtreeIfNeeded()
    }
}

@MainActor @Suite(.serialized) struct StudioPreviewTests {
    @Test(arguments: [320, Int(S.panelWidth), 380])
    func walkthroughUsesTheProductHostAndReturnsToLive(_ width: Int) async throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: width + 12, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        try studio.selectPreviewWidth(width)
        defer { studio.suspend() }
        for step in CydeckStudioController.Step.allCases {
            studio.present(step)
            studio.view.layoutSubtreeIfNeeded()
            let panel = try #require(studio.panel)
            let host = try #require(panel.swiftalHostView)
            #expect(host.isDescendant(of: studio.view))
            let scene = host.engine.buildSceneSync()
            #expect(!scene.accessibilityNodes.isEmpty || !scene.textRuns.isEmpty)
            switch step {
            case .overview:
                #expect(panel.appearance == .his)
                #expect(panel.isExposed)
                #expect(host.bounds.width == CGFloat(width))
                #expect(scene.accessibilityNodes.contains { $0.identifier == "history.section.system" })
                #expect(!scene.accessibilityNodes.contains { $0.identifier == "cydeck.theme.cydeck" })
            case .history:
                #expect(panel.selectedMetric == .gpu)
                #expect(panel.inspection != nil)
            case .processes, .processList: #expect(panel.stratum == .processes)
            case .agents, .activity: #expect(panel.stratum == .agents)
            case .memory: #expect(panel.memoryPanel == .details)
            case .hud:
                #expect(panel.deck.isCompact)
                #expect(panel.deck.hud?.presentation.historyBoard != nil)
                #expect(!panel.isExposed)
                studio.setCompact(false, animated: false)
                #expect(panel.isExposed)
                #expect(!panel.deck.isCompact)
            case .pressure:
                #expect(studio.source.screen.liveMemoryPressure == .critical)
                #expect(studio.mode == .pressure)
            case .settings, .backToSettings: #expect(panel.isSettingsSheetOpen)
            case .classic:
                #expect(panel.appearance == .cydeck)
                #expect(!panel.isSettingsSheetOpen)
            case .implants: #expect(panel.anatomyMode == .implants)
            case .trace: #expect(panel.processController.state.peek().tab == .trace)
            case .restore: #expect(panel.appearance == .his)
            case .live:
                #expect(studio.mode == .live)
                #expect(studio.source.screen.sample == nil)
                for _ in 0..<60 where studio.source.screen.sample == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                #expect(studio.source.screen.sample != nil)
                studio.suspend()
                #expect(studio.panel == nil)
                #expect(host.window == nil)
                #expect(host.superview == nil)
            }
        }
    }

    @Test func nativeInputChangesOnlySessionSettings() async throws {
        _ = NSApplication.shared
        let before = UserDefaults.standard.string(forKey: "panelAppearance")
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 640, height: 840)
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)
        func press(_ id: String) async throws {
            await host.engine.waitUntilIdle()
            let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
            let element = try #require(children.first { $0.accessibilityIdentifier() == id }, "missing \(id)")
            try #require(element.accessibilityPerformPress())
        }
        panel.chooseAppearance(.cydeck)
        #expect(panel.appearance == .his)
        try await press("panel.settings")
        // The settings controls are mounted once the louver shutter is shut.
        for _ in 0..<40 where !panel.isSettingsSheetOpen || panel.isHoldingScreen {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await press("cydeck.theme.cydeck")
        for _ in 0..<40 where panel.appearance != .cydeck { try await Task.sleep(for: .milliseconds(20)) }
        #expect(panel.appearance == .cydeck)
        studio.use(.pressure)
        #expect(studio.panel?.appearance == .cydeck)
        #expect(UserDefaults.standard.string(forKey: "panelAppearance") == before)
    }

    @Test func deusExTransitionScrubCoversBothVariantsAndDirections() throws {
        _ = NSApplication.shared
        #expect(abs(CydeckStudioController.flightExpansion(raw: 0.5, isHistory: true, collapsing: true) - 0.5) < 0.0001)
        #expect(abs(CydeckStudioController.flightExpansion(raw: 0.5, isHistory: true, collapsing: false) - 0.5) < 0.0001)
        #expect(abs(CydeckStudioController.flightExpansion(raw: 0.5, isHistory: false, collapsing: true) - 0.125) < 0.0001)
        #expect(abs(CydeckStudioController.flightExpansion(raw: 0.5, isHistory: false, collapsing: false) - 0.875) < 0.0001)

        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)

        let stops: [Float] = [0.0, 0.25, 0.55, 0.85, 1.0]
        for style in [HistoryTransformerVariant.ShellOpenStyle.hingedFlap, .splitShutter] {
            studio.setTransformVariant(style)
            for collapsing in [true, false] {
                for stop in stops {
                    studio.scrubTransition(to: stop, isCollapsing: collapsing)
                    studio.view.layoutSubtreeIfNeeded()
                    #expect(panel.deck.isFlying)
                    #expect(panel.deck.expansion == stop)
                    #expect(panel.deck.isCollapsing == collapsing)
                    #expect(panel.deck.transformVariant.shellStyle == style)
                    let scene = host.engine.buildSceneSync()
                    #expect(!scene.primitives.isEmpty || !scene.meshes3D.isEmpty || !scene.textRuns.isEmpty)
                }
            }
        }
    }

    @Test(arguments: [false, true])
    func updateLifecycleWorksInMainPanelAndCompactHUD(_ compact: Bool) async throws {
        _ = NSApplication.shared
        let before = UserDefaults.standard.string(forKey: "panelAppearance")
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        defer { studio.suspend() }
        if compact {
            studio.setCompact(true, animated: false)
            studio.view.layoutSubtreeIfNeeded()
        }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)
        let reduceMotion = DisplayOptions.current.reduceMotion

        func assertActiveSurface() {
            #expect(host.layer?.cornerRadius == 0)
            if !reduceMotion {
                #expect(host.frameRatePolicy == .capped(60))
            }
            let scene = host.engine.buildSceneSync()
            #expect(!scene.primitives.isEmpty || !scene.meshes3D.isEmpty || !scene.textRuns.isEmpty)
        }

        // .checking
        studio.selectUpdateScenario(.checking)
        #expect(panel.softwareUpdate?.phase == .checking)
        assertActiveSurface()

        // .available
        studio.applyUpdateNotice(UpdateNotice(
            phase: .available,
            release: StudioSamples.previewRelease,
            verifiedAt: nil,
            transit: nil,
            diagnostic: nil,
            signalAt: GPUMotionClock.now(),
            motion: UpdateMotion(origin: GPUMotionClock.now(), limit: UpdateMotion.limit(for: .available)),
            assembling: false
        ))
        #expect(panel.softwareUpdate?.phase == .available)
        assertActiveSurface()

        // .downloading(45)
        studio.applyUpdateNotice(UpdateNotice(
            phase: .downloading(45),
            release: StudioSamples.previewRelease,
            signalAt: GPUMotionClock.now(),
            motion: UpdateMotion(origin: GPUMotionClock.now(), limit: UpdateMotion.limit(for: .downloading(45))),
            assembling: false,
            receivedBytes: Int64(Double(StudioSamples.previewRelease.bytes) * 0.45)
        ))
        #expect(panel.softwareUpdate?.phase == .downloading(45))
        assertActiveSurface()

        // .offline
        studio.applyUpdateNotice(UpdateNotice(
            phase: .offline,
            release: StudioSamples.previewRelease,
            signalAt: GPUMotionClock.now(),
            motion: UpdateMotion(origin: GPUMotionClock.now(), limit: UpdateMotion.limit(for: .offline)),
            assembling: false,
            lastTransfer: 45,
            receivedBytes: Int64(Double(StudioSamples.previewRelease.bytes) * 0.45)
        ))
        #expect(panel.softwareUpdate?.phase == .offline)
        #expect(panel.softwareUpdate?.lastTransfer == 45)
        assertActiveSurface()

        // .downloading(92)
        studio.applyUpdateNotice(UpdateNotice(
            phase: .downloading(92),
            release: StudioSamples.previewRelease,
            signalAt: GPUMotionClock.now(),
            motion: UpdateMotion(origin: GPUMotionClock.now(), limit: UpdateMotion.limit(for: .downloading(92))),
            assembling: false,
            receivedBytes: Int64(Double(StudioSamples.previewRelease.bytes) * 0.92)
        ))
        #expect(panel.softwareUpdate?.phase == .downloading(92))
        assertActiveSurface()

        // .verifying (all 4 checks)
        let checks: [(CydeckStudioController.UpdateScenario, UpdateInstaller.Check)] = [
            (.verifyingDigest, .digest),
            (.verifyingSignature, .signature),
            (.verifyingBundle, .bundle),
            (.verifyingGatekeeper, .gatekeeper)
        ]
        for (scenario, check) in checks {
            studio.selectUpdateScenario(scenario)
            #expect(panel.softwareUpdate?.phase == .verifying)
            #expect(panel.softwareUpdate?.inspection == check)
            assertActiveSurface()
        }

        // .ready + focusable update.install + simulated onUpdate
        studio.selectUpdateScenario(.ready)
        let ready = try #require(panel.softwareUpdate)
        #expect(ready.phase == .ready)
        #expect(ready.canInstall)
        assertActiveSurface()
        await host.engine.waitUntilIdle()
        let readyScene = host.engine.buildSceneSync()
        #expect(readyScene.accessibilityNodes.contains { $0.identifier == "update.install" && $0.focusID == "update.install" })
        let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
        let installElement = try #require(children.first { $0.accessibilityIdentifier() == "update.install" }, "missing update.install")
        try #require(installElement.accessibilityPerformPress())
        for _ in 0..<40 where panel.softwareUpdate?.phase != .installing {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(panel.softwareUpdate?.phase == .installing)
        #expect(panel.softwareUpdate?.transit != nil)
        assertActiveSurface()

        // .complete
        studio.selectUpdateScenario(.complete)
        #expect(panel.softwareUpdate?.phase == .complete)
        assertActiveSurface()

        // .off
        studio.selectUpdateScenario(.off)
        #expect(panel.softwareUpdate == nil)
        if !compact {
            #expect(host.layer?.cornerRadius == CydeckDeckPanel.cornerRadius)
        }
        #expect(UserDefaults.standard.string(forKey: "panelAppearance") == before)
    }

    @Test func inViewMenuChoosesTheSourceAndTheLowLoadStateWithoutRemounting() async throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 392, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        defer { studio.suspend() }
        func wait(_ phase: StudioLowLoad.Phase) async throws {
            for _ in 0..<40 where studio.source.lowLoadStage?.phase != phase { try await Task.sleep(for: .milliseconds(25)) }
            #expect(studio.source.lowLoadStage?.phase == phase)
            // The panel renders the sample after the model publishes it.
            try await Task.sleep(for: .milliseconds(50))
        }
        func settle(_ done: () -> Bool) async throws {
            for _ in 0..<320 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        }
        func selected(_ row: Int) -> Int? { studio.panel?.embeddedBar?.rows[row].selected }

        studio.use(.recorded)
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)
        studio.view.layoutSubtreeIfNeeded()
        #expect(selected(0) == 1)
        #expect(selected(1) == nil)
        #expect(studio.source.lowLoadStage == nil)
        // The menu is part of the Swiftal surface, under the deck, so a shared view carries it.
        let bar = try #require(panel.embeddedBar)
        #expect(host.bounds.height == panel.controller.view.bounds.height)
        // The deck gives up the menu's height: together they fill the space the deck alone used to fill.
        #expect(panel.controller.view.frame.height == 844 - CydeckStudioController.topClearance - CydeckStudioController.bottomClearance)
        let scene = host.engine.buildSceneSync()
        for row in bar.rows.indices {
            for index in bar.rows[row].choices.indices {
                #expect(scene.accessibilityNodes.contains { $0.identifier == "embedded.choice.\(row).\(index)" })
            }
        }
        #expect(scene.accessibilityNodes.contains { $0.identifier == "history.section.system" })

        // Choosing a state enters the demo on the same host and sends that state at once.
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.busy.rawValue)
        #expect(studio.mode == .lowLoad)
        #expect(studio.panel === panel)
        #expect(panel.swiftalHostView === host)
        #expect(selected(0) == 3)
        #expect(selected(1) == StudioLowLoad.Hold.busy.rawValue)
        try await wait(.busy)
        #expect(panel.loadTier == .active)
        #expect(studio.source.screen.sample?.cpu.usagePercent == 62)
        // A change waits out the slew interval, so allow a few samples.
        try await settle { panel.paceLevel == LoadPace.nominal }
        #expect(panel.paceLevel == LoadPace.nominal)

        // A held idle state keeps sending samples, so the works coast down one level at a time.
        try await Task.sleep(for: .seconds(LoadPace.slewSeconds + 0.1))
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.idle.rawValue)
        try await wait(.idle)
        #expect(panel.loadTier == .active)
        try await settle { panel.paceLevel < LoadPace.nominal }
        let first = panel.paceLevel
        #expect(first == LoadPace.nominal - 1)
        try await settle { panel.paceLevel < first }
        #expect(studio.source.lowLoadStage?.phase == .idle)
        #expect(panel.paceLevel == first - 1)
        #expect(panel.embeddedBar?.caption.contains("→") == true)

        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.fanStopped.rawValue)
        #expect(studio.source.lowLoadHold == .fanStopped)
        try await wait(.fanStopped)
        #expect(studio.source.screen.sample?.sensors?.fans.allSatisfy { $0.rpm == 0 } == true)
        #expect(panel.loadTier == .active)

        // Low Power Mode locks the panel. Leaving it frees the panel again.
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.lowPower.rawValue)
        try await wait(.lowPower)
        #expect(panel.lowPower)
        #expect(panel.loadTier == .stasis)
        let lowPowerPanelScene = host.engine.buildSceneSync()
        #expect(lowPowerPanelScene.accessibilityNodes.contains { $0.identifier == "lowPower.summary" })
        #expect(lowPowerPanelScene.meshes3D.isEmpty)
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.medium.rawValue)
        try await wait(.medium)
        #expect(!panel.lowPower)
        #expect(panel.loadTier == .active)

        // The compact HUD keeps its own pace, follows the same state, and keeps the menu under it.
        studio.setCompact(true, animated: false)
        #expect(panel.deck.isCompact)
        let hud = try #require(panel.deck.hud)
        #expect(hud.theme.options.load == .active)
        #expect((0...LoadPace.nominal).contains(hud.theme.options.pace))
        #expect(panel.controller.view.frame.height == CGFloat(hud.viewport.height) + CydeckStudioController.barHeight)
        #expect(host.engine.buildSceneSync().accessibilityNodes.contains { $0.identifier == "embedded.choice.1.0" })
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.lowPower.rawValue)
        try await wait(.lowPower)
        #expect(panel.deck.hud?.theme.options.load == .stasis)
        #expect(panel.deck.hud?.theme.options.lowPower == true)
        #expect(panel.deck.hud?.presentation.isLowPower == true)
        #expect(panel.deck.hud?.viewport == Size2D(width: 248, height: 32))
        #expect(panel.controller.view.frame.height == 32 + CydeckStudioController.barHeight)
        #expect(host.engine.buildSceneSync().accessibilityNodes.contains {
            $0.identifier == SwiftalOverlayHUDView.accessibilityID && $0.label?.contains(L10n.text("lowPower.badge")) == true
        })

        // The cycle starts over from its busy stage. Another source ends the demo on the same host.
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.cycle.rawValue)
        try await wait(.busy)
        #expect(selected(1) == StudioLowLoad.Hold.cycle.rawValue)
        panel.onEmbeddedChoice?(0, 1)
        #expect(studio.mode == .recorded)
        #expect(studio.panel === panel)
        #expect(panel.swiftalHostView === host)
        #expect(studio.source.lowLoadStage == nil)
        #expect(!panel.lowPower)
        #expect(selected(0) == 1)
        #expect(selected(1) == nil)
    }

    @Test func lowPowerViewsAndUpdateFallbackWorkAcrossThemes() async throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)

        for appearance in [PanelAppearance.his, .cydeck] {
            studio.setCompact(false, animated: false)
            studio.setAppearance(appearance)
            studio.holdLowLoad(.lowPower)
            for _ in 0..<40 where studio.source.lowLoadStage?.phase != .lowPower {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(studio.source.lowLoadStage?.phase == .lowPower)
            try await Task.sleep(for: .milliseconds(50))
            #expect(panel.lowPower)
            let panelScene = host.engine.buildSceneSync()
            #expect(panelScene.accessibilityNodes.contains { $0.identifier == "lowPower.summary" })
            #expect(panelScene.meshes3D.isEmpty)
            #expect(host.frameRatePolicy == .onDemand)

            studio.applyUpdateNotice(UpdateNotice(
                phase: .downloading(45),
                release: StudioSamples.previewRelease,
                signalAt: GPUMotionClock.now(),
                motion: UpdateMotion(origin: GPUMotionClock.now(), limit: UpdateMotion.limit(for: .downloading(45))),
                assembling: false,
                receivedBytes: Int64(Double(StudioSamples.previewRelease.bytes) * 0.45)
            ))
            #expect(host.animationSuspended)
            #expect(host.frameRatePolicy == .onDemand)
            #expect(host.layer?.cornerRadius == CydeckDeckPanel.cornerRadius)

            studio.setCompact(true, animated: false)
            #expect(panel.deck.isCompact)
            #expect(panel.deck.hud?.presentation.isLowPower == true)
            #expect(panel.deck.hud?.viewport == Size2D(width: 248, height: 32))
            let hudScene = host.engine.buildSceneSync()
            #expect(hudScene.textRuns.contains { $0.text.contains("45%") })
            #expect(host.frameRatePolicy == .onDemand)
            #expect(host.layer?.cornerRadius == 0)

            studio.selectUpdateScenario(.off)
            #expect(panel.softwareUpdate == nil)
            let idleHudScene = host.engine.buildSceneSync()
            #expect(idleHudScene.accessibilityNodes.contains {
                $0.identifier == SwiftalOverlayHUDView.accessibilityID && $0.label?.contains(L10n.text("lowPower.badge")) == true
            })
        }
    }

    @Test func numericDeltaCyclesSyntheticJumpsInSampleMode() throws {
        _ = NSApplication.shared
        let before = UserDefaults.standard.string(forKey: "panelAppearance")
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)

        let expected = [80.0, 85.0, 89.0, 23.0]
        for (index, target) in expected.enumerated() {
            studio.applyNumericJumpSync(index)
            let sample = try #require(studio.source.screen.sample)
            #expect(sample.cpu.usagePercent == target)
            #expect(sample.gpu?.usagePercent == target)
            let scene = host.engine.buildSceneSync()
            #expect(!scene.accessibilityNodes.isEmpty || !scene.textRuns.isEmpty)
        }
        #expect(UserDefaults.standard.string(forKey: "panelAppearance") == before)
    }

    @Test(arguments: [844, 940]) func toolbarClearanceKeepsDeviceUncropped(height: Int) throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: height)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let available = studio.view.bounds.height - CydeckStudioController.topClearance - CydeckStudioController.bottomClearance
        let menu = CydeckStudioController.barHeight
        #expect(panel.controller.view.frame.width == S.panelWidth)
        #expect(panel.controller.view.frame.height == min(available, S.panelHeight + menu))
        #expect(panel.controller.view.frame.maxY <= studio.view.bounds.height - CydeckStudioController.topClearance)
        #expect(panel.controller.view.frame.minY >= CydeckStudioController.bottomClearance)
    }
}
