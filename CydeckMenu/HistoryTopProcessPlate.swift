import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// 6-zone mechanical "Top Load Index Plate" (기계식 주부하 색인판) docked beneath DEM's 6 o'Clock PTO output boss.
/// Displays the #1 highest-load process for every hardware zone (`CPU`, `GPU`, `MEM`, `SSD`, `NET`, `BAT`/`PWR`)
/// as 6 full-width (`230 × 20 pt`) cast-iron horological cartridges (`1 × 6` stack, `240 × 143 pt`).
/// Zero disembodied text or digital UI — every single character and digit lives on a physical mechanism:
/// - Zone designation: chiseled cast-brass riveted nameplate (`F.nameplate`),
/// - Process name: 12-cell Mechanical Split-Flap Character Bank on a horizontal steel axle (`HistoryFlapBank`),
/// - Load fraction: recessed blued-steel Mechanical Vernier Slide-Scale Gauge,
/// - Reading & unit: Multi-Wheel Mechanical Odometer Drum Register with dedicated unit drum (`HistoryDrumCounter`).
/// A new name lets the flaps fall, a new reading turns the drums and slides the gauge (`HistoryPlateDrive`).
enum HistoryTopProcessPlate {
    static let width: Float = HistoryPlinth.bayWidth // 240 pt
    static let height: Float = 143
    /// Top Y in panel coordinates strictly below `HistoryBoardView` (`16 + 248 + 1 = 265 pt`, zero overlap).
    static let dockTop: Float = HistoryPlinth.boardTop + HistoryBoard.size.height + 1.0
    static let bottomMargin: Float = 10
    /// Closed DEM panel height including the 6-zone mechanical Top-Load Index Plate (`265 + 143 + 10 = 418 pt`).
    static let panelHeight: CGFloat = CGFloat(dockTop + height + bottomMargin)

    static let padX: Float = 5.0
    static let padY: Float = 6.0
    static let rowGap: Float = 2.2
    static let cellWidth: Float = width - 2 * padX // 230 pt
    static let cellHeight: Float = 20.0            // 6 * 20 + 5 * 2.2 + 12 = 143 pt
    static let flapCells: Int = 12
    static var size: Size2D { Size2D(width: width, height: height) }

    /// Fixed 1-column × 6-row full-width horological cartridge layout matching DEM's 6 B2 zones.
    static let zones: [MetricID] = [.cpu, .gpu, .memory, .disk, .network, .battery]

    static func cellRect(for zone: MetricID) -> Rect2D { rowRect(zones.firstIndex(of: zone) ?? 0) }

    static func rowRect(_ index: Int) -> Rect2D {
        Rect2D(x: padX, y: padY + Float(index) * (cellHeight + rowGap), width: cellWidth, height: cellHeight)
    }

    /// The process with the highest load in every zone.
    static func rows(_ snapshot: ZoneProcessSnapshot, hasBattery: Bool, focusedID: String? = nil) -> [HistoryPlateRow] {
        zones.map { zone in
            let process = leader(for: zone, in: snapshot)
            return HistoryPlateRow(tag: zoneTag(zone, hasBattery: hasBattery), name: process?.name,
                                   reading: process.map { formattedValue($0, zone: zone) } ?? "—", value: process?.primaryValue ?? 0,
                                   fraction: process.map { Float($0.fraction) },
                                   ink: process.map { $0.fraction >= 0.75 ? F.amber : F.ivory } ?? F.parchment.opacity(0.65),
                                   isFocused: focusedID == accessibilityID(for: zone))
        }
    }

    static func accessibilityID(for zone: MetricID) -> String {
        "history.top." + zone.rawValue
    }

    static func zoneTag(_ zone: MetricID, hasBattery: Bool) -> String {
        switch zone {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .disk: "SSD"
        case .network: "NET"
        case .battery: hasBattery ? "BAT" : "PWR"
        }
    }

    /// Picks the #1 active process for `zone` when primed and non-zero. Returns nil when idle or unprimed.
    static func leader(for zone: MetricID, in snapshot: ZoneProcessSnapshot) -> ZoneProcessRow? {
        let metric = zone.zoneProcessMetric
        guard snapshot.isPrimed(for: metric) else { return nil }
        guard let first = snapshot.rows(for: metric).first, first.primaryValue > 0 else { return nil }
        if zone == .battery, first.primaryValue < 0.05 { return nil }
        return first
    }

    /// Compact mechanical odometer drum figure fitting cleanly inside the multi-wheel drum register.
    static func formattedValue(_ row: ZoneProcessRow, zone: MetricID) -> String {
        switch zone {
        case .cpu, .gpu:
            if row.primaryValue >= 10 { return String(format: "%.0f%%", row.primaryValue) }
            return String(format: "%.1f%%", row.primaryValue)
        case .memory:
            return compactBytes(row.primaryValue)
        case .disk:
            return compactRate(row.primaryValue)
        case .network:
            guard row.isSocketFallback else { return compactRate(row.primaryValue) }
            let count = row.primaryValue.rounded()
            return count < 10_000 ? String(format: "%.0fs", count) : String(format: "%.0fKs", count / 1000)
        case .battery:
            return row.primaryValue >= 10
                ? String(format: "%.0fW", row.primaryValue)
                : String(format: "%.1fW", row.primaryValue)
        }
    }

    static func compactBytes(_ bytes: Double) -> String {
        let v = max(0, bytes)
        let gib = 1024.0 * 1024 * 1024
        let mib = 1024.0 * 1024
        let kib = 1024.0
        if v >= gib {
            let g = v / gib
            return g >= 10 ? String(format: "%.0fG", g) : String(format: "%.1fG", g)
        }
        if v >= mib {
            let m = v / mib
            return String(format: "%.0fM", max(1, m))
        }
        return String(format: "%.0fK", max(1, v / kib))
    }

    static func compactRate(_ bytesPerSecond: Double) -> String {
        let v = max(0, bytesPerSecond)
        let gib = 1024.0 * 1024 * 1024
        let mib = 1024.0 * 1024
        let kib = 1024.0
        if v >= gib {
            let g = v / gib
            return g >= 10 ? String(format: "%.0fG/s", g) : String(format: "%.1fG/s", g)
        }
        if v >= mib {
            let m = v / mib
            return m >= 10 ? String(format: "%.0fM/s", m) : String(format: "%.1fM/s", m)
        }
        if v >= kib {
            return String(format: "%.0fK/s", v / kib)
        }
        return String(format: "%.0fB/s", v)
    }

    /// The reading with all its digits. The drum has room for four.
    static func spokenValue(_ row: ZoneProcessRow, zone: MetricID) -> String {
        row.isSocketFallback && zone == .network ? String(format: "%.0fs", row.primaryValue) : formattedValue(row, zone: zone)
    }

    static func spokenLabel(zone: MetricID, row: ZoneProcessRow?, hasBattery: Bool) -> String {
        let tag = zoneTag(zone, hasBattery: hasBattery)
        guard let row else { return "\(tag), —" }
        return "\(tag), \(row.name), \(spokenValue(row, zone: zone))"
    }

    // MARK: - Shared Cast-Iron Horological Escutcheon Chassis & Vernier Gauge

    static func drawChassis(_ out: inout PrimitiveEmitter, size: Size2D, contrast: Bool, lowPower: Bool) {
        let frame = Rect2D(x: 0, y: 0, width: size.width, height: size.height)
        if !contrast && !lowPower {
            F.cast(&out, frame, cornerRadius: 4.0, height: 1.6, 0.55)
        }
        out.chamferRect(frame.expanded(0.75), cut: 4.5, fill: F.rivetShadow)
        out.chamferRect(frame, cut: 4.0, fill: contrast ? F.rivetShadow : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 1.0,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.28, 0.52))
        let cavity = frame.expanded(-2.4)
        out.chamferRect(cavity, cut: 2.8, fill: F.rivetShadow,
                        border: contrast ? F.ivory.opacity(0.65) : F.brassDark, borderWidth: 0.7,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.22))

        if !contrast {
            out.line(from: Point2D(x: frame.x + 6.0, y: frame.y + 0.5),
                     to: Point2D(x: frame.maxX - 6.0, y: frame.y + 0.5),
                     color: F.brassBright.opacity(0.65), width: 0.75, glow: 0)
            for (sx, sy, slot) in [(Float(3.4), Float(3.4), Float(0.5)),
                                   (size.width - 3.4, Float(3.4), Float(2.1)),
                                   (Float(3.4), size.height - 3.4, Float(1.3)),
                                   (size.width - 3.4, size.height - 3.4, Float(0.2))] {
                F.screw(&out, at: Point2D(x: sx, y: sy), slot: slot)
            }
            for sx in [Float(2.4), size.width - 2.4] {
                F.rivet(&out, at: Point2D(x: sx, y: size.height * 0.5), radius: 0.9, cap: F.brass)
            }
        }

        // Top 12 o'clock machined brass PTO coupling bridge + central ruby chaton jewel.
        let spineX = size.width * 0.5
        let yoke = Rect2D(x: spineX - 11.0, y: 0.3, width: 22.0, height: 3.6)
        out.chamferRect(yoke.expanded(0.45), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(yoke, cut: 0.7, fill: contrast ? F.ivory : F.brass,
                        border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.55,
                        gradient: contrast ? nil : F.lit(F.brass, 0.38, 0.35))
        if !contrast {
            F.rivet(&out, at: Point2D(x: yoke.x + 3.2, y: yoke.midY), radius: 0.8, cap: F.copper)
            F.rivet(&out, at: Point2D(x: yoke.maxX - 3.2, y: yoke.midY), radius: 0.8, cap: F.copper)
            F.jewel(&out, at: Point2D(x: spineX, y: yoke.midY), radius: 1.3)
        }
    }

    static func drawCartridgeShell(_ out: inout PrimitiveEmitter, rect: Rect2D,
                                   isFocused: Bool, isActive: Bool, contrast: Bool) {
        let rim: ColorRGBA = if isFocused { F.verdigrisBright }
            else if isActive { contrast ? F.ivory : F.amber }
            else { contrast ? F.ivory : F.brassDark }
        let borderWidth: Float = isFocused ? 1.25 : (isActive ? 0.95 : 0.7)

        out.chamferRect(rect.expanded(0.45), cut: 2.0, fill: F.rivetShadow)
        out.chamferRect(rect, cut: 1.7, fill: contrast ? F.rivetShadow : F.castIron,
                        border: rim, borderWidth: borderWidth,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.22, 0.48))
        let well = rect.expanded(-1.2)
        out.chamferRect(well, cut: 1.1, fill: F.rivetShadow,
                        border: contrast ? F.ivory.opacity(0.35) : F.sootCharcoal, borderWidth: 0.45,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.26))
        if !contrast {
            out.line(from: Point2D(x: rect.x + 2.2, y: rect.y + 0.4),
                     to: Point2D(x: rect.maxX - 2.2, y: rect.y + 0.4),
                     color: (isActive ? F.amber : F.brassBright).opacity(0.5), width: 0.45, glow: 0)
        }
    }

    /// Miniature horological vernier slide-scale gauge: recessed iron slot, blued-steel guide shaft, 5 engraved brass
    /// scale graduations, turned metal drive sleeve, and machined brass vernier collar seated at `fraction`.
    static func drawVernierGauge(_ out: inout PrimitiveEmitter, in slot: Rect2D,
                                 fraction: Float?, isActive: Bool, contrast: Bool) {
        drawVernierScale(&out, in: slot, contrast: contrast)
        guard let fraction else {
            let rod = vernierRod(slot)
            out.roundedRect(Rect2D(x: rod.start.x, y: rod.start.y - 1.7, width: 2.4, height: 3.4),
                            fill: contrast ? F.ivory.opacity(0.6) : F.castIron, cornerRadius: 0.4,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.45)
            return
        }
        let slide = vernierSlide(in: slot, fraction: fraction)
        drawVernierSleeve(&out, in: slot, fraction: fraction, share: slide.share, isActive: isActive, contrast: contrast)
        out.translated(by: Point2D(x: slide.travel, y: 0)) { drawVernierCollar(&$0, in: slot, contrast: contrast) }
    }

    /// The shaft of the gauge, and how far its collar can go.
    private static func vernierRod(_ slot: Rect2D) -> (start: Point2D, length: Float, reach: Float) {
        let length = max(4.0, slot.width - 4.4)
        return (Point2D(x: slot.x + 2.2, y: slot.midY + 0.5), length, 1.8 + max(0, length - 3.6))
    }

    /// Where a reading puts the slide: the end of the shaft that it starts at, the way of the collar from there, and the
    /// share of its full length that the sleeve has.
    static func vernierSlide(in slot: Rect2D, fraction: Float) -> (start: Point2D, travel: Float, share: Float) {
        let rod = vernierRod(slot), travel = 1.8 + min(1, max(0, fraction)) * (rod.reach - 1.8)
        return (rod.start, travel, travel / rod.reach)
    }

    /// The parts of the gauge that never move.
    static func drawVernierScale(_ out: inout PrimitiveEmitter, in slot: Rect2D, contrast: Bool) {
        out.roundedRect(slot.expanded(0.4), fill: F.rivetShadow, cornerRadius: 1.2)
        out.roundedRect(slot, fill: F.rivetShadow, cornerRadius: 1.0,
                        border: contrast ? F.ivory.opacity(0.75) : F.brassDark, borderWidth: 0.5)
        let rod = vernierRod(slot), end = rod.start.x + rod.length
        for step in 0...4 {
            let x = rod.start.x + rod.length * Float(step) / 4, major = step.isMultiple(of: 2)
            out.line(from: Point2D(x: x, y: slot.y + 0.6), to: Point2D(x: x, y: slot.y + (major ? 2.6 : 1.8)),
                     color: contrast ? F.ivory.opacity(0.8) : F.brass.opacity(major ? 0.85 : 0.5), width: 0.5, glow: 0)
        }
        out.line(from: rod.start, to: Point2D(x: end, y: rod.start.y),
                 color: contrast ? F.ivory.opacity(0.45) : HistoryMovement.blued, width: 0.95, glow: 0)
        for x in [rod.start.x - 0.9, end + 0.9] {
            out.roundedRect(Rect2D(x: x - 0.75, y: slot.y + 1.0, width: 1.5, height: slot.height - 2.0),
                            fill: contrast ? F.ivory : F.brassDark, cornerRadius: 0.3)
        }
    }

    /// The turned sleeve between the start of the shaft and the collar. A layer that slides draws it at its full length.
    static func drawVernierSleeve(_ out: inout PrimitiveEmitter, in slot: Rect2D, fraction: Float, share: Float = 1, isActive: Bool, contrast: Bool) {
        let rod = vernierRod(slot), sleeve = Rect2D(x: rod.start.x, y: rod.start.y - 1.15, width: rod.reach * share, height: 2.3)
        if contrast {
            out.roundedRect(sleeve, fill: F.ivory, cornerRadius: 0.45)
        } else {
            F.barrel(&out, sleeve, isActive || fraction >= 0.75 ? F.amberWarm : F.copper, cornerRadius: 0.45)
        }
    }

    /// The collar at the start of the shaft.
    static func drawVernierCollar(_ out: inout PrimitiveEmitter, in slot: Rect2D, contrast: Bool) {
        let start = vernierRod(slot).start
        let collar = Rect2D(x: start.x - 1.7, y: slot.y + 0.8, width: 3.4, height: slot.height - 1.6)
        out.roundedRect(collar.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
        out.roundedRect(collar, fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.45,
                        border: contrast ? F.rivetShadow : F.brassDark, borderWidth: 0.4,
                        gradient: contrast ? nil : F.lit(F.brassBright, 0.35, 0.35))
        out.circle(.disk(start, 0.7), fill: F.rivetShadow)
    }
}

/// The plate at rest: the process with the highest load in each zone. A row opens its zone.
struct HistoryTopProcessPlateView: SwiftalView {
    let readings: CutawayReadings
    let rows: [HistoryPlateRow]
    let snapshot: ZoneProcessSnapshot
    let figures: HistoryFigures
    let assembly: HistoryAssembly?
    let options: DisplayOptions
    let language: L10n.Language
    let onSelectZone: @Sendable (MetricID) -> Void

    var body: some SwiftalView {
        let size = HistoryTopProcessPlate.size, hasBattery = readings.hasBattery
        return L10n.withLocale(language.rawValue) {
            ZStack(alignment: .topLeading) {
                HistoryPlateView(rows: rows, cover: HistoryPlateCover(), figures: figures, options: options, assembly: assembly)
                ForEach(HistoryTopProcessPlate.zones, id: \.self) { zone in
                    let rect = HistoryTopProcessPlate.cellRect(for: zone)
                    let id = HistoryTopProcessPlate.accessibilityID(for: zone)
                    let row = HistoryTopProcessPlate.leader(for: zone, in: snapshot)
                    let label = HistoryTopProcessPlate.spokenLabel(zone: zone, row: row, hasBattery: hasBattery)
                    Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }
                        .frame(width: rect.width, height: rect.height)
                        .onTap { onSelectZone(zone) }
                        .focusable(id: id, action: { onSelectZone(zone) })
                        .cursor(.pointingHand)
                        .accessibility(identifier: id, label: label, help: L10n.text("bay.tileHelp"), role: .button)
                        .padding(EdgeInsets(top: rect.y, leading: rect.x))
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }
}
