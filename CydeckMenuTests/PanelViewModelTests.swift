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

    /// The model forgets the processes as soon as a person chooses CYDECK. The DEM screen still folds then, with its figures.
    @Test func theThemeThatLeavesKeepsItsProcesses() throws {
        let source = try source(), panel = PanelViewModel(model: source)
        var screen = source.screen
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: .now, rows: [.cpu: [ZoneProcessRow(pid: 1, name: "WindowServer", fraction: 0.4, primaryValue: 42)]], isPrimed: true)
        panel.apply(screen)
        panel.chooseAppearance(.cydeck)
        #expect(source.screen.zoneProcesses == .empty)
        #expect(panel.apply(source.screen).screen.zoneProcesses == screen.zoneProcesses)
        // Back to DEM before any scan, and off again.
        panel.chooseAppearance(.dem)
        #expect(source.screen.zoneProcesses == .empty && panel.apply(source.screen).screen.zoneProcesses == screen.zoneProcesses)
        panel.chooseAppearance(.cydeck)
        // A scan that comes at once has the memory rows only.
        var partial = source.screen
        partial.zoneProcesses = ZoneProcessSnapshot(observedAt: .now, rows: [.memory: []], isPrimed: false, primedZones: [.memory])
        let kept = panel.apply(partial).screen.zoneProcesses
        #expect(kept.rows[.cpu] == screen.zoneProcesses.rows[.cpu] && kept.isPrimed(for: .cpu))
        // The person changes their mind before the next whole scan.
        partial.panelAppearance = .dem
        #expect(panel.apply(partial).screen.zoneProcesses.rows[.cpu] == screen.zoneProcesses.rows[.cpu])
        #expect(panel.adoptAppearance() && panel.apply(source.screen).screen.zoneProcesses == .empty)
    }
}
