import AppKit
@_spi(Fixtures) import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

/// The consent dialog and the CYDECK process review.
@MainActor @Suite(.serialized) struct ThemeConsistencyTests {
    // MARK: Fixtures

    private static let contrast = DisplayOptions(increaseContrast: true)
    nonisolated private static let dialogOptions = ["default", "contrast", "opaque"]

    private func options(_ name: String) -> DisplayOptions {
        DisplayOptions(increaseContrast: name == "contrast", reduceTransparency: name == "opaque")
    }

    private func dialogs(_ language: L10n.Language) throws -> [DialogContent] {
        let row = try #require(try PanelFixtures.processScreen().orphans?.processes.first)
        let conflict = AppModel.AgentRow(state: .nameConflict(registered: "/usr/local/bin/cydeck mcp"), fingerprint: "0123456789ab")
        return try L10n.withLocale(language.rawValue) {
            [TerminationConsent(row: row).dialog,
             try #require(ReplacementConsent(target: .claudeDesktop, row: conflict)).dialog]
        }
    }

    private func dialog(_ content: DialogContent, _ options: DisplayOptions = .init(),
                        _ language: L10n.Language = .en, cancel: @escaping @Sendable () -> Void = {},
                        confirm: @escaping @Sendable () -> Void = {}) -> SwiftalDialogView {
        SwiftalDialogView(content: content, theme: Theme(options: options),
                          size: CGSize(width: S.dialogWidth, height: S.dialogHeight),
                          cancelLabel: L10n.withLocale(language.rawValue) { L10n.text("action.cancel") },
                          cancel: cancel, confirm: confirm)
    }

    private let dialogViewport = Size2D(width: Float(S.dialogWidth), height: Float(S.dialogHeight))

    private func measured(_ run: TextRun) -> Float {
        CoreTextMeasurer.shared.measure(run.text, font: run.font).width
    }

    private func contains(_ outer: Rect2D, _ inner: Rect2D) -> Bool {
        inner.x >= outer.x - 0.5 && inner.maxX <= outer.maxX + 0.5 && inner.y >= outer.y - 0.5 && inner.maxY <= outer.maxY + 0.5
    }

    private func node(_ id: String, in scene: RenderScene) throws -> AccessibilityNode {
        try #require(scene.accessibilityNodes.first { $0.identifier == id }, "missing \(id)")
    }

    /// Written only when `CYDECK_HISTORY_SNAPSHOTS` names a directory.
    private func snapshot<V: SwiftalView>(_ root: V, _ viewport: Size2D, _ name: String, clear: ColorRGBA) async throws {
        guard let directory = ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"] else { return }
        let shot = try await SwiftalSnapshot.render(root: root, viewport: viewport, scale: 2, clearColor: clear)
        let png = try #require(NSBitmapImageRep(cgImage: shot.image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    // MARK: Dialog

    @Test(arguments: [L10n.Language.en, .ko])
    func dialogTextStaysInsideTheWindow(language: L10n.Language) async throws {
        let window = Rect2D(width: dialogViewport.width, height: dialogViewport.height)
        let inset = Float(S.dialogInset)
        for content in try dialogs(language) {
            for mode in Self.dialogOptions {
                let scene = await SwiftalEngine(root: dialog(content, options(mode), language), viewport: dialogViewport).buildScene()
                #expect(scene.scrollOverflow == 0)
                try #require(scene.textRuns.count >= 6 + content.details.count - 1)
                for run in scene.textRuns {
                    #expect(contains(window, run.frame), "\(run.text)")
                    #expect(run.frame.x >= inset - 0.5 && run.frame.maxX <= window.width - inset + 0.5, "\(run.text)")
                    if run.lineLimit == 1 { #expect(measured(run) <= run.frame.width + 0.5, "\(run.text)") }
                }
                for id in ["dialog.cancel", "dialog.confirm"] {
                    let button = try node(id, in: scene)
                    #expect(contains(window, button.frame), "\(id)")
                }
            }
        }
    }

    @Test func dialogButtonsFireOnce() async throws {
        nonisolated(unsafe) var fired: [String] = []
        let content = try #require(try dialogs(.en).first)
        let engine = SwiftalEngine(root: dialog(content, cancel: { fired.append("cancel") },
                                                confirm: { fired.append("confirm") }), viewport: dialogViewport)
        let scene = await engine.buildScene()
        for (id, expected) in [("dialog.cancel", ["cancel"]), ("dialog.confirm", ["cancel", "confirm"])] {
            let frame = try node(id, in: scene).frame
            #expect(engine.handleTap(at: Point2D(x: frame.midX, y: frame.midY)))
            #expect(fired == expected)
        }
    }

    // MARK: TRACE

    @Test func agentChipUsesTheCardInk() async throws {
        let screen = try PanelFixtures.processScreen()
        let tree = try #require(screen.tree)
        var process = SwiftalProcessPanelState()
        process.reveal(4821, token: tree.nodes[4821]?.startToken, in: tree)
        let state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: 320, height: 760), stratum: .processes,
                                      processState: process, pinnedPhase: 0, language: .en)
        let module = SwiftalProcessModuleView(panel: state, controller: .init(process), terminate: { _ in }, jumpToAgent: { _ in })
        let scene = await SwiftalEngine(root: module, viewport: .init(width: 320, height: 1600)).buildScene()
        let chip = try node("process.originAgent", in: scene).frame
        let plate = try #require(scene.primitives.first { $0.kind == .chamferRect && $0.frame == chip })
        let title = try #require(scene.textRuns.first { $0.text.hasPrefix("▸ Agent") })
        #expect(plate.fill == Ink.surface.rgba && plate.borderColor == Ink.green.rgba)
        #expect(title.color == Ink.green.rgba)
        #expect(scene.textRuns.contains { $0.font.family == "Orbitron-Bold" })
    }

    // MARK: Low Power

    @Test func lowPowerDialogEmitsNoGlassEffectsOrGlow() async {
        let dialog = DialogContent(
            title: "Confirm action",
            message: "Low power confirmation test.",
            details: [.init(label: "PID: ", value: "12345")],
            note: "No glass or shader effects allowed.",
            destructiveLabel: "Quit"
        )
        var options = DisplayOptions()
        options.lowPower = true
        options.load = .stasis
        let view = SwiftalDialogView(content: dialog, theme: Theme(options: options),
                                     size: CGSize(width: S.dialogWidth, height: S.dialogHeight),
                                     cancelLabel: "Cancel", cancel: {}, confirm: {})
        let scene = await SwiftalEngine(root: view, viewport: Size2D(width: Float(S.dialogWidth), height: Float(S.dialogHeight))).buildScene()
        #expect(!scene.primitives.isEmpty)
        #expect(!scene.primitives.contains { $0.kind == .glassPanel })
        #expect(!scene.primitives.contains { $0.effect != nil })
        #expect(!scene.primitives.contains { $0.glowRadius > 0 })
    }
}
