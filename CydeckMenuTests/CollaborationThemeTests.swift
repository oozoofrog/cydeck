import AppKit
import Combine
import CydeckCore
import Foundation
import ImageIO
import Swiftal
import Testing
import UniformTypeIdentifiers
@testable import CydeckMenu

@MainActor
struct CollaborationThemeTests {
    private static let now = Date(timeIntervalSince1970: 1_766_000_000)

    private func makePeer(
        id: UUID = UUID(),
        clientName: String,
        target: AgentTarget? = nil,
        verified: Bool = true,
        parentVerified: Bool = true,
        phase: LinkPhase = .connected,
        evidence: LinkEvidence = .healthy,
        pathMatch: IdentityMatch = .same,
        buildMatch: IdentityMatch = .same,
        lastSeenAt: Date = CollaborationThemeTests.now,
        lastReplyAt: Date? = CollaborationThemeTests.now
    ) -> PeerLink {
        PeerLink(
            peerID: id,
            server: verified ? ProcessKey(pid: 4100, startToken: "1001") : nil,
            parent: verified && parentVerified ? ProcessKey(pid: 4000, startToken: "900") : nil,
            clientName: clientName,
            clientVersion: "1.0.0",
            protocolVersion: "2025-06-18",
            managed: true,
            phase: phase,
            evidence: evidence,
            pathMatch: pathMatch,
            buildMatch: buildMatch,
            connectedAt: Self.now.addingTimeInterval(-60),
            lastSeenAt: lastSeenAt,
            lastToolCallAt: lastReplyAt,
            reverseReplyAt: nil,
            target: target?.rawValue,
            lastReplyAt: lastReplyAt
        )
    }

    private func makeSnapshot(
        bootID: String = "boot-phase2",
        peers: [PeerLink] = [],
        activePeerCount: Int? = nil,
        omittedPeers: Int = 0,
        impulses: [CollaborationImpulse] = [],
        registryAvailable: Bool = true,
        scanComplete: Bool = true
    ) -> CollaborationSnapshot {
        CollaborationSnapshot(
            bootID: bootID,
            peers: peers,
            activePeerCount: activePeerCount ?? peers.count(where: \.isActive),
            omittedPeers: omittedPeers,
            impulses: impulses,
            omittedImpulses: 0,
            targets: [],
            registryAvailable: registryAvailable,
            scanComplete: scanComplete
        )
    }

    private func savePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
    }

    // MARK: - 1. Exhaustive Theme Contract & Static Routing

    @Test func everyPanelAppearanceResolvesConcreteCollaborationThemeAndStaticRouting() {
        let peerA = makePeer(clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy)
        let snap = makeSnapshot(peers: [peerA])
        let summary = CollaborationLinkSummary(snapshot: snap)
        let cue = CollaborationCue(peerID: peerA.peerID, target: .claudeCode, exchange: .mutualHealthCheck,
                                   count: 2, startTime: 10.0, pinnedWeight: 0.85)
        let last = CollaborationExchangeSummary(peerID: peerA.peerID, target: .claudeCode,
                                                exchange: .mutualHealthCheck, count: 2)
        let batch = CollaborationCueBatch(railCue: cue, rowCues: [.claudeCode: cue], peerCues: [peerA.peerID: cue],
                                          lastExchange: last)

        for appearance in PanelAppearance.allCases {
            let theme = appearance.collaboration
            let persistent = theme.persistent(summary)
            let motion = theme.exchange(batch)
            let still = theme.still(summary, last: last)
            #expect(persistent.appearance == appearance && !persistent.isStatic)
            #expect(motion.appearance == appearance)
            #expect(still.appearance == appearance && still.isStatic && still.lastExchange == last)

            // Animated mode routes to persistent + exchange.
            let active = CollaborationPresentation(appearance: appearance, summary: summary, cues: batch,
                                                   options: DisplayOptions())
            #expect(!active.isStatic && active.motion != nil)

            // Every static condition MUST route strictly to `still(_:last:)` with nil motion, zero glow, zero shadow.
            let staticOptions: [DisplayOptions] = [
                .init(lowPower: true),
                .init(reduceMotion: true),
                .init(increaseContrast: true),
                .init(load: .stasis),
                .init(reduceMotion: true, increaseContrast: true, load: .stasis, lowPower: true),
            ]
            for options in staticOptions {
                let presentation = CollaborationPresentation(appearance: appearance, summary: summary, cues: batch,
                                                             options: options)
                #expect(presentation.isStatic, "\(appearance) \(options)")
                #expect(presentation.motion == nil, "\(appearance) \(options) must allocate no motion drawing")
                #expect(presentation.status.isStatic && presentation.status.lastExchange == last)

                var out = PrimitiveEmitter(bounds: Rect2D(width: 224, height: 24))
                let ctx = CollaborationDrawContext(contrast: options.increaseContrast, lowPower: options.lowPower,
                                                   reduceMotion: options.reduceMotion, still: true)
                presentation.status.drawRail(&out, Rect2D(x: 0, y: 0, width: 14, height: 10), ctx)
                presentation.status.drawChamberBadge(&out, Rect2D(x: 20, y: 2, width: 24, height: 10), ctx)
                presentation.status.drawRow(&out, Rect2D(x: 50, y: 2, width: 17, height: 6), .claudeCode, ctx)
                #expect(!out.primitives.isEmpty, "\(appearance) static drawing must emit concrete primitives")
                #expect(!out.primitives.contains { $0.kind == .shadow }, "\(appearance) static emitted shadow")
                #expect(!out.primitives.contains { $0.glowRadius > 0 }, "\(appearance) static emitted glowRadius > 0")
                #expect(!out.primitives.contains { $0.effect != nil }, "\(appearance) static emitted GPU effect")
            }
        }
    }

    @Test func demRunawayInLowPowerStillRoutesCollaborationToStatic() throws {
        var screen = try PanelFixtures.cyberpsychosisScreen()
        screen.panelAppearance = .dem
        let peer = makePeer(clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy)
        screen.collaboration = makeSnapshot(peers: [peer])
        let cue = CollaborationCue(peerID: peer.peerID, target: .claudeCode, exchange: .mutualHealthCheck,
                                   count: 1, startTime: 5.0)
        var options = DisplayOptions(lowPower: true)
        options.load = .stasis
        var state = SwiftalPanelState(
            data: PanelData(screen),
            theme: Theme(options: options),
            size: CGSize(width: 380, height: HistoryPlinth.panelHeight),
            pinnedPhase: nil,
            language: .en
        )
        state.historyPlinth = HistoryPlinthState(screen: .agents)
        state.collaborationCues = CollaborationCueBatch(
            railCue: cue, rowCues: [.claudeCode: cue], peerCues: [peer.peerID: cue],
            lastExchange: CollaborationExchangeSummary(peerID: peer.peerID, target: .claudeCode, exchange: .mutualHealthCheck, count: 1)
        )
        let scene = SwiftalEngine(
            root: SwiftalMainPanelView(state: state, streams: .init(screen)),
            viewport: .init(width: 380, height: Float(HistoryPlinth.panelHeight))
        ).buildSceneSync()
        let railY = HistoryPlinth.boardTop + HistoryPlinth.railTop
        let plinthPrims = scene.primitives.filter { $0.frame.y >= railY - 1 }
        #expect(!plinthPrims.contains { $0.kind == .shadow })
        #expect(!plinthPrims.contains { $0.glowRadius > 0 })
        #expect(!plinthPrims.contains { $0.effect != nil }, "DEM Low Power collaboration must emit zero GPU effects even during runaway")
    }

    // MARK: - 2. Bounded 600 ms Cue Tracker Discipline

    @Test func cueTrackerSeedsWithoutReplayEnforcesFourSecondAgeAndSingleSixHundredMsWindow() {
        let peerA = makePeer(clientName: "claude-code", target: .claudeCode)
        let peerB = makePeer(clientName: "codex", target: .codex)
        let second: UInt64 = 1_000_000_000
        var tracker = CollaborationCueTracker()

        // 1) First attach seeds high-water marks and NEVER replays historical impulses.
        let initial = makeSnapshot(
            bootID: "boot-1",
            peers: [peerA, peerB],
            impulses: [CollaborationImpulse(peerID: peerA.peerID, sequence: 5, uptimeNS: 10 * second, exchange: .handshake)]
        )
        let seeded = tracker.ingest(initial, nowUptimeNS: 11 * second, gpuNow: 100.0, animated: true)
        #expect(!seeded.acceptedNewCue)
        #expect(!seeded.batch.hasActiveCues)
        #expect(seeded.batch.lastExchange?.exchange == .handshake)
        #expect(tracker.highWater[peerA.peerID] == 5)

        // 2) Repeated snapshot with same sequence emits nothing.
        let repeatPass = tracker.ingest(initial, nowUptimeNS: 12 * second, gpuNow: 100.2, animated: true)
        #expect(!repeatPass.acceptedNewCue && !repeatPass.batch.hasActiveCues)

        // 3) Expired (> 4 s) and negative-age (`uptimeNS > nowUptimeNS`) impulses are skipped.
        let badAge = makeSnapshot(
            bootID: "boot-1",
            peers: [peerA, peerB],
            impulses: [
                CollaborationImpulse(peerID: peerA.peerID, sequence: 6, uptimeNS: 10 * second, exchange: .inboundRequest(.tool)),
                CollaborationImpulse(peerID: peerB.peerID, sequence: 1, uptimeNS: 25 * second, exchange: .outboundTelemetry(.tool))
            ]
        )
        let skipped = tracker.ingest(badAge, nowUptimeNS: 20 * second, gpuNow: 101.0, animated: true)
        #expect(!skipped.acceptedNewCue && !skipped.batch.hasActiveCues)

        // 4) Fresh unseen impulse within 4 s creates ONE 600 ms GPU-clock cue.
        let fresh = makeSnapshot(
            bootID: "boot-1",
            peers: [peerA, peerB],
            impulses: [
                CollaborationImpulse(peerID: peerA.peerID, sequence: 7, uptimeNS: 19 * second, exchange: .mutualHealthCheck, count: 2),
                CollaborationImpulse(peerID: peerB.peerID, sequence: 2, uptimeNS: 19 * second, exchange: .inboundRequest(.tool), count: 3)
            ]
        )
        let accepted = tracker.ingest(fresh, nowUptimeNS: 20 * second, gpuNow: 102.0, animated: true)
        #expect(accepted.acceptedNewCue)
        #expect(accepted.batch.railCue?.peerID == peerA.peerID, "mutualHealthCheck outranks ordinary traffic on rail")
        #expect(accepted.batch.railCue?.startTime == 102.0 && accepted.batch.railCue?.duration == 0.6)
        #expect(accepted.batch.rowCues[.claudeCode]?.exchange == .mutualHealthCheck)
        #expect(accepted.batch.rowCues[.codex]?.exchange == .inboundRequest(.tool))

        // 5) Repeated snapshot during window NEVER restarts startTime.
        let midWindow = tracker.ingest(fresh, nowUptimeNS: 20 * second + 200_000_000, gpuNow: 102.2, animated: true)
        #expect(!midWindow.acceptedNewCue)
        #expect(midWindow.batch.railCue?.startTime == 102.0)

        // 6) Priority upgrade: fault outranks lifecycle and health check.
        let fault = makeSnapshot(
            bootID: "boot-1",
            peers: [peerA, peerB],
            impulses: [CollaborationImpulse(peerID: peerB.peerID, sequence: 3, uptimeNS: 20 * second, exchange: .degradedFault(.outputFailed))]
        )
        let upgraded = tracker.ingest(fault, nowUptimeNS: 20 * second + 250_000_000, gpuNow: 102.25, animated: true)
        #expect(upgraded.acceptedNewCue)
        #expect(upgraded.batch.railCue?.exchange == .degradedFault(.outputFailed))

        // 7) Linear decay weight math & expiry after 600 ms.
        #expect(abs(CollaborationCue.weight(elapsed: 0.0) - 1.0) < 0.001)
        #expect(abs(CollaborationCue.weight(elapsed: 0.3) - 0.5) < 0.001)
        #expect(CollaborationCue.weight(elapsed: 0.6) == 0)
        #expect(CollaborationCue.weight(elapsed: 1.0) == 0)
        #expect(tracker.batch(at: 103.0, peers: [peerA, peerB]).railCue == nil)

        // 8) Boot mismatch re-seeds without replaying.
        let reboot = makeSnapshot(
            bootID: "boot-2",
            peers: [peerA],
            impulses: [CollaborationImpulse(peerID: peerA.peerID, sequence: 1, uptimeNS: 1 * second, exchange: .handshake)]
        )
        let afterBoot = tracker.ingest(reboot, nowUptimeNS: 2 * second, gpuNow: 105.0, animated: true)
        #expect(!afterBoot.acceptedNewCue && !afterBoot.batch.hasActiveCues)
        #expect(tracker.bootID == "boot-2")
    }

    // MARK: - 3. MenuInstance Lifecycle & AppModel Core Reducer Wiring

    @Test func appModelWritesMenuInstanceOnStartRemovesOnShutdownAndReducesPeers() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-phase2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ActivityStore(directory: dir)
        let peerID = UUID()
        let fakeServerPID: Int32 = 42424
        let bootID = Alerts.bootID()
        var presence = ActivityStore.Presence(
            name: "custom-mcp",
            pid: fakeServerPID,
            client: "custom-mcp",
            connectedAt: Self.now,
            lastSeen: Self.now,
            startToken: "777"
        )
        presence.schema = ActivityStore.Presence.schemaVersion
        presence.peerID = peerID.uuidString
        presence.bootID = bootID
        presence.protocolVersion = "2025-06-18"
        presence.serverBuildID = "cli-build-old"
        presence.phase = .connected
        presence.evidence = .healthy
        presence.lastSeenAt = Self.now
        presence.lastReplyAt = Self.now
        presence.lastReplyUptimeNS = Proc.nowNs()
        #expect(store.writePeer(presence))

        let probe = ProcessProbe(
            bootID: bootID,
            uid: geteuid(),
            observe: { pid in
                if pid == fakeServerPID { return .running(start: 777, uid: geteuid()) }
                return Proc.observe(pid)
            },
            path: { pid in
                if pid == fakeServerPID { return "/Applications/Cydeck.app/Contents/MacOS/cydeck" }
                return Proc.path(pid)
            }
        )

        let model = AppModel(
            directory: dir,
            lanes: .init(fast: { try! PanelFixtures.screen().sample! }, processes: { _ in .init() }),
            ticks: false,
            peerProbe: { probe },
            siblingCLIBuildID: "cli-build-new"
        )

        // MenuInstance written once at startup.
        let startedStatus = MenuInstance.status(home: dir)
        #expect(startedStatus.state == .verified)
        #expect(startedStatus.instance?.pid == getpid())
        #expect(startedStatus.instance?.collectorRole == "history")

        // Wait for single-flight activity refresh to reduce the peer with siblingCLIBuildID.
        try await waitUntil { model.screen.collaboration.peers.contains { $0.peerID == peerID } }
        let peer = try #require(model.screen.collaboration.peers.first { $0.peerID == peerID })
        #expect(peer.clientName == "custom-mcp")
        #expect(peer.buildMatch == .different, "must compare against siblingCLIBuildID")
        #expect(model.screen.collaboration.activePeerCount == 1)

        let summary = PanelData(model.screen).collaboration
        #expect(summary.hasBuildMismatch && summary.unknownClients.count == 1)
        #expect(summary.unknownClients[0].name == "custom-mcp")

        // Clean removal on shutdown.
        model.shutdown()
        let stoppedStatus = MenuInstance.status(home: dir)
        #expect(stoppedStatus.state == .unknown && stoppedStatus.instance == nil)
    }

    // MARK: - 4. Layout-Only Equality & Zero-Rebuild Discipline

    @Test func volatileCollaborationTimestampsAndImpulsesCauseZeroRootRebuildsOrLayoutPasses() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-phase2-layout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .cydeck
        let peerID = UUID()
        let p1 = makePeer(id: peerID, clientName: "claude-code", target: .claudeCode, lastSeenAt: Self.now, lastReplyAt: Self.now)
        screen.collaboration = makeSnapshot(
            peers: [p1],
            impulses: [CollaborationImpulse(peerID: peerID, sequence: 1, uptimeNS: 1_000_000_000, exchange: .inboundRequest(.tool))]
        )

        let size = CGSize(width: 380, height: S.panelHeight)
        let state1 = SwiftalPanelState(data: PanelData(screen), size: size, stratum: .system)

        // Advance volatile timestamps, sequences, impulses, and recentCalls (while on Z0 SYS).
        var screen2 = screen
        let p2 = makePeer(id: peerID, clientName: "claude-code", target: .claudeCode,
                          lastSeenAt: Self.now.addingTimeInterval(2), lastReplyAt: Self.now.addingTimeInterval(2))
        screen2.collaboration = makeSnapshot(
            peers: [p2],
            impulses: [CollaborationImpulse(peerID: peerID, sequence: 2, uptimeNS: 3_000_000_000, exchange: .outboundTelemetry(.tool))]
        )
        screen2.recentCalls.insert(ActivityStore.Call(date: Self.now.addingTimeInterval(2), agent: "claude-code", tool: "get_health"), at: 0)
        let state2 = SwiftalPanelState(data: PanelData(screen2), size: size, stratum: .system)
        #expect(state1 == state2, "volatile collaboration timestamps/impulses and hidden calls must not trigger root replacement")

        // Low Power layout skip also holds across volatile collaboration updates.
        let lp1 = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: .init(load: .stasis, lowPower: true)), size: size, stratum: .system)
        let lp2 = SwiftalPanelState(data: PanelData(screen2), theme: Theme(options: .init(load: .stasis, lowPower: true)), size: size, stratum: .system)
        #expect(CydeckNumericStreams.canSkipLowPowerPanelLayout(from: lp1, to: lp2, voiceOverEnabled: false))

        // Live PanelHost: repeated/expired snapshots trigger zero layout passes and never touch CRT.
        let model = AppModel(directory: dir, ticks: false)
        defer { model.shutdown() }
        let host = PanelHost(id: "collab-eq", model: model, theme: Theme(), confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        host.open(on: nil)
        host.crt.snapOpen()
        host.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { host.close() }
        let view = try #require(host.swiftalHostView)
        await view.engine.waitUntilIdle()
        let beforePasses = view.engine.layoutPassCount
        let beforeCRT = host.screenEffect

        // Send snapshot with updated volatile timestamps and expired (old uptimeNS) impulse.
        source.send(screen2)
        await view.engine.waitUntilIdle()
        #expect(view.engine.layoutPassCount == beforePasses, "steady MCP updates with no layout change must cause 0 layout passes")
        #expect(host.screenEffect == beforeCRT, "collaboration traffic must never trigger global CRT effect")

        // Closing panel drops exposure and retires surface completely.
        host.close()
        #expect(host.appliedData == nil && host.swiftalHostView == nil)
    }

    // MARK: - 5. DEM Geometry Preservation & Registration Separation

    @Test func demRailCollaborationHardwareClearsAgentKeyBayCollarAndPreservesPlinthConstants() {
        #expect(HistoryPlinth.top == 278)
        #expect(HistoryPlinth.panelHeight == 516)
        #expect(HistoryProcessBayGeometry.expandedPanelHeight == 507)

        let railSize = Size2D(width: HistoryPlinth.railWidth, height: HistoryPlinth.railHeight)
        let agentKey = Rect2D(
            x: HistoryPlinth.railEndCap + HistoryPlinth.keyWidth + HistoryPlinth.keySpacing,
            y: HistoryPlinth.keyTopInset,
            width: HistoryPlinth.keyWidth,
            height: HistoryPlinth.keyHeight
        )
        let bayCollarX: ClosedRange<Float> = (railSize.width / 2 - 10.5)...(railSize.width / 2 + 10.5)

        for flank in [DEMCollaboration.railLeftFlank, DEMCollaboration.railRightFlank] {
            #expect(flank.x >= 0 && flank.maxX <= railSize.width)
            #expect(flank.y >= 0 && flank.maxY <= agentKey.y - 1.0, "must clear AGENT key top")
            #expect(flank.maxX < bayCollarX.lowerBound - 1.0 || flank.x > bayCollarX.upperBound + 1.0,
                    "must clear central bay pass-through collar")
        }

        // Verify emitted primitives across all health tiers stay clear of AGENT key & emit zero glow/shadow.
        for health in CollaborationLinkHealth.allCases {
            let summary = CollaborationLinkSummary(
                activePeerCount: health == .idle ? 0 : 2,
                totalPeerCount: health == .idle ? 0 : 2,
                omittedPeers: 0,
                registryAvailable: health != .degradedFault,
                scanComplete: health != .unverified,
                overallHealth: health,
                hasBuildMismatch: health == .healthy,
                hasPathMismatch: false,
                unprovenCount: health == .unverified ? 1 : 0,
                fault: health == .degradedFault ? .outputFailed : nil,
                peers: [],
                targetSummaries: [:],
                unknownClients: []
            )
            for contrast in [false, true] {
                var out = PrimitiveEmitter(bounds: Rect2D(width: railSize.width, height: railSize.height))
                DEMCollaboration.drawRailDetent(&out, summary: summary, last: nil, contrast: contrast, still: true)
                #expect(!out.primitives.isEmpty)
                for p in out.primitives {
                    #expect(p.frame.y >= 0 && p.frame.maxY < agentKey.y,
                            "DEM rail detent primitive \(p.frame) intruded into AGENT key (\(health), contrast=\(contrast))")
                    #expect(p.kind != .shadow && p.glowRadius == 0)
                }
            }
        }
    }

    @Test(arguments: [L10n.Language.en, .ko], [CGFloat(320), 380])
    func bothThemesRenderRichCollaborationWithoutClippingAndExposeAccessibility(_ language: L10n.Language, width: CGFloat) throws {
        try L10n.withLocale(language.rawValue) {
            let peerClaude = makePeer(clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy, buildMatch: .different)
            let peerCodex = makePeer(clientName: "codex", target: .codex, phase: .checking, evidence: .unknown)
            let peerUnknown = makePeer(clientName: "local-mcp-probe", target: nil, verified: false, phase: .observedWithoutReady, evidence: .unknown)
            let collab = makeSnapshot(peers: [peerClaude, peerCodex, peerUnknown], activePeerCount: 1, omittedPeers: 2, scanComplete: false)

            // 1) CYDECK regular + Low Power
            var cydeckScreen = try PanelFixtures.processScreen()
            cydeckScreen.panelAppearance = .cydeck
            cydeckScreen.collaboration = collab
            let last = CollaborationExchangeSummary(peerID: peerClaude.peerID, target: .claudeCode, exchange: .mutualHealthCheck, count: 3)
            for lowPower in [false, true] {
                var opts = DisplayOptions(lowPower: lowPower)
                if lowPower { opts.load = .stasis }
                var state = SwiftalPanelState(data: PanelData(cydeckScreen), theme: Theme(options: opts),
                                              size: CGSize(width: width, height: S.panelHeight), stratum: .agents,
                                              pinnedPhase: 0, language: language)
                state.collaborationCues.lastExchange = last
                let scene = SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(cydeckScreen)),
                                          viewport: .init(width: Float(width), height: Float(S.panelHeight))).buildSceneSync()
                let agtRail = try #require(scene.accessibilityNodes.first { $0.identifier == PanelStratum.agents.focusID })
                #expect(agtRail.label?.contains(L10n.text("collab.drift")) == true, "\(language) \(width) lp=\(lowPower)")
                #expect(scene.accessibilityNodes.contains { $0.identifier == "client.local-mcp-probe" })
                for run in scene.textRuns {
                    #expect(run.frame.x >= 0 && run.frame.maxX <= Float(width) + 0.5,
                            "clipped run '\(run.text)' at \(width) \(language) lp=\(lowPower)")
                }
            }

            // 2) DEM closed rail + open AGENT chamber
            var demScreen = try PanelFixtures.processScreen()
            demScreen.panelAppearance = .dem
            demScreen.collaboration = collab
            var demState = SwiftalPanelState(data: PanelData(demScreen), theme: Theme(),
                                             size: CGSize(width: width, height: HistoryPlinth.panelHeight),
                                             pinnedPhase: 0, language: language)
            demState.historyPlinth = HistoryPlinthState(screen: .agents)
            let demScene = SwiftalEngine(root: SwiftalMainPanelView(state: demState, streams: .init(demScreen)),
                                         viewport: .init(width: Float(width), height: Float(HistoryPlinth.panelHeight))).buildSceneSync()
            let agentKey = try #require(demScene.accessibilityNodes.first { $0.identifier == "history.key.agents" })
            #expect(agentKey.label?.hasPrefix(HistoryPlinthScreen.agents.title) == true)
            #expect(agentKey.value?.contains(L10n.text("collab.drift")) == true)
            #expect(agentKey.label?.hasSuffix(L10n.text("fault.warn")) == true, "registration warning suffix preserved")
        }
    }

    // MARK: - 6. Mandatory 2x Metal Visual Preview Generator (`CYDECK_COLLAB_PREVIEWS`)

    @Test func renderPhase2VisualPreviewsWhenRequested() throws {
        guard let outputDir = ProcessInfo.processInfo.environment["CYDECK_COLLAB_PREVIEWS"], !outputDir.isEmpty else {
            return
        }
        let dir = URL(fileURLWithPath: outputDir, isDirectory: true)
        let baseProcess = try L10n.withLocale("en") { try PanelFixtures.processScreen() }

        let claudeID = UUID(), codexID = UUID(), unknownID = UUID()
        let healthyClaude = makePeer(id: claudeID, clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy)
        let driftClaude = makePeer(id: claudeID, clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy, buildMatch: .different)
        let checkingCodex = makePeer(id: codexID, clientName: "codex", target: .codex, phase: .checking, evidence: .unknown)
        let faultCodex = makePeer(id: codexID, clientName: "codex", target: .codex, phase: .connected, evidence: .degraded(.outputFailed))
        let unknownClient = makePeer(id: unknownID, clientName: "local-mcp-probe", target: nil, verified: false, phase: .observedWithoutReady, evidence: .unknown)

        func render(_ name: String, state: SwiftalPanelState) throws {
            let result = try SwiftalSnapshot.render(
                root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                viewport: .init(width: Float(state.size.width), height: Float(state.size.height))
            )
            try savePNG(result.image, to: dir.appendingPathComponent(name + ".png"))
        }

        // --- A. DEM Closed Rail (380 pt & 320 pt) ---
        for width: CGFloat in [380, 320] {
            let wTag = "\(Int(width))"
            let closedSize = CGSize(width: width, height: HistoryBoard.panelHeight)

            // Idle
            var idleScreen = baseProcess
            idleScreen.panelAppearance = .dem
            idleScreen.agents = []
            idleScreen.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
            idleScreen.collaboration = makeSnapshot(peers: [])
            try render("dem-rail-idle-\(wTag)", state: SwiftalPanelState(data: PanelData(idleScreen), size: closedSize, pinnedPhase: 0, language: .en))

            // Checking
            var checkingScreen = idleScreen
            checkingScreen.collaboration = makeSnapshot(peers: [checkingCodex], activePeerCount: 0)
            try render("dem-rail-checking-\(wTag)", state: SwiftalPanelState(data: PanelData(checkingScreen), size: closedSize, pinnedPhase: 0, language: .en))

            // Verified healthy + mutual health pulse
            var healthyScreen = idleScreen
            healthyScreen.collaboration = makeSnapshot(peers: [healthyClaude], activePeerCount: 1)
            var healthyState = SwiftalPanelState(data: PanelData(healthyScreen), size: closedSize, pinnedPhase: 0, language: .en)
            let healthCue = CollaborationCue(peerID: claudeID, target: .claudeCode, exchange: .mutualHealthCheck, count: 2, startTime: 0, pinnedWeight: 0.9)
            healthyState.collaborationCues = CollaborationCueBatch(railCue: healthCue, rowCues: [.claudeCode: healthCue], peerCues: [claudeID: healthCue], lastExchange: nil)
            try render("dem-rail-healthy-pulse-\(wTag)", state: healthyState)

            // Degraded fault + registration warning side-by-side
            var faultScreen = baseProcess
            faultScreen.panelAppearance = .dem
            faultScreen.collaboration = makeSnapshot(peers: [faultCodex], activePeerCount: 1)
            var faultState = SwiftalPanelState(data: PanelData(faultScreen), size: closedSize, pinnedPhase: 0, language: .en)
            let faultCue = CollaborationCue(peerID: codexID, target: .codex, exchange: .degradedFault(.outputFailed), count: 1, startTime: 0, pinnedWeight: 0.95)
            faultState.collaborationCues = CollaborationCueBatch(railCue: faultCue, rowCues: [.codex: faultCue], peerCues: [codexID: faultCue], lastExchange: nil)
            try render("dem-rail-fault-regwarn-\(wTag)", state: faultState)
        }

        // --- B. DEM Open AGENT Chamber (380 pt, 320 pt, Increase Contrast) ---
        var demOpenScreen = baseProcess
        demOpenScreen.panelAppearance = .dem
        demOpenScreen.collaboration = makeSnapshot(peers: [driftClaude, checkingCodex, unknownClient], activePeerCount: 1, omittedPeers: 2, scanComplete: false)
        let chamberCue = CollaborationCue(peerID: claudeID, target: .claudeCode, exchange: .mutualHealthCheck, count: 2, startTime: 0, pinnedWeight: 0.9)
        let inCue = CollaborationCue(peerID: codexID, target: .codex, exchange: .inboundRequest(.tool), count: 1, startTime: 0, pinnedWeight: 0.85)
        let chamberLast = CollaborationExchangeSummary(peerID: claudeID, target: .claudeCode, exchange: .mutualHealthCheck, count: 2)
        for (tag, width, opts) in [
            ("dem-chamber-380", CGFloat(380), DisplayOptions()),
            ("dem-chamber-320", CGFloat(320), DisplayOptions()),
            ("dem-chamber-ic-380", CGFloat(380), DisplayOptions(increaseContrast: true))
        ] {
            var state = SwiftalPanelState(data: PanelData(demOpenScreen), theme: Theme(options: opts),
                                          size: CGSize(width: width, height: HistoryPlinth.panelHeight),
                                          pinnedPhase: 0, language: .en)
            state.historyPlinth = HistoryPlinthState(screen: .agents)
            state.collaborationCues = CollaborationCueBatch(
                railCue: chamberCue,
                rowCues: [.claudeCode: chamberCue, .codex: inCue],
                peerCues: [claudeID: chamberCue, codexID: inCue],
                lastExchange: chamberLast
            )
            try render(tag, state: state)
        }

        // --- C. CYDECK Panel (standard + Low Power + Increase Contrast, 380 pt & 320 pt) ---
        var cydeckChecking = baseProcess
        cydeckChecking.panelAppearance = .cydeck
        cydeckChecking.collaboration = makeSnapshot(peers: [checkingCodex], activePeerCount: 0)

        var cydeckHealthy = baseProcess
        cydeckHealthy.panelAppearance = .cydeck
        cydeckHealthy.collaboration = makeSnapshot(peers: [healthyClaude, unknownClient], activePeerCount: 1)

        var cydeckDegraded = baseProcess
        cydeckDegraded.panelAppearance = .cydeck
        cydeckDegraded.collaboration = makeSnapshot(peers: [driftClaude, faultCodex, unknownClient], activePeerCount: 1, omittedPeers: 3, scanComplete: false)

        for width: CGFloat in [380, 320] {
            let wTag = "\(Int(width))"
            let size = CGSize(width: width, height: S.panelHeight)

            // Checking
            try render("cydeck-checking-\(wTag)", state: SwiftalPanelState(data: PanelData(cydeckChecking), size: size, stratum: .agents, pinnedPhase: 0, language: .en))

            // Healthy + cyan/green mutual health trace
            var hState = SwiftalPanelState(data: PanelData(cydeckHealthy), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            hState.collaborationCues = CollaborationCueBatch(railCue: chamberCue, rowCues: [.claudeCode: chamberCue], peerCues: [claudeID: chamberCue], lastExchange: chamberLast)
            try render("cydeck-healthy-trace-\(wTag)", state: hState)

            // Degraded + mismatch + unknown client
            var dState = SwiftalPanelState(data: PanelData(cydeckDegraded), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            let fCue = CollaborationCue(peerID: codexID, target: .codex, exchange: .degradedFault(.outputFailed), count: 1, startTime: 0, pinnedWeight: 0.9)
            dState.collaborationCues = CollaborationCueBatch(railCue: fCue, rowCues: [.codex: fCue, .claudeCode: chamberCue], peerCues: [codexID: fCue, claudeID: chamberCue], lastExchange: chamberLast)
            try render("cydeck-degraded-mismatch-\(wTag)", state: dState)

            // Low Power (flat plate + static last exchange + unknown client)
            var lpOpts = DisplayOptions(lowPower: true)
            lpOpts.load = .stasis
            var lpState = SwiftalPanelState(data: PanelData(cydeckDegraded), theme: Theme(options: lpOpts), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            lpState.collaborationCues.lastExchange = chamberLast
            try render("cydeck-lowpower-\(wTag)", state: lpState)

            // Increase Contrast (static high-contrast)
            var icState = SwiftalPanelState(data: PanelData(cydeckDegraded), theme: Theme(options: DisplayOptions(increaseContrast: true)), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            icState.collaborationCues.lastExchange = chamberLast
            try render("cydeck-ic-\(wTag)", state: icState)
        }
    }
}
