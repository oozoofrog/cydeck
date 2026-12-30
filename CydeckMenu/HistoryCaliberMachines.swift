import CydeckCore
import Foundation
import Swiftal
import simd

/// Renders six mechanically rational, closed-kinematic-chain full-caliber DEM machines (`244 × 236 pt` inside the
/// `258 × 248 pt` watch mainplate, `280 pt` window ±0 px) using true `HistoryFoundry` horological craft (`F.barrel`,
/// `F.hoop`, `F.lid`, `F.plate`, `F.baluster`, `F.screw`, `F.jewel`, `F.lit`, `out.plinthCounter`, `out.spinningPoint`,
/// `out.flowPoint`), split into independent articulated GPU sub-assemblies (`chassis`, `seed`, `busA`, `busB`,
/// `stage(0..4)`) sharing the single hardware depth buffer of `HistoryBoard.viewportID`:
///
/// 1. `CPU`: `HistoryCalculator`-grade turned Leibniz drum + 3D rotating stepped teeth & meshing input gear (`.seed`)
///    → bolted 90° bevel miter gearbox + vertical spline arbor passing through a bridge bushing (`.busA`) → cast-iron
///    dividing bridge & turned baluster stanchion (`.busB`) → 5 lead-screw rack-and-pinion carriages + odometers (`.stage(0..4)`).
/// 2. `MEM`: `HistoryCamStack`-grade bolted screw-press with turned balusters, 3D back/front-coil helical spring & top
///    handwheel (`.seed`) → vertical fulcrum post (`.busA`) + riveted brass-ruled ledger plate (`.busB`) → 5 stacked 3D
///    elliptical bronze cams exiting cleanly through slotted right-stanchion guide bushings onto ruby bell-cranks (`.stage(4..0)`).
/// 3. `GPU`: `HistoryProjector`-grade 8-blade overlapping curved metallic iris + tungsten lamp + graduated brass ring
///    (`.seed`) → rear optical bridge & tangent spoked cinema film reels + toothed sprockets (`.busA`, `.busB`) → 5
///    continuous 35 mm cinema film frames with dual shutter curtains & odometers (`.stage(0..4)`).
/// 4. `SSD`: `HistoryCrossbar`-grade 16 tilted 3D capacity levers + shaft-end brass sector crank & vertical connecting
///    rod (`.seed`) → bolted busbars + 8 specular copper trunks (`.busA`) + coil/spring stanchions (`.busB`) → 5 wound
///    copper solenoid relays + helical return springs + signal pulses + odometers (`.stage(0..4)`).
/// 5. `NET`: Scotch-yoke finned bronze air compressor + riveted copper accumulator dome + Bourdon dial gauge (`.seed`)
///    → exhaust collector (`.busA`) + riveted bulkhead (`.busB`) → 5 `HistoryPost`-grade specular glass twin pneumatic
///    tubes with leather-and-felt capsules (or 10-jack plugboards in socket-fallback mode) + odometers (`.stage(0..4)`).
/// 6. `PWR`/`BAT`: Desktop = full `HistoryEngine` cutaway (spoked flywheel + Scotch-yoke piston + finned horizontal
///    copper steam cylinder + under-bed layshaft + 3D orbiting Watt governor + non-crossing left-pedestal bell-crank);
///    Laptop = full `HistoryFusee` cutaway (brass clock plates + balusters + walnut barrel + roller chain + hyperboloid
///    fusee cone + rotating 24-tooth great wheel) → copper header & inline throttle valve (`.busA`) + bottom condensate
///    rail (`.busB`) → 5 specular glass boiler sight-glass cylinders with weighted pistons & odometers (`.stage(0..4)`).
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

    // MARK: - Low-Power / Contrast-Safe Horological Foundry Helpers (Zero `.shadow` & Zero `glow > 0`)

    private static func castPlate(_ out: inout PrimitiveEmitter, from a: Float, to b: Float, y: Float, contrast: Bool) {
        if contrast {
            out.line(from: Point2D(x: a, y: y), to: Point2D(x: b, y: y), color: F.ivory, width: 2.0, glow: 0)
            return
        }
        for (color, width, dy) in [(F.rivetShadow, Float(3.2), Float(0)), (F.brassDark, 2.3, 0),
                                   (F.brass, 1.4, -0.3), (F.parchment, 0.45, -0.8)] {
            out.line(from: Point2D(x: a, y: y + dy), to: Point2D(x: b, y: y + dy), color: color, width: width, glow: 0)
        }
    }

    private static func castBaluster(_ out: inout PrimitiveEmitter, x: Float, from top: Float, to bottom: Float, contrast: Bool) {
        guard bottom > top + 2 else { return }
        if contrast {
            out.line(from: Point2D(x: x, y: top), to: Point2D(x: x, y: bottom), color: F.ivory, width: 2.4, glow: 0)
            return
        }
        let profile: [Float] = [2.4, 2.2, 1.2, 1.6, 1.0, 1.1, 1.4, 1.8, 2.1, 2.3, 2.1, 1.5, 1.0, 1.8, 1.3, 2.3, 2.5]
        let slices = 26, step = (bottom - top) / Float(slices)
        func half(_ slice: Int) -> Float {
            let t = (Float(slice) + 0.5) / Float(slices) * Float(profile.count - 1)
            let i = min(Int(t), profile.count - 2)
            return profile[i] + (profile[i + 1] - profile[i]) * (t - Float(i))
        }
        for (scale, dx, color) in [(Float(1.22), Float(0), F.rivetShadow), (1.0, 0, F.brassDark),
                                   (0.66, -0.3, F.brass), (0.24, -0.65, F.parchment)] {
            for i in 0..<slices {
                let r = half(i), w = r * 2 * scale
                out.roundedRect(Rect2D(x: x + dx * r / 2 - w / 2, y: top + Float(i) * step, width: w, height: step + 0.25),
                                fill: color)
            }
        }
    }

    private static func castBarrel(_ out: inout PrimitiveEmitter, _ rect: Rect2D, _ color: ColorRGBA,
                                   cornerRadius: Float = 0.7, contrast: Bool) {
        if contrast {
            out.roundedRect(rect, fill: F.sootCharcoal, cornerRadius: cornerRadius, border: F.ivory, borderWidth: 0.75)
            return
        }
        F.barrel(&out, rect, color, cornerRadius: cornerRadius)
    }

    private static func castGlassTube(_ out: inout PrimitiveEmitter, _ rect: Rect2D, vertical: Bool, contrast: Bool) {
        out.roundedRect(rect.expanded(0.6), fill: F.rivetShadow, cornerRadius: 1.4)
        if contrast {
            out.roundedRect(rect, fill: F.sootCharcoal, cornerRadius: 1.0, border: F.ivory, borderWidth: 0.7)
            return
        }
        out.roundedRect(rect, fill: F.sootCharcoal, cornerRadius: 1.0,
                        gradient: LinearGradient(startColor: F.rivetShadow, endColor: F.castIron,
                                                 angleRadians: vertical ? 0 : .pi / 2))
        if vertical {
            out.line(from: Point2D(x: rect.x + 1.4, y: rect.y + 1.2),
                     to: Point2D(x: rect.x + 1.4, y: rect.maxY - 1.2),
                     color: F.ivory.opacity(0.32), width: 0.75, glow: 0)
            out.line(from: Point2D(x: rect.maxX - 1.1, y: rect.y + 1.5),
                     to: Point2D(x: rect.maxX - 1.1, y: rect.maxY - 1.5),
                     color: F.brassBright.opacity(0.22), width: 0.45, glow: 0)
        } else {
            out.line(from: Point2D(x: rect.x + 1.2, y: rect.y + 1.1),
                     to: Point2D(x: rect.maxX - 1.2, y: rect.y + 1.1),
                     color: F.ivory.opacity(0.36), width: 0.7, glow: 0)
        }
    }

    private static func drawPillowBlock(_ out: inout PrimitiveEmitter, at center: Point2D,
                                        width: Float = 6.5, height: Float = 10.0,
                                        accent: ColorRGBA, contrast: Bool) {
        let block = Rect2D(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        out.chamferRect(block.expanded(0.45), cut: 1.0, fill: F.rivetShadow)
        out.chamferRect(block, cut: 0.8, fill: contrast ? F.sootCharcoal : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.65,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.45))
        out.circle(.disk(center, 1.8), fill: F.rivetShadow)
        out.circle(.disk(center, 1.1), fill: contrast ? F.ivory : accent)
    }

    private static func drawPipeFlange(_ out: inout PrimitiveEmitter, x: Float, midY: Float,
                                       height: Float, contrast: Bool) {
        let fl = Rect2D(x: x - 1.8, y: midY - height / 2, width: 3.6, height: height)
        castBarrel(&out, fl, F.brass, cornerRadius: 0.6, contrast: contrast)
    }

    // MARK: - Mainplate Chassis, Gimbal Clamps & Top Crown

    /// Contoured octagonal brass watch mainplate housing with recessed horological cast-iron movement deck,
    /// blued movement screws, perimeter brass rails, and recessed mechanical gear wells.
    static func drawCaliberFrame(_ out: inout PrimitiveEmitter, zone: MetricID, load: Double,
                                 contrast: Bool, lowPower: Bool) {
        let r = frame
        let rim = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        // Outer heavy cast-iron octagonal caliber housing with lit metallic bevel
        out.chamferRect(r.expanded(1.4), cut: 9.0, fill: F.rivetShadow)
        out.chamferRect(r, cut: 8.2, fill: contrast ? F.rivetShadow : F.castIron,
                        border: rim, borderWidth: 1.3,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.18, 0.58))
        out.chamferRect(r.expanded(-2.2), cut: 6.8, fill: contrast ? F.rivetShadow : F.sootCharcoal,
                        border: contrast ? F.ivory.opacity(0.5) : F.brassDark, borderWidth: 0.7)
        if !contrast {
            // Top brushed-brass specular bevel catching the upper-left foundry lamp
            out.line(from: Point2D(x: r.x + 11, y: r.y + 0.6), to: Point2D(x: r.maxX - 11, y: r.y + 0.6),
                     color: F.brassBright.opacity(0.65), width: 0.85, glow: 0)
            // Four corner blued-steel horological movement screws anchoring the mainplate
            for (sx, sy, slot) in [(r.x + 7.5, r.y + 11.5, Float(0.6)), (r.maxX - 7.5, r.y + 11.5, 2.2),
                                   (r.x + 7.5, r.maxY - 9.5, 1.4), (r.maxX - 7.5, r.maxY - 9.5, 0.3)] {
                F.screw(&out, at: Point2D(x: sx, y: sy), slot: slot)
            }
        }
        // Recessed movement cavity bed with dark hollow gradient and subtle rear brass structural framing
        out.roundedRect(bed.expanded(0.8), fill: F.rivetShadow, cornerRadius: 3.0)
        out.roundedRect(bed, fill: F.rivetShadow, cornerRadius: 2.4,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.85,
                        gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.28))
        if !contrast {
            // Subtle machined cast-iron deck plates and perimeter brass datum rails inside the movement cavity
            let innerWell = bed.expanded(-3.0)
            out.roundedRect(innerWell, fill: F.sootCharcoal.opacity(0.45), cornerRadius: 1.8,
                            border: F.brassDark.opacity(0.32), borderWidth: 0.55)
            castPlate(&out, from: bed.x + 3.0, to: bed.maxX - 3.0, y: bed.y + 1.5, contrast: false)
            castPlate(&out, from: bed.x + 3.0, to: bed.maxX - 3.0, y: bed.maxY - 1.5, contrast: false)
            for rx in [bed.x + 2.0, bed.maxX - 2.0] {
                out.line(from: Point2D(x: rx, y: bed.y + 5), to: Point2D(x: rx, y: bed.maxY - 5),
                         color: F.brassDark.opacity(0.38), width: 1.1, glow: 0)
            }
        }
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
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.5))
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
        out.chamferRect(box.expanded(0.55), cut: 2.2, fill: F.rivetShadow)
        out.chamferRect(box, cut: 1.8, fill: contrast ? F.rivetShadow : F.sootCharcoal,
                        border: focused ? F.amberWarm : (contrast ? F.ivory : F.brass),
                        borderWidth: focused ? 1.15 : 0.8,
                        gradient: contrast ? nil : F.lit(F.sootCharcoal, 0.14, 0.35))
        let badgeW: Float = 36.0
        let badge = Rect2D(x: box.x + 3.2, y: box.y + 3.0, width: badgeW, height: box.height - 6.0)
        out.plinthPlate(title, badge, alignment: .center, metal: accent, contrast: contrast, lowPower: lowPower)
        let subBox = Rect2D(x: badge.maxX + 4.5, y: box.y + 3.0, width: max(30, box.width - badgeW - 68.0), height: box.height - 6.0)
        out.plinthText(subtitle, subBox, size: 6.6, least: 5.0, contrast ? F.ivory : F.parchment, alignment: .leading, bold: true)
        let valBox = Rect2D(x: box.maxX - 58.0, y: box.y + 3.5, width: 44.0, height: box.height - 7.0)
        out.plinthCounter(liveValue, valBox, contrast ? F.ivory : accent, alignment: .trailing, fills: true, contrast: contrast)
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
                         lowPower: Bool,
                         splitCaliber: Bool = false) {
        let load = HistoryPhysicalLoad.drive(zone, readings)
        if case .chassis = part {
            if splitCaliber {
                // In Split Caliber mode, the 9 converted brass leaves ARE the watch mainplate bed;
                // draw only the crisp outer locking bezel trim & corner screws so the bolted leaf seams stay visible!
                let r = frame
                let rim = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
                out.chamferRect(r, cut: 8.2, fill: .clear, border: rim, borderWidth: 1.35)
                out.roundedRect(bed, fill: .clear, cornerRadius: 2.4,
                                border: contrast ? F.ivory : F.brassDark, borderWidth: 0.85)
            } else {
                drawCaliberFrame(&out, zone: zone, load: load, contrast: contrast, lowPower: lowPower)
            }
            return
        }
        switch zone {
        case .cpu:
            drawCPUPart(&out, part: part, rows: rows, load: load, isPrimed: isPrimed, still: still, contrast: contrast, splitCaliber: splitCaliber)
        case .memory:
            drawMEMPart(&out, part: part, rows: rows, pressure: pressure, load: load, isPrimed: isPrimed, contrast: contrast, splitCaliber: splitCaliber)
        case .gpu:
            drawGPUPart(&out, part: part, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                        still: still, contrast: contrast, lowPower: lowPower, splitCaliber: splitCaliber)
        case .disk:
            drawSSDPart(&out, part: part, rows: rows, readings: readings, isPrimed: isPrimed, still: still, contrast: contrast, splitCaliber: splitCaliber)
        case .network:
            drawNETPart(&out, part: part, rows: rows, load: load, isPrimed: isPrimed,
                        socketsFallback: socketsFallback, still: still, contrast: contrast, splitCaliber: splitCaliber)
        case .battery:
            drawBATPart(&out, part: part, rows: rows, readings: readings, load: load, isPrimed: isPrimed,
                        still: still, contrast: contrast, splitCaliber: splitCaliber)
        }
    }

    // MARK: - 1. CPU: `HistoryCalculator` Leibniz Stepped-Drum + Vertical Spline-Arbor Rack-and-Pinion Lathe

    /// Pure deterministic geometry shared 1:1 between the closed `HistoryCalculator` drum, the 9-leaf reverse
    /// lathe sub-chassis skeleton (`drawCPUBackSkeleton`), the opened `CPU` lathe (`drawCPUPart`), and
    /// `HistorySplitCaliber.HeroKinematics` so the rigid Leibniz stepped drum (`65.8 × 16.2 pt`) docks to `0.00 px`.
    struct CPULayout: Sendable {
        let axleY: Float
        let leftG: Point2D
        let leftR: Float
        let pinG: Point2D
        let pinR: Float
        let idlerG: Point2D
        let idlerR: Float
        let drumLeft: Float
        let drumRight: Float
        let drumWidth: Float
        let drumRadius: Float
        let drumCenter: Point2D
        let splineX: Float
        let deckTop: Float
        let railX0: Float
        let railX1: Float
        let arborBot: Float
        let rowH: Float
    }

    static func cpuLayout(closedBox: Rect2D? = nil) -> CPULayout {
        let box = closedBox ?? Rect2D(x: 80.6, y: 102.2, width: 96.8, height: 41.5)
        let calc = HistoryCalculator(frame: box, level: 0.5, hot: false, rotor: GPURotor(), blurred: false, still: true)
        let drumW = calc.drumWidth      // ~65.8 pt exact 1:1 match with Main Panel CPU tile!
        let drumR = calc.drumRadius     // ~8.07 pt exact 1:1 match with Main Panel CPU tile!
        let axleY = bed.y + 30.0        // 69.0 pt (gives generous headroom for upper square pinion shaft + ticks!)
        let drumMidX = bed.midX - 1.0   // 128.0 pt (nearly dead-vertical hoist from closed center ~131.5!)
        let drumLeft = drumMidX - drumW * 0.5
        let drumRight = drumMidX + drumW * 0.5
        let leftR: Float = 11.2
        let pinR: Float = 6.6
        let idlerR: Float = 7.4
        let leftG = Point2D(x: bed.x + 15.5, y: axleY)
        let pinG = Point2D(x: leftG.x + leftR + pinR - 0.5, y: axleY)
        let idlerG = Point2D(x: pinG.x + pinR + idlerR - 0.5, y: axleY)
        let splineX = bed.maxX - 48.0   // 195.0 pt
        let deckTop = bed.y + 56.0
        let railX0 = bed.x + 84.0
        let railX1 = splineX - 7.0
        let arborBot = bed.maxY - 6.0
        let rowH = (bed.maxY - 8 - deckTop) / 5.0
        return CPULayout(
            axleY: axleY, leftG: leftG, leftR: leftR, pinG: pinG, pinR: pinR,
            idlerG: idlerG, idlerR: idlerR,
            drumLeft: drumLeft, drumRight: drumRight, drumWidth: drumW, drumRadius: drumR,
            drumCenter: Point2D(x: drumMidX, y: axleY),
            splineX: splineX, deckTop: deckTop, railX0: railX0, railX1: railX1,
            arborBot: arborBot, rowH: rowH
        )
    }

    /// Structural watch sub-chassis mounted directly on the reverse faces of the 9 turning leaves during `CPU`'s
    /// Split Caliber flip (zero blank black box during flip; solid foreground bridges then clamp over all seams!).
    static func drawCPUBackSkeleton(_ out: inout PrimitiveEmitter, contrast: Bool) {
        let l = cpuLayout()
        // 1. Upper lathe headstock & drum trough bed
        let upperBed = Rect2D(x: bed.x + 4, y: bed.y + 4, width: bed.width - 8, height: l.deckTop - bed.y - 8)
        out.roundedRect(upperBed, fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.28) : F.brassDark.opacity(0.55), borderWidth: 0.7)
        // Recessed chuck cradle alignment tracks
        out.roundedRect(Rect2D(x: l.drumLeft - 3, y: l.axleY - l.drumRadius - 2,
                               width: l.drumWidth + 6, height: l.drumRadius * 2 + 4),
                        fill: F.sootCharcoal.opacity(0.65), cornerRadius: 1.2,
                        border: contrast ? F.ivory.opacity(0.25) : F.brass.opacity(0.42), borderWidth: 0.65)
        // 2. Vertical spline-arbor trough & 5 horizontal rack-carriage channel beds
        out.roundedRect(Rect2D(x: l.splineX - 4.5, y: l.deckTop, width: 9.0, height: l.arborBot - l.deckTop + 2),
                        fill: F.rivetShadow, cornerRadius: 1.0)
        for i in 0..<5 {
            let y = l.deckTop + Float(i) * l.rowH
            let channel = Rect2D(x: bed.x + 4, y: y + 2, width: bed.width - 8, height: l.rowH - 4)
            out.roundedRect(channel, fill: F.rivetShadow.opacity(0.75), cornerRadius: 1.2,
                            border: contrast ? F.ivory.opacity(0.2) : F.brassDark.opacity(0.38), borderWidth: 0.6)
        }
        // 3. Upper crown mounting cleat recess
        out.roundedRect(crownRect.expanded(-1.5), fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.5), borderWidth: 0.65)
    }

    private static func drawCPUPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    load: Double, isPrimed: Bool, still: Bool, contrast: Bool, splitCaliber: Bool = false) {
        let l = cpuLayout()
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        let axleY = l.axleY
        let leftG = l.leftG, leftR = l.leftR
        let pinG = l.pinG, pinR = l.pinR
        let idlerG = l.idlerG, idlerR = l.idlerR
        let splineX = l.splineX
        let drumLeft = l.drumLeft
        let drumRight = l.drumRight
        let drumR = l.drumRadius
        let arborBot = l.arborBot
        let deckTop = l.deckTop
        let railX0 = l.railX0
        let railX1 = l.railX1
        let rowH = l.rowH
        let rate: Float = still ? 0 : Float(0.24 + 1.25 * load)
        let maxRowFrac = max(0.01, rows.prefix(5).map { Float($0.fraction) }.max() ?? 1.0)

        switch part {
        case .chassis:
            break
        case .busB:
            // Solid continuous cast-iron lower process carriage deck + upper lathe backplate sealing ALL leaf seams!
            let lowerDeck = Rect2D(x: bed.x + 2.5, y: deckTop - 1.5, width: bed.width - 5.0, height: bed.maxY - deckTop - 1.0)
            out.chamferRect(lowerDeck.expanded(0.45), cut: 1.8, fill: F.rivetShadow)
            out.chamferRect(lowerDeck, cut: 1.6, fill: F.sootCharcoal,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.sootCharcoal, 0.08, 0.30))
            let upperDeck = Rect2D(x: bed.x + 2.5, y: bed.y + 2.5, width: bed.width - 5.0, height: deckTop - bed.y - 6.5)
            out.chamferRect(upperDeck.expanded(0.45), cut: 1.8, fill: F.rivetShadow)
            out.chamferRect(upperDeck, cut: 1.6, fill: F.sootCharcoal,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.sootCharcoal, 0.10, 0.35))
            // Continuous horizontal brass dividing bridge + left baroque baluster stanchion + rear bearing girder
            castPlate(&out, from: bed.x + 3, to: bed.maxX - 3, y: deckTop - 3.0, contrast: contrast)
            castBaluster(&out, x: railX0, from: deckTop, to: bed.maxY - 4.0, contrast: contrast)
            F.girder(&out, Point2D(x: bed.x + 6, y: axleY), Point2D(x: drumLeft, y: axleY), width: 3.6)
            // Bridge bushing collar where the vertical spline arbor cleanly passes through the dividing plate
            castBarrel(&out, Rect2D(x: splineX - 4.4, y: deckTop - 5.8, width: 8.8, height: 5.4),
                       F.brassBright, cornerRadius: 0.7, contrast: contrast)
            if !contrast {
                for (sx, sy, slot) in [(lowerDeck.x + 3.6, lowerDeck.maxY - 3.6, Float(0.7)),
                                       (lowerDeck.maxX - 3.6, lowerDeck.maxY - 3.6, 2.1),
                                       (upperDeck.x + 3.6, upperDeck.y + 3.6, 1.4),
                                       (upperDeck.maxX - 3.6, upperDeck.y + 3.6, 0.3)] {
                    F.screw(&out, at: Point2D(x: sx, y: sy), slot: slot)
                }
            }

        case .busA:
            // Continuous vertical blued-steel splined arbor seated through the dividing bridge bushing down to bottom thrust bearing
            F.rod(&out, Point2D(x: splineX, y: axleY + 5.0), Point2D(x: splineX, y: arborBot), gauge: 3.0, shadows: false)
            for k in 0..<18 {
                let fy = axleY + 9 + Float(k) * ((arborBot - axleY - 13) / 17.0)
                out.line(from: Point2D(x: splineX - 1.4, y: fy - 1.0), to: Point2D(x: splineX + 1.4, y: fy + 1.0),
                         color: contrast ? F.ivory.opacity(0.55) : HistoryMovement.blued, width: 0.75, glow: 0)
            }
            drawPillowBlock(&out, at: Point2D(x: splineX, y: arborBot), width: 11.0, height: 6.2,
                            accent: F.brassBright, contrast: contrast)

        case .seed:
            // 3-gear reduction headstock (`leftG -> pinG -> idlerG`) driving the exact 1:1 `HistoryCalculator`
            // Leibniz stepped drum (`65.8 × 16.2 pt`) cradled between bolted brass chuck pillow blocks -> 90° miter gearbox!
            let ratio1 = leftR / pinR
            let ratio2 = leftR / idlerR
            F.bayMiniGear(&out, center: leftG, radius: leftR, teeth: 14, color: heat, contrast: contrast,
                          rotor: still ? GPURotor() : GPURotor(rate: rate), pawlLocked: still)
            F.bayMiniGear(&out, center: pinG, radius: pinR, teeth: 8, color: contrast ? F.ivory : F.verdigrisBright,
                          contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: -rate * ratio1), pawlLocked: still)
            F.bayMiniGear(&out, center: idlerG, radius: idlerR, teeth: 10, color: contrast ? F.ivory : F.brass,
                          contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: rate * ratio2), pawlLocked: still)
            F.jewel(&out, at: leftG, radius: 1.8)
            F.jewel(&out, at: pinG, radius: 1.35)
            F.jewel(&out, at: idlerG, radius: 1.45)

            // Continuous horizontal steel arbor from headstock reduction train through the Leibniz drum to miter gearbox
            F.rod(&out, Point2D(x: idlerG.x, y: axleY), Point2D(x: splineX, y: axleY), gauge: 2.8, shadows: false)

            // Edge-on brass headstock drive spur wheel directly left of the drum (`HistoryCalculator` craft!)
            let driveWheelX = drumLeft - 7.8
            castBarrel(&out, Rect2D(x: driveWheelX - 1.9, y: axleY - drumR - 1.4, width: 3.8, height: 2 * drumR + 2.8),
                       F.brassBright, cornerRadius: 0.5, contrast: contrast)
            // Output coupling collar directly right of the drum feeding the 90° bevel miter gearbox
            let couplerX = drumRight + 9.0
            castBarrel(&out, Rect2D(x: couplerX - 2.2, y: axleY - 5.2, width: 4.4, height: 10.4),
                       F.brass, cornerRadius: 0.6, contrast: contrast)

            // Recessed machined brass-rimmed chuck trough sized 1:1 for the rigid `65.8 × 16.2 pt` Hero Leibniz Drum!
            let cyl = Rect2D(x: drumLeft, y: axleY - drumR, width: l.drumWidth, height: 2 * drumR)
            if splitCaliber {
                out.roundedRect(cyl.expanded(0.8), fill: F.rivetShadow, cornerRadius: 1.4,
                                border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.75)
                // Bottom recessed brass saddle ribs showing where the drum bayonets in
                for rx in stride(from: cyl.x + 8, through: cyl.maxX - 8, by: 12) {
                    out.line(from: Point2D(x: rx, y: cyl.y + 1.5), to: Point2D(x: rx, y: cyl.maxY - 1.5),
                             color: contrast ? F.ivory.opacity(0.18) : F.brassDark.opacity(0.35), width: 0.7, glow: 0)
                }
            } else {
                let calc = HistoryCalculator(frame: Rect2D(x: 80.6, y: 102.2, width: 96.8, height: 41.5),
                                             level: Float(load), hot: load >= 0.85,
                                             rotor: still ? GPURotor() : GPURotor(rate: rate),
                                             blurred: false, still: still)
                calc.drawHeroDrum(&out, at: l.drumCenter, radius: drumR, width: l.drumWidth, contrast: contrast)
            }
            // Bolted headstock & tailstock brass chuck pillow blocks cradling `drumLeft` & `drumRight`!
            drawPillowBlock(&out, at: Point2D(x: drumLeft - 2.6, y: axleY), width: 5.4, height: 13.5, accent: F.brassBright, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: drumRight + 2.6, y: axleY), width: 5.4, height: 13.5, accent: F.brassBright, contrast: contrast)

            // Upper square pinion shaft matching `HistoryCalculator` 1:1 (0..10 scale notches + glowing load bar + sliding spur pinion!)
            let guideY = axleY - drumR - 6.8
            F.rod(&out, Point2D(x: drumLeft - 4, y: guideY), Point2D(x: drumRight + 4, y: guideY), gauge: 2.4, shadows: false)
            for i in 0...10 {
                let nx = drumLeft + 3.0 + (l.drumWidth - 6.0) * Float(i) / 10.0
                out.line(from: Point2D(x: nx, y: guideY - 1.8), to: Point2D(x: nx, y: guideY - (i.isMultiple(of: 5) ? 4.4 : 3.2)),
                         color: i >= 8 && !contrast ? F.rustBright : F.ivory.opacity(0.86), width: 0.7, glow: 0)
            }
            let masterX = drumLeft + 3.0 + Float(min(1, max(0, load))) * (l.drumWidth - 6.0)
            out.line(from: Point2D(x: drumLeft + 2, y: guideY), to: Point2D(x: masterX, y: guideY),
                     color: heat, width: 2.1, glow: 0)
            castBarrel(&out, Rect2D(x: masterX - 4.4, y: guideY - 2.0, width: 8.8, height: 4.0),
                       HistoryMovement.blued, cornerRadius: 0.6, contrast: contrast)
            castBarrel(&out, Rect2D(x: masterX - 2.2, y: guideY - 4.4, width: 4.4, height: 8.8),
                       F.brassBright, cornerRadius: 0.6, contrast: contrast)
            // Vertical brass stanchions tying the upper square pinion shaft down to the headstock & tailstock chucks
            for sx in [drumLeft - 2.6, drumRight + 2.6] {
                F.rod(&out, Point2D(x: sx, y: guideY - 1.5), Point2D(x: sx, y: axleY - 6.0), gauge: 1.8, shadows: false)
                F.rivet(&out, at: Point2D(x: sx, y: guideY), radius: 1.2, cap: F.brassBright)
            }

            // Bolted 90° bevel miter gearbox housing seated cleanly IN FRONT of both shafts at `splineX`
            let miter = Rect2D(x: splineX - 7.5, y: axleY - 7.5, width: 15.0, height: 15.0)
            out.chamferRect(miter.expanded(0.55), cut: 2.2, fill: F.rivetShadow)
            out.chamferRect(miter, cut: 2.0, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.9,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.48))
            out.line(from: Point2D(x: miter.x + 2.8, y: miter.maxY - 2.8), to: Point2D(x: miter.maxX - 2.8, y: miter.y + 2.8),
                     color: heat, width: 1.6, glow: 0)
            F.jewel(&out, at: Point2D(x: splineX, y: axleY), radius: 1.7)
            if !contrast {
                F.screw(&out, at: Point2D(x: miter.x + 2.6, y: miter.y + 2.6), slot: 0.8)
                F.screw(&out, at: Point2D(x: miter.maxX - 2.6, y: miter.maxY - 2.6), slot: 2.3)
            }

        case .stage(let idx):
            let y = deckTop + Float(idx) * rowH
            let row = idx < rows.count ? rows[idx] : nil
            let midY = y + rowH / 2
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let relShare = row.map { Float($0.fraction) / maxRowFrac } ?? 0
            let rowColor = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.28, row!.fraction), highContrast: contrast) : F.brassDark)

            if idx > 0 {
                out.line(from: Point2D(x: bed.x + 5, y: y), to: Point2D(x: bed.maxX - 5, y: y),
                         color: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.45), width: 0.65, glow: 0)
            }
            let nameBox = Rect2D(x: bed.x + 6, y: y + 2.2, width: 73, height: 11.5)
            let pidBox = Rect2D(x: bed.x + 6, y: y + 13.8, width: 73, height: 9.0)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.6, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", pidBox, size: 5.2, least: 4.8, contrast ? F.ivory.opacity(0.75) : F.parchment)
            } else {
                out.plinthText("\(idx + 1). —", nameBox, size: 6.1, least: 5.0, F.parchment.opacity(0.5))
            }

            // Left brass journal collar on baluster + right bevel takeoff gearbox on vertical spline arbor
            castBarrel(&out, Rect2D(x: railX0 - 2.2, y: midY - 4.2, width: 4.4, height: 8.4),
                       F.brass, cornerRadius: 0.6, contrast: contrast)
            let takeoff = Rect2D(x: splineX - 4.6, y: midY - 4.6, width: 9.2, height: 9.2)
            out.chamferRect(takeoff.expanded(0.4), cut: 1.2, fill: F.rivetShadow)
            out.chamferRect(takeoff, cut: 1.0, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: row == nil ? F.brassDark : rowColor, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.45))
            F.jewel(&out, at: Point2D(x: splineX, y: midY), radius: row == nil ? 0.9 : 1.35)

            // Square steel lead-screw with machined rack teeth (engaged teeth glow warm brass up to pinion carriage!)
            F.rod(&out, Point2D(x: railX0 + 2.2, y: midY), Point2D(x: splineX - 4.6, y: midY), gauge: 2.2, shadows: false)
            let cx = railX0 + 7.5 + max(frac, relShare * 0.25) * max(1, (railX1 - railX0) - 12.0)
            let toothCount = 13
            for t in 1..<toothCount {
                let tx = railX0 + 3.5 + Float(t) * ((railX1 - railX0 - 4.5) / Float(toothCount))
                let engagedTooth = row != nil && tx <= cx
                out.line(from: Point2D(x: tx, y: midY - 3.6), to: Point2D(x: tx, y: midY - 1.3),
                         color: engagedTooth ? rowColor : (contrast ? F.ivory.opacity(0.48) : F.brassDark),
                         width: engagedTooth ? 0.95 : 0.65, glow: 0)
            }
            if row != nil {
                out.line(from: Point2D(x: railX0 + 2.2, y: midY), to: Point2D(x: cx, y: midY),
                         color: rowColor, width: 2.0, glow: 0)
                // Edge-on blued-steel sleeve + machined brass spur pinion carriage
                castBarrel(&out, Rect2D(x: cx - 5.2, y: midY - 2.5, width: 10.4, height: 5.0),
                           HistoryMovement.blued, cornerRadius: 0.6, contrast: contrast)
                castBarrel(&out, Rect2D(x: cx - 2.8, y: midY - 6.8, width: 5.6, height: 13.6),
                           rowColor, cornerRadius: 0.7, contrast: contrast)
                out.circle(.disk(Point2D(x: cx, y: midY), 1.3), fill: F.rivetShadow)
            }

            // Recessed mechanical odometer drum for process CPU %
            let valBox = Rect2D(x: splineX + 6.5, y: midY - 6.2, width: bed.maxX - (splineX + 10.0), height: 12.4)
            let reading = row.map { M.formattedReading($0, for: .cpu) } ?? (isPrimed ? "—" : "…")
            out.plinthCounter(reading, valBox, row == nil ? F.parchment.opacity(0.5) : rowColor,
                              alignment: .trailing, fills: true, contrast: contrast)
        }
    }

    // MARK: - 2. MEM: Babbage–Zuse Slotted Address-Magazine Cabinet & Lead-Screw Selector Ledger

    /// Pure deterministic geometry shared 1:1 between the opened `MEM` cabinet (`drawMEMPart`), the 9-leaf reverse
    /// sub-chassis skeleton (`drawMEMBackSkeleton`), and `HistorySplitCaliber.HeroKinematics` so the rigid `r = 6.2`
    /// 12-tooth brass address-selector wheel docks to `0.00 px` error at every RAM level `0..100%`.
    struct MEMLayout: Sendable {
        let tower: Rect2D
        let leftColX: Float
        let rightColX: Float
        let topCrossheadY: Float
        let botAnvilY: Float
        let cavityTop: Float
        let cavityBot: Float
        let stackTotalH: Float
        let stackTopY: Float
        let clampJawY: Float
        let wheelCenter: Point2D
        let springTop: Float
        let springBot: Float
        let fulcrumX: Float
        let ledger: Rect2D
    }

    static func memLayout(load: Double) -> MEMLayout {
        let tower = Rect2D(x: bed.x + 4, y: bed.y + 4, width: 78, height: bed.height - 8)
        let leftColX = tower.x + 5.5
        let rightColX = tower.maxX - 5.5
        let topCrossheadY = tower.y + 10.5
        let botAnvilY = tower.maxY - 9.0
        let cavityTop = topCrossheadY + 5.5
        let cavityBot = botAnvilY - 4.5
        let clampedLoad = Float(min(1.0, max(0.0, load)))
        let stackTotalH: Float = 68.0 + clampedLoad * 38.0
        let stackTopY = cavityBot - stackTotalH
        let clampJawY = stackTopY - 2.6
        let wheelCenter = Point2D(x: tower.midX, y: clampJawY - 10.6)
        let springTop = cavityTop + 3.2
        let springBot = wheelCenter.y - 10.0
        let fulcrumX = tower.maxX + 9.0
        let ledgerX = fulcrumX + 9.5
        let ledger = Rect2D(x: ledgerX, y: tower.y + 3, width: bed.maxX - 4 - ledgerX, height: tower.height - 6)
        return MEMLayout(
            tower: tower, leftColX: leftColX, rightColX: rightColX,
            topCrossheadY: topCrossheadY, botAnvilY: botAnvilY,
            cavityTop: cavityTop, cavityBot: cavityBot,
            stackTotalH: stackTotalH, stackTopY: stackTopY,
            clampJawY: clampJawY, wheelCenter: wheelCenter,
            springTop: springTop, springBot: springBot,
            fulcrumX: fulcrumX, ledger: ledger
        )
    }

    /// Structural watch sub-chassis mounted directly on the reverse faces of the 9 turning leaves during `MEM`'s
    /// Split Caliber flip (no sliced foreground text or thin borders!). Solid continuous watch bridges (`busB`,
    /// `busA`, `seed`, `crown`) then clamp over the locked 9-leaf joints so the opened `MEM` cabinet has zero seam slashes.
    static func drawMEMBackSkeleton(_ out: inout PrimitiveEmitter, load: Double, contrast: Bool) {
        let m = memLayout(load: load)
        let cavityH = m.cavityBot - m.cavityTop
        // 1. Recessed 8-bank magazine structural bay & horizontal shelf ribs
        let well = Rect2D(x: m.leftColX + 1.0, y: m.cavityTop - 1.0,
                          width: m.rightColX - m.leftColX - 2.0, height: cavityH + 2.0)
        out.roundedRect(well, fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.3) : F.brassDark.opacity(0.55), borderWidth: 0.7)
        for bank in 0..<8 {
            let sy = m.cavityBot - (Float(bank) + 0.5) * (cavityH / 8.0)
            out.line(from: Point2D(x: m.leftColX + 3.0, y: sy), to: Point2D(x: m.rightColX - 3.0, y: sy),
                     color: contrast ? F.ivory.opacity(0.2) : F.brassDark.opacity(0.38), width: 0.8, glow: 0)
        }
        // 2. Central lead-screw channel & upper/lower bolster mounting pads
        out.roundedRect(Rect2D(x: m.fulcrumX - 3.0, y: m.topCrossheadY, width: 6.0, height: m.botAnvilY - m.topCrossheadY),
                        fill: F.rivetShadow, cornerRadius: 1.0)
        // 3. Right ledger sub-bay mounting rails (5 horizontal brass cleats welcoming the solid ledger bridge!)
        out.roundedRect(m.ledger.expanded(-1.5), fill: F.rivetShadow.opacity(0.85), cornerRadius: 1.8,
                        border: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.45), borderWidth: 0.65)
        let slotH = (m.ledger.height - 8.0) / 5.0
        for i in 1..<5 {
            let sy = m.ledger.y + 4.0 + Float(i) * slotH
            out.line(from: Point2D(x: m.ledger.x + 5, y: sy), to: Point2D(x: m.ledger.maxX - 5, y: sy),
                     color: contrast ? F.ivory.opacity(0.2) : F.brassDark.opacity(0.45), width: 0.7, glow: 0)
        }
        // 4. Upper crown mounting cleat recess
        out.roundedRect(crownRect.expanded(-1.5), fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.5), borderWidth: 0.65)
    }

    private static func drawMEMPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    pressure: Double?, load: Double, isPrimed: Bool, contrast: Bool, splitCaliber: Bool = false) {
        let springCol: ColorRGBA = contrast ? F.ivory
            : (pressure ?? 0) >= 0.9 ? F.rustBright
            : (pressure ?? 0) >= 0.4 ? F.amberWarm : F.verdigrisBright

        let m = memLayout(load: load)
        let tower = m.tower
        let leftColX = m.leftColX
        let rightColX = m.rightColX
        let topCrossheadY = m.topCrossheadY
        let botAnvilY = m.botAnvilY
        let cavityTop = m.cavityTop
        let cavityBot = m.cavityBot
        let cavityH = cavityBot - cavityTop
        let fulcrumX = m.fulcrumX
        let ledger = m.ledger
        let slotH = (ledger.height - 8.0) / 5.0

        // Distribute exact `m.stackTotalH` proportionally across `#1..#5` so cartridge heights visually reflect real
        // memory footprint AND cartridge #1's top ALWAYS meets `m.stackTopY` (`0.00 px` clamp-jaw gap!).
        let gap: Float = 2.4
        let minCardH: Float = 10.6
        let extraBudget = max(0, m.stackTotalH - gap * 4.0 - minCardH * 5.0)
        let rawWeights: [Float] = (0..<5).map { i in
            guard i < rows.count else { return 0.12 }
            return pow(max(0.08, Float(rows[i].fraction)), 0.85)
        }
        let totalW = max(0.001, rawWeights.reduce(0, +))
        let maxRowFrac = max(0.01, rows.prefix(5).map { Float($0.fraction) }.max() ?? 1.0)

        var discRects: [Rect2D] = Array(repeating: .zero, count: 5)
        var cursorY = cavityBot
        for idx in (0..<5).reversed() {
            let dh = minCardH + extraBudget * (rawWeights[idx] / totalW)
            let dy = cursorY - dh
            let innerL = leftColX + 4.0
            let innerR = rightColX - 4.0
            discRects[idx] = Rect2D(x: innerL, y: dy, width: max(20, innerR - innerL), height: dh)
            cursorY = dy - gap
        }

        switch part {
        case .chassis:
            break
        case .busB:
            // Solid continuous cast-iron & brass engraved address ledger bridge clamping across the leaf seams!
            out.chamferRect(ledger.expanded(0.6), cut: 2.2, fill: F.rivetShadow)
            out.chamferRect(ledger, cut: 2.0, fill: F.sootCharcoal,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.9,
                            gradient: contrast ? nil : F.lit(F.sootCharcoal, 0.10, 0.35))
            if !contrast {
                for (lx, ly, slot) in [(ledger.x + 3.6, ledger.y + 3.6, Float(0.4)), (ledger.maxX - 3.6, ledger.y + 3.6, 1.8),
                                       (ledger.x + 3.6, ledger.maxY - 3.6, 2.5), (ledger.maxX - 3.6, ledger.maxY - 3.6, 0.9)] {
                    F.screw(&out, at: Point2D(x: lx, y: ly), slot: slot)
                }
            }
            // Graduated 0..10 brass capacity scale along the central lead-screw bus
            for i in 0...10 {
                let ty = cavityBot - (cavityBot - cavityTop) * Float(i) / 10.0
                out.line(from: Point2D(x: fulcrumX + 2.5, y: ty),
                         to: Point2D(x: fulcrumX + (i.isMultiple(of: 5) ? 6.4 : 4.6), y: ty),
                         color: i >= 8 && !contrast ? F.rustBright : F.ivory.opacity(0.82),
                         width: i.isMultiple(of: 5) ? 0.85 : 0.65, glow: 0)
            }

        case .busA:
            // Continuous vertical threaded steel lead-screw address selector bus anchored in top & bottom pillow blocks
            F.rod(&out, Point2D(x: fulcrumX, y: topCrossheadY), Point2D(x: fulcrumX, y: botAnvilY), gauge: 2.6, shadows: false)
            if !contrast {
                for k in 0..<24 {
                    let fy = topCrossheadY + 6 + Float(k) * ((botAnvilY - topCrossheadY - 12) / 23.0)
                    out.line(from: Point2D(x: fulcrumX - 1.2, y: fy - 0.8), to: Point2D(x: fulcrumX + 1.2, y: fy + 0.8),
                             color: HistoryMovement.blued, width: 0.65, glow: 0)
                }
            }
            drawPillowBlock(&out, at: Point2D(x: fulcrumX, y: topCrossheadY), width: 7.4, height: 5.8, accent: F.brass, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: fulcrumX, y: botAnvilY), width: 7.4, height: 5.8, accent: F.brass, contrast: contrast)

        case .seed:
            // Solid continuous Babbage–Zuse Address Magazine Frame bridging the left leaf seams:
            // recessed 8-bank headroom rails, turned balusters, top/bottom bolsters, unobstructed compression spring
            // strictly ABOVE the machined cast-iron Clamp Yoke & Wheel Bearing Saddle (`wheelCenter`)!
            let innerWell = Rect2D(x: leftColX + 1.4, y: cavityTop, width: rightColX - leftColX - 2.8, height: cavityH)
            out.roundedRect(innerWell, fill: F.rivetShadow, cornerRadius: 1.5,
                            border: contrast ? F.ivory.opacity(0.35) : F.brassDark.opacity(0.45), borderWidth: 0.6)
            for bank in 0..<8 {
                let sy = cavityBot - (Float(bank) + 0.5) * (cavityH / 8.0)
                out.line(from: Point2D(x: leftColX + 3.2, y: sy), to: Point2D(x: rightColX - 3.2, y: sy),
                         color: contrast ? F.ivory.opacity(0.18) : F.brassDark.opacity(0.32), width: 0.65, glow: 0)
                out.line(from: Point2D(x: leftColX + 1.8, y: sy), to: Point2D(x: leftColX + 4.4, y: sy),
                         color: contrast ? F.ivory.opacity(0.45) : F.brass.opacity(0.60), width: 1.1, glow: 0)
                out.roundedRect(Rect2D(x: rightColX - 1.4, y: sy - 1.4, width: 2.8, height: 2.8),
                                fill: F.rivetShadow, cornerRadius: 0.4)
            }

            castBaluster(&out, x: leftColX, from: topCrossheadY + 3.5, to: botAnvilY - 3.5, contrast: contrast)
            castBaluster(&out, x: rightColX, from: topCrossheadY + 3.5, to: botAnvilY - 3.5, contrast: contrast)
            F.rod(&out, Point2D(x: tower.midX, y: tower.y + 3), Point2D(x: tower.midX, y: tower.maxY - 3), gauge: 2.4, shadows: false)

            // Bolted top magazine crosshead bolster + knurled tension lead-screw cap
            let crosshead = Rect2D(x: tower.x + 1, y: topCrossheadY - 3.8, width: tower.width - 2, height: 7.6)
            out.chamferRect(crosshead.expanded(0.4), cut: 1.4, fill: F.rivetShadow)
            out.chamferRect(crosshead, cut: 1.2, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.8,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.5))
            castPlate(&out, from: tower.x + 2, to: tower.maxX - 2, y: topCrossheadY + 3.8, contrast: contrast)
            castBarrel(&out, Rect2D(x: tower.midX - 11.0, y: tower.y + 0.5, width: 22.0, height: 4.8),
                       F.brassBright, cornerRadius: 0.9, contrast: contrast)
            F.jewel(&out, at: Point2D(x: tower.midX, y: topCrossheadY), radius: 1.5)

            // Bolted bottom magazine floor bolster
            let anvil = Rect2D(x: tower.x + 1, y: botAnvilY - 3.8, width: tower.width - 2, height: 7.6)
            out.chamferRect(anvil.expanded(0.4), cut: 1.4, fill: F.rivetShadow)
            out.chamferRect(anvil, cut: 1.2, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.8,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.22, 0.52))
            castPlate(&out, from: tower.x + 2, to: tower.maxX - 2, y: botAnvilY - 3.8, contrast: contrast)
            for rx in [leftColX, rightColX] {
                F.rivet(&out, at: Point2D(x: rx, y: topCrossheadY), radius: 1.4, cap: F.brassBright)
                F.rivet(&out, at: Point2D(x: rx, y: botAnvilY), radius: 1.4, cap: F.brassBright)
            }

            // 1) Unobstructed 3D Helical Compression Spring strictly ABOVE the Wheel Saddle Anvil Pad (`springTop..springBot`)!
            let turns = 6
            let pitch = max(2.0, (m.springBot - m.springTop) / Float(turns))
            let halfW: Float = 9.2
            for i in 0..<turns {
                let ty = m.springTop + Float(i) * pitch
                let a = Point2D(x: tower.midX + halfW, y: ty)
                let b = Point2D(x: tower.midX - halfW, y: ty + pitch * 0.42)
                let c = Point2D(x: tower.midX + halfW, y: ty + pitch)
                out.line(from: a, to: b, color: contrast ? F.ivory.opacity(0.42) : F.mix(springCol, F.rivetShadow, 0.62), width: 1.35, glow: 0)
                out.line(from: b, to: c, color: F.rivetShadow, width: 3.0, glow: 0)
                out.line(from: b, to: c, color: springCol, width: 1.7, glow: 0)
            }

            // 2) Machined Cast-Iron Headroom Clamp Yoke + Circular Wheel Bearing Saddle (`wheelCenter`, ZERO spring overlap!)
            let dockC = m.wheelCenter
            // Flat brass top spring-anvil pad receiving the bottom coil of the compression spring
            let anvilPad = Rect2D(x: tower.midX - 11.5, y: m.springBot - 1.2, width: 23.0, height: 2.8)
            castBarrel(&out, anvilPad, F.brassBright, cornerRadius: 0.6, contrast: contrast)
            // Cast-iron arched yoke housing connecting the top spring-anvil pad down to the horizontal clamp jaw
            let yokeBox = Rect2D(x: tower.midX - 10.2, y: dockC.y - 8.2, width: 20.4, height: (m.clampJawY - (dockC.y - 8.2)))
            out.chamferRect(yokeBox.expanded(0.4), cut: 2.0, fill: F.rivetShadow)
            out.chamferRect(yokeBox, cut: 1.8, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.24, 0.48))
            // Machined brass circular docking collar (`r = 8.0`, cradling the rigid `r = 6.2` Hero Address-Selector Wheel!)
            out.circle(.disk(dockC, 8.4), fill: F.rivetShadow)
            out.circle(.disk(dockC, 7.8), fill: contrast ? F.ivory : F.brass, ringWidth: 1.6)
            if !splitCaliber {
                let cam = HistoryCamStack(frame: Rect2D(x: dockC.x - 20, y: dockC.y - 30, width: 49.6, height: 78.3),
                                          level: Float(load), hot: load >= 0.85, pressure: pressure, rotor: GPURotor())
                cam.drawPressWheel(&out, at: dockC, radius: HistoryCamStack.pressWheelRadius, rotating: false)
            }

            // 3) Horizontal cast-iron headroom clamp jaw pressing directly on top of cartridge #1 + right watermark shuttle
            let jawRect = Rect2D(x: leftColX + 3.2, y: m.clampJawY - 2.2, width: rightColX - leftColX - 6.4, height: 4.4)
            castBarrel(&out, jawRect, F.castIron, cornerRadius: 0.7, contrast: contrast)
            out.line(from: Point2D(x: jawRect.x + 2, y: jawRect.y + 0.8),
                     to: Point2D(x: jawRect.maxX - 2, y: jawRect.y + 0.8),
                     color: springCol, width: 1.15, glow: 0)
            // Mirror Main Panel's right watermark linkage: clamp jaw -> right slotted bushing -> lead-screw ruby shuttle!
            castBarrel(&out, Rect2D(x: rightColX - 2.4, y: m.clampJawY - 2.6, width: 4.8, height: 5.2),
                       F.brassBright, cornerRadius: 0.6, contrast: contrast)
            out.line(from: Point2D(x: rightColX + 2.0, y: m.clampJawY), to: Point2D(x: fulcrumX, y: m.clampJawY),
                     color: F.rivetShadow, width: 2.6, glow: 0)
            out.line(from: Point2D(x: rightColX + 2.0, y: m.clampJawY), to: Point2D(x: fulcrumX, y: m.clampJawY),
                     color: springCol, width: 1.3, glow: 0)
            out.roundedRect(Rect2D(x: fulcrumX - 2.8, y: m.clampJawY - 2.8, width: 5.6, height: 5.6),
                            fill: F.castIron, cornerRadius: 0.8, border: F.brassBright, borderWidth: 0.7)
            F.jewel(&out, at: Point2D(x: fulcrumX, y: m.clampJawY), radius: 1.35)
            out.line(from: Point2D(x: fulcrumX + 2.5, y: m.clampJawY), to: Point2D(x: fulcrumX + 6.8, y: m.clampJawY),
                     color: contrast ? F.ivory : springCol, width: 1.25, glow: 0)

        case .stage(let idx):
            let row = idx < rows.count ? rows[idx] : nil
            let disc = discRects[idx]
            let metals = [F.amberWarm, F.copper, F.brass, F.verdigris, F.copper]
            let metal: ColorRGBA = contrast ? F.ivory : (row == nil ? F.castIron : metals[idx % metals.count])

            // Zuse-style Machined Slotted Brass/Bronze Memory Cartridge keyed between left address rail & right bus wall!
            let bodyRect = Rect2D(x: disc.x, y: disc.y + 0.5, width: disc.width, height: max(8.5, disc.height - 1.0))
            out.roundedRect(bodyRect.expanded(0.45), fill: F.rivetShadow, cornerRadius: 1.6)
            castBarrel(&out, bodyRect, metal, cornerRadius: 1.4, contrast: contrast)
            // Left address-rack locking tab keyed into `leftColX`
            castBarrel(&out, Rect2D(x: leftColX + 1.4, y: bodyRect.midY - 2.1, width: 3.2, height: 4.2),
                       F.brassBright, cornerRadius: 0.4, contrast: contrast)
            if !contrast {
                out.line(from: Point2D(x: bodyRect.x + 2.0, y: bodyRect.y + 0.8),
                         to: Point2D(x: bodyRect.maxX - 2.0, y: bodyRect.y + 0.8),
                         color: F.mix(metal, F.ivory, 0.60), width: 0.85, glow: 0)
            }

            // Left engraved rank plaque (`#1..#5`) + Right segmented brass page-block teeth proportional to RAM share!
            let badgeW: Float = 13.5
            let badge = Rect2D(x: bodyRect.x + 2.4, y: bodyRect.midY - 4.3, width: badgeW, height: 8.6)
            out.roundedRect(badge, fill: F.rivetShadow.opacity(0.82), cornerRadius: 1.0,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.5)
            out.plinthText("#\(idx + 1)", badge,
                           size: 5.8, least: 4.8, F.ivory, alignment: .center, bold: true)

            let teethWell = Rect2D(x: badge.maxX + 3.0, y: bodyRect.midY - 3.6,
                                   width: max(12, bodyRect.maxX - badge.maxX - 5.4), height: 7.2)
            out.roundedRect(teethWell, fill: F.rivetShadow.opacity(0.75), cornerRadius: 0.9,
                            border: contrast ? F.ivory.opacity(0.4) : F.brassDark.opacity(0.7), borderWidth: 0.45)
            let cellCount = 5
            let relShare = row.map { Float($0.fraction) / maxRowFrac } ?? 0
            let litCells = row == nil ? 0 : max(1, Int((relShare * Float(cellCount)).rounded()))
            let cellGap: Float = 1.2
            let cellW = max(2.0, (teethWell.width - 2.4 - cellGap * Float(cellCount - 1)) / Float(cellCount))
            for c in 0..<cellCount {
                let cx = teethWell.x + 1.2 + Float(c) * (cellW + cellGap)
                let cellRect = Rect2D(x: cx, y: teethWell.y + 1.1, width: cellW, height: teethWell.height - 2.2)
                if c < litCells {
                    castBarrel(&out, cellRect, idx == 0 ? F.brassBright : metal, cornerRadius: 0.45, contrast: contrast)
                } else {
                    out.roundedRect(cellRect, fill: F.sootCharcoal.opacity(0.7), cornerRadius: 0.4)
                }
            }

            let sy = ledger.y + 4.0 + Float(idx) * slotH
            let midY = sy + slotH / 2
            if idx > 0 {
                out.line(from: Point2D(x: ledger.x + 3, y: sy), to: Point2D(x: ledger.maxX - 3, y: sy),
                         color: contrast ? F.ivory.opacity(0.3) : F.brassDark.opacity(0.6), width: 0.65, glow: 0)
            }

            // ZERO SOLID-THROUGH-SOLID CROSSING:
            // Brass bus-contact tongue exits horizontally from cartridge -> passes THROUGH machined bronze guide bushing
            // seated on `rightColX` -> pivots cleanly at `fulcrumX` on a ruby jewel -> points into the ledger row!
            let guidePt = Point2D(x: rightColX, y: disc.midY)
            let pivotY = (disc.midY + midY) * 0.5
            let fulcrumPt = Point2D(x: fulcrumX, y: pivotY)
            let pointerPt = Point2D(x: ledger.x + 3.0, y: midY)

            out.line(from: Point2D(x: disc.maxX - 0.5, y: disc.midY), to: guidePt, color: F.rivetShadow, width: 2.8, glow: 0)
            out.line(from: Point2D(x: disc.maxX - 0.5, y: disc.midY), to: guidePt,
                     color: contrast ? F.ivory : (row == nil ? F.brassDark : F.brassBright), width: 1.5, glow: 0)
            out.circle(.disk(Point2D(x: disc.maxX, y: disc.midY), 1.5),
                       fill: contrast ? F.ivory : (row == nil ? F.castIron : springCol))

            castBarrel(&out, Rect2D(x: rightColX - 2.6, y: disc.midY - 2.8, width: 5.2, height: 5.6),
                       F.brassBright, cornerRadius: 0.7, contrast: contrast)
            out.roundedRect(Rect2D(x: rightColX - 1.5, y: disc.midY - 1.0, width: 3.0, height: 2.0),
                            fill: F.rivetShadow, cornerRadius: 0.4)

            let armPts = [Point2D(x: rightColX + 1.8, y: disc.midY), fulcrumPt, pointerPt]
            out.path(armPts, color: F.rivetShadow, width: 2.5)
            out.path(armPts, color: contrast ? F.ivory.opacity(row == nil ? 0.35 : 0.95) : (row == nil ? F.brassDark : F.brassBright), width: 1.2)
            out.circle(.disk(fulcrumPt, 2.5), fill: F.rivetShadow)
            F.jewel(&out, at: fulcrumPt, radius: 1.35)
            out.circle(.disk(pointerPt, 1.5), fill: contrast ? F.ivory : (idx == 0 && row != nil ? springCol : F.brassBright))

            // Ledger process row + recessed `plinthCounter` memory drum
            let nameBox = Rect2D(x: ledger.x + 7, y: sy + 2.5, width: ledger.width - 12, height: 11.5)
            let metaBox = Rect2D(x: ledger.x + 7, y: sy + 16.0, width: ledger.width - 57, height: 10.0)
            let valBox = Rect2D(x: ledger.maxX - 49, y: sy + 14.5, width: 44, height: 12.2)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.6, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", metaBox, size: 5.2, least: 4.8, contrast ? F.ivory.opacity(0.75) : F.parchment)
                out.plinthCounter(M.formattedReading(row, for: .memory), valBox,
                                  idx == 0 ? springCol : F.brassBright, alignment: .trailing, fills: true, contrast: contrast)
            } else {
                out.plinthText("\(idx + 1). \(isPrimed ? "—" : "…")", nameBox, size: 6.1, least: 5.0, F.parchment.opacity(0.5))
            }
        }
    }

    // MARK: - 3. GPU: `HistoryProjector` 8-Blade Leica PL-Mount Iris, Coiled Reels & 35 mm Cinema Film Gate

    /// Pure deterministic geometry shared 1:1 between the closed `HistoryProjector` 8-blade iris, the 9-leaf reverse
    /// optical sub-chassis skeleton (`drawGPUBackSkeleton`), the opened `GPU` projector (`drawGPUPart`), and
    /// `HistorySplitCaliber.HeroKinematics` so the rigid `r = 13.4 pt` Leica iris docks to `0.00 px` error!
    struct GPULayout: Sendable {
        let reelY: Float
        let leftReel: Point2D
        let rightReel: Point2D
        let center: Point2D
        let reelR: Float
        let turretR: Float
        let irisR: Float
        let strip: Rect2D
        let leftRoller: Point2D
        let rightRoller: Point2D
    }

    static func gpuLayout(closedBox: Rect2D? = nil) -> GPULayout {
        let box = closedBox ?? Rect2D(x: 80.6, y: 149.8, width: 96.8, height: 30.8)
        let proj = HistoryProjector(frame: box, level: 0.5, hot: false, contrast: false)
        let reelY = bed.y + 44.0
        let leftReel = Point2D(x: bed.x + 34.0, y: reelY)
        let rightReel = Point2D(x: bed.maxX - 34.0, y: reelY)
        let center = Point2D(x: bed.midX, y: reelY + 3.0)
        let reelR: Float = 22.0
        let turretR: Float = 32.0
        let irisR = proj.radius // ~13.4 pt exact 1:1 match with Main Panel GPU tile!
        let strip = Rect2D(x: bed.x + 6, y: bed.y + 104, width: bed.width - 12, height: bed.height - 109)
        let leftRoller = Point2D(x: leftReel.x - reelR + 5.5, y: strip.y - 5.5)
        let rightRoller = Point2D(x: rightReel.x + reelR - 5.5, y: strip.y - 5.5)
        return GPULayout(
            reelY: reelY, leftReel: leftReel, rightReel: rightReel, center: center,
            reelR: reelR, turretR: turretR, irisR: irisR,
            strip: strip, leftRoller: leftRoller, rightRoller: rightRoller
        )
    }

    /// Structural watch sub-chassis mounted directly on the reverse faces of the 9 turning leaves during `GPU`'s
    /// symmetrical aperture flip (zero blank black box during flip; solid foreground bridges clamp over all seams!).
    static func drawGPUBackSkeleton(_ out: inout PrimitiveEmitter, contrast: Bool) {
        let g = gpuLayout()
        // 1. Upper projector optical bay + circular condenser turret cradle ring + left/right reel wells
        let upperBay = Rect2D(x: bed.x + 4, y: bed.y + 4, width: bed.width - 8, height: g.strip.y - bed.y - 9)
        out.roundedRect(upperBay, fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.28) : F.brassDark.opacity(0.55), borderWidth: 0.7)
        out.circle(.disk(g.center, g.turretR + 2.0), fill: F.sootCharcoal.opacity(0.6),
                   ringWidth: 1.4)
        out.circle(.disk(g.center, g.irisR + 1.5), fill: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.55),
                   ringWidth: 1.0)
        for rc in [g.leftReel, g.rightReel] {
            out.circle(.disk(rc, g.reelR - 1.0), fill: contrast ? F.ivory.opacity(0.2) : F.brassDark.opacity(0.35),
                       ringWidth: 1.0)
        }
        // 2. Lower 35mm cinema film-gate recessed track with 5 frame bays
        out.roundedRect(g.strip, fill: F.rivetShadow, cornerRadius: 1.2,
                        border: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.5), borderWidth: 0.65)
        let segW = g.strip.width / 5.0
        for i in 1..<5 {
            let sx = g.strip.x + Float(i) * segW
            out.line(from: Point2D(x: sx, y: g.strip.y + 3), to: Point2D(x: sx, y: g.strip.maxY - 3),
                     color: contrast ? F.ivory.opacity(0.2) : F.brassDark.opacity(0.4), width: 0.65, glow: 0)
        }
        // 3. Upper crown mounting cleat recess
        out.roundedRect(crownRect.expanded(-1.5), fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.5), borderWidth: 0.65)
    }

    private static func drawGPUPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    readings: CutawayReadings, load: Double, isPrimed: Bool,
                                    still: Bool, contrast: Bool, lowPower: Bool, splitCaliber: Bool = false) {
        let g = gpuLayout()
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)
        let reelY = g.reelY
        let leftReel = g.leftReel
        let rightReel = g.rightReel
        let center = g.center
        let reelR = g.reelR
        let irisR = g.turretR
        let mountR = g.irisR
        let reelRate: Float = still ? 0 : Float(0.22 + 1.18 * load)
        let strip = g.strip
        let leftRoller = g.leftRoller
        let rightRoller = g.rightRoller
        let filmCol = contrast ? F.ivory.opacity(0.85) : F.amberWarm.opacity(0.9)

        func drawReelWing(reel: Point2D, roller: Point2D, isLeft: Bool) {
            // 1) REAR optical cast-iron bridge & vertical stanchion strictly BEHIND film ribbon & reels
            F.girder(&out, Point2D(x: isLeft ? bed.x + 5 : center.x, y: reelY),
                     Point2D(x: isLeft ? center.x : bed.maxX - 5, y: reelY), width: 4.8)
            F.girder(&out, Point2D(x: roller.x + (isLeft ? 3.5 : -3.5), y: reelY),
                     Point2D(x: roller.x + (isLeft ? 3.5 : -3.5), y: strip.y + 2), width: 2.6)
            if !contrast {
                F.screw(&out, at: Point2D(x: isLeft ? bed.x + 8 : bed.maxX - 8, y: reelY), slot: 0.9)
            }

            // 2) Continuous tangent 35 mm celluloid film ribbon descending straight from outer reel rim around sprocket into gate
            let outerX = isLeft ? (reel.x - reelR + 1.5) : (reel.x + reelR - 1.5)
            let ribbon = isLeft ? [
                Point2D(x: outerX, y: reel.y + 2),
                Point2D(x: roller.x - 4.8, y: roller.y - 1),
                Point2D(x: roller.x - 3.0, y: roller.y + 4.8),
                Point2D(x: strip.x + 2, y: strip.y + 7)
            ] : [
                Point2D(x: strip.maxX - 2, y: strip.y + 7),
                Point2D(x: roller.x + 3.0, y: roller.y + 4.8),
                Point2D(x: roller.x + 4.8, y: roller.y - 1),
                Point2D(x: outerX, y: reel.y + 2)
            ]
            out.path(ribbon, color: F.rivetShadow, width: 5.4)
            out.path(ribbon, color: contrast ? F.sootCharcoal : F.walnut, width: 3.4)
            out.path(ribbon, color: filmCol, width: 0.95)

            // 3) Spoked machined bronze cinema film reel with coiled film pack hub (`F.lit` metallic rim)
            out.circle(.disk(reel, reelR + 1.6), fill: F.rivetShadow)
            out.circle(.disk(reel, reelR), fill: F.sootCharcoal,
                       gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.35))
            let coilR = reelR * (isLeft ? 0.68 : 0.56)
            out.circle(.disk(reel, coilR), fill: contrast ? F.sootCharcoal : F.mix(F.walnut, F.amberWarm, 0.22))
            out.circle(.disk(reel, coilR), fill: contrast ? F.ivory.opacity(0.45) : F.amberWarm.opacity(0.45), ringWidth: 0.6)
            out.circle(.disk(reel, reelR), fill: contrast ? F.ivory : F.brass, ringWidth: 2.2,
                       gradient: contrast ? nil : F.lit(F.brass, 0.45, 0.55))
            let spin = still ? GPURotor() : GPURotor(rate: reelRate)
            out.rotating(about: reel, rotor: spin) { out in
                for k in 0..<5 {
                    let a = Float(k) * (2 * .pi / 5)
                    out.line(from: .polar(reel, 4.5, a), to: .polar(reel, reelR - 2.2, a),
                             color: F.rivetShadow, width: 2.4, glow: 0)
                    out.line(from: .polar(reel, 4.5, a), to: .polar(reel, reelR - 2.2, a),
                             color: contrast ? F.ivory : F.brassBright, width: 1.4, glow: 0)
                    out.circle(.disk(.polar(reel, reelR * 0.58, a + 0.31), 2.7), fill: F.rivetShadow)
                }
            }
            out.circle(.disk(reel, 4.6), fill: contrast ? F.ivory : F.brass,
                       gradient: contrast ? nil : F.lit(F.brass, 0.4, 0.4))
            F.jewel(&out, at: reel, radius: 2.0)

            // 4) Foreground toothed sprocket guide roller seated cleanly on front arbor
            F.bayMiniGear(&out, center: roller, radius: 5.4, teeth: 8, color: contrast ? F.ivory : F.brassBright,
                          contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: reelRate * 2.2), pawlLocked: still)
            F.jewel(&out, at: roller, radius: 1.2)
        }

        switch part {
        case .chassis:
            break
        case .busB:
            // Solid continuous cast-iron projector main deck + lower film-gate chassis sealing ALL inter-leaf seams!
            let fullDeck = Rect2D(x: bed.x + 2.5, y: bed.y + 2.5, width: bed.width - 5.0, height: bed.height - 5.0)
            out.chamferRect(fullDeck.expanded(0.45), cut: 1.8, fill: F.rivetShadow)
            out.chamferRect(fullDeck, cut: 1.6, fill: F.sootCharcoal,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.sootCharcoal, 0.08, 0.32))
            if !contrast {
                for (sx, sy, slot) in [(fullDeck.x + 3.6, fullDeck.y + 3.6, Float(0.5)),
                                       (fullDeck.maxX - 3.6, fullDeck.y + 3.6, 2.0),
                                       (fullDeck.x + 3.6, fullDeck.maxY - 3.6, 1.3),
                                       (fullDeck.maxX - 3.6, fullDeck.maxY - 3.6, 2.7)] {
                    F.screw(&out, at: Point2D(x: sx, y: sy), slot: slot)
                }
            }
            // Recessed 35mm film-gate base housing welcoming the 5 continuous film frames
            out.roundedRect(strip.expanded(1.2), fill: F.rivetShadow, cornerRadius: 1.2,
                            border: contrast ? F.ivory.opacity(0.4) : F.brassDark, borderWidth: 0.65)
            drawReelWing(reel: rightReel, roller: rightRoller, isLeft: false)
        case .busA:
            drawReelWing(reel: leftReel, roller: leftRoller, isLeft: true)
        case .seed:
            // Condenser snout & optical projection cone onto film gate
            if !contrast && !lowPower {
                let cone = [
                    Point2D(x: center.x - 15, y: center.y + irisR - 4),
                    Point2D(x: strip.x + 14, y: strip.y + 1),
                    Point2D(x: strip.maxX - 14, y: strip.y + 1),
                    Point2D(x: center.x + 15, y: center.y + irisR - 4)
                ]
                out.path(cone, color: heat.opacity(0.16), width: 1.4)
            }
            let snout = Rect2D(x: center.x - 16, y: center.y + irisR - 3, width: 32, height: max(5, strip.y - (center.y + irisR - 3) + 1))
            castBarrel(&out, snout, F.castIron, cornerRadius: 1.0, contrast: contrast)
            castBarrel(&out, Rect2D(x: center.x - 18.0, y: strip.y - 3.8, width: 36, height: 3.8),
                       F.brassBright, cornerRadius: 0.6, contrast: contrast)

            // Upper worm-drive aperture actuator barrel with pillow blocks
            let wormRect = Rect2D(x: center.x - 18, y: center.y - irisR - 6.0, width: 36, height: 5.0)
            castBarrel(&out, wormRect, F.castIron, cornerRadius: 1.0, contrast: contrast)
            for k in 0..<7 {
                let wx = wormRect.x + 4 + Float(k) * 4.6
                out.line(from: Point2D(x: wx, y: wormRect.y + 0.8), to: Point2D(x: wx + 2.2, y: wormRect.maxY - 0.8),
                         color: contrast ? F.ivory : F.brassBright, width: 0.8, glow: 0)
            }
            drawPillowBlock(&out, at: Point2D(x: wormRect.x - 1.5, y: wormRect.midY), width: 4.5, height: 7.0, accent: F.brass, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: wormRect.maxX + 1.5, y: wormRect.midY), width: 4.5, height: 7.0, accent: F.brass, contrast: contrast)

            // Full-scale Condenser & Optical Turret (`turretR = 32.0`) featuring an inner machined PL-Mount bayonet
            // receptor ring (`mountR + 1.4 = 14.8 pt`) sized 1:1 for the rigid `r = 13.4 pt` Hero 8-Blade Leica Iris!
            let fLoad = Float(min(1, max(0, load)))
            let lamp: ColorRGBA = contrast ? F.sootCharcoal
                : (fLoad < 0.5 ? F.mix(F.walnut, F.amberWarm, fLoad * 2) : F.mix(F.amberWarm, F.ivory, fLoad * 2 - 1))
            out.circle(.disk(center, irisR + 2.2), fill: F.rivetShadow)
            out.circle(.disk(center, irisR), fill: F.sootCharcoal,
                       gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.35))
            // Machined stepped dark-brass optical condenser rings surrounding the central PL-mount lens bay
            out.circle(.disk(center, irisR - 6.5), fill: contrast ? F.ivory.opacity(0.28) : F.castIron, ringWidth: 4.5)
            out.circle(.disk(center, irisR - 11.5), fill: contrast ? F.ivory.opacity(0.22) : F.brassDark, ringWidth: 1.2)
            // 4 structural radial spider struts tying the outer graduated turret ring into the central PL-mount collar
            for k in 0..<4 {
                let a = Float(k) * (.pi / 2) + .pi / 4
                out.line(from: .polar(center, mountR + 1.5, a), to: .polar(center, irisR - 4.2, a),
                         color: F.rivetShadow, width: 3.4, glow: 0)
                out.line(from: .polar(center, mountR + 1.5, a), to: .polar(center, irisR - 4.2, a),
                         color: contrast ? F.ivory : F.brass, width: 1.6, glow: 0)
            }
            // Central warm tungsten condenser lamp shining straight through the docked 8-blade Leica iris opening!
            out.circle(.disk(center, mountR + 1.6), fill: F.rivetShadow)
            out.circle(.disk(center, mountR * 0.84), fill: lamp)
            if !contrast {
                out.circle(.disk(center, mountR * 0.46), fill: F.mix(lamp, F.ivory, 0.65 * fLoad))
            }
            // Machined brass PL-mount bayonet receptor collar (`r = 14.8 pt`)
            out.circle(.disk(center, mountR + 1.4), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.8)
            if !splitCaliber {
                let proj = HistoryProjector(frame: Rect2D(x: 80.6, y: 149.8, width: 96.8, height: 30.8),
                                            level: fLoad, hot: load >= 0.85, contrast: contrast)
                proj.drawHeroIris(&out, at: center, radius: mountR)
            }

            // Outer heavy graduated brass aperture housing bezel + 20 f-stop tick marks + bottom blued screw
            out.circle(.disk(center, irisR), fill: contrast ? F.ivory : F.brass, ringWidth: 5.5,
                       gradient: contrast ? nil : F.lit(F.brass, 0.52, 0.58))
            out.circle(.disk(center, irisR - 4.0), fill: contrast ? F.ivory : F.brassDark, ringWidth: 0.85)
            for i in 0...20 {
                let a = (Float(i) / 20.0 - 0.5) * 1.5 * .pi - .pi / 2
                let major = i.isMultiple(of: 2)
                out.line(from: .polar(center, irisR - 0.5, a), to: .polar(center, irisR - (major ? 4.2 : 2.5), a),
                         color: i >= 16 && !contrast ? F.rustRed : F.rivetShadow, width: major ? 0.9 : 0.55, glow: 0)
            }
            if !contrast {
                F.screw(&out, at: Point2D(x: center.x, y: center.y + irisR - 2.4), slot: 0.5)
            }

        case .stage(let idx):
            // 5 continuous 35 mm cinema film gate frames with dual opposing mechanical shutter curtains & odometer drums
            let segW = strip.width / 5.0
            let seg = Rect2D(x: strip.x + Float(idx) * segW, y: strip.y, width: segW, height: strip.height)
            out.roundedRect(seg, fill: contrast ? F.rivetShadow : F.sootCharcoal, cornerRadius: 0.8,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.8)
            castPlate(&out, from: seg.x, to: seg.maxX, y: seg.y + 7.2, contrast: contrast)
            castPlate(&out, from: seg.x, to: seg.maxX, y: seg.maxY - 7.2, contrast: contrast)
            // 4 top & bottom 35 mm sprocket holes
            let spStep = (seg.width - 4) / 4.0
            for s in 0..<4 {
                let sx = seg.x + 2.5 + Float(s) * spStep
                for sy in [seg.y + 1.9, seg.maxY - 5.3] {
                    out.roundedRect(Rect2D(x: sx, y: sy, width: max(2.2, spStep - 3.0), height: 3.3),
                                    fill: F.rivetShadow, cornerRadius: 0.5,
                                    border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.4)
                }
            }
            let fr = Rect2D(x: seg.x + 2.0, y: seg.y + 8.5, width: seg.width - 4.0, height: seg.height - 17.0)
            let row = idx < rows.count ? rows[idx] : nil
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let col = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.30, row!.fraction), highContrast: contrast) : F.brassDark)
            out.roundedRect(fr, fill: F.rivetShadow, cornerRadius: 1.0,
                            border: idx == 0 && row != nil ? col : .clear, borderWidth: idx == 0 && row != nil ? 0.85 : 0)

            // Cinema gate aperture window with dual opposing brass shutter curtains parting from center
            let win = Rect2D(x: fr.x + 4.0, y: fr.y + 10.5, width: fr.width - 8.0, height: fr.height - 34.0)
            out.roundedRect(win, fill: F.sootCharcoal, cornerRadius: 1.0,
                            border: contrast ? F.ivory.opacity(0.45) : F.brassDark, borderWidth: 0.6)
            if row != nil {
                let openH = max(3.5, (win.height - 2.4) * frac)
                let slitY = win.midY - openH / 2
                out.roundedRect(Rect2D(x: win.x + 1.2, y: slitY, width: win.width - 2.4, height: openH),
                                fill: col, cornerRadius: 0.5,
                                gradient: contrast ? nil : F.lit(col, 0.35, 0.25))
                // Opposing brass curtain blades framing top & bottom of open slit
                for edgeY in [slitY, slitY + openH] {
                    out.line(from: Point2D(x: win.x + 1.0, y: edgeY), to: Point2D(x: win.maxX - 1.0, y: edgeY),
                             color: F.ivory.opacity(0.85), width: 0.9, glow: 0)
                }
            }
            out.plinthText("#\(idx + 1)", Rect2D(x: fr.x + 1, y: fr.y + 1.0, width: fr.width - 2, height: 9.0),
                           size: 5.5, least: 4.8, contrast ? F.ivory : F.parchment, alignment: .center, bold: true)
            let name = row?.name ?? (isPrimed ? "—" : "…")
            out.plinthText(name, Rect2D(x: fr.x + 1, y: fr.maxY - 22.5, width: fr.width - 2, height: 9.5),
                           size: 5.3, least: 4.6, F.ivory, alignment: .center)
            let val = row.map { M.formattedReading($0, for: .gpu) } ?? "—"
            out.plinthCounter(val, Rect2D(x: fr.x + 1.5, y: fr.maxY - 12.0, width: fr.width - 3.0, height: 10.8),
                              col, alignment: .center, fills: true, contrast: contrast)
        }
    }

    // MARK: - 4. SSD: `HistoryCrossbar` 16 Tilted Capacity Levers & Sector-Crank Solenoid Switchboard

    /// Pure deterministic geometry shared 1:1 between the closed `HistoryCrossbar` central cartridge, the 9-leaf
    /// reverse switchboard sub-chassis (`drawSSDBackSkeleton`), the opened `SSD` switchboard (`drawSSDPart`), and
    /// `HistorySplitCaliber.HeroKinematics` so the `-90°`-pivoted cartridge docks cleanly onto the upper rocker shaft!
    struct SSDLayout: Sendable {
        let bank: Rect2D
        let shaftY: Float
        let dockCenter: Point2D
        let dockHalfSpan: Float
        let crankCenter: Point2D
        let matrix: Rect2D
        let coilX: Float
        let gridX0: Float
        let gridX1: Float
        let springX: Float
        let topBusY: Float
        let botBusY: Float
    }

    static func ssdLayout(closedBox: Rect2D? = nil) -> SSDLayout {
        let box = closedBox ?? Rect2D(x: 189.1, y: 102.2, width: 49.6, height: 78.3)
        let cb = HistoryCrossbar(frame: box, level: 0.5, hot: false)
        let bank = Rect2D(x: bed.x + 4, y: bed.y + 4, width: bed.width - 8, height: 26)
        let shaftY = bank.y + 13.5
        let dockCenter = Point2D(x: bank.midX, y: shaftY)
        let dockHalfSpan = cb.cartridgeSize.height * 0.5 // height becomes horizontal half-width after -90° pivot!
        let crankCenter = Point2D(x: bank.x + 5.5, y: shaftY)
        let matrix = Rect2D(x: bed.x + 4, y: bank.maxY + 5, width: bed.width - 8, height: bed.maxY - bank.maxY - 9)
        let coilX = matrix.x + 71.0
        let gridX0 = coilX + 14.0
        let gridX1 = matrix.maxX - 53.0
        let springX = gridX1 + 9.0
        let topBusY = matrix.y + 5.5
        let botBusY = matrix.maxY - 5.5
        return SSDLayout(
            bank: bank, shaftY: shaftY, dockCenter: dockCenter, dockHalfSpan: dockHalfSpan,
            crankCenter: crankCenter, matrix: matrix, coilX: coilX,
            gridX0: gridX0, gridX1: gridX1, springX: springX, topBusY: topBusY, botBusY: botBusY
        )
    }

    /// Structural watch sub-chassis mounted directly on the reverse faces of the 9 turning leaves during `SSD`'s
    /// right-to-left shutter wave (zero blank black box during flip; solid foreground bridges clamp over all seams!).
    static func drawSSDBackSkeleton(_ out: inout PrimitiveEmitter, contrast: Bool) {
        let s = ssdLayout()
        // 1. Upper shutter-bank recessed trough + central cartridge dock pocket
        out.roundedRect(s.bank, fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.28) : F.brassDark.opacity(0.55), borderWidth: 0.7)
        out.roundedRect(Rect2D(x: s.dockCenter.x - s.dockHalfSpan - 2, y: s.shaftY - 9,
                               width: s.dockHalfSpan * 2 + 4, height: 18),
                        fill: F.sootCharcoal.opacity(0.65), cornerRadius: 1.0,
                        border: contrast ? F.ivory.opacity(0.25) : F.brass.opacity(0.45), borderWidth: 0.65)
        // 2. Lower 8-trunk vertical conduit bay + 5 horizontal solenoid relay bay dividers
        out.roundedRect(s.matrix, fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.45), borderWidth: 0.65)
        let trunkStep = (s.gridX1 - s.gridX0) / 7.0
        for t in 0..<8 {
            let tx = s.gridX0 + Float(t) * trunkStep
            out.line(from: Point2D(x: tx, y: s.topBusY), to: Point2D(x: tx, y: s.botBusY),
                     color: contrast ? F.ivory.opacity(0.18) : F.brassDark.opacity(0.35), width: 0.75, glow: 0)
        }
        let trackAreaY = s.topBusY + 5.5
        let trackH = (s.botBusY - 5.5 - trackAreaY) / 5.0
        for i in 1..<5 {
            let ty = trackAreaY + Float(i) * trackH
            out.line(from: Point2D(x: s.matrix.x + 4, y: ty), to: Point2D(x: s.matrix.maxX - 4, y: ty),
                     color: contrast ? F.ivory.opacity(0.18) : F.brassDark.opacity(0.35), width: 0.6, glow: 0)
        }
        // 3. Upper crown mounting cleat recess
        out.roundedRect(crownRect.expanded(-1.5), fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory.opacity(0.25) : F.brassDark.opacity(0.5), borderWidth: 0.65)
    }

    private static func drawSSDPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    readings: CutawayReadings, isPrimed: Bool, still: Bool, contrast: Bool, splitCaliber: Bool = false) {
        let s = ssdLayout()
        let diskFrac = Float(readings.components[.disk]?.fraction ?? 0.5)
        let bank = s.bank
        let shaftY = s.shaftY
        let matrix = s.matrix
        let coilX = s.coilX
        let gridX0 = s.gridX0
        let gridX1 = s.gridX1
        let springX = s.springX
        let topBusY = s.topBusY
        let botBusY = s.botBusY
        let trunkCount = 8
        let trunkStep = (gridX1 - gridX0) / Float(trunkCount - 1)
        let trackAreaY = topBusY + 5.5
        let trackH = (botBusY - 5.5 - trackAreaY) / 5.0

        switch part {
        case .chassis:
            break
        case .busB:
            // Solid continuous cast-iron switchboard main deck sealing ALL inter-leaf seams!
            let fullDeck = Rect2D(x: bed.x + 2.5, y: bed.y + 2.5, width: bed.width - 5.0, height: bed.height - 5.0)
            out.chamferRect(fullDeck.expanded(0.45), cut: 1.8, fill: F.rivetShadow)
            out.chamferRect(fullDeck, cut: 1.6, fill: F.sootCharcoal,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75,
                            gradient: contrast ? nil : F.lit(F.sootCharcoal, 0.08, 0.30))
            if !contrast {
                for (sx, sy, slot) in [(fullDeck.x + 3.6, fullDeck.y + 3.6, Float(0.6)),
                                       (fullDeck.maxX - 3.6, fullDeck.y + 3.6, 2.2),
                                       (fullDeck.x + 3.6, fullDeck.maxY - 3.6, 1.4),
                                       (fullDeck.maxX - 3.6, fullDeck.maxY - 3.6, 2.8)] {
                    F.screw(&out, at: Point2D(x: sx, y: sy), slot: slot)
                }
            }
            // Left vertical solenoid mounting frame & right return-spring anchor baluster post
            castBaluster(&out, x: coilX - 3.5, from: topBusY + 2, to: botBusY - 2, contrast: contrast)
            F.rod(&out, Point2D(x: springX, y: topBusY), Point2D(x: springX, y: botBusY), gauge: 2.2, shadows: false)
            drawPillowBlock(&out, at: Point2D(x: springX, y: topBusY), width: 5.5, height: 5.0, accent: F.brass, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: springX, y: botBusY), width: 5.5, height: 5.0, accent: F.brass, contrast: contrast)

        case .busA:
            // Bolted top & bottom brass busbar terminal blocks clamping 8 specular vertical copper trunks + R/W legend
            for by in [topBusY, botBusY] {
                let bus = Rect2D(x: gridX0 - 4.5, y: by - 2.8, width: (gridX1 - gridX0) + 9.0, height: 5.6)
                castBarrel(&out, bus, F.castIron, cornerRadius: 0.9, contrast: contrast)
            }
            // Crisp engraved R / W solenoid channel indicators above the left bobbin bank
            out.plinthText("R", Rect2D(x: coilX - 2.0, y: topBusY - 4.8, width: 6.5, height: 8.5),
                           size: 5.2, least: 4.6, contrast ? F.ivory : F.verdigrisBright, alignment: .center, bold: true)
            out.plinthText("W", Rect2D(x: coilX + 4.0, y: topBusY - 4.8, width: 6.5, height: 8.5),
                           size: 5.2, least: 4.6, contrast ? F.ivory : F.amberWarm, alignment: .center, bold: true)
            for t in 0..<trunkCount {
                let tx = gridX0 + Float(t) * trunkStep
                out.line(from: Point2D(x: tx, y: topBusY), to: Point2D(x: tx, y: botBusY),
                         color: contrast ? F.ivory.opacity(0.4) : F.mix(F.copper, F.brassDark, 0.35), width: 1.6, glow: 0)
                if !contrast {
                    out.line(from: Point2D(x: tx - 0.45, y: topBusY + 2), to: Point2D(x: tx - 0.45, y: botBusY - 2),
                             color: F.mix(F.brassBright, F.ivory, 0.35), width: 0.5, glow: 0)
                }
                F.rivet(&out, at: Point2D(x: tx, y: topBusY), radius: 1.25, cap: F.brassBright)
                F.rivet(&out, at: Point2D(x: tx, y: botBusY), radius: 1.25, cap: F.brassBright)
            }

        case .seed:
            // Recessed mahogany/iron latch well + horizontal rocker shaft + flanking tilted 3D levers + center 1:1
            // machined docking bay cradling the `-90°`-pivoted Hero Crossbar Cartridge!
            out.roundedRect(bank.expanded(0.5), fill: F.brassDark, cornerRadius: 2.2)
            out.roundedRect(bank, fill: F.rivetShadow, cornerRadius: 1.6,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.65)
            F.rod(&out, Point2D(x: bank.x + 8, y: shaftY), Point2D(x: bank.maxX - 5, y: shaftY), gauge: 2.2, shadows: false)
            drawPillowBlock(&out, at: Point2D(x: bank.x + 11.5, y: shaftY), width: 5.0, height: 11.0, accent: F.brassBright, contrast: contrast)
            drawPillowBlock(&out, at: Point2D(x: bank.maxX - 5.0, y: shaftY), width: 5.0, height: 11.0, accent: F.brassBright, contrast: contrast)

            // Seamless open bayonet saddle on `shaftY` with slim brass chuck collars welcoming the `+90°` frameless rack!
            if splitCaliber {
                let saddleL = s.dockCenter.x - s.dockHalfSpan - 1.6
                let saddleR = s.dockCenter.x + s.dockHalfSpan + 1.6
                out.line(from: Point2D(x: saddleL, y: shaftY - 8.2), to: Point2D(x: saddleR, y: shaftY - 8.2),
                         color: contrast ? F.ivory.opacity(0.35) : F.brassDark.opacity(0.7), width: 0.7, glow: 0)
                out.line(from: Point2D(x: saddleL, y: shaftY + 8.2), to: Point2D(x: saddleR, y: shaftY + 8.2),
                         color: contrast ? F.ivory.opacity(0.35) : F.brassDark.opacity(0.7), width: 0.7, glow: 0)
                drawPillowBlock(&out, at: Point2D(x: saddleL - 1.2, y: shaftY), width: 3.6, height: 10.6, accent: F.brassBright, contrast: contrast)
                drawPillowBlock(&out, at: Point2D(x: saddleR + 1.2, y: shaftY), width: 3.6, height: 10.6, accent: F.brassBright, contrast: contrast)
            }

            let latchCount = 16
            let usedLatches = Int((diskFrac * Float(latchCount)).rounded())
            let innerX0 = bank.x + 18.0
            let innerW = bank.width - 28.0
            let pitch = innerW / Float(latchCount)
            for i in 0..<latchCount {
                if splitCaliber && i >= 6 && i <= 9 { continue }
                let c = Point2D(x: innerX0 + (Float(i) + 0.5) * pitch, y: shaftY)
                let isUsed = i < usedLatches
                let turn: Float = isUsed ? -0.72 : 0.0
                let way = SIMD2(sin(turn), -cos(turn))
                let across = SIMD2(-way.y, way.x)
                let w: Float = min(3.8, pitch * 0.44)
                let half: Float = 6.2
                let p0 = Point2D(x: c.x - way.x * half, y: c.y - way.y * half)
                let p1 = Point2D(x: c.x + way.x * half, y: c.y + way.y * half)
                let col: ColorRGBA = contrast ? (isUsed ? F.ivory : F.sootCharcoal)
                    : (isUsed ? F.amberWarm : F.verdigrisBright)
                out.line(from: p0, to: p1, color: F.rivetShadow, width: w + 1.3, glow: 0)
                out.line(from: p0, to: p1, color: col, width: w, glow: 0)
                if !contrast {
                    let edge = SIMD2(-abs(across.x), across.x < 0 ? across.y : -across.y) * (w * 0.27)
                    out.line(from: Point2D(x: p0.x + edge.x, y: p0.y + edge.y),
                             to: Point2D(x: p1.x + edge.x, y: p1.y + edge.y),
                             color: F.mix(col, F.ivory, 0.5), width: 0.75, glow: 0)
                }
                out.circle(.disk(c, 0.8), fill: F.rivetShadow)
            }

            // Rotating brass sector crank mounted on the LEFT SHAFT END outside the pillow block, driving an
            // articulated clevis connecting rod down to the horizontal solenoid bank clutch bar!
            let crankC = s.crankCenter
            F.bayMiniGear(&out, center: crankC, radius: 4.8, teeth: 8, color: contrast ? F.ivory : F.brassBright,
                          contrast: contrast, rotor: GPURotor(), pawlLocked: false)
            let crankPin = Point2D(x: crankC.x - 1.5, y: crankC.y + 3.2)
            let elbow = Point2D(x: crankPin.x, y: topBusY)
            let clutch = Point2D(x: coilX - 3.5, y: topBusY)
            out.path([crankPin, elbow, clutch], color: F.rivetShadow, width: 3.0)
            out.path([crankPin, elbow, clutch], color: contrast ? F.ivory : F.brassBright, width: 1.5)
            F.jewel(&out, at: crankPin, radius: 1.1)
            F.rivet(&out, at: elbow, radius: 1.35, cap: F.copper)
            F.rivet(&out, at: clutch, radius: 1.35, cap: F.brassBright)

        case .stage(let idx):
            let ty = trackAreaY + Float(idx) * trackH
            let row = idx < rows.count ? rows[idx] : nil
            let rBarY = ty + trackH * 0.30
            let wBarY = ty + trackH * 0.70
            if idx > 0 {
                out.line(from: Point2D(x: matrix.x + 2, y: ty), to: Point2D(x: coilX - 6, y: ty),
                         color: contrast ? F.ivory.opacity(0.22) : F.brassDark.opacity(0.42), width: 0.55, glow: 0)
            }
            let nameBox = Rect2D(x: matrix.x + 4, y: ty + 2.5, width: 61, height: 11.0)
            let pidBox = Rect2D(x: matrix.x + 4, y: ty + 14.0, width: 61, height: 9.0)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.3, least: 5.0, F.ivory, bold: idx == 0)
                out.plinthText("PID \(row.pid)", pidBox, size: 5.1, least: 4.7, contrast ? F.ivory.opacity(0.75) : F.parchment)
            } else {
                out.plinthText("\(idx + 1). —", nameBox, size: 6.0, least: 5.0, F.parchment.opacity(0.5))
            }
            let maxPrimary = max(1.0, rows.prefix(5).map(\.primaryValue).max() ?? 1.0)
            let relBand = row.map { Float(pow($0.primaryValue / maxPrimary, 0.42)) } ?? 0
            let reeds = M.ssdEngagedReeds(readLevel: Float(row?.fraction ?? 0),
                                          writeLevel: Float(row?.secondaryFraction ?? 0),
                                          active: row != nil)
            let rawR = Float(reeds.read) / 10.0
            let rawW = Float(reeds.write) / 10.0
            let rLit = row == nil || rawR <= 0 ? 0 : min(trunkCount, max(1, Int(((rawR * 0.45 + relBand * 0.55) * Float(trunkCount)).rounded())))
            let wLit = row == nil || rawW <= 0 ? 0 : min(trunkCount, max(1, Int(((rawW * 0.50 + relBand * 0.50) * Float(trunkCount)).rounded())))

            for (lane, barY, litCount, coilTint) in [(0, rBarY, rLit, F.verdigrisBright), (1, wBarY, wLit, F.amberWarm)] {
                let activeTint = contrast ? F.ivory : coilTint
                // Dense copper-wound solenoid bobbin with brass end-flanges + R/W indicator jewel on left face
                let coilBox = Rect2D(x: coilX - 1.5, y: barY - 3.2, width: 11.0, height: 6.4)
                castBarrel(&out, coilBox, litCount > 0 ? F.copper : F.castIron, cornerRadius: 0.9, contrast: contrast)
                for fx in [coilBox.x, coilBox.maxX - 1.2] {
                    castBarrel(&out, Rect2D(x: fx, y: coilBox.y - 0.6, width: 1.4, height: coilBox.height + 1.2),
                               litCount > 0 ? F.brassBright : F.brassDark, cornerRadius: 0.3, contrast: contrast)
                }
                for w in 0..<4 {
                    let wx = coilBox.x + 2.4 + Float(w) * 1.9
                    out.line(from: Point2D(x: wx, y: coilBox.y + 0.5), to: Point2D(x: wx, y: coilBox.maxY - 0.5),
                             color: F.rivetShadow.opacity(0.68), width: 0.55, glow: 0)
                }
                out.circle(.disk(Point2D(x: coilBox.x - 1.6, y: barY), 1.05),
                           fill: litCount > 0 ? activeTint : F.brassDark.opacity(0.55))
                // Selector bar across the 8 vertical trunks
                out.line(from: Point2D(x: coilBox.maxX, y: barY + 0.6), to: Point2D(x: gridX1 + 2, y: barY + 0.6),
                         color: F.rivetShadow, width: 1.8, glow: 0)
                out.line(from: Point2D(x: coilBox.maxX, y: barY), to: Point2D(x: gridX1 + 2, y: barY),
                         color: litCount > 0 ? activeTint : F.brassDark.opacity(0.45), width: litCount > 0 ? 1.35 : 0.95, glow: 0)
                // True 3D coiled steel return spring (`F.bayHelicalSpring`) anchored to right stanchion
                F.bayHelicalSpring(&out, from: gridX1 + 2.0, to: springX - 1.0, y: barY, radius: 2.0, coils: 4,
                                   color: litCount > 0 ? activeTint : F.brassDark, contrast: contrast)
                // Engaged crosspoint reed-relay brass contact shoes
                for t in 0..<litCount {
                    let tx = gridX0 + Float(t) * trunkStep
                    castBarrel(&out, Rect2D(x: tx - 2.2, y: barY - 2.2, width: 4.4, height: 4.4),
                               activeTint, cornerRadius: 0.65, contrast: contrast)
                }
                // Live electrical signal pulse along engaged R/W bar (`HistoryCrossbar` idiom, gated strictly by `!still`)
                if !still && litCount > 0 {
                    let sign: Float = lane == 0 ? 1 : -1
                    let span = max(8, Float(litCount) * trunkStep)
                    out.flowPoint(at: Point2D(x: gridX0 + span * 0.5, y: barY),
                                  travel: SIMD2(sign * span, 0),
                                  rate: 0.45 + Float(litCount) * 0.16,
                                  phase: Float(idx) * 0.19 + Float(lane) * 0.5,
                                  color: F.mix(activeTint, .white, 0.78), diameter: 1.65, trail: 0.18)
                }
            }

            // Recessed mechanical odometer drum for disk throughput (lead process accented in verdigris/amber!)
            let valBox = Rect2D(x: springX + 3.0, y: ty + 6.0, width: matrix.maxX - (springX + 5.0), height: 12.6)
            let reading = row.map { M.formattedReading($0, for: .disk) } ?? (isPrimed ? "—" : "…")
            let valInk: ColorRGBA = if row == nil {
                F.parchment.opacity(0.5)
            } else if idx == 0 {
                contrast ? F.ivory : (wLit > rLit ? F.amberWarm : F.verdigrisBright)
            } else {
                F.ivory
            }
            out.plinthCounter(reading, valBox, valInk, alignment: .trailing, fills: true, contrast: contrast)
        }
    }

    // MARK: - 5. NET: Scotch-Yoke Finned Compressor, Accumulator Dome, Bourdon Gauge & `HistoryPost` Specular Tubes

    private static func drawNETPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    load: Double, isPrimed: Bool, socketsFallback: Bool,
                                    still: Bool, contrast: Bool, splitCaliber: Bool = false) {
        let accent = contrast ? F.ivory : F.verdigrisBright
        let tank = Rect2D(x: bed.x + 4, y: bed.y + 4, width: 46, height: bed.height - 8)
        let compX = tank.x + 12.5
        let pipeX = tank.maxX - 8.5
        let dialC = Point2D(x: tank.midX, y: tank.y + 18.0)
        let dialR: Float = 13.5
        let exhaustX = bed.maxX - 7.5
        let bayX = tank.maxX + 6.0
        let bayRight = socketsFallback ? (bed.maxX - 4.0) : (exhaustX - 4.5)
        let bayW = bayRight - bayX
        let slotH = (tank.height - 8.0) / 5.0
        let crankRate: Float = still ? 0 : Float(0.30 + 1.35 * load)

        switch part {
        case .chassis:
            break
        case .busB:
            // Heavy vertical cast-iron manifold bulkhead wall separating compressor chamber from dispatch tubes
            castBarrel(&out, Rect2D(x: tank.maxX - 0.5, y: tank.y + 4, width: 3.0, height: tank.height - 8),
                       F.castIron, cornerRadius: 0.6, contrast: contrast)
            if !contrast {
                F.screw(&out, at: Point2D(x: tank.maxX + 1.0, y: tank.y + 6.5), slot: 0.7)
                F.screw(&out, at: Point2D(x: tank.maxX + 1.0, y: tank.maxY - 6.5), slot: 2.1)
            }

        case .busA:
            // Right vertical hammered-copper exhaust collector manifold closing the pneumatic loop
            if !socketsFallback {
                castBarrel(&out, Rect2D(x: exhaustX - 2.2, y: tank.y + 7, width: 4.4, height: tank.height - 14),
                           F.copper, cornerRadius: 1.0, contrast: contrast)
                drawPillowBlock(&out, at: Point2D(x: exhaustX, y: tank.y + 8), width: 6.5, height: 4.8, accent: F.brass, contrast: contrast)
                drawPillowBlock(&out, at: Point2D(x: exhaustX, y: tank.maxY - 8), width: 6.5, height: 4.8, accent: F.brass, contrast: contrast)
            }

        case .seed:
            // Left power column: riveted hammered-copper accumulator dome + vertical copper supply header +
            // Scotch-yoke finned bronze air compressor + precision Bourdon dial gauge
            // NOTE: Avoid radius == 3.1 (`diameter == 6.2`) anywhere outside socket jack bezels!
            let dome = Rect2D(x: pipeX - 5.2, y: dialC.y + dialR + 6.0, width: 10.4, height: 46.0)
            castBarrel(&out, dome, F.copper, cornerRadius: 4.2, contrast: contrast)
            for hy in [dome.y + 10.0, dome.maxY - 10.0] {
                castBarrel(&out, Rect2D(x: dome.x - 0.8, y: hy - 1.2, width: dome.width + 1.6, height: 2.4),
                           F.brass, cornerRadius: 0.4, contrast: contrast)
            }
            F.rod(&out, Point2D(x: pipeX, y: dialC.y + dialR - 1), Point2D(x: pipeX, y: tank.maxY - 7), gauge: 3.4, shadows: false)
            drawPipeFlange(&out, x: pipeX, midY: tank.maxY - 7, height: 5.0, contrast: contrast)

            // Finned bronze air compressor cylinder + discharge check-valve pipe into supply header
            let crankC = Point2D(x: compX, y: tank.maxY - 16.0)
            let crankR: Float = 9.0
            let cylBox = Rect2D(x: compX - 8.0, y: crankC.y - 36.0, width: 16.0, height: 19.0)
            let dischargePts = [
                Point2D(x: compX, y: cylBox.y),
                Point2D(x: compX, y: cylBox.y - 7.0),
                Point2D(x: pipeX, y: cylBox.y - 7.0)
            ]
            out.path(dischargePts, color: F.rivetShadow, width: 3.6)
            out.path(dischargePts, color: contrast ? F.ivory : F.copper, width: 2.1)
            castBarrel(&out, Rect2D(x: compX - 3.6, y: cylBox.y - 3.2, width: 7.2, height: 3.2),
                       F.brassBright, cornerRadius: 0.6, contrast: contrast)
            out.circle(.disk(Point2D(x: pipeX, y: cylBox.y - 7.0), 2.2), fill: contrast ? F.ivory : F.brassBright)

            // Finned bronze cylinder housing
            castBarrel(&out, cylBox, F.castIron, cornerRadius: 1.5, contrast: contrast)
            for f in 0..<4 {
                let fy = cylBox.y + 3.0 + Float(f) * 4.2
                castBarrel(&out, Rect2D(x: cylBox.x - 1.4, y: fy, width: cylBox.width + 2.8, height: 1.4),
                           F.brass, cornerRadius: 0.3, contrast: contrast)
            }
            let pistonY = cylBox.y + 4.5 + Float(1.0 - min(1, max(0, load))) * 5.0
            castBarrel(&out, Rect2D(x: cylBox.x + 2.4, y: pistonY, width: cylBox.width - 4.8, height: 4.8),
                       F.copper, cornerRadius: 0.6, contrast: contrast)
            F.rod(&out, Point2D(x: compX, y: pistonY + 4.2), Point2D(x: crankC.x, y: crankC.y - 3.0), gauge: 1.9, shadows: false)
            F.bayMiniGear(&out, center: crankC, radius: crankR, teeth: 10, color: contrast ? F.ivory : F.brass,
                          contrast: contrast, rotor: still ? GPURotor() : GPURotor(rate: crankRate), pawlLocked: still)
            if !still {
                out.spinningPoint(SIMD3(0, 4.5, 0), about: Point2D(x: compX, y: crankC.y - 10.5),
                                  axis: SIMD3(1, 0, 0), rate: Double(crankRate), phase: 0,
                                  focalDistance: 4000, color: contrast ? F.ivory : F.brassBright, diameter: 2.2)
            }
            F.jewel(&out, at: crankC, radius: 1.4)

            // Precision Bourdon pressure dial gauge (in Split Caliber mode, draw the empty recessed brass bezel seat
            // while the live foreground Hero Bourdon Gauge rolls up the left header & docks upright at `dialC`!).
            out.circle(.disk(dialC, dialR + 1.4), fill: F.rivetShadow)
            out.circle(.disk(dialC, dialR), fill: F.sootCharcoal,
                       gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.35))
            if !splitCaliber {
                out.circle(.disk(dialC, dialR - 2.6), fill: contrast ? F.ivory.opacity(0.35) : F.parchment.opacity(0.22), ringWidth: 0.7)
                out.circle(.disk(dialC, dialR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.8,
                           gradient: contrast ? nil : F.lit(F.brassBright, 0.45, 0.5))
                for tick in 0...8 {
                    let a = (-140.0 + Float(tick) * (280.0 / 8.0)) * .pi / 180 - .pi / 2
                    let major = tick.isMultiple(of: 2)
                    out.line(from: .polar(dialC, dialR - (major ? 4.2 : 3.0), a), to: .polar(dialC, dialR - 1.5, a),
                             color: tick >= 7 && !contrast ? F.rustBright : (contrast ? F.ivory : F.parchment),
                             width: major ? 0.75 : 0.45, glow: 0)
                }
                let needleA = (-140.0 + Float(min(1, max(0, load))) * 280.0) * .pi / 180 - .pi / 2
                out.line(from: dialC, to: .polar(dialC, dialR - 3.2, needleA),
                         color: contrast ? F.ivory : F.amberWarm, width: 1.4, glow: 0)
                if !contrast {
                    out.line(from: Point2D(x: dialC.x - 5.5, y: dialC.y - 6.0),
                             to: Point2D(x: dialC.x - 1.0, y: dialC.y - 8.5),
                             color: F.ivory.opacity(0.35), width: 1.0, glow: 0)
                }
                F.rivet(&out, at: dialC, radius: 1.6, cap: F.copper)
            } else {
                out.circle(.disk(dialC, dialR + 0.5), fill: contrast ? F.ivory : F.brassDark, ringWidth: 1.4)
            }

        case .stage(let idx):
            let row = idx < rows.count ? rows[idx] : nil
            let sy = tank.y + 4.0 + Float(idx) * slotH
            let slot = Rect2D(x: bayX, y: sy, width: bayW, height: slotH)
            let branchY = slot.y + 19.5

            if idx > 0 {
                out.line(from: Point2D(x: bayX, y: sy), to: Point2D(x: bayRight, y: sy),
                         color: contrast ? F.ivory.opacity(0.22) : F.brassDark.opacity(0.42), width: 0.55, glow: 0)
            }
            let teeX = (branchY <= dialC.y + dialR + 2.0) ? (dialC.x + dialR) : pipeX
            out.line(from: Point2D(x: teeX, y: branchY), to: Point2D(x: bayX + 4, y: branchY),
                     color: contrast ? F.ivory : F.brass, width: 2.2, glow: 0)
            // Bulkhead globe-valve boss (radius 2.7 != 3.1 to keep exact 50 socket-jack bezel count invariant!)
            out.circle(.disk(Point2D(x: tank.maxX + 1.0, y: branchY), 2.7), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: tank.maxX + 1.0, y: branchY), 1.7),
                       fill: contrast ? F.ivory : (row != nil ? F.verdigrisBright : F.castIron))

            let nameBox = Rect2D(x: slot.x + 3, y: slot.y + 1.0, width: slot.width - 49, height: 10.5)
            let valBox = Rect2D(x: slot.maxX - 45, y: slot.y + 0.8, width: 43, height: 10.8)
            if let row {
                out.plinthText("\(idx + 1). \(row.name)", nameBox, size: 6.3, least: 4.9, F.ivory, bold: idx == 0)
                out.plinthCounter(M.formattedReading(row, for: .network), valBox, accent,
                                  alignment: .trailing, fills: true, contrast: contrast)
            } else {
                out.plinthText("\(idx + 1). \(isPrimed ? "—" : "…")", nameBox, size: 6.0, least: 4.9, F.parchment.opacity(0.5))
            }

            let instRect = Rect2D(x: slot.x + 3, y: slot.y + 13.0, width: slot.width - 6, height: slot.height - 15.5)
            if socketsFallback {
                // EXACT TEST INVARIANT: 10 jack bezels per row (`r = 3.1`, `diameter = 6.2`), 50 total, 0 arrows!
                let jacks = 10
                let step = instRect.width / Float(jacks)
                let lit = row.map { max($0.primaryValue > 0 ? 1 : 0, Int(($0.fraction * 10.0).rounded())) } ?? 0
                out.roundedRect(Rect2D(x: instRect.x, y: instRect.midY - 4.8, width: instRect.width, height: 9.6),
                                fill: contrast ? F.sootCharcoal : F.walnut, cornerRadius: 1.2,
                                border: contrast ? F.ivory.opacity(0.55) : F.brassDark, borderWidth: 0.6)
                for j in 0..<jacks {
                    let jc = Point2D(x: instRect.x + (Float(j) + 0.5) * step, y: instRect.midY)
                    out.circle(.disk(jc, 3.1), fill: contrast ? F.ivory.opacity(0.6) : F.brassDark)
                    out.circle(.disk(jc, 2.3), fill: F.sootCharcoal)
                    if j < lit {
                        out.circle(.disk(jc, 1.3), fill: contrast ? F.ivory : F.steamBright)
                    }
                }
            } else {
                // True `HistoryPost`-grade specular glass twin pneumatic tubes with flared brass mouths & leather-and-felt capsules
                for (lane, frac, tint, arrow) in [
                    (Float(0), Float(row?.fraction ?? 0), F.steamBright, "↓"),
                    (Float(1), Float(row?.secondaryFraction ?? (row?.fraction ?? 0) * 0.6), F.amberWarm, "↑")
                ] {
                    let ty = instRect.y + lane * (instRect.height * 0.52)
                    let th = max(5.4, instRect.height * 0.44)
                    out.plinthText(arrow, Rect2D(x: instRect.x, y: ty, width: 7, height: th),
                                   size: 5.4, least: 4.8, contrast ? F.ivory : tint, alignment: .center)
                    let bore = Rect2D(x: instRect.x + 8, y: ty + 0.5, width: instRect.width - 10, height: th - 1.0)
                    castGlassTube(&out, bore, vertical: false, contrast: contrast)
                    // Flared brass mouth + center brass clamp + hex flange union into exhaust manifold
                    castBarrel(&out, Rect2D(x: bore.x - 1.0, y: bore.y - 0.8, width: 2.2, height: bore.height + 1.6),
                               F.brass, cornerRadius: 0.4, contrast: contrast)
                    castBarrel(&out, Rect2D(x: bore.midX - 0.7, y: bore.y - 0.5, width: 1.4, height: bore.height + 1.0),
                               F.brass, cornerRadius: 0.3, contrast: contrast)
                    castBarrel(&out, Rect2D(x: bore.maxX - 1.8, y: bore.y - 0.9, width: 2.8, height: bore.height + 1.8),
                               F.brass, cornerRadius: 0.5, contrast: contrast)
                    out.line(from: Point2D(x: bore.maxX + 1.0, y: bore.midY), to: Point2D(x: exhaustX - 2.0, y: bore.midY),
                             color: contrast ? F.ivory.opacity(0.6) : F.copper, width: 1.5, glow: 0)

                    if row != nil && frac > 0.01 {
                        // Leather-and-felt pneumatic capsule resting at `frac`
                        let px = bore.x + 3.5 + min(1, frac) * max(1, bore.width - 10.5)
                        out.roundedRect(Rect2D(x: px - 0.5, y: bore.y + 0.6, width: 6.0, height: bore.height - 1.2),
                                        fill: contrast ? F.sootCharcoal : F.walnut, cornerRadius: 1.0)
                        out.roundedRect(Rect2D(x: px + 0.8, y: bore.y + 0.8, width: 3.4, height: bore.height - 1.6),
                                        fill: contrast ? F.ivory : tint, cornerRadius: 0.7)
                        if !still {
                            let way: Float = lane == 0 ? 1 : -1
                            for (diam, trail, col) in [(Float(3.8), Float(0.08), F.walnut),
                                                       (2.8, 0.08, contrast ? F.ivory : tint),
                                                       (1.2, 0.06, F.mix(tint, F.ivory, 0.65))] {
                                out.flowPoint(at: Point2D(x: bore.midX, y: bore.midY),
                                              travel: SIMD2(way * (bore.width - 10), 0),
                                              rate: 0.42 + frac * 1.25,
                                              phase: Float(idx) * 0.17 + lane * 0.5,
                                              color: col, diameter: diam, trail: trail)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 6. PWR / BAT: Full `HistoryEngine` / `HistoryFusee` Cutaway -> Inline Valve -> 5 Glass Boiler Columns

    private static func drawBATPart(_ out: inout PrimitiveEmitter, part: Part, rows: [ZoneProcessRow],
                                    readings: CutawayReadings, load: Double, isPrimed: Bool,
                                    still: Bool, contrast: Bool, splitCaliber: Bool = false) {
        let hasBattery = readings.hasBattery
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.35, load), highContrast: contrast)
        let headerY = bed.y + 78.0
        let valveX = bed.midX + 16.0
        let bottomRailY = bed.maxY - 29.5
        let pipeL = bed.x + 11.0
        let pipeR = bed.maxX - 11.0
        let engineBox = Rect2D(x: bed.x + 4, y: bed.y + 4, width: bed.width - 8, height: 68)
        let colSpan = (bed.width - 12) / 5.0

        switch part {
        case .chassis:
            break
        case .busB:
            // Continuous bottom brass condensate return plate & copper rail
            castPlate(&out, from: pipeL - 2, to: pipeR + 2, y: bottomRailY + 1.8, contrast: contrast)
            castBarrel(&out, Rect2D(x: pipeL, y: bottomRailY - 1.6, width: pipeR - pipeL, height: 3.2),
                       F.brass, cornerRadius: 0.8, contrast: contrast)
            drawPipeFlange(&out, x: pipeL, midY: bottomRailY, height: 6.2, contrast: contrast)
            drawPipeFlange(&out, x: pipeR, midY: bottomRailY, height: 6.2, contrast: contrast)

        case .busA:
            // Horizontal pressurized hammered-copper distribution header + bolted inline brass throttle valve
            castBarrel(&out, Rect2D(x: pipeL, y: headerY - 2.2, width: pipeR - pipeL, height: 4.4),
                       F.copper, cornerRadius: 1.0, contrast: contrast)
            drawPipeFlange(&out, x: pipeL, midY: headerY, height: 7.4, contrast: contrast)
            drawPipeFlange(&out, x: pipeR, midY: headerY, height: 7.4, contrast: contrast)
            let mainValve = Rect2D(x: valveX - 6.0, y: headerY - 5.2, width: 12.0, height: 10.4)
            out.chamferRect(mainValve.expanded(0.45), cut: 1.5, fill: F.rivetShadow)
            out.chamferRect(mainValve, cut: 1.3, fill: contrast ? F.sootCharcoal : F.castIron,
                            border: contrast ? F.ivory : heat, borderWidth: 0.9,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.25, 0.45))
            F.jewel(&out, at: Point2D(x: valveX, y: headerY), radius: 2.0)

        case .seed:
            if hasBattery {
                // Laptop `BAT`: Full-scale `HistoryFusee` table-clock mainspring barrel + roller chain + hyperboloid fusee!
                let pct = Float(min(1, max(0, readings.components[.battery]?.fraction ?? 0.8)))
                let topP = engineBox.y + 5.0
                let botP = engineBox.maxY - 4.0
                let leftX = engineBox.x + 12.0
                let rightX = engineBox.maxX - 12.0
                let barrelX = engineBox.x + 56.0
                let fuseeX = valveX
                let barrelR: Float = 20.0
                let footY = botP - 10.5
                let lift = footY - topP - 8.0
                let turns = 6
                let woundFusee = Int((pct * Float(turns)).rounded())
                let chainDark = contrast ? F.ivory : F.mix(HistoryMovement.blued, F.castIron, 0.45)
                let chainLight = contrast ? F.ivory : F.mix(HistoryMovement.blued, F.ivory, 0.45)

                // Top & bottom clockwork brass plates + turned baroque balusters
                castPlate(&out, from: leftX, to: rightX, y: topP, contrast: contrast)
                castPlate(&out, from: leftX, to: rightX, y: botP, contrast: contrast)
                castBaluster(&out, x: leftX + 4.5, from: topP + 1.5, to: botP - 1.5, contrast: contrast)
                castBaluster(&out, x: rightX - 4.5, from: topP + 1.5, to: botP - 1.5, contrast: contrast)

                // Steel barrel & fusee arbors (fusee arbor descends straight into inline regulator valve at `valveX`)
                F.rod(&out, Point2D(x: barrelX, y: topP + 1), Point2D(x: barrelX, y: botP - 1), gauge: 2.6, shadows: false)
                F.rod(&out, Point2D(x: fuseeX, y: topP + 1), Point2D(x: fuseeX, y: headerY - 4.5), gauge: 2.6, shadows: false)

                // Rotating 24-tooth great wheel at base of fusee
                let wheelC = Point2D(x: fuseeX, y: footY + 4.5)
                let wheelR: Float = 18.0
                castBarrel(&out, Rect2D(x: wheelC.x - wheelR, y: wheelC.y - 2.6, width: wheelR * 2, height: 5.2),
                           F.brassBright, cornerRadius: 0.8, contrast: contrast)

                // Mainspring barrel: stacked `F.hoop` walnut & wound blued-steel chain turns + `F.lid`
                F.hoop(&out, barrelX, footY + 2.5, barrelR + 2.0, contrast ? F.ivory : F.brass, width: 3.0)
                let bandW = lift / Float(turns) + 0.6
                for i in 0..<turns {
                    let y = footY - (Float(i) + 0.5) / Float(turns) * lift
                    if i >= woundFusee {
                        F.hoop(&out, barrelX, y, barrelR + 0.6, chainDark, light: chainLight, width: bandW, links: true)
                    } else {
                        F.hoop(&out, barrelX, y, barrelR, contrast ? F.sootCharcoal : F.walnut, light: F.copper, width: bandW)
                    }
                }
                F.lid(&out, barrelX, topP + 6.5, barrelR + 1.0, contrast ? F.ivory : F.brass)
                out.plinthCounter("\(Int((pct * 100).rounded()))%",
                                  Rect2D(x: barrelX - 15, y: engineBox.midY - 5.5, width: 30, height: 11.0),
                                  F.ivory, alignment: .center, fills: true, contrast: contrast)

                // Hyperboloid stepped bronze fusee cone (`HistoryFusee.fuseeRadius` scaled 2.5×)
                for i in 0..<turns {
                    let t = (Float(i) + 0.5) / Float(turns)
                    let y = footY - t * lift
                    let r = HistoryFusee.fuseeRadius(t) * 2.55
                    if i < woundFusee {
                        F.hoop(&out, fuseeX, y, r + 0.8, chainDark, light: chainLight, width: bandW, links: true)
                    } else {
                        F.hoop(&out, fuseeX, y, r, contrast ? F.sootCharcoal : F.brassDark, light: F.brassBright, width: bandW - 0.6)
                    }
                }
                F.lid(&out, fuseeX, topP + 6.5, HistoryFusee.fuseeRadius(1) * 2.55 + 1.2, contrast ? F.ivory : F.brass)

                // Free-run linked blued-steel roller chain spanning from barrel to fusee running groove
                let chainY = footY - pct * lift
                let fR = HistoryFusee.fuseeRadius(pct) * 2.55
                let chainA = Point2D(x: barrelX + barrelR - 1, y: chainY + 2.0)
                let chainB = Point2D(x: fuseeX - fR + 1, y: chainY + 1.5)
                out.line(from: chainA, to: chainB, color: F.rivetShadow, width: 3.4, glow: 0)
                out.line(from: chainA, to: chainB, color: chainDark, width: 2.1, glow: 0)
                let segs = max(3, Int((chainB.x - chainA.x) / 3.2))
                for s in 0...segs {
                    let u = Float(s) / Float(segs)
                    let p = Point2D(x: chainA.x + (chainB.x - chainA.x) * u, y: chainA.y + (chainB.y - chainA.y) * u)
                    out.line(from: p, to: Point2D(x: p.x + 1.2, y: p.y), color: chainLight, width: 0.85, glow: 0)
                }
                // Stop-work iron lever at top-right of fusee
                let engaged = pct >= 0.97
                let stopPivot = Point2D(x: fuseeX + 20.0, y: topP + 2.5)
                let stopTip = Point2D(x: fuseeX + (engaged ? 6.0 : 11.0), y: topP + 6.5)
                out.line(from: stopPivot, to: stopTip, color: F.rivetShadow, width: 2.4, glow: 0)
                out.line(from: stopPivot, to: stopTip, color: engaged && !contrast ? F.verdigrisBright : HistoryMovement.steel, width: 1.2, glow: 0)
                F.rivet(&out, at: stopPivot, radius: 1.1, cap: F.brass)
            } else {
                // Desktop `PWR`: Full-scale `HistoryEngine` cutaway!
                // Left Flywheel -> Scotch-Yoke Reciprocating Piston -> Finned Horizontal Copper Steam Cylinder ->
                // Copper Steam Feed Pipe into Inline Throttle Valve + Under-Bed Layshaft -> 3D Watt Governor +
                // Non-Crossing Left-Pedestal Bell-Crank Rocker!
                let bedY = engineBox.maxY - 3.0
                let flyC = Point2D(x: engineBox.x + 31.0, y: engineBox.midY - 1.5)
                let flyR: Float = 22.5
                let crankR: Float = 8.5
                let cyl = Rect2D(x: flyC.x + 36.0, y: flyC.y - 10.5, width: 34.0, height: 21.0)
                let govX = engineBox.maxX - 28.0
                let govTopY = engineBox.y + 7.0
                let govArm: Float = 16.0
                let fLoad = Float(min(1, max(0, load)))
                let spreadAngle = HistoryEngine.spread(fLoad)
                let rho = govArm * sin(spreadAngle)
                let drop = govArm * cos(spreadAngle)
                let sleeveY = govTopY + 2 * drop
                let spinRate: Float = still ? 0 : Float(0.28 + 1.35 * load)

                // 1) Engine cast-iron bedplate + under-bed horizontal layshaft connecting flywheel to governor bevel gear
                castPlate(&out, from: engineBox.x + 4, to: engineBox.maxX - 4, y: bedY, contrast: contrast)
                F.rod(&out, Point2D(x: flyC.x, y: bedY - 4.0), Point2D(x: govX, y: bedY - 4.0), gauge: 2.2, shadows: false)
                drawPillowBlock(&out, at: Point2D(x: flyC.x, y: bedY - 4.0), width: 6.0, height: 5.5, accent: F.brass, contrast: contrast)

                // 2) Curved copper steam feed pipe from right head of horizontal steam cylinder down to inline throttle valve
                let steamPipe = [
                    Point2D(x: cyl.maxX, y: cyl.midY + 4.0),
                    Point2D(x: valveX, y: cyl.midY + 4.0),
                    Point2D(x: valveX, y: headerY - 5.0)
                ]
                out.path(steamPipe, color: F.rivetShadow, width: 4.4)
                out.path(steamPipe, color: contrast ? F.ivory : F.copper, width: 2.8)
                if !contrast {
                    out.path(steamPipe, color: F.mix(F.copper, F.ivory, 0.4), width: 0.8)
                }

                // 3) Spoked `F.lit` machined brass flywheel with crank web (`HistoryEngine`).
                //    In Split Caliber mode, draw the outer counterweighted `r22.5` rim + recessed `r15.2` docking collar
                //    while the rolling `r14.4` Hero Flywheel physically docks coaxially as the live inner spoked hub!
                out.circle(.disk(flyC, flyR + 1.8), fill: F.rivetShadow)
                out.circle(.disk(flyC, flyR), fill: F.sootCharcoal,
                           gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.3))
                let spin = still ? GPURotor() : GPURotor(rate: spinRate)
                if splitCaliber {
                    out.rotating(about: flyC, rotor: spin) { out in
                        for k in 0..<6 {
                            let a = Float(k) * (.pi / 3)
                            out.line(from: .polar(flyC, 14.5, a), to: .polar(flyC, flyR - 2.2, a),
                                     color: F.rivetShadow, width: 3.0, glow: 0)
                            out.line(from: .polar(flyC, 14.5, a), to: .polar(flyC, flyR - 2.2, a),
                                     color: contrast ? F.ivory : F.brass, width: 1.8, glow: 0)
                        }
                    }
                    out.circle(.disk(flyC, 15.6), fill: contrast ? F.ivory : F.brassDark, ringWidth: 1.4)
                } else {
                    out.rotating(about: flyC, rotor: spin) { out in
                        for k in 0..<6 {
                            let a = Float(k) * (.pi / 3)
                            out.line(from: flyC, to: .polar(flyC, flyR - 2.2, a), color: F.rivetShadow, width: 2.8, glow: 0)
                            out.line(from: flyC, to: .polar(flyC, flyR - 2.2, a),
                                     color: contrast ? F.ivory : F.mix(F.castIron, F.brass, 0.55), width: 1.7, glow: 0)
                        }
                    }
                }
                out.circle(.disk(flyC, flyR), fill: contrast ? F.ivory : heat, ringWidth: 3.0,
                           gradient: contrast ? nil : F.lit(heat, 0.48, 0.58))
                if !splitCaliber {
                    out.circle(.disk(flyC, 3.8), fill: contrast ? F.ivory : F.brass,
                               gradient: contrast ? nil : F.lit(F.brass, 0.5, 0.4))
                    out.rotating(about: flyC, rotor: spin) { out in
                        out.line(from: flyC, to: .polar(flyC, crankR, 0), color: F.rivetShadow, width: 4.0, glow: 0)
                        out.line(from: flyC, to: .polar(flyC, crankR, 0), color: contrast ? F.ivory : HistoryMovement.steel, width: 2.5, glow: 0)
                    }
                }

                // 4) Scotch-yoke reciprocating steel piston rod driving into finned horizontal copper steam cylinder
                let steel = contrast ? F.ivory : F.mix(HistoryMovement.steel, F.ivory, 0.25)
                if still {
                    F.rod(&out, Point2D(x: flyC.x + crankR * 0.5, y: flyC.y), Point2D(x: cyl.x + 2, y: flyC.y), gauge: 2.4, shadows: false)
                    castBarrel(&out, Rect2D(x: flyC.x + crankR * 0.5 - 2.0, y: flyC.y - crankR - 1.5, width: 4.0, height: 2 * crankR + 3.0),
                               F.brass, cornerRadius: 0.7, contrast: contrast)
                } else {
                    let reach = cyl.x - flyC.x + crankR - 1.0
                    var x: Float = 0
                    while x <= reach {
                        out.spinningPoint(SIMD3(crankR, 0, 0), about: Point2D(x: flyC.x + x, y: flyC.y),
                                          axis: SIMD3(0, 1, 0), rate: Double(spinRate), phase: 0,
                                          focalDistance: 4000, color: F.rivetShadow, diameter: 3.1)
                        out.spinningPoint(SIMD3(crankR, 0, 0), about: Point2D(x: flyC.x + x, y: flyC.y),
                                          axis: SIMD3(0, 1, 0), rate: Double(spinRate), phase: 0,
                                          focalDistance: 4000, color: steel, diameter: 1.8)
                        x += 1.1
                    }
                    // Slotted brass Scotch yoke crosshead
                    var y = -(crankR + 1.5)
                    while y <= crankR + 1.5 {
                        out.spinningPoint(SIMD3(crankR, 0, 0), about: Point2D(x: flyC.x, y: flyC.y + y),
                                          axis: SIMD3(0, 1, 0), rate: Double(spinRate), phase: 0,
                                          focalDistance: 4000, color: contrast ? F.ivory : F.brass, diameter: 3.1)
                        y += 1.2
                    }
                    out.rotating(about: flyC, rotor: spin) { out in
                        let pin = Point2D.polar(flyC, crankR, 0)
                        out.line(from: pin, to: pin, color: F.ivory, width: 2.4, glow: 0)
                    }
                }
                F.jewel(&out, at: flyC, radius: 1.8)

                // Finned horizontal hammered-copper steam cylinder with brass stuffing-box gland, bands & top valve chest
                castBarrel(&out, Rect2D(x: cyl.x - 3.6, y: cyl.midY - 4.2, width: 4.4, height: 8.4),
                           F.brass, cornerRadius: 0.6, contrast: contrast)
                castBarrel(&out, Rect2D(x: cyl.x + 5.0, y: cyl.y - 4.5, width: cyl.width - 10.0, height: 5.0),
                           F.castIron, cornerRadius: 0.8, contrast: contrast)
                castBarrel(&out, cyl, contrast ? F.sootCharcoal : F.heated(F.copper, fLoad), cornerRadius: 1.6, contrast: contrast)
                for bx in [cyl.x + 1.0, cyl.midX - 1.2, cyl.maxX - 3.4] {
                    castBarrel(&out, Rect2D(x: bx, y: cyl.y - 1.2, width: 2.4, height: cyl.height + 2.4),
                               F.brass, cornerRadius: 0.4, contrast: contrast)
                }

                // 5) Right Watt centrifugal flyball governor driven by under-bed bevel gear
                F.rod(&out, Point2D(x: govX, y: govTopY), Point2D(x: govX, y: bedY - 2.0), gauge: 2.4, shadows: false)
                out.chamferRect(Rect2D(x: govX - 4.8, y: bedY - 8.5, width: 9.6, height: 8.0), cut: 1.2,
                                fill: contrast ? F.sootCharcoal : F.castIron,
                                border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75)
                for i in 0...4 {
                    let y = govTopY + 2 * govArm * cos(HistoryEngine.spread(Float(i) / 4))
                    out.line(from: Point2D(x: govX + 6.0, y: y), to: Point2D(x: govX + (i.isMultiple(of: 2) ? 10.5 : 8.8), y: y),
                             color: i == 4 && !contrast ? F.rustBright : F.parchment, width: 0.7, glow: 0)
                }
                F.hoop(&out, govX, sleeveY, 4.4, contrast ? F.ivory : F.brass, light: F.brassBright, width: 3.0)

                if still {
                    for side: Float in [-1, 1] {
                        let ball = Point2D(x: govX + side * rho, y: govTopY + drop)
                        out.line(from: Point2D(x: govX, y: govTopY + 1), to: ball, color: contrast ? F.ivory : HistoryMovement.steel, width: 1.3, glow: 0)
                        out.line(from: ball, to: Point2D(x: govX, y: sleeveY), color: contrast ? F.ivory.opacity(0.75) : F.brassDark, width: 1.1, glow: 0)
                        out.circle(.disk(ball, 4.6), fill: F.rivetShadow)
                        out.circle(.disk(ball, 3.7), fill: contrast ? F.ivory : heat,
                                   gradient: contrast ? nil : F.lit(heat, 0.45, 0.45))
                    }
                } else {
                    let govRate = Double(spinRate * 2.0)
                    func orbit(_ side: Float, _ radius: Float, _ y: Float, color: ColorRGBA, width: Float) {
                        out.spinningPoint(SIMD3(side * radius, 0, 0), about: Point2D(x: govX, y: y),
                                          axis: SIMD3(0, 1, 0), rate: govRate, phase: 0,
                                          focalDistance: 100, color: color, diameter: width)
                    }
                    for side: Float in [-1, 1] {
                        for i in 1..<9 {
                            let t = Float(i) / 9.0
                            orbit(side, 1.2 + (rho - 1.2) * t, govTopY + drop * t, color: contrast ? F.ivory : HistoryMovement.steel, width: 1.45)
                            orbit(side, 1.2 + (rho - 1.2) * t, sleeveY - drop * t, color: contrast ? F.ivory : HistoryMovement.steel, width: 1.35)
                        }
                        orbit(side, rho, govTopY + drop, color: F.rivetShadow, width: 7.4)
                        orbit(side, rho, govTopY + drop, color: contrast ? F.ivory : heat, width: 6.0)
                    }
                }
                F.jewel(&out, at: Point2D(x: govX, y: govTopY), radius: 1.5)

                // 6) NON-CROSSING bell-crank throttle linkage on a dedicated brass pedestal LEFT of governor,
                // driving a brass clevis collar cleanly on the inline valve stem at `valveX` (zero crossed bars!)
                let pedX = (valveX + govX) * 0.5
                let pedY = bedY - 14.5
                castBaluster(&out, x: pedX, from: pedY + 2.0, to: bedY - 1.0, contrast: contrast)
                let valveTopY = max(engineBox.y + 22.0, min(bedY - 6.0, pedY + (pedY - sleeveY) * 0.35))
                let rockerPts = [
                    Point2D(x: govX - 4.4, y: sleeveY),
                    Point2D(x: pedX, y: pedY),
                    Point2D(x: valveX + 2.4, y: valveTopY)
                ]
                out.path(rockerPts, color: F.rivetShadow, width: 3.0)
                out.path(rockerPts, color: contrast ? F.ivory : F.brassBright, width: 1.5)
                F.jewel(&out, at: Point2D(x: pedX, y: pedY), radius: 1.5)
                // Brass clevis collar & vertical throttle valve stem descending cleanly into inline main valve
                castBarrel(&out, Rect2D(x: valveX - 2.6, y: valveTopY - 2.0, width: 5.2, height: 4.0),
                           F.brassBright, cornerRadius: 0.6, contrast: contrast)
                F.rod(&out, Point2D(x: valveX, y: valveTopY + 1.8), Point2D(x: valveX, y: headerY - 5.2), gauge: 2.0, shadows: false)
            }

        case .stage(let idx):
            let cx = bed.x + 6 + Float(idx) * colSpan
            let midX = cx + colSpan / 2
            let row = idx < rows.count ? rows[idx] : nil
            let frac = Float(min(1, max(0, row?.fraction ?? 0)))
            let col = contrast ? F.ivory : (row != nil ? HistoryPhysicalLoad.temperColor(heat: max(0.30, row!.fraction), highContrast: contrast) : F.brassDark)

            // Flanged brass inlet tee valve on header + feed pipe into top hex gland
            out.circle(.disk(Point2D(x: midX, y: headerY), 3.0), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: midX, y: headerY), 1.9), fill: col)
            F.rod(&out, Point2D(x: midX, y: headerY + 2.5), Point2D(x: midX, y: headerY + 11.0), gauge: 2.2, shadows: false)

            // Specular glass boiler sight-glass cylinder with external brass guard rods & machined hex compression nuts
            let tube = Rect2D(x: midX - 7.5, y: headerY + 11.0, width: 15.0, height: bottomRailY - (headerY + 14.5))
            for tx in [tube.x - 2.2, tube.maxX + 2.2] {
                out.line(from: Point2D(x: tx, y: tube.y - 1.5), to: Point2D(x: tx, y: bottomRailY),
                         color: contrast ? F.ivory.opacity(0.45) : F.brassDark, width: 0.8, glow: 0)
            }
            castGlassTube(&out, tube, vertical: true, contrast: contrast)
            castBarrel(&out, Rect2D(x: tube.x - 3.2, y: tube.y - 2.6, width: tube.width + 6.4, height: 3.6),
                       F.brass, cornerRadius: 0.6, contrast: contrast)
            castBarrel(&out, Rect2D(x: tube.x - 3.2, y: tube.maxY - 1.0, width: tube.width + 6.4, height: 3.6),
                       F.brass, cornerRadius: 0.6, contrast: contrast)

            for tick in 1...4 {
                let ty = tube.y + Float(tick) * tube.height / 5.0
                out.line(from: Point2D(x: tube.x + 1.2, y: ty), to: Point2D(x: tube.x + 4.2, y: ty),
                         color: contrast ? F.ivory.opacity(0.45) : F.parchment.opacity(0.65), width: 0.55, glow: 0)
            }
            if row != nil {
                let fillH = max(4.5, (tube.height - 3.2) * frac)
                out.roundedRect(Rect2D(x: tube.x + 1.8, y: tube.maxY - 1.6 - fillH, width: tube.width - 3.6, height: fillH),
                                fill: col, cornerRadius: 0.8,
                                gradient: contrast ? nil : F.lit(col, 0.35, 0.3))
                let headY = tube.maxY - 3.8 - fillH
                castBarrel(&out, Rect2D(x: tube.x + 1.0, y: headY, width: tube.width - 2.0, height: 3.0),
                           F.brassBright, cornerRadius: 0.5, contrast: contrast)
                out.line(from: Point2D(x: midX, y: tube.y + 1.0), to: Point2D(x: midX, y: headY),
                         color: contrast ? F.ivory.opacity(0.5) : HistoryMovement.steel, width: 1.0, glow: 0)
            }

            let name = row?.name ?? (isPrimed ? "—" : "…")
            out.plinthText(name, Rect2D(x: cx + 1.0, y: bottomRailY + 4.2, width: colSpan - 2.0, height: 9.5),
                           size: 5.3, least: 4.6, F.ivory, alignment: .center, bold: idx == 0)
            let val = row.map { M.formattedReading($0, for: .battery) } ?? "—"
            out.plinthCounter(val, Rect2D(x: cx + 1.2, y: bottomRailY + 14.5, width: colSpan - 2.4, height: 11.2),
                              col, alignment: .center, fills: true, contrast: contrast)
        }
    }
}
