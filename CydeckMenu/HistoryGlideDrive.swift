import Swiftal

/// Carries the parts that follow a reading to their new places on the GPU: the pinion, the blades of the iris, the
/// finger and the chain. A new scene declares where a part stands, and one flight starts at the place where
/// the part is on the screen. It also turns the number wheels: the old digit leaves and the new one comes. Uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryGlideDrive: @unchecked Sendable {
    static let prefix = "history.glide."
    /// Pointers, slides and blades are light. Heavy works and everything that heats or cools take longer.
    static let duration: Float = 0.45, heavyDuration: Float = 0.8
    static let roll = "history.roll."
    /// The two layers of one turn of a register.
    static let comes = ".in", leaves = ".out"
    static let rollDuration: Float = 0.42

    private var rests: [String: Transform3D] = [:]
    private var flights: [String: SpatialTransition] = [:]
    private struct Arrival {
        let flight: SpatialTransition
        /// Text run frames placed on the incoming layer.
        let slots: [Rect2D]
    }

    /// Layers of the turns that have been played, and the last flight of the digits that came, for each register.
    private var rolled: Set<String> = []
    private var arrivals: [String: Arrival] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let places = Dictionary(scene.spatialLayers.lazy.filter { $0.id.hasPrefix(Self.prefix) }.map { ($0.id, $0.declared) }) { $1 }
        // A board that returns shows its figures at rest.
        var changes = wheels(scene, at: now, plays: !rests.isEmpty)
        // CYDECK or a still board: the next part starts from its own reading.
        (rests, flights) = (rests.filter { places[$0.key] != nil }, flights.filter { places[$0.key] != nil })
        // A tile that has moved carries all its parts at once, so they stay in contact.
        let moved = Set(places.filter { rests[$0.key].map(\.anchor) != $0.value.anchor }.map { Self.tile($0.key) })
        for (id, place) in places.sorted(by: { $0.key < $1.key }) {
            let previous = rests.updateValue(place, forKey: id)
            guard previous != place || moved.contains(Self.tile(id)) else { continue }
            var from = place, duration: Float = 0
            // A part that returns, or whose tile has moved, may still hold its last flight. It snaps to its place.
            if let previous, !moved.contains(Self.tile(id)) {
                from = flights[id]?.transform(at: now) ?? previous
                duration = Self.isHeavy(id) ? Self.heavyDuration : Self.duration
            }
            let flight = SpatialTransition(id: id, from: from, to: place, timeline: GPUTimeline(startTime: now, duration: duration, curve: .easeInOut))
            flights[id] = flight
            changes.append(flight)
        }
        return changes
    }

    /// The name of a part without the prefix of its layer and the mark of a missing reading.
    private static func name(_ id: String) -> Substring {
        let tail = id.dropFirst(prefix.count)
        return tail.hasPrefix("-.") ? tail.dropFirst(2) : tail
    }

    private static func tile(_ id: String) -> Substring { name(id).prefix { $0 != "." } }

    /// The cam stack and the power machine, the boiler glasses, then the parts that carry heat or load on every tile and fan.
    static func isHeavy(_ id: String) -> Bool {
        let words = name(id).split(separator: ".")
        return id.hasPrefix(prefix) && (["memory", "power"].contains(words.first) || words.contains { ["halo", "steam", "furnace", "band", "rim", "column"].contains($0) })
    }

    /// Each change of a figure uses the other pair of layers, so a layer turns when it appears.
    private func wheels(_ scene: RenderScene, at now: Double, plays: Bool) -> [SpatialTransition] {
        let layers = Dictionary(scene.spatialLayers.lazy.filter { $0.id.hasPrefix(Self.roll) }.map { ($0.id, $0) }) { $1 }
        defer { rolled = Set(layers.keys) }
        guard plays else {
            // The layers may still hold the flight they had before the board went away.
            arrivals = [:]
            return layers.sorted { $0.key < $1.key }.map { SpatialTransition(id: $0, from: $1.declared, to: $1.declared, timeline: GPUTimeline(startTime: now, duration: 0)) }
        }
        func register(of id: String) -> String? {
            if id.hasSuffix(Self.leaves) { return String(id.dropFirst(Self.roll.count).dropLast(Self.leaves.count + 2)) }
            if id.hasSuffix(Self.comes) { return String(id.dropFirst(Self.roll.count).dropLast(Self.comes.count + 2)) }
            return nil
        }
        let activeRegisters = Set(layers.keys.compactMap(register(of:)))
        arrivals = arrivals.filter { activeRegisters.contains($0.key) }

        func slots(of groupId: UInt16) -> [Rect2D] {
            scene.textRuns.filter { $0.scrollGroup == UInt32(groupId) }.map(\.frame)
        }
        func wasArriving(_ outgoing: [Rect2D], in previous: [Rect2D]) -> Bool {
            !outgoing.isEmpty && outgoing.allSatisfy { out in
                previous.contains { prev in
                    abs(out.x - prev.x) < 0.1 && abs(out.y - prev.y) < 0.1 && abs(out.width - prev.width) < 0.1
                }
            }
        }

        return layers.sorted { $0.key < $1.key }.flatMap { id, goneLayer -> [SpatialTransition] in
            guard id.hasSuffix(Self.leaves), !rolled.contains(id) else { return [] }
            let other = String(id.dropLast(Self.leaves.count) + Self.comes)
            guard let restLayer = layers[other] else { return [] }
            let gone = goneLayer.declared, rest = restLayer.declared
            var front = gone, behind = rest
            (front.rotationEuler.x, front.opacity) = (0, 1)
            // A change during a turn: digits that were arriving leave from where they are, without pulling stationary digits.
            let key = String(id.dropFirst(Self.roll.count).dropLast(Self.leaves.count + 2))
            if let prior = arrivals[key], wasArriving(slots(of: goneLayer.groupId), in: prior.slots) {
                let seen = prior.flight.transform(at: now)
                front.rotationEuler.x = seen.rotationEuler.x
            }
            // Rigid drum spacing: incoming face stays exactly `stepAngle` behind the outgoing face (zero overlap on
            // consecutive forward ticks, exact reverse rebound on direction reversal).
            behind.rotationEuler.x = front.rotationEuler.x - gone.rotationEuler.x
            behind.opacity = 1
            let step = max(0.001, abs(gone.rotationEuler.x))
            let travel = abs(gone.rotationEuler.x - front.rotationEuler.x)
            let duration = min(0.45, max(0.08, Self.rollDuration * travel / step))
            let timeline = GPUTimeline(startTime: now, duration: duration, curve: .easeInOut)
            let arrival = SpatialTransition(id: other, from: behind, to: rest, timeline: timeline)
            arrivals[key] = Arrival(flight: arrival, slots: slots(of: restLayer.groupId))
            return [SpatialTransition(id: id, from: front, to: gone, timeline: timeline), arrival]
        }
    }
}

/// Eases the change of speed of the wheels that face the viewer: gears, fan blades and film reels.
/// A `GPURotor` keeps its angle but takes a new speed at once. The layer around it turns against the difference and
/// comes to rest, so the wheel starts with its old speed and ends with the new one. Uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryRotorDrive: @unchecked Sendable {
    static let prefix = "history.spin."
    static let duration: Float = 0.8

    private struct Wheel {
        let pivot: SIMD3<Float>
        let rotor: GPURotor
        let flight: SpatialTransition
    }

    private var wheels: [String: Wheel] = [:]
    /// Angles of the layers saved when the panel was covered (`ANI-008`).
    private var held: [String: Float]

    init(angles: [String: Float] = [:]) { held = angles }

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let layers = scene.spatialLayers.filter { $0.id.hasPrefix(Self.prefix) }
        guard !layers.isEmpty else {
            wheels = [:]
            return []
        }
        // Every shape in such a layer turns with the same rotor.
        var rotors: [UInt32: GPURotor] = [:]
        for shape in scene.primitives where rotors[shape.scrollGroup] == nil {
            rotors[shape.scrollGroup] = GPURotor(rate: shape.motion.rate, phase: shape.motion.phase)
        }
        var changes: [SpatialTransition] = [], next: [String: Wheel] = [:]
        for layer in layers {
            let rotor = rotors[UInt32(layer.groupId)] ?? GPURotor(), circle = 2 * Float.pi
            func fly(from: Float, to: Float, _ duration: Float) {
                var (start, end) = (layer.declared, layer.declared)
                (start.rotationEuler.z, end.rotationEuler.z) = (from, to)
                let flight = SpatialTransition(id: layer.id, from: start, to: end, timeline: GPUTimeline(startTime: now, duration: duration, curve: .easeOut))
                next[layer.id] = Wheel(pivot: layer.declared.anchor, rotor: rotor, flight: flight)
                changes.append(flight)
            }
            guard let last = wheels[layer.id], last.pivot == layer.declared.anchor else {
                // A wheel that appears already has its speed.
                let angle = held.removeValue(forKey: layer.id) ?? 0
                fly(from: angle, to: angle, 0)
                continue
            }
            guard last.rotor != rotor else {
                next[layer.id] = last
                continue
            }
            // Speed that the layer still adds: the slope of the cubic ease-out.
            let run = last.flight.timeline, left = run.duration > 0 ? max(0, 1 - Float((now - run.startTime) / Double(run.duration))) : 0
            let lag = left > 0 ? 3 * left * left * (last.flight.to.rotationEuler.z - last.flight.from.rotationEuler.z) / run.duration : 0
            let seen = last.flight.transform(at: now).rotationEuler.z + Float(last.rotor.radians(at: now) - rotor.radians(at: now))
            let from = seen.remainder(dividingBy: circle)
            fly(from: from, to: from + (circle * (last.rotor.rate - rotor.rate) + lag) * Self.duration / 3, Self.duration)
        }
        wheels = next
        return changes
    }
}
