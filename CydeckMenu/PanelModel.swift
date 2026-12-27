import Combine
import CydeckCore
import Foundation

/// Live data and effects consumed by a panel view model.
@MainActor protocol PanelModel: AnyObject {
    var screen: ScreenSnapshot { get }
    var screenUpdates: PassthroughSubject<ScreenSnapshot, Never> { get }
    @discardableResult func setExposed(_ id: String, exposed: Bool) -> Bool
    func refresh()
    func perform(_ action: AppModel.Action, _ target: AgentTarget)
    func refreshRegistrations()
    func setOverlayOptions(_ next: OverlayHUDOptions)
    func setPanelAppearance(_ appearance: PanelAppearance)
    func setCRTEffectEnabled(_ enabled: Bool)
    func setDebugZoneLabelsEnabled(_ enabled: Bool)
    func setInspectedZone(_ zone: MetricID?)
    func setProcessScreen(_ open: Bool)
}

extension PanelModel {
    func setCRTEffectEnabled(_ enabled: Bool) {}
    func setDebugZoneLabelsEnabled(_ enabled: Bool) {}
    func setInspectedZone(_ zone: MetricID?) {}
    func setProcessScreen(_ open: Bool) {}
}

extension AppModel: PanelModel {}
