import AppKit
@_spi(Fixtures) import CydeckCore
import os
import Swiftal
import Testing
@testable import CydeckMenu

/// The consent dialog and the CYDECK process review, and the plates of the Deus Ex settings sheet.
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
    private func snapshot<V: SwiftalView>(_ root: V, _ viewport: Size2D, _ name: String, clear: ColorRGBA) throws {
        guard let directory = ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"] else { return }
        let shot = try SwiftalSnapshot.render(root: root, viewport: viewport, scale: 2, clearColor: clear)
        let png = try #require(NSBitmapImageRep(cgImage: shot.image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    // MARK: Dialog

    @Test(arguments: [L10n.Language.en, .ko])
    func dialogTextStaysInsideTheWindow(language: L10n.Language) throws {
        let window = Rect2D(width: dialogViewport.width, height: dialogViewport.height)
        let inset = Float(S.dialogInset)
        for content in try dialogs(language) {
            for mode in Self.dialogOptions {
                let scene = SwiftalEngine(root: dialog(content, options(mode), language), viewport: dialogViewport).buildSceneSync()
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

    @Test func dialogButtonsFireOnce() throws {
        let fired = OSAllocatedUnfairLock(initialState: [String]())
        let content = try #require(try dialogs(.en).first)
        let engine = SwiftalEngine(root: dialog(content, cancel: { fired.withLock { $0.append("cancel") } },
                                                confirm: { fired.withLock { $0.append("confirm") } }), viewport: dialogViewport)
        let scene = engine.buildSceneSync()
        for (id, expected) in [("dialog.cancel", ["cancel"]), ("dialog.confirm", ["cancel", "confirm"])] {
            let frame = try node(id, in: scene).frame
            #expect(engine.handleTap(at: Point2D(x: frame.midX, y: frame.midY)))
            #expect(fired.withLock { $0 } == expected)
        }
    }

    // MARK: TRACE

    @Test func agentChipUsesTheCardInk() throws {
        let screen = try PanelFixtures.processScreen()
        let tree = try #require(screen.tree)
        var process = SwiftalProcessPanelState()
        process.reveal(4821, token: tree.nodes[4821]?.startToken, in: tree)
        let state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: 320, height: 760), stratum: .processes,
                                      processState: process, pinnedPhase: 0, language: .en)
        let module = SwiftalProcessModuleView(panel: state, controller: .init(process), terminate: { _ in }, jumpToAgent: { _ in })
        let scene = SwiftalEngine(root: module, viewport: .init(width: 320, height: 1600)).buildSceneSync()
        let chip = try node("process.originAgent", in: scene).frame
        let plate = try #require(scene.primitives.first { $0.kind == .chamferRect && $0.frame == chip })
        let title = try #require(scene.textRuns.first { $0.text.hasPrefix("▸ AGENT") })
        #expect(plate.fill == Ink.surface.rgba && plate.borderColor == Ink.green.rgba)
        #expect(title.color == Ink.green.rgba)
        #expect(scene.textRuns.contains { $0.font.family == "Orbitron-Bold" })
    }

    // MARK: Settings and readouts

    @Test func warningAndErrorInksDiffer() {
        #expect(HistorySheet.inkColor(.amber) != HistorySheet.inkColor(.danger))
        #expect(HistorySheet.inkColor(.amber) == HistoryFoundry.amberWarm && HistorySheet.inkColor(.magenta) == HistoryFoundry.rustBright)
        #expect(HistorySheet.inkColor(.text) == HistoryFoundry.ivory && HistorySheet.inkColor(.muted) == HistoryFoundry.parchment)
        #expect(HistorySheet.inkColor(.cyan) == HistoryFoundry.verdigrisBright)
    }

    @Test(arguments: [AccessibilityRole.checkBox, .radioButton, .button])
    func disabledControlsFade(_ role: AccessibilityRole) {
        func opacities(enabled: Bool) -> Set<Float> {
            let control = HistorySheet.control("probe", "Probe", 120, label: "Probe", help: nil, role: role, selected: false,
                                               enabled: enabled, options: .init()) {}
            let scene = SwiftalEngine(root: control, viewport: .init(width: 120, height: 34)).buildSceneSync()
            // The hidden hover reticle is a separate layer. The control's own drawing shares its label's group.
            let group = scene.textRuns.first?.scrollGroup
            return Set(scene.textRuns.map(\.opacity) + scene.primitives.filter { $0.scrollGroup == group }.map(\.opacity))
        }
        #expect(opacities(enabled: true) == [1])
        #expect(opacities(enabled: false) == [0.5])
    }

    @Test(arguments: [CGFloat(320), 380], [L10n.Language.en, .ko])
    func loginMessageHasAPlateInItsSeverityInk(width: CGFloat, language: L10n.Language) throws {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .dem
        for (key, isError) in [("login.approval", false), ("login.install", true)] {
            let text = L10n.withLocale(language.rawValue) { L10n.text(key) }
            screen.launchAtLogin.message = text
            screen.launchAtLogin.messageIsError = isError
            let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: width, height: 760),
                                          showSettingsSheet: true, pinnedPhase: 0, language: language)
            let root = SwiftalMainPanelView(state: state, streams: .init(screen))
            let scene = SwiftalEngine(root: root, viewport: .init(width: Float(width), height: 760)).buildSceneSync()
            try snapshot(root, .init(width: Float(width), height: 760), "settings-\(key)-\(language.rawValue)-\(Int(width))",
                         clear: ColorRGBA(hex: 0xFFFFFF))
            let run = try #require(scene.textRuns.first { $0.text == text })
            #expect(run.color == (isError ? HistoryFoundry.rustBright : HistoryFoundry.amberWarm))
            #expect(scene.primitives.contains {
                $0.fill == HistoryFoundry.sootCharcoal && $0.opacity == 1 && $0.scrollGroup == run.scrollGroup && contains($0.frame, run.frame)
            })
        }
    }

    @Test func lowPowerDialogEmitsNoGlassEffectsOrGlow() {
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
        let scene = SwiftalEngine(root: view, viewport: Size2D(width: Float(S.dialogWidth), height: Float(S.dialogHeight))).buildSceneSync()
        #expect(!scene.primitives.isEmpty)
        #expect(!scene.primitives.contains { $0.kind == .glassPanel })
        #expect(!scene.primitives.contains { $0.effect != nil })
        #expect(!scene.primitives.contains { $0.glowRadius > 0 })
    }
}
