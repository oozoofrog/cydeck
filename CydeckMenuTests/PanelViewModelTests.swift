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

    @Test func aThemeChoiceDiscardsTheBreadcrumbs() throws {
        let source = try Source()
        let panel = PanelViewModel(model: source)
        panel.apply(source.screen)
        panel.pushCrumb(process: .init(), focusID: nil)
        panel.chooseAppearance(.dem)
        #expect(!panel.adoptAppearance())
        panel.chooseAppearance(.cydeck)
        #expect(panel.appearance == .dem && panel.chosenAppearance == .cydeck, "the old screen leaves first")
        #expect(panel.adoptAppearance())
        panel.apply(source.screen)
        let next = try state(panel)
        #expect(source.screen.panelAppearance == .cydeck && next.data.screen.panelAppearance == .cydeck)
        #expect(panel.crumbs.isEmpty && !next.canGoBack)
    }
}
