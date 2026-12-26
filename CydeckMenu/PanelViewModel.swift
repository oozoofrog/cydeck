import Combine
import CydeckCore
import Foundation

/// One panel's presentation state and user intents. The host owns the window,
/// focus, scroll offsets and motion. No surface is needed to inspect a panel.
@MainActor final class PanelViewModel {
    private let model: any PanelModel
    private let selection = PanelSelection()
    var stratum: PanelStratum { selection.stratum }
    var metric: MetricID { selection.metric }
    var anatomyMode: AnatomyMode { selection.anatomyMode }
    var selectedImplant: ImplantSlotID { selection.selectedImplant }
    var showSettingsSheet: Bool { selection.showSettingsSheet }
    var debugZoneLabelsEnabled: Bool { model.screen.debugZoneLabelsEnabled }
    private(set) var appliedData: PanelData?
    /// Causal drill-down breadcrumb (`L1`–`L4` push, `⌘[` pops).
    private(set) var crumbs: [PanelCrumb] = []
    var appearance: PanelAppearance { model.screen.panelAppearance }

    init(model: any PanelModel) {
        self.model = model
    }

    var snapshots: AnyPublisher<ScreenSnapshot, Never> {
        model.screenUpdates.prepend(model.screen).eraseToAnyPublisher()
    }

    @discardableResult func setExposed(_ id: String, exposed: Bool) -> Bool {
        model.setExposed(id, exposed: exposed)
    }

    func restoreSelection(_ saved: PanelMotion) {
        selection.stratum = saved.stratum
        selection.showSettingsSheet = saved.settings
        selection.metric = saved.metric
        selection.anatomyMode = saved.anatomy
        selection.selectedImplant = saved.implant
    }

    enum Event {
        case metric(MetricID)
        case anatomy(AnatomyMode)
        case implant(ImplantSlotID)
        case settings(Bool)
        case refresh
        case perform(AppModel.Action, AgentTarget)
        case refreshRegistrations
        case menuBar(MenuBarOptions)
        case overlay(OverlayHUDOptions)
        case crt(Bool)
        case debugZoneLabels(Bool)
        case shield(ICEShieldLevel)
        case sound(Bool)
        case loginSettings
        case launchAtLogin(Bool)
        case inspectedZone(MetricID?)
    }

    func send(_ event: Event) {
        switch event {
        case let .metric(next): selection.metric = next
        case let .anatomy(next): selection.anatomyMode = next
        case let .implant(next): selection.selectedImplant = next
        case let .settings(open): selection.showSettingsSheet = open
        case .refresh: model.refresh()
        case let .perform(action, target): model.perform(action, target)
        case .refreshRegistrations: model.refreshRegistrations()
        case let .menuBar(options): model.setMenuBarOptions(options)
        case let .overlay(options): model.setOverlayOptions(options)
        case let .crt(enabled): model.setCRTEffectEnabled(enabled)
        case let .debugZoneLabels(enabled): model.setDebugZoneLabelsEnabled(enabled)
        case let .shield(level): model.setICEShield(level)
        case let .sound(enabled): model.setSoundEnabled(enabled)
        case .loginSettings: model.openLoginItemsSettings()
        case let .launchAtLogin(enabled): model.setLaunchAtLogin(enabled)
        case let .inspectedZone(zone): model.setInspectedZone(zone)
        }
    }

    /// A paused stream may not publish the updated appearance synchronously.
    func chooseAppearance(_ next: PanelAppearance) -> ScreenSnapshot? {
        guard selection.showSettingsSheet, next != appearance else { return nil }
        model.setPanelAppearance(next)
        guard let screen = appliedData?.screen, screen.panelAppearance != next else { return nil }
        return screen
    }

    @discardableResult func apply(_ snapshot: ScreenSnapshot) -> PanelData {
        var screen = snapshot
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
                          stratum: selection.stratum, showSettingsSheet: selection.showSettingsSheet,
                          canGoBack: !crumbs.isEmpty)
    }

    func releaseData() { appliedData = nil }

    func prepareForHUDExpand() {
        selection.showSettingsSheet = false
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
                                      messageIsError: row.messageIsError, share: liveShare(target))
    }

    /// Live CPU share of an agent's sessions in the process tree (`tree.total(pids)`). Nil while it has none.
    func liveShare(_ target: AgentTarget) -> (sessions: Int, cpu: Double)? {
        guard let tree = screen.tree else { return nil }
        let sessions = ProcessTreeRows.sessions(of: target, in: tree)
        guard !sessions.isEmpty else { return nil }
        return (sessions.count, tree.total(sessions.map(\.agentPid)).cpuPercent ?? 0)
    }
}
