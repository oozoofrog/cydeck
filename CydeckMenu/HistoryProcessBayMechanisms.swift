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

    /// Riveted brass bay hatch on the bottom lip of the touched B2 tile (flips open `+84°` in Stage 1).
    static func drawTileHatch(_ out: inout PrimitiveEmitter, geometry: HistoryProcessBayGeometry, contrast: Bool) {
        let r = geometry.tileHatchRect
        let rim = contrast ? F.ivory : F.brassBright
        out.chamferRect(r.expanded(0.6), cut: 1.5, fill: F.rivetShadow)
        out.chamferRect(r, cut: 1.3, fill: contrast ? F.sootCharcoal : F.brass,
                        border: rim, borderWidth: 0.8,
                        gradient: contrast ? nil : F.lit(F.brass, 0.38, 0.28))
        // Top knuckle hinge pins along the tile's bottom lip.
        for x in [r.x + 5, r.midX, r.maxX - 5] {
            F.rivet(&out, at: Point2D(x: x, y: r.y + 1.5), radius: 1.2, cap: F.copper)
        }
        // Engraved inspection chevron grip.
        out.line(from: Point2D(x: r.midX - 6, y: r.maxY - 2.2), to: Point2D(x: r.midX + 6, y: r.maxY - 2.2),
                 color: F.rivetShadow, width: 1.1, glow: 0)
    }

    /// Twin telescoping vertical brass rails + rotating power-transfer shaft from the touched B2 tile into the bay.
    static func drawCouplingLink(_ out: inout PrimitiveEmitter, geometry: HistoryProcessBayGeometry,
                                 load: Double, still: Bool, contrast: Bool) {
        let tile = geometry.tileRect
        let startY = tile.maxY - 2
        let kneeY = HistoryProcessBayGeometry.bayTop - 3
        let targetX = HistoryProcessBayGeometry.centerMidX
        let sx = tile.midX
        let metal = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.42, load), highContrast: contrast)

        // Vertical twin telescoping rails descending straight from the touched tile.
        for dx: Float in [-5.5, 5.5] {
            F.girder(&out, Point2D(x: sx + dx, y: startY), Point2D(x: sx + dx, y: kneeY + 4), width: 2.2)
        }
        // Central vertical drive shaft with live pulse bead when active.
        F.rod(&out, Point2D(x: sx, y: startY), Point2D(x: sx, y: kneeY), gauge: 2.8)
        if !still {
            let rise = max(4, kneeY - startY)
            out.flowPoint(at: Point2D(x: sx, y: (startY + kneeY) / 2), travel: SIMD2(0, rise * 0.78),
                          rate: Float(0.55 + 1.45 * load), phase: 0.15,
                          color: metal.opacity(0.9), diameter: 1.6, trail: 0.24)
        }
        // Horizontal rack-and-pinion traverse rail bolted to the lower board edge, bridging `tile.midX` -> bay input (`147`).
        let leftX = min(sx, targetX) - 5, rightX = max(sx, targetX) + 5
        // Anchor brackets bolting the traverse rail up onto the board's bottom frame (`y = 246`).
        for bx in [leftX + 3, rightX - 3] {
            F.girder(&out, Point2D(x: bx, y: kneeY - 5), Point2D(x: bx, y: kneeY + 1), width: 2.2)
            F.rivet(&out, at: Point2D(x: bx, y: kneeY - 4), radius: 1.2, cap: F.brass)
        }
        F.girder(&out, Point2D(x: leftX, y: kneeY), Point2D(x: rightX, y: kneeY), width: 3.4)
        out.line(from: Point2D(x: sx, y: kneeY), to: Point2D(x: targetX, y: kneeY),
                 color: metal, width: 1.1, glow: 0)
        // Bevel gear knee joint at tile drop & coupler collar at master bay input.
        drawMiniGear(&out, center: Point2D(x: sx, y: kneeY), radius: 4.5, teeth: 8, color: F.brass,
                     rate: still ? 0 : (0.35 + 1.1 * load), contrast: contrast)
        if abs(sx - targetX) > 4 {
            drawMiniGear(&out, center: Point2D(x: targetX, y: kneeY), radius: 4.8, teeth: 9, color: F.copper,
                         rate: still ? 0 : -(0.35 + 1.1 * load), contrast: contrast)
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
                                 hasBattery: Bool, load: Double, isPrimed: Bool,
                                 still: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brassBright, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.x, y: rect.midY, height: rect.height - 8, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.maxX, y: rect.midY, height: rect.height - 8, contrast: contrast)
        // Master coupling gear on left of header core.
        let gearCenter = Point2D(x: rect.x + 15, y: rect.midY)
        let gearColor = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.45, load), highContrast: contrast)
        drawMiniGear(&out, center: gearCenter, radius: 9.2, teeth: 12, color: gearColor,
                     rate: still ? 0 : (0.30 + 1.25 * load), contrast: contrast)
        F.jewel(&out, at: gearCenter, radius: 2.1)
        // Engraved zone title plate.
        let title = zoneTitle(zone, hasBattery: hasBattery)
        let titleBox = Rect2D(x: rect.x + 28, y: rect.y + 5, width: rect.width - 34, height: 11)
        F.nameplate(&out, title, titleBox, alignment: .leading,
                    metal: load >= 0.78 ? F.rustRed : F.brass, contrast: contrast)
        // Live sampling/coupled indicator strip underneath title.
        let status = isPrimed ? L10n.text("bay.coupled") : L10n.text("bay.sampling")
        let font = F.instrumentFont(6.3, weight: .semibold)
        let statusBox = Rect2D(x: rect.x + 29, y: rect.y + 17.5, width: rect.width - 35, height: 9)
        let ink = contrast ? F.ivory : (isPrimed ? F.parchment : F.amberWarm)
        out.emit(TextRun(text: fitText(status, font: font, maxWidth: statusBox.width),
                         frame: statusBox, font: font, color: ink, alignment: .leading, lineLimit: 1))
    }

    static func drawHeaderLeft(_ out: inout PrimitiveEmitter, rect: Rect2D, zone: MetricID,
                               hasBattery: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brass, contrast: contrast)
        let label = mechanismSubtitle(zone, hasBattery: hasBattery)
        let font = F.labelFont(7.2, weight: .bold)
        let box = Rect2D(x: rect.x + 6, y: rect.y + 5, width: rect.width - 12, height: 11)
        out.emit(TextRun(text: fitText(label, font: font, maxWidth: box.width),
                         frame: box, font: font, color: F.ivory, alignment: .leading, lineLimit: 1))
        let caption = L10n.text("bay.topProcesses")
        let subFont = F.instrumentFont(6.0, weight: .medium)
        let subBox = Rect2D(x: rect.x + 6, y: rect.y + 17, width: rect.width - 12, height: 9)
        out.emit(TextRun(text: fitText(caption, font: subFont, maxWidth: subBox.width),
                         frame: subBox, font: subFont, color: contrast ? F.ivory : F.parchment,
                         alignment: .leading, lineLimit: 1))
    }

    static func drawHeaderRight(_ out: inout PrimitiveEmitter, rect: Rect2D, focused: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: focused ? F.verdigrisBright : (contrast ? F.ivory : F.brass), contrast: contrast)
        let button = rect.expanded(-4)
        out.chamferRect(button, cut: 2.2, fill: F.rivetShadow,
                        border: focused ? F.verdigrisBright : (contrast ? F.ivory : F.brassBright), borderWidth: focused ? 1.2 : 0.8)
        F.rivet(&out, at: Point2D(x: button.x + 4, y: button.midY), radius: 1.4, cap: F.copper)
        let label = L10n.text("bay.stow")
        let font = F.instrumentFont(7.2, weight: .bold)
        let textBox = Rect2D(x: button.x + 8, y: button.y, width: button.width - 10, height: button.height)
        out.emit(TextRun(text: fitText(label, font: font, maxWidth: textBox.width),
                         frame: textBox, font: font,
                         color: focused ? F.verdigrisBright : F.ivory, alignment: .center, lineLimit: 1))
    }

    // MARK: - Process Row Leaves (Left Nameplate, Center Mechanism, Right Counter, Front Shutter)

    static func drawRowLeft(_ out: inout PrimitiveEmitter, rect: Rect2D, rank: Int,
                            row: ZoneProcessRow?, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brassDark, contrast: contrast)
        // Rank medallion (`1`...`5`) on far left.
        let badgeCenter = Point2D(x: rect.x + 10.5, y: rect.midY)
        out.circle(.disk(badgeCenter, 6.2), fill: F.rivetShadow)
        out.circle(.disk(badgeCenter, 5.4), fill: contrast ? F.sootCharcoal : F.castIron)
        out.circle(.disk(badgeCenter, 5.4), fill: rank == 0 && (row?.fraction ?? 0) >= 0.4 ? F.amber : (contrast ? F.ivory : F.brass), ringWidth: 0.9)
        let rankFont = F.instrumentFont(6.5, weight: .bold)
        out.emit(TextRun(text: "\(rank + 1)", frame: Rect2D(x: badgeCenter.x - 5, y: badgeCenter.y - 4.5, width: 10, height: 9),
                         font: rankFont, color: F.ivory, alignment: .center, lineLimit: 1))

        // Dark recessed soot plate for high-contrast (`>= 4.5:1`) process name + PID.
        let plate = Rect2D(x: rect.x + 19, y: rect.y + 3.5, width: rect.width - 23, height: rect.height - 7)
        out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 2.0,
                        border: contrast ? F.ivory.opacity(0.8) : F.brassDark, borderWidth: 0.7)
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
        // Fixed-aperture brass numeric counter window.
        let win = rect.expanded(-4)
        out.chamferRect(win.expanded(0.6), cut: 1.8, fill: contrast ? F.ivory : F.brass)
        out.chamferRect(win, cut: 1.5, fill: F.rivetShadow)
        let text: String
        if let row {
            text = (!isPrimed && zone != .memory && row.primaryValue == 0) ? "…" : formattedReading(row, for: zone)
        } else {
            text = "—"
        }
        let font = F.instrumentFont(7.0, weight: .bold)
        let fitted = fitText(text, font: font, maxWidth: win.width - 4)
        let hot = (row?.fraction ?? 0) >= 0.78
        let ink = contrast ? F.ivory : (hot ? F.amber : F.ivory)
        out.emit(TextRun(text: fitted, frame: Rect2D(x: win.x + 2, y: win.y, width: win.width - 4, height: win.height),
                         font: font, color: ink, alignment: .center, lineLimit: 1))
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
                              still: Bool, contrast: Bool) {
        drawChassisPlate(&out, rect, rim: contrast ? F.ivory : F.brass, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.x, y: rect.midY, height: rect.height - 8, contrast: contrast)
        drawHingeKnuckles(&out, x: rect.maxX, y: rect.midY, height: rect.height - 8, contrast: contrast)

        // Recessed machined mechanism chamber.
        let bay = Rect2D(x: rect.x + 3.5, y: rect.y + 3.0, width: rect.width - 7, height: rect.height - 6)
        out.roundedRect(bay, fill: F.rivetShadow, cornerRadius: 2.0,
                        border: contrast ? F.ivory.opacity(0.75) : F.brassDark, borderWidth: 0.8)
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
                                 sockets: row?.isSocketFallback == true, rank: rank,
                                 active: active, still: still, contrast: contrast)
        case .battery:
            if hasBattery {
                drawBatteryFuseeLine(&out, in: bay, fraction: f, rank: rank, active: active, still: still, contrast: contrast)
            } else {
                drawPowerGovernorLine(&out, in: bay, fraction: f, rank: rank, active: active, still: still, contrast: contrast)
            }
        }
    }

    // MARK: - 1. CPU — Multi-Shaft Stepped Drum & Pinion Rack

    private static func drawCPUSteppedDrum(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                           rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let shaftY = bay.y + 6.5
        let left = bay.x + 6, right = bay.maxX - 6, span = right - left
        // Square blued-steel pinion rail + 10% engraved ticks.
        out.line(from: Point2D(x: left, y: shaftY), to: Point2D(x: right, y: shaftY),
                 color: HistoryMovement.blued, width: 1.5, glow: 0)
        for step in 0...5 {
            let x = left + span * Float(step) / 5
            let tickColor = step >= 4 ? F.rustBright : F.brassDark
            out.line(from: Point2D(x: x, y: shaftY - 3.2), to: Point2D(x: x, y: shaftY - 1.2),
                     color: contrast ? F.ivory : tickColor, width: 0.7, glow: 0)
        }
        // Horizontal 9-tooth Leibniz stepped drum underneath shaft.
        let drum = Rect2D(x: left, y: bay.y + 11.5, width: span, height: bay.height - 14)
        out.roundedRect(drum, fill: F.castIron, cornerRadius: 1.8,
                        border: F.brassDark, borderWidth: 0.7,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.55))
        let px = left + span * fraction
        let engagedCount = active && fraction > 0.005 ? max(1, Int(ceil(fraction * 9))) : 0
        let glow = HistoryPhysicalLoad.temperColor(heat: Double(fraction), highContrast: contrast)
        for i in 0..<9 {
            let ty = drum.y + 1.5 + Float(i) * (drum.height - 3) / 8
            let toothStart = right - span * Float(i + 1) / 9
            let lit = i >= (9 - engagedCount)
            let tint = lit ? (contrast ? F.ivory : glow) : F.brassDark.opacity(0.6)
            out.line(from: Point2D(x: toothStart, y: ty), to: Point2D(x: right - 1, y: ty),
                     color: tint, width: lit ? 1.15 : 0.75, glow: lit && !contrast ? 0.35 : 0)
        }
        // Rotating end-drive gear wheel coupled to drum speed.
        drawMiniGear(&out, center: Point2D(x: left - 1, y: drum.midY), radius: 3.4, teeth: 7,
                     color: F.brass, rate: still || !active ? 0 : Double(0.2 + 2.4 * fraction), contrast: contrast)
        // Sliding brass pinion gear riding along the square rail, meshing with the stepped drum below.
        let pinion = Rect2D(x: px - 3.4, y: shaftY - 3.6, width: 6.8, height: 7.8)
        out.chamferRect(pinion, cut: 1.1, fill: active ? glow : F.brassDark,
                        border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75)
        for dy: Float in [-1.8, 0, 1.8] {
            out.line(from: Point2D(x: pinion.x + 1.0, y: pinion.midY + dy),
                     to: Point2D(x: pinion.maxX - 1.0, y: pinion.midY + dy),
                     color: F.rivetShadow.opacity(0.75), width: 0.65, glow: 0)
        }
        if !still, active, fraction >= 0.25 {
            out.flowPoint(at: Point2D(x: px + 4, y: drum.y), travel: SIMD2(8 + 6 * fraction, -3),
                          rate: 1.1 + 2.2 * fraction, phase: Float(rank) * 0.19,
                          color: F.amber.opacity(0.9), diameter: 1.1, trail: 0.24)
        }
    }

    // MARK: - 2. MEM — Horizontal Cam-Stack & Pressure Spring Piston

    private static func drawMemCamPiston(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                         pressure: Double?, active: Bool, still: Bool, contrast: Bool) {
        let left = bay.x + 5, right = bay.maxX - 5, span = right - left
        let camSlots = 10
        let filled = active && fraction > 0.005 ? max(1, min(camSlots, Int(round(fraction * Float(camSlots))))) : 0
        let maxStackW = span * 0.72
        let sliceW = maxStackW / Float(camSlots)
        let stackEnd = left + Float(filled) * sliceW
        let camColor = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: Double(fraction), highContrast: contrast)

        // Guide rods top and bottom holding the cam stack.
        for y in [bay.y + 4, bay.maxY - 4] {
            out.line(from: Point2D(x: left, y: y), to: Point2D(x: right, y: y), color: F.brassDark, width: 1.0, glow: 0)
        }
        // Stacked bronze/copper cam plates from left stop to `stackEnd`.
        for i in 0..<filled {
            let x = left + Float(i) * sliceW
            let disc = Rect2D(x: x + 0.6, y: bay.y + 3.2, width: max(2.2, sliceW - 1.2), height: bay.height - 6.4)
            out.roundedRect(disc, fill: camColor, cornerRadius: 1.1,
                            border: F.rivetShadow, borderWidth: 0.5,
                            gradient: contrast ? nil : F.lit(camColor, 0.35, 0.4))
        }
        // Rotating cam-follower wheel at the active stack face.
        let followerX = max(left + 3, stackEnd)
        drawMiniGear(&out, center: Point2D(x: followerX, y: bay.midY), radius: 4.0, teeth: 8,
                     color: F.brassBright, rate: still || !active ? 0 : Double(0.2 + 0.8 * fraction), contrast: contrast)

        // Coiled helical compression spring bridging `followerX + 3 ... right - 2` (always attached, zero gap!).
        let springStart = min(right - 8, followerX + 3.5)
        let springEnd = right - 2
        let springColor: ColorRGBA = if contrast { F.ivory }
            else if (pressure ?? 0) >= 0.9 { F.rustBright }
            else if (pressure ?? 0) >= 0.4 { F.amber }
            else { HistoryMovement.steel }
        let coils = 6
        var pts: [Point2D] = [Point2D(x: springStart, y: bay.midY)]
        let step = (springEnd - springStart) / Float(coils)
        for i in 0..<coils {
            let mid = springStart + (Float(i) + 0.5) * step
            pts.append(Point2D(x: mid, y: bay.midY + (i.isMultiple(of: 2) ? -5.0 : 5.0)))
        }
        pts.append(Point2D(x: springEnd, y: bay.midY))
        out.path(pts, color: springColor, width: 1.15)
        // Right brass anvil stop block.
        out.roundedRect(Rect2D(x: right - 2.5, y: bay.y + 3, width: 2.5, height: bay.height - 6),
                        fill: F.brass, cornerRadius: 0.8)
    }

    // MARK: - 3. GPU — Miniature Film Strip & Iris Aperture

    private static func drawGPUFilmIris(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                        rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let center = bay.center
        let reelL = Point2D(x: bay.x + 13, y: center.y)
        let reelR = Point2D(x: bay.maxX - 13, y: center.y)
        // Perforated celluloid film strip passing behind the iris between both reels.
        let strip = Rect2D(x: reelL.x, y: center.y - 5.5, width: reelR.x - reelL.x, height: 11)
        out.roundedRect(strip, fill: F.sootCharcoal, cornerRadius: 1, border: F.brassDark, borderWidth: 0.6)
        let filmRate = still || !active ? 0 : (0.18 + 2.1 * fraction)
        if active {
            for k in 0..<3 {
                for dy: Float in [-3.8, 3.8] {
                    out.flowPoint(at: Point2D(x: center.x, y: center.y + dy), travel: SIMD2(strip.width * 0.82, 0),
                                  rate: filmRate, phase: (Float(k) / 3 + Float(rank) * 0.11).truncatingRemainder(dividingBy: 1),
                                  color: F.parchment.opacity(0.85), diameter: 1.3, trail: 0.04)
                }
            }
        }
        // Left & right spinning brass film reels.
        for reel in [reelL, reelR] {
            drawMiniGear(&out, center: reel, radius: 6.8, teeth: 8, color: F.brass,
                         rate: Double(filmRate * 0.85), contrast: contrast)
            F.rivet(&out, at: reel, radius: 1.5, cap: F.copper)
        }
        // Central steel iris housing with variable opening diameter proportional to real GPU %.
        let outerR: Float = 9.4
        out.circle(.disk(center, outerR + 0.8), fill: F.rivetShadow)
        out.circle(.disk(center, outerR), fill: HistoryMovement.steel,
                   gradient: contrast ? nil : F.lit(HistoryMovement.steel, 0.3, 0.5))
        out.circle(.disk(center, outerR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.0)
        // Six iris blade crease lines.
        let pupilR = active ? (1.6 + 5.2 * fraction) : 1.4
        for i in 0..<6 {
            let a = Float(i) * .pi / 3 + fraction * 0.65
            let p0 = Point2D.polar(center, pupilR, a)
            let p1 = Point2D.polar(center, outerR - 1.0, a + 0.52)
            out.line(from: p0, to: p1, color: F.rivetShadow, width: 0.75, glow: 0)
        }
        // Lit aperture pupil behind blades.
        let lamp = contrast ? F.ivory : F.mix(F.brass, F.amber, fraction)
        out.circle(.disk(center, pupilR), fill: active ? lamp.opacity(0.38 + 0.62 * fraction) : F.rivetShadow)
        out.circle(.disk(center, pupilR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 0.6)
    }

    // MARK: - 4. SSD — Crossbar Relay Switchboard Line

    private static func drawSSDCrossbarLine(_ out: inout PrimitiveEmitter, in bay: Rect2D,
                                            readLevel: Float, writeLevel: Float, rank: Int,
                                            active: Bool, still: Bool, contrast: Bool) {
        let left = bay.x + 6, right = bay.maxX - 6, span = right - left
        let readY = bay.y + 7.5, writeY = bay.maxY - 7.5
        // Horizontal read (top) & write (bottom) brass selector rails.
        out.line(from: Point2D(x: left, y: readY), to: Point2D(x: right, y: readY), color: F.brassDark, width: 1.2, glow: 0)
        out.line(from: Point2D(x: left, y: writeY), to: Point2D(x: right, y: writeY), color: F.brassDark, width: 1.2, glow: 0)
        // 10 crossbar vertical contact columns with latches reflecting active I/O intensity.
        let cols = 10
        let litCols = active ? Int(round(max(readLevel, writeLevel) * Float(cols))) : 0
        for i in 0..<cols {
            let x = left + (Float(i) + 0.5) * span / Float(cols)
            out.line(from: Point2D(x: x, y: bay.y + 3), to: Point2D(x: x, y: bay.maxY - 3),
                     color: F.castIron, width: 1.0, glow: 0)
            let engaged = i < litCols
            let topTint = engaged && readLevel >= writeLevel ? (contrast ? F.ivory : F.verdigrisBright) : F.brassDark
            let botTint = engaged && writeLevel > 0.01 ? (contrast ? F.ivory : F.amberWarm) : F.brassDark
            out.roundedRect(Rect2D(x: x - 1.6, y: readY - 2.0, width: 3.2, height: 4.0), fill: topTint, cornerRadius: 0.6)
            out.roundedRect(Rect2D(x: x - 1.6, y: writeY - 2.0, width: 3.2, height: 4.0), fill: botTint, cornerRadius: 0.6)
        }
        // Moving relay bars: Read moves left -> right (verdigris/cyan), Write moves right -> left (amber).
        if !still, active, readLevel > 0.01 {
            out.flowPoint(at: Point2D(x: (left + right) / 2, y: readY), travel: SIMD2(span * 0.88, 0),
                          rate: 0.55 + 2.1 * readLevel, phase: Float(rank) * 0.17,
                          color: contrast ? F.ivory : F.steamBright, diameter: 2.2, trail: 0.22)
        }
        if !still, active, writeLevel > 0.01 {
            out.flowPoint(at: Point2D(x: (left + right) / 2, y: writeY), travel: SIMD2(-span * 0.88, 0),
                          rate: 0.55 + 2.1 * writeLevel, phase: (0.45 + Float(rank) * 0.21).truncatingRemainder(dividingBy: 1),
                          color: contrast ? F.ivory : F.amber, diameter: 2.2, trail: 0.22)
        }
    }

    // MARK: - 5. NET — Twin Pneumatic Post Tubes (or Socket Plugboard Fallback)

    private static func drawNetPneumaticLine(_ out: inout PrimitiveEmitter, in bay: Rect2D,
                                             rxLevel: Float, txLevel: Float, sockets: Bool,
                                             rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let left = bay.x + 6, right = bay.maxX - 6, span = right - left
        if sockets {
            // Honest brass telegraph plugboard rail when fallen back to socket counts.
            out.line(from: Point2D(x: left, y: bay.midY), to: Point2D(x: right, y: bay.midY),
                     color: F.brass, width: 2.2, glow: 0)
            let jacks = 10
            let lit = active ? max(1, Int(round(rxLevel * Float(jacks)))) : 0
            for i in 0..<jacks {
                let x = left + (Float(i) + 0.5) * span / Float(jacks)
                let plugged = i < lit
                out.circle(.disk(Point2D(x: x, y: bay.midY), 2.8), fill: F.rivetShadow)
                out.circle(.disk(Point2D(x: x, y: bay.midY), 2.8),
                           fill: plugged ? (contrast ? F.ivory : F.steamBright) : F.brassDark, ringWidth: 0.9)
                if plugged {
                    out.circle(.disk(Point2D(x: x, y: bay.midY), 1.3), fill: contrast ? F.ivory : F.amber)
                }
            }
            return
        }
        // Two horizontal brass-banded pneumatic glass tubes: top = ↓ RX (left->right), bottom = ↑ TX (right->left).
        let specs: [(y: Float, level: Float, dir: Float, tint: ColorRGBA)] = [
            (bay.y + 7.2, rxLevel, 1, contrast ? F.ivory : F.steamBright),
            (bay.maxY - 7.2, txLevel, -1, contrast ? F.ivory : F.amberWarm)
        ]
        for (idx, tube) in specs.enumerated() {
            let r = Rect2D(x: left, y: tube.y - 3.0, width: span, height: 6.0)
            out.roundedRect(r, fill: F.sootCharcoal, cornerRadius: 3.0,
                            border: contrast ? F.ivory.opacity(0.7) : F.brass, borderWidth: 0.8)
            // Brass mouth flanges at both ends.
            out.roundedRect(Rect2D(x: left - 1.5, y: tube.y - 3.8, width: 3.0, height: 7.6), fill: F.brass, cornerRadius: 0.8)
            out.roundedRect(Rect2D(x: right - 1.5, y: tube.y - 3.8, width: 3.0, height: 7.6), fill: F.brass, cornerRadius: 0.8)
            // Sliding rider showing logarithmic traffic level.
            let riderX = left + 4 + (span - 8) * tube.level
            out.line(from: Point2D(x: riderX, y: tube.y - 3.5), to: Point2D(x: riderX, y: tube.y + 3.5),
                     color: tube.tint, width: 1.5, glow: 0)
            // Pneumatic capsules travelling through the tube.
            if active, tube.level > 0.01 {
                let count = tube.level >= 0.65 ? 3 : tube.level >= 0.25 ? 2 : 1
                let rate = still ? 0 : (0.45 + 1.9 * tube.level)
                for k in 0..<count {
                    let phase = (Float(k) / Float(count) + Float(rank + idx) * 0.17).truncatingRemainder(dividingBy: 1)
                    out.flowPoint(at: Point2D(x: (left + right) / 2, y: tube.y),
                                  travel: SIMD2(tube.dir * (span - 10), 0),
                                  rate: rate, phase: phase, color: tube.tint, diameter: 2.4, trail: 0.16)
                }
            }
        }
    }

    // MARK: - 6A. PWR (Desktop) — Steam Flywheel, Piston & Watt Governor

    private static func drawPowerGovernorLine(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                              rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let flywheel = Point2D(x: bay.x + 15, y: bay.midY)
        let speed = still || !active ? 0 : Double(0.18 + 1.65 * fraction)
        let heatTint = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: Double(fraction), highContrast: contrast)
        // Spoked brass flywheel.
        drawMiniGear(&out, center: flywheel, radius: 8.6, teeth: 10, color: heatTint, rate: speed, contrast: contrast)
        F.rivet(&out, at: flywheel, radius: 1.6, cap: F.copper)
        // Copper piston cylinder & reciprocating crank bead.
        let cyl = Rect2D(x: bay.x + 31, y: bay.midY - 4.2, width: 22, height: 8.4)
        out.roundedRect(cyl, fill: F.castIron, cornerRadius: 1.5, border: F.copper, borderWidth: 0.9)
        out.line(from: flywheel, to: Point2D(x: cyl.x + 2, y: bay.midY), color: F.brass, width: 1.8, glow: 0)
        if active {
            out.spinningPoint(SIMD3(5.2, 0, 0), about: flywheel, axis: SIMD3(0, 0, 1),
                              rate: speed, phase: Float(rank) * 0.2, focalDistance: 240,
                              color: F.ivory, diameter: 1.8, glow: 0.25)
        }
        // Watt flyball governor on the right: balls spread and brass collar rises with power watts!
        let govX = bay.maxX - 18
        out.line(from: Point2D(x: govX, y: bay.y + 3), to: Point2D(x: govX, y: bay.maxY - 3),
                 color: F.brassBright, width: 1.4, glow: 0)
        let spread: Float = 3.5 + 8.5 * fraction
        let ballY = bay.maxY - 5.5 - 10.5 * fraction
        let topPivot = Point2D(x: govX, y: bay.y + 4)
        for sign: Float in [-1, 1] {
            let ball = Point2D(x: govX + sign * spread, y: ballY)
            out.line(from: topPivot, to: ball, color: F.brass, width: 0.9, glow: 0)
            out.circle(.disk(ball, 2.2), fill: heatTint)
            out.circle(.disk(ball, 2.2), fill: F.rivetShadow, ringWidth: 0.4)
        }
        // Rising governor sleeve collar.
        out.roundedRect(Rect2D(x: govX - 3.2, y: ballY + 2.0, width: 6.4, height: 3.2),
                        fill: F.copper, cornerRadius: 0.8)
    }

    // MARK: - 6B. BAT (Laptop) — Mainspring Barrel & Concave Fusee Chain

    private static func drawBatteryFuseeLine(_ out: inout PrimitiveEmitter, in bay: Rect2D, fraction: Float,
                                             rank: Int, active: Bool, still: Bool, contrast: Bool) {
        let barrel = Point2D(x: bay.x + 17, y: bay.midY)
        let fusee = Point2D(x: bay.maxX - 19, y: bay.midY)
        let tint = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: Double(fraction), highContrast: contrast)
        let rate = still || !active ? 0 : Double(0.15 + 1.4 * fraction)
        // Mainspring barrel (left).
        drawMiniGear(&out, center: barrel, radius: 8.0, teeth: 10, color: F.brass, rate: rate, contrast: contrast)
        out.circle(.disk(barrel, 4.2), fill: F.walnut)
        out.circle(.disk(barrel, 4.2), fill: tint, ringWidth: 1.1)
        // Stepped fusee cone (right, 3 concentric brass tiers).
        for (r, c) in [(Float(8.2), F.brassDark), (5.8, F.brass), (3.4, tint)] {
            out.circle(.disk(fusee, r), fill: c)
            out.circle(.disk(fusee, r), fill: F.rivetShadow, ringWidth: 0.5)
        }
        F.rivet(&out, at: fusee, radius: 1.2, cap: F.ivory)
        // Taut blued-steel drive chain linking barrel and fusee.
        let topY = bay.midY - 5.2, botY = bay.midY + 5.2
        out.line(from: Point2D(x: barrel.x, y: topY), to: Point2D(x: fusee.x, y: topY + 2.2),
                 color: HistoryMovement.blued, width: 1.3, glow: 0)
        out.line(from: Point2D(x: barrel.x, y: botY), to: Point2D(x: fusee.x, y: botY - 2.2),
                 color: HistoryMovement.blued, width: 1.0, glow: 0)
        if !still, active, fraction > 0.01 {
            out.flowPoint(at: Point2D(x: (barrel.x + fusee.x) / 2, y: topY + 1.1),
                          travel: SIMD2(fusee.x - barrel.x - 4, 2.2),
                          rate: Float(0.4 + 1.8 * fraction), phase: Float(rank) * 0.21,
                          color: tint, diameter: 1.7, trail: 0.16)
        }
    }

    // MARK: - Shared Brass Primitives

    private static func drawChassisPlate(_ out: inout PrimitiveEmitter, _ rect: Rect2D, rim: ColorRGBA, contrast: Bool) {
        let base = contrast ? F.rivetShadow : F.castIron
        out.chamferRect(rect.expanded(0.5), cut: 2.0, fill: F.rivetShadow)
        out.chamferRect(rect, cut: 1.8, fill: base,
                        border: rim, borderWidth: 0.9,
                        gradient: contrast ? nil : F.lit(base, 0.22, 0.45))
    }

    private static func drawHingeKnuckles(_ out: inout PrimitiveEmitter, x: Float, y: Float, height: Float, contrast: Bool) {
        let half = height * 0.35
        for dy in [-half, 0, half] {
            let pin = Rect2D(x: x - 1.5, y: y + dy - 2.2, width: 3.0, height: 4.4)
            out.roundedRect(pin, fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.9,
                            border: F.rivetShadow, borderWidth: 0.5)
        }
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
