import Swiftal

/// Carries the parts that follow a reading to their new places on the GPU: the pinion, the blades of the iris, the
/// finger, the drawer and the chain. A new scene declares where a part stands, and one flight starts at the place where
/// the part is on the screen. Uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryGlideDrive: @unchecked Sendable {
    static let prefix = "history.glide."
    static let duration: Float = 0.3

    private var rests: [String: Transform3D] = [:]
    private var flights: [String: SpatialTransition] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let places = Dictionary(scene.spatialLayers.lazy.filter { $0.id.hasPrefix(Self.prefix) }.map { ($0.id, $0.declared) }) { $1 }
        // CFG, CYDECK or a still board: the next part starts from its own reading.
        (rests, flights) = (rests.filter { places[$0.key] != nil }, flights.filter { places[$0.key] != nil })
        var changes: [SpatialTransition] = []
        for (id, place) in places.sorted(by: { $0.key < $1.key }) {
            let previous = rests.updateValue(place, forKey: id)
            guard previous != place else { continue }
            var from = place, duration: Float = 0
            // A part that returns may still hold its last flight. It snaps to its place. The name of a layer holds the place of
            // its tile (`HistoryDieTiles.works`), so a part whose tile has moved is new here.
            if let previous {
                from = flights[id]?.transform(at: now) ?? previous
                duration = Self.duration
            }
            let flight = SpatialTransition(id: id, from: from, to: place, timeline: GPUTimeline(startTime: now, duration: duration, curve: .easeOut))
            flights[id] = flight
            changes.append(flight)
        }
        return changes
    }
}
