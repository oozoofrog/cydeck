import CydeckCore
import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry

/// Shared geometry and GPU mechanical louver kinematics for DEM's transforming `240 × 143 pt` bottom plate
/// docked at `HistoryTopProcessPlate.dockTop` (`y = 265 pt`), strictly below the always-uncovered watch board.
/// Uses the exact same 6-row grid (`slot 0..5`, `230 × 20 pt`, `2.2 pt` gap) as `HistoryTopProcessPlate`:
/// - Slot `0`: Header cartridge (`[ZONE]` nameplate + recessed enameled title + `[STOW]` brass latch).
/// - Slots `1...5`: Top-5 ranked mechanical process cartridges (rank tag + 12-cell split-flap + vernier + drum).
enum HistoryDetailBottomPlate {
    static let viewportID = "history.bottom.detail"
    static let rowLayerPrefix = "history.bottom.row."
    static let width: Float = HistoryTopProcessPlate.width   // 240 pt
    static let height: Float = HistoryTopProcessPlate.height // 143 pt
    static let dockTop: Float = HistoryTopProcessPlate.dockTop // 265 pt

    static let padX: Float = HistoryTopProcessPlate.padX         // 5.0 pt
    static let padY: Float = HistoryTopProcessPlate.padY         // 6.0 pt
    static let slotCount: Int = 6
    static let rowCount: Int = 5
    static let rowHeight: Float = HistoryTopProcessPlate.cellHeight // 20.0 pt
    static let rowGap: Float = HistoryTopProcessPlate.rowGap        // 2.2 pt
    static let cellWidth: Float = HistoryTopProcessPlate.cellWidth  // 230.0 pt

    static let unfoldDuration: Float = 0.36
    static let foldDuration: Float = 0.26
    static let swapDuration: Float = 0.16
    /// Horizontal brass axle louver turn angle when stowed/swapping (strictly `scale == .one`, `opacity == 1`).
    static let stowedPitch: Float = -88 * .pi / 180

    static func rowLayerID(_ slot: Int) -> String {
        rowLayerPrefix + "\(slot)"
    }

    static func slotRect(_ slot: Int) -> Rect2D {
        Rect2D(
            x: padX,
            y: padY + Float(slot) * (rowHeight + rowGap),
            width: cellWidth,
            height: rowHeight
        )
    }

    static var headerRect: Rect2D { slotRect(0) }

    static var stowRect: Rect2D {
        let h = headerRect
        let w: Float = 46.0
        return Rect2D(x: h.maxX - 3.0 - w, y: h.y + 2.5, width: w, height: h.height - 5.0)
    }

    static func rowRect(_ index: Int) -> Rect2D {
        slotRect(index + 1)
    }

    static func rowTransform(slot: Int, open: Bool) -> Transform3D {
        let anchor = SIMD3<Float>(0.5, slotRect(slot).midY / height, 0)
        guard !open else { return Transform3D(anchor: anchor) }
        return Transform3D(
            translation: SIMD3(0, 0, -2.0),
            rotationEuler: SIMD3(stowedPitch, 0, 0),
            anchor: anchor,
            depthBrightness: 0.72
        )
    }

    static func unfoldWindow(slot: Int) -> HistoryProcessBayGeometry.StageWindow {
        .init(start: Float(slot) * 0.026, duration: 0.22, curve: .easeOut)
    }

    static func foldWindow(slot: Int, compressed: Bool) -> HistoryProcessBayGeometry.StageWindow {
        let reverse = Float((slotCount - 1) - slot)
        let scale: Float = compressed ? (swapDuration / foldDuration) : 1.0
        return .init(start: reverse * 0.018 * scale, duration: 0.16 * scale, curve: .easeInOut)
    }

    struct CartridgeEntry: Sendable {
        var tag: String
        var label: String?
        var reading: String
        var fraction: Float?
        var hot: Bool = false
        var active: Bool = false
        var spoken: String
    }

    /// Draws Slot 0: full-width cast-iron header cartridge matching `HistoryTopProcessPlate` row geometry
    /// (`[ZONE TAG] [STAMPED TITLE PLAQUE] [STOW LATCH]`).
    static func drawHeader(_ out: inout PrimitiveEmitter, tag: String, subtitle: String,
                           stowFocused: Bool, contrast: Bool, lowPower: Bool) {
        let h = headerRect
        HistoryTopProcessPlate.drawCartridgeShell(&out, rect: h, isFocused: false, isActive: true, contrast: contrast)

        let tagRect = Rect2D(x: h.x + 3.0, y: h.y + 3.0, width: 28.0, height: h.height - 6.0)
        F.nameplate(&out, tag, tagRect, alignment: .center,
                    metal: F.amber, contrast: contrast, shadows: !lowPower)

        let stow = stowRect
        let midX = tagRect.maxX + 3.0
        let midW = max(24.0, stow.x - 3.0 - midX)
        let titleRect = Rect2D(x: midX, y: h.y + 2.8, width: midW, height: h.height - 5.6)
        out.chamferRect(titleRect.expanded(0.4), cut: 1.4, fill: F.rivetShadow)
        out.chamferRect(titleRect, cut: 1.2, fill: contrast ? F.rivetShadow : F.sootCharcoal,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.65,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.28))
        if !contrast {
            for rx in [titleRect.x + 2.6, titleRect.maxX - 2.6] {
                F.rivet(&out, at: Point2D(x: rx, y: titleRect.midY), radius: 0.7, cap: F.brass)
            }
        }
        let textRect = Rect2D(x: titleRect.x + 5.0, y: titleRect.y + 0.8,
                              width: max(10.0, titleRect.width - 10.0), height: titleRect.height - 1.6)
        out.fitted(subtitle, textRect, F.labelFont(7.2, weight: .semibold),
                   contrast ? F.ivory : F.parchment, alignment: .center)

        let stowRim = stowFocused ? F.verdigrisBright : (contrast ? F.ivory : F.brass)
        F.nameplate(&out, L10n.text("bay.stow"), stow, alignment: .center,
                    metal: stowRim, contrast: contrast, shadows: !lowPower)
    }

    /// Draws one full-width (`230 × 20 pt`) pure-mechanical horological cartridge in Slots `1...5`:
    /// left brass escutcheon tag + 12-cell split-flap character bank + vernier slide-scale gauge + drum counter.
    static func drawEntry(_ out: inout PrimitiveEmitter, _ entry: CartridgeEntry, index: Int,
                          contrast: Bool, lowPower: Bool) {
        let rect = rowRect(index)
        HistoryTopProcessPlate.drawCartridgeShell(&out, rect: rect, isFocused: false,
                                                  isActive: entry.active, contrast: contrast)

        let tagBox = Rect2D(x: rect.x + 3.0, y: rect.y + 3.0, width: 24.0, height: rect.height - 6.0)
        F.nameplate(&out, entry.tag, tagBox, alignment: .center,
                    metal: entry.hot ? F.rustBright : (entry.active ? F.amber : F.brass),
                    contrast: contrast, shadows: !lowPower)

        let flapBox = Rect2D(x: tagBox.maxX + 2.5, y: rect.y + 3.2, width: 112.0, height: rect.height - 6.4)
        F.splitFlapBank(
            &out,
            text: entry.label,
            in: flapBox,
            cells: HistoryTopProcessPlate.flapCells,
            ink: contrast ? F.ivory : F.parchment,
            rim: entry.hot ? F.rustBright : (entry.active ? F.amber : F.brass),
            contrast: contrast,
            axleCaps: true
        )

        let gaugeBox = Rect2D(x: flapBox.maxX + 2.5, y: rect.y + 5.8, width: 33.0, height: rect.height - 11.6)
        HistoryTopProcessPlate.drawVernierGauge(&out, in: gaugeBox, fraction: entry.fraction,
                                                isActive: entry.active || entry.hot, contrast: contrast)

        let drumX = gaugeBox.maxX + 2.5
        let drumW = max(36.0, rect.maxX - 3.0 - drumX)
        let drumBox = Rect2D(x: drumX, y: rect.y + 3.2, width: drumW, height: rect.height - 6.4)
        let valInk: ColorRGBA = if contrast { F.ivory }
            else if entry.label == nil && entry.reading == "—" { F.parchment.opacity(0.65) }
            else if entry.hot { F.rustBright }
            else if entry.active { F.amber }
            else { F.ivory }
        F.drumCounter(&out, text: entry.reading, in: drumBox, ink: valInk,
                      rim: entry.hot ? F.rustBright : (entry.active ? F.amber : F.brass),
                      contrast: contrast, axleCaps: true)
    }
}

// MARK: - B2 Zone Detail Bottom Panel (Transforming 6-Row Mechanical Register)

/// Transforms DEM's `240 × 143 pt` bottom plate in-place when any B2 zone (`CPU`..`BAT`) is selected,
/// keeping the upper watch movement 100% uncovered and live at all times.
/// Slot `0` carries the active zone header & stow latch; Slots `1...5` display the Top-5 processes on
/// 12-cell split-flap banks, vernier slide-scale gauges, and odometer drum counters.
struct HistoryZoneDetailPlateView: SwiftalView {
    let bay: HistoryBayState
    let readings: CutawayReadings
    let snapshot: ZoneProcessSnapshot
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    let onClose: @Sendable () -> Void

    private var zone: MetricID { bay.zone }

    private func entries() -> [HistoryDetailBottomPlate.CartridgeEntry] {
        let metric = zone.zoneProcessMetric
        let primed = snapshot.isPrimed(for: metric)
        let rows = primed ? snapshot.rows(for: metric) : []
        return (0..<HistoryDetailBottomPlate.rowCount).map { i in
            let rank = "#\(i + 1)"
            if i < rows.count, rows[i].primaryValue > 0 {
                let row = rows[i]
                let reading = HistoryTopProcessPlate.formattedValue(row, zone: zone)
                return .init(
                    tag: rank,
                    label: row.name,
                    reading: reading,
                    fraction: Float(row.fraction),
                    hot: row.fraction >= 0.75,
                    active: i == 0,
                    spoken: "\(i + 1). \(row.name), \(reading)"
                )
            }
            return .init(
                tag: rank,
                label: nil,
                reading: "—",
                fraction: nil,
                hot: false,
                active: false,
                spoken: "\(i + 1). \(L10n.text("metric.unavailable"))"
            )
        }
    }

    var body: some SwiftalView {
        let size = Size2D(width: HistoryDetailBottomPlate.width, height: HistoryDetailBottomPlate.height)
        let contrast = options.increaseContrast
        let lowPower = options.lowPower
        let still = options.still
        let hasBattery = readings.hasBattery
        let stowFocused = focusedID == "history.bay.bottom.stow"
        let markerID = HistoryProcessBayDrive.markerID(zone: zone, phase: bay.phase)

        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true

        return L10n.withLocale(language.rawValue) {
            let tag = HistoryTopProcessPlate.zoneTag(zone, hasBattery: hasBattery)
            let primed = snapshot.isPrimed(for: zone.zoneProcessMetric)
            let subtitle = primed ? L10n.text("bay.topProcesses") : L10n.text("bay.sampling")
            let rows = entries()
            let stowRect = HistoryDetailBottomPlate.stowRect
            let headerRect = HistoryDetailBottomPlate.headerRect

            return ZStack(alignment: .topLeading) {
                if still {
                    Canvas(size: size) { f, out in
                        out.translated(by: f.origin) { local in
                            HistoryTopProcessPlate.drawChassis(&local, size: size, contrast: contrast, lowPower: lowPower)
                            HistoryDetailBottomPlate.drawHeader(&local, tag: tag, subtitle: subtitle,
                                                                stowFocused: stowFocused, contrast: contrast, lowPower: lowPower)
                            for (index, entry) in rows.enumerated() {
                                HistoryDetailBottomPlate.drawEntry(&local, entry, index: index,
                                                                   contrast: contrast, lowPower: lowPower)
                            }
                        }
                    }
                    .frame(width: size.width, height: size.height)
                } else {
                    Viewport3D(id: HistoryDetailBottomPlate.viewportID, camera: camera, depthBuffer: .automatic) {
                        ZStack(alignment: .topLeading) {
                            Canvas(size: size) { f, out in
                                out.translated(by: f.origin) { local in
                                    HistoryTopProcessPlate.drawChassis(&local, size: size, contrast: contrast, lowPower: lowPower)
                                }
                            }
                            .frame(width: size.width, height: size.height)

                            Surface3D(id: HistoryDetailBottomPlate.rowLayerID(0),
                                      transform: HistoryDetailBottomPlate.rowTransform(slot: 0, open: true)) {
                                Canvas(size: size) { f, out in
                                    out.translated(by: f.origin) { local in
                                        HistoryDetailBottomPlate.drawHeader(&local, tag: tag, subtitle: subtitle,
                                                                            stowFocused: stowFocused, contrast: contrast, lowPower: lowPower)
                                    }
                                }
                                .frame(width: size.width, height: size.height)
                            }
                            .frame(width: size.width, height: size.height)

                            ForEach(0..<HistoryDetailBottomPlate.rowCount, id: \.self) { index in
                                Surface3D(id: HistoryDetailBottomPlate.rowLayerID(index + 1),
                                          transform: HistoryDetailBottomPlate.rowTransform(slot: index + 1, open: true)) {
                                    Canvas(size: size) { f, out in
                                        out.translated(by: f.origin) { local in
                                            HistoryDetailBottomPlate.drawEntry(&local, rows[index], index: index,
                                                                               contrast: contrast, lowPower: lowPower)
                                        }
                                    }
                                    .frame(width: size.width, height: size.height)
                                }
                                .frame(width: size.width, height: size.height)
                            }
                        }
                        .frame(width: size.width, height: size.height)
                    }
                    .frame(width: size.width, height: size.height)
                }

                // Phase marker for GPU louver drive (`HistoryProcessBayDrive`).
                Canvas(size: Size2D(width: headerRect.width, height: headerRect.height)) { _, _ in }
                    .frame(width: headerRect.width, height: headerRect.height)
                    .accessibility(identifier: markerID, label: "\(tag) · \(subtitle)", role: .group)
                    .padding(EdgeInsets(top: headerRect.y, leading: headerRect.x))

                ForEach(0..<HistoryDetailBottomPlate.rowCount, id: \.self) { index in
                    let rect = HistoryDetailBottomPlate.rowRect(index)
                    Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }
                        .frame(width: rect.width, height: rect.height)
                        .accessibility(identifier: "history.bay.bottom.row.\(index)", label: rows[index].spoken, role: .staticText)
                        .padding(EdgeInsets(top: rect.y, leading: rect.x))
                }

                Canvas(size: Size2D(width: stowRect.width, height: stowRect.height)) { _, _ in }
                    .frame(width: stowRect.width, height: stowRect.height)
                    .onTap(onClose)
                    .focusable(id: "history.bay.bottom.stow", action: onClose)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "history.bay.bottom.stow", label: L10n.text("bay.stowLabel"), role: .button)
                    .padding(EdgeInsets(top: stowRect.y, leading: stowRect.x))
            }
            .frame(width: size.width, height: size.height)
        }
    }
}
