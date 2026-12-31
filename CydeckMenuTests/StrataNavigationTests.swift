import AppKit
import Combine
import Swiftal
import Testing
import os
@_spi(Fixtures) @testable import CydeckCore
@testable import CydeckMenu

/// Causal Z-strata: `Z0 SYS`, `Z1 PROC` and `Z2 AGT`. Only the active body is mounted; causal
/// jumps (`L1`–`L4`) push a breadcrumb that `⌘[` pops; the HUD morph always starts and ends on `Z0`.
@MainActor
@Suite(.serialized) struct StrataNavigationTests {
    /// Fixed chrome that every stratum shares (header, Z-depth rail, footer). Warnings add no banner.
    private static let chrome = ["stratum.", "panel.crt", "panel.settings", "panel.back", "panel.pin", "panel.close", "panel.header",
                                 "panel.githubStar", "panel.quit"]

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The process fixture with live thermal, memory and disk warnings.
    private static func warningScreen() throws -> ScreenSnapshot {
        var screen = try PanelFixtures.processScreen()
        screen.sample?.memory.pressure = "critical"
        screen.sample?.memory.swapUsedBytes = 2_147_483_648
        screen.sample?.thermalState = "serious"
        screen.sample?.disk?.availableBytes = 5_000_000_000
        return screen
    }

    /// Warnings, a 32-row TRACE tree under one agent session and 15 orphans: the worst case for small screens.
    private static func crowdedScreen() throws -> ScreenSnapshot {
        var screen = try warningScreen()
        let now = screen.sample?.timestamp ?? Date(timeIntervalSince1970: 650_000_000)
        func at(_ secondsAgo: Double) -> Date { now.addingTimeInterval(-secondsAgo) }
        typealias P = ProcessTree.FixtureProcess
        let mib: UInt64 = 1_048_576
        var processes = [
            P(pid: 300, ppid: 1, name: "iTerm2", started: at(9000), cpuPercent: 2.1, memoryBytes: 310 * mib),
            P(pid: 310, ppid: 300, name: "zsh", started: at(8000), cpuPercent: 0, memoryBytes: 4 * mib),
            P(pid: 400, ppid: 310, name: "claude", started: at(7000), cpuPercent: 9.4, memoryBytes: 420 * mib),
            P(pid: 401, ppid: 400, name: "cydeck", started: at(6900), cpuPercent: 0.4, memoryBytes: 18 * mib),
            P(pid: 500, ppid: 310, name: "codex", started: at(6000), cpuPercent: 3.0, memoryBytes: 260 * mib),
            P(pid: 501, ppid: 500, name: "cydeck", started: at(5900), cpuPercent: 0.2, memoryBytes: 17 * mib),
        ]
        for i in 0..<32 {
            processes.append(P(pid: Int32(4000 + i), ppid: 400, name: String(format: "worker-%02d-long-name", i),
                               started: at(Double(3000 - i)), cpuPercent: Double(40 - i), memoryBytes: UInt64(64 + i) * mib,
                               diskBytesPerSecond: Double(1000 * (i + 1))))
        }
        screen.tree = ProcessTree(fixture: processes, sessions: [(serverPid: 401, agentPid: 400, name: "claude-code"),
                                                                 (serverPid: 501, agentPid: 500, name: "codex")], at: now)
        let ended = LineageIdentity(pid: 90, startToken: "649990000")
        var rows: [OrphanReport.Row] = []
        for i in 0..<15 {
            let pid = Int32(7300 + i)
            let token = String(649_995_000 + i)
            let memory = UInt64(100 + i) * mib
            rows.append(OrphanReport.Row(pid: pid, startToken: token, name: "orphaned-node-\(i)", memoryBytes: memory,
                                         cpuSeconds: Double(i) * 3.1, startedAt: at(5000), session: "claude-7f3a",
                                         endedAt: at(240), endedAfter: nil, agent: ended))
        }
        screen.orphans = OrphanReport(observedAt: now, coverageSince: at(2 * 86400), coverageGaps: 1, processes: rows)
        return screen
    }

    private func state(_ screen: ScreenSnapshot, _ body: PanelStratum, width: CGFloat = S.panelWidth,
                       height: CGFloat = S.panelHeight) -> SwiftalPanelState {
        var state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: width, height: height),
                                      stratum: body, pinnedPhase: 0)
        if body == .processes, let tree = screen.tree {
            state.processState.reveal(4821, token: tree.nodes[4821]?.startToken, in: tree)
        }
        return state
    }

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
        return await SwiftalEngine(root: root, viewport: .init(width: Float(state.size.width), height: Float(state.size.height))).buildScene()
    }

    private func press(_ host: SwiftalHostView, _ id: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        await host.engine.waitUntilIdle()
        let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement], sourceLocation: sourceLocation)
        let element = try #require(children.first { $0.accessibilityIdentifier() == id }, "missing \(id)", sourceLocation: sourceLocation)
        try #require(element.accessibilityPerformPress(), sourceLocation: sourceLocation)
    }

    /// The three-set Korean input source gives a letter of its own for a key without its modifiers.
    private static func key(_ characters: String, keyCode: UInt16 = 0, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: characters, charactersIgnoringModifiers: "ᇂ",
                                      isARepeat: false, keyCode: keyCode))
    }

    // MARK: 1. Isolation

    @Test func inactiveStrataAreNeitherFocusableNorAccessible() async throws {
        let context = try SwiftalMetalContext.shared()
        let screen = try Self.warningScreen()
        for body in PanelStratum.allCases {
            let state = state(screen, body)
            let root = SwiftalMainPanelView(state: state, streams: .init(screen))
            let host = try SwiftalHostView(root: root, context: context)
            host.frame.size = state.size
            host.allowsKeyboardFocus = true
            await host.engine.waitUntilIdle()
            let scene = try #require(host.engine.latestScene)
            // Exactly one body is mounted: its own scroll region, nothing else.
            #expect(scene.scrollRegions.map(\.id) == [body.scrollRegion], "\(body)")
            let foreign = PanelStratum.allCases.filter { $0 != body }.flatMap(\.focusPrefixes)
            func isForeign(_ id: String) -> Bool {
                foreign.contains { id.hasPrefix($0) } && !body.focusPrefixes.contains { id.hasPrefix($0) }
            }
            func isOwn(_ id: String) -> Bool { (Self.chrome + body.focusPrefixes).contains { id.hasPrefix($0) } }

            // Tab order: the full ring holds only the chrome and the active body's controls.
            var ring: [String] = []
            for _ in 0..<400 {
                guard host.engine.moveFocus(), let id = host.focusedID else { break }
                if ring.first == id { break }
                ring.append(id)
            }
            #expect(ring.count > PanelStratum.allCases.count + 2, "\(body) ring \(ring)")
            #expect(Array(ring.prefix(PanelStratum.allCases.count + 2)) == PanelStratum.allCases.map(\.focusID) + [SwiftalMainPanelView.crtControlID, PanelFocus.menuBarToggle.id])
            for id in ring { #expect(isOwn(id), "\(body) focuses \(id)") }
            #expect(ring.contains { id in body.focusPrefixes.contains { id.hasPrefix($0) } }, "\(body) has no own control")

            // AX: no node of another stratum is exposed.
            let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
            let axIDs = children.compactMap { $0.accessibilityIdentifier() }
            for id in axIDs { #expect(!isForeign(id), "\(body) exposes \(id)") }
            for node in scene.accessibilityNodes {
                for id in [node.identifier, node.focusID].compactMap({ $0 }) { #expect(!isForeign(id), "\(body) scene has \(id)") }
            }
            // The rail announces the active stratum.
            for stratum in PanelStratum.allCases {
                let node = try #require(scene.accessibilityNodes.first { $0.identifier == stratum.focusID })
                #expect(node.isSelected == (stratum == body), "\(body) \(stratum)")
                #expect(node.label?.contains(stratum.title) == true)
            }
        }
    }

    // MARK: 2. Causal jumps L1–L4 and ⌘[

    @Test func causalJumpsPushBreadcrumbsThatCommandBracketPops() async throws {
        // `L1` exists only for the metrics a process can own: CPU, memory and disk (never GPU, network or power).
        let processScreen = try PanelFixtures.processScreen()
        for metric in MetricID.allCases {
            var s = state(processScreen, .system)
            s.selectedMetric = metric
            let chip = await scene(s).accessibilityNodes.first { $0.identifier == "inspector.trace" }
            #expect((chip != nil) == [.cpu, .memory, .disk].contains(metric), "\(metric)")
            #expect((metric.originMetric != nil) == [.cpu, .memory, .disk].contains(metric))
        }

        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AppModel(directory: directory)
        var settingsOpened = 0
        let panel = PanelHost(id: "strata", model: model, theme: Theme(options: .init(reduceMotion: true)),
                              openSettings: { settingsOpened += 1 }, confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(processScreen)
        panel.open(on: nil)
        panel.crt.snapOpen()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { panel.close() }
        let host = try #require(panel.swiftalHostView)
        let tree = try #require(processScreen.tree)
        let culprit = try #require(tree.nodes[4821])
        #expect(panel.stratum == .system && panel.breadcrumbs.isEmpty)

        // L1: Z0 inspector → Z1/TRACE with the culprit revealed and focused.
        try await press(host, "inspector.trace")
        try await waitUntil { panel.stratum == .processes }
        #expect(panel.processController.state.peek().tab == .trace)
        #expect(panel.processController.state.peek().selected == culprit.identity)
        #expect(panel.breadcrumbs.map(\.stratum) == [.system])
        try await waitUntil { host.focusedID == "process.tree." + culprit.identity }

        // L2: TRACE origin → the owning agent's Z2 row.
        try await press(host, "process.originAgent")
        try await waitUntil { panel.stratum == .agents }
        #expect(panel.breadcrumbs.map(\.stratum) == [.system, .processes])
        try await waitUntil { host.focusedID == PanelFocus.row(.claudeCode).id }

        // L3: agent row → Z1/TRACE filtered to its live session.
        try await press(host, "agent.trace." + AgentTarget.claudeCode.rawValue)
        try await waitUntil { panel.stratum == .processes }
        let session = try #require(ProcessTreeRows.sessions(of: .claudeCode, in: tree).first)
        #expect(panel.processController.state.peek().filter == ProcessTreeRows.sessionFilter(session, in: tree))
        #expect(panel.processController.state.peek().filter.hasPrefix("session/"))
        #expect(panel.breadcrumbs.map(\.stratum) == [.system, .processes, .agents])

        // ⌘[ pops the chain in reverse, restoring each stratum's own state.
        #expect(panel.handleShortcut(try Self.key("[", .command)))
        #expect(panel.stratum == .agents && panel.breadcrumbs.count == 2)
        #expect(panel.handleShortcut(try Self.key("[", .command)))
        #expect(panel.stratum == .processes && panel.breadcrumbs.count == 1)
        #expect(panel.processController.state.peek().filter == "all")
        #expect(panel.processController.state.peek().selected == culprit.identity)
        #expect(panel.handleShortcut(try Self.key("[", .command)))
        #expect(panel.stratum == .system && panel.breadcrumbs.isEmpty && panel.selectedMetric == .cpu)
        // Nothing to pop on Z0: ⌘[ stays.
        #expect(panel.handleShortcut(try Self.key("[", .command)))
        #expect(panel.stratum == .system)

        // A new warning never switches the stratum and adds no banner: the `Z0 SYS` rail segment gains a dot (or
        // its strain readout) and speaks every warning. Clicking it is `L4`: Z0, INTERNAL, the most severe slot.
        #expect(panel.handleShortcut(try Self.key("2", .command)))
        #expect(panel.stratum == .processes)
        let warned = try Self.warningScreen()
        source.send(warned)
        try await waitUntil { panel.appliedData?.warnings.isEmpty == false }
        await host.engine.waitUntilIdle()
        #expect(panel.stratum == .processes)
        let nodes = host.engine.latestScene?.accessibilityNodes ?? []
        #expect(!nodes.contains { $0.identifier == "panel.warningBar" || $0.identifier == "panel.warnings" })
        let data = try #require(panel.appliedData)
        let sys = try #require(nodes.first { $0.identifier == PanelStratum.system.focusID })
        #expect(data.warnings.allSatisfy { sys.label?.contains($0.text) == true })
        #expect(data.hardwareAlerts.allSatisfy { sys.label?.contains($0.text) == true })
        let worst = try #require(data.mostSevereAlertSlot)
        #expect(data.hardwareAlerts.first?.fault == data.hardwareAlerts.map(\.fault).max())
        panel.setAnatomyMode(.implants, animated: false)
        try await press(host, PanelStratum.system.focusID)
        try await waitUntil { panel.stratum == .system }
        #expect(panel.selectedMetric == worst && panel.anatomyMode == .internal)
        #expect(panel.breadcrumbs.map(\.stratum) == [.processes])
        try await waitUntil { host.focusedID == PanelFocus.metric(worst).id }
        await host.engine.waitUntilIdle()
        let cause = try #require(host.engine.latestScene?.accessibilityNodes.first { $0.identifier == "inspector.cause" })
        #expect(data.alerts(for: worst).allSatisfy { cause.label?.contains($0.text) == true })
        #expect(panel.handleShortcut(try Self.key("[", .command)))
        #expect(panel.stratum == .processes && panel.breadcrumbs.isEmpty)

        // Without a breadcrumb ⌘[ steps up one stratum; manual switches start a new chain.
        #expect(panel.handleShortcut(try Self.key("3", .command)))
        #expect(panel.stratum == .agents && panel.breadcrumbs.isEmpty)
        panel.goBack()
        #expect(panel.stratum == .processes)
        panel.goBack()
        #expect(panel.stratum == .system)

        // ⌃Tab / ⌃⇧Tab cycle; ⌘, opens the settings window and leaves the panel as it is.
        #expect(panel.handleShortcut(try Self.key("\t", keyCode: 48, .control)))
        #expect(panel.stratum == .processes)
        #expect(panel.handleShortcut(try Self.key("\t", keyCode: 48, [.control, .shift])))
        #expect(panel.handleShortcut(try Self.key("\t", keyCode: 48, [.control, .shift])))
        #expect(panel.stratum == .agents && panel.appearance == .cydeck)
        #expect(!panel.handleShortcut(try Self.key("4", .command)))
        #expect(panel.handleShortcut(try Self.key("3", .command)))
        #expect(panel.stratum == .agents)
        #expect(panel.handleShortcut(try Self.key(",", .command)))
        #expect(settingsOpened == 1 && panel.stratum == .agents)
        // Bare keys and plain Tab are never captured.
        #expect(!panel.handleShortcut(try Self.key("1", [])))
        #expect(!panel.handleShortcut(try Self.key("\t", keyCode: 48, [])))
        #expect(!panel.handleShortcut(try Self.key("[", [])))
        #expect(panel.stratum == .agents)
    }

    /// The gear and `⌘,` ask the app for the settings window. DEM has no other shortcut to a screen.
    @Test func aThemeIsKeptAndDEMWalksNoStrata() async throws {
        let dir = try directory()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let model = AppModel(directory: dir, defaults: defaults)
        var settingsOpened = 0
        let panel = PanelHost(id: "dem-theme", model: model, theme: Theme(options: .init(reduceMotion: true)),
                              openSettings: { settingsOpened += 1 }, confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try PanelFixtures.screen())
        panel.open(on: nil)
        defer { panel.close() }
        panel.crt.snapOpen()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView)
        let rail = await host.engine.buildScene()
        #expect(!rail.accessibilityNodes.contains { $0.identifier == "stratum.history" })
        #expect(!rail.textRuns.contains { $0.text.contains("DEM") || $0.text.contains("HIS") })
        try await press(host, "panel.settings")
        try await waitUntil { settingsOpened == 1 }
        #expect(panel.appearance == .cydeck && panel.stratum == .system)
        panel.chooseAppearance(.dem)
        #expect(panel.stratum == .system && panel.appearance == .dem)
        #expect(defaults.string(forKey: "panelAppearance") == "dem")
        #expect(AppModel(directory: dir, defaults: defaults).screen.panelAppearance == .dem)
        // The numbers open the screens under the board (`HistoryPlinthTests`).
        #expect(!panel.handleShortcut(try Self.key("[", .command)))
        #expect(!panel.handleShortcut(try Self.key("\t", keyCode: 48, .control)))
        #expect(panel.stratum == .system && panel.appearance == .dem)
        #expect(await host.engine.buildScene().accessibilityNodes.compactMap(\.identifier) == DeusExBoardTests.identifiers)
        #expect(panel.handleShortcut(try Self.key(",", .command)))
        #expect(settingsOpened == 2)
        panel.chooseAppearance(.cydeck)
        #expect(panel.stratum == .system && panel.appearance == .cydeck)
        #expect(defaults.string(forKey: "panelAppearance") == "cydeck")
        #expect(await host.engine.buildScene().accessibilityNodes.contains { $0.identifier == "panel.header" })
    }

    // MARK: 3. HUD re-entry and the Z0 return

    @Test func hudExpandLandsOnZ0AndCollapseReturnsInOneTwelfthOfASecond() async throws {
        #expect(Motion.stratum == 0.24 && Motion.zReturn == 0.12)
        #expect(PanelTransitionChannel.stratum.duration == Motion.stratum)
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AppModel(directory: directory)
        let screen = try PanelFixtures.processScreen()
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        func make(_ id: String, reduceMotion: Bool) throws -> (PanelHost, SwiftalHostView) {
            let panel = PanelHost(id: id, model: model, theme: Theme(options: .init(reduceMotion: reduceMotion)), confirm: { _, _ in })
            panel.open(on: nil)
            panel.crt.snapOpen()
            panel.attachExposedContent(from: source.eraseToAnyPublisher())
            return (panel, try #require(panel.swiftalHostView))
        }
        let (fresh, freshHost) = try make("fresh", reduceMotion: true)
        defer { fresh.close() }
        await freshHost.engine.waitUntilIdle()
        let restTargets = await fresh.extractMorphTargets()
        // The no-scene fallback matches the live Z0 layout (header + Z-depth rail + mode bar).
        let fallback = MorphTargets.extract(from: nil, panelSize: fresh.size)
        #expect(abs(fallback.gaugeRect.y - restTargets.gaugeRect.y) <= 1, "\(fallback.gaugeRect) vs \(restTargets.gaugeRect)")

        let (panel, host) = try make("hud", reduceMotion: false)
        defer { panel.close() }
        await host.engine.waitUntilIdle()

        // Expand always lands on Z0 at its top, whatever was open before.
        for away in [PanelStratum.processes, .agents] {
            panel.selectStratum(away, animated: false)
            panel.prepareForHUDExpand()
            #expect(panel.stratum == .system && panel.breadcrumbs.isEmpty)
            #expect(panel.currentTransitions.stratumReveal == 1)
            #expect(await panel.extractMorphTargets() == restTargets, "\(away)")
            await host.engine.waitUntilIdle()
            #expect(host.engine.latestScene?.scrollRegions.map(\.id) == [PanelStratum.system.scrollRegion])
            #expect(panel.scrollOffset(for: .system) == 0)
        }

        // Collapse from Z0: immediate. From Z1 or Z2: a 0.12 s Z-return first, then the morph.
        var immediate = false
        panel.returnToSystemStratum { immediate = true }
        #expect(immediate)
        for away in [PanelStratum.processes, .agents] {
            panel.selectStratum(away, animated: false)
            try await waitUntil { !panel.isTransitionTaskRunning }
            var landed: (stratum: PanelStratum, reveal: Float, regions: [String], targets: MorphTargets)?
            let start = ContinuousClock.now
            var calls = 0
            panel.returnToSystemStratum {
                calls += 1
                let stratum = panel.stratum
                let reveal = panel.currentTransitions.stratumReveal
                let regions = host.engine.latestScene?.scrollRegions.map(\.id) ?? []
                Task { @MainActor in
                    landed = (stratum, reveal, regions, await panel.extractMorphTargets())
                }
            }
            #expect(landed == nil, "\(away) snapped")
            #expect(panel.stratum == .system)
            #expect(panel.currentTransitions.stratumReveal < 1)
            try await waitUntil { landed != nil }
            let elapsed = ContinuousClock.now - start
            #expect(elapsed >= .milliseconds(100) && elapsed < .milliseconds(600), "\(away) \(elapsed)")
            let result = try #require(landed)
            #expect(calls == 1)
            #expect(result.stratum == .system && result.reveal == 1)
            #expect(result.regions == [PanelStratum.system.scrollRegion], "\(away)")
            #expect(result.targets == restTargets, "\(away)")
        }

        // Reduce Motion snaps the return: the completion runs before `returnToSystemStratum` returns.
        let (still, _) = try make("still", reduceMotion: true)
        defer { still.close() }
        still.selectStratum(.agents)
        var snapped = false
        still.returnToSystemStratum { snapped = still.stratum == .system && still.currentTransitions.stratumReveal == 1 }
        #expect(snapped)

        // Menu-bar click / window reopen keeps the last stratum (only the HUD path resets to Z0).
        panel.selectStratum(.agents, animated: false)
        panel.close()
        panel.open(on: nil)
        panel.crt.snapOpen()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        #expect(panel.stratum == .agents)
        let reopened = try #require(panel.swiftalHostView)
        await reopened.engine.waitUntilIdle()
        #expect(reopened.engine.latestScene?.scrollRegions.map(\.id) == [PanelStratum.agents.scrollRegion])
    }

    // MARK: 4. Small screens

    @Test(arguments: ["en", "ko"], [CGFloat(320), 380])
    func everyStratumFitsSmallScreens(language: String, width: CGFloat) async throws {
        try await L10n.withLocale(language) {
            let screen = try Self.crowdedScreen()
            let tree = try #require(screen.tree)
            let agent = try #require(tree.nodes[400])
            for height: CGFloat in [760, 696, 616, 576] {
                var cases: [(String, SwiftalPanelState)] = PanelStratum.allCases.map { ("\($0)", state(screen, $0, width: width, height: height)) }
                var trace = state(screen, .processes, width: width, height: height)
                trace.processState.tab = .trace
                trace.processState.expanded = ["agents", agent.identity]
                trace.processState.selected = nil
                let rows = ProcessTreeRows(tree: tree, metric: .cpu, scale: ProcessScale(),
                                           filter: "all", expanded: trace.processState.expanded).items
                #expect(rows.count >= 32)
                cases.append(("TRACE×\(rows.count)", trace))
                var orphans = state(screen, .processes, width: width, height: height)
                orphans.processState.tab = .orphan
                cases.append(("ORPHAN×15", orphans))
                for (name, state) in cases {
                    let label = "\(language) \(Int(width))×\(Int(height)) \(name)"
                    let scene = await scene(state)
                    let viewport = scene.viewport
                    let nodes = scene.accessibilityNodes
                    // Fixed chrome: header, the full rail and the footer stay on screen.
                    let header = try #require(nodes.first { $0.identifier == "panel.header" }, "\(label)")
                    let quit = try #require(nodes.first { $0.identifier == "panel.quit" }, "\(label)")
                    let rail = nodes.filter { $0.identifier?.hasPrefix("stratum.") == true }
                    #expect(rail.count == PanelStratum.allCases.count, "\(label)")
                    for node in rail + [header, quit] {
                        #expect(node.frame.x >= 0 && node.frame.maxX <= viewport.width + 0.5, "\(label) \(node.identifier ?? "")")
                        #expect(node.frame.y >= 0 && node.frame.maxY <= viewport.height + 0.5, "\(label) \(node.identifier ?? "")")
                    }
                    // The one scrolling body sits between the rail and the footer.
                    let region = try #require(scene.scrollRegions.first, "\(label)")
                    #expect(scene.scrollRegions.count == 1)
                    let railBottom = rail.map(\.frame.maxY).max() ?? 0
                    #expect(region.viewport.y >= railBottom - 0.5, "\(label)")
                    #expect(region.viewport.maxY <= quit.frame.y + 0.5, "\(label)")
                    #expect(region.viewport.height >= 120, "\(label)")
                    // Nothing is clipped horizontally; every rail/header label fits its frame untruncated.
                    for node in nodes where node.focusID != nil {
                        #expect(node.frame.x >= -0.5 && node.frame.maxX <= viewport.width + 0.5, "\(label) \(node.identifier ?? "")")
                    }
                    for run in scene.textRuns {
                        #expect(run.frame.x >= -0.5 && run.frame.maxX <= viewport.width + 0.5, "\(label) \(run.text)")
                    }
                    for run in scene.textRuns where run.frame.maxY <= railBottom + 0.5 {
                        let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font)
                        #expect(measured.width <= run.frame.width + 1, "\(label) \(run.text)")
                    }
                    if name == "\(PanelStratum.system)" && height == 760 && state.data.warnings.isEmpty {
                        #expect(scene.scrollOverflow == 0, "\(label)")
                    }
                }
            }
            // `Z0` is zero-scroll at 760 pt without warnings.
            let calm = try PanelFixtures.processScreen()
            #expect(await scene(state(calm, .system, width: width)).scrollOverflow == 0, "\(language) \(Int(width))")
        }
    }

    // MARK: 5. Zero-layout parallax and 0-byte GPU retention across strata

    @Test func parallaxStaysOnTheGPUAndStrataCyclesRetainNoGPUMemory() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = try #require(PanelFixtures.screen().sample)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(directory: directory, defaults: defaults, lanes: .init(fast: { sample }, processes: { _ in .init() }))
        let panel = PanelHost(id: "strata-cycles", model: model, theme: Theme(), confirm: { _, _ in })
        defer { panel.close() }
        let screen = try Self.warningScreen()
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)

        try await parallaxReachesTheRemountedStage(panel, source)
        try await SharedGPUBaseline.exclusive { try await retainNoGPUMemoryOver100StrataCycles(panel, source, model) }
    }

    /// Parallax first applied on Z1 still reaches the Z0 anatomy stage once Z0 settles (no detached cutaway).
    private func parallaxReachesTheRemountedStage(_ panel: PanelHost,
                                                  _ source: CurrentValueSubject<ScreenSnapshot, Never>) async throws {
        panel.open(on: nil)
        panel.crt.snapOpen()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView)
        panel.selectStratum(.processes, animated: false)
        await host.engine.waitUntilIdle()
        let corner = CGPoint(x: panel.size.width, y: 0)
        let expected = PanelSpatial.parallaxOffset(pointer: corner, in: panel.size)
        _ = await panel.extractMorphTargets()
        await host.engine.waitUntilIdle()
        var passes = host.engine.layoutPassCount
        panel.pointerMoved(corner)
        #expect(host.camera(forViewport: PanelSpatial.viewportID)?.parallaxOffset == expected)
        await host.engine.waitUntilIdle()
        #expect(host.engine.layoutPassCount == passes)
        panel.selectStratum(.system)
        try await waitUntil { panel.currentTransitions.stratumReveal == 1 && !panel.isTransitionTaskRunning }
        try await waitUntil {
            PanelSpatial.parallaxViewports.allSatisfy { host.camera(forViewport: $0)?.parallaxOffset == expected }
        }
        // On a settled stratum the head moves the cameras only.
        await host.engine.waitUntilIdle()
        passes = host.engine.layoutPassCount
        panel.pointerMoved(CGPoint(x: 0, y: panel.size.height))
        panel.pointerMoved(corner)
        await host.engine.waitUntilIdle()
        #expect(host.engine.layoutPassCount == passes)
        panel.pointerMoved(nil)
        panel.close()
    }

    static func bytes(_ s: MetalResourceSnapshot) -> [Int] {
        [s.atlasBytes, s.intermediateTextureBytes, s.geometryBufferBytes, s.glyphBufferBytes, s.streamBufferBytes,
         s.depthTextureBytes, s.meshBufferBytes, s.activeRendererCount, s.atlasPageCount]
    }

    private func retainNoGPUMemoryOver100StrataCycles(_ panel: PanelHost,
                                                       _ source: CurrentValueSubject<ScreenSnapshot, Never>,
                                                       _ model: AppModel) async throws {
        let context = try SwiftalMetalContext.shared()
        try await waitUntil {
            let snapshot = await context.resourceSnapshot()
            return snapshot.activeRendererCount == 0 && snapshot.atlasBytes == 0
        }
        let baseline = await context.resourceSnapshot()
        let bodies = PanelStratum.allCases
        for cycle in 0..<100 {
            let body = bodies[cycle % bodies.count]
            // Exercise all three layouts independently of the last tab a previous test opened.
            // Write the in-memory signal only, leaving persisted preferences untouched.
            if body == .processes {
                let tabs = ProcessTab.allCases
                let tab = tabs[(cycle / bodies.count) % tabs.count]
                panel.processController.state.value = SwiftalProcessPanelState(tab: tab)
            }
            // Each cycle is a synchronous open/render/close burst on the main actor; yield between bursts so
            // timing-sensitive tests in parallel suites (hover dwell, transition polls) keep getting turns.
            try await Task.sleep(for: .milliseconds(20))
            weak var retired: SwiftalHostView?
            do {
                panel.open(on: nil)
                panel.crt.snapOpen()
                panel.attachExposedContent(from: source.eraseToAnyPublisher())
                let host = try #require(panel.swiftalHostView)
                retired = host
                panel.selectStratum(body, animated: false)
                let scene = await host.engine.buildScene()
                #expect(scene.scrollRegions.map(\.id) == [body.scrollRegion], "\(body)")
                _ = try await host.metalView.renderer.renderOffscreen(scene: scene, screenEffect: .off)
                let live = await host.resourceSnapshot()
                try #require(live.geometryBufferBytes > 0 && live.glyphBufferBytes > 0)
                // Stage 3+ CYDECK mounts the void-preserving Alt overload ghost (`overload.altFigure`) on z = -18.
                // Below Stage 3 (or with ghost excluded) CYDECK stays 0 meshes / 0 depth bytes.
                if OverloadCascade(PanelData(source.value).strain).stage >= 3 {
                    #expect(scene.meshes3D.map(\.id) == [AltOverloadGhostView.meshID], "\(body)")
                    #expect(live.meshBufferBytes > 0, "\(body)")
                } else {
                    #expect(scene.meshes3D.isEmpty && live.depthTextureBytes == 0, "\(body)")
                    let tableBytes = (scene.viewports3D.count + scene.spatialLayers.count) * 80
                    let trace = body == .processes && panel.processController.state.peek().tab == .trace
                    #expect(live.meshBufferBytes == (trace && tableBytes > 4096 ? tableBytes : 0), "\(body)")
                }
                if cycle.isMultiple(of: bodies.count) {
                    panel.selectStratum(.system, animated: false)
                    model.setPanelAppearance(.dem)
                    source.send(source.value)
                    let history = await host.engine.buildScene()
                    #expect(history.meshes3D.map(\.id) == DeusExBoardTests.meshes)
                    _ = try await host.metalView.renderer.renderOffscreen(scene: history, screenEffect: .off)
                    #expect(await host.resourceSnapshot().meshBufferBytes > 0)
                    model.setPanelAppearance(.cydeck)
                }
                panel.close()
            }
            // Every byte comes back; only the shared pipeline cache may warm up (it is never per panel).
            func released() async -> Bool {
                guard retired == nil else { return false }
                return Self.bytes(await context.resourceSnapshot()) == Self.bytes(baseline)
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while !(await released()), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            let finalSnapshot = await context.resourceSnapshot()
            let isReleased = await released()
            try #require(isReleased, "cycle \(cycle) \(body): \(finalSnapshot) vs \(baseline)")
        }
        let settled = await context.resourceSnapshot()
        #expect(settled.depthTextureBytes == 0 && settled.meshBufferBytes == 0 && settled.atlasBytes == 0)
        print("100 strata cycles; depth \(settled.depthTextureBytes) B, mesh \(settled.meshBufferBytes) B, "
              + "atlas \(settled.atlasBytes) B")
    }

    // MARK: 6. Localization across strata

    @Test(arguments: ["en", "ko"], [CGFloat(320), 380])
    func strataCopyIsLocalizedAndFits(language: String, width: CGFloat) async throws {
        let keys = ["stratum.system", "stratum.processes", "stratum.agents", "rail.warnings", "rail.back", "rail.help",
                    "rail.strain", "inspector.nominal", "glance.title", "glance.hint", "inspector.trace",
                    "inspector.traceLabel", "origin.agentJump", "agent.traceLabel"]
        for key in keys {
            let en = L10n.withLocale("en") { L10n.text(key) }
            let ko = L10n.withLocale("ko") { L10n.text(key) }
            #expect(en != key && ko != key && !en.isEmpty && !ko.isEmpty, "\(key)")
            #expect(en.components(separatedBy: "%@").count == ko.components(separatedBy: "%@").count, "\(key)")
        }
        try await L10n.withLocale(language) {
            let screen = try Self.warningScreen()
            for body in PanelStratum.allCases {
                let label = "\(language) \(Int(width)) \(body)"
                let scene = await scene(state(screen, body, width: width))
                let viewport = scene.viewport
                // Compact tags are language-neutral; full titles are spoken.
                for stratum in PanelStratum.allCases {
                    let node = try #require(scene.accessibilityNodes.first { $0.identifier == stratum.focusID })
                    #expect(node.label?.contains(stratum.title) == true, "\(label)")
                    #expect(scene.textRuns.contains { $0.text.contains(stratum.tag) }, "\(label) \(stratum.tag)")
                }
                // No banner anywhere: the `Z0 SYS` segment speaks the load readout and every warning instead.
                #expect(!scene.accessibilityNodes.contains { $0.identifier == "panel.warningBar" }, "\(label)")
                let sys = try #require(scene.accessibilityNodes.first { $0.identifier == PanelStratum.system.focusID })
                let data = PanelData(screen)
                #expect(sys.label?.contains(L10n.text("rail.strain", data.strain.score)) == true, "\(label)")
                #expect(data.warnings.allSatisfy { sys.label?.contains($0.text) == true }, "\(label)")
                // Jump hints (`PROC ⌘2`, `AGT ⌘3`, `‹ SYS`, `▸ PROC`) and `▸ Trace · 148%` chips are never truncated.
                let tracePrefix = "▸ " + L10n.text("plinth.trace") + " · "
                let tags = PanelStratum.allCases.map(\.tag)
                let hints = scene.textRuns.filter { run in
                    run.text.hasPrefix(tracePrefix) || tags.contains { run.text.hasPrefix($0) || run.text.dropFirst(2).hasPrefix($0) }
                }
                if body == .agents { #expect(hints.contains { $0.text.hasPrefix(tracePrefix) }, "\(label)") }
                for run in hints {
                    #expect(!run.text.hasSuffix("…"), "\(label) \(run.text)")
                    let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font)
                    #expect(measured.width <= run.frame.width + 1, "\(label) \(run.text)")
                }
                for run in scene.textRuns {
                    if language == "en" {
                        #expect(!run.text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }, "\(label) \(run.text)")
                    }
                    #expect(run.frame.x >= -0.5 && run.frame.maxX <= viewport.width + 0.5, "\(label) \(run.text)")
                }
            }
        }
    }
}

extension StrataNavigationTests {
    /// Writes the six strata review snapshots (2×, real `SwiftalMainPanelView`) when
    /// `CYDECK_STRATA_SNAPSHOTS=<directory>` is set; skipped otherwise.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_STRATA_SNAPSHOTS"] != nil))
    func renderStrataSnapshots() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["CYDECK_STRATA_SNAPSHOTS"])
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ name: String, _ state: SwiftalPanelState, offset: Float = 0) async throws {
            let image = try await PanelFixtures.renderPanel(state, offset: offset, scale: 2)
            #expect(image.width == Int(state.size.width * 2) && image.height == Int(state.size.height * 2))
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent(name), options: .atomic)
            print(directory.appendingPathComponent(name).path)
        }
        try await L10n.withLocale("en") {
            let calm = try PanelFixtures.processScreen()
            try await write("01_z0_sys_internal.png", state(calm, .system))
            var implants = state(calm, .system)
            implants.anatomyMode = .implants
            implants.implantBlend = 1
            implants.selectedImplant = .dock
            try await write("02_z0_sys_implants.png", implants)
            // TRACE with the culprit revealed, scrolled so its origin inspector (and the L2 chip) is in view.
            let warned = try Self.warningScreen()
            let trace = state(warned, .processes)
            let traceScene = await scene(trace)
            let chip = try #require(traceScene.accessibilityNodes.first { $0.identifier == "process.originAgent" })
            let region = try #require(traceScene.scrollRegions.first)
            let offset = min(region.maxOffset.y, max(0, chip.frame.maxY + 12 - region.viewport.maxY))
            try await write("03_z1_proc_trace.png", trace, offset: offset)
            try await write("04_z2_agt_origin.png", state(calm, .agents))
        }
        try await L10n.withLocale("ko") {
            try await write("06_z0_sys_ko_320.png", state(try PanelFixtures.processScreen(), .system, width: 320))
        }
    }
}

/// Serializes the tests that compare the shared `SwiftalMetalContext` against an idle baseline, so two 100-cycle
/// runs in parallel suites never hold each other's renderers alive.
@MainActor
enum SharedGPUBaseline {
    private static var held = false

    static func exclusive(_ body: () async throws -> Void) async throws {
        while held { try await Task.sleep(for: .milliseconds(10)) }
        held = true
        defer { held = false }
        // A momentary zero between parallel suites opening their windows is not an idle
        // baseline. Let pending main-actor work run before measuring the shared context.
        let context = try SwiftalMetalContext.shared()
        var idleSince = ContinuousClock.now
        do {
            try await waitUntil(seconds: 15) {
                if await context.resourceSnapshot().activeRendererCount != 0 { idleSince = .now }
                return ContinuousClock.now - idleSince >= .milliseconds(100)
            }
        } catch {
            // What a renderer shows leads to the test that left it open. Swiftal has no API for this.
            let scenes = (Mirror(reflecting: context).descendant("views") as? [Any] ?? []).compactMap {
                Mirror(reflecting: $0).descendant("core", "some", "input", "scene", "some") as? RenderScene
            }
            Issue.record("Still open: \(scenes.map { "\($0.viewport) \($0.accessibilityNodes.prefix(3).compactMap(\.identifier))" })")
            throw error
        }
        try await body()
    }
}

// MARK: 7. Diegetic load while the hardware cutaway is hidden (A1)

extension StrataNavigationTests {
    private func deckState(_ screen: ScreenSnapshot, _ body: PanelStratum, width: CGFloat,
                           options: DisplayOptions = .init()) -> SwiftalPanelState {
        var s = state(screen, body, width: width)
        s.standalone = true
        s.theme = Theme(options: options)
        return s
    }

    /// `OVR 96`, `SYS 84` and `SYS 100` fit the narrowest `Z0` segment untruncated in EN and KO at 320 and 380 pt;
    /// off `Z0` the deck carries the load (crimson rim, corner embers, rim crackle, rail pulse, hot grid) with zero
    /// layout shift; Reduce Motion keeps only the static color and number, Increase Contrast only crisp borders.
    @Test(arguments: ["en", "ko"], [CGFloat(320), 380])
    func overloadReadoutFitsAndTheDeckCarriesTheLoadOffZ0(language: String, width: CGFloat) async throws {
        try await L10n.withLocale(language) {
            let label = "\(language) \(Int(width))"
            let measure = CoreTextMeasurer.shared
            for back in [false, true] {
                let layout = SwiftalMainPanelView.RailLayout(width: Float(width - 2 * S.panelInset), back: back)
                let segment = layout.segments[PanelStratum.system.index]
                for (load, score) in [(DeckLoad.overload, 84), (.cyberpsychosis, 96), (.cyberpsychosis, 100)] {
                    let tag = load.railTag(.system)
                    let readout = try #require(load.readout(score: score))
                    let badge = SwiftalMainPanelView.railBadgeWidth(readout, readout: true)
                    let tagFrame = SwiftalMainPanelView.RailLayout.tagRect(segment, trailing: badge)
                    #expect(tagFrame.x >= segment.x && tagFrame.maxX <= segment.maxX - 3 - badge + 0.01)
                    #expect(measure.measure(tag, font: SwiftalMainPanelView.railTagFont).width <= tagFrame.width,
                            "\(label) \(tag) \(readout)")
                    #expect(measure.measure(readout, font: SwiftalMainPanelView.railBadgeFont).width <= badge - 2,
                            "\(label) \(readout)")
                }
            }
            #expect(DeckLoad(score: 84, worst: .warning).readout(score: 84) == "84")
            #expect(DeckLoad(score: 96, worst: .none).railTag(.system) == "OVR")
            #expect(DeckLoad(score: 52, worst: .critical) == .overload && DeckLoad(score: 64, worst: .none) == .elevated)
            #expect(DeckLoad(score: 30, worst: .none).readout(score: 30) == nil)

            let cyber = try PanelFixtures.cyberpsychosisScreen()
            let data = PanelData(cyber)
            try #require(data.deckLoad == .cyberpsychosis && OverloadCascade(data.strain).stage == 4)
            let score = "\(data.strain.score)"
            let z0 = await scene(deckState(cyber, .system, width: width))
            let z1 = await scene(deckState(cyber, .processes, width: width))
            let crimson = SwiftalBezelFrame.criticalRim
            func sysRect(_ scene: RenderScene) throws -> Rect2D {
                try #require(scene.accessibilityNodes.first { $0.identifier == PanelStratum.system.focusID }).frame
            }
            func inside(_ r: Rect2D, _ box: Rect2D) -> Bool {
                r.x >= box.x - 0.5 && r.maxX <= box.maxX + 0.5 && r.y >= box.y - 0.5 && r.maxY <= box.maxY + 0.5
            }
            func pulses(_ scene: RenderScene) -> Int {
                scene.primitives.filter { $0.effect?.kind == .pulse && $0.fill == crimson.opacity(0.32) }.count
            }
            func cornerEmbers(_ scene: RenderScene) -> Int {
                scene.primitives.filter { $0.effect?.kind == .ember && $0.fill == crimson }.count
            }
            func rimArcs(_ scene: RenderScene) -> Int {
                scene.primitives.filter { $0.effect?.kind == .arc && $0.frame.maxY <= 8 }.count
            }
            func gridInk(_ scene: RenderScene) -> ColorRGBA? {
                scene.primitives.first { $0.effect?.kind == .grid }?.fill
            }
            for (name, scene) in [("Z0", z0), ("Z1", z1)] {
                // `OVR <score>`: both runs inside the `Z0` segment, untruncated, measured to fit their frames.
                let sys = try sysRect(scene)
                for text in ["OVR", score] {
                    let run = try #require(scene.textRuns.first { $0.text == text && inside($0.frame, sys) }, "\(label) \(name) \(text)")
                    #expect(measure.measure(run.text, font: run.font).width <= run.frame.width + 1, "\(label) \(name) \(text)")
                }
                #expect(!scene.textRuns.contains { $0.text.hasPrefix("SYS") && inside($0.frame, sys) }, "\(label) \(name)")
                // Crimson rim and the four corner L-bracket embers on every stratum (stage 4 cascade).
                #expect(scene.primitives.contains { $0.kind == .roundedRect && $0.borderColor == crimson
                    && $0.frame.width == Float(width) }, "\(label) \(name)")
                #expect(cornerEmbers(scene) == 4 && rimArcs(scene) == 3, "\(label) \(name)")
            }
            // The heartbeat pulse and the hot grid appear only while the cutaway is hidden.
            #expect(pulses(z0) == 0 && pulses(z1) == 1, "\(label)")
            let cool = try #require(gridInk(z0)), hot = try #require(gridInk(z1))
            #expect(cool.r == Ink.cyan.rgba.r && cool.g == Ink.cyan.rgba.g && cool.b == Ink.cyan.rgba.b, "\(label)")
            let deep = DeckLoad.heatInk(1)
            #expect(hot.r == deep.r && hot.g == deep.g && hot.b == deep.b && hot.a > cool.a && hot.a < 0.1, "\(label)")

            // 0 pt layout shift: every rail target and every Z1 row keeps its frame between calm and overload.
            var calm = cyber
            calm.sample = try PanelFixtures.screen().sample
            let calmZ1 = await scene(deckState(calm, .processes, width: width))
            // (The footer status text is sized to its own words, "Normal" vs "Overload", and is not compared.)
            let fixed: Set<String> = ["panel.header", "panel.settings", "panel.pin", "panel.close", "panel.githubStar", "panel.quit"]
            func frames(_ scene: RenderScene) -> [String: Rect2D] {
                Dictionary(scene.accessibilityNodes.compactMap { node in
                    node.identifier.flatMap { $0.hasPrefix("stratum.") || $0.hasPrefix("process.") || fixed.contains($0)
                        ? ($0, node.frame) : nil }
                }, uniquingKeysWith: { a, _ in a })
            }
            let calmFrames = frames(calmZ1), hotFrames = frames(z1)
            #expect(calmFrames.count > 10 && calmFrames == hotFrames,
                    "\(label) \(calmFrames.filter { hotFrames[$0.key] != $0.value }.keys.sorted())")

            // Reduce Motion: no sparks, bolts, pulse or vignette; the static crimson color and the number stay.
            let reduced = await scene(deckState(cyber, .processes, width: width, options: .init(reduceMotion: true)))
            #expect(cornerEmbers(reduced) == 0 && rimArcs(reduced) == 0 && pulses(reduced) == 0, "\(label)")
            #expect(!reduced.primitives.contains { $0.effect?.kind == .arc }, "\(label)")
            #expect(reduced.primitives.contains { $0.borderColor == crimson }, "\(label)")
            #expect(reduced.textRuns.contains { $0.text == score } && gridInk(reduced)?.r == deep.r, "\(label)")
            let reducedCRT = CRTScreenEffect.panel(options: .init(reduceMotion: true), launching: false, overdrive: true,
                                                   strain: data.strain)
            #expect(reducedCRT.furyVignette == 0 && reducedCRT.blackwall == 0, "\(label)")

            // Increase Contrast: zero glow, vignette, embers or bolts; the readout badge has a crisp 2 pt border.
            let contrast = await scene(deckState(cyber, .processes, width: width, options: .init(increaseContrast: true)))
            #expect(!contrast.primitives.contains { [.ember, .arc, .pulse, .grid, .shimmer].contains($0.effect?.kind) }, "\(label)")
            let sys = try sysRect(contrast)
            #expect(contrast.primitives.contains { $0.borderWidth == 2 && $0.fill == crimson && inside($0.frame, sys) }, "\(label)")
            #expect(contrast.textRuns.contains { $0.text == score && inside($0.frame, sys) }, "\(label)")
            let contrastCRT = CRTScreenEffect.panel(options: .init(increaseContrast: true), launching: false, overdrive: true,
                                                    strain: data.strain)
            #expect(contrastCRT.furyVignette == 0 && contrastCRT.blackwall == 0, "\(label)")
        }
    }

    /// Crowded rail matrix: Back on/off × culprit on/off × orphan counts 2, 15, 100, 1000 at 320 pt and 380 pt.
    /// Water-filling gives `PROC` room from `SYS` and `AGT` so every tag fits untruncated, `tag`, `dot` and `badge`
    /// stay strictly disjoint, counts ≥ 100 cap visually at `▲99+`, and VoiceOver keeps the exact full orphan count.
    @Test(arguments: [CGFloat(320), 380])
    func crowdedRailFitsBackCulpritAndMultiDigitOrphansWithoutOverlap(width: CGFloat) async throws {
        let measure = CoreTextMeasurer.shared
        let contentWidth = Float(width - 2 * S.panelInset)
        for back in [false, true] {
            for culprit in [false, true] {
                for orphans in [2, 15, 100, 1000] {
                    let badges = SwiftalMainPanelView.RailBadges(
                        load: .cyberpsychosis, score: 100, orphans: orphans, culprit: culprit, agents: 3
                    )
                    let expectedBadge = orphans > 99 ? "▲99+" : "▲\(orphans)"
                    let procBadge = try #require(SwiftalMainPanelView.railBadge(.processes, badges))
                    #expect(procBadge.text == expectedBadge)
                    let spoken = L10n.withLocale("en") { badges.label(.processes) }
                    #expect(spoken.contains("\(orphans)"), "VoiceOver must keep full count \(orphans): \(spoken)")

                    let layout = SwiftalMainPanelView.RailLayout(width: contentWidth, back: back, badges: badges)
                    #expect(layout.settings.maxX <= contentWidth + 0.01)
                    #expect(layout.crt.maxX < layout.settings.x)
                    #expect((layout.segments.last?.maxX ?? 0) < layout.crt.x)
                    if let backRect = layout.back {
                        #expect(backRect.maxX < (layout.segments.first?.x ?? 0))
                    }

                    for stratum in PanelStratum.allCases {
                        let seg = layout.segments[stratum.index]
                        let parts = SwiftalMainPanelView.RailLayout.parts(for: stratum, in: seg, badges: badges)
                        let tagText = SwiftalMainPanelView.railTag(stratum, badges)
                        let tagMeasured = measure.measure(tagText, font: SwiftalMainPanelView.railTagFont).width
                        #expect(parts.tag.x >= seg.x && parts.tag.maxX <= seg.maxX,
                                "\(Int(width)) back=\(back) culprit=\(culprit) orphans=\(orphans) \(stratum)")
                        #expect(tagMeasured <= parts.tag.width + 0.5,
                                "\(Int(width)) back=\(back) culprit=\(culprit) orphans=\(orphans) \(stratum): '\(tagText)' needs \(tagMeasured) of \(parts.tag.width)")
                        if let badge = SwiftalMainPanelView.railBadge(stratum, badges), let box = parts.badge {
                            #expect(box.x >= seg.x && box.maxX <= seg.maxX)
                            let font = stratum == .system ? SwiftalMainPanelView.railBadgeFont : .caption
                            #expect(measure.measure(badge.text, font: font).width <= box.width + 0.5,
                                    "\(Int(width)) \(stratum) badge '\(badge.text)'")
                            #expect(parts.tag.maxX <= box.x + 0.01,
                                    "\(Int(width)) \(stratum) tag \(parts.tag) overlaps badge \(box)")
                            if let dot = parts.dot {
                                #expect(parts.tag.maxX < dot.x && dot.maxX < box.x,
                                        "\(Int(width)) PROC tag \(parts.tag), dot \(dot), badge \(box) must be strictly disjoint")
                            }
                        } else if let dot = parts.dot {
                            #expect(parts.tag.maxX < dot.x && dot.maxX <= seg.maxX)
                        }
                    }
                }
            }
        }

        // Render-scene verification on the real crowded fixture with Back, culprit dot and 15 orphans active together.
        try await L10n.withLocale("en") {
            var crowded = try PanelFixtures.processScreen()
            crowded.orphans = try Self.crowdedScreen().orphans
            var panelState = state(crowded, .processes, width: width)
            panelState.canGoBack = true
            let rendered = await scene(panelState)
            let procNode = try #require(rendered.accessibilityNodes.first { $0.identifier == PanelStratum.processes.focusID })
            let procTag = try #require(rendered.textRuns.first { $0.text == "PROC" && $0.frame.minX >= procNode.frame.minX - 0.5 && $0.frame.maxX <= procNode.frame.maxX + 0.5 })
            let procBadge = try #require(rendered.textRuns.first { $0.text == "▲15" && $0.frame.minX >= procNode.frame.minX - 0.5 && $0.frame.maxX <= procNode.frame.maxX + 0.5 })
            let culpritDot = try #require(rendered.primitives.first {
                $0.kind == .circle && $0.fill == Ink.magenta.rgba
                    && $0.frame.minX >= procNode.frame.minX && $0.frame.maxX <= procNode.frame.maxX
                    && $0.frame.minY >= procNode.frame.minY && $0.frame.maxY <= procNode.frame.maxY
            })
            #expect(measure.measure(procTag.text, font: procTag.font).width <= procTag.frame.width + 0.5)
            #expect(measure.measure(procBadge.text, font: procBadge.font).width <= procBadge.frame.width + 0.5)
            #expect(procTag.frame.maxX < culpritDot.frame.minX && culpritDot.frame.maxX < procBadge.frame.minX)
        }
    }
}
