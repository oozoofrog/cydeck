import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

struct HistoryBayState: Equatable, Sendable {
    enum Phase: String, Equatable, Sendable {
        case open
        case closing
        case swapping
    }

    var zone: MetricID
    var phase: Phase = .open
    /// Monotonic token distinguishing repeated open/close cycles; never placed in spatial layer IDs.
    var generation: UInt64 = 0
}

/// The screen that the plate under the board shows for one zone. It uses the six rows of `HistoryTopProcessPlate`: a cover
/// with the title and the latch falls over the first one, and the flaps, the drums and the gauges of the others turn to the
/// five processes with the highest load. So the plate is never empty, and the board above stays as it is.
enum HistoryDetailBottomPlate {
    static let rowCount = 5
    static let stowID = "history.bay.bottom.stow"
    static let markerPrefix = "history.bay.marker."

    static func markerID(zone: MetricID, phase: HistoryBayState.Phase = .open) -> String {
        markerPrefix + zone.rawValue + "." + phase.rawValue
    }

    static func parseMarker(from scene: RenderScene) -> (zone: MetricID, phase: HistoryBayState.Phase)? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(markerPrefix) else { continue }
            let rest = id.dropFirst(markerPrefix.count)
            let parts = rest.split(separator: ".", maxSplits: 1)
            guard parts.count == 2,
                  let zone = MetricID(rawValue: String(parts[0])),
                  let phase = HistoryBayState.Phase(rawValue: String(parts[1])) else { continue }
            return (zone, phase)
        }
        return nil
    }

    static func rowRect(_ index: Int) -> Rect2D { HistoryTopProcessPlate.rowRect(index + 1) }
    static func rowID(_ index: Int) -> String { "history.bay.bottom.row.\(index)" }

    static func processes(_ zone: MetricID, in snapshot: ZoneProcessSnapshot) -> [ZoneProcessRow] {
        let metric = zone.zoneProcessMetric
        return snapshot.isPrimed(for: metric) ? snapshot.rows(for: metric).prefix(rowCount).filter { $0.primaryValue > 0 } : []
    }

    /// The first row keeps its figures under the cover, and its tag names the zone.
    static func rows(_ zone: MetricID, in snapshot: ZoneProcessSnapshot, hasBattery: Bool) -> [HistoryPlateRow] {
        let processes = processes(zone, in: snapshot)
        guard var head = HistoryTopProcessPlate.rows(snapshot, hasBattery: hasBattery).first else { return [] }
        (head.tag, head.accent, head.isActive) = (HistoryTopProcessPlate.zoneTag(zone, hasBattery: hasBattery), F.amber, true)
        return [head] + (0..<rowCount).map { index in
            guard index < processes.count else {
                return HistoryPlateRow(tag: "#\(index + 1)", reading: "—", ink: F.parchment.opacity(0.65))
            }
            let process = processes[index], metal = process.fraction >= 0.75 ? F.rustBright : index == 0 ? F.amber : nil
            return HistoryPlateRow(tag: "#\(index + 1)", name: process.name, reading: HistoryTopProcessPlate.formattedValue(process, zone: zone),
                                   value: process.primaryValue, fraction: Float(process.fraction), accent: metal, ink: metal ?? F.ivory, isActive: index == 0)
        }
    }

    static func title(_ zone: MetricID, in snapshot: ZoneProcessSnapshot) -> String {
        L10n.text(snapshot.isPrimed(for: zone.zoneProcessMetric) ? "bay.topProcesses" : "bay.sampling")
    }
}

extension SwiftalPanelState {
    /// What the plate under the board shows. `PanelHost` keeps the figures of the same rows.
    var plateRows: [HistoryPlateRow] {
        let snapshot = data.screen.zoneProcesses
        if let zone = historyBay?.zone { return HistoryDetailBottomPlate.rows(zone, in: snapshot, hasBattery: readings.hasBattery) }
        return HistoryTopProcessPlate.rows(snapshot, hasBattery: readings.hasBattery, focusedID: focusedID)
    }
}

/// The plate while a zone is open.
struct HistoryZoneDetailPlateView: SwiftalView {
    let zone: MetricID
    let rows: [HistoryPlateRow]
    let snapshot: ZoneProcessSnapshot
    let figures: HistoryFigures
    let assembly: HistoryAssembly?
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    let onClose: @Sendable () -> Void

    var body: some SwiftalView {
        let size = HistoryTopProcessPlate.size, processes = HistoryDetailBottomPlate.processes(zone, in: snapshot)
        return L10n.withLocale(language.rawValue) {
            let title = HistoryDetailBottomPlate.title(zone, in: snapshot)
            return ZStack(alignment: .topLeading) {
                HistoryPlateView(rows: rows, cover: HistoryPlateCover(title: title, isDown: true, isFocused: focusedID == HistoryDetailBottomPlate.stowID),
                                 figures: figures, options: options, assembly: assembly)
                place(HistoryTopProcessPlate.rowRect(0)) {
                    $0.accessibility(identifier: HistoryDetailBottomPlate.markerID(zone: zone, phase: .open), label: "\(rows[0].tag) · \(title)", role: .group)
                }
                ForEach(0..<HistoryDetailBottomPlate.rowCount, id: \.self) { index in
                    let row = index < processes.count ? "\(processes[index].name), \(HistoryTopProcessPlate.spokenValue(processes[index], zone: zone))" : L10n.text("metric.unavailable")
                    place(HistoryDetailBottomPlate.rowRect(index)) {
                        $0.accessibility(identifier: HistoryDetailBottomPlate.rowID(index), label: "\(index + 1). \(row)", role: .staticText)
                    }
                }
                place(HistoryPlateCover.latchFrame) {
                    $0.onTap(onClose)
                        .focusable(id: HistoryDetailBottomPlate.stowID, action: onClose)
                        .cursor(.pointingHand)
                        .accessibility(identifier: HistoryDetailBottomPlate.stowID, label: L10n.text("bay.stowLabel"), role: .button)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func place<Control: SwiftalView>(_ rect: Rect2D, _ control: (AnySwiftalView) -> Control) -> some SwiftalView {
        control(AnySwiftalView(Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }.frame(width: rect.width, height: rect.height)))
            .padding(EdgeInsets(top: rect.y, leading: rect.x))
    }
}
