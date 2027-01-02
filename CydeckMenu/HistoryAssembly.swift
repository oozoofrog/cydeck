import CydeckCore
import Foundation
import Swiftal

/// A part of the DEM board that a theme change moves as one piece. The board at rest is one section with everything.
struct HistorySection: Equatable, Sendable {
    /// Tail of the layer IDs. Empty for the whole board.
    var id = ""
    /// Wheels and bridges behind the instruments.
    var train = false
    /// Blades and bowl of these rotors.
    var rotors: [Int] = []
    /// Core movements, clock and tachometers.
    var dials = false
    var tiles: [MetricID] = []
    var bay = false

    static func whole(_ board: HistoryBoard) -> Self {
        Self(train: true, rotors: Array(board.rotors.indices), dials: true, tiles: MetricID.allCases, bay: true)
    }
}

/// How the machine builds up around the shaft of its fan, and folds back into it.
/// Every section lies in a frame that carries it to its place and in a seat that gives way when it lands.
/// The scene declares where the sections start. `SpatialTransition` flies them, so the motion needs no layout pass and
/// no timer.
struct HistoryAssembly: Equatable, Sendable {
    static let prefix = "history.assembly."
    static let ember = prefix + "ember", spark = prefix + "spark"
    /// The rail of the keys under the board. It lies in its own viewport.
    static let keys = prefix + "keys"
    /// The plate under the board. It lies in its own viewport too.
    static let plate = prefix + "plate"
    static let riseDuration = 0.61, foldDuration = 0.57
    /// A section needs this long to reach its place, and its seat then gives way once.
    private static let travel = 0.15, settling = 0.08

    /// The scene declares the standing machine, which folds. `false` declares the folded one, which rises.
    let stands: Bool

    static func frameID(_ section: HistorySection) -> String { prefix + section.id }
    static func seatID(_ section: HistorySection) -> String { prefix + section.id + ".seat" }
    static func sparksID(_ tile: MetricID) -> String { prefix + "sparks." + tile.rawValue }

    /// From the back to the front.
    static func sections(_ board: HistoryBoard, bay: Bool) -> [HistorySection] {
        [HistorySection(id: "train", train: true)]
            + board.rotors.indices.map { HistorySection(id: "rotor\($0)", rotors: [$0]) }
            + [HistorySection(id: "dials", dials: true)]
            + [MetricID.cpu, .gpu, .memory, .disk, .network, .battery].map { HistorySection(id: $0.rawValue, tiles: [$0]) }
            + (bay ? [HistorySection(id: "bay", bay: true)] : [])
    }

    /// Time at which a section leaves the shaft while the machine rises. It folds in the opposite order.
    static func delay(_ section: HistorySection) -> Double {
        if !section.rotors.isEmpty { return 0 }
        if section.train { return 0.04 }
        if section.dials { return 0.08 }
        return switch section.tiles.first {
        case .cpu: 0.15
        case .gpu: 0.20
        case .memory, .disk: 0.25
        case .network: 0.34
        default: 0.38
        }
    }

    // MARK: - Poses

    private static func anchor(_ p: Point2D, _ stage: Size2D) -> SIMD3<Float> { SIMD3(p.x / stage.width, p.y / stage.height, 0) }

    /// A folded section lies near the shaft. A rotor is a point on it.
    static func frame(_ section: HistorySection, _ board: HistoryBoard, stage: Size2D, stands: Bool) -> Transform3D {
        let shaft = board.shaft
        var center = shaft, near: Float = 0, scale: Float = 0.6, opacity: Float = 0
        if let rotor = section.rotors.first {
            (center, near, scale, opacity) = (Rect2D(board.rotors[rotor]).center, 1, 0.02, 1)
        } else if let box = section.tiles.first.flatMap({ board.packages[$0] }) {
            (center, near, scale) = (Rect2D(box).center, 0.55, 0.72)
        }
        guard !stands else { return Transform3D(anchor: anchor(center, stage)) }
        return Transform3D(translation: SIMD3((shaft.x - center.x) * near, (shaft.y - center.y) * near, 0),
                           scale: SIMD3(scale, scale, 1), anchor: anchor(center, stage), opacity: opacity)
    }

    /// A rotor spins up in its seat. The seat of every other section is a little too wide until the section has landed.
    static func seat(_ section: HistorySection, _ board: HistoryBoard, stage: Size2D, stands: Bool) -> Transform3D {
        if let rotor = section.rotors.first {
            return Transform3D(rotationEuler: SIMD3(0, 0, stands ? 0 : -5 * .pi), anchor: anchor(Rect2D(board.rotors[rotor]).center, stage))
        }
        let scale: Float = stands ? 1 : 1.035
        return Transform3D(scale: SIMD3(scale, scale, 1), anchor: anchor(board.shaft, stage))
    }

    static func keysPose(stands: Bool) -> Transform3D {
        Transform3D(translation: SIMD3(0, stands ? 0 : -14, 0), opacity: stands ? 1 : 0)
    }

    /// The plate hangs on the boss under the board. It swings up on its top edge until only the edge is left.
    static func platePose(stands: Bool) -> Transform3D {
        Transform3D(rotationEuler: SIMD3(stands ? 0 : .pi / 2, 0, 0), anchor: SIMD3(0.5, 0, 0), depthBrightness: stands ? 1 : 0.3)
    }

    static func light(_ board: HistoryBoard, stage: Size2D, stands: Bool) -> Transform3D {
        Transform3D(anchor: anchor(board.shaft, stage), opacity: stands ? 0 : 1)
    }

    /// Sparks grow out of the seam at the top of a tile and go out.
    static func sparks(_ tile: MetricID, _ board: HistoryBoard, stage: Size2D, stands: Bool) -> Transform3D {
        let scale: Float = stands ? 1 : 0.001
        return Transform3D(scale: SIMD3(scale, scale, 1), anchor: anchor(seam(tile, board), stage), opacity: stands ? 0 : 1)
    }

    static func seam(_ tile: MetricID, _ board: HistoryBoard) -> Point2D {
        let box = Rect2D(board.packages[tile] ?? .zero)
        return Point2D(x: box.midX, y: box.y + 2)
    }

    // MARK: - Flights

    /// `current` gives the place of a layer that is already on its way, so a machine can turn back at any moment.
    /// `pace` shortens the way back: a machine that has hardly moved needs hardly any time.
    static func flights(rising: Bool, board: HistoryBoard, bay: Bool, at now: Double, pace: Double = 1, turning: Bool = false,
                        current: (String) -> Transform3D? = { _ in nil }) -> [SpatialTransition] {
        let boardStage = HistoryBoard.size
        var result: [SpatialTransition] = []
        func fly(_ id: String, _ pose: (Bool) -> Transform3D, _ start: Double, _ duration: Double, _ curve: GPUTimingCurve) {
            result.append(SpatialTransition(id: id, from: current(id) ?? pose(!rising), to: pose(rising),
                                            timeline: GPUTimeline(startTime: now + start * pace, duration: Float(duration * pace), curve: curve)))
        }
        for section in sections(board, bay: bay) {
            let stage = section.bay ? HistoryProcessBayGeometry.expandedStageSize : boardStage
            let frame = { Self.frame(section, board, stage: stage, stands: $0) }, seat = { Self.seat(section, board, stage: stage, stands: $0) }
            let start = delay(section), spins = !section.rotors.isEmpty
            let length = travel + (spins || section.train ? 0.04 : 0)
            if rising {
                fly(frameID(section), frame, start, length, .easeOut)
                if spins { fly(seatID(section), seat, start, riseDuration - start, .easeOut) }
                else { fly(seatID(section), seat, start + length - 0.02, settling, .easeInOut) }
            } else {
                let fold = section.bay ? 0 : foldDuration - start - 0.19
                fly(frameID(section), frame, max(0, fold), 0.19, .easeInOut)
                // The seats stay as they are. Only a rotor unwinds.
                if spins { fly(seatID(section), seat, 0.1, foldDuration - 0.1, .easeInOut) }
                // A rise that turns back has seats and sparks on their way, also some that have not begun.
                else if turning { fly(seatID(section), { _ in seat(true) }, 0, settling, .easeInOut) }
                if turning, let tile = section.tiles.first {
                    var last = current(sparksID(tile)) ?? Self.sparks(tile, board, stage: boardStage, stands: true)
                    last.opacity = 0
                    fly(sparksID(tile), { _ in last }, 0, settling, .easeInOut)
                }
            }
        }
        fly(keys, keysPose, rising ? 0.44 : 0, rising ? travel : 0.12, .easeOut)
        // The plate is the first part that goes and the last one that comes.
        fly(plate, platePose, rising ? riseDuration - 0.24 : 0, rising ? 0.24 : 0.2, rising ? .easeOut : .easeInOut)
        let light = { Self.light(board, stage: boardStage, stands: $0) }
        fly(ember, light, rising ? 0.13 : foldDuration - 0.14, rising ? 0.2 : 0.12, .easeInOut)
        fly(spark, light, rising ? 0 : foldDuration - 0.06, rising ? 0.09 : 0.05, .easeInOut)
        if rising {
            for section in sections(board, bay: false) {
                guard let tile = section.tiles.first else { continue }
                let start = delay(section) + travel - 0.02
                fly(sparksID(tile), { Self.sparks(tile, board, stage: boardStage, stands: $0) }, start, min(0.16, riseDuration - start), .easeOut)
            }
        }
        return result
    }

    // MARK: - Light

    /// The hot point. `cool` is what is left of the CYDECK beam.
    static func drawLight(_ out: inout PrimitiveEmitter, at p: Point2D, cool: Bool) {
        let tint = cool ? RGB(hex: 0x35F6FF).rgba : RGB(hex: 0xFFA83E).rgba, reach: Float = cool ? 10 : 24, rings = 10
        for i in 0..<rings {
            let u = Float(i) / Float(rings)
            out.circle(.disk(p, reach * (1 - u)), fill: tint.opacity(0.03 + 0.13 * u * u))
        }
        out.circle(.disk(p, cool ? 2.2 : 3.4), fill: HistoryFoundry.ivory)
    }

    static func drawSparks(_ out: inout PrimitiveEmitter, _ tile: MetricID, _ board: HistoryBoard) {
        let p = seam(tile, board)
        for i in 0..<8 {
            // A fan of strokes above the seam. The lengths differ, so it does not look like a star.
            let a = -.pi * (0.06 + 0.88 * Float(i) / 7), reach: Float = 9 + 5 * Float((i * 5) % 4)
            out.line(from: .polar(p, reach * 0.55, a), to: .polar(p, reach, a),
                     color: i.isMultiple(of: 2) ? HistoryFoundry.amber : HistoryFoundry.ivory, width: 1.1, glow: 0.6)
        }
    }
}

extension HistoryBoard {
    /// The axis that the machine turns on: the fan, the middle of a bank of fans, or the clock of a Mac without fans.
    var shaft: Point2D {
        guard let first = rotors.first, let last = rotors.last else { return clock.center }
        return Point2D(x: Float(first.midX + last.midX) / 2, y: Float(first.midY))
    }
}
