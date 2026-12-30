import AppKit
import CydeckCore
import Foundation
import Swiftal
import SwiftUI

private typealias F = HistoryFoundry

// MARK: - Interactive Preview State (Production Option 2 DEM Board + 240 pt Cartridge Bays)

/// Live interactive studio state driving the real production Option 2 DEM board
/// (`HistoryCasePodsView` outer watch-case pods + unified `240 pt` `PROC` / `AGENT` / `ALERT`
/// and `HistoryProcessBay` B2 tile bays) inside `CydeckPreview` and Xcode `#Preview`.
struct DEMBayUnificationState: Equatable, Sendable {
    enum Mode: String, CaseIterable, Sendable {
        case closed
        case refCPU
        case refMEM
        case proc
        case agent
        case alert

        func title(korean: Bool) -> String {
            switch self {
            case .closed: korean ? "닫힘" : "Closed"
            case .refCPU: "CPU"
            case .refMEM: "MEM"
            case .proc: "PROC"
            case .agent: "AGENT"
            case .alert: "ALERT"
            }
        }
    }

    var mode: Mode = .closed
    /// Exact B2 tile zone opened when tapping any of the 6 hardware tiles (CPU/MEM/GPU/SSD/NET/PWR).
    var selectedZone: MetricID? = nil
    var process = SwiftalProcessPanelState()
    var language: L10n.Language = .ko
    var width: CGFloat = S.panelWidth
    var options: DisplayOptions = .init()
    var showModeBar: Bool = true
    var includeUnknownClient: Bool = false
    var includeCalls: Bool = true

    init() {
        process.metric = .cpu
        process.alerts = true
        process.thresholds[.cpu] = 85
    }

    /// Height of the compact studio quick-bar mounted above the real DEM panel.
    static let modeBarHeight: Float = 28

    var activeZone: MetricID? {
        if let selectedZone { return selectedZone }
        switch mode {
        case .refCPU: return .cpu
        case .refMEM: return .memory
        default: return nil
        }
    }

    func panelHeight(for data: PanelData) -> CGFloat {
        if activeZone != nil {
            return HistoryProcessBayGeometry.expandedPanelHeight
        }
        switch mode {
        case .closed:
            return HistoryBoard.panelHeight
        case .refCPU, .refMEM:
            return HistoryProcessBayGeometry.expandedPanelHeight
        case .proc:
            return HistoryPlinth.panelHeight(screen: .trace, process: process, data: data)
        case .agent:
            return HistoryPlinth.panelHeight(screen: .agents, process: process, data: data)
        case .alert:
            return HistoryPlinth.panelHeight(screen: .alerts, process: process, data: data)
        }
    }

    var totalHeight: CGFloat {
        let data = PanelData(DEMBayUnificationFixtures.screenSnapshot(for: self))
        return panelHeight(for: data) + (showModeBar ? CGFloat(Self.modeBarHeight) : 0)
    }
}

@MainActor
final class DEMBayUnificationStore {
    let signal: Signal<DEMBayUnificationState>
    var onSizeChange: (@MainActor () -> Void)?
    /// Diagnostic witness capturing `AGENT` context-menu triggers inside the live preview.
    private(set) var lastContextMenuTarget: AgentTarget?

    init(_ initial: DEMBayUnificationState = .init()) {
        self.signal = Signal(initial)
    }

    var currentState: DEMBayUnificationState { signal.peek() }

    func recordContextMenu(_ target: AgentTarget) {
        lastContextMenuTarget = target
    }

    func update(_ edit: (inout DEMBayUnificationState) -> Void) {
        let old = signal.peek()
        var next = old
        edit(&next)
        guard next != old else { return }
        let sizeChanged = next.totalHeight != old.totalHeight || next.width != old.width
        signal.value = next
        if sizeChanged { onSizeChange?() }
    }
}

// MARK: - Deterministic Production Fixtures

enum DEMBayUnificationFixtures {
    private static let now = Date(timeIntervalSince1970: 1_766_000_000)
    private static let claudePeerID = UUID(uuidString: "11111111-2222-3333-4444-555555555551")!
    private static let codexPeerID = UUID(uuidString: "11111111-2222-3333-4444-555555555552")!
    private static let unknownPeerID = UUID(uuidString: "11111111-2222-3333-4444-555555555553")!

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
        let gpu = [
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.62, primaryValue: 62.0),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.28, primaryValue: 28.0),
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.10, primaryValue: 10.0)
        ]
        let disk = [
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.78, primaryValue: 38_400_000),
            ZoneProcessRow(pid: 4821, name: "node", fraction: 0.22, primaryValue: 10_800_000)
        ]
        let net = [
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.70, primaryValue: 12_400_000),
            ZoneProcessRow(pid: 4821, name: "node", fraction: 0.30, primaryValue: 5_200_000)
        ]
        let pwr = [
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.66, primaryValue: 34.0),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.24, primaryValue: 12.0),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.10, primaryValue: 5.0)
        ]
        return ZoneProcessSnapshot(
            observedAt: now,
            rows: [.cpu: cpu, .memory: mem, .gpu: gpu, .disk: disk, .network: net, .battery: pwr],
            isPrimed: true
        )
    }

    static func collaborationSnapshot(includeUnknown: Bool = false) -> CollaborationSnapshot {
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
        var peers = [claude, codex]
        if includeUnknown {
            peers.append(PeerLink(
                peerID: unknownPeerID,
                server: ProcessKey(pid: 4300, startToken: "1003"),
                parent: ProcessKey(pid: 4020, startToken: "902"),
                clientName: "zed-mcp",
                clientVersion: "0.18",
                protocolVersion: "2025-06-18",
                managed: false,
                phase: .connected,
                evidence: .healthy,
                pathMatch: .same,
                buildMatch: .same,
                connectedAt: now.addingTimeInterval(-600),
                lastSeenAt: now,
                lastToolCallAt: now,
                reverseReplyAt: now,
                target: nil,
                lastReplyAt: now
            ))
        }
        let impulse = CollaborationImpulse(
            peerID: claudePeerID,
            sequence: 42,
            uptimeNS: 1_000_000_000,
            exchange: .mutualHealthCheck,
            count: 1
        )
        return CollaborationSnapshot(
            bootID: "dem-opt2-prod-preview",
            peers: peers,
            activePeerCount: peers.count,
            omittedPeers: 0,
            impulses: [impulse],
            omittedImpulses: 0,
            targets: [],
            registryAvailable: true,
            scanComplete: true
        )
    }

    static func collaborationCues() -> CollaborationCueBatch {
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
        return CollaborationCueBatch(
            railCue: pulseCue,
            rowCues: [.claudeCode: pulseCue],
            peerCues: [claudePeerID: pulseCue],
            lastExchange: last
        )
    }

    static func screenSnapshot(for preview: DEMBayUnificationState) -> ScreenSnapshot {
        L10n.withLocale(preview.language.rawValue) {
            do {
                var screen = try PanelFixtures.processScreen()
                screen.panelAppearance = .dem
                screen.zoneProcesses = sampleZoneProcesses()
                screen.collaboration = collaborationSnapshot(includeUnknown: preview.includeUnknownClient)
                if !preview.includeCalls { screen.recentCalls = [] }
                return screen
            } catch {
                var fallback = ScreenSnapshot()
                fallback.panelAppearance = .dem
                return fallback
            }
        }
    }

    static func panelState(for preview: DEMBayUnificationState, screen: ScreenSnapshot) -> SwiftalPanelState {
        let data = PanelData(screen)
        var state = SwiftalPanelState(
            data: data,
            theme: Theme(options: preview.options),
            size: CGSize(width: preview.width, height: preview.panelHeight(for: data)),
            pinnedPhase: 0,
            language: preview.language
        )
        state.processState = preview.process
        state.collaborationCues = collaborationCues()
        if let zone = preview.activeZone {
            state.historyBay = HistoryBayState(zone: zone, phase: .open, generation: 1)
        } else {
            switch preview.mode {
            case .closed:
                break
            case .refCPU:
                state.historyBay = HistoryBayState(zone: .cpu, phase: .open, generation: 1)
            case .refMEM:
                state.historyBay = HistoryBayState(zone: .memory, phase: .open, generation: 1)
            case .proc:
                state.historyPlinth = HistoryPlinthState(screen: .trace, phase: .open)
            case .agent:
                state.historyPlinth = HistoryPlinthState(screen: .agents, phase: .open)
            case .alert:
                state.historyPlinth = HistoryPlinthState(screen: .alerts, phase: .open)
            }
        }
        return state
    }
}

// MARK: - Live Production Option 2 Preview View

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
        let screen = DEMBayUnificationFixtures.screenSnapshot(for: preview)
        let panelState = DEMBayUnificationFixtures.panelState(for: preview, screen: screen)
        let streams = SwiftalPanelChartStreams(screen)
        let storeRef = store
        let controller = SwiftalProcessController(preview.process) { next in
            Task { @MainActor in storeRef?.update { $0.process = next } }
        }
        let actions = SwiftalPanelActions(
            onTraceProcess: { pid, token, metric in
                Task { @MainActor in
                    storeRef?.update { s in
                        if let metric { s.process.metric = metric }
                        s.process.reveal(pid, token: token, in: screen.tree)
                        if let selectedID = s.process.selected, let tree = screen.tree,
                           let path = ProcessTreeRows.reveal(pid, in: tree, metric: s.process.metric) {
                            s.process.goneTarget = nil
                            s.process.drilledGroupID = path.expand.last
                            s.process.expanded.formUnion(path.expand)
                            let probe = HistoryProcDrilldown(tree: tree, state: s.process)
                            s.process.page = (probe.allCandidateIDs.firstIndex(of: selectedID) ?? 0) / HistoryProcDrilldown.rowLimit
                            HistoryProcDrilldown.normalize(&s.process, in: tree)
                        } else {
                            s.process.drilledGroupID = nil
                            s.process.selected = nil
                            s.process.page = 0
                            s.process.goneTarget = screen.tree != nil ? .token(pid: pid, startToken: token) : nil
                        }
                        s.selectedZone = nil
                        s.mode = .proc
                    }
                }
            },
            onJumpToAgent: { _ in
                Task { @MainActor in storeRef?.update { $0.selectedZone = nil; $0.mode = .agent } }
            },
            onTraceAgent: { target in
                Task { @MainActor in
                    guard let tree = screen.tree,
                          let pid = ProcessTreeRows.sessions(of: target, in: tree).first?.agentPid else { return }
                    storeRef?.update { s in
                        s.process.reveal(pid, token: tree.nodes[pid]?.startToken, in: tree)
                        if let path = ProcessTreeRows.reveal(pid, in: tree, metric: s.process.metric) {
                            s.process.drilledGroupID = path.expand.last
                            s.process.expanded.formUnion(path.expand)
                        }
                        s.process.goneTarget = nil
                        HistoryProcDrilldown.normalize(&s.process, in: tree)
                        s.selectedZone = nil
                        s.mode = .proc
                    }
                }
            },
            onToggleHistoryZone: { zone in
                Task { @MainActor in
                    storeRef?.update { s in
                        if s.activeZone == zone {
                            s.selectedZone = nil
                            s.mode = .closed
                        } else {
                            s.selectedZone = zone
                            s.mode = zone == .cpu ? .refCPU : (zone == .memory ? .refMEM : .closed)
                        }
                    }
                }
            },
            onCloseHistoryBay: {
                Task { @MainActor in storeRef?.update { $0.selectedZone = nil; $0.mode = .closed } }
            },
            onTogglePlinth: { target in
                Task { @MainActor in
                    storeRef?.update { s in
                        s.selectedZone = nil
                        let next: DEMBayUnificationState.Mode = switch target {
                        case .trace: .proc
                        case .agents: .agent
                        case .alerts: .alert
                        }
                        if s.mode == next {
                            s.mode = .closed
                        } else {
                            if target == .trace {
                                s.process.drilledGroupID = nil
                                s.process.selected = nil
                                s.process.goneTarget = nil
                                s.process.tab = .trace
                            }
                            s.mode = next
                        }
                    }
                }
            },
            onClosePlinth: {
                Task { @MainActor in storeRef?.update { $0.selectedZone = nil; $0.mode = .closed } }
            },
            onShowAgentContextMenu: { target, _ in
                Task { @MainActor in storeRef?.recordContextMenu(target) }
            }
        )

        return L10n.withLocale(preview.language.rawValue) {
            let panel = SwiftalMainPanelView(state: panelState, actions: actions, streams: streams, processes: controller)
            if preview.showModeBar {
                return AnySwiftalView(VStack(alignment: .leading, spacing: 0) {
                    modeSwitcherBar(preview: preview, width: Float(preview.width))
                    panel
                }.frame(width: Float(preview.width), height: Float(preview.totalHeight), alignment: .topLeading))
            }
            return AnySwiftalView(panel)
        }
    }

    private func modeSwitcherBar(preview: DEMBayUnificationState, width: Float) -> AnySwiftalView {
        let barH = DEMBayUnificationState.modeBarHeight
        let contrast = preview.options.increaseContrast
        let korean = preview.language == .ko
        let modes = DEMBayUnificationState.Mode.allCases
        let pad: Float = 6
        let gap: Float = 3
        let count = Float(modes.count)
        let btnW = (width - pad * 2 - gap * (count - 1)) / count
        let storeRef = store

        func isActive(_ m: DEMBayUnificationState.Mode) -> Bool {
            switch m {
            case .closed: return preview.mode == .closed && preview.activeZone == nil
            case .refCPU: return preview.activeZone == .cpu
            case .refMEM: return preview.activeZone == .memory
            case .proc, .agent, .alert: return preview.activeZone == nil && preview.mode == m
            }
        }

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: width, height: barH)) { f, out in
                out.roundedRect(f, fill: F.castIron, cornerRadius: 0)
                out.line(from: Point2D(x: f.x, y: f.maxY - 0.5), to: Point2D(x: f.maxX, y: f.maxY - 0.5),
                         color: F.brassDark, width: 1.0, glow: 0)
                for (i, m) in modes.enumerated() {
                    let bx = pad + Float(i) * (btnW + gap)
                    let r = Rect2D(x: bx, y: 4, width: btnW, height: barH - 8)
                    let active = isActive(m)
                    let tone = F.machinedTone(for: active ? F.brassBright : F.castIron, down: active, enabled: true)
                    out.chamferRect(r, cut: 2.0, fill: contrast ? (active ? F.ivory : F.rivetShadow) : tone.bottom,
                                    border: contrast ? F.ivory : (active ? F.brassBright : F.brassDark.opacity(0.75)),
                                    borderWidth: active ? 0.9 : 0.6,
                                    gradient: contrast ? nil : LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: F.lightAngle))
                    out.emit(TextRun(text: m.title(korean: korean), frame: r,
                                     font: F.instrumentFont(7.6, weight: .bold),
                                     color: contrast ? (active ? F.rivetShadow : F.ivory) : (active ? F.ivory : F.parchment),
                                     alignment: .center, lineLimit: 1))
                }
            }.frame(width: width, height: barH)

            modes.enumerated().map { i, m in
                let bx = pad + Float(i) * (btnW + gap)
                return Canvas(size: Size2D(width: btnW, height: barH - 8)) { _, _ in }
                    .frame(width: btnW, height: barH - 8)
                    .focusable(id: "unify.mode.\(m.rawValue)")
                    .accessibility(identifier: "unify.mode.\(m.rawValue)", label: m.title(korean: korean),
                                   role: .radioButton, isSelected: isActive(m))
                    .onTap {
                        Task { @MainActor in
                            storeRef?.update { s in
                                s.selectedZone = (m == .refCPU ? .cpu : (m == .refMEM ? .memory : nil))
                                if m == .proc {
                                    s.process.drilledGroupID = nil
                                    s.process.selected = nil
                                    s.process.goneTarget = nil
                                    s.process.tab = .trace
                                }
                                s.mode = m
                            }
                        }
                    }
                    .padding(EdgeInsets(top: 4, leading: bx))
            }
        }.frame(width: width, height: barH, alignment: .topLeading))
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
    func buildScene(viewport: Size2D? = nil, scale: Float = 2) async -> RenderScene {
        let state = store.currentState
        let vp = viewport ?? Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return await host.engine.buildScene(viewport: vp, scale: scale)
    }

    @discardableResult
    func tapAccessibilityControl(id: String) async -> Bool {
        let scene = await buildScene()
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

    static func renderMetal(_ state: DEMBayUnificationState) async throws -> CGImage {
        let root = DEMBayUnificationView(state: state)
        let vp = Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return try await SwiftalSnapshot.render(
            root: root,
            viewport: vp,
            scale: 2,
            clearColor: Ink.ground.rgba,
            animationClock: 0.4
        ).image
    }

    static func buildScene(_ state: DEMBayUnificationState) async -> RenderScene {
        let root = DEMBayUnificationView(state: state)
        let vp = Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return await SwiftalEngine(root: root, viewport: vp, scale: 2, clearColor: .clear).buildScene()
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
#Preview("DEM Option 2 · Interactive Studio", traits: .fixedLayout(width: 360, height: 582)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .proc
        s.showModeBar = true
    }
}

#Preview("DEM Option 2 · Closed (280 pt)", traits: .fixedLayout(width: 360, height: 280)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .closed
        s.showModeBar = false
    }
}

#Preview("DEM Option 2 · ALERT (240 pt)", traits: .fixedLayout(width: 360, height: 524)) {
    DEMBayUnificationHostFactory.makePreviewNSView { s in
        s.mode = .alert
        s.showModeBar = false
    }
}
#endif
