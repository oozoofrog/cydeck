import CydeckCore
import Foundation
import Swiftal
import simd

/// Renders the six bespoke per-zone mechanical process instruments inside each unfolded DEM bay row,
/// plus the riveted nameplate leaf, fixed numeric register leaf, master header, and coupling linkage.
/// Strictly obeys `DEUS_EX_MACHINA.md` §4.3–4.6: every zone uses its own domain mechanism, high-contrast
/// (`>= 4.5:1`) engraved plates, left-top key light, and zero motion when `still == true`.
enum HistoryProcessBayMechanisms {
    private typealias F = HistoryFoundry

    // MARK: - Formatting & Labels

    static func zoneTitle(_ zone: MetricID, hasBattery: Bool) -> String {
        switch zone {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .disk: "SSD"
        case .network: "NET"
        case .battery: hasBattery ? "BAT" : "PWR"
        }
    }

    static func mechanismSubtitle(_ zone: MetricID, hasBattery: Bool) -> String {
        switch zone {
        case .cpu: L10n.text("bay.mech.cpu")
        case .gpu: L10n.text("bay.mech.gpu")
        case .memory: L10n.text("bay.mech.memory")
        case .disk: L10n.text("bay.mech.disk")
        case .network: L10n.text("bay.mech.network")
        case .battery: L10n.text(hasBattery ? "bay.mech.battery" : "bay.mech.power")
        }
    }

    static func formattedReading(_ row: ZoneProcessRow, for zone: MetricID) -> String {
        switch zone {
        case .cpu, .gpu:
            return row.primaryValue >= 100
                ? String(format: "%.0f%%", row.primaryValue)
                : String(format: "%.1f%%", row.primaryValue)
        case .memory:
            return Format.bytes(UInt64(max(0, row.primaryValue)))
        case .disk:
            return compactRate(row.primaryValue)
        case .network:
            if row.isSocketFallback {
                return "\(Int(row.primaryValue.rounded())) \(L10n.text("bay.socketsUnit"))"
            }
            return compactRate(row.primaryValue)
        case .battery:
            if row.primaryValue >= 1.0 {
                return String(format: "%.1f W", row.primaryValue)
            }
            if row.primaryValue >= 0.001 {
                return String(format: "%.0f mW", row.primaryValue * 1000)
            }
            return "0 mW"
        }
    }

    static func compactRate(_ bytesPerSecond: Double) -> String {
        let clamped = max(0, bytesPerSecond.isFinite ? bytesPerSecond : 0)
        if clamped < 1024 { return "\(Int(clamped.rounded())) B/s" }
        let units = ["KB/s", "MB/s", "GB/s"]
        var v = clamped / 1024
        var idx = 0
        while v >= 1024, idx < units.count - 1 { v /= 1024; idx += 1 }
        return String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[idx])
    }

    /// Fits `text` into `maxWidth` cleanly with middle/tail ellipsis only when strictly needed, never overflowing.
    static func fitText(_ text: String, font: FontSpec, maxWidth: Float) -> String {
        guard maxWidth > 4 else { return "" }
        if CoreTextMeasurer.shared.measure(text, font: font).width <= maxWidth { return text }
        var chars = Array(text)
        let ellipsis = "…"
        while chars.count > 1 {
            chars.removeLast()
            let candidate = String(chars) + ellipsis
            if CoreTextMeasurer.shared.measure(candidate, font: font).width <= maxWidth {
                return candidate
            }
        }
        return String(chars.first.map(String.init) ?? "")
    }

    // MARK: - Tile Bay Hatch & Power-Transfer Linkage

    /// Top 6-Key Brass Index Bar (`CPU | MEM | GPU | SSD | NET | BAT`) docked directly across the top of any
    /// transformed B2 workbench so the user can switch across all 6 subsystems in 1 short click or re-click the
    /// active depressed key to stow back into the watch (`280 pt` window ±0 px).
    static func drawIndexBar(_ out: inout PrimitiveEmitter, geometry: HistoryProcessBayGeometry,
                             activeZone: MetricID, readings: CutawayReadings, focusedID: String?,
                             contrast: Bool, lowPower: Bool) {
        let bar = geometry.indexBarRect
        out.chamferRect(bar.expanded(0.8), cut: 2.0, fill: F.rivetShadow)
        out.chamferRect(bar, cut: 1.6, fill: contrast ? F.rivetShadow : F.sootCharcoal,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)

        for (idx, zone) in HistoryProcessBayGeometry.indexOrder.enumerated() {
            let r = geometry.indexKeyRect(at: idx).expanded(-1.2)
            let isOn = zone == activeZone
            let isFocused = focusedID == "history.bay.switch." + zone.rawValue
            let load = HistoryPhysicalLoad.drive(zone, readings)
            let heatCol = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)
            let title = zoneTitle(zone, hasBattery: readings.hasBattery)
            let keyRect = Rect2D(x: r.x, y: r.y + (isOn ? 1.0 : 0.0), width: r.width, height: r.height - 2.6)
            F.bayMachinedLever(&out, title: title, rect: keyRect,
                               metal: isOn ? heatCol : F.brass,
                               down: isOn, enabled: true, focused: isFocused,
                               contrast: contrast, fontSize: 6.2)
            // Live subsystem load heat indicator strip along the lower rim of each key.
            let led = Rect2D(x: r.x + 3.0, y: r.maxY - 2.0, width: max(4, (r.width - 6.0) * Float(min(1, max(0.18, load)))), height: 1.6)
            out.roundedRect(led, fill: contrast ? F.ivory.opacity(isOn ? 1 : 0.5) : heatCol, cornerRadius: 0.5)
            // Active key couples physically downward via a brass detent tab into the transformed bay header below.
            if isOn {
                let pin = Rect2D(x: r.midX - 5.0, y: bar.maxY - 0.5, width: 10.0, height: HistoryProcessBayGeometry.indexBarGap + 1.5)
                out.roundedRect(pin, fill: contrast ? F.ivory : heatCol, cornerRadius: 0.5,
                                border: F.rivetShadow, borderWidth: 0.4)
            }
        }
    }

    /// Top-rail brass cradle lock detent bar seating the transformed panel cleanly into the parted caliber.
    static func drawTileHatch(_ out: inout PrimitiveEmitter, geometry: HistoryProcessBayGeometry, contrast: Bool) {
        let r = Rect2D(x: geometry.headerCenterRect.x + 26, y: geometry.headerRect.y - 3.0, width: 48, height: 4.0)
        let rim = contrast ? F.ivory : F.brassBright
        out.chamferRect(r.expanded(0.45), cut: 1.0, fill: F.rivetShadow)
        out.chamferRect(r, cut: 0.8, fill: contrast ? F.sootCharcoal : F.brass,
                        border: rim, borderWidth: 0.65,
                        gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.30))
        for x in [r.x + 6, r.midX, r.maxX - 6] {
            F.rivet(&out, at: Point2D(x: x, y: r.midY), radius: 0.9, cap: F.copper)
        }
    }

    /// In-place 9 o'clock & 3 o'clock Gimbal Cradle docking yokes and horizontal brass trunnion clamps anchoring
    /// the transformed `240 × 201 pt` workbench directly to the stationary outer Gimbal Cradle (zero dangling 6-o'clock shaft).
    static func drawCouplingLink(_ out: inout PrimitiveEmitter, geometry: HistoryProcessBayGeometry,
                                 load: Double, still: Bool, contrast: Bool, lowPower: Bool = false) {
        let bay = geometry.bayRect
        let trunY: Float = 124.0
        let metal = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.42, load), highContrast: contrast)

        // Left (`x = 5..14`) and Right (`x = 244..253`) machined trunnion docking clamps locking the transformed bay
        // straight into the stationary 9 o'clock and 3 o'clock Gimbal Cradle sockets (`trunnionY = 124 pt`).
        for isLeft in [true, false] {
            let x = isLeft ? (bay.x - 4.0) : (bay.maxX - 4.0)
            let clamp = Rect2D(x: x, y: trunY - 8.5, width: 8.0, height: 17.0)
            out.chamferRect(clamp.expanded(0.45), cut: 1.2, fill: F.rivetShadow)
            out.chamferRect(clamp, cut: 1.0, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.3, 0.45))
            if !contrast {
                F.rivet(&out, at: Point2D(x: clamp.midX, y: clamp.y + 3.2), radius: 0.9, cap: F.brassBright)
                F.rivet(&out, at: Point2D(x: clamp.midX, y: clamp.maxY - 3.2), radius: 0.9, cap: F.brassBright)
            }
            let pinX = isLeft ? bay.x : bay.maxX
            out.circle(.disk(Point2D(x: pinX, y: trunY), 2.3), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: pinX, y: trunY), 1.4), fill: metal)
        }

        // Top & bottom recessed brass chassis bridge bars framing the transformed workbench inside the parted watch.
        for by: Float in [bay.y - 1.2, bay.maxY + 1.2] {
            F.girder(&out, Point2D(x: bay.x + 14, y: by), Point2D(x: bay.maxX - 14, y: by), width: 2.2)
        }
    }

    /// Per-row telescoping twin vertical guide rail segment behind each Center Core (`34 pt`), so rails only
    /// extend downward physically as each cassette row descends — zero dangling rails in Stage 1–2!
    static func drawRowRailSegment(_ out: inout PrimitiveEmitter, rect: Rect2D) {
        let top = rect.y - 4.5, bot = rect.maxY + 0.5
        for rx: Float in [rect.x + 12, rect.maxX - 12] {
            F.girder(&out, Point2D(x: rx, y: top), Point2D(x: rx, y: bot), width: 2.6)
        }
    }

    // MARK: - Header Bridge (3 Rigid Leaves)

    static func drawHeaderCenter(_ out: inout PrimitiveEmitter, rect: Rect2D, zone: MetricID,
                                 readings: CutawayReadings, pressure: Double?,
                                 hasBattery: Bool, load: Double, isPrimed: Bool,
                                 still: Bool, contrast: Bool, lowPower: Bool = false) {
        let hotRim: ColorRGBA = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.45, load), highContrast: contrast)
        drawChassisPlate(&out, rect, rim: hotRim, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.x, y: rect.midY, height: rect.height - 8, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.maxX, y: rect.midY, height: rect.height - 8, contrast: contrast)

        // Live Mechanism Continuity Chamber (`25 × 22 pt`): embodies the exact closed B2 tile mechanism & live state
        // that transformed into this header core and drives the 5 process rows below.
        let chamber = Rect2D(x: rect.x + 3.5, y: rect.y + 4.0, width: 25.0, height: rect.height - 8.0)
        out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 2.0,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.65)
        drawLiveHeaderMechanism(&out, in: chamber, zone: zone, readings: readings, pressure: pressure,
                                hasBattery: hasBattery, load: load, still: still, contrast: contrast)

        // Riveted dark-metal zone nameplate plaque matching HistoryPlinth.
        let title = zoneTitle(zone, hasBattery: hasBattery)
        let titleBox = Rect2D(x: rect.x + 31.5, y: rect.y + 4.2, width: rect.width - 35.5, height: 11.0)
        out.plinthPlate(title, titleBox, alignment: .leading,
                        metal: load >= 0.78 ? F.rustBright : F.brassBright, contrast: contrast, lowPower: lowPower)

        // Live reading carried straight from the clicked tile + coupled indicator underneath.
        let liveVal = headerLiveReading(zone, readings: readings, hasBattery: hasBattery)
        let status = isPrimed ? "\(liveVal) · \(L10n.text("bay.coupled"))" : L10n.text("bay.sampling")
        let font = F.instrumentFont(6.0, weight: .semibold)
        let statusBox = Rect2D(x: rect.x + 31.5, y: rect.y + 17.5, width: rect.width - 35.5, height: 9.0)
        out.roundedRect(statusBox.expanded(0.4), fill: F.rivetShadow, cornerRadius: 1.0)
        let ink = contrast ? F.ivory : (isPrimed ? F.parchment : F.amber)
        out.emit(TextRun(text: fitText(status, font: font, maxWidth: statusBox.width - 4),
                         frame: Rect2D(x: statusBox.x + 2, y: statusBox.y, width: statusBox.width - 4, height: statusBox.height),
                         font: font, color: ink, alignment: .leading, lineLimit: 1))
    }

    private static func headerLiveReading(_ zone: MetricID, readings: CutawayReadings, hasBattery: Bool) -> String {
        if let display = readings.components[zone], display.available {
            return display.compactReading ?? display.reading
        }
        if zone == .battery, !hasBattery, let watts = readings.systemWatts {
            return String(format: "%.0fW", watts)
        }
        return "—"
    }

    /// Miniature live physical mechanism inside the transformed header core directly continuing the clicked tile's state.
    private static func drawLiveHeaderMechanism(_ out: inout PrimitiveEmitter, in box: Rect2D, zone: MetricID,
                                                readings: CutawayReadings, pressure: Double?,
                                                hasBattery: Bool, load: Double, still: Bool, contrast: Bool) {
        let frac = Float(min(1, max(0, load)))
        let heatCol = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)
        let c = Point2D(x: box.midX, y: box.midY)
        switch zone {
        case .cpu:
            // Miniature Leibniz stepped drum + sliding pinion carriage at exact live CPU load position.
            let drum = Rect2D(x: box.x + 3.0, y: box.y + 7.5, width: box.width - 6.0, height: 9.0)
            out.roundedRect(drum, fill: contrast ? F.sootCharcoal : F.castIron, cornerRadius: 1.5,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.65)
            for step in 0..<5 {
                let sy = drum.y + 1.6 + Float(step) * 1.4
                let w = (drum.width - 3.0) * Float(step + 2) / 6.0
                out.line(from: Point2D(x: drum.x + 1.5, y: sy), to: Point2D(x: drum.x + 1.5 + w, y: sy),
                         color: contrast ? F.ivory : F.brassBright.opacity(0.8), width: 0.75, glow: 0)
            }
            let pinX = drum.x + 2.5 + frac * (drum.width - 5.0)
            out.line(from: Point2D(x: drum.x + 1.0, y: box.y + 4.2), to: Point2D(x: drum.maxX - 1.0, y: box.y + 4.2),
                     color: contrast ? F.ivory : F.brassDark, width: 1.0, glow: 0)
            let carriage = Rect2D(x: pinX - 2.2, y: box.y + 2.6, width: 4.4, height: 4.2)
            out.chamferRect(carriage, cut: 0.6, fill: heatCol, border: F.rivetShadow, borderWidth: 0.45)
        case .memory:
            // Miniature bronze cam stack + pressure-colored compression spring matching live MEM tile.
            let springCol: ColorRGBA = contrast ? F.ivory
                : (pressure ?? 0) >= 0.9 ? F.rustBright
                : (pressure ?? 0) >= 0.4 ? F.amberWarm : F.verdigrisBright
            let stackH = max(5.0, 5.0 + frac * 8.0)
            let stackTop = box.maxY - 2.5 - stackH
            for i in 0..<4 {
                let py = stackTop + Float(i) * (stackH / 4.0)
                let plate = Rect2D(x: box.x + 4.5, y: py, width: box.width - 9.0, height: max(1.8, stackH / 4.0 - 0.6))
                out.roundedRect(plate, fill: contrast ? F.ivory : F.copper, cornerRadius: 0.8,
                                border: F.rivetShadow, borderWidth: 0.35)
            }
            var coil: [Point2D] = []
            let coils = 4
            for k in 0...coils {
                let t = Float(k) / Float(coils)
                let sx = c.x + (k.isMultiple(of: 2) ? -3.0 : 3.0)
                let sy = box.y + 2.5 + t * max(2.0, stackTop - (box.y + 2.5))
                coil.append(Point2D(x: sx, y: sy))
            }
            out.path(coil, color: springCol, width: 1.0)
        case .gpu:
            // Miniature 7-blade brass mechanical iris opened to exact live GPU % aperture.
            let r: Float = 8.2
            out.circle(.disk(c, r), fill: F.sootCharcoal)
            let inner = 1.6 + frac * (r - 3.0)
            for i in 0..<7 {
                let a = Float(i) * (2 * .pi / 7) + frac * 0.4
                out.line(from: .polar(c, inner, a), to: .polar(c, r - 0.8, a + 0.6),
                         color: heatCol, width: 1.4, glow: 0)
            }
            out.circle(.disk(c, r), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.1)
        case .disk:
            // Miniature 4×3 crossbar switch matrix reflecting live SSD occupied vs free latches.
            let diskFrac = Float(readings.components[.disk]?.fraction ?? 0.5)
            let used = Int((diskFrac * 12.0).rounded())
            for row in 0..<3 {
                for col in 0..<4 {
                    let idx = row * 4 + col
                    let rx = box.x + 3.2 + Float(col) * 4.8
                    let ry = box.y + 3.2 + Float(row) * 5.6
                    let cell = Rect2D(x: rx, y: ry, width: 3.4, height: 3.6)
                    let colr: ColorRGBA = contrast ? (idx < used ? F.ivory : F.sootCharcoal)
                        : (idx < used ? F.amberWarm : F.verdigrisBright)
                    out.roundedRect(cell, fill: colr, cornerRadius: 0.6,
                                    border: F.rivetShadow, borderWidth: 0.35)
                }
            }
        case .network:
            // Miniature twin pneumatic tubes (RX verdigris/cyan top, TX amber bottom) with live shuttle flow.
            let netFrac = Float(readings.components[.network]?.fraction ?? load)
            let rxFrac = min(1, max(0, netFrac))
            let txFrac = min(1, max(0, netFrac * 0.72))
            for (row, val, tint) in [(Float(0), rxFrac, F.verdigrisBright), (Float(1), txFrac, F.amberWarm)] {
                let ty = box.y + 5.2 + row * 9.2
                let tube = Rect2D(x: box.x + 2.6, y: ty, width: box.width - 5.2, height: 4.4)
                out.roundedRect(tube, fill: F.sootCharcoal, cornerRadius: 1.2,
                                border: contrast ? F.ivory : F.brassDark, borderWidth: 0.5)
                let plugX = tube.x + 2.2 + val * (tube.width - 6.4)
                out.roundedRect(Rect2D(x: plugX, y: tube.y + 0.8, width: 3.4, height: tube.height - 1.6),
                                fill: contrast ? F.ivory : tint, cornerRadius: 0.6)
                if !still && val > 0.05 {
                    out.flowPoint(at: Point2D(x: tube.midX, y: tube.midY),
                                  travel: SIMD2((row == 0 ? 1 : -1) * (tube.width - 6), 0),
                                  rate: 0.4 + val * 1.4, phase: row * 0.5,
                                  color: (contrast ? F.ivory : tint).opacity(0.9), diameter: 1.3, trail: 0.2)
                }
            }
        case .battery:
            if hasBattery {
                // Miniature walnut barrel + brass stepped fusee cone & chain wound to exact battery %.
                let pct = Float(min(1, max(0, readings.components[.battery]?.fraction ?? 0.8)))
                let barrel = Rect2D(x: box.x + 3.0, y: box.y + 4.0, width: 6.5, height: 14.0)
                out.roundedRect(barrel, fill: contrast ? F.sootCharcoal : F.walnut, cornerRadius: 1.0,
                                border: contrast ? F.ivory : F.brass, borderWidth: 0.6)
                for step in 0..<4 {
                    let w: Float = 8.0 - Float(step) * 1.3
                    let sy = box.maxY - 4.0 - Float(step) * 3.1
                    let cone = Rect2D(x: box.maxX - 3.0 - w, y: sy - 2.4, width: w, height: 2.4)
                    out.roundedRect(cone, fill: contrast ? F.ivory : (Float(step) / 4.0 <= pct ? F.brassBright : F.castIron),
                                    cornerRadius: 0.5)
                }
                let chainY = box.maxY - 5.0 - pct * 10.0
                out.line(from: Point2D(x: barrel.maxX, y: chainY), to: Point2D(x: box.maxX - 8.5, y: chainY),
                         color: contrast ? F.ivory : F.amberWarm, width: 1.0, glow: 0)
            } else {
                // Desktop Watt steam governor flywheel spinning at live power draw rate.
                drawMiniGear(&out, center: c, radius: 7.8, teeth: 10, color: heatCol,
                             rate: still ? 0 : (0.35 + 1.35 * load), contrast: contrast)
                F.jewel(&out, at: c, radius: 1.6)
            }
        }
    }

    static func drawHeaderLeft(_ out: inout PrimitiveEmitter, rect: Rect2D, zone: MetricID,
                               hasBattery: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brass, contrast: contrast)
        // Recessed dark cast-iron plaque ensures crisp >= 11.9:1 contrast for localized mechanism title & caption.
        let plaque = Rect2D(x: rect.x + 3.5, y: rect.y + 3.2, width: rect.width - 7, height: rect.height - 6.4)
        out.chamferRect(plaque.expanded(0.45), cut: 1.8, fill: F.rivetShadow)
        out.chamferRect(plaque, cut: 1.5, fill: F.rivetShadow,
                        border: contrast ? F.ivory.opacity(0.8) : F.brassDark, borderWidth: 0.7)
        let label = mechanismSubtitle(zone, hasBattery: hasBattery)
        let box = Rect2D(x: plaque.x + 3.5, y: plaque.y + 1.6, width: plaque.width - 7, height: 11)
        out.plinthText(label, box, size: 7.2, least: 5.2, F.ivory, bold: true)
        let caption = L10n.text("bay.topProcesses")
        let subFont = F.instrumentFont(6.0, weight: .medium)
        let subBox = Rect2D(x: plaque.x + 3.5, y: plaque.y + 13.0, width: plaque.width - 7, height: 9)
        out.emit(TextRun(text: fitText(caption, font: subFont, maxWidth: subBox.width),
                         frame: subBox, font: subFont, color: contrast ? F.ivory : F.parchment,
                         alignment: .leading, lineLimit: 1))
    }

    static func drawHeaderRight(_ out: inout PrimitiveEmitter, rect: Rect2D, focused: Bool, contrast: Bool) {
        F.bayStowLatch(&out, rect: rect, focused: focused, contrast: contrast)
    }

    // MARK: - Process Row Leaves (Left Nameplate, Center Mechanism, Right Counter, Front Shutter)

    static func drawRowLeft(_ out: inout PrimitiveEmitter, rect: Rect2D, rank: Int,
                            row: ZoneProcessRow?, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brassDark, contrast: contrast)
        // Turned brass rank medallion (`1`...`5`) on far left.
        let badgeCenter = Point2D(x: rect.x + 10.5, y: rect.midY)
        let accent = rank == 0 && (row?.fraction ?? 0) >= 0.4 ? F.amber : F.brass
        F.bayRankMedallion(&out, center: badgeCenter, text: "\(rank + 1)", accent: accent, contrast: contrast)

        // Dark recessed soot nameplate plaque (`>= 11.9:1` contrast) for process name + PID.
        let plate = Rect2D(x: rect.x + 19, y: rect.y + 3.2, width: rect.width - 22.8, height: rect.height - 6.4)
        out.roundedRect(plate.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
        out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8,
                        border: contrast ? F.ivory.opacity(0.8) : F.brassDark, borderWidth: 0.75)
        let nameFont = F.labelFont(7.2, weight: .semibold)
        let nameBox = Rect2D(x: plate.x + 3, y: plate.y + 1.5, width: plate.width - 6, height: 11)
        let pidFont = F.instrumentFont(5.6, weight: .medium)
        let pidBox = Rect2D(x: plate.x + 3, y: plate.y + 13, width: plate.width - 6, height: 9)
        if let row {
            out.emit(TextRun(text: fitText(row.name, font: nameFont, maxWidth: nameBox.width),
                             frame: nameBox, font: nameFont, color: F.ivory, alignment: .leading, lineLimit: 1))
            out.emit(TextRun(text: fitText("PID \(row.pid)", font: pidFont, maxWidth: pidBox.width),
                             frame: pidBox, font: pidFont, color: contrast ? F.ivory : F.parchment,
                             alignment: .leading, lineLimit: 1))
        } else {
            out.emit(TextRun(text: "—", frame: nameBox, font: nameFont, color: F.parchment, alignment: .leading, lineLimit: 1))
        }
    }

    static func drawRowRight(_ out: inout PrimitiveEmitter, rect: Rect2D, zone: MetricID,
                             row: ZoneProcessRow?, isPrimed: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brassDark, contrast: contrast)
        let text: String
        if let row {
            text = (!isPrimed && zone != .memory && row.primaryValue == 0) ? "…" : formattedReading(row, for: zone)
        } else {
            text = "—"
        }
        let hot = (row?.fraction ?? 0) >= 0.78
        F.bayOdometerWindow(&out, rect: rect, text: text, ink: hot ? F.amber : F.ivory, contrast: contrast)
    }

    /// Top-hinged brass inspection shutter that seals the Center Core window during telescoping and flips `+86°` open in Stage 4.
    static func drawRowShutter(_ out: inout PrimitiveEmitter, rect: Rect2D, contrast: Bool) {
        out.chamferRect(rect.expanded(0.6), cut: 2.0, fill: F.rivetShadow)
        out.chamferRect(rect, cut: 1.8, fill: contrast ? F.sootCharcoal : F.brass,
                        border: contrast ? F.ivory : F.brassBright, borderWidth: 0.9,
                        gradient: contrast ? nil : F.lit(F.brass, 0.32, 0.36))
        // Machined horizontal louver ribs + brass latch rivet.
        for i in 1...3 {
            let y = rect.y + Float(i) * rect.height / 4
            out.line(from: Point2D(x: rect.x + 7, y: y), to: Point2D(x: rect.maxX - 7, y: y),
                     color: F.rivetShadow.opacity(0.8), width: 1.0, glow: 0)
        }
        F.rivet(&out, at: Point2D(x: rect.x + 4, y: rect.y + 3), radius: 1.1, cap: F.copper)
        F.rivet(&out, at: Point2D(x: rect.maxX - 4, y: rect.y + 3), radius: 1.1, cap: F.copper)
    }

    /// Draws the Center Core housing + the zone's unique live mechanical process instrument (`100 × 31 pt`).
    static func drawRowCenter(_ out: inout PrimitiveEmitter, rect: Rect2D, zone: MetricID, rank: Int,
                              row: ZoneProcessRow?, hasBattery: Bool, memoryPressure: Double?,
                              still: Bool, contrast: Bool, lowPower: Bool = false, socketsFallback: Bool = false) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brass, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.x, y: rect.midY, height: rect.height - 8, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.maxX, y: rect.midY, height: rect.height - 8, contrast: contrast)

        // Recessed machined mechanism chamber.
        let bay = Rect2D(x: rect.x + 3.5, y: rect.y + 3.0, width: rect.width - 7, height: rect.height - 6)
        out.roundedRect(bay.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.2)
        out.roundedRect(bay, fill: F.rivetShadow, cornerRadius: 1.8,
                        border: contrast ? F.ivory.opacity(0.75) : F.brassDark, borderWidth: 0.85)
        let f = Float(row?.fraction ?? 0)
        let f2 = Float(row?.secondaryFraction ?? 0)
        let active = row != nil
        switch zone {
        case .cpu:
            drawCPUSteppedDrum(&out, in: bay, fraction: f, rank: rank, active: active, still: still, contrast: contrast)
        case .memory:
            drawMemCamPiston(&out, in: bay, fraction: f, pressure: memoryPressure, active: active, still: still, contrast: contrast)
        case .gpu:
            drawGPUFilmIris(&out, in: bay, fraction: f, rank: rank, active: active, still: still, contrast: contrast)
        case .disk:
            drawSSDCrossbarLine(&out, in: bay, readLevel: f, writeLevel: f2, rank: rank, active: active, still: still, contrast: contrast)
        case .network:
            drawNetPneumaticLine(&out, in: bay, rxLevel: f, txLevel: f2,
                                 sockets: socketsFallback || row?.isSocketFallback == true, rank: rank,
                                 active: active, still: still, contrast: contrast)
        case .battery:
            if hasBattery {
                drawBatteryFuseeLine(&out, in: bay, fraction: f, rank: rank, active: active, still: still, contrast: contrast)
            } else {
                drawPowerGovernorLine(&out, in: bay, fraction: f, rank: rank, active: active, still: still, contrast: contrast)
            }
        }
    }

    // MARK: - 1. CPU — Multi-Shaft Stepped Drum & Meshing Pinion Rack

    private static func drawCPUSteppedDrum(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                           rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let shaftY = bay.y + 6.2
        let left = bay.x + 12.2, right = bay.maxX - 7.4, span = right - left
        // Square blued-steel pinion rail + engraved 20% scale ticks (kept clear of 1.36 pt projected shutter hood).
        out.line(from: Point2D(x: left - 2, y: shaftY), to: Point2D(x: right + 2, y: shaftY),
                 color: F.rivetShadow, width: 2.6, glow: 0)
        out.line(from: Point2D(x: left - 2, y: shaftY), to: Point2D(x: right + 2, y: shaftY),
                 color: contrast ? F.ivory : HistoryMovement.blued, width: 1.4, glow: 0)
        for step in 0...5 {
            let x = left + span * Float(step) / 5
            let tickColor = step >= 4 ? F.rustBright : F.brass
            out.line(from: Point2D(x: x, y: shaftY - 3.4), to: Point2D(x: x, y: shaftY - 1.3),
                     color: contrast ? F.ivory : tickColor, width: 0.7, glow: 0)
        }
        // Horizontal 9-tooth Leibniz stepped drum directly beneath the pinion shaft (0 pt meshing gap).
        let drum = Rect2D(x: left, y: bay.y + 10.2, width: span, height: bay.height - 12.6)
        out.roundedRect(drum.expanded(0.55), fill: F.rivetShadow, cornerRadius: 1.8)
        out.roundedRect(drum, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 1.4,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7,
                        gradient: contrast ? nil : LinearGradient(startColor: F.mix(F.castIron, F.brass, 0.22),
                                                                  endColor: F.rivetShadow, angleRadians: .pi / 2))
        let clamped = min(1, max(0, fraction))
        let px = (left + 4.2) + (span - 8.4) * clamped
        let engagedCount = active && clamped > 0.005 ? max(1, Int(ceil(clamped * 9))) : 0
        let glowColor = HistoryPhysicalLoad.temperColor(heat: Double(clamped), highContrast: contrast)
        // Nine discrete fluted stepped teeth separated by dark `rivetShadow` channels (never a flat solid wedge).
        for i in 0..<9 {
            let ty = drum.y + 1.4 + Float(i) * (drum.height - 2.8) / 8
            let toothStart = right - span * Float(i + 1) / 9
            let lit = i >= (9 - engagedCount)
            let shade = Float(i) / 8.0
            let baseTint = lit
                ? (contrast ? F.ivory : F.mix(glowColor, F.rivetShadow, shade * 0.28))
                : F.mix(F.brassDark, F.sootCharcoal, 0.35 + shade * 0.25)
            out.line(from: Point2D(x: toothStart, y: ty + 0.55), to: Point2D(x: right - 1, y: ty + 0.55),
                     color: F.rivetShadow, width: 0.65, glow: 0)
            out.line(from: Point2D(x: toothStart, y: ty), to: Point2D(x: right - 1, y: ty),
                     color: baseTint, width: lit ? 0.95 : 0.65, glow: 0)
        }
        // Left & right brass baluster bearing pedestals anchoring both the pinion rail and the stepped drum axle.
        for bx in [left - 2.2, right + 2.2] {
            let post = Rect2D(x: bx - 1.8, y: shaftY - 2.2, width: 3.6, height: drum.maxY - shaftY + 2.8)
            out.roundedRect(post.expanded(0.45), fill: F.rivetShadow, cornerRadius: 0.9)
            out.roundedRect(post, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.7,
                            gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))
            if !contrast { F.rivet(&out, at: Point2D(x: bx, y: drum.midY), radius: 0.8, cap: F.rivetShadow) }
        }
        // End-drive gear wheel mounted cleanly outside the left bearing pedestal and strictly inside recess inner rim (`x >= 1.30`).
        drawMiniGear(&out, center: Point2D(x: bay.x + 4.4, y: drum.midY), radius: 2.3, teeth: 7,
                     color: F.brass, rate: still || !active ? 0 : Double(0.2 + 2.4 * clamped), contrast: contrast)
        // Meshing bronze pinion carriage & vertical engagement fork clearing both bearing pedestals across `0...1`.
        let pinion = Rect2D(x: px - 3.3, y: shaftY - 3.2, width: 6.6, height: 8.6)
        out.chamferRect(pinion.expanded(0.45), cut: 1.1, fill: F.rivetShadow)
        out.chamferRect(pinion, cut: 1.0, fill: active ? glowColor : F.brassDark,
                        border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75)
        for dy: Float in [-2.0, 0, 2.0] {
            out.line(from: Point2D(x: pinion.x + 1.0, y: pinion.midY + dy),
                     to: Point2D(x: pinion.maxX - 1.0, y: pinion.midY + dy),
                     color: F.rivetShadow.opacity(0.8), width: 0.65, glow: 0)
        }
        if !still, active, clamped >= 0.25 {
            // Bounded flow spark: anchor clamped so `anchor + 0.5*8 + 0.55 <= bay.maxX - 1.45` and `anchor - 0.72*8 - 0.55 >= left + 0.19`.
            let sparkAnchorX = min(bay.maxX - 6.0, max(left + 6.5, px + 3.0))
            out.flowPoint(at: Point2D(x: sparkAnchorX, y: drum.y), travel: SIMD2(8.0, -2.2),
                          rate: 1.1 + 2.2 * clamped, phase: Float(rank) * 0.19,
                          color: F.amber.opacity(0.9), diameter: 1.1, trail: 0.22)
        }
    }

    // MARK: - 2. MEM — Horizontal Cam-Piston Stack & 3D Helical Compression Spring

    private static func drawMemCamPiston(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                         pressure: Double?, active: Bool, still: Bool, contrast: Bool) {
        let left = bay.x + 5.5, right = bay.maxX - 5.5, span = right - left
        let camSlots = 10
        let filled = active && fraction > 0.005 ? max(1, min(camSlots, Int(round(fraction * Float(camSlots))))) : 0
        let maxStackW = span * 0.68
        let sliceW = maxStackW / Float(camSlots)
        let stackEnd = left + Float(filled) * sliceW
        let camColor = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: Double(fraction), highContrast: contrast)

        // Engraved GB calibration ticks along top and bottom rails.
        for step in 0...5 {
            let tx = left + maxStackW * Float(step) / 5
            out.line(from: Point2D(x: tx, y: bay.y + 1.2), to: Point2D(x: tx, y: bay.y + 3.0),
                     color: contrast ? F.ivory : F.brass.opacity(0.75), width: 0.55, glow: 0)
            out.line(from: Point2D(x: tx, y: bay.maxY - 3.0), to: Point2D(x: tx, y: bay.maxY - 1.2),
                     color: contrast ? F.ivory : F.brass.opacity(0.55), width: 0.55, glow: 0)
        }

        // Left stop flange & right brass anvil block anchoring the central guide rod.
        out.roundedRect(Rect2D(x: left - 2.4, y: bay.y + 3.2, width: 2.4, height: bay.height - 6.4),
                        fill: contrast ? F.ivory : F.brass, cornerRadius: 0.7)
        out.roundedRect(Rect2D(x: right, y: bay.y + 3.2, width: 2.6, height: bay.height - 6.4),
                        fill: contrast ? F.ivory : F.brass, cornerRadius: 0.7)

        // 3D double-pass helical compression spring wrapped around the central blued-steel guide shaft.
        let platenX = max(left + 2, stackEnd)
        let springStart = min(right - 10, platenX + 4.4)
        let springEnd = right - 0.8
        let springColor: ColorRGBA = if contrast { F.ivory }
            else if (pressure ?? 0) >= 0.9 { F.rustBright }
            else if (pressure ?? 0) >= 0.4 { F.amber }
            else { HistoryMovement.steel }
        let backSpring = contrast ? F.parchment.opacity(0.6) : F.mix(springColor, F.rivetShadow, 0.55)
        let coils = 6
        let step = (springEnd - springStart) / Float(coils)

        // Pass 1 (behind shaft): darker rear helical coil segments.
        for i in 0..<coils {
            let x0 = springStart + Float(i) * step, xm = x0 + step * 0.5
            out.line(from: Point2D(x: x0, y: bay.midY - 5.4), to: Point2D(x: xm, y: bay.midY + 5.4),
                     color: F.rivetShadow, width: 2.2, glow: 0)
            out.line(from: Point2D(x: x0, y: bay.midY - 5.4), to: Point2D(x: xm, y: bay.midY + 5.4),
                     color: backSpring, width: 1.2, glow: 0)
        }

        // Pass 2: central blued-steel guide shaft running continuously from left stop to right anvil.
        out.line(from: Point2D(x: left, y: bay.midY), to: Point2D(x: right, y: bay.midY),
                 color: F.rivetShadow, width: 3.4, glow: 0)
        out.line(from: Point2D(x: left, y: bay.midY), to: Point2D(x: right, y: bay.midY),
                 color: contrast ? F.ivory : HistoryMovement.blued, width: 1.8, glow: 0)

        // Pass 3 (in front of shaft): bright lit front helical coil segments.
        for i in 0..<coils {
            let xm = springStart + (Float(i) + 0.5) * step, x1 = springStart + Float(i + 1) * step
            out.line(from: Point2D(x: xm, y: bay.midY + 5.4), to: Point2D(x: x1, y: bay.midY - 5.4),
                     color: F.rivetShadow, width: 2.5, glow: 0)
            out.line(from: Point2D(x: xm, y: bay.midY + 5.4), to: Point2D(x: x1, y: bay.midY - 5.4),
                     color: springColor, width: 1.35, glow: 0)
        }

        // Cylindrically shaded beveled piston/cam discs stacked along the guide shaft.
        for i in 0..<filled {
            let x = left + Float(i) * sliceW
            let disc = Rect2D(x: x + 0.45, y: bay.y + 4.0, width: max(2.6, sliceW - 0.9), height: bay.height - 8.0)
            out.chamferRect(disc.expanded(0.4), cut: 1.1, fill: F.rivetShadow)
            out.chamferRect(disc, cut: 1.0, fill: camColor,
                            gradient: contrast ? nil : LinearGradient(startColor: F.mix(camColor, F.ivory, 0.35),
                                                                      endColor: F.mix(camColor, F.rivetShadow, 0.55), angleRadians: .pi / 2))
            if !contrast {
                out.line(from: Point2D(x: disc.x + 0.6, y: disc.y + 3.0), to: Point2D(x: disc.maxX - 0.6, y: disc.y + 3.0),
                         color: F.ivory.opacity(0.45), width: 0.7, glow: 0)
            }
        }

        // Machined brass pressure platen & index reading pointer at the active stack face (replaces misplaced spur gear).
        let platen = Rect2D(x: platenX, y: bay.y + 3.0, width: 4.0, height: bay.height - 6.0)
        out.chamferRect(platen.expanded(0.45), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(platen, cut: 0.8, fill: contrast ? F.ivory : F.brassBright,
                        border: F.rivetShadow, borderWidth: 0.45,
                        gradient: contrast ? nil : F.lit(F.brassBright, 0.35, 0.42))
        // Upper index pointer needle pointing directly to the GB scale ticks (kept strictly below 1.36 pt hood).
        out.line(from: Point2D(x: platen.midX, y: bay.y + 2.1), to: Point2D(x: platen.midX, y: platen.y + 1.2),
                 color: contrast ? F.ivory : F.amber, width: 1.1, glow: 0)
    }

    // MARK: - 3. GPU — Miniature Film Strip, Guide Rollers & Calibrated Iris Aperture

    private static func drawGPUFilmIris(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                        rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let center = bay.center
        let reelL = Point2D(x: bay.x + 12.5, y: center.y)
        let reelR = Point2D(x: bay.maxX - 12.5, y: center.y)
        // Perforated celluloid film strip passing behind the iris between both reels.
        let strip = Rect2D(x: reelL.x, y: center.y - 5.6, width: reelR.x - reelL.x, height: 11.2)
        out.roundedRect(strip, fill: F.sootCharcoal, cornerRadius: 1, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.65)
        // Crisp celluloid frame divider bars & sprocket perforations visible even when paused (`still == true`).
        for gx in [center.x - 18.5, center.x - 13.0, center.x + 13.0, center.x + 18.5] {
            out.line(from: Point2D(x: gx, y: strip.y + 2.2), to: Point2D(x: gx, y: strip.maxY - 2.2),
                     color: F.brassDark.opacity(0.65), width: 0.6, glow: 0)
            for dy: Float in [-3.9, 3.9] {
                out.roundedRect(Rect2D(x: gx - 0.8, y: center.y + dy - 0.65, width: 1.6, height: 1.3),
                                fill: F.parchment.opacity(0.55), cornerRadius: 0.3)
            }
        }
        let filmRate = still || !active ? 0 : (0.18 + 2.1 * fraction)
        if active && !still {
            for k in 0..<3 {
                for dy: Float in [-3.9, 3.9] {
                    out.flowPoint(at: Point2D(x: center.x, y: center.y + dy), travel: SIMD2(strip.width * 0.78, 0),
                                  rate: filmRate, phase: (Float(k) / 3 + Float(rank) * 0.11).truncatingRemainder(dividingBy: 1),
                                  color: F.parchment.opacity(0.88), diameter: 1.25, trail: 0.04)
                }
            }
        }
        // Brass film-gate guide rollers flanking the central iris housing.
        for rx in [center.x - 14.5, center.x + 14.5] {
            for ry in [strip.y - 0.8, strip.maxY + 0.8] {
                out.circle(.disk(Point2D(x: rx, y: ry), 1.6), fill: F.rivetShadow)
                out.circle(.disk(Point2D(x: rx, y: ry), 1.15), fill: contrast ? F.ivory : F.brass)
            }
        }
        // Left & right spinning brass film reels.
        for reel in [reelL, reelR] {
            drawMiniGear(&out, center: reel, radius: 6.6, teeth: 8, color: F.brass,
                         rate: Double(filmRate * 0.85), contrast: contrast)
            F.rivet(&out, at: reel, radius: 1.5, cap: F.copper)
        }
        // Engraved calibrated outer aperture tick arc (`270°`) echoing HistoryProjector above.
        // Centered at `y = bay.y + 13.4` with `outerR = 8.2` so pointer outline & top tick stay >= 2.10 (clearing 1.36 pt hood!).
        let irisCenter = Point2D(x: center.x, y: bay.y + 13.4)
        let outerR: Float = 8.2
        for step in 0...8 {
            let a = (Float(step) / 8.0) * (1.5 * .pi) + 0.75 * .pi
            let tickColor = step >= 7 ? F.rustBright : F.brass
            out.line(from: .polar(irisCenter, outerR + 0.5, a), to: .polar(irisCenter, outerR + 1.9, a),
                     color: contrast ? F.ivory : tickColor, width: 0.65, glow: 0)
        }
        // Central steel iris housing with variable opening diameter proportional to real GPU %.
        out.circle(.disk(irisCenter, outerR + 0.8), fill: F.rivetShadow)
        out.circle(.disk(irisCenter, outerR), fill: contrast ? F.sootCharcoal : HistoryMovement.steel,
                   gradient: contrast ? nil : F.lit(HistoryMovement.steel, 0.25, 0.55))
        out.circle(.disk(irisCenter, outerR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.0)
        // Rotating brass aperture pointer lug on the outer ring showing GPU load angle.
        let clampedGPU = min(1, max(0, fraction))
        let ptrAngle = clampedGPU * (1.5 * .pi) + 0.75 * .pi
        let ptrTip = Point2D.polar(irisCenter, outerR + 2.0, ptrAngle)
        let ptrBase = Point2D.polar(irisCenter, outerR - 1.0, ptrAngle)
        out.line(from: ptrBase, to: ptrTip, color: F.rivetShadow, width: 2.2, glow: 0)
        out.line(from: ptrBase, to: ptrTip, color: contrast ? F.ivory : F.amber, width: 1.1, glow: 0)
        // Six iris blade bevel creases with deepened contrast.
        let pupilR = active ? (1.4 + 4.6 * clampedGPU) : 1.3
        for i in 0..<6 {
            let a = Float(i) * .pi / 3 + clampedGPU * 0.65
            let p0 = Point2D.polar(irisCenter, pupilR, a)
            let p1 = Point2D.polar(irisCenter, outerR - 1.0, a + 0.52)
            out.line(from: p0, to: p1, color: F.rivetShadow, width: 1.05, glow: 0)
            if !contrast {
                let p0b = Point2D.polar(irisCenter, pupilR + 0.3, a + 0.08)
                let p1b = Point2D.polar(irisCenter, outerR - 1.4, a + 0.56)
                out.line(from: p0b, to: p1b, color: F.ivory.opacity(0.28), width: 0.45, glow: 0)
            }
        }
        // Lit aperture pupil behind blades.
        let lamp = contrast ? F.ivory : F.mix(F.brass, F.amber, clampedGPU)
        out.circle(.disk(irisCenter, pupilR), fill: active ? lamp.opacity(0.42 + 0.58 * clampedGPU) : F.rivetShadow)
        out.circle(.disk(irisCenter, pupilR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 0.65)
    }

    // MARK: - 4. SSD — Crossbar Relay Switchboard Line (Independent Read & Write Pivoting Reeds)

    /// Computes independent engaged reed counts for read (`top`) and write (`bottom`) rails (fixing read-hiding when write > read).
    /// Sanitizes non-finite inputs and clamps to `0...1` before `Int` conversion so `+infinity` or huge values never trap.
    static func ssdEngagedReeds(readLevel: Float, writeLevel: Float, columns: Int = 10, active: Bool = true) -> (read: Int, write: Int) {
        guard active, columns > 0 else { return (0, 0) }
        func count(_ level: Float) -> Int {
            guard level.isFinite else { return 0 }
            let clamped = min(max(level, 0), 1)
            return clamped > 0.005 ? max(1, min(columns, Int(round(clamped * Float(columns))))) : 0
        }
        return (count(readLevel), count(writeLevel))
    }

    private static func drawSSDCrossbarLine(_ out: inout PrimitiveEmitter, in bay: Rect2D,
                                            readLevel: Float, writeLevel: Float, rank: Int,
                                            active: Bool, still: Bool, contrast: Bool) {
        let left = bay.x + 11.5, right = bay.maxX - 9.5, span = right - left
        let readY = bay.y + 7.2, writeY = bay.maxY - 7.2
        // Left engraved `R` / `W` brass manifold stamps.
        let tagFont = F.instrumentFont(5.6, weight: .bold)
        out.emit(TextRun(text: "R", frame: Rect2D(x: bay.x + 1.5, y: readY - 4.2, width: 8.5, height: 8.4),
                         font: tagFont, color: contrast ? F.ivory : F.steamBright, alignment: .center, lineLimit: 1))
        out.emit(TextRun(text: "W", frame: Rect2D(x: bay.x + 1.5, y: writeY - 4.2, width: 8.5, height: 8.4),
                         font: tagFont, color: contrast ? F.ivory : F.amber, alignment: .center, lineLimit: 1))
        // Right brass solenoid actuator coils driving the horizontal crossbar rails.
        for (cy, tint) in [(readY, contrast ? F.ivory : F.verdigris), (writeY, contrast ? F.ivory : F.copper)] {
            let coil = Rect2D(x: right + 1.5, y: cy - 3.2, width: 6.2, height: 6.4)
            out.roundedRect(coil.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.9)
            out.roundedRect(coil, fill: tint, cornerRadius: 0.7, border: F.brassDark, borderWidth: 0.55)
            for cx: Float in [coil.x + 1.8, coil.x + 3.2, coil.x + 4.6] {
                out.line(from: Point2D(x: cx, y: coil.y + 0.7), to: Point2D(x: cx, y: coil.maxY - 0.7),
                         color: F.rivetShadow.opacity(0.7), width: 0.55, glow: 0)
            }
        }
        // Horizontal read (top) & write (bottom) brass selector rails.
        out.line(from: Point2D(x: left, y: readY), to: Point2D(x: right + 1.5, y: readY), color: F.brassDark, width: 1.2, glow: 0)
        out.line(from: Point2D(x: left, y: writeY), to: Point2D(x: right + 1.5, y: writeY), color: F.brassDark, width: 1.2, glow: 0)
        // 10 crossbar vertical hold columns with independent pivoting reeds:
        // vertical standing dark-brass reed = idle; tilted horizontal verdigris/amber reed = engaged!
        let cols = 10
        let engaged = ssdEngagedReeds(readLevel: readLevel, writeLevel: writeLevel, columns: cols, active: active)
        for i in 0..<cols {
            let x = left + (Float(i) + 0.5) * span / Float(cols)
            out.line(from: Point2D(x: x, y: bay.y + 2.6), to: Point2D(x: x, y: bay.maxY - 2.6),
                     color: F.castIron, width: 0.9, glow: 0)
            // Top READ reed
            if i < engaged.read {
                let reed = Rect2D(x: x - 2.4, y: readY - 1.2, width: 4.8, height: 2.4)
                out.roundedRect(reed.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
                out.roundedRect(reed, fill: contrast ? F.ivory : F.steamBright, cornerRadius: 0.45)
                out.circle(.disk(Point2D(x: x, y: readY), 0.7), fill: F.rivetShadow)
            } else {
                let idleReed = Rect2D(x: x - 0.85, y: readY - 2.4, width: 1.7, height: 4.8)
                out.roundedRect(idleReed.expanded(0.3), fill: F.rivetShadow, cornerRadius: 0.45)
                out.roundedRect(idleReed, fill: contrast ? F.parchment.opacity(0.55) : F.brassDark, cornerRadius: 0.35)
            }
            // Bottom WRITE reed
            if i < engaged.write {
                let reed = Rect2D(x: x - 2.4, y: writeY - 1.2, width: 4.8, height: 2.4)
                out.roundedRect(reed.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
                out.roundedRect(reed, fill: contrast ? F.ivory : F.amberWarm, cornerRadius: 0.45)
                out.circle(.disk(Point2D(x: x, y: writeY), 0.7), fill: F.rivetShadow)
            } else {
                let idleReed = Rect2D(x: x - 0.85, y: writeY - 2.4, width: 1.7, height: 4.8)
                out.roundedRect(idleReed.expanded(0.3), fill: F.rivetShadow, cornerRadius: 0.45)
                out.roundedRect(idleReed, fill: contrast ? F.parchment.opacity(0.55) : F.brassDark, cornerRadius: 0.35)
            }
        }
        // Moving relay signal bars bounded strictly inside `[11.5, 83.5]` including `0.18` trailing tail + `1.0` radius
        // (`span * 0.68 = 48.96`: read `[13.21, 72.98]`, write `[22.02, 81.79]`, clearing both `R`/`W` stamps and coils).
        let flowTravel = span * 0.68
        if !still, active, readLevel > 0.01 {
            out.flowPoint(at: Point2D(x: (left + right) / 2, y: readY), travel: SIMD2(flowTravel, 0),
                          rate: 0.55 + 2.1 * min(1, readLevel), phase: Float(rank) * 0.17,
                          color: contrast ? F.ivory : F.steamBright, diameter: 2.0, trail: 0.18)
        }
        if !still, active, writeLevel > 0.01 {
            out.flowPoint(at: Point2D(x: (left + right) / 2, y: writeY), travel: SIMD2(-flowTravel, 0),
                          rate: 0.55 + 2.1 * min(1, writeLevel), phase: (0.45 + Float(rank) * 0.21).truncatingRemainder(dividingBy: 1),
                          color: contrast ? F.ivory : F.amber, diameter: 2.0, trail: 0.18)
        }
    }

    // MARK: - 5. NET — Twin Glass Pneumatic Post Tubes + Split Central Slotted Brass Micro-Rulers

    private static func drawNetPneumaticLine(_ out: inout PrimitiveEmitter, in bay: Rect2D,
                                             rxLevel: Float, txLevel: Float, sockets: Bool,
                                             rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let left = bay.x + 10.5, right = bay.maxX - 5.5, span = right - left
        if sockets {
            // Honest brass telegraph plugboard rail with recessed brass jack bezels across ALL 5 rows when in socket fallback.
            out.line(from: Point2D(x: bay.x + 6, y: bay.midY), to: Point2D(x: right, y: bay.midY),
                     color: F.brass, width: 2.2, glow: 0)
            let jacks = 10, sSpan = right - (bay.x + 6)
            let clamped = rxLevel.isFinite ? min(max(rxLevel, 0), 1) : 0
            // Guarantee >= 1 lit jack for any populated row with positive socket count (even 1/200 = 0.005); nil/zero stays 0.
            let lit = active && clamped > 0 ? max(1, min(jacks, Int(round(clamped * Float(jacks))))) : 0
            for i in 0..<jacks {
                let x = bay.x + 6 + (Float(i) + 0.5) * sSpan / Float(jacks)
                let plugged = i < lit
                out.circle(.disk(Point2D(x: x, y: bay.midY), 3.1), fill: F.rivetShadow)
                out.circle(.disk(Point2D(x: x, y: bay.midY), 2.5),
                           fill: plugged ? (contrast ? F.ivory : F.brassBright) : F.brassDark, ringWidth: 0.9)
                if plugged {
                    out.circle(.disk(Point2D(x: x, y: bay.midY), 1.3), fill: contrast ? F.ivory : F.steamBright)
                }
            }
            return
        }
        // Left brass direction manifold (`↓` RX top, `↑` TX bottom).
        let dirFont = F.instrumentFont(6.8, weight: .bold)
        let rxY = bay.y + 5.0, txY = bay.maxY - 5.0
        out.emit(TextRun(text: "↓", frame: Rect2D(x: bay.x + 1.0, y: rxY - 4.0, width: 8.0, height: 8.0),
                         font: dirFont, color: contrast ? F.ivory : F.steamBright, alignment: .center, lineLimit: 1))
        out.emit(TextRun(text: "↑", frame: Rect2D(x: bay.x + 1.0, y: txY - 4.0, width: 8.0, height: 8.0),
                         font: dirFont, color: contrast ? F.ivory : F.amber, alignment: .center, lineLimit: 1))

        // Two horizontal brass-banded dark-glass pneumatic tubes matching upper HistoryPost.
        let specs: [(y: Float, level: Float, dir: Float, tint: ColorRGBA)] = [
            (rxY, rxLevel, 1, contrast ? F.ivory : F.steamBright),
            (txY, txLevel, -1, contrast ? F.ivory : F.amber)
        ]
        // Bounded capsule travel (`span - 24 = 53.0`) keeps trailing edge + 2.0 radius strictly inside glass bore `[10.5, 87.5]`.
        let capsuleTravel = max(12, span - 24.0)
        for (idx, tube) in specs.enumerated() {
            let r = Rect2D(x: left, y: tube.y - 2.3, width: span, height: 4.6)
            out.roundedRect(r.expanded(0.45), fill: F.rivetShadow, cornerRadius: 2.3)
            out.roundedRect(r, fill: F.sootCharcoal, cornerRadius: 2.0,
                            border: contrast ? F.ivory.opacity(0.75) : F.brassDark, borderWidth: 0.7,
                            gradient: contrast ? nil : LinearGradient(startColor: F.rivetShadow, endColor: F.castIron, angleRadians: .pi / 2))
            // Two-layer walnut-leather + lit-felt pneumatic capsules travelling cleanly through the glass bore.
            if active, tube.level > 0.01 {
                let count = tube.level >= 0.65 ? 3 : tube.level >= 0.25 ? 2 : 1
                if still {
                    // In Reduce Motion / Low Power mode, draw staggered static capsules instead of zero-rate flowPoint overlap.
                    for k in 0..<count {
                        let sx = left + 9.0 + (Float(k) + 0.5) * (span - 18.0) / Float(count)
                        out.circle(.disk(Point2D(x: sx, y: tube.y), 1.9), fill: F.walnut)
                        out.circle(.disk(Point2D(x: sx, y: tube.y), 1.15), fill: tube.tint)
                    }
                } else {
                    let rate = 0.45 + 1.9 * min(1, tube.level)
                    for k in 0..<count {
                        let phase = (Float(k) / Float(count) + Float(rank + idx) * 0.17).truncatingRemainder(dividingBy: 1)
                        out.flowPoint(at: Point2D(x: (left + right) / 2, y: tube.y),
                                      travel: SIMD2(tube.dir * capsuleTravel, 0),
                                      rate: rate, phase: phase, color: F.walnut, diameter: 3.8, trail: 0.10)
                        out.flowPoint(at: Point2D(x: (left + right) / 2, y: tube.y),
                                      travel: SIMD2(tube.dir * capsuleTravel, 0),
                                      rate: rate, phase: phase, color: tube.tint, diameter: 2.2, trail: 0.09)
                    }
                }
            }
            // Specular glass highlight + twin brass reinforcement bands + flared mouth & end flange.
            if !contrast {
                out.line(from: Point2D(x: left + 2, y: tube.y - 1.2), to: Point2D(x: right - 2, y: tube.y - 1.2),
                         color: F.ivory.opacity(0.32), width: 0.55, glow: 0)
            }
            for frac: Float in [0.33, 0.67] {
                let bx = left + span * frac
                out.roundedRect(Rect2D(x: bx - 0.85, y: tube.y - 2.7, width: 1.7, height: 5.4),
                                fill: contrast ? F.ivory : F.brass, cornerRadius: 0.4)
            }
            out.roundedRect(Rect2D(x: left - 1.5, y: tube.y - 3.1, width: 2.8, height: 6.2), fill: contrast ? F.ivory : F.brass, cornerRadius: 0.7)
            out.roundedRect(Rect2D(x: right - 1.3, y: tube.y - 3.1, width: 2.8, height: 6.2), fill: contrast ? F.ivory : F.brass, cornerRadius: 0.7)
        }

        // Split upper RX (`midY - 2.2`) and lower TX (`midY + 2.2`) slotted brass micro-ruler lanes between both tubes
        // (`4.4 pt` center separation -> `+1.50 pt` vertical gap between `2.2 pt` pip outlines even when `rx == tx`!).
        let lanes: [(y: Float, level: Float, tint: ColorRGBA)] = [
            (bay.midY - 2.2, rxLevel, contrast ? F.ivory : F.steamBright),
            (bay.midY + 2.2, txLevel, contrast ? F.ivory : F.amber)
        ]
        for lane in lanes {
            let ruler = Rect2D(x: left + 1, y: lane.y - 0.9, width: span - 2, height: 1.8)
            out.roundedRect(ruler.expanded(0.3), fill: F.rivetShadow, cornerRadius: 0.6)
            out.roundedRect(ruler, fill: contrast ? F.rivetShadow : F.mix(F.parchment, F.brassDark, 0.52), cornerRadius: 0.45)
            for step in 0...6 {
                let tx = ruler.x + 1.5 + (ruler.width - 3) * Float(step) / 6
                out.line(from: Point2D(x: tx, y: ruler.y), to: Point2D(x: tx, y: ruler.maxY),
                         color: F.rivetShadow.opacity(0.72), width: 0.45, glow: 0)
            }
            let clamped = lane.level.isFinite ? min(max(lane.level, 0), 1) : 0
            let px = ruler.x + 2.0 + (ruler.width - 4.0) * clamped
            let pip = Rect2D(x: px - 1.2, y: lane.y - 1.1, width: 2.4, height: 2.2)
            out.roundedRect(pip.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
            out.roundedRect(pip, fill: lane.tint, cornerRadius: 0.45)
        }
    }

    // MARK: - 6A. PWR (Desktop) — Continuous Steam Flywheel, Banded Cylinder & 4-Bar Watt Governor

    private static func drawPowerGovernorLine(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                              rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let f = min(1, max(0, fraction))
        let flywheel = Point2D(x: bay.x + 13.5, y: bay.midY)
        let speed = still || !active ? 0 : Double(0.18 + 1.65 * f)
        let heatTint = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: Double(f), highContrast: contrast)
        let cyl = Rect2D(x: bay.x + 27.5, y: bay.midY - 4.6, width: 23.0, height: 9.2)
        let govX = bay.maxX - 22.0

        // Continuous horizontal bevel-gear drive shaft coupling cylinder base straight into the Watt governor spindle.
        let driveY = bay.maxY - 4.2
        out.line(from: Point2D(x: cyl.midX, y: driveY), to: Point2D(x: govX, y: driveY), color: F.rivetShadow, width: 3.0, glow: 0)
        out.line(from: Point2D(x: cyl.midX, y: driveY), to: Point2D(x: govX, y: driveY), color: contrast ? F.ivory : F.brass, width: 1.5, glow: 0)
        // Meshed bevel gear pair at the foot of the governor spindle.
        let bevel = Rect2D(x: govX - 3.2, y: driveY - 2.0, width: 6.4, height: 3.8)
        out.chamferRect(bevel.expanded(0.35), cut: 0.8, fill: F.rivetShadow)
        out.chamferRect(bevel, cut: 0.65, fill: contrast ? F.ivory : F.brassBright)

        // Spoked cast-iron & brass flywheel on the left.
        drawMiniGear(&out, center: flywheel, radius: 8.2, teeth: 10, color: heatTint, rate: speed, contrast: contrast)
        F.rivet(&out, at: flywheel, radius: 1.5, cap: F.copper)

        // Slotted Scotch yoke & reciprocating brass piston rod linking flywheel crank to cylinder.
        let yoke = Rect2D(x: flywheel.x + 7.2, y: bay.midY - 3.6, width: 2.6, height: 7.2)
        out.roundedRect(yoke.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
        out.roundedRect(yoke, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.45)
        out.line(from: Point2D(x: flywheel.x + 2.0, y: bay.midY), to: Point2D(x: cyl.x + 1.5, y: bay.midY), color: F.rivetShadow, width: 3.2, glow: 0)
        out.line(from: Point2D(x: flywheel.x + 2.0, y: bay.midY), to: Point2D(x: cyl.x + 1.5, y: bay.midY), color: contrast ? F.ivory : F.brassBright, width: 1.7, glow: 0)
        if active && !still {
            out.spinningPoint(SIMD3(4.8, 0, 0), about: flywheel, axis: SIMD3(0, 0, 1),
                              rate: speed, phase: Float(rank) * 0.2, focalDistance: 240,
                              color: F.ivory, diameter: 1.7, glow: 0)
        }

        // Brass-banded cast-iron steam cylinder with end-flanges, vertical valve dome, and internal piston indicator.
        out.roundedRect(cyl.expanded(0.55), fill: F.rivetShadow, cornerRadius: 1.6)
        out.roundedRect(cyl, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 1.3,
                        border: contrast ? F.ivory : F.copper, borderWidth: 0.85,
                        gradient: contrast ? nil : LinearGradient(startColor: F.mix(F.castIron, F.copper, 0.25),
                                                                  endColor: F.rivetShadow, angleRadians: .pi / 2))
        // Twin brass cylinder bands + top steam valve cap.
        for bx in [cyl.x + 3.2, cyl.maxX - 3.2] {
            out.line(from: Point2D(x: bx, y: cyl.y - 0.5), to: Point2D(x: bx, y: cyl.maxY + 0.5),
                     color: contrast ? F.ivory : F.brass, width: 1.5, glow: 0)
        }
        let valve = Rect2D(x: cyl.midX - 3.5, y: cyl.y - 2.6, width: 7.0, height: 2.6)
        out.roundedRect(valve.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.7)
        out.roundedRect(valve, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.5)
        // Drive vertical drop connecting cylinder into horizontal bevel shaft.
        out.line(from: Point2D(x: cyl.midX, y: cyl.maxY), to: Point2D(x: cyl.midX, y: driveY), color: F.brassDark, width: 1.4, glow: 0)

        // True 4-bar diamond Watt flyball governor on the right: upper + lower arms visibly lift the sliding sleeve collar!
        let topPivot = Point2D(x: govX, y: bay.y + 3.6)
        out.line(from: Point2D(x: govX, y: bay.y + 2.6), to: Point2D(x: govX, y: driveY),
                 color: F.rivetShadow, width: 2.6, glow: 0)
        out.line(from: Point2D(x: govX, y: bay.y + 2.6), to: Point2D(x: govX, y: driveY),
                 color: contrast ? F.ivory : F.brassBright, width: 1.3, glow: 0)
        let spread: Float = 3.0 + 6.8 * f
        let ballY = bay.midY + 2.0 - 5.2 * f
        let sleeveY = ballY + 5.2 - 1.6 * f
        for sign: Float in [-1, 1] {
            let ball = Point2D(x: govX + sign * spread, y: ballY)
            let sleeveAnchor = Point2D(x: govX + sign * 2.2, y: sleeveY)
            // Upper governor arm (crown -> flyball) & lower return arm (flyball -> sliding collar).
            out.line(from: topPivot, to: ball, color: F.rivetShadow, width: 2.0, glow: 0)
            out.line(from: topPivot, to: ball, color: contrast ? F.ivory : F.brass, width: 0.95, glow: 0)
            out.line(from: ball, to: sleeveAnchor, color: F.rivetShadow, width: 1.8, glow: 0)
            out.line(from: ball, to: sleeveAnchor, color: contrast ? F.ivory : F.brassDark, width: 0.85, glow: 0)
            out.circle(.disk(ball, 2.3), fill: F.rivetShadow)
            out.circle(.disk(ball, 1.8), fill: heatTint)
        }
        // Rising brass/copper governor sleeve collar.
        let sleeve = Rect2D(x: govX - 3.4, y: sleeveY - 1.5, width: 6.8, height: 3.0)
        out.roundedRect(sleeve.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.8)
        out.roundedRect(sleeve, fill: contrast ? F.ivory : F.copper, cornerRadius: 0.6)

        // 5-tick vertical Watt calibration scale beside the governor sleeve (`+3.3 pt` clear of right flyball at `f = 1.0`).
        let scaleX = bay.maxX - 4.0
        out.line(from: Point2D(x: scaleX, y: bay.y + 4.0), to: Point2D(x: scaleX, y: bay.maxY - 4.0),
                 color: contrast ? F.ivory : F.brassDark, width: 0.7, glow: 0)
        for i in 0..<5 {
            let ty = bay.maxY - 4.2 - Float(i) * (bay.height - 8.4) / 4
            out.line(from: Point2D(x: scaleX - 2.2, y: ty), to: Point2D(x: scaleX + 0.6, y: ty),
                     color: i >= 4 ? F.rustBright : (contrast ? F.ivory : F.brass), width: 0.65, glow: 0)
        }
    }

    // MARK: - 6B. BAT (Laptop) — Mainspring Barrel, Tapered Concave Fusee & Deflecting Torque Arm

    private static func drawBatteryFuseeLine(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                             rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let f = min(1, max(0, fraction))
        let barrel = Point2D(x: bay.x + 15.0, y: bay.midY)
        let fuseeX = bay.maxX - 18.5
        let tint = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: Double(f), highContrast: contrast)
        let rate = still || !active ? 0 : Double(0.15 + 1.4 * f)

        // Left mainspring barrel drum with visible wound spiral coil wraps reflecting drain load (`f`).
        drawMiniGear(&out, center: barrel, radius: 7.8, teeth: 10, color: F.brass, rate: rate, contrast: contrast)
        out.circle(.disk(barrel, 5.2), fill: F.rivetShadow)
        out.circle(.disk(barrel, 4.6), fill: contrast ? F.sootCharcoal : F.walnut)
        let wraps = active ? max(1, min(4, Int(ceil(f * 4)))) : 1
        for w in 0..<wraps {
            let wr = 1.4 + Float(w) * 0.95
            out.circle(.disk(barrel, wr), fill: w == wraps - 1 ? tint : (contrast ? F.ivory : F.brass), ringWidth: 0.65)
        }

        // Right side-elevation stepped concave fusee cone (4 tapered brass pulley steps narrowing inward!).
        let stepWidths: [Float] = [2.8, 2.8, 2.8, 2.8]
        let stepHeights: [Float] = [6.2, 9.2, 13.0, 17.6]
        let litSteps = active ? max(1, min(4, Int(ceil(f * 4)))) : 0
        var fx = fuseeX - 4.5
        for i in 0..<stepWidths.count {
            let h = stepHeights[i]
            let stepRect = Rect2D(x: fx, y: bay.midY - h / 2, width: stepWidths[i], height: h)
            let isLitStep = i < litSteps
            let stepColor = isLitStep ? tint : (contrast ? F.sootCharcoal : F.mix(F.castIron, F.sootCharcoal, 0.45))
            out.roundedRect(stepRect.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.7)
            out.roundedRect(stepRect, fill: stepColor, cornerRadius: 0.5,
                            border: isLitStep ? .clear : (contrast ? F.ivory.opacity(0.6) : F.brassDark), borderWidth: isLitStep ? 0 : 0.45,
                            gradient: (contrast || !isLitStep) ? nil : LinearGradient(startColor: F.mix(stepColor, F.ivory, 0.35),
                                                                                      endColor: F.mix(stepColor, F.rivetShadow, 0.5), angleRadians: .pi / 2))
            fx += stepWidths[i] + 0.5
        }
        // Horizontal fusee axle pin & right brass bearing cap.
        out.line(from: Point2D(x: fuseeX - 6.2, y: bay.midY), to: Point2D(x: bay.maxX - 3.5, y: bay.midY),
                 color: contrast ? F.ivory : F.brassBright, width: 1.1, glow: 0)

        // Engraved 5-tick brass torque scale & graduated swept torque sector arc in the center span.
        let armPivot = Point2D(x: (barrel.x + fuseeX) / 2 - 2.0, y: bay.maxY - 3.2)
        let arcR: Float = 13.0
        let arcStart: Float = -.pi * 0.80, arcSweep: Float = .pi * 0.60
        let arcSegments = 10
        let litArc = active ? max(1, Int(round(f * Float(arcSegments)))) : 0
        for s in 0..<arcSegments {
            let a0 = arcStart + Float(s) * arcSweep / Float(arcSegments)
            let a1 = arcStart + Float(s + 1) * arcSweep / Float(arcSegments)
            let segColor = s < litArc ? tint : (contrast ? F.parchment.opacity(0.3) : F.brassDark.opacity(0.45))
            out.line(from: .polar(armPivot, arcR, a0), to: .polar(armPivot, arcR, a1),
                     color: segColor, width: s < litArc ? 1.8 : 0.9, glow: 0)
        }
        for i in 0..<5 {
            let a = arcStart + Float(i) * (arcSweep / 4.0)
            out.line(from: .polar(armPivot, arcR - 1.4, a), to: .polar(armPivot, arcR + 1.6, a),
                     color: i >= 4 ? F.rustBright : (contrast ? F.ivory : F.brassBright), width: 0.7, glow: 0)
        }

        // Spring-loaded chain-tension idler pulley & torque lever visibly deflecting with `f` (making rows 1..5 unmistakably distinct even when still!).
        let armAngle = arcStart + f * arcSweep
        let pulley = Point2D.polar(armPivot, arcR - 2.2, armAngle)
        // Blued-steel drive chain routed from barrel top -> deflecting idler pulley -> active fusee step, plus lower return chain.
        let topStart = Point2D(x: barrel.x + 2, y: barrel.y - 5.4)
        let topEnd = Point2D(x: fuseeX - 4.0 + f * 9.0, y: bay.midY - (3.2 + f * 5.2))
        let botStart = Point2D(x: barrel.x + 2, y: barrel.y + 5.4)
        let botEnd = Point2D(x: fuseeX + 5.0, y: bay.midY + 6.8)
        out.path([topStart, pulley, topEnd], color: F.rivetShadow, width: 2.4)
        out.path([topStart, pulley, topEnd], color: contrast ? F.ivory : HistoryMovement.blued, width: 1.25)
        out.line(from: botStart, to: botEnd, color: F.rivetShadow, width: 2.0, glow: 0)
        out.line(from: botStart, to: botEnd, color: contrast ? F.ivory : HistoryMovement.blued, width: 1.0, glow: 0)

        // Deflecting torque lever arm + brass idler pulley wheel + pivot stud.
        out.line(from: armPivot, to: pulley, color: F.rivetShadow, width: 2.6, glow: 0)
        out.line(from: armPivot, to: pulley, color: contrast ? F.ivory : F.brassBright, width: 1.35, glow: 0)
        out.circle(.disk(pulley, 2.7), fill: F.rivetShadow)
        out.circle(.disk(pulley, 2.0), fill: tint)
        out.circle(.disk(pulley, 0.8), fill: F.rivetShadow)
        F.rivet(&out, at: armPivot, radius: 1.3, cap: F.copper)

        if !still, active, f > 0.01 {
            out.flowPoint(at: Point2D(x: (topStart.x + pulley.x) / 2, y: (topStart.y + pulley.y) / 2),
                          travel: SIMD2(pulley.x - topStart.x, pulley.y - topStart.y),
                          rate: Float(0.45 + 1.8 * f), phase: Float(rank) * 0.21,
                          color: tint, diameter: 1.5, trail: 0.14)
        }
    }

    // MARK: - Shared Brass Primitives

    private static func drawChassisPlate(_ out: inout PrimitiveEmitter, _ rect: Rect2D, rim: ColorRGBA, contrast: Bool) {
        F.bayChassisPlate(&out, rect, rim: rim, contrast: contrast)
    }

    private static func drawHingeKnuckles(_ out: inout PrimitiveEmitter, x: Float, y: Float, height: Float, contrast: Bool) {
        F.bayHingeKnuckles(&out, x: x, y: y, height: height, contrast: contrast)
    }

    private static func drawMiniGear(_ out: inout PrimitiveEmitter, center: Point2D, radius r: Float,
                                     teeth: Int, color: ColorRGBA, rate: Double, contrast: Bool) {
        out.circle(.disk(center, r + 0.5), fill: F.rivetShadow)
        out.rotating(about: center, rate: Float(rate), phase: 0) { out in
            for i in 0..<teeth {
                let a = Float(i) * 2 * .pi / Float(teeth)
                out.line(from: .polar(center, r - 1.8, a), to: .polar(center, r + 0.2, a),
                         color: contrast ? F.ivory : color, width: 1.2, glow: 0)
            }
            for i in 0..<4 {
                let a = Float(i) * .pi / 2
                out.line(from: center, to: .polar(center, r - 2.2, a),
                         color: contrast ? F.ivory : color, width: 0.9, glow: 0)
            }
        }
        out.circle(.disk(center, r - 1.4), fill: contrast ? F.sootCharcoal : color,
                   ringWidth: max(1.1, r * 0.24))
    }
}
