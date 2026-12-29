import CydeckCore
import Foundation
import Swiftal
import simd

/// Pure geometry, coaxial kinetic curves, no-slip rolling hero kinematics, and GPU flight driver for
/// **Architecture C ("Split Caliber")** — currently prototyping desktop `PWR` (`zone == .battery && !hasBattery`).
///
/// Key geometric & physical invariants (verified at 120 Hz in `HistorySplitCaliberTests`):
/// - **I1/I2 (Disjoint In-Cell Containment)**: Every double-faced leaf (`4 pt` opaque Pass 1 `Scene3D` slab)
///   turns exclusively about a principal axis (`.x` or `.y`) through its own cell center, separated by `>= 0.6 pt`
///   gaps so adjacent leaves never overlap and all projected corners stay strictly inside `258 × 248 pt`
///   even under the `2.0°` breathing stage tilt.
/// - **I3 (Strict Z-Clearance)**:
///   - Hero foreground flywheel carriage rides at `z = +64.0` (`>= 4.9 pt` clear of max `59.1 pt` leaf half-sweep).
///   - Nine turning double-faced leaves sweep inside `z ∈ [-59.1, +59.1]`.
///   - Live running rear clockwork gear train sinks to `z <= -66.0` (`>= 6.9 pt` clear behind leaves), visible
///     through the opening leaf gaps during Beat 1 (`0.22–0.46 s`).
/// - **I4/I5/I6 (Rigid Mass Conservation & Zero Mirrored Text)**: Every solid maintains `scale == .one` and
///   `opacity == 1`; each leaf's Pass 1 `Scene3D` `4 pt` slab hardware-occludes its reverse face (`depth32Float`),
///   with the back face pre-mounted at `rotX = π` so it arrives `0°` right-side-up.
/// - **Coaxial Overshoot & Anticipation**: Built strictly from Swiftal 0.25.0's `.easeOut` & `.easeInOut`
///   using 2 nested coaxial `Surface3D`s (`1.5 × easeOut - 0.5 × easeInOut` = `+8.0%` detent slam;
///   `1.5 × easeInOut - 0.5 × easeOut` = `-10.2%` physical load-up recoil).
enum HistorySplitCaliber {
    static let layerPrefix = "history.sc."
    static let markerPrefix = "history.sc.marker."

    /// Total transformation budgets (`0.84 s` open / `0.56 s` exact reverse close).
    static let openDuration: Float = 0.84
    static let closeDuration: Float = 0.56

    /// Physical slab thickness (`4 pt`, `z ∈ [-2.0, +2.0]`) and inter-leaf gap (`0.6 pt`, `0.3 pt` per edge).
    static let slabThickness: Float = 4.0
    static let slabHalfDepth: Float = slabThickness * 0.5 // 2.0 pt
    static let faceOffsetZ: Float = 2.18
    static let cellGap: Float = 0.6

    /// Strict depth-stack planes during transformation (`+Z` toward viewer).
    static let heroCarriageZ: Float = 64.0
    /// Docks coaxially right in front of the opened `r22.5` outer flywheel well (`+2.90`) & converted `4 pt` slabs (`+2.18`).
    static let heroDockedZ: Float = 3.10
    static let rearSunkDeltaZ: Float = -48.0 // pushes `rear.small` (-18) -> -66.0, `rear.large` (-34) -> -82.0

    /// Subtle breathing stage tilt during the mid-move (`<= 2.0°` pitch, `<= 1.2°` yaw; returns to `0°` before lock).
    static let maxTiltPitch: Float = 2.0 * .pi / 180
    static let maxTiltYaw: Float = -1.2 * .pi / 180

    /// Prototype activation predicate: desktop `PWR` only (preserves all other 5 zones & laptop `BAT` until owner approves).
    static func isActive(zone: MetricID, hasBattery: Bool) -> Bool {
        zone == .battery && !hasBattery
    }

    // MARK: - 9-Leaf Partition Identifiers

    enum LeafID: String, CaseIterable, Hashable, Sendable {
        case b1Left = "b1.l"
        case b1Center = "b1.c"
        case b1Right = "b1.r"
        case mem = "mem"
        case cpu = "cpu"
        case gpu = "gpu"
        case ssd = "ssd"
        case net = "net"
        case pwr = "pwr"

        var outerID: String { HistorySplitCaliber.layerPrefix + "leaf." + rawValue + ".outer" }
        var innerID: String { HistorySplitCaliber.layerPrefix + "leaf." + rawValue + ".inner" }
        var slabID: String { HistorySplitCaliber.layerPrefix + "slab." + rawValue }
        var frontID: String { HistorySplitCaliber.layerPrefix + "front." + rawValue }
        var backID: String { HistorySplitCaliber.layerPrefix + "back." + rawValue }
    }

    /// Principal axis of a leaf's rotation (never diagonal — G2).
    enum PrincipalAxis: Equatable, Sendable {
        case x // horizontal center axis (pitch)
        case y // vertical center axis (yaw)
    }

    struct Leaf: Equatable, Sendable {
        let id: LeafID
        /// Disjoint cell rect inside `HistoryCaliberMachines.frame` (`7, 6, 244 × 236`), already inset by `cellGap / 2`.
        let rect: Rect2D
        /// Exact untrimmed partition cell rect (used for seam flange placement).
        let cell: Rect2D
        let axis: PrincipalAxis
        /// Opening timing window `(start, duration)` in seconds.
        let openStart: Float
        let openDuration: Float
        /// Reverse closing timing window `(start, duration)` in seconds.
        let closeStart: Float
        let closeDuration: Float

        var outerID: String { id.outerID }
        var innerID: String { id.innerID }
        var slabID: String { id.slabID }
        var frontID: String { id.frontID }
        var backID: String { id.backID }

        var anchor: SIMD3<Float> {
            let stage = HistoryBoard.size
            return SIMD3(rect.midX / stage.width, rect.midY / stage.height, 0)
        }

        /// Maximum Z-depth swept by this `4 pt` slab during a 180°+ overshoot turn about its center axis.
        var sweptHalfDepth: Float {
            let halfSpan = (axis == .x ? rect.height : rect.width) * 0.5
            return hypot(halfSpan, HistorySplitCaliber.slabHalfDepth)
        }
    }

    /// Fixed bounded spatial layer IDs for the Split Caliber rig (rear, stage tilt, 9×2 leaf joints, hero carriage, bay gate, sparks).
    enum RigLayer: Hashable, Sendable {
        case tiltIn
        case tiltOut
        case rearShift
        case rearBurst
        case bayGate
        case heroTranslateX
        case heroTranslateY
        case heroLiftZ
        case heroCockOuter
        case heroCockInner
        case heroRoll1
        case heroRoll2
        case dockSparkIn
        case dockSparkOut
        case valveSparkIn
        case valveSparkOut
        case heroDockZ

        var id: String {
            let suffix: String = switch self {
            case .tiltIn: "tilt.in"
            case .tiltOut: "tilt.out"
            case .rearShift: "rear.shift"
            case .rearBurst: "rear.burst"
            case .bayGate: "bay.gate"
            case .heroTranslateX: "hero.tx"
            case .heroTranslateY: "hero.ty"
            case .heroLiftZ: "hero.tz"
            case .heroCockOuter: "hero.cock.outer"
            case .heroCockInner: "hero.cock.inner"
            case .heroRoll1: "hero.roll1"
            case .heroRoll2: "hero.roll2"
            case .dockSparkIn: "spark.dock.in"
            case .dockSparkOut: "spark.dock.out"
            case .valveSparkIn: "spark.valve.in"
            case .valveSparkOut: "spark.valve.out"
            case .heroDockZ: "hero.dock.z"
            }
            return HistorySplitCaliber.layerPrefix + suffix
        }
    }

    // MARK: - Partition Builder (0, 1, 2, 3+ Fans)

    /// Computes disjoint, non-overlapping leaves tiling the full `244 × 236 pt` watch caliber (`HistoryCaliberMachines.frame`)
    /// so every cut passes strictly between tiles and B1 instruments.
    static func leaves(for board: HistoryBoard) -> [Leaf] {
        let f = HistoryCaliberMachines.frame // (7, 6, 244, 236) -> maxX 251, maxY 242
        let pad = cellGap * 0.5

        let cpu = board.packages[.cpu].map(Rect2D.init) ?? Rect2D(x: 80.6, y: 102.2, width: 96.8, height: 41.5)
        let gpu = board.packages[.gpu].map(Rect2D.init) ?? Rect2D(x: 80.6, y: 149.8, width: 96.8, height: 30.8)
        let mem = board.packages[.memory].map(Rect2D.init) ?? Rect2D(x: 19.3, y: 102.2, width: 49.6, height: 78.3)
        let ssd = board.packages[.disk].map(Rect2D.init) ?? Rect2D(x: 189.1, y: 102.2, width: 49.6, height: 78.3)
        let net = board.packages[.network].map(Rect2D.init) ?? Rect2D(x: 24.0, y: 188.0, width: 99.1, height: 39.0)
        let pwr = board.packages[.battery].map(Rect2D.init) ?? Rect2D(x: 134.9, y: 188.0, width: 99.1, height: 39.0)

        let b1Bottom: Float = board.instruments.map { Float($0.maxY) }
            ?? (board.clock.center.y + board.clock.radius)
        let yTop = max(f.y + 38.0, min(cpu.y - 2.0, (b1Bottom + cpu.y) * 0.5))
        let yMid = (cpu.maxY + gpu.y) * 0.5
        let yBot = (max(gpu.maxY, mem.maxY) + min(net.y, pwr.y)) * 0.5
        let xLeft = (mem.maxX + cpu.x) * 0.5
        let xRight = (cpu.maxX + ssd.x) * 0.5
        let xMidBot = (net.maxX + pwr.x) * 0.5

        func makeLeaf(_ id: LeafID, _ cell: Rect2D, axis: PrincipalAxis,
                      openStart: Float, openDuration: Float = 0.22,
                      closeStart: Float, closeDuration: Float = 0.20) -> Leaf {
            let insetRect = Rect2D(
                x: cell.x + pad,
                y: cell.y + pad,
                width: max(2, cell.width - cellGap),
                height: max(2, cell.height - cellGap)
            )
            return Leaf(id: id, rect: insetRect, cell: cell, axis: axis,
                        openStart: openStart, openDuration: openDuration,
                        closeStart: closeStart, closeDuration: closeDuration)
        }

        var result: [Leaf] = []

        // Top B1 band (`y: f.y ... yTop`): Stroke 3 (`0.34–0.60 s` open / `0.14–0.36 s` reverse close).
        if board.rotors.isEmpty {
            let b1CutX = f.midX
            result.append(makeLeaf(.b1Left, Rect2D(x: f.x, y: f.y, width: b1CutX - f.x, height: yTop - f.y),
                                   axis: .x, openStart: 0.34, closeStart: 0.16))
            result.append(makeLeaf(.b1Right, Rect2D(x: b1CutX, y: f.y, width: f.maxX - b1CutX, height: yTop - f.y),
                                   axis: .x, openStart: 0.37, closeStart: 0.14))
        } else {
            let rotorLeft = Float(board.rotors.first?.minX ?? CGFloat(f.x + 62))
            let rotorRight = Float(board.rotors.last?.maxX ?? CGFloat(f.maxX - 62))
            let xB1L: Float = if board.clusters.count == 2 {
                (Float(board.clusters[0].maxX) + rotorLeft) * 0.5
            } else {
                max(f.x + 36, min(f.x + 86, rotorLeft - 3.0))
            }
            let xB1R: Float = if board.clusters.count == 2 {
                (rotorRight + Float(board.clusters[1].minX)) * 0.5
            } else {
                min(f.maxX - 36, max(f.maxX - 86, rotorRight + 3.0))
            }
            result.append(makeLeaf(.b1Left, Rect2D(x: f.x, y: f.y, width: xB1L - f.x, height: yTop - f.y),
                                   axis: .x, openStart: 0.34, closeStart: 0.18))
            result.append(makeLeaf(.b1Center, Rect2D(x: xB1L, y: f.y, width: xB1R - xB1L, height: yTop - f.y),
                                   axis: .x, openStart: 0.36, closeStart: 0.16))
            result.append(makeLeaf(.b1Right, Rect2D(x: xB1R, y: f.y, width: f.maxX - xB1R, height: yTop - f.y),
                                   axis: .x, openStart: 0.38, closeStart: 0.14))
        }

        // Middle band (`y: yTop ... yBot`):
        // - Stroke 1 right flank (`.ssd`: `0.15 s`)
        // - Stroke 2 central heart (`.gpu`: `0.22 s`, `.mem`: `0.24 s`, `.cpu`: `0.26 s`) — exposes live rear clockwork!
        result.append(makeLeaf(.mem, Rect2D(x: f.x, y: yTop, width: xLeft - f.x, height: yBot - yTop),
                               axis: .x, openStart: 0.24, closeStart: 0.24))
        result.append(makeLeaf(.cpu, Rect2D(x: xLeft, y: yTop, width: xRight - xLeft, height: yMid - yTop),
                               axis: .x, openStart: 0.26, closeStart: 0.22))
        result.append(makeLeaf(.gpu, Rect2D(x: xLeft, y: yMid, width: xRight - xLeft, height: yBot - yMid),
                               axis: .x, openStart: 0.22, closeStart: 0.26))
        result.append(makeLeaf(.ssd, Rect2D(x: xRight, y: yTop, width: f.maxX - xRight, height: yBot - yTop),
                               axis: .x, openStart: 0.15, closeStart: 0.30))

        // Bottom band (`y: yBot ... f.maxY`): Stroke 1 ignition (`0.10–0.13 s` open / `0.32–0.36 s` reverse close).
        result.append(makeLeaf(.net, Rect2D(x: f.x, y: yBot, width: xMidBot - f.x, height: f.maxY - yBot),
                               axis: .x, openStart: 0.13, closeStart: 0.32))
        result.append(makeLeaf(.pwr, Rect2D(x: xMidBot, y: yBot, width: f.maxX - xMidBot, height: f.maxY - yBot),
                               axis: .x, openStart: 0.10, closeStart: 0.35))

        return result
    }

    // MARK: - Coaxial 2-Layer Cubic Curve Math (Zero Engine Changes)

    /// Evaluates one of Swiftal 0.25.0's three native GPU timing curves (`GPUMotion.swift:227-249`).
    static func evalCurve(_ curve: GPUTimingCurve, u raw: Float) -> Float {
        let u = min(1, max(0, raw))
        switch curve {
        case .linear: return u
        case .easeInOut: return u * u * (3 - 2 * u)
        case .easeOut:
            let inv = 1 - u
            return 1 - inv * inv * inv
        }
    }

    /// Synthesizes `+8.0%` overshoot & detent slam (`1.5 * easeOut - 0.5 * easeInOut`, peak `1.080` at `u = 0.60`).
    static func evalOvershoot(u: Float) -> Float {
        1.5 * evalCurve(.easeOut, u: u) - 0.5 * evalCurve(.easeInOut, u: u)
    }

    /// Synthesizes `-10.2%` physical load-up anticipation recoil (`1.5 * easeInOut - 0.5 * easeOut`, trough `-0.102` at `u = 0.14`).
    static func evalAnticipation(u: Float) -> Float {
        1.5 * evalCurve(.easeInOut, u: u) - 0.5 * evalCurve(.easeOut, u: u)
    }

    /// Coaxial outer + inner `Transform3D` pair for a leaf turning `0 -> π` with `+8%` detent slam on open
    /// (`outer = +1.5π easeOut`, `inner = -0.5π easeInOut` → net `180°`, peak `194.4°`).
    static func leafTransforms(for leaf: Leaf, open: Bool) -> (outer: Transform3D, inner: Transform3D) {
        let a = leaf.anchor
        guard open else {
            return (Transform3D(anchor: a), Transform3D(anchor: a))
        }
        let outerAngle: Float = 1.5 * .pi
        let innerAngle: Float = -0.5 * .pi
        switch leaf.axis {
        case .x:
            return (
                Transform3D(rotationEuler: SIMD3(outerAngle, 0, 0), anchor: a),
                Transform3D(rotationEuler: SIMD3(innerAngle, 0, 0), anchor: a)
            )
        case .y:
            return (
                Transform3D(rotationEuler: SIMD3(0, outerAngle, 0), anchor: a),
                Transform3D(rotationEuler: SIMD3(0, innerAngle, 0), anchor: a)
            )
        }
    }

    // MARK: - PWR Hero Flywheel Exact No-Slip Rolling Kinematics

    struct HeroFlywheel: Equatable, Sendable {
        /// Exact center of the closed `HistoryEngine` flywheel inside `HistoryBoard.size` (`~153, 207`).
        let closedCenter: Point2D
        /// Radius of the closed `HistoryEngine` flywheel (`14.4 pt`).
        let closedRadius: Float
        /// Exact center of the opened `PWR` flywheel inside `HistoryBoard.size` (`50.0, 75.5`).
        let openedCenter: Point2D
        /// Radius of the opened `PWR` outer flywheel rim (`22.5 pt`).
        let openedRadius: Float
        /// Horizontal roll leg (`closedCenter -> (openedCenter.x, closedCenter.y)`).
        let leg1DeltaX: Float
        /// Vertical climb leg (`(openedCenter.x, closedCenter.y) -> openedCenter`).
        let leg2DeltaY: Float
        /// Exact no-slip roll angle along Leg 1 (`Δθ = Δx / r`, negative = counter-clockwise rolling left).
        let roll1Radians: Float
        /// Exact no-slip climb angle along Leg 2 (`Δθ = Δy / r`, rolling up along left vertical rack).
        let roll2Radians: Float

        var closedAnchor: SIMD3<Float> {
            let stage = HistoryBoard.size
            return SIMD3(closedCenter.x / stage.width, closedCenter.y / stage.height, 0)
        }

        /// Timing windows for the hero flywheel's 4-beat life (`open` and exact reverse `close`).
        static let cockWindow = HistoryProcessBayGeometry.StageWindow(start: 0.00, duration: 0.14, curve: .easeInOut)
        static let liftWindow = HistoryProcessBayGeometry.StageWindow(start: 0.00, duration: 0.12, curve: .easeOut)
        static let leg1Window = HistoryProcessBayGeometry.StageWindow(start: 0.16, duration: 0.24, curve: .easeInOut)
        static let leg2Window = HistoryProcessBayGeometry.StageWindow(start: 0.38, duration: 0.24, curve: .easeInOut)
        static let dockWindow = HistoryProcessBayGeometry.StageWindow(start: 0.62, duration: 0.14, curve: .easeOut)

        static let closeUndockWindow = HistoryProcessBayGeometry.StageWindow(start: 0.02, duration: 0.10, curve: .easeOut)
        static let closeLeg2Window = HistoryProcessBayGeometry.StageWindow(start: 0.14, duration: 0.18, curve: .easeInOut)
        static let closeLeg1Window = HistoryProcessBayGeometry.StageWindow(start: 0.30, duration: 0.18, curve: .easeInOut)
        static let closeSeatWindow = HistoryProcessBayGeometry.StageWindow(start: 0.46, duration: 0.10, curve: .easeInOut)

        init(board: HistoryBoard) {
            let pwrRect = board.packages[.battery].map(Rect2D.init)
                ?? Rect2D(x: 134.9, y: 188.0, width: 99.1, height: 39.0)
            let engine = HistoryEngine(frame: pwrRect, level: 0.5, hot: false, rotor: GPURotor())
            let cCenter = engine.wheel.center
            let cRadius = engine.wheel.radius // 14.4 pt
            // Opened `PWR` flywheel mount matches `HistoryCaliberMachines.drawBATPart` exact geometry:
            // `bed = (15, 39, 228, 195)`, `engineBox = (19, 43, 220, 68)`, `flyC = (19 + 31, 77 - 1.5) = (50, 75.5)`.
            let bed = Rect2D(x: HistoryCaliberMachines.frame.x + 8, y: HistoryCaliberMachines.frame.y + 33,
                             width: HistoryCaliberMachines.frame.width - 16, height: HistoryCaliberMachines.frame.height - 41)
            let engineBox = Rect2D(x: bed.x + 4, y: bed.y + 4, width: bed.width - 8, height: 68)
            let oCenter = Point2D(x: engineBox.x + 31.0, y: engineBox.midY - 1.5)
            let dx = oCenter.x - cCenter.x
            let dy = oCenter.y - cCenter.y
            self.closedCenter = cCenter
            self.closedRadius = cRadius
            self.openedCenter = oCenter
            self.openedRadius = 22.5
            self.leg1DeltaX = dx
            self.leg2DeltaY = dy
            // Pure no-slip rack-and-pinion rolling (`θ = s / r`): rolling left on bottom rack turns CCW (-);
            // climbing up on left rack turns CW (+).
            self.roll1Radians = dx / cRadius
            self.roll2Radians = -dy / cRadius
        }
    }

    // MARK: - Marker Encoding

    static func markerID(closing: Bool, swapping: Bool = false) -> String {
        markerPrefix + "pwr." + (swapping ? "swapping" : closing ? "closing" : "open")
    }

    static func parseMarker(from scene: RenderScene) -> (closing: Bool, swapping: Bool)? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(markerPrefix) else { continue }
            let rest = String(id.dropFirst(markerPrefix.count))
            let parts = rest.split(separator: ".", maxSplits: 1)
            guard parts.count == 2 else { continue }
            return (parts[1] != "open", parts[1] == "swapping")
        }
        return nil
    }

    // MARK: - Flight Generator (Shared by Live Drive & 120 Hz Verification Tests)

    /// Generates the complete GPU `SpatialTransition` schedule for opening or exact-reverse closing
    /// of the desktop `PWR` Split Caliber prototype.
    static func flights(board: HistoryBoard,
                        open: Bool,
                        compressed: Bool = false,
                        at now: Double,
                        livePoses: [String: Transform3D] = [:]) -> [SpatialTransition] {
        let scale: Float = compressed ? (HistoryProcessBayGeometry.swapFoldDuration / closeDuration) : 1.0
        let allLeaves = leaves(for: board)
        let hero = HeroFlywheel(board: board)
        let centerAnchor = SIMD3<Float>(0.5, 0.5, 0)
        let heroAnchor = hero.closedAnchor
        var out: [SpatialTransition] = []

        func flight(_ id: String,
                    from defaultFrom: Transform3D,
                    to: Transform3D,
                    start: Float,
                    duration: Float,
                    curve: GPUTimingCurve) {
            var startPose = livePoses[id] ?? defaultFrom
            startPose.anchor = to.anchor
            let t = GPUTimeline(startTime: now + Double(start * scale),
                                duration: max(0.01, duration * scale),
                                curve: curve)
            out.append(SpatialTransition(id: id, from: startPose, to: to, timeline: t))
        }

        // 1. Subtle 2.0° breathing stage tilt (rises early to show 4 pt brass slab edges, returns to 0.0° before lock).
        let tiltPeak = Transform3D(rotationEuler: SIMD3(maxTiltPitch, maxTiltYaw, 0), anchor: centerAnchor)
        let tiltUndo = Transform3D(rotationEuler: SIMD3(-maxTiltPitch, -maxTiltYaw, 0), anchor: centerAnchor)
        if open {
            flight(RigLayer.tiltIn.id, from: Transform3D(anchor: centerAnchor), to: tiltPeak,
                   start: 0.02, duration: 0.30, curve: .easeOut)
            flight(RigLayer.tiltOut.id, from: Transform3D(anchor: centerAnchor), to: tiltUndo,
                   start: 0.52, duration: 0.28, curve: .easeInOut)
        } else {
            flight(RigLayer.tiltIn.id, from: tiltPeak, to: Transform3D(anchor: centerAnchor),
                   start: 0.04, duration: 0.24, curve: .easeOut)
            flight(RigLayer.tiltOut.id, from: tiltUndo, to: Transform3D(anchor: centerAnchor),
                   start: 0.26, duration: 0.26, curve: .easeInOut)
        }

        // 2. Rear running clockwork gear train sinks strictly clear (`z <= -66`) & fires high-torque `+4π` burst spin!
        let rearSunk = Transform3D(translation: SIMD3(0, 0, rearSunkDeltaZ), anchor: centerAnchor, depthBrightness: 0.85)
        let rearSpin = Transform3D(rotationEuler: SIMD3(0, 0, 4.0 * .pi), anchor: centerAnchor)
        if open {
            flight(RigLayer.rearShift.id, from: Transform3D(anchor: centerAnchor), to: rearSunk,
                   start: 0.00, duration: 0.14, curve: .easeOut)
            flight(RigLayer.rearBurst.id, from: Transform3D(anchor: centerAnchor), to: rearSpin,
                   start: 0.06, duration: 0.62, curve: .easeOut)
        } else {
            flight(RigLayer.rearShift.id, from: rearSunk, to: Transform3D(anchor: centerAnchor),
                   start: 0.38, duration: 0.16, curve: .easeInOut)
            flight(RigLayer.rearBurst.id, from: rearSpin, to: Transform3D(anchor: centerAnchor),
                   start: 0.06, duration: 0.44, curve: .easeOut)
        }

        // 3. Nine disjoint 4 pt double-faced leaves with coaxial `+8%` overshoot slam (`+270° easeOut` + `-90° easeInOut`).
        for leaf in allLeaves {
            let closed = leafTransforms(for: leaf, open: false)
            let opened = leafTransforms(for: leaf, open: true)
            if open {
                flight(leaf.outerID, from: closed.outer, to: opened.outer,
                       start: leaf.openStart, duration: leaf.openDuration, curve: .easeOut)
                flight(leaf.innerID, from: closed.inner, to: opened.inner,
                       start: leaf.openStart, duration: leaf.openDuration, curve: .easeInOut)
            } else {
                flight(leaf.outerID, from: opened.outer, to: closed.outer,
                       start: leaf.closeStart, duration: leaf.closeDuration, curve: .easeInOut)
                flight(leaf.innerID, from: opened.inner, to: closed.inner,
                       start: leaf.closeStart, duration: leaf.closeDuration, curve: .easeOut)
            }
        }

        // 4. Hero PWR Flywheel (`r14.4`) — stays live in foreground, cocks back to TDC (`-10.2%` anticipation),
        //    rolls without slipping along Leg 1 (left) & Leg 2 (up), and docks coaxially into the `r22.5` hub!
        let txClosed = Transform3D(anchor: centerAnchor)
        let txOpened = Transform3D(translation: SIMD3(hero.leg1DeltaX, 0, 0), anchor: centerAnchor)
        let tyClosed = Transform3D(anchor: centerAnchor)
        let tyOpened = Transform3D(translation: SIMD3(0, hero.leg2DeltaY, 0), anchor: centerAnchor)
        let tzRest = Transform3D(translation: SIMD3(0, 0, 2.6), anchor: centerAnchor)
        let tzElevated = Transform3D(translation: SIMD3(0, 0, heroCarriageZ), anchor: centerAnchor)
        let tzDocked = Transform3D(translation: SIMD3(0, 0, heroDockedZ), anchor: centerAnchor)

        // Coaxial cock anticipation (`-32°` back before forward thrust, net `0` at end):
        let cockAngle: Float = -32.0 * .pi / 180
        let cockOuterDone = Transform3D(rotationEuler: SIMD3(0, 0, cockAngle * 1.5), anchor: heroAnchor)
        let cockInnerDone = Transform3D(rotationEuler: SIMD3(0, 0, -cockAngle * 1.5), anchor: heroAnchor)
        let roll1Done = Transform3D(rotationEuler: SIMD3(0, 0, hero.roll1Radians), anchor: heroAnchor)
        let roll2Done = Transform3D(rotationEuler: SIMD3(0, 0, hero.roll2Radians), anchor: heroAnchor)

        if open {
            // Beat 0: Cock back + lift to foreground carriage Z = +64.
            flight(RigLayer.heroCockOuter.id, from: Transform3D(anchor: heroAnchor), to: cockOuterDone,
                   start: HeroFlywheel.cockWindow.start, duration: HeroFlywheel.cockWindow.duration, curve: .easeOut)
            flight(RigLayer.heroCockInner.id, from: Transform3D(anchor: heroAnchor), to: cockInnerDone,
                   start: HeroFlywheel.cockWindow.start, duration: HeroFlywheel.cockWindow.duration, curve: .easeInOut)
            // Two-stage Z-carriage: `heroLiftZ` rises from +2.6 -> +64 at Beat 0, then settles to docked `-1.25` via `heroTranslateY` Z component!
            // Putting the dock Z-drop on `heroTranslateY` (0.60..0.76 s via `heroLiftZ` vs `heroTranslateY`? Keep Z strictly separate!):
            // `heroLiftZ`: +2.6 -> +64 (0.00..0.12 s); `heroTranslateX`: carries `dx` (0.16..0.40 s);
            // `heroTranslateY`: carries `dy` (0.38..0.62 s); `rackGuide`: shows temporary brass rolling rack during travel.
            // To lower from +64 -> -1.25 cleanly AFTER Leg 2 finishes (`0.60..0.76 s`), `heroTranslateX` stays at `z=0`,
            // `heroLiftZ` moves `+2.6 -> +64`, and `heroCockOuter` carries the `-65.25` dock drop? NO — `heroCockOuter` ends at 0.14 s!
            // Put `dockDeltaZ = heroDockedZ - heroCarriageZ` (`-65.25`) on `heroRoll2`'s parent or on `heroRoll2` itself?
            // Even cleaner: `heroRoll2` runs `0.38..0.62 s`, and we put `heroLiftZ` = `+2.6 -> +64.0` (`0.00..0.12 s`),
            // while `heroTranslateY` does `dy` (`0.38..0.62 s`), AND `dockDrop`? Let's make `heroCockInner` stay pure spin and
            // run `heroLiftZ` (`0.00..0.12`: `+2.6 -> +64.0`) + `dockSpark` (`0.68..0.84`) + put `dockDeltaZ` on `heroRoll2`?
            // Wait: if `heroRoll2` lowers Z during `0.38..0.62`, at `0.48 s` leaves in `b1Left` are still at `0.34..0.56 s`!
            // So `hero` MUST stay at `z = +64.0` until `0.58 s` (AFTER ALL 9 leaves clear `0.58 s`!) and drop to `-1.25` during `0.60..0.74 s`!
            // How? Use `heroCockOuter` (0.00..0.14) for cock, `heroLiftZ` for `0.00..0.12` (`+2.6 -> +64`), and `heroCockInner`? No,
            // give `dockZ` its own clean dedicated joint `RigLayer.rackGuide`? Even cleaner: `heroLiftZ` lifts to `+64`, and
            // `heroTranslateX` carries `0` Z, while `heroTranslateY` carries `0` Z, and we add `heroDockZ` (`0.60..0.74`: `0 -> -65.25`)!
            flight(RigLayer.heroLiftZ.id, from: tzRest, to: tzElevated,
                   start: HeroFlywheel.liftWindow.start, duration: HeroFlywheel.liftWindow.duration, curve: .easeOut)
            flight(RigLayer.heroTranslateX.id, from: txClosed, to: txOpened,
                   start: HeroFlywheel.leg1Window.start, duration: HeroFlywheel.leg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll1.id, from: Transform3D(anchor: heroAnchor), to: roll1Done,
                   start: HeroFlywheel.leg1Window.start, duration: HeroFlywheel.leg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroTranslateY.id, from: tyClosed, to: tyOpened,
                   start: HeroFlywheel.leg2Window.start, duration: HeroFlywheel.leg2Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll2.id, from: Transform3D(anchor: heroAnchor), to: roll2Done,
                   start: HeroFlywheel.leg2Window.start, duration: HeroFlywheel.leg2Window.duration, curve: .easeInOut)
            // Dedicated post-leaf dock descent (`0.60..0.76 s`): hero stays at `z = +64.0` until all 9 leaves finish at `0.58 s`!
            flight(RigLayer.heroDockZ.id, from: Transform3D(anchor: centerAnchor),
                   to: Transform3D(translation: SIMD3(0, 0, heroDockedZ - heroCarriageZ), anchor: centerAnchor),
                   start: HeroFlywheel.dockWindow.start, duration: HeroFlywheel.dockWindow.duration, curve: .easeOut)
        } else {
            // Exact reverse close: undock straight out to `z = +64` FIRST (`0.04..0.16 s`) before leaves start closing!
            flight(RigLayer.heroDockZ.id,
                   from: Transform3D(translation: SIMD3(0, 0, heroDockedZ - heroCarriageZ), anchor: centerAnchor),
                   to: Transform3D(anchor: centerAnchor),
                   start: HeroFlywheel.closeUndockWindow.start, duration: HeroFlywheel.closeUndockWindow.duration, curve: .easeOut)
            flight(RigLayer.heroTranslateY.id, from: tyOpened, to: tyClosed,
                   start: HeroFlywheel.closeLeg2Window.start, duration: HeroFlywheel.closeLeg2Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll2.id, from: roll2Done, to: Transform3D(anchor: heroAnchor),
                   start: HeroFlywheel.closeLeg2Window.start, duration: HeroFlywheel.closeLeg2Window.duration, curve: .easeInOut)
            flight(RigLayer.heroTranslateX.id, from: txOpened, to: txClosed,
                   start: HeroFlywheel.closeLeg1Window.start, duration: HeroFlywheel.closeLeg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll1.id, from: roll1Done, to: Transform3D(anchor: heroAnchor),
                   start: HeroFlywheel.closeLeg1Window.start, duration: HeroFlywheel.closeLeg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroLiftZ.id, from: tzElevated, to: tzRest,
                   start: HeroFlywheel.closeSeatWindow.start, duration: HeroFlywheel.closeSeatWindow.duration, curve: .easeInOut)
            flight(RigLayer.heroCockOuter.id, from: cockOuterDone, to: Transform3D(anchor: heroAnchor),
                   start: 0.44, duration: 0.10, curve: .easeInOut)
            flight(RigLayer.heroCockInner.id, from: cockInnerDone, to: Transform3D(anchor: heroAnchor),
                   start: 0.44, duration: 0.10, curve: .easeInOut)
        }

        // 2b. Bay depth gate: keeps stowed `PWR` sub-assemblies behind the opaque rear case plate (`z = -90`)
        //     during the leaf turn so the roaring rear clockwork stays 100% uncluttered, then lifts to `z = 0`
        //     behind the newly bolted 4 pt chassis walls (`0.48..0.52 s` open / `0.10..0.14 s` close).
        let bayGateStowed = Transform3D(translation: SIMD3(0, 0, -90.0), anchor: centerAnchor)
        let bayGateReady = Transform3D(anchor: centerAnchor)
        if open {
            flight(RigLayer.bayGate.id, from: bayGateStowed, to: bayGateReady,
                   start: 0.48, duration: 0.04, curve: .easeOut)
        } else {
            flight(RigLayer.bayGate.id, from: bayGateReady, to: bayGateStowed,
                   start: 0.10, duration: 0.04, curve: .easeInOut)
        }

        // 5. Detent lock-in light/spark flashes using a nested On/Off gate (`In`: 0 -> 1 at 0.68 s, `Out`: 1 -> 0 at 0.70..0.84 s)
        //    so sparks are strictly `opacity == 0` at `t = 0.00..0.67 s`, flash crisply on docking, and vanish by `0.84 s`.
        let dockAnchor = SIMD3<Float>(hero.openedCenter.x / HistoryBoard.size.width,
                                      hero.openedCenter.y / HistoryBoard.size.height, 0)
        let valveAnchor = SIMD3<Float>((HistoryCaliberMachines.frame.midX + 16.0) / HistoryBoard.size.width,
                                       (HistoryCaliberMachines.frame.y + 33.0 + 78.0) / HistoryBoard.size.height, 0)
        let dockInOff = Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: dockAnchor, opacity: 0)
        let dockInOn = Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: dockAnchor, opacity: 0.95)
        let dockOutStart = Transform3D(scale: .one, anchor: dockAnchor, opacity: 1.0)
        let dockOutEnd = Transform3D(rotationEuler: SIMD3(0, 0, 0.55), scale: SIMD3(repeating: 1.25), anchor: dockAnchor, opacity: 0)

        let valveInOff = Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: valveAnchor, opacity: 0)
        let valveInOn = Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: valveAnchor, opacity: 0.95)
        let valveOutStart = Transform3D(scale: .one, anchor: valveAnchor, opacity: 1.0)
        let valveOutEnd = Transform3D(rotationEuler: SIMD3(0, 0, -0.55), scale: SIMD3(repeating: 1.25), anchor: valveAnchor, opacity: 0)

        if open {
            flight(RigLayer.dockSparkIn.id, from: dockInOff, to: dockInOn, start: 0.68, duration: 0.04, curve: .easeOut)
            flight(RigLayer.dockSparkOut.id, from: dockOutStart, to: dockOutEnd, start: 0.70, duration: 0.14, curve: .easeOut)
            flight(RigLayer.valveSparkIn.id, from: valveInOff, to: valveInOn, start: 0.64, duration: 0.04, curve: .easeOut)
            flight(RigLayer.valveSparkOut.id, from: valveOutStart, to: valveOutEnd, start: 0.66, duration: 0.14, curve: .easeOut)
        } else {
            flight(RigLayer.dockSparkIn.id, from: dockInOff, to: dockInOff, start: 0.00, duration: 0.01, curve: .linear)
            flight(RigLayer.dockSparkOut.id, from: dockOutEnd, to: dockOutEnd, start: 0.00, duration: 0.01, curve: .linear)
            flight(RigLayer.valveSparkIn.id, from: valveInOff, to: valveInOff, start: 0.00, duration: 0.01, curve: .linear)
            flight(RigLayer.valveSparkOut.id, from: valveOutEnd, to: valveOutEnd, start: 0.00, duration: 0.01, curve: .linear)
        }

        return out
    }
}

/// GPU-only spatial flight driver for `HistorySplitCaliber` (`history.sc.*` layers).
/// Confined to the serial layout queue of one `SwiftalEngine` (`0` layout passes, `0` timers, no locks).
final class HistorySplitCaliberDrive: @unchecked Sendable {
    private struct Key: Equatable {
        let closing: Bool
        let swapping: Bool
    }

    private var active: Key?
    private var flights: [String: SpatialTransition] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let hasSplitLayers = scene.spatialLayers.contains { $0.id.hasPrefix(HistorySplitCaliber.layerPrefix) }
        guard hasSplitLayers, let marker = HistorySplitCaliber.parseMarker(from: scene) else {
            active = nil
            flights.removeAll()
            return []
        }

        let next = Key(closing: marker.closing, swapping: marker.swapping)
        guard next != active else {
            // Live telemetry refresh while open or mid-flight must NOT restart any active GPU flight (Invariant I10).
            return []
        }

        let hadPrevious = active != nil
        active = next
        let board = Self.reconstructedBoard(from: scene)

        var livePoses: [String: Transform3D] = [:]
        if hadPrevious {
            for (id, prev) in flights {
                livePoses[id] = prev.transform(at: now)
            }
        }

        // Apply exact declared anchors from `scene.spatialLayers` so 0/1/2/3-fan boards pivot around exact rendered cell centers.
        let declaredAnchors = Dictionary(
            scene.spatialLayers.lazy.filter { $0.id.hasPrefix(HistorySplitCaliber.layerPrefix) }
                .map { ($0.id, $0.declared.anchor) }
        ) { $1 }
        var generated = HistorySplitCaliber.flights(
            board: board,
            open: !marker.closing,
            compressed: marker.swapping,
            at: now,
            livePoses: livePoses
        )
        // Also generate b1.c flights when rendered (1+ fans) even if fallback board had 0 fans.
        let hasB1Center = declaredAnchors[HistorySplitCaliber.LeafID.b1Center.outerID] != nil
        if hasB1Center, !generated.contains(where: { $0.id == HistorySplitCaliber.LeafID.b1Center.outerID }) {
            let a = declaredAnchors[HistorySplitCaliber.LeafID.b1Center.outerID] ?? SIMD3(0.5, 0.2, 0)
            let dummyLeaf = HistorySplitCaliber.Leaf(
                id: .b1Center, rect: .zero, cell: .zero, axis: .x,
                openStart: 0.36, openDuration: 0.22, closeStart: 0.12, closeDuration: 0.20
            )
            let scale: Float = marker.swapping ? (HistoryProcessBayGeometry.swapFoldDuration / HistorySplitCaliber.closeDuration) : 1.0
            let closedO = Transform3D(anchor: a)
            let closedI = Transform3D(anchor: a)
            let openedO = Transform3D(rotationEuler: SIMD3(1.5 * .pi, 0, 0), anchor: a)
            let openedI = Transform3D(rotationEuler: SIMD3(-0.5 * .pi, 0, 0), anchor: a)
            if !marker.closing {
                generated.append(SpatialTransition(id: dummyLeaf.outerID, from: livePoses[dummyLeaf.outerID] ?? closedO, to: openedO,
                                                   timeline: GPUTimeline(startTime: now + Double(dummyLeaf.openStart), duration: dummyLeaf.openDuration, curve: .easeOut)))
                generated.append(SpatialTransition(id: dummyLeaf.innerID, from: livePoses[dummyLeaf.innerID] ?? closedI, to: openedI,
                                                   timeline: GPUTimeline(startTime: now + Double(dummyLeaf.openStart), duration: dummyLeaf.openDuration, curve: .easeInOut)))
            } else {
                generated.append(SpatialTransition(id: dummyLeaf.outerID, from: livePoses[dummyLeaf.outerID] ?? openedO, to: closedO,
                                                   timeline: GPUTimeline(startTime: now + Double(dummyLeaf.closeStart * scale), duration: dummyLeaf.closeDuration * scale, curve: .easeInOut)))
                generated.append(SpatialTransition(id: dummyLeaf.innerID, from: livePoses[dummyLeaf.innerID] ?? openedI, to: closedI,
                                                   timeline: GPUTimeline(startTime: now + Double(dummyLeaf.closeStart * scale), duration: dummyLeaf.closeDuration * scale, curve: .easeOut)))
            }
        }
        for i in generated.indices {
            if let a = declaredAnchors[generated[i].id] {
                generated[i].from.anchor = a
                generated[i].to.anchor = a
            }
            flights[generated[i].id] = generated[i]
        }
        return generated
    }

    private static func reconstructedBoard(from scene: RenderScene) -> HistoryBoard {
        guard let vp = scene.viewports3D.first(where: { $0.id == HistoryBoard.viewportID }) else {
            return HistoryBoard(nil)
        }
        let base = HistoryBoard(nil)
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
        return packages.count == MetricID.allCases.count ? HistoryBoard(packages: packages, base: base) : base
    }
}
