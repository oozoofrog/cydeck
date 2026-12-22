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
        return AnySwiftalView(HistoryReadout(id, width, height, mechanical: false) { f, out in
            let left: Float = check ? 24 : 0
            if check {
                HistoryFoundry.knifeSwitch(&out, center: Point2D(x: f.x + 10, y: f.midY), engaged: selected)
                // Brass linkage tie-bar & power-rail glint coupling engaged switches to the mechanical rail.
                let railColor = selected && enabled ? HistoryFoundry.amberWarm : HistoryFoundry.brassDark.opacity(0.6)
                out.line(from: Point2D(x: f.x + 17, y: f.midY), to: Point2D(x: f.x + 21.5, y: f.midY),
                         color: railColor, width: 1.4, glow: 0)
                if selected && enabled {
                    HistoryPhysicalLoad.drawNodeLoad(
                        &out,
                        at: Point2D(x: f.maxX - 5, y: f.midY),
                        radius: 3.0,
                        kind: .cpu,
                        load: 0.35,
                        heat: 0,
                        reduced: options.still
                    )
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
    var historySettings: AnySwiftalView {
        let width = state.contentWidth
        let title = L10n.text("settings.title")
        let options = state.data.screen.menuBarOptions
        return AnySwiftalView(VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let notice = state.softwareUpdate {
                    UpdateStatus(notice: notice, width: width - 70, history: true, language: state.language,
                                 perform: { actions.onUpdate(notice) })
                } else {
                    let cpuLoad = state.data.metrics[.cpu]?.fraction ?? 0
                    let heat = state.readings.thermalHeat
                    let still = state.theme.options.still
                    HistoryReadout("settings.title", width - 70, 56, mechanical: false) { f, out in
                        // Bevel-dial indicator & live power-rail glint linking Settings to the running train.
                        HistoryChassis.dial(&out, center: Point2D(x: f.x + 10, y: f.midY), radius: 7.5, angle: 0)
                        out.line(from: Point2D(x: f.x + 18, y: f.midY), to: Point2D(x: f.x + 23, y: f.midY),
                                 color: HistoryFoundry.brass, width: 1.5, glow: 0)
                        HistoryPhysicalLoad.drawNodeLoad(
                            &out,
                            at: Point2D(x: f.maxX - 10, y: f.midY),
                            radius: 3.4,
                            kind: .cpu,
                            load: cpuLoad,
                            heat: heat,
                            reduced: still
                        )
                        let box = Rect2D(x: f.x + 25, y: f.y, width: max(40, f.width - 42), height: f.height)
                        out.sheetText(title, box, HistoryFoundry.displayFont(21, weight: .bold), HistorySheet.ink)
                    }
                        .frame(width: width - 70, alignment: .leading)
                        .accessibility(identifier: "history.settings", label: title, role: .header)
                }
                sheetAction(PanelFocus.menuBarToggle.id, L10n.text("settings.done"), 70, size: 14,
                            action: actions.onToggleSettings)
            }.frame(width: width, height: 56)
            Swiftal.ScrollView(.vertical, id: PanelStratum.settingsScrollRegion) {
                VStack(alignment: .leading, spacing: 6) {
                    themeChoice
                    settingsDrawer(options)
                    footer
                }.padding(horizontal: Float(S.panelInset), vertical: 4)
            }.frame(width: Float(state.size.width), height: Float(state.size.height) - 56)
        })
    }

    func settingsHeading(_ key: String) -> some SwiftalView {
        let title = L10n.text(key)
        return HistoryReadout(key, state.contentWidth, 30, mechanical: false) { f, out in
            out.line(from: .init(x: f.x, y: f.y + 1.5), to: .init(x: f.maxX, y: f.y + 1.5),
                     color: HistoryFoundry.brass, width: 1.4, glow: 0)
            HistoryFoundry.rivet(&out, at: Point2D(x: f.x + 3, y: f.y + 1.5), radius: 1.6, cap: HistoryFoundry.copper)
            HistoryFoundry.rivet(&out, at: Point2D(x: f.maxX - 3, y: f.y + 1.5), radius: 1.6, cap: HistoryFoundry.brass)
            let box = Rect2D(x: f.x, y: f.y + 6, width: f.width, height: f.height - 6)
            out.sheetText(title, box, HistoryFoundry.displayFont(14, weight: .bold), HistorySheet.ink)
        }.frame(width: state.contentWidth, height: 30)
            .accessibility(identifier: key, label: title, role: .header)
    }
}
