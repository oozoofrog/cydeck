import CydeckCore
import Foundation
import Swiftal
import simd

/// Real measured hardware load projection for Deus Ex Machina (`PanelAppearance.his`)
/// physical stress rendering (Acceleration, Heat, Friction, and Grounded Electricity).
/// Never fabricates missing sensors: unavailable values remain `0` or `nil`.
struct HistoryLoadSnapshot: Equatable, Sendable {
    let cpuLoad: Double        // 0...1
    let gpuLoad: Double        // 0...1
    let memoryLoad: Double     // 0...1
    let memoryPressure: HistoryWindow.Pressure?
    let diskLoad: Double       // 0...1
    let networkLoad: Double    // 0...1
    let powerWatts: Double     // watts (0 when unmeasured)
    let thermalHeat: Double    // 0...1
    let maxFanFraction: Double // 0...1
    let strainScore: Int       // 0...100
    let reduced: Bool
    let highContrast: Bool

    /// Normalized electrical draw on the main busbar (0...1, scaled against 90 W ceiling).
    var powerLoad: Double {
        powerWatts > 0 ? min(1, max(0, powerWatts / 90)) : 0
    }

    init(readings: CutawayReadings, strainScore: Int, options: DisplayOptions) {
        func fraction(_ id: MetricID) -> Double {
            guard let metric = readings.components[id], metric.available, let value = metric.fraction, value.isFinite else {
                return 0
            }
            return min(1, max(0, value))
        }
        cpuLoad = fraction(.cpu)
        gpuLoad = fraction(.gpu)
        memoryLoad = fraction(.memory)
        if let p = readings.instruments.pressure {
            if p >= 0.9 {
                memoryPressure = .critical
            } else if p >= 0.4 {
                memoryPressure = .warning
            } else {
                memoryPressure = .normal
            }
        } else {
            memoryPressure = nil
        }
        diskLoad = max(fraction(.disk), readings.diskThroughputActive ? 0.65 : 0)
        networkLoad = fraction(.network)
        let watts = readings.systemWatts ?? 0
        powerWatts = watts.isFinite && watts > 0 ? watts : 0
        thermalHeat = min(1, max(0, readings.thermalHeat))
        let maxFan = readings.fans.map(\.fraction).max() ?? readings.fanFraction ?? 0
        maxFanFraction = maxFan.isFinite ? min(1, max(0, maxFan)) : 0
        self.strainScore = min(100, max(0, strainScore))
        reduced = options.still
        highContrast = options.increaseContrast
    }

    init(panel state: SwiftalPanelState) {
        let base = Self(readings: state.readings, strainScore: state.data.strain.score, options: state.theme.options)
        cpuLoad = base.cpuLoad
        gpuLoad = base.gpuLoad
        memoryLoad = base.memoryLoad
        memoryPressure = state.data.screen.liveMemoryPressure ?? base.memoryPressure
        diskLoad = base.diskLoad
        networkLoad = base.networkLoad
        powerWatts = base.powerWatts
        thermalHeat = base.thermalHeat
        maxFanFraction = base.maxFanFraction
        strainScore = base.strainScore
        reduced = base.reduced
        highContrast = base.highContrast
    }
}

/// Pure Swiftal procedural renderer for Deus Ex Machina's 4-channel physical load:
/// 1) Mechanical Acceleration (centrifugal governor rings & flyball pins, zero `Canvas.rotating`)
/// 2) Heat (metallurgical temper plate glow + rising `flowPoint` convection/steam wisps)
/// 3) Friction (heated brass bearing collars + contact-tangent `flowPoint` abrasion micro-sparks)
/// 4) Grounded Electricity (copper commutator brush glow at busbars, Leyden insulator pulses at pins,
///    and telegraph spark-gap ticks at NET contact posts)
///
/// Strictly zero `.arc` lightning bolts and zero `Canvas.rotating` calls.
/// All `flowPoint` / `spinningPoint` rates freeze to `0` under `Reduce Motion` / stasis.
enum HistoryPhysicalLoad {
    // Metallurgical temper stops (cold cast-iron/verdigris -> warm brass -> bronze -> cherry-red -> amber-crimson).
    private static let coldIronVerdigris = RGB(hex: 0x3A5648)
    private static let coldContrast = RGB(hex: 0x4A7C59)
    private static let warmBrass = RGB(hex: 0xB08D57)
    private static let temperBronze = RGB(hex: 0xC86B2B)
    private static let cherryRed = RGB(hex: 0xB82E1E)
    private static let incandescentAmber = RGB(hex: 0xFF9E1B)
    private static let incandescentContrast = RGB(hex: 0xFFBF3B)

    /// Metallurgical temper curve:
    /// cold cast-iron/verdigris -> warm brass -> bronze temper -> cherry-red -> incandescent amber-crimson.
    static func temperColor(heat: Double, highContrast: Bool = false) -> ColorRGBA {
        let t = min(1, max(0, heat.isFinite ? heat : 0))
        let cold = highContrast ? coldContrast : coldIronVerdigris
        let hot = highContrast ? incandescentContrast : incandescentAmber
        let rgb: RGB
        if t < 0.25 {
            rgb = cold.toward(warmBrass, by: t / 0.25)
        } else if t < 0.50 {
            rgb = warmBrass.toward(temperBronze, by: (t - 0.25) / 0.25)
        } else if t < 0.75 {
            rgb = temperBronze.toward(cherryRed, by: (t - 0.50) / 0.25)
        } else {
            rgb = cherryRed.toward(hot, by: (t - 0.75) / 0.25)
        }
        return rgb.rgba
    }

    /// Blends measured component heat with a gentle load-driven thermal floor so hot silicon
    /// reacts visually even on Macs without per-die temperature sensors.
    static func effectiveHeat(sensorHeat: Double, load: Double) -> Double {
        let measured = min(1, max(0, sensorHeat.isFinite ? sensorHeat : 0))
        let clampedLoad = min(1, max(0, load.isFinite ? load : 0))
        let inferredWarmth = clampedLoad <= 0.45 ? 0 : min(0.72, (clampedLoad - 0.45) / 0.55 * 0.72)
        return max(measured, inferredWarmth)
    }

    /// Draws grounded 4-channel physical load on the Deus Ex hardware board (replacing generic lightning sparks).
    static func drawBoardLoad(
        _ out: inout PrimitiveEmitter,
        layout: MacAnatomyLayout,
        size: CGSize,
        readings: CutawayReadings,
        strainScore: Int,
        options: DisplayOptions
    ) {
        guard size.width > 8, size.height > 8 else { return }
        let snap = HistoryLoadSnapshot(readings: readings, strainScore: strainScore, options: options)
        let anchors = HistoryParts.boardAnchors(for: layout, in: size)
        let paceScale: Double = snap.reduced ? 0 : Double(max(0.25, LoadPace.rate(level: options.historyPace)))
        let alphaScale: Float = snap.highContrast ? 0.55 : 1.0

        drawAccelerationCues(&out, anchors: anchors, readings: readings, snap: snap,
                             paceScale: paceScale, alphaScale: alphaScale)
        drawHeatAndConvection(&out, anchors: anchors, readings: readings, snap: snap,
                              paceScale: paceScale, alphaScale: alphaScale)
        drawFrictionAndSparks(&out, anchors: anchors, size: size, readings: readings, snap: snap,
                              paceScale: paceScale, alphaScale: alphaScale)
        drawGroundedElectricity(&out, anchors: anchors, readings: readings, snap: snap,
                                paceScale: paceScale, alphaScale: alphaScale)
    }

    /// Compact grounded physical-load coupling node (temper ring + contact-tangent friction spark or telegraph pulse)
    /// for foreground strata controls, activity/memory/settings panels.
    static func drawNodeLoad(
        _ out: inout PrimitiveEmitter,
        at center: Point2D,
        radius: Float,
        kind: MetricID,
        load: Double,
        heat: Double,
        reduced: Bool
    ) {
        guard radius >= 3 else { return }
        let clampedLoad = min(1, max(0, load.isFinite ? load : 0))
        let effHeat = effectiveHeat(sensorHeat: heat, load: clampedLoad)
        let temper = temperColor(heat: effHeat)
        let d = radius * 2
        // Cast-iron micro-bezel + metallurgical temper collar.
        out.circle(Rect2D(x: center.x - radius - 0.8, y: center.y - radius - 0.8, width: d + 1.6, height: d + 1.6),
                   fill: HistoryFoundry.rivetShadow.opacity(0.85))
        out.circle(Rect2D(x: center.x - radius, y: center.y - radius, width: d, height: d),
                   fill: HistoryFoundry.sootCharcoal)
        out.circle(Rect2D(x: center.x - radius, y: center.y - radius, width: d, height: d),
                   fill: temper.opacity(Float(0.45 + 0.50 * max(clampedLoad, effHeat))),
                   ringWidth: max(1.0, radius * 0.22))
        // Inner brass contact post.
        let coreR = max(1.2, radius * 0.36)
        out.circle(Rect2D(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2),
                   fill: clampedLoad > 0.72 ? temper : HistoryFoundry.brass)

        guard clampedLoad > 0.12 else { return }
        let quantizedRate: Float = reduced ? 0 : GPUMotionClock.quantize(rate: 0.45 + clampedLoad * 1.15)
        switch kind {
        case .cpu, .gpu, .battery:
            // Grounded copper commutator bead orbiting strictly along the collar rim.
            out.spinningPoint(SIMD3(radius * 0.78, 0, 0), about: center, axis: SIMD3(0, 0, 1),
                              rate: -Double(quantizedRate), focalDistance: 240,
                              color: effHeat > 0.60 ? HistoryFoundry.amber : HistoryFoundry.brassBright,
                              diameter: max(1.2, radius * 0.26), glow: 0.9)
        case .memory, .disk:
            // Leyden glass-insulator axial pulse along the vertical contact seat.
            out.flowPoint(at: center, travel: SIMD2(0, -radius * 1.15), rate: quantizedRate * 0.8,
                          phase: 0.2, color: HistoryFoundry.steamBright,
                          diameter: max(1.2, radius * 0.25), trail: 0.14)
        case .network:
            // Telegraph spark-gap tick across horizontal copper binding posts.
            out.flowPoint(at: center, travel: SIMD2(radius * 1.4, 0), rate: quantizedRate * 1.1,
                          phase: 0.5, color: HistoryFoundry.amber,
                          diameter: max(1.2, radius * 0.24), trail: 0.12)
        }
    }

    // MARK: - Channel 1: Mechanical Acceleration (Centrifugal Governor Rings)

    private static func drawAccelerationCues(
        _ out: inout PrimitiveEmitter,
        anchors: HistoryBoardAnchors,
        readings: CutawayReadings,
        snap: HistoryLoadSnapshot,
        paceScale: Double,
        alphaScale: Float
    ) {
        // Centrifugal flyball indicators on CPU, GPU, and PWR/BAT packages.
        for id in [MetricID.cpu, .gpu, .battery] {
            guard let pkg = anchors.packages[id] else { continue }
            let load = id == .cpu ? snap.cpuLoad : (id == .gpu ? snap.gpuLoad : max(snap.powerLoad, Double(readings.components[.battery]?.fraction ?? 0)))
            guard load > 0.18 else { continue }
            let hub = pkg.commutatorCenter
            let baseR = min(8.5, Float(min(pkg.rect.width, pkg.rect.height)) * 0.20)
            // Radial expansion mirrors centrifugal governor weight spread under load.
            let spreadR = baseR * Float(0.72 + 0.52 * load)
            let temper = temperColor(heat: effectiveHeat(sensorHeat: readings.componentHeat(id), load: load),
                                     highContrast: snap.highContrast)
            out.circle(Rect2D(x: hub.x - spreadR, y: hub.y - spreadR, width: spreadR * 2, height: spreadR * 2),
                       fill: temper.opacity(Float(0.28 + 0.28 * load) * alphaScale), ringWidth: 0.75)

            // Twin opposing governor flyballs orbiting smoothly via GPU spinningPoint (never Canvas.rotating).
            let rawRate = (0.30 + load * 1.15) * paceScale
            let rate = snap.reduced ? 0 : Double(GPUMotionClock.quantize(rate: rawRate))
            let ballColor = load > 0.78 ? HistoryFoundry.amber : HistoryFoundry.brassBright
            for side: Float in [-1, 1] {
                out.spinningPoint(SIMD3(spreadR * side, 0, 0), about: hub, axis: SIMD3(0, 0, 1),
                                  rate: -rate, focalDistance: 280,
                                  color: ballColor.opacity(Float(0.70 + 0.28 * load) * alphaScale),
                                  diameter: max(1.3, 1.8 + Float(load) * 0.8), glow: 0.65 * alphaScale)
            }
        }

        // Fan hub centrifugal speed collars (strictly negative rate to match counterclockwise fan blades).
        for (i, fan) in anchors.fans.enumerated() {
            guard let reading = readings.fanReading(at: i), reading.rpm > 0 else { continue }
            let frac = min(1, max(0, reading.fraction))
            let hubR = Float(min(fan.rect.width, fan.rect.height)) * 0.19
            let temper = temperColor(heat: max(snap.thermalHeat * 0.6, frac * 0.55), highContrast: snap.highContrast)
            out.circle(Rect2D(x: fan.center.x - hubR, y: fan.center.y - hubR, width: hubR * 2, height: hubR * 2),
                       fill: temper.opacity(Float(0.32 + 0.34 * frac) * alphaScale), ringWidth: 0.9)
            let rate = snap.reduced ? 0 : readings.rotorRate(at: i) * paceScale
            out.spinningPoint(SIMD3(hubR * 0.88, 0, 0), about: fan.center, axis: SIMD3(0, 0, 1),
                              rate: rate, focalDistance: 320,
                              color: (frac > 0.72 ? HistoryFoundry.amber : HistoryFoundry.brassBright).opacity(0.82 * alphaScale),
                              diameter: 1.5, glow: 0.55 * alphaScale)
        }
    }

    // MARK: - Channel 2: Heat (Metallurgical Temper Glow + Convection Wisps)

    private static func drawHeatAndConvection(
        _ out: inout PrimitiveEmitter,
        anchors: HistoryBoardAnchors,
        readings: CutawayReadings,
        snap: HistoryLoadSnapshot,
        paceScale: Double,
        alphaScale: Float
    ) {
        let packageLoads: [(MetricID, Double)] = [
            (.cpu, snap.cpuLoad),
            (.gpu, snap.gpuLoad),
            (.disk, snap.diskLoad),
            (.battery, max(snap.powerLoad, snap.strainScore > 70 ? 0.55 : 0))
        ]
        for (id, load) in packageLoads {
            guard let pkg = anchors.packages[id] else { continue }
            let heat = effectiveHeat(sensorHeat: readings.componentHeat(id), load: load)
            guard heat > 0.18 else { continue }
            let temper = temperColor(heat: heat, highContrast: snap.highContrast)
            // Outer temper collar sits outside the dark plate border so foreground text stays >= 4.5:1.
            let collar = Rect2D(pkg.rect).expanded(snap.highContrast ? 1.0 : 1.6)
            out.chamferRect(collar, cut: 3.6, fill: .clear,
                            border: temper.opacity(Float(0.32 + 0.58 * heat) * alphaScale),
                            borderWidth: Float(0.8 + heat * 1.15))

            // Rising convection / steam wisps from top exhaust vents on hot packages.
            if heat > 0.42 {
                let wispCount = heat > 0.76 ? 4 : 2
                let rise = Float(14 + heat * 16)
                let wispColor = heat > 0.72
                    ? temperColor(heat: min(1, heat + 0.14), highContrast: snap.highContrast)
                    : HistoryFoundry.ivory
                let baseRate = (0.38 + heat * 0.42) * paceScale
                let rate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: baseRate)
                for i in 0..<wispCount {
                    let spread = Float(i) - Float(wispCount - 1) / 2
                    let vent = Point2D(x: pkg.exhaustVent.x + spread * Float(min(18, pkg.rect.width * 0.24)),
                                       y: pkg.exhaustVent.y - 1.5)
                    let sway = spread * 2.6
                    out.flowPoint(at: vent,
                                  travel: SIMD2(sway, -rise),
                                  rate: rate,
                                  phase: Float(i) * 0.27,
                                  color: wispColor.opacity(Float(0.42 + 0.36 * heat) * alphaScale),
                                  diameter: Float(2.1 + heat * 1.4),
                                  trail: 0.28)
                }
            }
        }

        // Exhaust steam plumes from cooling fan shrouds when thermal heat or fan RPM climbs.
        for (i, fan) in anchors.fans.enumerated() {
            let frac = readings.fanReading(at: i)?.fraction ?? 0
            let plumeHeat = max(snap.thermalHeat, frac * 0.85)
            guard plumeHeat > 0.48 else { continue }
            let rate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: (0.45 + plumeHeat * 0.50) * paceScale)
            let vent = Point2D(x: fan.center.x, y: Float(fan.rect.minY) + 1.5)
            let steam = plumeHeat > 0.78 ? HistoryFoundry.amber : HistoryFoundry.parchment
            for side: Float in [-1, 0, 1] {
                out.flowPoint(at: Point2D(x: vent.x + side * 7, y: vent.y),
                              travel: SIMD2(side * 5.0, -(12 + Float(plumeHeat) * 10)),
                              rate: rate,
                              phase: (side + 1.0) * 0.31 + 0.12,
                              color: steam.opacity(Float(0.38 + 0.34 * plumeHeat) * alphaScale),
                              diameter: 2.3 + Float(plumeHeat) * 0.8,
                              trail: 0.28)
            }
        }
    }

    // MARK: - Channel 3: Friction (Heated Bearing Collars + Tangential Abrasion Micro-Sparks)

    private static func drawFrictionAndSparks(
        _ out: inout PrimitiveEmitter,
        anchors: HistoryBoardAnchors,
        size: CGSize,
        readings: CutawayReadings,
        snap: HistoryLoadSnapshot,
        paceScale: Double,
        alphaScale: Float
    ) {
        let mechanicalLoad = max(snap.cpuLoad, snap.gpuLoad, Double(snap.strainScore) / 100)
        // Real meshing gear pitch-points derived directly from `HistoryGearTrain.plan`.
        if mechanicalLoad > 0.52 {
            let contacts = gearPitchPoints(in: size, limit: 6)
            let intensity = min(1, (mechanicalLoad - 0.52) / 0.48)
            let heatColor = temperColor(heat: max(snap.thermalHeat, 0.45 + intensity * 0.50),
                                        highContrast: snap.highContrast)
            let rate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: (0.9 + intensity * 1.4) * paceScale)
            for (idx, contact) in contacts.enumerated() {
                // Heated brass contact collar right at the meshing tooth pitch point.
                let cr: Float = 2.8 + Float(intensity) * 1.8
                out.circle(Rect2D(x: contact.point.x - cr, y: contact.point.y - cr, width: cr * 2, height: cr * 2),
                           fill: heatColor.opacity(Float(0.38 + 0.42 * intensity) * alphaScale))
                // Tangential abrasion micro-sparks strictly along the gear tooth tangent vector.
                let len = Float(10 + intensity * 12)
                let sparkColor = intensity > 0.50 ? HistoryFoundry.ivory : HistoryFoundry.amber
                out.flowPoint(at: contact.point,
                              travel: contact.tangent * len,
                              rate: rate,
                              phase: Float(idx) * 0.19,
                              color: sparkColor.opacity(Float(0.76 + 0.22 * intensity) * alphaScale),
                              diameter: 1.85 + Float(intensity) * 0.75,
                              trail: 0.24)
            }
        }

        // Fan journal bearing collar heat + twin tangential abrasion sparks at near-max RPM.
        for (i, fan) in anchors.fans.enumerated() {
            guard let reading = readings.fanReading(at: i), reading.rpm > 0, reading.fraction > 0.65 else { continue }
            let stress = min(1, (reading.fraction - 0.65) / 0.35)
            let hubR = Float(min(fan.rect.width, fan.rect.height)) * 0.21
            let collarColor = temperColor(heat: 0.55 + stress * 0.40, highContrast: snap.highContrast)
            out.circle(Rect2D(x: fan.center.x - hubR - 1, y: fan.center.y - hubR - 1,
                              width: (hubR + 1) * 2, height: (hubR + 1) * 2),
                       fill: collarColor.opacity(Float(0.25 + 0.32 * stress) * alphaScale), ringWidth: 1.1)
            let rate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: (1.0 + stress * 1.1) * paceScale)
            for dir: Float in [-1, 1] {
                let rim = Point2D(x: fan.center.x, y: fan.center.y + dir * hubR)
                // Counterclockwise fan tangent at top/bottom of hub: top moves left (-X), bottom moves right (+X).
                let tangent = SIMD2<Float>(dir, 0)
                out.flowPoint(at: rim,
                              travel: tangent * Float(8 + stress * 6),
                              rate: rate,
                              phase: dir < 0 ? 0.1 : 0.6,
                              color: HistoryFoundry.amber.opacity(Float(0.52 + 0.40 * stress) * alphaScale),
                              diameter: 1.3,
                              trail: 0.14)
            }
        }
    }

    // MARK: - Channel 4: Grounded Electricity (Commutator Brushes, Leyden Insulators, Telegraph Spark-Gap)

    private static func drawGroundedElectricity(
        _ out: inout PrimitiveEmitter,
        anchors: HistoryBoardAnchors,
        readings: CutawayReadings,
        snap: HistoryLoadSnapshot,
        paceScale: Double,
        alphaScale: Float
    ) {
        // 4A. Copper commutator brush glow strictly at PWR, CPU, and GPU busbar terminal lugs.
        let busLoadPairs: [(MetricID, Double)] = [
            (.battery, max(snap.powerLoad, snap.strainScore >= 60 ? 0.45 : 0)),
            (.cpu, max(snap.cpuLoad, snap.powerLoad * 0.6)),
            (.gpu, snap.gpuLoad)
        ]
        for (id, load) in busLoadPairs {
            guard let pkg = anchors.packages[id], load > 0.25 else { continue }
            let intensity = min(1, (load - 0.25) / 0.75)
            let brushColor = intensity > 0.68 ? HistoryFoundry.amber : HistoryFoundry.copper
            let rate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: (0.75 + intensity * 1.35) * paceScale)
            for (idx, lug) in pkg.busTerminals.enumerated() {
                // Grounded copper terminal shoe glow.
                let r: Float = 2.4 + Float(intensity) * 1.4
                out.circle(Rect2D(x: lug.x - r, y: lug.y - r, width: r * 2, height: r * 2),
                           fill: brushColor.opacity(Float(0.45 + 0.45 * intensity) * alphaScale))
                // Tight localized seam pulse along the commutator brush contact edge (never chassis-spanning bolts).
                out.flowPoint(at: lug,
                              travel: SIMD2(idx == 0 ? 6.5 : -6.5, 0),
                              rate: rate,
                              phase: Float(idx) * 0.5,
                              color: HistoryFoundry.ivory.opacity(Float(0.62 + 0.36 * intensity) * alphaScale),
                              diameter: 1.65 + Float(intensity) * 0.55,
                              trail: 0.20)
            }
        }

        // 4B. Leyden glass-insulator pulses traveling strictly along MEM↔CPU and CPU↔DISK bus pins.
        let memActive = snap.memoryPressure == .warning || snap.memoryPressure == .critical || snap.memoryLoad > 0.72
        let memRate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: (snap.memoryPressure == .critical ? 1.55 : 0.85) * paceScale)
        if memActive {
            let color: ColorRGBA = snap.memoryPressure == .critical ? HistoryFoundry.rustBright
                : (snap.memoryPressure == .warning ? HistoryFoundry.amber : HistoryFoundry.steamBright)
            for (idx, pin) in anchors.leftPins.enumerated() where idx.isMultiple(of: 2) {
                let start = Point2D(x: Float(pin.minX), y: Float(pin.midY))
                out.flowPoint(at: start,
                              travel: SIMD2(Float(pin.width), 0),
                              rate: memRate,
                              phase: Float(idx) * 0.13,
                              color: color.opacity(0.75 * alphaScale),
                              diameter: 1.4,
                              trail: 0.18)
            }
        }
        if snap.diskLoad > 0.35 || readings.diskThroughputActive {
            let diskRate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: (0.7 + snap.diskLoad * 1.1) * paceScale)
            for (idx, pin) in anchors.rightPins.enumerated() where idx.isMultiple(of: 2) {
                let start = Point2D(x: Float(pin.maxX), y: Float(pin.midY))
                out.flowPoint(at: start,
                              travel: SIMD2(-Float(pin.width), 0),
                              rate: diskRate,
                              phase: Float(idx) * 0.17,
                              color: HistoryFoundry.verdigrisBright.opacity(0.72 * alphaScale),
                              diameter: 1.35,
                              trail: 0.18)
            }
        }

        // 4C. Telegraph spark-gap ticks strictly between the NET package's copper binding posts.
        if let net = anchors.packages[.network], snap.networkLoad > 0.05 {
            let posts = net.busTerminals
            guard posts.count >= 2 else { return }
            let a = posts[0], b = posts[1]
            let dx = b.x - a.x
            let gapMid = Point2D(x: (a.x + b.x) / 2, y: a.y)
            let intensity = min(1, snap.networkLoad)
            // Small stationary brass contact studs.
            for post in posts {
                out.circle(Rect2D(x: post.x - 1.6, y: post.y - 1.6, width: 3.2, height: 3.2),
                           fill: HistoryFoundry.copper.opacity(0.9 * alphaScale))
            }
            let rate: Float = snap.reduced ? 0 : GPUMotionClock.quantize(rate: (0.85 + intensity * 1.75) * paceScale)
            out.flowPoint(at: Point2D(x: gapMid.x - dx * 0.35, y: gapMid.y),
                          travel: SIMD2(dx * 0.7, 0),
                          rate: rate,
                          phase: 0.25,
                          color: HistoryFoundry.steamBright.opacity(Float(0.55 + 0.40 * intensity) * alphaScale),
                          diameter: 1.35 + Float(intensity) * 0.4,
                          trail: 0.12)
        }
    }

    // MARK: - Meshing Gear Pitch-Point Solver

    private struct PitchContact {
        let point: Point2D
        let tangent: SIMD2<Float>
        let wheelRadius: Float
    }

    private static func gearPitchPoints(in size: CGSize, limit: Int) -> [PitchContact] {
        let s = Size2D(width: Float(size.width), height: Float(size.height))
        let unit = HistoryGearTrain.unit(in: s)
        let center = SIMD2<Float>(s.width / 2, s.height / 2)
        let wheels = HistoryGearTrain.plan.wheels
        let byID = Dictionary(uniqueKeysWithValues: wheels.map { ($0.id, $0) })
        var contacts: [PitchContact] = []
        contacts.reserveCapacity(min(limit, wheels.count))
        for wheel in wheels {
            guard let parentID = wheel.parent, let parent = byID[parentID] else { continue }
            let delta = wheel.center - parent.center
            let dist = simd_length(delta)
            guard dist > 0.001 else { continue }
            let dir = delta / dist
            let pitch = center + unit * (parent.center + dir * Float(parent.teeth))
            guard pitch.x > 6, pitch.x < s.width - 6, pitch.y > 6, pitch.y < s.height - 6 else { continue }
            // Contact tangent follows the driver wheel's surface velocity vector at the pitch point.
            let tangent = SIMD2<Float>(-dir.y, dir.x) * parent.direction
            contacts.append(PitchContact(point: Point2D(x: pitch.x, y: pitch.y),
                                         tangent: tangent,
                                         wheelRadius: Float(parent.teeth) * unit))
            if contacts.count >= limit { break }
        }
        return contacts
    }
}
