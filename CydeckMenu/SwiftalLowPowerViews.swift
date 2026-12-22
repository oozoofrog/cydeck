import CydeckCore
import Foundation
import Swiftal

/// Theme-specific flat 2D palette for macOS Low Power Mode views.
/// Strictly zero 3D layers, zero blur/glass shaders, zero glow, and zero continuous GPU effects.
struct LowPowerPalette {
    let isDem: Bool
    let highContrast: Bool
    let opaqueBackdrop: Bool
    let frameFill: ColorRGBA?
    let plateFill: ColorRGBA
    let plateInsetFill: ColorRGBA
    let border: ColorRGBA
    let activeBorder: ColorRGBA
    let borderWidth: Float
    let activeBorderWidth: Float
    let badgeBorderWidth: Float
    let focusRing: ColorRGBA
    let focusKnockout: ColorRGBA
    let accent: ColorRGBA
    let secondaryAccent: ColorRGBA
    let text: ColorRGBA
    let muted: ColorRGBA
    let ok: ColorRGBA
    let warning: ColorRGBA
    let critical: ColorRGBA
    let buttonFill: ColorRGBA
    let selectedFill: ColorRGBA
    let selectedText: ColorRGBA
    let cut: Float

    init(_ appearance: PanelAppearance, options: DisplayOptions = DisplayOptions()) {
        let hc = options.increaseContrast
        let rt = options.reduceTransparency
        highContrast = hc
        opaqueBackdrop = hc || rt
        borderWidth = hc ? 2.0 : 1.0
        activeBorderWidth = hc ? 2.2 : 1.4
        badgeBorderWidth = hc ? 1.6 : 0.8

        if appearance == .dem {
            isDem = true
            // Preserve transparent desktop background on Deus Ex by default; solidify under HC/RT.
            frameFill = (hc || rt) ? HistoryFoundry.rivetShadow : nil
            plateFill = HistoryFoundry.sootCharcoal
            plateInsetFill = HistoryFoundry.rivetShadow
            border = hc ? HistoryFoundry.brassBright : HistoryFoundry.brass
            activeBorder = HistoryFoundry.amber
            focusRing = HistoryFoundry.ivory
            focusKnockout = HistoryFoundry.rivetShadow
            accent = HistoryFoundry.amber
            secondaryAccent = HistoryFoundry.verdigrisBright
            text = HistoryFoundry.ivory
            muted = hc ? HistoryFoundry.ivory : HistoryFoundry.parchment
            ok = HistoryFoundry.verdigrisBright
            warning = HistoryFoundry.amber
            critical = HistoryFoundry.rustBright
            buttonFill = hc ? HistoryFoundry.sootCharcoal : HistoryFoundry.castIron
            selectedFill = HistoryFoundry.walnut
            selectedText = HistoryFoundry.ivory
            cut = 4
        } else {
            isDem = false
            frameFill = Ink.ground.rgba
            plateFill = Ink.surface.rgba
            plateInsetFill = Ink.ground.rgba
            border = hc ? Ink.focus.rgba : Ink.muted.rgba
            activeBorder = hc ? Ink.focus.rgba : Ink.cyan.rgba
            focusRing = Ink.focus.rgba
            focusKnockout = Ink.ground.rgba
            accent = Ink.yellow.rgba
            secondaryAccent = Ink.cyan.rgba
            text = Ink.text.rgba
            muted = hc ? Ink.text.rgba : Ink.muted.rgba
            ok = Ink.green.rgba
            warning = Ink.amber.rgba
            critical = Ink.danger.rgba
            buttonFill = hc ? Ink.ground.rgba : Ink.surface.rgba
            selectedFill = Ink.cyan.rgba
            selectedText = Ink.ground.rgba
            cut = 6
        }
    }

    func titleFont(_ size: Float) -> FontSpec {
        isDem ? HistoryFoundry.displayFont(size, weight: .bold)
              : FontSpec(family: "Orbitron-Bold", size: size, weight: .bold, monospacedDigits: true)
    }

    func valueFont(_ size: Float, weight: FontWeight = .bold) -> FontSpec {
        isDem ? HistoryFoundry.instrumentFont(size, weight: weight)
              : FontSpec(family: "JetBrainsMono-Bold", size: size, weight: weight, monospacedDigits: true)
    }

    func bodyFont(_ size: Float, weight: FontWeight = .medium) -> FontSpec {
        FontSpec(size: size, weight: weight, monospacedDigits: true)
    }

    func faultColor(_ fault: ComponentFault) -> ColorRGBA {
        switch fault {
        case .critical: critical
        case .warning: warning
        case .none: text
        }
    }

    func faultAccent(_ fault: ComponentFault) -> ColorRGBA {
        switch fault {
        case .critical: critical
        case .warning: warning
        case .none: secondaryAccent
        }
    }

    func plate(_ out: inout PrimitiveEmitter, _ rect: Rect2D, border customBorder: ColorRGBA? = nil,
               borderWidth: Float? = nil, fill: ColorRGBA? = nil) {
        out.chamferRect(rect, cut: cut, fill: fill ?? plateFill,
                        border: customBorder ?? border, borderWidth: borderWidth ?? self.borderWidth, glow: 0)
    }

    /// Pure-2D keyboard focus signifier: inner knockout border, >= 2pt outer focus ring, and 4 corner L-brackets.
    /// Zero 3D, zero glow, zero animation.
    func focusFrame(_ out: inout PrimitiveEmitter, _ rect: Rect2D, cut: Float? = nil, compact: Bool = false) {
        let frameCut = cut ?? self.cut
        let outerWidth: Float = highContrast ? 2.5 : 2.0
        let inner = rect.expanded(-1.4)
        if inner.width > 4, inner.height > 4 {
            out.chamferRect(inner, cut: max(1, frameCut - 1), fill: .clear,
                            border: focusKnockout, borderWidth: 1.2, glow: 0)
        }
        out.chamferRect(rect, cut: frameCut, fill: .clear,
                        border: focusRing, borderWidth: outerWidth, glow: 0)

        let inset: Float = compact ? 2.5 : 3.0
        let maxArm = min(rect.width, rect.height) * 0.25
        let arm = max(3.0, min(compact ? 5.0 : 7.0, maxArm))
        let stroke: Float = highContrast ? 2.0 : 1.6
        let bracketColor = isDem ? HistoryFoundry.amber : focusRing
        for dx: Float in [-1, 1] {
            for dy: Float in [-1, 1] {
                let x = dx > 0 ? rect.x + inset : rect.maxX - inset
                let y = dy > 0 ? rect.y + inset : rect.maxY - inset
                out.line(from: Point2D(x: x, y: y), to: Point2D(x: x + dx * arm, y: y),
                         color: bracketColor, width: stroke, glow: 0)
                out.line(from: Point2D(x: x, y: y), to: Point2D(x: x, y: y + dy * arm),
                         color: bracketColor, width: stroke, glow: 0)
            }
        }
    }

    func bar(_ out: inout PrimitiveEmitter, _ rect: Rect2D, fraction: Double?, color: ColorRGBA) {
        out.roundedRect(rect, fill: plateInsetFill, cornerRadius: 1.5, glow: 0)
        guard let fraction, fraction.isFinite else { return }
        let clamped = Float(min(1, max(0, fraction)))
        guard clamped > 0 else { return }
        let fillW = max(clamped > 0.01 ? 2 : 0, rect.width * clamped)
        out.roundedRect(Rect2D(x: rect.x, y: rect.y, width: fillW, height: rect.height),
                        fill: color, cornerRadius: 1.5, glow: 0)
    }
}

/// Single-row `248 × 32 pt` mini status bar rendered when macOS Low Power Mode is active.
/// Zero 3D layers, zero glass shaders, zero CRT, zero glow, and zero animations.
struct SwiftalLowPowerHUDView: SwiftalView {
    let state: SwiftalOverlayState
    let numericStreams: CydeckNumericStreams?
    let onOpenPanel: @Sendable () -> Void
    let onUpdate: @Sendable (UpdateNotice) -> Void

    init(state: SwiftalOverlayState, numericStreams: CydeckNumericStreams? = nil,
         onOpenPanel: @escaping @Sendable () -> Void = {},
         onUpdate: @escaping @Sendable (UpdateNotice) -> Void = { _ in }) {
        self.state = state
        self.numericStreams = numericStreams
        self.onOpenPanel = onOpenPanel
        self.onUpdate = onUpdate
    }

    var body: some SwiftalView {
        L10n.withLocale(state.language.rawValue) {
            let p = state.presentation
            let palette = LowPowerPalette(p.appearance, options: state.theme.options)
            let size = state.viewport
            let notice = state.update
            let cpuText = compactValue(p.cutaway.components[.cpu])
            let memText = compactValue(p.cutaway.components[.memory])
            let loadText = L10n.text("lowPower.load", String(p.strain.score))
            let badgeText = L10n.text("lowPower.badge")
            let spoken = [badgeText, p.strain.accessibilityLabel, "CPU \(cpuText)", "MEM \(memText)"].joined(separator: ", ")

            if let notice {
                return AnySwiftalView(
                    ZStack(alignment: .topLeading) {
                        Canvas(size: size) { f, out in
                            drawBarChrome(&out, f, palette: palette, fault: p.worstFault)
                        }
                        if notice.canInstall {
                            let version = "v" + (notice.release?.version ?? CydeckVersion.current)
                            let actionTitle = notice.phase.action ?? L10n.text("update.installAction")
                            let btnW: Float = 86
                            HStack(spacing: 6) {
                                Canvas { f, out in
                                    out.fitted(badgeText, Rect2D(x: f.x, y: f.y + 4, width: 52, height: 16),
                                               palette.bodyFont(9.5, weight: .bold), palette.accent, alignment: .leading)
                                    out.fitted(version, Rect2D(x: f.x + 54, y: f.y + 4, width: max(20, f.width - 54), height: 16),
                                               palette.valueFont(10.5), palette.text, alignment: .leading)
                                }
                                .frame(width: max(60, size.width - 22 - btnW), height: 24)
                                Canvas { f, out in
                                    out.chamferRect(f, cut: 3, fill: palette.accent, glow: 0)
                                    out.fitted(actionTitle, Rect2D(x: f.x + 4, y: f.y + 4, width: max(8, f.width - 8), height: 16),
                                               palette.bodyFont(10, weight: .bold),
                                               palette.isDem ? HistoryFoundry.sootCharcoal : Ink.ground.rgba,
                                               alignment: .center)
                                }
                                .frame(width: btnW, height: 24)
                                .onTap { onUpdate(notice) }
                                .focusable(id: "update.install", action: { onUpdate(notice) })
                                .cursor(.pointingHand)
                                .accessibility(identifier: "update.install", label: actionTitle,
                                               help: notice.versionLine, role: .button)
                            }
                            .padding(EdgeInsets(top: 4, leading: 10))
                        } else {
                            LowPowerUpdateStatusRow(notice: notice, width: max(60, size.width - 18),
                                                    palette: palette, focused: false, language: state.language,
                                                    perform: { onUpdate(notice) })
                                .padding(EdgeInsets(top: 4, leading: 9))
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .clipped()
                )
            }

            return AnySwiftalView(
                Canvas(size: size) { f, out in
                    drawBarChrome(&out, f, palette: palette, fault: p.worstFault)
                    let badgeFont = palette.bodyFont(9.5, weight: .bold)
                    let badgeW = min(64, max(36, CoreTextMeasurer.shared.measure(badgeText, font: badgeFont).width + 10))
                    let badgeRect = Rect2D(x: f.x + 9, y: f.y + 7, width: badgeW, height: 18)
                    out.chamferRect(badgeRect, cut: 2.5, fill: palette.plateInsetFill,
                                    border: palette.accent, borderWidth: palette.badgeBorderWidth, glow: 0)
                    out.fitted(badgeText, Rect2D(x: badgeRect.x + 3, y: badgeRect.y + 1, width: badgeRect.width - 6, height: 16),
                               badgeFont, palette.accent, alignment: .center)

                    let x0 = badgeRect.maxX + 6
                    let remaining = max(30, f.maxX - 7 - x0)
                    let colW = remaining / 3
                    let valueFont = palette.valueFont(10.5)
                    let dotR: Float = 2.5
                    let dotColor = p.worstFault == .critical ? palette.critical
                        : p.worstFault == .warning ? palette.warning : palette.ok
                    out.circle(Rect2D(x: x0, y: f.midY - dotR, width: dotR * 2, height: dotR * 2), fill: dotColor)
                    let cpuColor = palette.faultColor(p.strain.faults[.cpu] ?? .none)
                    let memColor = palette.faultColor(p.strain.faults[.memory] ?? .none)

                    if let numericStreams {
                        let loadFont = palette.bodyFont(10, weight: .semibold)
                        let loadPrefix = L10n.text("lowPower.load", "").trimmingCharacters(in: .whitespaces)
                        let prefixW = min(max(14, colW - 26),
                                          CoreTextMeasurer.shared.measure(loadPrefix, font: loadFont).width + 3)
                        out.fitted(loadPrefix, Rect2D(x: x0 + 7, y: f.y + 7, width: prefixW, height: 18),
                                   loadFont, palette.text, alignment: .leading)
                        out.numericText(
                            numericStreams.lowPowerLoad,
                            frame: Rect2D(x: x0 + 7 + prefixW, y: f.y + 7,
                                          width: max(12, colW - 8 - prefixW), height: 18),
                            font: palette.valueFont(10, weight: .semibold),
                            color: palette.text,
                            alignment: .leading,
                            maxSlots: numericStreams.lowPowerLoad.maxSlots,
                            charset: GPUNumericStream.digitsCharset
                        )

                        let labelW: Float = 22
                        let cpuX = x0 + colW
                        let cpuW = max(12, colW - 2)
                        out.fitted("CPU", Rect2D(x: cpuX, y: f.y + 7, width: labelW, height: 18),
                                   valueFont, cpuColor, alignment: .leading)
                        let cpuRect = Rect2D(x: cpuX + labelW, y: f.y + 7, width: max(10, cpuW - labelW), height: 18)
                        if CydeckNumericStreams.supportsStream(cpuText, maxSlots: numericStreams.lowPowerCPU.maxSlots) {
                            out.numericText(
                                numericStreams.lowPowerCPU,
                                frame: cpuRect,
                                font: valueFont,
                                color: cpuColor,
                                alignment: .trailing,
                                maxSlots: numericStreams.lowPowerCPU.maxSlots,
                                charset: CydeckNumericStreams.hudCharset
                            )
                        } else {
                            out.fitted(cpuText, cpuRect, valueFont, cpuColor, alignment: .trailing)
                        }

                        let memX = x0 + colW * 2
                        let memW = max(12, colW)
                        out.fitted("MEM", Rect2D(x: memX, y: f.y + 7, width: labelW, height: 18),
                                   valueFont, memColor, alignment: .leading)
                        let memRect = Rect2D(x: memX + labelW, y: f.y + 7, width: max(10, memW - labelW), height: 18)
                        if CydeckNumericStreams.supportsStream(memText, maxSlots: numericStreams.lowPowerMEM.maxSlots) {
                            out.numericText(
                                numericStreams.lowPowerMEM,
                                frame: memRect,
                                font: valueFont,
                                color: memColor,
                                alignment: .trailing,
                                maxSlots: numericStreams.lowPowerMEM.maxSlots,
                                charset: CydeckNumericStreams.hudCharset
                            )
                        } else {
                            out.fitted(memText, memRect, valueFont, memColor, alignment: .trailing)
                        }
                    } else {
                        out.fitted(loadText, Rect2D(x: x0 + 7, y: f.y + 7, width: max(12, colW - 8), height: 18),
                                   palette.bodyFont(10, weight: .semibold), palette.text, alignment: .leading)
                        out.fitted("CPU " + cpuText, Rect2D(x: x0 + colW, y: f.y + 7, width: max(12, colW - 2), height: 18),
                                   valueFont, cpuColor, alignment: .trailing)
                        out.fitted("MEM " + memText, Rect2D(x: x0 + colW * 2, y: f.y + 7, width: max(12, colW), height: 18),
                                   valueFont, memColor, alignment: .trailing)
                    }
                }
                .frame(width: size.width, height: size.height)
                .onTap(onOpenPanel)
                .accessibility(identifier: SwiftalOverlayHUDView.accessibilityID, label: spoken,
                               help: L10n.text("hud.help"), role: .button)
                .clipped()
            )
        }
    }

    private func drawBarChrome(_ out: inout PrimitiveEmitter, _ f: Rect2D, palette: LowPowerPalette,
                               fault: ComponentFault) {
        let rim = fault == .critical ? palette.critical : fault == .warning ? palette.warning : palette.border
        palette.plate(&out, f.expanded(-0.5), border: rim, borderWidth: palette.borderWidth, fill: palette.plateFill)
        out.roundedRect(Rect2D(x: f.x + 2, y: f.y + 4, width: 2.5, height: max(4, f.height - 8)),
                        fill: fault == .critical ? palette.critical : palette.accent, cornerRadius: 1, glow: 0)
    }

    private func compactValue(_ display: MetricDisplay?) -> String {
        guard let display else { return "—" }
        return display.compactReading ?? display.reading
    }
}

/// Pure-2D `LowPowerPalette`-themed update status row preserving `"update.status"` / `"update.retry"` IDs
/// and `UpdateStatus.height` (`24pt`), with zero 3D, zero glow, and keyboard focus signifier support.
private struct LowPowerUpdateStatusRow: SwiftalView {
    let notice: UpdateNotice
    let width: Float
    let palette: LowPowerPalette
    let focused: Bool
    let language: L10n.Language
    let perform: @Sendable () -> Void

    var body: some SwiftalView {
        L10n.withLocale(language.rawValue) {
            let feedback = Canvas { frame, out in
                L10n.withLocale(language.rawValue) { draw(&out, frame) }
            }.frame(width: width, height: UpdateStatus.height)
            if let retry = notice.retryAction {
                return AnySwiftalView(
                    feedback
                        .onTap(perform)
                        .focusable(id: "update.retry", action: perform)
                        .cursor(.pointingHand)
                        .accessibility(identifier: "update.retry", label: retry,
                                       help: notice.spokenStatus, role: .button)
                )
            }
            return AnySwiftalView(
                feedback.accessibility(identifier: "update.status", label: notice.spokenStatus, role: .staticText)
            )
        }
    }

    private func draw(_ out: inout PrimitiveEmitter, _ f: Rect2D) {
        let phase = notice.phase
        let ink: ColorRGBA = switch phase {
        case .failed, .offline, .unavailable: palette.critical
        case .complete, .current: palette.ok
        default: palette.secondaryAccent
        }
        let rowCut = min(palette.cut, 4)
        out.chamferRect(f, cut: rowCut, fill: palette.plateInsetFill,
                        border: ink, borderWidth: palette.borderWidth, glow: 0)

        let version = notice.release?.version ?? CydeckVersion.current
        let short = "v" + version
        let innerX = f.x + 6
        let innerW = max(12, f.width - 12)
        if case .downloading(let percent) = phase {
            let ratio = Float(min(100, max(0, percent))) / 100
            let full = short + " · " + notice.detail
            let partial = short + "  \(percent)%"
            let font = palette.bodyFont(10.5, weight: .bold)
            let text = [full, partial].first {
                CoreTextMeasurer.shared.measure($0, font: font).width <= innerW
            } ?? "\(percent)%"
            out.fitted(text, Rect2D(x: innerX, y: f.y + 2, width: innerW, height: 15),
                       font, ink, alignment: .leading)
            out.roundedRect(Rect2D(x: f.x + 4, y: f.maxY - 4, width: max(2, (f.width - 8) * ratio), height: 2),
                            fill: ink, cornerRadius: 1, glow: 0)
        } else if let elapsed = notice.waitedSeconds {
            out.fitted(phase.title + " · \(elapsed)s+", Rect2D(x: innerX, y: f.y + 4, width: innerW, height: 16),
                       palette.bodyFont(10.5, weight: .bold), ink, alignment: .leading)
        } else if let retry = notice.retryAction {
            let small = palette.bodyFont(8.5, weight: .medium)
            let title = phase.title
            if CoreTextMeasurer.shared.measure(title, font: small).width <= innerW {
                out.fitted(title, Rect2D(x: innerX, y: f.y + 1, width: innerW, height: 10),
                           small, palette.text, alignment: .leading)
                out.fitted(retry, Rect2D(x: innerX, y: f.y + 11, width: innerW, height: 12),
                           palette.bodyFont(9.5, weight: .bold), ink, alignment: .leading)
            } else {
                out.fitted(retry, Rect2D(x: innerX, y: f.y + 4, width: innerW, height: 16),
                           palette.bodyFont(10.5, weight: .bold), ink, alignment: .leading)
            }
        } else {
            let font = palette.bodyFont(10.5, weight: .bold)
            let full = short + " · " + phase.title
            let text = phase != .checking && CoreTextMeasurer.shared.measure(full, font: font).width <= innerW
                ? full : phase.title
            out.fitted(text, Rect2D(x: innerX, y: f.y + 4, width: innerW, height: 16),
                       font, ink, alignment: .leading)
        }
        if focused {
            palette.focusFrame(&out, f, cut: rowCut, compact: true)
        }
    }
}

/// Static flat 2D Main Panel rendered when macOS Low Power Mode is active.
/// Keeps the 3 strata (`SYS` / `PROC` / `AGT`), Settings sheet, memory details, and inline updates
/// while dropping all 3D viewports, cutaway schematics, gear trains, sparklines, CRT, glow, and animations.
struct SwiftalLowPowerPanelView: SwiftalView {
    let state: SwiftalPanelState
    let actions: SwiftalPanelActions
    let numericStreams: CydeckNumericStreams?

    init(state: SwiftalPanelState, actions: SwiftalPanelActions, numericStreams: CydeckNumericStreams? = nil) {
        self.state = state
        self.actions = actions
        self.numericStreams = numericStreams
    }

    private var palette: LowPowerPalette { LowPowerPalette(state.data.screen.panelAppearance, options: state.theme.options) }
    private var width: Float { Float(state.size.width) }
    private var height: Float { Float(state.size.height) }
    private var inset: Float { 10 }
    private var innerWidth: Float { max(120, width - inset * 2) }
    private var screen: ScreenSnapshot { state.data.screen }

    var body: some SwiftalView {
        L10n.withLocale(state.language.rawValue) {
            let hasUpdate = state.softwareUpdate != nil
            let hasTabs = !state.showSettingsSheet
            let headerH: Float = 44
            let updateH: Float = hasUpdate ? 28 : 0
            let tabsH: Float = hasTabs ? 28 : 0
            let footerH: Float = 30
            let verticalChrome = inset * 2 + headerH + updateH + tabsH + footerH
                + (hasUpdate ? 6 : 0) + (hasTabs ? 6 : 0) + 12
            let bodyH = max(80, height - verticalChrome)

            return AnySwiftalView(
                ZStack(alignment: .topLeading) {
                    if let frameFill = palette.frameFill {
                        Canvas(size: Size2D(width: width, height: height)) { f, out in
                            let cut: Float = state.hasRoundedFrame ? 10 : 0
                            out.chamferRect(f, cut: cut, fill: frameFill, border: palette.border, borderWidth: palette.borderWidth, glow: 0)
                            out.roundedRect(Rect2D(x: f.x + cut + 4, y: f.y + 1, width: max(10, f.width - (cut + 4) * 2), height: 2),
                                            fill: palette.accent, cornerRadius: 0.5, glow: 0)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        header.frame(width: innerWidth, height: headerH)
                        if let notice = state.softwareUpdate {
                            updateRow(notice).frame(width: innerWidth, height: updateH)
                        }
                        if hasTabs {
                            tabBar.frame(width: innerWidth, height: tabsH)
                        }
                        Swiftal.ScrollView(.vertical, id: state.showSettingsSheet ? PanelStratum.settingsScrollRegion : state.stratum.scrollRegion) {
                            bodyContent
                        }
                        .frame(width: innerWidth, height: bodyH)
                        footer.frame(width: innerWidth, height: footerH)
                    }
                    .padding(EdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset))
                }
                .frame(width: width, height: height, alignment: .topLeading)
            )
        }
    }

    // MARK: - Header, Update, Tabs, Footer

    private var header: some SwiftalView {
        let hw = screen.hardware
        let chip = hw.chipName.replacingOccurrences(of: "Apple ", with: "")
        let titleText = palette.isDem
            ? [hw.modelName, chip].filter { !$0.isEmpty }.joined(separator: " · ")
            : "CYDECK"
        let subText = palette.isDem ? L10n.text("lowPower.mode")
            : [hw.modelName, chip].filter { !$0.isEmpty }.joined(separator: " · ")
        let badge = L10n.text("lowPower.badge")
        let overlay = screen.overlayOptions
        let showClose = state.standalone && actions.onClose != nil
        let showPin = showClose && overlay.isEnabled
        let buttonCount = 1 + (showPin ? 1 : 0) + (showClose ? 1 : 0)
        let titleW = max(80, innerWidth - Float(buttonCount) * 30)

        return HStack(spacing: 4) {
            Canvas { f, out in
                palette.plate(&out, f, border: palette.border, borderWidth: palette.borderWidth)
                out.roundedRect(Rect2D(x: f.x + 1, y: f.y + 6, width: 2.5, height: max(8, f.height - 12)),
                                fill: palette.accent, cornerRadius: 1, glow: 0)
                let badgeFont = palette.bodyFont(9.5, weight: .bold)
                let badgeW = min(68, max(38, CoreTextMeasurer.shared.measure(badge, font: badgeFont).width + 10))
                let tx = f.x + 9
                let availTitle = max(40, f.width - 16 - badgeW - 6)
                out.fitted(titleText, Rect2D(x: tx, y: f.y + 4, width: availTitle, height: 19),
                           palette.titleFont(palette.isDem ? 13 : 14), palette.isDem ? palette.text : palette.accent,
                           alignment: .leading)
                out.fitted(subText, Rect2D(x: tx, y: f.y + 24, width: availTitle, height: 14),
                           palette.bodyFont(9.5, weight: .medium), palette.muted, alignment: .leading)
                let pill = Rect2D(x: f.maxX - badgeW - 7, y: f.midY - 9, width: badgeW, height: 18)
                out.chamferRect(pill, cut: 2.5, fill: palette.plateInsetFill, border: palette.accent,
                                borderWidth: palette.badgeBorderWidth, glow: 0)
                out.fitted(badge, Rect2D(x: pill.x + 3, y: pill.y + 1, width: pill.width - 6, height: 16),
                           badgeFont, palette.accent, alignment: .center)
            }
            .frame(width: titleW, height: 44)
            .accessibility(identifier: palette.isDem ? "history.title" : "panel.header",
                           label: titleText + ", " + L10n.text("lowPower.mode"), role: .header)

            flatIconButton(PanelFocus.menuBarToggle.id, state.showSettingsSheet ? "×" : "⚙",
                           label: L10n.text(state.showSettingsSheet ? "settings.done" : "settings.title"),
                           selected: state.showSettingsSheet, action: actions.onToggleSettings)
            if showPin {
                let locked = overlay.surfaceLock == .panel
                flatIconButton("panel.pin", locked ? "●" : "○",
                               label: L10n.text(locked ? "action.unpin" : "action.pin"),
                               selected: locked) {
                    var next = overlay
                    next.surfaceLock = locked ? .auto : .panel
                    actions.setOverlayOptions(next)
                }
            }
            if showClose, let onClose = actions.onClose {
                flatIconButton("panel.close", "×", label: L10n.text("action.close"), action: onClose)
            }
        }
    }

    private func updateRow(_ notice: UpdateNotice) -> some SwiftalView {
        if notice.canInstall {
            let version = "v" + (notice.release?.version ?? CydeckVersion.current)
            let actionTitle = notice.phase.action ?? L10n.text("update.installAction")
            let btnW: Float = 96
            return AnySwiftalView(
                HStack(spacing: 6) {
                    Canvas { f, out in
                        palette.plate(&out, f, border: palette.activeBorder, borderWidth: palette.borderWidth)
                        out.fitted(version + " · " + notice.phase.title,
                                   Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: 18),
                                   palette.bodyFont(10.5, weight: .semibold), palette.text, alignment: .leading)
                    }
                    .frame(width: max(60, innerWidth - btnW - 6), height: 28)
                    flatButton("update.install", actionTitle, btnW, height: 28, selected: true,
                               help: notice.versionLine, action: { actions.onUpdate(notice) })
                }
            )
        }
        return AnySwiftalView(
            LowPowerUpdateStatusRow(notice: notice, width: innerWidth, palette: palette,
                                    focused: state.focusedID == "update.retry",
                                    language: state.language, perform: { actions.onUpdate(notice) })
                .padding(EdgeInsets(top: 2, leading: 0))
        )
    }

    private var tabBar: some SwiftalView {
        let hasBack = state.canGoBack || state.memoryPanel != .closed
        let backW: Float = hasBack ? 28 : 0
        let gap: Float = 4
        let segW = (innerWidth - (hasBack ? backW + gap : 0) - gap * 2) / 3
        let badges = SwiftalMainPanelView.RailBadges(state.data)
        return HStack(spacing: gap) {
            if hasBack {
                flatIconButton("panel.back", "‹", label: L10n.text("rail.back"), width: 28, height: 28, action: actions.onBack)
            }
            ForEach(PanelStratum.allCases, id: \.rawValue) { stratum in
                let selected = state.stratum == stratum && state.memoryPanel == .closed
                let text: String = switch stratum {
                case .system: badges.load >= .elevated ? "\(stratum.tag) \(badges.score)" : stratum.title
                case .processes: badges.orphans > 0 ? "\(stratum.title) (\(badges.orphans))" : stratum.title
                case .agents: badges.agents > 0 ? "\(stratum.title) (\(badges.agents))" : stratum.title
                }
                let rim: ColorRGBA = selected ? palette.activeBorder
                    : (stratum == .system && badges.severity == .critical) ? palette.critical : palette.border
                Canvas { f, out in
                    palette.plate(&out, f, border: rim,
                                  borderWidth: selected ? palette.activeBorderWidth : palette.borderWidth,
                                  fill: selected ? (palette.isDem ? palette.selectedFill : Ink.surface.rgba) : palette.plateFill)
                    out.fitted(text, Rect2D(x: f.x + 4, y: f.y + 5, width: max(12, f.width - 8), height: 16),
                               palette.bodyFont(11, weight: selected ? .bold : .medium),
                               selected ? palette.text : palette.muted, alignment: .center)
                    if selected {
                        out.roundedRect(Rect2D(x: f.x + 6, y: f.maxY - 2.5, width: max(8, f.width - 12), height: 2),
                                        fill: palette.accent, cornerRadius: 0.5, glow: 0)
                    }
                    if state.focusedID == stratum.focusID {
                        palette.focusFrame(&out, f, compact: true)
                    }
                }
                .frame(width: segW, height: 28)
                .onTap { actions.onSelectStratum(stratum) }
                .focusable(id: stratum.focusID, action: { actions.onSelectStratum(stratum) })
                .cursor(.pointingHand)
                .accessibility(identifier: stratum.focusID, label: badges.label(stratum),
                               role: .radioButton, isSelected: selected)
            }
        }
    }

    private var footer: some SwiftalView {
        let version = Bundle.main.bundleIdentifier == "com.oozoofrog.cydeck"
            ? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String : nil
        let status = screen.sample == nil ? L10n.text("metric.loading") : state.data.strain.tier.label
        let title = "Cydeck" + (version.map { " v" + $0 } ?? "") + " · " + status
        let starTitle: String
        let starHelp: String
        let starInk: ColorRGBA
        switch state.gitHubStarState {
        case .idle:
            starTitle = L10n.text("action.star")
            starHelp = L10n.text("action.starHelp")
            starInk = palette.accent
        case .starring:
            starTitle = L10n.text("action.starring")
            starHelp = L10n.text("action.starHelp")
            starInk = palette.secondaryAccent
        case .starred:
            starTitle = L10n.text("action.starred")
            starHelp = L10n.text("action.starredHelp")
            starInk = palette.ok
        }
        let starW: Float = 74
        let quitW: Float = 62
        let statusW = max(60, innerWidth - starW - quitW - 12)
        return HStack(spacing: 6) {
            Canvas { f, out in
                palette.plate(&out, f, border: palette.border, borderWidth: palette.borderWidth)
                out.fitted(title, Rect2D(x: f.x + 8, y: f.y + 7, width: max(20, f.width - 16), height: 16),
                           palette.bodyFont(10.5, weight: .medium), palette.text, alignment: .leading)
            }
            .frame(width: statusW, height: 30)
            .accessibility(identifier: "panel.status", label: title, role: .staticText)
            flatButton(PanelFocus.starGitHub.id, starTitle, starW, height: 30,
                       ink: starInk, label: L10n.text("action.starLabel"), help: starHelp,
                       action: actions.onStarGitHub)
            flatButton(PanelFocus.quit.id, L10n.text("action.quit"), quitW, height: 30,
                       ink: palette.critical, action: actions.onQuit)
        }
    }

    // MARK: - Body Routing

    private var bodyContent: AnySwiftalView {
        if state.showSettingsSheet { return AnySwiftalView(settingsBody) }
        if state.memoryPanel != .closed { return AnySwiftalView(memoryBody) }
        switch state.stratum {
        case .system: return AnySwiftalView(systemBody)
        case .processes: return AnySwiftalView(processesBody)
        case .agents: return AnySwiftalView(agentsBody)
        }
    }

    // MARK: - System Stratum (2×3 Grid + Top 3)

    private var systemBody: some SwiftalView {
        let strain = state.data.strain
        let telemetry = OverlayPresentation(screen: screen, agentActiveRecently: false,
                                            options: state.theme.options, panelWidth: CGFloat(width)).telemetry
        let metricRows: [[MetricID]] = [[.cpu, .gpu], [.memory, .disk], [.network, .battery]]
        let cellGap: Float = 6
        let cellW = (innerWidth - cellGap) / 2
        let topRows = Array(state.data.processRows.prefix(3))
        let pressureLevel = screen.liveMemoryPressure?.rawValue ?? "unknown"
        let pressureText = L10n.text("memory.state.live") + " · " + L10n.text("memory.state." + pressureLevel)

        return VStack(alignment: .leading, spacing: 6) {
            // Strain & Telemetry Summary Plate
            Canvas { f, out in
                let faultColor = strain.tier >= .cyberpsychosis ? palette.critical
                    : strain.tier >= .elevated ? palette.warning : palette.ok
                palette.plate(&out, f, border: strain.tier >= .elevated ? faultColor : palette.border, borderWidth: palette.borderWidth)
                let summaryW = max(40, f.width * 0.56)
                if let numericStreams {
                    let loadFont = palette.bodyFont(11, weight: .bold)
                    let prefix = L10n.text("lowPower.load", "").trimmingCharacters(in: .whitespaces)
                    let prefixW = min(max(20, summaryW * 0.45),
                                      CoreTextMeasurer.shared.measure(prefix, font: loadFont).width + 4)
                    let numW: Float = 26
                    out.fitted(prefix, Rect2D(x: f.x + 8, y: f.y + 6, width: prefixW, height: 16),
                               loadFont, faultColor, alignment: .leading)
                    out.numericText(
                        numericStreams.panelLoad,
                        frame: Rect2D(x: f.x + 8 + prefixW, y: f.y + 6, width: numW, height: 16),
                        font: palette.valueFont(11, weight: .bold),
                        color: faultColor,
                        alignment: .leading,
                        maxSlots: numericStreams.panelLoad.maxSlots,
                        charset: GPUNumericStream.digitsCharset
                    )
                    out.fitted("· " + strain.tier.label,
                               Rect2D(x: f.x + 8 + prefixW + numW, y: f.y + 6,
                                      width: max(20, summaryW - prefixW - numW), height: 16),
                               loadFont, faultColor, alignment: .leading)
                } else {
                    out.fitted(L10n.text("lowPower.load", String(strain.score)) + " · " + strain.tier.label,
                               Rect2D(x: f.x + 8, y: f.y + 6, width: summaryW, height: 16),
                               palette.bodyFont(11, weight: .bold), faultColor, alignment: .leading)
                }
                if !telemetry.isEmpty {
                    let telRect = Rect2D(x: f.x + f.width * 0.56, y: f.y + 6,
                                         width: max(30, f.width * 0.44 - 8), height: 16)
                    if let numericStreams,
                       CydeckNumericStreams.supportsStream(telemetry, maxSlots: numericStreams.panelTelemetry.maxSlots) {
                        out.numericText(
                            numericStreams.panelTelemetry,
                            frame: telRect,
                            font: palette.valueFont(10, weight: .medium),
                            color: palette.muted,
                            alignment: .trailing,
                            maxSlots: numericStreams.panelTelemetry.maxSlots,
                            charset: CydeckNumericStreams.hudCharset
                        )
                    } else {
                        out.fitted(telemetry, telRect, palette.valueFont(10, weight: .medium),
                                   palette.muted, alignment: .trailing)
                    }
                }
                palette.bar(&out, Rect2D(x: f.x + 8, y: f.y + 27, width: max(20, f.width - 16), height: 5),
                            fraction: Double(strain.score) / 100, color: faultColor)
            }
            .frame(width: innerWidth, height: 39)
            .accessibility(identifier: "lowPower.summary", label: strain.accessibilityLabel, role: .staticText)

            if state.isHistoryScreen {
                let pColor = screen.liveMemoryPressure == .critical ? palette.critical
                    : screen.liveMemoryPressure == .warning ? palette.warning : palette.secondaryAccent
                flatButton("history.memory", pressureText, innerWidth, height: 26, ink: pColor,
                           action: { actions.onMemory(.open) })
            }

            // 2×3 Metric Grid
            ForEach(metricRows.indices, id: \.self) { rowIdx in
                let pair = metricRows[rowIdx]
                HStack(spacing: cellGap) {
                    ForEach(pair, id: \.rawValue) { metric in
                        metricCard(metric, width: cellW)
                    }
                }
            }

            // Top 3 Processes
            VStack(alignment: .leading, spacing: 3) {
                sectionHeader(L10n.text("stratum.processes") + " TOP 3")
                if topRows.isEmpty {
                    Canvas { f, out in
                        palette.plate(&out, f)
                        out.fitted(L10n.text("origin.loading"), Rect2D(x: f.x + 8, y: f.y + 6, width: max(20, f.width - 16), height: 14),
                                   palette.bodyFont(10.5), palette.muted, alignment: .leading)
                    }
                    .frame(width: innerWidth, height: 26)
                } else {
                    ForEach(topRows.indices, id: \.self) { idx in
                        processLine(topRows[idx], compact: true, streamIndex: idx)
                    }
                }
            }
        }
    }

    private func metricCard(_ id: MetricID, width cardW: Float) -> some SwiftalView {
        let info = id == .battery ? state.data.powerSlotDisplay : (state.data.display(id) ?? MetricDisplay(reading: "—", available: false))
        let label = state.data.label(id)
        let fault = state.data.strain.faults[id] ?? .none
        let valueColor = !info.available ? palette.muted : palette.faultColor(fault)
        let barColor = palette.faultAccent(fault)
        let readingSingleLine = info.reading.replacingOccurrences(of: "\n", with: "  ")
        let detail = info.detail.isEmpty ? label.name : info.detail
        let cardID = PanelFocus.metric(id).id
        let selected = state.selectedMetric == id

        return Canvas { f, out in
            let cardBorder = fault != .none ? valueColor : selected ? palette.activeBorder : palette.border
            palette.plate(&out, f, border: cardBorder,
                          borderWidth: selected ? palette.activeBorderWidth : palette.borderWidth)
            out.fitted(label.tag, Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: 12),
                       palette.bodyFont(9.5, weight: .bold), fault == .none ? palette.secondaryAccent : valueColor,
                       alignment: .leading)
            let readingRect = Rect2D(x: f.x + 8, y: f.y + 18, width: max(20, f.width - 16), height: 19)
            let readingFont = palette.valueFont(id == .network ? 10 : 14)
            if let numericStreams {
                let stream = numericStreams.panelMetric(id)
                if CydeckNumericStreams.supportsStream(readingSingleLine, maxSlots: stream.maxSlots) {
                    out.numericText(
                        stream,
                        frame: readingRect,
                        font: readingFont,
                        color: valueColor,
                        alignment: .leading,
                        maxSlots: stream.maxSlots,
                        charset: CydeckNumericStreams.hudCharset
                    )
                } else {
                    out.fitted(readingSingleLine, readingRect, readingFont, valueColor, alignment: .leading)
                }
            } else {
                out.fitted(readingSingleLine, readingRect, readingFont, valueColor, alignment: .leading)
            }
            out.fitted(detail, Rect2D(x: f.x + 8, y: f.y + 38, width: max(20, f.width - 16), height: 12),
                       palette.bodyFont(9), palette.muted, alignment: .leading)
            if info.fraction != nil {
                palette.bar(&out, Rect2D(x: f.x + 8, y: f.maxY - 6, width: max(12, f.width - 16), height: 3),
                            fraction: info.fraction, color: barColor)
            }
            if state.focusedID == cardID {
                palette.focusFrame(&out, f)
            }
        }
        .frame(width: cardW, height: 59)
        .onTap { actions.onSelectMetric(id) }
        .focusable(id: cardID, action: { actions.onSelectMetric(id) })
        .cursor(.pointingHand)
        .accessibility(identifier: cardID, label: label.name + ", " + readingSingleLine,
                       value: detail, role: .button, isSelected: selected)
    }

    // MARK: - Processes Stratum

    private var processesBody: some SwiftalView {
        let rows = Array(state.data.processRows.prefix(12))
        let report = screen.orphans
        let orphans = report?.processes ?? []

        return VStack(alignment: .leading, spacing: 4) {
            if let report, report.matched > 0 {
                sectionHeader(L10n.text("orphan.count", report.matched))
                ForEach(orphans.prefix(4), id: \.pid) { orphan in
                    HStack(spacing: 4) {
                        Canvas { f, out in
                            palette.plate(&out, f, border: palette.critical, borderWidth: palette.borderWidth)
                            out.fitted(orphan.name, Rect2D(x: f.x + 8, y: f.y + 3, width: max(20, f.width - 78), height: 13),
                                       palette.bodyFont(10.5, weight: .bold), palette.critical, alignment: .leading)
                            out.fitted("PID \(orphan.pid) · \(Format.bytes(orphan.memoryBytes))",
                                       Rect2D(x: f.x + 8, y: f.y + 15, width: max(20, f.width - 16), height: 11),
                                       palette.valueFont(9, weight: .medium), palette.muted, alignment: .leading)
                        }
                        .frame(width: max(80, innerWidth - 68), height: 28)
                        flatButton("orphan.\(orphan.pid).\(orphan.startToken)", L10n.text("termination.action"), 64, height: 28,
                                   ink: palette.critical, action: { actions.onTerminateOrphan(orphan) })
                    }
                }
            }
            sectionHeader(L10n.text("stratum.processes"))
            if rows.isEmpty {
                Canvas { f, out in
                    palette.plate(&out, f)
                    out.fitted(L10n.text("origin.loading"), Rect2D(x: f.x + 8, y: f.y + 7, width: max(20, f.width - 16), height: 14),
                               palette.bodyFont(10.5), palette.muted, alignment: .leading)
                }
                .frame(width: innerWidth, height: 28)
            } else {
                ForEach(rows, id: \.id) { row in
                    processLine(row, compact: false)
                }
            }
        }
    }

    private func processLine(_ row: PanelData.ProcessRow, compact: Bool, streamIndex: Int? = nil) -> some SwiftalView {
        let h: Float = compact ? 24 : 28
        let color = row.isCulprit ? palette.critical : row.fault == .warning ? palette.warning : palette.text
        let rowID = "lowPower.process.\(row.pid)"
        return Canvas { f, out in
            palette.plate(&out, f, border: row.isCulprit ? palette.critical : palette.border, borderWidth: palette.borderWidth)
            let nameW = max(40, f.width - 118)
            out.fitted(row.name, Rect2D(x: f.x + 8, y: f.y + (compact ? 5 : 3), width: nameW, height: 13),
                       palette.bodyFont(10.5, weight: row.isCulprit ? .bold : .medium), color, alignment: .leading)
            if !compact {
                out.fitted("PID \(row.pid)", Rect2D(x: f.x + 8, y: f.y + 15, width: nameW, height: 11),
                           palette.valueFont(9, weight: .medium), palette.muted, alignment: .leading)
            }
            let cpuRect = Rect2D(x: f.maxX - 108, y: f.midY - 7, width: 50, height: 14)
            let memRect = Rect2D(x: f.maxX - 56, y: f.midY - 7, width: 49, height: 14)
            if let numericStreams, let streamIndex, streamIndex < numericStreams.panelTopCPU.count,
               CydeckNumericStreams.supportsStream(row.cpu, maxSlots: numericStreams.panelTopCPU[streamIndex].maxSlots),
               CydeckNumericStreams.supportsStream(row.memory, maxSlots: numericStreams.panelTopMem[streamIndex].maxSlots) {
                out.numericText(
                    numericStreams.panelTopCPU[streamIndex],
                    frame: cpuRect,
                    font: palette.valueFont(10, weight: .semibold),
                    color: color,
                    alignment: .trailing,
                    maxSlots: numericStreams.panelTopCPU[streamIndex].maxSlots,
                    charset: CydeckNumericStreams.hudCharset
                )
                out.numericText(
                    numericStreams.panelTopMem[streamIndex],
                    frame: memRect,
                    font: palette.valueFont(9.5, weight: .medium),
                    color: palette.muted,
                    alignment: .trailing,
                    maxSlots: numericStreams.panelTopMem[streamIndex].maxSlots,
                    charset: CydeckNumericStreams.hudCharset
                )
            } else {
                out.fitted(row.cpu, cpuRect, palette.valueFont(10, weight: .semibold), color, alignment: .trailing)
                out.fitted(row.memory, memRect, palette.valueFont(9.5, weight: .medium), palette.muted, alignment: .trailing)
            }
            if state.focusedID == rowID {
                palette.focusFrame(&out, f, compact: compact)
            }
        }
        .frame(width: innerWidth, height: h)
        .onTap { actions.onTraceProcess(row.pid, row.startToken, .cpu) }
        .focusable(id: rowID, action: { actions.onTraceProcess(row.pid, row.startToken, .cpu) })
        .cursor(.pointingHand)
        .accessibility(identifier: rowID, label: row.accessibilityLabel, role: .button)
    }

    // MARK: - Agents Stratum

    private var agentsBody: some SwiftalView {
        let countText = screen.agents.isEmpty ? L10n.text("agent.idle") : L10n.text("agent.active", screen.agents.count)
        let calls = Array(state.data.visibleCalls.prefix(6))
        return VStack(alignment: .leading, spacing: 5) {
            sectionHeader(L10n.text("section.agents"))
            Canvas { f, out in
                palette.plate(&out, f)
                out.fitted(countText, Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: 14),
                           palette.bodyFont(10.5, weight: .semibold), palette.secondaryAccent, alignment: .leading)
            }
            .frame(width: innerWidth, height: 24)
            ForEach(AgentTarget.allCases, id: \.rawValue) { target in
                agentCard(target, state.data.agentPresentation(target))
            }
            if !calls.isEmpty {
                sectionHeader(L10n.text("section.calls"))
                ForEach(calls.indices, id: \.self) { index in
                    let call = calls[index]
                    let time = call.date.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: L10n.locale))
                    Canvas { f, out in
                        palette.plate(&out, f)
                        out.fitted(time + "  " + call.agent + " · " + PanelView.toolLabel(call),
                                   Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: 13),
                                   palette.valueFont(9.5, weight: .medium), palette.text, alignment: .leading)
                    }
                    .frame(width: innerWidth, height: 23)
                }
            }
        }
    }

    private func agentCard(_ target: AgentTarget, _ row: PanelAgentPresentation) -> some SwiftalView {
        let btnSpec: (key: String, ink: ColorRGBA, action: @Sendable () -> Void)? = switch row.state {
        case .notInstalled?: ("agent.connect", palette.secondaryAccent, { actions.perform(.connect, target) })
        case .installed?: ("agent.disconnect", palette.critical, { actions.perform(.disconnect, target) })
        case .pathUpdateNeeded?: ("agent.reconnect", palette.secondaryAccent, { actions.perform(.connect, target) })
        case .checkFailed?: ("agent.retry", palette.secondaryAccent, actions.refreshRegistrations)
        case .nameConflict?: ("agent.replace", palette.warning, { actions.confirm(target) })
        default: nil
        }
        let statusText = [row.status, row.operation].compactMap { $0 }.joined(separator: " · ")
        let btnW: Float = btnSpec == nil ? 0 : 76
        let rowID = PanelFocus.row(target).id
        return HStack(spacing: 4) {
            Canvas { f, out in
                palette.plate(&out, f, border: row.messageIsError ? palette.critical : palette.border, borderWidth: palette.borderWidth)
                out.fitted(target.displayName, Rect2D(x: f.x + 8, y: f.y + 4, width: max(20, f.width - 16), height: 14),
                           palette.bodyFont(11, weight: .bold), palette.accent, alignment: .leading)
                out.fitted(row.message ?? statusText, Rect2D(x: f.x + 8, y: f.y + 19, width: max(20, f.width - 16), height: 13),
                           palette.bodyFont(9.5), row.messageIsError ? palette.critical : palette.muted, alignment: .leading)
                if state.focusedID == rowID {
                    palette.focusFrame(&out, f)
                }
            }
            .frame(width: max(60, innerWidth - (btnSpec == nil ? 0 : btnW + 4)), height: 36)
            .focusable(id: rowID)
            .accessibility(identifier: rowID, label: target.displayName,
                           value: row.operation ?? row.status, role: .group)
            if let btnSpec {
                let title = L10n.text(btnSpec.key)
                flatButton(PanelFocus.action(target, title).id, title, btnW, height: 36,
                           ink: btnSpec.ink, action: btnSpec.action)
            }
        }
    }

    // MARK: - Memory Body

    private var memoryBody: some SwiftalView {
        let rows = screen.memoryLeaders
        let relief = screen.memoryRelief
        let cancel = relief.canCancel
        let canRequest = screen.canRequestMemoryReliefNotification
        let copyKey = state.memoryPanel == .copied ? "copied" : state.memoryPanel == .copyFailed ? "copyFailed" : "wait"
        return VStack(alignment: .leading, spacing: 5) {
            sectionHeader(L10n.text("memory.state.title"))
            Canvas { f, out in
                palette.plate(&out, f)
                out.fitted(L10n.text("memory.state.hint"), Rect2D(x: f.x + 8, y: f.y + 4, width: max(20, f.width - 16), height: 13),
                           palette.bodyFont(9.5), palette.text, alignment: .leading)
                out.fitted(L10n.text("memory.state.hint2"), Rect2D(x: f.x + 8, y: f.y + 18, width: max(20, f.width - 16), height: 13),
                           palette.bodyFont(9.5), palette.muted, alignment: .leading)
                if let readout = screen.memoryReadout {
                    out.fitted(readout, Rect2D(x: f.x + 8, y: f.y + 33, width: max(20, f.width - 16), height: 13),
                               palette.valueFont(9.5, weight: .semibold), palette.secondaryAccent, alignment: .leading)
                }
            }
            .frame(width: innerWidth, height: 52)
            ForEach(rows.prefix(6), id: \.identity) { node in
                let owner = node.owner.flatMap { screen.tree?.nodes[$0] }
                let name = owner.map { $0.pid == node.pid ? node.name : $0.name + " › " + node.name } ?? node.name
                Canvas { f, out in
                    palette.plate(&out, f)
                    out.fitted(name, Rect2D(x: f.x + 8, y: f.y + 5, width: max(30, f.width - 122), height: 13),
                               palette.bodyFont(10), palette.text, alignment: .leading)
                    out.fitted("PID \(node.pid)", Rect2D(x: f.maxX - 112, y: f.y + 5, width: 52, height: 13),
                               palette.valueFont(9, weight: .medium), palette.muted, alignment: .trailing)
                    out.fitted(node.own.display(.memory), Rect2D(x: f.maxX - 58, y: f.y + 5, width: 50, height: 13),
                               palette.valueFont(9.5, weight: .semibold), palette.secondaryAccent, alignment: .trailing)
                }
                .frame(width: innerWidth, height: 24)
            }
            HStack(spacing: 4) {
                flatButton("history.memory.notify", L10n.text(cancel ? "memory.relief.cancel" : "memory.relief.request"),
                           (innerWidth - 4) / 2, height: 26, enabled: cancel || canRequest,
                           ink: cancel ? palette.critical : palette.secondaryAccent,
                           action: { actions.onMemory(cancel ? .cancel : .notify) })
                flatButton("history.memory.copy", L10n.text("memory.state." + copyKey),
                           (innerWidth - 4) / 2, height: 26,
                           ink: state.memoryPanel == .copyFailed ? palette.critical : palette.secondaryAccent,
                           action: { actions.onMemory(.copyWait) })
            }
            flatButton("history.memory.orphans", L10n.text("memory.state.orphans"), innerWidth, height: 26,
                       ink: (screen.orphans?.matched ?? 0) > 0 ? palette.critical : palette.secondaryAccent,
                       action: { actions.onMemory(.orphans) })
        }
    }

    // MARK: - Settings Body

    private var settingsBody: some SwiftalView {
        let options = screen.menuBarOptions
        let overlay = screen.overlayOptions
        let login = screen.launchAtLogin
        let half = (innerWidth - 4) / 2
        let quarter = (innerWidth - 12) / 4
        let fifth = (innerWidth - 16) / 5
        let corners = OverlayCorner.allCases
        let cornerFont = palette.bodyFont(10.5, weight: .bold)
        let cornerQuarterTextW = (innerWidth - 12) / 4 - 12
        let cornerColumns = corners.allSatisfy {
            CoreTextMeasurer.shared.measure($0.label, font: cornerFont).width <= cornerQuarterTextW
        } ? 4 : 2
        let cornerW = (innerWidth - Float(cornerColumns - 1) * 4) / Float(cornerColumns)
        let cornerRows = stride(from: 0, to: corners.count, by: cornerColumns).map {
            Array(corners[$0..<min($0 + cornerColumns, corners.count)])
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                sectionHeader(L10n.text("settings.title"), width: max(60, innerWidth - 74))
                flatButton("lowPower.settings.done", L10n.text("settings.done"), 70, height: 22,
                           selected: true, action: actions.onToggleSettings)
            }
            sectionHeader(L10n.text("settings.panelTheme"))
            HStack(spacing: 4) {
                ForEach(PanelAppearance.allCases, id: \.rawValue) { appearance in
                    flatButton("cydeck.theme." + appearance.rawValue, appearance.title, half, height: 26,
                               selected: screen.panelAppearance == appearance,
                               action: { actions.setAppearance(appearance) })
                }
            }
            sectionHeader(L10n.text("settings.menu"))
            HStack(spacing: 4) {
                ForEach(MenuBarMetric.allCases, id: \.rawValue) { metric in
                    flatButton("cydeck.menuBar." + metric.rawValue, metric.tag, fifth, height: 24,
                               selected: options.metrics.contains(metric),
                               action: { actions.setMenuBarOptions(options.toggling(metric)) })
                }
            }
            sectionHeader(L10n.text("settings.hud"))
            flatButton("cydeck.overlayHUD", L10n.text(state.isHistoryScreen ? "settings.deviceHUD" : "settings.hud"),
                       innerWidth, height: 26, selected: overlay.isEnabled) {
                var next = overlay
                next.isEnabled.toggle()
                actions.setOverlayOptions(next)
            }
            if overlay.isEnabled {
                if !state.isHistoryScreen {
                    HStack(spacing: 4) {
                        ForEach(OverlayStyle.allCases, id: \.rawValue) { style in
                            let title = style == .strip ? L10n.text("style.minimal") : style.label
                            flatButton("cydeck.overlayStyle." + style.rawValue, title, half, height: 24,
                                       selected: overlay.style == style) {
                                var next = overlay
                                next.style = style
                                actions.setOverlayOptions(next)
                            }
                        }
                    }
                }
                sectionHeader(L10n.text("settings.surfaceLock"))
                let segW = (innerWidth - 8) / 3
                HStack(spacing: 4) {
                    ForEach(DeckSurfaceLock.allCases, id: \.rawValue) { lock in
                        flatButton("cydeck.surfaceLock." + lock.rawValue, lock.title, segW, height: 24,
                                   selected: overlay.surfaceLock == lock) {
                            var next = overlay
                            next.surfaceLock = lock
                            actions.setOverlayOptions(next)
                        }
                    }
                }
                sectionHeader(L10n.text("settings.corner"))
                ForEach(cornerRows.indices, id: \.self) { rowIdx in
                    HStack(spacing: 4) {
                        ForEach(cornerRows[rowIdx], id: \.rawValue) { corner in
                            flatButton("cydeck.overlayCorner." + corner.rawValue, corner.label, cornerW, height: 24,
                                       selected: overlay.preset == corner, help: corner.fullLabel) {
                                actions.setOverlayOptions(overlay.pinned(to: corner))
                            }
                        }
                    }
                }
            }
            sectionHeader(L10n.text("settings.behavior"))
            HStack(spacing: 4) {
                flatButton("cydeck.crtEffect", L10n.text("settings.crt"), half, height: 26,
                           selected: screen.crtEffectEnabled, action: { actions.setCRT(!screen.crtEffectEnabled) })
                flatButton("cydeck.soundEffects", L10n.text("settings.sound"), half, height: 26,
                           selected: screen.soundEnabled, action: { actions.setSound(!screen.soundEnabled) })
            }
            if palette.isDem {
                flatButton("cydeck.debugZoneLabels", L10n.text("settings.zoneLabels") + "  ⌘D", innerWidth, height: 26,
                           selected: screen.debugZoneLabelsEnabled,
                           action: { actions.setDebugZoneLabels(!screen.debugZoneLabelsEnabled) })
            }
            sectionHeader(L10n.text("settings.ice"))
            HStack(spacing: 4) {
                ForEach(ICEShieldLevel.allCases, id: \.rawValue) { level in
                    flatButton("cydeck.ice." + level.rawValue, level.title, quarter, height: 24,
                               selected: screen.iceShield == level, help: L10n.text("settings.iceHelp")) {
                        actions.setICEShield(level)
                    }
                }
            }
            flatButton("cydeck.launchAtLogin", L10n.text("settings.login"), innerWidth, height: 26,
                       selected: login.isEnabled, enabled: !login.busy,
                       action: { actions.onSetLaunchAtLogin(!login.isEnabled) })
            if let message = login.message {
                let msgColor = login.messageIsError ? palette.critical : palette.warning
                Canvas { f, out in
                    palette.plate(&out, f, border: msgColor, borderWidth: palette.borderWidth)
                    out.fitted(message, Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: max(12, f.height - 10)),
                               palette.bodyFont(9.5, weight: .medium), msgColor, alignment: .leading)
                }
                .frame(width: innerWidth, height: 26)
                .accessibility(identifier: "login.message", label: message, role: .staticText)
            }
            if login.offerSettings {
                flatButton("cydeck.loginSettings", L10n.text("login.settings"), innerWidth, height: 26,
                           action: actions.openLoginItemsSettings)
            }
        }
    }

    // MARK: - Flat 2D Helpers

    private func sectionHeader(_ text: String, width headerW: Float? = nil) -> some SwiftalView {
        let w = headerW ?? innerWidth
        let h: Float = palette.isDem ? 20 : 15
        return Canvas { f, out in
            if palette.isDem {
                out.chamferRect(f, cut: 2.5, fill: palette.plateFill,
                                border: palette.border, borderWidth: palette.borderWidth, glow: 0)
                out.fitted(text, Rect2D(x: f.x + 6, y: f.y + 3, width: max(20, f.width - 12), height: max(10, f.height - 6)),
                           palette.bodyFont(10, weight: .bold), palette.accent, alignment: .leading)
            } else {
                out.fitted(text, Rect2D(x: f.x + 2, y: f.y + 1, width: max(20, f.width - 4), height: 13),
                           palette.bodyFont(10, weight: .bold), palette.accent, alignment: .leading)
            }
        }
        .frame(width: w, height: h)
        .accessibility(identifier: "lowPower.section." + text, label: text, role: .header)
    }

    private func flatButton(_ id: String, _ title: String, _ w: Float, height h: Float = 26,
                            selected: Bool = false, enabled: Bool = true,
                            ink: ColorRGBA? = nil, label: String? = nil, help: String? = nil,
                            action: @escaping @Sendable () -> Void) -> some SwiftalView {
        let border = !enabled ? (selected ? palette.activeBorder.opacity(0.65) : palette.muted)
            : selected ? palette.activeBorder : (ink ?? palette.border)
        let fill = !enabled ? palette.buttonFill : selected ? palette.selectedFill : palette.buttonFill
        let fg = !enabled ? palette.muted : selected ? palette.selectedText : (ink ?? palette.text)
        let buttonCut = min(palette.cut, 4)
        return Canvas { f, out in
            out.chamferRect(f, cut: buttonCut, fill: fill, border: border,
                            borderWidth: selected ? palette.activeBorderWidth : palette.borderWidth, glow: 0)
            if !palette.isDem && selected && enabled {
                let insetRect = f.expanded(-1.2)
                if insetRect.width > 4, insetRect.height > 4 {
                    out.chamferRect(insetRect, cut: max(1, buttonCut - 1), fill: .clear,
                                    border: Ink.ground.rgba, borderWidth: 1.2, glow: 0)
                }
            }
            out.fitted(title, Rect2D(x: f.x + 4, y: f.y + 3, width: max(8, f.width - 8), height: max(10, f.height - 6)),
                       palette.bodyFont(10.5, weight: selected ? .bold : .semibold), fg, alignment: .center)
            if state.focusedID == id {
                palette.focusFrame(&out, f, cut: buttonCut, compact: h <= 24)
            }
        }
        .frame(width: w, height: h)
        .onTap { if enabled { action() } }
        .focusable(id: id, action: enabled ? action : nil)
        .cursor(enabled ? .pointingHand : .arrow)
        .accessibility(identifier: id, label: label ?? title, help: help, role: .button, isSelected: selected, isEnabled: enabled)
    }

    private func flatIconButton(_ id: String, _ symbol: String, label: String,
                                selected: Bool = false, width w: Float = 26, height h: Float = 44,
                                action: @escaping @Sendable () -> Void) -> some SwiftalView {
        return Canvas { f, out in
            out.chamferRect(f, cut: 3, fill: selected ? palette.selectedFill : palette.buttonFill,
                            border: selected ? palette.activeBorder : palette.border,
                            borderWidth: selected ? palette.activeBorderWidth : palette.borderWidth, glow: 0)
            if !palette.isDem && selected {
                let insetRect = f.expanded(-1.2)
                if insetRect.width > 4, insetRect.height > 4 {
                    out.chamferRect(insetRect, cut: 2, fill: .clear,
                                    border: Ink.ground.rgba, borderWidth: 1.2, glow: 0)
                }
            }
            out.fitted(symbol, Rect2D(x: f.x + 2, y: f.y + 2, width: max(8, f.width - 4), height: max(8, f.height - 4)),
                       palette.bodyFont(14, weight: .bold), selected ? palette.selectedText : palette.text, alignment: .center)
            if state.focusedID == id {
                palette.focusFrame(&out, f, cut: 3, compact: true)
            }
        }
        .frame(width: w, height: h)
        .onTap(action)
        .focusable(id: id, action: action)
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: label, role: .button, isSelected: selected)
    }
}
