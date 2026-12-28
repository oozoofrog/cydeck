import AppKit
import CydeckCore
import Foundation
import Swiftal
import SwiftUI

private typealias F = HistoryFoundry
private typealias BayGeo = HistoryProcessBayGeometry

// MARK: - Interactive Preview State

/// Interactive state for the Item 767 Step 1 real Swiftal preview comparing
/// Reference (`240 pt` B2 tile bays), Before (`328 pt` plinth dialogs), and
/// Proposed (`240 pt` unified 3-split mechanical cartridge bays).
struct DEMBayUnificationState: Equatable, Sendable {
    enum Mode: String, CaseIterable, Sendable {
        case refCPU
        case refMEM
        case beforeProc
        case beforeAgent
        case beforeAlert
        case proposedProc
        case proposedAgent
        case proposedAlert

        var shortTitle: String {
            switch self {
            case .refCPU: "Ref CPU"
            case .refMEM: "Ref MEM"
            case .beforeProc: "Before PROC"
            case .beforeAgent: "Before AGT"
            case .beforeAlert: "Before ALT"
            case .proposedProc: "240 PROC"
            case .proposedAgent: "240 AGT"
            case .proposedAlert: "240 ALT"
            }
        }

        var isProposed: Bool {
            switch self {
            case .proposedProc, .proposedAgent, .proposedAlert: true
            default: false
            }
        }

        var plinthScreen: HistoryPlinthScreen? {
            switch self {
            case .beforeProc, .proposedProc: .trace
            case .beforeAgent, .proposedAgent: .agents
            case .beforeAlert, .proposedAlert: .alerts
            case .refCPU, .refMEM: nil
            }
        }
    }

    var mode: Mode = .proposedProc
    var metric: OriginMetric = .memory
    var drilledGroup: String? = nil
    var selectedChildPID: Int32? = nil
    var showLeftovers: Bool = false
    var terminatedOrphanPIDs: Set<Int32> = []
    var connectedPreviewTargets: Set<AgentTarget> = [.claudeCode]
    var repairedCodex: Bool = false
    var alertThreshold: Double = 85.0
    var alertArmed: Bool = true
    var showTicker: Bool = true
    var tickerIndex: Int = 0
    var language: L10n.Language = .ko
    var width: CGFloat = S.panelWidth
    var options: DisplayOptions = .init()
    var showModeBar: Bool = true

    init() {}

    /// Height of the inline inspection sub-strip tucked inside a selected child cartridge row.
    static let inlineTraceStripHeight: Float = 26
    /// Height of the conditional bottom teleprinter tape cartridge on `AGENT`.
    static let agentTickerHeight: Float = 22
    /// Height of the interactive mode switcher bar mounted inside the Swiftal preview surface.
    static let modeBarHeight: Float = 52

    var hasExpandedInlineTrace: Bool {
        mode == .proposedProc && !showLeftovers && drilledGroup != nil && selectedChildPID != nil
    }

    /// Exact panel height matching `HistoryProcessBayGeometry.expandedPanelHeight` (`507 pt`) on 5-row views.
    var panelHeight: CGFloat {
        switch mode {
        case .refCPU, .refMEM:
            return BayGeo.expandedPanelHeight
        case .beforeProc, .beforeAgent, .beforeAlert:
            return HistoryPlinth.panelHeight
        case .proposedProc:
            let extra: Float = hasExpandedInlineTrace ? Self.inlineTraceStripHeight : 0
            return BayGeo.expandedPanelHeight + CGFloat(extra)
        case .proposedAgent:
            let extra: Float = showTicker ? (Self.agentTickerHeight + BayGeo.rowGap) : 0
            return BayGeo.expandedPanelHeight + CGFloat(extra)
        case .proposedAlert:
            // Row 1 Threshold Control Cartridge + Rows 2–6 Top-5 Striker Cartridges (+1 rowPitch = +34 pt).
            return BayGeo.expandedPanelHeight + CGFloat(BayGeo.rowPitch)
        }
    }

    var totalHeight: CGFloat {
        panelHeight + CGFloat(showModeBar ? Self.modeBarHeight : 0)
    }
}

/// Reactive signal holder driving the live interactive Swiftal preview with zero locks or Dispatch.
@MainActor
final class DEMBayUnificationStore {
    let signal: Signal<DEMBayUnificationState>
    var onSizeChange: (() -> Void)?

    init(_ initial: DEMBayUnificationState = .init()) {
        self.signal = Signal(initial)
    }

    var currentState: DEMBayUnificationState { signal.peek() }

    func update(_ edit: (inout DEMBayUnificationState) -> Void) {
        let old = signal.peek()
        var next = old
        edit(&next)
        guard next != old else { return }
        let resized = next.totalHeight != old.totalHeight || next.width != old.width
        signal.value = next
        if resized { onSizeChange?() }
    }
}

// MARK: - Deterministic Fixtures (Real PanelFixtures + CollaborationSnapshot)

enum DEMBayUnificationFixtures {
    private static let now = Date(timeIntervalSince1970: 1_766_000_000)
    private static let claudePeerID = UUID(uuidString: "11111111-2222-3333-4444-555555555551")!
    private static let codexPeerID = UUID(uuidString: "11111111-2222-3333-4444-555555555552")!

    static func sampleZoneProcesses() -> ZoneProcessSnapshot {
        let cpu = [
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.92, primaryValue: 184.0),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.24, primaryValue: 48.0),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.16, primaryValue: 32.0),
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.09, primaryValue: 18.2),
            ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.04, primaryValue: 8.1)
        ]
        let mem = [
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.85, primaryValue: 6_871_947_674),
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.56, primaryValue: 4_509_715_660),
            ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.28, primaryValue: 2_254_857_830),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.14, primaryValue: 1_127_428_915),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.04, primaryValue: 168_820_736)
        ]
        return ZoneProcessSnapshot(observedAt: now, rows: [.cpu: cpu, .memory: mem], isPrimed: true)
    }

    static func collaborationSnapshot() -> CollaborationSnapshot {
        let claude = PeerLink(
            peerID: claudePeerID,
            server: ProcessKey(pid: 4100, startToken: "1001"),
            parent: ProcessKey(pid: 4000, startToken: "900"),
            clientName: "claude-code",
            clientVersion: "2.1.0",
            protocolVersion: "2025-06-18",
            managed: true,
            phase: .connected,
            evidence: .healthy,
            pathMatch: .same,
            buildMatch: .same,
            connectedAt: now.addingTimeInterval(-3600),
            lastSeenAt: now,
            lastToolCallAt: now,
            reverseReplyAt: now,
            target: AgentTarget.claudeCode.rawValue,
            lastReplyAt: now
        )
        let codex = PeerLink(
            peerID: codexPeerID,
            server: ProcessKey(pid: 4200, startToken: "1002"),
            parent: ProcessKey(pid: 4010, startToken: "901"),
            clientName: "codex",
            clientVersion: "0.9.0",
            protocolVersion: "2025-06-18",
            managed: true,
            phase: .observedWithoutReady,
            evidence: .unknown,
            pathMatch: .different,
            buildMatch: .same,
            connectedAt: now.addingTimeInterval(-1800),
            lastSeenAt: now,
            lastToolCallAt: now.addingTimeInterval(-45),
            reverseReplyAt: nil,
            target: AgentTarget.codex.rawValue,
            lastReplyAt: nil
        )
        let impulse = CollaborationImpulse(
            peerID: claudePeerID,
            sequence: 42,
            uptimeNS: 1_000_000_000,
            exchange: .mutualHealthCheck,
            count: 1
        )
        return CollaborationSnapshot(
            bootID: "dem-bay-unify-preview",
            peers: [claude, codex],
            activePeerCount: 2,
            omittedPeers: 0,
            impulses: [impulse],
            omittedImpulses: 0,
            targets: [],
            registryAvailable: true,
            scanComplete: true
        )
    }

    static func collaborationPresentation(options: DisplayOptions) -> CollaborationPresentation {
        let snapshot = collaborationSnapshot()
        let summary = CollaborationLinkSummary(snapshot: snapshot)
        let pulseCue = CollaborationCue(
            peerID: claudePeerID,
            target: .claudeCode,
            exchange: .mutualHealthCheck,
            count: 1,
            startTime: 0,
            pinnedWeight: 0.85
        )
        let last = CollaborationExchangeSummary(
            peerID: claudePeerID,
            target: .claudeCode,
            exchange: .mutualHealthCheck,
            count: 1
        )
        let cues = CollaborationCueBatch(
            railCue: pulseCue,
            rowCues: [.claudeCode: pulseCue],
            peerCues: [claudePeerID: pulseCue],
            lastExchange: last
        )
        return CollaborationPresentation(
            appearance: .dem,
            summary: summary,
            cues: cues,
            options: options,
            pinnedPhase: 0
        )
    }

    static func screenSnapshot(for mode: DEMBayUnificationState.Mode, language: L10n.Language = .ko) -> ScreenSnapshot {
        L10n.withLocale(language.rawValue) {
            do {
                var screen: ScreenSnapshot
                if mode == .refCPU || mode == .refMEM {
                    screen = try PanelFixtures.screen(formFactor: .macBookPro)
                } else {
                    screen = try PanelFixtures.processScreen()
                }
                screen.panelAppearance = .dem
                screen.zoneProcesses = sampleZoneProcesses()
                screen.collaboration = collaborationSnapshot()
                return screen
            } catch {
                var fallback = ScreenSnapshot()
                fallback.panelAppearance = .dem
                return fallback
            }
        }
    }

    static func panelState(for preview: DEMBayUnificationState, screen: ScreenSnapshot) -> SwiftalPanelState {
        var state = SwiftalPanelState(
            data: PanelData(screen),
            theme: Theme(options: preview.options),
            size: CGSize(width: preview.width, height: preview.panelHeight),
            pinnedPhase: 0,
            language: preview.language
        )
        switch preview.mode {
        case .refCPU:
            state.historyBay = HistoryBayState(zone: .cpu, phase: .open, generation: 1)
        case .refMEM:
            state.historyBay = HistoryBayState(zone: .memory, phase: .open, generation: 1)
        case .beforeProc:
            state.historyPlinth = HistoryPlinthState(screen: .trace, phase: .open)
        case .beforeAgent:
            state.historyPlinth = HistoryPlinthState(screen: .agents, phase: .open)
        case .beforeAlert:
            state.historyPlinth = HistoryPlinthState(screen: .alerts, phase: .open)
        case .proposedProc:
            state.historyPlinth = HistoryPlinthState(screen: .trace, phase: .open)
        case .proposedAgent:
            state.historyPlinth = HistoryPlinthState(screen: .agents, phase: .open)
        case .proposedAlert:
            state.historyPlinth = HistoryPlinthState(screen: .alerts, phase: .open)
        }
        return state
    }

    static func processState(for preview: DEMBayUnificationState, screen: ScreenSnapshot) -> SwiftalProcessPanelState {
        var process = SwiftalProcessPanelState()
        process.metric = preview.metric
        process.alerts = preview.alertArmed
        process.thresholds[.cpu] = preview.alertThreshold
        if preview.mode == .beforeProc, let tree = screen.tree,
           let pid = ProcessTreeRows.leader(tree, metric: .cpu) {
            process.metric = .cpu
            process.reveal(pid, token: tree.nodes[pid]?.startToken, in: tree)
        } else if preview.mode == .beforeAlert {
            process.metric = .cpu
            process.alerts = true
            process.thresholds[.cpu] = 85
        }
        return process
    }
}

// MARK: - Prototype Data Models (Korean Primary, Exact 240 pt Fit)

private struct UnifyGroupRow: Sendable {
    let id: String
    let name: String
    let subtitle: String
    let isAgent: Bool
    let shareCPU: Float
    let shareMEM: Float
    let shareDISK: Float
    let readingCPU: String
    let readingMEM: String
    let readingDISK: String

    func share(for metric: OriginMetric) -> Float {
        switch metric {
        case .cpu: shareCPU
        case .memory: shareMEM
        case .disk: shareDISK
        }
    }

    func reading(for metric: OriginMetric) -> String {
        switch metric {
        case .cpu: readingCPU
        case .memory: readingMEM
        case .disk: readingDISK
        }
    }
}

private struct UnifyChildRow: Sendable {
    let pid: Int32
    let name: String
    let subtitle: String
    let isCulprit: Bool
    let isMCP: Bool
    let shareCPU: Float
    let shareMEM: Float
    let shareDISK: Float
    let readingCPU: String
    let readingMEM: String
    let readingDISK: String
    let route: String
    let agentTag: String?

    func share(for metric: OriginMetric) -> Float {
        switch metric {
        case .cpu: shareCPU
        case .memory: shareMEM
        case .disk: shareDISK
        }
    }

    func reading(for metric: OriginMetric) -> String {
        switch metric {
        case .cpu: readingCPU
        case .memory: readingMEM
        case .disk: readingDISK
        }
    }
}

private struct UnifyOrphanRow: Sendable {
    let pid: Int32
    let name: String
    let subtitle: String
    let heat: Double
    let memReading: String
    let cpuReading: String
}

private struct UnifyStrikerRow: Sendable {
    let pid: Int32
    let name: String
    let originTag: String
    let isAgentOwned: Bool
    let valueCPU: Double
    let valueMEM: Double
    let valueDISK: Double

    func value(for metric: OriginMetric) -> Double {
        switch metric {
        case .cpu: valueCPU
        case .memory: valueMEM
        case .disk: valueDISK
        }
    }

    func formatted(for metric: OriginMetric) -> String {
        switch metric {
        case .cpu:
            return String(format: "%.0f%%", valueCPU)
        case .memory:
            return valueMEM >= 1024 ? String(format: "%.1f GB", valueMEM / 1024.0) : String(format: "%.0f MB", valueMEM)
        case .disk:
            return String(format: "%.1f MB/s", valueDISK)
        }
    }
}

private enum UnifySampleData {
    static let groups: [UnifyGroupRow] = [
        .init(id: "시스템", name: "시스템", subtitle: "launchd · 커널", isAgent: false,
              shareCPU: 0.24, shareMEM: 0.86, shareDISK: 0.32,
              readingCPU: "32.0%", readingMEM: "23.0 GB", readingDISK: "14.2 MB/s"),
        .init(id: "기타", name: "기타", subtitle: "394개 · 백그라운드", isAgent: false,
              shareCPU: 0.34, shareMEM: 0.78, shareDISK: 0.45,
              readingCPU: "48.2%", readingMEM: "20.8 GB", readingDISK: "28.5 MB/s"),
        .init(id: "에이전트", name: "에이전트", subtitle: "4개 · Claude 등", isAgent: true,
              shareCPU: 0.92, shareMEM: 0.38, shareDISK: 0.82,
              readingCPU: "285%", readingMEM: "5.2 GB", readingDISK: "182 MB/s"),
        .init(id: "호스트 앱", name: "호스트 앱", subtitle: "3개 · iTerm2 등", isAgent: false,
              shareCPU: 0.16, shareMEM: 0.18, shareDISK: 0.14,
              readingCPU: "18.2%", readingMEM: "909 MB", readingDISK: "1.8 MB/s"),
        .init(id: "+2 그룹", name: "+2 그룹", subtitle: "도구 · 시뮬레이터", isAgent: false,
              shareCPU: 0.08, shareMEM: 0.11, shareDISK: 0.06,
              readingCPU: "8.1%", readingMEM: "412 MB", readingDISK: "82 KB/s")
    ]

    static let agentChildren: [UnifyChildRow] = [
        .init(pid: 4821, name: "node", subtitle: "PID 4821 · 원인", isCulprit: true, isMCP: false,
              shareCPU: 0.90, shareMEM: 0.56, shareDISK: 0.34,
              readingCPU: "138.7%", readingMEM: "1.3 GB", readingDISK: "2.3 MB/s",
              route: "iTerm2 ▸ zsh ▸ claude ▸ node", agentTag: "Claude Code"),
        .init(pid: 4120, name: "codex", subtitle: "PID 4120 · 42분", isCulprit: false, isMCP: false,
              shareCPU: 0.86, shareMEM: 0.62, shareDISK: 0.78,
              readingCPU: "136.2%", readingMEM: "2.1 GB", readingDISK: "64 MB/s",
              route: "iTerm2 ▸ zsh ▸ codex", agentTag: "Codex"),
        .init(pid: 4710, name: "claude", subtitle: "PID 4710 · 1시간", isCulprit: false, isMCP: false,
              shareCPU: 0.28, shareMEM: 0.42, shareDISK: 0.14,
              readingCPU: "9.8%", readingMEM: "1.1 GB", readingDISK: "1.2 MB/s",
              route: "iTerm2 ▸ zsh ▸ claude", agentTag: "Claude Code"),
        .init(pid: 4902, name: "esbuild", subtitle: "PID 4902 · 12분", isCulprit: false, isMCP: false,
              shareCPU: 0.19, shareMEM: 0.20, shareDISK: 0.22,
              readingCPU: "6.2%", readingMEM: "480 MB", readingDISK: "4.6 MB/s",
              route: "iTerm2 ▸ zsh ▸ claude ▸ node ▸ esbuild", agentTag: "Claude Code"),
        .init(pid: 5014, name: "cydeck", subtitle: "PID 5014 · MCP", isCulprit: false, isMCP: true,
              shareCPU: 0.06, shareMEM: 0.08, shareDISK: 0.04,
              readingCPU: "0.4%", readingMEM: "42 MB", readingDISK: "18 KB/s",
              route: "iTerm2 ▸ zsh ▸ claude ▸ cydeck", agentTag: "Claude Code")
    ]

    static let orphans: [UnifyOrphanRow] = [
        .init(pid: 4018, name: "swift-frontend", subtitle: "PID 4018 · 42분 전", heat: 0.82, memReading: "1.8 GB", cpuReading: "CPU 62.4초"),
        .init(pid: 3912, name: "node", subtitle: "PID 3912 · 18분 전", heat: 0.52, memReading: "412 MB", cpuReading: "CPU 14.2초")
    ]

    static let strikers: [UnifyStrikerRow] = [
        .init(pid: 4821, name: "node", originTag: "Claude Code", isAgentOwned: true, valueCPU: 148, valueMEM: 1331, valueDISK: 24),
        .init(pid: 4120, name: "swift-frontend", originTag: "Codex", isAgentOwned: true, valueCPU: 96, valueMEM: 4608, valueDISK: 182),
        .init(pid: 173, name: "WindowServer", originTag: "시스템", isAgentOwned: false, valueCPU: 52, valueMEM: 1126, valueDISK: 6),
        .init(pid: 4710, name: "claude", originTag: "Claude Code", isAgentOwned: true, valueCPU: 19, valueMEM: 1080, valueDISK: 3.5),
        .init(pid: 4902, name: "esbuild", originTag: "Claude Code", isAgentOwned: true, valueCPU: 8, valueMEM: 480, valueDISK: 1.4)
    ]

    static let tickerCalls = [
        "12:33  claude-code · 느려짐 진단",
        "12:33  codex · 현재 상태",
        "12:31  claude-code · 프로세스 계보"
    ]
}

// MARK: - Root Swiftal Metal View

/// Self-contained real Swiftal Metal preview view hosting:
/// - Reference `240 pt` B2 tile bays (`Ref CPU` / `Ref MEM`)
/// - Current `328 pt` Plinth dialogs (`Before PROC` / `Before AGT` / `Before ALT`)
/// - Proposed `240 pt` Unified Cartridge Bays (`240 PROC` / `240 AGT` / `240 ALT`)
struct DEMBayUnificationView: SwiftalView {
    let store: DEMBayUnificationStore?
    private let staticOverride: DEMBayUnificationState?

    init(store: DEMBayUnificationStore) {
        self.store = store
        self.staticOverride = nil
    }

    init(state: DEMBayUnificationState) {
        self.store = nil
        self.staticOverride = state
    }

    var body: some SwiftalView {
        let preview = staticOverride ?? store?.signal.value ?? DEMBayUnificationState()
        let screen = DEMBayUnificationFixtures.screenSnapshot(for: preview.mode, language: preview.language)
        let panelState = DEMBayUnificationFixtures.panelState(for: preview, screen: screen)
        let processState = DEMBayUnificationFixtures.processState(for: preview, screen: screen)
        let collaboration = DEMBayUnificationFixtures.collaborationPresentation(options: preview.options)
        let width = Float(preview.width)
        let panelHeight = Float(preview.panelHeight)
        let totalHeight = Float(preview.totalHeight)
        let store = self.store

        let panelActions = SwiftalPanelActions(
            onToggleHistoryZone: { zone in
                Task { @MainActor in
                    store?.update { s in
                        if zone == .cpu { s.mode = .refCPU }
                        else if zone == .memory { s.mode = .refMEM }
                    }
                }
            },
            onCloseHistoryBay: {
                Task { @MainActor in
                    store?.update { $0.mode = .proposedProc }
                }
            },
            onTogglePlinth: { target in
                Task { @MainActor in
                    store?.update { s in
                        switch target {
                        case .trace: s.mode = .proposedProc
                        case .agents: s.mode = .proposedAgent
                        case .alerts: s.mode = .proposedAlert
                        }
                    }
                }
            },
            onClosePlinth: {
                Task { @MainActor in
                    store?.update { $0.mode = .refCPU }
                }
            }
        )

        return L10n.withLocale(preview.language.rawValue) {
            ZStack(alignment: .topLeading) {
                if preview.mode.isProposed {
                    proposedScreen(preview: preview, panelState: panelState, processState: processState,
                                   collaboration: collaboration, actions: panelActions,
                                   width: width, panelHeight: panelHeight)
                } else {
                    SwiftalMainPanelView(state: panelState, actions: panelActions, streams: .init(screen),
                                         processes: SwiftalProcessController(processState))
                        .frame(width: width, height: panelHeight)
                }

                if preview.showModeBar {
                    modeSwitcherBar(preview: preview, width: width)
                        .padding(EdgeInsets(top: panelHeight, leading: 0))
                }
            }
            .frame(width: width, height: totalHeight, alignment: .topLeading)
        }
    }

    // MARK: - Proposed 240 pt Unified Screen Composition

    private func proposedScreen(preview: DEMBayUnificationState,
                                panelState: SwiftalPanelState,
                                processState: SwiftalProcessPanelState,
                                collaboration: CollaborationPresentation,
                                actions: SwiftalPanelActions,
                                width: Float,
                                panelHeight: Float) -> AnySwiftalView {
        let boardLeading = (width - HistoryBoard.size.width) / 2
        let railLeading = (width - HistoryPlinth.railWidth) / 2
        let bayLeading = (width - BayGeo.bayWidth) / 2
        let bayTopY = HistoryPlinth.boardTop + BayGeo.bayTop
        let bayHeight = panelHeight - bayTopY - 8

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            // 1. Real HistoryBoardView (B1 + B2 watch face, identical X/Y placement as production!)
            HistoryBoardView(state: panelState, actions: actions)
                .padding(EdgeInsets(top: HistoryPlinth.boardTop, leading: boardLeading))

            // 2. Real HistoryKeyRail (PROC | AGENT | ALERT depressed key + DEMCollaboration closed-rail flanks!)
            HistoryKeyRail(panel: panelState, process: processState, collaboration: collaboration,
                           onSelect: actions.onTogglePlinth)
                .padding(EdgeInsets(top: HistoryPlinth.boardTop + HistoryPlinth.railTop, leading: railLeading))

            // 3. Unified 240 pt Mechanical Cartridge Bay (exact ±0 px X/Y parity with HistoryProcessBayView!)
            unifiedBay(preview: preview, collaboration: collaboration, bayHeight: bayHeight)
                .padding(EdgeInsets(top: bayTopY - 6, leading: bayLeading))
        }.frame(width: width, height: panelHeight, alignment: .topLeading))
    }

    private func unifiedBay(preview: DEMBayUnificationState,
                            collaboration: CollaborationPresentation,
                            bayHeight: Float) -> AnySwiftalView {
        switch preview.mode {
        case .proposedProc:
            return procUnifiedBay(preview: preview, bayHeight: bayHeight)
        case .proposedAgent:
            return agentUnifiedBay(preview: preview, collaboration: collaboration, bayHeight: bayHeight)
        case .proposedAlert:
            return alertUnifiedBay(preview: preview, bayHeight: bayHeight)
        default:
            return AnySwiftalView(EmptyView())
        }
    }

    // MARK: - Proposed 01/02/03: PROC 240 pt Drill-Down & Leftovers Cartridge Rack

    private func procUnifiedBay(preview: DEMBayUnificationState, bayHeight: Float) -> AnySwiftalView {
        let bayW = BayGeo.bayWidth
        let totalH = bayHeight + 6
        let topPad: Float = 6 // room for coupling struts from key rail (y = 0...6)
        let contrast = preview.options.increaseContrast
        let lowPower = preview.options.lowPower
        let metric = preview.metric
        let drilled = preview.drilledGroup
        let showLeftovers = preview.showLeftovers
        let selectedPID = preview.selectedChildPID
        let activeOrphans = UnifySampleData.orphans.filter { !preview.terminatedOrphanPIDs.contains($0.pid) }
        let store = self.store

        let hL = Rect2D(x: 0, y: topPad, width: BayGeo.leftWingWidth, height: BayGeo.headerHeight)
        let hC = Rect2D(x: BayGeo.leftWingWidth, y: topPad, width: BayGeo.centerCoreWidth, height: BayGeo.headerHeight)
        let hR = Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: topPad, width: BayGeo.rightWingWidth, height: BayGeo.headerHeight)
        let firstRowY = topPad + BayGeo.headerHeight + BayGeo.headerGap

        // Compute row rects (Row 0 expands by 26 pt when a child row is selected for inline trace inspection).
        var rowY: [Float] = []
        var rowH: [Float] = []
        var cursor = firstRowY
        for i in 0..<BayGeo.rowCount {
            let expanded = !showLeftovers && drilled != nil && i < UnifySampleData.agentChildren.count
                && UnifySampleData.agentChildren[i].pid == selectedPID
            let h = BayGeo.rowHeight + (expanded ? DEMBayUnificationState.inlineTraceStripHeight : 0)
            rowY.append(cursor)
            rowH.append(h)
            cursor += h + BayGeo.rowGap
        }
        let lastBottom = (rowY.last ?? firstRowY) + (rowH.last ?? BayGeo.rowHeight)

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: bayW, height: totalH)) { f, out in
                var local = PrimitiveEmitter(bounds: Rect2D(width: bayW, height: totalH))
                L10n.withLocale(preview.language.rawValue) {
                // Coupling rails & active PROC key latch (key center in bay-local coords: 120 - 71 = 49 pt)
                Self.drawBayCoupling(&local, activeKeyLocalX: 49, topY: topPad, lastBottom: lastBottom, contrast: contrast)

                // Header Left: 3-detent brass gear-shift gate (CPU · MEM · DISK)
                Self.drawMetricShiftGate(&local, rect: hL, activeMetric: metric, contrast: contrast)

                // Header Center: gear + PROC/back-up latch + integrated `남은 N` drop-tray lever
                Self.drawChassisPlate(&local, hC, rim: contrast ? F.ivory : (showLeftovers ? F.verdigrisBright : F.brassBright), contrast: contrast)
                Self.drawHingeKnuckles(&local, x: hC.x, midY: hC.midY, height: hC.height - 8, contrast: contrast)
                Self.drawHingeKnuckles(&local, x: hC.maxX, midY: hC.midY, height: hC.height - 8, contrast: contrast)
                let gearCenter = Point2D(x: hC.x + 12.5, y: hC.midY)
                let gearColor: ColorRGBA = showLeftovers ? F.verdigrisBright : (drilled != nil ? F.rustBright : F.amberWarm)
                Self.drawMiniGear(&local, center: gearCenter, radius: 7.6, teeth: 10, color: gearColor, contrast: contrast)
                F.jewel(&local, at: gearCenter, radius: 1.75)

                if let group = drilled, !showLeftovers {
                    // Drilled-down back-up latch `▴ 에이전트`
                    let backRect = Rect2D(x: hC.x + 23, y: hC.y + 3.4, width: 72.5, height: 13.0)
                    Self.drawMachinedButton(&local, title: "▴ \(group)", in: backRect, metal: F.brassBright, down: false, contrast: contrast, fontSize: 6.9)
                    let subWell = Rect2D(x: hC.x + 23, y: hC.y + 17.8, width: 72.5, height: 8.4)
                    local.roundedRect(subWell, fill: F.rivetShadow, cornerRadius: 1.0)
                    let subText = "하위 5 프로세스 · \(metric.tag)순"
                    local.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(subText, font: F.instrumentFont(5.6, weight: .medium), maxWidth: subWell.width - 4),
                                       frame: Rect2D(x: subWell.x + 2, y: subWell.y, width: subWell.width - 4, height: subWell.height),
                                       font: F.instrumentFont(5.6, weight: .medium), color: contrast ? F.ivory : F.parchment, alignment: .leading, lineLimit: 1))
                } else {
                    // Top-level or Leftovers header: PROC plaque + integrated `남은 N` drop-tray lever
                    local.plinthPlate("PROC", Rect2D(x: hC.x + 23, y: hC.y + 4.0, width: 31, height: 11.2),
                                      alignment: .leading, metal: showLeftovers ? F.brass : F.brassBright, contrast: contrast, lowPower: lowPower)
                    let orphanRect = Rect2D(x: hC.x + 56, y: hC.y + 3.4, width: 39.5, height: 12.6)
                    let orphanMetal: ColorRGBA = showLeftovers ? F.verdigrisBright : (activeOrphans.isEmpty ? F.brass : F.rustBright)
                    Self.drawMachinedButton(&local, title: "남은 \(activeOrphans.count)", in: orphanRect, metal: orphanMetal,
                                            down: showLeftovers, contrast: contrast, fontSize: 6.4, flag: !activeOrphans.isEmpty)
                    let subWell = Rect2D(x: hC.x + 23, y: hC.y + 17.8, width: 72.5, height: 8.4)
                    local.roundedRect(subWell, fill: F.rivetShadow, cornerRadius: 1.0)
                    let subText = showLeftovers ? "종료된 세션 · \(activeOrphans.count)개" : "상위 5 그룹 · \(metric.tag)순"
                    local.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(subText, font: F.instrumentFont(5.6, weight: .medium), maxWidth: subWell.width - 4),
                                       frame: Rect2D(x: subWell.x + 2, y: subWell.y, width: subWell.width - 4, height: subWell.height),
                                       font: F.instrumentFont(5.6, weight: .medium),
                                       color: contrast ? F.ivory : (showLeftovers ? F.rustBright : F.parchment), alignment: .leading, lineLimit: 1))
                }

                // Header Right: exact production copper `수납` release latch!
                HistoryProcessBayMechanisms.drawHeaderRight(&local, rect: hR, focused: false, contrast: contrast)

                // 5 Cartridge Rows
                for i in 0..<BayGeo.rowCount {
                    let y = rowY[i]
                    let h = rowH[i]
                    let rL = Rect2D(x: 0, y: y, width: BayGeo.leftWingWidth, height: BayGeo.rowHeight)
                    let rC = Rect2D(x: BayGeo.leftWingWidth, y: y, width: BayGeo.centerCoreWidth, height: BayGeo.rowHeight)
                    let rR = Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: y, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)

                    if showLeftovers {
                        if i < activeOrphans.count {
                            let orphan = activeOrphans[i]
                            Self.drawRowLeft(&local, rect: rL, badge: "!", badgeRing: F.rustBright,
                                             title: orphan.name, subtitle: orphan.subtitle, subtitleColor: F.amberWarm,
                                             chevron: false, selected: false, empty: false, contrast: contrast)
                            Self.drawCutHookCenter(&local, rect: rC, active: true, heat: orphan.heat,
                                                   memText: orphan.memReading, cpuText: orphan.cpuReading, contrast: contrast)
                            Self.drawChassisPlate(&local, rR, rim: contrast ? F.ivory : F.rustRed, contrast: contrast)
                            let quitBtn = Rect2D(x: rR.x + 4.0, y: rR.y + 5.5, width: rR.width - 8.0, height: rR.height - 11.0)
                            Self.drawMachinedButton(&local, title: "종료", in: quitBtn, metal: F.rustBright, down: false, contrast: contrast, fontSize: 7.1, rivetLeft: true)
                        } else {
                            Self.drawRowLeft(&local, rect: rL, badge: "\(i + 1)", badgeRing: F.brassDark,
                                             title: "—", subtitle: "", subtitleColor: F.parchment,
                                             chevron: false, selected: false, empty: true, contrast: contrast)
                            Self.drawCutHookCenter(&local, rect: rC, active: false, heat: 0, memText: "", cpuText: "", contrast: contrast)
                            Self.drawOdometerRight(&local, rect: rR, text: "—", hot: false, accentRim: nil, empty: true, contrast: contrast)
                        }
                    } else if drilled != nil {
                        let ch = UnifySampleData.agentChildren[i]
                        let isSelected = ch.pid == selectedPID
                        let share = ch.share(for: metric)
                        let hot = share >= 0.78
                        if isSelected {
                            // Unified expanded cartridge holding main 3-column row + tucked 26 pt inline inspection strip!
                            let full = Rect2D(x: 0, y: y, width: bayW, height: h)
                            Self.drawChassisPlate(&local, full, rim: contrast ? F.ivory : F.amberWarm, contrast: contrast)
                        }
                        Self.drawRowLeft(&local, rect: rL, badge: "\(i + 1)",
                                         badgeRing: ch.isCulprit ? F.rustBright : (hot ? F.amber : F.brass),
                                         title: ch.name, subtitle: ch.subtitle,
                                         subtitleColor: ch.isCulprit ? F.rustBright : (ch.isMCP ? F.verdigrisBright : F.parchment),
                                         chevron: false, selected: isSelected, empty: false, contrast: contrast)
                        Self.drawBeamScaleCenter(&local, rect: rC, fraction: share, heat: Double(share), selected: isSelected, contrast: contrast)
                        Self.drawOdometerRight(&local, rect: rR, text: ch.reading(for: metric), hot: hot,
                                               accentRim: isSelected ? F.amberWarm : nil, empty: false, contrast: contrast)

                        if isSelected {
                            Self.drawInlineTraceStrip(&local, y: y + BayGeo.rowHeight, width: bayW,
                                                      height: DEMBayUnificationState.inlineTraceStripHeight,
                                                      child: ch, contrast: contrast, lowPower: lowPower)
                        }
                    } else {
                        let group = UnifySampleData.groups[i]
                        let share = group.share(for: metric)
                        let hot = share >= 0.78
                        Self.drawRowLeft(&local, rect: rL, badge: "\(i + 1)",
                                         badgeRing: hot ? F.amber : (group.isAgent ? F.verdigrisBright : F.brass),
                                         title: group.name, subtitle: group.subtitle,
                                         subtitleColor: group.isAgent ? F.verdigrisBright : F.parchment,
                                         chevron: true, selected: false, empty: false, contrast: contrast)
                        Self.drawBeamScaleCenter(&local, rect: rC, fraction: share, heat: Double(share), selected: false, contrast: contrast)
                        Self.drawOdometerRight(&local, rect: rR, text: group.reading(for: metric), hot: hot,
                                               accentRim: nil, empty: false, contrast: contrast)
                    }
                }
                }
                out.emitTranslated(local, dx: f.x, dy: f.y)
            }.frame(width: bayW, height: totalH)

            // Interactive hit targets for Header Left metric gate (CPU / MEM / DISK)
            OriginMetric.allCases.enumerated().map { idx, m in
                let keyW = (hL.width - 10) / 3
                let kx = hL.x + 5 + Float(idx) * keyW
                return hitZone(id: "unify.proc.metric.\(m.rawValue)", label: m.tag,
                               rect: Rect2D(x: kx, y: hL.y + 4, width: keyW, height: hL.height - 8)) {
                    Task { @MainActor in store?.update { $0.metric = m } }
                }
            }

            // Interactive hit target for Header Center (Back-up latch or Leftovers toggle)
            if drilled != nil && !showLeftovers {
                hitZone(id: "unify.proc.back", label: "상위 그룹으로 복귀",
                        rect: Rect2D(x: hC.x + 22, y: hC.y + 2, width: 74, height: 16)) {
                    Task { @MainActor in
                        store?.update { s in s.drilledGroup = nil; s.selectedChildPID = nil }
                    }
                }
            } else {
                hitZone(id: "unify.proc.leftovers", label: "남은 프로세스 보기",
                        rect: Rect2D(x: hC.x + 54, y: hC.y + 2, width: 42, height: 16)) {
                    Task { @MainActor in
                        store?.update { s in s.showLeftovers.toggle(); s.selectedChildPID = nil }
                    }
                }
            }

            // Interactive hit target for Header Right `수납`
            hitZone(id: "unify.proc.stow", label: L10n.text("bay.stow"), rect: hR) {
                Task { @MainActor in store?.update { $0.mode = .refCPU } }
            }

            // Interactive hit targets for the 5 rows
            (0..<BayGeo.rowCount).map { i in
                let y = rowY[i]
                if showLeftovers {
                    if i < activeOrphans.count {
                        let orphan = activeOrphans[i]
                        return hitZone(id: "unify.proc.orphan.quit.\(orphan.pid)", label: "\(orphan.name) 종료",
                                       rect: Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: y, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)) {
                            Task { @MainActor in store?.update { $0.terminatedOrphanPIDs.insert(orphan.pid) } }
                        }
                    }
                    return AnySwiftalView(EmptyView())
                } else if drilled != nil {
                    let ch = UnifySampleData.agentChildren[i]
                    return AnySwiftalView(ZStack(alignment: .topLeading) {
                        hitZone(id: "unify.proc.child.\(ch.pid)", label: ch.name,
                                rect: Rect2D(x: 0, y: y, width: bayW, height: BayGeo.rowHeight)) {
                            Task { @MainActor in
                                store?.update { s in
                                    s.selectedChildPID = (s.selectedChildPID == ch.pid) ? nil : ch.pid
                                }
                            }
                        }
                        if ch.pid == selectedPID && ch.agentTag != nil {
                            hitZone(id: "unify.proc.child.jumpAgent", label: "AGENT로 이동",
                                    rect: Rect2D(x: bayW - 58, y: y + BayGeo.rowHeight + 1, width: 54, height: 12)) {
                                Task { @MainActor in store?.update { $0.mode = .proposedAgent } }
                            }
                        }
                    }.frame(width: bayW, height: totalH, alignment: .topLeading))
                } else {
                    let group = UnifySampleData.groups[i]
                    return hitZone(id: "unify.proc.group.\(i)", label: "\(group.name) 펼치기",
                                   rect: Rect2D(x: 0, y: y, width: bayW, height: BayGeo.rowHeight)) {
                        Task { @MainActor in
                            store?.update { s in
                                s.drilledGroup = group.name
                                s.metric = .cpu
                                s.selectedChildPID = UnifySampleData.agentChildren.first?.pid
                            }
                        }
                    }
                }
            }
        }.frame(width: bayW, height: totalH, alignment: .topLeading))
    }

    // MARK: - Proposed 04: AGENT 240 pt Clutch & DEMCollaboration Cartridge Rack

    private func agentUnifiedBay(preview: DEMBayUnificationState,
                                 collaboration: CollaborationPresentation,
                                 bayHeight: Float) -> AnySwiftalView {
        let bayW = BayGeo.bayWidth
        let totalH = bayHeight + 6
        let topPad: Float = 6
        let contrast = preview.options.increaseContrast
        let lowPower = preview.options.lowPower
        let store = self.store

        let hL = Rect2D(x: 0, y: topPad, width: BayGeo.leftWingWidth, height: BayGeo.headerHeight)
        let hC = Rect2D(x: BayGeo.leftWingWidth, y: topPad, width: BayGeo.centerCoreWidth, height: BayGeo.headerHeight)
        let hR = Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: topPad, width: BayGeo.rightWingWidth, height: BayGeo.headerHeight)
        let firstRowY = topPad + BayGeo.headerHeight + BayGeo.headerGap
        let rowsBottom = firstRowY + Float(BayGeo.rowCount) * BayGeo.rowHeight + Float(BayGeo.rowCount - 1) * BayGeo.rowGap
        let tickerRect = Rect2D(x: 0, y: rowsBottom + BayGeo.rowGap, width: bayW, height: DEMBayUnificationState.agentTickerHeight)
        let lastBottom = preview.showTicker ? tickerRect.maxY : rowsBottom

        struct AgentSpec {
            let target: AgentTarget
            let status: String
            let statusColor: ColorRGBA
            let clutch: HistoryClutch.Coupling
            let collab: CollaborationLinkHealth
            let drift: Bool
            let peers: Int
            let heat: Double
            let pulse: Bool
            let rightOdo: String?
            let rightAction: (String, ColorRGBA)?
        }

        let codexFixed = preview.repairedCodex
        let agConnected = preview.connectedPreviewTargets.contains(.antigravity)
        let specs: [AgentSpec] = [
            .init(target: .claudeCode, status: "연결 · 1", statusColor: F.verdigrisBright,
                  clutch: .engaged, collab: .healthy, drift: false, peers: 1, heat: 0.85, pulse: true,
                  rightOdo: "148%", rightAction: nil),
            .init(target: .codex, status: codexFixed ? "연결 · 1" : "경로 변경",
                  statusColor: codexFixed ? F.verdigrisBright : F.amber,
                  clutch: codexFixed ? .engaged : .offset, collab: codexFixed ? .healthy : .unverified,
                  drift: !codexFixed, peers: 1, heat: 0.72, pulse: false,
                  rightOdo: codexFixed ? "136%" : nil, rightAction: codexFixed ? nil : ("복구", F.verdigrisBright)),
            .init(target: .antigravity, status: agConnected ? "연결 · 0" : "미연결",
                  statusColor: agConnected ? F.verdigrisBright : F.parchment,
                  clutch: agConnected ? .engaged : .open, collab: agConnected ? .connected : .idle,
                  drift: false, peers: 0, heat: 0, pulse: false,
                  rightOdo: nil, rightAction: agConnected ? ("해제", F.copper) : ("연결", F.verdigrisBright)),
            .init(target: .claudeDesktop, status: "충돌", statusColor: F.rustBright,
                  clutch: .blocked, collab: .degradedFault, drift: false, peers: 0, heat: 0, pulse: false,
                  rightOdo: nil, rightAction: ("교체", F.amberWarm)),
            .init(target: .cursor, status: "확인 필요", statusColor: F.rustBright,
                  clutch: .covered, collab: .checking, drift: false, peers: 0, heat: 0, pulse: false,
                  rightOdo: nil, rightAction: ("재확인", F.brassBright))
        ]

        let wormX = hC.x + 10.5
        let tickerCall = UnifySampleData.tickerCalls[preview.tickerIndex % UnifySampleData.tickerCalls.count]

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: bayW, height: totalH)) { f, out in
                var local = PrimitiveEmitter(bounds: Rect2D(width: bayW, height: totalH))
                L10n.withLocale(preview.language.rawValue) {
                // Coupling struts (AGENT key center in bay-local coords = 120 pt)
                Self.drawBayCoupling(&local, activeKeyLocalX: bayW / 2, topY: topPad, lastBottom: lastBottom, contrast: contrast)

                // Continuous vertical worm shaft spanning from Header Center crown gear through all 5 rows
                F.rod(&local, Point2D(x: wormX, y: hC.midY), Point2D(x: wormX, y: rowsBottom - 3), gauge: 5.0, shadows: !contrast && !lowPower)

                // Header Left: `MCP 링크` / `세션 2개` dark recessed plaque
                Self.drawChassisPlate(&local, hL, rim: contrast ? F.ivory : F.brass, contrast: contrast)
                let lPlaque = Rect2D(x: hL.x + 3.5, y: hL.y + 3.2, width: hL.width - 7.0, height: hL.height - 6.4)
                local.chamferRect(lPlaque.expanded(0.45), cut: 1.8, fill: F.rivetShadow)
                local.chamferRect(lPlaque, cut: 1.5, fill: F.rivetShadow, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
                local.emit(TextRun(text: "MCP 링크", frame: Rect2D(x: lPlaque.x + 3.5, y: lPlaque.y + 1.5, width: lPlaque.width - 7, height: 11),
                                   font: F.labelFont(7.2, weight: .bold), color: F.ivory, alignment: .leading, lineLimit: 1))
                local.emit(TextRun(text: "세션 2개 · 정상", frame: Rect2D(x: lPlaque.x + 3.5, y: lPlaque.y + 12.8, width: lPlaque.width - 7, height: 9),
                                   font: F.instrumentFont(5.9, weight: .medium), color: contrast ? F.ivory : F.verdigrisBright, alignment: .leading, lineLimit: 1))

                // Header Center: crown bevel gear + AGENT plaque + real DEMCollaboration horological detent gauge
                Self.drawChassisPlate(&local, hC, rim: contrast ? F.ivory : F.brassBright, contrast: contrast)
                Self.drawHingeKnuckles(&local, x: hC.x, midY: hC.midY, height: hC.height - 8, contrast: contrast)
                Self.drawHingeKnuckles(&local, x: hC.maxX, midY: hC.midY, height: hC.height - 8, contrast: contrast)
                F.rod(&local, Point2D(x: wormX, y: hC.midY + 1), Point2D(x: wormX, y: hC.maxY + BayGeo.headerGap + 1), gauge: 4.4, shadows: false)
                let crownC = Point2D(x: wormX, y: hC.midY - 1.5)
                Self.drawMiniGear(&local, center: crownC, radius: 6.2, teeth: 9, color: F.brassBright, contrast: contrast)
                F.jewel(&local, at: crownC, radius: 1.45)
                local.plinthPlate("AGENT", Rect2D(x: hC.x + 20.5, y: hC.y + 4.0, width: 38, height: 11.2),
                                  alignment: .leading, metal: F.verdigrisBright, contrast: contrast, lowPower: lowPower)
                let headerGauge = Rect2D(x: hC.x + 61.5, y: hC.y + 4.8, width: 33.5, height: 9.6)
                DEMCollaboration.drawLinkHardware(&local, in: headerGauge, health: .healthy, hasDrift: !codexFixed,
                                                  peerCount: 2, contrast: contrast)
                let cSub = Rect2D(x: hC.x + 20.5, y: hC.y + 17.8, width: 74.5, height: 8.4)
                local.roundedRect(cSub, fill: F.rivetShadow, cornerRadius: 1.0)
                let cSubText = codexFixed ? "연동 중 · 2 클라이언트" : "CLI 불일치 1 · 연동 중"
                local.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(cSubText, font: F.instrumentFont(5.5, weight: .medium), maxWidth: cSub.width - 4),
                                   frame: Rect2D(x: cSub.x + 2, y: cSub.y, width: cSub.width - 4, height: cSub.height),
                                   font: F.instrumentFont(5.5, weight: .medium), color: contrast ? F.ivory : (codexFixed ? F.parchment : F.amber),
                                   alignment: .leading, lineLimit: 1))

                // Header Right: exact production copper `수납` latch
                HistoryProcessBayMechanisms.drawHeaderRight(&local, rect: hR, focused: false, contrast: contrast)

                // Turned brass worm-shaft collar bushing at Header Center exit
                let topCollar = Rect2D(x: wormX - 4.2, y: hC.maxY - 2.4, width: 8.4, height: 3.0)
                local.chamferRect(topCollar.expanded(0.35), cut: 0.7, fill: F.rivetShadow)
                local.chamferRect(topCollar, cut: 0.6, fill: contrast ? F.ivory : F.brass,
                                  gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))

                // 5 Client Cartridge Rows
                for (i, spec) in specs.enumerated() {
                    let y = firstRowY + Float(i) * BayGeo.rowPitch
                    let rL = Rect2D(x: 0, y: y, width: BayGeo.leftWingWidth, height: BayGeo.rowHeight)
                    let rC = Rect2D(x: BayGeo.leftWingWidth, y: y, width: BayGeo.centerCoreWidth, height: BayGeo.rowHeight)
                    let rR = Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: y, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)

                    // Left Wing: client name + crisp 1-line compact status code (ZERO multi-line prose!)
                    Self.drawChassisPlate(&local, rL, rim: contrast ? F.ivory : (spec.clutch == .engaged ? F.verdigrisBright.opacity(0.75) : F.brassDark), contrast: contrast)
                    let plate = Rect2D(x: rL.x + 3.8, y: rL.y + 3.2, width: rL.width - 7.6, height: rL.height - 6.4)
                    local.roundedRect(plate.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
                    local.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8, border: contrast ? F.ivory.opacity(0.8) : F.brassDark, borderWidth: 0.75)
                    let stud = Point2D(x: plate.x + 4.0, y: plate.y + 6.9)
                    local.circle(.disk(stud, 1.6), fill: F.rivetShadow)
                    local.circle(.disk(stud, 1.05), fill: contrast ? F.ivory : spec.statusColor)
                    let nameFont = F.labelFont(7.0, weight: .semibold)
                    let nameBox = Rect2D(x: plate.x + 8.8, y: plate.y + 1.5, width: plate.width - 11.2, height: 11.0)
                    local.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(spec.target.displayName, font: nameFont, maxWidth: nameBox.width),
                                       frame: nameBox, font: nameFont, color: F.ivory, alignment: .leading, lineLimit: 1))
                    let stFont = F.instrumentFont(5.7, weight: .medium)
                    let stBox = Rect2D(x: plate.x + 8.8, y: plate.y + 13.0, width: plate.width - 11.2, height: 9.0)
                    local.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(spec.status, font: stFont, maxWidth: stBox.width),
                                       frame: stBox, font: stFont, color: contrast ? F.ivory : spec.statusColor, alignment: .leading, lineLimit: 1))

                    // Center Core: vertical worm shaft + dog-clutch + real DEMCollaboration horological detent gauge
                    Self.drawAgentClutchCenter(&local, rect: rC, wormX: wormX, coupling: spec.clutch,
                                               collabHealth: spec.collab, hasDrift: spec.drift, peers: spec.peers,
                                               heat: spec.heat, showPulse: spec.pulse && !lowPower && !contrast,
                                               contrast: contrast, lowPower: lowPower)

                    // Right Wing: ONE single control or odometer per row — NEVER stacked 2-button walls!
                    if let odo = spec.rightOdo {
                        Self.drawOdometerRight(&local, rect: rR, text: odo, hot: true, accentRim: F.verdigrisBright, empty: false, contrast: contrast)
                    } else if let (label, metal) = spec.rightAction {
                        Self.drawChassisPlate(&local, rR, rim: contrast ? F.ivory : F.brassDark, contrast: contrast)
                        let btn = Rect2D(x: rR.x + 4.0, y: rR.y + 5.5, width: rR.width - 8.0, height: rR.height - 11.0)
                        Self.drawMachinedButton(&local, title: label, in: btn, metal: metal, down: false, contrast: contrast, fontSize: 7.0)
                    }
                }

                // Bottom pillow-block bearing cap closing worm shaft on Row 4
                let capBlock = Rect2D(x: wormX - 4.4, y: rowsBottom - 3.6, width: 8.8, height: 3.4)
                local.chamferRect(capBlock.expanded(0.4), cut: 0.9, fill: F.rivetShadow)
                local.chamferRect(capBlock, cut: 0.7, fill: contrast ? F.ivory : F.castIron, border: contrast ? F.rivetShadow : F.brass, borderWidth: 0.65)

                // Conditional Bottom Slim Aged-Paper Teleprinter Tape Cartridge (240 x 22 pt)
                if preview.showTicker {
                    Self.drawTeleprinterCartridge(&local, rect: tickerRect, text: tickerCall,
                                                  showPulse: !lowPower && !contrast, contrast: contrast)
                }
                }
                out.emitTranslated(local, dx: f.x, dy: f.y)
            }.frame(width: bayW, height: totalH)

            // Header Right `수납`
            hitZone(id: "unify.agent.stow", label: L10n.text("bay.stow"), rect: hR) {
                Task { @MainActor in store?.update { $0.mode = .refCPU } }
            }

            // Row 0 odometer -> trace Claude Code in PROC
            hitZone(id: "unify.agent.row.0.action", label: "Claude Code 추적",
                    rect: Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: firstRowY, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)) {
                Task { @MainActor in
                    store?.update { s in
                        s.mode = .proposedProc
                        s.metric = .cpu
                        s.showLeftovers = false
                        s.drilledGroup = "에이전트"
                        s.selectedChildPID = 4821
                    }
                }
            }

            // Row 1 Codex primary `복구` lever
            hitZone(id: "unify.agent.row.1.action", label: "Codex 복구",
                    rect: Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: firstRowY + BayGeo.rowPitch, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)) {
                Task { @MainActor in store?.update { $0.repairedCodex.toggle() } }
            }

            // Row 2 Antigravity `연결` / `해제` lever
            hitZone(id: "unify.agent.row.2.action", label: "Antigravity 연결",
                    rect: Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: firstRowY + 2 * BayGeo.rowPitch, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)) {
                Task { @MainActor in
                    store?.update { s in
                        if s.connectedPreviewTargets.contains(.antigravity) {
                            s.connectedPreviewTargets.remove(.antigravity)
                        } else {
                            s.connectedPreviewTargets.insert(.antigravity)
                        }
                    }
                }
            }

            // Bottom ticker tap -> cycle calls
            if preview.showTicker {
                hitZone(id: "unify.agent.ticker", label: "최근 호출 다음 항목", rect: tickerRect) {
                    Task { @MainActor in store?.update { $0.tickerIndex += 1 } }
                }
            }
        }.frame(width: bayW, height: totalH, alignment: .topLeading))
    }

    // MARK: - Proposed 05: ALERT 240 pt Threshold Dial + 5-Row Striker Cartridge Rack

    private func alertUnifiedBay(preview: DEMBayUnificationState, bayHeight: Float) -> AnySwiftalView {
        let bayW = BayGeo.bayWidth
        let totalH = bayHeight + 6
        let topPad: Float = 6
        let contrast = preview.options.increaseContrast
        let lowPower = preview.options.lowPower
        let metric: OriginMetric = (preview.metric == .cpu || preview.metric == .memory || preview.metric == .disk) ? preview.metric : .cpu
        let threshold: Double = switch metric {
        case .cpu: preview.alertThreshold
        case .memory: 2048
        case .disk: 32
        }
        let thresholdText: String = switch metric {
        case .cpu: String(format: "%.0f%%", threshold)
        case .memory: "2 GB"
        case .disk: "32 MB/s"
        }
        let armed = preview.alertArmed
        let overCount = UnifySampleData.strikers.count(where: { $0.value(for: metric) >= threshold })
        let ringing = armed && overCount > 0
        let store = self.store

        let hL = Rect2D(x: 0, y: topPad, width: BayGeo.leftWingWidth, height: BayGeo.headerHeight)
        let hC = Rect2D(x: BayGeo.leftWingWidth, y: topPad, width: BayGeo.centerCoreWidth, height: BayGeo.headerHeight)
        let hR = Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: topPad, width: BayGeo.rightWingWidth, height: BayGeo.headerHeight)
        let firstRowY = topPad + BayGeo.headerHeight + BayGeo.headerGap
        let lastBottom = firstRowY + 6 * BayGeo.rowHeight + 5 * BayGeo.rowGap

        // Exact shared X coordinate linking Row 1 lead-screw vernier nut & Rows 2–6 vertical golden threshold wire (±0 px!)
        let scaleLeft = BayGeo.leftWingWidth + 8.5
        let scaleRight = BayGeo.leftWingWidth + BayGeo.centerCoreWidth - 8.5
        let scaleSpan = scaleRight - scaleLeft
        let thresholdX = scaleLeft + HistoryStopBar.place(threshold, metric) * scaleSpan

        let tRowY = firstRowY
        let tL = Rect2D(x: 0, y: tRowY, width: BayGeo.leftWingWidth, height: BayGeo.rowHeight)
        let tC = Rect2D(x: BayGeo.leftWingWidth, y: tRowY, width: BayGeo.centerCoreWidth, height: BayGeo.rowHeight)
        let tR = Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: tRowY, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: bayW, height: totalH)) { f, out in
                var local = PrimitiveEmitter(bounds: Rect2D(width: bayW, height: totalH))
                L10n.withLocale(preview.language.rawValue) {
                // Coupling struts (ALERT key center in bay-local coords: 120 + 71 = 191 pt)
                Self.drawBayCoupling(&local, activeKeyLocalX: 191, topY: topPad, lastBottom: lastBottom, contrast: contrast)

                // Header Left: 3-detent brass gear-shift gate (CPU · MEM · DISK)
                Self.drawMetricShiftGate(&local, rect: hL, activeMetric: metric, contrast: contrast)

                // Header Center: miniature brass alarm bell escapement + ALERT plaque
                Self.drawChassisPlate(&local, hC, rim: contrast ? F.ivory : (ringing ? F.amberWarm : F.brass), contrast: contrast)
                Self.drawHingeKnuckles(&local, x: hC.x, midY: hC.midY, height: hC.height - 8, contrast: contrast)
                Self.drawHingeKnuckles(&local, x: hC.maxX, midY: hC.midY, height: hC.height - 8, contrast: contrast)
                Self.drawMiniBell(&local, center: Point2D(x: hC.x + 16.5, y: hC.midY), ringing: ringing, armed: armed, contrast: contrast)
                local.plinthPlate("ALERT", Rect2D(x: hC.x + 33.5, y: hC.y + 4.0, width: 42, height: 11.2),
                                  alignment: .leading, metal: ringing ? F.rustBright : F.brass, contrast: contrast, lowPower: lowPower)
                let subWell = Rect2D(x: hC.x + 33.5, y: hC.y + 17.8, width: 61.5, height: 8.4)
                local.roundedRect(subWell, fill: F.rivetShadow, cornerRadius: 1.0)
                let statusText = !armed ? "경보 꺼짐" : (overCount > 0 ? "초과 \(overCount)건 · 작동 중" : "정상 · 감시 중")
                local.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(statusText, font: F.instrumentFont(5.5, weight: .medium), maxWidth: subWell.width - 4),
                                   frame: Rect2D(x: subWell.x + 2, y: subWell.y, width: subWell.width - 4, height: subWell.height),
                                   font: F.instrumentFont(5.5, weight: .medium),
                                   color: contrast ? F.ivory : (ringing ? F.amber : F.parchment), alignment: .leading, lineLimit: 1))

                // Header Right: exact production copper `수납` latch
                HistoryProcessBayMechanisms.drawHeaderRight(&local, rect: hR, focused: false, contrast: contrast)

                // Row 1 — Threshold Control Cartridge
                Self.drawChassisPlate(&local, tL, rim: contrast ? F.ivory : F.amberWarm, contrast: contrast)
                let tPlaque = Rect2D(x: tL.x + 3.8, y: tL.y + 3.2, width: tL.width - 7.6, height: tL.height - 6.4)
                local.roundedRect(tPlaque.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
                local.roundedRect(tPlaque, fill: F.rivetShadow, cornerRadius: 1.8, border: contrast ? F.ivory : F.brass, borderWidth: 0.75)
                local.emit(TextRun(text: "경보 기준", frame: Rect2D(x: tPlaque.x + 4, y: tPlaque.y + 1.5, width: tPlaque.width - 8, height: 11),
                                   font: F.labelFont(7.2, weight: .bold), color: F.ivory, alignment: .leading, lineLimit: 1))
                local.emit(TextRun(text: "도달 시 알림", frame: Rect2D(x: tPlaque.x + 4, y: tPlaque.y + 13.0, width: tPlaque.width - 8, height: 9),
                                   font: F.instrumentFont(5.6, weight: .medium), color: contrast ? F.ivory : F.parchment, alignment: .leading, lineLimit: 1))

                // Row 1 Center: calibrated log scale ticks + threaded brass lead-screw
                Self.drawChassisPlate(&local, tC, rim: contrast ? F.ivory : F.amberWarm, contrast: contrast)
                Self.drawHingeKnuckles(&local, x: tC.x, midY: tC.midY, height: tC.height - 8, contrast: contrast)
                Self.drawHingeKnuckles(&local, x: tC.maxX, midY: tC.midY, height: tC.height - 8, contrast: contrast)
                let tBay = Rect2D(x: tC.x + 3.5, y: tC.y + 3.0, width: tC.width - 7.0, height: tC.height - 6.0)
                local.roundedRect(tBay.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
                local.roundedRect(tBay, fill: F.rivetShadow, cornerRadius: 1.8, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.85,
                                  gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.22))

                let tickY = tBay.y + 11.4
                for step in 0...16 {
                    let tx = scaleLeft + scaleSpan * Float(step) / 16
                    local.line(from: Point2D(x: tx, y: tickY), to: Point2D(x: tx, y: tickY - 1.6),
                               color: F.parchment.opacity(0.45), width: 0.45, glow: 0)
                }
                let marks = Array(HistoryStopBar.marks(metric).prefix(4))
                for mark in marks {
                    let mx = scaleLeft + HistoryStopBar.place(mark.value, metric) * scaleSpan
                    local.line(from: Point2D(x: mx, y: tickY), to: Point2D(x: mx, y: tickY - 3.0), color: F.parchment, width: 0.75, glow: 0)
                    local.emit(TextRun(text: mark.text, frame: Rect2D(x: mx - 12, y: tBay.y + 0.8, width: 24, height: 7.5),
                                       font: F.instrumentFont(5.2, weight: .bold), color: F.parchment, alignment: .center, lineLimit: 1))
                }
                let screwY = tBay.y + 18.2
                F.rod(&local, Point2D(x: scaleLeft - 2, y: screwY), Point2D(x: scaleRight + 2, y: screwY), gauge: 3.8, shadows: false)
                var sp = scaleLeft - 1
                while sp < scaleRight + 1 {
                    local.line(from: Point2D(x: sp, y: screwY + 1.6), to: Point2D(x: sp + 1.4, y: screwY - 1.6),
                               color: F.rivetShadow.opacity(0.65), width: 0.65, glow: 0)
                    sp += 3.2
                }
                for kx in [scaleLeft - 2.8, scaleRight + 2.8] {
                    let knob = Rect2D(x: kx - 1.6, y: screwY - 3.6, width: 3.2, height: 7.2)
                    local.roundedRect(knob.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.8)
                    local.roundedRect(knob, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.6,
                                      gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))
                }

                // Row 1 Right: `85%` mini odometer + compact `O | I` armed toggle switch
                Self.drawChassisPlate(&local, tR, rim: contrast ? F.ivory : F.amberWarm, contrast: contrast)
                local.plinthCounter(thresholdText, Rect2D(x: tR.x + 4.5, y: tR.y + 3.4, width: tR.width - 9.0, height: 10.0),
                                    contrast ? F.ivory : F.amber, alignment: .center, fills: true, contrast: contrast)
                Self.drawCompactSwitch(&local, rect: Rect2D(x: tR.x + 6.5, y: tR.y + 15.6, width: tR.width - 13.0, height: 11.0),
                                       on: armed, contrast: contrast)

                // Rows 2–6 — Top-5 Process Striker Cartridges
                for (i, s) in UnifySampleData.strikers.enumerated() {
                    let y = firstRowY + Float(i + 1) * BayGeo.rowPitch
                    let rL = Rect2D(x: 0, y: y, width: BayGeo.leftWingWidth, height: BayGeo.rowHeight)
                    let rC = Rect2D(x: BayGeo.leftWingWidth, y: y, width: BayGeo.centerCoreWidth, height: BayGeo.rowHeight)
                    let rR = Rect2D(x: BayGeo.leftWingWidth + BayGeo.centerCoreWidth, y: y, width: BayGeo.rightWingWidth, height: BayGeo.rowHeight)
                    let val = s.value(for: metric)
                    let isOver = armed && val >= threshold
                    let reach = max(4.0, HistoryStopBar.place(val, metric) * scaleSpan)
                    let heat = min(1.0, Double(reach / scaleSpan))

                    Self.drawRowLeft(&local, rect: rL, badge: isOver ? "!" : "\(i + 1)",
                                     badgeRing: isOver ? F.rustBright : F.brass,
                                     title: s.name, subtitle: s.originTag,
                                     subtitleColor: s.isAgentOwned ? F.verdigrisBright : F.parchment,
                                     chevron: false, selected: isOver, empty: false, contrast: contrast)

                    Self.drawChassisPlate(&local, rC, rim: contrast ? F.ivory : (isOver ? F.rustBright : F.brass), contrast: contrast)
                    Self.drawHingeKnuckles(&local, x: rC.x, midY: rC.midY, height: rC.height - 8, contrast: contrast)
                    Self.drawHingeKnuckles(&local, x: rC.maxX, midY: rC.midY, height: rC.height - 8, contrast: contrast)

                    let bay = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: rC.height - 6.0)
                    let bayTint = isOver && !contrast ? F.mix(F.sootCharcoal, F.rustRed, 0.24) : F.sootCharcoal
                    local.roundedRect(bay.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
                    local.roundedRect(bay, fill: contrast ? F.rivetShadow : bayTint, cornerRadius: 1.8,
                                      border: contrast ? F.ivory : (isOver ? F.rustRed : F.brassDark), borderWidth: 0.85,
                                      gradient: contrast ? nil : F.hollow(bayTint, 0.18))

                    let rodY = bay.midY + 1.0
                    local.line(from: Point2D(x: scaleLeft, y: rodY), to: Point2D(x: scaleRight, y: rodY),
                               color: F.castIron.opacity(0.75), width: 1.4, glow: 0)
                    for mark in marks {
                        let mx = scaleLeft + HistoryStopBar.place(mark.value, metric) * scaleSpan
                        local.line(from: Point2D(x: mx, y: bay.y + 1.2), to: Point2D(x: mx, y: bay.y + 3.4),
                                   color: F.brassDark.opacity(0.65), width: 0.55, glow: 0)
                    }

                    // Horizontal brass/ember striker rod
                    let rodColor = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: isOver ? max(0.76, heat) : max(0.44, heat), highContrast: contrast)
                    let rodBar = Rect2D(x: scaleLeft, y: rodY - 2.6, width: reach, height: 5.2)
                    local.roundedRect(rodBar.expanded(0.5), fill: F.rivetShadow, cornerRadius: 1.0)
                    local.roundedRect(rodBar, fill: rodColor, cornerRadius: 0.8)
                    if !contrast {
                        local.roundedRect(Rect2D(x: rodBar.x, y: rodBar.y + 0.7, width: rodBar.width, height: 1.1),
                                          fill: F.mix(rodColor, F.ivory, 0.55), cornerRadius: 0.4)
                        local.roundedRect(Rect2D(x: rodBar.x, y: rodBar.maxY - 1.3, width: rodBar.width, height: 1.3),
                                          fill: F.mix(rodColor, F.rivetShadow, 0.5), cornerRadius: 0.4)
                    }
                    // Striker tip
                    let tipX = scaleLeft + reach
                    let tipColor = contrast ? F.ivory : (isOver ? F.rustBright : F.ivory)
                    let tipBlock = Rect2D(x: tipX - 3.2, y: rodY - 4.8, width: 4.4, height: 9.6)
                    for (grow, ink) in [(Float(1.1), F.rivetShadow), (0, tipColor)] {
                        local.path([Point2D(x: tipX + 0.4, y: rodY - 3.4), Point2D(x: tipX + 3.8, y: rodY), Point2D(x: tipX + 0.4, y: rodY + 3.4)],
                                   color: ink, width: 2.0 + grow)
                    }
                    local.roundedRect(tipBlock.expanded(0.5), fill: F.rivetShadow, cornerRadius: 1.0)
                    local.roundedRect(tipBlock, fill: tipColor, cornerRadius: 0.8,
                                      gradient: contrast ? nil : F.lit(tipColor, 0.30, 0.35))

                    Self.drawOdometerRight(&local, rect: rR, text: s.formatted(for: metric), hot: isOver,
                                           accentRim: isOver ? F.rustBright : nil, empty: false, contrast: contrast)
                }

                // ONE CONTINUOUS VERTICAL GOLDEN THRESHOLD NOTCH WIRE aligned ±0 px to Row 1's sliding vernier nut!
                let wireColor = contrast ? F.ivory : (armed ? F.amber : F.mix(F.parchment, F.castIron, 0.45))
                let wireBar = Rect2D(x: thresholdX - 1.25, y: screwY, width: 2.5, height: lastBottom - 2.5 - screwY)
                local.roundedRect(wireBar.expanded(0.5), fill: F.rivetShadow, cornerRadius: 0.9)
                local.roundedRect(wireBar, fill: wireColor, cornerRadius: 0.7,
                                  gradient: contrast ? nil : F.lit(wireColor, 0.30, 0.25))

                // Row 1 sliding brass vernier nut mounted directly over the wire top
                let nut = Rect2D(x: thresholdX - 4.8, y: screwY - 4.2, width: 9.6, height: 8.4)
                local.roundedRect(nut.expanded(0.55), fill: F.rivetShadow, cornerRadius: 1.3)
                local.roundedRect(nut, fill: contrast ? F.ivory : F.brassBright, cornerRadius: 1.1,
                                  border: contrast ? F.rivetShadow : F.amber, borderWidth: 0.55,
                                  gradient: contrast ? nil : F.lit(F.brassBright, 0.42, 0.40))
                local.line(from: Point2D(x: thresholdX, y: nut.y + 1.0), to: Point2D(x: thresholdX, y: nut.maxY - 1.0),
                           color: F.rivetShadow, width: 0.85, glow: 0)
                local.line(from: Point2D(x: thresholdX, y: nut.y - 0.5), to: Point2D(x: thresholdX, y: tickY - 1.2),
                           color: wireColor, width: 1.1, glow: 0)

                // Per-row semaphore trip flags / upright pawls mounted along the vertical wire
                for (i, s) in UnifySampleData.strikers.enumerated() {
                    let y = firstRowY + Float(i + 1) * BayGeo.rowPitch
                    let rodY = y + BayGeo.rowHeight / 2 + 1.0
                    let isOver = armed && s.value(for: metric) >= threshold
                    let hinge = Point2D(x: thresholdX, y: rodY - 7.4)
                    if isOver {
                        let tip = Point2D(x: thresholdX + 10.2, y: rodY - 8.2)
                        local.line(from: hinge, to: tip, color: F.rivetShadow, width: 3.6, glow: 0)
                        local.line(from: hinge, to: tip, color: F.rustBright, width: 2.2, glow: 0)
                        let blade = Rect2D(x: thresholdX + 4.4, y: rodY - 11.4, width: 7.0, height: 4.4)
                        local.chamferRect(blade.expanded(0.4), cut: 0.8, fill: F.rivetShadow)
                        local.chamferRect(blade, cut: 0.6, fill: F.rustBright, border: contrast ? F.ivory : F.amber, borderWidth: 0.5)
                    } else {
                        let tip = Point2D(x: thresholdX, y: rodY + 2.8)
                        local.line(from: hinge, to: tip, color: F.rivetShadow, width: 3.2, glow: 0)
                        local.line(from: hinge, to: tip, color: wireColor, width: 1.9, glow: 0)
                    }
                    F.jewel(&local, at: hinge, radius: 1.1)
                }
                }
                out.emitTranslated(local, dx: f.x, dy: f.y)
            }.frame(width: bayW, height: totalH)

            // Header Left metric gate
            OriginMetric.allCases.enumerated().map { idx, m in
                let keyW = (hL.width - 10) / 3
                let kx = hL.x + 5 + Float(idx) * keyW
                return hitZone(id: "unify.alert.metric.\(m.rawValue)", label: m.tag,
                               rect: Rect2D(x: kx, y: hL.y + 4, width: keyW, height: hL.height - 8)) {
                    Task { @MainActor in store?.update { $0.metric = m } }
                }
            }

            // Header Right `수납`
            hitZone(id: "unify.alert.stow", label: L10n.text("bay.stow"), rect: hR) {
                Task { @MainActor in store?.update { $0.mode = .refCPU } }
            }

            // Row 1 lead-screw left/right adjustment hit zones
            hitZone(id: "unify.alert.decrease", label: "경보 기준 낮추기",
                    rect: Rect2D(x: tC.x + 4, y: tC.y + 4, width: tC.width / 2 - 4, height: tC.height - 8)) {
                Task { @MainActor in
                    store?.update { s in s.alertThreshold = max(25, s.alertThreshold - 15) }
                }
            }
            hitZone(id: "unify.alert.increase", label: "경보 기준 높이기",
                    rect: Rect2D(x: tC.midX, y: tC.y + 4, width: tC.width / 2 - 4, height: tC.height - 8)) {
                Task { @MainActor in
                    store?.update { s in s.alertThreshold = min(400, s.alertThreshold + 15) }
                }
            }

            // Row 1 Right armed toggle switch
            hitZone(id: "unify.alert.toggle", label: "도달 시 알림 전환",
                    rect: Rect2D(x: tR.x + 4, y: tR.y + 14, width: tR.width - 8, height: 15)) {
                Task { @MainActor in store?.update { $0.alertArmed.toggle() } }
            }

            // Exceeding striker rows jump straight to PROC trace!
            UnifySampleData.strikers.enumerated().map { i, s in
                let y = firstRowY + Float(i + 1) * BayGeo.rowPitch
                return hitZone(id: "unify.alert.row.\(i)", label: "\(s.name) PROC에서 추적",
                               rect: Rect2D(x: 0, y: y, width: bayW, height: BayGeo.rowHeight)) {
                    Task { @MainActor in
                        store?.update { st in
                            st.mode = .proposedProc
                            st.metric = .cpu
                            st.showLeftovers = false
                            st.drilledGroup = "에이전트"
                            st.selectedChildPID = s.pid == 4821 || s.pid == 4120 ? s.pid : 4821
                        }
                    }
                }
            }
        }.frame(width: bayW, height: totalH, alignment: .topLeading))
    }

    // MARK: - In-Surface Interactive Mode Switcher Bar

    private func modeSwitcherBar(preview: DEMBayUnificationState, width: Float) -> AnySwiftalView {
        let barH = DEMBayUnificationState.modeBarHeight
        let contrast = preview.options.increaseContrast
        let store = self.store
        let row1: [DEMBayUnificationState.Mode] = [.refCPU, .refMEM, .beforeProc, .beforeAgent, .beforeAlert]
        let row2: [DEMBayUnificationState.Mode] = [.proposedProc, .proposedAgent, .proposedAlert]

        func buttonRect(row: Int, index: Int, count: Int) -> Rect2D {
            let pad: Float = 8, gap: Float = 4
            let w = (width - pad * 2 - gap * Float(count - 1)) / Float(count)
            let y: Float = row == 0 ? 6 : 28
            return Rect2D(x: pad + Float(index) * (w + gap), y: y, width: w, height: 18)
        }

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: width, height: barH)) { f, out in
                var local = PrimitiveEmitter(bounds: Rect2D(width: width, height: barH))
                local.roundedRect(Rect2D(x: 4, y: 2, width: width - 8, height: barH - 4),
                                  fill: F.sootCharcoal, cornerRadius: 4,
                                  border: contrast ? F.ivory : F.brassDark, borderWidth: 0.8)
                for (i, m) in row1.enumerated() {
                    let r = buttonRect(row: 0, index: i, count: row1.count)
                    Self.drawMachinedButton(&local, title: m.shortTitle, in: r,
                                            metal: preview.mode == m ? F.amberWarm : F.brass,
                                            down: preview.mode == m, contrast: contrast, fontSize: 6.4)
                }
                for (i, m) in row2.enumerated() {
                    let r = buttonRect(row: 1, index: i, count: row2.count)
                    Self.drawMachinedButton(&local, title: m.shortTitle, in: r,
                                            metal: preview.mode == m ? F.verdigrisBright : F.copper,
                                            down: preview.mode == m, contrast: contrast, fontSize: 6.8)
                }
                out.emitTranslated(local, dx: f.x, dy: f.y)
            }.frame(width: width, height: barH)

            row1.enumerated().map { i, m in
                hitZone(id: "unify.mode.\(m.rawValue)", label: m.shortTitle, rect: buttonRect(row: 0, index: i, count: row1.count)) {
                    Task { @MainActor in store?.update { $0.mode = m } }
                }
            }
            row2.enumerated().map { i, m in
                hitZone(id: "unify.mode.\(m.rawValue)", label: m.shortTitle, rect: buttonRect(row: 1, index: i, count: row2.count)) {
                    Task { @MainActor in
                        store?.update { s in
                            s.mode = m
                            if m == .proposedAlert { s.metric = .cpu }
                        }
                    }
                }
            }
        }.frame(width: width, height: barH, alignment: .topLeading))
    }

    // MARK: - Interactive Hit Helper

    private func hitZone(id: String, label: String, rect: Rect2D, action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        AnySwiftalView(Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }
            .frame(width: rect.width, height: rect.height)
            .onTap(action)
            .focusable(id: id, action: action)
            .cursor(.pointingHand)
            .accessibility(identifier: id, label: label, role: .button)
            .padding(EdgeInsets(top: rect.y, leading: rect.x)))
    }

    // MARK: - Shared Foundry Drawing Primitives (1:1 Parity with HistoryProcessBayMechanisms)

    private static func drawChassisPlate(_ out: inout PrimitiveEmitter, _ rect: Rect2D, rim: ColorRGBA, contrast: Bool) {
        let base = contrast ? F.rivetShadow : F.castIron
        out.chamferRect(rect.expanded(0.6), cut: 2.2, fill: F.rivetShadow)
        out.chamferRect(rect, cut: 1.9, fill: base,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75,
                        gradient: contrast ? nil : F.lit(base, 0.28, 0.50))
        let inner = rect.expanded(-1.1)
        out.chamferRect(inner, cut: 1.3, fill: contrast ? F.rivetShadow : F.sootCharcoal, border: rim, borderWidth: 0.8)
        if !contrast {
            out.line(from: Point2D(x: rect.x + 2.2, y: rect.y + 0.45), to: Point2D(x: rect.maxX - 2.2, y: rect.y + 0.45),
                     color: F.brassBright.opacity(0.55), width: 0.55, glow: 0)
        }
    }

    private static func drawHingeKnuckles(_ out: inout PrimitiveEmitter, x: Float, midY: Float, height: Float, contrast: Bool) {
        let half = height * 0.34
        for dy in [-half, half] {
            let barrel = Rect2D(x: x - 1.7, y: midY + dy - 2.8, width: 3.4, height: 5.6)
            out.roundedRect(barrel.expanded(0.45), fill: F.rivetShadow, cornerRadius: 1.1)
            out.roundedRect(barrel, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.85,
                            gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))
            if !contrast {
                out.line(from: Point2D(x: x - 1.2, y: midY + dy), to: Point2D(x: x + 1.2, y: midY + dy),
                         color: F.rivetShadow.opacity(0.75), width: 0.6, glow: 0)
            }
        }
    }

    private static func drawMiniGear(_ out: inout PrimitiveEmitter, center: Point2D, radius r: Float,
                                     teeth: Int, color: ColorRGBA, contrast: Bool) {
        out.circle(.disk(center, r + 0.5), fill: F.rivetShadow)
        for i in 0..<teeth {
            let a = Float(i) * 2 * .pi / Float(teeth) + 0.2
            out.line(from: .polar(center, r - 1.8, a), to: .polar(center, r + 0.2, a),
                     color: contrast ? F.ivory : color, width: 1.2, glow: 0)
        }
        for i in 0..<4 {
            let a = Float(i) * .pi / 2 + 0.2
            out.line(from: center, to: .polar(center, r - 2.2, a), color: contrast ? F.ivory : color, width: 0.9, glow: 0)
        }
        out.circle(.disk(center, r - 1.4), fill: contrast ? F.sootCharcoal : color, ringWidth: max(1.1, r * 0.24))
    }

    private static func drawBayCoupling(_ out: inout PrimitiveEmitter, activeKeyLocalX: Float, topY: Float,
                                        lastBottom: Float, contrast: Bool) {
        // Vertical twin guide rails behind Center Core matching HistoryProcessBayMechanisms.drawRowRailSegment
        for rx in [BayGeo.leftWingWidth + 12, BayGeo.leftWingWidth + BayGeo.centerCoreWidth - 12] {
            F.girder(&out, Point2D(x: rx, y: 0), Point2D(x: rx, y: lastBottom + 1.5), width: 2.6)
        }
        // Coaxial shaft pass-through collar at center of board/bay (x = 120)
        let cx = BayGeo.bayWidth / 2
        F.rod(&out, Point2D(x: cx, y: 1.5), Point2D(x: cx, y: topY + 1.5), gauge: 2.8, shadows: false)
        let flange = Rect2D(x: cx - 7.5, y: topY - 1.2, width: 15.0, height: 2.6)
        out.roundedRect(flange.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.7)
        out.roundedRect(flange, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.5,
                        gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))

        // Direct coupling latch receiver under the depressed PROC/AGENT/ALERT key
        let latch = Rect2D(x: activeKeyLocalX - 11.5, y: 1.5, width: 23.0, height: topY - 0.5)
        out.roundedRect(latch.expanded(0.45), fill: F.rivetShadow, cornerRadius: 0.9)
        out.roundedRect(latch, fill: contrast ? F.ivory : F.castIron, cornerRadius: 0.6,
                        border: contrast ? F.ivory : F.amberWarm, borderWidth: 0.75)
        if !contrast {
            out.line(from: Point2D(x: latch.x + 2, y: latch.y + 1.1), to: Point2D(x: latch.maxX - 2, y: latch.y + 1.1),
                     color: F.amber.opacity(0.85), width: 0.85, glow: 0)
        }
    }

    private static func drawMachinedButton(_ out: inout PrimitiveEmitter, title: String, in rect: Rect2D,
                                           metal: ColorRGBA, down: Bool, contrast: Bool, fontSize: Float,
                                           flag: Bool = false, rivetLeft: Bool = false) {
        let tone = F.machinedTone(for: metal, down: down, enabled: true)
        out.chamferRect(rect.expanded(0.4), cut: 2.0, fill: F.rivetShadow,
                        border: contrast ? F.ivory.opacity(0.7) : (down ? tone.rim.opacity(0.85) : F.brassDark.opacity(0.65)),
                        borderWidth: 0.6)
        let face = down
            ? Rect2D(x: rect.x + 0.7, y: rect.y + 1.0, width: rect.width - 1.4, height: rect.height - 1.5)
            : Rect2D(x: rect.x + 0.5, y: rect.y + 0.4, width: rect.width - 1.0, height: rect.height - 1.3)
        if contrast {
            out.chamferRect(face, cut: 1.4, fill: down ? F.ivory : F.rivetShadow, border: F.ivory, borderWidth: 0.85)
        } else {
            out.chamferRect(face, cut: 1.4, fill: tone.bottom, border: tone.rim, borderWidth: down ? 0.95 : 0.75,
                            gradient: LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: F.lightAngle))
            if down {
                out.line(from: Point2D(x: face.x + 1.4, y: face.maxY - 0.45), to: Point2D(x: face.maxX - 1.4, y: face.maxY - 0.45),
                         color: tone.accent.opacity(0.9), width: 0.75, glow: 0)
            } else {
                out.line(from: Point2D(x: face.x + 1.4, y: face.y + 0.4), to: Point2D(x: face.maxX - 1.4, y: face.y + 0.4),
                         color: tone.highlight, width: 0.55, glow: 0)
            }
            if rivetLeft {
                F.rivet(&out, at: Point2D(x: face.x + 4.0, y: face.midY), radius: 1.0, cap: F.brassBright)
            }
        }
        let ink = contrast ? (down ? F.rivetShadow : F.ivory) : tone.ink
        let textLead: Float = rivetLeft && !contrast ? 7.0 : 1.2
        let box = Rect2D(x: face.x + textLead, y: face.y, width: face.width - textLead - 1.2, height: face.height)
        out.plinthText(title, box, size: fontSize, least: 5.5, ink, alignment: .center, bold: true)
        if flag {
            let dot = Point2D(x: face.maxX - 3.0, y: face.y + 2.8)
            out.circle(.disk(dot, 1.5), fill: F.rivetShadow)
            out.circle(.disk(dot, 1.05), fill: contrast ? F.ivory : F.rustBright)
        }
    }

    private static func drawMetricShiftGate(_ out: inout PrimitiveEmitter, rect: Rect2D, activeMetric: OriginMetric, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brass, contrast: contrast)
        let gate = Rect2D(x: rect.x + 3.5, y: rect.y + 4.2, width: rect.width - 7.0, height: rect.height - 8.4)
        out.chamferRect(gate.expanded(0.4), cut: 2.0, fill: F.rivetShadow)
        out.chamferRect(gate, cut: 1.7, fill: F.rivetShadow, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
        let pad: Float = 1.6, gap: Float = 1.2
        let keyW = (gate.width - pad * 2 - gap * 2) / 3
        for (i, metric) in OriginMetric.allCases.enumerated() {
            let kx = gate.x + pad + Float(i) * (keyW + gap)
            let kr = Rect2D(x: kx, y: gate.y + 2.6, width: keyW, height: gate.height - 4.0)
            let active = metric == activeMetric
            out.circle(.disk(Point2D(x: kr.midX, y: gate.y + 1.1), active ? 1.05 : 0.7),
                       fill: active ? (contrast ? F.ivory : F.verdigrisBright) : F.brassDark)
            drawMachinedButton(&out, title: metric.tag, in: kr, metal: active ? F.verdigrisBright : F.brass,
                               down: active, contrast: contrast, fontSize: 6.1)
        }
    }

    private static func drawRowLeft(_ out: inout PrimitiveEmitter, rect: Rect2D, badge: String, badgeRing: ColorRGBA,
                                    title: String, subtitle: String, subtitleColor: ColorRGBA,
                                    chevron: Bool, selected: Bool, empty: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : (selected ? F.rustBright : F.brassDark), contrast: contrast)
        let badgeC = Point2D(x: rect.x + 10.5, y: rect.midY)
        out.circle(.disk(badgeC, 6.2), fill: F.rivetShadow)
        out.circle(.disk(badgeC, 5.4), fill: contrast ? F.sootCharcoal : F.castIron,
                   gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.5))
        out.circle(.disk(badgeC, 5.4), fill: contrast ? F.ivory : badgeRing, ringWidth: 0.95)
        out.emit(TextRun(text: badge, frame: Rect2D(x: badgeC.x - 5, y: badgeC.y - 4.5, width: 10, height: 9),
                         font: F.instrumentFont(6.4, weight: .bold),
                         color: empty ? F.parchment.opacity(0.45) : F.ivory, alignment: .center, lineLimit: 1))

        let plate = Rect2D(x: rect.x + 19.0, y: rect.y + 3.2, width: rect.width - 22.8, height: rect.height - 6.4)
        out.roundedRect(plate.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
        out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8,
                        border: contrast ? F.ivory.opacity(0.8) : (selected ? F.amberWarm : F.brassDark),
                        borderWidth: selected ? 0.85 : 0.75)

        let chevW: Float = chevron ? 7.5 : 0
        let nameFont = F.labelFont(7.1, weight: .semibold)
        let nameBox = Rect2D(x: plate.x + 3.0, y: plate.y + 1.5, width: plate.width - 6.0 - chevW, height: 11.0)
        out.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(title, font: nameFont, maxWidth: nameBox.width),
                         frame: nameBox, font: nameFont,
                         color: empty ? F.parchment.opacity(0.45) : F.ivory, alignment: .leading, lineLimit: 1))
        if !empty {
            let subFont = F.instrumentFont(5.5, weight: .medium)
            let subBox = Rect2D(x: plate.x + 3.0, y: plate.y + 13.0, width: plate.width - 6.0, height: 9.0)
            out.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(subtitle, font: subFont, maxWidth: subBox.width),
                             frame: subBox, font: subFont, color: contrast ? F.ivory : subtitleColor, alignment: .leading, lineLimit: 1))
        }
        if chevron {
            let chevBox = Rect2D(x: plate.maxX - 8.5, y: plate.y + 1.5, width: 7.5, height: 11.0)
            out.emit(TextRun(text: "▸", frame: chevBox, font: F.instrumentFont(6.6, weight: .bold),
                             color: contrast ? F.ivory : F.brassBright, alignment: .center, lineLimit: 1))
        }
    }

    private static func drawOdometerRight(_ out: inout PrimitiveEmitter, rect: Rect2D, text: String,
                                          hot: Bool, accentRim: ColorRGBA?, empty: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : (accentRim ?? F.brassDark), contrast: contrast)
        let win = Rect2D(x: rect.x + 3.8, y: rect.y + 6.5, width: rect.width - 7.6, height: rect.height - 13.0)
        let bezelColor = contrast ? F.ivory : (accentRim ?? F.brass)
        out.roundedRect(win.expanded(1.1), fill: F.rivetShadow, cornerRadius: 2.0)
        out.roundedRect(win.expanded(0.6), fill: bezelColor, cornerRadius: 1.6,
                        gradient: contrast ? nil : F.lit(bezelColor, 0.3, 0.45))
        out.roundedRect(win, fill: F.rivetShadow, cornerRadius: 1.0)
        if !contrast {
            out.roundedRect(Rect2D(x: win.x + 0.4, y: win.y + 0.25, width: win.width - 0.8, height: 2.0),
                            fill: ColorRGBA.black.opacity(0.68), cornerRadius: 0.5)
            out.roundedRect(Rect2D(x: win.x + 0.4, y: win.maxY - 2.1, width: win.width - 0.8, height: 1.9),
                            fill: ColorRGBA.black.opacity(0.58), cornerRadius: 0.5)
            for rx: Float in [rect.x + 6.5, rect.maxX - 6.5] {
                F.rivet(&out, at: Point2D(x: rx, y: rect.y + 3.4), radius: 0.7, cap: F.brassDark)
                F.rivet(&out, at: Point2D(x: rx, y: rect.maxY - 3.4), radius: 0.7, cap: F.brassDark)
            }
        }
        var font = F.instrumentFont(6.9, weight: .bold)
        while font.size > 5.5, CoreTextMeasurer.shared.measure(text, font: font).width > win.width - 3.0 {
            font.size -= 0.25
        }
        let fitted = HistoryProcessBayMechanisms.fitText(text, font: font, maxWidth: win.width - 3.0)
        if !empty {
            let measured = CoreTextMeasurer.shared.measure(fitted, font: font).width
            let left = win.midX - measured / 2, cell = measured / Float(max(1, fitted.count))
            for (idx, ch) in fitted.enumerated().dropFirst() where ch.isNumber {
                let dx = left + cell * Float(idx)
                out.line(from: Point2D(x: dx, y: win.y + 1.2), to: Point2D(x: dx, y: win.maxY - 1.2),
                         color: F.brassDark.opacity(0.45), width: 0.45, glow: 0)
            }
        }
        let ink: ColorRGBA = empty ? F.parchment.opacity(0.45) : (contrast ? F.ivory : (hot ? F.amber : F.ivory))
        out.emit(TextRun(text: fitted, frame: Rect2D(x: win.x + 1.5, y: win.y, width: win.width - 3.0, height: win.height),
                         font: font, color: ink, alignment: .center, lineLimit: 1))
    }

    private static func drawBeamScaleCenter(_ out: inout PrimitiveEmitter, rect: Rect2D, fraction: Float,
                                            heat: Double, selected: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : (selected ? F.amberWarm : F.brass), contrast: contrast)
        drawHingeKnuckles(&out, x: rect.x, midY: rect.midY, height: rect.height - 8, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.maxX, midY: rect.midY, height: rect.height - 8, contrast: contrast)

        let bay = Rect2D(x: rect.x + 3.5, y: rect.y + 3.0, width: rect.width - 7.0, height: rect.height - 6.0)
        out.roundedRect(bay.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
        out.roundedRect(bay, fill: F.rivetShadow, cornerRadius: 1.8, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.85,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.20))

        let left = bay.x + 7.5, right = bay.maxX - 7.5, span = right - left
        let beamY = bay.y + 6.2
        let clamped = min(1, max(0.04, fraction))
        let riderX = left + span * clamped
        let metal = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: heat, highContrast: contrast)

        // Lower calibrated brass load rack (instant share readability with zero empty background void!)
        let rack = Rect2D(x: left, y: bay.maxY - 6.4, width: span, height: 3.6)
        out.roundedRect(rack, fill: F.rivetShadow, cornerRadius: 0.8, border: contrast ? F.ivory.opacity(0.6) : F.brassDark.opacity(0.7), borderWidth: 0.5)
        let fillW = max(2.5, (rack.width - 1.0) * clamped)
        out.roundedRect(Rect2D(x: rack.x + 0.5, y: rack.y + 0.5, width: fillW, height: rack.height - 1.0),
                        fill: metal, cornerRadius: 0.5,
                        gradient: contrast ? nil : LinearGradient(startColor: F.mix(metal, F.ivory, 0.28),
                                                                  endColor: F.mix(metal, F.rivetShadow, 0.45), angleRadians: .pi / 2))
        for step in 0...5 {
            let tx = left + span * Float(step) / 5
            out.line(from: Point2D(x: tx, y: bay.y + 1.5), to: Point2D(x: tx, y: bay.y + 3.4),
                     color: step >= 4 ? (contrast ? F.ivory : F.rustBright) : F.brass.opacity(0.8), width: 0.65, glow: 0)
            out.line(from: Point2D(x: tx, y: rack.y - 0.4), to: Point2D(x: tx, y: rack.maxY + 0.4),
                     color: F.rivetShadow.opacity(0.7), width: 0.55, glow: 0)
        }

        // Left fulcrum & right stop posts
        for bx in [left - 2.2, right + 2.2] {
            let post = Rect2D(x: bx - 1.7, y: bay.y + 2.4, width: 3.4, height: bay.height - 4.8)
            out.roundedRect(post.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.8)
            out.roundedRect(post, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.6,
                            gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))
        }
        F.jewel(&out, at: Point2D(x: left - 2.2, y: beamY), radius: 1.3)
        F.rivet(&out, at: Point2D(x: right + 2.2, y: beamY), radius: 0.95, cap: F.copper)

        // Tapered horizontal balance beam subtly dipping with load
        let rightEndY = beamY + clamped * 1.6
        out.line(from: Point2D(x: left - 1, y: beamY), to: Point2D(x: right + 1, y: rightEndY), color: F.rivetShadow, width: 3.4, glow: 0)
        out.line(from: Point2D(x: left - 1, y: beamY), to: Point2D(x: right + 1, y: rightEndY), color: contrast ? F.ivory : F.brass, width: 2.0, glow: 0)
        if !contrast {
            out.line(from: Point2D(x: left - 1, y: beamY - 0.5), to: Point2D(x: right + 1, y: rightEndY - 0.5),
                     color: F.brassBright.opacity(0.8), width: 0.6, glow: 0)
        }

        // Sliding bronze yoke & hanging counter-weight bob
        let localBeamY = beamY + (rightEndY - beamY) * clamped
        let yoke = Rect2D(x: riderX - 3.0, y: localBeamY - 2.4, width: 6.0, height: 4.8)
        out.chamferRect(yoke.expanded(0.4), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(yoke, cut: 0.8, fill: contrast ? F.ivory : F.brassBright, border: F.rivetShadow, borderWidth: 0.4,
                        gradient: contrast ? nil : F.lit(F.brassBright, 0.4, 0.4))
        out.line(from: Point2D(x: riderX, y: yoke.maxY), to: Point2D(x: riderX, y: localBeamY + 5.2), color: F.rivetShadow, width: 2.2, glow: 0)
        out.line(from: Point2D(x: riderX, y: yoke.maxY), to: Point2D(x: riderX, y: localBeamY + 5.2), color: contrast ? F.ivory : F.amberWarm, width: 1.1, glow: 0)
        let wHalf: Float = 3.8 + 3.2 * clamped
        let wt = Rect2D(x: riderX - wHalf, y: localBeamY + 4.8, width: wHalf * 2, height: 7.2)
        out.chamferRect(wt.expanded(0.5), cut: 1.4, fill: F.rivetShadow)
        out.chamferRect(wt, cut: 1.2, fill: metal, border: contrast ? F.rivetShadow : F.brassBright.opacity(0.8), borderWidth: 0.55,
                        gradient: contrast ? nil : F.lit(metal, 0.38, 0.50))
        out.line(from: Point2D(x: wt.x + 1.2, y: wt.midY), to: Point2D(x: wt.maxX - 1.2, y: wt.midY),
                 color: F.rivetShadow.opacity(0.65), width: 0.65, glow: 0)
    }

    private static func drawInlineTraceStrip(_ out: inout PrimitiveEmitter, y: Float, width: Float, height: Float,
                                             child: UnifyChildRow, contrast: Bool, lowPower: Bool) {
        // Cheek brass tie-plates bolting the tucked inline inspection strip onto Row 0
        for sx: Float in [1.4, width - 5.0] {
            let tie = Rect2D(x: sx, y: y - 2.6, width: 3.6, height: 5.0)
            out.roundedRect(tie.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.7)
            out.roundedRect(tie, fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.5,
                            gradient: contrast ? nil : F.lit(F.brassBright, 0.35, 0.45))
        }
        let well = Rect2D(x: 4.0, y: y + 1.5, width: width - 8.0, height: height - 4.0)
        out.roundedRect(well.expanded(0.45), fill: F.rivetShadow, cornerRadius: 1.8)
        out.roundedRect(well, fill: F.rivetShadow, cornerRadius: 1.5, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.16))

        // Top line: lineage breadcrumb + agent jump plaque
        let routeBox = Rect2D(x: well.x + 4.5, y: well.y + 1.2, width: well.width - 58, height: 9.5)
        let routeFont = F.instrumentFont(5.7, weight: .medium)
        out.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(child.route, font: routeFont, maxWidth: routeBox.width),
                         frame: routeBox, font: routeFont, color: contrast ? F.ivory : F.parchment, alignment: .leading, lineLimit: 1))
        if let agent = child.agentTag {
            out.plinthPlate(agent, Rect2D(x: well.maxX - 51.5, y: well.y + 1.4, width: 48.0, height: 9.0),
                            alignment: .trailing, metal: F.verdigrisBright, contrast: contrast, lowPower: lowPower)
        }

        // Bottom line: CPU / MEM / DISK slotted micro-bars + tabular readouts with crisp column dividers
        let entries: [(String, Float, ColorRGBA, String)] = [
            ("CPU", child.shareCPU, F.rustBright, child.readingCPU),
            ("MEM", child.shareMEM, F.amberWarm, child.readingMEM),
            ("DISK", child.shareDISK, F.steamBright, child.readingDISK)
        ]
        let colW = (well.width - 8.0) / 3
        let barY = well.y + 11.8
        for (mi, e) in entries.enumerated() {
            let mx = well.x + 4.0 + Float(mi) * colW
            if mi > 0 {
                out.line(from: Point2D(x: mx - 1.8, y: barY + 0.6), to: Point2D(x: mx - 1.8, y: barY + 7.6),
                         color: contrast ? F.ivory.opacity(0.45) : F.brassDark.opacity(0.7), width: 0.55, glow: 0)
            }
            let lead: Float = mi > 0 ? 1.5 : 0
            out.emit(TextRun(text: e.0, frame: Rect2D(x: mx + lead, y: barY, width: 17.0, height: 8.5),
                             font: F.instrumentFont(5.2, weight: .bold), color: contrast ? F.ivory : F.brass, alignment: .leading, lineLimit: 1))
            F.slottedGauge(&out, Rect2D(x: mx + lead + 17.2, y: barY + 2.3, width: 14.5, height: 3.8),
                           fraction: e.1, fill: e.2, contrast: contrast, ticks: 3)
            let valStart = mx + lead + 33.2
            let valBox = Rect2D(x: valStart, y: barY, width: (mx + colW - 3.8) - valStart, height: 8.5)
            let valFont = F.instrumentFont(5.2, weight: .bold)
            out.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(e.3, font: valFont, maxWidth: valBox.width),
                             frame: valBox, font: valFont,
                             color: contrast ? F.ivory : (mi == 0 ? F.amber : F.ivory), alignment: .trailing, lineLimit: 1))
        }
    }

    private static func drawCutHookCenter(_ out: inout PrimitiveEmitter, rect: Rect2D, active: Bool,
                                          heat: Double, memText: String, cpuText: String, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : (active ? F.rustBright.opacity(0.85) : F.brassDark), contrast: contrast)
        drawHingeKnuckles(&out, x: rect.x, midY: rect.midY, height: rect.height - 8, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.maxX, midY: rect.midY, height: rect.height - 8, contrast: contrast)

        let bay = Rect2D(x: rect.x + 3.5, y: rect.y + 3.0, width: rect.width - 7.0, height: rect.height - 6.0)
        out.roundedRect(bay.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
        out.roundedRect(bay, fill: F.rivetShadow, cornerRadius: 1.8, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.85,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.18))

        guard active else {
            out.line(from: Point2D(x: bay.x + 8, y: bay.midY), to: Point2D(x: bay.maxX - 8, y: bay.midY),
                     color: F.castIron.opacity(0.65), width: 1.1, glow: 0)
            for rx in [bay.x + 20, bay.midX, bay.maxX - 20] {
                out.circle(.disk(Point2D(x: rx, y: bay.midY), 2.2), fill: F.rivetShadow)
                out.circle(.disk(Point2D(x: rx, y: bay.midY), 2.2), fill: F.brassDark.opacity(0.45), ringWidth: 0.7)
            }
            return
        }

        // Left: severed chain link & cut hook over unmoored bronze orphan weight
        let hookX = bay.x + 18.0
        out.roundedRect(Rect2D(x: hookX - 4.0, y: bay.y + 1.0, width: 8.0, height: 2.4), fill: contrast ? F.ivory : F.brassDark, cornerRadius: 0.6)
        out.line(from: Point2D(x: hookX, y: bay.y + 3.0), to: Point2D(x: hookX, y: bay.y + 6.5), color: HistoryMovement.steel, width: 1.5, glow: 0)
        out.line(from: Point2D(x: hookX - 3.6, y: bay.y + 8.5), to: Point2D(x: hookX, y: bay.y + 6.5), color: F.rustBright, width: 1.35, glow: 0)
        out.line(from: Point2D(x: hookX, y: bay.y + 6.5), to: Point2D(x: hookX + 3.6, y: bay.y + 8.5), color: F.rustBright, width: 1.35, glow: 0)
        out.roundedRect(Rect2D(x: bay.x + 6.5, y: bay.y + 10.0, width: 5.5, height: 3.4), fill: .clear, cornerRadius: 1.4,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 1.0)

        let metal = contrast ? F.ivory : F.mix(HistoryPhysicalLoad.temperColor(heat: heat, highContrast: false), F.rustRed, 0.35)
        let wtW: Float = 11.0 + Float(heat) * 5.0
        let wt = Rect2D(x: hookX - wtW / 2, y: bay.y + 11.2, width: wtW, height: 10.6)
        out.circle(.disk(Point2D(x: hookX, y: wt.y - 0.8), 1.8), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: hookX, y: wt.y - 0.8), 1.8), fill: metal, ringWidth: 0.9)
        out.chamferRect(wt.expanded(0.5), cut: 1.8, fill: F.rivetShadow)
        out.chamferRect(wt, cut: 1.5, fill: metal, border: contrast ? F.rivetShadow : F.rustBright.opacity(0.7), borderWidth: 0.5,
                        gradient: contrast ? nil : F.lit(metal, 0.35, 0.50))
        out.line(from: Point2D(x: wt.x + 1.5, y: wt.y + 3.5), to: Point2D(x: wt.maxX - 1.5, y: wt.y + 3.5), color: F.rivetShadow.opacity(0.6), width: 0.6, glow: 0)
        out.line(from: Point2D(x: wt.x + 1.5, y: wt.maxY - 3.2), to: Point2D(x: wt.maxX - 1.5, y: wt.maxY - 3.2), color: F.rivetShadow.opacity(0.6), width: 0.6, glow: 0)

        // Right: orphan MEM odometer + CPU seconds readout
        out.plinthCounter(memText, Rect2D(x: bay.x + 38.0, y: bay.y + 3.2, width: bay.width - 42.0, height: 10.0),
                          contrast ? F.ivory : (heat >= 0.7 ? F.amber : F.ivory), alignment: .center, fills: true, contrast: contrast)
        out.emit(TextRun(text: cpuText, frame: Rect2D(x: bay.x + 38.0, y: bay.y + 14.4, width: bay.width - 42.0, height: 8.5),
                         font: F.instrumentFont(5.6, weight: .medium), color: contrast ? F.ivory : F.parchment, alignment: .center, lineLimit: 1))
    }

    private static func drawDogHalf(_ out: inout PrimitiveEmitter, foot: Point2D, facing d: Float,
                                    metal: ColorRGBA, offset: Float, contrast: Bool) {
        let disc = Rect2D(x: min(foot.x, foot.x + d * 6.4), y: foot.y - 6.6, width: 6.4, height: 13.2)
        for i in 0..<3 {
            let top = foot.y - 6.2 + Float(i) * 4.3 + (d > 0 ? 0 : 2.1) + offset
            let h = min(2.1, foot.y + 6.6 - top)
            guard h > 0.5 else { continue }
            let tooth = Rect2D(x: d > 0 ? disc.maxX - 0.3 : disc.x - 2.9, y: top, width: 3.2, height: h)
            out.roundedRect(tooth.expanded(0.4), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 0.4)
            out.roundedRect(tooth, fill: F.mix(metal, F.ivory, 0.22), cornerRadius: 0.3)
        }
        out.roundedRect(disc.expanded(0.5), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 1.0)
        out.roundedRect(disc, fill: metal, cornerRadius: 0.85, gradient: contrast ? nil : F.lit(metal, 0.35, 0.48))
        for gx in [disc.x + 2.0, disc.maxX - 2.0] {
            out.line(from: Point2D(x: gx, y: disc.y + 0.8), to: Point2D(x: gx, y: disc.maxY - 0.8),
                     color: F.rivetShadow.opacity(0.68), width: 0.6, glow: 0)
        }
    }

    private static func drawAgentClutchCenter(_ out: inout PrimitiveEmitter, rect: Rect2D, wormX: Float,
                                              coupling: HistoryClutch.Coupling, collabHealth: CollaborationLinkHealth,
                                              hasDrift: Bool, peers: Int, heat: Double, showPulse: Bool,
                                              contrast: Bool, lowPower: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : (coupling == .engaged ? F.verdigrisBright.opacity(0.85) : F.brass), contrast: contrast)
        drawHingeKnuckles(&out, x: rect.x, midY: rect.midY, height: rect.height - 8, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.maxX, midY: rect.midY, height: rect.height - 8, contrast: contrast)

        let bay = Rect2D(x: rect.x + 3.5, y: rect.y + 3.0, width: rect.width - 7.0, height: rect.height - 6.0)
        out.roundedRect(bay.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
        out.roundedRect(bay, fill: F.rivetShadow, cornerRadius: 1.8, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.85,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.22))

        // Vertical worm shaft pass-through channel on far left
        let shaftWell = Rect2D(x: wormX - 3.6, y: bay.y - 0.4, width: 7.2, height: bay.height + 0.8)
        out.roundedRect(shaftWell, fill: F.rivetShadow, cornerRadius: 0.8, border: F.brassDark.opacity(0.55), borderWidth: 0.45)
        F.rod(&out, Point2D(x: wormX, y: rect.y - 1.2), Point2D(x: wormX, y: rect.maxY + 1.2), gauge: 5.0, shadows: false)
        var wy = rect.y + 1.2
        while wy < rect.maxY - 1.2 {
            out.line(from: Point2D(x: wormX - 2.3, y: wy + 1.1), to: Point2D(x: wormX + 2.3, y: wy - 1.1), color: F.rivetShadow, width: 1.0, glow: 0)
            if !contrast {
                out.line(from: Point2D(x: wormX - 1.9, y: wy + 0.4), to: Point2D(x: wormX + 1.9, y: wy - 1.6),
                         color: F.brassBright.opacity(0.45), width: 0.4, glow: 0)
            }
            wy += 3.6
        }

        let y = bay.midY
        let steel = F.mix(F.parchment, F.castIron, 0.35)
        drawMiniGear(&out, center: Point2D(x: bay.x + 14.5, y: y), radius: 4.5, teeth: 8, color: F.brass, contrast: contrast)
        out.line(from: Point2D(x: bay.x + 18.5, y: y), to: Point2D(x: bay.x + 25.5, y: y), color: F.rivetShadow, width: 4.4, glow: 0)
        out.line(from: Point2D(x: bay.x + 18.5, y: y), to: Point2D(x: bay.x + 25.5, y: y), color: steel, width: 3.0, glow: 0)

        let outColor = coupling == .engaged ? HistoryPhysicalLoad.temperColor(heat: max(0.45, heat), highContrast: contrast) : steel
        out.line(from: Point2D(x: bay.x + 41.0, y: y), to: Point2D(x: bay.x + 58.0, y: y), color: F.rivetShadow, width: 4.4, glow: 0)
        out.line(from: Point2D(x: bay.x + 41.0, y: y), to: Point2D(x: bay.x + 58.0, y: y), color: outColor, width: 3.0, glow: 0)

        if coupling == .covered {
            let lid = Rect2D(x: bay.x + 23.0, y: y - 8.2, width: 31.0, height: 16.4)
            F.rivetedPlate(&out, lid, cut: 1.5, fill: contrast ? F.rivetShadow : F.walnut, rim: contrast ? F.ivory : F.brass,
                           doubleHairline: false, rivetInset: 2.6, rivetRadius: 0.8)
            out.emit(TextRun(text: "?", frame: lid, font: F.displayFont(9.5), color: F.ivory, alignment: .center, lineLimit: 1))
        } else {
            drawDogHalf(&out, foot: Point2D(x: bay.x + 25.5, y: y), facing: 1, metal: F.brass, offset: 0, contrast: contrast)
            let gap: Float = coupling == .engaged ? 0 : (coupling == .offset ? 2.6 : 5.6)
            let looseMetal: ColorRGBA = switch coupling {
            case .engaged: F.verdigris
            case .offset, .checking: F.amberWarm
            case .blocked, .covered: F.rustRed
            case .open, .absent: F.mix(F.castIron, F.brass, 0.35)
            }
            drawDogHalf(&out, foot: Point2D(x: bay.x + 41.4 + gap, y: y), facing: -1, metal: looseMetal,
                        offset: coupling == .offset ? 2.1 : 0, contrast: contrast)

            if coupling == .offset {
                let cam = Rect2D(x: bay.x + 34.4, y: y - 9.0, width: 4.4, height: 2.8)
                out.line(from: Point2D(x: cam.midX, y: cam.maxY), to: Point2D(x: cam.midX, y: y - 2.2), color: F.amberWarm, width: 1.0, glow: 0)
                out.chamferRect(cam.expanded(0.35), cut: 0.6, fill: F.rivetShadow)
                out.chamferRect(cam, cut: 0.5, fill: F.amber, border: F.rivetShadow, borderWidth: 0.4)
            } else if coupling == .blocked {
                let ring = Rect2D(x: bay.x + 36.2, y: y - 8.2, width: 4.6, height: 16.4)
                out.roundedRect(ring.expanded(0.45), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 1.2)
                out.roundedRect(ring, fill: F.rustRed, cornerRadius: 1.0, border: F.rustBright, borderWidth: 0.5,
                                gradient: contrast ? nil : F.lit(F.rustRed, 0.25, 0.48))
                out.circle(.disk(Point2D(x: ring.midX, y: y - 1.5), 1.0), fill: F.rivetShadow)
                out.line(from: Point2D(x: ring.midX, y: y - 1.2), to: Point2D(x: ring.midX, y: y + 2.2), color: F.rivetShadow, width: 0.9, glow: 0)
            }
        }

        // Agent spoked gear wheel
        let wheelC = Point2D(x: bay.x + 61.5, y: y)
        let wheelColor = coupling == .engaged
            ? HistoryPhysicalLoad.temperColor(heat: max(0.50, heat), highContrast: contrast)
            : F.mix(F.verdigris, F.castIron, 0.55)
        if coupling == .engaged && heat > 0.6 && !contrast && !lowPower {
            out.circle(.disk(wheelC, 8.4), fill: wheelColor.opacity(0.28))
        }
        drawMiniGear(&out, center: wheelC, radius: 7.4, teeth: 12, color: wheelColor, contrast: contrast)
        F.jewel(&out, at: wheelC, radius: 1.1)

        // Real DEMCollaboration horological link detent gauge + active brass pulse pip!
        let gaugeRect = Rect2D(x: bay.maxX - 20.5, y: bay.y + 4.0, width: 18.2, height: 7.0)
        DEMCollaboration.drawLinkHardware(&out, in: gaugeRect, health: collabHealth, hasDrift: hasDrift,
                                          peerCount: peers, contrast: contrast)

        let pipTrack = Rect2D(x: bay.maxX - 20.5, y: bay.y + 13.5, width: 18.2, height: 6.5)
        out.roundedRect(pipTrack, fill: F.rivetShadow, cornerRadius: 0.9, border: contrast ? F.ivory.opacity(0.7) : F.brassDark.opacity(0.65), borderWidth: 0.55)
        if showPulse {
            DEMCollaboration.drawHorologicalChannel(&out, in: pipTrack, channel: .inbound)
            DEMCollaboration.drawHorologicalChannel(&out, in: pipTrack, channel: .outbound)
        } else if peers > 0 {
            out.emit(TextRun(text: "136%", frame: pipTrack, font: F.instrumentFont(5.2, weight: .bold),
                             color: contrast ? F.ivory : F.amber, alignment: .center, lineLimit: 1))
        } else {
            for k in 0..<4 {
                let tx = pipTrack.x + 2.8 + Float(k) * 4.0
                out.line(from: Point2D(x: tx, y: pipTrack.y + 1.4), to: Point2D(x: tx + 1.0, y: pipTrack.maxY - 1.4),
                         color: F.brassDark.opacity(0.65), width: 0.65, glow: 0)
            }
        }
    }

    private static func drawTeleprinterCartridge(_ out: inout PrimitiveEmitter, rect: Rect2D, text: String,
                                                 showPulse: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brass, contrast: contrast)
        let strip = Rect2D(x: rect.x + 4.0, y: rect.y + 3.2, width: rect.width - 8.0, height: rect.height - 6.4)
        out.plinthWell(strip, contrast: contrast)
        let paper = Rect2D(x: strip.x + 14.0, y: strip.y + 1.8, width: strip.width - 28.0, height: strip.height - 3.6)
        out.roundedRect(paper.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.8)
        out.roundedRect(paper, fill: contrast ? F.ivory : HistoryClutchView.agedTapeTop, cornerRadius: 0.5,
                        gradient: contrast ? nil : LinearGradient(startColor: HistoryClutchView.agedTapeTop,
                                                                  endColor: HistoryClutchView.agedTapeBottom, angleRadians: .pi / 2))
        if !contrast {
            var sx = paper.x + 4
            while sx < paper.maxX - 3 {
                out.circle(.disk(Point2D(x: sx, y: paper.y + 0.65), 0.3), fill: F.walnut.opacity(0.48))
                out.circle(.disk(Point2D(x: sx, y: paper.maxY - 0.65), 0.3), fill: F.walnut.opacity(0.48))
                sx += 7.0
            }
        }
        for rx in [strip.x + 7.2, strip.maxX - 7.2] {
            let c = Point2D(x: rx, y: strip.midY)
            out.circle(.disk(c, 5.4), fill: F.rivetShadow)
            out.circle(.disk(c, 4.6), fill: contrast ? F.ivory : F.copper, gradient: contrast ? nil : F.lit(F.copper, 0.32, 0.45))
            out.circle(.disk(c, 3.2), fill: contrast ? F.rivetShadow : F.brassDark, ringWidth: 0.6)
            out.circle(.disk(c, 1.7), fill: F.rivetShadow)
            if !contrast { out.circle(.disk(c, 0.8), fill: F.brassBright) }
        }
        out.plinthText(text, Rect2D(x: paper.x + 4.5, y: paper.y, width: paper.width - 21.0, height: paper.height),
                       size: 6.6, least: 5.5, F.rivetShadow)
        let stamp = Rect2D(x: paper.maxX - 14.5, y: paper.y + 2.0, width: 12.0, height: paper.height - 4.0)
        out.roundedRect(stamp, fill: F.rivetShadow, cornerRadius: 0.7, border: contrast ? F.rivetShadow : F.brassDark, borderWidth: 0.45)
        if showPulse {
            DEMCollaboration.drawHorologicalChannel(&out, in: stamp, channel: .inbound)
            DEMCollaboration.drawHorologicalChannel(&out, in: stamp, channel: .outbound)
        } else {
            DEMCollaboration.drawStaticExchangeDetent(&out, in: stamp.expanded(-1.0), exchange: .mutualHealthCheck, contrast: contrast)
        }
    }

    private static func drawMiniBell(_ out: inout PrimitiveEmitter, center c: Point2D, ringing: Bool, armed: Bool, contrast: Bool) {
        let metal = contrast ? F.ivory : (armed ? F.brassBright : F.mix(F.brass, F.castIron, 0.4))
        for i in 0..<12 {
            let t = Float(i) / 11
            let half = 2.6 + 4.4 * t * t * t + 0.9 * t
            let y = c.y - 5.8 + 11.0 * t
            out.line(from: Point2D(x: c.x - half - 0.5, y: y), to: Point2D(x: c.x + half + 0.5, y: y), color: F.rivetShadow, width: 1.4, glow: 0)
            out.line(from: Point2D(x: c.x - half, y: y), to: Point2D(x: c.x + half, y: y),
                     color: contrast ? metal : F.mix(metal, F.rivetShadow, 0.12 + 0.25 * t), width: 1.1, glow: 0)
            if !contrast {
                out.line(from: Point2D(x: c.x - half * 0.58, y: y), to: Point2D(x: c.x - half * 0.12, y: y),
                         color: F.mix(metal, F.ivory, 0.5), width: 0.9, glow: 0)
            }
        }
        out.circle(.disk(Point2D(x: c.x, y: c.y - 6.8), 1.5), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: c.x, y: c.y - 6.8), 1.1), fill: metal)
        out.circle(.disk(Point2D(x: c.x + (ringing ? 1.4 : 0), y: c.y + 6.2), 1.4), fill: contrast ? F.ivory : F.copper)
        guard ringing else { return }
        for side: Float in [-1, 1] {
            for wave in 1...2 {
                let r = 7.4 + 2.4 * Float(wave)
                let arc = (-3...3).map { step in
                    Point2D(x: c.x + side * r * cos(Float(step) * 0.20), y: c.y + r * sin(Float(step) * 0.20))
                }
                out.path(arc, color: (contrast ? F.ivory : F.amber).opacity(wave == 1 ? 0.95 : 0.6), width: 1.0)
            }
        }
    }

    private static func drawCompactSwitch(_ out: inout PrimitiveEmitter, rect: Rect2D, on: Bool, contrast: Bool) {
        out.chamferRect(rect.expanded(0.4), cut: 2.0, fill: F.rivetShadow)
        out.chamferRect(rect, cut: 1.7, fill: F.rivetShadow,
                        border: contrast ? F.ivory : (on ? F.verdigrisBright.opacity(0.85) : F.brass), borderWidth: 0.7)
        let well = rect.expanded(-1.0)
        out.roundedRect(well, fill: F.sootCharcoal, cornerRadius: 0.9)
        let half = well.width / 2
        for (mark, shown, x) in [("O", !on, well.x), ("I", on, well.x + half)] {
            if shown {
                let blk = Rect2D(x: x + 0.4, y: well.y + 0.3, width: half - 0.8, height: well.height - 0.6)
                let tone = F.machinedTone(for: on ? F.verdigrisBright : F.copper, down: false, enabled: true)
                out.chamferRect(blk, cut: 1.0, fill: contrast ? F.ivory : tone.bottom,
                                border: contrast ? F.rivetShadow : tone.rim, borderWidth: 0.6,
                                gradient: contrast ? nil : LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: F.lightAngle))
            }
            out.emit(TextRun(text: mark, frame: Rect2D(x: x, y: well.y, width: half, height: well.height),
                             font: F.instrumentFont(6.2, weight: .bold),
                             color: shown ? (contrast ? F.rivetShadow : F.ivory) : F.parchment.opacity(0.75),
                             alignment: .center, lineLimit: 1))
        }
    }
}

// MARK: - Live Studio Host & Xcode Canvas #Previews

/// Owns the `SwiftalHostView` inside `CydeckMenu` so `CydeckPreview` never
/// instantiates or drives `Swiftal` runtime objects across image boundaries.
@MainActor
final class DEMBayUnificationHost {
    private let host: SwiftalHostView
    let store: DEMBayUnificationStore

    init(store: DEMBayUnificationStore) throws {
        self.store = store
        self.host = try DEMBayUnificationHostFactory.makeLiveHost(store: store)
    }

    var view: NSView { host }
    var focusView: NSView { host.metalView }

    func retireSurface() {
        host.removeFromSuperview()
        host.retire()
    }

    @discardableResult
    func buildSceneSync(viewport: Size2D? = nil, scale: Float = 2) -> RenderScene {
        let state = store.currentState
        let vp = viewport ?? Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return host.engine.buildSceneSync(viewport: vp, scale: scale)
    }

    @discardableResult
    func tapAccessibilityControl(id: String) -> Bool {
        let scene = buildSceneSync()
        guard let node = scene.accessibilityNodes.first(where: { $0.identifier == id }) else {
            return false
        }
        return host.engine.handleTap(at: Point2D(x: node.frame.midX, y: node.frame.midY))
    }
}

@MainActor
enum DEMBayUnificationHostFactory {
    static func makeLiveHost(store: DEMBayUnificationStore) throws -> SwiftalHostView {
        let host = try SwiftalHostView(clearColor: Ink.ground.rgba, context: SwiftalMetalContext.shared()) {
            DEMBayUnificationView(store: store)
        }
        host.wantsLayer = true
        host.layer?.cornerRadius = CydeckDeckPanel.cornerRadius
        host.layer?.masksToBounds = true
        host.frameRatePolicy = .onDemand
        return host
    }

    static func renderMetal(_ state: DEMBayUnificationState) throws -> CGImage {
        let root = DEMBayUnificationView(state: state)
        let vp = Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return try SwiftalSnapshot.render(
            root: root,
            viewport: vp,
            scale: 2,
            clearColor: Ink.ground.rgba,
            animationClock: 0.4
        ).image
    }

    static func buildScene(_ state: DEMBayUnificationState) -> RenderScene {
        let root = DEMBayUnificationView(state: state)
        let vp = Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return SwiftalEngine(root: root, viewport: vp, scale: 2, clearColor: .clear).buildSceneSync()
    }

    static func makePreviewNSView(configure: (inout DEMBayUnificationState) -> Void = { _ in }) -> NSView {
        var initial = DEMBayUnificationState()
        configure(&initial)
        let store = DEMBayUnificationStore(initial)
        do {
            return try makeLiveHost(store: store)
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }
}

#if DEBUG
#Preview("DEM 240 pt · Interactive Bay Unification Studio", traits: .fixedLayout(width: 360, height: 595)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .proposedProc
        s.showModeBar = true
    }
}

#Preview("01 · PROC 상위 5그룹 (240 pt)", traits: .fixedLayout(width: 360, height: 507)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .proposedProc
        s.metric = .memory
        s.showModeBar = false
    }
}

#Preview("02 · PROC 하위 드릴다운 + 인라인 추적 (240 pt)", traits: .fixedLayout(width: 360, height: 533)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .proposedProc
        s.metric = .cpu
        s.drilledGroup = "에이전트"
        s.selectedChildPID = 4821
        s.showModeBar = false
    }
}

#Preview("03 · PROC 남은 프로세스 (240 pt)", traits: .fixedLayout(width: 360, height: 507)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .proposedProc
        s.metric = .memory
        s.showLeftovers = true
        s.showModeBar = false
    }
}

#Preview("04 · AGENT 클러치 + DEMCollaboration (240 pt)", traits: .fixedLayout(width: 360, height: 532)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .proposedAgent
        s.showModeBar = false
    }
}

#Preview("05 · ALERT 기준 다이얼 + 스트라이커 (240 pt)", traits: .fixedLayout(width: 360, height: 541)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .proposedAlert
        s.metric = .cpu
        s.alertThreshold = 85
        s.alertArmed = true
        s.showModeBar = false
    }
}
#endif
