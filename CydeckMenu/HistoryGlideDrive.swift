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
    static let rollDuration: Float = 0.38

    private var rests: [String: Transform3D] = [:]
    private var flights: [String: SpatialTransition] = [:]
    /// Layers of the turns that have been played, and the last flight of the digits that came, for each register.
    private var rolled: Set<String> = []
    private var arrivals: [String: SpatialTransition] = [:]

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
            guard previous != place else { continue }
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
        let layers = Dictionary(scene.spatialLayers.lazy.filter { $0.id.hasPrefix(Self.roll) }.map { ($0.id, $0.declared) }) { $1 }
        defer { rolled = Set(layers.keys) }
        guard plays else {
            // The layers may still hold the flight they had before the board went away.
            arrivals = [:]
            return layers.sorted { $0.key < $1.key }.map { SpatialTransition(id: $0, from: $1, to: $1, timeline: GPUTimeline(startTime: now, duration: 0)) }
        }
        return layers.sorted { $0.key < $1.key }.flatMap { id, gone -> [SpatialTransition] in
            guard id.hasSuffix(Self.leaves), !rolled.contains(id) else { return [] }
            let other = id.dropLast(Self.leaves.count) + Self.comes
            guard let rest = layers[String(other)] else { return [] }
            var front = gone, behind = rest
            (front.rotationEuler.x, front.opacity) = (0, 1)
            // A change during a turn: the digit that was coming leaves from where it is.
            let register = String(id.dropFirst(Self.roll.count).dropLast(Self.leaves.count + 2))
            if let seen = arrivals[register]?.transform(at: now) {
                (front.rotationEuler.x, front.opacity) = (seen.rotationEuler.x, seen.opacity)
            }
            (behind.rotationEuler.x, behind.opacity) = (-gone.rotationEuler.x, 0)
            let timeline = GPUTimeline(startTime: now, duration: Self.rollDuration, curve: .easeInOut)
            let arrival = SpatialTransition(id: String(other), from: behind, to: rest, timeline: timeline)
            arrivals[register] = arrival
            return [SpatialTransition(id: id, from: front, to: gone, timeline: timeline), arrival]
        }
    }
}
