#if DEBUG
import AppKit
import CydeckCore
import Foundation
import Swiftal

/// Deterministic hosts for the Deus Ex Machina board (B1 + B2) in `Cydeck/Previews.swift`.
@MainActor
enum DeusExPreviewFixtures {
    static func panelState(stressed: Bool = false, lowPower: Bool = false,
                           width: CGFloat = S.panelWidth, language: L10n.Language = .ko) throws -> SwiftalPanelState {
        var screen = try stressed ? PanelFixtures.cyberpsychosisScreen() : PanelFixtures.screen()
        screen.panelAppearance = .dem
        var options = DisplayOptions()
        options.lowPower = lowPower
        return SwiftalPanelState(
            data: PanelData(screen),
            theme: Theme(options: options),
            size: CGSize(width: width, height: HistoryBoard.panelHeight),
            language: language
        )
    }

    static func hostPanel(stressed: Bool = false, lowPower: Bool = false) -> NSView {
        do {
            let state = try panelState(stressed: stressed, lowPower: lowPower)
            let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
            return CanvasView(try SwiftalHostView(root: root, clearColor: .clear, context: SwiftalMetalContext.shared()))
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }
}
#endif
