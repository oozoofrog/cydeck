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
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            if let update = state.demUpdate, state.historyPlinth == nil, state.historyBay == nil {
                HistoryUpdateBayView(panel: state, notice: update, actions: actions)
                    .padding(EdgeInsets(top: HistoryUpdateBay.dockTop, leading: bayLeading))
            }
            historyBoard(in: size)
            if state.data.screen.sample != nil {
                HistoryCasePodsView(panel: state, process: processes.state.value, collaboration: collaboration,
                                    onSelect: actions.onTogglePlinth)
            }
            if let plinth = state.historyPlinth {
                HistoryPlinthView(panel: state, state: plinth, actions: actions, processes: processes,
                                  collaboration: collaboration)
                    .padding(EdgeInsets(top: plinthTop, leading: bayLeading))
            }
            if state.data.screen.debugZoneLabelsEnabled { HistoryZoneDebugOverlay(state: state) }
        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }

    private func historyBoard(in size: Size2D) -> AnySwiftalView {
        guard state.data.screen.sample == nil else {
            return AnySwiftalView(HistoryBoardView(state: state, actions: actions)
                .padding(EdgeInsets(top: HistoryPlinth.boardTop(state), leading: (size.width - HistoryBoard.size.width) / 2)))
        }
        let text = L10n.text("metric.loading")
        return AnySwiftalView(HistoryReadout(140, 28) { f, out in
            out.sheetText(text, f, HistoryFoundry.labelFont(12), HistorySheet.ink, alignment: .center)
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
            let measured = CoreTextMeasurer.shared.measure(original.text, font: original.font).width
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
        Canvas(size: size) { f, out in out.emitTranslated(plate, dx: f.x, dy: f.y) }
            .frame(width: size.width, height: size.height)
    }
}

extension PrimitiveEmitter {
    /// Shrink in half points so glyph advances rounded by Core Text still fit the printed column.
    mutating func sheetText(_ text: String, _ box: Rect2D, _ font: FontSpec, _ ink: ColorRGBA,
                            alignment: TextAlignment = .leading) {
        var face = font
        let measured = CoreTextMeasurer.shared.measure(text, font: face).width
        if measured > box.width - 2 {
            face.size = max(8, floor(face.size * (box.width - 2) / measured * 2) / 2)
            while face.size > 8 && CoreTextMeasurer.shared.measure(text, font: face).width > box.width - 2 {
                face.size -= 0.5
            }
        }
        emit(TextRun(text: text, frame: box, font: face, color: ink, alignment: alignment, lineLimit: 1))
    }
}
