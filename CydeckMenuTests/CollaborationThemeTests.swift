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

    private func isolatedDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "cydeck.collab.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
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
            let persistent = appearance.persistentCollaboration(summary)
            let motion = appearance.collaborationExchange(batch)
            let still = appearance.stillCollaboration(summary, last: last)
            #expect(persistent.appearance == appearance && !persistent.isStatic)
            #expect(motion.appearance == appearance)
            #expect(still.appearance == appearance && still.isStatic && still.lastExchange == last)

            // Animated mode routes to persistent + exchange.
            let active = CollaborationPresentation(appearance: appearance, summary: summary, cues: batch,
                                                   options: DisplayOptions())
            #expect(!active.isStatic && active.motion != nil)

            // Every static condition MUST route strictly to `stillCollaboration(_:last:)` with nil motion, zero glow, zero shadow.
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

    @Test func demRunawayInLowPowerStillRoutesCollaborationToStatic() async throws {
        var screen = try PanelFixtures.cyberpsychosisScreen()
        screen.panelAppearance = .dem
        // M8: Real 100% core-cluster runaway under Low Power Mode (NOT stasis-clamped 98/80!).
        screen.sample?.cpu.pCorePercent = 100
        screen.sample?.cpu.eCorePercent = 100
        let peer = makePeer(clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy)
        screen.collaboration = makeSnapshot(peers: [peer])
        let cue = CollaborationCue(peerID: peer.peerID, target: .claudeCode, exchange: .mutualHealthCheck,
                                   count: 1, startTime: 5.0)
        let options = DisplayOptions(lowPower: true)
        let panelData = PanelData(screen)
        let agentHeight = HistoryPlinth.panelHeight(screen: .agents, process: .init(), data: panelData)
        var state = SwiftalPanelState(
            data: panelData,
            theme: Theme(options: options),
            size: CGSize(width: 380, height: agentHeight),
            pinnedPhase: nil,
            language: .en
        )
        #expect(HistoryPace(state).rear == .runaway, "M8: test must actually exercise DEM 100% core-cluster runaway")
        state.historyPlinth = HistoryPlinthState(screen: .agents)
        state.collaborationCues = CollaborationCueBatch(
            railCue: cue, rowCues: [.claudeCode: cue], peerCues: [peer.peerID: cue],
            lastExchange: CollaborationExchangeSummary(peerID: peer.peerID, target: .claudeCode, exchange: .mutualHealthCheck, count: 1)
        )
        let scene = await SwiftalEngine(
            root: SwiftalMainPanelView(state: state, streams: .init(screen)),
            viewport: .init(width: 380, height: Float(agentHeight))
        ).buildScene()
        // Zero animated collab.* layers during Low Power runaway.
        #expect(!scene.spatialLayers.contains { $0.id.hasPrefix("collab.") })
        // Check BOTH outer AGENT pod AND 240 pt bay for zero shadow / zero glow / zero GPU effects.
        let agentPod = HistoryCasePodsLayout(panelWidth: 380, boardTop: HistoryPlinth.boardTop).agentPod
        let podPrims = scene.primitives.filter { $0.frame.midX >= agentPod.x && $0.frame.midX <= agentPod.maxX && $0.frame.midY >= agentPod.y && $0.frame.midY <= agentPod.maxY }
        #expect(!podPrims.isEmpty)
        #expect(!podPrims.contains { $0.kind == .shadow || $0.glowRadius > 0 || $0.effect != nil })
        let agentBayHeight = HistoryPlinth.bayHeight(screen: .agents, process: .init(), data: panelData)
        let bayView = HistoryPlinthView(panel: state, state: HistoryPlinthState(screen: .agents),
                                        actions: .init(), processes: SwiftalProcessController(.init()),
                                        collaboration: CollaborationPresentation(
                                            appearance: .dem, summary: panelData.collaboration,
                                            cues: state.collaborationCues, options: options, pinnedPhase: state.pinnedPhase
                                        ))
        let plinthPrims = await SwiftalEngine(root: bayView, viewport: .init(width: HistoryPlinth.bayWidth, height: agentBayHeight)).buildScene().primitives
        #expect(!plinthPrims.isEmpty)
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

        let (defaults, cleanDefaults) = try isolatedDefaults()
        defer { cleanDefaults() }
        let model = AppModel(
            directory: dir,
            defaults: defaults,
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

        // Live PanelHost: fresh (< 4 s), repeated, and expired impulses trigger ZERO root replacements or layout passes
        // and never touch CRT; live cues drive host-owned GPU spatial opacity transitions directly.
        let (defaults, cleanDefaults) = try isolatedDefaults()
        defer { cleanDefaults() }
        let model = AppModel(directory: dir, defaults: defaults, ticks: false)
        defer { model.shutdown() }
        let host = PanelHost(id: "collab-eq", model: model, theme: Theme(), confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        host.open(on: nil)
        host.crt.snapOpen()
        host.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { host.close() }
        let view = try #require(host.swiftalHostView)
        await view.engine.waitUntilIdle()
        let mountedIDs = Set(await view.engine.buildScene().spatialLayers.map(\.id))
        await view.engine.waitUntilIdle()
        let beforePasses = view.engine.layoutPassCount
        let beforeRoots = host.rootReplacementCount
        let beforeCRT = host.screenEffect

        // 1) Fresh in-window (< 4 s) impulse: updates GPU spatial transitions without root replacement or layout pass,
        // and EVERY played transition ID matches a mounted Surface3D layer in the active scene (1:1 parity).
        let freshNow = Proc.nowNs()
        var freshScreen = screen2
        freshScreen.collaboration = makeSnapshot(
            peers: [p2],
            impulses: [CollaborationImpulse(peerID: peerID, sequence: 3, uptimeNS: freshNow - 200_000_000,
                                            exchange: .mutualHealthCheck, count: 1)]
        )
        source.send(freshScreen)
        await view.engine.waitUntilIdle()
        #expect(host.rootReplacementCount == beforeRoots, "fresh animated MCP cue must cause 0 root replacements")
        #expect(view.engine.layoutPassCount == beforePasses, "fresh animated MCP cue must cause 0 layout passes")
        #expect(host.screenEffect == beforeCRT, "fresh collaboration cue must never trigger global CRT effect")
        #expect(Set(host.lastPlayedCollaborationTransitions.map(\.id)) == [
            CollaborationMotionSlot.rail.layerID(.inbound),
            CollaborationMotionSlot.rail.layerID(.outbound)
        ], "exact mounted CYDECK mutualHealthCheck ID set")
        for transition in host.lastPlayedCollaborationTransitions {
            #expect(mountedIDs.contains(transition.id), "transition '\(transition.id)' must exist in mounted CYDECK spatialLayers")
            #expect(transition.from.opacity == 1 && transition.to.opacity == 0)
            #expect(transition.timeline.duration == 0.6)
        }

        // 2) Repeated identical impulse snapshot: 0 root replacements, 0 layout passes.
        source.send(freshScreen)
        await view.engine.waitUntilIdle()
        #expect(host.rootReplacementCount == beforeRoots)
        #expect(view.engine.layoutPassCount == beforePasses, "repeated MCP snapshot must cause 0 layout passes")

        // 3) Priority upgrade (fault) emits exact fault ID and accumulates union with earlier inbound/outbound IDs.
        var faultScreen = freshScreen
        faultScreen.collaboration = makeSnapshot(
            peers: [p2],
            impulses: [CollaborationImpulse(peerID: peerID, sequence: 4, uptimeNS: Proc.nowNs() - 100_000_000,
                                            exchange: .degradedFault(.outputFailed), count: 1)]
        )
        source.send(faultScreen)
        await view.engine.waitUntilIdle()
        #expect(host.rootReplacementCount == beforeRoots)
        #expect(view.engine.layoutPassCount == beforePasses)
        #expect(Set(host.lastPlayedCollaborationTransitions.map(\.id)) == [CollaborationMotionSlot.rail.layerID(.fault)])
        #expect(host.activeCollaborationLayerIDs == [
            CollaborationMotionSlot.rail.layerID(.inbound),
            CollaborationMotionSlot.rail.layerID(.outbound),
            CollaborationMotionSlot.rail.layerID(.fault)
        ])

        // 4) Expired (> 4 s) unseen impulse: 0 root replacements, 0 layout passes.
        var expiredScreen = faultScreen
        expiredScreen.collaboration = makeSnapshot(
            peers: [p2],
            impulses: [CollaborationImpulse(peerID: peerID, sequence: 5, uptimeNS: freshNow > 10_000_000_000 ? freshNow - 10_000_000_000 : 1,
                                            exchange: .inboundRequest(.tool), count: 1)]
        )
        source.send(expiredScreen)
        await view.engine.waitUntilIdle()
        #expect(host.rootReplacementCount == beforeRoots)
        #expect(view.engine.layoutPassCount == beforePasses, "expired MCP impulse must cause 0 layout passes")
        #expect(host.screenEffect == beforeCRT, "collaboration traffic must never trigger global CRT effect")

        // 5) Boot reset clears the FULL union of played IDs (inbound + outbound + fault) once.
        let clearsBeforeBoot = host.collaborationLayerClearCount
        var rebootScreen = expiredScreen
        rebootScreen.collaboration = makeSnapshot(bootID: "boot-phase2-next", peers: [p2])
        source.send(rebootScreen)
        await view.engine.waitUntilIdle()
        #expect(host.collaborationLayerClearCount == clearsBeforeBoot + 1)
        #expect(host.lastClearedCollaborationLayerIDs == [
            CollaborationMotionSlot.rail.layerID(.inbound),
            CollaborationMotionSlot.rail.layerID(.outbound),
            CollaborationMotionSlot.rail.layerID(.fault)
        ], "boot reset must clear the union of all played IDs since last clear")
        #expect(host.activeCollaborationLayerIDs.isEmpty)

        // 6) Play one fresh cue on the new boot, then enter static/Low Power: clears ONCE; steady static ticks issue 0 redundant clears.
        var postBootCue = rebootScreen
        postBootCue.collaboration = makeSnapshot(
            bootID: "boot-phase2-next",
            peers: [p2],
            impulses: [CollaborationImpulse(peerID: peerID, sequence: 1, uptimeNS: Proc.nowNs() - 100_000_000,
                                            exchange: .inboundRequest(.tool), count: 1)]
        )
        source.send(postBootCue)
        await view.engine.waitUntilIdle()
        let clearsBeforeStatic = host.collaborationLayerClearCount
        host.lowPower = true
        #expect(host.collaborationLayerClearCount == clearsBeforeStatic + 1)
        #expect(host.lastClearedCollaborationLayerIDs == [CollaborationMotionSlot.rail.layerID(.inbound)])
        for i in 2..<7 {
            var staticTick = postBootCue
            staticTick.collaboration = makeSnapshot(
                bootID: "boot-phase2-next",
                peers: [p2],
                impulses: [CollaborationImpulse(peerID: peerID, sequence: UInt64(i), uptimeNS: Proc.nowNs() - 100_000_000,
                                                exchange: .inboundRequest(.tool), count: 1)]
            )
            source.send(staticTick)
            await view.engine.waitUntilIdle()
        }
        #expect(host.collaborationLayerClearCount == clearsBeforeStatic + 1, "steady static snapshots must not issue redundant layer clears")

        // Closing panel drops exposure and retires surface completely.
        host.close()
        #expect(host.appliedData == nil && host.swiftalHostView == nil)
    }

    // MARK: - 4B. Repair Pass 1 Regressions (H1, H2, M1–M6, Low)

    @Test func h1MenuInstanceRoleTransitionsAndShutdownSerializeWithoutRaceAndStartupPrunesDeadFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-h1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Pre-seed a verified-dead MenuInstance file so startup prune must clean it up.
        let dead = MenuInstance(
            instanceID: UUID(),
            bootID: Alerts.bootID(),
            pid: 999_991,
            startToken: "111",
            version: "1.0",
            bundleID: "com.oozoofrog.cydeck",
            executablePath: "/Applications/Cydeck.app/Contents/MacOS/Cydeck",
            collectorRole: "history"
        )
        #expect(dead.write(home: dir))

        let probe = ProcessProbe(
            bootID: Alerts.bootID(),
            uid: geteuid(),
            observe: { pid in
                if pid == 999_991 { return .gone }
                return Proc.observe(pid)
            },
            path: { Proc.path($0) }
        )

        let (defaults, cleanDefaults) = try isolatedDefaults()
        defer { cleanDefaults() }
        let model = AppModel(
            directory: dir,
            defaults: defaults,
            lanes: .init(fast: { try! PanelFixtures.screen().sample! }, processes: { _ in .init() }),
            ticks: false,
            peerProbe: { probe }
        )

        let instancesDir = MenuInstance.directoryURL(home: dir)
        let startupFiles = try FileManager.default.contentsOfDirectory(atPath: instancesDir.path)
            .filter { $0.hasSuffix(".json") }
        #expect(startupFiles.count == 1, "verified-dead MenuInstance must be pruned on startup")
        #expect(MenuInstance.status(home: dir, probe: probe).state == .verified)

        // Rapid synchronous role transitions followed immediately by shutdown must never resurrect the file.
        model.updateMenuInstanceCollectorRole("degraded")
        #expect(MenuInstance.status(home: dir, probe: probe).instance?.collectorRole == "degraded")
        model.updateMenuInstanceCollectorRole("history")
        #expect(MenuInstance.status(home: dir, probe: probe).instance?.collectorRole == "history")
        model.updateMenuInstanceCollectorRole("degraded")
        model.shutdown()
        // Any post-shutdown role update must be a no-op.
        model.updateMenuInstanceCollectorRole("history")

        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: instancesDir.path)
            .filter { $0.hasSuffix(".json") }) ?? []
        #expect(remaining.isEmpty, "MenuInstance file must be absent on disk after shutdown")
        let stopped = MenuInstance.status(home: dir, probe: probe)
        #expect(stopped.state == .unknown && stopped.instance == nil)
    }

    @Test func h2UnverifiedAndCheckingPeersAreNeverLabeledAsActiveSessions() async throws {
        try await L10n.withLocale("en") {
            let checkingPeer = makePeer(clientName: "codex", target: .codex, verified: true, phase: .checking, evidence: .unknown)
            let unverifiedPeer = makePeer(clientName: "custom-agent", target: nil, verified: false, phase: .observedWithoutReady, evidence: .unknown)
            let verifiedPeer = makePeer(clientName: "claude-code", target: .claudeCode, verified: true, phase: .connected, evidence: .healthy)

            // 1) Zero ready + 1 checking
            let checkingSnap = makeSnapshot(peers: [checkingPeer], activePeerCount: 0)
            let checkingSummary = CollaborationLinkSummary(snapshot: checkingSnap)
            #expect(checkingSummary.activeCount == 0 && checkingSummary.countBadgeText == nil)
            #expect(checkingSummary.primaryHeaderLine().contains(L10n.text("agent.idle")))
            #expect(checkingSummary.primaryHeaderLine().contains(L10n.text("collab.checking")))
            #expect(!checkingSummary.primaryHeaderLine().contains("Active sessions"))
            let checkingRailSummary = try #require(checkingSummary.railAccessibilitySummary())
            #expect(!checkingRailSummary.contains("Active sessions"))

            var checkingScreen = try PanelFixtures.processScreen()
            checkingScreen.panelAppearance = .cydeck
            checkingScreen.agents = []
            checkingScreen.collaboration = checkingSnap
            let checkingState = SwiftalPanelState(data: PanelData(checkingScreen), size: CGSize(width: 380, height: S.panelHeight),
                                                  stratum: .agents, pinnedPhase: 0, language: .en)
            #expect(SwiftalMainPanelView.RailBadges(checkingState.data).agents == 0)
            let checkingScene = await SwiftalEngine(root: SwiftalMainPanelView(state: checkingState, streams: .init(checkingScreen)),
                                              viewport: .init(width: 380, height: Float(S.panelHeight))).buildScene()
            let agtRail = try #require(checkingScene.accessibilityNodes.first { $0.identifier == PanelStratum.agents.focusID })
            let agtLabel = try #require(agtRail.label)
            #expect(!agtLabel.contains("Active sessions"))
            #expect(agtLabel.contains(L10n.text("collab.checking")))

            // 2) Zero ready + 1 expired-proof / unverified
            let unverifiedSnap = makeSnapshot(peers: [unverifiedPeer], activePeerCount: 0)
            let unverifiedSummary = CollaborationLinkSummary(snapshot: unverifiedSnap)
            #expect(unverifiedSummary.activeCount == 0 && unverifiedSummary.countBadgeText == nil)
            #expect(unverifiedSummary.primaryHeaderLine().contains(L10n.text("agent.idle")))
            #expect(unverifiedSummary.primaryHeaderLine().contains(L10n.text("collab.unverified")))
            #expect(!unverifiedSummary.primaryHeaderLine().contains("Active sessions"))

            // 3) Mixed: 1 verified connected + 1 checking -> Active sessions: 1 (never 2)
            let mixedSnap = makeSnapshot(peers: [verifiedPeer, checkingPeer], activePeerCount: 1)
            let mixedSummary = CollaborationLinkSummary(snapshot: mixedSnap)
            #expect(mixedSummary.activeCount == 1 && mixedSummary.countBadgeText == "1")
            #expect(mixedSummary.primaryHeaderLine().contains(L10n.text("agent.active", 1)))
            #expect(!mixedSummary.primaryHeaderLine().contains(L10n.text("agent.active", 2)))

            var demMixed = checkingScreen
            demMixed.panelAppearance = .dem
            demMixed.collaboration = checkingSnap
            let demMixedData = PanelData(demMixed)
            let demH = HistoryPlinth.panelHeight(screen: .agents, process: .init(), data: demMixedData)
            var demState = SwiftalPanelState(data: demMixedData, size: CGSize(width: 380, height: demH),
                                             pinnedPhase: 0, language: .en)
            demState.historyPlinth = HistoryPlinthState(screen: .agents)
            let demScene = await SwiftalEngine(root: SwiftalMainPanelView(state: demState, streams: .init(demMixed)),
                                         viewport: .init(width: 380, height: Float(demH))).buildScene()
            let demKey = try #require(demScene.accessibilityNodes.first { $0.identifier == "history.key.agents" })
            let demValue = try #require(demKey.value)
            #expect(!demValue.contains("Active sessions"))
            #expect(demValue.contains(L10n.text("collab.checking")))
        }
    }

    @Test func m1ConnectedAgentsExcludesDeniedPeersRetainsUnreadOnIncompleteScanAndEvictsProvenExit() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-m1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ActivityStore(directory: dir)
        let bootID = Alerts.bootID()
        let goodID = UUID(), deniedID = UUID()
        let goodPID: Int32 = 51001, deniedPID: Int32 = 51002

        var goodPresence = ActivityStore.Presence(name: "claude-code", pid: goodPID, client: "claude-code",
                                                  connectedAt: Self.now, lastSeen: Self.now, startToken: "101")
        goodPresence.schema = ActivityStore.Presence.schemaVersion
        goodPresence.peerID = goodID.uuidString
        goodPresence.bootID = bootID
        goodPresence.phase = .connected
        goodPresence.evidence = .healthy
        goodPresence.lastSeenAt = Self.now
        goodPresence.lastReplyAt = Self.now
        goodPresence.lastReplyUptimeNS = Proc.nowNs()

        var deniedPresence = ActivityStore.Presence(name: "codex", pid: deniedPID, client: "codex",
                                                    connectedAt: Self.now, lastSeen: Self.now, startToken: "202")
        deniedPresence.schema = ActivityStore.Presence.schemaVersion
        deniedPresence.peerID = deniedID.uuidString
        deniedPresence.bootID = bootID
        deniedPresence.phase = .connected
        deniedPresence.evidence = .healthy
        deniedPresence.lastSeenAt = Self.now
        deniedPresence.lastReplyAt = Self.now
        deniedPresence.lastReplyUptimeNS = Proc.nowNs()

        #expect(store.writePeer(goodPresence))
        #expect(store.writePeer(deniedPresence))

        let deadMarker = dir.appendingPathComponent("good-dead")
        let probeFactory: @Sendable () -> ProcessProbe = {
            let goodDead = FileManager.default.fileExists(atPath: deadMarker.path)
            return ProcessProbe(
                bootID: bootID,
                uid: geteuid(),
                observe: { pid in
                    if pid == goodPID { return goodDead ? .gone : .running(start: 101, uid: geteuid()) }
                    if pid == deniedPID { return .denied }
                    return Proc.observe(pid)
                },
                path: { pid in
                    if pid == goodPID { return "/Applications/Cydeck.app/Contents/MacOS/cydeck" }
                    return Proc.path(pid)
                }
            )
        }

        let (defaults, cleanDefaults) = try isolatedDefaults()
        defer { cleanDefaults() }
        var sessionsChangedCount = 0
        let model = AppModel(
            directory: dir,
            defaults: defaults,
            lanes: .init(fast: { try! PanelFixtures.screen().sample! }, processes: { _ in .init() }),
            ticks: false,
            peerProbe: probeFactory
        )
        defer { model.shutdown() }
        model.sessionsChanged = { sessionsChangedCount += 1 }

        // 1) Denied peer MUST NOT leak into screen.agents while surviving in collaboration.peers as unverified.
        try await waitUntil { model.screen.collaboration.peers.count == 2 }
        #expect(model.screen.agents.count == 1)
        #expect(model.screen.agents.first?.peerID == goodID.uuidString)
        let afterConnectCallbacks = sessionsChangedCount

        // 2) Proven exit on unchanged directory token MUST evict the dead peer via recheckIfNeeded & fire sessionsChanged.
        try Data("dead".utf8).write(to: deadMarker)
        model.refresh()
        try await waitUntil { model.screen.agents.isEmpty }
        #expect(sessionsChangedCount == afterConnectCallbacks + 1)

        // 3) Real ActivityStore incomplete scan (unreadable peer file) + recovery + nil-scan proven exit via ActivityPoll.
        let pollDir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-m1-poll-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pollDir, withIntermediateDirectories: true)
        let goodPeerURL = pollDir.appendingPathComponent("agents/peer-\(goodID.uuidString).json")
        defer {
            _ = chmod(goodPeerURL.path, 0o600)
            try? FileManager.default.removeItem(at: pollDir)
        }
        let pollStore = ActivityStore(directory: pollDir)
        #expect(pollStore.writePeer(goodPresence))
        #expect(pollStore.writePeer(deniedPresence))

        let poll = ActivityPoll()
        let liveProbe = ProcessProbe(
            bootID: bootID, uid: geteuid(),
            observe: { pid in pid == goodPID ? .running(start: 101, uid: geteuid()) : .denied },
            path: { _ in "/Applications/Cydeck.app/Contents/MacOS/cydeck" }
        )
        let fullScan = try #require(pollStore.scanPeers(prune: false, probe: liveProbe))
        #expect(fullScan.complete)
        let r1 = poll.reduce(bootID: bootID, uptimeNS: 10_000_000_000, scan: fullScan, registrations: [],
                             siblingCLIBuildID: nil, probe: liveProbe)
        #expect(r1.agents.map { $0.peerID } == [goodID.uuidString])

        // Make goodPeerURL unreadable so scanPeers returns an incomplete scan reading only deniedPresence.
        #expect(chmod(goodPeerURL.path, 0o000) == 0)
        let partialScan = try #require(pollStore.scanPeers(prune: false, probe: liveProbe))
        #expect(!partialScan.complete && partialScan.unreadableCount >= 1)
        let r2 = poll.reduce(bootID: bootID, uptimeNS: 12_000_000_000, scan: partialScan, registrations: [],
                             siblingCLIBuildID: nil, probe: liveProbe)
        #expect(r2.agents.map { $0.peerID } == [goodID.uuidString], "incomplete scan must retain unread verified peer")

        // Restore permissions: recovery returns full scan with zero connected-set churn.
        #expect(chmod(goodPeerURL.path, 0o600) == 0)
        let recoveredScan = try #require(pollStore.scanPeers(prune: false, probe: liveProbe))
        #expect(recoveredScan.complete)
        let r3 = poll.reduce(bootID: bootID, uptimeNS: 14_000_000_000, scan: recoveredScan, registrations: [],
                             siblingCLIBuildID: nil, probe: liveProbe)
        #expect(r3.agents.map { $0.peerID } == [goodID.uuidString])

        // Nil scan with live probe proving exit MUST evict goodPresence immediately.
        let deadProbe = ProcessProbe(
            bootID: bootID, uid: geteuid(),
            observe: { _ in .gone },
            path: { _ in nil }
        )
        let r4 = poll.reduce(bootID: bootID, uptimeNS: 16_000_000_000, scan: nil, registrations: [],
                             siblingCLIBuildID: nil, probe: deadProbe)
        #expect(r4.agents.isEmpty, "nil scan must evict peers proven dead by live probe")
    }

    @Test func m2TargetCountsPreserveAuthoritativeTotalsBeyondSixteenRowDisplayCap() throws {
        var reducer = CollaborationReducer()
        let bootID = "boot-m2"
        let uptime: UInt64 = 50_000_000_000
        var records: [CollaborationReducer.Record] = []

        // 17 verified claude-code peers + 1 verified codex peer (18 total; Core caps snapshot.peers at 16).
        for i in 0..<17 {
            let pid = Int32(60_000 + i)
            var p = ActivityStore.Presence(name: "claude-code", pid: pid, client: "claude-code",
                                           connectedAt: Self.now.addingTimeInterval(Double(i)),
                                           lastSeen: Self.now.addingTimeInterval(Double(i)),
                                           startToken: "\(1000 + i)")
            p.schema = ActivityStore.Presence.schemaVersion
            p.peerID = UUID().uuidString
            p.bootID = bootID
            p.phase = .connected
            p.evidence = .healthy
            p.lastSeenAt = Self.now.addingTimeInterval(Double(i))
            p.lastReplyAt = Self.now.addingTimeInterval(Double(i))
            p.lastReplyUptimeNS = uptime
            records.append(CollaborationReducer.Record(presence: p, proof: .verified, parent: nil,
                                                       target: AgentTarget.claudeCode.rawValue))
        }
        // Put Codex AFTER all 17 Claude Code peers in connection order so Core's 16-row cap excludes Codex completely.
        var codex = ActivityStore.Presence(name: "codex", pid: 61_000, client: "codex",
                                           connectedAt: Self.now.addingTimeInterval(100),
                                           lastSeen: Self.now.addingTimeInterval(100),
                                           startToken: "2000")
        codex.schema = ActivityStore.Presence.schemaVersion
        codex.peerID = UUID().uuidString
        codex.bootID = bootID
        codex.phase = .connected
        codex.evidence = .healthy
        codex.lastSeenAt = Self.now.addingTimeInterval(100)
        codex.lastReplyAt = Self.now.addingTimeInterval(100)
        codex.lastReplyUptimeNS = uptime
        records.append(CollaborationReducer.Record(presence: codex, proof: .verified, parent: nil,
                                                   target: AgentTarget.codex.rawValue))

        let hints = [
            RegistrationHint(target: AgentTarget.claudeCode.rawValue, state: .registered),
            RegistrationHint(target: AgentTarget.codex.rawValue, state: .registered),
        ]
        let snap = reducer.reduce(
            CollaborationReducer.Input(bootID: bootID, uptimeNS: uptime, records: records,
                                       coverage: ScanCoverage(), endedPeerIDs: [], registrations: hints),
            revalidate: { _ in .matched }
        )
        #expect(snap.peers.count == 16, "Core truncates visible rows at 16")
        #expect(!snap.peers.contains { $0.target == AgentTarget.codex.rawValue }, "Codex must have 0 visible rows in snapshot.peers")
        #expect(snap.activePeerCount == 18)

        let summary = CollaborationLinkSummary(snapshot: snap)
        #expect(summary.activeCount == 18)
        #expect(summary.targetSummaries[.claudeCode]?.activePeerCount == 17)
        #expect(summary.targetSummaries[.claudeCode]?.peerCount == 17)
        #expect(summary.targetSummaries[.codex]?.activePeerCount == 1, "target with 0 visible rows in top 16 still preserves count from snapshot.targets")

        var screen = try PanelFixtures.processScreen()
        screen.agents = []
        screen.collaboration = snap
        let data = PanelData(screen)
        #expect(data.agentRows[.claudeCode]?.sessions == 17)
        #expect(data.agentRows[.codex]?.sessions == 1)
    }

    @Test func m3CueTrackerNeverInventsMutualHealthFromMixedInboundAndOutboundTraffic() {
        let peerA = makePeer(clientName: "claude-code", target: .claudeCode)
        let second: UInt64 = 1_000_000_000
        var tracker = CollaborationCueTracker()

        // Seed on attach.
        _ = tracker.ingest(makeSnapshot(bootID: "boot-m3", peers: [peerA]), nowUptimeNS: 10 * second, gpuNow: 1.0, animated: true)

        // 1) Mixed pending health request + unrelated ping response in one poll MUST NOT become .mutualHealthCheck.
        let mixed = makeSnapshot(
            bootID: "boot-m3",
            peers: [peerA],
            impulses: [
                CollaborationImpulse(peerID: peerA.peerID, sequence: 1, uptimeNS: 11 * second, exchange: .inboundRequest(.health)),
                CollaborationImpulse(peerID: peerA.peerID, sequence: 2, uptimeNS: 11 * second + 10_000_000, exchange: .outboundTelemetry(.ping))
            ]
        )
        let mixedResult = tracker.ingest(mixed, nowUptimeNS: 12 * second, gpuNow: 2.0, animated: true)
        #expect(mixedResult.acceptedNewCue)
        #expect(mixedResult.batch.railCue?.exchange != .mutualHealthCheck)
        #expect(mixedResult.batch.lastExchange?.exchange != .mutualHealthCheck)

        // 2) Outbound health telemetry alone MUST NOT become .mutualHealthCheck.
        let healthOut = makeSnapshot(
            bootID: "boot-m3",
            peers: [peerA],
            impulses: [
                CollaborationImpulse(peerID: peerA.peerID, sequence: 3, uptimeNS: 12 * second + 500_000_000, exchange: .outboundTelemetry(.health))
            ]
        )
        let healthOutResult = tracker.ingest(healthOut, nowUptimeNS: 13 * second, gpuNow: 2.5, animated: true)
        #expect(healthOutResult.batch.railCue?.exchange != .mutualHealthCheck)
        #expect(healthOutResult.batch.lastExchange?.exchange == .outboundTelemetry(.health))

        // 3) Health request + error fault MUST report the fault, NEVER .mutualHealthCheck.
        let errored = makeSnapshot(
            bootID: "boot-m3",
            peers: [peerA],
            impulses: [
                CollaborationImpulse(peerID: peerA.peerID, sequence: 4, uptimeNS: 13 * second, exchange: .inboundRequest(.health)),
                CollaborationImpulse(peerID: peerA.peerID, sequence: 5, uptimeNS: 13 * second + 10_000_000, exchange: .degradedFault(.outputFailed))
            ]
        )
        let errResult = tracker.ingest(errored, nowUptimeNS: 14 * second, gpuNow: 3.0, animated: true)
        #expect(errResult.batch.railCue?.exchange == .degradedFault(.outputFailed))
        #expect(errResult.batch.lastExchange?.exchange == .degradedFault(.outputFailed))

        // 4) Explicit Core .mutualHealthCheck event IS preserved.
        let explicit = makeSnapshot(
            bootID: "boot-m3",
            peers: [peerA],
            impulses: [CollaborationImpulse(peerID: peerA.peerID, sequence: 6, uptimeNS: 15 * second, exchange: .mutualHealthCheck)]
        )
        let explicitResult = tracker.ingest(explicit, nowUptimeNS: 16 * second, gpuNow: 4.0, animated: true)
        #expect(explicitResult.batch.railCue?.exchange == .mutualHealthCheck)
        #expect(explicitResult.batch.lastExchange?.exchange == .mutualHealthCheck)
    }

    @Test func m5Crowded320PtCydeckRailDropsOptionalLinkGlyphBeforeSqueezingTags() {
        let crowded = SwiftalMainPanelView.RailBadges(
            load: .cyberpsychosis, score: 100, orphans: 120, culprit: true, agents: 120,
            collaborationHealth: .degradedFault, collaborationDrift: true, showsCollaborationGlyph: true
        )
        // 320 pt panel -> innerWidth = 296 pt, with Back button active.
        let narrow = SwiftalMainPanelView.RailLayout(width: 320 - 24, back: true, badges: crowded)
        #expect(!narrow.showsLinkGlyph, "crowded 320 pt rail must drop optional link glyph before squeezing tags")
        let agtParts = SwiftalMainPanelView.RailLayout.parts(
            for: .agents, in: narrow.segments[2], badges: crowded, includeLink: narrow.showsLinkGlyph
        )
        let sysParts = SwiftalMainPanelView.RailLayout.parts(
            for: .system, in: narrow.segments[0], badges: crowded, includeLink: narrow.showsLinkGlyph
        )
        let procParts = SwiftalMainPanelView.RailLayout.parts(
            for: .processes, in: narrow.segments[1], badges: crowded, includeLink: narrow.showsLinkGlyph
        )
        #expect(agtParts.link == nil)
        #expect(agtParts.tag.width >= 21.0)
        #expect(sysParts.tag.width >= 22.0)
        #expect(procParts.tag.width >= 27.0)

        // 380 pt panel -> innerWidth = 356 pt has room for the link glyph even when crowded.
        let wide = SwiftalMainPanelView.RailLayout(width: 380 - 24, back: true, badges: crowded)
        #expect(wide.showsLinkGlyph)
        let wideAgt = SwiftalMainPanelView.RailLayout.parts(
            for: .agents, in: wide.segments[2], badges: crowded, includeLink: wide.showsLinkGlyph
        )
        #expect(wideAgt.link != nil)
    }

    @Test func m6LowPowerFlatRowAndDemTapeAndFooterPreventTruncationOverlapAndRimCollision() async throws {
        let driftClaude = makePeer(clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy, buildMatch: .different)
        let longUnknown = makePeer(clientName: String(repeating: "W", count: 64), target: nil, verified: false, phase: .observedWithoutReady, evidence: .unknown)
        let last = CollaborationExchangeSummary(peerID: driftClaude.peerID, target: .claudeCode, exchange: .mutualHealthCheck, count: 2)

        // 1) CYDECK Low Power 320 pt EN & KO: zero "CLI mismat…" truncation on agent cards.
        for language in [L10n.Language.en, .ko] {
            try await L10n.withLocale(language.rawValue) {
                var screen = try PanelFixtures.processScreen()
                screen.panelAppearance = .cydeck
                screen.collaboration = makeSnapshot(peers: [driftClaude, longUnknown], activePeerCount: 1, omittedPeers: 2, scanComplete: false)
                var opts = DisplayOptions(lowPower: true)
                opts.load = .stasis
                var state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: opts),
                                              size: CGSize(width: 320, height: S.panelHeight), stratum: .agents,
                                              pinnedPhase: 0, language: language)
                state.collaborationCues.lastExchange = last
                let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                          viewport: .init(width: 320, height: Float(S.panelHeight))).buildScene()
                let driftWord: String = L10n.text("collab.drift")
                let healthyWord: String = L10n.text("collab.healthy")
                #expect(scene.textRuns.contains { $0.text.contains(driftWord) && $0.text.contains(healthyWord) && !$0.text.contains("…") },
                        "Low Power 320 pt \(language) must display full '\(healthyWord) · \(driftWord)' without truncation")
            }
        }

        // 2) DEM Open Chamber 320 pt & 380 pt: paper text never overlaps stampBox; footer prioritizes status badges
        // ahead of 64-char unknown client and keeps >= 1.5 pt clearance above inner well border (body y = 191 / panel y = 501).
        try await L10n.withLocale("en") {
            var demScreen = try PanelFixtures.processScreen()
            demScreen.panelAppearance = .dem
            demScreen.collaboration = makeSnapshot(peers: [driftClaude, longUnknown], activePeerCount: 1, omittedPeers: 2, scanComplete: false)
            demScreen.recentCalls = [
                ActivityStore.Call(date: Self.now, agent: "claude-code-very-long-agent-name", tool: "get_developer_storage_detailed_report")
            ]
            let demData = PanelData(demScreen)
            let demHeight = HistoryPlinth.panelHeight(screen: .agents, process: .init(), data: demData)
            let cue = CollaborationCue(peerID: driftClaude.peerID, target: .claudeCode, exchange: .mutualHealthCheck, count: 2, startTime: 0, pinnedWeight: 0.9)

            for width: CGFloat in [320, 380] {
                let bayX: Float = (Float(width) - HistoryPlinth.width) / 2
                let bayH = HistoryPlinth.bayHeight(screen: .agents, process: .init(), data: demData)
                let localTapeTop = HistoryPlinth.firstRowY + Float(AgentTarget.allCases.count) * HistoryPlinth.rowPitch
                let localTapeMaxY = localTapeTop + HistoryPlinth.agentTapeHeight
                let localStampMinX = HistoryPlinth.width - 18.0 - 14.5

                // Animated check: paper text strictly clears the 12 pt stampBox on the right inside the 240 pt bay.
                var animState = SwiftalPanelState(data: demData, theme: Theme(),
                                                  size: CGSize(width: width, height: demHeight),
                                                  pinnedPhase: nil, language: .en)
                animState.historyPlinth = HistoryPlinthState(screen: .agents)
                animState.collaborationCues = CollaborationCueBatch(railCue: cue, rowCues: [.claudeCode: cue], peerCues: [driftClaude.peerID: cue], lastExchange: last)
                let animBayView = HistoryPlinthView(panel: animState, state: HistoryPlinthState(screen: .agents),
                                                    actions: .init(), processes: SwiftalProcessController(.init()),
                                                    collaboration: CollaborationPresentation(
                                                        appearance: .dem, summary: demData.collaboration,
                                                        cues: animState.collaborationCues, options: animState.theme.options,
                                                        pinnedPhase: animState.pinnedPhase
                                                    ))
                let animScene = await SwiftalEngine(root: animBayView,
                                              viewport: .init(width: HistoryPlinth.bayWidth, height: bayH)).buildScene()
                let tapeRuns = animScene.textRuns.filter { $0.frame.y >= localTapeTop - 1 && $0.frame.maxY <= localTapeMaxY + 1 }
                #expect(!tapeRuns.isEmpty)
                for run in tapeRuns {
                    #expect(run.frame.maxX <= localStampMinX + 0.5,
                            "DEM tape text '\(run.text)' (\(run.frame.maxX)) overlapped stampBox (\(localStampMinX)) at \(width) pt")
                }

                // Static IC check: footer preserves priority badges ahead of 64-char client inside 240 pt bay bounds.
                var icState = SwiftalPanelState(data: demData, theme: Theme(options: DisplayOptions(increaseContrast: true)),
                                                size: CGSize(width: width, height: demHeight),
                                                pinnedPhase: 0, language: .en)
                icState.historyPlinth = HistoryPlinthState(screen: .agents)
                icState.collaborationCues.lastExchange = last
                let icBayView = HistoryPlinthView(panel: icState, state: HistoryPlinthState(screen: .agents),
                                                  actions: .init(), processes: SwiftalProcessController(.init()),
                                                  collaboration: CollaborationPresentation(
                                                      appearance: .dem, summary: demData.collaboration,
                                                      cues: icState.collaborationCues, options: icState.theme.options,
                                                      pinnedPhase: icState.pinnedPhase
                                                  ))
                let icScene = await SwiftalEngine(root: icBayView,
                                            viewport: .init(width: HistoryPlinth.bayWidth, height: bayH)).buildScene()
                let footerRuns = icScene.textRuns.filter { $0.frame.y >= localTapeMaxY }
                #expect(!footerRuns.isEmpty)
                let joinedFooter = footerRuns.map(\.text).joined(separator: " ")
                let partialBadge: String = L10n.text("collab.partialScan")
                let omittedBadge: String = L10n.text("collab.omitted", 2)
                let driftBadge: String = L10n.text("collab.drift")
                #expect(joinedFooter.contains(partialBadge), "Partial scan badge must not be pushed out by 64-char client")
                #expect(joinedFooter.contains(omittedBadge), "+2 more badge must not be pushed out by 64-char client")
                #expect(joinedFooter.contains(driftBadge), "CLI mismatch badge must not be pushed out by 64-char client")
                for run in footerRuns {
                    #expect(run.frame.x >= -0.5 && run.frame.maxX <= HistoryPlinth.width + 0.5,
                            "DEM footer '\(run.text)' escaped 240 pt bay at \(width) pt")
                }
                _ = bayX
            }
        }
    }

    @Test func lowPolishCueTrackerBoundsHighWaterClearsOnBootChangeAndHostPreservesStasis() throws {
        var tracker = CollaborationCueTracker()
        let second: UInt64 = 1_000_000_000

        // Blank bootID returns .empty.
        let blank = tracker.ingest(makeSnapshot(bootID: ""), nowUptimeNS: second, gpuNow: 1.0, animated: true)
        #expect(blank.batch == .empty && !blank.acceptedNewCue && !blank.bootChanged)

        // Seed boot-A with 1 peer and an impulse so lastExchange is populated.
        let p1 = makePeer(clientName: "claude-code", target: .claudeCode)
        _ = tracker.ingest(
            makeSnapshot(bootID: "boot-A", peers: [p1],
                         impulses: [CollaborationImpulse(peerID: p1.peerID, sequence: 1, uptimeNS: second, exchange: .handshake)]),
            nowUptimeNS: 2 * second, gpuNow: 2.0, animated: true
        )
        #expect(tracker.lastExchange != nil && tracker.highWater.count == 1)

        // Incomplete scan with 300 distinct peer UUIDs bounds highWater <= maxHighWaterMarks (256).
        let floodImpulses = (0..<300).map { i in
            CollaborationImpulse(peerID: UUID(), sequence: UInt64(i + 1), uptimeNS: 3 * second, exchange: .inboundRequest(.tool))
        }
        _ = tracker.ingest(
            makeSnapshot(bootID: "boot-A", peers: [p1], impulses: floodImpulses, scanComplete: false),
            nowUptimeNS: 4 * second, gpuNow: 3.0, animated: true
        )
        #expect(tracker.highWater.count <= CollaborationCueTracker.maxHighWaterMarks)

        // Complete authoritative scan evicts removed peers cleanly.
        _ = tracker.ingest(
            makeSnapshot(bootID: "boot-A", peers: [p1], scanComplete: true),
            nowUptimeNS: 5 * second, gpuNow: 4.0, animated: true
        )
        #expect(tracker.highWater.count == 1 && tracker.highWater[p1.peerID] == 1)

        // Boot change with NO impulses clears lastExchange and reports bootChanged == true.
        let reboot = tracker.ingest(makeSnapshot(bootID: "boot-B", peers: []), nowUptimeNS: second, gpuNow: 5.0, animated: true)
        #expect(reboot.bootChanged && tracker.lastExchange == nil && tracker.highWater.isEmpty)

        // Initial seed with 300 distinct peer UUIDs also enforces maxHighWaterMarks (256).
        var seedTracker = CollaborationCueTracker()
        let seedFlood = (0..<300).map { i in
            CollaborationImpulse(peerID: UUID(), sequence: UInt64(i + 1), uptimeNS: second, exchange: .inboundRequest(.tool))
        }
        _ = seedTracker.ingest(makeSnapshot(bootID: "boot-seed-cap", peers: [p1], impulses: seedFlood),
                               nowUptimeNS: 2 * second, gpuNow: 1.0, animated: true)
        #expect(seedTracker.highWater.count <= CollaborationCueTracker.maxHighWaterMarks)

        // PanelHost preserves standalone upstream .stasis load when reduceMotion == false && lowPower == false.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-stasis-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (defaults, cleanDefaults) = try isolatedDefaults()
        defer { cleanDefaults() }
        let model = AppModel(directory: dir, defaults: defaults, ticks: false)
        defer { model.shutdown() }
        let stasisTheme = Theme(options: DisplayOptions(reduceMotion: false, increaseContrast: false, load: .stasis, lowPower: false))
        let host = PanelHost(id: "stasis-test", model: model, theme: stasisTheme, confirm: { _, _ in })
        #expect(host.effectiveDisplayOptions.load == .stasis)
    }

    // MARK: - 4C. Repair Pass 2 Regressions (DEM Rail Coords, Inline 51-Entry Budget & 1:1 Parity, Denied Expiry, 17th-Peer Replay, Session Rack)

    @Test func r2DemRailMotionPrimitivesLandInsidePlacedRightFlankAt320And380Pt() async throws {
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        let peerID = UUID()
        let healthy = makePeer(id: peerID, clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy)
        screen.collaboration = makeSnapshot(peers: [healthy], activePeerCount: 1)

        let healthCue = CollaborationCue(peerID: peerID, target: .claudeCode, exchange: .mutualHealthCheck, count: 1, startTime: 0, pinnedWeight: 0.9)
        let faultCue = CollaborationCue(peerID: peerID, target: .claudeCode, exchange: .degradedFault(.outputFailed), count: 1, startTime: 0, pinnedWeight: 0.9)

        for width: CGFloat in [320, 380] {
            let layout = HistoryCasePodsLayout(panelWidth: Float(width), boardTop: HistoryPlinth.boardTop)
            let expectedBox = layout.agentCollabBox
            #expect(expectedBox.x >= 0 && expectedBox.maxX <= Float(width))
            #expect(expectedBox.y >= 0 && expectedBox.maxY <= Float(HistoryBoard.panelHeight))

            for (cue, layerIDs) in [
                (healthCue, [CollaborationMotionSlot.rail.layerID(.inbound), CollaborationMotionSlot.rail.layerID(.outbound)]),
                (faultCue, [CollaborationMotionSlot.rail.layerID(.fault)])
            ] {
                var state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: width, height: HistoryBoard.panelHeight),
                                              pinnedPhase: nil, language: .en)
                state.collaborationCues = CollaborationCueBatch(railCue: cue, rowCues: [.claudeCode: cue], peerCues: [peerID: cue], lastExchange: nil)
                let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                          viewport: .init(width: Float(width), height: Float(HistoryBoard.panelHeight))).buildScene()
                for id in layerIDs {
                    let layer = try #require(scene.spatialLayers.first { $0.id == id }, "missing mounted DEM AGENT pod layer \(id)")
                    let prims = scene.primitives.filter { $0.scrollGroup == UInt32(layer.groupId) }
                    #expect(!prims.isEmpty, "DEM AGENT pod motion layer \(id) emitted 0 primitives")
                    for prim in prims {
                        #expect(prim.frame.x >= expectedBox.x - 0.1 && prim.frame.maxX <= expectedBox.maxX + 0.1,
                                "DEM pod motion \(id) X \(prim.frame.x)..\(prim.frame.maxX) outside agentCollabBox \(expectedBox.x)..\(expectedBox.maxX) at \(width) pt")
                        #expect(prim.frame.y >= expectedBox.y - 0.1 && prim.frame.maxY <= expectedBox.maxY + 0.1,
                                "DEM pod motion \(id) Y \(prim.frame.y)..\(prim.frame.maxY) outside agentCollabBox \(expectedBox.y)..\(expectedBox.maxY) at \(width) pt")
                    }
                }
            }
        }
    }

    @Test func r2M1UnreadDeniedPeersExpireAfterTenSecondsAndStayCappedAt128() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-r2-m1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bootID = Alerts.bootID()
        let peerID = UUID()
        let peerPID: Int32 = 52100
        let peerURL = dir.appendingPathComponent("agents/peer-\(peerID.uuidString).json")
        defer {
            _ = chmod(peerURL.path, 0o600)
            try? FileManager.default.removeItem(at: dir)
        }

        let store = ActivityStore(directory: dir)
        var presence = ActivityStore.Presence(name: "claude-code", pid: peerPID, client: "claude-code",
                                              connectedAt: Self.now, lastSeen: Self.now, startToken: "505")
        presence.schema = ActivityStore.Presence.schemaVersion
        presence.peerID = peerID.uuidString
        presence.bootID = bootID
        presence.phase = .connected
        presence.evidence = .healthy
        presence.lastSeenAt = Self.now
        presence.lastReplyAt = Self.now
        presence.lastReplyUptimeNS = 10_000_000_000
        #expect(store.writePeer(presence))

        let liveProbe = ProcessProbe(
            bootID: bootID, uid: geteuid(),
            observe: { pid in pid == peerPID ? .running(start: 505, uid: geteuid()) : .gone },
            path: { _ in "/Applications/Cydeck.app/Contents/MacOS/cydeck" }
        )
        let deniedProbe = ProcessProbe(
            bootID: bootID, uid: geteuid(),
            observe: { _ in .denied },
            path: { _ in nil }
        )

        // 1) Verified -> unreadable file + denied probe: retained within 10 s, evicted strictly after 10 s.
        let poll1 = ActivityPoll()
        let fullScan = try #require(store.scanPeers(prune: false, probe: liveProbe))
        let t0: UInt64 = 10_000_000_000
        let r0 = poll1.reduce(bootID: bootID, uptimeNS: t0, scan: fullScan, registrations: [], siblingCLIBuildID: nil, probe: liveProbe)
        #expect(r0.agents.map(\.peerID) == [peerID.uuidString])

        #expect(chmod(peerURL.path, 0o000) == 0)
        let unreadableScan = try #require(store.scanPeers(prune: false, probe: deniedProbe))
        #expect(!unreadableScan.complete)
        let r5 = poll1.reduce(bootID: bootID, uptimeNS: t0 + 5_000_000_000, scan: unreadableScan, registrations: [], siblingCLIBuildID: nil, probe: deniedProbe)
        #expect(r5.agents.map(\.peerID) == [peerID.uuidString], "transient denial inside 10 s tolerates unread peer")
        let r11 = poll1.reduce(bootID: bootID, uptimeNS: t0 + 11_000_000_000, scan: unreadableScan, registrations: [], siblingCLIBuildID: nil, probe: deniedProbe)
        #expect(r11.agents.isEmpty, "unread denied peer must expire out of connectedAgents after 10 s")
        #expect(chmod(peerURL.path, 0o600) == 0)

        // 2) Verified -> nil scan + denied probe: evicted strictly after 10 s.
        let poll2 = ActivityPoll()
        let n0 = poll2.reduce(bootID: bootID, uptimeNS: t0, scan: fullScan, registrations: [], siblingCLIBuildID: nil, probe: liveProbe)
        #expect(n0.agents.count == 1)
        let n11 = poll2.reduce(bootID: bootID, uptimeNS: t0 + 11_000_000_000, scan: nil, registrations: [], siblingCLIBuildID: nil, probe: deniedProbe)
        #expect(n11.agents.isEmpty, "nil scan with denied probe must expire cached peer after 10 s")

        // 3) Bounded retention cap: > 128 cached peers stay strictly capped at <= 128.
        let capDir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-r2-cap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: capDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: capDir) }
        let capStore = ActivityStore(directory: capDir)
        for i in 0..<140 {
            let pid = Int32(55_000 + i)
            var p = ActivityStore.Presence(name: "claude-code", pid: pid, client: "claude-code",
                                           connectedAt: Self.now.addingTimeInterval(Double(i)),
                                           lastSeen: Self.now.addingTimeInterval(Double(i)),
                                           startToken: "\(1000 + i)")
            p.schema = ActivityStore.Presence.schemaVersion
            p.peerID = UUID().uuidString
            p.bootID = bootID
            p.phase = .connected
            p.evidence = .healthy
            p.lastSeenAt = Self.now
            p.lastReplyAt = Self.now
            p.lastReplyUptimeNS = t0
            #expect(capStore.writePeer(p))
        }
        let allLiveProbe = ProcessProbe(
            bootID: bootID, uid: geteuid(),
            observe: { pid in .running(start: UInt64(pid - 55_000 + 1000), uid: geteuid()) },
            path: { _ in "/Applications/Cydeck.app/Contents/MacOS/cydeck" }
        )
        // Current verified peers are NEVER discarded by the unread cap (all 140 returned on complete scan);
        // a subsequent failed/nil scan caps unread retention strictly at 128!
        let capPoll = ActivityPoll()
        let bigScan = try #require(capStore.scanPeers(prune: false, probe: allLiveProbe))
        #expect(bigScan.complete)
        let capResult = capPoll.reduce(bootID: bootID, uptimeNS: t0, scan: bigScan, registrations: [], siblingCLIBuildID: nil, probe: allLiveProbe)
        #expect(capResult.agents.count == 140, "complete scan must return all 140 verified peers without truncating current rows")

        let unreadAfterNil = capPoll.reduce(bootID: bootID, uptimeNS: t0 + 2_000_000_000, scan: nil, registrations: [], siblingCLIBuildID: nil, probe: allLiveProbe)
        #expect(unreadAfterNil.agents.count == ActivityPoll.maxRetainedConnected, "failed/nil scan must cap unread retention at 128")
    }

    @Test func r2M4WorstCaseCydeckAgtStaysWithin51InlineEntriesAndDemLiveParityHolds() async throws {
        // 1) Real populated CYDECK AGT WITH process tree intact (2 Trace chips!) + Back + 5 path-update rows (10 actions) + collab <= 51!
        var maxScreen = try PanelFixtures.processScreen()
        maxScreen.panelAppearance = .cydeck
        #expect(maxScreen.tree != nil, "process tree must remain intact so real Trace chips are included")
        maxScreen.agents = []
        maxScreen.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map {
            ($0, .init(state: .pathUpdateNeeded(registered: "/old/cydeck")))
        })
        let p = makePeer(clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy)
        maxScreen.collaboration = makeSnapshot(peers: [p], activePeerCount: 1)
        let maxState = SwiftalPanelState(data: PanelData(maxScreen), size: CGSize(width: 380, height: S.panelHeight),
                                         stratum: .agents, canGoBack: true, pinnedPhase: nil, language: .en)
        let maxScene = await SwiftalEngine(root: SwiftalMainPanelView(state: maxState, streams: .init(maxScreen)),
                                     viewport: .init(width: 380, height: Float(S.panelHeight))).buildScene()
        let traceChipLayers = maxScene.spatialLayers.filter { $0.id.hasPrefix("focus.agent.trace.") }
        #expect(traceChipLayers.count == 2, "real fixture process tree must mount both Claude Code and Codex Trace chips")
        let totalInlineEntries = maxScene.viewports3D.count + maxScene.spatialLayers.count
        // 2 (viewport + grid) + 3 (collab rail) + 2*(6 rail + 2 footer + 10 actions + 2 Trace chips) = 45 <= 51!
        #expect(totalInlineEntries <= 51, "populated worst-case CYDECK AGT with intact tree (\(totalInlineEntries)) must fit in 51-entry (4096 B) inline table")

        // 2) Live DEM PanelHost 1:1 mounted layer parity (sample-less loading, closed rail, AND open multi-target AGENT chamber).
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-r2-dem-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var demScreen = try PanelFixtures.processScreen()
        demScreen.panelAppearance = .dem
        let claudeID = UUID(), codexID = UUID()
        let claude = makePeer(id: claudeID, clientName: "claude-code", target: .claudeCode, phase: .connected, evidence: .healthy)
        let codex = makePeer(id: codexID, clientName: "codex", target: .codex, phase: .connected, evidence: .healthy)
        demScreen.collaboration = makeSnapshot(
            peers: [claude, codex], activePeerCount: 2,
            impulses: [CollaborationImpulse(peerID: claudeID, sequence: 1, uptimeNS: 1_000_000_000, exchange: .handshake)]
        )

        // 2A) Sample-less DEM loading host (`sample == nil` omits HistoryKeyRail): fresh impulse emits ZERO transitions!
        var loadingDem = demScreen
        loadingDem.sample = nil
        let (loadingDefaults, cleanLoadingDefaults) = try isolatedDefaults()
        defer { cleanLoadingDefaults() }
        let loadingModel = AppModel(directory: dir, defaults: loadingDefaults, ticks: false)
        defer { loadingModel.shutdown() }
        loadingModel.setPanelAppearance(.dem)
        let loadingHost = PanelHost(id: "r3-dem-loading", model: loadingModel, theme: Theme(), confirm: { _, _ in })
        let loadingSource = CurrentValueSubject<ScreenSnapshot, Never>(loadingDem)
        loadingHost.open(on: nil)
        loadingHost.crt.snapOpen()
        loadingHost.attachExposedContent(from: loadingSource.eraseToAnyPublisher())
        defer { loadingHost.close() }
        let loadingView = try #require(loadingHost.swiftalHostView)
        await loadingView.engine.waitUntilIdle()
        var loadingFresh = loadingDem
        loadingFresh.collaboration = makeSnapshot(
            peers: [claude], activePeerCount: 1,
            impulses: [CollaborationImpulse(peerID: claudeID, sequence: 2, uptimeNS: Proc.nowNs() - 100_000_000, exchange: .inboundRequest(.tool))]
        )
        loadingSource.send(loadingFresh)
        await loadingView.engine.waitUntilIdle()
        #expect(loadingHost.lastPlayedCollaborationTransitions.isEmpty, "sample-less DEM host must emit 0 unmounted collab.rail transitions")
        #expect(loadingHost.activeCollaborationLayerIDs.isEmpty)
        loadingHost.close()

        // 2B) Sampled DEM host: closed rail (exact 1 ID) + open AGENT chamber multi-target (exact 6 IDs: fault rail/chamber/tape/codex + mutual claudeCode).
        let (defaults, cleanDefaults) = try isolatedDefaults()
        defer { cleanDefaults() }
        let model = AppModel(directory: dir, defaults: defaults, ticks: false)
        defer { model.shutdown() }
        model.setPanelAppearance(.dem)
        let host = PanelHost(id: "r2-dem-parity", model: model, theme: Theme(), confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(demScreen)
        host.open(on: nil)
        host.crt.snapOpen()
        host.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { host.close() }
        let view = try #require(host.swiftalHostView)
        await view.engine.waitUntilIdle()
        #expect(host.appearance == .dem)

        // Closed DEM rail: exact 1 ID (`collab.rail.in`).
        let closedMounted = Set(await view.engine.buildScene().spatialLayers.map(\.id))
        await view.engine.waitUntilIdle()
        let beforeClosedPasses = view.engine.layoutPassCount
        let beforeClosedRoots = host.rootReplacementCount
        var demFresh1 = demScreen
        demFresh1.collaboration = makeSnapshot(
            peers: [claude, codex], activePeerCount: 2,
            impulses: [CollaborationImpulse(peerID: claudeID, sequence: 2, uptimeNS: Proc.nowNs() - 150_000_000, exchange: .inboundRequest(.tool))]
        )
        source.send(demFresh1)
        await view.engine.waitUntilIdle()
        #expect(host.rootReplacementCount == beforeClosedRoots)
        #expect(view.engine.layoutPassCount == beforeClosedPasses)
        #expect(Set(host.lastPlayedCollaborationTransitions.map(\.id)) == [CollaborationMotionSlot.rail.layerID(.inbound)])
        for tr in host.lastPlayedCollaborationTransitions {
            #expect(closedMounted.contains(tr.id), "closed DEM transition '\(tr.id)' must exist in mounted spatialLayers")
            #expect(tr.timeline.duration == 0.6 && tr.from.opacity == 1 && tr.to.opacity == 0)
        }

        // Open DEM AGENT chamber with multi-target cues (claudeCode mutualHealthCheck + codex degradedFault):
        // fault outranks mutualHealthCheck on rail/chamber/tape, while both target rows get their own exact channel IDs.
        host.openPlinth(.agents)
        await view.engine.waitUntilIdle()
        let openMounted = Set(await view.engine.buildScene().spatialLayers.map(\.id))
        await view.engine.waitUntilIdle()
        let beforeOpenPasses = view.engine.layoutPassCount
        let beforeOpenRoots = host.rootReplacementCount
        var demFresh2 = demFresh1
        demFresh2.collaboration = makeSnapshot(
            peers: [claude, codex], activePeerCount: 2,
            impulses: [
                CollaborationImpulse(peerID: claudeID, sequence: 3, uptimeNS: Proc.nowNs() - 100_000_000, exchange: .mutualHealthCheck),
                CollaborationImpulse(peerID: codexID, sequence: 1, uptimeNS: Proc.nowNs() - 90_000_000, exchange: .degradedFault(.outputFailed))
            ]
        )
        source.send(demFresh2)
        await view.engine.waitUntilIdle()
        #expect(host.rootReplacementCount == beforeOpenRoots)
        #expect(view.engine.layoutPassCount == beforeOpenPasses)
        let expectedOpenIDs: Set<String> = [
            CollaborationMotionSlot.rail.layerID(.fault),
            CollaborationMotionSlot.chamber.layerID(.fault),
            CollaborationMotionSlot.tape.layerID(.fault),
            CollaborationMotionSlot.row(.codex).layerID(.fault),
            CollaborationMotionSlot.row(.claudeCode).layerID(.inbound),
            CollaborationMotionSlot.row(.claudeCode).layerID(.outbound),
        ]
        #expect(Set(host.lastPlayedCollaborationTransitions.map(\.id)) == expectedOpenIDs)
        for tr in host.lastPlayedCollaborationTransitions {
            #expect(openMounted.contains(tr.id), "open DEM transition '\(tr.id)' must exist in mounted spatialLayers")
            #expect(tr.timeline.duration == 0.6 && tr.from.opacity == 1 && tr.to.opacity == 0)
        }

        // M5: Absent tape (0 calls, no error, no unknown clients, no detail badges) MUST NOT target unmounted `collab.tape.*`!
        var noTapeScreen = demFresh2
        noTapeScreen.recentCalls = []
        noTapeScreen.recordingError = nil
        noTapeScreen.collaboration = makeSnapshot(
            peers: [claude], activePeerCount: 1,
            impulses: [CollaborationImpulse(peerID: claudeID, sequence: 4, uptimeNS: Proc.nowNs() - 50_000_000, exchange: .degradedFault(.outputFailed))]
        )
        #expect(!HistoryPlinth.agentShowsTape(data: PanelData(noTapeScreen)))
        source.send(noTapeScreen)
        await view.engine.waitUntilIdle()
        let noTapeMounted = Set(await view.engine.buildScene().spatialLayers.map(\.id))
        #expect(!noTapeMounted.contains { $0.hasPrefix("collab.tape.") })
        #expect(host.lastPlayedCollaborationTransitions.contains { $0.id == CollaborationMotionSlot.chamber.layerID(.fault) })
        #expect(!host.lastPlayedCollaborationTransitions.contains { $0.id.hasPrefix("collab.tape.") },
                "M5: absent tape must never emit orphan collab.tape.* transitions")

        // M5: Single shared trailing teleprinter layout separates text | stampBox | arrowRect by >= 2 pt for 1 call and 2+ calls.
        let tapeRect = Rect2D(x: 0, y: 204, width: HistoryPlinth.bayWidth, height: HistoryPlinth.agentTapeHeight)
        let singleLayout = HistoryClutchView.teleprinterLayout(in: tapeRect, hasMore: false)
        #expect(singleLayout.arrowRect == nil)
        #expect(singleLayout.stampBox.x - singleLayout.textRect.maxX >= 2.0)
        let multiLayout = HistoryClutchView.teleprinterLayout(in: tapeRect, hasMore: true)
        let arrowRect = try #require(multiLayout.arrowRect)
        #expect(multiLayout.stampBox.x - multiLayout.textRect.maxX >= 2.0)
        #expect(arrowRect.x - multiLayout.stampBox.maxX >= 2.0, "M5: stampBox must clear multi-call arrow by >= 2 pt")
    }

    @Test func r2TrackerNeverReplaysOmittedSeventeenthPeerInsideFourSecondWindow() {
        let second: UInt64 = 1_000_000_000
        let visiblePeers = (0..<16).map { _ in makePeer(clientName: "claude-code", target: .claudeCode) }
        let omittedPeerID = UUID()
        var tracker = CollaborationCueTracker()

        // Seed on attach with 16 visible peers + 1 omitted peer (`omittedPeers == 1`).
        _ = tracker.ingest(makeSnapshot(bootID: "boot-17", peers: visiblePeers, activePeerCount: 17, omittedPeers: 1),
                           nowUptimeNS: 10 * second, gpuNow: 1.0, animated: true)

        // First delivery of impulse for the omitted 17th peer at t = 0: accepted.
        let omittedImpulse = CollaborationImpulse(peerID: omittedPeerID, sequence: 1, uptimeNS: 11 * second, exchange: .inboundRequest(.tool))
        let snap17 = makeSnapshot(bootID: "boot-17", peers: visiblePeers, activePeerCount: 17, omittedPeers: 1, impulses: [omittedImpulse])
        let first = tracker.ingest(snap17, nowUptimeNS: 11 * second + 100_000_000, gpuNow: 2.0, animated: true)
        #expect(first.acceptedNewCue)

        // Second identical repeat at +0.2 s: must NOT evict omittedPeerID's highWater mark.
        let secondPass = tracker.ingest(snap17, nowUptimeNS: 11 * second + 300_000_000, gpuNow: 2.2, animated: true)
        #expect(!secondPass.acceptedNewCue)

        // Third identical copy at +0.8 s (after the 0.6 s cue expired, still inside 4 s window): MUST NOT replay!
        let thirdPass = tracker.ingest(snap17, nowUptimeNS: 11 * second + 900_000_000, gpuNow: 2.8, animated: true)
        #expect(!thirdPass.acceptedNewCue && !thirdPass.batch.hasActiveCues, "omitted 17th peer impulse must never replay inside 4 s window")
    }

    @Test func r2DemSessionRackUsesActivePeerCountAloneWhenProcessShareIsNonZero() async throws {
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        // Process fixture has non-zero process-tree share for Claude Code / Codex, while collaboration has 0 active (1 checking).
        let checking = makePeer(clientName: "codex", target: .codex, verified: true, phase: .checking, evidence: .unknown)
        screen.collaboration = makeSnapshot(peers: [checking], activePeerCount: 0)
        let data = PanelData(screen)
        let demHeight = HistoryPlinth.panelHeight(screen: .agents, process: .init(), data: data)
        var state = SwiftalPanelState(data: data, size: CGSize(width: 380, height: demHeight),
                                      pinnedPhase: 0, language: .en)
        state.historyPlinth = HistoryPlinthState(screen: .agents)
        let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                  viewport: .init(width: 380, height: Float(demHeight))).buildScene()
        // In Option 2 240 pt AGENT bay, header left status plaque reports checking / 0 active rather than active session count.
        let agentKey = try #require(scene.accessibilityNodes.first { $0.identifier == "history.key.agents" })
        L10n.withLocale("en") {
            #expect(agentKey.value?.contains(L10n.text("collab.checking")) == true)
            #expect(agentKey.value?.contains("Active sessions") == false)
        }
    }

    // MARK: - 5. DEM Geometry Preservation & Registration Separation

    @Test func demRailCollaborationHardwareClearsAgentKeyBayCollarAndPreservesPlinthConstants() {
        #expect(HistoryPlinth.top == 265)
        #expect(HistoryPlinth.width == 240)
        #expect(HistoryProcessBayGeometry.bayTop == 24)
        #expect(HistoryProcessBayGeometry.expandedPanelHeight == HistoryBoard.panelHeight)
        #expect(HistoryUpdateBay.dockTop == HistoryTopProcessPlate.dockTop + HistoryTopProcessPlate.height + 6)

        for panelW: Float in [320, 360, 380] {
            let layout = HistoryCasePodsLayout(panelWidth: panelW, boardTop: HistoryPlinth.boardTop)
            let box = layout.agentCollabBox
            #expect(box.x >= layout.agentPod.x && box.maxX <= layout.agentPod.maxX, "collab box inside AGENT pod at \(panelW)")
            #expect(box.y >= layout.agentPod.y && box.maxY <= layout.agentPod.maxY, "collab box vertical bounds at \(panelW)")

            // Verify emitted primitives across all health tiers stay inside agentCollabBox & emit zero glow/shadow.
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
                    var out = PrimitiveEmitter(bounds: Rect2D(width: panelW, height: Float(HistoryBoard.panelHeight)))
                    DEMCollaboration.drawPodDetent(&out, in: box, summary: summary, last: nil, contrast: contrast, still: true)
                    #expect(!out.primitives.isEmpty)
                    for p in out.primitives {
                        #expect(p.frame.x >= box.x - 1.5 && p.frame.maxX <= box.maxX + 1.5,
                                "DEM pod detent primitive \(p.frame) escaped agentCollabBox (\(health), contrast=\(contrast), w=\(panelW))")
                        #expect(p.kind != .shadow && p.glowRadius == 0)
                    }
                }
            }
        }
    }

    @Test(arguments: [L10n.Language.en, .ko], [CGFloat(320), 380])
    func bothThemesRenderRichCollaborationWithoutClippingAndExposeAccessibility(_ language: L10n.Language, width: CGFloat) async throws {
        try await L10n.withLocale(language.rawValue) {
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
                let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(cydeckScreen)),
                                          viewport: .init(width: Float(width), height: Float(S.panelHeight))).buildScene()
                let agtRail = try #require(scene.accessibilityNodes.first { $0.identifier == PanelStratum.agents.focusID })
                #expect(agtRail.label?.contains(L10n.text("collab.drift")) == true, "\(language) \(width) lp=\(lowPower)")
                #expect(scene.accessibilityNodes.contains { $0.identifier == "client.local-mcp-probe" })
                for run in scene.textRuns {
                    #expect(run.frame.x >= 0 && run.frame.maxX <= Float(width) + 0.5,
                            "clipped run '\(run.text)' at \(width) \(language) lp=\(lowPower)")
                }
            }

            // 2) DEM Option 2 outer AGENT pod + open 240 pt AGENT bay
            var demScreen = try PanelFixtures.processScreen()
            demScreen.panelAppearance = .dem
            demScreen.collaboration = collab
            let demData = PanelData(demScreen)
            let demH = HistoryPlinth.panelHeight(screen: .agents, process: .init(), data: demData)
            var demState = SwiftalPanelState(data: demData, theme: Theme(),
                                             size: CGSize(width: width, height: demH),
                                             pinnedPhase: 0, language: language)
            demState.historyPlinth = HistoryPlinthState(screen: .agents)
            let demScene = await SwiftalEngine(root: SwiftalMainPanelView(state: demState, streams: .init(demScreen)),
                                         viewport: .init(width: Float(width), height: Float(demH))).buildScene()
            let agentKey = try #require(demScene.accessibilityNodes.first { $0.identifier == "history.key.agents" })
            #expect(agentKey.label?.hasPrefix(HistoryPlinthScreen.agents.title) == true)
            #expect(agentKey.value?.contains(L10n.text("collab.drift")) == true)
            #expect(agentKey.label?.hasSuffix(L10n.text("fault.warn")) == true, "registration warning suffix preserved")
        }
    }

    // MARK: - 6. Mandatory 2x Metal Visual Preview Generator (`CYDECK_COLLAB_PREVIEWS`)

    @Test func renderPhase2VisualPreviewsWhenRequested() async throws {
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

        func render(_ name: String, state: SwiftalPanelState) async throws {
            let result = try await SwiftalSnapshot.render(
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
            try await render("dem-rail-idle-\(wTag)", state: SwiftalPanelState(data: PanelData(idleScreen), size: closedSize, pinnedPhase: 0, language: .en))

            // Checking
            var checkingScreen = idleScreen
            checkingScreen.collaboration = makeSnapshot(peers: [checkingCodex], activePeerCount: 0)
            try await render("dem-rail-checking-\(wTag)", state: SwiftalPanelState(data: PanelData(checkingScreen), size: closedSize, pinnedPhase: 0, language: .en))

            // Verified healthy + mutual health pulse
            var healthyScreen = idleScreen
            healthyScreen.collaboration = makeSnapshot(peers: [healthyClaude], activePeerCount: 1)
            var healthyState = SwiftalPanelState(data: PanelData(healthyScreen), size: closedSize, pinnedPhase: 0, language: .en)
            let healthCue = CollaborationCue(peerID: claudeID, target: .claudeCode, exchange: .mutualHealthCheck, count: 2, startTime: 0, pinnedWeight: 0.9)
            healthyState.collaborationCues = CollaborationCueBatch(railCue: healthCue, rowCues: [.claudeCode: healthCue], peerCues: [claudeID: healthCue], lastExchange: nil)
            try await render("dem-rail-healthy-pulse-\(wTag)", state: healthyState)

            // Degraded fault + registration warning side-by-side
            var faultScreen = baseProcess
            faultScreen.panelAppearance = .dem
            faultScreen.collaboration = makeSnapshot(peers: [faultCodex], activePeerCount: 1)
            var faultState = SwiftalPanelState(data: PanelData(faultScreen), size: closedSize, pinnedPhase: 0, language: .en)
            let faultCue = CollaborationCue(peerID: codexID, target: .codex, exchange: .degradedFault(.outputFailed), count: 1, startTime: 0, pinnedWeight: 0.95)
            faultState.collaborationCues = CollaborationCueBatch(railCue: faultCue, rowCues: [.codex: faultCue], peerCues: [codexID: faultCue], lastExchange: nil)
            try await render("dem-rail-fault-regwarn-\(wTag)", state: faultState)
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
            let demOpenData = PanelData(demOpenScreen)
            let demOpenH = HistoryPlinth.panelHeight(screen: .agents, process: .init(), data: demOpenData)
            var state = SwiftalPanelState(data: demOpenData, theme: Theme(options: opts),
                                          size: CGSize(width: width, height: demOpenH),
                                          pinnedPhase: 0, language: .en)
            state.historyPlinth = HistoryPlinthState(screen: .agents)
            state.collaborationCues = CollaborationCueBatch(
                railCue: chamberCue,
                rowCues: [.claudeCode: chamberCue, .codex: inCue],
                peerCues: [claudeID: chamberCue, codexID: inCue],
                lastExchange: chamberLast
            )
            try await render(tag, state: state)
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
            try await render("cydeck-checking-\(wTag)", state: SwiftalPanelState(data: PanelData(cydeckChecking), size: size, stratum: .agents, pinnedPhase: 0, language: .en))

            // Healthy + cyan/green mutual health trace
            var hState = SwiftalPanelState(data: PanelData(cydeckHealthy), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            hState.collaborationCues = CollaborationCueBatch(railCue: chamberCue, rowCues: [.claudeCode: chamberCue], peerCues: [claudeID: chamberCue], lastExchange: chamberLast)
            try await render("cydeck-healthy-trace-\(wTag)", state: hState)

            // Degraded + mismatch + unknown client
            var dState = SwiftalPanelState(data: PanelData(cydeckDegraded), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            let fCue = CollaborationCue(peerID: codexID, target: .codex, exchange: .degradedFault(.outputFailed), count: 1, startTime: 0, pinnedWeight: 0.9)
            dState.collaborationCues = CollaborationCueBatch(railCue: fCue, rowCues: [.codex: fCue, .claudeCode: chamberCue], peerCues: [codexID: fCue, claudeID: chamberCue], lastExchange: chamberLast)
            try await render("cydeck-degraded-mismatch-\(wTag)", state: dState)

            // Low Power (flat plate + static last exchange + unknown client)
            var lpOpts = DisplayOptions(lowPower: true)
            lpOpts.load = .stasis
            var lpState = SwiftalPanelState(data: PanelData(cydeckDegraded), theme: Theme(options: lpOpts), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            lpState.collaborationCues.lastExchange = chamberLast
            try await render("cydeck-lowpower-\(wTag)", state: lpState)

            // Increase Contrast (static high-contrast)
            var icState = SwiftalPanelState(data: PanelData(cydeckDegraded), theme: Theme(options: DisplayOptions(increaseContrast: true)), size: size, stratum: .agents, pinnedPhase: 0, language: .en)
            icState.collaborationCues.lastExchange = chamberLast
            try await render("cydeck-ic-\(wTag)", state: icState)
        }
    }
}
