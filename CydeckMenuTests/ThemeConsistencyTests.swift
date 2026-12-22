import AppKit
@_spi(Fixtures) import CydeckCore
import os
import Swiftal
import Testing
@testable import CydeckMenu

/// The consent dialog and the Deus Ex sub-views use one material language per theme.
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

    private func dialog(_ content: DialogContent, _ appearance: PanelAppearance, _ options: DisplayOptions = .init(),
                        _ language: L10n.Language = .en, cancel: @escaping @Sendable () -> Void = {},
                        confirm: @escaping @Sendable () -> Void = {}) -> SwiftalDialogView {
        SwiftalDialogView(content: content, theme: Theme(options: options), appearance: appearance,
                          size: CGSize(width: S.dialogWidth, height: S.dialogHeight),
                          cancelLabel: L10n.withLocale(language.rawValue) { L10n.text("action.cancel") },
                          cancel: cancel, confirm: confirm)
    }

    private let dialogViewport = Size2D(width: Float(S.dialogWidth), height: Float(S.dialogHeight))

    /// Rebuilds the module in the requested language on Swiftal's layout pass, like the panel does.
    private struct Review: SwiftalView {
        let module: SwiftalProcessModuleView

        var body: some SwiftalView {
            L10n.withLocale(module.panel.language.rawValue) { module.memoryReview }
        }
    }

    private func review(_ screen: ScreenSnapshot, _ process: SwiftalProcessPanelState, width: CGFloat,
                        language: L10n.Language = .en, options: DisplayOptions = .init(),
                        jump: (@Sendable (AgentTarget) -> Void)? = nil) -> (root: Review, scene: RenderScene) {
        let state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                      size: CGSize(width: width, height: 760), stratum: .processes,
                                      processState: process, pinnedPhase: 0, language: language)
        let root = Review(module: SwiftalProcessModuleView(panel: state, controller: .init(process),
                                                           terminate: { _ in }, jumpToAgent: jump))
        return (root, SwiftalEngine(root: root, viewport: .init(width: Float(width), height: 1600)).buildSceneSync())
    }

    private func colors(_ scene: RenderScene) -> Set<ColorRGBA> {
        Set(scene.primitives.flatMap { [$0.fill, $0.borderColor] } + scene.textRuns.map(\.color))
    }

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

    @Test(arguments: [L10n.Language.en, .ko], dialogOptions)
    func dialogUsesOnlyItsOwnThemeMaterials(language: L10n.Language, mode: String) throws {
        let neonInk: Set<ColorRGBA> = [Ink.ground.rgba, Ink.surface.rgba]
        for (index, content) in try dialogs(language).enumerated() {
            let neon = SwiftalEngine(root: dialog(content, .cydeck, options(mode), language), viewport: dialogViewport).buildSceneSync()
            let castRoot = dialog(content, .his, options(mode), language)
            let cast = SwiftalEngine(root: castRoot, viewport: dialogViewport).buildSceneSync()
            try snapshot(castRoot, dialogViewport, "dialog-\(language.rawValue)-\(mode)-\(index)", clear: SwiftalDialogView.ground(.his))

            // The neon dialog has every forbidden material, so the checks on the cast dialog are not vacuous.
            #expect(neon.textRuns.contains { $0.font.family?.hasPrefix("Orbitron") == true })
            #expect(neon.primitives.contains { $0.effect?.kind == .stripes })
            #expect(neon.primitives.contains { $0.kind == .glassPanel })
            #expect(colors(neon).isSuperset(of: neonInk))

            #expect(!cast.textRuns.contains { $0.font.family?.hasPrefix("Orbitron") == true })
            #expect(!cast.primitives.contains { $0.effect != nil || $0.kind == .glassPanel })
            #expect(colors(cast).isDisjoint(with: Ink.allCases.map(\.rgba)))
            #expect(cast.meshes3D.isEmpty, "a PID or fingerprint is not a split-flap reading")

            #expect(Set(neon.accessibilityNodes.compactMap(\.identifier)) == Set(cast.accessibilityNodes.compactMap(\.identifier)))
            #expect(neon.textRuns.map(\.text) == cast.textRuns.map(\.text))
            for detail in content.details {
                let run = try #require(cast.textRuns.first { $0.text == detail.label + detail.value })
                #expect(run.color == HistoryFoundry.verdigrisBright && run.font.monospaced)
            }
        }
        #expect(SwiftalDialogView.ground(.his) == HistoryFoundry.sootCharcoal)
        #expect(SwiftalDialogView.ground(.cydeck) == Ink.ground.rgba)
    }

    @Test(arguments: [L10n.Language.en, .ko], PanelAppearance.allCases)
    func dialogTextStaysInsideTheWindow(language: L10n.Language, appearance: PanelAppearance) throws {
        let window = Rect2D(width: dialogViewport.width, height: dialogViewport.height)
        let inset = Float(S.dialogInset)
        for content in try dialogs(language) {
            for mode in Self.dialogOptions {
                let scene = SwiftalEngine(root: dialog(content, appearance, options(mode), language), viewport: dialogViewport).buildSceneSync()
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
                    if appearance == .his { #expect(button.frame.maxY <= window.height - inset + 0.5, "\(id) clears the rim") }
                }
            }
        }
    }

    @Test func dialogBordersThickenWithIncreasedContrast() throws {
        let content = try #require(try dialogs(.en).first)
        func borders(_ options: DisplayOptions) throws -> [Float] {
            let scene = SwiftalEngine(root: dialog(content, .his, options), viewport: dialogViewport).buildSceneSync()
            var widths: [Float] = []
            for id in ["dialog.cancel", "dialog.confirm"] {
                let frame = try node(id, in: scene).frame
                widths.append(scene.primitives.filter { $0.frame == frame }.map(\.borderWidth).max() ?? 0)
            }
            let well = try #require(scene.primitives.first { $0.fill == HistoryFoundry.rivetShadow && $0.kind == .roundedRect && $0.frame.height > 48 })
            widths.append(scene.primitives.filter { $0.frame == well.frame }.map(\.borderWidth).max() ?? 0)
            let shell = Rect2D(width: dialogViewport.width, height: dialogViewport.height).expanded(-2)
            widths.append(scene.primitives.filter { $0.frame == shell }.map(\.borderWidth).max() ?? 0)
            return widths
        }
        let normal = try borders(.init()), strong = try borders(Self.contrast)
        #expect(normal.prefix(3).allSatisfy { $0 == 1 }, "\(normal)")
        #expect(strong.allSatisfy { $0 >= 2 }, "\(strong)")
    }

    @Test(arguments: PanelAppearance.allCases)
    func dialogButtonsFireOnce(_ appearance: PanelAppearance) throws {
        let fired = OSAllocatedUnfairLock(initialState: [String]())
        let content = try #require(try dialogs(.en).first)
        let engine = SwiftalEngine(root: dialog(content, appearance, cancel: { fired.withLock { $0.append("cancel") } },
                                                confirm: { fired.withLock { $0.append("confirm") } }), viewport: dialogViewport)
        let scene = engine.buildSceneSync()
        for (id, expected) in [("dialog.cancel", ["cancel"]), ("dialog.confirm", ["cancel", "confirm"])] {
            let frame = try node(id, in: scene).frame
            #expect(engine.handleTap(at: Point2D(x: frame.midX, y: frame.midY)))
            #expect(fired.withLock { $0 } == expected)
        }
    }

    // MARK: TRACE and ORPHAN

    @Test(arguments: [CGFloat(320), 380], [L10n.Language.en, .ko])
    func reviewTextSitsOnAnOpaquePlate(width: CGFloat, language: L10n.Language) throws {
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .his
        let tree = try #require(screen.tree)
        let culprit = try #require(tree.nodes[4821])
        var trace = SwiftalProcessPanelState(alerts: true)
        trace.reveal(4821, token: culprit.startToken, in: tree)
        let inset = Float(S.panelInset)
        for (name, process) in [("trace", trace), ("trace-off", SwiftalProcessPanelState(tab: .trace)),
                                ("orphan", SwiftalProcessPanelState(tab: .orphan))] {
            for options in [DisplayOptions(), Self.contrast] {
                let (root, scene) = review(screen, process, width: width, language: language, options: options)
                if options == .init() {
                    try snapshot(root, .init(width: Float(width), height: 900), "review-\(name)-\(language.rawValue)-\(Int(width))",
                                 clear: ColorRGBA(hex: 0xFFFFFF))
                }
                let plate = try #require(scene.primitives.first {
                    $0.kind == .chamferRect && $0.fill == HistoryFoundry.sootCharcoal && $0.frame.width >= Float(width) - 2 * inset - 2.5
                })
                #expect(plate.opacity == 1 && plate.fill.a == 1)
                try #require(scene.textRuns.count > 5)
                for run in scene.textRuns {
                    #expect(contains(plate.frame, run.frame), "\(name): \(run.text)")
                    #expect(run.font.family == nil, "\(name): \(run.text)")
                    // Process names may shorten in the middle. Captions, values and controls may not.
                    let isName = tree.nodes.values.contains { !$0.name.isEmpty && run.text.contains($0.name) }
                    if run.lineLimit == 1 && !isName {
                        #expect(measured(run) <= run.frame.width + 0.5, "\(name): \(run.text) \(measured(run)) in \(run.frame.width)")
                    }
                }
                #expect(colors(scene).isDisjoint(with: Ink.allCases.map(\.rgba)))
                let wells = scene.primitives.filter { $0.kind == .chamferRect && $0.fill == HistoryFoundry.rivetShadow && $0.borderWidth > 0 }
                let rim = name == "orphan" ? HistoryFoundry.rustBright : HistoryFoundry.brass
                #expect(wells.count == (name == "trace-off" ? 0 : 2), "\(name)")
                #expect(wells.allSatisfy { $0.borderColor == rim && $0.borderWidth == (options.increaseContrast ? 2 : 1) }, "\(name)")
            }
        }
        // Control: the neon review has no Foundry plate.
        screen.panelAppearance = .cydeck
        #expect(!colors(review(screen, trace, width: width).scene).contains(HistoryFoundry.sootCharcoal))
    }

    @Test(arguments: [CGFloat(320), 380])
    func unknownHeatDiffersFromZero(width: CGFloat) throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .his
        let tree = ProcessTree(fixture: [
            .init(pid: 101, ppid: 1, name: "unknown", started: now - 60, cpuPercent: nil),
            .init(pid: 102, ppid: 1, name: "zero", started: now - 60, cpuPercent: 0),
            .init(pid: 103, ppid: 1, name: "busy", started: now - 60, cpuPercent: 40)
        ], sessions: [], at: now)
        screen.tree = tree
        let scene = review(screen, .init(tab: .trace, metric: .cpu, expanded: ["unknown", "other"]), width: width).scene
        func track(_ pid: Int32) throws -> Set<ColorRGBA> {
            let row = try node("process.tree." + (try #require(tree.nodes[pid])).identity, in: scene).frame
            let slots = scene.primitives.filter { $0.kind == .roundedRect && $0.frame.height == 5 && contains(row, $0.frame) }
            try #require(!slots.isEmpty)
            return Set(slots.map(\.fill))
        }
        #expect(try track(101) == [HistoryFoundry.brassDark])
        #expect(try track(102) == [HistoryFoundry.castIron])
        #expect(try !track(103).isSubset(of: [HistoryFoundry.castIron, HistoryFoundry.brassDark]), "a measured load fills its slots")
        #expect(HistoryFoundry.castIron != HistoryFoundry.sootCharcoal)
    }

    @Test(arguments: PanelAppearance.allCases)
    func agentChipFollowsTheTheme(_ appearance: PanelAppearance) throws {
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = appearance
        let tree = try #require(screen.tree)
        var process = SwiftalProcessPanelState()
        process.reveal(4821, token: tree.nodes[4821]?.startToken, in: tree)
        let scene = review(screen, process, width: 320, jump: { _ in }).scene
        let chip = try node("process.originAgent", in: scene).frame
        let plate = try #require(scene.primitives.first { $0.kind == .chamferRect && $0.frame == chip })
        let title = try #require(scene.textRuns.first { $0.text.hasPrefix("▸ AGENT") })
        let his = appearance == .his
        #expect(plate.fill == (his ? HistoryFoundry.sootCharcoal : Ink.surface.rgba))
        #expect(plate.borderColor == (his ? HistoryFoundry.brass : Ink.green.rgba))
        #expect(title.color == (his ? HistoryFoundry.verdigrisBright : Ink.green.rgba))
        #expect(scene.textRuns.contains { $0.font.family == "Orbitron-Bold" } == !his)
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

    private func flaps(_ scene: RenderScene, _ id: String) -> Int {
        scene.meshes3D.filter { $0.id.hasPrefix("his.flap." + id + ".") }.count
    }

    @Test func versionIsEngraved() throws {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .his
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 320, height: 760), showSettingsSheet: true, pinnedPhase: 0)
        let panel = SwiftalMainPanelView(state: state, streams: .init(screen))
        let title = "Cydeck v1.19.0 · Stable"
        let viewport = Size2D(width: 320, height: 40)
        // Test hosts have no app version, so the readout gets the shipped title directly.
        let status = SwiftalEngine(root: panel.statusReadout(title), viewport: viewport).buildSceneSync()
        #expect(status.textRuns.map(\.text) == [title] && flaps(status, "settings.status") == 0)
        let mechanical = HistoryReadout("settings.status", 140, 18) { f, out in
            out.sheetText(title, f, HistoryFoundry.labelFont(11), HistorySheet.ink)
        }
        #expect(flaps(SwiftalEngine(root: mechanical, viewport: viewport).buildSceneSync(), "settings.status") > 0)
        let settings = SwiftalEngine(root: panel, viewport: .init(width: 320, height: 760)).buildSceneSync()
        #expect(settings.accessibilityNodes.contains { $0.identifier == "panel.status" } && flaps(settings, "settings.status") == 0)
    }

    @Test(arguments: [L10n.Language.en, .ko])
    func memoryProseIsEngravedAndTheReadoutIsMechanical(_ language: L10n.Language) throws {
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .his
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 320, height: 760), memoryPanel: .details,
                                      canGoBack: true, pinnedPhase: 0, language: language)
        let scene = SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                  viewport: .init(width: 320, height: 760)).buildSceneSync()
        let prose = L10n.withLocale(language.rawValue) { L10n.text("memory.state.timeout") }
        #expect(prose.contains("55") && scene.textRuns.contains { $0.text == prose })
        for id in ["timeout", "hint", "hint2", "top", "command"] { #expect(flaps(scene, "memory." + id) == 0, "\(id)") }
        #expect(flaps(scene, "memory.readout") > 0)
    }

    @Test(arguments: [CGFloat(320), 380], [L10n.Language.en, .ko])
    func loginMessageHasAPlateInItsSeverityInk(width: CGFloat, language: L10n.Language) throws {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .his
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

    @Test(arguments: PanelAppearance.allCases)
    func lowPowerDialogEmitsNoGlassEffectsOrGlow(_ appearance: PanelAppearance) {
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
        let view = SwiftalDialogView(content: dialog, theme: Theme(options: options), appearance: appearance,
                                     size: CGSize(width: S.dialogWidth, height: S.dialogHeight),
                                     cancelLabel: "Cancel", cancel: {}, confirm: {})
        let scene = SwiftalEngine(root: view, viewport: Size2D(width: Float(S.dialogWidth), height: Float(S.dialogHeight))).buildSceneSync()
        #expect(!scene.primitives.isEmpty)
        #expect(!scene.primitives.contains { $0.kind == .glassPanel })
        #expect(!scene.primitives.contains { $0.effect != nil })
        #expect(!scene.primitives.contains { $0.glowRadius > 0 })
    }
}
