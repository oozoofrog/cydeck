import Foundation
import CydeckCore
import Swiftal

extension PanelFocus {
    var id: String {
        switch self {
        case .row(let target): "agent.row." + target.rawValue
        case .action(let target, _): "agent.action." + target.rawValue
        case .orphan(let pid, let token): "orphan.\(pid).\(token)"
        case .process(let pid, let token): "process.\(pid).\(token)"
        case .metric(let metric): "metric." + metric.rawValue
        case .anatomyMode(let mode): "panel.mode." + mode.rawValue
        case .implant(let slot): "implant." + slot.rawValue
        case .menuBarToggle: "panel.settings"
        case .starGitHub: "panel.githubStar"
        case .quit: "panel.quit"
        }
    }
}

extension SwiftalMainPanelView {
    private var screen: ScreenSnapshot { state.data.screen }
    private var width: Float { state.contentWidth }

    func control(_ id: String, _ title: String, _ w: Float, label: String? = nil,
                         value: String? = nil, help: String? = nil, checked: Bool? = nil,
                         choice: Bool = false, enabled: Bool = true, ink: Ink = .cyan,
                         action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        let selected = checked == true
        let color: Ink = enabled ? ink : .muted
        let prefix = choice || checked == nil ? "" : selected ? "☑ " : "☐ "
        let role: AccessibilityRole = choice ? .radioButton : checked == nil ? .button : .checkBox
        return AnySwiftalView(Canvas { frame, out in
            out.fitted(prefix + title, Rect2D(x: frame.x + 3, y: frame.y + 5, width: w - 6, height: 16),
                       FontSpec(size: 11, weight: .semibold), (selected ? Ink.ground : color).rgba, alignment: .center)
        }.frame(width: w, height: 26)
            .background((selected ? color : Ink.surface).rgba)
            .chamfer(5, border: color.rgba, borderWidth: Float(state.theme.boundary))
            .focusable(id: id, action: enabled ? action : nil).cursor(.pointingHand)
            .accessibility(identifier: id, label: label ?? title, value: value, help: help, role: role,
                           isSelected: selected, isEnabled: enabled)
            .proximityFocus(id: id, ink: color.rgba, cut: 5, options: state.theme.options))
    }

    private func heading(_ tag: String, _ key: String) -> some SwiftalView {
        let title = L10n.text(key)
        return Text("// " + tag + "  " + title).font(FontSpec(size: 12, weight: .bold))
            .foregroundColor(Ink.magenta.rgba).accessibility(identifier: key, label: title, role: .header)
    }

    private func message(_ text: String, _ id: String, ink: Ink = .text, help: String? = nil) -> some SwiftalView {
        return AnySwiftalView(Text(text).font(FontSpec(size: 12)).foregroundColor(ink.rgba)
            .frame(width: width, alignment: .leading)
            .accessibility(identifier: id, label: text, help: help, role: .staticText))
    }

    func registrations(_ collaboration: CollaborationPresentation) -> some SwiftalView {
        let summary = collaboration.summary
        let primaryLine = summary.primaryHeaderLine()
        let secondaryBadges = summary.secondaryBadges()
        let secondaryLine = secondaryBadges.isEmpty ? nil : secondaryBadges.joined(separator: " · ")
        let spokenSummary = summary.headerLine()
        let staticLast = collaboration.isStatic ? collaboration.status.lastExchange?.shortLabel() : nil
        let headerInk: ColorRGBA = switch summary.overallHealth {
        case .degradedFault: Ink.danger.rgba
        case .stale, .unverified, .checking: Ink.amber.rgba
        case .healthy: Ink.green.rgba
        case .connected, .idle: Ink.cyan.rgba
        }
        let bannerH: Float = secondaryLine == nil ? 24 : 38
        let ctx = CollaborationDrawContext(
            contrast: state.theme.options.increaseContrast,
            lowPower: state.theme.options.lowPower,
            reduceMotion: state.theme.options.reduceMotion,
            still: collaboration.isStatic
        )
        return VStack(alignment: .leading, spacing: 6) {
            heading("AGENTS", "section.agents")
            Canvas { f, out in
                out.chamferRect(f, cut: 4, fill: Ink.surface.rgba,
                                border: state.theme.options.increaseContrast ? Ink.text.rgba : headerInk.opacity(0.65),
                                borderWidth: Float(state.theme.boundary))
                let glyphRect = Rect2D(x: f.x + 6, y: f.y + 6, width: 14, height: 12)
                collaboration.status.drawChamberBadge(&out, glyphRect, ctx)
                let trailingW: Float = staticLast == nil ? 0 : 76
                let textRect = Rect2D(x: f.x + 24, y: f.y + 5, width: max(40, f.width - 30 - trailingW), height: 14)
                out.fitted(primaryLine, textRect, FontSpec(size: 11, weight: .semibold), headerInk, alignment: .leading)
                if let staticLast {
                    out.fitted(staticLast, Rect2D(x: f.maxX - 76, y: f.y + 5, width: 70, height: 14),
                               FontSpec(size: 10, weight: .medium, monospacedDigits: true), Ink.text.rgba, alignment: .trailing)
                }
                if let secondaryLine {
                    let subInk = state.theme.options.increaseContrast ? Ink.text.rgba : Ink.amber.rgba
                    out.fitted(secondaryLine, Rect2D(x: f.x + 24, y: f.y + 20, width: max(40, f.width - 30), height: 13),
                               FontSpec(size: 10, weight: .medium), subInk, alignment: .leading)
                }
                // Draw deterministic snapshot-pinned chamber traces directly on Canvas (0 extra Surface3D layers so
                // regular CYDECK AGT stays strictly <= 51 spatial entries even with Back + 5 path-update rows).
                if let motion = collaboration.motion {
                    for channel in CollaborationMotionChannel.allCases where motion.pinnedOpacity(slot: .chamber, channel: channel) > 0 {
                        motion.drawChannel(&out, f, .chamber, channel)
                    }
                }
            }
            .frame(width: width, height: bannerH)
            .accessibility(identifier: "agent.sessions", label: [spokenSummary, staticLast].compactMap { $0 }.joined(separator: ", "),
                           role: .staticText)
            AgentTarget.allCases.map { target in
                registration(target, state.data.agentPresentation(target), collaboration)
            }
        }
    }

    private func registration(_ target: AgentTarget, _ row: PanelAgentPresentation,
                              _ collaboration: CollaborationPresentation) -> some SwiftalView {
        let id = PanelFocus.row(target).id
        let collabBadge = row.collaboration?.badgeText()
        let status = [row.status, collabBadge].compactMap { $0 }.joined(separator: " · ")
        let help = row.help
        let busy = row.busy
        let share = row.share
        let result: Ink = row.messageIsError ? .magenta : .green
        let hasCollab = row.collaboration.map { $0.peerCount > 0 || $0.hasDrift || $0.fault != nil } ?? false
        let ctx = CollaborationDrawContext(
            contrast: state.theme.options.increaseContrast,
            lowPower: state.theme.options.lowPower,
            reduceMotion: state.theme.options.reduceMotion,
            still: collaboration.isStatic
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if busy {
                    Canvas { frame, out in
                        out.effect(state.effect(.pulse, period: Motion.busy), in: frame, color: Ink.yellow.rgba)
                    }.frame(width: 10, height: 10)
                }
                Text(target.displayName).font(FontSpec(size: 12, weight: .bold)).foregroundColor(Ink.yellow.rgba)
                if hasCollab {
                    Canvas { frame, out in
                        collaboration.status.drawRow(&out, frame, target, ctx)
                    }.frame(width: 14, height: 12)
                }
                Spacer()
                if !busy { agentActions(target, row) }
            }.frame(width: width - 16, height: 26)
            HStack(alignment: .top, spacing: 4) {
                Text([status, row.operation].compactMap { $0 }.joined(separator: " · "))
                    .font(FontSpec(size: 12)).foregroundColor(Ink.text.rgba)
                    .frame(width: width - 16 - (share.map { Self.agentTraceWidth($0.cpu) + 4 } ?? 0), alignment: .leading)
                    .focusable(id: id)
                    .accessibility(identifier: id, label: target.displayName, value: row.operation ?? status, help: help, role: .group)
                if let share { traceChip(target, share) }
            }
            if let text = row.message {
                Text((row.messageIsError ? "× " : "✓ ") + text).font(FontSpec(size: 12))
                    .foregroundColor(result.rgba).frame(width: width - 16, alignment: .leading)
                    .accessibility(identifier: id + ".result", label: text, help: row.messageDetail, role: .staticText)
            }
        }.padding(horizontal: 8, vertical: 6)
            .background(Ink.surface.rgba)
            .chamfer(7, border: (row.message == nil ? Ink.muted : result).rgba, borderWidth: Float(state.theme.boundary))
            .overlay {
                ZStack(alignment: .topLeading) {
                    if state.animated, let epoch = state.resultEpochs[target] {
                        Canvas { f, out in
                            let pulse = GPUEffectDescriptor(kind: .pulse, speed: 4, startTime: epoch,
                                                            duration: Float(Motion.resultRise + Motion.resultDecay))
                            out.effect(pulse, in: Rect2D(x: f.x, y: f.y, width: 3, height: f.height), color: result.rgba)
                        }
                    }
                    // Render deterministic snapshot-pinned row cues directly on Canvas (0 extra Surface3D layers so
                    // scrollable Z2 AGT stays strictly inside the 4 KiB inline spatial table budget, 0 meshBufferBytes).
                    // Live animated cues drive the host-owned `.rail` and `.chamber` Surface3D layers with 0 layout passes.
                    if let motion = collaboration.motion,
                       CollaborationMotionChannel.allCases.contains(where: { motion.pinnedOpacity(slot: .row(target), channel: $0) > 0 }) {
                        Canvas { f, out in
                            for channel in CollaborationMotionChannel.allCases where motion.pinnedOpacity(slot: .row(target), channel: channel) > 0 {
                                motion.drawChannel(&out, f, .row(target), channel)
                            }
                        }
                    }
                }
            }
            .proximityFocus(id: id, ink: (row.message == nil ? Ink.cyan : result).rgba, cut: 7, options: state.theme.options)
    }

    /// `L3`: `▸ TRACE · 48.2%` — opens `Z1/TRACE` filtered to the agent's busiest session.
    private static let agentTraceFont = FontSpec(size: 11, weight: .semibold, monospacedDigits: true)

    /// `48.2%`, or `148%` from 100 % up, so the chip stays compact on a busy multi-core agent.
    static func agentTraceValue(_ cpu: Double) -> String {
        String(format: cpu >= 100 ? "%.0f%%" : "%.1f%%", cpu)
    }

    static func agentTraceTitle(_ cpu: Double) -> String {
        "▸ " + L10n.text("plinth.trace") + " · " + agentTraceValue(cpu)
    }

    /// Sized from the measured label, so the value is never truncated.
    static func agentTraceWidth(_ cpu: Double) -> Float {
        let measured = CoreTextMeasurer.shared.measure(agentTraceTitle(cpu), font: agentTraceFont).width
        return (measured + 16).rounded(.up)
    }

    private func traceChip(_ target: AgentTarget, _ share: (sessions: Int, cpu: Double)) -> some SwiftalView {
        let id = "agent.trace." + target.rawValue
        let focused = state.focusedID == id
        let value = Self.agentTraceValue(share.cpu)
        let title = Self.agentTraceTitle(share.cpu)
        return Canvas { f, out in
            out.chamferRect(f, cut: 4, fill: Ink.ground.rgba, border: focused ? Ink.focus.rgba : Ink.cyan.rgba,
                            borderWidth: focused ? 2 : Float(state.theme.boundary))
            out.fitted(title, Rect2D(x: f.x + 3, y: f.y + 5, width: f.width - 6, height: 16),
                       Self.agentTraceFont, Ink.cyan.rgba, alignment: .center)
        }
        .frame(width: Self.agentTraceWidth(share.cpu), height: 26)
        .onTap { actions.onTraceAgent(target) }
        .focusable(id: id, action: { actions.onTraceAgent(target) })
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: L10n.text("agent.traceLabel", target.displayName, value, share.sessions),
                       help: L10n.text("rail.help"), role: .button)
        .proximityFocus(id: id, ink: Ink.cyan.rgba, cut: 4, options: state.theme.options)
    }

    @Swiftal.ViewBuilder private func agentActions(_ target: AgentTarget, _ row: PanelAgentPresentation) -> some SwiftalView {
        switch row.state {
        case .notInstalled?:
            agentButton(target, "agent.connect") { actions.perform(.connect, target) }
        case .installed?:
            agentButton(target, "agent.disconnect", ink: .danger) { actions.perform(.disconnect, target) }
        case .pathUpdateNeeded?:
            agentButton(target, "agent.reconnect", help: L10n.text("agent.pathHelp")) { actions.perform(.connect, target) }
            agentButton(target, "agent.disconnect", suffix: ".remove", ink: .danger) { actions.perform(.disconnect, target) }
        case .checkFailed?:
            agentButton(target, "agent.retry", action: actions.refreshRegistrations)
        case .nameConflict?:
            agentButton(target, "agent.replace", ink: .amber, help: L10n.text("agent.replaceHelp")) { actions.confirm(target) }
        default: EmptyView()
        }
    }

    private func agentButton(_ target: AgentTarget, _ key: String, suffix: String = "", ink: Ink = .cyan,
                             help: String? = nil, action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        let title = L10n.text(key)
        return control(PanelFocus.action(target, title).id + suffix, title, 80,
                       label: target.displayName + ", " + title, help: help, ink: ink, action: action)
    }

    func activity(_ collaboration: CollaborationPresentation) -> some SwiftalView {
        let unknowns = collaboration.summary.unknownClients
        return VStack(alignment: .leading, spacing: 6) {
            if !unknowns.isEmpty {
                heading("CLIENTS", "section.clients")
                unknowns.prefix(4).map { client in
                    let ink: Ink = switch client.health {
                    case .degradedFault: .danger
                    case .stale, .unverified, .checking: .amber
                    case .healthy: .green
                    case .connected, .idle: .text
                    }
                    return message("◆ " + client.name + " · " + client.detailLabel(), "client." + client.name, ink: ink)
                }
                if unknowns.count > 4 { message(L10n.text("client.more", unknowns.count - 4), "client.more") }
            }
            if !screen.recentCalls.isEmpty {
                heading("CALLS", "section.calls")
                state.data.visibleCalls.enumerated().map { index, call in
                    let time = call.date.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: L10n.locale))
                    return message(time + "  " + call.agent + " · " + PanelView.toolLabel(call), "call.\(index)")
                }
            }
            if let error = screen.recordingError { message(L10n.text("calls.error", error), "calls.error", ink: .amber) }
        }
    }

    /// Star button with an ink/border morph from the previous state and a one-shot GPU neon sweep on success.
    private func starControl(_ title: String, help: String, ink: Ink) -> some SwiftalView {
        let transitions = state.transitions
        let blend = SwiftalSharedComponents.clamp01(transitions.starBlend)
        let animated = state.animated
        return control(PanelFocus.starGitHub.id, title, 84, label: L10n.text("action.starLabel"), help: help,
                       ink: ink, action: actions.onStarGitHub)
            .overlay {
                Canvas { f, out in
                    if blend < 1, let from = transitions.starFromColor {
                        out.chamferRect(f, cut: 5, fill: .clear, border: from.opacity(1 - blend), borderWidth: 2)
                    }
                    if animated, let epoch = transitions.starFlashEpoch {
                        let sweep = GPUEffectDescriptor(kind: .pulse, speed: 4, startTime: epoch,
                                                        duration: Float(Motion.starFlash))
                        out.effect(sweep, in: f, color: ink.rgba.opacity(0.55), cornerRadius: 5)
                    }
                }
            }
    }

    var footer: some SwiftalView {
        let version = Bundle.main.bundleIdentifier == "com.oozoofrog.cydeck"
            ? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String : nil
        let status = screen.sample == nil ? L10n.text("metric.loading") : state.data.strain.tier.label
        let title = "Cydeck" + (version.map { " v" + $0 } ?? "") + " · " + status
        let starTitle: String
        let starHelp: String
        let starInk: Theme.Ink
        switch state.gitHubStarState {
        case .idle:
            starTitle = L10n.text("action.star")
            starHelp = L10n.text("action.starHelp")
            starInk = .yellow
        case .starring:
            starTitle = L10n.text("action.starring")
            starHelp = L10n.text("action.starHelp")
            starInk = .cyan
        case .starred:
            starTitle = L10n.text("action.starred")
            starHelp = L10n.text("action.starredHelp")
            starInk = .green
        }
        return HStack(spacing: 6) {
            Text(title).font(FontSpec(size: 11)).foregroundColor(Ink.text.rgba)
                .accessibility(identifier: "panel.status", label: title, role: .staticText)
            Spacer()
            starControl(starTitle, help: starHelp, ink: starInk)
            control(PanelFocus.quit.id, L10n.text("action.quit") + "  ⌘Q", 78, label: L10n.text("action.quit"),
                    ink: .danger, action: actions.onQuit)
        }.frame(width: width, height: Float(S.buttonHeight))
    }
}
