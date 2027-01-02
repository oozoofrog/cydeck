@_spi(Fixtures) @testable import CydeckCore
import Foundation
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor
struct HistoryAgentRequestTests {
    private static let peer = UUID()
    private static let now = Date(timeIntervalSince1970: 1_767_000_000)

    private func call(_ tool: String, _ detail: String? = nil, agent: String = "claude-code") -> ActivityStore.Call {
        ActivityStore.Call(date: Self.now, agent: agent, tool: tool, detail: detail, peer: Self.peer.uuidString)
    }

    private func demState(requests: AgentRequests = .init(), width: CGFloat = 360,
                          options: DisplayOptions = .init(), fans: Int = 2,
                          ice: ICEShieldLevel = .standard,
                          bay: HistoryBayState? = nil, plinth: HistoryPlinthState? = nil,
                          update: UpdateNotice? = nil, assembly: HistoryAssembly? = nil) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .dem
        screen.iceShield = ice
        if var sample = screen.sample {
            sample.sensors?.fans = Array(repeating: .init(rpm: 2200, minRPM: 1000, maxRPM: 5000), count: fans)
            screen.sample = sample
        }
        var state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                      size: CGSize(width: width, height: HistoryBoard.panelHeight),
                                      language: .en)
        state.requests = requests
        state.historyBay = bay
        state.historyPlinth = plinth
        state.softwareUpdate = update
        state.assembly = assembly
        return state
    }

    private func makeRequests(_ calls: [ActivityStore.Call], start: Double = 10, answer: Double? = 10.91,
                              held: Bool = false, carried: Bool = true) -> AgentRequests {
        var req = AgentRequests()
        for c in calls {
            let targets = AgentRequestTarget.targets(tool: c.tool, detail: c.detail) ?? []
            req.active.append(AgentRequest(call: c, targets: targets, start: start, answer: answer, held: held, carried: carried))
            for t in targets { req.traces[t] = c }
        }
        return req
    }

    // MARK: - 1. Tool Mapping & Non-Intersecting Mechanical Geometry

    @Test func everyMCPToolMapsToADemPhysicalTarget() {
        for tool in MCPServer.toolNames {
            let targets = AgentRequestTarget.targets(tool: tool, detail: nil) ?? []
            #expect(!targets.isEmpty, "\(tool) must map to at least one target")
            for target in targets {
                let withB1 = HistoryRequestTarget.place(for: target, hasB1: true)
                let noB1 = HistoryRequestTarget.place(for: target, hasB1: false)
                if target == .overview {
                    #expect(withB1 == .b1)
                    #expect(noB1 == .clock, "overview falls back to 12 o'clock clock when B1 is absent")
                }
            }
        }
    }

    @Test func mechanicalPushrodsAndRacksNeverIntersectSolidB2TilesAcrossFanCounts() throws {
        func hitsInterior(_ a: Point2D, _ b: Point2D, _ box: Rect2D) -> Bool {
            let xmin = min(a.x, b.x), xmax = max(a.x, b.x)
            let ymin = min(a.y, b.y), ymax = max(a.y, b.y)
            return xmax > box.x + 0.2 && xmin < box.maxX - 0.2 && ymax > box.y + 0.2 && ymin < box.maxY - 0.2
        }

        for fans in [0, 1, 2, 3] {
            let state = try demState(fans: fans)
            let board = HistoryBoard(state.data.screen.sample)
            let geo = HistoryRequestGeometry(board)
            #expect(!geo.mechanicalSegments.isEmpty)
            for seg in geo.mechanicalSegments {
                for id in MetricID.allCases {
                    let box = try #require(geo.tiles[id])
                    #expect(!hitsInterior(seg.a, seg.b, box),
                            "segment '\(seg.name)' intersected solid B2 tile '\(id.rawValue)' on \(fans)-fan board")
                }
            }
        }
    }

    // MARK: - 2. Target Folding, Wait Preservation, Consecutive Camshaft Presence

    @Test func threeB2TargetsStayIndividualAndFourCollapseToTwinRackSweep() throws {
        let three = makeRequests([call("get_top_processes", "cpu 5"), call("get_developer_storage")])
        let m3 = try demState(requests: three).demRequestMarks
        #expect(Set(m3.aims.map(\.place)) == [.procPod, .tile(.cpu), .tile(.disk)])
        #expect(!m3.hasSweep)

        let all = makeRequests([call("get_system_stats")])
        let mSweep = try demState(requests: all).demRequestMarks
        #expect(mSweep.aims.map(\.place) == [.sweep])
        #expect(mSweep.hasSweep)
        #expect(Set(mSweep.traces.keys) == Set(MetricID.allCases.map(HistoryRequestTarget.tile)))

        // wait_for tile and outer pods survive 4+ sweep collapse.
        var combined = makeRequests([call("wait_for", "memory_pressure_normal")], start: 9, answer: nil, held: true)
        combined.active.insert(contentsOf: all.active, at: 0)
        combined.traces.merge(all.traces) { a, _ in a }
        let mBoth = try demState(requests: combined).demRequestMarks
        #expect(Set(mBoth.aims.map(\.place)) == [.sweep, .tile(.memory)])
        let heldMem = try #require(mBoth.aim(for: .tile(.memory)))
        #expect(heldMem.answer == nil && heldMem.held)
    }

    @Test func consecutiveRequestsKeepCamshaftEngaged() throws {
        var req = makeRequests([call("get_developer_storage")], start: 10.0, answer: 10.91)
        let second = makeRequests([call("get_top_processes", "cpu 5")], start: 11.15, answer: 12.06)
        req.active.insert(contentsOf: second.active, at: 0)
        let marks = try demState(requests: req).demRequestMarks
        let presence = try #require(marks.camshaftPresence)
        #expect(abs(presence.since - (10.0 + HistoryRequestAim.camStartOffset)) < 1e-6)
        #expect(abs(presence.until - (12.06 + HistoryRequestAim.returnDuration)) < 1e-6)
        #expect(marks.crownStrokes == [10.0, 11.15])
    }

    // MARK: - 3. Board Deployment Modes & Accessibility Independence

    @Test func boardModesAndICEShieldRulesHold() throws {
        let req = makeRequests([call("get_developer_storage")])
        // ICE Shield .seal MUST NOT suppress DEM repeater mechanics.
        let sealed = try demState(requests: req, ice: .seal).demRequestMarks
        #expect(sealed.mode == .bareBoard && sealed.hasActiveRequests)

        // AGENT bay populates activeAgentTargets for clutch wheel boost.
        let agentBay = try demState(requests: req, plinth: HistoryPlinthState(screen: .agents)).demRequestMarks
        #expect(agentBay.mode == .agentBay)
        #expect(agentBay.activeAgentTargets == [.claudeCode])

        // 6 o'clock update bay suppresses board linkages.
        let notice = UpdateNotice(phase: .downloading(45), release: nil, attemptID: UUID())
        let upd = try demState(requests: req, update: notice).demRequestMarks
        #expect(upd.mode == .updateBay && !upd.usesBoardLinkages)

        // Theme shift assembly suppresses everything.
        let shifting = try demState(requests: req, assembly: HistoryAssembly(stands: true)).demRequestMarks
        #expect(shifting.mode == .suppressed && !shifting.hasActiveRequests)

        // Static modes keep 60-second traces only, zero active requests.
        for opts in [DisplayOptions(reduceMotion: true), DisplayOptions(increaseContrast: true),
                     DisplayOptions(load: .stasis, lowPower: true)] {
            let staticMarks = try demState(requests: req, options: opts).demRequestMarks
            #expect(!staticMarks.hasActiveRequests)
            #expect(staticMarks.traces[.tile(.disk)] == 0)
        }
    }

    // MARK: - 4. Mounted Layer Parity, No-Slip Pinion Rolling & Zero Glow

    @Test func gpuTransitionsHaveExact1To1MountedLayerParityAndZeroGlow() async throws {
        for req in [
            makeRequests([call("get_top_processes", "cpu 5")]),
            makeRequests([call("get_system_stats")]),
            makeRequests([call("get_developer_storage"), call("get_alerts")])
        ] {
            let state = try demState(requests: req, width: 360)
            let marks = state.demRequestMarks
            let board = HistoryBoard(state.data.screen.sample)
            let width = Float(state.size.width), height = Float(HistoryBoard.panelHeight)
            let podLayout = HistoryCasePodsLayout(panelWidth: width, panelHeight: height,
                                                  boardTop: HistoryPlinth.boardTop(state))
            let transitions = HistoryRequestDrive.transitions(for: marks, board: board, podLayout: podLayout,
                                                              podStageSize: Size2D(width: width, height: height))
            #expect(!transitions.isEmpty)

            let boardScene = await SwiftalEngine(root: HistoryBoardView(state: state),
                                                 viewport: HistoryBoard.size).buildScene()
            let podsView = HistoryCasePodsView(panel: state, process: .init(),
                                               collaboration: CollaborationPresentation(
                                                   appearance: .dem, summary: state.data.collaboration,
                                                   cues: .empty, options: state.theme.options
                                               ), onSelect: { _ in })
            let podsScene = await SwiftalEngine(root: podsView,
                                                viewport: Size2D(width: width, height: height)).buildScene()

            let mountedIDs = Set(boardScene.spatialLayers.map(\.id)).union(podsScene.spatialLayers.map(\.id))
            for move in transitions {
                #expect(mountedIDs.contains(move.id), "transition '\(move.id)' must match a mounted DEM spatial layer")
                // Strictly forbid digital/abstract opacity fades in DEM: every rigid mechanical part stays opacity == 1.0.
                #expect(move.from.opacity == 1 && move.to.opacity == 1,
                        "DEM mechanical transition '\(move.id)' must stay solid (opacity == 1), never fade digitally")
            }
            for layer in boardScene.spatialLayers + podsScene.spatialLayers where layer.id.hasPrefix(HistoryRequestDrive.prefix) {
                #expect(layer.declared.opacity == 1, "DEM request layer '\(layer.id)' must declare opacity == 1")
            }

            // No-slip pinion check on 4+ twin-rack bridge sweep: |theta * r| == bridgeTravel.
            if marks.hasSweep {
                let geo = HistoryRequestGeometry(board)
                let bridgeFwd = try #require(transitions.first { $0.id == HistoryRequestDrive.fwd("bridge") })
                let pinionFwd = try #require(transitions.first { $0.id == HistoryRequestDrive.fwd("pinionTop") })
                let dx = abs(bridgeFwd.to.translation.x)
                let arc = abs(pinionFwd.to.rotationEuler.z) * geo.pinionRadius
                #expect(abs(dx - arc) < 1e-3, "pinion rotation arc (\(arc)) must equal rack travel (\(dx)) with zero slip")
            }

            // Zero neon glow on all DEM request primitives.
            for prim in boardScene.primitives where prim.glowRadius > 0 {
                // Only verify request layer groups have zero glow.
                let reqGroups = Set(boardScene.spatialLayers.filter {
                    $0.id.hasPrefix("history.req.") || $0.id.hasPrefix("history.height.req.")
                }.map(\.groupId))
                if reqGroups.contains(UInt16(clamping: prim.scrollGroup)) {
                    Issue.record("DEM repeater primitive must not emit glowRadius > 0")
                }
            }
        }
    }

    @Test func idleAndStaticDemBoardsMountZeroAnimatedRequestLayers() async throws {
        let idle = try demState(requests: .init())
        let idleScene = await SwiftalEngine(root: HistoryBoardView(state: idle), viewport: HistoryBoard.size).buildScene()
        #expect(!idleScene.spatialLayers.contains { $0.id.hasPrefix(HistoryRequestDrive.prefix) })

        let active = makeRequests([call("get_system_stats")])
        let reduced = try demState(requests: active, options: DisplayOptions(reduceMotion: true))
        let reducedScene = await SwiftalEngine(root: HistoryBoardView(state: reduced), viewport: HistoryBoard.size).buildScene()
        #expect(!reducedScene.spatialLayers.contains { $0.id.hasPrefix(HistoryRequestDrive.prefix) })
    }

    @Test func agentBayClutchGearBoostsOnActiveRequestAndStopsInStillMode() {
        let base = HistoryClutchView.clientWheelRate(turns: true, sessions: 1, cpuPercent: 5, still: false, boosted: false)
        let boosted = HistoryClutchView.clientWheelRate(turns: true, sessions: 1, cpuPercent: 5, still: false, boosted: true)
        let still = HistoryClutchView.clientWheelRate(turns: true, sessions: 1, cpuPercent: 5, still: true, boosted: true)
        #expect(boosted > base)
        #expect(still == 0)
    }
}
