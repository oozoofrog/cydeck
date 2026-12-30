import Foundation
import Swiftal

/// Drives the 4-stage Transformer unfolding and reverse folding of the DEM B2 process bay purely on the GPU via
/// staggered `SpatialTransition` flights. Uses fixed bounded layer IDs (`HistoryProcessBayLayer`), zero timers,
/// zero layout passes, zero `scale < 1`, and zero `opacity` fade.
/// Confined to the serial layout queue of one `SwiftalEngine`, so it needs no lock.
final class HistoryProcessBayDrive: @unchecked Sendable {
    static let markerPrefix = "history.bay.marker."

    private struct Active: Equatable {
        let zone: MetricID
        let phase: HistoryBayState.Phase
    }

    private var active: Active?
    private var flights: [String: SpatialTransition] = [:]

    /// Marker accessibility identifier emitted on the bay header container (`18` bounded strings max) so this
    /// drive reads `(zone, phase)` directly from the published `RenderScene` with zero shared mutable state.
    static func markerID(zone: MetricID, phase: HistoryBayState.Phase) -> String {
        markerPrefix + zone.rawValue + "." + phase.rawValue
    }

    static func parseMarker(from scene: RenderScene) -> (zone: MetricID, phase: HistoryBayState.Phase)? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(markerPrefix) else { continue }
            let rest = id.dropFirst(markerPrefix.count)
            let parts = rest.split(separator: ".", maxSplits: 1)
            guard parts.count == 2,
                  let zone = MetricID(rawValue: String(parts[0])),
                  let phase = HistoryBayState.Phase(rawValue: String(parts[1])) else { continue }
            return (zone, phase)
        }
        return nil
    }

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let layers = Dictionary(
            scene.spatialLayers.lazy.filter { $0.id.hasPrefix(HistoryProcessBayLayer.prefix) }.map { ($0.id, $0.declared) }
        ) { $1 }
        guard !layers.isEmpty, let marker = Self.parseMarker(from: scene) else {
            let had = !flights.isEmpty
            active = nil
            flights.removeAll()
            guard had else { return [] }
            return []
        }

        let next = Active(zone: marker.zone, phase: marker.phase)
        guard next != active else {
            // Live telemetry update while bay is open or already transitioning: keep existing GPU flights intact!
            return []
        }

        let previous = active
        active = next

        // Recover exact tile geometry from `history.xf.drop` or rebuild from the zone's accessibility box.
        let board = Self.reconstructedBoard(from: scene)
        let geometry = HistoryProcessBayGeometry(zone: marker.zone, board: board)
        let isSplitCaliber = HistorySplitCaliber.parseMarker(from: scene) != nil

        var changes: [SpatialTransition] = []
        switch marker.phase {
        case .open:
            // Unfold from stowed pose inside the touched B2 tile -> settled open pose (`declared`).
            for part in HistoryProcessBayLayer.allCases {
                let id = part.id
                guard let settled = layers[id] else { continue }
                let from = part.transform(in: geometry, open: false, splitCaliber: isSplitCaliber)
                let window = isSplitCaliber
                    ? HistoryProcessBayGeometry.splitUnfoldWindow(for: part, zone: marker.zone)
                    : HistoryProcessBayGeometry.unfoldWindow(for: part, zone: marker.zone)
                let flight = SpatialTransition(
                    id: id,
                    from: from,
                    to: settled,
                    timeline: GPUTimeline(startTime: now + Double(window.start), duration: window.duration, curve: window.curve)
                )
                flights[id] = flight
                changes.append(flight)
            }
        case .closing, .swapping:
            // Reverse fold from live on-screen pose -> stowed pose inside the touched B2 tile.
            let compressed = marker.phase == .swapping
            for part in HistoryProcessBayLayer.allCases {
                let id = part.id
                guard let declared = layers[id] else { continue }
                let from = (previous?.zone == marker.zone ? flights[id]?.transform(at: now) : nil)
                    ?? part.transform(in: geometry, open: true, splitCaliber: isSplitCaliber)
                let to = part.transform(in: geometry, open: false, splitCaliber: isSplitCaliber)
                // Keep declared anchor aligned so Swiftal rotates cleanly around the hinge edge.
                var anchoredFrom = from
                anchoredFrom.anchor = declared.anchor
                var anchoredTo = to
                anchoredTo.anchor = declared.anchor
                let window = isSplitCaliber
                    ? HistoryProcessBayGeometry.splitFoldWindow(for: part, zone: marker.zone, compressed: compressed)
                    : HistoryProcessBayGeometry.foldWindow(for: part, zone: marker.zone, compressed: compressed)
                let flight = SpatialTransition(
                    id: id,
                    from: anchoredFrom,
                    to: anchoredTo,
                    timeline: GPUTimeline(startTime: now + Double(window.start), duration: window.duration, curve: window.curve)
                )
                flights[id] = flight
                changes.append(flight)
            }
        }
        return changes
    }

    /// Reconstructs the `HistoryBoard` package geometry directly from the published `history.b2.*` accessibility rects
    /// (relative to the `HistoryBoard.viewportID` frame), so the drive needs zero out-of-band state.
    private static func reconstructedBoard(from scene: RenderScene) -> HistoryBoard {
        guard let vp = scene.viewports3D.first(where: { $0.id == HistoryBoard.viewportID }) else {
            return HistoryBoard(nil)
        }
        var board = HistoryBoard(nil)
        var packages: [MetricID: CGRect] = [:]
        for id in MetricID.allCases {
            if let node = scene.accessibilityNodes.first(where: { $0.identifier == "history.b2." + id.rawValue }) {
                packages[id] = CGRect(
                    x: CGFloat(node.frame.x - vp.frame.x),
                    y: CGFloat(node.frame.y - vp.frame.y),
                    width: CGFloat(node.frame.width),
                    height: CGFloat(node.frame.height)
                )
            }
        }
        if packages.count == MetricID.allCases.count {
            return HistoryBoard(packages: packages, base: board)
        }
        return board
    }
}
