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
    static func boardTransform(for part: HistoryPartingLayer,
                               target: HistoryMorphTarget?,
                               board: HistoryBoard,
                               closing: Bool = false) -> Transform3D {
        let stage = HistoryBoard.size
        func anchor(_ x: Float, _ y: Float) -> SIMD3<Float> {
            SIMD3(x / stage.width, y / stage.height, 0)
        }
        let parted = target != nil && !closing
        switch part {
        case .b1:
            let a = anchor(stage.width / 2, 16)
            guard parted else { return Transform3D(anchor: a) }
            // Pure planar upward glide & deep Z-recession (no pitch into +Z) so the clock crown peeks cleanly above the bay.
            return Transform3D(
                translation: SIMD3(0, -10, -34),
                anchor: a,
                depthBrightness: 0.48
            )
        case .rear:
            let a = anchor(stage.width / 2, stage.height / 2)
            guard parted else { return Transform3D(anchor: a) }
            return Transform3D(
                translation: SIMD3(0, 0, -24),
                anchor: a,
                depthBrightness: 0.45
            )
        case .tile(let id):
            let rect = board.packages[id].map(Rect2D.init) ?? Rect2D(x: 80, y: 120, width: 96, height: 44)
            let isSelected: Bool = if case .zone(id) = target { true } else { false }
            let a: SIMD3<Float> = switch id {
            case .memory: anchor(rect.x, rect.midY)
            case .disk: anchor(rect.maxX, rect.midY)
            case .cpu, .gpu, .network, .battery: anchor(rect.midX, rect.midY)
            }
            guard parted else { return Transform3D(anchor: isSelected ? anchor(rect.midX, rect.midY) : a) }
            if isSelected {
                // Selected tile glides smoothly straight into the transformed header core & tucks strictly behind z = 0.
                let destX = HistoryProcessBayGeometry.centerMidX
                let destY = max(rect.height / 2 + 4,
                                HistoryProcessBayGeometry.bayTop + HistoryProcessBayGeometry.headerHeight / 2)
                return Transform3D(
                    translation: SIMD3(destX - rect.midX, destY - rect.midY, -38),
                    anchor: anchor(rect.midX, rect.midY),
                    depthBrightness: 0.65
                )
            }
            // Non-selected tiles part strictly in -Z (never swinging vertices into +Z over the foreground workbench):
            // Swiftal ry*(dx,0,0) = (dx*cos(y), 0, -dx*sin(y)): MEM (dx>0) folds into -Z at +yaw; SSD (dx<0) at -yaw.
            switch id {
            case .memory:
                return Transform3D(
                    translation: SIMD3(-22, 0, -34),
                    rotationEuler: SIMD3(0, 74 * .pi / 180, 0),
                    anchor: a,
                    depthBrightness: 0.36
                )
            case .disk:
                return Transform3D(
                    translation: SIMD3(22, 0, -34),
                    rotationEuler: SIMD3(0, -74 * .pi / 180, 0),
                    anchor: a,
                    depthBrightness: 0.36
                )
            case .cpu:
                return Transform3D(
                    translation: SIMD3(0, -18, -40),
                    anchor: a,
                    depthBrightness: 0.32
                )
            case .gpu:
                return Transform3D(
                    translation: SIMD3(0, 6, -40),
                    anchor: a,
                    depthBrightness: 0.30
                )
            case .network:
                return Transform3D(
                    translation: SIMD3(-16, 16, -38),
                    anchor: a,
                    depthBrightness: 0.36
                )
            case .battery:
                return Transform3D(
                    translation: SIMD3(16, 16, -38),
                    anchor: a,
                    depthBrightness: 0.36
                )
            }
        case .pod:
            return .identity
        }
    }

    /// Rigid-body pose of an outer Gimbal Cradle pod (`PROC`, `AGENT`, `ALERT`) inside `HistoryCasePodsView`'s rail stage.
    /// Non-selected pods remain bolted to the outer Gimbal Cradle; the selected pod detaches and swings inward into
    /// the central caliber workbench to hand off cleanly into its transformed detail mechanism.
    static func podTransform(for screen: HistoryPlinthScreen,
                             target: HistoryMorphTarget?,
                             layout: HistoryCasePodsLayout,
                             bayTop: Float,
                             closing: Bool = false) -> Transform3D {
        let rect = layout.podRect(for: screen)
        let w = max(1, layout.panelWidth), h = max(1, layout.panelHeight)
        let a = SIMD3<Float>(rect.midX / w, rect.midY / h, 0)
        let isSelected: Bool = if case .pod(screen) = target, !closing { true } else { false }
        guard isSelected else { return Transform3D(anchor: a) }
        let destX = layout.ptoCenterX
        let destY = max(rect.height / 2 + 6, bayTop + HistoryPlinth.headerHeight / 2)
        // Glide straight behind the opaque transformed header core (`z = -32`, flat so zero edge fin pokes out).
        return Transform3D(
            translation: SIMD3(destX - rect.midX, destY - rect.midY, -32.0),
            anchor: a,
            depthBrightness: 0.65
        )
    }

    /// Staggered GPU timing window for each parting piece when opening or closing the watch caliber.
    static func window(for part: HistoryPartingLayer,
                       target: HistoryMorphTarget?,
                       opening: Bool) -> HistoryProcessBayGeometry.StageWindow {
        let isSelected: Bool = switch (part, target) {
        case (.tile(let a), .zone(let b)): a == b
        case (.pod(let a), .pod(let b)): a == b
        default: false
        }
        if opening {
            if isSelected { return .init(start: 0.00, duration: 0.24, curve: .easeInOut) }
            switch part {
            case .b1: return .init(start: 0.02, duration: 0.26, curve: .easeOut)
            case .rear: return .init(start: 0.00, duration: 0.22, curve: .easeOut)
            case .tile: return .init(start: 0.00, duration: 0.24, curve: .easeOut)
            case .pod: return .init(start: 0.00, duration: 0.22, curve: .easeOut)
            }
        } else {
            if isSelected { return .init(start: 0.16, duration: 0.24, curve: .easeOut) }
            switch part {
            case .b1: return .init(start: 0.18, duration: 0.26, curve: .easeOut)
            case .rear: return .init(start: 0.16, duration: 0.22, curve: .easeOut)
            case .tile: return .init(start: 0.20, duration: 0.24, curve: .easeOut)
            case .pod: return .init(start: 0.18, duration: 0.22, curve: .easeOut)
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
