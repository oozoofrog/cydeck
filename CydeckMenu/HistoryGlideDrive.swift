import Swiftal

/// Carries the parts that follow a reading to their new places on the GPU: the pinion, the blades of the iris, the
/// finger and the chain. A new scene declares where a part stands, and one flight starts at the place where
/// the part is on the screen. It also turns the number wheels: the old digit leaves and the new one comes. Uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryGlideDrive: @unchecked Sendable {
    static let prefix = "history.glide."
    /// Pointers, slides and blades are light. The heavy works take longer.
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

    /// The cam stack, the power machine and the boiler glasses.
    static func isHeavy(_ id: String) -> Bool {
        let words = name(id).split(separator: ".")
        return id.hasPrefix(prefix) && (["memory", "power"].contains(words.first) || words.contains("column"))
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
            var gone = goneLayer.declared, rest = restLayer.declared
            var front = gone, behind = rest
            front.rotationEuler.x = 0
            // A change during a turn: digits that were arriving leave from where they are, without pulling stationary digits.
            let key = String(id.dropFirst(Self.roll.count).dropLast(Self.leaves.count + 2))
            if let prior = arrivals[key], wasArriving(slots(of: goneLayer.groupId), in: prior.slots) {
                let seen = prior.flight.transform(at: now)
                front.rotationEuler.x = seen.rotationEuler.x
            }
            // Rigid drum spacing: incoming face stays exactly `stepAngle` behind the outgoing face (zero overlap on
            // consecutive forward ticks, exact reverse rebound on direction reversal).
            behind.rotationEuler.x = front.rotationEuler.x - gone.rotationEuler.x
            // No face shows outside its window. One that has not come into it yet does not come any more.
            let light = HistoryRegister.light(at:), way: Float = gone.rotationEuler.x < 0 ? -1 : 1, shown = light(abs(front.rotationEuler.x))
            (front.opacity, gone.opacity) = (shown <= 0 ? shown : light(way * front.rotationEuler.x), light(way * gone.rotationEuler.x))
            (behind.opacity, rest.opacity) = (light(abs(behind.rotationEuler.x)), light(0))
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

/// Eases what a gliding part cannot show: a new colour, heat and sparks that come or go, and the speed of a wheel.
/// Swiftal has no flight for a colour. So the board also draws its old look, and only the shapes that differ get layers.
/// The old shapes fade out over the new ones, at their own place in the paint order. A board at rest has no such layer.
/// Each layer is declared where its flight starts, and the depth of its anchor, which turns and fades nothing, is the
/// time of that start. So the drive needs no memory, no layout pass and no timer.
enum HistoryChange: String, CaseIterable {
    /// Light comes, a solid new shape comes, an old shape goes, a wheel takes up its speed.
    case rise, flood, fade, spin

    static let prefix = "history.change."
    static let duration: Float = 0.8

    func layer(_ name: String) -> String { Self.prefix + rawValue + "." + name }

    private var length: Float { self == .flood ? 0.5 : Self.duration }
    private var curve: GPUTimingCurve { self == .spin ? .easeOut : .easeInOut }

    /// How far the change has come `age` seconds after its start.
    func progress(_ age: Double) -> Float {
        let t = min(1, max(0, Float(age) / length))
        return curve == .easeOut ? 1 - (1 - t) * (1 - t) * (1 - t) : t * t * (3 - 2 * t)
    }

    /// `turns` is the way of a wheel about `pivot`.
    func declared(at start: Double, about pivot: Point2D = Point2D(x: 0, y: 0), turns: Double = 0) -> Transform3D {
        Transform3D(rotationEuler: SIMD3(0, 0, Float(turns * 2 * .pi)),
                    anchor: SIMD3(pivot.x / HistoryBoard.size.width, pivot.y / HistoryBoard.size.height, GPUMotionClock.wrapped(start)),
                    opacity: self == .rise || self == .flood ? 0 : 1)
    }

    static func flights(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        scene.spatialLayers.compactMap { layer in
            guard layer.id.hasPrefix(prefix), let kind = HistoryChange(rawValue: String(layer.id.dropFirst(prefix.count).prefix { $0 != "." })) else { return nil }
            let period = GPUMotionClock.wrapPeriod, age = (now - Double(layer.declared.anchor.z)).truncatingRemainder(dividingBy: period)
            var rest = layer.declared
            (rest.rotationEuler.z, rest.opacity) = (0, kind == .fade ? 0 : 1)
            // The anchor is a `Float`, so a flight that starts now can seem to start a moment later.
            let timeline = GPUTimeline(startTime: now - (age > period - 1 ? 0 : age), duration: kind.length, curve: kind.curve)
            return SpatialTransition(id: layer.id, from: layer.declared, to: rest, timeline: timeline)
        }
    }
}
