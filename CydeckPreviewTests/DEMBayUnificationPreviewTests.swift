import AppKit
import CoreGraphics
import CoreText
@testable import CydeckCore
import Foundation
import ImageIO
import Swiftal
import Testing
import UniformTypeIdentifiers
@testable import CydeckMenu
@testable import CydeckPreview

@Suite(.serialized)
@MainActor
struct DEMBayUnificationPreviewTests {
    private static func renderMetal(_ state: DEMBayUnificationState) async throws -> CGImage {
        try await DEMBayUnificationHostFactory.renderMetal(state)
    }

    private static func buildScene(_ state: DEMBayUnificationState) async -> RenderScene {
        await DEMBayUnificationHostFactory.buildScene(state)
    }

    private static func savePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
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

    // MARK: - 3. Live Interactive Studio Host Flow (Zero SIGABRT Regression)

    @Test func liveHostDrivesProductionPodsDrilldownAndBaysWithoutCrash() async throws {
        var initial = DEMBayUnificationState()
        initial.mode = .closed
        initial.showModeBar = true
        let store = DEMBayUnificationStore(initial)
        let host = try DEMBayUnificationHost(store: store)
        defer { host.retireSurface() }

        func tap(_ id: String, until check: @escaping @MainActor () -> Bool) async throws {
            let tapped = await host.tapAccessibilityControl(id: id)
            #expect(tapped, "expected interactive control \(id)")
            for _ in 0..<50 {
                if check() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("state did not update after tapping \(id)")
        }

        // Click non-CPU/MEM B2 tile (GPU) -> opens real GPU bay without falsely highlighting CPU radio button!
        try await tap("history.b2.gpu") { store.currentState.activeZone == .gpu }
        let gpuScene = await host.buildScene()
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

    // MARK: - 4. Production Option 2 2x Metal Visual Export (Marker- or Env-Gated)

    @Test func exportProductionOption2MetalSnapshotsWhenRequested() async throws {
        let marker = "/Volumes/InternalFast/build/cydeck-dem-opt2-prod-preview/.export-now"
        let outputDir: String
        if let env = ProcessInfo.processInfo.environment["CYDECK_DEM_OPT2_PROD_PREVIEW"], !env.isEmpty {
            outputDir = env
        } else if FileManager.default.fileExists(atPath: marker) {
            outputDir = "/Volumes/InternalFast/build/cydeck-dem-opt2-prod-preview"
        } else {
            return
        }
        let dir = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func renderPanel(_ name: String, state: SwiftalPanelState, process: SwiftalProcessPanelState = .init()) async throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let root = SwiftalMainPanelView(state: state, streams: streams, processes: SwiftalProcessController(process))
            let img = try await SwiftalSnapshot.render(
                root: root,
                viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)),
                scale: 2,
                clearColor: Ink.ground.rgba,
                streams: [streams.cpu, streams.gpu],
                animationClock: 0.4
            ).image
            try Self.savePNG(img, to: dir.appendingPathComponent(name))
        }

        func makePanel(
            screen: HistoryPlinthScreen? = nil,
            bay: MetricID? = nil,
            width: CGFloat = 380,
            language: L10n.Language = .ko,
            options: DisplayOptions = .init(),
            includeUnknown: Bool = false,
            includeCalls: Bool = true,
            process: SwiftalProcessPanelState = .init(),
            calm: Bool = false
        ) throws -> SwiftalPanelState {
            var preview = DEMBayUnificationState()
            preview.width = width
            preview.language = language
            preview.options = options
            preview.includeUnknownClient = includeUnknown
            preview.includeCalls = includeCalls
            preview.process = process
            var snap = DEMBayUnificationFixtures.screenSnapshot(for: preview)
            if calm {
                snap.agents = []
                snap.orphans = OrphanReport(observedAt: Date(), coverageSince: nil, coverageGaps: 0, processes: [])
                snap.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
                snap.collaboration = CollaborationSnapshot(bootID: "calm", peers: [], activePeerCount: 0, omittedPeers: 0, impulses: [], omittedImpulses: 0, targets: [], registryAvailable: true, scanComplete: true)
            }
            let data = PanelData(snap)
            let height: CGFloat
            if let screen {
                height = HistoryPlinth.panelHeight(screen: screen, process: process, data: data)
            } else if bay != nil {
                height = HistoryProcessBayGeometry.expandedPanelHeight
            } else {
                height = HistoryBoard.panelHeight
            }
            var state = SwiftalPanelState(
                data: data,
                theme: Theme(options: options),
                size: CGSize(width: width, height: height),
                pinnedPhase: 0,
                language: language
            )
            state.processState = process
            if !calm { state.collaborationCues = DEMBayUnificationFixtures.collaborationCues() }
            if let screen { state.historyPlinth = HistoryPlinthState(screen: screen, phase: .open) }
            if let bay { state.historyBay = HistoryBayState(zone: bay, phase: .open, generation: 1) }
            return state
        }

        var procTop = SwiftalProcessPanelState()
        procTop.metric = .cpu
        procTop.alerts = true
        procTop.thresholds[.cpu] = 85

        // 1. Closed board (380 KO, 320 KO, 380 EN, Low Power, Increase Contrast)
        try await renderPanel("01_closed_380_ko.png", state: try makePanel(width: 380, language: .ko, process: procTop), process: procTop)
        try await renderPanel("02_closed_320_ko.png", state: try makePanel(width: 320, language: .ko, process: procTop), process: procTop)
        try await renderPanel("03_closed_380_en.png", state: try makePanel(width: 380, language: .en, process: procTop), process: procTop)
        try await renderPanel("04_closed_380_lowpower.png", state: try makePanel(width: 380, language: .ko, options: .init(lowPower: true), process: procTop), process: procTop)
        try await renderPanel("05_closed_380_ic.png", state: try makePanel(width: 380, language: .ko, options: .init(increaseContrast: true), process: procTop), process: procTop)

        // 2. Open CPU tile bay (380 KO — verify clean sole-bridge coupling with zero HistoryKeyRail ghost gap)
        try await renderPanel("06_open_cpu_bay_380_ko.png", state: try makePanel(bay: .cpu, width: 380, language: .ko, process: procTop), process: procTop)

        // 3. Open PROC (top-level 5-group, drilled-down + inline trace, leftovers) at 380 KO + 320 KO
        try await renderPanel("07_proc_top_380_ko.png", state: try makePanel(screen: .trace, width: 380, language: .ko, process: procTop), process: procTop)
        try await renderPanel("08_proc_top_320_ko.png", state: try makePanel(screen: .trace, width: 320, language: .ko, process: procTop), process: procTop)

        var procDrill = procTop
        procDrill.drilledGroupID = "agents"
        if let tree = DEMBayUnificationFixtures.screenSnapshot(for: DEMBayUnificationState()).tree,
           let pid = ProcessTreeRows.leader(tree, metric: .cpu),
           let path = ProcessTreeRows.reveal(pid, in: tree, metric: .cpu) {
            procDrill.reveal(pid, token: tree.nodes[pid]?.startToken, in: tree)
            procDrill.drilledGroupID = path.expand.last
            procDrill.expanded.formUnion(path.expand)
        }
        try await renderPanel("09_proc_drill_380_ko.png", state: try makePanel(screen: .trace, width: 380, language: .ko, process: procDrill), process: procDrill)
        try await renderPanel("10_proc_drill_320_ko.png", state: try makePanel(screen: .trace, width: 320, language: .ko, process: procDrill), process: procDrill)

        var procLeft = procTop
        procLeft.tab = .orphan
        try await renderPanel("11_proc_leftovers_380_ko.png", state: try makePanel(screen: .trace, width: 380, language: .ko, process: procLeft), process: procLeft)
        try await renderPanel("12_proc_leftovers_320_ko.png", state: try makePanel(screen: .trace, width: 320, language: .ko, process: procLeft), process: procLeft)

        // 4. Open AGENT (connected + drift + conflict + ticker + unknown client) at 380 KO, 320 KO, 380 EN, Increase Contrast
        try await renderPanel("13_agent_380_ko.png", state: try makePanel(screen: .agents, width: 380, language: .ko, includeUnknown: true, process: procTop), process: procTop)
        try await renderPanel("14_agent_320_ko.png", state: try makePanel(screen: .agents, width: 320, language: .ko, includeUnknown: true, process: procTop), process: procTop)
        try await renderPanel("15_agent_380_en.png", state: try makePanel(screen: .agents, width: 380, language: .en, includeUnknown: true, process: procTop), process: procTop)
        try await renderPanel("16_agent_380_ic.png", state: try makePanel(screen: .agents, width: 380, language: .ko, options: .init(increaseContrast: true), includeUnknown: true, process: procTop), process: procTop)

        // 5. Open ALERT (ringing, quiet, unarmed) at 380 KO + 320 KO
        var alertRing = procTop
        alertRing.alerts = true
        alertRing.thresholds[.cpu] = 85
        var alertQuiet = procTop
        alertQuiet.alerts = true
        alertQuiet.thresholds[.cpu] = 1600
        var alertUnarmed = procTop
        alertUnarmed.alerts = false
        alertUnarmed.thresholds[.cpu] = 85

        try await renderPanel("17_alert_ringing_380_ko.png", state: try makePanel(screen: .alerts, width: 380, language: .ko, process: alertRing), process: alertRing)
        try await renderPanel("18_alert_ringing_320_ko.png", state: try makePanel(screen: .alerts, width: 320, language: .ko, process: alertRing), process: alertRing)
        try await renderPanel("19_alert_quiet_380_ko.png", state: try makePanel(screen: .alerts, width: 380, language: .ko, process: alertQuiet), process: alertQuiet)
        try await renderPanel("20_alert_unarmed_380_ko.png", state: try makePanel(screen: .alerts, width: 380, language: .ko, process: alertUnarmed), process: alertUnarmed)
        // 6. Repair Pass 1 visual proofs: stationary Low Power ALERT (wire on top of opaque wells!) & closed unarmed ALERT pod in IC
        try await renderPanel("21_alert_ringing_lowpower_380_ko.png", state: try makePanel(screen: .alerts, width: 380, language: .ko, options: .init(lowPower: true), process: alertRing), process: alertRing)
        try await renderPanel("22_closed_alert_unarmed_ic_380_ko.png", state: try makePanel(width: 380, language: .ko, options: .init(increaseContrast: true), process: alertUnarmed), process: alertUnarmed)
    }
}

/// The same check as in `CydeckMenuTests`, which is another module.
private extension TextRun {
    /// Nothing of the text is cut, and its lines have room in the frame.
    var isWhole: Bool {
        // No line break helps a character that is wider than the frame.
        if frame.width < 2 * font.size, text.contains(where: { font.width(of: String($0)) > frame.width + 0.8 }) { return false }
        // A line has air above and below its characters.
        if lineLimit == 1 { return font.width(of: text) <= frame.width + 0.8 && font.size <= frame.height + 0.8 }
        let whole = CoreTextMeasurer.shared.measure(text, font: font, maxWidth: frame.width)
        let shown = CoreTextMeasurer.shared.measure(text, font: font, maxWidth: frame.width, lineLimit: lineLimit)
        return whole.height <= shown.height && whole.height <= frame.height + 0.8
    }
}
