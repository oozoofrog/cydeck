import AppKit
import Combine
import Swiftal
import Testing

@_spi(Fixtures) @testable import CydeckCore
@testable import CydeckMenu

/// The DEM screens under the board: hanging scales, dog clutches, and the stop bar with its bell.
@MainActor
struct HistoryPlinthTests {
    private static func state(_ screen: HistoryPlinthScreen?, phase: HistoryPlinthState.Phase = .open, snapshot: ScreenSnapshot? = nil,
                              process: SwiftalProcessPanelState = .init(),
                              options: DisplayOptions = .init(), language: L10n.Language = .en, width: CGFloat = 360) throws -> SwiftalPanelState {
        var data = try snapshot ?? PanelFixtures.processScreen()
        data.panelAppearance = .dem
        let panelData = PanelData(data)
        let h = screen.map { HistoryPlinth.panelHeight(screen: $0, process: process, data: panelData) } ?? HistoryBoard.panelHeight
        var state = SwiftalPanelState(data: panelData, theme: Theme(options: options),
                                      size: CGSize(width: width, height: h),
                                      pinnedPhase: 0, language: language)
        state.processState = process
        state.historyPlinth = screen.map { HistoryPlinthState(screen: $0, phase: phase) }
        return state
    }

    /// Drilled-down state for the heaviest process (matches explicit `traceProcess` navigation).
    private static func heaviest(_ tree: ProcessTree?, metric: OriginMetric = .cpu) -> SwiftalProcessPanelState {
        var process = SwiftalProcessPanelState()
        process.metric = metric
        if let tree, let pid = ProcessTreeRows.leader(tree, metric: metric),
           let path = ProcessTreeRows.reveal(pid, in: tree, metric: metric) {
            process.reveal(pid, token: tree.nodes[pid]?.startToken, in: tree)
            process.drilledGroupID = path.expand.last
            process.expanded.formUnion(path.expand)
        }
        return process
    }

    private static func root(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState) -> SwiftalMainPanelView {
        SwiftalMainPanelView(state: state, streams: .init(state.data.screen), processes: SwiftalProcessController(process))
    }

    private static func scene(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState = .init()) async -> RenderScene {
        await SwiftalEngine(root: root(state, process), viewport: .init(width: Float(state.size.width), height: Float(state.size.height)),
                      scale: 2, clearColor: .clear).buildScene()
    }

    /// Every screen in the states that change its layout.
    private static func views(_ language: L10n.Language) throws -> [(name: String, screen: HistoryPlinthScreen, snapshot: ScreenSnapshot, process: SwiftalProcessPanelState)] {
        try L10n.withLocale(language.rawValue) {
            let full = try PanelFixtures.processScreen()
            var loading = full, empty = full, many = full, idle = full
            (loading.tree, loading.orphans) = (nil, nil)
            (empty.orphans, empty.terminations) = (OrphanReport(observedAt: Date(), coverageSince: nil, coverageGaps: 0, processes: []), [])
            many.recentCalls = (0..<6).map { .init(date: Date(timeIntervalSince1970: 650_000_000), agent: "claude-desktop", tool: ["get_developer_storage", "diagnose_system"][$0 % 2]) }
            many.recordingError = "disk full"
            (idle.agents, idle.recentCalls) = ([], [])
            idle.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
            var crowded = full
            crowded.orphans = try crowd(full)
            let trace = heaviest(full.tree)
            var gone = SwiftalProcessPanelState()
            gone.goneTarget = .token(pid: 4000, startToken: "stale")
            var orphan = trace, alarm = trace, denied = trace, quiet = trace, memory = heaviest(full.tree, metric: .memory)
            orphan.tab = .orphan
            alarm.alerts = true
            (quiet.alerts, quiet.thresholds) = (true, [.cpu: 1600])
            (denied.alertMessage, denied.offerSettings) = ("alerts.allow", true)
            (memory.alerts, memory.thresholds) = (true, [.memory: 1024])
            return [("trace", .trace, full, trace), ("trace-mem", .trace, full, memory), ("trace-origin", .trace, full, .init()), ("trace-loading", .trace, loading, .init()), ("trace-gone", .trace, full, gone),
                    ("left", .trace, full, orphan), ("left-none", .trace, empty, orphan), ("left-crowd", .trace, crowded, orphan),
                    ("agents", .agents, full, trace), ("agents-calls", .agents, many, trace), ("agents-idle", .agents, idle, trace),
                    ("alerts-ring", .alerts, full, alarm), ("alerts-off", .alerts, full, trace), ("alerts-quiet", .alerts, full, quiet),
                    ("alerts-denied", .alerts, full, denied), ("alerts-mem", .alerts, full, memory), ("alerts-loading", .alerts, loading, .init())]
        }
    }

    /// Four processes that a session left behind.
    private static func crowd(_ snapshot: ScreenSnapshot) throws -> OrphanReport {
        let report = try #require(snapshot.orphans), row = try #require(report.processes.first)
        let rows = (0..<4).map { OrphanReport.Row(pid: 8000 + $0, startToken: row.startToken, name: "worker\($0)", memoryBytes: row.memoryBytes, cpuSeconds: row.cpuSeconds,
                                                 startedAt: row.startedAt, session: row.session, endedAt: row.endedAt, endedAfter: row.endedAfter, agent: row.agent) }
        return OrphanReport(observedAt: report.observedAt, coverageSince: report.coverageSince, coverageGaps: 0, processes: rows)
    }

    private static func identifiers(_ scene: RenderScene) -> [String] { scene.accessibilityNodes.compactMap(\.identifier) }

    private static func node(_ id: String, _ scene: RenderScene) throws -> AccessibilityNode {
        try #require(scene.accessibilityNodes.first { $0.identifier == id }, "\(id)")
    }

    // MARK: - Option 2 Outer Watch-Case Physical Appendages (Zero Bottom Key Rail)

    @Test(arguments: [CGFloat(320), 360, 380], [L10n.Language.ko, .en])
    func threeOuterCasePodsMountCleanlyWithoutOverlapOrClipping(width: CGFloat, language: L10n.Language) async throws {
        let scene = await Self.scene(try Self.state(nil, language: language, width: width))
        let keys = try HistoryPlinthScreen.allCases.map { try Self.node("history.key." + $0.rawValue, scene) }
        #expect(keys.count == 3)
        for key in keys {
            #expect(key.frame.x >= 0 && key.frame.maxX <= Float(width) + 0.5, "pod \(key.identifier ?? "") horizontal clip at \(width)")
            #expect(key.frame.y >= 0 && key.frame.maxY <= Float(HistoryBoard.panelHeight) + 0.5, "pod \(key.identifier ?? "") vertical clip")
            #expect(key.frame.width >= 28 && key.frame.height >= 36, "pod \(key.identifier ?? "") hit target too small at \(width)")
        }
        // Zero overlap between any outer pod and any B1/B2 tile hit area!
        let b2Nodes = try MetricID.allCases.map { try Self.node("history.b2." + $0.rawValue, scene) }
        #expect(b2Nodes.count == 6)
        for key in keys {
            for tile in b2Nodes {
                let overlapsX = key.frame.maxX > tile.frame.x + 0.5 && key.frame.x < tile.frame.maxX - 0.5
                let overlapsY = key.frame.maxY > tile.frame.y + 0.5 && key.frame.y < tile.frame.maxY - 0.5
                #expect(!(overlapsX && overlapsY), "pod \(key.identifier ?? "") overlapped tile \(tile.identifier ?? "") at \(width)")
            }
        }
        #expect(HistoryPlinth.state(in: scene) == nil && !Self.identifiers(scene).contains("history.plinth.close"))
    }

    /// The board and its 3 outer case pods do not shift when a 240 pt bay opens underneath.
    @Test(arguments: HistoryPlinthScreen.allCases)
    func theBoardStaysWhereItIs(_ screen: HistoryPlinthScreen) async throws {
        let closed = await Self.scene(try Self.state(nil)), open = await Self.scene(try Self.state(screen))
        for id in ["history.b1"] + MetricID.allCases.map({ "history.b2." + $0.rawValue }) + HistoryPlinthScreen.allCases.map({ "history.key." + $0.rawValue }) {
            #expect(try Self.node(id, closed).frame == Self.node(id, open).frame, "\(id)")
        }
        #expect(HistoryPlinth.state(in: open) == HistoryPlinthState(screen: screen))
        #expect(try Self.node("history.key." + screen.rawValue, open).isSelected)
    }

    @Test func aRedFlagNamesTheScreenThatWaits() async throws {
        let data = PanelData(try PanelFixtures.processScreen()), calm = PanelData(try PanelFixtures.screen())
        var armed = SwiftalProcessPanelState()
        #expect(HistoryPlinthScreen.trace.wantsAttention(data, armed) && !HistoryPlinthScreen.trace.wantsAttention(calm, armed))
        #expect(HistoryPlinthScreen.agents.wantsAttention(data, armed), "Codex needs a new path")
        #expect(!HistoryPlinthScreen.alerts.wantsAttention(data, armed), "the rule is off")
        armed.alerts = true
        #expect(HistoryPlinthScreen.alerts.wantsAttention(data, armed) && !HistoryPlinthScreen.alerts.wantsAttention(calm, armed))
        // The flag is not only a colour.
        let words = L10n.withLocale("en") { L10n.text("fault.warn") }
        let keys = await Self.scene(try Self.state(.trace, process: armed), armed).accessibilityNodes.filter { $0.identifier?.hasPrefix("history.key.") == true }
        #expect(keys.count == 3 && keys.allSatisfy { $0.label?.hasSuffix(words) == true }, "\(keys.map(\.label))")
    }

    @Test(arguments: [L10n.Language.ko, .en, .ja, .de], [CGFloat(320), 360, 380])
    func plinthKeysUseDiegeticEnglishEngravingsAndLocalizedAccessibility(_ language: L10n.Language, width: CGFloat) async throws {
        let calm = try PanelFixtures.screen()
        let scene = await Self.scene(try Self.state(nil, snapshot: calm, language: language, width: width))
        let layout = HistoryCasePodsLayout(panelWidth: Float(width), boardTop: HistoryPlinth.boardTop)
        let podRects = [layout.procPod, layout.agentPod, layout.alertPod]
        let podRuns = scene.textRuns.filter { run in
            podRects.contains { rect in
                run.frame.midX >= rect.x - 1 && run.frame.midX <= rect.maxX + 1
                    && run.frame.midY >= rect.y - 1 && run.frame.midY <= rect.maxY + 1
            } && run.color != HistoryFoundry.rivetShadow.opacity(0.92)
        }
        let texts = Set(podRuns.map(\.text))
        #expect(texts == Set(["PROC", "AGENT", "ALERT"]), "expected PROC/AGENT/ALERT pod stamps at \(width), got \(texts)")
        for run in podRuns {
            let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
            #expect(measured <= run.frame.width + 0.6, "\(run.text) clipped inside pod stamp at \(width)")
        }
        try L10n.withLocale(language.rawValue) {
            for screen in HistoryPlinthScreen.allCases {
                let keyNode = try Self.node("history.key." + screen.rawValue, scene)
                #expect(keyNode.label?.hasPrefix(screen.title) == true, "\(language) \(screen): \(keyNode.label ?? "-")")
                #expect(keyNode.help == L10n.text("plinth.keyHelp"))
            }
        }
    }

    @Test func plinthKeyEngravingsMeetContrastOnRestingAndDepressedFaces() {
        func light(_ color: ColorRGBA) -> Double {
            func linear(_ c: Float) -> Double { c <= 0.04045 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
        }
        func ratio(_ a: ColorRGBA, _ b: ColorRGBA) -> Double {
            let la = light(a), lb = light(b)
            return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
        }
        // Verify every machined DEM detent key & nameplate patina tone meets >= 4.5:1 WCAG contrast on both gradient endpoints.
        let metals = [HistoryFoundry.brass, HistoryFoundry.brassBright, HistoryFoundry.verdigrisBright,
                      HistoryFoundry.rustBright, HistoryFoundry.copper, HistoryFoundry.amberWarm]
        for metal in metals {
            for down in [false, true] {
                let tone = HistoryFoundry.machinedTone(for: metal, down: down, enabled: true)
                #expect(ratio(tone.ink, tone.top) >= 4.5, "tone top \(metal) down=\(down): \(ratio(tone.ink, tone.top))")
                #expect(ratio(tone.ink, tone.bottom) >= 4.5, "tone bottom \(metal) down=\(down): \(ratio(tone.ink, tone.bottom))")
            }
        }
        let disabledTone = HistoryFoundry.machinedTone(for: HistoryFoundry.brass, down: false, enabled: false)
        #expect(ratio(disabledTone.ink, disabledTone.top) >= 4.5)
        #expect(ratio(disabledTone.ink, disabledTone.bottom) >= 4.5)
        // Verify aged vellum teleprinter paper tape & odometer drum window contrast >= 4.5:1.
        #expect(ratio(HistoryFoundry.rivetShadow, HistoryClutchView.agedTapeTop) >= 4.5)
        #expect(ratio(HistoryFoundry.rivetShadow, HistoryClutchView.agedTapeBottom) >= 4.5)
        #expect(ratio(HistoryFoundry.ivory, HistoryFoundry.rivetShadow) >= 4.5)
        #expect(ratio(HistoryFoundry.amber, HistoryFoundry.sootCharcoal) >= 4.5)
        #expect(ratio(HistoryFoundry.amber, HistoryFoundry.rivetShadow) >= 4.5)
    }

    @Test func lowPowerEmitsZeroShadowsOrGlowAcrossPodsAndAll240PtBays() async throws {
        let full = try PanelFixtures.processScreen()
        let procState = Self.heaviest(full.tree)
        var orphanState = procState
        orphanState.tab = .orphan
        var ringing = procState
        ringing.alerts = true
        var quiet = procState
        quiet.alerts = true
        quiet.thresholds = [.cpu: 1600]
        let cases: [(String, HistoryPlinthScreen?, SwiftalProcessPanelState)] = [
            ("closed", nil, ringing),
            ("proc-top", .trace, .init()),
            ("proc-drill", .trace, procState),
            ("proc-leftovers", .trace, orphanState),
            ("agents", .agents, procState),
            ("alerts-ring", .alerts, ringing),
            ("alerts-quiet", .alerts, quiet)
        ]
        let modes: [(String, DisplayOptions)] = [
            ("lowPower", .init(lowPower: true)),
            ("increaseContrast", .init(increaseContrast: true)),
            ("lowPower+IC", .init(increaseContrast: true, lowPower: true))
        ]
        for (modeName, options) in modes {
            for (name, screen, process) in cases {
                let panelState = try Self.state(screen, snapshot: full, process: process, options: options, language: .ko, width: 380)
                let scene = await Self.scene(panelState, process)
                if let screen {
                    let h = HistoryPlinth.bayHeight(screen: screen, process: process, data: panelState.data)
                    let bayView = HistoryPlinthView(panel: panelState, state: HistoryPlinthState(screen: screen),
                                                    actions: .init(), processes: SwiftalProcessController(process),
                                                    collaboration: CollaborationPresentation(
                                                        appearance: .dem, summary: panelState.data.collaboration,
                                                        cues: panelState.collaborationCues, options: options, pinnedPhase: panelState.pinnedPhase
                                                    ))
                    let bayScene = await SwiftalEngine(root: bayView, viewport: Size2D(width: HistoryPlinth.bayWidth, height: h),
                                                 scale: 2, clearColor: .clear).buildScene()
                    #expect(!bayScene.primitives.isEmpty, "\(modeName) \(name) emitted no bay primitives")
                    #expect(!bayScene.primitives.contains { $0.kind == .shadow }, "\(modeName) \(name) emitted drop shadow in bay")
                    #expect(!bayScene.primitives.contains { $0.glowRadius > 0 }, "\(modeName) \(name) emitted glow in bay")
                }
                // Outer case pods stay strictly shadow-free and glow-free in Low Power & Increase Contrast (per-pod non-empty check).
                let layout = HistoryCasePodsLayout(panelWidth: 380, boardTop: HistoryPlinth.boardTop)
                for (podName, r) in [("proc", layout.procPod), ("agent", layout.agentPod), ("alert", layout.alertPod)] {
                    let podPrims = scene.primitives.filter { p in
                        p.frame.midX >= r.x && p.frame.midX <= r.maxX && p.frame.midY >= r.y && p.frame.midY <= r.maxY
                    }
                    #expect(!podPrims.isEmpty, "\(modeName) \(name) \(podName) pod emitted 0 primitives")
                    #expect(!podPrims.contains { $0.kind == .shadow }, "\(modeName) \(name) \(podName) pod emitted drop shadow")
                    #expect(!podPrims.contains { $0.glowRadius > 0 }, "\(modeName) \(name) \(podName) pod emitted glow")
                }
            }
        }
    }

    @Test func upperBoardIronPlateKeepsShadowParityInIncreaseContrast() async throws {
        var out = PrimitiveEmitter(bounds: Rect2D(width: 80, height: 40))
        HistoryFoundry.ironPlate(&out, [Rect2D(x: 4, y: 4, width: 40, height: 20)], contrast: true)
        #expect(out.primitives.contains { $0.kind == .shadow }, "H1: ironPlate with default shadows=true must keep shadow in IC for upper-board parity")

        var suppressed = PrimitiveEmitter(bounds: Rect2D(width: 80, height: 40))
        HistoryFoundry.ironPlate(&suppressed, [Rect2D(x: 4, y: 4, width: 40, height: 20)], contrast: true, shadows: false)
        #expect(!suppressed.primitives.contains { $0.kind == .shadow })

        // Verify the closed DEM upper board still emits ironPlate shadows in IC mode.
        let icClosed = await Self.scene(try Self.state(nil, options: .init(increaseContrast: true)))
        let upperShadows = icClosed.primitives.filter { $0.kind == .shadow }
        #expect(!upperShadows.isEmpty, "H1: upper DEM board must preserve ironPlate shadow primitives in IC mode")
    }

    @Test(arguments: [CGFloat(320), 360, 380])
    func unified240PtBayChassisAlignsExactlyWithProcessBay(_ width: CGFloat) async throws {
        let full = try PanelFixtures.processScreen()
        let expectedX = (Float(width) - HistoryProcessBayGeometry.bayWidth) / 2
        let expectedMaxX = expectedX + HistoryProcessBayGeometry.bayWidth
        #expect(HistoryPlinth.width == HistoryProcessBayGeometry.bayWidth)
        #expect(HistoryPlinth.top == HistoryTopProcessPlate.dockTop)

        var ringing = SwiftalProcessPanelState()
        ringing.alerts = true
        ringing.thresholds[.cpu] = 85

        for (screen, process) in [(HistoryPlinthScreen.trace, SwiftalProcessPanelState()), (.agents, SwiftalProcessPanelState()), (.alerts, ringing)] {
            let panelState = try Self.state(screen, snapshot: full, process: process, language: .ko, width: width)
            let h = HistoryPlinth.bayHeight(screen: screen, process: process, data: panelState.data)
            let bayView = HistoryPlinthView(panel: panelState, state: HistoryPlinthState(screen: screen),
                                            actions: .init(), processes: SwiftalProcessController(process),
                                            collaboration: CollaborationPresentation(
                                                appearance: .dem, summary: panelState.data.collaboration,
                                                cues: panelState.collaborationCues, options: .init(), pinnedPhase: panelState.pinnedPhase
                                            ))
            let bayScene = await SwiftalEngine(root: bayView, viewport: Size2D(width: HistoryPlinth.bayWidth, height: h),
                                         scale: 2, clearColor: .clear).buildScene()
            #expect(!bayScene.textRuns.isEmpty, "\(screen) emitted no bay text at \(width)")
            #expect(bayScene.textRuns.contains { $0.text == "수납" }, "\(screen) missing flush copper 수납 latch")
            for run in bayScene.textRuns {
                #expect(run.frame.x >= -0.5 && run.frame.maxX <= HistoryProcessBayGeometry.bayWidth + 0.5,
                        "\(screen) '\(run.text)' escaped 240 pt bay at \(width)")
            }
            let fullScene = await Self.scene(panelState, process)
            let plinthVP = try #require(fullScene.viewports3D.first { $0.id == "history.plinth" })
            #expect(abs(plinthVP.frame.x - expectedX) < 0.5 && abs(plinthVP.frame.maxX - expectedMaxX) < 0.5)
        }
    }

    @Test func alertThresholdWireAlignsVerticallyAcrossControlRowAndAllFiveStrikerRows() async throws {
        let full = try PanelFixtures.processScreen()
        var ringing = SwiftalProcessPanelState()
        ringing.metric = .cpu
        ringing.alerts = true
        ringing.thresholds[.cpu] = 85
        let bayX = (Float(380) - HistoryPlinth.width) / 2
        let place = HistoryStopBar.place(85, .cpu)
        let rC = HistoryPlinth.rowCenterRect(y: HistoryPlinth.firstRowY)
        let scaleLeft = bayX + rC.x + 15.0
        let scaleRight = bayX + rC.maxX - 15.0
        let expectedWireX = scaleLeft + (scaleRight - scaleLeft) * place

        // 1) Animated path: non-optional stopbar spatial layer + continuous wire aligned to lead-screw nut.
        let scene = await Self.scene(try Self.state(.alerts, snapshot: full, process: ringing, language: .ko, width: 380), ringing)
        let stopbarLayer = try #require(scene.spatialLayers.first { $0.id == HistoryGlideDrive.prefix + "stopbar" },
                                        "animated ALERT must mount stopbar spatial layer")
        let offsetX = stopbarLayer.declared.translation.x
        let wireSegments = scene.primitives.filter {
            $0.kind == .lineSegment && abs(($0.frame.midX + offsetX) - expectedWireX) < 1.2
                && $0.frame.height >= 140
        }
        #expect(!wireSegments.isEmpty, "expected continuous vertical golden threshold wire aligned to Row 1 lead-screw nut at x=\(expectedWireX)")

        // 2) M4: Stationary paths (lowPower & reduceMotion) draw the continuous golden wire ON TOP of all 5 opaque row wells!
        let alertBayTop = HistoryPlinth.inPlaceTop(bayHeight: HistoryPlinth.bayHeight(screen: .alerts, process: ringing, data: PanelData(full)))
        for options in [DisplayOptions(lowPower: true), DisplayOptions(reduceMotion: true)] {
            let stillScene = await Self.scene(try Self.state(.alerts, snapshot: full, process: ringing, options: options, language: .ko, width: 380), ringing)
            let rowWellsLastIdx = try #require(stillScene.primitives.lastIndex {
                $0.kind == .roundedRect && $0.fill == HistoryFoundry.rivetShadow
                    && $0.frame.y >= alertBayTop + HistoryPlinth.firstRowY + HistoryPlinth.rowPitch * 4
                    && $0.frame.width >= 80
            })
            let wireIdx = try #require(stillScene.primitives.lastIndex {
                $0.kind == .lineSegment && abs($0.frame.midX - expectedWireX) < 1.2
                    && $0.frame.height >= 140
            }, "stationary ALERT (\(options)) missing continuous vertical threshold wire")
            #expect(wireIdx > rowWellsLastIdx, "M4: stationary vertical threshold wire (\(wireIdx)) must render ON TOP of opaque row wells (\(rowWellsLastIdx))")
        }

        // 3) M4: Low-value striker rod (below minimum threshold) rests strictly left of minimum threshold (`scaleLeft`).
        var lowSnap = full
        let now = Date(timeIntervalSince1970: 650_000_000)
        lowSnap.tree = ProcessTree(fixture: [
            ProcessTree.FixtureProcess(pid: 9001, ppid: 1, name: "tiny", started: now, cpuPercent: 0.5, memoryBytes: 1 << 20)
        ], sessions: [], at: now)
        var minThresh = SwiftalProcessPanelState()
        minThresh.metric = .cpu
        minThresh.alerts = true
        minThresh.thresholds[.cpu] = ThresholdStepper.range(.cpu).lowerBound // 5%
        let lowState = try Self.state(.alerts, snapshot: lowSnap, process: minThresh, options: .init(reduceMotion: true), language: .ko, width: 380)
        let lowBayH = HistoryPlinth.bayHeight(screen: .alerts, process: minThresh, data: lowState.data)
        let lowBayView = HistoryPlinthView(panel: lowState, state: HistoryPlinthState(screen: .alerts),
                                           actions: .init(), processes: SwiftalProcessController(minThresh),
                                           collaboration: CollaborationPresentation(
                                               appearance: .dem, summary: lowState.data.collaboration,
                                               cues: lowState.collaborationCues, options: lowState.theme.options,
                                               pinnedPhase: lowState.pinnedPhase
                                           ))
        let lowScene = await SwiftalEngine(root: lowBayView, viewport: Size2D(width: HistoryPlinth.bayWidth, height: lowBayH),
                                     scale: 2, clearColor: .clear).buildScene()
        let row2Top = HistoryPlinth.firstRowY + HistoryPlinth.rowPitch
        let row2Bot = row2Top + HistoryPlinth.rowHeight
        let localScaleLeft = rC.x + 15.0
        // Resting striker stub (chamferRect) in Row 2 must exist and stay strictly left of `localScaleLeft` (min threshold wire),
        // with zero striker rod segments protruding past `localScaleLeft`.
        let row2Stubs = lowScene.primitives.filter {
            $0.kind == .chamferRect && $0.frame.height >= 5.0 && $0.frame.height <= 8.0
                && $0.frame.midY >= row2Top + 8 && $0.frame.midY <= row2Bot - 8
                && $0.frame.x >= rC.x + 8 && $0.frame.x < localScaleLeft
        }
        #expect(!row2Stubs.isEmpty, "M4: sub-minimum striker must draw resting stub left of scaleLeft")
        for stub in row2Stubs {
            #expect(stub.frame.maxX <= localScaleLeft - 0.2, "M4: resting striker stub (\(stub.frame.maxX)) protruded past min threshold wire (\(localScaleLeft))")
        }
        let protrudingRods = lowScene.primitives.filter {
            $0.kind == .lineSegment && $0.frame.height <= 4.5 && $0.frame.width >= 2.0 && $0.frame.width < 40
                && $0.frame.midY >= row2Top + 8 && $0.frame.midY <= row2Bot - 8
                && $0.frame.x >= rC.x + 8 && $0.frame.maxX > localScaleLeft
        }
        #expect(protrudingRods.isEmpty, "M4: sub-minimum reading must never protrude a plunger rod past min threshold wire")

        // Verify scale endpoint labels (min & max, e.g., 5 and 1600 on CPU) are NEVER dropped on the 70 pt track.
        for metric in OriginMetric.allCases {
            var mState = ringing
            mState.metric = metric
            let mScene = await Self.scene(try Self.state(.alerts, snapshot: full, process: mState, language: .ko, width: 320), mState)
            let marks = HistoryStopBar.marks(metric)
            let texts = Set(mScene.textRuns.map(\.text))
            #expect(texts.contains(try #require(marks.first?.text)), "scale min endpoint missing for \(metric)")
            #expect(texts.contains(try #require(marks.last?.text)), "scale max endpoint missing for \(metric)")
        }

        // Verify inverse log-scale round-trip for drag/tap threshold dial.
        for metric in OriginMetric.allCases {
            for frac: Float in [0.0, 0.25, 0.5, 0.75, 1.0] {
                let value = HistoryStopBar.value(at: frac, metric)
                let back = HistoryStopBar.place(value, metric)
                #expect(abs(back - frac) < 0.02, "\(metric) frac \(frac) -> \(value) -> \(back)")
            }
        }
    }

    /// AGENT outer pod warning state remains visually distinct from idle & active with localized accessibility suffix.
    @Test(arguments: [L10n.Language.en, .ko])
    func agentPodWarningDiffersFromIdleAndActiveAcrossAllStates(_ language: L10n.Language) async throws {
        let base = try PanelFixtures.processScreen()
        var idleSnap = base
        idleSnap.agents = []
        idleSnap.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })

        var activeSnap = idleSnap
        activeSnap.agents = base.agents
        try #require(!activeSnap.agents.isEmpty)

        var warnSnap = idleSnap
        warnSnap.registrations[.codex] = .init(state: .pathUpdateNeeded(registered: "/old/cydeck"))

        let process = SwiftalProcessPanelState()
        #expect(HistoryPlinthScreen.agents.podSignal(PanelData(idleSnap), process) == .idle)
        #expect(HistoryPlinthScreen.agents.podSignal(PanelData(activeSnap), process) == .active(HistoryFoundry.verdigrisBright))
        #expect(HistoryPlinthScreen.agents.podSignal(PanelData(warnSnap), process) == .warning(HistoryFoundry.amber))

        let warnWord = L10n.withLocale(language.rawValue) { L10n.text("fault.warn") }
        let agentTitle = L10n.withLocale(language.rawValue) { HistoryPlinthScreen.agents.title }

        func agentPod(snapshot: ScreenSnapshot, selected: Bool, contrast: Bool) async throws -> (primitives: [RenderPrimitive], node: AccessibilityNode) {
            let panelState = try Self.state(selected ? .agents : nil, snapshot: snapshot, process: process,
                                            options: .init(reduceMotion: true, increaseContrast: contrast), language: language)
            let scene = await Self.scene(panelState, process)
            let node = try Self.node("history.key.agents", scene)
            let inside = scene.primitives.filter { p in
                p.frame.midX >= node.frame.x - 1 && p.frame.midX <= node.frame.maxX + 1
                    && p.frame.midY >= node.frame.y - 1 && p.frame.midY <= node.frame.maxY + 1
            }
            return (inside, node)
        }

        for selected in [false, true] {
            for contrast in [false, true] {
                let idle = try await agentPod(snapshot: idleSnap, selected: selected, contrast: contrast)
                let active = try await agentPod(snapshot: activeSnap, selected: selected, contrast: contrast)
                let warn = try await agentPod(snapshot: warnSnap, selected: selected, contrast: contrast)
                #expect(!idle.primitives.isEmpty && !active.primitives.isEmpty && !warn.primitives.isEmpty)
                #expect(active.primitives != idle.primitives, "M8: active AGENT pod must differ visually from idle")
                #expect(warn.primitives != idle.primitives)
                #expect(warn.primitives != active.primitives)
                #expect(warn.node.label == agentTitle + ", " + warnWord)
                #expect(idle.node.label == agentTitle)
                #expect(active.node.label == agentTitle)
            }
        }
        // Focused state must differ visually from unfocused state.
        var unfocusedState = try Self.state(nil, snapshot: activeSnap, process: process,
                                            options: .init(reduceMotion: true, increaseContrast: false), language: language)
        unfocusedState.focusedID = nil
        var focusedState = unfocusedState
        focusedState.focusedID = "history.key.agents"
        let unfocusedScene = await Self.scene(unfocusedState, process)
        let focusedScene = await Self.scene(focusedState, process)
        let aNode = try Self.node("history.key.agents", unfocusedScene)
        let uPrims = unfocusedScene.primitives.filter { $0.frame.midX >= aNode.frame.x - 1 && $0.frame.midX <= aNode.frame.maxX + 1 && $0.frame.midY >= aNode.frame.y - 1 && $0.frame.midY <= aNode.frame.maxY + 1 }
        let fPrims = focusedScene.primitives.filter { $0.frame.midX >= aNode.frame.x - 1 && $0.frame.midX <= aNode.frame.maxX + 1 && $0.frame.midY >= aNode.frame.y - 1 && $0.frame.midY <= aNode.frame.maxY + 1 }
        #expect(!uPrims.isEmpty && fPrims != uPrims, "M8: focused AGENT pod must differ visually from unfocused")
    }

    // MARK: - Words

    @Test(arguments: L10n.Language.allCases)
    func everyTextHasRoom(_ language: L10n.Language) async throws {
        let board = Set(await Self.scene(try Self.state(nil, language: language)).textRuns.map(\.text))
        let stowText = L10n.withLocale(language.rawValue) { L10n.text("bay.stow") }
        let expectedTopGone = L10n.withLocale(language.rawValue) {
            HistoryScalesView.visibleGoneText(forWidth: HistoryPlinth.centerWidth - 23)
        }
        for width: CGFloat in [320, 360, 380] {
            for view in try Self.views(language) {
                let panelState = try Self.state(view.screen, snapshot: view.snapshot, process: view.process, language: language, width: width)
                let h = HistoryPlinth.bayHeight(screen: view.screen, process: view.process, data: panelState.data)
                let bayView = HistoryPlinthView(panel: panelState, state: HistoryPlinthState(screen: view.screen),
                                                actions: .init(), processes: SwiftalProcessController(view.process),
                                                collaboration: CollaborationPresentation(
                                                    appearance: .dem, summary: panelState.data.collaboration,
                                                    cues: panelState.collaborationCues, options: .init(), pinnedPhase: panelState.pinnedPhase
                                                ))
                let bayRuns = await SwiftalEngine(root: bayView, viewport: Size2D(width: HistoryPlinth.bayWidth, height: h),
                                            scale: 2, clearColor: .clear).buildScene().textRuns
                #expect(!bayRuns.isEmpty, "\(language) \(width) \(view.name): bay must emit visible text runs")
                #expect(bayRuns.contains { $0.text == stowText && $0.isWhole },
                        "\(language) \(width) \(view.name): missing exact non-truncated stow text \(stowText)")
                if view.name == "trace-gone" {
                    #expect(bayRuns.contains { $0.text == expectedTopGone && $0.isWhole },
                            "\(language) \(width): expected exact visible gone status \(expectedTopGone)")
                }
                for run in bayRuns {
                    #expect(run.isWhole, "\(width) \(view.name): \(run.text) at \(run.font.size) in \(run.frame.width) × \(run.frame.height)")
                    #expect(run.font.size >= 4.8, "\(view.name): \(run.text)")
                }
            }
        }
    }

    /// The sentences that a screen has to show in a state.
    private static func notices(_ screen: HistoryPlinthScreen, _ snapshot: ScreenSnapshot, _ process: SwiftalProcessPanelState) -> [String] {
        switch screen {
        case .trace: process.tab == .orphan && snapshot.orphans != nil ? snapshot.terminations.map(\.message) : []
        case .agents: snapshot.registrations.values.compactMap(\.message) + (snapshot.recordingError.map { [L10n.text("calls.error", $0)] } ?? [])
        case .alerts: process.alertMessage.map { [L10n.text($0)] } ?? []
        }
    }

    /// A path as `BackupStore` writes it.
    private static let backup = NSHomeDirectory()
        + "/Library/Application Support/Cydeck/backups/claude-desktop/20261231T123456Z-claude_desktop_config.json"

    /// Several results do not fit into the footer together. The newest one says what to do now, so it comes first and is whole,
    /// and a recording error does not take its place.
    @Test(arguments: L10n.Language.allCases)
    func theNewestAgentResultIsWhole(_ language: L10n.Language) async throws {
        let newest: [(AgentTarget, action: String, ok: Bool, backup: String?)] = [
            (.cursor, "registered", true, nil), (.claudeCode, "removed", true, nil), (.codex, "failed", false, nil),
            (.claudeDesktop, "replaced", true, Self.backup), (.claudeDesktop, "failed", false, Self.backup),
        ]
        for (last, action, ok, backup) in newest {
            for error in [nil, "disk full"] {
                var snapshot = try PanelFixtures.processScreen()
                snapshot.recordingError = error
                let (message, notice) = L10n.withLocale(language.rawValue) {
                    let outcome = RegistrationOutcome(target: last, ok: ok, action: action, message: "",
                                                      status: .init(target: last, state: ok ? .installed : .notInstalled), backup: backup)
                    return (AppModel.message(for: outcome), error.map { L10n.text("calls.error", $0) })
                }
                for (index, target) in AgentTarget.allCases.enumerated() {
                    snapshot.registrations[target] = .init(state: .installed, resultID: target == last ? 9 : UInt64(index + 1),
                                                           message: target == last ? message : L10n.withLocale(language.rawValue) { L10n.text("agent.registeredSession") })
                }
                let state = try Self.state(.agents, snapshot: snapshot, language: language), height = HistoryPlinth.bayHeight(
                    screen: .agents, process: .init(), data: state.data)
                let bay = HistoryPlinthView(panel: state, state: HistoryPlinthState(screen: .agents), actions: .init(),
                                            processes: SwiftalProcessController(.init()),
                                            collaboration: CollaborationPresentation(appearance: .dem, summary: state.data.collaboration,
                                                                                     cues: state.collaborationCues, options: .init(),
                                                                                     pinnedPhase: state.pinnedPhase))
                let runs = await SwiftalEngine(root: bay, viewport: Size2D(width: HistoryPlinth.bayWidth, height: height),
                                               scale: 2, clearColor: .clear).buildScene().textRuns
                let expected = [last.displayName + ": " + message, notice].compactMap { $0 }.joined(separator: "\n")
                var footer = try #require(runs.first { $0.text.hasPrefix(expected) }, "\(runs.map(\.text))")
                let drawn = CoreTextMeasurer.shared.measure(footer.text, font: footer.font, maxWidth: footer.frame.width, lineLimit: footer.lineLimit)
                #expect(drawn.height <= footer.frame.height, "\(footer.text) at \(footer.font.size) needs \(drawn.height) in \(footer.frame.height)")
                footer.text = expected
                #expect(footer.isWhole, "\(last) \(expected) at \(footer.font.size) in \(footer.frame.width) × \(footer.frame.height)")
                #expect(footer.frame.maxY <= height)
            }
        }
    }

    /// The bay is higher with two notices, and the menu still opens on the row that was pressed.
    @Test func theMenuOfAnAgentOpensOnItsRow() async throws {
        var heights: [Bool: Float] = [:]
        for hasNotices in [false, true] {
            var snapshot = try PanelFixtures.processScreen()
            if hasNotices {
                snapshot.recordingError = "disk full"
                snapshot.registrations[.cursor] = .init(state: .installed, resultID: 1, message: "Registered")
            }
            let state = try Self.state(.agents, snapshot: snapshot), opened = Signal<[Point2D]>([])
            let bayHeight = HistoryPlinth.bayHeight(screen: .agents, process: .init(), data: state.data)
            heights[hasNotices] = bayHeight
            #expect(state.size.height >= CGFloat(HistoryPlinth.boardTop + bayHeight + HistoryPlinth.boardTop))
            let actions = SwiftalPanelActions(onShowAgentContextMenu: { _, point in MainActor.assumeIsolated { opened.update { $0.append(point) } } })
            let host = try SwiftalMainPanelView(state: state, actions: actions, streams: .init(snapshot), processes: SwiftalProcessController(.init()))
                .makeHost(context: SwiftalMetalContext.shared())
            await host.engine.waitUntilIdle()
            let id = PanelFocus.row(.claudeCode).id
            let row = try #require(host.engine.latestScene?.accessibilityNodes.first { $0.identifier == id }?.frame)
            let element = try #require((host.metalView.accessibilityChildren() as? [NSAccessibilityElement])?.first { $0.accessibilityIdentifier() == id })
            #expect(element.accessibilityPerformPress())
            await host.engine.waitUntilIdle()
            let point = try #require(opened.value.first)
            #expect(row.contains(point) && abs(point.y - row.midY) < 1, "\(point) for a row at \(row)")
        }
        #expect((heights[true] ?? 0) > (heights[false] ?? 0))
    }

    /// A notice says what happened or what to do next, so all of it must be readable. The names in the fixtures are short enough too.
    @Test(arguments: L10n.Language.allCases)
    func noNoticeIsCut(_ language: L10n.Language) async throws {
        var views = try Self.views(language)
        try L10n.withLocale(language.rawValue) {
            let full = try PanelFixtures.processScreen(), report = try #require(full.orphans)
            var left = Self.heaviest(full.tree)
            left.tab = .orphan
            func add(_ name: String, _ change: (inout ScreenSnapshot) -> Void) {
                var snapshot = full
                change(&snapshot)
                views.append((name, .trace, snapshot, left))
            }
            let refusals = ["process_replaced", "agent_running", "agent_ancestor", "not_current_user", "other"]
            let outcomes: [OrphanTermination.Outcome] = [.exited, .stillRunning, .failed(EPERM)] + refusals.map { .refused($0) }
            for (row, pid) in [("live", report.processes[0].pid), ("gone", 7002)] {
                for (index, outcome) in outcomes.enumerated() {
                    add("left-\(row)-\(index)") {
                        $0.terminations = [.init(pid: pid, name: report.processes[0].name, message: outcome.message, isError: outcome.isError)]
                    }
                }
            }
            add("left-loading") { ($0.orphans, $0.terminations) = (nil, []) }
            add("left-unsupported") {
                $0.orphans = OrphanReport(observedAt: report.observedAt, coverageSince: nil, reason: "schema")
            }
            for message in ["alerts.permission", "alerts.openApp"] {
                var denied = Self.heaviest(full.tree)
                (denied.alertMessage, denied.offerSettings) = (message, message == "alerts.permission")
                views.append((message, .alerts, full, denied))
            }
        }
        func check(_ view: (name: String, screen: HistoryPlinthScreen, snapshot: ScreenSnapshot, process: SwiftalProcessPanelState),
                   _ change: (CollaborationLinkSummary) -> CollaborationLinkSummary = { $0 }) async throws {
            let state = try Self.state(view.screen, snapshot: view.snapshot, process: view.process, language: language)
            let bay = HistoryPlinthView(panel: state, state: HistoryPlinthState(screen: view.screen), actions: .init(),
                                        processes: SwiftalProcessController(view.process),
                                        collaboration: CollaborationPresentation(
                                            appearance: .dem, summary: change(state.data.collaboration), cues: state.collaborationCues,
                                            options: .init(), pinnedPhase: state.pinnedPhase))
            let height = HistoryPlinth.bayHeight(screen: view.screen, process: view.process, data: state.data)
            let runs = await SwiftalEngine(root: bay, viewport: Size2D(width: HistoryPlinth.bayWidth, height: height),
                                           scale: 2, clearColor: .clear).buildScene().textRuns
            for run in runs {
                #expect(run.isWhole, "\(view.name): \(run.text) at \(run.font.size) in \(run.frame.width) × \(run.frame.height)")
            }
            // A notice that is not drawn is not cut either, so name the ones that this state needs.
            let shown = runs.map(\.text).joined(separator: "\n")
            // The crowd has two pages, and the second result is on the next one.
            for notice in L10n.withLocale(language.rawValue, { Self.notices(view.screen, view.snapshot, view.process) })
                .prefix(view.name == "left-crowd" ? 1 : .max) {
                #expect(shown.contains(notice), "\(view.name): missing \(notice)")
            }
        }
        for view in views { try await check(view) }

        // The header of AGENT names the sessions and the state of the link.
        let agents = try #require(views.first { $0.name == "agents" })
        for sessions in [0, 12] {
            let healths: [CollaborationLinkHealth] = [.idle, .checking, .connected, .healthy, .unverified, .stale, .degradedFault]
            let faults: [CollaborationFault] = [.outputFailed, .registryUnavailable, .clientCheckFailed, .protocolMismatch]
            for (health, fault) in healths.map({ ($0, nil) }) + faults.map({ (.degradedFault, Optional($0)) }) {
                try await check(agents) {
                    CollaborationLinkSummary(
                        activePeerCount: sessions, totalPeerCount: sessions, omittedPeers: 0, registryAvailable: true, scanComplete: true,
                        overallHealth: health, hasBuildMismatch: false, hasPathMismatch: false, unprovenCount: 0, fault: fault,
                        peers: $0.peers, targetSummaries: $0.targetSummaries, unknownClients: [])
                }
            }
        }
    }

    /// Words stand out from cast-iron plaques and dark recessed odometers.
    @Test func inksStandOutFromThePlateAndItsWheels() {
        func light(_ color: ColorRGBA) -> Double {
            func linear(_ c: Float) -> Double { c <= 0.04045 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
        }
        let grounds = [HistoryFoundry.sootCharcoal, HistoryFoundry.rivetShadow]
        for ground in grounds {
            for ink in [HistoryFoundry.parchment, HistoryFoundry.ivory, HistoryFoundry.amber, HistoryFoundry.verdigrisBright, HistoryFoundry.rustBright] {
                let ratio = (light(ink) + 0.05) / (light(ground) + 0.05)
                #expect(ratio >= 4.5, "\(ink) on \(ground): \(ratio)")
            }
        }
    }

    // MARK: - Everything of the CYDECK screens is there

    @Test func theTraceScreenHasDrilldownInlineTraceAndLeftovers() async throws {
        let snapshot = try PanelFixtures.processScreen()
        // 1. Fresh top-level 5-group view
        let topIDs = Set(Self.identifiers(await Self.scene(try Self.state(.trace, snapshot: snapshot), .init())))
        #expect(topIDs.isSuperset(of: OriginMetric.allCases.map { "process.sort." + $0.rawValue }))
        #expect(topIDs.isSuperset(of: ["history.leftovers", "history.plinth.close", "process.tree.agents"]))

        // 2. Drilled-down child view + tucked inline trace strip
        let drilled = Self.heaviest(snapshot.tree)
        let drillIDs = Set(Self.identifiers(await Self.scene(try Self.state(.trace, snapshot: snapshot, process: drilled), drilled)))
        #expect(drillIDs.isSuperset(of: OriginMetric.allCases.flatMap { ["process.sort." + $0.rawValue, "process.inspector." + $0.rawValue] }))
        #expect(drillIDs.isSuperset(of: ["history.proc.back", "process.inspector", "process.originAgent", "history.plinth.close"]))

        // 3. Leftovers 5-row cut-hook view
        var orphan = drilled
        orphan.tab = .orphan
        let left = Set(Self.identifiers(await Self.scene(try Self.state(.trace, snapshot: snapshot, process: orphan), orphan)))
        let rows = try #require(snapshot.orphans?.processes)
        #expect(left.isSuperset(of: rows.map(\.terminationFocusID) + ["orphan.title", "orphan.record", "history.leftovers"]))
    }

    @Test func theAgentScreenHasSingleRightControlAndContextMenuDisconnect() async throws {
        let state = try Self.state(.agents)
        let ids = Set(Self.identifiers(await Self.scene(state)))
        for target in AgentTarget.allCases { #expect(ids.contains(PanelFocus.row(target).id)) }
        func action(_ target: AgentTarget, _ key: String) -> String { L10n.withLocale("en") { PanelFocus.action(target, L10n.text(key)).id } }
        // Connected Claude Code shows load odometer (`agent.trace.claudeCode`, NOT a disconnect button wall);
        // Codex (path changed) shows single primary `Reconnect` lever (NOT a stacked 2-button wall!).
        #expect(ids.isSuperset(of: ["agent.trace." + AgentTarget.claudeCode.rawValue,
                                    action(.codex, "agent.reconnect"),
                                    action(.antigravity, "agent.connect"),
                                    action(.claudeDesktop, "agent.replace"),
                                    action(.cursor, "agent.retry"),
                                    "call.0"]))
        #expect(!ids.contains(action(.codex, "agent.disconnect") + ".remove"), "zero stacked 2-button walls on drift row")
    }

    @Test func theAlertScreenHasLeadScrewDialAndAlignedStrikerRows() async throws {
        var process = SwiftalProcessPanelState()
        let controls = ["process.decrease", "process.threshold", "process.increase", "process.alerts"] + OriginMetric.allCases.map { "process.sort." + $0.rawValue }
        let baseAlertScene = await Self.scene(try Self.state(.alerts, process: process), process)
        #expect(Set(Self.identifiers(baseAlertScene)).isSuperset(of: controls + ["process.alerts.state"]))
        process.alerts = true
        let ringingAlertScene = await Self.scene(try Self.state(.alerts, process: process), process)
        #expect(Self.identifiers(ringingAlertScene).contains("alerts.trace"), "a ringing bell leads to its process")
        let koScene = await Self.scene(try Self.state(.alerts, process: process, language: .ko), process)
        let koState = try Self.node("process.alerts.state", koScene)
        #expect(koState.label?.contains("외 1개") == true && koState.label?.contains("클라이언트") == false, "\(koState.label ?? "-")")
        (process.alertMessage, process.offerSettings) = ("alerts.allow", true)
        let msgAlertScene = await Self.scene(try Self.state(.alerts, process: process), process)
        #expect(Set(Self.identifiers(msgAlertScene)).isSuperset(of: ["process.settings", "process.alerts.message"]))
    }

    @Test func aNoticeWrapsCJKWithEmbeddedLatin() {
        let ja = L10n.withLocale("ja") { L10n.text("alerts.allow") }
        var emitter = PrimitiveEmitter(bounds: Rect2D(width: 240, height: 24))
        emitter.plinthNotice(ja, Rect2D(x: 0, y: 0, width: 170, height: 18), HistoryFoundry.amber)
        #expect(emitter.textRuns.map(\.text) == [ja] && emitter.textRuns.allSatisfy(\.isWhole))
        let font = emitter.textRuns[0].font
        #expect(font.size >= 5 && font.width(of: ja) > 170, "\(font.size) pt puts it on one line")
    }

    /// The check of the other tests has to find a text that is cut.
    @Test func aCutTextIsNotWhole() {
        func isWhole(_ text: String, _ width: Float, _ height: Float, lines: Int?) -> Bool {
            TextRun(text: text, frame: Rect2D(width: width, height: height), font: FontSpec(family: "Menlo", size: 20), lineLimit: lines).isWhole
        }
        #expect(isWhole("M", 40, 24, lines: 1) && isWhole("M M", 13, 60, lines: 2))
        #expect(!isWhole("M", 9, 24, lines: 1) && !isWhole("M", 40, 1, lines: 1))
        #expect(!isWhole("M", 9, 40, lines: 2) && !isWhole("M M M", 13, 80, lines: 2) && !isWhole("M M", 13, 30, lines: nil))
    }

    // MARK: - Hanging scales

    @Test func theChosenProcessHangsFromItsOrigin() throws {
        let tree = try #require(try PanelFixtures.processScreen().tree), scales = HistoryScales(tree, Self.heaviest(tree))
        #expect(scales.isChosen && scales.path.last?.pids == [4821] && scales.path.first?.id == "agents")
        #expect(scales.beams.count == HistoryScales.beamLimit)
        // Each beam but the last has one pan that bears the next beam.
        #expect(scales.beams.dropLast().allSatisfy { $0.filter(\.chosen).count == 1 })
        #expect(scales.beams.last?.map { $0.item.pids } == [[4822]] && scales.beams.last?.first?.chosen == false)
        #expect(!HistoryScales(tree, .init()).isChosen)
    }

    @Test func aLongBeamGathersTheRestOnOnePanThatLeadsOn() throws {
        let now = Date(timeIntervalSince1970: 650_000_000)
        typealias P = ProcessTree.FixtureProcess
        let tree = ProcessTree(fixture: [P(pid: 10, ppid: 1, name: "claude", started: now, cpuPercent: 1, memoryBytes: 1)]
            + (0..<8).map { P(pid: 100 + Int32($0), ppid: 10, name: "job\($0)", started: now, cpuPercent: Double(80 - $0 * 10), memoryBytes: 1) },
            sessions: [(serverPid: 107, agentPid: 10, name: "claude-code")], at: now)
        var seen: Set<Int32> = []
        let controller = SwiftalProcessController()
        controller.update { $0.reveal(10, token: tree.nodes[10]?.startToken, in: tree) }
        for _ in 0..<3 {
            let beam = try #require(HistoryScales(tree, controller.state.peek()).beams.last { $0.contains { $0.item.pids.first.map { $0 >= 100 } ?? false } })
            #expect(beam.count <= HistoryScales.panLimit)
            let rest = try #require(beam.last), shown = beam.dropLast()
            #expect(rest.rest == 8 - shown.count)
            let all = beam.compactMap { $0.reading.cpuPercent }.reduce(0, +)
            #expect(abs(all - 360) < 0.01, "no load is lost: \(all)")
            seen.formUnion(shown.flatMap { $0.item.pids })
            controller.hang(rest.item, tree: tree)
        }
        #expect(seen.count == 8, "every process can be reached")
    }

    /// An agent that a job of another agent started stands on the beam as a link. The way to the next processes passes it.
    @Test func aLinkDoesNotCloseTheWayAlongTheBeam() throws {
        let now = Date(timeIntervalSince1970: 650_000_000)
        typealias P = ProcessTree.FixtureProcess
        let tree = ProcessTree(fixture: [P(pid: 10, ppid: 1, name: "claude", started: now, cpuPercent: 1, memoryBytes: 1)]
            + (0..<5).map { P(pid: 100 + Int32($0), ppid: 10, name: "job\($0)", started: now, cpuPercent: Double(80 - $0 * 10), memoryBytes: 1) },
            sessions: [(serverPid: 10, agentPid: 10, name: "claude-code"), (serverPid: 103, agentPid: 103, name: "codex")], at: now)
        let controller = SwiftalProcessController()
        controller.update { $0.reveal(10, token: tree.nodes[10]?.startToken, in: tree) }
        func beam() throws -> [HistoryScales.Pan] {
            try #require(HistoryScales(tree, controller.state.peek()).beams.last { $0.contains { $0.item.pids.first.map { $0 >= 100 } ?? false } })
        }
        let rest = try #require(try beam().last)
        #expect(rest.rest == 2 && rest.item.link && rest.reading.cpuPercent == 40, "a link has its weight where it is at home")
        controller.hang(rest.item, tree: tree, follows: false)
        #expect(try beam().contains { $0.item.pids == [104] && $0.rest == 0 })
        let link = try #require(try beam().first { $0.item.link && $0.rest == 0 })
        #expect(HistoryScales(tree, controller.state.peek()).neighbour(of: link.item.id, keyCode: 124)?.pids == [104])
        controller.hang(link.item, tree: tree)
        #expect(HistoryScales(tree, controller.state.peek()).path.map(\.pids) == [[], [103]], "the link itself leads to the agent")
    }

    /// The pans of a beam bear what their parent bears, also with a host inside a host.
    @Test func nothingIsWeighedTwice() throws {
        let now = Date(timeIntervalSince1970: 650_000_000)
        typealias P = ProcessTree.FixtureProcess
        func p(_ pid: Int32, _ ppid: Int32, _ name: String, _ cpu: Double) -> P { P(pid: pid, ppid: ppid, name: name, started: now, cpuPercent: cpu, memoryBytes: 1) }
        let tree = ProcessTree(fixture: [p(50, 1, "outer", 10), p(60, 50, "inner", 20), p(70, 50, "claude", 3), p(80, 60, "codex", 4), p(90, 60, "codex", 5)],
                               sessions: [70, 80, 90].map { (serverPid: $0, agentPid: $0, name: "codex") }, at: now)
        #expect(Set(tree.hosts.keys) == [50, 60] && tree.total([50]).cpuPercent == 30)
        var process = SwiftalProcessPanelState()
        process.selected = "hosts"
        let scales = HistoryScales(tree, process), origin = try #require(scales.beams.first?.first { $0.item.id == "hosts" }), pans = try #require(scales.beams.last)
        #expect(pans.map(\.reading.cpuPercent) == [20, 10] && origin.reading.cpuPercent == 30, "the heavier host stands first: \(pans.map(\.reading.cpuPercent))")
        #expect(scales.neighbour(of: "hosts", keyCode: 125)?.pids == [60])
        // The disk was not measured. The outer host does not get a number or a mark from the inner one.
        #expect(pans.last?.reading.diskBytesPerSecond == nil && tree.weight([50], bearers: tree.hostBearers).memoryBytes == 1)
    }

    /// The person looks at one process while the rows around it change.
    @Test func aRunningProcessStaysChosenWhenItsRowsChange() throws {
        let now = Date(timeIntervalSince1970: 650_000_000)
        typealias P = ProcessTree.FixtureProcess
        func tree(_ workers: [Int32]) -> ProcessTree {
            let agent = P(pid: 10, ppid: 1, name: "claude", started: now, cpuPercent: 1, memoryBytes: 1)
            let jobs: [P] = workers.map { P(pid: $0, ppid: 10, name: "worker", started: now, cpuPercent: 5, memoryBytes: 1) }
            return ProcessTree(fixture: [agent] + jobs, sessions: [(serverPid: 10, agentPid: 10, name: "claude-code")], at: now)
        }
        let one = tree([20]), two = tree([20, 21])
        var process = SwiftalProcessPanelState()
        process.reveal(20, token: one.nodes[20]?.startToken, in: one)
        #expect(HistoryScales(one, process).path.last?.pids == [20])
        let grouped = HistoryScales(two, process)
        #expect(grouped.isChosen && grouped.path.last?.pids == [20], "a twin does not end it")
        process.selected = try #require(grouped.path.dropLast().last?.id)
        #expect(grouped.path.dropLast().last?.pids.count == 2)
        #expect(HistoryScales(one, process).path.last?.pids == [10], "the group is gone, its parent is not")
        process.selected = one.nodes[20]?.identity
        #expect(!HistoryScales(tree([]), process).isChosen)
    }

    @Test func onlyTheChosenWayIsSpokenAsUnfolded() throws {
        let tree = try #require(try PanelFixtures.processScreen().tree), scales = HistoryScales(tree, Self.heaviest(tree))
        let leaders = ProcessTreeRows.leaders(tree)
        L10n.withLocale("en") {
            for pan in scales.beams.joined() where pan.item.expandable && pan.rest == 0 {
                let words = (pan.item.section ? "control." : "tree.") + (pan.chosen ? "expanded" : "collapsed")
                #expect(scales.rows.accessibilityLabel(pan.item, leaders: leaders).hasSuffix(L10n.text(words)), "\(pan.item.title)")
            }
        }
    }

    @Test func arrowKeysFollowTheRods() throws {
        let tree = try #require(try PanelFixtures.processScreen().tree), scales = HistoryScales(tree, Self.heaviest(tree))
        let node = try #require(scales.path.last), up = try #require(scales.neighbour(of: node.id, keyCode: 126))
        #expect(up.pids == [400] && scales.neighbour(of: node.id, keyCode: 125)?.pids == [4822])
        #expect(scales.neighbour(of: up.id, keyCode: 125)?.id == node.id, "down goes to the heaviest child")
        let right = try #require(scales.neighbour(of: up.id, keyCode: 124))
        #expect(right.pids == [500] && scales.neighbour(of: right.id, keyCode: 123)?.id == up.id && scales.neighbour(of: right.id, keyCode: 124) == nil)
    }

    @Test func hangingAProcessShowsItsChildren() throws {
        let tree = try #require(try PanelFixtures.processScreen().tree), controller = SwiftalProcessController(Self.heaviest(tree))
        let codex = try #require(HistoryScales(tree, controller.state.peek()).beams[0].first { $0.item.pids == [500] })
        controller.hang(codex.item, tree: tree)
        let scales = HistoryScales(tree, controller.state.peek())
        #expect(scales.path.last?.id == codex.item.id && scales.beams.last?.contains { $0.item.pids == [5100] } == true)
    }

    /// A weight tells the load without its number.
    @Test func aHeavierProcessIsHotterOnEveryMetric() {
        for (metric, warning) in [(OriginMetric.cpu, SystemStrain.busyPercent), (.memory, Double(ProcessHeat.memoryWarningBytes)), (.disk, 40.0 * 1_048_576)] {
            let steps = [0, 0.05, 0.3, 1, 3].map { HistoryPlinthLoad.heat($0 * warning, metric) }
            #expect(zip(steps, steps.dropFirst()).allSatisfy { $1 - $0 >= 0.09 }, "\(metric): \(steps)")
            #expect(steps[0] == 0 && abs(steps[3] - 0.6) < 0.01 && steps[4] <= 1)
        }
        var reading = TreeMetrics(nil)
        reading.memoryBytes = 1 << 30
        #expect(reading.value(.memory) == 1_073_741_824, "bytes, not the number that has the same bits")
        #expect(HistoryPlinthLoad.heat(nil, .cpu) == 0 && HistoryPlinthLoad.heat(.nan, .cpu) == 0)
    }

    @Test func aSharedUnitStandsOnce() {
        #expect(HistoryScalesView.pair("132.5%", "138.7%") == "132.5/138.7%")
        #expect(HistoryScalesView.pair("2.3 MB/s", "≥2.3 MB/s") == "2.3/≥2.3 MB/s")
        #expect(HistoryScalesView.pair("820.4 MB", "1.3 GB") == "820.4 MB/1.3 GB")
        #expect(HistoryScalesView.pair("820.4 KB/s", "1.2 MB/s") == "820.4 KB/1.2 MB/s")
    }

    // MARK: - Clutches

    @Test func onlyARegisteredAgentTurnsWithCydeck() {
        let states: [(RegistrationState?, HistoryClutch.Coupling)] = [
            (nil, .checking), (.notInstalled, .open), (.installed, .engaged), (.pathUpdateNeeded(registered: "/old"), .offset),
            (.nameConflict(registered: "other"), .blocked), (.checkFailed("x"), .covered), (.agentNotFound, .absent)]
        for (state, coupling) in states {
            let clutch = HistoryClutch(state, busy: false)
            #expect(clutch.coupling == coupling && clutch.turns == (coupling == .engaged) && (clutch.gap == 0) == (coupling == .engaged), "\(coupling)")
            #expect(HistoryClutch(state, busy: true).coupling == .checking, "a change is under way")
        }
    }

    // MARK: - Stop bar

    @Test func theBellRingsWhenARodReachesTheBar() throws {
        let tree = try PanelFixtures.processScreen().tree
        var process = SwiftalProcessPanelState()
        process.thresholds = [.cpu: 85]
        #expect(!HistoryStopBar(tree, process).isRinging, "the rule is off")
        process.alerts = true
        let ringing = HistoryStopBar(tree, process)
        #expect(ringing.isRinging && ringing.over == 2 && ringing.rods.count == HistoryStopBar.rodLimit)
        #expect(ringing.rods.map(\.isOver) == [true, true, false, false, false] && ringing.rods.first?.node.pid == 4821)
        process.thresholds = [.cpu: 135]
        #expect(!HistoryStopBar(tree, process).isRinging && !HistoryStopBar(nil, process).isRinging)
        // 1229 MiB and 2.3 MiB/s: the rods are in the unit of the threshold.
        for (metric, below, above, value) in [(OriginMetric.memory, 1024.0, 1280.0, 1229.0), (.disk, 2, 3, 2.29)] {
            (process.metric, process.thresholds) = (metric, [metric: below])
            let stop = HistoryStopBar(tree, process), rod = try #require(stop.rods.first)
            #expect(stop.isRinging && rod.node.pid == 4821 && abs(rod.value - value) < 0.01, "\(metric): \(rod.value)")
            process.thresholds = [metric: above]
            #expect(!HistoryStopBar(tree, process).isRinging, "\(metric)")
        }
    }

    @Test(arguments: OriginMetric.allCases)
    func theScaleCoversTheRangeOfTheRule(_ metric: OriginMetric) {
        let range = ThresholdStepper.range(metric), marks = HistoryStopBar.marks(metric)
        #expect(HistoryStopBar.place(range.lowerBound, metric) == 0 && HistoryStopBar.place(range.upperBound, metric) == 1)
        #expect(marks.first?.value == range.lowerBound && marks.last?.value == range.upperBound)
        #expect(HistoryStopBar.place(-1, metric) == 0 && HistoryStopBar.place(.infinity, metric) == 0 && HistoryStopBar.place(range.upperBound * 4, metric) == 1)
    }

    // MARK: - Motion

    @Test func theLeavesSwingOnceForEachChange() async throws {
        let drive = HistoryPlinthDrive()
        func fly(_ screen: HistoryPlinthScreen?, _ phase: HistoryPlinthState.Phase = .open, at now: Double) async throws -> [SpatialTransition] {
            drive.advance(await Self.scene(try Self.state(screen, phase: phase)), at: now)
        }
        let open = try await fly(.trace, at: 10)
        let byID = Dictionary(uniqueKeysWithValues: open.map { ($0.id, $0) })
        let link = try #require(byID[HistoryPlinthLayer.link.id])
        let body = try #require(byID[HistoryPlinthLayer.body.id])
        let headL = try #require(byID[HistoryPlinthLayer.headLeft.id])
        let headR = try #require(byID[HistoryPlinthLayer.headRight.id])
        let row0L = try #require(byID[HistoryPlinthLayer.rowLeft(0).id])
        let row4L = try #require(byID[HistoryPlinthLayer.rowLeft(4).id])
        // Strict causal 4-stage mechanical deployment: linkage -> 100 pt core spine drop -> cascading hinged wings.
        #expect(open.allSatisfy { !$0.timeline.repeats && $0.from.scale == .one && $0.to.scale == .one && $0.from.opacity == 1 && $0.to.opacity == 1 })
        #expect(link.timeline.startTime < body.timeline.startTime)
        #expect(body.timeline.startTime < headL.timeline.startTime)
        #expect(headL.timeline.startTime < headR.timeline.startTime)
        #expect(headL.timeline.startTime < row0L.timeline.startTime)
        #expect(row0L.timeline.startTime < row4L.timeline.startTime)
        #expect(body.transform(at: 10).rotationEuler.x > 1.5 && body.transform(at: 12).rotationEuler == .zero)
        #expect(headL.transform(at: 10).rotationEuler.y < -3.0 && headL.transform(at: 12).rotationEuler.y == 0)
        #expect(headR.transform(at: 10).rotationEuler.y > 3.0 && headR.transform(at: 12).rotationEuler.y == 0)

        let steadyTrace = try await fly(.trace, at: 12)
        #expect(steadyTrace.isEmpty, "a new reading starts nothing")
        let swapFold = try await fly(.trace, .swapping, at: 13)
        #expect(swapFold.contains { $0.id == HistoryPlinth.body } && swapFold.contains { $0.id == HistoryPlinthLayer.link.id })
        let nextOpen = try await fly(.agents, at: 14)
        #expect(nextOpen.contains { $0.id == HistoryPlinth.body } && nextOpen.contains { $0.id == HistoryPlinthLayer.rowLeft(0).id })

        // Reverse-order fold on close: wings fold inward BEFORE the core spine retracts and linkage stows.
        let half = try await fly(.agents, .closing, at: 16)
        let foldByID = Dictionary(uniqueKeysWithValues: half.map { ($0.id, $0) })
        let foldRow4R = try #require(foldByID[HistoryPlinthLayer.rowRight(4).id])
        let foldHeadL = try #require(foldByID[HistoryPlinthLayer.headLeft.id])
        let foldBody = try #require(foldByID[HistoryPlinthLayer.body.id])
        let foldLink = try #require(foldByID[HistoryPlinthLayer.link.id])
        #expect(foldRow4R.timeline.startTime < foldHeadL.timeline.startTime)
        #expect(foldHeadL.timeline.startTime < foldBody.timeline.startTime)
        #expect(foldBody.timeline.startTime < foldLink.timeline.startTime)

        // Turned back half way, every part reverses seamlessly from its exact live on-screen pose.
        let sampleTime = 16.21
        let midBody = foldBody.transform(at: sampleTime).rotationEuler.x
        let midHeadYaw = foldHeadL.transform(at: sampleTime).rotationEuler.y
        #expect(midBody > 0.05 && midBody < 1.5)
        #expect(midHeadYaw < -0.05 && midHeadYaw > HistoryProcessBayGeometry.leftWingFoldedYaw + 0.05)
        let back = Dictionary(uniqueKeysWithValues: try await fly(.agents, at: sampleTime).map { ($0.id, $0) })
        #expect(abs((back[HistoryPlinthLayer.body.id]?.transform(at: sampleTime).rotationEuler.x ?? 0) - midBody) < 0.01)
        #expect(abs((back[HistoryPlinthLayer.headLeft.id]?.transform(at: sampleTime).rotationEuler.y ?? 0) - midHeadYaw) < 0.01)
        // The wings wait for a body that still swings.
        let swing = try #require(back[HistoryPlinthLayer.body.id]?.timeline), wing = try #require(back[HistoryPlinthLayer.headLeft.id]?.timeline)
        #expect(swing.startTime == sampleTime && wing.startTime >= swing.startTime + Double(swing.duration))

        let closedFly = try await fly(nil, at: 18)
        #expect(closedFly.isEmpty)
        let alertsFly = try await fly(.alerts, at: 19)
        #expect(alertsFly.contains { $0.id == HistoryPlinthLayer.rowRight(5).id }, "ALERT unfolds all 6 mechanical rows")
    }

    /// `showPlinth` stows every layer before the first scene. A banner that comes later still holds that pose.
    @Test func aBannerThatComesLaterStandsInItsPlace() async throws {
        let drive = HistoryPlinthDrive(), footer = HistoryPlinthLayer.footer.id
        var process = SwiftalProcessPanelState()
        func fly(at now: Double) async throws -> [SpatialTransition] {
            drive.advance(await Self.scene(try Self.state(.alerts, process: process), process), at: now)
        }
        #expect(!(try await fly(at: 0)).contains { $0.id == footer })
        (process.alertMessage, process.offerSettings) = ("alerts.allow", true)
        let late = try await fly(at: 5), settled = HistoryPlinthLayer.footer.transform(screen: .alerts, open: true)
        #expect(late.map(\.id) == [footer] && late.allSatisfy { $0.from == settled && $0.to == settled && $0.timeline.duration == 0 })
        #expect(try await fly(at: 6).isEmpty)
    }

    /// A banner that comes while the screen is still opening waits for its turn. Alone it would hang under nothing.
    @Test func aBannerThatComesEarlyWaitsForTheBody() async throws {
        let drive = HistoryPlinthDrive(), footer = HistoryPlinthLayer.footer
        var process = SwiftalProcessPanelState()
        _ = drive.advance(await Self.scene(try Self.state(.alerts, process: process), process), at: 0)
        (process.alertMessage, process.offerSettings) = ("alerts.allow", true)
        let flights = drive.advance(await Self.scene(try Self.state(.alerts, process: process), process), at: 0.05)
        let flight = try #require(flights.first), window = HistoryPlinth.unfoldWindow(for: footer)
        #expect(flights.count == 1 && flight.id == footer.id && flight.from == footer.transform(screen: .alerts, open: false) && flight.to == footer.transform(screen: .alerts, open: true))
        #expect(abs(flight.timeline.startTime - Double(window.start)) < 0.001 && flight.timeline.duration == window.duration)
    }

    @Test(arguments: HistoryPlinthScreen.allCases)
    func plinthDeclaredPosesStayInvariantToDynamicBayHeight(_ screen: HistoryPlinthScreen) async throws {
        var snapshot = try PanelFixtures.processScreen()
        var processA = SwiftalProcessPanelState()
        var processB = SwiftalProcessPanelState()
        switch screen {
        case .trace:
            processB.tab = .orphan
        case .agents:
            snapshot.recentCalls = []
            snapshot.recordingError = nil
        case .alerts:
            processB.alertMessage = "alerts.allow"
            processB.offerSettings = true
        }
        let sceneA = await Self.scene(try Self.state(screen, snapshot: snapshot, process: processA), processA)
        var snapshotB = snapshot
        if screen == .agents {
            snapshotB.recordingError = "disk full"
        }
        let sceneB = await Self.scene(try Self.state(screen, snapshot: snapshotB, process: processB), processB)
        let layersA = Dictionary(sceneA.spatialLayers.filter { $0.id.hasPrefix(HistoryPlinthLayer.prefix) }.map { ($0.id, $0.declared) }) { $1 }
        let layersB = Dictionary(sceneB.spatialLayers.filter { $0.id.hasPrefix(HistoryPlinthLayer.prefix) }.map { ($0.id, $0.declared) }) { $1 }
        #expect(layersA[HistoryPlinthLayer.body.id] != nil)
        for (id, declaredA) in layersA {
            if let declaredB = layersB[id] {
                #expect(declaredA == declaredB, "\(screen) layer \(id) declared transform changed across dynamic bayHeight (would cancel Swiftal reconcile)")
            }
        }
    }

    @Test(arguments: HistoryPlinthScreen.allCases)
    func aStillPanelHasNoMovingPart(_ screen: HistoryPlinthScreen) async throws {
        let process = Self.heaviest(try PanelFixtures.processScreen().tree)
        let scene = await Self.scene(try Self.state(screen, options: .init(reduceMotion: true)), process)
        #expect(HistoryPlinthDrive().advance(scene, at: 1).isEmpty && HistoryGlideDrive().advance(scene, at: 1).isEmpty)
        #expect(!scene.spatialLayers.contains { $0.id.hasPrefix(HistoryGlideDrive.prefix) || $0.id.hasPrefix(HistoryPlinthLayer.prefix) })
        #expect(HistoryPlinth.state(in: scene)?.screen == screen)
    }

    @Test(arguments: HistoryPlinthScreen.allCases)
    func openingPlinthPreSeedsStowedTransformsAndResizesWithoutStaleViewport(_ screen: HistoryPlinthScreen) async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        let host = try #require(live.panel.swiftalHostView)
        live.panel.togglePlinth(screen)
        await host.engine.waitUntilIdle()
        let scene = try #require(host.engine.latestScene)
        #expect(abs(CGFloat(scene.viewport.height) - live.window.frame.height) < 0.5,
                "\(screen): scene viewport \(scene.viewport.height) must match resized window \(live.window.frame.height)")
        // At t ≈ 0, the core spine stands on its edge under the 6 o'Clock PTO Docking Manifold.
        let liveBody = try #require(host.spatialTransform(forLayer: HistoryPlinthLayer.body.id))
        #expect(liveBody.rotationEuler.x > 1.5, "\(screen): body must start on its edge below 6 o'Clock PTO manifold, got \(liveBody.rotationEuler)")
        let liveLeft = try #require(host.spatialTransform(forLayer: HistoryPlinthLayer.headLeft.id))
        #expect(liveLeft.rotationEuler.y < -2.5, "\(screen): headLeft wing must start folded behind core, got yaw=\(liveLeft.rotationEuler.y)")
        #expect(host.metalView.layerContentsPlacement == .topLeft,
                "\(screen): layerContentsPlacement must be pinned to .topLeft so AppKit setFrameSize never resets contentsGravity to .resize")
        #expect(host.metalView.layer?.contentsGravity == .topLeft)
    }

    @Test func linkageDeclaredPoseMatchesAcrossScreensAndFooterIsNotNestedInBody() async throws {
        var declaredLinks: [HistoryPlinthScreen: Transform3D] = [:]
        for screen in HistoryPlinthScreen.allCases {
            var snapshot = try PanelFixtures.processScreen()
            if screen == .agents { snapshot.recordingError = "disk full" }
            let scene = await Self.scene(try Self.state(screen, snapshot: snapshot))
            let linkLayer = try #require(scene.spatialLayers.first { $0.id == HistoryPlinthLayer.link.id })
            let bodyLayer = try #require(scene.spatialLayers.first { $0.id == HistoryPlinthLayer.body.id })
            declaredLinks[screen] = linkLayer.declared
            if screen == .agents {
                let footerLayer = try #require(scene.spatialLayers.first { $0.id == HistoryPlinthLayer.footer.id })
                #expect(footerLayer.parentGroup != bodyLayer.groupId,
                        "footer must be a sibling of body so stowed 89.4° rotations never compose into a 178.8° upside-down flip")
                let dogs = scene.spatialLayers.filter { $0.id.hasPrefix(HistoryGlideDrive.prefix + "dog") }
                #expect(!dogs.isEmpty && dogs.allSatisfy { $0.parentGroup == bodyLayer.groupId },
                        "AGENT clutch dogs must ride inside body so they stay stowed behind the watch until body deploys")
            } else if screen == .alerts {
                let stopbar = try #require(scene.spatialLayers.first { $0.id == HistoryGlideDrive.prefix + "stopbar" })
                #expect(stopbar.parentGroup == bodyLayer.groupId,
                        "ALERT stopbar must ride inside body so it stays stowed behind the watch until body deploys")
            }
        }
        let baseline = try #require(declaredLinks[.trace])
        for (screen, declared) in declaredLinks {
            #expect(declared == baseline, "\(screen) link declared transform must match trace so swap pre-seeding survives reconcile")
        }
    }

    /// A new reading moves the parts that show it. The machine does not start again.
    @Test func aNewReadingMovesTheRods() async throws {
        let glides = HistoryGlideDrive()
        var snapshot = try PanelFixtures.processScreen()
        var process = SwiftalProcessPanelState()
        process.thresholds = [.cpu: 85]
        _ = glides.advance(await Self.scene(try Self.state(.alerts, snapshot: snapshot), process), at: 1)
        let steadyGlide = glides.advance(await Self.scene(try Self.state(.alerts, snapshot: snapshot), process), at: 2)
        #expect(steadyGlide.isEmpty)
        process.thresholds = [.cpu: 400]
        let moved = glides.advance(await Self.scene(try Self.state(.alerts, snapshot: snapshot), process), at: 3).map(\.id)
        #expect(moved == [HistoryGlideDrive.prefix + "stopbar"], "\(moved)")
        snapshot.registrations[.antigravity] = .init(state: .installed)
        _ = glides.advance(await Self.scene(try Self.state(.agents), process), at: 4)
        let closed = glides.advance(await Self.scene(try Self.state(.agents, snapshot: snapshot), process), at: 5).map(\.id)
        #expect(closed == [HistoryGlideDrive.prefix + "dog" + AgentTarget.antigravity.rawValue], "\(closed)")
    }

    // MARK: - The live panel

    private final class ExposedPanel: CydeckDeckPanel {
        var covered = false
        override var occlusionState: NSWindow.OcclusionState { covered ? [] : .visible }
    }

    private actor ScanCounter {
        private(set) var count = 0
        private var held = false
        func add() async {
            count += 1
            while held { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func hold(_ on: Bool) { held = on }
    }

    private actor RegistrationRecorder {
        struct Call: Equatable, Sendable {
            let action: AppModel.Action
            let target: AgentTarget
        }

        private(set) var calls: [Call] = []
        private var states: [AgentTarget: RegistrationState]

        init(_ initial: [AgentTarget: RegistrationState]) {
            self.states = initial
        }

        func status(for target: AgentTarget) -> RegistrationStatus {
            let state = states[target] ?? .notInstalled
            let fingerprint: String? = if case .nameConflict = state { "0123456789ab" } else { nil }
            return RegistrationStatus(target: target, state: state, location: nil, cliPath: nil, entryFingerprint: fingerprint)
        }

        func perform(_ action: AppModel.Action, _ target: AgentTarget) -> RegistrationOutcome {
            calls.append(Call(action: action, target: target))
            let nextState: RegistrationState = switch action {
            case .disconnect: .notInstalled
            case .connect, .replace: .installed
            }
            states[target] = nextState
            let status = status(for: target)
            return RegistrationOutcome(target: target, ok: true, action: action == .disconnect ? "removed" : "registered",
                                       message: "ok", status: status, backup: nil)
        }
    }

    @MainActor private struct Live {
        let suite = "cydeck.plinth.\(UUID().uuidString)"
        let defaults: UserDefaults
        let directory: URL
        let scans = ScanCounter()
        let registrations: RegistrationRecorder
        let model: AppModel
        let window = ExposedPanel()
        let deck: DeckHost
        var panel: PanelHost { deck.panel }

        init(reduceMotion: Bool = true, tree overrideTree: ProcessTree? = nil,
             seedDefaults: ((UserDefaults) -> Void)? = nil) async throws {
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defaults = try #require(UserDefaults(suiteName: suite))
            defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)
            defaults.set(PanelAppearance.dem.rawValue, forKey: "panelAppearance")
            seedDefaults?(defaults)
            let screen = try PanelFixtures.processScreen(), sample = try #require(screen.sample), scans = scans
            let fixtureTree = overrideTree ?? screen.tree
            let recorder = RegistrationRecorder([
                .claudeCode: .installed,
                .codex: .pathUpdateNeeded(registered: "/fixtures/previous/cydeck"),
                .antigravity: .notInstalled,
                .claudeDesktop: .nameConflict(registered: "command=/fixtures/foreign"),
                .cursor: .checkFailed("fixture diagnostic")
            ])
            self.registrations = recorder
            let regOps = AppModel.RegistrationOperations(
                status: { await recorder.status(for: $0) },
                perform: { await recorder.perform($0, $1) }
            )
            let model = AppModel(directory: directory, registration: regOps, defaults: defaults, lanes: .init(fast: { sample }, processes: { req in
                if req.buildsTree { await scans.add() }
                var result = AppModel.ProcessScanResult()
                (result.fresh, result.tree, result.orphans, result.top) = (true, req.buildsTree ? fixtureTree : nil,
                                                                            req.buildsTree ? screen.orphans : nil,
                                                                            req.buildsTree ? screen.topProcesses : [])
                return result
            }), ticks: false)
            self.model = model
            deck = DeckHost(model: model, theme: Theme(options: .init(reduceMotion: reduceMotion)), window: window)
            deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
            try await waitUntil { model.screen.sample != nil }
            let display = NSScreen.main, top = display?.visibleFrame.maxY ?? 900
            deck.open(statusItemFrame: CGRect(x: display?.visibleFrame.midX ?? 600, y: top, width: 24, height: 24), screen: display)
            try #require(deck.mode == .expanded && deck.panel.isExposed)
        }

        func close() {
            deck.hide()
            window.orderOut(nil)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        /// Opens a screen and waits until its body has swung down.
        func stand(_ screen: HistoryPlinthScreen?) async throws {
            if let screen { panel.togglePlinth(screen) }
            try await waitUntil { HistoryPlinth.stands(panel.swiftalHostView?.spatialTransform(forLayer: HistoryPlinth.body)) }
        }

        func openHeight(for screen: HistoryPlinthScreen) -> CGFloat {
            let h = HistoryPlinth.panelHeight(screen: screen, process: panel.processController.state.peek(), data: panel.appliedData)
            return S.fit(CGSize(width: S.panelWidth, height: h), on: window.screen ?? .main).height
        }
        var openHeight: CGFloat {
            guard let s = panel.activeHistoryPlinth?.screen else { return HistoryBoard.panelHeight }
            return openHeight(for: s)
        }
    }

    @Test func aKeyOpensItsScreenAndTheSameKeyStowsIt() async throws {
        let live = try await Live()
        defer { live.close() }
        let closed = live.window.frame
        #expect(closed.height == HistoryBoard.panelHeight)
        try await Task.sleep(for: .milliseconds(80))
        #expect(await live.scans.count == 0, "the closed board reads no process")
        for screen in HistoryPlinthScreen.allCases {
            live.panel.togglePlinth(screen)
            #expect(live.panel.activeHistoryPlinth == HistoryPlinthState(screen: screen))
            #expect(live.window.frame.height == live.openHeight(for: screen) && abs(live.window.frame.maxY - closed.maxY) < 0.5 && live.window.frame.minX == closed.minX)
        }
        try await waitUntil { live.model.screen.tree != nil }
        live.panel.togglePlinth(.alerts)
        #expect(live.panel.activeHistoryPlinth == nil && live.window.frame == closed)
        #expect(live.model.screen.tree == nil, "a closed screen keeps no process list")
    }

    @Test func agentContextMenuPresentsDisconnectAndTraceViaKeyboardPressAndCancelsOnClose() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        live.panel.togglePlinth(.agents)
        // Wait for exact deterministic fixture registrations AND readiness (zero real AgentRegistrar touch).
        try await waitUntil {
            guard live.panel.appliedData?.screen.tree != nil,
                  live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .agents, phase: .open),
                  let claude = live.panel.appliedData?.screen.registrations[.claudeCode],
                  let codex = live.panel.appliedData?.screen.registrations[.codex] else { return false }
            guard claude.state == .installed, !claude.busy, !codex.busy else { return false }
            if case .pathUpdateNeeded = codex.state { return true }
            return false
        }
        let host = try #require(live.panel.swiftalHostView)
        await host.engine.waitUntilIdle()

        // H2: Real keyboard focus + Return/AXPress on BOTH installed-with-share (Claude Code) AND path-drift (Codex)
        // opens the native NSMenu containing explicit Disconnect (and Trace on installed-with-share)!
        for target in [AgentTarget.claudeCode, .codex] {
            var capturedTarget: AgentTarget?
            var capturedMenu: NSMenu?
            var menuOpenCount = 0
            live.panel.onAgentContextMenu = { t, menu in
                menuOpenCount += 1
                capturedTarget = t
                capturedMenu = menu
                return true
            }
            let scene = await host.engine.buildScene()
            let rowID = PanelFocus.row(target).id
            let rowNode = try #require(scene.accessibilityNodes.first { $0.identifier == rowID })
            #expect(rowNode.role == .button && rowNode.focusID == rowID,
                    "H2: \(target) row info plaque must expose focusable button")

            // 1) Activate via real keyboard focus (`setFocus` + `activateFocus`, same path as Return/Space).
            host.setFocus(id: rowID)
            #expect(host.engine.activateFocus(), "H2: keyboard activateFocus must fire non-nil press action for \(target)")
            try await waitUntil { capturedMenu != nil }
            #expect(capturedTarget == target)
            let menu = try #require(capturedMenu)
            let tags = menu.items.compactMap { $0.representedObject as? String }
            #expect(tags.contains("disconnect"), "H2: \(target) menu MUST explicitly include Disconnect (got \(tags))")
            if target == .claudeCode {
                #expect(tags.contains("trace"), "H2: installed-with-share Claude Code menu must also include Trace")
            }

            // 2) Activate separately via real AppKit NSAccessibilityElement.accessibilityPerformPress() (AXPress).
            capturedMenu = nil
            let axChildren = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
            let axRow = try #require(axChildren.first { $0.accessibilityIdentifier() == rowID }, "missing AX element \(rowID)")
            #expect(axRow.accessibilityPerformPress(), "H2: AXPress must trigger menu for \(target)")
            try await waitUntil { capturedMenu != nil }
            let axMenu = try #require(capturedMenu)

            // 3) M2: Retain menu item + target across closePlinth(); closing cancels tracking, rejects stale invocation (0 recorded ops),
            // AND rejects any queued open arriving during `.closing`!
            let disconnectItem = try #require(axMenu.items.first { ($0.representedObject as? String) == "disconnect" })
            let retainedTarget = try #require(disconnectItem.target as AnyObject?)
            let action = try #require(disconnectItem.action, "M2: disconnect menu item must expose a non-nil selector")
            let beforeOpens = menuOpenCount
            live.panel.closePlinth()
            #expect(live.panel.activeHistoryPlinth?.phase == .closing)
            #expect(live.panel.activeAgentMenu == nil, "M2: closePlinth must cancel activeAgentMenu immediately")
            // Queued open during .closing must be rejected!
            live.panel.showAgentContextMenu(target, at: Point2D(x: 160, y: 310))
            #expect(menuOpenCount == beforeOpens && live.panel.activeAgentMenu == nil,
                    "M2: queued menu open during .closing must produce zero menu")
            // Invoking retained stale target after close must trigger ZERO dispatches to RegistrationRecorder!
            _ = retainedTarget.perform(action, with: disconnectItem)
            try await Task.sleep(for: .milliseconds(30))
            #expect(await live.registrations.calls.isEmpty, "M2: retained stale Disconnect must dispatch zero operations")

            // Wait for close settle, then re-open settled .agents for next target.
            live.panel.settings(Theme(options: .init(reduceMotion: true)))
            live.panel.settings(Theme(options: .init(reduceMotion: false)))
            live.panel.togglePlinth(.agents)
            try await waitUntil { live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .agents, phase: .open) }
            await host.engine.waitUntilIdle()
        }

        // 4) M2: Swap initiation cancels activeAgentMenu and rejects queued open + retained stale dispatch during .swapping.
        var swapMenuCount = 0
        var swapCapturedMenu: NSMenu?
        live.panel.onAgentContextMenu = { _, menu in swapMenuCount += 1; swapCapturedMenu = menu; return true }
        live.panel.showAgentContextMenu(.claudeCode, at: Point2D(x: 160, y: 310))
        #expect(swapMenuCount == 1 && live.panel.activeAgentMenu != nil)
        let swapItem = try #require(swapCapturedMenu?.items.first { ($0.representedObject as? String) == "disconnect" })
        let swapTarget = try #require(swapItem.target as AnyObject?)
        let swapAction = try #require(swapItem.action)
        try await live.stand(nil)
        live.panel.togglePlinth(.trace) // enters .swapping
        #expect(live.panel.activeHistoryPlinth?.phase == .swapping)
        #expect(live.panel.activeAgentMenu == nil, "M2: swap initiation must cancel activeAgentMenu")
        live.panel.showAgentContextMenu(.claudeCode, at: Point2D(x: 160, y: 310))
        #expect(swapMenuCount == 1 && live.panel.activeAgentMenu == nil, "M2: queued open during swap must be rejected")
        _ = swapTarget.perform(swapAction, with: swapItem)
        try await Task.sleep(for: .milliseconds(30))
        #expect(await live.registrations.calls.isEmpty, "M2: stale Disconnect during swap must dispatch zero operations")

        // 5) Positive control: invoking Disconnect on an open, live `.agents` panel dispatches `.disconnect` to our fake recorder!
        live.panel.settings(Theme(options: .init(reduceMotion: true)))
        live.panel.togglePlinth(.agents)
        try await waitUntil { live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .agents, phase: .open) }
        for target in [AgentTarget.codex, .claudeCode] {
            var liveMenu: NSMenu?
            live.panel.onAgentContextMenu = { _, menu in liveMenu = menu; return true }
            live.panel.showAgentContextMenu(target, at: Point2D(x: 160, y: 310))
            let item = try #require(liveMenu?.items.first { ($0.representedObject as? String) == "disconnect" })
            let obj = try #require(item.target as AnyObject?)
            let sel = try #require(item.action)
            _ = obj.perform(sel, with: item)
            try await waitUntil { await live.registrations.calls.contains(.init(action: .disconnect, target: target)) }
        }
        let recorded = await live.registrations.calls
        #expect(recorded == [.init(action: .disconnect, target: .codex), .init(action: .disconnect, target: .claudeCode)],
                "M8 positive control: open live menu must dispatch exact fake Disconnect operations")
    }

    @Test func theProcessKeyShowsTheScalesAndAReviewItemShowsTheLeftovers() async throws {
        let live = try await Live()
        defer { live.close() }
        let state = live.panel.processController.state
        // The last list of the other theme.
        live.panel.processController.update { $0.tab = .orphan }
        live.panel.togglePlinth(.trace)
        #expect(state.peek().tab == .trace)
        live.panel.closePlinth()
        live.panel.processController.update { $0.tab = .scan }
        live.panel.togglePlinth(.trace)
        #expect(state.peek().tab == .scan, "the scales leave the choice of the other theme alone")
        live.panel.closePlinth()
        let screen = try #require(live.panel.reviewProcesses(.orphan))
        live.panel.selectStratum(screen)
        #expect(live.panel.activeHistoryPlinth?.screen == .trace && state.peek().tab == .orphan)
        // The open screen changes its list where it stands.
        live.panel.selectStratum(try #require(live.panel.reviewProcesses(.trace)))
        #expect(live.panel.activeHistoryPlinth?.screen == .trace && state.peek().tab == .trace)
        live.panel.selectStratum(try #require(live.panel.reviewProcesses(.trace, metric: .memory)))
        #expect(state.peek().metric == .memory && state.peek().filter == "all")
        live.panel.chooseAppearance(.cydeck)
        #expect(live.panel.reviewProcesses(.orphan) == nil && state.peek().tab == .orphan)
    }

    @Test func escapeStowsTheScreenBeforeItClosesThePanel() async throws {
        let live = try await Live()
        defer { live.close() }
        live.panel.togglePlinth(.trace)
        live.panel.handleEscape()
        #expect(live.panel.activeHistoryPlinth == nil && live.panel.isExposed && live.window.frame.height == HistoryBoard.panelHeight)
        live.panel.handleEscape()
        try await waitUntil { live.deck.mode == .hidden }
    }

    @Test func onlyOneOfTheBayAndTheScreenIsOpen() async throws {
        let live = try await Live()
        defer { live.close() }
        live.panel.toggleHistoryZone(.gpu)
        live.panel.togglePlinth(.agents)
        #expect(live.panel.activeHistoryBay == nil && live.panel.activeHistoryPlinth?.screen == .agents && live.window.frame.height == live.openHeight)
        live.panel.toggleHistoryZone(.cpu)
        #expect(live.panel.activeHistoryPlinth == nil && live.panel.activeHistoryZone == .cpu)
        #expect(live.window.frame.height == S.fit(CGSize(width: S.panelWidth, height: HistoryProcessBayGeometry.expandedPanelHeight), on: live.window.screen ?? .main).height)
    }

    /// The menu, the shortcuts and the links of the CYDECK theme lead to the DEM screens.
    @Test func everyWayLeadsToItsScreen() async throws {
        let live = try await Live()
        defer { live.close() }
        // The three-set Korean input source gives a letter for the key without its modifiers.
        func press(_ key: String) throws -> Bool {
            live.panel.handleShortcut(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                                                    characters: key, charactersIgnoringModifiers: "ᇂ", isARepeat: false, keyCode: 0)))
        }
        live.panel.selectStratum(.processes)
        #expect(live.panel.activeHistoryPlinth?.screen == .trace && live.panel.stratum == .system)
        live.panel.selectStratum(.system)
        #expect(live.panel.activeHistoryPlinth == nil)
        for (key, screen) in [("2", HistoryPlinthScreen.trace), ("3", .agents), ("4", .alerts)] {
            #expect(try press(key) && live.panel.activeHistoryPlinth?.screen == screen)
        }
        #expect(try press("1") && live.panel.activeHistoryPlinth == nil)
        live.panel.togglePlinth(.alerts)
        try await waitUntil { live.panel.appliedData?.screen.tree != nil }
        live.panel.traceProcess(5102, token: live.model.screen.tree?.nodes[5102]?.startToken, metric: nil)
        #expect(live.panel.activeHistoryPlinth?.screen == .trace && live.panel.breadcrumbs.isEmpty)
        let tree = try #require(live.model.screen.tree)
        #expect(HistoryScales(tree, live.panel.processController.state.peek()).path.last?.pids == [5102])
        live.panel.jumpToAgent(.codex)
        #expect(live.panel.activeHistoryPlinth?.screen == .agents)
        live.panel.traceAgent(.codex)
        #expect(live.panel.activeHistoryPlinth?.screen == .trace)
        #expect(HistoryScales(tree, live.panel.processController.state.peek()).path.last?.pids == [500])
    }

    @Test func theScalesOpenToTopGroupsAndTraceDrillsIntoOwningGroup() async throws {
        let live = try await Live()
        defer { live.close() }
        live.panel.processController.update { $0.selected = nil; $0.drilledGroupID = nil }
        live.panel.togglePlinth(.trace)
        try await waitUntil { live.panel.appliedData?.screen.tree != nil }
        // Fresh open lands on the 5-group top-level cartridge rack.
        #expect(live.panel.processController.state.peek().drilledGroupID == nil)
        // Explicit trace drills directly into the owning group and selects the process.
        let tree = try #require(live.model.screen.tree)
        let pid = try #require(ProcessTreeRows.leader(tree, metric: .cpu))
        live.panel.traceProcess(pid, token: tree.nodes[pid]?.startToken, metric: .cpu)
        let drilled = live.panel.processController.state.peek()
        #expect(drilled.drilledGroupID != nil)
        #expect(HistoryScales(tree, drilled).path.last?.pids == [pid])
    }

    @Test func aProcessThatIsGoneIsNotReplacedByAnother() async throws {
        let live = try await Live()
        defer { live.close() }
        live.panel.togglePlinth(.alerts)
        try await waitUntil { live.panel.appliedData?.screen.tree != nil }
        live.panel.traceProcess(4821, token: "another start", metric: nil)
        let tree = try #require(live.model.screen.tree), process = live.panel.processController.state.peek()
        #expect(live.panel.activeHistoryPlinth?.screen == .trace && !HistoryScales(tree, process).isChosen)
        #expect(process.selected == nil && process.drilledGroupID == nil && process.goneTarget != nil,
                "H4: failed token check must retain distinct goneTarget and never substitute bare PID")
        let scene = try await #require(live.panel.swiftalHostView).engine.buildScene(), words = L10n.text("plinth.gone")
        let expectedVisible = HistoryScalesView.visibleGoneText(forWidth: HistoryPlinth.centerWidth - 23)
        #expect(scene.accessibilityNodes.contains { $0.identifier == "process.gone" && $0.label?.contains(words) == true })
        #expect(scene.textRuns.contains { $0.frame.y >= HistoryPlinth.top && $0.text == expectedVisible && $0.isWhole })
        // Re-opening fresh resets to top-level groups and clears goneTarget.
        live.panel.closePlinth()
        live.panel.togglePlinth(.trace)
        #expect(live.panel.processController.state.peek().drilledGroupID == nil && live.panel.processController.state.peek().goneTarget == nil)
    }

    // MARK: - Repair Pass 1 Regressions (H1, H3, H4, M1, M3, M6, M7)

    @Test func h1AlertPointerScrubAndStepButtonsWorkAcrossWidthAndMetricMatrix() async throws {
        let full = try PanelFixtures.processScreen()
        // Independent analytical geometric-mean midpoint & endpoint oracles (NOT calling HistoryStopBar.value!).
        let oracles: [OriginMetric: (min: Double, mid: Double, max: Double)] = [
            .cpu: (5.0, sqrt(5.0 * 1600.0), 1600.0),
            .memory: (256.0, sqrt(256.0 * 65536.0), 65536.0),
            .disk: (1.0, sqrt(1.0 * 1024.0), 1024.0)
        ]
        for width: CGFloat in [320, 360, 380] {
            for metric in OriginMetric.allCases {
                let suite = "cydeck.h1.\(UUID().uuidString)"
                let defaults = try #require(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }

                let oracle = try #require(oracles[metric])
                defaults.set(metric.rawValue, forKey: "originMetric")
                defaults.set(true, forKey: "originAlerts")
                defaults.set(oracle.mid, forKey: ThresholdStepper.key(metric))
                var initial = SwiftalProcessPanelState()
                initial.metric = metric
                initial.alerts = true
                initial.thresholds[metric] = oracle.mid
                let controller = SwiftalProcessController(initial, defaults: defaults)
                let state = try Self.state(.alerts, snapshot: full, process: initial, options: .init(reduceMotion: true), language: .ko, width: width)
                let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen), processes: controller)
                let engine = SwiftalEngine(root: root, viewport: .init(width: Float(width), height: Float(state.size.height)), scale: 2, clearColor: .clear)
                let built = await engine.buildScene()

                // Strictly disjoint hit zones: decrease | threshold | increase
                let dec = try Self.node("process.decrease", built)
                let track = try Self.node("process.threshold", built)
                let inc = try Self.node("process.increase", built)
                #expect(dec.frame.maxX <= track.frame.x + 0.01, "H1: decrease overlaps scrub track at \(width) \(metric)")
                #expect(track.frame.maxX <= inc.frame.x + 0.01, "H1: increase overlaps scrub track at \(width) \(metric)")

                // 1) Real cross-track drag: began(left) -> changed(center) -> ended(right) against independent oracles!
                let leftPt = Point2D(x: track.frame.x + 0.01, y: track.frame.midY)
                let midPt = Point2D(x: track.frame.x + track.frame.width * 0.5, y: track.frame.midY)
                let rightPt = Point2D(x: track.frame.maxX - 0.01, y: track.frame.midY)
                #expect(engine.handlePointer(PointerEvent(phase: .began, location: leftPt)))
                #expect(abs(controller.state.peek().threshold - oracle.min) <= max(0.5, oracle.min * 0.01))
                // Defaults MUST NOT change mid-drag before .ended!
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == oracle.mid)
                #expect(engine.handlePointer(PointerEvent(phase: .changed, location: midPt)))
                #expect(abs(controller.state.peek().threshold - oracle.mid) <= max(1.0, oracle.mid * 0.01))
                #expect(engine.handlePointer(PointerEvent(phase: .ended, location: rightPt)))
                #expect(abs(controller.state.peek().threshold - oracle.max) <= max(1.0, oracle.max * 0.01))
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == controller.state.peek().threshold)

                // 2) Cancelled cross-track drag restores exact pre-drag value and leaves defaults untouched.
                let beforeCancel = controller.state.peek().threshold
                #expect(engine.handlePointer(PointerEvent(phase: .began, location: midPt)))
                #expect(controller.state.peek().threshold != beforeCancel)
                #expect(engine.handlePointer(PointerEvent(phase: .cancelled, location: leftPt)))
                #expect(controller.state.peek().threshold == beforeCancel, "H1: cancelled scrub must restore origin")
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == beforeCancel)

                // 3) Stale .ended with no active transaction is rejected!
                controller.scrubThreshold(phase: .ended, fraction: 0.0, metric: metric, gestureID: 999_999)
                #expect(controller.state.peek().threshold == beforeCancel)

                // 3b) H1 per-capture gestureID isolation:
                // Sequence 1: begin A -> abort -> begin B -> late changed/cancelled/ended A (all rejected!) -> ended B commits!
                let gidA = controller.beginScrub(fraction: 0.1, metric: metric)
                controller.abortScrub()
                #expect(controller.state.peek().threshold == beforeCancel)
                let gidB = controller.beginScrub(fraction: 0.5, metric: metric)
                let bPreview = controller.state.peek().threshold
                controller.scrubThreshold(phase: .changed, fraction: 0.9, metric: metric, gestureID: gidA)
                #expect(controller.state.peek().threshold == bPreview && controller.state.peek().scrubTransaction?.gestureID == gidB)
                controller.scrubThreshold(phase: .cancelled, fraction: 0.1, metric: metric, gestureID: gidA)
                #expect(controller.state.peek().threshold == bPreview && controller.state.peek().scrubTransaction?.gestureID == gidB)
                controller.scrubThreshold(phase: .ended, fraction: 0.9, metric: metric, gestureID: gidA)
                #expect(controller.state.peek().threshold == bPreview && controller.state.peek().scrubTransaction?.gestureID == gidB)
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == beforeCancel)
                controller.scrubThreshold(phase: .ended, fraction: 0.5, metric: metric, gestureID: gidB)
                let committedB = controller.state.peek().threshold
                #expect(abs(committedB - oracle.mid) <= max(1.0, oracle.mid * 0.01))
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == committedB)

                // Sequence 2: same-metric overlapping begin A -> begin B -> cancel B restores true pre-A committed value!
                let overA = controller.beginScrub(fraction: 0.05, metric: metric)
                #expect(controller.state.peek().threshold != committedB)
                let overB = controller.beginScrub(fraction: 0.85, metric: metric)
                #expect(controller.state.peek().scrubTransaction?.origin == committedB)
                controller.scrubThreshold(phase: .cancelled, fraction: 0.85, metric: metric, gestureID: overB)
                #expect(controller.state.peek().threshold == committedB, "H1: cancel B after overlapping same-metric begin must restore pre-A origin")
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == committedB)
                controller.scrubThreshold(phase: .ended, fraction: 0.05, metric: metric, gestureID: overA)
                #expect(controller.state.peek().threshold == committedB)
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == committedB)

                // Sequence 3: Two separate `makeScrubHandler` captures (A vs B) cannot interfere across gesture boundaries!
                let handlerA = controller.makeScrubHandler(metric: metric, fallbackWidth: 70)
                let handlerB = controller.makeScrubHandler(metric: metric, fallbackWidth: 70)
                handlerA(PointerEvent(phase: .began, location: .zero, localLocation: Point2D(x: 7, y: 8), nodeSize: Size2D(width: 70, height: 16)))
                handlerB(PointerEvent(phase: .began, location: .zero, localLocation: Point2D(x: 35, y: 8), nodeSize: Size2D(width: 70, height: 16)))
                let afterHandlerB = controller.state.peek().threshold
                handlerA(PointerEvent(phase: .ended, location: .zero, localLocation: Point2D(x: 68, y: 8), nodeSize: Size2D(width: 70, height: 16)))
                #expect(controller.state.peek().threshold == afterHandlerB, "H1: stale capture A .ended must not override active capture B")
                #expect((defaults.object(forKey: ThresholdStepper.key(metric)) as? NSNumber)?.doubleValue == committedB)
                handlerB(PointerEvent(phase: .cancelled, location: .zero, localLocation: Point2D(x: 35, y: 8), nodeSize: Size2D(width: 70, height: 16)))
                #expect(controller.state.peek().threshold == committedB)

                // 4) Tap step buttons cleanly adjust threshold without hitting scrub track.
                let beforeDec = controller.state.peek().threshold
                #expect(engine.handleTap(at: Point2D(x: dec.frame.midX, y: dec.frame.midY)))
                #expect(controller.state.peek().threshold == ThresholdStepper.stepped(beforeDec, metric, by: -1))
                let afterDec = controller.state.peek().threshold
                #expect(engine.handleTap(at: Point2D(x: inc.frame.midX, y: inc.frame.midY)))
                #expect(controller.state.peek().threshold == ThresholdStepper.stepped(afterDec, metric, by: 1))
            }
        }

        // 5) Mounted Live host teardown rollback using isolated suite defaults (ZERO UserDefaults.standard mutation!):
        let stdMetricBefore = UserDefaults.standard.string(forKey: "originMetric")
        let stdCPUBefore = (UserDefaults.standard.object(forKey: ThresholdStepper.key(.cpu)) as? NSNumber)?.doubleValue
        let seededCPU = 120.0
        let live = try await Live { d in
            d.set(OriginMetric.cpu.rawValue, forKey: "originMetric")
            d.set(true, forKey: "originAlerts")
            d.set(seededCPU, forKey: ThresholdStepper.key(.cpu))
        }
        defer { live.close() }
        live.panel.togglePlinth(.alerts)
        try await waitUntil { live.panel.appliedData?.screen.tree != nil }
        let host = try #require(live.panel.swiftalHostView)
        await host.engine.waitUntilIdle()
        #expect(live.panel.processController.state.peek().metric == .cpu)
        #expect(live.panel.processController.state.peek().threshold == seededCPU)
        let liveScene = await host.engine.buildScene()
        let liveTrack = try Self.node("process.threshold", liveScene)

        // 5a) Begin scrub via pointer, then hit Escape mid-drag -> rolls back and rejects late .ended!
        #expect(host.engine.handlePointer(PointerEvent(phase: .began, location: Point2D(x: liveTrack.frame.x + liveTrack.frame.width * 0.1, y: liveTrack.frame.midY))))
        let escapeGid = try #require(live.panel.processController.state.peek().scrubTransaction?.gestureID)
        #expect(live.panel.processController.state.peek().threshold != seededCPU)
        live.panel.handleEscape()
        #expect(live.panel.processController.state.peek().threshold == seededCPU, "H1: Escape mid-drag must abort & roll back scrub")
        #expect(live.panel.processController.state.peek().scrubTransaction == nil)
        #expect((live.defaults.object(forKey: ThresholdStepper.key(.cpu)) as? NSNumber)?.doubleValue == seededCPU)
        live.panel.processController.scrubThreshold(phase: .ended, fraction: 0.1, metric: .cpu, gestureID: escapeGid)
        #expect(live.panel.processController.state.peek().threshold == seededCPU)

        // 5b) Re-open, begin scrub on CPU, switch metric to MEM -> CPU rolls back cleanly in live state AND isolated suite!
        live.panel.togglePlinth(.alerts)
        _ = live.panel.processController.beginScrub(fraction: 0.2, metric: .cpu)
        #expect(live.panel.processController.state.peek().threshold != seededCPU)
        live.panel.chooseOriginMetric(.memory)
        #expect(live.panel.processController.state.peek().thresholds[.cpu] == seededCPU, "H1: switching metric mid-scrub must roll back CPU")
        #expect(live.panel.processController.state.peek().scrubTransaction == nil)
        #expect((live.defaults.object(forKey: ThresholdStepper.key(.cpu)) as? NSNumber)?.doubleValue == seededCPU)
        #expect(live.defaults.string(forKey: "originMetric") == OriginMetric.memory.rawValue)

        // 5c) Real host detach (`deck.hide()` -> `panel.detach`) WHILE a scrub transaction is active -> rolls back live state AND isolated suite cleanly!
        live.panel.chooseOriginMetric(.cpu)
        let detachGid = live.panel.processController.beginScrub(fraction: 0.85, metric: .cpu)
        #expect(live.panel.processController.state.peek().scrubTransaction?.gestureID == detachGid)
        #expect(live.panel.processController.state.peek().threshold != seededCPU)
        live.deck.hide()
        #expect(live.panel.processController.state.peek().scrubTransaction == nil, "H1: detach mid-scrub must clear transaction")
        #expect(live.panel.processController.state.peek().thresholds[.cpu] == seededCPU, "H1: detach mid-scrub must roll back threshold")
        #expect((live.defaults.object(forKey: ThresholdStepper.key(.cpu)) as? NSNumber)?.doubleValue == seededCPU)
        live.panel.processController.scrubThreshold(phase: .ended, fraction: 0.85, metric: .cpu, gestureID: detachGid)
        #expect(live.panel.processController.state.peek().thresholds[.cpu] == seededCPU)

        // Verify ZERO UserDefaults.standard mutation across the entire live rollback sequence!
        #expect(UserDefaults.standard.string(forKey: "originMetric") == stdMetricBefore)
        #expect((UserDefaults.standard.object(forKey: ThresholdStepper.key(.cpu)) as? NSNumber)?.doubleValue == stdCPUBefore)
    }

    @Test(arguments: [0, 4, 5, 6])
    func h3LeftoversComposesLiveAndUnmatchedResultsBeforePagingWithIndividualAX(liveCount: Int) async throws {
        var snap = try PanelFixtures.processScreen()
        let baseReport = try #require(snap.orphans)
        let seed = try #require(baseReport.processes.first)
        let liveRows = (0..<liveCount).map { i in
            OrphanReport.Row(pid: Int32(8100 + i), startToken: seed.startToken, name: "worker\(i)",
                             memoryBytes: seed.memoryBytes, cpuSeconds: seed.cpuSeconds,
                             startedAt: seed.startedAt, session: seed.session,
                             endedAt: seed.endedAt, endedAfter: seed.endedAfter, agent: seed.agent)
        }
        snap.orphans = OrphanReport(observedAt: baseReport.observedAt, coverageSince: baseReport.coverageSince,
                                    coverageGaps: 0, processes: liveRows)
        var terms: [AppModel.TerminationResult] = [
            .init(pid: 9901, name: "ghostA", message: "Permission denied", isError: true),
            .init(pid: 9902, name: "ghostB", message: "Still running", isError: true)
        ]
        if let firstLive = liveRows.first {
            terms.insert(.init(pid: firstLive.pid, name: firstLive.name, message: "Terminated", isError: false), at: 0)
        }
        snap.terminations = terms

        let totalUnified = liveCount + 2
        let expectedPages = max(1, (totalUnified + 4) / 5)
        var seenUnmatched: [String] = []
        for page in 0..<expectedPages {
            var process = SwiftalProcessPanelState()
            process.tab = .orphan
            process.page = page
            let scene = await Self.scene(try Self.state(.trace, snapshot: snap, process: process, language: .en, width: 380), process)
            // Inspect RAW AX identifier occurrences (not Set-deduped!) so duplicates are caught immediately.
            let rawIDs = Self.identifiers(scene)
            #expect(rawIDs.filter { $0 == "orphan.coverage" }.count == 1, "M8: orphan.coverage must appear exactly once")
            if liveCount == 0 && page == 0 {
                // Empty placeholder must NOT hide unmatched result 0!
                #expect(rawIDs.filter { $0 == "orphan.result.9901" }.count == 1)
                #expect(rawIDs.filter { $0 == "orphan.result.9902" }.count == 1)
            }
            if liveCount > 0 && page == 0 {
                #expect(rawIDs.filter { $0 == "orphan.result.8100" }.count == 1, "matched live termination result must appear once")
            }
            for pid in ["orphan.result.9901", "orphan.result.9902"] {
                let count = rawIDs.filter { $0 == pid }.count
                #expect(count <= 1, "H3: duplicate AX node \(pid) on page \(page)")
                if count == 1 { seenUnmatched.append(pid) }
            }
        }
        // Both unmatched results must appear ONCE across all pages (never dropped and never duplicated across pages!).
        #expect(seenUnmatched.sorted() == ["orphan.result.9901", "orphan.result.9902"],
                "H3 (liveCount=\(liveCount)): seenUnmatched=\(seenUnmatched)")

        // Same-PID name collision disambiguates AX identifiers cleanly (verified on raw counts).
        if liveCount == 0 {
            var collideSnap = snap
            collideSnap.terminations = [
                .init(pid: 9901, name: "alpha", message: "Exited", isError: false),
                .init(pid: 9901, name: "beta", message: "Still running", isError: true)
            ]
            var p = SwiftalProcessPanelState()
            p.tab = .orphan
            let cScene = await Self.scene(try Self.state(.trace, snapshot: collideSnap, process: p, language: .en, width: 380), p)
            let cRawIDs = Self.identifiers(cScene)
            #expect(cRawIDs.filter { $0 == "orphan.result.9901.alpha" }.count == 1)
            #expect(cRawIDs.filter { $0 == "orphan.result.9901.beta" }.count == 1)
        }
    }

    @Test func h4AndM1DrilldownMultiLevelNavigationNormalizationAndPage2WorkCleanly() async throws {
        let full = try PanelFixtures.processScreen()
        let now = full.sample?.timestamp ?? Date(timeIntervalSinceReferenceDate: 650_000_000)
        let tree = try #require(full.tree)

        // 1) M1: Multi-sibling root (`unknown` containing `Xcode` + nested synthetic `other` -> `Slack`)
        var p = SwiftalProcessPanelState()
        p.drilledGroupID = "unknown"
        let unknownModel = HistoryProcDrilldown(tree: tree, state: p)
        #expect(unknownModel.entries.contains { $0.id == "other" && $0.isGroup && $0.canDrill })
        p.drilledGroupID = "other"
        let otherModel = HistoryProcDrilldown(tree: tree, state: p)
        #expect(otherModel.drilledParentID == "unknown")
        #expect(otherModel.entries.map(\.title) == ["Slack"])

        // 2) H4: Two-to-one leaf regrouping (`swift-frontend` 5101/5102 -> single 5101): MUST re-reveal live 5101, NEVER mark ended!
        var groupedSel = SwiftalProcessPanelState()
        let path5101 = try #require(ProcessTreeRows.reveal(5101, in: tree, metric: .cpu))
        groupedSel.reveal(5101, token: tree.nodes[5101]?.startToken, in: tree)
        groupedSel.drilledGroupID = path5101.expand.last // grouped synthetic parent `5100/group/swift-frontend`
        groupedSel.expanded.formUnion(path5101.expand)
        #expect(groupedSel.drilledGroupID?.contains("/group/") == true)
        let singleFrontendTree = ProcessTree(fixture: [
            ProcessTree.FixtureProcess(pid: 500, ppid: 1, name: "codex", started: now.addingTimeInterval(-6000), cpuPercent: 3.0, memoryBytes: 260 << 20),
            ProcessTree.FixtureProcess(pid: 501, ppid: 500, name: "cydeck", started: now.addingTimeInterval(-5900), cpuPercent: 0.2, memoryBytes: 17 << 20),
            ProcessTree.FixtureProcess(pid: 5100, ppid: 500, name: "swift-build", started: now.addingTimeInterval(-900), cpuPercent: 4.0, memoryBytes: 140 << 20),
            ProcessTree.FixtureProcess(pid: 5101, ppid: 5100, name: "swift-frontend", started: now.addingTimeInterval(-400), cpuPercent: 41.0, memoryBytes: 512 << 20)
        ], sessions: [(serverPid: 501, agentPid: 500, name: "codex")], at: now)
        HistoryProcDrilldown.normalize(&groupedSel, in: singleFrontendTree)
        #expect(groupedSel.goneTarget == nil, "H4: two-to-one regrouping must NOT declare live 5101 ended")
        #expect(groupedSel.selected == singleFrontendTree.nodes[5101]?.identity)
        #expect(groupedSel.drilledGroupID == singleFrontendTree.nodes[5100]?.identity)

        // 3) H4: Disappear -> phantom height drops + goneTarget set; different-token PID reuse stays gone; same-token recovery clears gone!
        var sel = Self.heaviest(tree, metric: .cpu) // node (4821) under claude (400)
        let nodeID = try #require(sel.selected)
        let origToken = try #require(tree.nodes[4821]?.startToken)
        let withInlineHeight = HistoryPlinth.bayHeight(screen: .trace, process: sel, data: PanelData(full))
        #expect(withInlineHeight == HistoryPlinth.baseBayHeight + HistoryPlinth.inlineTraceStripHeight)

        let reducedTree = ProcessTree(fixture: [
            ProcessTree.FixtureProcess(pid: 400, ppid: 1, name: "claude", started: now.addingTimeInterval(-7000), cpuPercent: 9.4, memoryBytes: 420 << 20),
            ProcessTree.FixtureProcess(pid: 401, ppid: 400, name: "cydeck", started: now.addingTimeInterval(-6900), cpuPercent: 0.4, memoryBytes: 18 << 20)
        ], sessions: [(serverPid: 401, agentPid: 400, name: "claude-code")], at: now)
        HistoryProcDrilldown.normalize(&sel, in: reducedTree)
        #expect(sel.selected == nil && sel.goneTarget == .row(nodeID))
        var reducedSnap = full
        reducedSnap.tree = reducedTree
        #expect(HistoryPlinth.bayHeight(screen: .trace, process: sel, data: PanelData(reducedSnap)) == HistoryPlinth.baseBayHeight)

        // Token-based goneTarget recovery: different token stays gone; exact same startToken clears goneTarget!
        var tokenGone = SwiftalProcessPanelState()
        tokenGone.goneTarget = .token(pid: 4821, startToken: origToken)
        let reusedTree = ProcessTree(fixture: [
            ProcessTree.FixtureProcess(pid: 400, ppid: 1, name: "claude", started: now.addingTimeInterval(-7000), cpuPercent: 9.4, memoryBytes: 420 << 20),
            ProcessTree.FixtureProcess(pid: 401, ppid: 400, name: "cydeck", started: now.addingTimeInterval(-6900), cpuPercent: 0.4, memoryBytes: 18 << 20),
            ProcessTree.FixtureProcess(pid: 4821, ppid: 400, name: "reused-worker", started: now.addingTimeInterval(-10), cpuPercent: 20, memoryBytes: 50 << 20)
        ], sessions: [(serverPid: 401, agentPid: 400, name: "claude-code")], at: now)
        HistoryProcDrilldown.normalize(&sel, in: reusedTree)
        #expect(sel.goneTarget == .row(nodeID) && sel.selected == nil, "H4: PID reuse with different start time must stay gone")
        HistoryProcDrilldown.normalize(&tokenGone, in: reusedTree)
        #expect(tokenGone.goneTarget == .token(pid: 4821, startToken: origToken), "H4: different-token PID reuse must stay gone")
        HistoryProcDrilldown.normalize(&sel, in: tree)
        #expect(sel.goneTarget == nil)
        HistoryProcDrilldown.normalize(&tokenGone, in: tree)
        #expect(tokenGone.goneTarget == nil, "H4: same-token return must clear token goneTarget")

        // 4) H4: 7->6 child exit keeps Next button AND reserves subtitle rect strictly left of Next (zero overlap!).
        let sevenTree = ProcessTree(fixture: [
            ProcessTree.FixtureProcess(pid: 10, ppid: 1, name: "claude", started: now, cpuPercent: 1, memoryBytes: 10 << 20)
        ] + (0..<7).map { i in
            ProcessTree.FixtureProcess(pid: Int32(100 + i), ppid: 10, name: "job\(i)", started: now, cpuPercent: Double(90 - i * 8), memoryBytes: 10 << 20)
        } + [
            ProcessTree.FixtureProcess(pid: 205, ppid: 105, name: "sub5", started: now, cpuPercent: 2, memoryBytes: 5 << 20)
        ], sessions: [(serverPid: 106, agentPid: 10, name: "claude-code")], at: now)
        let sixTree = ProcessTree(fixture: [
            ProcessTree.FixtureProcess(pid: 10, ppid: 1, name: "claude", started: now, cpuPercent: 1, memoryBytes: 10 << 20)
        ] + (0..<6).map { i in
            ProcessTree.FixtureProcess(pid: Int32(100 + i), ppid: 10, name: "job\(i)", started: now, cpuPercent: Double(90 - i * 8), memoryBytes: 10 << 20)
        } + [
            ProcessTree.FixtureProcess(pid: 205, ppid: 105, name: "sub5", started: now, cpuPercent: 2, memoryBytes: 5 << 20)
        ], sessions: [(serverPid: 105, agentPid: 10, name: "claude-code")], at: now)
        var paged = SwiftalProcessPanelState()
        paged.drilledGroupID = try #require(sevenTree.nodes[10]?.identity)
        paged.selected = sevenTree.nodes[106]?.identity
        HistoryProcDrilldown.normalize(&paged, in: sixTree)
        #expect(paged.goneTarget != nil && paged.selected == nil)
        var sixSnap = full
        sixSnap.tree = sixTree
        // 4) H4: 7->6 child exit keeps Next button AND emits exact non-truncated visible ended text (`plinth.gone` or
        // `plinth.goneShort`) with >= 2.5 pt clearance from Next across ALL 11 locales at BOTH 320 pt and 380 pt!
        let pagedWidth: Float = (HistoryPlinth.headerCenterRect.maxX - 24) - (HistoryPlinth.headerCenterRect.x + 21) - 2.5
        for language in L10n.Language.allCases {
            let fullGone = L10n.withLocale(language.rawValue) { L10n.text("plinth.gone") }
            let expectedPaged = L10n.withLocale(language.rawValue) { HistoryScalesView.visibleGoneText(forWidth: pagedWidth) }
            for width: CGFloat in [320, 380] {
                let pagedGoneScene = await Self.scene(try Self.state(.trace, snapshot: sixSnap, process: paged, language: language, width: width), paged)
                let nextBtn = try Self.node("history.page", pagedGoneScene)
                let goneAX = try Self.node("process.gone", pagedGoneScene)
                #expect(goneAX.label?.contains(fullGone) == true, "H4 (\(language) \(width)): AX must retain full plinth.gone")
                #expect(goneAX.frame.maxX <= nextBtn.frame.x - 2.5 + 0.01,
                        "H4 (\(language) \(width)): gone AX (\(goneAX.frame.maxX)) must stay >= 2.5 pt left of Next (\(nextBtn.frame.x))")
                let goneRun = try #require(pagedGoneScene.textRuns.first { $0.frame.y >= HistoryPlinth.top && $0.text == expectedPaged },
                                           "H4 (\(language) \(width)): missing exact visible gone text '\(expectedPaged)'")
                #expect(!goneRun.text.isEmpty && goneRun.isWhole, "H4 (\(language) \(width)): visible gone text must not ellipsize")
                #expect(nextBtn.frame.x - goneRun.frame.maxX >= 2.5 - 0.01,
                        "H4 (\(language) \(width)): visible gone run (\(goneRun.frame.maxX)) must stay >= 2.5 pt left of Next (\(nextBtn.frame.x))")
            }
        }

        // 5) M1: Single mounted Live host verifying real async `host.focusedID` across Next -> Right -> Left, Back latch, AND ⌘[!
        let liveNav = try await Live(tree: sixTree)
        defer { liveNav.close() }
        liveNav.panel.togglePlinth(.trace)
        try await waitUntil { liveNav.panel.appliedData?.screen.tree?.nodes[105] != nil }
        let host = try #require(liveNav.panel.swiftalHostView)
        let parentID = try #require(sixTree.nodes[10]?.identity)
        let child5ID = try #require(sixTree.nodes[105]?.identity)
        let sub5ID = try #require(sixTree.nodes[205]?.identity)
        let child5Focus = "process.tree." + child5ID
        let sub5Focus = "process.tree." + sub5ID

        liveNav.panel.processController.update {
            $0.drilledGroupID = parentID
            $0.page = 0
            $0.expanded.insert(parentID)
        }
        await host.engine.waitUntilIdle()
        let page0Scene = await host.engine.buildScene()
        let pageBtn = try Self.node("history.page", page0Scene)
        #expect(host.engine.handleTap(at: Point2D(x: pageBtn.frame.midX, y: pageBtn.frame.midY)))
        #expect(liveNav.panel.processController.state.peek().page == 1 && liveNav.panel.processController.state.peek().selected == nil)
        await host.engine.waitUntilIdle()

        let rightEvent = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124))
        let leftEvent = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 123))
        let cmdBracketEvent = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "[", charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33))

        // 5a) Right arrow into page-2 child (`job5`) -> Left arrow restores page 1 AND real `host.focusedID == child5Focus`!
        host.setFocus(id: child5Focus)
        #expect(host.onKeyDown?(rightEvent) == true)
        #expect(liveNav.panel.processController.state.peek().drilledGroupID == child5ID && liveNav.panel.processController.state.peek().page == 0)
        await host.engine.waitUntilIdle()
        host.setFocus(id: sub5Focus)
        #expect(host.onKeyDown?(leftEvent) == true)
        #expect(liveNav.panel.processController.state.peek().drilledGroupID == parentID)
        #expect(liveNav.panel.processController.state.peek().page == 1, "M1: Left arrow from page-2 child must restore parent page 1")
        try await waitUntil { host.focusedID == child5Focus }
        #expect(host.focusedID == child5Focus)

        // 5b) Right arrow into page-2 child -> click real Back latch -> restores page 1 AND real `host.focusedID == child5Focus`!
        #expect(host.onKeyDown?(rightEvent) == true)
        #expect(liveNav.panel.processController.state.peek().drilledGroupID == child5ID)
        await host.engine.waitUntilIdle()
        let drilledScene = await host.engine.buildScene()
        let backBtn = try Self.node("history.proc.back", drilledScene)
        #expect(host.engine.handleTap(at: Point2D(x: backBtn.frame.midX, y: backBtn.frame.midY)))
        #expect(liveNav.panel.processController.state.peek().drilledGroupID == parentID)
        #expect(liveNav.panel.processController.state.peek().page == 1, "M1: Back latch from page-2 child must restore parent page 1")
        try await waitUntil { host.focusedID == child5Focus }
        #expect(host.focusedID == child5Focus)

        // 5c) Right arrow into page-2 child -> press real ⌘[ (`handleShortcut`) -> restores page 1 AND real `host.focusedID == child5Focus`!
        #expect(host.onKeyDown?(rightEvent) == true)
        #expect(liveNav.panel.processController.state.peek().drilledGroupID == child5ID)
        await host.engine.waitUntilIdle()
        #expect(liveNav.panel.handleShortcut(cmdBracketEvent) == true)
        #expect(liveNav.panel.processController.state.peek().drilledGroupID == parentID)
        #expect(liveNav.panel.processController.state.peek().page == 1, "M1: ⌘[ from page-2 child must restore parent page 1")
        try await waitUntil { host.focusedID == child5Focus }
        #expect(host.focusedID == child5Focus)
    }

    @Test func m3OuterPodMountSeamsAndAlertShaftClearanceStayStrictlyInBoundsAcrossAllWidths() {
        for intW in 320...380 {
            let width = Float(intW)
            let layout = HistoryCasePodsLayout(panelWidth: width, boardTop: HistoryPlinth.boardTop)
            let L = layout.boardLeading
            // Stationary Gimbal Cradle seams clear MEM (L+19.26), SSD (L+238.74), E-cluster (L+241.10), and 2-fan E-core (L+255.0).
            #expect(layout.leftCaseSeamX < L + 19.26, "w=\(intW)")
            #expect(layout.rightCaseSeamX > L + 238.74, "w=\(intW)")
            #expect(layout.alertHornSeamX > L + 255.0, "w=\(intW)")
            #expect(layout.alertPod.x >= L + 255.9, "ADR 0017: alertPod must clear 2-fan E-core envelope at w=\(intW)")

            // Articulated brass linkage routes from each outer Gimbal Cradle pod along the outer rail down through
            // the 6 o'Clock PTO Docking Manifold into the bottom bay (`y = 265 pt`), zero crossing of B1/B2.
            for screen in HistoryPlinthScreen.allCases {
                let pts = layout.linkagePoints(for: screen)
                let expectedCount = screen == .alerts ? 7 : 5
                #expect(pts.count == expectedCount, "\(screen) w=\(intW)")
                for pt in pts {
                    #expect(pt.x - 4.1 >= 1.5 && pt.x + 4.1 <= width - 1.5, "\(screen) bearing at x=\(pt.x) overflows w=\(intW)")
                }
                if screen == .alerts {
                    #expect(pts[1].x == layout.alertHornSeamX && pts[2].x == layout.alertHornSeamX,
                            "ALERT upper linkage must stay on alertHornSeamX clear of 2-fan B1 E-core barrel at w=\(intW)")
                }
                let end = pts.last!
                #expect(abs(end.x - layout.ptoCenterX) < 0.5)
                #expect(abs(end.y - (HistoryTopProcessPlate.dockTop - 1.5)) < 0.5)
            }
        }
    }

    @Test func adr0017Phase2BayKinematicsAndGlides() async throws {
        let full = try PanelFixtures.processScreen()

        // 1. AGENT: per-agent client wheel speed differentiates disconnected (0), idle connected (0.15), and busy (> 0.5),
        //    and live AGENT bay animates both header crown bevel gear & vertical worm shaft (0 layout).
        #expect(HistoryClutchView.clientWheelRate(turns: false, sessions: 3, cpuPercent: 50, still: false) == 0)
        #expect(HistoryClutchView.clientWheelRate(turns: true, sessions: 3, cpuPercent: 50, still: true) == 0)
        let idleRate = HistoryClutchView.clientWheelRate(turns: true, sessions: 0, cpuPercent: 0, still: false)
        let busyRate = HistoryClutchView.clientWheelRate(turns: true, sessions: 3, cpuPercent: 45, still: false)
        #expect(abs(idleRate - 0.15) < 0.01 && busyRate > 0.5 && busyRate > idleRate * 3)
        let agentScene = await Self.scene(try Self.state(.agents, snapshot: full))
        let agentWormFlows = agentScene.primitives.filter { $0.isFlowPoint && $0.frame.y >= HistoryPlinth.top }
        #expect(agentWormFlows.count >= 4, "AGENT vertical worm shaft must animate helical progression on GPU")

        // 2. ALERT: unarmed (O) safety clamp stays strictly above firstStrikerY (never floating in Row 2 trough),
        //    and live ALERT bay exposes GPU-gliding striker hammer layers (`history.glide.stopbar.rod.*`).
        var unarmed = Self.heaviest(full.tree)
        unarmed.alerts = false
        let alertScene = await Self.scene(try Self.state(.alerts, snapshot: full, process: unarmed), unarmed)
        let rodLayers = alertScene.spatialLayers.filter { $0.id.hasPrefix(HistoryGlideDrive.prefix + "stopbar.rod.") }
        #expect(!rodLayers.isEmpty, "ALERT striker plungers must glide via HistoryGlideDrive")
        let bodyLayer = try #require(alertScene.spatialLayers.first { $0.id == HistoryPlinthLayer.body.id })
        #expect(rodLayers.allSatisfy { $0.parentGroup == bodyLayer.groupId })
        // Check static unarmed threshold assembly places safety clamp above firstStrikerY (never at Row 2 trough).
        let stillUnarmed = await Self.scene(try Self.state(.alerts, snapshot: full, process: unarmed, options: .init(reduceMotion: true)), unarmed)
        let row2ClampY = HistoryPlinth.top + (HistoryPlinth.firstRowY + HistoryPlinth.rowPitch) + 1.5 * HistoryPlinth.rowPitch
        let strayRow2Clamp = stillUnarmed.primitives.filter {
            $0.kind == .chamferRect && abs($0.frame.width - 8.0) < 0.2 && abs($0.frame.height - 4.8) < 0.2
                && abs($0.frame.midY - row2ClampY) < 4.0
        }
        #expect(strayRow2Clamp.isEmpty, "unarmed (O) safety clamp must not float inside Row 2 striker trough")

        // 3. PROC: nonlinear sqrt poise separates 1.4 % vs 13.4 % by >= 6 pt, tilts across >= 9 pt full arc,
        //    and live PROC bay exposes GPU-gliding poise layers (`history.glide.scale.*`).
        let chamber = Rect2D(x: 91.5, y: 37.0, width: 93.0, height: 25.0)
        let lowPoise = HistoryScalesView.poiseGeometry(in: chamber, share: 0.014)
        let midPoise = HistoryScalesView.poiseGeometry(in: chamber, share: 0.134)
        let fullPoise = HistoryScalesView.poiseGeometry(in: chamber, share: 1.0)
        #expect(midPoise.wx - lowPoise.wx >= 6.0, "1.4 % vs 13.4 % poise separation must be >= 6 pt, got \(midPoise.wx - lowPoise.wx)")
        #expect(fullPoise.tilt - HistoryScalesView.poiseGeometry(in: chamber, share: 0).tilt >= 9.0)
        let procScene = await Self.scene(try Self.state(.trace, snapshot: full))
        let scaleLayers = procScene.spatialLayers.filter { $0.id.hasPrefix(HistoryGlideDrive.prefix + "scale.") }
        #expect(!scaleLayers.isEmpty, "PROC steelyard poises must glide via HistoryGlideDrive")
    }

    @Test(arguments: [L10n.Language.en, .ko, .de, .fr, .ptBR, .it])
    func m6InternationalLeversStowLatchAndConflictLabelsFitWithoutRivetCollision(_ language: L10n.Language) throws {
        try L10n.withLocale(language.rawValue) {
            // 1) Stow latch fits without ellipsis across all locales (including pt-BR RECOLHER & it RIPIEGA).
            var stowOut = PrimitiveEmitter(bounds: Rect2D(width: 60, height: 32))
            HistoryFoundry.bayStowLatch(&stowOut, rect: Rect2D(x: 0, y: 0, width: 52, height: 30), focused: false, contrast: false)
            let stowRun = try #require(stowOut.textRuns.first)
            #expect(stowRun.text == L10n.text("bay.stow"), "M6: stow latch truncated in \(language): \(stowRun.text)")
            let stowW = CoreTextMeasurer.shared.measure(stowRun.text, font: stowRun.font).width
            #expect(stowW <= stowRun.frame.width + 0.6)

            // 2) Machined lever renders exact localized title and omits rivets whenever clearance would drop below 2.5 pt.
            let leverRect = Rect2D(x: 0, y: 0, width: 44, height: 23)
            for key in ["agent.connect", "agent.reconnectShort", "agent.replace", "agent.retryShort"] {
                let expectedTitle = L10n.text(key)
                var out = PrimitiveEmitter(bounds: Rect2D(width: 50, height: 30))
                HistoryFoundry.bayMachinedLever(&out, title: expectedTitle, rect: leverRect, metal: HistoryFoundry.verdigrisBright, contrast: false, fontSize: 6.2)
                let run = try #require(out.textRuns.first)
                #expect(run.text == expectedTitle, "M6: lever truncated in \(language) \(key): '\(run.text)' != '\(expectedTitle)'")
                let textW = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                let rivets = out.primitives.filter { $0.kind == .circle }
                if !rivets.isEmpty {
                    let leftClear = (leverRect.midX - textW / 2) - (leverRect.x + 3.55)
                    #expect(leftClear >= 2.45, "M6: rivet collision in \(language) \(key) ('\(run.text)'): clearance \(leftClear)")
                }
                // Explicit known pinned (Retry) and unpinned (Reconnect) cases in English.
                if language == .en && key == "agent.retryShort" {
                    #expect(!rivets.isEmpty, "M8: EN Retry must keep decorative rivets")
                }
                if language == .en && key == "agent.reconnectShort" {
                    #expect(rivets.isEmpty, "M8: EN Reconnect must omit rivets for text clearance")
                }
            }

            // 3) Compact conflict label is explicit (never generic "Warn").
            let conflictShort = L10n.text("agent.conflictShort")
            #expect(!conflictShort.isEmpty && conflictShort != L10n.text("fault.warn"))
        }
    }

    @Test func m7ClosedAlertPodHasFourNonColorStatesInIncreaseContrastAndAllPodsExposeLocalizedAXValue() async throws {
        let full = try PanelFixtures.processScreen()
        func alertPodPrims(alerts: Bool, threshold: Double, alertMessage: String? = nil) async throws -> [RenderPrimitive] {
            var p = SwiftalProcessPanelState()
            p.metric = .cpu
            p.alerts = alerts
            p.thresholds[.cpu] = threshold
            p.alertMessage = alertMessage
            let scene = await Self.scene(try Self.state(nil, snapshot: full, process: p, options: .init(reduceMotion: true, increaseContrast: true), language: .ko, width: 380), p)
            let box = HistoryCasePodsLayout(panelWidth: 380, boardTop: HistoryPlinth.boardTop).alertPod
            return scene.primitives.filter { $0.frame.midX >= box.x && $0.frame.midX <= box.maxX && $0.frame.midY >= box.y && $0.frame.midY <= box.maxY }
        }

        let off = try await alertPodPrims(alerts: false, threshold: 85)
        let armedQuiet = try await alertPodPrims(alerts: true, threshold: 1600)
        let warning = try await alertPodPrims(alerts: false, threshold: 85, alertMessage: "alerts.allow")
        let ringing = try await alertPodPrims(alerts: true, threshold: 85)

        #expect(!off.isEmpty && !armedQuiet.isEmpty && !warning.isEmpty && !ringing.isEmpty)
        #expect(off != armedQuiet, "M7: off vs armed-quiet ALERT pod must differ geometrically in Increase Contrast")
        #expect(off != warning && armedQuiet != warning && ringing != armedQuiet && ringing != warning && ringing != off)

        // M7: All 3 closed pods expose non-nil localized AX `.value` across active, idle (0 peers, complete scan), AND incomplete scan!
        var armed = SwiftalProcessPanelState()
        armed.alerts = true
        let activeScene = await Self.scene(try Self.state(nil, snapshot: full, process: armed, language: .ko, width: 380), armed)
        for screen in HistoryPlinthScreen.allCases {
            let pod = try Self.node("history.key." + screen.rawValue, activeScene)
            #expect(pod.value?.isEmpty == false, "M7: active closed \(screen) pod must expose localized AX value")
        }

        var idleSnap = try PanelFixtures.screen()
        idleSnap.agents = []
        idleSnap.collaboration = CollaborationSnapshot(bootID: "idle-m7", peers: [], activePeerCount: 0, omittedPeers: 0,
                                                       impulses: [], omittedImpulses: 0, targets: [], registryAvailable: true, scanComplete: true)
        let idleScene = await Self.scene(try Self.state(nil, snapshot: idleSnap, process: .init(), language: .ko, width: 380), .init())
        let idleAgentPod = try Self.node("history.key.agents", idleScene)
        #expect(idleAgentPod.value == L10n.withLocale("ko") { L10n.text("agent.idle") },
                "M7: idle closed AGENT pod must expose localized agent.idle fallback, got \(idleAgentPod.value ?? "nil")")

        var incompleteSnap = idleSnap
        incompleteSnap.collaboration = CollaborationSnapshot(bootID: "inc-m7", peers: [], activePeerCount: 0, omittedPeers: 0,
                                                             impulses: [], omittedImpulses: 0, targets: [], registryAvailable: true, scanComplete: false)
        let incScene = await Self.scene(try Self.state(nil, snapshot: incompleteSnap, process: .init(), language: .ko, width: 380), .init())
        let incAgentPod = try Self.node("history.key.agents", incScene)
        #expect(incAgentPod.value?.isEmpty == false, "M7: incomplete-scan closed AGENT pod must expose non-empty localized AX value")
    }

    @Test func aScanThatEndsAfterTheScreenLeavesNoList() async throws {
        let live = try await Live()
        defer { live.close() }
        await live.scans.hold(true)
        live.panel.togglePlinth(.trace)
        try await waitUntil { await live.scans.count == 1 }
        live.panel.togglePlinth(.trace)
        await live.scans.hold(false)
        try await Task.sleep(for: .milliseconds(120))
        #expect(live.model.screen.tree == nil && live.model.screen.orphans == nil)
        live.panel.togglePlinth(.trace)
        try await waitUntil { live.model.screen.tree != nil }
        #expect(await live.scans.count == 2, "the screen starts with a reading of its own")
    }

    /// An alert rule kept the list alive while the screen was closed, and then the rule went off.
    @Test func aScreenDoesNotStartWithAnOldList() async throws {
        let live = try await Live()
        defer { live.close() }
        live.panel.togglePlinth(.trace)
        try await waitUntil { live.panel.appliedData?.screen.tree != nil }
        live.defaults.set(true, forKey: "originAlerts")
        try #require(OriginAlertRule.current(live.defaults) != nil)
        live.panel.togglePlinth(.trace)
        #expect(live.model.screen.tree != nil)
        live.defaults.set(false, forKey: "originAlerts")
        await live.scans.hold(true)
        live.panel.processController.update { $0.selected = nil }
        live.panel.togglePlinth(.trace)
        #expect(live.model.screen.tree == nil && live.panel.appliedData?.screen.tree == nil && live.panel.processController.state.peek().selected == nil)
        await live.scans.hold(false)
        try await waitUntil { live.panel.appliedData?.screen.tree != nil }
    }

    @Test func aSectionGoesToTheChosenThemeDuringAChange() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        live.panel.chooseAppearance(.cydeck)
        try #require(live.panel.shift != nil)
        live.panel.selectStratum(.agents)
        #expect(live.panel.appearance == .cydeck && live.panel.stratum == .agents && live.panel.activeHistoryPlinth == nil)
        live.panel.chooseAppearance(.dem)
        try #require(live.panel.shift != nil)
        live.panel.selectStratum(.agents)
        #expect(live.panel.appearance == .dem && live.panel.activeHistoryPlinth?.screen == .agents)
    }

    /// Another window covers the panel in the middle of a fold. The panel stands still in its last state when it comes back.
    @Test(arguments: [HistoryPlinthScreen.agents, nil])
    func aCoveredPanelComesBackWithTheNextScreen(_ next: HistoryPlinthScreen?) async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        try await live.stand(.trace)
        if let next { live.panel.togglePlinth(next) } else { live.panel.closePlinth() }
        try #require(live.panel.activeHistoryPlinth?.phase == (next == nil ? .closing : .swapping))
        live.window.covered = true
        live.panel.reconcile()
        try #require(!live.panel.isExposed)
        #expect(live.panel.activeHistoryPlinth == next.map { HistoryPlinthState(screen: $0) })
        live.window.covered = false
        live.panel.reconcile()
        try await waitUntil { live.panel.isExposed }
        #expect(live.panel.activeHistoryPlinth == next.map { HistoryPlinthState(screen: $0) })
        try await waitUntil { live.window.frame.height == (next.map { live.openHeight(for: $0) } ?? HistoryBoard.panelHeight) }
    }

    /// An open screen does not come out a second time, and the index plate does not show up behind it.
    @Test func aScreenThatWasCoveredStandsAtOnce() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        try await live.stand(.agents)
        live.window.covered = true
        live.panel.reconcile()
        try #require(!live.panel.isExposed)
        live.window.covered = false
        live.panel.reconcile()
        func isBack() -> Bool { live.panel.swiftalHostView?.engine.latestScene.flatMap(HistoryPlinth.state(in:)) == HistoryPlinthState(screen: .agents) }
        try await waitUntil { isBack() }
        let host = try #require(live.panel.swiftalHostView)
        #expect(HistoryPlinth.stands(host.spatialTransform(forLayer: HistoryPlinth.body)))
        #expect(host.spatialTransform(forLayer: HistoryPlateDrive.plate) == HistoryAssembly.platePose(stands: false))
        // Closed and opened again, it comes out as always.
        live.panel.closePlinth()
        try await waitUntil { live.panel.activeHistoryPlinth == nil }
        await host.engine.waitUntilIdle()
        live.panel.togglePlinth(.agents)
        try await waitUntil { isBack() }
        #expect(live.panel.swiftalHostView?.engine.latestScene.map(HistoryPlinth.stoodBefore(in:)) == false)
    }

    @Test func reduceMotionEndsAFoldAtOnce() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        try await live.stand(.trace)
        live.panel.togglePlinth(.agents)
        try #require(live.panel.activeHistoryPlinth?.phase == .swapping)
        live.panel.settings(Theme(options: .init(reduceMotion: true)))
        #expect(live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .agents))
        live.panel.settings(Theme(options: .init(reduceMotion: false)))
        live.panel.closePlinth()
        try #require(live.panel.activeHistoryPlinth?.phase == .closing)
        live.panel.lowPower = true
        #expect(live.panel.activeHistoryPlinth == nil && live.window.frame.height == HistoryBoard.panelHeight)
    }

    /// The leaves move on the GPU. The scene is laid out when the state changes and never for a picture of the motion.
    @Test func theSwingCostsNoLayout() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        let engine = try #require(live.panel.swiftalHostView?.engine)
        live.panel.togglePlinth(.agents)
        try await waitUntil { live.window.frame.height == live.openHeight }
        #expect(live.window.frame.height == live.openHeight, "the window has its full height before the leaves come down")
        try await waitUntil { engine.latestScene.map { HistoryPlinth.state(in: $0) != nil } ?? false }
        try await waitUntil { live.model.screen.tree != nil }
        await engine.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(700))
        await engine.waitUntilIdle()
        live.panel.togglePlinth(.agents)
        await engine.waitUntilIdle()
        let passes = engine.layoutPassCount
        #expect(live.panel.activeHistoryPlinth?.phase == .closing && live.window.frame.height == live.openHeight)
        try await Task.sleep(for: .milliseconds(150))
        #expect(engine.layoutPassCount == passes, "nothing is laid out while the leaves fold")
        try await waitUntil { live.panel.activeHistoryPlinth == nil && live.window.frame.height == HistoryBoard.panelHeight }
        #expect(live.window.frame.height == HistoryBoard.panelHeight)
    }

    @Test func aScreenFoldsAwayBeforeTheNextOneComesDown() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        live.panel.togglePlinth(.agents)
        live.panel.togglePlinth(.trace)
        #expect(live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .trace), "a screen that does not stand yet has nothing to fold")
        try await live.stand(nil)
        live.panel.togglePlinth(.agents)
        #expect(live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .trace, phase: .swapping))
        // The last key counts.
        live.panel.togglePlinth(.alerts)
        try await waitUntil { live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .alerts) }
        live.panel.togglePlinth(.alerts)
        live.panel.togglePlinth(.alerts)
        #expect(live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .alerts), "a key that is touched again brings the screen back")
        try await Task.sleep(for: .milliseconds(400))
        #expect(live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .alerts) && live.window.frame.height == live.openHeight)
    }

    /// The last key does not start the fold again. Each try that the Mac delays takes longer, so the fastest one counts.
    @Test func anotherKeyDuringAFoldDoesNotHaveToWaitLonger() async throws {
        let live = try await Live(reduceMotion: false), clock = ContinuousClock()
        defer { live.close() }
        var fastest = Duration.seconds(9)
        for _ in 0..<4 {
            try await live.stand(.trace)
            let start = clock.now
            live.panel.togglePlinth(.agents)
            try await Task.sleep(for: .milliseconds(200))
            live.panel.togglePlinth(.alerts)
            try await waitUntil { live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .alerts) }
            fastest = min(fastest, clock.now - start)
            live.panel.closePlinth()
            try await waitUntil { live.panel.activeHistoryPlinth == nil }
        }
        #expect(fastest < .milliseconds(200) + .seconds(Double(HistoryPlinth.swapDuration)), "\(fastest)")
    }

    /// A zone and the same screen again, before the scene of the zone is there. The screen stands, and the plate stays folded.
    @Test(arguments: [0, 1, 2, 4, 8, 16]) func aScreenThatComesBackAtOnceStands(_ yields: Int) async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        let host = try #require(live.panel.swiftalHostView)
        try await live.stand(.trace)
        live.panel.toggleHistoryZone(.cpu)
        for _ in 0..<yields { await Task.yield() }
        live.panel.togglePlinth(.trace)
        await host.engine.waitUntilIdle()
        try await Task.sleep(for: .seconds(Double(HistoryPlinth.openDuration)))
        #expect(live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .trace) && live.window.frame.height == live.openHeight)
        #expect(HistoryPlinth.stands(host.spatialTransform(forLayer: HistoryPlinth.body)))
        #expect(host.spatialTransform(forLayer: HistoryPlateDrive.plate) == HistoryAssembly.platePose(stands: false))
    }

    /// Until a screen stands, it has nothing to fold. The next one takes its leaves over at once.
    @Test func aScreenThatStillSwingsDownIsNotFolded() async throws {
        // The body needs 0.32 s. A busy Mac can use up that time, so there are five tries.
        var opened = false
        for _ in 0..<5 where !opened {
            let live = try await Live(reduceMotion: false)
            defer { live.close() }
            let host = try #require(live.panel.swiftalHostView)
            live.panel.togglePlinth(.trace)
            await host.engine.waitUntilIdle()
            live.panel.togglePlinth(.agents)
            opened = live.panel.activeHistoryPlinth == HistoryPlinthState(screen: .agents)
        }
        #expect(opened)
    }

    /// The keys of a screen lie where they belong from its first scene on, but a person sees them only when their leaf has come.
    @Test func aClickWaitsUntilItsLeafStands() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        let host = try #require(live.panel.swiftalHostView), controller = live.panel.processController
        func angle(_ layer: HistoryPlinthLayer) -> SIMD3<Float> { host.spatialTransform(forLayer: layer.id)?.rotationEuler ?? .zero }
        func click() throws {
            let key = try Self.node("process.sort.memory", try #require(host.engine.latestScene)).frame
            let place = host.convert(CGPoint(x: CGFloat(key.midX), y: host.isFlipped ? CGFloat(key.midY) : host.bounds.height - CGFloat(key.midY)), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                live.window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: 0, windowNumber: live.window.windowNumber,
                                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
        }
        // PROC swings down after the index plate, and AGENT and back takes the leaves over in the middle of the way.
        for keys in [[HistoryPlinthScreen.trace], [.agents, .trace]] {
            for key in keys {
                live.panel.togglePlinth(key)
                await host.engine.waitUntilIdle()
            }
            var folded = 0
            while abs(angle(.body).x) > 0.01 || abs(angle(.headLeft).y) > 0.1 {
                try click()
                folded += 1
                try await Task.sleep(for: .milliseconds(10))
                #expect(controller.state.peek().metric == .cpu, "click \(folded)")
            }
            #expect(folded > 0)
            try await Task.sleep(for: .milliseconds(50))
            try click()
            try await waitUntil { controller.state.peek().metric == .memory }
            controller.update { $0.metric = .cpu }
            live.panel.closePlinth()
            try await waitUntil { live.panel.activeHistoryPlinth == nil }
            await host.engine.waitUntilIdle()
        }
    }

    @Test func everyPointOfTheBayBelongsToALeafThatIsThere() {
        let all = Set(HistoryPlinthLayer.allCases.map(\.id)), few = all.subtracting([HistoryPlinthLayer.rowLeft(5).id, HistoryPlinthLayer.rowRight(5).id])
        func leaf(_ x: Float, _ y: Float, _ layers: Set<String>) -> HistoryPlinthLayer { HistoryPlinth.leaf(at: Point2D(x: x, y: y), in: layers) }
        #expect(leaf(20, 10, all) == .headLeft && leaf(120, 10, all) == .body && leaf(200, 10, all) == .headRight)
        for row in 0..<6 {
            let y = HistoryPlinth.firstRowY + Float(row) * HistoryPlinth.rowPitch + 10
            #expect(leaf(20, y, all) == .rowLeft(row) && leaf(120, y, all) == .body && leaf(215, y, all) == .rowRight(row))
            #expect(leaf(215, y, few) == .rowRight(min(row, 4)))
        }
        #expect(leaf(20, 900, all) == .rowLeft(5) && leaf(20, 100, []) == .body)
        for x in [Float(20), 120, 215] {
            #expect(HistoryPlinth.leaf(at: Point2D(x: x, y: 245), in: all, footerTop: 245) == .footer)
            #expect(HistoryPlinth.leaf(at: Point2D(x: x, y: 244), in: all, footerTop: 245) != .footer)
        }
    }

    /// The footer swings out after the body. The button for the system settings lies on it, and half of it under the centre.
    @Test func aButtonOfTheFooterWaitsForTheFooter() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        let host = try #require(live.panel.swiftalHostView)
        live.panel.processController.update { $0.offerSettings = true }
        live.panel.togglePlinth(.alerts)
        await host.engine.waitUntilIdle()
        try await waitUntil { host.engine.latestScene?.spatialLayers.contains { $0.id == HistoryPlinthLayer.footer.id } == true }
        func down(y: Float) throws -> NSEvent {
            let y = HistoryPlinth.top + y, x = host.bounds.midX
            let place = host.convert(CGPoint(x: x, y: host.isFlipped ? CGFloat(y) : host.bounds.height - CGFloat(y)), to: nil)
            return try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: place, modifierFlags: [], timestamp: 0, windowNumber: live.window.windowNumber,
                                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        func pose(_ id: String) -> Float { host.spatialTransform(forLayer: id)?.rotationEuler.x ?? 0 }
        var early = 0
        while abs(pose(HistoryPlinthLayer.footer.id)) > 0.1 {
            if abs(pose(HistoryPlinth.body)) < 0.01 {
                early += 1
                let footer = live.panel.swallows(try down(y: 250)), isStillFolded = abs(pose(HistoryPlinthLayer.footer.id)) > 0.1
                #expect(footer || !isStillFolded)
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(early > 0)
        for y in [Float(100), 250] { #expect(!live.panel.swallows(try down(y: y)), "\(y)") }
    }

    /// The latch of a zone lies on the row of the CPU. Two quick clicks on it close the detail and open nothing.
    @Test(arguments: [false, true]) func twoClicksOnTheLatchCloseTheZone(_ reduceMotion: Bool) async throws {
        let live = try await Live(reduceMotion: reduceMotion)
        defer { live.close() }
        let host = try #require(live.panel.swiftalHostView), latch = HistoryPlateCover.latchFrame
        func click(_ count: Int, at point: Point2D) throws {
            let y = HistoryPlinth.top + point.y, x = host.bounds.midX + CGFloat(point.x - HistoryPlinth.bayWidth / 2)
            let place = host.convert(CGPoint(x: x, y: host.isFlipped ? CGFloat(y) : host.bounds.height - CGFloat(y)), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                live.window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: 0, windowNumber: live.window.windowNumber,
                                                                     context: nil, eventNumber: 0, clickCount: count, pressure: 1)))
            }
        }
        let place = Point2D(x: latch.midX, y: latch.midY)
        // `1` is a second click that came too late for a double click while the cover still rises.
        for second in reduceMotion ? [2] : [2, 1] {
            live.panel.toggleHistoryZone(.memory)
            await host.engine.waitUntilIdle()
            try await Task.sleep(for: .milliseconds(400))
            try click(1, at: place)
            try await waitUntil { live.panel.activeHistoryBay == nil }
            await host.engine.waitUntilIdle()
            try await Task.sleep(for: .milliseconds(50))
            try click(second, at: place)
            try await Task.sleep(for: .milliseconds(400))
            #expect(live.panel.activeHistoryBay == nil, "click \(second)")
        }
        // The row answers again as soon as the cover is up, and the other rows never wait.
        try click(1, at: place)
        try await waitUntil { live.panel.activeHistoryBay?.zone == .cpu }
        try click(1, at: Point2D(x: place.x, y: HistoryTopProcessPlate.rowRect(3).midY))
        try await waitUntil { live.panel.activeHistoryBay?.zone != .cpu }
        // In low power mode the cover is no part any more. Its last place must not hold the row back.
        await host.engine.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(400))
        live.panel.lowPower = true
        await host.engine.waitUntilIdle()
        live.panel.closeHistoryBay()
        await host.engine.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(100))
        try click(1, at: place)
        try await waitUntil { live.panel.activeHistoryBay?.zone == .cpu }
    }

    /// The number windows of PROC, AGENT and ALERT follow the same rule as the wheels of the board.
    /// The engraved scales of the chosen process in PROC are no windows: they show `own/total` as text and keep the point.
    @Test func noNumberOfAScreenHasAPoint() async throws {
        #expect(HistoryFoundry.wheels("6.4%") == ("64%", 1) && HistoryFoundry.wheels("≥12.4 MB/s") == ("≥124 MB/s", 3))
        for whole in ["148%", "—", "PID 812", "v1.27.0", "1.27", "…"] { #expect(HistoryFoundry.wheels(whole) == (whole, nil)) }
        // Prefix, tenths digit, and unit emit as separate non-overlapping runs around the ivory tenths wheel.
        for (text, letters) in [("6.4%", ["6", "4", "%"]), ("148%", ["148%"])] {
            var out = PrimitiveEmitter(bounds: Rect2D(width: 60, height: 30))
            HistoryFoundry.bayOdometerWindow(&out, rect: Rect2D(width: 60, height: 30), text: text, contrast: false)
            #expect(out.textRuns.map(\.text) == letters)
            if letters.count == 3 {
                #expect(out.textRuns[0].frame.maxX <= out.textRuns[1].frame.x + 0.7)
                #expect(out.textRuns[1].frame.maxX <= out.textRuns[2].frame.x + 0.1)
            }
        }
        for view in try Self.views(.en) {
            let runs = await Self.scene(try Self.state(view.screen, snapshot: view.snapshot, process: view.process), view.process).textRuns
            let numbers = runs.map(\.text).filter { $0.wholeMatch(of: /[≥↓↑]?\s*\d+\.\d ?[%A-Za-z\/]*/) != nil }
            let scales = ["138.7%", "≥2.3 MB/s"]
            #expect(numbers.allSatisfy { view.name.hasPrefix("trace") && scales.contains($0) }, "\(view.name): \(numbers)")
        }
    }

    /// The rails of the rack stand behind the strip of the chosen process. In front of it they cut its route and its scales.
    @Test func noRailCrossesTheTextOfTheChosenProcess() async throws {
        let view = try #require(try Self.views(.en).first { $0.name == "trace" })
        let scene = await Self.scene(try Self.state(view.screen, snapshot: view.snapshot, process: view.process), view.process)
        let value = try #require(scene.textRuns.first { $0.text == "138.7%" }).frame
        let frames = scene.primitives.map(\.frame)
        let strip = try #require(frames.lastIndex { $0.y <= value.y && $0.maxY >= value.maxY && $0.width > 120 && $0.height < 40 })
        let rails = frames.indices.filter { frames[$0].width < 8 && frames[$0].height > 60 && frames[$0].y < value.y && frames[$0].maxY > value.maxY }
        #expect(rails.count >= 6 && rails.allSatisfy { $0 < strip }, "\(rails) \(strip)")
    }

    /// The body of a swap folds until the scene of the next screen is there. Nothing pushes it to its edge before that.
    @Test func theOldBodyFoldsUntilTheNextSceneIsThere() async throws {
        // The scene needs about one frame. A busy Mac can use up that time, so there are five tries.
        var angles: [Float] = []
        for _ in 0..<5 where !angles.contains(where: { $0 < 89 }) {
            let live = try await Live(reduceMotion: false)
            defer { live.close() }
            let host = try #require(live.panel.swiftalHostView)
            try await live.stand(.trace)
            live.panel.togglePlinth(.alerts)
            while live.panel.activeHistoryPlinth?.screen == .trace { try await Task.sleep(for: .milliseconds(1)) }
            guard host.engine.latestScene.flatMap(HistoryPlinth.state(in:))?.screen == .trace else { continue }
            angles.append(abs(try #require(host.spatialTransform(forLayer: HistoryPlinth.body)).rotationEuler.x) * 180 / .pi)
        }
        #expect(angles.contains { $0 < 89 }, "\(angles)")
    }

    /// The controls of a screen do not fold with it. The index plate comes back where they are, so a click on a figure there
    /// must not connect an agent or turn the alerts off.
    @Test(arguments: HistoryPlinthScreen.allCases) func aScreenThatFoldsTakesNoClick(_ screen: HistoryPlinthScreen) async throws {
        let view = try #require(try Self.views(.en).first { $0.screen == screen })
        for phase in [HistoryPlinthState.Phase.open, .swapping, .closing] {
            var state = try Self.state(screen, snapshot: view.snapshot, process: view.process)
            state.historyPlinth = HistoryPlinthState(screen: screen, phase: phase)
            let done = Signal<Int>(0), count: @Sendable () -> Void = { MainActor.assumeIsolated { done.update { $0 += 1 } } }
            let actions = SwiftalPanelActions(perform: { _, _ in count() }, confirm: { _ in count() }, onTraceProcess: { _, _, _ in count() }, onJumpToAgent: { _ in count() },
                                              onTraceAgent: { _ in count() }, onClosePlinth: count, onShowAgentContextMenu: { _, _ in count() })
            let controller = SwiftalProcessController(view.process)
            let host = try SwiftalMainPanelView(state: state, actions: actions, streams: .init(view.snapshot), processes: controller).makeHost(context: SwiftalMetalContext.shared())
            await host.engine.waitUntilIdle()
            var reached = false
            for y in stride(from: HistoryTopProcessPlate.dockTop + 2, to: Float(state.size.height), by: 7) where !reached {
                for x in stride(from: Float(62), to: 298, by: 9) where !reached {
                    _ = host.metalView.onPointerTap?(Point2D(x: x, y: y))
                    reached = done.value > 0 || controller.state.peek() != view.process
                }
            }
            #expect(reached == (phase == .open), "\(screen) \(phase)")
        }
    }

    /// The footer is no part of the body. Folded, it must be as invisible as the body, or its strip hangs there alone.
    @Test(arguments: HistoryPlinthScreen.allCases) func theFooterIsGoneWhenTheBodyIs(_ screen: HistoryPlinthScreen) {
        for part in [HistoryPlinthLayer.body, .footer] {
            #expect(cos(part.transform(screen: screen, open: false).rotationEuler.x) < 0.02 && part.transform(screen: screen, open: true).rotationEuler.x == 0)
        }
        let body = HistoryPlinth.unfoldWindow(for: .body), footer = HistoryPlinth.unfoldWindow(for: .footer)
        #expect(footer.start >= body.start + body.duration)
        #expect(HistoryPlinth.foldWindow(for: .footer).start + HistoryPlinth.foldWindow(for: .footer).duration <= HistoryPlinth.foldWindow(for: .body).start)
    }

    /// The small port beside the clutch has no point, so the spoken row says the whole load.
    @Test func thePortOfAnAgentThatIsNotCoupledIsSpoken() async throws {
        let view = try #require(try Self.views(.en).first { $0.name == "agents" })
        let scene = await Self.scene(try Self.state(view.screen, snapshot: view.snapshot, process: view.process), view.process)
        #expect(scene.textRuns.contains { $0.text == "136%" })
        #expect(try Self.node(PanelFocus.row(.codex).id, scene).value?.contains("CPU 136%") == true)
    }

    @Test func aChangeOfThemeTakesTheScreenAlong() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        live.panel.togglePlinth(.trace)
        live.panel.chooseAppearance(.cydeck)
        try await waitUntil { live.panel.shift == nil && live.panel.appearance == .cydeck }
        #expect(live.panel.activeHistoryPlinth == nil && live.window.frame.size == live.panel.size)
        live.panel.chooseAppearance(.dem)
        try await waitUntil { live.panel.shift == nil && live.panel.appearance == .dem }
        #expect(live.panel.activeHistoryPlinth == nil && live.window.frame.height == HistoryBoard.panelHeight)
    }

    // MARK: - Pictures (only with CYDECK_PLINTH_SNAPSHOTS)

    @Test func renderPlinthSnapshots() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_PLINTH_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func render(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState, to name: String) async throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try await SwiftalSnapshot.render(root: SwiftalMainPanelView(state: state, streams: streams, processes: SwiftalProcessController(process)),
                                                   viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)), scale: 3,
                                                   clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4).image
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        for language in [L10n.Language.ko, .en] {
            for view in try Self.views(language) {
                try await render(try Self.state(view.screen, snapshot: view.snapshot, language: language), view.process, to: "\(language.rawValue)-\(view.name)")
            }
        }
        for view in try Self.views(.en) where ["trace", "left", "agents", "alerts-ring"].contains(view.name) {
            try await render(try Self.state(view.screen, snapshot: view.snapshot, options: .init(reduceMotion: true, increaseContrast: true)), view.process, to: "contrast-\(view.name)")
            try await render(try Self.state(view.screen, snapshot: view.snapshot, language: .de, width: 320), view.process, to: "de320-\(view.name)")
        }
        try await render(try Self.state(nil, language: .ko), .init(), to: "closed")
    }

    @Test func renderPlinthPreviewSnapshots() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_PLINTH_PREVIEW"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func render(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState, to name: String) async throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try await SwiftalSnapshot.render(root: SwiftalMainPanelView(state: state, streams: streams, processes: SwiftalProcessController(process)),
                                                   viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)), scale: 2,
                                                   clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4).image
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        // 1. Resting, Korean locale (calm board, no alerts/faults -> clean unlit resting keys).
        var calm = try PanelFixtures.screen()
        calm.agents = []
        calm.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        try await render(try Self.state(nil, snapshot: calm, language: .ko), .init(), to: "dem_plinth_after_rest_ko")

        // 2. PROC key depressed / unfolded screen open, Korean locale.
        let full = try PanelFixtures.processScreen()
        try await render(try Self.state(.trace, snapshot: full, language: .ko), Self.heaviest(full.tree), to: "dem_plinth_after_open_proc_ko")

        // 3. Active agent (emerald) + ringing alert (crimson) jewel indicators, Korean locale.
        var alerting = full
        alerting.orphans = OrphanReport(observedAt: Date(), coverageSince: nil, coverageGaps: 0, processes: [])
        alerting.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        var armed = Self.heaviest(alerting.tree)
        armed.alerts = true
        try await render(try Self.state(nil, snapshot: alerting, language: .ko), armed, to: "dem_plinth_after_alerts_ko")

        // 4. 320 pt narrow check, English locale.
        try await render(try Self.state(nil, snapshot: calm, language: .en, width: 320), .init(), to: "dem_plinth_after_320_en")

        // 5. Increase Contrast + keyboard focus check.
        var icState = try Self.state(nil, snapshot: alerting, options: .init(reduceMotion: true, increaseContrast: true), language: .ko)
        icState.focusedID = "history.key.agents"
        try await render(icState, armed, to: "dem_plinth_after_ic_focus_ko")

        // 6. M1 Repair Pass 1 visual proof: open AGENT with registration warning (no active agents) under Increase Contrast & standard.
        var agentWarn = full
        agentWarn.agents = []
        agentWarn.orphans = OrphanReport(observedAt: Date(), coverageSince: nil, coverageGaps: 0, processes: [])
        agentWarn.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        agentWarn.registrations[.codex] = .init(state: .pathUpdateNeeded(registered: "/old/cydeck"))
        try await render(try Self.state(.agents, snapshot: agentWarn, options: .init(reduceMotion: true, increaseContrast: true), language: .ko),
                   .init(), to: "dem_plinth_after_open_agent_warn_ic_ko")
        try await render(try Self.state(.agents, snapshot: agentWarn, language: .ko),
                   .init(), to: "dem_plinth_after_open_agent_warn_ko")
    }

    @Test func renderMechanicalPreviewSnapshots() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_DEM_MECH_PREVIEW"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func writePNG(_ image: CGImage, to name: String) throws {
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent(name + ".png"))
        }
        func render(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState, to name: String, cropYRange: ClosedRange<CGFloat>? = nil) async throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try await SwiftalSnapshot.render(root: SwiftalMainPanelView(state: state, streams: streams, processes: SwiftalProcessController(process)),
                                                   viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)), scale: 2,
                                                   clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4).image
            try writePNG(image, to: name)
            if let range = cropYRange {
                let y0 = max(0, min(CGFloat(image.height), range.lowerBound * 2))
                let y1 = max(y0 + 2, min(CGFloat(image.height), range.upperBound * 2))
                let rect = CGRect(x: 0, y: y0, width: CGFloat(image.width), height: y1 - y0)
                if let cropped = image.cropping(to: rect) {
                    try writePNG(cropped, to: name + "_crop")
                }
            }
        }

        let full = try PanelFixtures.processScreen()
        var calm = try PanelFixtures.screen()
        calm.agents = []
        calm.orphans = OrphanReport(observedAt: Date(), coverageSince: nil, coverageGaps: 0, processes: [])
        calm.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })

        // 1. Closed resting bar (PROC / AGENT / ALERT all idle, ko, 380pt)
        try await render(try Self.state(nil, snapshot: calm, language: .ko, width: 380), .init(),
                   to: "01_closed_rest_ko", cropYRange: 235...280)

        // 2. Closed active/warning bar (PROC orphan warning + AGENT active + ALERT ringing, ko, 380pt)
        var activeWarn = full
        activeWarn.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        var armed = Self.heaviest(activeWarn.tree)
        armed.alerts = true
        try await render(try Self.state(nil, snapshot: activeWarn, language: .ko, width: 380), armed,
                   to: "02_closed_active_warn_ko", cropYRange: 235...280)

        // 3. Open PROC (culprit + orphan badge + detail plate, ko, 380pt)
        let procState = Self.heaviest(full.tree)
        try await render(try Self.state(.trace, snapshot: full, language: .ko, width: 380), procState,
                   to: "03_open_proc_ko", cropYRange: 240...516)

        // 3b. Open PROC leftovers / orphan bay (ko, 380pt)
        var orphanState = procState
        orphanState.tab = .orphan
        try await render(try Self.state(.trace, snapshot: full, language: .ko, width: 380), orphanState,
                   to: "03b_open_proc_leftovers_ko", cropYRange: 240...516)

        // 3c. Open PROC leftovers with full-heat (h=1.0) weight + 2 unmatched error lines (H2 + M3 verification)
        if let report = full.orphans, let first = report.processes.first {
            var hotLeft = full
            hotLeft.orphans = OrphanReport(observedAt: report.observedAt, coverageSince: report.coverageSince, coverageGaps: 0, processes: [
                OrphanReport.Row(pid: 8101, startToken: first.startToken, name: "hotworker", memoryBytes: 4 << 30,
                                 cpuSeconds: 920, startedAt: first.startedAt, session: first.session,
                                 endedAt: first.endedAt, endedAfter: first.endedAfter, agent: first.agent),
                OrphanReport.Row(pid: 8102, startToken: first.startToken, name: "worker2", memoryBytes: first.memoryBytes,
                                 cpuSeconds: first.cpuSeconds, startedAt: first.startedAt, session: first.session,
                                 endedAt: first.endedAt, endedAfter: first.endedAfter, agent: first.agent),
                OrphanReport.Row(pid: 8103, startToken: first.startToken, name: "worker3", memoryBytes: first.memoryBytes,
                                 cpuSeconds: first.cpuSeconds, startedAt: first.startedAt, session: first.session,
                                 endedAt: first.endedAt, endedAfter: first.endedAfter, agent: first.agent)
            ])
            hotLeft.terminations = [
                AppModel.TerminationResult(pid: 9101, name: "oldjob",
                                           message: L10n.withLocale("ko") { L10n.text("termination.exited") }, isError: false),
                AppModel.TerminationResult(pid: 12345, name: "node",
                                           message: L10n.withLocale("ko") { L10n.text("termination.ancestor") }, isError: true)
            ]
            try await render(try Self.state(.trace, snapshot: hotLeft, language: .ko, width: 380), orphanState,
                       to: "03c_open_proc_leftovers_hot_err_ko", cropYRange: 240...516)
        }

        // 4. Open AGENT (running + path-changed warning + connected rows + ticker log, ko, 380pt)
        try await render(try Self.state(.agents, snapshot: full, language: .ko, width: 380), procState,
                   to: "04_open_agent_ko", cropYRange: 240...516)

        // 5. Open ALERT active/ringing (ko, 380pt)
        var ringing = Self.heaviest(full.tree)
        ringing.alerts = true
        try await render(try Self.state(.alerts, snapshot: full, language: .ko, width: 380), ringing,
                   to: "05_open_alert_ringing_ko", cropYRange: 240...516)

        // 6. Open ALERT quiet/empty armed (ko, 380pt)
        var quiet = Self.heaviest(full.tree)
        quiet.alerts = true
        quiet.thresholds = [.cpu: 1600]
        try await render(try Self.state(.alerts, snapshot: full, language: .ko, width: 380), quiet,
                   to: "06_open_alert_quiet_ko", cropYRange: 240...516)

        // 6b. Open ALERT unarmed/clamped safety lock-bar (ko, 380pt)
        var unarmed = Self.heaviest(full.tree)
        unarmed.alerts = false
        try await render(try Self.state(.alerts, snapshot: full, language: .ko, width: 380), unarmed,
                   to: "06b_open_alert_unarmed_ko", cropYRange: 240...516)

        // 6c. Open ALERT unarmed with 4 saturated disk rods (M1 + M2 verification)
        let now = Date(timeIntervalSince1970: 650_000_000)
        var satDisk = full
        satDisk.tree = ProcessTree(
            fixture: (0..<4).map { i in
                ProcessTree.FixtureProcess(pid: Int32(9500 + i), ppid: 1, name: "disk\(i)", started: now, cpuPercent: 10,
                                           memoryBytes: 64 << 20, diskBytesPerSecond: Double(1200 - i * 20) * 1_048_576)
            },
            sessions: [], at: now
        )
        var unarmedSat = SwiftalProcessPanelState()
        unarmedSat.metric = .disk
        unarmedSat.alerts = false
        unarmedSat.thresholds = [.disk: 1024]
        try await render(try Self.state(.alerts, snapshot: satDisk, language: .ko, width: 380), unarmedSat,
                   to: "06c_open_alert_unarmed_sat4_ko", cropYRange: 240...516)

        // 7-9. Narrow 320pt open PROC, AGENT, ALERT
        try await render(try Self.state(.trace, snapshot: full, language: .ko, width: 320), procState, to: "07_narrow_320_proc_ko")
        try await render(try Self.state(.agents, snapshot: full, language: .ko, width: 320), procState, to: "08_narrow_320_agent_ko")
        try await render(try Self.state(.alerts, snapshot: full, language: .en, width: 320), ringing, to: "09_narrow_320_alert_en")

        // 10. Increase Contrast + keyboard focus (open AGENT warning + key states)
        var icState = try Self.state(.agents, snapshot: full, options: .init(reduceMotion: true, increaseContrast: true), language: .ko, width: 380)
        icState.focusedID = "history.key.agents"
        try await render(icState, ringing, to: "10_ic_focus_agent_warn_ko", cropYRange: 240...516)
    }

    @Test func renderPlinthOpenSequenceSnapshots() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_PLINTH_MOTION_SHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let full = try PanelFixtures.processScreen()
        var ringing = SwiftalProcessPanelState()
        ringing.alerts = true
        ringing.thresholds[.cpu] = 85
        let screens: [(HistoryPlinthScreen, SwiftalProcessPanelState)] = [(.trace, .init()), (.agents, .init()), (.alerts, ringing)]
        let times = [0.00, 0.08, 0.14, 0.20, 0.28, 0.34, 0.42, 0.50, 0.56, 0.75]
        for (screen, process) in screens {
            let index = await Self.scene(try Self.state(nil, snapshot: full, process: process, language: .ko, width: 360), process)
            let plinth = HistoryPlinthDrive(), plate = HistoryPlateDrive()
            _ = plate.advance(index, at: -10)
            for (phase, start) in [(HistoryPlinthState.Phase.open, 0.0), (.closing, 5)] {
                var panelState = try Self.state(screen, snapshot: full, process: process, language: .ko, width: 360)
                panelState.historyPlinth = HistoryPlinthState(screen: screen, phase: phase)
                let vp = Size2D(width: Float(panelState.size.width), height: Float(panelState.size.height))
                let scene = await SwiftalEngine(root: Self.root(panelState, process), viewport: vp, scale: 2, clearColor: .clear).buildScene()
                let flights = plinth.advance(scene, at: start) + plate.advance(scene, at: start)
                let streams = SwiftalPanelChartStreams(panelState.data.screen)
                for t in times {
                    let image = try await SwiftalSnapshot.render(
                        root: SwiftalMainPanelView(state: panelState, streams: streams, processes: SwiftalProcessController(process)),
                        viewport: vp, scale: 2, clearColor: Ink.ground.rgba,
                        streams: [streams.cpu, streams.gpu], animationClock: t,
                        spatialTransforms: Dictionary(flights.map { ($0.id, $0.transform(at: start + t)) }) { $1 }
                    ).image
                    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try png.write(to: directory.appendingPathComponent("\(screen.rawValue)_\(phase.rawValue)_t\(Int(t * 100)).png"))
                }
            }
        }
    }
}
