import Swiftal

/// Carries the parts that follow a reading to their new places on the GPU: the pinion, the blades of the iris, the
/// finger and the chain. A new scene declares where a part stands, and one flight starts at the place where
/// the part is on the screen. It also turns the number wheels: the old digit leaves and the new one comes. Uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryGlideDrive: @unchecked Sendable {
    static let prefix = "history.glide."
    static let duration: Float = 0.3
    static let roll = "history.roll."
    /// The two layers of one turn of a register.
    static let comes = ".in", leaves = ".out"
    static let rollDuration: Float = 0.36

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
        // CFG, CYDECK or a still board: the next part starts from its own reading.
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
                duration = Self.duration
            }
            let flight = SpatialTransition(id: id, from: from, to: place, timeline: GPUTimeline(startTime: now, duration: duration, curve: .easeOut))
            flights[id] = flight
            changes.append(flight)
        }
        return changes
    }

    private static func tile(_ id: String) -> Substring {
        let tail = id.dropFirst(prefix.count)
        return (tail.hasPrefix("-.") ? tail.dropFirst(2) : tail).prefix { $0 != "." }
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
            let duration = min(0.4, max(0.08, Self.rollDuration * travel / step))
            let timeline = GPUTimeline(startTime: now, duration: duration, curve: .easeInOut)
            let arrival = SpatialTransition(id: other, from: behind, to: rest, timeline: timeline)
            arrivals[key] = Arrival(flight: arrival, slots: slots(of: restLayer.groupId))
            return [SpatialTransition(id: id, from: front, to: gone, timeline: timeline), arrival]
        }
    }
}
