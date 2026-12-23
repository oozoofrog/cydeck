import Foundation
import Swiftal

extension HistorySheet {
    static func inkColor(_ color: Ink) -> ColorRGBA {
        switch color {
        case .text: HistoryFoundry.ivory
        case .muted: HistoryFoundry.parchment
        case .amber, .yellow: HistoryFoundry.amberWarm
        case .danger, .magenta, .fury, .voidRed: HistoryFoundry.rustBright
        default: HistoryFoundry.verdigrisBright
        }
    }

    /// Each switch has a brass pivot and a two-position lever.
    static func control(_ id: String, _ title: String, _ width: Float, label: String, value: String? = nil,
                        help: String?, role: AccessibilityRole, selected: Bool, enabled: Bool,
                        options: DisplayOptions, height: Float = 34, destructive: Bool = false,
                        adjust: (@Sendable (Int) -> Void)? = nil,
                        action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        let check = role == .checkBox
        let color = !enabled ? detail : destructive || (selected && !check) ? cursor : selected || role == .button ? teal : ink
        return AnySwiftalView(HistoryReadout(width, height) { f, out in
            let left: Float = check ? 24 : 0
            if check {
                HistoryFoundry.knifeSwitch(&out, center: Point2D(x: f.x + 10, y: f.midY), engaged: selected)
                // Brass linkage tie-bar & power-rail glint coupling engaged switches to the mechanical rail.
                let railColor = selected && enabled ? HistoryFoundry.amberWarm : HistoryFoundry.brassDark.opacity(0.6)
                out.line(from: Point2D(x: f.x + 17, y: f.midY), to: Point2D(x: f.x + 21.5, y: f.midY),
                         color: railColor, width: 1.4, glow: 0)
                if selected && enabled {
                    HistoryPhysicalLoad.drawNodeLoad(&out, at: Point2D(x: f.maxX - 5, y: f.midY), radius: 3,
                                                     load: 0.35, heat: 0, options: options)
                }
            } else if role == .radioButton {
                out.line(from: .init(x: f.x + 3, y: f.maxY - 2), to: .init(x: f.maxX - 3, y: f.maxY - 2),
                         color: selected ? HistoryFoundry.amber : rule, width: selected ? 2.5 : 1, glow: 0)
                HistoryFoundry.rivet(&out, at: Point2D(x: f.x + 3, y: f.maxY - 2), radius: 1.3,
                                     cap: selected ? HistoryFoundry.amber : HistoryFoundry.brassDark)
                HistoryFoundry.rivet(&out, at: Point2D(x: f.maxX - 3, y: f.maxY - 2), radius: 1.3,
                                     cap: selected ? HistoryFoundry.amber : HistoryFoundry.brassDark)
            }
            let text = Rect2D(x: f.x + left, y: f.y, width: f.width - left, height: role == .radioButton ? max(12, f.height - 4) : f.height)
            out.sheetText(title, text, HistoryFoundry.labelFont(12, weight: selected ? .bold : .medium), color,
                          alignment: check ? .leading : .center)
        }.frame(width: width, height: height)
            .opacity(enabled ? 1 : 0.5)
            .onTap { if enabled { action() } }
            .focusable(id: id, action: enabled ? action : nil, onAdjust: enabled ? adjust : nil)
            .cursor(enabled ? .pointingHand : .arrow)
            .accessibility(identifier: id, label: label, value: value, help: help, role: role,
                           isSelected: selected, isEnabled: enabled)
            .proximityFocus(id: id, ink: teal, cut: 0, options: options))
    }
}

extension SwiftalMainPanelView {
    static let settingsHeaderHeight: Float = 56

    var historySettings: AnySwiftalView {
        let width = state.contentWidth, head = Self.settingsHeaderHeight
        let title = L10n.text("settings.title")
        let options = state.theme.options
        let load = state.data.metrics[.cpu]?.fraction ?? 0
        let heat = state.readings.thermalHeat
        return AnySwiftalView(VStack(spacing: 0) {
            HStack(spacing: 0) {
                HistoryReadout(width - 70, head) { f, out in
                    // Bevel dial and live power-rail bead.
                    HistoryFoundry.dial(&out, center: Point2D(x: f.x + 10, y: f.midY), radius: 7.5)
                    out.line(from: Point2D(x: f.x + 18, y: f.midY), to: Point2D(x: f.x + 23, y: f.midY),
                             color: HistoryFoundry.brass, width: 1.5, glow: 0)
                    HistoryPhysicalLoad.drawNodeLoad(&out, at: Point2D(x: f.maxX - 10, y: f.midY), radius: 3.4,
                                                     load: load, heat: heat, options: options)
                    let box = Rect2D(x: f.x + 25, y: f.y, width: max(40, f.width - 42), height: f.height)
                    out.sheetText(title, box, HistoryFoundry.displayFont(21, weight: .bold), HistorySheet.ink)
                }
                .accessibility(identifier: "history.settings", label: title, role: .header)
                settingsDone
            }.frame(width: width, height: head)
            Swiftal.ScrollView(.vertical, id: PanelStratum.settingsScrollRegion) {
                VStack(alignment: .leading, spacing: 6) {
                    themeChoice
                    settingsDrawer(state.data.screen.menuBarOptions)
                    footer
                }.padding(horizontal: Float(S.panelInset), vertical: 4)
            }.frame(width: Float(state.size.width), height: Float(state.size.height) - head)
        })
    }

    private var settingsDone: some SwiftalView {
        let id = PanelFocus.menuBarToggle.id, title = L10n.text("settings.done")
        let focused = state.focusedID == id
        return HistoryReadout(70, 36) { f, out in
            // Rivet collars pinned to the outer corners, clear of the centered text.
            HistoryFoundry.rivet(&out, at: Point2D(x: f.x + 5, y: f.y + 5), radius: 1.3, cap: HistoryFoundry.brassDark)
            HistoryFoundry.rivet(&out, at: Point2D(x: f.maxX - 5, y: f.y + 5), radius: 1.3, cap: HistoryFoundry.brassDark)
            out.sheetText(title, f, HistoryFoundry.instrumentFont(14, weight: .semibold), HistorySheet.teal, alignment: .center)
            if focused {
                out.line(from: Point2D(x: f.x + 5, y: f.maxY - 4), to: Point2D(x: f.maxX - 5, y: f.maxY - 4),
                         color: HistoryFoundry.verdigrisBright, width: 3, glow: 0)
            }
        }
        .onTap(actions.onToggleSettings)
        .focusable(id: id, action: actions.onToggleSettings)
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: title, role: .button)
        .proximityFocus(id: id, ink: HistorySheet.teal, cut: 0, options: state.theme.options)
    }

    func settingsHeading(_ key: String) -> some SwiftalView {
        let title = L10n.text(key)
        return HistoryReadout(state.contentWidth, 30) { f, out in
            out.line(from: .init(x: f.x, y: f.y + 1.5), to: .init(x: f.maxX, y: f.y + 1.5),
                     color: HistoryFoundry.brass, width: 1.4, glow: 0)
            HistoryFoundry.rivet(&out, at: Point2D(x: f.x + 3, y: f.y + 1.5), radius: 1.6, cap: HistoryFoundry.copper)
            HistoryFoundry.rivet(&out, at: Point2D(x: f.maxX - 3, y: f.y + 1.5), radius: 1.6, cap: HistoryFoundry.brass)
            let box = Rect2D(x: f.x, y: f.y + 6, width: f.width, height: f.height - 6)
            out.sheetText(title, box, HistoryFoundry.displayFont(14, weight: .bold), HistorySheet.ink)
        }.accessibility(identifier: key, label: title, role: .header)
    }
}
