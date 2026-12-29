import CydeckCore
import Foundation
import Swiftal
import simd

/// Active in-place DEM caliber transformation target (either a B2 die tile or an outer Gimbal Cradle pod).
enum HistoryMorphTarget: Equatable, Sendable {
    case zone(MetricID)
    case pod(HistoryPlinthScreen)

    var tag: String {
        switch self {
        case .zone(let id): "zone_" + id.rawValue
        case .pod(let screen): "pod_" + screen.rawValue
        }
    }

    init?(tag: String) {
        if tag.hasPrefix("zone_"), let id = MetricID(rawValue: String(tag.dropFirst(5))) {
            self = .zone(id)
        } else if tag.hasPrefix("pod_"), let screen = HistoryPlinthScreen(rawValue: String(tag.dropFirst(4))) {
            self = .pod(screen)
        } else {
            return nil
        }
    }
}

/// Fixed bounded set of 11 rigid-body spatial layer IDs that physically part the DEM watch caliber
/// (`B1`, `rear`, 6 `B2` tiles, and 3 outer pods) so the selected panel transforms in-place (`scale == .one`, `opacity == 1`).
enum HistoryPartingLayer: Hashable, Sendable {
    case b1
    case rear
    case tile(MetricID)
    case pod(HistoryPlinthScreen)

    static let prefix = "history.morph."

    static var boardCases: [Self] {
        [.b1, .rear] + MetricID.allCases.map(Self.tile)
    }

    static var podCases: [Self] {
        HistoryPlinthScreen.allCases.map(Self.pod)
    }

    static var allCases: [Self] { boardCases + podCases }

    var id: String {
        switch self {
        case .b1: Self.prefix + "b1"
        case .rear: Self.prefix + "rear"
        case .tile(let m): Self.prefix + "tile." + m.rawValue
        case .pod(let s): Self.prefix + "pod." + s.rawValue
        }
    }
}

/// Pure geometry and rigid-body kinematics for DEM Caliber Parting & In-Place Panel Transformation.
enum HistoryCaliberParting {
    static let markerPrefix = "history.morph.marker."

    static func markerID(target: HistoryMorphTarget?, closing: Bool) -> String {
        guard let target else { return markerPrefix + "closed" }
        return markerPrefix + target.tag + (closing ? ".closing" : ".open")
    }

    static func parseMarker(from scene: RenderScene) -> (target: HistoryMorphTarget?, closing: Bool)? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(markerPrefix) else { continue }
            let rest = String(id.dropFirst(markerPrefix.count))
            if rest == "closed" { return (nil, false) }
            let parts = rest.split(separator: ".", maxSplits: 1)
            guard parts.count == 2, let target = HistoryMorphTarget(tag: String(parts[0])) else { continue }
            return (target, parts[1] == "closing")
        }
        return nil
    }

    /// Rigid-body pose of a board part (`b1`, `rear`, or `tile`) inside `HistoryBoard.size` (`258 × 248 pt`).
    /// Every pose maintains exact 1:1 physical scale (`scale == .one`) and full opacity (`opacity == 1`).
    /// True Jaeger-LeCoultre Reverso / Double-Face Gimbal Flip around the real 9 o'clock & 3 o'clock brass
    /// trunnion pins (`y = 124`):
    /// - Front dial (`b1` + 6 `tile`s) pivots together as ONE rigid watch face (`0° -> +180°`, `z: 0 -> -34`),
    ///   so when open its `Scene3D` backs (`max z = -34 + 12 = -22`) sit 100% occluded behind opaque `chassis` (`-4.5`).
    /// - `rear` stays un-rotated behind (`z = -44..-28`), zero overhang outside `258 × 248`, zero mirrored text.
    static func boardTransform(for part: HistoryPartingLayer,
                               target: HistoryMorphTarget?,
                               board: HistoryBoard,
                               closing: Bool = false) -> Transform3D {
        let stage = HistoryBoard.size
        let trunnion = SIMD3<Float>(0.5, 124.0 / stage.height, 0)
        let parted = target != nil && !closing
        switch part {
        case .rear:
            let a = SIMD3<Float>(0.5, 0.5, 0)
            guard parted else { return Transform3D(anchor: a) }
            // Rear gear train (`-18..-34`) steps deeper (`-38..-54`), always strictly behind `chassis` (`-4.5`).
            return Transform3D(
                translation: SIMD3(0, 0, -20),
                anchor: a,
                depthBrightness: 0.35
            )
        case .b1, .tile:
            guard parted else { return Transform3D(anchor: trunnion) }
            // `CPU`/`GPU` underside feet extend to `z = -38`; at `translation.z = -48` with `rotX = π`,
            // max flipped Z is `-48 + 38 = -10.0`, strictly occluded behind opaque `chassis` (`-4.5`).
            return Transform3D(
                translation: SIMD3(0, 0, -48.0),
                rotationEuler: SIMD3(.pi, 0, 0),
                anchor: trunnion,
                depthBrightness: 0.30
            )
        case .pod:
            return .identity
        }
    }

    /// Rigid-body pose of an outer Gimbal Cradle pod (`PROC`, `AGENT`, `ALERT`) inside `HistoryCasePodsView`'s rail stage.
    /// Every pod stays permanently anchored under the user's cursor (`0 pt` travel to click-toggle close) while its
    /// inner brass hinge swings the transformed `240 pt` detail workbench open into the parted central caliber.
    static func podTransform(for screen: HistoryPlinthScreen,
                             target: HistoryMorphTarget?,
                             layout: HistoryCasePodsLayout,
                             bayTop: Float,
                             closing: Bool = false) -> Transform3D {
        let rect = layout.podRect(for: screen)
        let w = max(1, layout.panelWidth), h = max(1, layout.panelHeight)
        return Transform3D(anchor: SIMD3<Float>(rect.midX / w, rect.midY / h, 0))
    }

    /// Staggered GPU timing window enforcing strict non-overlapping Z-phase separation:
    /// - Opening: dial doors clear behind `z = -44` FIRST (`0.00 -> 0.18 s`) before the foreground deck rises.
    /// - Closing: dial doors wait until `t >= 0.28 s` (after the foreground deck has fully retracted) before closing (`0.28 -> 0.46 s`).
    static func window(for part: HistoryPartingLayer,
                       target: HistoryMorphTarget?,
                       opening: Bool) -> HistoryProcessBayGeometry.StageWindow {
        let isSelected: Bool = switch (part, target) {
        case (.tile(let a), .zone(let b)): a == b
        case (.pod(let a), .pod(let b)): a == b
        default: false
        }
        if opening {
            switch part {
            case .b1, .tile: return .init(start: 0.00, duration: 0.28, curve: .easeInOut)
            case .rear: return .init(start: 0.00, duration: 0.24, curve: .easeOut)
            case .pod: return .init(start: 0.00, duration: 0.16, curve: .easeOut)
            }
        } else {
            switch part {
            case .b1, .tile: return .init(start: 0.18, duration: 0.28, curve: .easeInOut)
            case .rear: return .init(start: 0.20, duration: 0.24, curve: .easeOut)
            case .pod: return .init(start: 0.20, duration: 0.20, curve: .easeOut)
            }
        }
    }
}

/// GPU-only spatial flight driver for DEM Caliber Parting (`history.part.*`).
/// Confined to the serial layout queue of one `SwiftalEngine` (`0` layout passes, `0` timers, no locks).
final class HistoryPartingDrive: @unchecked Sendable {
    private struct Key: Equatable {
        let target: HistoryMorphTarget?
        let closing: Bool
    }

    private var active: Key?
    private var flights: [String: SpatialTransition] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let layers = Dictionary(
            scene.spatialLayers.lazy.filter { $0.id.hasPrefix(HistoryPartingLayer.prefix) }.map { ($0.id, $0.declared) }
        ) { $1 }
        guard !layers.isEmpty, let marker = HistoryCaliberParting.parseMarker(from: scene) else {
            active = nil
            flights.removeAll()
            return []
        }
        let next = Key(target: marker.target, closing: marker.closing)
        guard next != active else { return [] }
        let previous = active
        active = next

        let opening = next.target != nil && !next.closing
        var changes: [SpatialTransition] = []
        for part in HistoryPartingLayer.allCases {
            let id = part.id
            guard let declared = layers[id] else { continue }
            let from: Transform3D
            if let live = flights[id]?.transform(at: now) {
                var anchored = live
                anchored.anchor = declared.anchor
                from = anchored
            } else {
                // Layer had no active flight yet: start cleanly from its rest pose (`.identity` at declared anchor).
                from = Transform3D(anchor: declared.anchor)
            }
            guard from != declared else { continue }
            let w = HistoryCaliberParting.window(for: part, target: next.target ?? previous?.target, opening: opening)
            let flight = SpatialTransition(
                id: id,
                from: from,
                to: declared,
                timeline: GPUTimeline(startTime: now + Double(w.start), duration: w.duration, curve: w.curve)
            )
            flights[id] = flight
            changes.append(flight)
        }
        return changes
    }
}
