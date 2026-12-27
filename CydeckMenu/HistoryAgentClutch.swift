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
    let collaboration: CollaborationPresentation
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
        let hasCollabGauge: Bool
    }

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private var machine: AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower, trains = panel.trains
        let collab = collaboration
        let collabCtx = CollaborationDrawContext(
            contrast: contrast, lowPower: lowPower, reduceMotion: panel.theme.options.reduceMotion, still: collab.isStatic
        )
        let rows = AgentTarget.allCases.enumerated().map { index, target in row(target, y: Self.firstRow + Float(index) * Self.pitch) }
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            chassis([Self.rearWheel(size.width - 36, 48, 30, F.verdigris), Self.rearWheel(size.width - 36, 112, 28, F.brass, forward: false)])
            picture { out in
                let bottom = Self.firstRow + Float(rows.count - 1) * Self.pitch + 13
                Self.drawWorm(&out, from: Point2D(x: 15, y: 6), to: bottom, contrast: contrast, lowPower: lowPower)
                for row in rows { Self.drawDrive(&out, row, trains: trains, contrast: contrast, lowPower: lowPower) }
            }
            rows.map { row in
                part("dog" + row.target.rawValue, x: row.clutch.gap) { out in Self.drawLooseHalf(&out, row, contrast: contrast, lowPower: lowPower) }
            }
            picture { out in
                for row in rows {
                    Self.drawLock(&out, row, contrast: contrast)
                    out.plinthPlate(row.name, Rect2D(x: 120, y: row.y - 11.5, width: min(80, size.width - 108 - 124), height: 10.5),
                                    metal: row.clutch.turns ? F.verdigrisBright : [.open, .absent].contains(row.clutch.coupling) ? F.brass : F.amberWarm,
                                    contrast: contrast, lowPower: lowPower)
                    let lineWidth = size.width - 121 - (row.hasCollabGauge ? 94 : 74)
                    let twoLines = row.result != nil || CoreTextMeasurer.shared.measure(row.line, font: F.labelFont(6.5)).width > lineWidth
                    out.plinthLines(row.line, Rect2D(x: 121, y: row.y + (twoLines ? 0 : 1.5), width: lineWidth, height: twoLines ? 15 : 10), row.ink)
                    if row.sessions > 0, size.width > 320 {
                        Self.drawSessionRack(&out, sessions: row.sessions, heat: row.heat, at: Point2D(x: 199.5, y: row.y - 11), contrast: contrast)
                    }
                    if row.hasCollabGauge {
                        let gaugeBox = Rect2D(x: size.width - 92, y: row.y + 2.0, width: 17.0, height: 6.0)
                        collab.status.drawRow(&out, gaugeBox, row.target, collabCtx)
                    }
                }
            }
            if let motion = collab.motion {
                rows.map { row in
                    motion.overlayLayers(slot: .row(row.target), size: size,
                                         frame: Rect2D(x: size.width - 92, y: row.y + 2.0, width: 17.0, height: 6.0))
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
        if let targetCollab = state.collaboration {
            if targetCollab.health == .degradedFault { ink = F.rustBright }
            else if [.checking, .unverified, .stale].contains(targetCollab.health) || targetCollab.hasDrift,
                    clutch.coupling == .engaged { ink = F.amber }
        }
        if state.message != nil { ink = state.messageIsError ? F.rustBright : F.verdigrisBright }
        let collabBadge = state.collaboration?.badgeText()
        let enrichedStatus = [state.status, collabBadge].compactMap { $0 }.joined(separator: " · ")
        let status = state.operation ?? enrichedStatus
        let liveSessions = max(state.share?.sessions ?? 0, state.collaboration?.activePeerCount ?? 0)
        let hasCollab = state.collaboration.map { $0.peerCount > 0 || $0.hasDrift || $0.fault != nil } ?? false
        return Row(target: target, id: PanelFocus.row(target).id, name: target.displayName, line: state.message ?? status, spoken: status, help: state.help, ink: ink,
                   clutch: clutch, sessions: liveSessions, heat: HistoryPlinthLoad.heat(state.share?.cpu, .cpu), y: y,
                   result: state.message, detail: state.messageDetail, hasCollabGauge: hasCollab)
    }

    private func words(_ row: Row) -> AnySwiftalView {
        let box = Rect2D(x: 28, y: row.y - 13, width: 170, height: 26), focused = panel.focusedID == row.id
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

    /// The vertical worm shaft driven by Cydeck, anchored between upper and lower machined brass bearing pillow-blocks.
    private static func drawWorm(_ out: inout PrimitiveEmitter, from top: Point2D, to bottom: Float, contrast: Bool, lowPower: Bool) {
        let shadows = !contrast && !lowPower
        // Dark cast-iron shaft trough behind the vertical worm gear.
        let shaftWell = Rect2D(x: top.x - 4.8, y: top.y - 1, width: 9.6, height: bottom - top.y + 2)
        out.roundedRect(shaftWell, fill: F.rivetShadow, cornerRadius: 1.5, border: contrast ? F.ivory.opacity(0.5) : F.brassDark.opacity(0.65), borderWidth: 0.55)
        F.rod(&out, top, Point2D(x: top.x, y: bottom), gauge: 7, shadows: shadows)
        var y = top.y + 3
        while y < bottom - 3 {
            out.line(from: Point2D(x: top.x - 3.3, y: y + 1.5), to: Point2D(x: top.x + 3.3, y: y - 1.5), color: F.rivetShadow, width: 1.25, glow: 0)
            if !contrast {
                out.line(from: Point2D(x: top.x - 2.9, y: y + 0.6), to: Point2D(x: top.x + 2.9, y: y - 2.2), color: F.brassBright.opacity(0.45), width: 0.45, glow: 0)
            }
            y += 4
        }
        // Upper and lower machined brass pillow-block bearing caps with dark bolts.
        for capY in [top.y - 1.5, bottom - 2.5] {
            let block = Rect2D(x: top.x - 5.2, y: capY, width: 10.4, height: 4.0)
            out.chamferRect(block.expanded(0.45), cut: 1.1, fill: F.rivetShadow)
            out.chamferRect(block, cut: 0.9, fill: contrast ? F.ivory : F.castIron,
                            border: contrast ? F.rivetShadow : F.brass, borderWidth: 0.7,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.32, 0.45))
            if !contrast {
                for bx in [block.x + 2.0, block.maxX - 2.0] {
                    F.rivet(&out, at: Point2D(x: bx, y: block.midY), radius: 0.75, cap: F.brassBright)
                }
            }
        }
    }

    private static func drawDrive(_ out: inout PrimitiveEmitter, _ row: Row, trains: HistoryTrains, contrast: Bool, lowPower: Bool) {
        let y = row.y, steel = F.mix(F.parchment, F.castIron, 0.35), shadows = !contrast && !lowPower
        let well = Rect2D(x: 30, y: y - 12.5, width: 86, height: 25)
        out.plinthWell(well, contrast: contrast)
        // Left brass shaft-entry journal collar.
        let leftBushing = Rect2D(x: well.x - 1.2, y: y - 4.4, width: 3.4, height: 8.8)
        out.roundedRect(leftBushing.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.8)
        out.roundedRect(leftBushing, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.6,
                        gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))

        F.wheel(&out, HistoryCaliber.Wheel(x: 23.5, y: y, r: 7, color: F.brass, forward: true, spokes: 3),
                rotor: trains.rotor(.rear, teeth: 12), blurred: false, gloss: 0.3, shadows: shadows)
        out.line(from: Point2D(x: 31, y: y), to: Point2D(x: 42, y: y), color: F.rivetShadow, width: 5.8, glow: 0)
        out.line(from: Point2D(x: 31, y: y), to: Point2D(x: 42, y: y), color: steel, width: 4.0, glow: 0)
        if !contrast {
            out.line(from: Point2D(x: 31, y: y - 1.0), to: Point2D(x: 42, y: y - 1.0), color: F.ivory.opacity(0.45), width: 0.65, glow: 0)
        }
        drawDogs(&out, Point2D(x: 42, y: y), facing: 1, F.brass, offset: 0, contrast: contrast, lowPower: lowPower)
        // The loose half slides along this splined shaft.
        let shaftColor = row.clutch.turns ? HistoryPlinthLoad.metal(row.heat, contrast: contrast) : steel
        out.line(from: Point2D(x: 63, y: y), to: Point2D(x: 92, y: y), color: F.rivetShadow, width: 5.8, glow: 0)
        out.line(from: Point2D(x: 63, y: y), to: Point2D(x: 92, y: y), color: shaftColor, width: 4.0, glow: 0)
        if !contrast {
            out.line(from: Point2D(x: 63, y: y - 1.0), to: Point2D(x: 92, y: y - 1.0), color: F.ivory.opacity(0.4), width: 0.65, glow: 0)
        }
        // Center shaft bearing bracket anchoring the sliding spline shaft.
        let midBearing = Rect2D(x: 84.5, y: y - 5.2, width: 3.4, height: 10.4)
        out.roundedRect(midBearing.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.8)
        out.roundedRect(midBearing, fill: contrast ? F.ivory : F.castIron, cornerRadius: 0.6,
                        border: contrast ? F.rivetShadow : F.brassDark, borderWidth: 0.55)

        guard row.clutch.coupling != .absent else {
            // An empty machined brass journal bearing.
            out.circle(.disk(Point2D(x: 98, y: y), 5.2), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: 98, y: y), 4.2), fill: contrast ? F.ivory : F.brassDark, ringWidth: 1.5)
            return
        }
        let color = row.clutch.turns ? (row.sessions > 0 ? HistoryPlinthLoad.metal(row.heat, contrast: contrast) : F.verdigris) : F.mix(F.verdigris, F.castIron, 0.58)
        if row.heat > 0.55, !contrast, !lowPower { out.circle(.disk(Point2D(x: 101, y: y), 12.2), fill: color.opacity(Float(row.heat - 0.4) * 0.55)) }
        F.wheel(&out, HistoryCaliber.Wheel(x: 101, y: y, r: 11, color: color, forward: true),
                rotor: row.clutch.turns ? trains.rotor(.rear, teeth: 20, forward: true) : GPURotor(), blurred: false, gloss: row.clutch.turns ? 0.4 : 0, shadows: shadows)
        F.jewel(&out, at: Point2D(x: 101, y: y), radius: 1.35)
    }

    private static func drawLooseHalf(_ out: inout PrimitiveEmitter, _ row: Row, contrast: Bool, lowPower: Bool) {
        let metal = switch row.clutch.coupling {
        case .offset, .checking: F.amberWarm
        case .blocked, .covered: F.rustRed
        case .open, .absent: F.mix(F.castIron, F.brass, 0.35)
        case .engaged: F.verdigris
        }
        drawDogs(&out, Point2D(x: 64.4, y: row.y), facing: -1, metal, offset: row.clutch.coupling == .offset ? 2.7 : 0, contrast: contrast, lowPower: lowPower)
    }

    /// Half of a knurled brass/verdigris dog clutch. The teeth of the other half seat cleanly in its gaps.
    private static func drawDogs(_ out: inout PrimitiveEmitter, _ foot: Point2D, facing d: Float, _ metal: ColorRGBA, offset: Float, contrast: Bool, lowPower: Bool) {
        let disc = Rect2D(x: min(foot.x, foot.x + d * 9), y: foot.y - 8.5, width: 9, height: 17)
        if !contrast && !lowPower { F.cast(&out, disc, cornerRadius: 1, height: 1.6) }
        for i in 0..<3 {
            let top = foot.y - 8 + Float(i) * 5.6 + (d > 0 ? 0 : 2.8) + offset, height = min(2.6, foot.y + 8.5 - top)
            guard height > 0.6 else { continue }
            let tooth = Rect2D(x: d > 0 ? disc.maxX - 0.4 : disc.x - 3.8, y: top, width: 4.2, height: height)
            out.roundedRect(tooth.expanded(0.45), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 0.5)
            out.roundedRect(tooth, fill: F.mix(metal, F.ivory, 0.22), cornerRadius: 0.3)
        }
        out.roundedRect(disc.expanded(0.55), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 1.2)
        out.roundedRect(disc, fill: metal, cornerRadius: 1, gradient: contrast ? nil : F.lit(metal, 0.35, 0.48))
        // Twin machined circumferential knurl grooves on the sliding clutch sleeve.
        for gx: Float in [disc.x + 2.8, disc.maxX - 2.8] {
            out.line(from: Point2D(x: gx, y: disc.y + 0.9), to: Point2D(x: gx, y: disc.maxY - 0.9),
                     color: F.rivetShadow.opacity(0.68), width: 0.65, glow: 0)
        }
    }

    /// What keeps the halves apart or flags a misaligned coupling.
    private static func drawLock(_ out: inout PrimitiveEmitter, _ row: Row, contrast: Bool) {
        let y = row.y
        switch row.clutch.coupling {
        case .offset:
            // Tripped copper-amber warning eccentric cam centered inside the split clutch gap, clearing the trough
            // top border stroke (y - 11.65) and dark lip (y - 11.45) by >= 0.60 pt and staying clear of the loose disc shoulder.
            let pivot = Point2D(x: 55.5, y: y - 9.1)
            let cam = Rect2D(x: 53.0, y: y - 10.4, width: 5.0, height: 3.0)
            out.line(from: Point2D(x: 55.5, y: y - 7.4), to: Point2D(x: 55.5, y: y - 3.2), color: F.rivetShadow, width: 2.0, glow: 0)
            out.line(from: Point2D(x: 55.5, y: y - 7.4), to: Point2D(x: 55.5, y: y - 3.2), color: F.amberWarm, width: 1.0, glow: 0)
            out.chamferRect(cam.expanded(0.4), cut: 0.8, fill: F.rivetShadow)
            out.chamferRect(cam, cut: 0.65, fill: F.amber, border: F.rivetShadow, borderWidth: 0.45)
            out.line(from: Point2D(x: cam.midX, y: cam.y + 0.55), to: Point2D(x: cam.midX, y: cam.maxY - 0.55), color: F.rivetShadow, width: 0.7, glow: 0)
            out.circle(.disk(pivot, 0.65), fill: F.rivetShadow)
        case .blocked:
            let ring = Rect2D(x: 55.6, y: y - 10, width: 5.6, height: 20)
            out.roundedRect(ring.expanded(0.55), fill: contrast ? F.ivory : F.rivetShadow, cornerRadius: 1.4)
            out.roundedRect(ring, fill: F.rustRed, cornerRadius: 1.2, border: F.rustBright, borderWidth: 0.5,
                            gradient: contrast ? nil : F.lit(F.rustRed, 0.25, 0.48))
            out.circle(.disk(Point2D(x: ring.midX, y: y - 2), 1.3), fill: F.rivetShadow)
            out.line(from: Point2D(x: ring.midX, y: y - 1.6), to: Point2D(x: ring.midX, y: y + 2.4), color: F.rivetShadow, width: 1, glow: 0)
        case .covered:
            let lid = Rect2D(x: 40, y: y - 10.5, width: 46, height: 21)
            F.rivetedPlate(&out, lid, cut: 2, fill: contrast ? F.rivetShadow : F.walnut, rim: contrast ? F.ivory : F.brass, doubleHairline: false, rivetInset: 3.4, rivetRadius: 1.3)
            out.emit(TextRun(text: "?", frame: lid, font: F.displayFont(11), color: F.ivory, alignment: .center, lineLimit: 1))
        default: break
        }
    }

    /// Slotted machined session-pin & load gauge rack replacing generic signal bars.
    private static func drawSessionRack(_ out: inout PrimitiveEmitter, sessions: Int, heat: Double, at p: Point2D, contrast: Bool) {
        let rack = Rect2D(x: p.x, y: p.y + 0.5, width: 18.0, height: 9.8)
        out.roundedRect(rack.expanded(0.55), fill: F.rivetShadow, cornerRadius: 1.4)
        out.roundedRect(rack, fill: F.rivetShadow, cornerRadius: 1.1,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.75)
        // Four vertical machined detent-pin sockets along the recessed brass rack (clear of group focus ring & trace gauge).
        let pinFill = contrast ? F.ivory : (heat > 0.55 ? HistoryPlinthLoad.metal(heat, contrast: false) : F.verdigrisBright)
        for i in 0..<4 {
            let sx = rack.x + 1.6 + Float(i) * 3.9
            let socket = Rect2D(x: sx, y: rack.y + 1.3, width: 2.8, height: rack.height - 2.6)
            out.roundedRect(socket, fill: F.sootCharcoal, cornerRadius: 0.45,
                            border: contrast ? F.ivory.opacity(0.4) : F.brassDark.opacity(0.45), borderWidth: 0.35)
            if i < sessions {
                let pin = Rect2D(x: sx + 0.25, y: rack.y + 1.2, width: 2.3, height: rack.height - 2.4)
                out.roundedRect(pin, fill: pinFill, cornerRadius: 0.4,
                                gradient: contrast ? nil : F.lit(pinFill, 0.34, 0.3))
                out.line(from: Point2D(x: pin.x + 0.35, y: pin.y + 0.45), to: Point2D(x: pin.maxX - 0.35, y: pin.y + 0.45),
                         color: F.ivory.opacity(0.72), width: 0.5, glow: 0)
            } else {
                // Seated low unengaged oxidized-brass pin stud so every slot reads as machined hardware.
                let stud = Rect2D(x: sx + 0.35, y: rack.maxY - 3.6, width: 2.1, height: 2.2)
                out.roundedRect(stud, fill: contrast ? F.parchment.opacity(0.6) : F.mix(F.brassDark, F.castIron, 0.4), cornerRadius: 0.35)
            }
        }
    }

    // MARK: - Teleprinter paper tape

    /// Aged vellum teleprinter paper-tape tint (`>= 8.5:1` WCAG contrast against `F.rivetShadow` ink).
    static let agedTapeTop = F.mix(F.parchment, F.brass, 0.22)
    static let agedTapeBottom = F.mix(agedTapeTop, F.walnut, 0.14)

    /// Bounded unknown-client display entry so even 64-character names cannot push status badges off the DEM footer.
    private static func boundedClientLabel(_ client: CollaborationUnknownClient) -> String {
        let name = client.name.count > 18 ? String(client.name.prefix(17)) + "…" : client.name
        return "◆ " + name + " · " + client.detailLabel()
    }

    /// The calls of the agents on a recessed brass teleprinter paper-tape aperture with left and right guide rollers.
    private var tape: AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower, screen = panel.data.screen, calls = Array(panel.data.visibleCalls)
        let collab = collaboration, unknowns = collab.summary.unknownClients
        let rightRollerSpace: Float = 15
        let stampReserve: Float = collab.motion != nil ? 17 : 0
        let paperRoom = size.width - 18 - 17 - rightRollerSpace - stampReserve - (calls.count > 2 ? 30 : 0), lines = calls.map { call in
            call.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: L10n.locale)) + "  " + call.agent + " · " + PanelView.toolLabel(call)
        }
        // Two calls lie on the strip when both have room inside the stamp-cleared aperture.
        let least = F.labelFont(6.5), slots = lines.allSatisfy { CoreTextMeasurer.shared.measure($0, font: least).width <= (paperRoom - 6) / 2 - 5 } ? 2 : 1, pages = max(1, (calls.count + slots - 1) / slots), start = (page % pages) * slots
        let shown = Array(lines.dropFirst(start).prefix(slots))
        let empty = L10n.text("plinth.noCalls"), error = screen.recordingError.map { L10n.text("calls.error", $0) }
        // Prioritize diagnostic/status badges & static last-exchange ahead of bounded unknown-client labels.
        let detailNotes = collab.summary.detailBadges()
        let staticLast = collab.isStatic ? collab.status.lastExchange?.shortLabel() : nil
        let maxInlineClients = detailNotes.isEmpty && staticLast == nil ? 3 : 2
        let shownClients = unknowns.prefix(maxInlineClients).map(Self.boundedClientLabel)
        let moreClients = unknowns.count > maxInlineClients ? [L10n.text("client.more", unknowns.count - maxInlineClients)] : []
        let summaryParts = detailNotes + (staticLast.map { [$0] } ?? []) + shownClients + moreClients
        let note = error ?? summaryParts.joined(separator: "   "), strip = Rect2D(x: 9, y: Self.tapeTop, width: size.width - 18, height: 15)
        let pageReserve: Float = pages > 1 ? 30 : 0
        let paper = Rect2D(x: strip.x + 15, y: strip.y + 2.0, width: strip.width - 16 - rightRollerSpace - pageReserve, height: strip.height - 4.0)
        let textSpan = max(36, paper.width - stampReserve)
        let half = (textSpan - 6) / Float(slots)
        let stampBox = Rect2D(x: paper.maxX - 15, y: paper.y + 2.2, width: 13, height: paper.height - 4.4)
        let footerRect = Rect2D(x: 12, y: strip.maxY + 0.5, width: size.width - 24, height: 13.5)
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                // Recessed cast-iron & brass teleprinter housing window.
                out.plinthWell(strip, contrast: contrast)
                // Aged parchment paper-tape strip threaded through the recessed brass aperture.
                out.roundedRect(paper.expanded(0.45), fill: F.rivetShadow, cornerRadius: 0.9)
                out.roundedRect(paper, fill: contrast ? F.ivory : Self.agedTapeTop, cornerRadius: 0.5,
                                gradient: contrast ? nil : LinearGradient(startColor: Self.agedTapeTop, endColor: Self.agedTapeBottom, angleRadians: .pi / 2))
                if !contrast {
                    // Subtle top & bottom aperture lip shadows + fine sprocket feed perforations.
                    out.line(from: Point2D(x: paper.x, y: paper.y + 0.45), to: Point2D(x: paper.maxX, y: paper.y + 0.45),
                             color: F.walnut.opacity(0.42), width: 0.8, glow: 0)
                    out.line(from: Point2D(x: paper.x, y: paper.maxY - 0.4), to: Point2D(x: paper.maxX, y: paper.maxY - 0.4),
                             color: F.walnut.opacity(0.35), width: 0.7, glow: 0)
                    var sx = paper.x + 4
                    while sx < paper.maxX - 3 {
                        out.circle(.disk(Point2D(x: sx, y: paper.y + 0.65), 0.3), fill: F.walnut.opacity(0.48))
                        out.circle(.disk(Point2D(x: sx, y: paper.maxY - 0.65), 0.3), fill: F.walnut.opacity(0.48))
                        sx += 7.5
                    }
                }
                // Left and right turned copper-and-brass teleprinter guide rollers.
                let rollerXs: [Float] = [strip.x + 7.5, paper.maxX + 7.5]
                for rx in rollerXs {
                    let center = Point2D(x: rx, y: strip.midY)
                    out.circle(.disk(center, 6.0), fill: F.rivetShadow)
                    out.circle(.disk(center, 5.2), fill: contrast ? F.ivory : F.copper,
                               gradient: contrast ? nil : F.lit(F.copper, 0.32, 0.45))
                    out.circle(.disk(center, 3.8), fill: contrast ? F.rivetShadow : F.brassDark, ringWidth: 0.65)
                    out.circle(.disk(center, 2.0), fill: F.rivetShadow)
                    if !contrast {
                        out.circle(.disk(center, 0.9), fill: F.brassBright)
                    }
                }
                if shown.isEmpty { out.plinthText(empty, Rect2D(x: paper.x + 4, y: paper.y, width: textSpan - 8, height: paper.height), size: 7, F.rivetShadow) }
                for (index, text) in shown.enumerated() {
                    out.plinthText(text, Rect2D(x: paper.x + 4 + half * Float(index), y: paper.y, width: half - 5, height: paper.height), size: 7, F.rivetShadow)
                }
                if !note.isEmpty {
                    let noteInk = error != nil || !collab.summary.registryAvailable ? F.amber
                        : collab.summary.overallHealth == .degradedFault ? F.rustBright : F.parchment
                    out.plinthLines(note, footerRect, noteInk)
                }
            }
            if let motion = collab.motion {
                motion.overlayLayers(slot: .tape, size: size, frame: stampBox)
            }
            if shown.isEmpty { spoken("call.none", empty, paper) }
            shown.enumerated().map { index, text in spoken("call.\(start + index)", text, Rect2D(x: paper.x + half * Float(index), y: paper.y, width: half, height: paper.height)) }
            if !note.isEmpty { spoken(error == nil ? "clients" : "calls.error", note, footerRect) }
            if pages > 1 {
                place(HistoryKey(id: "history.page", title: "▸", size: Size2D(width: 26, height: 13), contrast: contrast, focused: panel.focusedID == "history.page",
                                 label: L10n.text("section.calls") + ", " + L10n.text("plinth.next"), action: turnPage), strip.maxX - 28, strip.y + 1)
            }
        })
    }
}
