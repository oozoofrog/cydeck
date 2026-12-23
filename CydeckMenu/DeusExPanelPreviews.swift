#if DEBUG
import AppKit
import CydeckCore
import Foundation
import Swiftal
import SwiftUI

/// Deterministic Xcode Canvas hosts for the two Deus Ex Machina screens: the B1 + B2 board and its CFG sheet.
@MainActor
enum DeusExPreviewFixtures {
    static func panelState(settings: Bool = false, stressed: Bool = false, lowPower: Bool = false,
                           width: CGFloat = S.panelWidth, language: L10n.Language = .ko) throws -> SwiftalPanelState {
        var screen = try stressed ? PanelFixtures.cyberpsychosisScreen() : PanelFixtures.screen()
        screen.panelAppearance = .dem
        var options = DisplayOptions()
        options.lowPower = lowPower
        return SwiftalPanelState(
            data: PanelData(screen),
            theme: Theme(options: options),
            size: CGSize(width: width, height: settings ? S.panelHeight : HistoryBoard.panelHeight),
            showSettingsSheet: settings,
            language: language
        )
    }

    static func hostPanel(settings: Bool = false, stressed: Bool = false, lowPower: Bool = false) -> NSView {
        do {
            let state = try panelState(settings: settings, stressed: stressed, lowPower: lowPower)
            let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
            let host = try SwiftalHostView(root: root, clearColor: .clear, context: SwiftalMetalContext.shared())
            let viewport = Size2D(width: Float(state.size.width), height: Float(state.size.height))
            let scene = host.engine.buildSceneSync(viewport: viewport, scale: 2)
            host.wantsLayer = true
            host.layer?.contentsGravity = .resizeAspect
            host.layer?.contents = try host.metalView.renderer.renderOffscreen(scene: scene)
            return host
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }
}

#Preview("Deus Ex · B1 + B2 보드", traits: .fixedLayout(width: 360, height: 280)) {
    DeusExPreviewFixtures.hostPanel()
}

#Preview("Deus Ex · 보드 과부하", traits: .fixedLayout(width: 360, height: 280)) {
    DeusExPreviewFixtures.hostPanel(stressed: true)
}

#Preview("Deus Ex · 보드 저전력", traits: .fixedLayout(width: 360, height: 280)) {
    DeusExPreviewFixtures.hostPanel(lowPower: true)
}

#Preview("Deus Ex · CFG", traits: .fixedLayout(width: 360, height: 690)) {
    DeusExPreviewFixtures.hostPanel(settings: true)
}
#endif
