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
            let scene = await host.engine.buildScene()
            #expect(!scene.accessibilityNodes.isEmpty || !scene.textRuns.isEmpty)
            switch step {
            case .overview:
                #expect(panel.appearance == .dem)
                #expect(panel.isExposed)
                #expect(host.bounds.width == CGFloat(width))
                #expect(scene.accessibilityNodes.contains { $0.identifier == "history.b1" })
            case .processList: #expect(panel.stratum == .processes)
            case .activity: #expect(panel.stratum == .agents)
            case .hud:
                #expect(panel.deck.isCompact)
                #expect(panel.appearance == .cydeck)
                #expect(!panel.isExposed)
                studio.setCompact(false, animated: false)
                #expect(panel.isExposed)
                #expect(!panel.deck.isCompact)
            case .pressure:
                #expect(studio.source.screen.sample?.memory.pressure == "critical")
                #expect(studio.mode == .pressure)
            case .classic:
                #expect(panel.appearance == .cydeck)
            case .implants: #expect(panel.anatomyMode == .implants)
            case .trace: #expect(panel.processController.state.peek().tab == .trace)
            case .restore:
                #expect(panel.appearance == .dem && !panel.deck.isCompact)
                #expect(scene.accessibilityNodes.contains { $0.identifier == "history.b1" })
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
        try #require(panel.appearance == .dem)
        panel.chooseAppearance(.cydeck)
        try await press(PanelStratum.processes.focusID)
        for _ in 0..<40 where panel.stratum != .processes { try await Task.sleep(for: .milliseconds(20)) }
        #expect(panel.appearance == .cydeck && panel.stratum == .processes)
        studio.use(.pressure)
        #expect(studio.panel?.appearance == .cydeck)
        #expect(UserDefaults.standard.string(forKey: "panelAppearance") == before)
    }

    @Test func transitionScrubCoversBothDirectionsAndIgnoresDEM() async throws {
        _ = NSApplication.shared
        #expect(abs(CydeckStudioController.flightExpansion(raw: 0.5, collapsing: true) - 0.125) < 0.0001)
        #expect(abs(CydeckStudioController.flightExpansion(raw: 0.5, collapsing: false) - 0.875) < 0.0001)

        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)

        #expect(panel.appearance == .dem)
        await studio.scrubTransition(to: 0.5)
        studio.setCompact(true, animated: false)
        #expect(!panel.deck.isFlying && !panel.deck.isCompact && !studio.compact)

        studio.setAppearance(.cydeck)
        let stops: [Float] = [0.0, 0.25, 0.55, 0.85, 1.0]
        for collapsing in [true, false] {
            for stop in stops {
                await studio.scrubTransition(to: stop, isCollapsing: collapsing)
                studio.view.layoutSubtreeIfNeeded()
                #expect(panel.deck.isFlying)
                #expect(panel.deck.expansion == stop)
                #expect(panel.deck.isCollapsing == collapsing)
                let scene = await host.engine.buildScene()
                #expect(!scene.primitives.isEmpty || !scene.meshes3D.isEmpty || !scene.textRuns.isEmpty)
            }
        }
        // Choosing DEM in the middle of a scrub returns to the whole panel.
        studio.setAppearance(.dem)
        #expect(!panel.deck.isFlying && panel.isExposed)
    }

    @Test(arguments: [false, true])
    func updateLifecycleWorksInMainPanelAndCompactHUD(_ compact: Bool) async throws {
        _ = NSApplication.shared
        let before = UserDefaults.standard.string(forKey: "panelAppearance")
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        studio.setAppearance(.cydeck)
        defer { studio.suspend() }
        if compact {
            studio.setCompact(true, animated: false)
            studio.view.layoutSubtreeIfNeeded()
        }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)
        let reduceMotion = DisplayOptions.current.reduceMotion

        func assertActiveSurface() async {
            #expect(host.layer?.cornerRadius == 0)
            if !reduceMotion {
                #expect(host.frameRatePolicy == .capped(60))
            }
            let scene = await host.engine.buildScene()
            #expect(!scene.primitives.isEmpty || !scene.meshes3D.isEmpty || !scene.textRuns.isEmpty)
        }

        // .checking
        studio.selectUpdateScenario(.checking)
        #expect(panel.softwareUpdate?.phase == .checking)
        await assertActiveSurface()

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
        await assertActiveSurface()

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
        await assertActiveSurface()

        // .offline
        studio.applyUpdateNotice(UpdateNotice(
            phase: .offline,
            release: StudioSamples.previewRelease,
            signalAt: GPUMotionClock.now(),
            motion: UpdateMotion(origin: GPUMotionClock.now(), limit: UpdateMotion.limit(for: .offline)),
            assembling: false,
            receivedBytes: Int64(Double(StudioSamples.previewRelease.bytes) * 0.45)
        ))
        #expect(panel.softwareUpdate?.phase == .offline)
        await assertActiveSurface()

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
        await assertActiveSurface()

        // .verifying
        studio.selectUpdateScenario(.verifying)
        #expect(panel.softwareUpdate?.phase == .verifying)
        await assertActiveSurface()

        // .ready + focusable update.install + simulated onUpdate
        studio.selectUpdateScenario(.ready)
        let ready = try #require(panel.softwareUpdate)
        #expect(ready.phase == .ready)
        #expect(ready.canInstall)
        await assertActiveSurface()
        await host.engine.waitUntilIdle()
        let readyScene = await host.engine.buildScene()
        #expect(readyScene.accessibilityNodes.contains { $0.identifier == "update.install" && $0.focusID == "update.install" })
        let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
        let installElement = try #require(children.first { $0.accessibilityIdentifier() == "update.install" }, "missing update.install")
        try #require(installElement.accessibilityPerformPress())
        for _ in 0..<40 where panel.softwareUpdate?.phase != .installing {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(panel.softwareUpdate?.phase == .installing)
        #expect(panel.softwareUpdate?.transit != nil)
        await assertActiveSurface()

        // .complete
        studio.selectUpdateScenario(.complete)
        #expect(panel.softwareUpdate?.phase == .complete)
        await assertActiveSurface()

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
        studio.setAppearance(.cydeck)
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
        let scene = await host.engine.buildScene()
        for row in bar.rows.indices {
            for index in bar.rows[row].choices.indices {
                #expect(scene.accessibilityNodes.contains { $0.identifier == "embedded.choice.\(row).\(index)" })
            }
        }
        #expect(scene.accessibilityNodes.contains { $0.identifier == "stratum.system" })
        // Only DEM's steam follows the pace, so its caption names the target.
        studio.setAppearance(.dem)
        #expect(panel.swiftalHostView === host)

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
        #expect(panel.embeddedBar?.caption.contains("→") == true, "\(panel.embeddedBar?.caption ?? "")")

        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.fanStopped.rawValue)
        #expect(studio.source.lowLoadHold == .fanStopped)
        try await wait(.fanStopped)
        #expect(studio.source.screen.sample?.sensors?.fans.allSatisfy { $0.rpm == 0 } == true)
        #expect(panel.loadTier == .active)

        // Low Power Mode locks the panel. Leaving it frees the panel again. CYDECK has its own flat view and a HUD.
        studio.setAppearance(.cydeck)
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.lowPower.rawValue)
        try await wait(.lowPower)
        #expect(panel.lowPower)
        #expect(panel.loadTier == .stasis)
        let lowPowerPanelScene = await host.engine.buildScene()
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
        #expect(await host.engine.buildScene().accessibilityNodes.contains { $0.identifier == "embedded.choice.1.0" })
        panel.onEmbeddedChoice?(1, StudioLowLoad.Hold.lowPower.rawValue)
        try await wait(.lowPower)
        #expect(panel.deck.hud?.theme.options.load == .stasis)
        #expect(panel.deck.hud?.theme.options.lowPower == true)
        #expect(panel.deck.hud?.presentation.isLowPower == true)
        #expect(panel.deck.hud?.viewport == Size2D(width: 248, height: 32))
        #expect(panel.controller.view.frame.height == 32 + CydeckStudioController.barHeight)
        #expect(await host.engine.buildScene().accessibilityNodes.contains {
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

    @Test func lowPowerViewsAndUpdateFallbackWork() async throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)

        // DEM keeps its board, at rest.
        studio.holdLowLoad(.lowPower)
        for _ in 0..<40 where !panel.lowPower { try await Task.sleep(for: .milliseconds(25)) }
        #expect(panel.lowPower && panel.appearance == .dem)
        await host.engine.waitUntilIdle()
        let board = await host.engine.buildScene()
        #expect(board.accessibilityNodes.contains { $0.identifier == "history.b1" })
        #expect(!board.primitives.contains { $0.motion.isAnimated })
        #expect(host.frameRatePolicy == .onDemand)

        studio.setAppearance(.cydeck)
        studio.holdLowLoad(.lowPower)
        for _ in 0..<40 where studio.source.lowLoadStage?.phase != .lowPower {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(studio.source.lowLoadStage?.phase == .lowPower)
        try await Task.sleep(for: .milliseconds(50))
        #expect(panel.lowPower)
        let panelScene = await host.engine.buildScene()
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
        let hudScene = await host.engine.buildScene()
        #expect(hudScene.textRuns.contains { $0.text.contains("45%") })
        #expect(host.frameRatePolicy == .onDemand)
        #expect(host.layer?.cornerRadius == 0)

        studio.selectUpdateScenario(.off)
        #expect(panel.softwareUpdate == nil)
        let idleHudScene = await host.engine.buildScene()
        #expect(idleHudScene.accessibilityNodes.contains {
            $0.identifier == SwiftalOverlayHUDView.accessibilityID && $0.label?.contains(L10n.text("lowPower.badge")) == true
        })
    }

    @Test func numericDeltaCyclesSyntheticJumpsInSampleMode() async throws {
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
            await studio.applyNumericJumpSync(index)
            let sample = try #require(studio.source.screen.sample)
            #expect(sample.cpu.usagePercent == target)
            #expect(sample.gpu?.usagePercent == target)
            let scene = await host.engine.buildScene()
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
        #expect(panel.controller.view.frame.height == HistoryBoard.panelHeight + menu)
        studio.setAppearance(.cydeck)
        #expect(panel.controller.view.frame.height == min(available, S.panelHeight + menu))
        #expect(panel.controller.view.frame.maxY <= studio.view.bounds.height - CydeckStudioController.topClearance)
        #expect(panel.controller.view.frame.minY >= CydeckStudioController.bottomClearance)
    }

    @Test func m9SwitchingToDemBayUnifyRetiresPanelHostAndResumeMountsOnlyActiveTarget() throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 820, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        defer { studio.suspend() }

        // Start on normal panel -> panel mounted, bayUnifyHost absent.
        studio.applyPreviewTarget(.panel)
        #expect(studio.panel != nil && studio.bayUnifyHost == nil)

        // Switch to demBayUnify -> panel retired to nil (0 bytes GPU retained), only bayUnifyHost mounted!
        studio.applyPreviewTarget(.demBayUnify)
        #expect(studio.panel == nil && studio.bayUnifyHost != nil)

        // Suspend and resume while activeTarget == .demBayUnify -> mounts ONLY bayUnifyHost, never hidden panel!
        studio.suspend()
        #expect(studio.panel == nil && studio.bayUnifyHost == nil)
        studio.resume()
        #expect(studio.panel == nil && studio.bayUnifyHost != nil)

        // Switch back to panel -> bayUnifyHost retired, panel re-mounted cleanly.
        studio.applyPreviewTarget(.panel)
        #expect(studio.panel != nil && studio.bayUnifyHost == nil)

        // M9 follow-up: Entering .demBayUnify DIRECTLY from a folded CYDECK panel resets compact state
        // and disables all CYDECK HUD/transition/update controls (also after suspend -> resume).
        studio.setAppearance(.cydeck)
        studio.setCompact(true, animated: false)
        #expect(studio.compact)
        studio.applyPreviewTarget(.demBayUnify)
        #expect(!studio.compact && studio.panel == nil && studio.bayUnifyHost != nil)
        let cydeckOnlyIDs: Set<String> = ["studio.speed", "studio.scrub", "studio.update", "studio.update.percent", "studio.update.offline"]
        let allControls = studio.view.subviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews).compactMap { $0 as? NSControl }
        let matchedControls = allControls.filter { cydeckOnlyIDs.contains($0.accessibilityIdentifier()) }
        #expect(matchedControls.count == cydeckOnlyIDs.count)
        for control in matchedControls {
            #expect(!control.isEnabled, "M9: \(control.accessibilityIdentifier()) must be disabled on demBayUnify")
        }
        studio.suspend()
        studio.resume()
        #expect(!studio.compact && studio.panel == nil && studio.bayUnifyHost != nil)
        for control in matchedControls {
            #expect(!control.isEnabled, "M9: \(control.accessibilityIdentifier()) must stay disabled after resume on demBayUnify")
        }
    }
}
