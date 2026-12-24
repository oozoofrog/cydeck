import Foundation
import Swiftal

/// Turns the parts of a core movement that a constant GPU rotation cannot: the beat of the escapement, the change of
/// a reading and the run at `100 %`. Every motion is one GPU flight, declared when a scene is published. It uses no
/// layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryMovementDrive: @unchecked Sendable {
    static let prefix = "history.core."
    static let run = ".run"
    /// Seconds per full swing of the balance. A balance keeps its beat at every load.
    static let beat: Float = 0.75
    /// The layer turns the balance forward by this many turns per beat, eased, while the balance turns back at a
    /// constant speed. Whole turns make the repeat seamless, and what remains is a swing of about 104° to each side.
    static let balanceTurns: Float = 3
    static let turnDuration: Float = 0.42
    private static let catchDuration: Float = 0.6, liftDuration: Float = 0.18

    private struct Core {
        var value: Int?
        var runs = false
        var beats = false
        var flights: [HistoryMovement.Part: SpatialTransition] = [:]
    }

    private var cores: [String: Core] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        var changes: [SpatialTransition] = []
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
                // CFG, CYDECK or a locked movement: the next one starts from its own reading.
                cores[name] = nil
                continue
            }
            var core = cores[name] ?? Core()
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
            if !core.beats || core.runs != runs {
                if runs {
                    for part in [HistoryMovement.Part.balance, .escape] { play(part, turned(part, 0), turned(part, 0), 0, .linear) }
                    var seated = layers[.fork]!.rest
                    seated.translation = .zero
                    play(.fork, seated, layers[.fork]!.rest, core.beats ? Self.liftDuration : 0, .easeOut)
                } else {
                    // P and E beat against each other.
                    let start = now - (name == "E" ? Double(Self.beat) / 2 : 0)
                    play(.balance, turned(.balance, 0), turned(.balance, Self.balanceTurns * 2 * .pi), start: start, Self.beat, .easeInOut, repeats: true)
                    play(.escape, turned(.escape, 0), turned(.escape, 2 * .pi / Float(HistoryMovement.escapeTeeth)), start: start, Self.beat, .easeOut, repeats: true)
                    play(.fork, turned(.fork, -HistoryMovement.forkSwing), turned(.fork, HistoryMovement.forkSwing), start: start, Self.beat, .easeOut, repeats: true)
                }
            }

            // Rings.
            func digit(_ rest: Transform3D) -> Int { Int((-rest.rotationEuler.z / HistoryCoreDial.pitch).rounded()) }
            let value = digit(tens.rest) * 10 + digit(units.rest), circle = 2 * Float.pi
            func angle(_ part: HistoryMovement.Part) -> Float {
                core.flights[part]?.transform(at: now).rotationEuler.z.remainder(dividingBy: circle) ?? layers[part]!.rest.rotationEuler.z
            }
            if runs {
                if !core.runs || !core.beats {
                    for (part, rate) in [(HistoryMovement.Part.tens, HistoryCoreDial.freeRunTens), (.units, HistoryCoreDial.freeRunUnits)] {
                        // The value counts up, so both rings turn the way of a rising reading.
                        let from = angle(part)
                        play(part, turned(part, from), turned(part, from - circle), Float(1 / rate), .linear, repeats: true)
                    }
                }
            } else if core.runs {
                for (part, layer) in [(HistoryMovement.Part.tens, tens), (.units, units)] {
                    // Coast to the next place where the reading stands in the window.
                    let from = angle(part), rest = layer.rest.rotationEuler.z
                    let way = (from - rest).truncatingRemainder(dividingBy: circle)
                    play(part, turned(part, rest + (way <= 0 ? way + circle : way)), layer.rest, Self.catchDuration, .easeOut)
                }
            } else if let old = core.value, old != value {
                let turn = HistoryCoreDial.Turn(from: old, to: value)
                for (part, layer, steps, wait) in [(HistoryMovement.Part.units, units, turn.units, Float(0)), (.tens, tens, turn.tens, turn.tensStart)] {
                    // An interrupted turn continues from the pose on the screen.
                    let rest = layer.rest.rotationEuler.z, lag = core.flights[part].map { $0.transform(at: now).rotationEuler.z - $0.to.rotationEuler.z } ?? 0
                    guard steps != 0 || lag != 0 else { continue }
                    let from = rest + Float(steps) * HistoryCoreDial.pitch + lag
                    play(part, turned(part, from), layer.rest, start: now + Double(wait * Self.turnDuration), Self.turnDuration, .easeInOut)
                }
            } else if core.value == nil {
                // A layer that returns may still hold its last flight.
                for (part, layer) in [(HistoryMovement.Part.tens, tens), (.units, units)] { play(part, layer.rest, layer.rest, 0, .linear) }
            }
            core.value = runs ? nil : value
            core.runs = runs
            core.beats = true
            cores[name] = core
        }
        return changes
    }
}
