import Foundation
import Swiftal

/// Non-interactive pure-2D debug overlay labeling every `Deus Ex Machina` (`.dem`) zone
/// with its canonical code and name (`H1`..`F1`, `R1`, `A1`/`A2`, `M`, `P`, `CFG`).
/// Holds zero hit targets, zero focusable/accessibility nodes, zero 3D layers, and zero timers.
struct HistoryZoneDebugOverlay: SwiftalView {
    enum Corner: Equatable, Sendable {
        case topLeading, topTrailing, bottomTrailing, center
    }

    struct ZoneSpec: Equatable, Sendable {
        let code: String
        let title: String
        let rect: Rect2D
        let color: ColorRGBA
        let corner: Corner
        let badgeRect: Rect2D
        let washesInterior: Bool
    }

    let state: SwiftalPanelState
    let plot: HistoryPlot?

    var body: some SwiftalView {
        let size = Size2D(width: Float(state.size.width), height: Float(state.size.height))
        let zones = Self.zones(for: state, plot: plot)
        return Canvas(size: size) { frame, out in
            for zone in zones {
                let rect = Rect2D(x: frame.x + zone.rect.x, y: frame.y + zone.rect.y,
                                  width: zone.rect.width, height: zone.rect.height)
                let fill = zone.washesInterior ? zone.color.opacity(0.05) : ColorRGBA.clear
                out.roundedRect(rect, fill: fill, cornerRadius: 2,
                                border: zone.color.opacity(0.82), borderWidth: 1.1, glow: 0)

                let badge = Rect2D(x: frame.x + zone.badgeRect.x, y: frame.y + zone.badgeRect.y,
                                   width: zone.badgeRect.width, height: zone.badgeRect.height)
                out.roundedRect(badge, fill: RGB(hex: 0x120F0C).rgba.opacity(0.92), cornerRadius: 2,
                                border: zone.color.opacity(0.95), borderWidth: 0.9, glow: 0)

                let compact = zone.code == "L2"
                let padX: Float = compact ? 0.5 : 3
                let textBox = Rect2D(x: badge.x + padX, y: badge.y,
                                     width: max(4, badge.width - 2 * padX), height: badge.height)
                let font = Self.fittedFont(zone.title, width: textBox.width, compact: compact)
                out.emit(TextRun(text: zone.title, frame: textBox, font: font,
                                 color: zone.color, alignment: .center, lineLimit: 1))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    static func zones(for state: SwiftalPanelState, plot: HistoryPlot?) -> [ZoneSpec] {
        let width = Float(state.size.width)
        let height = Float(state.size.height)
        let inset = Float(S.panelInset)
        let cw = state.contentWidth
        let head = HistorySheet.head
        let halfHead = head / 2
        let page = HistorySheet.pageHeight(height)
        let stripW = state.stripWidth
        let gutter = HistorySheet.gutter
        let boardX = inset + stripW + gutter
        let boardW = state.historyWidth
        let ko = state.language == .ko

        let colH = RGB(hex: 0xF0C954).rgba
        let colL = RGB(hex: 0x56B6C2).rgba
        let colB = RGB(hex: 0xE5944E).rgba
        let colM = RGB(hex: 0xE56B6F).rgba
        let colS = RGB(hex: 0x7CC488).rgba
        let colE = RGB(hex: 0xFFB020).rgba
        let colF = RGB(hex: 0xB8A3F0).rgba

        var result: [ZoneSpec] = []
        func add(_ code: String, _ title: String, _ rect: Rect2D, _ color: ColorRGBA,
                 _ corner: Corner = .topLeading, wash: Bool = true) {
            let clamped = Rect2D(x: max(0, rect.x), y: max(0, rect.y),
                                 width: max(1, min(width, rect.maxX) - max(0, rect.x)),
                                 height: max(1, min(height, rect.maxY) - max(0, rect.y)))
            let badge = makeBadgeRect(code: code, title: title, in: clamped, corner: corner,
                                      viewportWidth: width, viewportHeight: height)
            result.append(ZoneSpec(code: code, title: title, rect: clamped, color: color,
                                   corner: corner, badgeRect: badge, washesInterior: wash))
        }

        if state.showSettingsSheet {
            add("H1", ko ? "H1 설정 헤더" : "H1 CFG Head", Rect2D(x: inset, y: 0, width: cw, height: 56), colH, .topLeading)
            add("CFG", ko ? "CFG 설정 본문" : "CFG Body", Rect2D(x: inset, y: 56, width: cw, height: height - 56), colE, .topTrailing)
            return result
        }

        add("H1", ko ? "H1 크라운" : "H1 Crown", Rect2D(x: inset, y: 0, width: cw, height: halfHead), colH, .topLeading)
        add("H2", ko ? "H2 섹션 키" : "H2 Sections", Rect2D(x: inset, y: halfHead, width: cw, height: halfHead), colH, .bottomTrailing)

        if state.memoryPanel != .closed {
            add("M", ko ? "M 메모리 상세" : "M Memory", Rect2D(x: inset, y: head, width: cw, height: page), colM, .topLeading)
            return result
        }

        if state.stratum == .processes && plot == nil {
            add("P", ko ? "P 프로세스 검토" : "P Review", Rect2D(x: inset, y: head, width: cw, height: height - head), colE, .topLeading)
            return result
        }

        if let plot, plot.isActivity {
            add("L1", ko ? "L1 스트립" : "L1 Strip", Rect2D(x: inset, y: head, width: stripW, height: page), colL, .topLeading)
            add("S1", ko ? "S1 시간폭" : "S1 Span", Rect2D(x: boardX, y: head, width: boardW, height: HistorySheet.row), colS, .topLeading)
            add("A1", ko ? "A1 요약" : "A1 Summary", Rect2D(x: boardX, y: head + HistorySheet.row, width: boardW, height: 170), colE, .topLeading)
            add("A2", ko ? "A2 목록" : "A2 List",
                Rect2D(x: boardX, y: head + HistorySheet.row + 170, width: boardW, height: max(40, page - 2 * HistorySheet.row - 170)),
                colE, .topLeading)
            add("F1", ko ? "F1 푸터" : "F1 Footer", Rect2D(x: boardX, y: head + page - HistorySheet.row, width: boardW, height: HistorySheet.row), colF, .topLeading)
            return result
        }

        // Z0 Hardware System screen
        add("L1", ko ? "L1 스트립" : "L1 Strip", Rect2D(x: inset, y: head, width: stripW, height: page), colL, .topLeading)
        add("L2", "L2", Rect2D(x: inset + stripW, y: head, width: gutter, height: page), colL, .center)
        add("B0", ko ? "B0 스탬프" : "B0 Stamp", Rect2D(x: boardX, y: head, width: boardW, height: HistorySheet.stamp), colB, .topLeading)

        let yBoard = head + HistorySheet.stamp
        let hBoard = HistorySheet.stageHeight
        add("B", ko ? "B 보드" : "B Board", Rect2D(x: boardX, y: yBoard, width: boardW, height: hBoard), colB, .topTrailing, wash: false)

        let board = HistoryBoard(state.data.screen.sample)
        let innerBounds = HistoryBoard.bounds(in: CGSize(width: CGFloat(boardW), height: CGFloat(hBoard)))
        func mapRect(_ normalized: CGRect) -> Rect2D {
            Rect2D(
                x: boardX + Float(innerBounds.minX + normalized.minX * innerBounds.width),
                y: yBoard + Float(innerBounds.minY + normalized.minY * innerBounds.height),
                width: Float(normalized.width * innerBounds.width),
                height: Float(normalized.height * innerBounds.height)
            )
        }
        func unionRects(_ rects: [Rect2D]) -> Rect2D? {
            guard let first = rects.first else { return nil }
            let minX = rects.map(\.x).min() ?? first.x
            let minY = rects.map(\.y).min() ?? first.y
            let maxX = rects.map(\.maxX).max() ?? first.maxX
            let maxY = rects.map(\.maxY).max() ?? first.maxY
            return Rect2D(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        }

        if let b1 = unionRects((board.rotors + board.clusters).map(mapRect)) {
            add("B1", ko ? "B1 로터·코어" : "B1 Rotor·Cores", b1, colB, .topLeading)
        }
        if let b2 = unionRects(board.packages.values.flatMap { $0 }.map(mapRect)) {
            add("B2", ko ? "B2 다이 타일" : "B2 Die Tiles", b2, colB, .topLeading)
        }

        add("M1", ko ? "M1 메모리 바" : "M1 Memory", Rect2D(x: boardX, y: yBoard + hBoard, width: boardW, height: HistorySheet.row), colM, .topLeading)
        add("S1", ko ? "S1 시간폭" : "S1 Span", Rect2D(x: boardX, y: yBoard + hBoard + HistorySheet.row, width: boardW, height: HistorySheet.row), colS, .topLeading)

        let yRec = head + HistorySheet.readingTop
        let hRec = HistorySheet.readingHeight(page)
        if plot?.usesMill == true || state.selectedMetric == .cpu {
            let mill = HistoryCPUEngine.Layout(width: boardW, height: hRec)
            func offset(_ r: Rect2D) -> Rect2D { Rect2D(x: boardX + r.x, y: yRec + r.y, width: r.width, height: r.height) }
            add("E1", ko ? "E1 캠 배럴" : "E1 Barrel", offset(mill.barrel), colE, .topLeading)
            add("E2", ko ? "E2 메인 플랩" : "E2 Split-Flap", offset(mill.counter), colE, .topLeading)
            add("E3", ko ? "E3 차동 랙" : "E3 Diff Rack", offset(mill.rack), colE, .topLeading)
            add("E4", ko ? "E4 차분 드럼" : "E4 Drum", offset(mill.drum), colE, .topTrailing)
            add("E5", ko ? "E5 부하 매거진" : "E5 Magazine", offset(mill.cards), colE, .topLeading)
            add("E6", ko ? "E6 온도계" : "E6 Therm", offset(mill.dial), colE, .topTrailing)
        } else {
            add("R1", ko ? "R1 기록 계수기" : "R1 Record", Rect2D(x: boardX, y: yRec, width: boardW, height: hRec), colE, .topLeading)
            if let plot, let bank = HistoryFigureBank(plot: plot, language: state.language) {
                let drumRect = Rect2D(x: boardX + boardW - bank.size.width,
                                      y: yRec + hRec * 0.467 - bank.size.height / 2,
                                      width: bank.size.width,
                                      height: bank.size.height)
                add("E4", ko ? "E4 차분 드럼" : "E4 Drum", drumRect, colE, .topTrailing)
            }
        }

        add("F1", ko ? "F1 푸터" : "F1 Footer", Rect2D(x: boardX, y: yRec + hRec, width: boardW, height: HistorySheet.row), colF, .topLeading)
        return result
    }

    private static func makeBadgeRect(code: String, title: String, in rect: Rect2D, corner: Corner,
                                      viewportWidth: Float, viewportHeight: Float) -> Rect2D {
        let compact = code == "L2"
        let baseSize: Float = compact ? 7.5 : 8.5
        let baseFont = FontSpec(size: baseSize, weight: .bold, monospacedDigits: true)
        let measured = CoreTextMeasurer.shared.measure(title, font: baseFont).width
        let hPad: Float = compact ? 1 : 8
        let maxW = compact ? rect.width : max(12, rect.width - 2)
        let badgeW = min(maxW, (measured + hPad).rounded(.up))
        let badgeH: Float = 13
        let inset: Float = compact ? 0 : 1

        let rawX: Float
        let rawY: Float
        switch corner {
        case .topLeading:
            rawX = rect.x + inset
            rawY = rect.y + inset
        case .topTrailing:
            rawX = rect.maxX - inset - badgeW
            rawY = rect.y + inset
        case .bottomTrailing:
            rawX = rect.maxX - inset - badgeW
            rawY = rect.maxY - inset - badgeH
        case .center:
            rawX = rect.x + (rect.width - badgeW) / 2
            rawY = rect.y + rect.height * 0.42 - badgeH / 2
        }

        let x = max(0, min(viewportWidth - badgeW, rawX))
        let y = max(0, min(viewportHeight - badgeH, rawY))
        return Rect2D(x: x, y: y, width: badgeW, height: badgeH)
    }

    private static func fittedFont(_ text: String, width: Float, compact: Bool) -> FontSpec {
        var font = FontSpec(size: compact ? 7.5 : 8.5, weight: .bold, monospacedDigits: true)
        let measured = CoreTextMeasurer.shared.measure(text, font: font).width
        if measured > width, width > 0 {
            let scaled = font.size * width / measured
            font.size = max(5.5, floor(scaled * 2) / 2)
            while font.size > 5.5 && CoreTextMeasurer.shared.measure(text, font: font).width > width {
                font.size -= 0.5
            }
        }
        return font
    }
}
