import Swiftal

/// Carries the parts that follow a reading to their new places on the GPU: the pinion, the blades of the iris, the
/// finger, the drawer and the chain. A new scene declares where a part stands, and one flight starts at the place where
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
    /// Turns that have been played.
    private var rolled: Set<String> = []

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let places = Dictionary(scene.spatialLayers.lazy.filter { $0.id.hasPrefix(Self.prefix) }.map { ($0.id, $0.declared) }) { $1 }
        // A board that returns shows its figures at rest.
        var changes = wheels(scene, at: now, plays: !rests.isEmpty)
        // CFG, CYDECK or a still board: the next part starts from its own reading.
        (rests, flights) = (rests.filter { places[$0.key] != nil }, flights.filter { places[$0.key] != nil })
        for (id, place) in places.sorted(by: { $0.key < $1.key }) {
            let previous = rests.updateValue(place, forKey: id)
            guard previous != place else { continue }
            var from = place, duration: Float = 0
            // A part that returns, or whose tile has moved, may still hold its last flight. It snaps to its place.
            if let previous, previous.anchor == place.anchor {
                from = flights[id]?.transform(at: now) ?? previous
                duration = Self.duration
            }
            let flight = SpatialTransition(id: id, from: from, to: place, timeline: GPUTimeline(startTime: now, duration: duration, curve: .easeOut))
            flights[id] = flight
            changes.append(flight)
        }
        return changes
    }

    /// Each change of a figure is a new pair of layers, so a layer turns when it appears.
    private func wheels(_ scene: RenderScene, at now: Double, plays: Bool) -> [SpatialTransition] {
        let layers = Dictionary(scene.spatialLayers.lazy.filter { $0.id.hasPrefix(Self.roll) }.map { ($0.id, $0.declared) }) { $1 }
        defer { rolled = Set(layers.keys) }
        guard plays else { return [] }
        return layers.sorted { $0.key < $1.key }.flatMap { id, gone -> [SpatialTransition] in
            guard id.hasSuffix(Self.leaves), !rolled.contains(id) else { return [] }
            let other = id.dropLast(Self.leaves.count) + Self.comes
            guard let rest = layers[String(other)] else { return [] }
            var front = gone, behind = rest
            (front.rotationEuler.x, front.opacity) = (0, 1)
            (behind.rotationEuler.x, behind.opacity) = (-gone.rotationEuler.x, 0)
            let timeline = GPUTimeline(startTime: now, duration: Self.rollDuration, curve: .easeInOut)
            return [SpatialTransition(id: id, from: front, to: gone, timeline: timeline),
                    SpatialTransition(id: String(other), from: behind, to: rest, timeline: timeline)]
        }
    }
}
