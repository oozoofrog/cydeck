import AppKit
import Swiftal
import Testing
@testable import CydeckMenu

@Suite(.serialized)
@MainActor
struct DEMBayUnificationPreviewTests {
    private static func buildScene(_ state: DEMBayUnificationState) async -> RenderScene {
        await DEMBayUnificationHostFactory.buildScene(state)
    }

    // MARK: - 1. Production Option 2 Geometry Parity Across 320 / 360 / 380 pt

    @Test(arguments: [CGFloat(320), 360, 380])
    func productionOption2PodsAndUnified240PtBaysStayInBounds(_ width: CGFloat) async throws {
        let expectedBayX = (Float(width) - HistoryProcessBayGeometry.bayWidth) / 2
        let expectedBayMaxX = expectedBayX + HistoryProcessBayGeometry.bayWidth

        // Closed state: pure 280 pt watch height, 3 clickable outer case pods strictly inside [0, width].
        var closed = DEMBayUnificationState()
        closed.mode = .closed
        closed.width = width
        closed.showModeBar = false
        #expect(closed.totalHeight == HistoryBoard.panelHeight)
        let closedScene = await Self.buildScene(closed)
        let podIDs = ["history.key.trace", "history.key.agents", "history.key.alerts"]
        for id in podIDs {
            let node = try #require(closedScene.accessibilityNodes.first { $0.identifier == id }, "missing pod \(id)")
            #expect(node.frame.x >= 0 && node.frame.maxX <= Float(width) + 0.5, "pod \(id) clipped at \(width)")
            #expect(node.frame.y >= 0 && node.frame.maxY <= Float(HistoryBoard.panelHeight) + 0.5)
            #expect(node.frame.width >= 28 && node.frame.height >= 36, "pod \(id) hit area too small at \(width)")
        }

        // Open 240 pt bays (PROC, AGENT, ALERT): exact 240 pt alignment matching HistoryProcessBayView (±0.5 pt).
        for mode in [DEMBayUnificationState.Mode.proc, .agent, .alert] {
            var state = DEMBayUnificationState()
            state.mode = mode
            state.width = width
            state.showModeBar = false
            let fullScene = await Self.buildScene(state)
            let plinthVP = try #require(fullScene.viewports3D.first { $0.id == "history.plinth" })
            #expect(abs(plinthVP.frame.x - expectedBayX) < 0.5 && abs(plinthVP.frame.maxX - expectedBayMaxX) < 0.5,
                    "\(mode) viewport escaped 240 pt bay at \(width)")
            let screen: HistoryPlinthScreen = mode == .proc ? .trace : (mode == .agent ? .agents : .alerts)
            let snap = DEMBayUnificationFixtures.screenSnapshot(for: state)
            let data = PanelData(snap)
            let bayH = HistoryPlinth.bayHeight(screen: screen, process: state.process, data: data)
            let panelState = SwiftalPanelState(data: data, theme: Theme(options: state.options),
                                               size: CGSize(width: width, height: state.totalHeight),
                                               pinnedPhase: 0, language: state.language)
            let bayView = HistoryPlinthView(panel: panelState, state: HistoryPlinthState(screen: screen),
                                            actions: .init(), processes: SwiftalProcessController(state.process),
                                            collaboration: CollaborationPresentation(
                                                appearance: .dem, summary: data.collaboration,
                                                cues: panelState.collaborationCues, options: state.options, pinnedPhase: 0
                                            ))
            let bayTextRuns = await SwiftalEngine(root: bayView, viewport: Size2D(width: HistoryPlinth.bayWidth, height: bayH),
                                            scale: 2, clearColor: .clear).buildScene().textRuns
            #expect(!bayTextRuns.isEmpty, "\(mode) emitted no bay text")
            #expect(bayTextRuns.contains { $0.text == "수납" }, "\(mode) @ \(width): missing localized Korean 수납 button")
            for run in bayTextRuns {
                #expect(run.frame.x >= -0.5, "\(mode) '\(run.text)' left overflow at \(width)")
                #expect(run.frame.maxX <= HistoryProcessBayGeometry.bayWidth + 0.5, "\(mode) '\(run.text)' right overflow at \(width)")
                #expect(run.isWhole, "\(mode) @ \(width): '\(run.text)' at \(run.font.size) in \(run.frame.width) × \(run.frame.height)")
            }
        }
    }

    // MARK: - 2. Low Power & Increase Contrast Zero-Shadow / Zero-Glow Invariant

    @Test func lowPowerAndIncreaseContrastEmitZeroShadowsOrGlowOnPodsAndBays() async {
        let variants: [(String, DisplayOptions)] = [
            ("lowPower", DisplayOptions(lowPower: true)),
            ("increaseContrast", DisplayOptions(increaseContrast: true))
        ]
        for (tag, opts) in variants {
            for mode in DEMBayUnificationState.Mode.allCases {
                var state = DEMBayUnificationState()
                state.mode = mode
                state.options = opts
                state.showModeBar = false
                let scene = await Self.buildScene(state)
                // M8: Validate each outer watch-case pod individually (non-empty!) AND the bay below.
                let layout = HistoryCasePodsLayout(panelWidth: Float(state.width), boardTop: HistoryPlinth.boardTop)
                for (podName, r) in [("proc", layout.procPod), ("agent", layout.agentPod), ("alert", layout.alertPod)] {
                    let podPrims = scene.primitives.filter { p in
                        p.frame.midX >= r.x && p.frame.midX <= r.maxX && p.frame.midY >= r.y && p.frame.midY <= r.maxY
                    }
                    #expect(!podPrims.isEmpty, "\(tag) \(mode) \(podName) emitted 0 primitives")
                    #expect(!podPrims.contains { $0.kind == .shadow }, "\(tag) \(mode) \(podName) emitted drop shadow")
                    #expect(!podPrims.contains { $0.glowRadius > 0 }, "\(tag) \(mode) \(podName) emitted positive glowRadius")
                }
                if mode != .closed {
                    let snap = DEMBayUnificationFixtures.screenSnapshot(for: state)
                    let data = PanelData(snap)
                    let panelState = SwiftalPanelState(data: data, theme: Theme(options: opts),
                                                       size: CGSize(width: state.width, height: state.totalHeight),
                                                       pinnedPhase: 0, language: state.language)
                    let bayPrims: [RenderPrimitive]
                    switch mode {
                    case .proc, .agent, .alert:
                        let screen: HistoryPlinthScreen = mode == .proc ? .trace : (mode == .agent ? .agents : .alerts)
                        let h = HistoryPlinth.bayHeight(screen: screen, process: state.process, data: data)
                        let v = HistoryPlinthView(panel: panelState, state: HistoryPlinthState(screen: screen),
                                                  actions: .init(), processes: SwiftalProcessController(state.process),
                                                  collaboration: CollaborationPresentation(
                                                      appearance: .dem, summary: data.collaboration,
                                                      cues: panelState.collaborationCues, options: opts, pinnedPhase: 0
                                                  ))
                        bayPrims = await SwiftalEngine(root: v, viewport: Size2D(width: HistoryPlinth.bayWidth, height: h),
                                                 scale: 2, clearColor: .clear).buildScene().primitives
                    case .refCPU, .refMEM:
                        let zone: MetricID = mode == .refCPU ? .cpu : .memory
                        let v = HistoryProcessBayView(bay: HistoryBayState(zone: zone, phase: .open, generation: 1),
                                                      board: HistoryBoard(snap.sample), readings: panelState.readings,
                                                      snapshot: snap.zoneProcesses, pressure: nil, options: opts,
                                                      focusedID: nil, language: state.language, onClose: {})
                        bayPrims = await SwiftalEngine(root: v, viewport: HistoryProcessBayGeometry.expandedStageSize,
                                                 scale: 2, clearColor: .clear).buildScene().primitives
                    case .closed:
                        bayPrims = []
                    }
                    #expect(!bayPrims.isEmpty, "\(tag) \(mode) emitted no bay primitives")
                    #expect(!bayPrims.contains { $0.kind == .shadow }, "\(tag) \(mode) emitted drop shadow")
                    #expect(!bayPrims.contains { $0.glowRadius > 0 }, "\(tag) \(mode) emitted positive glowRadius")
                }
            }
        }
    }

    // MARK: - 3. Live host flow

    @Test func liveHostDrivesProductionPodsDrilldownAndBaysWithoutCrash() async throws {
        var initial = DEMBayUnificationState()
        initial.mode = .closed
        initial.showModeBar = true
        let store = DEMBayUnificationStore(initial)
        let host = try DEMBayUnificationHostFactory.makeLiveHost(store: store)
        defer { host.retire() }

        func buildScene() async -> RenderScene {
            let state = store.currentState
            return await host.engine.buildScene(viewport: .init(width: Float(state.width), height: Float(state.totalHeight)), scale: 2)
        }
        func tap(_ id: String, until check: @escaping @MainActor () -> Bool) async throws {
            let node = try #require(await buildScene().accessibilityNodes.first { $0.identifier == id }, "missing \(id)")
            #expect(host.engine.handleTap(at: Point2D(x: node.frame.midX, y: node.frame.midY)), "expected interactive control \(id)")
            for _ in 0..<50 {
                if check() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("state did not update after tapping \(id)")
        }

        // Click non-CPU/MEM B2 tile (GPU) -> opens real GPU bay without falsely highlighting CPU radio button!
        try await tap("history.b2.gpu") { store.currentState.activeZone == .gpu }
        let gpuScene = await buildScene()
        let cpuRadio = try #require(gpuScene.accessibilityNodes.first { $0.identifier == "unify.mode.refCPU" })
        #expect(!cpuRadio.isSelected, "L1: GPU bay must NOT highlight CPU radio button")
        // Click outer watch-case PROC pod -> opens 240 pt PROC bay
        try await tap("history.key.trace") { store.currentState.mode == .proc && store.currentState.activeZone == nil }
        // Click outer watch-case AGENT pod -> opens 240 pt AGENT bay & tap connected row info plaque to witness context menu
        try await tap("history.key.agents") { store.currentState.mode == .agent }
        try await tap(PanelFocus.row(.claudeCode).id) { store.lastContextMenuTarget == .claudeCode }
        // Click outer watch-case ALERT pod -> opens 240 pt ALERT bay
        try await tap("history.key.alerts") { store.currentState.mode == .alert }
        // Click stow latch -> closes cleanly back to 280 pt board
        try await tap("history.plinth.close") { store.currentState.mode == .closed }
    }
}
