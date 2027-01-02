import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// 6-zone mechanical "Top Load Index Plate" (기계식 주부하 색인판) docked beneath DEM's 6 o'Clock PTO output boss.
/// Displays the #1 highest-load process for every hardware zone (`CPU`, `GPU`, `MEM`, `SSD`, `NET`, `BAT`/`PWR`)
/// as 6 full-width (`230 × 20 pt`) cast-iron horological cartridges (`1 × 6` stack, `240 × 143 pt`).
/// Zero disembodied text or digital UI — every single character and digit lives on a physical mechanism:
/// - Zone designation: chiseled cast-brass riveted nameplate (`F.nameplate`),
/// - Process name: 12-cell Mechanical Split-Flap Character Bank on a horizontal steel axle (`F.splitFlapBank`),
/// - Load fraction: recessed blued-steel Mechanical Vernier Slide-Scale Gauge,
/// - Reading & unit: Multi-Wheel Mechanical Odometer Drum Register with dedicated unit drum (`F.drumCounter`).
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

    /// Fixed 1-column × 6-row full-width horological cartridge layout matching DEM's 6 B2 zones.
    static let zones: [MetricID] = [.cpu, .gpu, .memory, .disk, .network, .battery]

    static func cellRect(for zone: MetricID) -> Rect2D {
        let row = zones.firstIndex(of: zone) ?? 0
        return Rect2D(
            x: padX,
            y: padY + Float(row) * (cellHeight + rowGap),
            width: cellWidth,
            height: cellHeight
        )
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
            return row.isSocketFallback ? "\(Int(row.primaryValue.rounded()))s" : compactRate(row.primaryValue)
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

    static func spokenLabel(zone: MetricID, row: ZoneProcessRow?, hasBattery: Bool) -> String {
        let tag = zoneTag(zone, hasBattery: hasBattery)
        guard let row else { return "\(tag), —" }
        return "\(tag), \(row.name), \(formattedValue(row, zone: zone))"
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
        out.roundedRect(slot.expanded(0.4), fill: F.rivetShadow, cornerRadius: 1.2)
        out.roundedRect(slot, fill: F.rivetShadow, cornerRadius: 1.0,
                        border: contrast ? F.ivory.opacity(0.75) : F.brassDark, borderWidth: 0.5)

        let rodLeft = slot.x + 2.2
        let rodRight = slot.maxX - 2.2
        let rodSpan = max(4.0, rodRight - rodLeft)
        let rodY = slot.midY + 0.5

        for step in 0...4 {
            let tx = rodLeft + rodSpan * Float(step) / 4.0
            let major = step == 0 || step == 2 || step == 4
            out.line(from: Point2D(x: tx, y: slot.y + 0.6),
                     to: Point2D(x: tx, y: slot.y + (major ? 2.6 : 1.8)),
                     color: contrast ? F.ivory.opacity(0.8) : F.brass.opacity(major ? 0.85 : 0.5),
                     width: 0.5, glow: 0)
        }

        out.line(from: Point2D(x: rodLeft, y: rodY), to: Point2D(x: rodRight, y: rodY),
                 color: contrast ? F.ivory.opacity(0.45) : HistoryMovement.blued, width: 0.95, glow: 0)
        for bx in [rodLeft - 0.9, rodRight + 0.9] {
            let bushing = Rect2D(x: bx - 0.75, y: slot.y + 1.0, width: 1.5, height: slot.height - 2.0)
            out.roundedRect(bushing, fill: contrast ? F.ivory : F.brassDark, cornerRadius: 0.3)
        }

        guard let raw = fraction else {
            let stop = Rect2D(x: rodLeft, y: rodY - 1.7, width: 2.4, height: 3.4)
            out.roundedRect(stop, fill: contrast ? F.ivory.opacity(0.6) : F.castIron, cornerRadius: 0.4,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.45)
            return
        }

        let clamped = min(1, max(0, raw))
        let carriageX = rodLeft + 1.8 + clamped * max(0, rodSpan - 3.6)
        let metal: ColorRGBA = if contrast { F.ivory }
            else if isActive || clamped >= 0.75 { F.amberWarm }
            else { F.copper }

        let fillW = max(1.6, carriageX - rodLeft)
        let sleeve = Rect2D(x: rodLeft, y: rodY - 1.15, width: fillW, height: 2.3)
        if contrast {
            out.roundedRect(sleeve, fill: F.ivory, cornerRadius: 0.45)
        } else {
            F.barrel(&out, sleeve, metal, cornerRadius: 0.45)
        }

        let collar = Rect2D(x: carriageX - 1.7, y: slot.y + 0.8, width: 3.4, height: slot.height - 1.6)
        out.roundedRect(collar.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
        out.roundedRect(collar, fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.45,
                        border: contrast ? F.rivetShadow : F.brassDark, borderWidth: 0.4,
                        gradient: contrast ? nil : F.lit(F.brassBright, 0.35, 0.35))
        out.circle(.disk(Point2D(x: carriageX, y: rodY), 0.7), fill: F.rivetShadow)
    }
}

struct HistoryTopProcessPlateView: SwiftalView {
    let readings: CutawayReadings
    let snapshot: ZoneProcessSnapshot
    let activeZone: MetricID?
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    let onSelectZone: @Sendable (MetricID) -> Void

    var body: some SwiftalView {
        let size = Size2D(width: HistoryTopProcessPlate.width, height: HistoryTopProcessPlate.height)
        let contrast = options.increaseContrast
        let lowPower = options.lowPower
        let hasBattery = readings.hasBattery
        return L10n.withLocale(language.rawValue) {
            ZStack(alignment: .topLeading) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        HistoryTopProcessPlate.drawChassis(&local, size: size, contrast: contrast, lowPower: lowPower)
                        for zone in HistoryTopProcessPlate.zones {
                            drawCartridge(&local, zone: zone, hasBattery: hasBattery, contrast: contrast, lowPower: lowPower)
                        }
                    }
                }
                .frame(width: size.width, height: size.height)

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
                        .accessibility(identifier: id, label: label, help: L10n.text("bay.tileHelp"),
                                       role: .button, isSelected: activeZone == zone)
                        .padding(EdgeInsets(top: rect.y, leading: rect.x))
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    // MARK: - Full-Width Horological Zone Cartridge

    private func drawCartridge(_ out: inout PrimitiveEmitter, zone: MetricID,
                               hasBattery: Bool, contrast: Bool, lowPower: Bool) {
        let rect = HistoryTopProcessPlate.cellRect(for: zone)
        let row = HistoryTopProcessPlate.leader(for: zone, in: snapshot)
        let isFocused = focusedID == HistoryTopProcessPlate.accessibilityID(for: zone)
        let isActive = activeZone == zone

        // 1. Beveled cast-iron cartridge housing.
        HistoryTopProcessPlate.drawCartridgeShell(&out, rect: rect, isFocused: isFocused, isActive: isActive, contrast: contrast)

        // 2. Left stamped engraved brass zone escutcheon (`CPU`, `GPU`, `MEM`, `SSD`, `NET`, `BAT`/`PWR`).
        let tag = HistoryTopProcessPlate.zoneTag(zone, hasBattery: hasBattery)
        let tagBox = Rect2D(x: rect.x + 3.0, y: rect.y + 3.0, width: 24.0, height: rect.height - 6.0)
        F.nameplate(&out, tag, tagBox, alignment: .center,
                    metal: isActive ? F.amber : F.brass, contrast: contrast, shadows: !lowPower)

        // 3. Center-Left 12-Cell Mechanical Split-Flap Character Bank (every letter on its own hinged flap!).
        let flapBox = Rect2D(x: tagBox.maxX + 2.5, y: rect.y + 3.2, width: 112.0, height: rect.height - 6.4)
        F.splitFlapBank(
            &out,
            text: row?.name,
            in: flapBox,
            cells: HistoryTopProcessPlate.flapCells,
            ink: contrast ? F.ivory : F.parchment,
            rim: isActive ? F.amber : F.brass,
            contrast: contrast,
            axleCaps: true
        )

        // 4. Center-Right Mechanical Vernier Slide-Scale Load Gauge (blued-steel shaft + brass carriage).
        let gaugeBox = Rect2D(x: flapBox.maxX + 2.5, y: rect.y + 5.8, width: 33.0, height: rect.height - 11.6)
        HistoryTopProcessPlate.drawVernierGauge(&out, in: gaugeBox, fraction: row.map { Float($0.fraction) },
                                                isActive: isActive, contrast: contrast)

        // 5. Right Multi-Wheel Mechanical Odometer Drum Register (digit wheels + brass bulkhead + unit drum).
        let drumX = gaugeBox.maxX + 2.5
        let drumW = max(36.0, rect.maxX - 3.0 - drumX)
        let drumBox = Rect2D(x: drumX, y: rect.y + 3.2, width: drumW, height: rect.height - 6.4)
        let valText = row.map { HistoryTopProcessPlate.formattedValue($0, zone: zone) } ?? "—"
        let hot = (row?.fraction ?? 0) >= 0.75
        let valInk: ColorRGBA = if contrast { F.ivory }
            else if row == nil { F.parchment.opacity(0.65) }
            else if hot { F.amber }
            else { F.ivory }
        F.drumCounter(&out, text: valText, in: drumBox, ink: valInk,
                      rim: isActive ? F.amber : F.brass, contrast: contrast, axleCaps: true)
    }
}
