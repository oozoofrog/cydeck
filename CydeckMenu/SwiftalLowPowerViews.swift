import CydeckCore
import Foundation
import Swiftal

/// Flat 2D palette of the CYDECK Low Power views. DEM keeps its board and stops it instead.
/// Strictly zero 3D layers, zero blur/glass shaders, zero glow, and zero continuous GPU effects.
struct LowPowerPalette {
    let highContrast: Bool
    let opaqueBackdrop: Bool
    let frameFill: ColorRGBA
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

    init(options: DisplayOptions = DisplayOptions()) {
        let hc = options.increaseContrast
        let rt = options.reduceTransparency
        highContrast = hc
        opaqueBackdrop = hc || rt
        borderWidth = hc ? 2.0 : 1.0
        activeBorderWidth = hc ? 2.2 : 1.4
        badgeBorderWidth = hc ? 1.6 : 0.8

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

    func titleFont(_ size: Float) -> FontSpec {
        FontSpec(family: "Orbitron-Bold", size: size, weight: .bold, monospacedDigits: true)
    }

    func valueFont(_ size: Float, weight: FontWeight = .bold) -> FontSpec {
        FontSpec(family: "JetBrainsMono-Bold", size: size, weight: weight, monospacedDigits: true)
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
        let bracketColor = focusRing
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
            let palette = LowPowerPalette(options: state.theme.options)
            let size = state.viewport
            let notice = state.update
            let cpuText = compactValue(p.cutaway.components[.cpu])
            let memText = compactValue(p.cutaway.components[.memory])
            let loadText = L10n.text("lowPower.load", String(p.strain.score))
            let loadPrefix = L10n.text("lowPower.load", "").trimmingCharacters(in: .whitespaces)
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
                                               Ink.ground.rgba,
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
                    let badgeW = min(64, max(36, badgeFont.width(of: badgeText) + 10))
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
                        let prefixW = min(max(14, colW - 26),
                                          loadFont.width(of: loadPrefix) + 3)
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
                font.width(of: $0) <= innerW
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
            if small.width(of: title) <= innerW {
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
            let text = phase != .checking && font.width(of: full) <= innerW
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
/// Keeps the 3 strata (`SYS` / `PROC` / `AGT`) and inline updates while dropping all 3D viewports, cutaway schematics, gear trains, sparklines, CRT, glow, and animations.
struct SwiftalLowPowerPanelView: SwiftalView {
    let state: SwiftalPanelState
    let actions: SwiftalPanelActions
    let collaboration: CollaborationPresentation
    let numericStreams: CydeckNumericStreams?

    init(state: SwiftalPanelState, actions: SwiftalPanelActions,
         collaboration: CollaborationPresentation? = nil,
         numericStreams: CydeckNumericStreams? = nil) {
        self.state = state
        self.actions = actions
        self.collaboration = collaboration ?? L10n.withLocale(state.language.rawValue) {
            CollaborationPresentation(
                appearance: state.data.screen.panelAppearance,
                summary: state.data.collaboration,
                cues: state.collaborationCues,
                options: state.theme.options,
                pinnedPhase: state.pinnedPhase
            )
        }
        self.numericStreams = numericStreams
    }

    private var palette: LowPowerPalette { LowPowerPalette(options: state.theme.options) }
    private var width: Float { Float(state.size.width) }
    private var height: Float { Float(state.size.height) }
    private var inset: Float { 10 }
    private var innerWidth: Float { max(120, width - inset * 2) }
    private var screen: ScreenSnapshot { state.data.screen }

    /// Nothing moves here, so a request shows only as its trace.
    private func trace(_ out: inout PrimitiveEmitter, _ rect: Rect2D, _ place: AgentRequestPlace) {
        guard state.requestMarks.traces[place] != nil else { return }
        CydeckRequest.trace(&out, rect, litAt: 0, outset: 0)
    }

    var body: some SwiftalView {
        L10n.withLocale(state.language.rawValue) {
            let hasUpdate = state.softwareUpdate != nil
            let headerH: Float = 44
            let updateH: Float = hasUpdate ? 28 : 0
            let tabsH: Float = 28
            let footerH: Float = 30
            let verticalChrome = inset * 2 + headerH + updateH + tabsH + footerH
                + (hasUpdate ? 6 : 0) + 18
            let bodyH = max(80, height - verticalChrome)

            return AnySwiftalView(
                ZStack(alignment: .topLeading) {
                    Canvas(size: Size2D(width: width, height: height)) { f, out in
                        let cut: Float = state.hasRoundedFrame ? 10 : 0
                        out.chamferRect(f, cut: cut, fill: palette.frameFill, border: palette.border,
                                        borderWidth: palette.borderWidth, glow: 0)
                        out.roundedRect(Rect2D(x: f.x + cut + 4, y: f.y + 1, width: max(10, f.width - (cut + 4) * 2), height: 2),
                                        fill: palette.accent, cornerRadius: 0.5, glow: 0)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        header.frame(width: innerWidth, height: headerH)
                        if let notice = state.softwareUpdate {
                            updateRow(notice).frame(width: innerWidth, height: updateH)
                        }
                        tabBar.frame(width: innerWidth, height: tabsH)
                        Swiftal.ScrollView(.vertical, id: state.stratum.scrollRegion) {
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
        let titleText = "CYDECK"
        let subText = [hw.modelName, chip].filter { !$0.isEmpty }.joined(separator: " · ")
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
                let badgeW = min(68, max(38, badgeFont.width(of: badge) + 10))
                let tx = f.x + 9
                let availTitle = max(40, f.width - 16 - badgeW - 6)
                out.fitted(titleText, Rect2D(x: tx, y: f.y + 4, width: availTitle, height: 19),
                           palette.titleFont(14), palette.accent, alignment: .leading)
                out.fitted(subText, Rect2D(x: tx, y: f.y + 24, width: availTitle, height: 14),
                           palette.bodyFont(9.5, weight: .medium), palette.muted, alignment: .leading)
                let pill = Rect2D(x: f.maxX - badgeW - 7, y: f.midY - 9, width: badgeW, height: 18)
                out.chamferRect(pill, cut: 2.5, fill: palette.plateInsetFill, border: palette.accent,
                                borderWidth: palette.badgeBorderWidth, glow: 0)
                out.fitted(badge, Rect2D(x: pill.x + 3, y: pill.y + 1, width: pill.width - 6, height: 16),
                           badgeFont, palette.accent, alignment: .center)
                trace(&out, f, .badge)
            }
            .frame(width: titleW, height: 44)
            .accessibility(identifier: "panel.header", label: titleText + ", " + L10n.text("lowPower.mode"),
                           help: state.requestHelp(.hardware), role: .header)

            flatIconButton(PanelFocus.menuBarToggle.id, "⚙", label: L10n.text("settings.title"),
                           selected: false, action: actions.onOpenSettings)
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
            let readyText = version + " · " + notice.phase.title
            let actionTitle = notice.phase.action ?? L10n.text("update.installAction")
            let btnW: Float = 96
            return AnySwiftalView(
                HStack(spacing: 6) {
                    Canvas { f, out in
                        palette.plate(&out, f, border: palette.activeBorder, borderWidth: palette.borderWidth)
                        out.fitted(readyText,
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
        let hasBack = state.canGoBack
        let backW: Float = hasBack ? 28 : 0
        let gap: Float = 4
        let segW = (innerWidth - (hasBack ? backW + gap : 0) - gap * 2) / 3
        let badges = SwiftalMainPanelView.RailBadges(state.data)
        // Eagerly capture all localized titles and accessibility labels inside L10n.withLocale before ForEach.
        let agentCountText = badges.agents > 99 ? "99+" : "\(badges.agents)"
        let tabSpecs: [(stratum: PanelStratum, selected: Bool, text: String, label: String, showGlyph: Bool, rim: ColorRGBA)] =
            PanelStratum.allCases.map { stratum in
                let selected = state.stratum == stratum
                let text: String = switch stratum {
                case .system: badges.load >= .elevated ? "\(stratum.tag) \(badges.score)" : stratum.title
                case .processes: badges.orphans > 0 ? "\(stratum.title) (\(badges.orphans))" : stratum.title
                case .agents: badges.agents > 0 ? "\(stratum.title) (\(agentCountText))" : stratum.title
                }
                let rim: ColorRGBA = selected ? palette.activeBorder
                    : (stratum == .system && badges.severity == .critical) ? palette.critical : palette.border
                return (stratum, selected, text, badges.label(stratum),
                        stratum == .agents && collaboration.summary.showsRailIndicator, rim)
            }
        let backLabel = L10n.text("rail.back")
        return HStack(spacing: gap) {
            if hasBack {
                flatIconButton("panel.back", "‹", label: backLabel, width: 28, height: 28, action: actions.onBack)
            }
            ForEach(tabSpecs.indices, id: \.self) { idx in
                let spec = tabSpecs[idx]
                let collabCtx = CollaborationDrawContext(
                    contrast: state.theme.options.increaseContrast,
                    lowPower: true,
                    reduceMotion: state.theme.options.reduceMotion,
                    selected: false,
                    focused: state.focusedID == spec.stratum.focusID,
                    still: true
                )
                Canvas { f, out in
                    palette.plate(&out, f, border: spec.rim,
                                  borderWidth: spec.selected ? palette.activeBorderWidth : palette.borderWidth,
                                  fill: spec.selected ? (Ink.surface.rgba) : palette.plateFill)
                    let textRightInset: Float = spec.showGlyph ? 16 : 4
                    out.fitted(spec.text, Rect2D(x: f.x + 4, y: f.y + 5, width: max(12, f.width - 4 - textRightInset), height: 16),
                               palette.bodyFont(11, weight: spec.selected ? .bold : .medium),
                               spec.selected ? palette.text : palette.muted, alignment: .center)
                    if spec.showGlyph {
                        let glyphRect = Rect2D(x: f.maxX - 15, y: f.midY - 5, width: 12, height: 10)
                        collaboration.status.drawRail(&out, glyphRect, collabCtx)
                    }
                    if spec.selected {
                        out.roundedRect(Rect2D(x: f.x + 6, y: f.maxY - 2.5, width: max(8, f.width - 12), height: 2),
                                        fill: palette.accent, cornerRadius: 0.5, glow: 0)
                    }
                    trace(&out, f, .tab(spec.stratum))
                    if state.focusedID == spec.stratum.focusID {
                        palette.focusFrame(&out, f, compact: true)
                    }
                }
                .frame(width: segW, height: 28)
                .onTap { actions.onSelectStratum(spec.stratum) }
                .focusable(id: spec.stratum.focusID, action: { actions.onSelectStratum(spec.stratum) })
                .cursor(.pointingHand)
                .accessibility(identifier: spec.stratum.focusID, label: spec.label, help: state.tabRequestHelp(spec.stratum),
                               role: .radioButton, isSelected: spec.selected)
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
                                            options: state.theme.options).telemetry
        let metricRows: [[MetricID]] = [[.cpu, .gpu], [.memory, .disk], [.network, .battery]]
        let cellGap: Float = 6
        let cellW = (innerWidth - cellGap) / 2
        let topRows = Array(state.data.processRows.prefix(3))
        let loadPrefix = L10n.text("lowPower.load", "").trimmingCharacters(in: .whitespaces)
        let tierLabel = strain.tier.label
        let loadSummary = L10n.text("lowPower.load", String(strain.score)) + " · " + tierLabel
        let loadingText = L10n.text("origin.loading")

        return VStack(alignment: .leading, spacing: 6) {
            // Strain & Telemetry Summary Plate
            Canvas { f, out in
                let faultColor = strain.tier >= .cyberpsychosis ? palette.critical
                    : strain.tier >= .elevated ? palette.warning : palette.ok
                palette.plate(&out, f, border: strain.tier >= .elevated ? faultColor : palette.border, borderWidth: palette.borderWidth)
                let summaryW = max(40, f.width * 0.56)
                if let numericStreams {
                    let loadFont = palette.bodyFont(11, weight: .bold)
                    let prefixW = min(max(20, summaryW * 0.45),
                                      loadFont.width(of: loadPrefix) + 4)
                    let numW: Float = 26
                    out.fitted(loadPrefix, Rect2D(x: f.x + 8, y: f.y + 6, width: prefixW, height: 16),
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
                    out.fitted("· " + tierLabel,
                               Rect2D(x: f.x + 8 + prefixW + numW, y: f.y + 6,
                                      width: max(20, summaryW - prefixW - numW), height: 16),
                               loadFont, faultColor, alignment: .leading)
                } else {
                    out.fitted(loadSummary,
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
                trace(&out, f, .gauge)
            }
            .frame(width: innerWidth, height: 39)
            .accessibility(identifier: "lowPower.summary", label: strain.accessibilityLabel,
                           help: state.requestHelp(.overview), role: .staticText)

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
                sectionHeader(L10n.text("stratum.processes") + " · " + L10n.text("glance.title"))
                if topRows.isEmpty {
                    Canvas { f, out in
                        palette.plate(&out, f)
                        out.fitted(loadingText, Rect2D(x: f.x + 8, y: f.y + 6, width: max(20, f.width - 16), height: 14),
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
            trace(&out, f, .slot(id))
            if state.focusedID == cardID {
                palette.focusFrame(&out, f)
            }
        }
        .frame(width: cardW, height: 59)
        .onTap { actions.onSelectMetric(id) }
        .focusable(id: cardID, action: { actions.onSelectMetric(id) })
        .cursor(.pointingHand)
        .accessibility(identifier: cardID, label: label.name + ", " + readingSingleLine,
                       value: detail, help: state.requestHelp(.metric(id)), role: .button, isSelected: selected)
    }

    // MARK: - Processes Stratum

    private var processesBody: some SwiftalView {
        let rows = Array(state.data.processRows.prefix(12))
        let report = screen.orphans
        let orphans = report?.processes ?? []
        let loadingText = L10n.text("origin.loading")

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
                    out.fitted(loadingText, Rect2D(x: f.x + 8, y: f.y + 7, width: max(20, f.width - 16), height: 14),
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

    private struct LowPowerAgentCardSpec {
        let target: AgentTarget
        let rowID: String
        let statusLine: String
        let collabLine: String?
        let collabInk: ColorRGBA
        let messageIsError: Bool
        let valueLabel: String
        let hasCollab: Bool
        let button: (id: String, title: String, ink: ColorRGBA, action: @Sendable () -> Void)?
    }

    private var agentsBody: some SwiftalView {
        // Capture all localized strings eagerly inside L10n.withLocale before any lazy ForEach or Canvas closure.
        let summary = collaboration.summary
        let primaryLine = summary.primaryHeaderLine()
        let secondaryBadges = summary.secondaryBadges()
        let secondaryLine = secondaryBadges.isEmpty ? nil : secondaryBadges.joined(separator: " · ")
        let spokenSummary = summary.headerLine()
        let lastExchangeText = collaboration.status.lastExchange?.shortLabel()
        let agentsHeader = L10n.text("section.agents")
        let clientsHeader = L10n.text("section.clients")
        let callsHeader = L10n.text("section.calls")
        let cardSpecs: [LowPowerAgentCardSpec] = AgentTarget.allCases.map { target in
            let row = state.data.agentPresentation(target)
            let btnSpec: (key: String, ink: ColorRGBA, action: @Sendable () -> Void)? = switch row.state {
            case .notInstalled?: ("agent.connect", palette.secondaryAccent, { actions.perform(.connect, target) })
            case .installed?: ("agent.disconnect", palette.critical, { actions.perform(.disconnect, target) })
            case .pathUpdateNeeded?: ("agent.reconnect", palette.secondaryAccent, { actions.perform(.connect, target) })
            case .checkFailed?: ("agent.retry", palette.secondaryAccent, actions.refreshRegistrations)
            case .nameConflict?: ("agent.replace", palette.warning, { actions.confirm(target) })
            default: nil
            }
            let regLine = row.message ?? [row.status, row.operation].compactMap { $0 }.joined(separator: " · ")
            let collabBadge = row.collaboration?.badgeText()
            let collabInk: ColorRGBA = if let info = row.collaboration {
                switch info.health {
                case .degradedFault: palette.critical
                case .stale, .unverified, .checking: palette.warning
                case .healthy: info.hasDrift ? palette.warning : palette.ok
                case .connected, .idle: info.hasDrift ? palette.warning : palette.secondaryAccent
                }
            } else {
                palette.muted
            }
            let combinedValue = [row.operation ?? row.status, collabBadge].compactMap { $0 }.joined(separator: " · ")
            let hasCollab = row.collaboration.map { $0.peerCount > 0 || $0.hasDrift || $0.fault != nil } ?? false
            let button: (id: String, title: String, ink: ColorRGBA, action: @Sendable () -> Void)? = btnSpec.map { spec in
                let title = L10n.text(spec.key)
                return (PanelFocus.action(target, title).id, title, spec.ink, spec.action)
            }
            return LowPowerAgentCardSpec(
                target: target,
                rowID: PanelFocus.row(target).id,
                statusLine: regLine,
                collabLine: collabBadge,
                collabInk: collabInk,
                messageIsError: row.messageIsError,
                valueLabel: combinedValue,
                hasCollab: hasCollab,
                button: button
            )
        }
        let unknownRows: [(id: String, text: String, ink: ColorRGBA)] = summary.unknownClients.prefix(4).map { client in
            let ink: ColorRGBA = switch client.health {
            case .degradedFault: palette.critical
            case .stale, .unverified, .checking: palette.warning
            case .healthy: palette.ok
            case .connected, .idle: palette.text
            }
            return ("client." + client.name, "◆ " + client.name + " · " + client.detailLabel(), ink)
        }
        let moreClientsText = summary.unknownClients.count > 4 ? L10n.text("client.more", summary.unknownClients.count - 4) : nil
        let callLines = state.data.visibleCalls.prefix(6).map { call in
            let time = call.date.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: L10n.locale))
            return time + "  " + call.agent + " · " + PanelView.toolLabel(call)
        }
        let headerInk: ColorRGBA = switch summary.overallHealth {
        case .degradedFault: palette.critical
        case .stale, .unverified, .checking: palette.warning
        case .healthy: palette.ok
        case .connected, .idle: palette.secondaryAccent
        }
        let bannerH: Float = secondaryLine == nil ? 24 : 38
        let collabCtx = CollaborationDrawContext(
            contrast: state.theme.options.increaseContrast,
            lowPower: true,
            reduceMotion: state.theme.options.reduceMotion,
            still: true
        )
        return VStack(alignment: .leading, spacing: 5) {
            sectionHeader(agentsHeader)
            Canvas { f, out in
                palette.plate(&out, f, border: summary.overallHealth == .degradedFault ? palette.critical : palette.border,
                              borderWidth: palette.borderWidth)
                let glyphRect = Rect2D(x: f.x + 6, y: f.y + 6, width: 14, height: 12)
                collaboration.status.drawChamberBadge(&out, glyphRect, collabCtx)
                let exchangeReserve: Float = lastExchangeText == nil ? 0 : 76
                out.fitted(primaryLine, Rect2D(x: f.x + 24, y: f.y + 5, width: max(20, f.width - 30 - exchangeReserve), height: 14),
                           palette.bodyFont(10.5, weight: .semibold), headerInk, alignment: .leading)
                if let lastExchangeText {
                    out.fitted(lastExchangeText, Rect2D(x: f.maxX - 76, y: f.y + 5, width: 70, height: 14),
                               palette.valueFont(9.5, weight: .semibold), palette.text, alignment: .trailing)
                }
                if let secondaryLine {
                    out.fitted(secondaryLine, Rect2D(x: f.x + 24, y: f.y + 20, width: max(20, f.width - 30), height: 13),
                               palette.bodyFont(9.5, weight: .medium), palette.warning, alignment: .leading)
                }
            }
            .frame(width: innerWidth, height: bannerH)
            .accessibility(identifier: "agent.sessions",
                           label: [spokenSummary, lastExchangeText].compactMap { $0 }.joined(separator: ", "),
                           role: .staticText)
            ForEach(cardSpecs.indices, id: \.self) { index in
                agentCard(cardSpecs[index])
            }
            if !unknownRows.isEmpty {
                sectionHeader(clientsHeader)
                ForEach(unknownRows.indices, id: \.self) { index in
                    let item = unknownRows[index]
                    Canvas { f, out in
                        palette.plate(&out, f)
                        out.fitted(item.text, Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: 13),
                                   palette.bodyFont(9.5, weight: .medium), item.ink, alignment: .leading)
                    }
                    .frame(width: innerWidth, height: 23)
                    .accessibility(identifier: item.id, label: item.text, role: .staticText)
                }
                if let moreClientsText {
                    Canvas { f, out in
                        palette.plate(&out, f)
                        out.fitted(moreClientsText, Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: 13),
                                   palette.bodyFont(9.5), palette.muted, alignment: .leading)
                    }
                    .frame(width: innerWidth, height: 22)
                    .accessibility(identifier: "client.more", label: moreClientsText, role: .staticText)
                }
            }
            if !callLines.isEmpty {
                sectionHeader(callsHeader)
                ForEach(callLines.indices, id: \.self) { index in
                    let lineText = callLines[index]
                    Canvas { f, out in
                        palette.plate(&out, f)
                        out.fitted(lineText,
                                   Rect2D(x: f.x + 8, y: f.y + 5, width: max(20, f.width - 16), height: 13),
                                   palette.valueFont(9.5, weight: .medium), palette.text, alignment: .leading)
                    }
                    .frame(width: innerWidth, height: 23)
                }
            }
        }
    }

    private func agentCard(_ spec: LowPowerAgentCardSpec) -> some SwiftalView {
        let collabCtx = CollaborationDrawContext(
            contrast: state.theme.options.increaseContrast,
            lowPower: true,
            reduceMotion: state.theme.options.reduceMotion,
            still: true
        )
        let btnW: Float = spec.button == nil ? 0 : 76
        let cardH: Float = spec.collabLine == nil ? 36 : 48
        return HStack(spacing: 4) {
            Canvas { f, out in
                palette.plate(&out, f, border: spec.messageIsError ? palette.critical : palette.border, borderWidth: palette.borderWidth)
                out.fitted(spec.target.displayName, Rect2D(x: f.x + 8, y: f.y + 4, width: max(20, f.width - (spec.hasCollab ? 34 : 16)), height: 14),
                           palette.bodyFont(11, weight: .bold), palette.accent, alignment: .leading)
                if spec.hasCollab {
                    collaboration.status.drawRow(&out, Rect2D(x: f.maxX - 20, y: f.y + 5, width: 14, height: 10), spec.target, collabCtx)
                }
                out.fitted(spec.statusLine, Rect2D(x: f.x + 8, y: f.y + 19, width: max(20, f.width - 16), height: 13),
                           palette.bodyFont(9.5), spec.messageIsError ? palette.critical : palette.muted, alignment: .leading)
                if let collabLine = spec.collabLine {
                    out.fitted(collabLine, Rect2D(x: f.x + 8, y: f.y + 33, width: max(20, f.width - 16), height: 12),
                               palette.bodyFont(9.5, weight: .semibold), spec.collabInk, alignment: .leading)
                }
                if state.focusedID == spec.rowID {
                    palette.focusFrame(&out, f)
                }
            }
            .frame(width: max(60, innerWidth - (spec.button == nil ? 0 : btnW + 4)), height: cardH)
            .focusable(id: spec.rowID)
            .accessibility(identifier: spec.rowID, label: spec.target.displayName,
                           value: spec.valueLabel, role: .group)
            if let button = spec.button {
                flatButton(button.id, button.title, btnW, height: cardH,
                           ink: button.ink, action: button.action)
            }
        }
    }

    // MARK: - Flat 2D Helpers

    private func sectionHeader(_ text: String, width headerW: Float? = nil) -> some SwiftalView {
        let w = headerW ?? innerWidth
        return Canvas { f, out in
            out.fitted(text, Rect2D(x: f.x + 2, y: f.y + 1, width: max(20, f.width - 4), height: 13),
                       palette.bodyFont(10, weight: .bold), palette.accent, alignment: .leading)
        }
        .frame(width: w, height: 15)
        .accessibility(identifier: "lowPower.section." + text, label: text, role: .header)
    }

    private func flatButton(_ id: String, _ title: String, _ w: Float, height h: Float = 26,
                            selected: Bool = false, enabled: Bool = true,
                            ink: ColorRGBA? = nil, label: String? = nil, help: String? = nil,
                            action: @escaping @MainActor @Sendable () -> Void) -> some SwiftalView {
        let border = !enabled ? (selected ? palette.activeBorder.opacity(0.65) : palette.muted)
            : selected ? palette.activeBorder : (ink ?? palette.border)
        let fill = !enabled ? palette.buttonFill : selected ? palette.selectedFill : palette.buttonFill
        let fg = !enabled ? palette.muted : selected ? palette.selectedText : (ink ?? palette.text)
        let buttonCut = min(palette.cut, 4)
        return Canvas { f, out in
            out.chamferRect(f, cut: buttonCut, fill: fill, border: border,
                            borderWidth: selected ? palette.activeBorderWidth : palette.borderWidth, glow: 0)
            if selected && enabled {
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
                                action: @escaping @MainActor @Sendable () -> Void) -> some SwiftalView {
        return Canvas { f, out in
            out.chamferRect(f, cut: 3, fill: selected ? palette.selectedFill : palette.buttonFill,
                            border: selected ? palette.activeBorder : palette.border,
                            borderWidth: selected ? palette.activeBorderWidth : palette.borderWidth, glow: 0)
            if selected {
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
