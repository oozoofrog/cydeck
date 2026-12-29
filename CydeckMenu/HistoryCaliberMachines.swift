import CydeckCore
import Foundation
import Swiftal
import simd

/// Renders six mechanically rational, closed-kinematic-chain full-caliber DEM machines (`244 × 236 pt` inside the
/// `258 × 248 pt` watch mainplate, `280 pt` window ±0 px), split into independent articulated GPU sub-assemblies
/// (`chassis`, `seed`, `busA`, `busB`, `stage(0..4)`) so each subsystem deploys along its own real mechanical tracks:
///
/// 1. `CPU`: Meshing input gear + journaled Leibniz drum (`.seed`) → 90° bevel miter gearbox + vertical spline arbor
///    (`.busA`) → left stanchion & divider (`.busB`) → 5 rack-and-pinion carriages sliding leftward (`.stage(0..4)`).
/// 2. `MEM`: Bolted screw-press cylinder & spring (`.seed`) → vertical fulcrum post (`.busA`) + unified right brass
///    ledger plate (`.busB`) → 5 bronze cam-weights & ruby bell-crank calipers stacking bottom-up (`.stage(4..0)`).
/// 3. `GPU`: Bridge-mounted geared 7-blade iris & condenser (`.seed`) → left & right spoked cinema film reels telescoping
///    outward symmetrically (`.busA`, `.busB`) → 5 continuous 35 mm cinema film frames sweeping left-to-right (`.stage(0..4)`).
/// 4. `SSD`: Axle-mounted 16-shutter capacity drum + left linkage bracket (`.seed`) → bolted busbars + 8 vertical copper
///    trunks (`.busA`) + coil/spring stanchions (`.busB`) → 5 R/W solenoid relay tracks engaging rightward (`.stage(0..4)`).
/// 5. `NET`: Bottom crank + piston pump + vertical supply header + Bourdon dial (`.seed`) → right exhaust collector
///    (`.busA`) → 5 double-flanged twin glass pneumatic tubes (or 10-jack plugboards) telescoping rightward (`.stage(0..4)`).
/// 6. `BAT`/`PWR`: Spoked flywheel + Watt governor + bell-crank rocker / barrel + fusee (`.seed`) → copper header + inline
///    throttle valve (`.busA`) + bottom condensate rail (`.busB`) → 5 bolted sight-glass cylinders descending left-to-right (`.stage(0..4)`).
enum HistoryCaliberMachines {
    private typealias F = HistoryFoundry
    private typealias M = HistoryProcessBayMechanisms

    /// Contoured full-caliber workspace bounds inside `HistoryBoard.size` (`258 × 248 pt`).
    static let frame = Rect2D(x: 7, y: 6, width: 244, height: 236)
    /// Engraved top zone nameplate & live-reading crown plaque seated inside `frame`.
    static let crownRect = Rect2D(x: frame.x + 15, y: frame.y + 7, width: frame.width - 30, height: 22)
    /// Recessed interior cast-iron movement bed inside `frame`.
    private static let bed = Rect2D(x: frame.x + 8, y: frame.y + 33, width: frame.width - 16, height: frame.height - 41)

    /// Articulated rigid sub-assembly slots mapped 1-to-1 onto `HistoryProcessBayLayer`.
    enum Part: Equatable, Sendable {
        case chassis, seed, busA, busB
        case stage(Int)
    }

    // MARK: - Mainplate Chassis, Gimbal Clamps & Top Crown

    /// Contoured octagonal brass watch mainplate housing with recessed movement cavity.
    static func drawCaliberFrame(_ out: inout PrimitiveEmitter, zone: MetricID, load: Double,
                                 contrast: Bool, lowPower: Bool) {
        let r = frame
        let rim = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        out.chamferRect(r.expanded(1.4), cut: 9.0, fill: F.rivetShadow)
        out.chamferRect(r, cut: 8.2, fill: contrast ? F.rivetShadow : F.sootCharcoal,
                        border: rim, borderWidth: 1.25)
        out.chamferRect(r.expanded(-2.2), cut: 6.8, fill: .clear,
                        border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.65)
        for rx in [r.x + 8, r.maxX - 8] {
            out.line(from: Point2D(x: rx, y: r.y + 12), to: Point2D(x: rx, y: r.maxY - 12),
                     color: contrast ? F.ivory.opacity(0.22) : F.brassDark.opacity(0.35), width: 1.0, glow: 0)
        }
        out.roundedRect(bed, fill: F.rivetShadow, cornerRadius: 2.5,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75)
    }

    /// Stage 3 (`.link`): 9 o'clock & 3 o'clock machined brass Gimbal Cradle trunnion coupling clamps anchoring
    /// the raised watch caliber rigidly into the stationary outer Gimbal Cradle.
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
        for by: Float in [r.y - 1.2, r.maxY + 1.2] {
            F.girder(&out, Point2D(x: r.x + 22, y: by), Point2D(x: r.maxX - 22, y: by), width: 2.0)
        }
    }

    /// Engraved top crown plaque showing the zone badge, real hardware telemetry title, live reading, and retract detent.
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
        let badgeW: Float = 36.0
        let badge = Rect2D(x: box.x + 3.2, y: box.y + 3.0, width: badgeW, height: box.height - 6.0)
        out.plinthPlate(title, badge, alignment: .center, metal: accent, contrast: contrast, lowPower: lowPower)
        let subBox = Rect2D(x: badge.maxX + 4.5, y: box.y + 3.0, width: max(30, box.width - badgeW - 64.0), height: box.height - 6.0)
        out.plinthText(subtitle, subBox, size: 6.6, least: 5.0, contrast ? F.ivory : F.parchment, alignment: .leading, bold: true)
        let valBox = Rect2D(x: box.maxX - 56.0, y: box.y + 3.0, width: 42.0, height: box.height - 6.0)
        out.plinthText(liveValue, valBox, size: 7.2, least: 5.4, contrast ? F.ivory : accent, alignment: .trailing, bold: true)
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

    private static func drawPillowBlock(_ out: inout PrimitiveEmitter, at center: Point2D,
                                        width: Float = 6.5, height: Float = 10.0,
                                        accent: ColorRGBA, contrast: Bool) {
        let block = Rect2D(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        out.chamferRect(block.expanded(0.4), cut: 1.0, fill: F.rivetShadow)
        out.chamferRect(block, cut: 0.8, fill: contrast ? F.sootCharcoal : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.65)
        out.circle(.disk(center, 1.8), fill: F.rivetShadow)
        out.circle(.disk(center, 1.1), fill: contrast ? F.ivory : accent)
    }

    private static func drawPipeFlange(_ out: inout PrimitiveEmitter, x: Float, midY: Float,
                                       height: Float, contrast: Bool) {
        let fl = Rect2D(x: x - 1.8, y: midY - height / 2, width: 3.6, height: height)
        out.roundedRect(fl, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.6,
                        border: F.rivetShadow, borderWidth: 0.45)
    }

    // MARK: - Sub-Assembly Dispatch Entry Point

    static func drawPart(_ out: inout PrimitiveEmitter,
                         part: Part,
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
        if case .chassis = part {
            drawCaliberFrame(&out, zone: zone, load: load, contrast: contrast, lowPower: lowPower)
            return
        }
        switch zone {
        case .cpu:
            drawCPUPart(&out, part: part, rows: rows, load: load, isPrimed: isPrimed, still: still, contrast: contrast)
        case .memory:
            drawMEMPart(&out, part: part, rows: rows, pressure: pressure, load: load, isPrimed: isPrimed, contrast: contrast)
        case .gpu:
            drawGPUPart(&out, part: part, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                        still: still, contrast: contrast, lowPower: lowPower)
        case .disk:
            drawSSDPart(&out, part: part, rows: rows, readings: readings, isPrimed: isPrimed, contrast: contrast)
        case .network:
            drawNETPart(&out, part: part, rows: rows, load: load, isPrimed: isPrimed,
                        socketsFallback: socketsFallback, still: still, contrast: contrast)
        case .battery:
            drawBATPart(&out, part: part, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                        still: still, contrast: contrast)
        }
    }

    // MARK: - 1. CPU: Geared Leibniz Stepped-Drum + Vertical Spline-Arbor Rack-and-Pinion Lathe

    private static func drawCPUPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    load: Double, isPrimed: Bool, still: Bool, contrast: Bool) {
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        let axleY = bed.y + 26.0
        let leftR: Float = 11.5
        let pinR: Float = 6.5
        let leftG = Point2D(x: bed.x + 15.0, y: axleY)
        let pinG = Point2D(x: leftG.x + leftR + pinR - 0.5, y: axleY)
        let splineX = bed.maxX - 44.0
        let drumLeft = pinG.x + pinR + 5.0
        let drumRight = splineX - 11.0
        let arborBot = bed.maxY - 6.0
        let deckTop = bed.y + 52.0
        let railX0 = bed.x + 86.0
        let railX1 = splineX - 5.5
        let rowH = (bed.maxY - 8 - deckTop) / 5.0

        switch part {
        case .chassis:
            break
        case .seed:
            // Upper Leibniz Stepped Drum + meshing input gear & pinion + pillow blocks + master summing yoke
            F.girder(&out, Point2D(x: bed.x + 4, y: axleY), Point2D(x: drumLeft + 2, y: axleY), width: 4.0)
            let rate: Float = still ? 0 : Float(0.28 + 1.35 * load)
            let ratio = leftR / pinR
            F.bayMiniGear(&out, center: leftG, radius: leftR, teeth: 14, color: heat, contrast: contrast,
                          rotor: still ? GPURotor() : GPURotor(rate: rate), pawlLocked: still)
            F.bayMiniGear(&out, center: pinG, radius: pinR, teeth: 8, color: contrast ? F.ivory : F.verdigrisBright,
                          contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: -rate * ratio), pawlLocked: still)
            F.jewel(&out, at: leftG, radius: 1.9)
            F.jewel(&out, at: pinG, radius: 1.5)
            F.rod(&out, Point2D(x: pinG.x, y: axleY), Point2D(x: splineX - 6, y: axleY), gauge: 3.0, shadows: false)

            let cyl = Rect2D(x: drumLeft, y: bed.y + 8, width: max(40, drumRight - drumLeft), height: 36)
            out.roundedRect(cyl.expanded(0.6), fill: F.rivetShadow, cornerRadius: 2.2)
            out.roundedRect(cyl, fill: contrast ? F.sootCharcoal : F.castIron, cornerRadius: 2.0,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.85,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.28, 0.52))
            for step in 0..<9 {
                let frac = Float(step + 1) / 9.0
                let sy = cyl.y + 3.0 + Float(step) * ((cyl.height - 6.0) / 8.0)
                let ribLen = (cyl.width - 8.0) * (0.20 + 0.80 * frac)
                let lit = Double(frac) <= max(0.12, load)
                let col: ColorRGBA = contrast ? F.ivory.opacity(lit ? 1 : 0.35)
                    : (lit ? heat : F.brassDark.opacity(0.7))
                out.line(from: Point2D(x: cyl.x + 4, y: sy), to: Point2D(x: cyl.x + 4 + ribLen, y: sy),
                         color: col, width: lit ? 1.45 : 0.85, glow: 0)
            }
            drawPillowBlock(&out, at: Point2D(x: cyl.x - 1.5, y: axleY), width: 5.5, height: 14, accent: F.brassBright, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: cyl.maxX + 1.5, y: axleY), width: 5.5, height: 14, accent: F.brassBright, contrast: contrast)
            let guideY = cyl.y - 3.5
            out.line(from: Point2D(x: cyl.x - 2, y: guideY), to: Point2D(x: cyl.maxX + 2, y: guideY),
                     color: contrast ? F.ivory.opacity(0.65) : HistoryMovement.steel, width: 1.4, glow: 0)
            let masterX = cyl.x + 5 + Float(min(1, max(0, load))) * (cyl.width - 10)
            out.line(from: Point2D(x: masterX, y: guideY), to: Point2D(x: masterX, y: cyl.maxY + 2),
                     color: heat, width: 1.8, glow: 0)
            out.chamferRect(Rect2D(x: masterX - 4.0, y: guideY - 2.6, width: 8.0, height: 5.2), cut: 1.0,
                            fill: contrast ? F.ivory : F.brassBright, border: F.rivetShadow, borderWidth: 0.5)

        case .busA:
            // 90° bevel miter gearbox + continuous spiraled vertical blued-steel spline arbor + bottom thrust bearing
            F.rod(&out, Point2D(x: splineX, y: axleY), Point2D(x: splineX, y: arborBot), gauge: 2.8, shadows: false)
            for k in 0..<18 {
                let fy = axleY + 8 + Float(k) * ((arborBot - axleY - 12) / 17.0)
                out.line(from: Point2D(x: splineX - 1.3, y: fy - 1.0), to: Point2D(x: splineX + 1.3, y: fy + 1.0),
                         color: contrast ? F.ivory.opacity(0.5) : HistoryMovement.blued, width: 0.75, glow: 0)
            }
            let miter = Rect2D(x: splineX - 6.5, y: axleY - 6.5, width: 13.0, height: 13.0)
            out.chamferRect(miter.expanded(0.5), cut: 2.0, fill: F.rivetShadow)
            out.chamferRect(miter, cut: 1.8, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.85)
            out.line(from: Point2D(x: miter.x + 2.5, y: miter.maxY - 2.5), to: Point2D(x: miter.maxX - 2.5, y: miter.y + 2.5),
                     color: heat, width: 1.4, glow: 0)
            F.jewel(&out, at: Point2D(x: splineX, y: axleY), radius: 1.5)
            drawPillowBlock(&out, at: Point2D(x: splineX, y: arborBot), width: 10.0, height: 6.0, accent: F.brassBright, contrast: contrast)

        case .busB:
            // Horizontal dividing bridge + vertical left journal stanchion bar
            F.girder(&out, Point2D(x: bed.x + 3, y: deckTop - 3), Point2D(x: bed.maxX - 3, y: deckTop - 3), width: 2.6)
            out.line(from: Point2D(x: railX0, y: deckTop), to: Point2D(x: railX0, y: bed.maxY - 4),
                     color: contrast ? F.ivory.opacity(0.45) : F.brassDark, width: 2.2, glow: 0)

        case .stage(let idx):
            let y = deckTop + Float(idx) * rowH
            let row = idx < rows.count ? rows[idx] : nil
            let midY = y + rowH / 2
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let rowColor = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.28, row!.fraction), highContrast: contrast) : F.brassDark)

            if idx > 0 {
                out.line(from: Point2D(x: bed.x + 4, y: y), to: Point2D(x: bed.maxX - 4, y: y),
                         color: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.45), width: 0.6, glow: 0)
            }
            let nameBox = Rect2D(x: bed.x + 5, y: y + 2.5, width: 77, height: 11.5)
            let pidBox = Rect2D(x: bed.x + 5, y: y + 14.0, width: 77, height: 9.0)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.7, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", pidBox, size: 5.3, least: 4.8, contrast ? F.ivory.opacity(0.75) : F.parchment)
            } else {
                out.plinthText("\(idx + 1). —", nameBox, size: 6.2, least: 5.0, F.parchment.opacity(0.5))
            }

            drawPillowBlock(&out, at: Point2D(x: railX0, y: midY), width: 4.4, height: 9.0, accent: F.brass, contrast: contrast)
            let takeoff = Rect2D(x: splineX - 4.2, y: midY - 4.2, width: 8.4, height: 8.4)
            out.chamferRect(takeoff, cut: 1.0, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: row == nil ? F.brassDark : rowColor, borderWidth: 0.65)
            out.circle(.disk(Point2D(x: splineX, y: midY), 1.3), fill: row == nil ? F.brassDark : rowColor)

            out.line(from: Point2D(x: railX0 + 2, y: midY), to: Point2D(x: splineX - 4, y: midY),
                     color: contrast ? F.ivory.opacity(0.5) : HistoryMovement.blued, width: 2.0, glow: 0)
            let toothCount = 14
            for t in 1..<toothCount {
                let tx = railX0 + 3 + Float(t) * ((railX1 - railX0 - 4) / Float(toothCount))
                out.line(from: Point2D(x: tx, y: midY - 3.2), to: Point2D(x: tx, y: midY - 1.2),
                         color: contrast ? F.ivory.opacity(0.45) : F.brassDark, width: 0.6, glow: 0)
            }
            if let row {
                let cx = railX0 + 6 + frac * max(1, (railX1 - railX0) - 10)
                out.line(from: Point2D(x: railX0 + 2, y: midY), to: Point2D(x: cx, y: midY),
                         color: rowColor, width: 2.0, glow: 0)
                let carriage = Rect2D(x: cx - 4.0, y: midY - 6.8, width: 8.0, height: 13.6)
                out.chamferRect(carriage.expanded(0.4), cut: 1.1, fill: F.rivetShadow)
                out.chamferRect(carriage, cut: 0.9, fill: rowColor, border: F.ivory.opacity(0.8), borderWidth: 0.55)
                out.circle(.disk(Point2D(x: cx, y: midY), 1.4), fill: F.rivetShadow)
            }
            let valBox = Rect2D(x: splineX + 6.5, y: midY - 6.5, width: bed.maxX - (splineX + 10.0), height: 13.0)
            let reading = row.map { M.formattedReading($0, for: .cpu) } ?? (isPrimed ? "—" : "…")
            out.plinthText(reading, valBox, size: 6.6, least: 5.0, row == nil ? F.parchment.opacity(0.5) : rowColor, alignment: .trailing, bold: true)
        }
    }

    // MARK: - 2. MEM: Bolted Screw-Press Hydraulic Cam-Tower & Fulcrum Bell-Crank Caliper Ledger

    private static func drawMEMPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    pressure: Double?, load: Double, isPrimed: Bool, contrast: Bool) {
        let springCol: ColorRGBA = contrast ? F.ivory
            : (pressure ?? 0) >= 0.9 ? F.rustBright
            : (pressure ?? 0) >= 0.4 ? F.amberWarm : F.verdigrisBright

        let tower = Rect2D(x: bed.x + 4, y: bed.y + 4, width: 78, height: bed.height - 8)
        let topCrossheadY = tower.y + 9.0
        let botAnvilY = tower.maxY - 9.0
        let cavityTop = topCrossheadY + 5.0
        let cavityBot = botAnvilY - 4.5
        let cavityH = cavityBot - cavityTop

        let weights: [Float] = (0..<5).map { i in
            guard i < rows.count else { return 0.25 }
            return max(0.30, Float(rows[i].fraction))
        }
        let totalW = max(1, weights.reduce(0, +))
        let fillRatio = Float(min(0.76, max(0.42, load * 0.85)))
        let stackTotalH = cavityH * fillRatio

        var discRects: [Rect2D] = Array(repeating: .zero, count: 5)
        var cursorY = cavityBot
        for idx in (0..<5).reversed() {
            let row = idx < rows.count ? rows[idx] : nil
            let dh = max(11.5, stackTotalH * (weights[idx] / totalW) - 1.6)
            let dy = cursorY - dh
            let wFrac = row != nil ? (0.56 + 0.36 * Float(min(1, max(0, row!.fraction)))) : 0.44
            let dw = (tower.width - 18.0) * wFrac
            discRects[idx] = Rect2D(x: tower.midX - dw / 2, y: dy, width: dw, height: dh)
            cursorY = dy - 1.6
        }
        let fulcrumX = tower.maxX + 8.5
        let ledgerX = fulcrumX + 8.0
        let ledger = Rect2D(x: ledgerX, y: tower.y + 4, width: bed.maxX - 4 - ledgerX, height: tower.height - 8)
        let slotH = (ledger.height - 8.0) / 5.0

        switch part {
        case .chassis:
            break
        case .seed:
            // Bolted screw-press tie-rods, central steel arbor, top crosshead, tension screw, bottom anvil, helical spring
            for gx in [tower.x + 5.0, tower.maxX - 5.0] {
                F.rod(&out, Point2D(x: gx, y: tower.y + 4), Point2D(x: gx, y: tower.maxY - 4), gauge: 2.4, shadows: false)
            }
            out.line(from: Point2D(x: tower.midX, y: tower.y + 3), to: Point2D(x: tower.midX, y: tower.maxY - 3),
                     color: contrast ? F.ivory.opacity(0.6) : HistoryMovement.steel, width: 2.6, glow: 0)
            let crosshead = Rect2D(x: tower.x + 1, y: topCrossheadY - 4.0, width: tower.width - 2, height: 8.0)
            out.chamferRect(crosshead, cut: 1.2, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.75)
            out.chamferRect(Rect2D(x: tower.midX - 8.0, y: tower.y + 0.5, width: 16.0, height: 5.5), cut: 1.0,
                            fill: contrast ? F.ivory : F.brassBright, border: F.rivetShadow, borderWidth: 0.5)
            let anvil = Rect2D(x: tower.x + 1, y: botAnvilY - 4.0, width: tower.width - 2, height: 8.0)
            out.chamferRect(anvil, cut: 1.2, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.75)
            for rx in [tower.x + 5.0, tower.maxX - 5.0] {
                F.rivet(&out, at: Point2D(x: rx, y: topCrossheadY), radius: 1.3, cap: F.brassBright)
                F.rivet(&out, at: Point2D(x: rx, y: botAnvilY), radius: 1.3, cap: F.brassBright)
            }
            let springTop = cavityTop + 3.0
            let springBot = max(springTop + 14.0, cursorY - 1.0)
            out.roundedRect(Rect2D(x: tower.midX - 15, y: cavityTop, width: 30, height: 3.5),
                            fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.7)
            out.roundedRect(Rect2D(x: tower.midX - 17, y: springBot, width: 34, height: 3.5),
                            fill: springCol, cornerRadius: 0.7, border: F.rivetShadow, borderWidth: 0.45)
            let coils = 8
            var springPts: [Point2D] = [Point2D(x: tower.midX, y: springTop)]
            for k in 1..<coils {
                let t = Float(k) / Float(coils)
                let sx = tower.midX + (k.isMultiple(of: 2) ? -12.5 : 12.5)
                let sy = springTop + t * (springBot - springTop)
                springPts.append(Point2D(x: sx, y: sy))
            }
            springPts.append(Point2D(x: tower.midX, y: springBot))
            out.path(springPts, color: F.rivetShadow, width: 3.0)
            out.path(springPts, color: springCol, width: 1.6)

        case .busA:
            // Continuous vertical steel fulcrum post anchored into top & bottom brass brackets
            F.rod(&out, Point2D(x: fulcrumX, y: topCrossheadY), Point2D(x: fulcrumX, y: botAnvilY), gauge: 2.2, shadows: false)
            drawPillowBlock(&out, at: Point2D(x: fulcrumX, y: topCrossheadY), width: 6.5, height: 5.5, accent: F.brass, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: fulcrumX, y: botAnvilY), width: 6.5, height: 5.5, accent: F.brass, contrast: contrast)

        case .busB:
            // ONE unified bolted cast-iron engraved scale ledger plate
            out.chamferRect(ledger, cut: 2.0, fill: F.sootCharcoal,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.8)
            if !contrast {
                for (lx, ly) in [(ledger.x + 3.5, ledger.y + 3.5), (ledger.maxX - 3.5, ledger.y + 3.5),
                                 (ledger.x + 3.5, ledger.maxY - 3.5), (ledger.maxX - 3.5, ledger.maxY - 3.5)] {
                    F.rivet(&out, at: Point2D(x: lx, y: ly), radius: 0.9, cap: F.brass)
                }
            }

        case .stage(let idx):
            let row = idx < rows.count ? rows[idx] : nil
            let disc = discRects[idx]
            let metal: ColorRGBA = contrast ? F.ivory
                : (row == nil ? F.castIron : (idx == 0 ? F.amberWarm : F.copper))
            out.roundedRect(Rect2D(x: tower.midX - 7, y: disc.maxY - 0.8, width: 14, height: 2.2),
                            fill: contrast ? F.ivory.opacity(0.6) : F.brassDark, cornerRadius: 0.4)
            out.chamferRect(disc.expanded(0.45), cut: 2.0, fill: F.rivetShadow)
            out.chamferRect(disc, cut: 1.8, fill: contrast ? F.sootCharcoal : metal,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(metal, 0.34, 0.50))
            out.line(from: Point2D(x: disc.x + 2, y: disc.midY), to: Point2D(x: disc.maxX - 2, y: disc.midY),
                     color: F.rivetShadow.opacity(0.55), width: 0.85, glow: 0)
            out.plinthText("\(idx + 1)", disc, size: 6.2, least: 5.0,
                           contrast ? F.ivory : F.rivetShadow, alignment: .center, bold: true)

            let sy = ledger.y + 4.0 + Float(idx) * slotH
            let midY = sy + slotH / 2
            if idx > 0 {
                out.line(from: Point2D(x: ledger.x + 3, y: sy), to: Point2D(x: ledger.maxX - 3, y: sy),
                         color: contrast ? F.ivory.opacity(0.3) : F.brassDark.opacity(0.65), width: 0.65, glow: 0)
            }
            let pivotY = (disc.midY + midY) * 0.5
            let armPts = [
                Point2D(x: disc.maxX - 1.0, y: disc.midY),
                Point2D(x: fulcrumX, y: pivotY),
                Point2D(x: ledger.x + 2.5, y: midY)
            ]
            out.path(armPts, color: F.rivetShadow, width: 2.4)
            out.path(armPts, color: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.95) : (row == nil ? F.brassDark : F.brassBright), width: 1.15)
            out.circle(.disk(Point2D(x: disc.maxX, y: disc.midY), 1.5), fill: contrast ? F.ivory : (row == nil ? F.castIron : springCol))
            out.circle(.disk(Point2D(x: fulcrumX, y: pivotY), 2.3), fill: F.rivetShadow)
            F.jewel(&out, at: Point2D(x: fulcrumX, y: pivotY), radius: 1.3)
            out.circle(.disk(Point2D(x: ledger.x + 2.5, y: midY), 1.4), fill: contrast ? F.ivory : (idx == 0 && row != nil ? springCol : F.brassBright))

            let nameBox = Rect2D(x: ledger.x + 7, y: sy + 3.0, width: ledger.width - 12, height: 11.5)
            let metaBox = Rect2D(x: ledger.x + 7, y: sy + 16.0, width: ledger.width - 54, height: 10.0)
            let valBox = Rect2D(x: ledger.maxX - 48, y: sy + 14.5, width: 43, height: 12.0)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.7, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", metaBox, size: 5.3, least: 4.8, contrast ? F.ivory.opacity(0.75) : F.parchment)
                out.plinthText(M.formattedReading(row, for: .memory), valBox, size: 6.7, least: 5.0,
                               idx == 0 ? springCol : F.brassBright, alignment: .trailing, bold: true)
            } else {
                out.plinthText("\(idx + 1). \(isPrimed ? "—" : "…")", nameBox, size: 6.2, least: 5.0, F.parchment.opacity(0.5))
            }
        }
    }

    // MARK: - 3. GPU: Unbroken Continuous 35 mm Cinema Film Loop & Bridge-Mounted 7-Blade Iris

    private static func drawGPUPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    readings: CutawayReadings, load: Double, isPrimed: Bool,
                                    still: Bool, contrast: Bool, lowPower: Bool) {
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)
        let reelY = bed.y + 44.0
        let leftReel = Point2D(x: bed.x + 34.0, y: reelY)
        let rightReel = Point2D(x: bed.maxX - 34.0, y: reelY)
        let center = Point2D(x: bed.midX, y: reelY + 3.0)
        let reelR: Float = 22.0
        let irisR: Float = 34.0
        let reelRate: Float = still ? 0 : Float(0.22 + 1.20 * load)
        let strip = Rect2D(x: bed.x + 6, y: bed.y + 105, width: bed.width - 12, height: bed.height - 110)
        let leftRoller = Point2D(x: strip.x + 9.0, y: strip.y - 4.0)
        let rightRoller = Point2D(x: strip.maxX - 9.0, y: strip.y - 4.0)
        let filmCol = contrast ? F.ivory.opacity(0.85) : F.amberWarm.opacity(0.85)

        func drawReelWing(reel: Point2D, roller: Point2D, isLeft: Bool) {
            F.girder(&out, Point2D(x: isLeft ? bed.x + 4 : center.x, y: reelY),
                     Point2D(x: isLeft ? center.x : bed.maxX - 4, y: reelY), width: 4.8)
            F.girder(&out, Point2D(x: roller.x, y: reelY), Point2D(x: roller.x, y: strip.maxY - 2), width: 2.6)
            let ribbon = isLeft ? [
                Point2D(x: reel.x - reelR + 2, y: reel.y + 6),
                Point2D(x: roller.x - 4.5, y: roller.y),
                Point2D(x: strip.x + 2, y: strip.y + 6)
            ] : [
                Point2D(x: strip.maxX - 2, y: strip.y + 6),
                Point2D(x: roller.x + 4.5, y: roller.y),
                Point2D(x: reel.x + reelR - 2, y: reel.y + 6)
            ]
            out.path(ribbon, color: F.rivetShadow, width: 5.0)
            out.path(ribbon, color: contrast ? F.sootCharcoal : F.walnut, width: 3.2)
            out.path(ribbon, color: filmCol, width: 0.8)

            out.circle(.disk(reel, reelR + 1.5), fill: F.rivetShadow)
            out.circle(.disk(reel, reelR), fill: F.sootCharcoal)
            out.circle(.disk(reel, reelR), fill: contrast ? F.ivory : F.brass, ringWidth: 1.8)
            let spin = still ? GPURotor() : GPURotor(rate: reelRate)
            out.rotating(about: reel, rotor: spin) { out in
                for k in 0..<5 {
                    let a = Float(k) * (2 * .pi / 5)
                    out.line(from: .polar(reel, 4.5, a), to: .polar(reel, reelR - 2, a),
                             color: contrast ? F.ivory : F.brassBright, width: 1.4, glow: 0)
                    out.circle(.disk(.polar(reel, reelR * 0.56, a + 0.31), 2.8), fill: F.rivetShadow)
                }
            }
            F.jewel(&out, at: reel, radius: 2.0)
            F.bayMiniGear(&out, center: roller, radius: 5.5, teeth: 8, color: contrast ? F.ivory : F.brassBright,
                          contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: reelRate * 2.2), pawlLocked: still)
            F.jewel(&out, at: roller, radius: 1.2)
        }

        switch part {
        case .chassis:
            break
        case .busA:
            drawReelWing(reel: leftReel, roller: leftRoller, isLeft: true)
        case .busB:
            drawReelWing(reel: rightReel, roller: rightRoller, isLeft: false)
        case .seed:
            // Central bridge-mounted geared 7-blade mechanical iris + worm actuator + condenser snout
            if !contrast && !lowPower {
                let cone = [
                    Point2D(x: center.x - 16, y: center.y + irisR - 4),
                    Point2D(x: strip.x + 14, y: strip.y + 2),
                    Point2D(x: strip.maxX - 14, y: strip.y + 2),
                    Point2D(x: center.x + 16, y: center.y + irisR - 4)
                ]
                out.path(cone, color: heat.opacity(0.14), width: 1.5)
            }
            let snout = Rect2D(x: center.x - 14, y: center.y + irisR - 2, width: 28, height: max(4, strip.y - (center.y + irisR - 2) + 1))
            out.chamferRect(snout, cut: 1.2, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
            let wormRect = Rect2D(x: center.x - 16, y: center.y - irisR - 6.0, width: 32, height: 5.0)
            out.roundedRect(wormRect, fill: contrast ? F.sootCharcoal : F.castIron, cornerRadius: 1.0,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.65)
            for k in 0..<6 {
                let wx = wormRect.x + 4 + Float(k) * 4.8
                out.line(from: Point2D(x: wx, y: wormRect.y + 0.8), to: Point2D(x: wx + 2.0, y: wormRect.maxY - 0.8),
                         color: contrast ? F.ivory : F.brassBright, width: 0.75, glow: 0)
            }
            out.circle(.disk(center, irisR + 2.0), fill: F.rivetShadow)
            out.circle(.disk(center, irisR), fill: F.sootCharcoal,
                       gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.72))
            let aperture = 6.5 + Float(min(1, max(0, load))) * (irisR - 13.0)
            if !contrast && !lowPower {
                out.circle(.disk(center, aperture + 2.0), fill: heat.opacity(0.16))
            }
            for i in 0..<7 {
                let a0 = Float(i) * (2 * .pi / 7) + Float(load) * 0.55
                let pIn = Point2D.polar(center, aperture, a0)
                let pOut = Point2D.polar(center, irisR - 1.8, a0 + 0.65)
                let pMid = Point2D.polar(center, (aperture + irisR) * 0.52, a0 + 0.30)
                out.path([pIn, pMid, pOut], color: F.rivetShadow, width: 4.8)
                out.path([pIn, pMid, pOut], color: contrast ? F.sootCharcoal : F.mix(F.brass, F.castIron, 0.35), width: 3.2)
                out.line(from: pIn, to: pOut, color: contrast ? F.ivory : heat.opacity(0.85), width: 0.85, glow: 0)
            }
            out.circle(.disk(center, irisR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 2.0)
            let irisBox = Rect2D(x: center.x - 18, y: center.y - 6.5, width: 36, height: 13)
            out.plinthText(liveTileValue(.gpu, readings: readings), irisBox, size: 7.4, least: 5.6,
                           F.ivory, alignment: .center, bold: true)

        case .stage(let idx):
            // 5 continuous 35 mm cinema film segments (each carries its own top/bottom sprockets & shutter aperture!)
            let segW = strip.width / 5.0
            let seg = Rect2D(x: strip.x + Float(idx) * segW, y: strip.y, width: segW, height: strip.height)
            out.roundedRect(seg, fill: contrast ? F.rivetShadow : F.sootCharcoal, cornerRadius: 0.8,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.75)
            // 4 top & bottom 35 mm sprocket holes per film frame segment
            let spStep = (seg.width - 4) / 4.0
            for s in 0..<4 {
                let sx = seg.x + 2.5 + Float(s) * spStep
                for sy in [seg.y + 2.2, seg.maxY - 5.7] {
                    out.roundedRect(Rect2D(x: sx, y: sy, width: max(2.2, spStep - 3.0), height: 3.4),
                                    fill: F.rivetShadow, cornerRadius: 0.5,
                                    border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.4)
                }
            }
            let fr = Rect2D(x: seg.x + 2.0, y: seg.y + 8.0, width: seg.width - 4.0, height: seg.height - 16.0)
            let row = idx < rows.count ? rows[idx] : nil
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let col = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.30, row!.fraction), highContrast: contrast) : F.brassDark)
            out.roundedRect(fr, fill: F.rivetShadow, cornerRadius: 1.0,
                            border: idx == 0 && row != nil ? col : .clear, borderWidth: idx == 0 && row != nil ? 0.8 : 0)
            let win = Rect2D(x: fr.x + 4.5, y: fr.y + 12, width: fr.width - 9.0, height: fr.height - 34)
            out.roundedRect(win, fill: F.sootCharcoal, cornerRadius: 1.0,
                            border: contrast ? F.ivory.opacity(0.4) : F.brassDark, borderWidth: 0.55)
            if row != nil {
                let openH = max(3.0, (win.height - 2.4) * frac)
                out.roundedRect(Rect2D(x: win.x + 1.2, y: win.maxY - 1.2 - openH, width: win.width - 2.4, height: openH),
                                fill: col, cornerRadius: 0.6)
                out.line(from: Point2D(x: win.x + 1, y: win.maxY - 1.2 - openH),
                         to: Point2D(x: win.maxX - 1, y: win.maxY - 1.2 - openH),
                         color: F.ivory.opacity(0.8), width: 0.8, glow: 0)
            }
            out.plinthText("#\(idx + 1)", Rect2D(x: fr.x + 1, y: fr.y + 1.5, width: fr.width - 2, height: 9.5),
                           size: 5.6, least: 4.8, contrast ? F.ivory : F.parchment, alignment: .center, bold: true)
            let name = row?.name ?? (isPrimed ? "—" : "…")
            out.plinthText(name, Rect2D(x: fr.x + 1, y: fr.maxY - 21, width: fr.width - 2, height: 9.5),
                           size: 5.3, least: 4.6, F.ivory, alignment: .center)
            let val = row.map { M.formattedReading($0, for: .gpu) } ?? "—"
            out.plinthText(val, Rect2D(x: fr.x + 1, y: fr.maxY - 11, width: fr.width - 2, height: 9.5),
                           size: 5.6, least: 4.8, col, alignment: .center, bold: true)
        }
    }

    // MARK: - 4. SSD: Axle-Mounted 16-Shutter Capacity Drum & Solenoid-Actuated Crossbar Switchboard

    private static func drawSSDPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    readings: CutawayReadings, isPrimed: Bool, contrast: Bool) {
        let diskFrac = Float(readings.components[.disk]?.fraction ?? 0.5)
        let bank = Rect2D(x: bed.x + 4, y: bed.y + 4, width: bed.width - 8, height: 24)
        let shaftY = bank.y + 12.0
        let matrix = Rect2D(x: bed.x + 4, y: bank.maxY + 5, width: bed.width - 8, height: bed.maxY - bank.maxY - 9)
        let coilX = matrix.x + 73.0
        let gridX0 = coilX + 12.0
        let gridX1 = matrix.maxX - 50.0
        let springX = gridX1 + 7.5
        let topBusY = matrix.y + 5.0
        let botBusY = matrix.maxY - 5.0
        let trunkCount = 8
        let trunkStep = (gridX1 - gridX0) / Float(trunkCount - 1)
        let trackAreaY = topBusY + 5.5
        let trackH = (botBusY - 5.5 - trackAreaY) / 5.0

        switch part {
        case .chassis:
            break
        case .seed:
            // Top 16-shutter capacity shaft + twin pillow blocks + articulated left linkage bracket
            F.rod(&out, Point2D(x: bank.x + 4, y: shaftY), Point2D(x: bank.maxX - 4, y: shaftY), gauge: 2.2, shadows: false)
            drawPillowBlock(&out, at: Point2D(x: bank.x + 4, y: shaftY), width: 5.0, height: 10.0, accent: F.brassBright, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: bank.maxX - 4, y: shaftY), width: 5.0, height: 10.0, accent: F.brassBright, contrast: contrast)
            let latchCount = 16
            let usedLatches = Int((diskFrac * Float(latchCount)).rounded())
            let innerX0 = bank.x + 10.0
            let innerW = bank.width - 20.0
            let lw = (innerW - Float(latchCount - 1) * 1.8) / Float(latchCount)
            for i in 0..<latchCount {
                let lx = innerX0 + Float(i) * (lw + 1.8)
                let isUsed = i < usedLatches
                let lr = isUsed
                    ? Rect2D(x: lx, y: shaftY - 1.5, width: lw, height: 11.0)
                    : Rect2D(x: lx, y: shaftY - 9.5, width: lw, height: 11.0)
                let col: ColorRGBA = contrast ? (isUsed ? F.ivory : F.sootCharcoal)
                    : (isUsed ? F.amberWarm : F.verdigrisBright)
                out.roundedRect(lr, fill: col, cornerRadius: 0.7,
                                border: contrast ? F.ivory : F.rivetShadow, borderWidth: 0.45)
            }
            let linkPts = [
                Point2D(x: bank.x + 4, y: shaftY + 4),
                Point2D(x: bank.x + 4, y: topBusY),
                Point2D(x: coilX - 3.5, y: topBusY)
            ]
            out.path(linkPts, color: F.rivetShadow, width: 3.0)
            out.path(linkPts, color: contrast ? F.ivory : F.brass, width: 1.6)
            F.rivet(&out, at: Point2D(x: bank.x + 4, y: topBusY), radius: 1.3, cap: F.brassBright)
            F.rivet(&out, at: Point2D(x: coilX - 3.5, y: topBusY), radius: 1.3, cap: F.brassBright)

        case .busA:
            // Bolted top & bottom brass busbar terminal blocks clamping the 8 continuous vertical copper trunks
            for by in [topBusY, botBusY] {
                let bus = Rect2D(x: gridX0 - 4, y: by - 2.6, width: (gridX1 - gridX0) + 8, height: 5.2)
                out.chamferRect(bus, cut: 0.9, fill: contrast ? F.sootCharcoal : F.castIron,
                                border: contrast ? F.ivory : F.brass, borderWidth: 0.65)
            }
            for t in 0..<trunkCount {
                let tx = gridX0 + Float(t) * trunkStep
                out.line(from: Point2D(x: tx, y: topBusY), to: Point2D(x: tx, y: botBusY),
                         color: contrast ? F.ivory.opacity(0.35) : F.brassDark.opacity(0.85), width: 1.1, glow: 0)
                out.circle(.disk(Point2D(x: tx, y: topBusY), 1.3), fill: contrast ? F.ivory : F.brassBright)
                out.circle(.disk(Point2D(x: tx, y: botBusY), 1.3), fill: contrast ? F.ivory : F.brassBright)
            }

        case .busB:
            // Left vertical coil mounting rail & right vertical return-spring anchor stanchion
            F.rod(&out, Point2D(x: coilX - 3.5, y: topBusY), Point2D(x: coilX - 3.5, y: botBusY), gauge: 2.0, shadows: false)
            F.rod(&out, Point2D(x: springX, y: topBusY), Point2D(x: springX, y: botBusY), gauge: 2.0, shadows: false)

        case .stage(let idx):
            let ty = trackAreaY + Float(idx) * trackH
            let row = idx < rows.count ? rows[idx] : nil
            let rBarY = ty + trackH * 0.32
            let wBarY = ty + trackH * 0.68
            if idx > 0 {
                out.line(from: Point2D(x: matrix.x + 2, y: ty), to: Point2D(x: coilX - 6, y: ty),
                         color: contrast ? F.ivory.opacity(0.2) : F.brassDark.opacity(0.45), width: 0.55, glow: 0)
            }
            let nameBox = Rect2D(x: matrix.x + 4, y: ty + 2.5, width: 63, height: 11.0)
            let pidBox = Rect2D(x: matrix.x + 4, y: ty + 14.0, width: 63, height: 9.0)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.4, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", pidBox, size: 5.1, least: 4.7, contrast ? F.ivory.opacity(0.75) : F.parchment)
            } else {
                out.plinthText("\(idx + 1). —", nameBox, size: 6.0, least: 5.0, F.parchment.opacity(0.5))
            }
            let reeds = M.ssdEngagedReeds(readLevel: Float(row?.fraction ?? 0),
                                          writeLevel: Float(row?.secondaryFraction ?? 0),
                                          active: row != nil)
            let rLit = min(trunkCount, Int((Double(reeds.read) / 10.0 * Double(trunkCount)).rounded()))
            let wLit = min(trunkCount, Int((Double(reeds.write) / 10.0 * Double(trunkCount)).rounded()))

            for (barY, litCount, coilTint) in [(rBarY, rLit, F.verdigrisBright), (wBarY, wLit, F.amberWarm)] {
                let activeTint = contrast ? F.ivory : coilTint
                let coilBox = Rect2D(x: coilX - 2.0, y: barY - 3.0, width: 9.5, height: 6.0)
                out.roundedRect(coilBox, fill: contrast ? F.sootCharcoal : F.copper, cornerRadius: 1.0,
                                border: litCount > 0 ? activeTint : F.brassDark, borderWidth: 0.6)
                for w in 0..<3 {
                    let wx = coilBox.x + 2.2 + Float(w) * 2.4
                    out.line(from: Point2D(x: wx, y: coilBox.y + 0.6), to: Point2D(x: wx, y: coilBox.maxY - 0.6),
                             color: F.rivetShadow.opacity(0.7), width: 0.55, glow: 0)
                }
                out.line(from: Point2D(x: coilBox.maxX, y: barY), to: Point2D(x: gridX1 + 2, y: barY),
                         color: litCount > 0 ? activeTint.opacity(0.85) : F.brassDark.opacity(0.65), width: 1.0, glow: 0)
                let spPts = [
                    Point2D(x: gridX1 + 2.0, y: barY),
                    Point2D(x: gridX1 + 3.4, y: barY - 1.8),
                    Point2D(x: gridX1 + 4.8, y: barY + 1.8),
                    Point2D(x: gridX1 + 6.2, y: barY - 1.5),
                    Point2D(x: springX, y: barY)
                ]
                out.path(spPts, color: contrast ? F.ivory.opacity(0.6) : F.brass, width: 0.75)
                for t in 0..<litCount {
                    let tx = gridX0 + Float(t) * trunkStep
                    out.roundedRect(Rect2D(x: tx - 2.1, y: barY - 2.1, width: 4.2, height: 4.2),
                                    fill: activeTint, cornerRadius: 0.65,
                                    border: F.rivetShadow, borderWidth: 0.35)
                }
            }
            let valBox = Rect2D(x: springX + 3.0, y: ty + 5, width: matrix.maxX - (springX + 5.5), height: trackH - 10)
            let reading = row.map { M.formattedReading($0, for: .disk) } ?? (isPrimed ? "—" : "…")
            out.plinthText(reading, valBox, size: 6.2, least: 4.9,
                           row == nil ? F.parchment.opacity(0.5) : F.ivory, alignment: .trailing, bold: true)
        }
    }

    // MARK: - 5. NET: Crank-Piston Air Compressor + Pressure Header + Double-Flanged Pneumatic Manifold

    private static func drawNETPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    load: Double, isPrimed: Bool, socketsFallback: Bool,
                                    still: Bool, contrast: Bool) {
        let accent = contrast ? F.ivory : F.verdigrisBright
        let tank = Rect2D(x: bed.x + 4, y: bed.y + 4, width: 44, height: bed.height - 8)
        let compX = tank.x + 12.0
        let pipeX = tank.maxX - 8.0
        let dialC = Point2D(x: tank.midX, y: tank.y + 17.5)
        let dialR: Float = 13.0
        let exhaustX = bed.maxX - 7.5
        let bayX = tank.maxX + 6.0
        let bayRight = socketsFallback ? (bed.maxX - 4.0) : (exhaustX - 4.5)
        let bayW = bayRight - bayX
        let slotH = (tank.height - 8.0) / 5.0

        switch part {
        case .chassis:
            break
        case .seed:
            // Left power column: vertical supply header + crank-piston compressor + check valve + Bourdon dial gauge
            F.rod(&out, Point2D(x: pipeX, y: dialC.y + dialR - 2), Point2D(x: pipeX, y: tank.maxY - 8), gauge: 3.8, shadows: false)
            drawPipeFlange(&out, x: pipeX, midY: tank.maxY - 8, height: 5.0, contrast: contrast)

            let crankC = Point2D(x: compX, y: tank.maxY - 15.0)
            let crankR: Float = 9.0
            let cylBox = Rect2D(x: compX - 7.5, y: crankC.y - 34.0, width: 15.0, height: 17.5)
            let dischargePts = [
                Point2D(x: compX, y: cylBox.y),
                Point2D(x: compX, y: cylBox.y - 7.0),
                Point2D(x: pipeX, y: cylBox.y - 7.0)
            ]
            out.path(dischargePts, color: F.rivetShadow, width: 3.4)
            out.path(dischargePts, color: contrast ? F.ivory : F.copper, width: 1.9)
            drawPipeFlange(&out, x: compX, midY: cylBox.y - 1.5, height: 4.0, contrast: contrast)
            out.circle(.disk(Point2D(x: pipeX, y: cylBox.y - 7.0), 2.0), fill: contrast ? F.ivory : F.brassBright)

            out.roundedRect(cylBox, fill: F.sootCharcoal, cornerRadius: 1.5,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.85)
            let pistonY = cylBox.y + 4.5 + Float(1.0 - min(1, max(0, load))) * 5.0
            out.roundedRect(Rect2D(x: cylBox.x + 2.0, y: pistonY, width: cylBox.width - 4.0, height: 4.8),
                            fill: contrast ? F.ivory : F.copper, cornerRadius: 0.6,
                            border: F.rivetShadow, borderWidth: 0.4)
            F.rod(&out, Point2D(x: compX, y: pistonY + 4.2), Point2D(x: crankC.x, y: crankC.y - 3.5), gauge: 1.8, shadows: false)
            F.bayMiniGear(&out, center: crankC, radius: crankR, teeth: 10, color: contrast ? F.ivory : F.brass,
                          contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: Float(0.30 + 1.40 * load)), pawlLocked: still)
            F.jewel(&out, at: crankC, radius: 1.4)

            out.circle(.disk(dialC, dialR + 1.2), fill: F.rivetShadow)
            out.circle(.disk(dialC, dialR), fill: F.sootCharcoal)
            out.circle(.disk(dialC, dialR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.4)
            for tick in 0...6 {
                let a = (-140.0 + Float(tick) * (280.0 / 6.0)) * .pi / 180 - .pi / 2
                out.line(from: .polar(dialC, dialR - 3.5, a), to: .polar(dialC, dialR - 1.3, a),
                         color: contrast ? F.ivory : F.parchment, width: 0.65, glow: 0)
            }
            let needleA = (-140.0 + Float(min(1, max(0, load))) * 280.0) * .pi / 180 - .pi / 2
            out.line(from: dialC, to: .polar(dialC, dialR - 3.0, needleA),
                     color: contrast ? F.ivory : F.amberWarm, width: 1.35, glow: 0)
            F.rivet(&out, at: dialC, radius: 1.6, cap: F.copper)

        case .busA:
            // Right vertical exhaust collector manifold closing the pneumatic loop
            if !socketsFallback {
                F.rod(&out, Point2D(x: exhaustX, y: tank.y + 8), Point2D(x: exhaustX, y: tank.maxY - 8), gauge: 3.0, shadows: false)
                drawPillowBlock(&out, at: Point2D(x: exhaustX, y: tank.y + 8), width: 6.0, height: 4.5, accent: F.brass, contrast: contrast)
                drawPillowBlock(&out, at: Point2D(x: exhaustX, y: tank.maxY - 8), width: 6.0, height: 4.5, accent: F.brass, contrast: contrast)
            }

        case .busB:
            // Vertical manifold bulkhead separating compressor chamber from dispatch tubes
            out.line(from: Point2D(x: tank.maxX + 1.0, y: tank.y + 6), to: Point2D(x: tank.maxX + 1.0, y: tank.maxY - 6),
                     color: contrast ? F.ivory.opacity(0.35) : F.brassDark.opacity(0.7), width: 1.4, glow: 0)

        case .stage(let idx):
            let row = idx < rows.count ? rows[idx] : nil
            let sy = tank.y + 4.0 + Float(idx) * slotH
            let slot = Rect2D(x: bayX, y: sy, width: bayW, height: slotH)
            let branchY = slot.y + 19.5

            if idx > 0 {
                out.line(from: Point2D(x: bayX, y: sy), to: Point2D(x: bayRight, y: sy),
                         color: contrast ? F.ivory.opacity(0.22) : F.brassDark.opacity(0.45), width: 0.55, glow: 0)
            }
            let teeX = (branchY <= dialC.y + dialR + 2.0) ? (dialC.x + dialR) : pipeX
            out.line(from: Point2D(x: teeX, y: branchY), to: Point2D(x: bayX + 4, y: branchY),
                     color: contrast ? F.ivory : F.brass, width: 2.2, glow: 0)
            out.circle(.disk(Point2D(x: tank.maxX + 1.0, y: branchY), 3.0), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: tank.maxX + 1.0, y: branchY), 1.9),
                       fill: contrast ? F.ivory : (row != nil ? F.verdigrisBright : F.castIron))

            let nameBox = Rect2D(x: slot.x + 3, y: slot.y + 1.5, width: slot.width - 48, height: 10.5)
            let valBox = Rect2D(x: slot.maxX - 44, y: slot.y + 1.5, width: 42, height: 10.5)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.3, least: 4.9, F.ivory, bold: idx == 0)
                out.plinthText(M.formattedReading(row, for: .network), valBox, size: 6.1, least: 4.8,
                               accent, alignment: .trailing, bold: true)
            } else {
                out.plinthText("\(idx + 1). \(isPrimed ? "—" : "…")", nameBox, size: 6.0, least: 4.9, F.parchment.opacity(0.5))
            }

            let instRect = Rect2D(x: slot.x + 3, y: slot.y + 13.0, width: slot.width - 6, height: slot.height - 15.5)
            if socketsFallback {
                let jacks = 10
                let step = instRect.width / Float(jacks)
                let lit = row.map { max($0.primaryValue > 0 ? 1 : 0, Int(($0.fraction * 10.0).rounded())) } ?? 0
                out.roundedRect(Rect2D(x: instRect.x, y: instRect.midY - 4.5, width: instRect.width, height: 9.0),
                                fill: contrast ? F.sootCharcoal : F.walnut, cornerRadius: 1.2,
                                border: contrast ? F.ivory.opacity(0.5) : F.brassDark, borderWidth: 0.55)
                for j in 0..<jacks {
                    let jc = Point2D(x: instRect.x + (Float(j) + 0.5) * step, y: instRect.midY)
                    out.circle(.disk(jc, 3.1), fill: contrast ? F.ivory.opacity(0.6) : F.brassDark)
                    out.circle(.disk(jc, 2.3), fill: F.sootCharcoal)
                    if j < lit {
                        out.circle(.disk(jc, 1.3), fill: contrast ? F.ivory : F.steamBright)
                    }
                }
            } else {
                for (lane, frac, tint, arrow) in [
                    (Float(0), Float(row?.fraction ?? 0), F.verdigrisBright, "↓"),
                    (Float(1), Float(row?.secondaryFraction ?? (row?.fraction ?? 0) * 0.6), F.amberWarm, "↑")
                ] {
                    let ty = instRect.y + lane * (instRect.height * 0.52)
                    let th = max(5.2, instRect.height * 0.44)
                    out.plinthText(arrow, Rect2D(x: instRect.x, y: ty, width: 7, height: th),
                                   size: 5.4, least: 4.8, contrast ? F.ivory : tint, alignment: .center)
                    let bore = Rect2D(x: instRect.x + 8, y: ty + 0.6, width: instRect.width - 10, height: th - 1.2)
                    out.roundedRect(bore, fill: F.sootCharcoal, cornerRadius: 1.2,
                                    border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.5)
                    drawPipeFlange(&out, x: bore.x + 1.0, midY: bore.midY, height: th, contrast: contrast)
                    drawPipeFlange(&out, x: bore.maxX - 1.0, midY: bore.midY, height: th, contrast: contrast)
                    out.line(from: Point2D(x: bore.maxX, y: bore.midY), to: Point2D(x: exhaustX, y: bore.midY),
                             color: contrast ? F.ivory.opacity(0.6) : F.brassDark, width: 1.4, glow: 0)
                    if row != nil && frac > 0.01 {
                        let px = bore.x + 3 + min(1, frac) * max(1, bore.width - 9)
                        out.roundedRect(Rect2D(x: px, y: bore.y + 0.8, width: 4.5, height: bore.height - 1.6),
                                        fill: contrast ? F.ivory : tint, cornerRadius: 0.8)
                        if !still {
                            out.flowPoint(at: Point2D(x: bore.midX, y: bore.midY),
                                          travel: SIMD2((lane == 0 ? 1 : -1) * (bore.width - 10), 0),
                                          rate: 0.45 + frac * 1.3, phase: Float(idx) * 0.17 + lane * 0.5,
                                          color: (contrast ? F.ivory : tint).opacity(0.85), diameter: 1.4, trail: 0.20)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 6. BAT / PWR: Prime Mover -> Inline Throttle Valve -> 5 Bolted Sight-Glass Cylinders

    private static func drawBATPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    readings: CutawayReadings, load: Double, isPrimed: Bool,
                                    still: Bool, contrast: Bool) {
        let hasBattery = readings.hasBattery
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)
        let headerY = bed.y + 78.0
        let valveX = bed.midX + 18.0
        let bottomRailY = bed.maxY - 29.0
        let pipeL = bed.x + 12.0
        let pipeR = bed.maxX - 12.0
        let engineBox = Rect2D(x: bed.x + 4, y: bed.y + 4, width: bed.width - 8, height: 68)
        let colSpan = (bed.width - 12) / 5.0

        switch part {
        case .chassis:
            break
        case .seed:
            if hasBattery {
                let pct = Float(min(1, max(0, readings.components[.battery]?.fraction ?? 0.8)))
                let barrel = Rect2D(x: engineBox.x + 14, y: engineBox.y + 10, width: 42, height: engineBox.height - 20)
                F.rod(&out, Point2D(x: barrel.x - 6, y: barrel.midY), Point2D(x: barrel.maxX + 6, y: barrel.midY), gauge: 2.6, shadows: false)
                drawPillowBlock(&out, at: Point2D(x: barrel.x - 6, y: barrel.midY), width: 5.5, height: 10.0, accent: F.brass, contrast: contrast)
                out.roundedRect(barrel, fill: contrast ? F.sootCharcoal : F.walnut, cornerRadius: 3.0,
                                border: contrast ? F.ivory : F.brass, borderWidth: 1.0)
                out.plinthText("\(Int((pct * 100).rounded()))%", barrel, size: 8.8, least: 6.5, F.ivory, alignment: .center, bold: true)

                let fuseeX = valveX
                F.rod(&out, Point2D(x: fuseeX, y: engineBox.y + 4), Point2D(x: fuseeX, y: headerY), gauge: 2.4, shadows: false)
                drawPillowBlock(&out, at: Point2D(x: fuseeX, y: engineBox.y + 5), width: 8.0, height: 5.0, accent: F.brassBright, contrast: contrast)
                for step in 0..<6 {
                    let w: Float = 40.0 - Float(step) * 5.0
                    let sy = engineBox.maxY - 12 - Float(step) * 7.8
                    let lit = Float(step) / 6.0 <= pct
                    out.roundedRect(Rect2D(x: fuseeX - w / 2, y: sy - 6.4, width: w, height: 6.4),
                                    fill: contrast ? (lit ? F.ivory : F.sootCharcoal) : (lit ? F.brassBright : F.castIron),
                                    cornerRadius: 1.0, border: F.rivetShadow, borderWidth: 0.45)
                }
                let chainY = engineBox.maxY - 16 - pct * 38
                out.line(from: Point2D(x: barrel.maxX, y: barrel.midY), to: Point2D(x: fuseeX - 15, y: chainY),
                         color: contrast ? F.ivory : F.amberWarm, width: 1.8, glow: 0)
            } else {
                let flyC = Point2D(x: engineBox.x + 38, y: engineBox.midY)
                let flyR: Float = 24.0
                let govX = engineBox.maxX - 42.0
                let pivotX = valveX + 14.0
                let pivotY = engineBox.maxY - 12.0
                let collarY = engineBox.maxY - 13.0 - Float(min(1, max(0, load))) * 14.0

                F.rod(&out, Point2D(x: flyC.x, y: flyC.y), Point2D(x: govX, y: flyC.y), gauge: 2.6, shadows: false)
                F.rod(&out, Point2D(x: govX, y: engineBox.y + 5), Point2D(x: govX, y: engineBox.maxY - 3), gauge: 2.4, shadows: false)
                drawPillowBlock(&out, at: Point2D(x: govX, y: engineBox.y + 5), width: 8.0, height: 5.0, accent: F.brassBright, contrast: contrast)
                drawPillowBlock(&out, at: Point2D(x: govX, y: engineBox.maxY - 3), width: 8.0, height: 5.0, accent: F.brassBright, contrast: contrast)

                out.circle(.disk(flyC, flyR + 1.5), fill: F.rivetShadow)
                out.circle(.disk(flyC, flyR), fill: F.sootCharcoal)
                out.circle(.disk(flyC, flyR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 2.0)
                let spin = still ? GPURotor() : GPURotor(rate: Float(0.30 + 1.45 * load))
                out.rotating(about: flyC, rotor: spin) { out in
                    for k in 0..<6 {
                        let a = Float(k) * (.pi / 3)
                        out.line(from: .polar(flyC, 4, a), to: .polar(flyC, flyR - 2, a),
                                 color: contrast ? F.ivory : heat, width: 1.7, glow: 0)
                    }
                }
                F.jewel(&out, at: flyC, radius: 2.2)
                out.chamferRect(Rect2D(x: govX - 4.5, y: flyC.y - 4.5, width: 9.0, height: 9.0), cut: 1.3,
                                fill: contrast ? F.sootCharcoal : F.castIron,
                                border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75)

                let spread: Float = 9.0 + Float(min(1, max(0, load))) * 15.0
                let ballY = engineBox.maxY - 24 - Float(min(1, max(0, load))) * 18
                for side: Float in [-1, 1] {
                    let ball = Point2D(x: govX + side * spread, y: ballY)
                    out.line(from: Point2D(x: govX, y: engineBox.y + 8), to: ball, color: contrast ? F.ivory : F.brass, width: 1.2, glow: 0)
                    out.line(from: ball, to: Point2D(x: govX, y: collarY), color: contrast ? F.ivory.opacity(0.75) : F.brassDark, width: 1.0, glow: 0)
                    out.circle(.disk(ball, 4.8), fill: F.rivetShadow)
                    out.circle(.disk(ball, 3.8), fill: contrast ? F.ivory : heat)
                }
                out.roundedRect(Rect2D(x: govX - 4.0, y: collarY - 2.4, width: 8.0, height: 4.8),
                                fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.7)

                let leverEndY = pivotY + (pivotY - collarY) * 0.45
                let rockerPts = [
                    Point2D(x: govX - 4.0, y: collarY),
                    Point2D(x: pivotX, y: pivotY),
                    Point2D(x: valveX, y: leverEndY)
                ]
                out.path(rockerPts, color: F.rivetShadow, width: 2.8)
                out.path(rockerPts, color: contrast ? F.ivory : F.brassBright, width: 1.4)
                out.line(from: Point2D(x: pivotX, y: pivotY), to: Point2D(x: pivotX, y: headerY - 2),
                         color: contrast ? F.ivory.opacity(0.6) : F.brassDark, width: 1.8, glow: 0)
                F.jewel(&out, at: Point2D(x: pivotX, y: pivotY), radius: 1.5)
                F.rod(&out, Point2D(x: valveX, y: leverEndY), Point2D(x: valveX, y: headerY), gauge: 2.2, shadows: false)
            }

        case .busA:
            // Horizontal pressurized copper distribution header + inline main brass throttle valve
            F.rod(&out, Point2D(x: pipeL, y: headerY), Point2D(x: pipeR, y: headerY), gauge: 3.8, shadows: false)
            out.line(from: Point2D(x: pipeL, y: headerY), to: Point2D(x: pipeR, y: headerY),
                     color: contrast ? F.ivory : F.copper, width: 2.2, glow: 0)
            drawPipeFlange(&out, x: pipeL, midY: headerY, height: 7.0, contrast: contrast)
            drawPipeFlange(&out, x: pipeR, midY: headerY, height: 7.0, contrast: contrast)
            let mainValve = Rect2D(x: valveX - 5.5, y: headerY - 5.0, width: 11.0, height: 10.0)
            out.chamferRect(mainValve.expanded(0.4), cut: 1.4, fill: F.rivetShadow)
            out.chamferRect(mainValve, cut: 1.2, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : heat, borderWidth: 0.85)
            out.circle(.disk(Point2D(x: valveX, y: headerY), 2.2), fill: heat)

        case .busB:
            // Continuous bottom brass condensate return rail
            F.rod(&out, Point2D(x: pipeL, y: bottomRailY), Point2D(x: pipeR, y: bottomRailY), gauge: 3.0, shadows: false)
            drawPipeFlange(&out, x: pipeL, midY: bottomRailY, height: 6.0, contrast: contrast)
            drawPipeFlange(&out, x: pipeR, midY: bottomRailY, height: 6.0, contrast: contrast)

        case .stage(let idx):
            let cx = bed.x + 6 + Float(idx) * colSpan
            let midX = cx + colSpan / 2
            let row = idx < rows.count ? rows[idx] : nil
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let col = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.30, row!.fraction), highContrast: contrast) : F.brassDark)

            out.circle(.disk(Point2D(x: midX, y: headerY), 2.8), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: midX, y: headerY), 1.8), fill: col)
            out.line(from: Point2D(x: midX, y: headerY + 2), to: Point2D(x: midX, y: headerY + 11),
                     color: contrast ? F.ivory : F.brass, width: 2.2, glow: 0)

            let tube = Rect2D(x: midX - 7.0, y: headerY + 11.0, width: 14.0, height: bottomRailY - (headerY + 14.0))
            for tx in [tube.x - 2.0, tube.maxX + 2.0] {
                out.line(from: Point2D(x: tx, y: tube.y - 1.5), to: Point2D(x: tx, y: bottomRailY),
                         color: contrast ? F.ivory.opacity(0.45) : F.brassDark, width: 0.75, glow: 0)
            }
            out.roundedRect(Rect2D(x: tube.x - 3.0, y: tube.y - 2.5, width: tube.width + 6.0, height: 3.5),
                            fill: contrast ? F.ivory : F.brass, cornerRadius: 0.6)
            out.roundedRect(Rect2D(x: tube.x - 3.0, y: tube.maxY - 1.0, width: tube.width + 6.0, height: 3.5),
                            fill: contrast ? F.ivory : F.brass, cornerRadius: 0.6)
            out.roundedRect(tube, fill: F.sootCharcoal, cornerRadius: 1.5,
                            border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.6)
            for tick in 1...4 {
                let ty = tube.y + Float(tick) * tube.height / 5.0
                out.line(from: Point2D(x: tube.x + 1, y: ty), to: Point2D(x: tube.x + 3.8, y: ty),
                         color: contrast ? F.ivory.opacity(0.4) : F.brassDark, width: 0.5, glow: 0)
            }
            if row != nil {
                let fillH = max(4, (tube.height - 3) * frac)
                out.roundedRect(Rect2D(x: tube.x + 1.6, y: tube.maxY - 1.5 - fillH, width: tube.width - 3.2, height: fillH),
                                fill: col, cornerRadius: 0.8)
                let headY = tube.maxY - 3.5 - fillH
                out.roundedRect(Rect2D(x: tube.x + 0.8, y: headY, width: tube.width - 1.6, height: 2.8),
                                fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.5)
                out.line(from: Point2D(x: midX, y: tube.y + 1), to: Point2D(x: midX, y: headY),
                         color: contrast ? F.ivory.opacity(0.45) : HistoryMovement.steel, width: 0.9, glow: 0)
            }
            let name = row?.name ?? (isPrimed ? "—" : "…")
            out.plinthText(name, Rect2D(x: cx + 1.5, y: bottomRailY + 4.5, width: colSpan - 3.0, height: 10.0),
                           size: 5.4, least: 4.6, F.ivory, alignment: .center, bold: idx == 0)
            let val = row.map { M.formattedReading($0, for: .battery) } ?? "—"
            out.plinthText(val, Rect2D(x: cx + 1.5, y: bottomRailY + 15.0, width: colSpan - 3.0, height: 10.0),
                           size: 5.8, least: 4.8, col, alignment: .center, bold: true)
        }
    }
}
