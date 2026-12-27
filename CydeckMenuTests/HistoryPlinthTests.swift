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
                              options: DisplayOptions = .init(), language: L10n.Language = .en, width: CGFloat = 360) throws -> SwiftalPanelState {
        var data = try snapshot ?? PanelFixtures.processScreen()
        data.panelAppearance = .dem
        var state = SwiftalPanelState(data: PanelData(data), theme: Theme(options: options),
                                      size: CGSize(width: width, height: screen == nil ? HistoryBoard.panelHeight : HistoryPlinth.panelHeight),
                                      pinnedPhase: 0, language: language)
        state.historyPlinth = screen.map { HistoryPlinthState(screen: $0, phase: phase) }
        return state
    }

    /// The scales as they open: at the heaviest process.
    private static func heaviest(_ tree: ProcessTree?, metric: OriginMetric = .cpu) -> SwiftalProcessPanelState {
        var process = SwiftalProcessPanelState()
        process.metric = metric
        if let tree, let pid = ProcessTreeRows.leader(tree, metric: metric) { process.reveal(pid, token: tree.nodes[pid]?.startToken, in: tree) }
        return process
    }

    private static func root(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState) -> SwiftalMainPanelView {
        SwiftalMainPanelView(state: state, streams: .init(state.data.screen), processes: SwiftalProcessController(process))
    }

    private static func scene(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState = .init()) -> RenderScene {
        SwiftalEngine(root: root(state, process), viewport: .init(width: Float(state.size.width), height: Float(state.size.height)),
                      scale: 2, clearColor: .clear).buildSceneSync()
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
            var gone = trace
            gone.selected = "4000"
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

    // MARK: - The keys

    @Test(arguments: [320, 360, 380], [L10n.Language.ko, .en])
    func threeKeysHangUnderTheBoardOfTheClosedPanel(width: CGFloat, language: L10n.Language) throws {
        let scene = Self.scene(try Self.state(nil, language: language, width: width))
        let keys = try HistoryPlinthScreen.allCases.map { try Self.node("history.key." + $0.rawValue, scene) }
        #expect(keys.allSatisfy { $0.frame.maxY <= Float(HistoryBoard.panelHeight) && $0.frame.x >= 0 && $0.frame.maxX <= Float(width) })
        #expect(keys.allSatisfy { $0.frame.y >= HistoryPlinth.boardTop + HistoryPlinth.railTop }, "the board above keeps its place")
        #expect(HistoryPlinth.state(in: scene) == nil && !Self.identifiers(scene).contains("history.plinth.close"))
    }

    /// The board does not move when a screen opens under it.
    @Test(arguments: HistoryPlinthScreen.allCases)
    func theBoardStaysWhereItIs(_ screen: HistoryPlinthScreen) throws {
        let closed = Self.scene(try Self.state(nil)), open = Self.scene(try Self.state(screen))
        for id in ["history.b1"] + MetricID.allCases.map({ "history.b2." + $0.rawValue }) + HistoryPlinthScreen.allCases.map({ "history.key." + $0.rawValue }) {
            #expect(try Self.node(id, closed).frame == Self.node(id, open).frame, "\(id)")
        }
        #expect(HistoryPlinth.state(in: open) == HistoryPlinthState(screen: screen))
        #expect(try Self.node("history.key." + screen.rawValue, open).isSelected)
    }

    @Test func aRedFlagNamesTheScreenThatWaits() throws {
        let data = PanelData(try PanelFixtures.processScreen()), calm = PanelData(try PanelFixtures.screen())
        var armed = SwiftalProcessPanelState()
        #expect(HistoryPlinthScreen.trace.wantsAttention(data, armed) && !HistoryPlinthScreen.trace.wantsAttention(calm, armed))
        #expect(HistoryPlinthScreen.agents.wantsAttention(data, armed), "Codex needs a new path")
        #expect(!HistoryPlinthScreen.alerts.wantsAttention(data, armed), "the rule is off")
        armed.alerts = true
        #expect(HistoryPlinthScreen.alerts.wantsAttention(data, armed) && !HistoryPlinthScreen.alerts.wantsAttention(calm, armed))
        // The flag is not only a colour.
        let words = L10n.withLocale("en") { L10n.text("fault.warn") }, keys = Self.scene(try Self.state(.trace), armed).accessibilityNodes.filter { $0.identifier?.hasPrefix("history.key.") == true }
        #expect(keys.count == 3 && keys.allSatisfy { $0.label?.hasSuffix(words) == true }, "\(keys.map(\.label))")
    }

    @Test(arguments: [L10n.Language.ko, .en, .ja, .de], [CGFloat(320), 360, 380])
    func plinthKeysUseDiegeticEnglishEngravingsAndLocalizedAccessibility(_ language: L10n.Language, width: CGFloat) throws {
        let calm = try PanelFixtures.screen()
        let scene = Self.scene(try Self.state(nil, snapshot: calm, language: language, width: width))
        let railY = HistoryPlinth.boardTop + HistoryPlinth.railTop
        let foregroundRuns = scene.textRuns
            .filter { $0.frame.y >= railY && $0.color != HistoryFoundry.rivetShadow.opacity(0.92) }
            .sorted { $0.frame.x < $1.frame.x }
        #expect(foregroundRuns.map(\.text) == ["PROC", "AGENT", "ALERT"])
        for run in foregroundRuns {
            #expect(run.font.design == .serif && run.font.weight == .bold, "\(run.text) must match engraved serif nameplate face")
            let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
            #expect(measured <= run.frame.width + 0.5, "\(run.text) fits inside key box at \(width)")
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
        for ground in [HistoryPlinthKey.restTopColor, HistoryPlinthKey.restBottomColor] {
            let r = ratio(HistoryFoundry.parchment, ground)
            #expect(r >= 7.5, "resting key contrast \(r)")
        }
        for ground in [HistoryPlinthKey.pressedTopColor, HistoryPlinthKey.pressedBottomColor] {
            let r = ratio(HistoryPlinthKey.pressedInk, ground)
            #expect(r >= 7.5, "pressed key contrast \(r)")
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

    @Test func allPlinthKeysHaveDistinctMechanicalStatesAcrossAllEightModes() {
        let size = Size2D(width: HistoryPlinth.keyWidth, height: HistoryPlinth.keyHeight)
        let signals: [(String, HistoryPlinthKey.Signal)] = [
            ("idle", .idle),
            ("active-verdigris", .active(HistoryFoundry.verdigrisBright)),
            ("active-amber", .active(HistoryFoundry.amberWarm)),
            ("warn-rust", .warning(HistoryFoundry.rustBright)),
            ("warn-amber", .warning(HistoryFoundry.amber))
        ]
        for screen in HistoryPlinthScreen.allCases {
            for selected in [false, true] {
                for contrast in [false, true] {
                    for focused in [false, true] {
                        func emit(_ signal: HistoryPlinthKey.Signal) -> [RenderPrimitive] {
                            var out = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
                            HistoryPlinthKey.draw(&out, engraving: screen.engraving, size: size, down: selected,
                                                  contrast: contrast, focused: focused, signal: signal)
                            return out.primitives
                        }
                        let idle = emit(.idle)
                        let active = emit(screen == .alerts ? .active(HistoryFoundry.amberWarm) : .active(HistoryFoundry.verdigrisBright))
                        let warnColor = screen == .agents ? HistoryFoundry.amber : HistoryFoundry.rustBright
                        let warn = emit(.warning(warnColor))
                        let ctx = "\(screen.engraving) selected=\(selected) contrast=\(contrast) focused=\(focused)"
                        #expect(idle != active, "idle collided with active (\(ctx))")
                        #expect(idle != warn, "idle collided with warning (\(ctx))")
                        #expect(active != warn, "active collided with warning (\(ctx))")
                        // Tripped mechanical semaphore drop-flag blade (4.1 × 3.4) appears exclusively on `.warning`.
                        let hasDropFlag: ([RenderPrimitive]) -> Bool = { list in
                            list.contains { $0.kind == .chamferRect && abs($0.frame.width - 4.1) < 0.2 && abs($0.frame.height - 3.4) < 0.2 && $0.fill == warnColor }
                        }
                        let hasIdleShutter: ([RenderPrimitive]) -> Bool = { list in
                            list.contains { $0.kind == .roundedRect && abs($0.frame.width - 8.0) < 0.05 && abs($0.frame.height - 3.6) < 0.05 }
                        }
                        let hasActiveShuttle: ([RenderPrimitive]) -> Bool = { list in
                            list.contains { $0.kind == .roundedRect && abs($0.frame.width - 3.5) < 0.05 && abs($0.frame.height - 5.5) < 0.05 }
                        }
                        #expect(hasIdleShutter(idle) && !hasActiveShuttle(idle), "idle must show closed shutter geometry (\(ctx))")
                        #expect(hasActiveShuttle(active) && !hasIdleShutter(active), "active must show shifted shuttle geometry (\(ctx))")
                        #expect(hasDropFlag(warn) && !hasIdleShutter(warn) && !hasActiveShuttle(warn), "warning must show semaphore drop-flag (\(ctx))")
                        #expect(!hasDropFlag(idle), "unexpected semaphore drop-flag on idle (\(ctx))")
                        #expect(!hasDropFlag(active), "unexpected semaphore drop-flag on active (\(ctx))")
                        if focused {
                            var unfocusedOut = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
                            HistoryPlinthKey.draw(&unfocusedOut, engraving: screen.engraving, size: size, down: selected,
                                                  contrast: contrast, focused: false, signal: .idle)
                            #expect(idle != unfocusedOut.primitives, "focused must differ from unfocused (\(ctx))")
                        }
                        for (_, sig) in signals {
                            let prims = emit(sig)
                            #expect(!prims.contains { $0.glowRadius > 0 || $0.kind == .shadow }, "no glow/shadow in plinth key (\(ctx))")
                        }
                    }
                }
            }
        }
    }

    @Test func lowPowerEmitsZeroShadowsOrGlowAcrossPlinthAndAllChambers() throws {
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
            ("proc-scales", .trace, procState),
            ("proc-leftovers", .trace, orphanState),
            ("agents", .agents, procState),
            ("alerts-ring", .alerts, ringing),
            ("alerts-quiet", .alerts, quiet)
        ]
        let railY = HistoryPlinth.boardTop + HistoryPlinth.railTop
        let modes: [(String, DisplayOptions)] = [
            ("lowPower", .init(lowPower: true)),
            ("increaseContrast", .init(increaseContrast: true)),
            ("lowPower+IC", .init(increaseContrast: true, lowPower: true))
        ]
        for (modeName, options) in modes {
            for (name, screen, process) in cases {
                let panelState = try Self.state(screen, snapshot: full, options: options, language: .ko, width: 380)
                let scene = Self.scene(panelState, process)
                let plinthPrims = scene.primitives.filter { $0.frame.y >= railY - 1 }
                #expect(!plinthPrims.isEmpty, "\(modeName) \(name) emitted no plinth primitives")
                #expect(!plinthPrims.contains { $0.kind == .shadow }, "\(modeName) \(name) emitted drop shadow")
                #expect(!plinthPrims.contains { $0.glowRadius > 0 }, "\(modeName) \(name) emitted positive glowRadius")
            }
        }
    }

    @Test func upperBoardIronPlateKeepsShadowParityInIncreaseContrast() throws {
        var out = PrimitiveEmitter(bounds: Rect2D(width: 80, height: 40))
        HistoryFoundry.ironPlate(&out, [Rect2D(x: 4, y: 4, width: 40, height: 20)], contrast: true)
        #expect(out.primitives.contains { $0.kind == .shadow }, "H1: ironPlate with default shadows=true must keep shadow in IC for upper-board parity")

        var suppressed = PrimitiveEmitter(bounds: Rect2D(width: 80, height: 40))
        HistoryFoundry.ironPlate(&suppressed, [Rect2D(x: 4, y: 4, width: 40, height: 20)], contrast: true, shadows: false)
        #expect(!suppressed.primitives.contains { $0.kind == .shadow })

        // Verify the closed DEM upper board still emits ironPlate shadows in IC mode (matches base 63ee688b).
        let icClosed = Self.scene(try Self.state(nil, options: .init(increaseContrast: true)))
        let railY = HistoryPlinth.boardTop + HistoryPlinth.railTop
        let upperShadows = icClosed.primitives.filter { $0.kind == .shadow && $0.frame.maxY < railY }
        #expect(!upperShadows.isEmpty, "H1: upper DEM board must preserve ironPlate shadow primitives in IC mode")
    }

    @Test func leftoverUnmatchedErrorHasDarkStripAndHotWeightFitsInTrough() throws {
        let base = try PanelFixtures.processScreen()
        let report = try #require(base.orphans), template = try #require(report.processes.first)
        // H2 + M3 counterexample: 3 live rows (first at full heat h=1.0, 4 GiB) + 2 unmatched results (second is an error).
        let rows = [
            OrphanReport.Row(pid: 8101, startToken: template.startToken, name: "hotworker", memoryBytes: 4 << 30,
                             cpuSeconds: 920, startedAt: template.startedAt, session: template.session,
                             endedAt: template.endedAt, endedAfter: template.endedAfter, agent: template.agent),
            OrphanReport.Row(pid: 8102, startToken: template.startToken, name: "worker2", memoryBytes: template.memoryBytes,
                             cpuSeconds: template.cpuSeconds, startedAt: template.startedAt, session: template.session,
                             endedAt: template.endedAt, endedAfter: template.endedAfter, agent: template.agent),
            OrphanReport.Row(pid: 8103, startToken: template.startToken, name: "worker3", memoryBytes: template.memoryBytes,
                             cpuSeconds: template.cpuSeconds, startedAt: template.startedAt, session: template.session,
                             endedAt: template.endedAt, endedAfter: template.endedAfter, agent: template.agent)
        ]
        var snap = base
        snap.orphans = OrphanReport(observedAt: report.observedAt, coverageSince: report.coverageSince, coverageGaps: 0, processes: rows)
        snap.terminations = [
            AppModel.TerminationResult(pid: 9101, name: "oldjob",
                                       message: L10n.withLocale("en") { L10n.text("termination.exited") }, isError: false),
            AppModel.TerminationResult(pid: 12345, name: "node",
                                       message: L10n.withLocale("en") { L10n.text("termination.ancestor") }, isError: true)
        ]
        var orphan = Self.heaviest(snap.tree)
        orphan.tab = .orphan
        for width: CGFloat in [320, 380] {
            let scene = Self.scene(try Self.state(.trace, snapshot: snap, language: .en, width: width), orphan)
            let bodyTop = HistoryPlinth.top + HistoryPlinth.bodyTop
            let bodyX: Float = (Float(width) - min(328, Float(width) - 12)) / 2
            // H2: unmatched result lines (`y = bodyTop + 109` and `bodyTop + 121`) have dark recessed strip backing.
            let darkStrips = scene.primitives.filter {
                $0.kind == .roundedRect && $0.fill == HistoryFoundry.rivetShadow.opacity(0.92)
                    && $0.frame.y >= bodyTop + 106 && $0.frame.maxY <= bodyTop + 135
            }
            #expect(darkStrips.count >= 2, "H2: unmatched error rows must be backed by dark strip at width \(width)")
            // M3: row 0 (`y = bodyTop + 18`, trough height 27 -> rim at `y + 26.15`) keeps full-heat plumb-tip strictly < `26.15`.
            let row0Top = bodyTop + 18
            let weightPrimitives = scene.primitives.filter {
                $0.frame.x >= bodyX + 10 && $0.frame.maxX <= bodyX + 42
                    && $0.frame.y >= row0Top + 2 && $0.frame.y <= row0Top + 26
                    && ($0.kind == .chamferRect || $0.kind == .lineSegment || $0.kind == .circle)
            }
            #expect(!weightPrimitives.isEmpty)
            let maxWeightY = weightPrimitives.map { $0.frame.maxY }.max() ?? 0
            #expect(maxWeightY < row0Top + 26.15, "M3: hot weight bottom \(maxWeightY - row0Top) must stay < 26.15 inside 27pt trough")
        }
    }

    @Test func stopBarUnarmedHammerAndTrippedFlagsRespectWellAndBearingClearance() throws {
        // M1: analytical clearance of unarmed hammer against `W - 67` well border (`pivot = W - 40`, arm = 44, outer radius = 5.8).
        let unarmedAngle = abs(HistoryStopBarView.hammerAngle(ringing: false, armed: false))
        let intrusion = 44 * sin(unarmedAngle) + 5.8
        #expect(intrusion <= 27.0 - 0.65, "M1: unarmed hammer must clear well border W-67 by >= 0.65pt (reach=\(intrusion))")
        #expect(HistoryStopBarView.hammerAngle(ringing: true, armed: true) > 0)
        #expect(HistoryStopBarView.hammerAngle(ringing: false, armed: true) != HistoryStopBarView.hammerAngle(ringing: false, armed: false))

        // M1 + M2 scene check: 4 saturated disk rods (>= 1024 MiB/s) at max threshold (1024) and min threshold (1).
        let now = Date(timeIntervalSince1970: 650_000_000)
        typealias P = ProcessTree.FixtureProcess
        var snap = try PanelFixtures.processScreen()
        snap.tree = ProcessTree(
            fixture: (0..<4).map { i in
                P(pid: Int32(9500 + i), ppid: 1, name: "disk\(i)", started: now, cpuPercent: 10,
                  memoryBytes: 64 << 20, diskBytesPerSecond: Double(1200 - i * 20) * 1_048_576)
            },
            sessions: [], at: now
        )
        let bodyTop = HistoryPlinth.top + HistoryPlinth.bodyTop
        let bodyX: Float = (380 - 328) / 2
        let wellTop = bodyTop + 20
        let wellMaxX = bodyX + 328 - 67

        var ringingMax = SwiftalProcessPanelState()
        ringingMax.metric = .disk
        ringingMax.alerts = true
        ringingMax.thresholds = [.disk: 1024]
        let maxScene = Self.scene(try Self.state(.alerts, snapshot: snap, language: .ko, width: 380), ringingMax)
        // Tripped semaphore flags are chamferRects with fill rustBright inside the well band.
        let flags = maxScene.primitives.filter {
            $0.kind == .chamferRect && $0.fill == HistoryFoundry.rustBright
                && $0.frame.y >= bodyTop + 16 && $0.frame.maxY <= bodyTop + 125
                && $0.frame.x >= bodyX + 80
        }
        #expect(flags.count >= 4, "expected 4 tripped flags on saturated disk rods")
        for flag in flags {
            #expect(flag.frame.y - 0.35 >= wellTop, "M2: tripped flag top \(flag.frame.y - 0.35 - bodyTop) escapes well top")
            #expect(flag.frame.maxX + 0.35 <= wellMaxX, "M2: tripped flag right \(flag.frame.maxX + 0.35 - bodyX) escapes well right \(wellMaxX - bodyX)")
        }

        // Unarmed saturated 4th rod: hammer circles (`r >= 4.5`) must stay strictly outside `wellMaxX + 0.65`.
        var unarmedSat = ringingMax
        unarmedSat.alerts = false
        let unarmedScene = Self.scene(try Self.state(.alerts, snapshot: snap, language: .ko, width: 380), unarmedSat)
        let hammerHeadCircles = unarmedScene.primitives.filter {
            $0.kind == .circle && $0.frame.width >= 11.0 && $0.frame.y >= bodyTop + 60 && $0.frame.maxY <= bodyTop + 120
                && $0.frame.x >= bodyX + 200
        }
        #expect(!hammerHeadCircles.isEmpty)
        for head in hammerHeadCircles {
            #expect(head.frame.x >= wellMaxX + 0.65, "M1: unarmed hammer head \(head.frame.x - bodyX) intrudes toward well border \(wellMaxX - bodyX)")
        }
    }

    @Test func bayPassThroughCollarClearsAgentKeyAndRailBounds() {
        let railSize = Size2D(width: HistoryPlinth.railWidth, height: HistoryPlinth.railHeight)
        let agentKey = Rect2D(x: HistoryPlinth.railEndCap + HistoryPlinth.keyWidth + HistoryPlinth.keySpacing,
                              y: HistoryPlinth.keyTopInset,
                              width: HistoryPlinth.keyWidth,
                              height: HistoryPlinth.keyHeight)
        for contrast in [false, true] {
            var out = PrimitiveEmitter(bounds: Rect2D(width: railSize.width, height: railSize.height))
            HistoryKeyRail.drawBayPassThroughCollar(&out, size: railSize, contrast: contrast)
            #expect(!out.primitives.isEmpty)
            for p in out.primitives {
                // Note: `Canvas.line` already expands `p.frame` by `width * 0.5 + glow`.
                let minY = p.frame.y
                let maxY = p.frame.maxY
                #expect(minY >= 0 && maxY <= railSize.height,
                        "P2-M2: collar primitive y=[\(minY), \(maxY)] overflows rail [0, \(railSize.height)] (contrast=\(contrast))")
                let overlapsY = maxY > agentKey.y && minY < agentKey.maxY
                #expect(!overlapsY,
                        "P2-M2: collar primitive y=[\(minY), \(maxY)] overlaps AGENT key [\(agentKey.y), \(agentKey.maxY)] (contrast=\(contrast))")
            }
        }
    }

    @Test func agentOffsetWarningCamClearsInnerTroughBorder() throws {
        let base = try PanelFixtures.processScreen()
        let scene = Self.scene(try Self.state(.agents, snapshot: base, language: .ko, width: 380), Self.heaviest(base.tree))
        let bodyTop = HistoryPlinth.top + HistoryPlinth.bodyTop
        let bodyX: Float = (380 - 328) / 2
        // Codex is row index 1 -> y = 18 + 30.5 = 48.5. Trough top inner lip ends at `y - 11.45` (`bodyTop + 37.05`).
        let rowY = bodyTop + 18 + 30.5
        let camRects = scene.primitives.filter {
            $0.kind == .chamferRect && $0.fill == HistoryFoundry.amber
                && $0.frame.x >= bodyX + 50 && $0.frame.maxX <= bodyX + 62
                && $0.frame.y >= rowY - 12 && $0.frame.maxY <= rowY - 5
        }
        #expect(!camRects.isEmpty, "expected offset warning eccentric cam on Codex row")
        for cam in camRects {
            // Outline is expanded by 0.40 around cam rect; must clear dark lip at `rowY - 11.45` and top stroke at `rowY - 11.65`.
            #expect(cam.frame.y - 0.40 >= rowY - 11.45, "M4: warning cam outline \(cam.frame.y - 0.40 - rowY) overlaps trough top lip")
        }
    }

    @Test func plinthKeyStatesAndIncreaseContrastFocusAreDistinct() {
        let size = Size2D(width: HistoryPlinth.keyWidth, height: HistoryPlinth.keyHeight)
        func emit(down: Bool = false, contrast: Bool = false, focused: Bool = false, signal: HistoryPlinthKey.Signal = .idle) -> PrimitiveEmitter {
            var out = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            HistoryPlinthKey.draw(&out, engraving: "PROC", size: size, down: down, contrast: contrast, focused: focused, signal: signal)
            return out
        }
        let rest = emit(), open = emit(down: true), warn = emit(signal: .warning(HistoryFoundry.rustBright))
        let active = emit(signal: .active(HistoryFoundry.verdigrisBright))
        let icUnfocused = emit(contrast: true, focused: false), icFocused = emit(contrast: true, focused: true)
        #expect(rest.primitives != open.primitives)
        #expect(rest.primitives != warn.primitives)
        #expect(rest.primitives != active.primitives)
        #expect(icUnfocused.primitives != icFocused.primitives)
        #expect(icFocused.primitives.contains { $0.borderColor == HistoryFoundry.verdigrisBright && $0.borderWidth >= 1.5 })
        #expect(icFocused.primitives.contains { $0.borderColor == HistoryFoundry.amber && $0.borderWidth >= 0.8 })
        #expect(!icUnfocused.primitives.contains { $0.borderColor == HistoryFoundry.verdigrisBright })
        for sample in [rest, open, warn, active, icUnfocused, icFocused] {
            #expect(!sample.primitives.contains { $0.glowRadius > 0 }, "Low Power safe: no shader glow")
        }
    }

    /// M1 regression: real AGENT `.idle`, `.active`, and `.warning` states must remain visually distinct across every
    /// combination of selection (`open`), `increaseContrast`, and keyboard `focused`, and warnings must always carry a
    /// persistent non-color diamond badge plus localized warning accessibility suffix.
    @Test(arguments: [L10n.Language.en, .ko])
    func agentKeyWarningDiffersFromIdleAndActiveAcrossAllStates(_ language: L10n.Language) throws {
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
        #expect(HistoryPlinthScreen.agents.jewelSignal(PanelData(idleSnap), process) == .idle)
        #expect(HistoryPlinthScreen.agents.jewelSignal(PanelData(activeSnap), process) == .active(HistoryFoundry.verdigrisBright))
        #expect(HistoryPlinthScreen.agents.jewelSignal(PanelData(warnSnap), process) == .warning(HistoryFoundry.amber))

        let warnWord = L10n.withLocale(language.rawValue) { L10n.text("fault.warn") }
        let agentTitle = L10n.withLocale(language.rawValue) { HistoryPlinthScreen.agents.title }

        func agentPrimitives(snapshot: ScreenSnapshot, selected: Bool, contrast: Bool, focused: Bool) throws -> (primitives: [RenderPrimitive], node: AccessibilityNode) {
            var panelState = try Self.state(selected ? .agents : nil, snapshot: snapshot,
                                            options: .init(reduceMotion: true, increaseContrast: contrast), language: language)
            if focused { panelState.focusedID = "history.key.agents" }
            let scene = Self.scene(panelState, process)
            let node = try Self.node("history.key.agents", scene)
            let inside = scene.primitives.filter { p in
                p.frame.midX >= node.frame.x - 1 && p.frame.midX <= node.frame.maxX + 1
                    && p.frame.midY >= node.frame.y - 1 && p.frame.midY <= node.frame.maxY + 1
            }
            return (inside, node)
        }

        for selected in [false, true] {
            for contrast in [false, true] {
                for focused in [false, true] {
                    let idle = try agentPrimitives(snapshot: idleSnap, selected: selected, contrast: contrast, focused: focused)
                    let active = try agentPrimitives(snapshot: activeSnap, selected: selected, contrast: contrast, focused: focused)
                    let warn = try agentPrimitives(snapshot: warnSnap, selected: selected, contrast: contrast, focused: focused)

                    let ctx = "lang=\(language) selected=\(selected) contrast=\(contrast) focused=\(focused)"
                    #expect(warn.primitives != idle.primitives, "warning collided with idle (\(ctx))")
                    #expect(warn.primitives != active.primitives, "warning collided with active (\(ctx))")
                    #expect(idle.primitives != active.primitives, "idle collided with active (\(ctx))")

                    // Persistent non-color tripped mechanical semaphore drop-flag blade (4.1 × 3.4) on warning only.
                    let hasDropFlag: ([RenderPrimitive]) -> Bool = { list in
                        list.contains { $0.kind == .chamferRect && abs($0.frame.width - 4.1) < 0.2 && abs($0.frame.height - 3.4) < 0.2 && $0.fill == HistoryFoundry.amber }
                    }
                    #expect(hasDropFlag(warn.primitives), "missing tripped semaphore drop-flag (\(ctx))")
                    #expect(!hasDropFlag(idle.primitives), "unexpected semaphore drop-flag on idle (\(ctx))")
                    #expect(!hasDropFlag(active.primitives), "unexpected semaphore drop-flag on active (\(ctx))")

                    // Localized accessibility label + warning suffix preserved in all states.
                    #expect(warn.node.label == agentTitle + ", " + warnWord, "\(ctx)")
                    #expect(idle.node.label == agentTitle, "\(ctx)")
                    #expect(active.node.label == agentTitle, "\(ctx)")
                    #expect(!warn.primitives.contains { $0.kind != .shadow && $0.glowRadius > 0 }, "no key shader glow (\(ctx))")
                }
            }
        }
        // Low Power Mode must emit zero shadow/glow shader primitives across the rail.
        let lowPowerScene = Self.scene(try Self.state(.agents, snapshot: warnSnap, options: .init(lowPower: true), language: language), process)
        let railY = HistoryPlinth.boardTop + HistoryPlinth.railTop
        let railPrimitives = lowPowerScene.primitives.filter { $0.frame.y >= railY - 1 && $0.frame.maxY <= HistoryPlinth.top + 1 }
        #expect(!railPrimitives.contains { $0.glowRadius > 0 || $0.kind == .shadow })
    }

    // MARK: - Words

    @Test(arguments: L10n.Language.allCases)
    func everyTextHasRoom(_ language: L10n.Language) throws {
        // These labels end with an ellipsis of their own.
        let whole = L10n.withLocale(language.rawValue) {
            Set(["agent.replace", "termination.action", "origin.loading", "orphan.loading", "termination.sending"].map { L10n.text($0) })
        }
        // The board has smaller print. `DeusExBoardTests` checks it.
        let board = Set(Self.scene(try Self.state(nil, language: language)).textRuns.map(\.text))
        for width: CGFloat in [320, 360, 380] {
            for view in try Self.views(language) {
                for run in Self.scene(try Self.state(view.screen, snapshot: view.snapshot, language: language, width: width), view.process).textRuns where !board.contains(run.text) {
                    let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                    #expect(!run.text.hasSuffix("…") || whole.contains { run.text.hasSuffix($0) }, "\(width) \(view.name): \(run.text)")
                    #expect(measured <= run.frame.width + 0.5, "\(width) \(view.name): \(run.text) \(measured) in \(run.frame.width)")
                    #expect(run.font.size >= 5.5, "\(view.name): \(run.text)")
                }
            }
        }
    }

    /// Words lie on the bare plate or on a wheel behind it.
    @Test func inksStandOutFromThePlateAndItsWheels() {
        func light(_ color: ColorRGBA) -> Double {
            func linear(_ c: Float) -> Double { c <= 0.04045 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
        }
        let grounds = [HistoryFoundry.sootCharcoal, HistoryClutchView.rearHubColor]
            + [HistoryFoundry.brass, HistoryFoundry.verdigris, HistoryFoundry.copper].map {
                HistoryClutchView.rearWheel(0, 0, 1, $0).color
            }
        for ground in grounds {
            for ink in [HistoryFoundry.parchment, HistoryFoundry.ivory, HistoryFoundry.amber, HistoryFoundry.verdigrisBright, HistoryFoundry.rustBright] {
                let ratio = (light(ink) + 0.05) / (light(ground) + 0.05)
                #expect(ratio >= 4.5, "\(ink) on \(ground): \(ratio)")
            }
        }
    }

    // MARK: - Everything of the CYDECK screens is there

    @Test func theTraceScreenHasTheTreeTheInspectorAndTheLeftovers() throws {
        let snapshot = try PanelFixtures.processScreen(), process = Self.heaviest(snapshot.tree)
        let ids = Set(Self.identifiers(Self.scene(try Self.state(.trace), process)))
        #expect(ids.isSuperset(of: OriginMetric.allCases.flatMap { ["process.sort." + $0.rawValue, "process.inspector." + $0.rawValue] }))
        #expect(ids.isSuperset(of: ["process.inspector", "process.originAgent", "history.leftovers", "history.plinth.close"]))
        #expect(ids.filter { $0.hasPrefix("process.tree.") }.count >= 5)
        var orphan = process
        orphan.tab = .orphan
        let left = Set(Self.identifiers(Self.scene(try Self.state(.trace), orphan))), rows = try #require(snapshot.orphans?.processes)
        #expect(left.isSuperset(of: rows.map(\.terminationFocusID) + ["orphan.title", "orphan.coverage", "orphan.record"]))
        #expect(left.contains { $0.hasPrefix("orphan.result.7311") } && left.contains { $0.hasPrefix("orphan.result.7002") })
        // A full page does not hide how a termination ended.
        var crowded = snapshot
        crowded.orphans = try Self.crowd(snapshot)
        let state = try Self.state(.trace, snapshot: crowded), first = Set(Self.identifiers(Self.scene(state, orphan)))
        #expect(first.contains { $0.hasPrefix("orphan.result.7002") } && first.contains("history.page"))
        orphan.page = 1
        let second = Set(Self.identifiers(Self.scene(state, orphan)))
        #expect(try #require(crowded.orphans).processes.allSatisfy { first.contains($0.terminationFocusID) || second.contains($0.terminationFocusID) })
    }

    @Test func theAgentScreenHasEveryActionOfEveryAgent() throws {
        let state = try Self.state(.agents), ids = Set(Self.identifiers(Self.scene(state)))
        for target in AgentTarget.allCases { #expect(ids.contains(PanelFocus.row(target).id)) }
        func action(_ target: AgentTarget, _ key: String) -> String { L10n.withLocale("en") { PanelFocus.action(target, L10n.text(key)).id } }
        #expect(ids.isSuperset(of: [action(.claudeCode, "agent.disconnect"), action(.codex, "agent.reconnect"), action(.codex, "agent.disconnect") + ".remove",
                                    action(.antigravity, "agent.connect"), action(.claudeDesktop, "agent.replace"), action(.cursor, "agent.retry")]))
        #expect(ids.isSuperset(of: [AgentTarget.claudeCode, .codex].map { "agent.trace." + $0.rawValue } + ["clients", "call.0"]))
        #expect(ids.contains("call.1") || ids.contains("history.page"), "a call that has no room is on the next page")
    }

    @Test func theAlertScreenHasTheWholeRule() throws {
        var process = SwiftalProcessPanelState()
        let controls = ["process.decrease", "process.threshold", "process.increase", "process.alerts"] + OriginMetric.allCases.map { "process.sort." + $0.rawValue }
        #expect(Set(Self.identifiers(Self.scene(try Self.state(.alerts), process))).isSuperset(of: controls + ["process.alerts.state"]))
        process.alerts = true
        #expect(Self.identifiers(Self.scene(try Self.state(.alerts), process)).contains("alerts.trace"), "a ringing bell leads to its process")
        let koScene = Self.scene(try Self.state(.alerts, language: .ko), process)
        let koState = try Self.node("process.alerts.state", koScene)
        #expect(koState.label?.contains("외 1개") == true && koState.label?.contains("클라이언트") == false, "\(koState.label ?? "-")")
        let now = Date(timeIntervalSince1970: 650_000_000)
        for extra in [1, 2, 3] {
            var manyOver = try PanelFixtures.processScreen()
            manyOver.tree = ProcessTree(
                fixture: (0..<(extra + 1)).map {
                    ProcessTree.FixtureProcess(pid: Int32(9000 + $0), ppid: 1, name: "worker\($0)", started: now, cpuPercent: Double(150 - $0 * 5))
                },
                sessions: [], at: now
            )
            let itScene = Self.scene(try Self.state(.alerts, snapshot: manyOver, language: .it), process)
            let itState = try Self.node("process.alerts.state", itScene)
            #expect(itState.label?.contains("Altri processi: \(extra)") == true, "\(extra): \(itState.label ?? "-")")
            #expect(itState.label?.contains("Altri \(extra)") == false, "\(extra): \(itState.label ?? "-")")
        }
        (process.alertMessage, process.offerSettings) = ("alerts.allow", true)
        #expect(Set(Self.identifiers(Self.scene(try Self.state(.alerts), process))).isSuperset(of: ["process.settings", "process.alerts.message"]))
    }

    @Test func plinthLinesWrapsCJKWithEmbeddedLatinWithoutTruncating() {
        let ja = L10n.withLocale("ja") { L10n.text("alerts.allow") }
        var emitter = PrimitiveEmitter(bounds: Rect2D(width: 240, height: 24))
        emitter.plinthLines(ja, Rect2D(x: 0, y: 0, width: 170, height: 18), HistoryFoundry.amber)
        #expect(emitter.textRuns.count == 2)
        #expect(emitter.textRuns.allSatisfy { !$0.text.hasSuffix("…") }, "\(emitter.textRuns.map(\.text))")
        #expect(emitter.textRuns.map(\.text).joined() == ja)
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
        var snapshot = try PanelFixtures.processScreen()
        snapshot.tree = tree
        let more = Self.scene(try Self.state(.trace, snapshot: snapshot), controller.state.peek()).accessibilityNodes.first { $0.identifier?.hasPrefix("history.more.") == true }
        #expect(more?.label?.contains("40.0%") == true, "\(more?.label ?? "-")")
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

    @Test func theLeavesSwingOnceForEachChange() throws {
        let drive = HistoryPlinthDrive()
        func fly(_ screen: HistoryPlinthScreen?, _ phase: HistoryPlinthState.Phase = .open, at now: Double) throws -> [SpatialTransition] {
            drive.advance(Self.scene(try Self.state(screen, phase: phase)), at: now)
        }
        let open = try fly(.trace, at: 10)
        #expect(open.map(\.id) == [HistoryPlinth.head, HistoryPlinth.body])
        #expect(open.allSatisfy { !$0.timeline.repeats && $0.transform(at: 10).rotationEuler.x > 1.5 && $0.transform(at: 11).rotationEuler.x == 0 })
        #expect(try fly(.trace, at: 11).isEmpty, "a new reading starts nothing")
        #expect(try fly(.trace, .swapping, at: 12).map(\.id) == [HistoryPlinth.body], "the header stays down")
        #expect(try fly(.agents, at: 13).map(\.id) == [HistoryPlinth.body])
        let half = try fly(.agents, .closing, at: 14)
        #expect(half.count == 2)
        // Turned back half way, the leaves go on from where they are.
        let middle = half[0].transform(at: 14.15).rotationEuler.x, back = try fly(.agents, at: 14.15)
        #expect(middle > 0.05 && middle < 1.5 && abs(back[0].transform(at: 14.15).rotationEuler.x - middle) < 0.001)
        #expect(try fly(nil, at: 15).isEmpty)
        #expect(try fly(.agents, at: 16).count == 2, "a new start opens again")
    }

    @Test(arguments: HistoryPlinthScreen.allCases)
    func aStillPanelHasNoMovingPart(_ screen: HistoryPlinthScreen) throws {
        let process = Self.heaviest(try PanelFixtures.processScreen().tree)
        let scene = Self.scene(try Self.state(screen, options: .init(reduceMotion: true)), process)
        #expect(HistoryPlinthDrive().advance(scene, at: 1).isEmpty && HistoryGlideDrive().advance(scene, at: 1).isEmpty)
        #expect(!scene.spatialLayers.contains { $0.id.hasPrefix(HistoryGlideDrive.prefix) || $0.id == HistoryPlinth.body || $0.id == HistoryPlinth.head })
        #expect(HistoryPlinth.state(in: scene)?.screen == screen)
    }

    /// A new reading moves the parts that show it. The machine does not start again.
    @Test func aNewReadingMovesTheRods() throws {
        let glides = HistoryGlideDrive()
        var snapshot = try PanelFixtures.processScreen()
        var process = SwiftalProcessPanelState()
        process.thresholds = [.cpu: 85]
        _ = glides.advance(Self.scene(try Self.state(.alerts, snapshot: snapshot), process), at: 1)
        #expect(glides.advance(Self.scene(try Self.state(.alerts, snapshot: snapshot), process), at: 2).isEmpty)
        process.thresholds = [.cpu: 400]
        let moved = glides.advance(Self.scene(try Self.state(.alerts, snapshot: snapshot), process), at: 3).map(\.id)
        #expect(moved == [HistoryGlideDrive.prefix + "stopbar"], "\(moved)")
        snapshot.registrations[.antigravity] = .init(state: .installed)
        _ = glides.advance(Self.scene(try Self.state(.agents), process), at: 4)
        let closed = glides.advance(Self.scene(try Self.state(.agents, snapshot: snapshot), process), at: 5).map(\.id)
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

    @MainActor private struct Live {
        let suite = "cydeck.plinth.\(UUID().uuidString)"
        let defaults: UserDefaults
        let directory: URL
        let scans = ScanCounter()
        let model: AppModel
        let window = ExposedPanel()
        let deck: DeckHost
        var panel: PanelHost { deck.panel }

        init(reduceMotion: Bool = true) async throws {
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defaults = try #require(UserDefaults(suiteName: suite))
            defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)
            defaults.set(PanelAppearance.dem.rawValue, forKey: "panelAppearance")
            let screen = try PanelFixtures.processScreen(), sample = try #require(screen.sample), scans = scans
            let model = AppModel(directory: directory, defaults: defaults, lanes: .init(fast: { sample }, processes: { _ in
                await scans.add()
                var result = AppModel.ProcessScanResult()
                (result.fresh, result.tree, result.orphans, result.top) = (true, screen.tree, screen.orphans, screen.topProcesses)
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

        var openHeight: CGFloat { S.fit(CGSize(width: S.panelWidth, height: HistoryPlinth.panelHeight), on: window.screen ?? .main).height }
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
            #expect(live.window.frame.height == live.openHeight && abs(live.window.frame.maxY - closed.maxY) < 0.5 && live.window.frame.minX == closed.minX)
        }
        try await waitUntil { live.model.screen.tree != nil }
        live.panel.togglePlinth(.alerts)
        #expect(live.panel.activeHistoryPlinth == nil && live.window.frame == closed)
        #expect(live.model.screen.tree == nil, "a closed screen keeps no process list")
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

    @Test func theScalesOpenAtTheHeaviestProcessAndThenStay() async throws {
        let live = try await Live()
        defer { live.close() }
        live.panel.processController.update { $0.selected = nil }
        live.panel.togglePlinth(.trace)
        try await waitUntil { live.panel.processController.state.peek().selected != nil }
        let tree = try #require(live.model.screen.tree), process = live.panel.processController.state.peek()
        #expect(HistoryScales(tree, process).path.last?.pids == [ProcessTreeRows.leader(tree, metric: process.metric)].compactMap { $0 })
        // The person looks at another process. The next reading leaves it there.
        live.panel.processController.update { $0.selected = "hosts" }
        live.model.setDebugZoneLabelsEnabled(true)
        try await waitUntil { live.panel.appliedData?.screen.debugZoneLabelsEnabled == true }
        #expect(live.panel.processController.state.peek().selected == "hosts")
    }

    @Test func aProcessThatIsGoneIsNotReplacedByAnother() async throws {
        let live = try await Live()
        defer { live.close() }
        live.panel.togglePlinth(.alerts)
        try await waitUntil { live.panel.appliedData?.screen.tree != nil }
        live.panel.traceProcess(4821, token: "another start", metric: nil)
        let tree = try #require(live.model.screen.tree), process = live.panel.processController.state.peek()
        #expect(live.panel.activeHistoryPlinth?.screen == .trace && !HistoryScales(tree, process).isChosen && process.selected == "4821")
        let scene = try #require(live.panel.swiftalHostView).engine.buildSceneSync(), words = L10n.text("plinth.gone")
        #expect(scene.accessibilityNodes.contains { $0.label?.contains(words) == true })
        // The key asks for the heaviest one again.
        live.panel.closePlinth()
        live.panel.togglePlinth(.trace)
        try await waitUntil { live.panel.processController.state.peek().selected != "4821" }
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
        try await waitUntil { live.panel.processController.state.peek().selected != nil }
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
        live.panel.togglePlinth(.trace)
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
        try await waitUntil { live.window.frame.height == (next == nil ? HistoryBoard.panelHeight : live.openHeight) }
    }

    @Test func reduceMotionEndsAFoldAtOnce() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        live.panel.togglePlinth(.trace)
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
        try await waitUntil { live.panel.activeHistoryPlinth == nil }
        #expect(live.window.frame.height == HistoryBoard.panelHeight)
    }

    @Test func aScreenFoldsAwayBeforeTheNextOneComesDown() async throws {
        let live = try await Live(reduceMotion: false)
        defer { live.close() }
        live.panel.togglePlinth(.trace)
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

    @Test func renderPlinthSnapshots() throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_PLINTH_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func render(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState, to name: String) throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try SwiftalSnapshot.render(root: SwiftalMainPanelView(state: state, streams: streams, processes: SwiftalProcessController(process)),
                                                   viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)), scale: 3,
                                                   clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4).image
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        for language in [L10n.Language.ko, .en] {
            for view in try Self.views(language) {
                try render(try Self.state(view.screen, snapshot: view.snapshot, language: language), view.process, to: "\(language.rawValue)-\(view.name)")
            }
        }
        for view in try Self.views(.en) where ["trace", "left", "agents", "alerts-ring"].contains(view.name) {
            try render(try Self.state(view.screen, snapshot: view.snapshot, options: .init(reduceMotion: true, increaseContrast: true)), view.process, to: "contrast-\(view.name)")
            try render(try Self.state(view.screen, snapshot: view.snapshot, language: .de, width: 320), view.process, to: "de320-\(view.name)")
        }
        try render(try Self.state(nil, language: .ko), .init(), to: "closed")
    }

    @Test func renderPlinthPreviewSnapshots() throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_PLINTH_PREVIEW"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func render(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState, to name: String) throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try SwiftalSnapshot.render(root: SwiftalMainPanelView(state: state, streams: streams, processes: SwiftalProcessController(process)),
                                                   viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)), scale: 2,
                                                   clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4).image
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        // 1. Resting, Korean locale (calm board, no alerts/faults -> clean unlit resting keys).
        var calm = try PanelFixtures.screen()
        calm.agents = []
        calm.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        try render(try Self.state(nil, snapshot: calm, language: .ko), .init(), to: "dem_plinth_after_rest_ko")

        // 2. PROC key depressed / unfolded screen open, Korean locale.
        let full = try PanelFixtures.processScreen()
        try render(try Self.state(.trace, snapshot: full, language: .ko), Self.heaviest(full.tree), to: "dem_plinth_after_open_proc_ko")

        // 3. Active agent (emerald) + ringing alert (crimson) jewel indicators, Korean locale.
        var alerting = full
        alerting.orphans = OrphanReport(observedAt: Date(), coverageSince: nil, coverageGaps: 0, processes: [])
        alerting.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        var armed = Self.heaviest(alerting.tree)
        armed.alerts = true
        try render(try Self.state(nil, snapshot: alerting, language: .ko), armed, to: "dem_plinth_after_alerts_ko")

        // 4. 320 pt narrow check, English locale.
        try render(try Self.state(nil, snapshot: calm, language: .en, width: 320), .init(), to: "dem_plinth_after_320_en")

        // 5. Increase Contrast + keyboard focus check.
        var icState = try Self.state(nil, snapshot: alerting, options: .init(reduceMotion: true, increaseContrast: true), language: .ko)
        icState.focusedID = "history.key.agents"
        try render(icState, armed, to: "dem_plinth_after_ic_focus_ko")

        // 6. M1 Repair Pass 1 visual proof: open AGENT with registration warning (no active agents) under Increase Contrast & standard.
        var agentWarn = full
        agentWarn.agents = []
        agentWarn.orphans = OrphanReport(observedAt: Date(), coverageSince: nil, coverageGaps: 0, processes: [])
        agentWarn.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        agentWarn.registrations[.codex] = .init(state: .pathUpdateNeeded(registered: "/old/cydeck"))
        try render(try Self.state(.agents, snapshot: agentWarn, options: .init(reduceMotion: true, increaseContrast: true), language: .ko),
                   .init(), to: "dem_plinth_after_open_agent_warn_ic_ko")
        try render(try Self.state(.agents, snapshot: agentWarn, language: .ko),
                   .init(), to: "dem_plinth_after_open_agent_warn_ko")
    }

    @Test func renderMechanicalPreviewSnapshots() throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_DEM_MECH_PREVIEW"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func writePNG(_ image: CGImage, to name: String) throws {
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent(name + ".png"))
        }
        func render(_ state: SwiftalPanelState, _ process: SwiftalProcessPanelState, to name: String, cropYRange: ClosedRange<CGFloat>? = nil) throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try SwiftalSnapshot.render(root: SwiftalMainPanelView(state: state, streams: streams, processes: SwiftalProcessController(process)),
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
        try render(try Self.state(nil, snapshot: calm, language: .ko, width: 380), .init(),
                   to: "01_closed_rest_ko", cropYRange: 235...280)

        // 2. Closed active/warning bar (PROC orphan warning + AGENT active + ALERT ringing, ko, 380pt)
        var activeWarn = full
        activeWarn.registrations = Dictionary(uniqueKeysWithValues: AgentTarget.allCases.map { ($0, .init(state: .installed)) })
        var armed = Self.heaviest(activeWarn.tree)
        armed.alerts = true
        try render(try Self.state(nil, snapshot: activeWarn, language: .ko, width: 380), armed,
                   to: "02_closed_active_warn_ko", cropYRange: 235...280)

        // 3. Open PROC (culprit + orphan badge + detail plate, ko, 380pt)
        let procState = Self.heaviest(full.tree)
        try render(try Self.state(.trace, snapshot: full, language: .ko, width: 380), procState,
                   to: "03_open_proc_ko", cropYRange: 240...516)

        // 3b. Open PROC leftovers / orphan bay (ko, 380pt)
        var orphanState = procState
        orphanState.tab = .orphan
        try render(try Self.state(.trace, snapshot: full, language: .ko, width: 380), orphanState,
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
            try render(try Self.state(.trace, snapshot: hotLeft, language: .ko, width: 380), orphanState,
                       to: "03c_open_proc_leftovers_hot_err_ko", cropYRange: 240...516)
        }

        // 4. Open AGENT (running + path-changed warning + connected rows + ticker log, ko, 380pt)
        try render(try Self.state(.agents, snapshot: full, language: .ko, width: 380), procState,
                   to: "04_open_agent_ko", cropYRange: 240...516)

        // 5. Open ALERT active/ringing (ko, 380pt)
        var ringing = Self.heaviest(full.tree)
        ringing.alerts = true
        try render(try Self.state(.alerts, snapshot: full, language: .ko, width: 380), ringing,
                   to: "05_open_alert_ringing_ko", cropYRange: 240...516)

        // 6. Open ALERT quiet/empty armed (ko, 380pt)
        var quiet = Self.heaviest(full.tree)
        quiet.alerts = true
        quiet.thresholds = [.cpu: 1600]
        try render(try Self.state(.alerts, snapshot: full, language: .ko, width: 380), quiet,
                   to: "06_open_alert_quiet_ko", cropYRange: 240...516)

        // 6b. Open ALERT unarmed/clamped safety lock-bar (ko, 380pt)
        var unarmed = Self.heaviest(full.tree)
        unarmed.alerts = false
        try render(try Self.state(.alerts, snapshot: full, language: .ko, width: 380), unarmed,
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
        try render(try Self.state(.alerts, snapshot: satDisk, language: .ko, width: 380), unarmedSat,
                   to: "06c_open_alert_unarmed_sat4_ko", cropYRange: 240...516)

        // 7-9. Narrow 320pt open PROC, AGENT, ALERT
        try render(try Self.state(.trace, snapshot: full, language: .ko, width: 320), procState, to: "07_narrow_320_proc_ko")
        try render(try Self.state(.agents, snapshot: full, language: .ko, width: 320), procState, to: "08_narrow_320_agent_ko")
        try render(try Self.state(.alerts, snapshot: full, language: .en, width: 320), ringing, to: "09_narrow_320_alert_en")

        // 10. Increase Contrast + keyboard focus (open AGENT warning + key states)
        var icState = try Self.state(.agents, snapshot: full, options: .init(reduceMotion: true, increaseContrast: true), language: .ko, width: 380)
        icState.focusedID = "history.key.agents"
        try render(icState, ringing, to: "10_ic_focus_agent_warn_ko", cropYRange: 240...516)
    }
}
