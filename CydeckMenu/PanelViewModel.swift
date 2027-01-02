import Combine
import CydeckCore
import Foundation

/// One panel's presentation state and user intents. The host owns the window,
/// focus, scroll offsets and motion. No surface is needed to inspect a panel.
@MainActor final class PanelViewModel {
    private let model: PanelModel
    private let selection = PanelSelection()
    var stratum: PanelStratum { selection.stratum }
    var metric: MetricID { selection.metric }
    var anatomyMode: AnatomyMode { selection.anatomyMode }
    var selectedImplant: ImplantSlotID { selection.selectedImplant }
    var crtEffectEnabled: Bool { model.screen.crtEffectEnabled }
    var debugZoneLabelsEnabled: Bool { model.screen.debugZoneLabelsEnabled }
    private(set) var appliedData: PanelData?
    /// Causal drill-down breadcrumb (`L1`–`L4` push, `⌘[` pops).
    private(set) var crumbs: [PanelCrumb] = []
    /// The theme that the panel shows. It follows `chosenAppearance` as soon as the old screen has left.
    private(set) var appearance: PanelAppearance
    var chosenAppearance: PanelAppearance { model.screen.panelAppearance }
    var hasSample: Bool { model.screen.sample != nil }

    init(model: PanelModel) {
        self.model = model
        appearance = model.screen.panelAppearance
    }

    var snapshots: AnyPublisher<ScreenSnapshot, Never> {
        model.screenUpdates.prepend(model.screen).eraseToAnyPublisher()
    }

    @discardableResult func setExposed(_ id: String, exposed: Bool) -> Bool {
        model.setExposed(id, exposed: exposed)
    }

    func watchActivity(_ on: Bool) { model.watchActivity(on) }

    func restoreSelection(_ saved: PanelMotion) {
        selection.stratum = saved.stratum
        selection.metric = saved.metric
        selection.anatomyMode = saved.anatomy
        selection.selectedImplant = saved.implant
    }

    enum Event {
        case metric(MetricID)
        case anatomy(AnatomyMode)
        case implant(ImplantSlotID)
        case refresh
        case perform(AppModel.Action, AgentTarget)
        case refreshRegistrations
        case overlay(OverlayHUDOptions)
        case crtEffect(Bool)
        case debugZoneLabels(Bool)
        case inspectedZone(MetricID?)
        /// A DEM screen that needs the process scan is open.
        case processScreen(Bool)
    }

    func send(_ event: Event) {
        switch event {
        case let .metric(next): selection.metric = next
        case let .anatomy(next): selection.anatomyMode = next
        case let .implant(next): selection.selectedImplant = next
        case .refresh: model.refresh()
        case let .perform(action, target): model.perform(action, target)
        case .refreshRegistrations: model.refreshRegistrations()
        case let .overlay(options): model.setOverlayOptions(options)
        case let .crtEffect(enabled): model.setCRTEffectEnabled(enabled)
        case let .debugZoneLabels(enabled): model.setDebugZoneLabelsEnabled(enabled)
        case let .inspectedZone(zone): model.setInspectedZone(zone)
        case let .processScreen(open): model.setProcessScreen(open)
        }
    }

    func chooseAppearance(_ next: PanelAppearance) {
        if next != chosenAppearance { model.setPanelAppearance(next) }
    }

    /// Shows the chosen theme from the next `apply` on. `false` when the panel already shows it.
    @discardableResult func adoptAppearance() -> Bool {
        guard appearance != chosenAppearance else { return false }
        appearance = chosenAppearance
        return true
    }

    @discardableResult func apply(_ snapshot: ScreenSnapshot) -> PanelData {
        var screen = snapshot
        if appearance == .dem, let kept = appliedData?.screen.zoneProcesses {
            // The model forgets the processes as soon as another theme is chosen. DEM is still on the screen then, and it
            // stays if the person changes their mind. Old rows do not come back with a panel that was closed for a while.
            if screen.zoneProcesses != .empty { screen.zoneProcesses = screen.zoneProcesses.keepingRows(of: kept) }
            else if Date.now.timeIntervalSince(kept.observedAt) <= SystemSampler.maxProcessInterval { screen.zoneProcesses = kept }
        }
        screen.panelAppearance = appearance
        if let previous = appliedData, previous.screen.panelAppearance != appearance {
            clearCrumbs()
        }
        let data = PanelData(screen)
        appliedData = data
        return data
    }

    func makeState(_ data: PanelData, theme: Theme, size: CGSize) -> SwiftalPanelState {
        SwiftalPanelState(data: data, theme: theme, size: size, selectedMetric: selection.metric,
                          anatomyMode: selection.anatomyMode, selectedImplant: selection.selectedImplant,
                          stratum: selection.stratum, canGoBack: !crumbs.isEmpty)
    }

    func releaseData() { appliedData = nil }

    func prepareForHUDExpand() {
        clearCrumbs()
        selection.stratum = .system
    }

    func enter(_ next: PanelStratum) { selection.stratum = next }

    func clearCrumbs() { crumbs.removeAll() }

    func pushCrumb(process: SwiftalProcessPanelState, focusID: String?) {
        crumbs.append(PanelCrumb(stratum: selection.stratum, selectedMetric: selection.metric,
                                 process: process, focusID: focusID))
        if crumbs.count > 16 { crumbs.removeFirst(crumbs.count - 16) }
    }

    func popCrumb() -> PanelCrumb? { crumbs.popLast() }

    /// The way back restores a view, not an older choice of the alert metric.
    func keepOriginMetric(_ metric: OriginMetric) {
        for index in crumbs.indices { crumbs[index].process.metric = metric }
    }

    func sessionFilter(_ target: AgentTarget) -> String? {
        guard let tree = appliedData?.screen.tree,
              let session = ProcessTreeRows.sessions(of: target, in: tree).first else { return nil }
        return ProcessTreeRows.sessionFilter(session, in: tree)
    }

}

/// Value projections are also usable on Swiftal's render queue, in its active locale.
struct PanelAgentPresentation {
    let state: RegistrationState?
    let status: String
    let help: String
    let busy: Bool
    let operation: String?
    let message: String?
    let messageDetail: String?
    let messageIsError: Bool
    let share: (sessions: Int, cpu: Double)?
    let collaboration: CollaborationTargetSummary?
}

extension PanelData {
    var visibleCalls: ArraySlice<ActivityStore.Call> {
        screen.recentCalls.prefix(AppModel.visibleCallLimit)
    }

    func agentPresentation(_ target: AgentTarget) -> PanelAgentPresentation {
        let item = agentRows[target]
        let row = item?.registration ?? .init()
        let sessions = item?.sessions ?? 0
        let status = (row.state.map(AppModel.stateLabel) ?? L10n.text("agent.checking"))
            + (sessions > 0 ? L10n.text("agent.sessions", sessions) : "")
        let help = [row.state?.detail, row.cliPath.map { L10n.text("agent.command", $0) }]
            .compactMap { $0 }.joined(separator: "\n")
        return PanelAgentPresentation(state: row.state, status: status, help: help,
                                      busy: row.busy || row.state == nil, operation: row.operation,
                                      message: row.message, messageDetail: row.messageDetail,
                                      messageIsError: row.messageIsError, share: liveShare(target),
                                      collaboration: collaboration.targetSummaries[target])
    }

    /// Live CPU share of an agent's sessions in the process tree (`tree.total(pids)`). Nil while it has none.
    func liveShare(_ target: AgentTarget) -> (sessions: Int, cpu: Double)? {
        guard let tree = screen.tree else { return nil }
        let sessions = ProcessTreeRows.sessions(of: target, in: tree)
        guard !sessions.isEmpty else { return nil }
        return (sessions.count, tree.total(sessions.map(\.agentPid)).cpuPercent ?? 0)
    }
}
