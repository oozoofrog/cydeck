import Combine
import Foundation
import Testing
import CydeckCore
@testable import CydeckMenu

@MainActor
struct PanelViewModelTests {
    /// Synchronous inputs keep these state transitions independent of windows and sampling services.
    private func source() throws -> PanelModel {
        let model = PanelModel()
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .dem
        model.show(screen)
        return model
    }

    private func state(_ panel: PanelViewModel) throws -> SwiftalPanelState {
        let data = try #require(panel.appliedData)
        return panel.makeState(data, theme: Theme(), size: CGSize(width: 380, height: 680))
    }

    @Test func aThemeChoiceDiscardsTheBreadcrumbs() throws {
        let source = try source()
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
