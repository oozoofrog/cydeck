import CydeckCore
import Foundation
import Swiftal

/// Inks of the DEM readouts.
enum HistorySheet {
    static let ink = HistoryFoundry.sootCharcoal
    static let teal = HistoryFoundry.verdigris
    static let cursor = HistoryFoundry.rustRed
}

extension SwiftalPanelState {
    var isHistoryScreen: Bool { data.screen.panelAppearance == .dem }
    /// The DEM board shows as a whole, without a bay, a screen or a theme change.
    var isBareBoard: Bool { isHistoryScreen && historyBay == nil && historyPlinth == nil && assembly == nil }
}

/// A look that the DEM board leaves. It fades out over the next one (`HistoryChange`).
struct HistoryLook: Equatable, Sendable {
    let data: PanelData
    /// Time of the change, as `GPUMotionClock` counts it.
    let end: Double

    static func == (a: Self, b: Self) -> Bool { a.end == b.end }

    /// The looks behind a new state. Two are enough, because samples are further apart than a change is long.
    static func next(after last: SwiftalPanelState, for state: SwiftalPanelState, at now: Double) -> [HistoryLook] {
        let fading = last.looks.filter { now - $0.end < Double(HistoryChange.duration) }
        guard last.readings != state.readings || last.data.metrics != state.data.metrics else { return fading }
        return [HistoryLook(data: last.data, end: now)] + fading.prefix(1)
    }
}

extension SwiftalMainPanelView {
    /// DEM shows `B1` and `B2` suspended inside a stationary outer Gimbal Cradle with three sculptural watch-case
    /// appendages, and the unified flat `240 pt` bay docked below the stationary 6 o'Clock PTO Manifold (for both
    /// B2 die tiles and outer `PROC`/`AGENT`/`ALERT` appendages; zero bottom key rail, pure `280 pt` closed height).
    func historyScreen(_ collaboration: CollaborationPresentation) -> AnySwiftalView {
        let size = Size2D(width: Float(state.size.width), height: Float(state.size.height))
        let bayLeading = (size.width - HistoryPlinth.bayWidth) / 2
        let plinthTop: Float = {
            guard let plinth = state.historyPlinth else { return HistoryPlinth.top }
            let h = HistoryPlinth.bayHeight(screen: plinth.screen, process: processes.state.value, data: state.data)
            return HistoryPlinth.inPlaceTop(bayHeight: h)
        }()
        // While the board eases, its shapes have a paint order of their own.
        let above: Int32 = state.looks.isEmpty && !state.trains.runsUp ? 0 : 1 << 28
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            if let update = state.demUpdate, state.historyPlinth == nil, state.historyBay == nil {
                HistoryUpdateBayView(panel: state, notice: update, actions: actions)
                    .padding(EdgeInsets(top: HistoryUpdateBay.dockTop, leading: bayLeading))
            }
            historyBoard(in: size)
            if state.data.screen.sample != nil {
                HistoryCasePodsView(panel: state, process: processes.state.value, collaboration: collaboration,
                                    onSelect: actions.onTogglePlinth).zIndex(above)
                if let bay = state.historyBay {
                    HistoryZoneDetailPlateView(
                        zone: bay.zone,
                        readings: state.readings,
                        snapshot: state.data.screen.zoneProcesses,
                        options: state.theme.options,
                        focusedID: state.focusedID,
                        language: state.language,
                        onClose: actions.onCloseHistoryBay
                    )
                    .padding(EdgeInsets(top: HistoryDetailBottomPlate.dockTop, leading: bayLeading))
                    .zIndex(above)
                } else if let plinth = state.historyPlinth {
                    let bottomTop = HistoryPlinth.bottomDockTop(screen: plinth.screen, process: processes.state.value, data: state.data)
                    HistoryPlinthDetailPlateView(
                        screen: plinth.screen,
                        data: state.data,
                        process: processes.state.value,
                        collaboration: collaboration,
                        options: state.theme.options,
                        focusedID: state.focusedID,
                        language: state.language,
                        onClose: { actions.onTogglePlinth(plinth.screen) }
                    )
                    .padding(EdgeInsets(top: bottomTop, leading: bayLeading))
                    .zIndex(above)
                } else {
                    HistoryTopProcessPlateView(
                        readings: state.readings,
                        snapshot: state.data.screen.zoneProcesses,
                        activeZone: state.historyBay?.zone,
                        figures: state.figures,
                        assembly: state.assembly,
                        options: state.theme.options,
                        focusedID: state.focusedID,
                        language: state.language,
                        onSelectZone: actions.onToggleHistoryZone
                    )
                    .padding(EdgeInsets(top: HistoryTopProcessPlate.dockTop, leading: bayLeading))
                    .zIndex(above)
                }
            }
            if let plinth = state.historyPlinth {
                HistoryPlinthView(panel: state, state: plinth, actions: actions, processes: processes,
                                  collaboration: collaboration)
                    .padding(EdgeInsets(top: plinthTop, leading: bayLeading))
            }
            if state.data.screen.debugZoneLabelsEnabled { HistoryZoneDebugOverlay(state: state).zIndex(above) }
        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }

    private func historyBoard(in size: Size2D) -> AnySwiftalView {
        guard state.data.screen.sample == nil else {
            return AnySwiftalView(HistoryBoardView(state: state, actions: actions)
                .padding(EdgeInsets(top: HistoryPlinth.boardTop(state), leading: (size.width - HistoryBoard.size.width) / 2)))
        }
        let text = L10n.text("metric.loading")
        return AnySwiftalView(HistoryReadout(140, 28) { f, out in
            out.fitted(text, f, HistoryFoundry.labelFont(12), HistorySheet.ink, alignment: .center)
        }
        .accessibility(identifier: "history.b1", label: text, role: .staticText)
        .frame(width: size.width, height: size.height, alignment: .center))
    }
}

/// Fixed engraved lines: every line of text sits on its own riveted plate, and one cast-iron rail joins the row.
struct HistoryReadout: SwiftalView {
    let size: Size2D
    private let plate: PrimitiveEmitter

    init(_ width: Float, _ height: Float, draw: (Rect2D, inout PrimitiveEmitter) -> Void) {
        size = Size2D(width: width, height: height)
        let bounds = Rect2D(width: width, height: height)
        var ink = PrimitiveEmitter(bounds: bounds)
        draw(bounds, &ink)
        var face = PrimitiveEmitter(bounds: bounds)
        let lines = ink.textRuns.map { original in
            let measured = original.font.width(of: original.text)
            var run = original
            let spare = original.frame.width - measured
            // Keep the plate of a flush line inside the readout.
            if original.alignment == .leading && original.frame.x < 3.5 && spare >= 7 {
                run.frame = Rect2D(x: 3.5, y: original.frame.y, width: original.frame.maxX - 3.5, height: original.frame.height)
            } else if original.alignment == .trailing && width - original.frame.maxX < 3.5 && spare >= 7 {
                run.frame = Rect2D(x: original.frame.x, y: original.frame.y,
                                   width: width - 3.5 - original.frame.x, height: original.frame.height)
            }
            let span = min(run.frame.width, measured), h = min(run.frame.height, run.font.size * 1.36)
            let x = run.alignment == .leading ? run.frame.x
                : run.alignment == .center ? run.frame.midX - span / 2 : run.frame.maxX - span
            return (run: run, plate: Rect2D(x: x - 3.5, y: run.frame.midY - h / 2 - 2.2, width: span + 7, height: h + 4.4))
        }
        for (y, row) in Dictionary(grouping: lines, by: \.plate.midY) {
            let end = min(width - 3, (row.map { min(width, $0.plate.maxX) }.max() ?? 0) + 9)
            HistoryFoundry.girder(&face, Point2D(x: 0, y: y), Point2D(x: end, y: y), width: 3.4)
            if end > 7 { HistoryFoundry.rivet(&face, at: Point2D(x: end, y: y), radius: 2.3, cap: HistoryFoundry.brass) }
        }
        for primitive in ink.primitives { face.emit(primitive) }
        for line in lines {
            var run = line.run
            let warning = run.color == HistorySheet.cursor
            HistoryFoundry.rivetedPlate(&face, line.plate, cut: 2, rim: warning ? HistoryFoundry.rustRed : HistoryFoundry.brass,
                                        doubleHairline: false, rivets: false)
            run.color = warning ? HistoryFoundry.rustBright
                : run.color == HistorySheet.teal ? HistoryFoundry.verdigrisBright : HistoryFoundry.ivory
            face.emit(run)
        }
        plate = face
    }

    var body: some SwiftalView {
        Canvas(size: size) { f, out in out.emit(plate, at: f.origin) }
            .frame(width: size.width, height: size.height)
    }
}
