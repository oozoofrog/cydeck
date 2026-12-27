import Foundation
import Swiftal

/// Pure 2D debug overlay that names each DEM zone: `B1`, `B2` and an open `B3`.
/// Holds no hit target, no focusable or accessibility node, no 3D layer and no timer.
struct HistoryZoneDebugOverlay: SwiftalView {
    struct Zone: Equatable, Sendable {
        let title: String
        let rect: Rect2D
        let color: ColorRGBA
        /// Top of the 13 pt title badge.
        let badgeY: Float
    }

    let state: SwiftalPanelState

    static func zones(for state: SwiftalPanelState) -> [Zone] {
        let width = Float(state.size.width), height = Float(state.size.height)
        let ko = state.language == .ko
        let gold = RGB(hex: 0xF0C954).rgba, copper = RGB(hex: 0xE5944E).rgba
        let board = HistoryBoard(state.data.screen.sample)
        let stage = state.historyBay == nil ? HistoryBoard.size : HistoryProcessBayGeometry.expandedStageSize
        // The solids cover flat drawing. Keep the outline and its title clear of them.
        func zone(_ title: String, _ box: CGRect, color: ColorRGBA = copper, badge: (Rect2D) -> Float) -> Zone {
            var rect = Rect2D(box).expanded(4)
            rect.x += (width - stage.width) / 2
            rect.y += (height - stage.height) / 2
            return Zone(title: title, rect: rect, color: color, badgeY: badge(rect))
        }
        var result = (board.instruments.map { [zone(ko ? "B1 로터·코어" : "B1 Rotor·Cores", $0) { $0.y - 14 }] } ?? [])
            + [zone(ko ? "B2 다이 타일" : "B2 Die Tiles", board.tiles) { $0.maxY + 1 }]
        if let bay = state.historyBay {
            let g = HistoryProcessBayGeometry(zone: bay.zone, board: board)
            let bayCG = CGRect(x: CGFloat(g.bayRect.x), y: CGFloat(g.bayRect.y),
                               width: CGFloat(g.bayRect.width), height: CGFloat(g.bayRect.height))
            result.append(zone(ko ? "B3 프로세스 기구" : "B3 Process Bay", bayCG, color: gold) { $0.maxY + 1 })
        }
        return result
    }

    var body: some SwiftalView {
        let size = Size2D(width: Float(state.size.width), height: Float(state.size.height))
        let zones = Self.zones(for: state)
        let font = FontSpec(size: 8.5, weight: .bold, monospacedDigits: true)
        return Canvas(size: size) { frame, out in
            for zone in zones {
                let rect = Rect2D(x: frame.x + zone.rect.x, y: frame.y + zone.rect.y,
                                  width: zone.rect.width, height: zone.rect.height)
                out.roundedRect(rect, fill: zone.color.opacity(0.05), cornerRadius: 2,
                                border: zone.color.opacity(0.82), borderWidth: 1.1, glow: 0)
                let measured = CoreTextMeasurer.shared.measure(zone.title, font: font).width.rounded(.up)
                let badge = Rect2D(x: rect.x + 1, y: frame.y + zone.badgeY, width: measured + 8, height: 13)
                out.roundedRect(badge, fill: RGB(hex: 0x120F0C).rgba.opacity(0.92), cornerRadius: 2,
                                border: zone.color.opacity(0.95), borderWidth: 0.9, glow: 0)
                out.emit(TextRun(text: zone.title, frame: badge, font: font, color: zone.color,
                                 alignment: .center, lineLimit: 1))
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
