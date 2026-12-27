import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// One dog clutch between the shaft of Cydeck and the wheel of an agent. A registration closes it.
struct HistoryClutch: Equatable, Sendable {
    enum Coupling: Equatable, Sendable {
        case checking, open, engaged
        /// The teeth do not meet, because the registered path is another one.
        case offset
        /// Another entry holds the shaft.
        case blocked
        /// The state could not be read, so a cover lies over the clutch.
        case covered
        /// The agent is not on this Mac, so its shaft bears no wheel.
        case absent
    }

    /// Way of the loose half in points.
    static let travel: Float = 8

    let coupling: Coupling

    init(_ state: RegistrationState?, busy: Bool) {
        guard !busy, let state else {
            coupling = .checking
            return
        }
        coupling = switch state {
        case .notInstalled: .open
        case .installed: .engaged
        case .pathUpdateNeeded: .offset
        case .nameConflict: .blocked
        case .checkFailed: .covered
        case .agentNotFound: .absent
        }
    }

    var gap: Float {
        switch coupling {
        case .engaged: 0
        case .checking: Self.travel / 2
        case .offset: Self.travel * 0.45
        default: Self.travel
        }
    }

    /// Only a closed clutch takes the wheel along.
    var turns: Bool { coupling == .engaged }
}

struct HistoryClutchView: SwiftalView, HistoryPlinthBody {
    let panel: SwiftalPanelState
    let actions: SwiftalPanelActions
    let page: Int
    let turnPage: @Sendable () -> Void

    private static let firstRow: Float = 18, pitch: Float = 30.5, tapeTop: Float = 160

    private struct Row: Sendable {
        let target: AgentTarget
        let id: String, name: String, line: String, spoken: String, help: String
        let ink: ColorRGBA
        let clutch: HistoryClutch
        let sessions: Int
        let heat: Double
        let y: Float
        let result: String?, detail: String?
    }

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private var machine: AnySwiftalView {
        let size = size, contrast = contrast, trains = panel.trains
        let rows = AgentTarget.allCases.enumerated().map { index, target in row(target, y: Self.firstRow + Float(index) * Self.pitch) }
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            chassis([Self.rearWheel(size.width - 36, 48, 30, F.verdigris), Self.rearWheel(size.width - 36, 112, 28, F.brass, forward: false)])
            picture { out in
                let bottom = Self.firstRow + Float(rows.count - 1) * Self.pitch + 13
                Self.drawWorm(&out, from: Point2D(x: 15, y: 5), to: bottom, contrast: contrast)
                for row in rows { Self.drawDrive(&out, row, trains: trains, contrast: contrast) }
            }
            rows.map { row in
                part("dog" + row.target.rawValue, x: row.clutch.gap) { out in Self.drawLooseHalf(&out, row, contrast: contrast) }
            }
            picture { out in
                for row in rows {
                    Self.drawLock(&out, row, contrast: contrast)
                    out.plinthPlate(row.name, Rect2D(x: 120, y: row.y - 11.5, width: min(84, size.width - 108 - 124), height: 10.5),
                                    metal: row.clutch.turns ? F.verdigrisBright : [.open, .absent].contains(row.clutch.coupling) ? F.brass : F.brassBright, contrast: contrast)
                    let lineWidth = size.width - 121 - 74
                    let twoLines = row.result != nil || CoreTextMeasurer.shared.measure(row.line, font: F.labelFont(6.5)).width > lineWidth
                    out.plinthLines(row.line, Rect2D(x: 121, y: row.y + (twoLines ? 0 : 1.5), width: lineWidth, height: twoLines ? 15 : 10), row.ink)
                    if row.sessions > 0, size.width > 320 { Self.drawPins(&out, row.sessions, at: Point2D(x: 202, y: row.y - 11), contrast: contrast) }
                }
            }
            rows.map { row in words(row) }
            rows.map { row in keys(row) }
            tape
        })
    }

    // MARK: - Rows

    private func row(_ target: AgentTarget, y: Float) -> Row {
        let state = panel.data.agentPresentation(target), clutch = HistoryClutch(state.state, busy: state.busy)
        var ink = switch clutch.coupling {
        case .engaged: F.verdigrisBright
        case .offset, .checking: F.amber
        case .blocked, .covered: F.rustBright
        case .open, .absent: F.parchment
        }
        if state.message != nil { ink = state.messageIsError ? F.rustBright : F.verdigrisBright }
        let status = state.operation ?? state.status
        return Row(target: target, id: PanelFocus.row(target).id, name: target.displayName, line: state.message ?? status, spoken: status, help: state.help, ink: ink,
                   clutch: clutch, sessions: state.share?.sessions ?? 0, heat: HistoryPlinthLoad.heat(state.share?.cpu, .cpu), y: y,
                   result: state.message, detail: state.messageDetail)
    }

    private func words(_ row: Row) -> AnySwiftalView {
        let box = Rect2D(x: 28, y: row.y - 13, width: 176, height: 26), focused = panel.focusedID == row.id
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            place(Canvas(size: Size2D(width: box.width, height: box.height)) { f, out in
                if focused { out.chamferRect(f, cut: 3, fill: .clear, border: F.verdigrisBright, borderWidth: 1.2) }
            }
            .frame(width: box.width, height: box.height)
            .focusable(id: row.id)
            .accessibility(identifier: row.id, label: row.name, value: row.spoken, help: row.help, role: .group), box.x, box.y)
            if let result = row.result { spoken(row.id + ".result", result, Rect2D(x: 121, y: row.y + 1.5, width: 80, height: 10), help: row.detail) }
        })
    }

    private func keys(_ row: Row) -> AnySwiftalView {
        let state = panel.data.agentPresentation(row.target), target = row.target, x = size.width - 70, actions = actions
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            if let share = state.share {
                let id = "agent.trace." + target.rawValue, value = SwiftalMainPanelView.agentTraceValue(share.cpu)
                place(gauge(id, value, label: L10n.text("plinth.traceAgent", target.displayName, value, share.sessions)) { actions.onTraceAgent(target) },
                      size.width - 108, row.y - 11.5)
            }
            if !state.busy {
                switch state.state {
                case .notInstalled?:
                    key(row, "agent.connect", F.verdigrisBright, x, row.y - 8, 16) { actions.perform(.connect, target) }
                case .installed?:
                    key(row, "agent.disconnect", F.copper, x, row.y - 8, 16) { actions.perform(.disconnect, target) }
                case .pathUpdateNeeded?:
                    key(row, "agent.reconnect", F.verdigrisBright, x, row.y - 14, 14, help: L10n.text("agent.pathHelp")) { actions.perform(.connect, target) }
                    key(row, "agent.disconnect", F.copper, x, row.y + 0.5, 14, suffix: ".remove") { actions.perform(.disconnect, target) }
                case .checkFailed?:
                    key(row, "agent.retry", F.brassBright, x, row.y - 8, 16, action: actions.refreshRegistrations)
                case .nameConflict?:
                    key(row, "agent.replace", F.amberWarm, x, row.y - 8, 16, help: L10n.text("agent.replaceHelp")) { actions.confirm(target) }
                default: EmptyView()
                }
            }
        })
    }

    private func key(_ row: Row, _ text: String, _ metal: ColorRGBA, _ x: Float, _ y: Float, _ height: Float, help: String? = nil, suffix: String = "",
                     action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        let title = L10n.text(text), id = PanelFocus.action(row.target, title).id + suffix
        return place(HistoryKey(id: id, title: title, size: Size2D(width: 62, height: height), metal: metal, contrast: contrast, focused: panel.focusedID == id,
                                label: row.name + ", " + title, help: help, action: action), x, y)
    }

    /// The load of an agent is the way to its processes.
    private func gauge(_ id: String, _ value: String, label: String, action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        let contrast = contrast, focused = panel.focusedID == id
        return AnySwiftalView(Canvas(size: Size2D(width: 34, height: 11)) { f, out in
            if focused { out.roundedRect(f.expanded(1), fill: F.verdigrisBright, cornerRadius: 2) }
            out.plinthCounter(value, Rect2D(x: f.x, y: f.y + 1, width: f.width, height: 9), focused ? F.verdigrisBright : F.ivory, alignment: .center, contrast: contrast)
        }
        .frame(width: 34, height: 11)
        .onTap(action)
        .focusable(id: id, action: action)
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: label, help: L10n.text("scan.hint"), role: .button))
    }

    // MARK: - Machine

    /// The worm shaft that Cydeck drives. Its thread turns the pinions of all clutches.
    private static func drawWorm(_ out: inout PrimitiveEmitter, from top: Point2D, to bottom: Float, contrast: Bool) {
        F.rod(&out, top, Point2D(x: top.x, y: bottom), gauge: 7)
        var y = top.y + 2
        while y < bottom - 2 {
            out.line(from: Point2D(x: top.x - 3.2, y: y + 1.4), to: Point2D(x: top.x + 3.2, y: y - 1.4), color: contrast ? F.rivetShadow : F.brassDark, width: 1, glow: 0)
            y += 4
        }
    }

    private static func drawDrive(_ out: inout PrimitiveEmitter, _ row: Row, trains: HistoryTrains, contrast: Bool) {
        let y = row.y, steel = F.mix(F.parchment, F.castIron, 0.35)
        out.plinthWell(Rect2D(x: 30, y: y - 12.5, width: 86, height: 25), contrast: contrast)
        F.wheel(&out, HistoryCaliber.Wheel(x: 23.5, y: y, r: 7, color: F.brass, forward: true, spokes: 3),
                rotor: trains.rotor(.rear, teeth: 12), blurred: false, gloss: 0.3)
        out.line(from: Point2D(x: 30, y: y), to: Point2D(x: 42, y: y), color: F.rivetShadow, width: 5.4, glow: 0)
        out.line(from: Point2D(x: 30, y: y), to: Point2D(x: 42, y: y), color: steel, width: 4, glow: 0)
        drawDogs(&out, Point2D(x: 42, y: y), facing: 1, F.brass, offset: 0, contrast: contrast)
        // The loose half slides on this shaft.
        out.line(from: Point2D(x: 63, y: y), to: Point2D(x: 92, y: y), color: F.rivetShadow, width: 5.4, glow: 0)
        out.line(from: Point2D(x: 63, y: y), to: Point2D(x: 92, y: y), color: row.clutch.turns ? HistoryPlinthLoad.metal(row.heat, contrast: contrast) : steel, width: 4, glow: 0)
        guard row.clutch.coupling != .absent else {
            // An empty bearing.
            out.circle(.disk(Point2D(x: 95, y: y), 4), fill: F.brassDark, ringWidth: 1.4)
            return
        }
        let color = row.clutch.turns ? (row.sessions > 0 ? HistoryPlinthLoad.metal(row.heat, contrast: contrast) : F.verdigrisBright) : F.mix(F.verdigris, F.castIron, 0.55)
        if row.heat > 0.55, !contrast { out.circle(.disk(Point2D(x: 101, y: y), 12.2), fill: color.opacity(Float(row.heat - 0.4) * 0.7)) }
        F.wheel(&out, HistoryCaliber.Wheel(x: 101, y: y, r: 11, color: color, forward: true),
                rotor: row.clutch.turns ? trains.rotor(.rear, teeth: 20, forward: true) : GPURotor(), blurred: false, gloss: row.clutch.turns ? 0.4 : 0)
        F.jewel(&out, at: Point2D(x: 101, y: y), radius: 1.3)
    }

    private static func drawLooseHalf(_ out: inout PrimitiveEmitter, _ row: Row, contrast: Bool) {
        let metal = switch row.clutch.coupling {
        case .offset, .checking: F.amberWarm
        case .blocked, .covered: F.rustRed
        default: F.verdigrisBright
        }
        drawDogs(&out, Point2D(x: 64.4, y: row.y), facing: -1, metal, offset: row.clutch.coupling == .offset ? 2.7 : 0, contrast: contrast)
    }

    /// Half of a dog clutch. The teeth of the other half stand in its gaps.
    private static func drawDogs(_ out: inout PrimitiveEmitter, _ foot: Point2D, facing d: Float, _ metal: ColorRGBA, offset: Float, contrast: Bool) {
        let disc = Rect2D(x: min(foot.x, foot.x + d * 9), y: foot.y - 8.5, width: 9, height: 17)
        F.cast(&out, disc, cornerRadius: 1, height: 1.6)
        for i in 0..<3 {
            let top = foot.y - 8 + Float(i) * 5.6 + (d > 0 ? 0 : 2.8) + offset, height = min(2.6, foot.y + 8.5 - top)
            guard height > 0.6 else { continue }
            let tooth = Rect2D(x: d > 0 ? disc.maxX - 0.4 : disc.x - 3.8, y: top, width: 4.2, height: height)
            out.roundedRect(tooth.expanded(0.4), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 0.5)
            out.roundedRect(tooth, fill: F.mix(metal, F.ivory, 0.25), cornerRadius: 0.3)
        }
        out.roundedRect(disc.expanded(0.5), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 1.2)
        out.roundedRect(disc, fill: metal, cornerRadius: 1, gradient: contrast ? nil : F.lit(metal, 0.4, 0.45))
        out.line(from: Point2D(x: disc.midX, y: disc.y + 0.8), to: Point2D(x: disc.midX, y: disc.maxY - 0.8), color: F.rivetShadow.opacity(0.55), width: 0.7, glow: 0)
    }

    /// What keeps the halves apart.
    private static func drawLock(_ out: inout PrimitiveEmitter, _ row: Row, contrast: Bool) {
        let y = row.y
        switch row.clutch.coupling {
        case .blocked:
            let ring = Rect2D(x: 55.6, y: y - 10, width: 5.6, height: 20)
            out.roundedRect(ring.expanded(0.5), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 1.4)
            out.roundedRect(ring, fill: F.rustBright, cornerRadius: 1.2, gradient: contrast ? nil : F.lit(F.rustBright, 0.25, 0.5))
            out.circle(.disk(Point2D(x: ring.midX, y: y - 2), 1.3), fill: F.rivetShadow)
            out.line(from: Point2D(x: ring.midX, y: y - 1.6), to: Point2D(x: ring.midX, y: y + 2.4), color: F.rivetShadow, width: 1, glow: 0)
        case .covered:
            let lid = Rect2D(x: 40, y: y - 10.5, width: 46, height: 21)
            F.rivetedPlate(&out, lid, cut: 2, fill: contrast ? F.rivetShadow : F.walnut, rim: contrast ? F.ivory : F.brass, doubleHairline: false, rivetInset: 3.4, rivetRadius: 1.3)
            out.emit(TextRun(text: "?", frame: lid, font: F.displayFont(11), color: F.ivory, alignment: .center, lineLimit: 1))
        default: break
        }
    }

    /// One pin stands up for each session.
    private static func drawPins(_ out: inout PrimitiveEmitter, _ sessions: Int, at p: Point2D, contrast: Bool) {
        for i in 0..<4 {
            let up = i < sessions, pin = Rect2D(x: p.x + Float(i) * 5, y: p.y + (up ? 0 : 5), width: 3.2, height: up ? 10 : 5)
            out.roundedRect(pin.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.8)
            out.roundedRect(pin, fill: up ? F.ivory : contrast ? F.parchment : F.castIron, cornerRadius: 0.6)
        }
    }

    // MARK: - Paper tape

    /// The calls of the agents on a paper tape, and a line for the other clients or for a fault of the record.
    private var tape: AnySwiftalView {
        let size = size, contrast = contrast, screen = panel.data.screen, calls = Array(panel.data.visibleCalls), others = screen.otherClients
        let paperRoom = size.width - 18 - 17 - (calls.count > 2 ? 30 : 0), lines = calls.map { call in
            call.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: L10n.locale)) + "  " + call.agent + " · " + PanelView.toolLabel(call)
        }
        // Two calls lie on the strip when both have room.
        let least = F.labelFont(6.5), slots = lines.allSatisfy { CoreTextMeasurer.shared.measure($0, font: least).width <= (paperRoom - 6) / 2 - 5 } ? 2 : 1, pages = max(1, (calls.count + slots - 1) / slots), start = (page % pages) * slots
        let shown = Array(lines.dropFirst(start).prefix(slots))
        let empty = L10n.text("plinth.noCalls"), error = screen.recordingError.map { L10n.text("calls.error", $0) }
        let clients = others.prefix(4).map { "◆ " + $0.name + " · " + L10n.text("client.sessions", $0.count) } + (others.count > 4 ? [L10n.text("client.more", others.count - 4)] : [])
        let note = error ?? clients.joined(separator: "   "), strip = Rect2D(x: 9, y: Self.tapeTop, width: size.width - 18, height: 14)
        let paper = Rect2D(x: strip.x + 15, y: strip.y + 1.8, width: strip.width - 17 - (pages > 1 ? 30 : 0), height: strip.height - 3.6), half = (paper.width - 6) / Float(slots)
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                out.plinthWell(strip, contrast: contrast)
                out.roundedRect(paper, fill: F.ivory, cornerRadius: 0.6, gradient: contrast ? nil : F.lit(F.ivory, 0, 0.12))
                out.circle(.disk(Point2D(x: strip.x + 8, y: strip.midY), 5.6), fill: F.copper, gradient: contrast ? nil : F.lit(F.copper))
                out.circle(.disk(Point2D(x: strip.x + 8, y: strip.midY), 2), fill: F.rivetShadow)
                if shown.isEmpty { out.plinthText(empty, Rect2D(x: paper.x + 4, y: paper.y, width: paper.width - 8, height: paper.height), size: 7, F.sootCharcoal) }
                for (index, text) in shown.enumerated() {
                    out.plinthText(text, Rect2D(x: paper.x + 4 + half * Float(index), y: paper.y, width: half - 5, height: paper.height), size: 7, F.sootCharcoal)
                }
                if !note.isEmpty {
                    out.plinthLines(note, Rect2D(x: 12, y: strip.maxY + 1, width: size.width - 24, height: 15), error == nil ? F.parchment : F.amber)
                }
            }
            if shown.isEmpty { spoken("call.none", empty, paper) }
            shown.enumerated().map { index, text in spoken("call.\(start + index)", text, Rect2D(x: paper.x + half * Float(index), y: paper.y, width: half, height: paper.height)) }
            if !note.isEmpty { spoken(error == nil ? "clients" : "calls.error", note, Rect2D(x: 12, y: strip.maxY + 2, width: size.width - 24, height: 12)) }
            if pages > 1 {
                place(HistoryKey(id: "history.page", title: "▸", size: Size2D(width: 26, height: 12), contrast: contrast, focused: panel.focusedID == "history.page",
                                 label: L10n.text("section.calls") + ", " + L10n.text("plinth.next"), action: turnPage), strip.maxX - 28, strip.y + 1)
            }
        })
    }
}
