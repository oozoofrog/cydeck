import CydeckCore
import Foundation
import Swiftal
import simd

/// Real measured hardware load projection for Deus Ex Machina (`PanelAppearance.dem`)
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

    var powerLoad: Double { HistoryPhysicalLoad.powerFraction(powerWatts) }
    var alpha: Float { highContrast ? 0.55 : 1 }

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
        diskLoad = fraction(.disk)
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

    static func drawBoardLoad(_ out: inout PrimitiveEmitter, layout: MacAnatomyLayout, size: CGSize,
                              readings: CutawayReadings, strainScore: Int, options: DisplayOptions) {
        drawBoardCavityLoad(&out, layout: layout, size: size, readings: readings, strainScore: strainScore, options: options)
        drawBoardSurfaceLoad(&out, layout: layout, size: size, readings: readings, strainScore: strainScore, options: options)
    }

    static func drawBoardCavityLoad(_ out: inout PrimitiveEmitter, layout: MacAnatomyLayout, size: CGSize,
                                    readings: CutawayReadings, strainScore: Int, options: DisplayOptions) {
        guard size.width > 40, size.height > 40 else { return }
        let snap = HistoryLoadSnapshot(readings: readings, strainScore: strainScore, options: options)
        let anchors = HistoryParts.boardAnchors(for: layout, in: size)
        let pace = snap.reduced ? 0 : LoadPace.rate(level: options.historyPace)
        for (id, load) in [(MetricID.cpu, snap.cpuLoad), (.gpu, snap.gpuLoad), (.disk, snap.diskLoad),
                           (.memory, snap.memoryLoad), (.network, snap.networkLoad), (.battery, snap.powerLoad)] {
            guard let pkg = anchors.packages[id] else { continue }
            let heat = effectiveHeat(sensorHeat: readings.componentHeat(id), load: load)
            guard heat > 0 else { continue }
            let tint = temperColor(heat: heat, highContrast: snap.highContrast)
            for halo: Float in [2.8, 4.2] {
                out.chamferRect(Rect2D(pkg.rect).expanded(halo), cut: 5, fill: .clear,
                                border: tint.opacity(Float(heat) * snap.alpha * (halo < 3 ? 0.74 : 0.26)),
                                borderWidth: 1.5)
            }
            if id == .cpu || id == .gpu || id == .disk {
                vent(&out, at: pkg.exhaustVent, heat: heat, valve: id == .cpu, pace: pace, alpha: snap.alpha)
            }
        }
        for (index, fan) in anchors.fans.enumerated() where readings.fans.indices.contains(index) {
            let radius = Float(min(fan.rect.width, fan.rect.height)) / 2
            let heat = max(snap.thermalHeat, readings.fans[index].fraction)
            ring(&out, fan.center, radius + 1.5, temperColor(heat: heat).opacity(snap.alpha * Float(heat)), 1.4)
            vent(&out, at: .init(x: fan.center.x, y: fan.center.y - radius), heat: heat,
                 valve: true, pace: pace, alpha: snap.alpha)
        }
        let pressure: Double = snap.memoryPressure == .critical ? 1 : snap.memoryPressure == .warning ? 0.75 : 0
        let memory = snap.memoryLoad + pressure * (1 - snap.memoryLoad)
        let pinColor = pressure == 1 ? F.rustBright : pressure > 0 ? F.amber : F.steamBright
        pins(&out, anchors.leftPins, load: memory, color: pinColor, direction: 1, pace: pace, alpha: snap.alpha)
        pins(&out, anchors.rightPins, load: snap.diskLoad, color: F.verdigrisBright, direction: -1,
             pace: pace, alpha: snap.alpha)
    }

    static func drawBoardSurfaceLoad(_ out: inout PrimitiveEmitter, layout: MacAnatomyLayout, size: CGSize,
                                     readings: CutawayReadings, strainScore: Int, options: DisplayOptions,
                                     rotors: [GPURotor] = []) {
        guard size.width > 40, size.height > 40 else { return }
        let snap = HistoryLoadSnapshot(readings: readings, strainScore: strainScore, options: options)
        let anchors = HistoryParts.boardAnchors(for: layout, in: size)
        let pace = snap.reduced ? 0 : LoadPace.rate(level: options.historyPace)
        let drive = max(snap.cpuLoad, snap.gpuLoad)
        governor(&out, size: size, anchors: anchors, load: drive, pace: pace, alpha: snap.alpha,
                 rotor: rotors.first)
        for (i, fan) in anchors.fans.enumerated() where readings.fans.indices.contains(i) {
            let reading = readings.fans[i]
            guard reading.rpm > 0 else { continue }
            let d = Float(min(fan.rect.width, fan.rect.height)) - 4
            // The large RPM dial is at most 36 pt. Narrow banks print on rails above and below.
            let radius = d >= 37 ? min(18, max(15, d * 0.31)) + 2 : max(2, d * 0.27)
            guard d >= 10, d >= 37 || radius + 2 < Float(fan.rect.height)/2 - 20 else { continue }
            let stress = Float(reading.fraction)
            ring(&out, fan.center, radius, F.amberWarm.opacity((0.32 + stress * 0.6) * snap.alpha), 0.85)
            if stress >= 0.25 {
                // Top moves left, bottom moves right. Keep both tangent glints beyond the RPM dial.
                for side: Float in [-1, 1] {
                    let rim = Point2D(x: fan.center.x, y: fan.center.y + radius * side)
                    out.flowPoint(at: rim, travel: SIMD2(side * min(radius, 4 + 6*stress), 0),
                                  rate: pace * (0.7 + 1.6*stress), phase: side < 0 ? 0.1 : 0.6,
                                  color: F.amber.opacity(stress * snap.alpha), diameter: 1.1 + 0.5*stress, trail: 0.16)
                }
            }
            let phase = rotors.indices.contains(i) ? rotors[i].phase : 0
            out.spinningPoint(SIMD3(radius, 0, 0), about: fan.center, axis: SIMD3(0, 0, 1),
                              rate: snap.reduced ? 0 : readings.rotorRate(at: i), phase: phase, focalDistance: 280,
                              color: F.ivory.opacity(snap.alpha), diameter: 1.2 + stress * 0.6, glow: 0.35)
        }
        drawGearFriction(&out, plan: HistoryGearTrain.plan, size: size, occupied: anchors.occupied,
                         load: drive, pace: pace, alpha: snap.alpha)
        contacts(&out, anchors: anchors, snap: snap, pace: pace, hasBattery: readings.hasBattery)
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

        guard clampedLoad > 0 else { return }
        let alpha: Float = HistoryRenderMode.increaseContrast ? 0.55 : 1
        let quantizedRate: Float = reduced ? 0 : GPUMotionClock.quantize(rate: 0.45 + clampedLoad * 1.15)
        switch kind {
        case .cpu, .gpu, .battery:
            // Grounded copper commutator bead orbiting strictly along the collar rim.
            out.spinningPoint(SIMD3(radius * 0.78, 0, 0), about: center, axis: SIMD3(0, 0, 1),
                              rate: -Double(quantizedRate), focalDistance: 240,
                              color: (effHeat > 0.60 ? F.amber : F.brassBright).opacity(alpha),
                              diameter: max(1.2, radius * 0.26), glow: 0.9 * alpha)
        case .memory, .disk:
            // Leyden glass-insulator axial pulse along the vertical contact seat.
            out.flowPoint(at: center, travel: SIMD2(0, -radius * 1.15), rate: quantizedRate * 0.8,
                          phase: 0.2, color: F.steamBright.opacity(alpha),
                          diameter: max(1.2, radius * 0.25), trail: 0.14)
        case .network:
            // Telegraph spark-gap tick across horizontal copper binding posts.
            out.flowPoint(at: center, travel: SIMD2(radius * 1.4, 0), rate: quantizedRate * 1.1,
                          phase: 0.5, color: F.amber.opacity(alpha),
                          diameter: max(1.2, radius * 0.24), trail: 0.12)
        }
    }

    private static func ring(_ out: inout PrimitiveEmitter, _ c: Point2D, _ r: Float,
                             _ color: ColorRGBA, _ width: Float) {
        out.circle(.init(x: c.x - r, y: c.y - r, width: 2*r, height: 2*r), fill: color, ringWidth: width)
    }

    // Fit the entire orbit above the P meter, beside the first governor on the upper shaft.
    private static func governor(_ out: inout PrimitiveEmitter, size: CGSize, anchors: HistoryBoardAnchors,
                                 load: Double, pace: Float, alpha: Float, rotor: GPURotor?) {
        guard load > 0 else { return }
        let x = Float(size.width) * 0.22
        let occupied = anchors.occupied
        let hub = [Float(15), 11, 7].map { Point2D(x: x, y: $0) }.first { p in
            let r = CGFloat(min(9, p.y))
            let orbit = CGRect(x: CGFloat(x) - r, y: CGFloat(p.y) - r, width: 2*r, height: 2*r)
            return !occupied.contains(where: orbit.intersects)
        }
        guard let hub else { return }
        let spreadR = (2.8 + 4.1 * Float(load)) * min(1, hub.y/9)
        // Gear the governor to a running fan at 2:1, including its phase rebasing at sample changes.
        let shaft = rotor.flatMap { $0.rate < 0 ? $0 : nil }
        let rate = pace == 0 ? 0 : shaft.map { 2 * Double($0.rate) } ?? -Double(pace) * (0.48 + 1.32 * load)
        let phase = 2 * (shaft?.phase ?? 0)
        ring(&out, hub, spreadR, F.brass.opacity(0.62 * alpha), 0.65)
        F.rivet(&out, at: hub, radius: 1.65, cap: F.copper)
        for sign: Float in [-1, 1] {
            for i in 1...4 {
                let ball = i == 4
                out.spinningPoint(SIMD3(sign * spreadR * Float(i)/4, 0, 0), about: hub, axis: SIMD3(0, 0, 1),
                                  rate: rate, phase: phase, focalDistance: 280, color: (ball ? F.brassBright : F.brass).opacity(alpha),
                                  diameter: ball ? 2.8 : 1.1, glow: ball ? 0.4 * alpha : 0)
            }
        }
    }

    private static func vent(_ out: inout PrimitiveEmitter, at seat: Point2D, heat: Double,
                             valve: Bool, pace: Float, alpha: Float) {
        let h = Float(heat)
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
            let rise = (6 + 13*h) * (1 - abs(strand) * 0.2)
            out.flowPoint(at: .init(x: seat.x + strand * 4, y: y - rise/2), travel: SIMD2(strand * 4, -rise),
                          rate: pace * (0.38 + 0.96*h), phase: 0.38 + 0.31*strand,
                          color: steam.opacity((0.14 + 0.68*h) * alpha), diameter: 1.1 + h, trail: 0.32)
        }
    }

    private static func pins(_ out: inout PrimitiveEmitter, _ pins: [CGRect], load: Double, color: ColorRGBA,
                             direction: Float, pace: Float, alpha: Float) {
        guard load >= 0.25 else { return }
        let intensity = Float(load)
        for (i, pin) in pins.enumerated() where i.isMultiple(of: 2) {
            let c = Point2D(x: Float(pin.midX), y: Float(pin.midY))
            ring(&out, c, 1.9, color.opacity(0.58 * alpha), 0.6)
            out.flowPoint(at: c, travel: SIMD2(direction * Float(pin.width) * 0.58, 0),
                          rate: pace * (0.42 + 1.4 * intensity), phase: Float(i) * 0.13,
                          color: color.opacity((0.26 + 0.72 * intensity) * alpha), diameter: 1.5, trail: 0.16)
        }
    }

    static func drawGearFriction(_ out: inout PrimitiveEmitter, plan: HistoryWorksPlan, size: CGSize,
                                 occupied: [CGRect], load: Double, pace: Float, alpha: Float) {
        guard load >= 0.28 else { return }
        let stress = Float(min(1, (load - 0.28) / 0.70))
        let board = Size2D(width: Float(size.width), height: Float(size.height))
        let unit = HistoryGearTrain.unit(in: board)
        let center = SIMD2(board.width, board.height) * 0.5
        let bounds = CGRect(origin: .zero, size: size)
        let byID = Dictionary(uniqueKeysWithValues: plan.wheels.map { ($0.id, $0) })
        for (i, wheel) in plan.wheels.enumerated() {
            guard let id = wheel.parent, let parent = byID[id] else { continue }
            let axis = simd_normalize(wheel.center - parent.center)
            let tangent = SIMD2(-axis.y, axis.x) * parent.direction
            let p = center + (parent.center + axis * Float(parent.teeth)) * unit
            let c = Point2D(x: p.x, y: p.y)
            // Test the full swept envelope at peak diameter, including the 22% trail.
            // Shorten strokes in tight gaps without moving their tooth contact.
            guard let length = [Float(13), 8, 4].first(where: { length in
                let dx = CGFloat(max(2, abs(tangent.x) * length * 0.72 + 0.9))
                let dy = CGFloat(max(2, abs(tangent.y) * length * 0.72 + 0.9))
                let sweep = CGRect(x: CGFloat(p.x) - dx, y: CGFloat(p.y) - dy, width: dx*2, height: dy*2)
                return bounds.contains(sweep) && !occupied.contains(where: sweep.intersects)
            }) else { continue }
            ring(&out, c, 2, F.copper.opacity((0.5 + 0.46 * stress) * alpha), 1.4)
            for k in 0...2 {
                let strength = min(1, max(0, 0.45 + 2.55 * stress - Float(k)))
                guard strength > 0 else { continue }
                out.flowPoint(at: c, travel: tangent * length,
                              rate: pace * (0.9 + 2.3 * stress), phase: Float(i) * 0.17 + Float(k) / 3,
                              color: (k == 0 ? F.ivory : F.amber).opacity(alpha * strength),
                              diameter: 1.1 + stress * 0.6, trail: 0.22)
            }
        }
    }

    private static func contacts(_ out: inout PrimitiveEmitter, anchors: HistoryBoardAnchors,
                                 snap: HistoryLoadSnapshot, pace: Float, hasBattery: Bool) {
        let alpha = snap.alpha
        for (id, load) in [(MetricID.cpu, snap.cpuLoad), (.gpu, snap.gpuLoad), (.battery, snap.powerLoad)] {
            guard let pkg = anchors.packages[id], load >= 0.15 else { continue }
            let intensity = Float(load)
            let tip = RGB(hex: 0xDD983E).toward(RGB(hex: 0xDAF7FF), by: min(1, load / 0.85)).rgba
            for (i, lug) in pkg.busTerminals.enumerated() {
                let shoe = Rect2D(x: lug.x - 3.5, y: lug.y - 1.8, width: 7, height: 3.6)
                out.chamferRect(shoe, cut: 1, fill: F.copper.opacity(alpha),
                                border: F.amber.opacity(alpha * intensity), borderWidth: 0.8)
                out.flowPoint(at: lug, travel: SIMD2(i == 0 ? 4 : -4, 0),
                              rate: pace * (0.72 + intensity * 2.1), phase: Float(i) * 0.5,
                              color: tip.opacity((0.4 + 0.6 * intensity) * alpha), diameter: 1.1 + intensity * 0.6,
                              trail: 0.15)
            }
        }
        if !hasBattery, let power = anchors.packages[.battery], power.rect.width >= 52, snap.powerWatts > 0 {
            // Wind the lower resistor around the existing outboard shaft. The pressure
            // bellows behind it remain visible below the filament.
            let c = Point2D(x: Float(power.rect.maxX) - 25, y: Float(power.rect.maxY) + 3.5)
            let t = min(1, max(0, (snap.powerWatts - 15) / 80))
            let filament = RGB(hex: 0xB7551C).toward(RGB(hex: 0xFFF2BD), by: t).rgba
            for j in -5...5 {
                let x = c.x + Float(j) * 2.4
                out.line(from: .init(x: x - 1, y: c.y + 2.5), to: .init(x: x + 1, y: c.y - 2.5),
                         color: F.copper.opacity(alpha), width: 1.35, glow: 0)
            }
            out.line(from: .init(x: c.x - 15, y: c.y), to: .init(x: c.x + 15, y: c.y),
                     color: filament.opacity(alpha * Float(0.45 + 0.55*t)), width: 1.25, glow: Float(t) * 1.6 * alpha)
        }
        guard let net = anchors.packages[.network], snap.networkLoad > 0.02 else { return }
        let a = net.busTerminals[0], b = net.busTerminals[1]
        for post in net.busTerminals {
            ring(&out, post, 1.7, F.copper.opacity(alpha), 1.4)
        }
        let intensity = Float(snap.networkLoad)
        out.flowPoint(at: .init(x: (a.x + b.x)/2, y: a.y), travel: SIMD2((b.x - a.x) * 0.72, 0),
                      rate: pace * (0.85 + intensity * 1.75), phase: 0.25,
                      color: F.steamBright.opacity((0.55 + 0.4 * intensity) * alpha), diameter: 1.4, trail: 0.12)
    }
}
