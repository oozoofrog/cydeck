import Foundation
import Swiftal

/// Turns the parts of a core movement that a constant GPU rotation cannot: the beat of the escapement, the change of
/// a reading and the run at `100 %`. Every motion is one GPU flight, declared when a scene is published. It uses no
/// layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryMovementDrive: @unchecked Sendable {
    static let prefix = "history.core."
    static let run = ".run"
    /// Layer around a number ring. It holds the ring back while a runaway gathers speed.
    static func start(_ name: String, _ part: HistoryMovement.Part) -> String { "history.start." + part.rawValue + "." + name }
    /// Seconds per full swing of the balance. A balance keeps its beat at every load.
    static let beat: Float = 0.75
    /// The layer turns the balance forward by this many turns per beat, eased, while the balance turns back at a
    /// constant speed. Whole turns make the repeat seamless, and what remains is a swing of about 104° to each side.
    static let balanceTurns: Float = 3
    static let turnDuration: Float = 0.42
    /// Maximum units numeral steps per second during a multi-decade mechanical carry (2.4 rev/s < 3.0 rev/s Nyquist at 60 fps).
    static let maxUnitsStepsPerSecond: Float = 24
    static let catchDuration: Float = 0.8
    private static let liftDuration: Float = 0.28

    private struct Core {
        var value: Int?
        var runs = false
        var beats = false
        /// Pivots of the layers. A new fan count moves them, and Swiftal then drops their flights.
        var pivots: [HistoryMovement.Part: SIMD3<Float>] = [:]
        var flights: [HistoryMovement.Part: SpatialTransition] = [:]
        /// Flights of the layers around the rings.
        var starts: [HistoryMovement.Part: SpatialTransition] = [:]
    }

    private var cores: [String: Core] = [:]
    /// Start of a beat. Both cores and the next surface of the panel keep it.
    private var epoch: Double?
    /// Angles of runaway rings saved when the panel was covered (`ANI-008`).
    private var heldRunaways: [String: [HistoryMovement.Part: Float]]

    init(epoch: Double? = nil, runaways: [String: [HistoryMovement.Part: Float]] = [:]) {
        self.epoch = epoch
        self.heldRunaways = runaways
    }

    /// Empty pre-panel scenes emit no layers, primitives or text. Keep saved runaway angles until real content arrives.
    static func hasContent(_ scene: RenderScene) -> Bool {
        !scene.spatialLayers.isEmpty || !scene.primitives.isEmpty || !scene.textRuns.isEmpty
    }

    /// Analytical inverse of cubic smoothstep `3t^2 - 2t^3` so the tens carry starts at the exact instant
    /// the easeInOut units disc crosses `9 <-> 0` and disengages when the crossing finishes.
    static func inverseSmoothstep(_ progress: Float) -> Float {
        let clamped = max(0, min(1, progress))
        return 0.5 - sin(asin(max(-1, min(1, 1 - 2 * clamped))) / 3)
    }

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        var changes: [SpatialTransition] = []
        let hasContent = Self.hasContent(scene)
        for name in ["P", "E"] {
            var layers: [HistoryMovement.Part: (id: String, rest: Transform3D)] = [:]
            var runs = false
            for part in HistoryMovement.Part.allCases {
                let key = Self.prefix + name + "." + part.rawValue
                guard let layer = scene.spatialLayers.first(where: { $0.id == key || $0.id == key + Self.run }) else { continue }
                layers[part] = (layer.id, layer.declared)
                runs = layer.id.hasSuffix(Self.run)
            }
            guard layers.count == HistoryMovement.Part.allCases.count, let units = layers[.units], let tens = layers[.tens] else {
                // CYDECK or a locked movement: the next one starts from its own reading.
                // A blank pre-panel scene on a fresh surface keeps saved runaway angles until real content arrives.
                if hasContent { heldRunaways.removeValue(forKey: name) }
                if let gone = cores.removeValue(forKey: name) { changes += Self.ends(gone, but: [], at: now) }
                continue
            }
            let seeded = heldRunaways.removeValue(forKey: name)
            var core = cores[name] ?? Core()
            changes += Self.ends(core, but: layers.values.map(\.id), at: now)
            let pivots = layers.mapValues(\.rest.anchor), moved = core.beats && core.pivots != pivots
            core.pivots = pivots
            // The turn of a ring ends with its old dial. A runaway goes on from the angle on the screen.
            if moved && !core.runs { (core.flights[.units], core.flights[.tens]) = (nil, nil) }
            func play(_ part: HistoryMovement.Part, _ from: Transform3D, _ to: Transform3D, start: Double = now, _ duration: Float,
                      _ curve: GPUTimingCurve, repeats: Bool = false) {
                guard let id = layers[part]?.id else { return }
                let flight = SpatialTransition(id: id, from: from, to: to,
                                               timeline: GPUTimeline(startTime: start, duration: duration, curve: curve, repeats: repeats))
                core.flights[part] = flight
                changes.append(flight)
            }
            func turned(_ part: HistoryMovement.Part, _ angle: Float) -> Transform3D {
                var pose = layers[part]!.rest
                pose.rotationEuler.z = angle
                return pose
            }

            // Escapement.
            if !core.beats || core.runs != runs || moved {
                if runs {
                    for part in [HistoryMovement.Part.balance, .escape] { play(part, turned(part, 0), turned(part, 0), 0, .linear) }
                    var seated = layers[.fork]!.rest
                    (seated.translation.x, seated.translation.y) = (0, 0)
                    play(.fork, seated, layers[.fork]!.rest, core.beats && !core.runs ? Self.liftDuration : 0, .easeInOut)
                } else {
                    // P and E beat against each other.
                    let beat = Double(Self.beat), origin = epoch ?? now
                    epoch = origin
                    let start = now - (now - origin).truncatingRemainder(dividingBy: beat) - (name == "E" ? beat / 2 : 0)
                    play(.balance, turned(.balance, 0), turned(.balance, Self.balanceTurns * 2 * .pi), start: start, Self.beat, .easeInOut, repeats: true)
                    play(.escape, turned(.escape, 0), turned(.escape, 2 * .pi / Float(HistoryMovement.escapeTeeth)), start: start, Self.beat, .easeOut, repeats: true)
                    play(.fork, turned(.fork, -HistoryMovement.forkSwing), turned(.fork, HistoryMovement.forkSwing), start: start, Self.beat, .easeOut, repeats: true)
                }
            }

            // Rings.
            func digit(_ rest: Transform3D) -> Int { Int((-rest.rotationEuler.z / HistoryCoreDial.pitch).rounded()) }
            let value = digit(tens.rest) * 10 + digit(units.rest), circle = 2 * Float.pi
            func angle(_ part: HistoryMovement.Part) -> Float {
                ((core.flights[part]?.transform(at: now).rotationEuler.z ?? seeded?[part] ?? layers[part]!.rest.rotationEuler.z)
                    + (core.starts[part]?.transform(at: now).rotationEuler.z ?? 0)).remainder(dividingBy: circle)
            }
            /// The layer around a ring turns by `angle` against it, or stands at rest.
            func start(_ part: HistoryMovement.Part, _ angle: Float = 0) {
                guard let layer = scene.spatialLayers.first(where: { $0.id == Self.start(name, part) }) else { return }
                var pose = layer.declared
                pose.rotationEuler.z = angle
                let flight = SpatialTransition(id: layer.id, from: layer.declared, to: pose,
                                               timeline: GPUTimeline(startTime: now, duration: angle == 0 ? 0 : Self.catchDuration, curve: .easeOut))
                core.starts[part] = flight
                changes.append(flight)
            }
            if runs {
                if !core.runs || moved {
                    for (part, rate) in [(HistoryMovement.Part.tens, HistoryCoreDial.freeRunTens), (.units, HistoryCoreDial.freeRunUnits)] {
                        // The value counts up, so both rings turn the way of a rising reading.
                        let from = angle(part)
                        play(part, turned(part, from), turned(part, from - circle), Float(1 / rate), .linear, repeats: true)
                        // A ring that stood starts from rest. One that appears or moves already has its speed.
                        start(part, core.beats && !core.runs && !moved ? circle * Float(rate) * Self.catchDuration / 3 : 0)
                    }
                }
            } else if core.runs {
                for (part, layer) in [(HistoryMovement.Part.tens, tens), (.units, units)] {
                    // Coast to the next place where the reading stands in the window.
                    let from = angle(part), rest = layer.rest.rotationEuler.z
                    let way = (from - rest).truncatingRemainder(dividingBy: circle)
                    play(part, turned(part, rest + (way <= 0 ? way + circle : way)), layer.rest, Self.catchDuration, .easeOut)
                    start(part)
                }
            } else if let old = core.value, old != value {
                let turn = HistoryCoreDial.Turn(from: old, to: value)
                let totalDuration = max(Self.turnDuration, Float(abs(turn.units)) / Self.maxUnitsStepsPerSecond)
                // Units disc turns the exact mechanical delta (`new - old`).
                if turn.units != 0 {
                    let rest = units.rest.rotationEuler.z
                    let lag = core.flights[.units].map { $0.transform(at: now).rotationEuler.z - $0.to.rotationEuler.z } ?? 0
                    let from = rest + Float(turn.units) * HistoryCoreDial.pitch + lag
                    play(.units, turned(.units, from), units.rest, start: now, totalDuration, .easeInOut)
                }
                // Tens ring engages strictly during the units `9 <-> 0` crossing(s) and finishes no later than `units`.
                if turn.tens != 0 {
                    let rest = tens.rest.rotationEuler.z
                    let lag = core.flights[.tens].map { $0.transform(at: now).rotationEuler.z - $0.to.rotationEuler.z } ?? 0
                    let from = rest + Float(turn.tens) * HistoryCoreDial.pitch + lag
                    let startFrac = Self.inverseSmoothstep(turn.tensStart)
                    let endFrac = Self.inverseSmoothstep(turn.tensEnd)
                    let carryStart = now + Double(startFrac * totalDuration)
                    let carryDuration = max(0.05, (endFrac - startFrac) * totalDuration)
                    play(.tens, turned(.tens, from), tens.rest, start: carryStart, carryDuration, .easeInOut)
                }
            } else if core.value == nil {
                // A layer that returns may still hold its last flight.
                for (part, layer) in [(HistoryMovement.Part.tens, tens), (.units, units)] {
                    play(part, layer.rest, layer.rest, 0, .linear)
                    start(part)
                }
            }
            core.value = runs ? nil : value
            core.runs = runs
            core.beats = true
            cores[name] = core
        }
        return changes
    }

    /// Ends the loops of layers that left the scene. Swiftal would keep asking for frames for them.
    private static func ends(_ core: Core, but ids: [String], at now: Double) -> [SpatialTransition] {
        core.flights.values.filter { $0.timeline.repeats && !ids.contains($0.id) }
            .map { SpatialTransition(id: $0.id, from: $0.to, to: $0.to, timeline: GPUTimeline(startTime: now, duration: 0)) }
    }
}
