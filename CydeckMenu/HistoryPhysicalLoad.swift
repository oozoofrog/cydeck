import Foundation
import Swiftal
import simd

/// One physical gear-to-gear meshing contact point where grinding teeth throw friction sparks and embers under load.
struct HistoryGearMesh: Equatable, Sendable {
    /// Contact nip between two meshing gears.
    let point: Point2D
    /// Unit vector along the common tangent pointing in the direction of tooth exit.
    let tangent: SIMD2<Float>
    /// Deterministic GPU shader seed for non-repeating ballistic embers.
    let seed: UInt32
}

/// Measured load as heat, steam and friction on the DEM hardware. Never fabricates a missing sensor.
/// All moving contacts use GPU point primitives. A stopped flow becomes a stationary stud in Swiftal.
enum HistoryPhysicalLoad {
    private typealias F = HistoryFoundry

    static func powerFraction(_ watts: Double?) -> Double {
        guard let watts, watts.isFinite else { return 0 }
        return min(1, max(0, watts / 95))
    }

    static func temperColor(heat: Double, highContrast: Bool = false) -> ColorRGBA {
        let t = min(1, max(0, heat.isFinite ? heat : 0))
        let cold = RGB(hex: highContrast ? 0x58906F : 0x39564E)
        let brass = RGB(hex: 0xC19B57), bronze = RGB(hex: 0xD97538)
        let cherry = RGB(hex: 0xE13A23), amber = RGB(hex: highContrast ? 0xFFBF3B : 0xFF961C)
        switch t {
        case ..<0.45: return cold.toward(brass, by: pow(t / 0.45, 2)).rgba
        case ..<0.68: return brass.toward(bronze, by: (t - 0.45) / 0.23).rgba
        case ..<0.88: return bronze.toward(cherry, by: (t - 0.68) / 0.20).rgba
        default: return cherry.toward(amber, by: (t - 0.88) / 0.12).rgba
        }
    }

    // A visual material response only. Leave the thermometer and all sensor values untouched.
    static func effectiveHeat(sensorHeat: Double, load: Double) -> Double {
        let measured = min(1, max(0, sensorHeat.isFinite ? sensorHeat : 0))
        let drive = min(1, max(0, load.isFinite ? load : 0))
        return drive + 0.85 * max(0, measured - drive)
    }

    /// A fan is as hot as the air that it moves, and as its own speed.
    static func fanHeat(_ fan: CutawayReadings.FanReading, sensorHeat: Double) -> Double {
        max(sensorHeat.isFinite ? sensorHeat : 0, fan.fraction)
    }
    /// Cold blades are bare brass.
    static func bladeColor(heat: Double, highContrast: Bool = false) -> ColorRGBA { temperColor(heat: max(0.45, heat), highContrast: highContrast) }

    private static func alpha(_ options: DisplayOptions) -> Float { options.increaseContrast ? 0.55 : 1 }

    /// A locked mechanism carries no pace.
    private static func pace(_ options: DisplayOptions) -> Float {
        options.still ? 0 : LoadPace.rate(level: options.pace)
    }

    private static func ring(_ out: inout PrimitiveEmitter, _ c: Point2D, _ r: Float, _ color: ColorRGBA, _ width: Float) {
        out.circle(.init(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), fill: color, ringWidth: width)
    }

    /// Temper ring and relief valve behind a rotor. Steam rises once the fan is hot or fast enough.
    static func drawExhaust(_ out: inout PrimitiveEmitter, frame: CGRect, fan: CutawayReadings.FanReading,
                            heat sensorHeat: Double, options: DisplayOptions) {
        let center = Point2D(x: Float(frame.midX), y: Float(frame.midY))
        let radius = Float(min(frame.width, frame.height)) / 2
        let heat = fanHeat(fan, sensorHeat: sensorHeat)
        ring(&out, center, radius + 1.5, temperColor(heat: heat).opacity(alpha(options) * Float(heat)), 1.4)
        vent(&out, at: Point2D(x: center.x, y: center.y - radius), heat: heat, valve: true, options: options)
    }

    private static func vent(_ out: inout PrimitiveEmitter, at seat: Point2D, heat: Double, valve: Bool,
                             options: DisplayOptions) {
        let h = Float(heat), alpha = alpha(options)
        let y = seat.y - (valve ? 4 + max(0, h - 0.5) * 6 : 2)
        if valve {
            out.line(from: seat, to: .init(x: seat.x, y: y), color: F.copper.opacity(alpha), width: 2.5, glow: 0)
            out.chamferRect(.init(x: seat.x - 4, y: y - 1, width: 8, height: 2.5), cut: 0.7,
                            fill: F.brass.opacity(alpha), border: F.parchment.opacity(alpha), borderWidth: 0.5)
        }
        guard h >= 0.28 else { return }
        let steam = RGB(hex: 0xACD8DE).toward(RGB(hex: 0xFFBC60), by: heat * heat).rgba
        for strand: Float in [-1, 0, 1] {
            // flowPoint is centered, including its trailing segment. Keep its foot at the valve.
            let rise = (6 + 13 * h) * (1 - abs(strand) * 0.2)
            out.flowPoint(at: .init(x: seat.x + strand * 4, y: y - rise / 2), travel: SIMD2(strand * 4, -rise),
                          rate: pace(options) * (0.38 + 0.96 * h), phase: 0.38 + 0.31 * strand,
                          color: steam.opacity((0.14 + 0.68 * h) * alpha), diameter: 1.1 + h, trail: 0.32)
        }
    }

    // MARK: - Die tiles

    /// Load of one tile. The power tile has no percentage, so its measured watts drive it.
    static func drive(_ id: MetricID, _ readings: CutawayReadings) -> Double {
        if id == .battery { return powerFraction(readings.systemWatts) }
        guard let metric = readings.components[id], metric.available, let value = metric.fraction, value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    /// Heat halo around each tile, the CPU, GPU and SSD vents, and the traffic on the pins between the tiles.
    static func drawTileHeat(_ out: inout PrimitiveEmitter, board: HistoryBoard, readings: CutawayReadings,
                             pressure: Double?, options: DisplayOptions) {
        let alpha = alpha(options)
        for id in MetricID.allCases {
            guard let rect = board.packages[id] else { continue }
            let heat = effectiveHeat(sensorHeat: readings.componentHeat(id), load: drive(id, readings))
            guard heat > 0 else { continue }
            let tint = temperColor(heat: heat, highContrast: options.increaseContrast)
            for halo: Float in [2.8, 4.2] {
                out.chamferRect(Rect2D(rect).expanded(halo), cut: 5, fill: .clear,
                                border: tint.opacity(Float(heat) * alpha * (halo < 3 ? 0.74 : 0.26)), borderWidth: 1.5)
            }
            if id == .cpu || id == .gpu || id == .disk {
                vent(&out, at: Point2D(x: Float(rect.midX), y: Float(rect.minY)), heat: heat, valve: id == .cpu, options: options)
            }
        }
        let squeeze = (pressure ?? 0) >= 0.9 ? 1 : (pressure ?? 0) >= 0.4 ? 0.75 : 0.0
        let memory = drive(.memory, readings)
        pins(&out, board.pins(left: true), load: memory + squeeze * (1 - memory),
             color: squeeze == 1 ? F.rustBright : squeeze > 0 ? F.amber : F.steamBright, direction: 1, options: options)
        pins(&out, board.pins(left: false), load: drive(.disk, readings), color: F.verdigrisBright, direction: -1, options: options)
    }

    private static func pins(_ out: inout PrimitiveEmitter, _ pins: [CGRect], load: Double, color: ColorRGBA,
                             direction: Float, options: DisplayOptions) {
        guard load >= 0.25 else { return }
        let intensity = Float(load), alpha = alpha(options)
        for (i, pin) in pins.enumerated() where i.isMultiple(of: 2) {
            let c = Point2D(x: Float(pin.midX), y: Float(pin.midY))
            ring(&out, c, 1.9, color.opacity(0.58 * alpha), 0.6)
            out.flowPoint(at: c, travel: SIMD2(direction * Float(pin.width) * 0.58, 0),
                          rate: pace(options) * (0.42 + 1.4 * intensity), phase: Float(i) * 0.13,
                          color: color.opacity((0.26 + 0.72 * intensity) * alpha), diameter: 1.5, trail: 0.16)
        }
    }

    /// Copper shoes under CPU, GPU and power, the desktop filament, and the network spark gap.
    static func drawTileContacts(_ out: inout PrimitiveEmitter, board: HistoryBoard, readings: CutawayReadings,
                                 options: DisplayOptions) {
        let alpha = alpha(options), pace = pace(options)
        for id in [MetricID.cpu, .gpu, .battery] {
            let load = drive(id, readings)
            guard let rect = board.packages[id].map(Rect2D.init), load >= 0.15 else { continue }
            let intensity = Float(load)
            let tip = RGB(hex: 0xDD983E).toward(RGB(hex: 0xDAF7FF), by: min(1, load / 0.85)).rgba
            for (i, x) in [rect.x + 5.5, rect.maxX - 5.5].enumerated() {
                let lug = Point2D(x: x, y: rect.maxY + 2.5)
                out.chamferRect(Rect2D(x: lug.x - 3.5, y: lug.y - 1.8, width: 7, height: 3.6), cut: 1,
                                fill: F.copper.opacity(alpha), border: F.amber.opacity(alpha * intensity), borderWidth: 0.8)
                out.flowPoint(at: lug, travel: SIMD2(i == 0 ? 4 : -4, 0), rate: pace * (0.72 + intensity * 2.1),
                              phase: Float(i) * 0.5, color: tip.opacity((0.4 + 0.6 * intensity) * alpha),
                              diameter: 1.1 + intensity * 0.6, trail: 0.15)
            }
        }
        if !readings.hasBattery, let power = board.packages[.battery].map(Rect2D.init),
           let watts = readings.systemWatts, watts.isFinite, watts > 0 {
            let c = Point2D(x: power.maxX - 25, y: power.maxY + 3.5)
            let t = min(1, max(0, (watts - 15) / 80))
            let filament = RGB(hex: 0xB7551C).toward(RGB(hex: 0xFFF2BD), by: t).rgba
            for j in -5...5 {
                let x = c.x + Float(j) * 2.4
                out.line(from: .init(x: x - 1, y: c.y + 2.5), to: .init(x: x + 1, y: c.y - 2.5),
                         color: F.copper.opacity(alpha), width: 1.35, glow: 0)
            }
            out.line(from: .init(x: c.x - 15, y: c.y), to: .init(x: c.x + 15, y: c.y),
                     color: filament.opacity(alpha * Float(0.45 + 0.55 * t)), width: 1.25, glow: Float(t) * 1.6 * alpha)
        }
        let network = drive(.network, readings)
        guard let net = board.packages[.network].map(Rect2D.init), network > 0.02 else { return }
        let inset = min(net.width * 0.22, 16), y = net.maxY + 2.5, intensity = Float(network)
        for x in [net.midX - inset, net.midX + inset] { ring(&out, .init(x: x, y: y), 1.7, F.copper.opacity(alpha), 1.4) }
        out.flowPoint(at: .init(x: net.midX, y: y), travel: SIMD2(inset * 1.44, 0), rate: pace * (0.85 + intensity * 1.75),
                      phase: 0.25, color: F.steamBright.opacity((0.55 + 0.4 * intensity) * alpha), diameter: 1.4, trail: 0.12)
    }

    /// Bearing ring around the RPM dial, with one bead that turns with the rotor and friction glints under stress.
    static func drawBearing(_ out: inout PrimitiveEmitter, frame: CGRect, fan: CutawayReadings.FanReading,
                            rotor: GPURotor, rate: Double, options: DisplayOptions) {
        guard fan.rpm > 0 else { return }
        let center = Point2D(x: Float(frame.midX), y: Float(frame.midY))
        let d = Float(min(frame.width, frame.height)) - 4
        // Narrow banks print on rails above and below.
        let radius = d >= 37 ? HistoryTachometer.hubDiameter(d) / 2 + 2 : max(2, d * 0.27)
        guard d >= 10, d >= 37 || radius + 2 < Float(frame.height) / 2 - 20 else { return }
        let stress = Float(fan.fraction), alpha = alpha(options)
        ring(&out, center, radius, F.amberWarm.opacity((0.32 + stress * 0.6) * alpha), 0.85)
        if stress >= 0.25 {
            // Top moves left, bottom moves right. Keep both tangent glints beyond the RPM dial.
            for side: Float in [-1, 1] {
                out.flowPoint(at: Point2D(x: center.x, y: center.y + radius * side),
                              travel: SIMD2(side * min(radius, 4 + 6 * stress), 0),
                              rate: pace(options) * (0.7 + 1.6 * stress), phase: side < 0 ? 0.1 : 0.6,
                              color: F.amber.opacity(stress * alpha), diameter: 1.1 + 0.5 * stress, trail: 0.16)
            }
        }
        out.spinningPoint(SIMD3(radius, 0, 0), about: center, axis: SIMD3(0, 0, 1),
                          rate: options.still ? 0 : rate, phase: rotor.phase, focalDistance: 280,
                          color: F.ivory.opacity(alpha), diameter: 1.2 + stress * 0.6, glow: 0.35)
    }

    /// Temper collar around a brass contact on a `CFG` control, with one copper bead on its rim.
    static func drawNodeLoad(_ out: inout PrimitiveEmitter, at center: Point2D, radius: Float,
                             load: Double, heat: Double, options: DisplayOptions) {
        let load = min(1, max(0, load.isFinite ? load : 0))
        let heat = effectiveHeat(sensorHeat: heat, load: load)
        let temper = temperColor(heat: heat)
        func disk(_ r: Float) -> Rect2D { Rect2D(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2) }
        out.circle(disk(radius + 0.8), fill: F.rivetShadow.opacity(0.85))
        out.circle(disk(radius), fill: F.sootCharcoal)
        out.circle(disk(radius), fill: temper.opacity(Float(0.45 + 0.50 * max(load, heat))),
                   ringWidth: max(1.0, radius * 0.22))
        out.circle(disk(max(1.2, radius * 0.36)), fill: load > 0.72 ? temper : F.brass)
        guard load > 0 else { return }
        let rate = options.still ? 0 : GPUMotionClock.quantize(rate: 0.45 + load * 1.15)
        out.spinningPoint(SIMD3(radius * 0.78, 0, 0), about: center, axis: SIMD3(0, 0, 1),
                          rate: -Double(rate), focalDistance: 240,
                          color: (heat > 0.60 ? F.amber : F.brassBright).opacity(alpha(options)),
                          diameter: max(1.2, radius * 0.26), glow: 0.9 * alpha(options))
    }

    // MARK: - Gear-mesh sparks and flames

    /// Load floor below which meshing gears stay calm and spark-free.
    static let sparkThreshold: Double = 0.22

    /// Emits GPU-driven tangential sparks (`flowPoint`) and ballistic additive flame embers (`.ember`) from physical
    /// gear-to-gear meshing nips, scaling progressively from quiet (< 22 %) to fierce showers at 100 % / runaway.
    static func drawGearSparks(_ out: inout PrimitiveEmitter, meshes: [HistoryGearMesh], load: Double,
                               pace: Float, still: Bool, highContrast: Bool = false,
                               runaway: Bool = false, maxEmberHotspots: Int = 3) {
        guard !still, !meshes.isEmpty, load.isFinite else { return }
        let clamped = min(1, max(0, load))
        guard clamped >= sparkThreshold || runaway else { return }
        let intensity = runaway ? Float(1) : Float((clamped - sparkThreshold) / (1 - sparkThreshold))
        let alpha: Float = highContrast ? 0.62 : 1
        let speedBoost: Float = runaway ? 1.4 : 1
        let activeCount = runaway ? meshes.count : max(1, min(meshes.count, Int(ceil(Double(intensity) * Double(meshes.count)))))
        let sparkCount = intensity >= 0.72 ? 5 : intensity >= 0.38 ? 4 : 2
        let spreads: [Float] = [-0.42, -0.18, 0, 0.20, 0.44]
        let emberBudget = intensity >= 0.44 || runaway ? max(1, Int(ceil(Double(intensity) * Double(maxEmberHotspots)))) : 0

        for index in 0..<activeCount {
            let mesh = meshes[index]
            let p = mesh.point
            let baseAngle = atan2(mesh.tangent.y, mesh.tangent.x)

            // Incandescent contact flame core right inside the grinding tooth nip.
            if intensity >= 0.18 {
                let haloR = 1.6 + 2.4 * intensity
                let coreR = 0.7 + 1.0 * intensity
                let haloColor = F.mix(F.rustBright, F.amber, intensity)
                out.circle(.disk(p, haloR), fill: haloColor.opacity((0.26 + 0.46 * intensity) * alpha))
                out.circle(.disk(p, coreR), fill: F.mix(F.amber, F.ivory, 0.45 + 0.45 * intensity).opacity((0.45 + 0.50 * intensity) * alpha))
            }

            // High-velocity directional metal sparks flying tangentially out of the tooth nip.
            let reach = (6.5 + 12.5 * intensity) * (runaway ? 1.15 : 1)
            let rate = max(0.45, pace) * (0.95 + 2.35 * intensity) * speedBoost
            for k in 0..<sparkCount {
                let spread = spreads[k]
                let a = baseAngle + spread
                let rawDir = SIMD2(cos(a), sin(a)) + SIMD2<Float>(0, 0.20)
                let len = simd_length(rawDir)
                let dir = len > 0.001 ? rawDir / len : mesh.tangent
                let travel = dir * (reach * (0.72 + 0.28 * Float((k + index) % 3) / 2))
                // flowPoint sweeps anchor - travel/2 -> anchor + travel/2, so anchoring at p + travel/2 spawns right at p.
                let anchor = Point2D(x: p.x + travel.x * 0.5, y: p.y + travel.y * 0.5)
                let tint: ColorRGBA = switch k % 3 {
                case 0: F.mix(F.amber, F.ivory, 0.50 + 0.40 * intensity)
                case 1: F.amber
                default: F.rustBright
                }
                let phase = (Float(index) * 0.23 + Float(k) * 0.19).truncatingRemainder(dividingBy: 1)
                let diameter = (0.75 + 0.65 * intensity) * (k == 0 ? 1.15 : 0.92)
                out.flowPoint(at: anchor, travel: travel, rate: rate * (0.85 + 0.3 * Float(k % 3) / 2),
                              phase: phase, color: tint.opacity((0.55 + 0.45 * intensity) * alpha),
                              diameter: diameter, trail: 0.22 + 0.16 * intensity)
            }

            // Additive ballistic flame & ember bursts on the primary hottest contacts.
            if index < emberBudget {
                let radius = 8.5 + 6.5 * intensity
                let box = Rect2D(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)
                let effect = GPUEffectDescriptor(
                    kind: .ember,
                    parameters: SIMD4(1.0, 1.0, 0, 0),
                    speed: (0.70 + 1.45 * intensity) * speedBoost,
                    phase: Float(index) * 0.31,
                    seed: mesh.seed,
                    secondaryColor: F.rustRed,
                    glow: 1.4 + 1.5 * intensity,
                    intensity: (0.35 + 1.15 * intensity) * alpha,
                    staticUnderReduceMotion: false
                )
                out.effect(effect, in: box, color: F.amber)
            }
        }
    }
}
