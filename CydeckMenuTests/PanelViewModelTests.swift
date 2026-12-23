import Combine
import Foundation
import Testing
import CydeckCore
@testable import CydeckMenu

@MainActor
struct PanelViewModelTests {
    /// Synchronous inputs keep these state transitions independent of windows and sampling services.
    @MainActor private final class Source: PanelModel {
        var screen = ScreenSnapshot()
        let screenUpdates = PassthroughSubject<ScreenSnapshot, Never>()

        init() throws {
            screen = try PanelFixtures.screen()
            screen.panelAppearance = .dem
        }

        func setExposed(_ id: String, exposed: Bool) -> Bool { false }
        func refresh() {}
        func perform(_ action: AppModel.Action, _ target: AgentTarget) {}
        func refreshRegistrations() {}
        func setMenuBarOptions(_ next: MenuBarOptions) {}
        func setOverlayOptions(_ next: OverlayHUDOptions) {}
        func setPanelAppearance(_ appearance: PanelAppearance) { screen.panelAppearance = appearance }
        func setCRTEffectEnabled(_ enabled: Bool) {}
        func setDebugZoneLabelsEnabled(_ enabled: Bool) { screen.debugZoneLabelsEnabled = enabled }
        func setICEShield(_ level: ICEShieldLevel) {}
        func setSoundEnabled(_ enabled: Bool) { screen.soundEnabled = enabled }
        func openLoginItemsSettings() {}
        func setLaunchAtLogin(_ enabled: Bool) {}
    }

    private func state(_ panel: PanelViewModel) throws -> SwiftalPanelState {
        let data = try #require(panel.appliedData)
        return panel.makeState(data, theme: Theme(), size: CGSize(width: 380, height: 680))
    }

    @Test func onlySettingsCanChangeTheThemeAndDiscardTheBreadcrumbs() throws {
        let source = try Source()
        let panel = PanelViewModel(model: source)
        panel.apply(source.screen)
        panel.pushCrumb(process: .init(), focusID: nil)
        #expect(panel.chooseAppearance(.cydeck) == nil)
        #expect(source.screen.panelAppearance == .dem)
        panel.send(.settings(true))
        panel.send(.sound(false))
        #expect(!source.screen.soundEnabled)
        let snapshot = try #require(panel.chooseAppearance(.cydeck))
        panel.apply(snapshot)
        let settings = try state(panel)
        #expect(settings.showSettingsSheet && settings.data.screen.panelAppearance == .cydeck)
        #expect(panel.crumbs.isEmpty && !settings.canGoBack)
    }
}
