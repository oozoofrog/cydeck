import CydeckCore
import Foundation
import Swiftal
import simd

/// Renders six radically distinct, data-faithful full-caliber DEM machines (`244 × 236 pt` inside the
/// `258 × 248 pt` main watch mainplate, `280 pt` window ±0 px) when the user clicks any B2 tile:
/// - `CPU`: Full-width horizontal Leibniz stepped-drum lathe + 5 sliding brass pinion carriages
/// - `MEM`: Asymmetric vertical hydraulic cam-tower (5 RSS-scaled bronze stacked discs pushing a pressure spring) + right ledger
/// - `GPU`: Commanding circular 7-blade mechanical iris + twin spinning film reels + lower 5-frame 35 mm film strip
/// - `SSD`: Top capacity flip-latch crown + full-deck 1910s orthogonal 2D crossbar switchboard (`R`/`W` relays)
/// - `NET`: Left brass compressor/vacuum gauge manifold + 5 twin glass pneumatic tubes (or 10-jack plugboards)
/// - `BAT`/`PWR`: Giant upper walnut fusee / Watt centrifugal governor + 5 vertical brass steam/energy regulator columns
///
/// Every machine obeys `DEUS_EX_MACHINA.md` §4.3–4.6: real-time state continuity from the clicked tile,
/// high-contrast (`>= 4.5:1`) engraved plates, left-top key light, zero motion when `still`, and zero shadows/glow
/// when `lowPower || increaseContrast`.
enum HistoryCaliberMachines {
    private typealias F = HistoryFoundry
    private typealias M = HistoryProcessBayMechanisms

    /// Contoured full-caliber workspace bounds inside `HistoryBoard.size` (`258 × 248 pt`).
    static let frame = Rect2D(x: 7, y: 6, width: 244, height: 236)
    /// Engraved top zone nameplate & live-reading crown plaque seated inside `frame`.
    static let crownRect = Rect2D(x: frame.x + 8, y: frame.y + 8, width: frame.width - 16, height: 22)

    // MARK: - Mainplate Chassis, Gimbal Clamps & Top Crown

    /// Contoured octagonal brass watch mainplate housing (drawn on the rigid `.drop` / `.slide` body).
    static func drawCaliberFrame(_ out: inout PrimitiveEmitter, zone: MetricID, load: Double,
                                 contrast: Bool, lowPower: Bool) {
        let r = frame
        let rim = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        // Outer recessed bezel & cast-iron mainplate
        out.chamferRect(r.expanded(1.4), cut: 9.0, fill: F.rivetShadow)
        out.chamferRect(r, cut: 8.2, fill: contrast ? F.rivetShadow : F.sootCharcoal,
                        border: rim, borderWidth: 1.25)
        out.chamferRect(r.expanded(-2.2), cut: 6.8, fill: .clear,
                        border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.65)
        // Corner blued-steel / brass case screws
        for (sx, sy) in [(r.x + 8, r.y + 8), (r.maxX - 8, r.y + 8), (r.x + 8, r.maxY - 8), (r.maxX - 8, r.maxY - 8)] {
            if !contrast { F.rivet(&out, at: Point2D(x: sx, y: sy), radius: 1.4, cap: F.brass) }
        }
    }

    /// Stage 3 (`.link`): 9 o'clock & 3 o'clock machined brass Gimbal Cradle trunnion coupling clamps anchoring
    /// the transformed watch caliber rigidly into the stationary outer Gimbal Cradle.
    static func drawCaliberClamps(_ out: inout PrimitiveEmitter, zone: MetricID, load: Double,
                                  contrast: Bool, lowPower: Bool) {
        let r = frame
        let rim = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        let trunY: Float = 124.0
        for isLeft in [true, false] {
            let cx = isLeft ? (r.x - 3.5) : (r.maxX - 2.5)
            let clamp = Rect2D(x: cx, y: trunY - 8.5, width: 6.0, height: 17.0)
            out.chamferRect(clamp.expanded(0.45), cut: 1.0, fill: F.rivetShadow)
            out.chamferRect(clamp, cut: 0.8, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75)
            let pinX = isLeft ? r.x : r.maxX
            out.circle(.disk(Point2D(x: pinX, y: trunY), 2.1), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: pinX, y: trunY), 1.3), fill: rim)
        }
        // Upper & lower recessed brass cradle bridge bars framing the transformed watch mainplate.
        for by: Float in [r.y - 1.2, r.maxY + 1.2] {
            F.girder(&out, Point2D(x: r.x + 22, y: by), Point2D(x: r.maxX - 22, y: by), width: 2.0)
        }
    }

    /// Stage 4 (`.crown`): Engraved top crown plaque showing the zone badge, localized mechanism subtitle,
    /// live tile reading, and subtle retract pip (clicking anywhere on the machine returns with 0 pt travel).
    static func drawCrownHeader(_ out: inout PrimitiveEmitter, zone: MetricID, readings: CutawayReadings,
                                pressure: Double?, focused: Bool, contrast: Bool, lowPower: Bool) {
        let load = HistoryPhysicalLoad.drive(zone, readings)
        let accent: ColorRGBA = switch zone {
        case .cpu, .gpu, .battery:
            contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)
        case .memory:
            contrast ? F.ivory
                : (pressure ?? 0) >= 0.9 ? F.rustBright
                : (pressure ?? 0) >= 0.4 ? F.amberWarm : F.verdigrisBright
        case .disk:
            contrast ? F.ivory
                : ((readings.components[.disk]?.fraction ?? 0.5) >= 0.85 ? F.rustBright : F.verdigrisBright)
        case .network:
            contrast ? F.ivory : F.verdigrisBright
        }
        drawCrownPlaque(&out, in: crownRect,
                        title: M.zoneTitle(zone, hasBattery: readings.hasBattery),
                        subtitle: M.mechanismSubtitle(zone, hasBattery: readings.hasBattery),
                        liveValue: liveTileValue(zone, readings: readings),
                        accent: accent, focused: focused, contrast: contrast, lowPower: lowPower)
    }

    private static func drawCrownPlaque(_ out: inout PrimitiveEmitter, in box: Rect2D, title: String,
                                        subtitle: String, liveValue: String, accent: ColorRGBA,
                                        focused: Bool, contrast: Bool, lowPower: Bool) {
        out.chamferRect(box.expanded(0.5), cut: 2.2, fill: F.rivetShadow)
        out.chamferRect(box, cut: 1.8, fill: F.rivetShadow,
                        border: focused ? F.amberWarm : (contrast ? F.ivory : F.brassDark),
                        borderWidth: focused ? 1.15 : 0.75)
        // Left zone brass badge
        let badgeW: Float = 38.0
        let badge = Rect2D(x: box.x + 3.5, y: box.y + 3.2, width: badgeW, height: box.height - 6.4)
        out.plinthPlate(title, badge, alignment: .center, metal: accent, contrast: contrast, lowPower: lowPower)
        // Center localized mechanism subtitle
        let subBox = Rect2D(x: badge.maxX + 5.0, y: box.y + 3.0, width: max(30, box.width - badgeW - 68.0), height: box.height - 6.0)
        out.plinthText(subtitle, subBox, size: 6.8, least: 5.2, contrast ? F.ivory : F.parchment, alignment: .leading, bold: true)
        // Right live tile reading + compact brass retract pip
        let valBox = Rect2D(x: box.maxX - 58.0, y: box.y + 3.0, width: 44.0, height: box.height - 6.0)
        out.plinthText(liveValue, valBox, size: 7.4, least: 5.6, contrast ? F.ivory : accent, alignment: .trailing, bold: true)
        let pip = Rect2D(x: box.maxX - 11.0, y: box.midY - 3.0, width: 7.0, height: 6.0)
        out.roundedRect(pip, fill: F.sootCharcoal, cornerRadius: 1.0,
                        border: contrast ? F.ivory : accent.opacity(0.85), borderWidth: 0.65)
        out.line(from: Point2D(x: pip.x + 1.8, y: pip.midY), to: Point2D(x: pip.maxX - 1.8, y: pip.midY),
                 color: contrast ? F.ivory : accent, width: 0.9, glow: 0)
    }

    private static func liveTileValue(_ zone: MetricID, readings: CutawayReadings) -> String {
        if let display = readings.components[zone], display.available {
            return display.compactReading ?? display.reading
        }
        if zone == .battery, !readings.hasBattery, let watts = readings.systemWatts {
            return String(format: "%.0f W", watts)
        }
        return "—"
    }

    // MARK: - Dispatch Entry Points

    /// Draws the watch mainplate and the zone's bespoke full-caliber mechanical apparatus (without crown/clamps,
    /// which animate on their own rigid GPU layers `.link` and `.crown`).
    static func drawMachineDeck(_ out: inout PrimitiveEmitter,
                                zone: MetricID,
                                rows: [ZoneProcessRow],
                                readings: CutawayReadings,
                                pressure: Double?,
                                isPrimed: Bool,
                                socketsFallback: Bool,
                                still: Bool,
                                contrast: Bool,
                                lowPower: Bool) {
        let load = HistoryPhysicalLoad.drive(zone, readings)
        drawCaliberFrame(&out, zone: zone, load: load, contrast: contrast, lowPower: lowPower)
        switch zone {
        case .cpu:
            drawCPUMachine(&out, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                           still: still, contrast: contrast, lowPower: lowPower)
        case .memory:
            drawMEMMachine(&out, rows: rows, readings: readings, pressure: pressure, load: load,
                           isPrimed: isPrimed, still: still, contrast: contrast, lowPower: lowPower)
        case .gpu:
            drawGPUMachine(&out, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                           still: still, contrast: contrast, lowPower: lowPower)
        case .disk:
            drawSSDMachine(&out, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                           still: still, contrast: contrast, lowPower: lowPower)
        case .network:
            drawNETMachine(&out, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                           socketsFallback: socketsFallback, still: still, contrast: contrast, lowPower: lowPower)
        case .battery:
            drawBATMachine(&out, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                           still: still, contrast: contrast, lowPower: lowPower)
        }
    }

    // MARK: - 1. CPU: Full-Caliber Horizontal Leibniz Stepped-Drum Calculating Engine

    private static func drawCPUMachine(_ out: inout PrimitiveEmitter, rows: [ZoneProcessRow],
                                       readings: CutawayReadings, load: Double, isPrimed: Bool,
                                       still: Bool, contrast: Bool, lowPower: Bool) {
        let r = frame
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)

        // Giant Master Horizontal Leibniz Stepped Drum Cylinder (`y = 35..86`, full width!)
        let drumWell = Rect2D(x: r.x + 8, y: r.y + 35, width: r.width - 16, height: 50)
        out.roundedRect(drumWell, fill: F.rivetShadow, cornerRadius: 3.0,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.8)

        // Left & Right bronze headstock bearings & P/E drive gears
        let leftHub = Point2D(x: drumWell.x + 14, y: drumWell.midY)
        let rightHub = Point2D(x: drumWell.maxX - 14, y: drumWell.midY)
        let drumRate: Float = still ? 0 : Float(0.25 + 1.35 * load)
        F.bayMiniGear(&out, center: leftHub, radius: 11.5, teeth: 14, color: heat, contrast: contrast,
                      rotor: still ? GPURotor() : GPURotor(rate: drumRate), pawlLocked: still)
        F.bayMiniGear(&out, center: rightHub, radius: 9.5, teeth: 12, color: contrast ? F.ivory : F.verdigrisBright,
                      contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: -drumRate * 1.15), pawlLocked: still)

        // Turned horizontal stepped-drum body spanning between headstocks
        let cyl = Rect2D(x: drumWell.x + 28, y: drumWell.y + 7, width: drumWell.width - 56, height: drumWell.height - 14)
        out.roundedRect(cyl, fill: contrast ? F.sootCharcoal : F.castIron, cornerRadius: 2.4,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.9,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.55))
        // 9 stepped longitudinal Leibniz tooth ribs increasing in length from top to bottom
        for step in 0..<9 {
            let frac = Float(step + 1) / 9.0
            let sy = cyl.y + 3.0 + Float(step) * ((cyl.height - 6.0) / 8.0)
            let ribLen = (cyl.width - 8.0) * (0.20 + 0.80 * frac)
            let lit = Double(frac) <= max(0.12, load)
            let col: ColorRGBA = contrast ? F.ivory.opacity(lit ? 1 : 0.35)
                : (lit ? heat : F.brassDark.opacity(0.7))
            out.line(from: Point2D(x: cyl.x + 4, y: sy), to: Point2D(x: cyl.x + 4 + ribLen, y: sy),
                     color: col, width: lit ? 1.5 : 0.9, glow: 0)
        }
        // Master summing carriage slider on top rail of the giant drum
        let masterX = cyl.x + 6 + Float(min(1, max(0, load))) * (cyl.width - 12)
        out.line(from: Point2D(x: masterX, y: cyl.y - 3), to: Point2D(x: masterX, y: cyl.maxY + 3),
                 color: heat, width: 2.0, glow: 0)
        out.chamferRect(Rect2D(x: masterX - 4.5, y: cyl.y - 4.5, width: 9.0, height: 6.0), cut: 1.0,
                        fill: contrast ? F.ivory : F.brassBright, border: F.rivetShadow, borderWidth: 0.5)

        // Lower 5 Parallel Horizontal Pinion Carriage Rails (`y = 92..228`)
        // Each process IS a mechanical brass pinion carriage positioned along the full-width drum scale!
        let deckTop = r.y + 92
        let rowH: Float = 25.0
        let rowGap: Float = 2.5
        for idx in 0..<5 {
            let y = deckTop + Float(idx) * (rowH + rowGap)
            let row = idx < rows.count ? rows[idx] : nil
            let track = Rect2D(x: r.x + 8, y: y, width: r.width - 16, height: rowH)
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let rowColor = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.28, row!.fraction), highContrast: contrast) : F.brassDark)

            out.chamferRect(track, cut: 1.6, fill: F.rivetShadow,
                            border: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.85) : (idx == 0 && row != nil ? rowColor : F.brassDark),
                            borderWidth: idx == 0 && row != nil ? 0.9 : 0.65)
            // Left rank + process nameplate
            let nameBox = Rect2D(x: track.x + 4, y: track.y + 2, width: 82, height: 11)
            let pidBox = Rect2D(x: track.x + 4, y: track.y + 13.5, width: 82, height: 9)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.8, least: 5.2, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", pidBox, size: 5.4, least: 4.8, contrast ? F.ivory.opacity(0.75) : F.parchment)
            } else {
                out.plinthText("\(idx + 1). —", nameBox, size: 6.4, least: 5.2, F.parchment.opacity(0.55))
            }

            // Full-stroke horizontal blued-steel pinion guide bar (`x = track.x + 90 ... track.maxX - 42`)
            let railX0 = track.x + 90
            let railX1 = track.maxX - 42
            let railY = track.midY
            out.line(from: Point2D(x: railX0, y: railY), to: Point2D(x: railX1, y: railY),
                     color: contrast ? F.ivory.opacity(0.45) : HistoryMovement.blued, width: 2.0, glow: 0)
            // Vertical graduation ticks aligned with drum steps
            for t in 0...4 {
                let tx = railX0 + Float(t) * (railX1 - railX0) / 4.0
                out.line(from: Point2D(x: tx, y: railY - 4.5), to: Point2D(x: tx, y: railY + 4.5),
                         color: contrast ? F.ivory.opacity(0.4) : F.brassDark, width: 0.6, glow: 0)
            }
            // Sliding brass pinion carriage at exact process CPU % position
            if let row {
                let cx = railX0 + 4 + frac * max(1, (railX1 - railX0) - 8)
                out.line(from: Point2D(x: railX0, y: railY), to: Point2D(x: cx, y: railY),
                         color: rowColor, width: 2.2, glow: 0)
                let carriage = Rect2D(x: cx - 4.2, y: railY - 7.0, width: 8.4, height: 14.0)
                out.chamferRect(carriage.expanded(0.4), cut: 1.2, fill: F.rivetShadow)
                out.chamferRect(carriage, cut: 1.0, fill: rowColor, border: F.ivory.opacity(0.75), borderWidth: 0.55)
                out.line(from: Point2D(x: cx, y: carriage.y + 2), to: Point2D(x: cx, y: carriage.maxY - 2),
                         color: F.rivetShadow, width: 0.9, glow: 0)
            }

            // Right engraved % value
            let valBox = Rect2D(x: track.maxX - 40, y: track.y + 4, width: 36, height: track.height - 8)
            let reading = row.map { M.formattedReading($0, for: .cpu) } ?? (isPrimed ? "—" : "…")
            out.plinthText(reading, valBox, size: 6.8, least: 5.2, row == nil ? F.parchment.opacity(0.5) : rowColor, alignment: .trailing, bold: true)
        }
    }

    // MARK: - 2. MEM: Vertical Automaton Cam-Tower & Hydraulic Pressure Column

    private static func drawMEMMachine(_ out: inout PrimitiveEmitter, rows: [ZoneProcessRow],
                                       readings: CutawayReadings, pressure: Double?, load: Double,
                                       isPrimed: Bool, still: Bool, contrast: Bool, lowPower: Bool) {
        let r = frame
        let springCol: ColorRGBA = contrast ? F.ivory
            : (pressure ?? 0) >= 0.9 ? F.rustBright
            : (pressure ?? 0) >= 0.4 ? F.amberWarm : F.verdigrisBright

        // LEFT: Giant Vertical Cutaway Cam-Tower & Compression Spring Cylinder (`x = 15..98, y = 41..233`)
        let tower = Rect2D(x: r.x + 8, y: r.y + 35, width: 84, height: r.height - 43)
        out.roundedRect(tower, fill: F.rivetShadow, cornerRadius: 3.0,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.9)
        // Vertical brass guide columns flanking the cam stack
        for gx in [tower.x + 6.5, tower.maxX - 6.5] {
            F.rod(&out, Point2D(x: gx, y: tower.y + 5), Point2D(x: gx, y: tower.maxY - 5), gauge: 2.2, shadows: false)
        }
        // Central steel arbor rod
        out.line(from: Point2D(x: tower.midX, y: tower.y + 6), to: Point2D(x: tower.midX, y: tower.maxY - 6),
                 color: contrast ? F.ivory.opacity(0.6) : HistoryMovement.steel, width: 2.6, glow: 0)

        // Compute stacked disc heights proportional to actual process RSS fractions (bottom-up stack!)
        let usableH = tower.height - 46.0 // Reserve top >= 36 pt for the live helical pressure spring
        let weights: [Float] = (0..<5).map { i in
            guard i < rows.count else { return 0.25 }
            return max(0.30, Float(rows[i].fraction))
        }
        let totalW = max(1, weights.reduce(0, +))
        let fillRatio = Float(min(0.95, max(0.38, load)))
        let stackTotalH = usableH * fillRatio
        var discMidYs: [Float] = []
        var cursorY = tower.maxY - 6.0

        for idx in (0..<5).reversed() {
            let row = idx < rows.count ? rows[idx] : nil
            let dh = max(12.0, stackTotalH * (weights[idx] / totalW) - 2.0)
            let dy = cursorY - dh
            let wFrac = row != nil ? (0.58 + 0.38 * Float(min(1, max(0, row!.fraction)))) : 0.45
            let dw = (tower.width - 20.0) * wFrac
            let disc = Rect2D(x: tower.midX - dw / 2, y: dy, width: dw, height: dh)
            let metal: ColorRGBA = contrast ? F.ivory
                : (row == nil ? F.castIron : (idx == 0 ? F.amberWarm : F.copper))
            out.chamferRect(disc.expanded(0.45), cut: 2.0, fill: F.rivetShadow)
            out.chamferRect(disc, cut: 1.8, fill: contrast ? F.sootCharcoal : metal,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(metal, 0.32, 0.48))
            // Engraved disc rank number on the cam face
            out.plinthText("\(idx + 1)", disc, size: 6.4, least: 5.0,
                           contrast ? F.ivory : F.rivetShadow, alignment: .center, bold: true)
            discMidYs.insert(disc.midY, at: 0)
            cursorY = dy - 2.2
        }

        // Helical Compression Spring squeezed between cylinder crown and top bronze cam disc!
        let springTop = tower.y + 6.0
        let springBot = max(springTop + 14.0, cursorY + 1.0)
        // Upper pressure cap plate
        out.roundedRect(Rect2D(x: tower.x + 12, y: springTop, width: tower.width - 24, height: 3.5),
                        fill: springCol, cornerRadius: 0.8)
        let coils = 7
        var springPts: [Point2D] = [Point2D(x: tower.midX, y: springTop + 3.5)]
        for k in 1..<coils {
            let t = Float(k) / Float(coils)
            let sx = tower.midX + (k.isMultiple(of: 2) ? -14.0 : 14.0)
            let sy = springTop + 3.5 + t * (springBot - springTop - 3.5)
            springPts.append(Point2D(x: sx, y: sy))
        }
        springPts.append(Point2D(x: tower.midX, y: springBot))
        out.path(springPts, color: F.rivetShadow, width: 3.2)
        out.path(springPts, color: springCol, width: 1.7)

        // RIGHT: Vertical Capacity Ruler + 5 Brass Pointer Arms linking each Cam Disc to its Engraved Process Plaque!
        let ledgerX = tower.maxX + 10.0
        let ledgerW = r.maxX - 8.0 - ledgerX
        let slotH = (tower.height - 12.0) / 5.0
        for idx in 0..<5 {
            let row = idx < rows.count ? rows[idx] : nil
            let cardY = tower.y + Float(idx) * (slotH + 3.0)
            let card = Rect2D(x: ledgerX, y: cardY, width: ledgerW, height: slotH)
            let accent = idx == 0 && row != nil ? springCol : F.brassDark

            // Physical brass follower rod connecting bronze cam disc -> right engraved plaque!
            let discY = idx < discMidYs.count ? discMidYs[idx] : card.midY
            let pts = [
                Point2D(x: tower.maxX - 2.0, y: discY),
                Point2D(x: tower.maxX + 4.5, y: discY),
                Point2D(x: tower.maxX + 4.5, y: card.midY),
                Point2D(x: card.x + 1.0, y: card.midY)
            ]
            out.path(pts, color: F.rivetShadow, width: 2.2)
            out.path(pts, color: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.9) : (row == nil ? F.brassDark : F.brassBright), width: 1.0)
            out.circle(.disk(Point2D(x: card.x, y: card.midY), 1.6), fill: contrast ? F.ivory : (row == nil ? F.castIron : springCol))

            out.chamferRect(card, cut: 1.6, fill: F.rivetShadow,
                            border: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.9) : accent, borderWidth: 0.75)
            let nameBox = Rect2D(x: card.x + 5, y: card.y + 3, width: card.width - 10, height: 12)
            let metaBox = Rect2D(x: card.x + 5, y: card.y + 17, width: card.width - 52, height: 10)
            let valBox = Rect2D(x: card.maxX - 48, y: card.y + 15.5, width: 44, height: 12)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.8, least: 5.2, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", metaBox, size: 5.4, least: 4.8, contrast ? F.ivory.opacity(0.75) : F.parchment)
                out.plinthText(M.formattedReading(row, for: .memory), valBox, size: 6.8, least: 5.2,
                               idx == 0 ? springCol : F.brassBright, alignment: .trailing, bold: true)
            } else {
                out.plinthText("\(idx + 1). \(isPrimed ? "—" : "…")", nameBox, size: 6.4, least: 5.2, F.parchment.opacity(0.55))
            }
        }
    }

    // MARK: - 3. GPU: Circular 7-Blade Cinema Projector & 5-Frame Perforated Film Strip

    private static func drawGPUMachine(_ out: inout PrimitiveEmitter, rows: [ZoneProcessRow],
                                       readings: CutawayReadings, load: Double, isPrimed: Bool,
                                       still: Bool, contrast: Bool, lowPower: Bool) {
        let r = frame
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)

        // UPPER DECK: Circular Optical Projector (`y = 35..140`) — Giant Central 7-Blade Iris + Twin Flank Film Reels!
        let deck = Rect2D(x: r.x + 8, y: r.y + 35, width: r.width - 16, height: 102)
        out.roundedRect(deck, fill: F.rivetShadow, cornerRadius: 3.0,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75)

        let center = Point2D(x: deck.midX, y: deck.midY)
        let leftReel = Point2D(x: deck.x + 36, y: deck.midY)
        let rightReel = Point2D(x: deck.maxX - 36, y: deck.midY)
        let reelR: Float = 24.0
        let irisR: Float = 38.0
        let reelRate: Float = still ? 0 : Float(0.20 + 1.15 * load)

        // Film ribbon threading from left supply reel -> through central optical aperture -> right take-up reel
        out.line(from: Point2D(x: leftReel.x, y: leftReel.y - reelR + 3), to: Point2D(x: rightReel.x, y: rightReel.y - reelR + 3),
                 color: contrast ? F.ivory.opacity(0.55) : F.brassDark, width: 2.2, glow: 0)
        out.line(from: Point2D(x: leftReel.x, y: leftReel.y + reelR - 3), to: Point2D(x: rightReel.x, y: rightReel.y + reelR - 3),
                 color: contrast ? F.ivory.opacity(0.55) : F.brassDark, width: 2.2, glow: 0)

        // Twin spoked cinema film reels spinning on GPU (`GPURotor`, 0 layout)
        for (rc, dir) in [(leftReel, Float(1)), (rightReel, Float(1))] {
            out.circle(.disk(rc, reelR + 1.5), fill: F.rivetShadow)
            out.circle(.disk(rc, reelR), fill: F.sootCharcoal)
            out.circle(.disk(rc, reelR), fill: contrast ? F.ivory : F.brass, ringWidth: 1.8)
            let spin = still ? GPURotor() : GPURotor(rate: reelRate * dir)
            out.rotating(about: rc, rotor: spin) { out in
                for k in 0..<5 {
                    let a = Float(k) * (2 * .pi / 5)
                    out.line(from: .polar(rc, 5, a), to: .polar(rc, reelR - 2, a),
                             color: contrast ? F.ivory : F.brassBright, width: 1.5, glow: 0)
                    out.circle(.disk(.polar(rc, reelR * 0.56, a + 0.31), 3.2), fill: F.rivetShadow)
                }
            }
            F.jewel(&out, at: rc, radius: 2.2)
        }

        // Giant Central 7-Blade Mechanical Iris Shutter opening proportionally to live GPU %!
        out.circle(.disk(center, irisR + 2.2), fill: F.rivetShadow)
        out.circle(.disk(center, irisR), fill: F.sootCharcoal,
                   gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.72))
        let aperture = 7.0 + Float(min(1, max(0, load))) * (irisR - 14.0)
        if !contrast && !lowPower {
            out.circle(.disk(center, aperture + 2.0), fill: heat.opacity(0.16))
        }
        for i in 0..<7 {
            let a0 = Float(i) * (2 * .pi / 7) + Float(load) * 0.55
            let pIn = Point2D.polar(center, aperture, a0)
            let pOut = Point2D.polar(center, irisR - 1.8, a0 + 0.65)
            let pMid = Point2D.polar(center, (aperture + irisR) * 0.52, a0 + 0.30)
            out.path([pIn, pMid, pOut], color: F.rivetShadow, width: 5.0)
            out.path([pIn, pMid, pOut], color: contrast ? F.sootCharcoal : F.mix(F.brass, F.castIron, 0.35), width: 3.4)
            out.line(from: pIn, to: pOut, color: contrast ? F.ivory : heat.opacity(0.85), width: 0.9, glow: 0)
        }
        out.circle(.disk(center, irisR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 2.0)
        for i in 0..<12 {
            let a = Float(i) * .pi / 6
            out.line(from: .polar(center, irisR - 2.0, a), to: .polar(center, irisR + 1.5, a),
                     color: F.rivetShadow, width: 0.85, glow: 0)
        }
        // Central optical aperture readout
        let irisBox = Rect2D(x: center.x - 20, y: center.y - 6.5, width: 40, height: 13)
        out.plinthText(liveTileValue(.gpu, readings: readings), irisBox, size: 7.6, least: 5.8,
                       F.ivory, alignment: .center, bold: true)

        // LOWER DECK: Continuous Horizontal 35 mm Perforated Cinema Film Strip (`y = 143..232`, 5 side-by-side frames!)
        let strip = Rect2D(x: r.x + 8, y: r.y + 143, width: r.width - 16, height: 85)
        out.roundedRect(strip, fill: contrast ? F.rivetShadow : F.sootCharcoal, cornerRadius: 2.0,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.9)
        // Top & bottom 35 mm sprocket perforations
        let sprocketCount = 22
        let spStep = (strip.width - 8) / Float(sprocketCount)
        for s in 0..<sprocketCount {
            let sx = strip.x + 4.5 + Float(s) * spStep
            for sy in [strip.y + 2.5, strip.maxY - 6.0] {
                out.roundedRect(Rect2D(x: sx, y: sy, width: max(2.5, spStep - 3.5), height: 3.5),
                                fill: F.rivetShadow, cornerRadius: 0.5,
                                border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.4)
            }
        }
        // 5 Side-by-Side Illuminated Cinema Frames (1 per GPU process!)
        let frameGap: Float = 3.0
        let frameW = (strip.width - 10.0 - frameGap * 4) / 5.0
        let frameY = strip.y + 9.0
        let frameH = strip.height - 18.0
        for idx in 0..<5 {
            let fx = strip.x + 5.0 + Float(idx) * (frameW + frameGap)
            let fr = Rect2D(x: fx, y: frameY, width: frameW, height: frameH)
            let row = idx < rows.count ? rows[idx] : nil
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let col = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.30, row!.fraction), highContrast: contrast) : F.brassDark)

            out.roundedRect(fr, fill: F.rivetShadow, cornerRadius: 1.5,
                            border: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.9) : col, borderWidth: 0.75)
            // Vertical optical exposure meter inside each cinema frame
            let barH = max(3, (frameH - 36) * frac)
            let barBox = Rect2D(x: fr.midX - 5.5, y: fr.y + 14, width: 11.0, height: frameH - 36)
            out.roundedRect(barBox, fill: F.sootCharcoal, cornerRadius: 1.0,
                            border: contrast ? F.ivory.opacity(0.4) : F.brassDark, borderWidth: 0.5)
            if row != nil {
                out.roundedRect(Rect2D(x: barBox.x + 1.2, y: barBox.maxY - 1.2 - barH, width: barBox.width - 2.4, height: barH),
                                fill: col, cornerRadius: 0.6)
            }
            out.plinthText("#\(idx + 1)", Rect2D(x: fr.x + 2, y: fr.y + 2, width: fr.width - 4, height: 10),
                           size: 5.8, least: 4.8, contrast ? F.ivory : F.parchment, alignment: .center, bold: true)
            let name = row?.name ?? (isPrimed ? "—" : "…")
            out.plinthText(name, Rect2D(x: fr.x + 2, y: fr.maxY - 21, width: fr.width - 4, height: 9.5),
                           size: 5.4, least: 4.6, F.ivory, alignment: .center)
            let val = row.map { M.formattedReading($0, for: .gpu) } ?? "—"
            out.plinthText(val, Rect2D(x: fr.x + 2, y: fr.maxY - 11, width: fr.width - 4, height: 9.5),
                           size: 5.8, least: 4.8, col, alignment: .center, bold: true)
        }
    }

    // MARK: - 4. SSD: 1910s Full-Deck Crossbar Telephone Switchboard Matrix

    private static func drawSSDMachine(_ out: inout PrimitiveEmitter, rows: [ZoneProcessRow],
                                       readings: CutawayReadings, load: Double, isPrimed: Bool,
                                       still: Bool, contrast: Bool, lowPower: Bool) {
        let r = frame
        let diskFrac = Float(readings.components[.disk]?.fraction ?? 0.5)

        // Upper Horizontal Storage Capacity Latch Bank (`16` physical bronze/verdigris flip-latches, `y = 35..60`)
        let bank = Rect2D(x: r.x + 8, y: r.y + 35, width: r.width - 16, height: 24)
        out.roundedRect(bank, fill: F.rivetShadow, cornerRadius: 2.0,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
        let latchCount = 16
        let usedLatches = Int((diskFrac * Float(latchCount)).rounded())
        let lw = (bank.width - 12 - Float(latchCount - 1) * 2.0) / Float(latchCount)
        for i in 0..<latchCount {
            let lx = bank.x + 6 + Float(i) * (lw + 2.0)
            let isUsed = i < usedLatches
            let lr = Rect2D(x: lx, y: bank.y + (isUsed ? 8.5 : 4.0), width: lw, height: isUsed ? 11.0 : 15.5)
            let col: ColorRGBA = contrast ? (isUsed ? F.ivory : F.sootCharcoal)
                : (isUsed ? F.amberWarm : F.verdigrisBright)
            out.roundedRect(lr, fill: col, cornerRadius: 0.8,
                            border: contrast ? F.ivory : F.rivetShadow, borderWidth: 0.45)
        }

        // Main 2D Orthogonal Crossbar Switchboard Matrix (`y = 65..228`)
        let matrix = Rect2D(x: r.x + 8, y: r.y + 65, width: r.width - 16, height: 163)
        out.roundedRect(matrix, fill: F.rivetShadow, cornerRadius: 2.4,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.85)

        let gridX0 = matrix.x + 86.0
        let gridX1 = matrix.maxX - 44.0
        let trunkCount = 8
        let trunkStep = (gridX1 - gridX0) / Float(trunkCount - 1)
        // 8 continuous vertical copper trunk lines running full height of the crossbar switchboard!
        for t in 0..<trunkCount {
            let tx = gridX0 + Float(t) * trunkStep
            out.line(from: Point2D(x: tx, y: matrix.y + 6), to: Point2D(x: tx, y: matrix.maxY - 6),
                     color: contrast ? F.ivory.opacity(0.35) : F.brassDark.opacity(0.8), width: 1.0, glow: 0)
            out.circle(.disk(Point2D(x: tx, y: matrix.y + 5), 1.3), fill: contrast ? F.ivory : F.brass)
            out.circle(.disk(Point2D(x: tx, y: matrix.maxY - 5), 1.3), fill: contrast ? F.ivory : F.brass)
        }

        // 5 Horizontal Subscriber Relay Tracks (each with independent Read & Write solenoid reeds!)
        let trackH = (matrix.height - 16) / 5.0
        for idx in 0..<5 {
            let ty = matrix.y + 8 + Float(idx) * trackH
            let row = idx < rows.count ? rows[idx] : nil
            let rBarY = ty + trackH * 0.34
            let wBarY = ty + trackH * 0.68

            // Left subscriber label plate
            let nameBox = Rect2D(x: matrix.x + 5, y: ty + 3, width: 72, height: 11)
            let pidBox = Rect2D(x: matrix.x + 5, y: ty + 15, width: 72, height: 9)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.5, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", pidBox, size: 5.2, least: 4.8, contrast ? F.ivory.opacity(0.75) : F.parchment)
            } else {
                out.plinthText("\(idx + 1). —", nameBox, size: 6.2, least: 5.0, F.parchment.opacity(0.5))
            }

            // Paired horizontal Read (verdigris) & Write (amber) selector bars crossing the 8 vertical trunks
            out.line(from: Point2D(x: gridX0 - 4, y: rBarY), to: Point2D(x: gridX1 + 4, y: rBarY),
                     color: contrast ? F.ivory.opacity(0.45) : F.verdigris.opacity(0.65), width: 1.0, glow: 0)
            out.line(from: Point2D(x: gridX0 - 4, y: wBarY), to: Point2D(x: gridX1 + 4, y: wBarY),
                     color: contrast ? F.ivory.opacity(0.45) : F.copper.opacity(0.65), width: 1.0, glow: 0)

            let reeds = M.ssdEngagedReeds(readLevel: Float(row?.fraction ?? 0),
                                          writeLevel: Float(row?.secondaryFraction ?? 0),
                                          active: row != nil)
            let rLit = min(trunkCount, Int((Double(reeds.read) / 10.0 * Double(trunkCount)).rounded()))
            let wLit = min(trunkCount, Int((Double(reeds.write) / 10.0 * Double(trunkCount)).rounded()))
            for t in 0..<trunkCount {
                let tx = gridX0 + Float(t) * trunkStep
                if t < rLit {
                    out.roundedRect(Rect2D(x: tx - 2.2, y: rBarY - 2.2, width: 4.4, height: 4.4),
                                    fill: contrast ? F.ivory : F.verdigrisBright, cornerRadius: 0.7)
                }
                if t < wLit {
                    out.roundedRect(Rect2D(x: tx - 2.2, y: wBarY - 2.2, width: 4.4, height: 4.4),
                                    fill: contrast ? F.ivory : F.amberWarm, cornerRadius: 0.7)
                }
            }

            // Right bus collar throughput readout
            let valBox = Rect2D(x: matrix.maxX - 42, y: ty + 6, width: 38, height: trackH - 12)
            let reading = row.map { M.formattedReading($0, for: .disk) } ?? (isPrimed ? "—" : "…")
            out.plinthText(reading, valBox, size: 6.4, least: 5.0,
                           row == nil ? F.parchment.opacity(0.5) : F.ivory, alignment: .trailing, bold: true)
        }
    }

    // MARK: - 5. NET: Left Brass Compressor Manifold + 5 Pneumatic Dispatch Tubes / Socket Plugboards

    private static func drawNETMachine(_ out: inout PrimitiveEmitter, rows: [ZoneProcessRow],
                                       readings: CutawayReadings, load: Double, isPrimed: Bool,
                                       socketsFallback: Bool, still: Bool, contrast: Bool, lowPower: Bool) {
        let r = frame
        let accent = contrast ? F.ivory : F.verdigrisBright

        // LEFT: Vertical Copper/Brass Air-Pressure Compressor Tank & Analog Dial Gauge (`x = 15..63, y = 41..233`)
        let tank = Rect2D(x: r.x + 8, y: r.y + 35, width: 46, height: r.height - 43)
        out.roundedRect(tank, fill: F.rivetShadow, cornerRadius: 3.0,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.85)
        // Analog brass vacuum/pressure dial at top of compressor tank
        let dialC = Point2D(x: tank.midX, y: tank.y + 24)
        let dialR: Float = 16.0
        out.circle(.disk(dialC, dialR + 1.2), fill: F.rivetShadow)
        out.circle(.disk(dialC, dialR), fill: F.sootCharcoal)
        out.circle(.disk(dialC, dialR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.4)
        for tick in 0...6 {
            let a = (-140.0 + Float(tick) * (280.0 / 6.0)) * .pi / 180 - .pi / 2
            out.line(from: .polar(dialC, dialR - 4.0, a), to: .polar(dialC, dialR - 1.5, a),
                     color: contrast ? F.ivory : F.parchment, width: 0.7, glow: 0)
        }
        let needleA = (-140.0 + Float(min(1, max(0, load))) * 280.0) * .pi / 180 - .pi / 2
        out.line(from: dialC, to: .polar(dialC, dialR - 3.5, needleA),
                 color: contrast ? F.ivory : F.amberWarm, width: 1.4, glow: 0)
        F.rivet(&out, at: dialC, radius: 1.8, cap: F.copper)

        // Vertical copper trunk pipe feeding 5 stopcock valves along right wall of tank
        let pipeX = tank.midX
        F.rod(&out, Point2D(x: pipeX, y: dialC.y + dialR + 4), Point2D(x: pipeX, y: tank.maxY - 12), gauge: 4.4, shadows: false)

        // RIGHT: 5 Horizontal Dispatch Bays branching straight out of the compressor stopcock valves!
        let bayX = tank.maxX + 6.0
        let bayW = r.maxX - 8.0 - bayX
        let slotH = (tank.height - 12.0) / 5.0
        for idx in 0..<5 {
            let row = idx < rows.count ? rows[idx] : nil
            let sy = tank.y + Float(idx) * (slotH + 3.0)
            let slot = Rect2D(x: bayX, y: sy, width: bayW, height: slotH)

            // Horizontal brass branch pipe & stopcock valve linking left compressor tank -> right tube/plugboard
            // Row 0 taps cleanly from the right brass fitting of the dial housing so no pipe crosses the gauge face!
            let startX = (slot.midY <= dialC.y + dialR + 2.0) ? (dialC.x + dialR) : pipeX
            out.line(from: Point2D(x: startX, y: slot.midY), to: Point2D(x: slot.x + 2, y: slot.midY),
                     color: contrast ? F.ivory : F.brass, width: 2.2, glow: 0)
            out.circle(.disk(Point2D(x: tank.maxX, y: slot.midY), 2.8), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: tank.maxX, y: slot.midY), 1.8),
                       fill: contrast ? F.ivory : (row != nil ? F.verdigrisBright : F.castIron))

            out.chamferRect(slot, cut: 1.5, fill: F.rivetShadow,
                            border: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.9) : F.brassDark, borderWidth: 0.7)
            let nameBox = Rect2D(x: slot.x + 5, y: slot.y + 2, width: slot.width - 52, height: 10.5)
            let valBox = Rect2D(x: slot.maxX - 46, y: slot.y + 2, width: 42, height: 10.5)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.4, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText(M.formattedReading(row, for: .network), valBox, size: 6.2, least: 4.8,
                               accent, alignment: .trailing, bold: true)
            } else {
                out.plinthText("\(idx + 1). \(isPrimed ? "—" : "…")", nameBox, size: 6.0, least: 5.0, F.parchment.opacity(0.5))
            }

            // Lower half of slot: either 10-jack socket plugboard OR twin glass pneumatic tubes!
            let instRect = Rect2D(x: slot.x + 5, y: slot.y + 14.5, width: slot.width - 10, height: slot.height - 17.5)
            if socketsFallback {
                let jacks = 10
                let step = instRect.width / Float(jacks)
                let lit = row.map { max($0.primaryValue > 0 ? 1 : 0, Int(($0.fraction * 10.0).rounded())) } ?? 0
                for j in 0..<jacks {
                    let jc = Point2D(x: instRect.x + (Float(j) + 0.5) * step, y: instRect.midY)
                    out.circle(.disk(jc, 3.1), fill: contrast ? F.ivory.opacity(0.6) : F.brassDark)
                    out.circle(.disk(jc, 2.3), fill: F.sootCharcoal)
                    if j < lit {
                        out.circle(.disk(jc, 1.3), fill: contrast ? F.ivory : F.steamBright)
                    }
                }
            } else {
                // Twin horizontal glass pneumatic bores (RX verdigris top, TX amber bottom)
                for (lane, frac, tint, arrow) in [
                    (Float(0), Float(row?.fraction ?? 0), F.verdigrisBright, "↓"),
                    (Float(1), Float(row?.secondaryFraction ?? (row?.fraction ?? 0) * 0.6), F.amberWarm, "↑")
                ] {
                    let ty = instRect.y + lane * (instRect.height * 0.52)
                    let th = max(5.2, instRect.height * 0.44)
                    out.plinthText(arrow, Rect2D(x: instRect.x, y: ty, width: 7, height: th),
                                   size: 5.4, least: 4.8, contrast ? F.ivory : tint, alignment: .center)
                    let bore = Rect2D(x: instRect.x + 8, y: ty + 0.6, width: instRect.width - 10, height: th - 1.2)
                    out.roundedRect(bore, fill: F.sootCharcoal, cornerRadius: 1.4,
                                    border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.5)
                    if row != nil && frac > 0.01 {
                        let px = bore.x + 2 + min(1, frac) * max(1, bore.width - 7)
                        out.roundedRect(Rect2D(x: px, y: bore.y + 0.8, width: 4.5, height: bore.height - 1.6),
                                        fill: contrast ? F.ivory : tint, cornerRadius: 0.8)
                        if !still {
                            out.flowPoint(at: Point2D(x: bore.midX, y: bore.midY),
                                          travel: SIMD2((lane == 0 ? 1 : -1) * (bore.width - 8), 0),
                                          rate: 0.45 + frac * 1.3, phase: Float(idx) * 0.17 + lane * 0.5,
                                          color: (contrast ? F.ivory : tint).opacity(0.85), diameter: 1.4, trail: 0.20)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 6. BAT / PWR: Upper Fusee / Watt Centrifugal Governor + 5 Vertical Steam/Energy Regulator Columns

    private static func drawBATMachine(_ out: inout PrimitiveEmitter, rows: [ZoneProcessRow],
                                       readings: CutawayReadings, load: Double, isPrimed: Bool,
                                       still: Bool, contrast: Bool, lowPower: Bool) {
        let r = frame
        let hasBattery = readings.hasBattery
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)

        // UPPER POWERHOUSE (`y = 35..112`, full width): Giant Walnut Barrel + Fusee OR Watt Centrifugal Steam Governor!
        let engineBox = Rect2D(x: r.x + 8, y: r.y + 35, width: r.width - 16, height: 74)
        out.roundedRect(engineBox, fill: F.rivetShadow, cornerRadius: 3.0,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.8)

        if hasBattery {
            let pct = Float(min(1, max(0, readings.components[.battery]?.fraction ?? 0.8)))
            // Left turned walnut mainspring barrel
            let barrel = Rect2D(x: engineBox.x + 18, y: engineBox.y + 12, width: 44, height: engineBox.height - 24)
            out.roundedRect(barrel, fill: contrast ? F.sootCharcoal : F.walnut, cornerRadius: 3.0,
                            border: contrast ? F.ivory : F.brass, borderWidth: 1.0)
            out.plinthText("\(Int((pct * 100).rounded()))%", barrel, size: 9.0, least: 6.5, F.ivory, alignment: .center, bold: true)
            // Right stepped conical brass fusee
            let fuseeX = engineBox.maxX - 48
            for step in 0..<6 {
                let w: Float = 44.0 - Float(step) * 5.2
                let sy = engineBox.maxY - 12 - Float(step) * 8.2
                let lit = Float(step) / 6.0 <= pct
                out.roundedRect(Rect2D(x: fuseeX - w / 2, y: sy - 6.8, width: w, height: 6.8),
                                fill: contrast ? (lit ? F.ivory : F.sootCharcoal) : (lit ? F.brassBright : F.castIron),
                                cornerRadius: 1.0, border: F.rivetShadow, borderWidth: 0.45)
            }
            // Angled brass fusee chain linking barrel to active cone groove
            let chainY = engineBox.maxY - 16 - pct * 40
            out.line(from: Point2D(x: barrel.maxX, y: barrel.midY), to: Point2D(x: fuseeX - 16, y: chainY),
                     color: contrast ? F.ivory : F.amberWarm, width: 1.8, glow: 0)
        } else {
            // Desktop Watt Centrifugal Steam Governor & Spoked Flywheel
            let flyC = Point2D(x: engineBox.x + 48, y: engineBox.midY)
            let flyR: Float = 27.0
            out.circle(.disk(flyC, flyR + 1.5), fill: F.rivetShadow)
            out.circle(.disk(flyC, flyR), fill: F.sootCharcoal)
            out.circle(.disk(flyC, flyR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 2.2)
            let spin = still ? GPURotor() : GPURotor(rate: Float(0.30 + 1.45 * load))
            out.rotating(about: flyC, rotor: spin) { out in
                for k in 0..<6 {
                    let a = Float(k) * (.pi / 3)
                    out.line(from: .polar(flyC, 4, a), to: .polar(flyC, flyR - 2, a),
                             color: contrast ? F.ivory : heat, width: 1.8, glow: 0)
                }
            }
            F.jewel(&out, at: flyC, radius: 2.4)
            // Connecting piston shaft -> bevel gearbox collar on the Watt flyball vertical spindle
            let govX = engineBox.maxX - 52
            let collarY = engineBox.maxY - 14 - Float(min(1, max(0, load))) * 14
            F.rod(&out, Point2D(x: flyC.x + flyR, y: flyC.y), Point2D(x: govX, y: flyC.y), gauge: 2.6, shadows: false)
            F.rod(&out, Point2D(x: govX, y: engineBox.y + 8), Point2D(x: govX, y: engineBox.maxY - 8), gauge: 2.4, shadows: false)
            // Bevel coupling housing joining horizontal drive shaft to vertical spindle
            out.chamferRect(Rect2D(x: govX - 4.5, y: flyC.y - 4.5, width: 9.0, height: 9.0), cut: 1.4,
                            fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75)
            // Sliding brass throttle collar on lower spindle
            out.roundedRect(Rect2D(x: govX - 4.0, y: collarY - 2.5, width: 8.0, height: 5.0),
                            fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.8)
            let spread: Float = 10.0 + Float(min(1, max(0, load))) * 16.0
            let ballY = engineBox.maxY - 24 - Float(min(1, max(0, load))) * 20
            for side: Float in [-1, 1] {
                let ball = Point2D(x: govX + side * spread, y: ballY)
                // Upper suspension arm & lower Watt parallelogram link to sliding throttle collar
                out.line(from: Point2D(x: govX, y: engineBox.y + 10), to: ball, color: contrast ? F.ivory : F.brass, width: 1.2, glow: 0)
                out.line(from: ball, to: Point2D(x: govX, y: collarY), color: contrast ? F.ivory.opacity(0.75) : F.brassDark, width: 1.0, glow: 0)
                out.circle(.disk(ball, 5.2), fill: F.rivetShadow)
                out.circle(.disk(ball, 4.2), fill: contrast ? F.ivory : heat)
            }
        }

        // LOWER MANIFOLD: 5 Side-by-Side Vertical Brass Energy/Steam Regulator Columns (`y = 115..228`)!
        let colGap: Float = 4.0
        let colW = (r.width - 16 - colGap * 4) / 5.0
        let colY = r.y + 115
        let colH = r.maxY - 8 - colY
        // Horizontal copper feeder busbar bridging powerhouse into all 5 vertical columns
        out.line(from: Point2D(x: r.x + 14, y: colY - 3.0), to: Point2D(x: r.maxX - 14, y: colY - 3.0),
                 color: contrast ? F.ivory : F.copper, width: 2.4, glow: 0)

        for idx in 0..<5 {
            let cx = r.x + 8 + Float(idx) * (colW + colGap)
            let cr = Rect2D(x: cx, y: colY, width: colW, height: colH)
            let row = idx < rows.count ? rows[idx] : nil
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let col = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.30, row!.fraction), highContrast: contrast) : F.brassDark)

            // Brass valve tap from feeder busbar into column top
            out.circle(.disk(Point2D(x: cr.midX, y: colY - 3.0), 2.2), fill: col)

            out.chamferRect(cr, cut: 1.8, fill: F.rivetShadow,
                            border: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.9) : col, borderWidth: 0.75)
            out.plinthText("#\(idx + 1)", Rect2D(x: cr.x + 2, y: cr.y + 2.5, width: cr.width - 4, height: 10),
                           size: 5.8, least: 4.8, contrast ? F.ivory : F.parchment, alignment: .center, bold: true)

            // Vertical glass steam/energy sight-glass cylinder with rising brass piston
            let tube = Rect2D(x: cr.midX - 6.5, y: cr.y + 15, width: 13.0, height: cr.height - 42)
            out.roundedRect(tube, fill: F.sootCharcoal, cornerRadius: 2.0,
                            border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.6)
            for tick in 1...4 {
                let ty = tube.y + Float(tick) * tube.height / 5.0
                out.line(from: Point2D(x: tube.x + 1, y: ty), to: Point2D(x: tube.x + 3.5, y: ty),
                         color: contrast ? F.ivory.opacity(0.4) : F.brassDark, width: 0.5, glow: 0)
            }
            if row != nil {
                let fillH = max(4, (tube.height - 3) * frac)
                out.roundedRect(Rect2D(x: tube.x + 1.6, y: tube.maxY - 1.5 - fillH, width: tube.width - 3.2, height: fillH),
                                fill: col, cornerRadius: 1.0)
                // Brass piston head capping the column
                out.roundedRect(Rect2D(x: tube.x + 0.8, y: tube.maxY - 3.5 - fillH, width: tube.width - 1.6, height: 3.0),
                                fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.6)
            }
            let name = row?.name ?? (isPrimed ? "—" : "…")
            out.plinthText(name, Rect2D(x: cr.x + 2, y: cr.maxY - 24, width: cr.width - 4, height: 10),
                           size: 5.4, least: 4.6, F.ivory, alignment: .center)
            let val = row.map { M.formattedReading($0, for: .battery) } ?? "—"
            out.plinthText(val, Rect2D(x: cr.x + 2, y: cr.maxY - 12.5, width: cr.width - 4, height: 10),
                           size: 5.8, least: 4.8, col, alignment: .center, bold: true)
        }
    }
}
