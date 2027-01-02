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

    var turns: Bool { coupling == .engaged }
}

/// Unified `240 pt` (`88 + 100 + 52 pt`) `AGENT` Clutch & `DEMCollaboration` cartridge rack.
/// - Left (`88 pt`): client name + crisp 1-line compact status code (zero multi-line prose).
/// - Center (`100 pt`): continuous vertical worm shaft + dog-clutch mechanism + `DEMCollaboration` link detent gauge.
/// - Right (`52 pt`): ONE single control or readout per row — connected rows show clickable load odometer
///   (right-click context menu holds `Disconnect`); disconnected/drift/conflict/error rows show ONE primary lever.
/// - Bottom: conditional slim aged-paper teleprinter tape cartridge (`240 × 22 pt`) when calls or unknown clients exist.
struct HistoryClutchView: SwiftalView {
    let panel: SwiftalPanelState
    let actions: SwiftalPanelActions
    let collaboration: CollaborationPresentation
    let bayHeight: Float
    let page: Int
    let turnPage: @MainActor @Sendable () -> Void

    static let agedTapeTop = F.mix(F.parchment, F.brass, 0.22)
    static let agedTapeBottom = F.mix(agedTapeTop, F.walnut, 0.14)

    private struct RowModel: Sendable {
        let target: AgentTarget
        let id: String
        let name: String
        let compactStatus: String
        let spokenStatus: String
        let help: String
        let statusInk: ColorRGBA
        let clutch: HistoryClutch
        let sessions: Int
        let heat: Double
        let state: PanelAgentPresentation
        let hasCollabGauge: Bool
        let boostedByRequest: Bool
        let y: Float
    }

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private var machine: AnySwiftalView {
        let bay = HistoryBay(panel, height: bayHeight), size = bay.size
        let contrast = bay.contrast, lowPower = bay.lowPower, trains = panel.trains
        let hL = HistoryPlinth.headerLeftRect
        let hC = HistoryPlinth.headerCenterRect
        let hR = HistoryPlinth.headerRightRect
        let collab = collaboration
        let collabCtx = CollaborationDrawContext(
            contrast: contrast, lowPower: lowPower, reduceMotion: panel.theme.options.reduceMotion, still: collab.isStatic
        )
        let activeRequestTargets = panel.demRequestMarks.activeAgentTargets
        let rows = AgentTarget.allCases.enumerated().map { idx, target in
            buildRow(target, y: HistoryPlinth.firstRowY + Float(idx) * HistoryPlinth.rowPitch,
                     boostedByRequest: activeRequestTargets.contains(target))
        }
        let still = panel.theme.options.reduceMotion || lowPower
        let wormX: Float = hC.x + 11.0
        let anyEngaged = rows.contains { $0.clutch.turns }
        let headerGearRotor = still ? GPURotor() : trains.rotor(.rear, teeth: 9, forward: true)
        let chamberGaugeRect = Rect2D(x: hC.x + 56, y: hC.y + 4.5, width: 39.5, height: 10.5)
        let sessionsLine = collab.summary.sessionsLine(), headerState = collab.summary.stateLine()
        let showsTape = HistoryPlinth.agentShowsTape(data: panel.data)
        let showsNote = HistoryPlinth.agentShowsNote(data: panel.data)
        let tapeY = HistoryPlinth.firstRowY + Float(rows.count) * HistoryPlinth.rowPitch
        let tapeRect = Rect2D(x: 0, y: tapeY, width: HistoryPlinth.bayWidth, height: HistoryPlinth.agentTapeHeight)
        let noteRect = Rect2D(x: 4, y: showsTape ? tapeRect.maxY + 2 : tapeY, width: HistoryPlinth.bayWidth - 8, height: HistoryPlinth.noteHeight(panel.data))

        let calls = Array(panel.data.visibleCalls)
        let callLines = calls.map { call in
            call.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: L10n.locale))
                + " " + call.agent + " · " + PanelView.toolLabel(call)
        }
        let callPages = max(1, callLines.count)
        let shownCall = callLines.isEmpty ? nil : callLines[page % callPages]
        let tapeLayout = Self.teleprinterLayout(in: tapeRect, hasMore: callPages > 1)
        let stampBox = tapeLayout.stampBox
        let noteText = buildFooterNote(collab: collab)
        let hasFailedAction = panel.data.agentRows.values.contains { $0.registration.message != nil && $0.registration.messageIsError }

        let tapeMotionOverlay: ((Float, Float) -> AnySwiftalView)? = if showsTape, let motion = collab.motion {
            { originY, footerHeight in
                let localBox = Rect2D(x: stampBox.x, y: stampBox.y - originY, width: stampBox.width, height: stampBox.height)
                return AnySwiftalView(motion.overlayLayers(slot: .tape, size: Size2D(width: size.width, height: footerHeight), frame: localBox))
            }
        } else {
            nil
        }

        let clutchBodyOverlay: (() -> AnySwiftalView)? = {
            AnySwiftalView(ZStack(alignment: .topLeading) {
                if !still {
                    rows.map { row -> AnySwiftalView in
                        guard row.clutch.coupling != .covered && row.clutch.coupling != .absent else {
                            return AnySwiftalView(EmptyView())
                        }
                        let rC = HistoryPlinth.rowCenterRect(y: row.y)
                        let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: rC.height - 6.0)
                        let midY = chamber.midY
                        let driveLeft = wormX + 4.5
                        let fixedMaxX = driveLeft + 11.5
                        let gap = row.clutch.gap * 0.65
                        let yOffset: Float = row.clutch.coupling == .offset ? 2.0 : 0
                        let looseColor: ColorRGBA = switch row.clutch.coupling {
                        case .engaged: F.verdigrisBright
                        case .offset, .checking: F.amberWarm
                        case .blocked, .covered: F.rustRed
                        case .open, .absent: F.mix(F.castIron, F.brass, 0.35)
                        }
                        return AnySwiftalView(Surface3D(id: HistoryGlideDrive.prefix + "dog" + row.target.rawValue,
                                                        transform: Transform3D(translation: SIMD3(gap, yOffset, 0))) {
                            bay.canvas { out in
                                Self.drawCastellatedRightDog(&out, x: fixedMaxX + 1.0, midY: midY,
                                                             color: contrast ? F.ivory : looseColor, contrast: contrast)
                            }
                        })
                    }
                }
                if let motion = collab.motion {
                    motion.overlayLayers(slot: .chamber, size: size, frame: chamberGaugeRect)
                    rows.map { row in
                        let rC = HistoryPlinth.rowCenterRect(y: row.y)
                        let gaugeRect = Rect2D(x: rC.maxX - 24.5, y: rC.y + 6.0, width: 19.0, height: 7.0)
                        return motion.overlayLayers(slot: .row(row.target), size: size, frame: gaugeRect)
                    }
                }
            }.frame(width: size.width, height: size.height, alignment: .topLeading))
        }

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            bay.picture(rackRows: AgentTarget.allCases.count, bodyOverlay: clutchBodyOverlay, footerOverlay: tapeMotionOverlay) { out in
                // Header Left (`88 pt`): MCP Link / Session Count dark recessed plaque
                F.bayChassisPlate(&out, hL, rim: contrast ? F.ivory : F.brass, contrast: contrast)
                let plaque = Rect2D(x: hL.x + 3.5, y: hL.y + 3.2, width: hL.width - 7, height: hL.height - 6.4)
                out.roundedRect(plaque, fill: F.rivetShadow, cornerRadius: 1.5,
                                border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
                out.plinthText("MCP", Rect2D(x: plaque.x + 3.5, y: plaque.y + 1.5, width: plaque.width - 7, height: 10.5),
                               size: 7.0, F.ivory, bold: true)
                if headerState != nil, collab.summary.activePeerCount > 0 {
                    out.plinthText(sessionsLine, Rect2D(x: plaque.x + 23, y: plaque.y + 1.5, width: plaque.width - 26.5, height: 10.5),
                                   size: 5.8, least: 4.8, contrast ? F.ivory : F.parchment, alignment: .trailing)
                }
                out.plinthText(headerState ?? sessionsLine, Rect2D(x: plaque.x + 3.5, y: plaque.y + 12.5, width: plaque.width - 7, height: 9.5),
                               size: 5.8, least: 4.8,
                               contrast ? F.ivory : (collab.summary.overallHealth == .degradedFault ? F.rustBright : (collab.summary.hasDrift ? F.amber : F.verdigrisBright)))

                // Header Center (`100 pt`): Crown bevel gear + AGENT plaque + DEMCollaboration chamber gauge
                F.bayChassisPlate(&out, hC, rim: contrast ? F.ivory : F.verdigrisBright, contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.x, y: hC.midY, height: hC.height - 8, contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.maxX, y: hC.midY, height: hC.height - 8, contrast: contrast)
                F.bayMiniGear(&out, center: Point2D(x: wormX, y: hC.midY - 1.5), radius: 5.4, teeth: 9,
                              color: F.brassBright, contrast: contrast, rotor: headerGearRotor, pawlLocked: still)
                out.plinthPlate("AGENT", Rect2D(x: hC.x + 18.5, y: hC.y + 3.8, width: 36, height: 11.5),
                                alignment: .leading, metal: F.verdigrisBright, contrast: contrast, lowPower: lowPower)
                collab.status.drawChamberBadge(&out, chamberGaugeRect, collabCtx)
                let subLine = collab.summary.hasDrift
                    ? L10n.text("agent.pathChanged")
                    : (collab.summary.activePeerCount > 0 ? L10n.text("bay.coupled") : L10n.text("agent.offline"))
                out.plinthText(subLine, Rect2D(x: hC.x + 19.0, y: hC.y + 17.8, width: hC.width - 22.5, height: 9.0),
                               size: 5.8, least: 5.2, contrast ? F.ivory : F.parchment)

                // Header Right (`52 pt`): `수납`
                F.bayStowLatch(&out, rect: hR, focused: panel.focusedID == "history.plinth.close", contrast: contrast)

                // 5 Client Cartridge Rows (`88 + 100 + 52 pt`)
                for row in rows {
                    let rL = HistoryPlinth.rowLeftRect(y: row.y)
                    let rC = HistoryPlinth.rowCenterRect(y: row.y)
                    let rR = HistoryPlinth.rowRightRect(y: row.y)
                    let rowFocused = panel.focusedID == row.id
                    let activeRim: ColorRGBA = contrast ? F.ivory
                        : rowFocused ? F.verdigrisBright
                        : row.clutch.turns ? F.verdigris
                        : (row.clutch.coupling == .blocked || row.clutch.coupling == .covered) ? F.rustRed : F.brassDark

                    F.bayChassisPlate(&out, rL, rim: activeRim, contrast: contrast)
                    F.bayChassisPlate(&out, rC, rim: contrast ? F.ivory : (row.clutch.turns ? F.verdigrisBright : F.brass), contrast: contrast)
                    F.bayChassisPlate(&out, rR, rim: activeRim, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.x, y: rC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.maxX, y: rC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)

                    // Left 88 pt: status pip + client name + 1-line compact status code (ZERO prose!)
                    let plate = Rect2D(x: rL.x + 3.5, y: rL.y + 3.2, width: rL.width - 7.0, height: rL.height - 6.4)
                    out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8,
                                    border: contrast ? F.ivory.opacity(0.85) : (rowFocused ? F.verdigrisBright : F.brassDark), borderWidth: 0.7)
                    out.circle(.disk(Point2D(x: plate.x + 5.2, y: plate.y + 7.0), 1.8),
                               fill: contrast ? F.ivory : row.statusInk)
                    out.plinthText(row.name, Rect2D(x: plate.x + 9.2, y: plate.y + 1.4, width: plate.width - 11.5, height: 11.0),
                                   size: 6.9, least: 5.5, F.ivory, bold: true)
                    out.plinthText(row.compactStatus, Rect2D(x: plate.x + 9.2, y: plate.y + 13.0, width: plate.width - 11.5, height: 9.0),
                                   size: 5.8, least: 5.1, contrast ? F.ivory : row.statusInk)

                    // Center 100 pt: vertical worm shaft + dog-clutch mechanism + DEMCollaboration row detent
                    let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: rC.height - 6.0)
                    out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 1.8,
                                    border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
                    Self.drawCompactClutch(&out, row: row, chamber: chamber, wormX: wormX,
                                           still: still, collab: collab, collabCtx: collabCtx,
                                           contrast: contrast, lowPower: lowPower, drawRightDog: still)

                    // Right 52 pt: ONE single control or clickable load odometer per row (ZERO 2-button walls!)
                    Self.drawRowRightControl(&out, row: row, rect: rR, focusedID: panel.focusedID, contrast: contrast)
                }

                // Continuous vertical fluted worm shaft connecting header crown bevel gear down through all 5 rows
                // with GPU-animated helical thread progression when live (0 layout passes, 0 timers).
                let wormTop = hC.midY + 4.5
                let wormBottom = (rows.last?.y ?? HistoryPlinth.firstRowY) + HistoryPlinth.rowHeight - 4.0
                Self.drawVerticalWormShaft(&out, x: wormX, top: wormTop, bottom: wormBottom,
                                           still: still, active: anyEngaged, contrast: contrast, lowPower: lowPower)

                // Bottom conditional slim aged-paper teleprinter tape cartridge (`240 × 22 pt`)
                if showsTape {
                    Self.drawTeleprinterCartridge(&out, rect: tapeRect, layout: tapeLayout,
                                                  callText: shownCall ?? L10n.text("plinth.noCalls"),
                                                  contrast: contrast)
                }
                if showsNote && !noteText.isEmpty {
                    let noteInk: ColorRGBA = contrast ? F.ivory
                        : hasFailedAction ? F.rustBright
                        : panel.data.screen.recordingError != nil || !collab.summary.registryAvailable ? F.amber
                        : collab.summary.overallHealth == .degradedFault ? F.rustBright : F.parchment
                    // Riveted brass inspection plate bolted cleanly under the teleprinter roller carriage
                    F.rivetedPlate(&out, noteRect, cut: 1.8, fill: F.rivetShadow,
                                   bevel: contrast ? F.rivetShadow : F.castIron,
                                   rim: contrast ? F.ivory : F.brassDark,
                                   doubleHairline: false, rivets: !contrast, rivetInset: 3.0, rivetRadius: 0.7)
                    out.plinthNotice(noteText, Rect2D(x: noteRect.x + 6.5, y: noteRect.y + 1, width: noteRect.width - 13, height: noteRect.height - 2),
                                     size: 5.6, noteInk)
                }
            }

            // GPU-only sliding dog-clutch sleeves driven by `HistoryGlideDrive` (0 layout cost on state changes)
            bay.stowHitZone(onClose: actions.onClosePlinth)

            // Interactive row hit zones + single right control + right-click context menu
            rows.map { row in
                rowInteractiveLayer(row, bay)
            }

            // Teleprinter tape accessibility & paging
            if showsTape {
                if let shownCall {
                    bay.spoken("call.\(page % callPages)", shownCall, tapeRect)
                } else {
                    bay.spoken("call.none", L10n.text("plinth.noCalls"), tapeRect)
                }
                if callPages > 1 {
                    bay.hitZone(id: "history.page", label: L10n.text("section.calls") + ", " + L10n.text("plinth.next"),
                            rect: tapeRect, action: turnPage)
                }
            }
            if showsNote && !noteText.isEmpty {
                bay.spoken(panel.data.screen.recordingError == nil ? "clients" : "calls.error", noteText, noteRect)
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }

    // MARK: - Row Building & Compact Status Codes

    private func buildRow(_ target: AgentTarget, y: Float, boostedByRequest: Bool = false) -> RowModel {
        let state = panel.data.agentPresentation(target)
        let clutch = HistoryClutch(state.state, busy: state.busy)
        var ink: ColorRGBA = switch clutch.coupling {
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
        let sessions = state.collaboration?.activePeerCount ?? 0
        let compact: String
        if let op = state.operation {
            compact = op
        } else {
            switch clutch.coupling {
            case .engaged:
                compact = sessions > 0
                    ? L10n.text("agent.registered") + " · \(sessions)"
                    : L10n.text("agent.registered")
            case .offset: compact = L10n.text("agent.pathChanged")
            case .open: compact = L10n.text("agent.offline")
            case .blocked: compact = L10n.text("agent.conflictShort")
            case .covered: compact = L10n.text("agent.retryShort")
            case .absent: compact = L10n.text("agent.notInstalled")
            case .checking: compact = L10n.text("bay.sampling")
            }
        }
        let collabBadge = state.collaboration?.badgeText()
        // The port of an agent that is not coupled shows a load too. The load of a coupled one is on its key.
        let load = clutch.coupling == .engaged ? nil : state.share.map { "CPU " + SwiftalMainPanelView.agentTraceValue($0.cpu) }
        let spoken = [state.operation ?? state.status, load, state.operation == nil ? collabBadge : nil].compactMap { $0 }.joined(separator: " · ")
        let hasCollab = state.collaboration.map { $0.peerCount > 0 || $0.hasDrift || $0.fault != nil } ?? false
        return RowModel(
            target: target,
            id: PanelFocus.row(target).id,
            name: target.displayName,
            compactStatus: compact,
            spokenStatus: spoken,
            help: state.help,
            statusInk: ink,
            clutch: clutch,
            sessions: sessions,
            heat: HistoryPlinthLoad.heat(state.share?.cpu, .cpu),
            state: state,
            hasCollabGauge: hasCollab,
            boostedByRequest: boostedByRequest,
            y: y
        )
    }

    private func rowInteractiveLayer(_ row: RowModel, _ bay: HistoryBay) -> AnySwiftalView {
        let rL = HistoryPlinth.rowLeftRect(y: row.y)
        let rC = HistoryPlinth.rowCenterRect(y: row.y)
        let rR = HistoryPlinth.rowRightRect(y: row.y)
        let target = row.target
        let actions = self.actions
        let bayOriginX = (Float(panel.size.width) - HistoryPlinth.width) / 2
        let bayTop = HistoryPlinth.inPlaceTop(bayHeight: bayHeight)
        let supportsContextMenu: Bool = {
            guard !row.state.busy, bay.takesInput else { return false }
            switch row.state.state {
            case .installed?, .pathUpdateNeeded?: return true
            default: return false
            }
        }()
        let infoRect = Rect2D(x: rL.x, y: rL.y, width: rL.width + rC.width, height: rL.height)
        let openContextMenuFromInfo: @Sendable () -> Void = {
            let panelPoint = Point2D(x: bayOriginX + rL.midX, y: bayTop + rL.midY)
            actions.onShowAgentContextMenu(target, panelPoint)
        }
        let infoRightClick: (@Sendable (Point2D, KeyModifiers) -> Void)?
        let rightRightClick: (@Sendable (Point2D, KeyModifiers) -> Void)?
        if supportsContextMenu {
            infoRightClick = { (pt: Point2D, _: KeyModifiers) in
                actions.onShowAgentContextMenu(target, pt)
            }
            rightRightClick = { (pt: Point2D, _: KeyModifiers) in
                actions.onShowAgentContextMenu(target, pt)
            }
        } else {
            infoRightClick = nil
            rightRightClick = nil
        }

        // Row identity & accessible actions menu trigger spanning Left + Center wings.
        // On connected and path-drift rows (when not busy), keyboard Press / AXPress / click opens the native
        // NSMenu containing Disconnect (and Trace when active), keeping the 52 pt right slot single-control.
        let rowGroup: AnySwiftalView
        if let infoRightClick {
            let menuLabel = [row.name, row.spokenStatus, L10n.text("agent.actionsMenu")]
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            rowGroup = AnySwiftalView(
                Canvas(size: Size2D(width: infoRect.width, height: infoRect.height)) { _, _ in }
                    .frame(width: infoRect.width, height: infoRect.height)
                    .focusable(id: row.id, action: openContextMenuFromInfo)
                    .accessibility(identifier: row.id, label: menuLabel, value: row.spokenStatus,
                                   help: L10n.text("agent.disconnect"), role: .button)
                    .onTap(openContextMenuFromInfo)
                    .onRightClick(infoRightClick)
                    .padding(EdgeInsets(top: infoRect.y, leading: infoRect.x))
            )
        } else {
            rowGroup = AnySwiftalView(
                Canvas(size: Size2D(width: infoRect.width, height: infoRect.height)) { _, _ in }
                    .frame(width: infoRect.width, height: infoRect.height)
                    .focusable(id: row.id)
                    .accessibility(identifier: row.id, label: row.name, value: row.spokenStatus, help: row.help, role: .group)
                    .padding(EdgeInsets(top: infoRect.y, leading: infoRect.x))
            )
        }

        // Single right-hand control or clickable load odometer inside `52 pt` wing
        let rightControl: AnySwiftalView
        if row.state.busy {
            rightControl = AnySwiftalView(EmptyView())
        } else {
            switch row.state.state {
            case .installed?:
                let id = "agent.trace." + target.rawValue
                let value = row.state.share.map { SwiftalMainPanelView.agentTraceValue($0.cpu) } ?? "—"
                let label = row.state.share.map {
                    L10n.text("plinth.traceAgent", target.displayName, value, $0.sessions)
                } ?? (row.name + ", " + L10n.text("agent.disconnect"))
                let helpText = row.state.share != nil ? L10n.text("scan.hint") : L10n.text("agent.disconnect")
                rightControl = bay.hitZone(
                    id: id,
                    label: label,
                    rect: rR.expanded(-2.5),
                    help: helpText,
                    onRightClick: rightRightClick
                ) {
                    if row.state.share != nil {
                        actions.onTraceAgent(target)
                    } else {
                        let panelPoint = Point2D(x: bayOriginX + rR.midX, y: bayTop + rR.midY)
                        actions.onShowAgentContextMenu(target, panelPoint)
                    }
                }
            case .notInstalled?:
                let title = L10n.text("agent.connect")
                rightControl = bay.hitZone(id: PanelFocus.action(target, title).id,
                                       label: row.name + ", " + title, rect: rR.expanded(-3.0)) {
                    actions.perform(.connect, target)
                }
            case .pathUpdateNeeded?:
                let title = L10n.text("agent.reconnect")
                rightControl = bay.hitZone(id: PanelFocus.action(target, title).id,
                                       label: row.name + ", " + title, rect: rR.expanded(-3.0),
                                       help: L10n.text("agent.pathHelp"),
                                       onRightClick: rightRightClick) {
                    actions.perform(.connect, target)
                }
            case .nameConflict?:
                let title = L10n.text("agent.replace")
                rightControl = bay.hitZone(id: PanelFocus.action(target, title).id,
                                       label: row.name + ", " + title, rect: rR.expanded(-3.0),
                                       help: L10n.text("agent.replaceHelp")) {
                    actions.confirm(target)
                }
            case .checkFailed?:
                let title = L10n.text("agent.retry")
                rightControl = bay.hitZone(id: PanelFocus.action(target, title).id,
                                       label: row.name + ", " + title, rect: rR.expanded(-3.0)) {
                    actions.refreshRegistrations()
                }
            default:
                rightControl = AnySwiftalView(EmptyView())
            }
        }

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            rowGroup
            rightControl
            if let result = row.state.message {
                bay.spoken(row.id + ".result", result, rL, help: row.state.messageDetail)
            }
        })
    }

    // MARK: - Mechanical Drawing (100 pt Clutch Chamber + Vertical Worm + Right Single Slot + Tape)

    /// Per-agent client gear speed (rev/s): proportional to active sessions and CPU share; gentle idle when connected
    /// with 0 sessions and 0% CPU; stopped when disconnected or in `still` mode (ADR 0017 §5.3.4).
    static func clientWheelRate(turns: Bool, sessions: Int, cpuPercent: Double?, still: Bool,
                                boosted: Bool = false) -> Float {
        guard turns, !still else { return 0 }
        let cpu = max(0, cpuPercent ?? 0)
        let base: Float = (sessions > 0 || cpu > 0.05)
            ? min(1.85, Float(0.22 + Double(min(sessions, 6)) * 0.14 + cpu * 0.0085))
            : 0.15
        return boosted ? min(2.8, max(0.85, base * 2.4)) : base
    }

    private static func drawVerticalWormShaft(_ out: inout PrimitiveEmitter, x: Float, top: Float, bottom: Float,
                                              still: Bool, active: Bool, contrast: Bool, lowPower: Bool) {
        F.rod(&out, Point2D(x: x, y: top), Point2D(x: x, y: bottom), gauge: 4.8, shadows: !contrast && !lowPower)
        var y = top + 2.5
        while y < bottom - 2.5 {
            out.line(from: Point2D(x: x - 2.3, y: y + 1.2), to: Point2D(x: x + 2.3, y: y - 1.2),
                     color: F.rivetShadow, width: 1.0, glow: 0)
            y += 3.6
        }
        // Continuous GPU helical thread motion along the vertical worm shaft (0 layout passes, silent in `still`).
        if !still {
            let span = max(8, bottom - top - 8)
            let rate: Float = active ? 0.85 : 0.28
            let tint = contrast ? F.ivory : (active ? F.verdigrisBright : F.brassBright)
            for k in 0..<4 {
                out.flowPoint(at: Point2D(x: x, y: (top + bottom) * 0.5),
                              travel: SIMD2(0, span * 0.82),
                              rate: rate,
                              phase: Float(k) / 4.0,
                              color: tint.opacity(0.85),
                              diameter: 1.6,
                              trail: 0.14)
            }
        }
        // Top & bottom pillow-block caps
        for cy in [top - 0.5, bottom + 0.5] {
            let cap = Rect2D(x: x - 3.6, y: cy - 1.5, width: 7.2, height: 3.0)
            out.roundedRect(cap, fill: contrast ? F.ivory : F.castIron, cornerRadius: 0.6,
                            border: contrast ? F.rivetShadow : F.brass, borderWidth: 0.6)
        }
    }

    private static func drawCastellatedRightDog(_ out: inout PrimitiveEmitter, x: Float, midY: Float,
                                                color: ColorRGBA, contrast: Bool) {
        let body = Rect2D(x: x + 1.4, y: midY - 5.6, width: 4.8, height: 11.2)
        out.chamferRect(body.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(body, cut: 0.8, fill: color, border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.5,
                        gradient: contrast ? nil : F.lit(color, 0.32, 0.45))
        // Interlocking machined clutch crown teeth protruding leftward to mesh with fixed jaw
        for dy: Float in [-3.4, 0, 3.4] {
            let tooth = Rect2D(x: x - 0.5, y: midY + dy - 1.0, width: 2.2, height: 2.0)
            out.roundedRect(tooth, fill: color, cornerRadius: 0.35, border: F.rivetShadow, borderWidth: 0.35)
        }
    }

    private static func drawCompactClutch(_ out: inout PrimitiveEmitter, row: RowModel, chamber: Rect2D,
                                          wormX: Float, still: Bool,
                                          collab: CollaborationPresentation, collabCtx: CollaborationDrawContext,
                                          contrast: Bool, lowPower: Bool, drawRightDog: Bool = true) {
        let midY = chamber.midY
        let steel = F.mix(F.parchment, F.castIron, 0.35)
        let driveLeft = wormX + 4.5
        let driveRight = chamber.maxX - 24.5
        let wheelCenter = Point2D(x: driveRight - 7.5, y: midY)
        // Right-angle tangent bevel pinion housing engaging the left pitch rim of the Z-axis client wheel
        // (`wheelCenter.x - 7.4`), terminating the X-axis horizontal shaft cleanly before the wheel hub!
        let bevelRightX = wheelCenter.x - 7.4
        let bevelLeftX = bevelRightX - 4.2

        // Left cast-iron pillow-block bearing + meshed brass bevel pinion coupling off the vertical worm shaft
        let bearing = Rect2D(x: wormX + 2.2, y: midY - 4.4, width: 3.4, height: 8.8)
        out.roundedRect(bearing, fill: contrast ? F.sootCharcoal : F.castIron, cornerRadius: 0.7,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.55)
        for ty: Float in [-2.6, 0, 2.6] {
            out.line(from: Point2D(x: wormX + 2.2, y: midY + ty), to: Point2D(x: wormX + 5.6, y: midY + ty),
                     color: contrast ? F.ivory : F.brassBright, width: 0.75, glow: 0)
        }

        // Horizontal splined cylindrical drive shaft running from worm bevel takeoff to the right-angle bevel pinion
        // (never stabs orthogonally into the Z-axis wheel's center ruby hub!).
        let shaftCol: ColorRGBA = contrast ? F.ivory : (row.clutch.turns ? HistoryPlinthLoad.metal(row.heat, contrast: false) : steel)
        out.line(from: Point2D(x: driveLeft, y: midY), to: Point2D(x: bevelLeftX + 1.0, y: midY),
                 color: F.rivetShadow, width: 3.6, glow: 0)
        out.line(from: Point2D(x: driveLeft, y: midY), to: Point2D(x: bevelLeftX + 1.0, y: midY),
                 color: shaftCol, width: 2.1, glow: 0)
        if !contrast {
            out.line(from: Point2D(x: driveLeft, y: midY - 0.6), to: Point2D(x: bevelLeftX + 1.0, y: midY - 0.6),
                     color: F.ivory.opacity(0.42), width: 0.55, glow: 0)
        }

        // Left fixed castellated dog-clutch jaw
        let fixedX = driveLeft + 6.5
        let fixedDisc = Rect2D(x: fixedX, y: midY - 5.6, width: 5.0, height: 11.2)
        out.chamferRect(fixedDisc.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(fixedDisc, cut: 0.8, fill: contrast ? F.ivory : F.brass,
                        border: F.rivetShadow, borderWidth: 0.5,
                        gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))
        for dy: Float in [-1.8, 1.8] {
            out.roundedRect(Rect2D(x: fixedDisc.maxX - 0.3, y: midY + dy - 1.0, width: 1.8, height: 2.0),
                            fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.35,
                            border: F.rivetShadow, borderWidth: 0.35)
        }

        // Right sliding castellated dog-clutch jaw + PERMANENT helical return spring mounted behind the right dog
        // between the dog's trailing shoulder and the right bevel thrust collar (never vanishes when `.engaged`!).
        let gap = row.clutch.gap * 0.65
        let looseX = fixedDisc.maxX + 1.0 + gap
        let looseColor: ColorRGBA = switch row.clutch.coupling {
        case .engaged: F.verdigrisBright
        case .offset, .checking: F.amberWarm
        case .blocked, .covered: F.rustRed
        case .open, .absent: F.mix(F.castIron, F.brass, 0.35)
        }
        let yOffset: Float = row.clutch.coupling == .offset ? 2.0 : 0
        if row.clutch.coupling != .covered && row.clutch.coupling != .absent {
            let springStart = (drawRightDog ? looseX : fixedDisc.maxX + 1.0) + 6.2
            let springEnd = bevelLeftX - 0.4
            if springEnd > springStart + 2.5 {
                let coils = row.clutch.coupling == .engaged ? 5 : 3
                F.bayHelicalSpring(&out, from: springStart, to: springEnd, y: midY,
                                   radius: 2.6, coils: coils, color: steel, contrast: contrast)
            }
        }
        if drawRightDog && row.clutch.coupling != .covered && row.clutch.coupling != .absent {
            Self.drawCastellatedRightDog(&out, x: looseX, midY: midY + yOffset,
                                         color: contrast ? F.ivory : looseColor, contrast: contrast)
        }

        // Coupling-specific hardware signifier (eccentric brass cam / riveted shear-bolt / shutter plate)
        switch row.clutch.coupling {
        case .offset:
            let cam = Rect2D(x: fixedDisc.maxX + 0.4, y: chamber.y + 1.6, width: 4.8, height: 3.0)
            out.chamferRect(cam.expanded(0.35), cut: 0.6, fill: F.rivetShadow)
            out.chamferRect(cam, cut: 0.5, fill: contrast ? F.ivory : F.amber, border: F.rivetShadow, borderWidth: 0.4)
        case .blocked:
            let pin = Rect2D(x: fixedDisc.maxX + 1.0, y: midY - 7.6, width: 3.8, height: 15.2)
            out.roundedRect(pin.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.9)
            out.roundedRect(pin, fill: contrast ? F.ivory : F.rustBright, cornerRadius: 0.7,
                            border: F.rivetShadow, borderWidth: 0.45,
                            gradient: contrast ? nil : F.lit(F.rustBright, 0.28, 0.45))
            out.circle(.disk(Point2D(x: pin.midX, y: midY), 1.1), fill: F.rivetShadow)
        case .covered:
            let lid = Rect2D(x: fixedX - 1, y: midY - 6.8, width: 21, height: 13.6)
            F.rivetedPlate(&out, lid, cut: 1.5, fill: contrast ? F.rivetShadow : F.walnut,
                           rim: contrast ? F.ivory : F.brass, doubleHairline: false, rivets: !contrast, rivetInset: 2.2, rivetRadius: 0.6)
            out.emit(TextRun(text: "?", frame: lid, font: F.displayFont(8.5), color: F.ivory, alignment: .center, lineLimit: 1))
        default: break
        }

        // Orthogonal bevel-pinion collar coupling the X-axis horizontal shaft cleanly onto the Z-axis client wheel's outer pitch teeth.
        let bevelCollar = Rect2D(x: bevelLeftX, y: midY - 4.4, width: 4.2, height: 8.8)
        out.chamferRect(bevelCollar.expanded(0.35), cut: 1.1, fill: F.rivetShadow)
        out.chamferRect(bevelCollar, cut: 1.0, fill: contrast ? F.sootCharcoal : F.castIron,
                        border: contrast ? F.ivory : F.brassBright, borderWidth: 0.55)
        for ty: Float in [-2.4, 0, 2.4] {
            out.line(from: Point2D(x: bevelLeftX + 1.0, y: midY + ty), to: Point2D(x: bevelRightX + 0.4, y: midY + ty * 1.15),
                     color: contrast ? F.ivory : F.brassBright, width: 0.75, glow: 0)
        }

        // Driven client gear wheel (spins at per-agent rate proportional to sessions & CPU share!).
        if row.clutch.coupling == .absent {
            out.circle(.disk(wheelCenter, 4.4), fill: F.rivetShadow)
            out.circle(.disk(wheelCenter, 3.4), fill: contrast ? F.ivory : F.brassDark, ringWidth: 1.2)
        } else {
            let wheelCol = row.clutch.turns ? (row.sessions > 0 ? HistoryPlinthLoad.metal(row.heat, contrast: contrast) : F.verdigris) : F.mix(F.verdigris, F.castIron, 0.58)
            let wheelRate = Self.clientWheelRate(turns: row.clutch.turns, sessions: row.sessions,
                                                 cpuPercent: row.state.share?.cpu, still: still,
                                                 boosted: row.boostedByRequest)
            F.wheel(&out, HistoryCaliber.Wheel(x: wheelCenter.x, y: wheelCenter.y, r: 7.4, color: wheelCol, forward: true, spokes: 4),
                    rotor: wheelRate > 0 ? GPURotor(rate: wheelRate) : GPURotor(),
                    blurred: false, gloss: row.clutch.turns ? 0.35 : 0, shadows: !contrast && !lowPower)
            F.jewel(&out, at: wheelCenter, radius: 1.1)
        }

        // Right edge of center chamber: brass-framed sight-glass housing for DEMCollaboration detent & jeweled session ports
        let housing = Rect2D(x: chamber.maxX - 22.2, y: chamber.y + 1.8, width: 20.6, height: chamber.height - 3.6)
        out.chamferRect(housing, cut: 1.2, fill: F.sootCharcoal,
                        border: contrast ? F.ivory.opacity(0.65) : F.brassDark, borderWidth: 0.6)
        let gaugeBox = Rect2D(x: chamber.maxX - 21.0, y: chamber.y + 3.0, width: 18.2, height: 7.0)
        if row.hasCollabGauge {
            collab.status.drawRow(&out, gaugeBox, row.target, collabCtx)
        } else {
            out.roundedRect(gaugeBox, fill: F.rivetShadow, cornerRadius: 0.9,
                            border: contrast ? F.ivory.opacity(0.45) : F.brassDark.opacity(0.55), borderWidth: 0.45)
        }
        // Lower brass-bezel sight ports (CPU odometer or 4 circular jeweled session ports)
        let lowerBox = Rect2D(x: chamber.maxX - 21.0, y: chamber.maxY - 9.5, width: 18.2, height: 6.5)
        if let share = row.state.share, row.clutch.coupling != .engaged {
            out.roundedRect(lowerBox, fill: F.rivetShadow, cornerRadius: 0.8,
                            border: contrast ? F.ivory.opacity(0.5) : F.brassDark.opacity(0.7), borderWidth: 0.45)
            let (text, tenths) = F.wheels(SwiftalMainPanelView.agentTraceValue(share.cpu))
            F.wheelText(&out, text, tenths: tenths, in: lowerBox, font: F.instrumentFont(5.1, weight: .bold), ink: contrast ? F.ivory : F.amber, contrast: contrast)
        } else {
            // 4 turned brass circular jewel sockets
            for i in 0..<4 {
                let cx = lowerBox.x + 2.5 + Float(i) * 4.4
                let cy = lowerBox.midY
                let lit = i < row.sessions
                out.circle(.disk(Point2D(x: cx, y: cy), 1.8), fill: F.rivetShadow)
                out.circle(.disk(Point2D(x: cx, y: cy), 1.45), fill: contrast ? F.ivory.opacity(0.55) : F.brassDark, ringWidth: 0.45)
                out.circle(.disk(Point2D(x: cx, y: cy), 1.05),
                           fill: lit ? (contrast ? F.ivory : F.verdigrisBright) : F.sootCharcoal)
            }
        }
    }

    private static func drawRowRightControl(_ out: inout PrimitiveEmitter, row: RowModel, rect: Rect2D,
                                            focusedID: String?, contrast: Bool) {
        guard !row.state.busy else {
            F.bayOdometerWindow(&out, rect: rect, text: "…", ink: F.amber, contrast: contrast)
            return
        }
        let btn = rect.expanded(-4.0)
        switch row.state.state {
        case .installed?:
            // Connected row: clickable load odometer (clicking traces in PROC; right-click menu disconnects!)
            let id = "agent.trace." + row.target.rawValue
            let text = row.state.share.map { SwiftalMainPanelView.agentTraceValue($0.cpu) } ?? "—"
            let ink: ColorRGBA = row.heat >= 0.6 ? F.amber : (row.state.share != nil ? F.verdigrisBright : F.parchment)
            F.bayOdometerWindow(&out, rect: rect, text: text, ink: ink, contrast: contrast,
                                highlightBorder: row.state.share != nil ? F.verdigrisBright : F.brass,
                                focused: focusedID == id)
        case .notInstalled?:
            let title = L10n.text("agent.connect")
            F.bayMachinedLever(&out, title: title, rect: btn, metal: F.verdigrisBright,
                               focused: focusedID == PanelFocus.action(row.target, title).id,
                               contrast: contrast, fontSize: 6.8)
        case .pathUpdateNeeded?:
            let focusTitle = L10n.text("agent.reconnect")
            let shortTitle = L10n.text("agent.reconnectShort")
            F.bayMachinedLever(&out, title: shortTitle, rect: btn, metal: F.verdigrisBright,
                               focused: focusedID == PanelFocus.action(row.target, focusTitle).id,
                               contrast: contrast, fontSize: 6.2)
        case .nameConflict?:
            let title = L10n.text("agent.replace")
            F.bayMachinedLever(&out, title: title, rect: btn, metal: F.amberWarm,
                               focused: focusedID == PanelFocus.action(row.target, title).id,
                               contrast: contrast, fontSize: 6.4)
        case .checkFailed?:
            let focusTitle = L10n.text("agent.retry")
            let shortTitle = L10n.text("agent.retryShort")
            F.bayMachinedLever(&out, title: shortTitle, rect: btn, metal: F.brassBright,
                               focused: focusedID == PanelFocus.action(row.target, focusTitle).id,
                               contrast: contrast, fontSize: 6.2)
        default:
            F.bayOdometerWindow(&out, rect: rect, text: "—", ink: F.parchment, contrast: contrast)
        }
    }

    struct TeleprinterLayout: Equatable, Sendable {
        let paper: Rect2D
        let textRect: Rect2D
        let stampBox: Rect2D
        let arrowRect: Rect2D?
    }

    /// Single shared trailing layout for the teleprinter tape (`text | stampBox | nextCallArrow`),
    /// guaranteeing `>= 2.5 pt` separation between call text, GPU collaboration stamp, and multi-call arrow.
    static func teleprinterLayout(in rect: Rect2D, hasMore: Bool) -> TeleprinterLayout {
        let paper = Rect2D(x: rect.x + 15.0, y: rect.y + 3.5, width: rect.width - 30.0, height: rect.height - 7.0)
        if hasMore {
            let arrowRect = Rect2D(x: paper.maxX - 9.5, y: paper.y, width: 8.5, height: paper.height)
            let stampBox = Rect2D(x: arrowRect.x - 14.5, y: rect.y + 6.5, width: 12.0, height: 9.0)
            let textX = paper.x + 4.0
            let textRect = Rect2D(x: textX, y: paper.y, width: max(12, stampBox.x - textX - 2.5), height: paper.height)
            return TeleprinterLayout(paper: paper, textRect: textRect, stampBox: stampBox, arrowRect: arrowRect)
        } else {
            let stampBox = Rect2D(x: paper.maxX - 14.5, y: rect.y + 6.5, width: 12.0, height: 9.0)
            let textX = paper.x + 4.0
            let textRect = Rect2D(x: textX, y: paper.y, width: max(12, stampBox.x - textX - 2.5), height: paper.height)
            return TeleprinterLayout(paper: paper, textRect: textRect, stampBox: stampBox, arrowRect: nil)
        }
    }

    private static func drawTeleprinterCartridge(_ out: inout PrimitiveEmitter, rect: Rect2D,
                                                 layout: TeleprinterLayout,
                                                 callText: String, contrast: Bool) {
        F.bayChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brass, contrast: contrast)
        let paper = layout.paper
        out.roundedRect(paper.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.9)
        out.roundedRect(paper, fill: contrast ? F.ivory : Self.agedTapeTop, cornerRadius: 0.6,
                        gradient: contrast ? nil : LinearGradient(startColor: Self.agedTapeTop, endColor: Self.agedTapeBottom, angleRadians: .pi / 2))
        // Turned copper guide rollers on left & right ends
        for rx: Float in [rect.x + 8.0, rect.maxX - 8.0] {
            let c = Point2D(x: rx, y: rect.midY)
            out.circle(.disk(c, 5.2), fill: F.rivetShadow)
            out.circle(.disk(c, 4.4), fill: contrast ? F.ivory : F.copper,
                       gradient: contrast ? nil : F.lit(F.copper, 0.32, 0.45))
            out.circle(.disk(c, 1.8), fill: F.rivetShadow)
        }
        out.plinthText(callText, layout.textRect, size: 6.4, least: 5.4, F.rivetShadow, bold: true)
        if let arrowRect = layout.arrowRect {
            out.emit(TextRun(text: "▸", frame: arrowRect,
                             font: F.instrumentFont(6.5, weight: .bold), color: F.rivetShadow, alignment: .center, lineLimit: 1))
        }
    }

    private static func boundedClientLabel(_ client: CollaborationUnknownClient) -> String {
        let name = client.name.count > 16 ? String(client.name.prefix(15)) + "…" : client.name
        return "◆ " + name + " · " + client.detailLabel()
    }

    /// The newest result stands first, because a full footer ends in `…`. A recording error keeps its own lines.
    private func buildFooterNote(collab: CollaborationPresentation) -> String {
        let results = AgentTarget.allCases.compactMap { target -> (id: UInt64, text: String)? in
            guard let row = panel.data.agentRows[target]?.registration, let message = row.message else { return nil }
            return (row.resultID, target.displayName + ": " + message)
        }.sorted { $0.id > $1.id }.map(\.text)
        if let err = panel.data.screen.recordingError {
            return (results.prefix(1) + [L10n.text("calls.error", err)] + results.dropFirst()).joined(separator: "\n")
        }
        let detailNotes = results + collab.summary.detailBadges()
        let staticLast = collab.isStatic ? collab.status.lastExchange?.shortLabel() : nil
        let unknowns = collab.summary.unknownClients
        let shownClients = unknowns.prefix(2).map(Self.boundedClientLabel)
        let moreClients = unknowns.count > 2 ? [L10n.text("client.more", unknowns.count - 2)] : []
        return (detailNotes + (staticLast.map { [$0] } ?? []) + shownClients + moreClients).joined(separator: "  ")
    }
}
