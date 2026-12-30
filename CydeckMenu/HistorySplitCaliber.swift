import CydeckCore
import Foundation
import Swiftal
import simd

/// Pure geometry, coaxial kinetic curves, per-zone 3-stroke leaf waves, hero organ kinematics, and GPU flight driver
/// for **Architecture C ("Split Caliber")** across all 6 DEM B2 zones (`CPU`, `MEM`, `GPU`, `SSD`, `NET`, desktop
/// `PWR`, and laptop `BAT`).
///
/// Key geometric & physical invariants (verified at 120 Hz across all 6 zones × 0/1/2/3 fans in `HistorySplitCaliberTests`):
/// - **I1/I2 (Disjoint In-Cell Containment)**: Every double-faced leaf (`4 pt` opaque Pass 1 `Scene3D` slab)
///   turns exclusively about a principal axis (`.x` or `.y`) through its own cell center, separated by `>= 0.6 pt`
///   gaps so adjacent leaves never overlap and all projected corners stay strictly inside `258 × 248 pt`
///   even under the `2.0°` breathing stage tilt.
/// - **I3 (Strict Z-Clearance)**:
///   - Hero foreground organ carriage rides at `z = +64.0` (`>= 4.9 pt` clear of max `59.1 pt` leaf half-sweep).
///   - Nine turning double-faced leaves sweep inside `z ∈ [-59.1, +59.1]`.
///   - Live running rear clockwork gear train sinks to `z <= -66.0` (`>= 6.9 pt` clear behind leaves), visible
///     through the opening leaf gaps during Beats 1–2 (`0.15–0.48 s`).
/// - **I4/I5/I6 (Rigid Mass Conservation & Zero Mirrored Text)**: Every solid maintains `scale == .one` and
///   `opacity == 1`; each leaf's Pass 1 `Scene3D` `4 pt` double-capped slab hardware-occludes its reverse face
///   (`depth32Float`), with the back face pre-mounted at `π` about the leaf's principal axis so it arrives `0°` upright.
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
    /// Visible L-shaped brass transfer rack rail plane (`2.0 pt` behind Hero `+64.0`, `>= 2.9 pt` clear of max leaf sweep `59.1`).
    static let transferRailZ: Float = 62.0
    /// Stowed strictly behind the continuous Pass 1 `rear.caseplate` (`-38..-40` closed, `-86..-88` sunk open)
    /// so it is 100% hardware-occluded at every pixel including inter-leaf gaps (`scale == .one, opacity == 1`)!
    static let transferRailStowedZ: Float = -92.0
    /// Docks coaxially right in front of the opened `.seed` cradle (`+2.90`) & converted `4 pt` slabs (`+2.18`).
    static let heroDockedZ: Float = 3.10
    static let rearSunkDeltaZ: Float = -48.0 // pushes `rear.small` (-18) -> -66.0, `rear.large` (-34) -> -82.0

    /// Subtle breathing stage tilt during the mid-move (`<= 2.0°` pitch, `<= 1.2°` yaw; returns to `0°` before lock).
    static let maxTiltPitch: Float = 2.0 * .pi / 180
    static let maxTiltYaw: Float = -1.2 * .pi / 180

    /// Split Caliber is active for all 6 DEM B2 zones (desktop `PWR` and laptop `BAT` included).
    static func isActive(zone: MetricID, hasBattery: Bool) -> Bool {
        _ = (zone, hasBattery)
        return true
    }

    /// True when the zone mounts its opened machine's structural sub-chassis skeleton directly onto the reverse side
    /// of the 9 turning leaves AND deploys a physical brass transfer guide rail for its rigid 1:1 Hero Organ.
    static func hasIntegralBackSkeleton(zone: MetricID) -> Bool {
        _ = zone
        return true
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

        var metric: MetricID? {
            switch self {
            case .mem: .memory
            case .cpu: .cpu
            case .gpu: .gpu
            case .ssd: .disk
            case .net: .network
            case .pwr: .battery
            case .b1Left, .b1Center, .b1Right: nil
            }
        }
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
        case transferRailDeploy
        case transferRailRetract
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
        // Dedicated 2-axis telescoping crossbar bloom layers (`SSD` only, strictly `scale == .one`):
        // 6 vertical column bars + 12 vertical telescoping sleeves, and 6 horizontal row bars + 12 horizontal sleeves.
        case ssdCol(Int)
        case ssdColUp(Int)
        case ssdColDn(Int)
        case ssdRow(Int)
        case ssdRowL(Int)
        case ssdRowR(Int)
        // Dedicated 2-tube telescoping pneumatic trunk layers (`NET` only, strictly `scale == .one`):
        // tube 0 (cyan Receive -> top trunk `y = 49`) & tube 1 (amber Send -> bottom trunk `y = 224`).
        case netTube(Int)
        case netTubeL(Int)
        case netTubeR(Int)
        // Secondary co-hero layers for `PWR` (right Watt centrifugal governor + telescoping drive stem)
        // and laptop `BAT` (left mainspring barrel + telescoping arbor pin), strictly `scale == .one`.
        case pwrCoHero
        case pwrCoStem

        var id: String {
            let suffix: String = switch self {
            case .tiltIn: "tilt.in"
            case .tiltOut: "tilt.out"
            case .rearShift: "rear.shift"
            case .rearBurst: "rear.burst"
            case .bayGate: "bay.gate"
            case .transferRailDeploy: "rail.deploy"
            case .transferRailRetract: "rail.retract"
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
            case .ssdCol(let i): "ssd.col.\(i)"
            case .ssdColUp(let i): "ssd.col.\(i).up"
            case .ssdColDn(let i): "ssd.col.\(i).dn"
            case .ssdRow(let i): "ssd.row.\(i)"
            case .ssdRowL(let i): "ssd.row.\(i).l"
            case .ssdRowR(let i): "ssd.row.\(i).r"
            case .netTube(let i): "net.tube.\(i)"
            case .netTubeL(let i): "net.tube.\(i).l"
            case .netTubeR(let i): "net.tube.\(i).r"
            case .pwrCoHero: "pwr.co"
            case .pwrCoStem: "pwr.co.stem"
            }
            return HistorySplitCaliber.layerPrefix + suffix
        }
    }

    // MARK: - Per-Zone Leaf Schedule & Axis Grammar

    /// Zone-unique 3-stroke wave timing & principal axis (`openStart` ∈ `[0.10, 0.38]`, `closeStart` ∈ `[0.14, 0.35]`)
    /// so every B2 zone radiates out from its own clicked tile with distinct shutter axes (`.x` horizontal flaps,
    /// `.y` vertical flank doors on `.mem`/`.ssd` for central/lateral zones).
    private static func leafSchedule(for id: LeafID, zone: MetricID) -> (axis: PrincipalAxis, openStart: Float, closeStart: Float) {
        switch zone {
        case .cpu:
            // Crisp radial explosion from `.cpu` outward (`0.08..0.54 s`); `.mem` & `.ssd` swing on vertical `.y` flank hinges!
            switch id {
            case .cpu:      return (.x, 0.08, 0.35)
            case .gpu:      return (.x, 0.12, 0.32)
            case .mem:      return (.y, 0.17, 0.26)
            case .ssd:      return (.y, 0.17, 0.26)
            case .b1Center: return (.x, 0.21, 0.22)
            case .b1Left:   return (.x, 0.27, 0.18)
            case .b1Right:  return (.x, 0.27, 0.18)
            case .net:      return (.x, 0.31, 0.14)
            case .pwr:      return (.x, 0.31, 0.14)
            }

        case .memory:
            // Crisp left-to-right Babbage-Zuse shutter wave starting from `.mem` vertical gate!
            switch id {
            case .mem:      return (.y, 0.08, 0.35)
            case .net:      return (.x, 0.12, 0.32)
            case .b1Left:   return (.x, 0.14, 0.30)
            case .cpu:      return (.x, 0.19, 0.25)
            case .gpu:      return (.x, 0.21, 0.23)
            case .b1Center: return (.x, 0.23, 0.21)
            case .ssd:      return (.y, 0.28, 0.18)
            case .pwr:      return (.x, 0.30, 0.16)
            case .b1Right:  return (.x, 0.32, 0.14)
            }

        case .gpu:
            // Symmetrical cinema-aperture opening centered on `.gpu` (`0.08..0.54 s`): vertical `.y` wings part cleanly!
            switch id {
            case .gpu:      return (.x, 0.08, 0.35)
            case .cpu:      return (.x, 0.12, 0.32)
            case .mem:      return (.y, 0.17, 0.26)
            case .ssd:      return (.y, 0.17, 0.26)
            case .net:      return (.x, 0.23, 0.20)
            case .pwr:      return (.x, 0.23, 0.20)
            case .b1Center: return (.x, 0.28, 0.17)
            case .b1Left:   return (.x, 0.31, 0.14)
            case .b1Right:  return (.x, 0.31, 0.14)
            }

        case .disk:
            // Crisp right-to-left shutter bank cascade starting from `.ssd` vertical louvers (`0.08..0.54 s`)!
            switch id {
            case .ssd:      return (.y, 0.08, 0.35)
            case .pwr:      return (.x, 0.12, 0.32)
            case .b1Right:  return (.x, 0.14, 0.30)
            case .cpu:      return (.x, 0.19, 0.25)
            case .gpu:      return (.x, 0.21, 0.23)
            case .b1Center: return (.x, 0.23, 0.21)
            case .mem:      return (.y, 0.28, 0.18)
            case .net:      return (.x, 0.30, 0.16)
            case .b1Left:   return (.x, 0.32, 0.14)
            }

        case .network:
            // Bottom-left pneumatic pressure surge radiating diagonally upward from `.net`!
            switch id {
            case .net:      return (.x, 0.10, 0.35)
            case .pwr:      return (.x, 0.13, 0.32)
            case .mem:      return (.y, 0.15, 0.30)
            case .gpu:      return (.x, 0.22, 0.26)
            case .cpu:      return (.x, 0.24, 0.24)
            case .ssd:      return (.y, 0.26, 0.22)
            case .b1Left:   return (.x, 0.34, 0.18)
            case .b1Center: return (.x, 0.36, 0.16)
            case .b1Right:  return (.x, 0.38, 0.14)
            }

        case .battery:
            // Bottom-right steam/fusee ignition wave (original owner-approved PWR choreography).
            switch id {
            case .pwr:      return (.x, 0.10, 0.35)
            case .net:      return (.x, 0.13, 0.32)
            case .ssd:      return (.x, 0.15, 0.30)
            case .gpu:      return (.x, 0.22, 0.26)
            case .mem:      return (.x, 0.24, 0.24)
            case .cpu:      return (.x, 0.26, 0.22)
            case .b1Left:   return (.x, 0.34, 0.18)
            case .b1Center: return (.x, 0.36, 0.16)
            case .b1Right:  return (.x, 0.38, 0.14)
            }
        }
    }

    // MARK: - Partition Builder (0, 1, 2, 3+ Fans × All 6 Zones)

    /// Computes disjoint, non-overlapping leaves tiling the full `244 × 236 pt` watch caliber (`HistoryCaliberMachines.frame`)
    /// so every cut passes strictly between tiles and B1 instruments, scheduled with `zone`'s unique 3-stroke wave.
    static func leaves(for board: HistoryBoard, zone: MetricID = .battery) -> [Leaf] {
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

        func makeLeaf(_ id: LeafID, _ cell: Rect2D) -> Leaf {
            let sched = leafSchedule(for: id, zone: zone)
            let insetRect = Rect2D(
                x: cell.x + pad,
                y: cell.y + pad,
                width: max(2, cell.width - cellGap),
                height: max(2, cell.height - cellGap)
            )
            return Leaf(id: id, rect: insetRect, cell: cell, axis: sched.axis,
                        openStart: sched.openStart, openDuration: 0.22,
                        closeStart: sched.closeStart, closeDuration: 0.20)
        }

        var result: [Leaf] = []

        if board.rotors.isEmpty {
            let b1CutX = f.midX
            result.append(makeLeaf(.b1Left, Rect2D(x: f.x, y: f.y, width: b1CutX - f.x, height: yTop - f.y)))
            result.append(makeLeaf(.b1Right, Rect2D(x: b1CutX, y: f.y, width: f.maxX - b1CutX, height: yTop - f.y)))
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
            result.append(makeLeaf(.b1Left, Rect2D(x: f.x, y: f.y, width: xB1L - f.x, height: yTop - f.y)))
            result.append(makeLeaf(.b1Center, Rect2D(x: xB1L, y: f.y, width: xB1R - xB1L, height: yTop - f.y)))
            result.append(makeLeaf(.b1Right, Rect2D(x: xB1R, y: f.y, width: f.maxX - xB1R, height: yTop - f.y)))
        }

        result.append(makeLeaf(.mem, Rect2D(x: f.x, y: yTop, width: xLeft - f.x, height: yBot - yTop)))
        result.append(makeLeaf(.cpu, Rect2D(x: xLeft, y: yTop, width: xRight - xLeft, height: yMid - yTop)))
        result.append(makeLeaf(.gpu, Rect2D(x: xLeft, y: yMid, width: xRight - xLeft, height: yBot - yMid)))
        result.append(makeLeaf(.ssd, Rect2D(x: xRight, y: yTop, width: f.maxX - xRight, height: yBot - yTop)))
        result.append(makeLeaf(.net, Rect2D(x: f.x, y: yBot, width: xMidBot - f.x, height: f.maxY - yBot)))
        result.append(makeLeaf(.pwr, Rect2D(x: xMidBot, y: yBot, width: f.maxX - xMidBot, height: f.maxY - yBot)))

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

    // MARK: - Per-Zone Hero Organ Kinematics (Exact Closed Tile -> Exact Opened Mount)

    struct HeroKinematics: Equatable, Sendable {
        let zone: MetricID
        let hasBattery: Bool
        /// Exact center of the closed hero organ inside `HistoryBoard.size`.
        let closedCenter: Point2D
        /// Characteristic radius (used for exact no-slip rolling where applicable).
        let closedRadius: Float
        /// Exact center of the opened machine docking cradle inside `HistoryBoard.size`.
        let openedCenter: Point2D
        /// Secondary detent coupling spark coordinate (gearbox, fulcrum, condenser, crank, valve).
        let secondarySparkCenter: Point2D
        /// Horizontal translation leg (`closedCenter -> (openedCenter.x, closedCenter.y)`).
        let leg1DeltaX: Float
        /// Vertical translation leg (`(openedCenter.x, closedCenter.y) -> openedCenter`).
        let leg2DeltaY: Float
        /// Z-rotation during Leg 1 (exact no-slip roll `Δx / r`, bayonet turn, or `0`).
        let roll1Radians: Float
        /// Z-rotation during Leg 2 (exact no-slip climb `-Δy / r`, 90° shutter pivot, or `0`).
        let roll2Radians: Float
        /// Physical load-up anticipation cock angle before forward launch.
        let cockAngleRadians: Float

        var closedAnchor: SIMD3<Float> {
            let stage = HistoryBoard.size
            return SIMD3(closedCenter.x / stage.width, closedCenter.y / stage.height, 0)
        }

        /// Timing windows for the hero organ's 4-beat life (`open` and exact reverse `close`).
        static let cockWindow = HistoryProcessBayGeometry.StageWindow(start: 0.00, duration: 0.14, curve: .easeInOut)
        static let liftWindow = HistoryProcessBayGeometry.StageWindow(start: 0.00, duration: 0.12, curve: .easeOut)
        static let leg1Window = HistoryProcessBayGeometry.StageWindow(start: 0.16, duration: 0.24, curve: .easeInOut)
        static let leg2Window = HistoryProcessBayGeometry.StageWindow(start: 0.38, duration: 0.24, curve: .easeInOut)
        static let dockWindow = HistoryProcessBayGeometry.StageWindow(start: 0.62, duration: 0.14, curve: .easeOut)

        static let closeUndockWindow = HistoryProcessBayGeometry.StageWindow(start: 0.02, duration: 0.10, curve: .easeOut)
        static let closeLeg2Window = HistoryProcessBayGeometry.StageWindow(start: 0.14, duration: 0.18, curve: .easeInOut)
        static let closeLeg1Window = HistoryProcessBayGeometry.StageWindow(start: 0.30, duration: 0.18, curve: .easeInOut)
        static let closeSeatWindow = HistoryProcessBayGeometry.StageWindow(start: 0.46, duration: 0.10, curve: .easeInOut)

        init(zone: MetricID, board: HistoryBoard, hasBattery: Bool = false, memoryLevel: Float = 0.5) {
            self.zone = zone
            self.hasBattery = hasBattery
            let bed = Rect2D(x: HistoryCaliberMachines.frame.x + 8, y: HistoryCaliberMachines.frame.y + 33,
                             width: HistoryCaliberMachines.frame.width - 16, height: HistoryCaliberMachines.frame.height - 41)

            switch zone {
            case .cpu:
                let box = board.packages[.cpu].map(Rect2D.init) ?? Rect2D(x: 80.6, y: 102.2, width: 96.8, height: 41.5)
                let calc = HistoryCalculator(frame: box, level: 0.5, hot: false, rotor: GPURotor(), blurred: false, still: true)
                let cCenter = calc.drumCenter
                // Exact 1:1 shared `HistoryCaliberMachines.cpuLayout` headstock/tailstock cradle (0.00 px dock jump!).
                let cpuL = HistoryCaliberMachines.cpuLayout(closedBox: box)
                let oCenter = cpuL.drumCenter
                self.closedCenter = cCenter
                self.closedRadius = calc.drumRadius
                self.openedCenter = oCenter
                self.secondarySparkCenter = Point2D(x: cpuL.splineX, y: cpuL.axleY) // 90° bevel miter gearbox
                self.leg1DeltaX = oCenter.x - cCenter.x
                self.leg2DeltaY = oCenter.y - cCenter.y
                // Leibniz drum stays horizontal while hoisting up twin vertical lead-screw elevator rails (net 0° turn).
                self.roll1Radians = 0
                self.roll2Radians = 0
                self.cockAngleRadians = -10.0 * .pi / 180

            case .memory:
                let box = board.packages[.memory].map(Rect2D.init) ?? Rect2D(x: 19.3, y: 102.2, width: 49.6, height: 78.3)
                let cam = HistoryCamStack(frame: box, level: memoryLevel, hot: false, pressure: nil, rotor: GPURotor())
                // Exact live center of the Main Panel `HistoryCamStack` 12-tooth brass address-selector wheel (0 px jump!).
                let cCenter = cam.liveWheelCenter
                // Exact shared deterministic docking saddle center on the opened `MEM` Clamp Yoke (0 px error at any RAM %!).
                let memLayout = HistoryCaliberMachines.memLayout(load: Double(memoryLevel))
                let oCenter = memLayout.wheelCenter
                self.closedCenter = cCenter
                self.closedRadius = HistoryCamStack.pressWheelRadius
                self.openedCenter = oCenter
                self.secondarySparkCenter = Point2D(x: memLayout.fulcrumX, y: memLayout.clampJawY) // lead-screw watermark jewel
                self.leg1DeltaX = oCenter.x - cCenter.x
                self.leg2DeltaY = oCenter.y - cCenter.y
                // Meshes continuously along BOTH legs of the toothed brass L-rail (+90° Leg 1 + +270° Leg 2 = full 360°!).
                self.roll1Radians = 0.5 * .pi
                self.roll2Radians = 1.5 * .pi
                self.cockAngleRadians = -28.0 * .pi / 180

            case .gpu:
                let box = board.packages[.gpu].map(Rect2D.init) ?? Rect2D(x: 80.6, y: 149.8, width: 96.8, height: 30.8)
                let proj = HistoryProjector(frame: box, level: 0.5, hot: false, contrast: false)
                let cCenter = proj.center
                // Exact 1:1 shared `HistoryCaliberMachines.gpuLayout` PL-mount turret center (0.00 px dock jump!).
                let gpuL = HistoryCaliberMachines.gpuLayout(closedBox: box)
                let oCenter = gpuL.center
                self.closedCenter = cCenter
                self.closedRadius = proj.radius
                self.openedCenter = oCenter
                self.secondarySparkCenter = Point2D(x: gpuL.center.x, y: gpuL.strip.y - 2.0) // 35 mm film gate snout lock
                self.leg1DeltaX = oCenter.x - cCenter.x
                self.leg2DeltaY = oCenter.y - cCenter.y
                // Bayonet optical mount lock: twists +180° during Leg 1 + +180° during Leg 2 (full 360° precision lock).
                self.roll1Radians = .pi
                self.roll2Radians = .pi
                self.cockAngleRadians = -32.0 * .pi / 180

            case .disk:
                let box = board.packages[.disk].map(Rect2D.init) ?? Rect2D(x: 189.1, y: 102.2, width: 49.6, height: 78.3)
                let cb = HistoryCrossbar(frame: box, level: memoryLevel, hot: false)
                let ssdL = HistoryCaliberMachines.ssdLayout(closedBox: box)
                let cCenter = cb.well.center
                let oCenter = Point2D(x: ssdL.rowBarMidX, y: ssdL.colMidY)
                self.closedCenter = cCenter
                self.closedRadius = cb.well.width * 0.5
                self.openedCenter = oCenter
                self.secondarySparkCenter = Point2D(x: ssdL.rowBarMidX, y: ssdL.capBarY) // upper 24-latch capacity rail lock
                self.leg1DeltaX = oCenter.x - cCenter.x
                self.leg2DeltaY = oCenter.y - cCenter.y
                // 2-axis telescoping crossbar stays strictly orthogonal (`0°` turn, `scale == .one`).
                self.roll1Radians = 0
                self.roll2Radians = 0
                self.cockAngleRadians = 0

            case .network:
                let box = board.packages[.network].map(Rect2D.init) ?? Rect2D(x: 24.0, y: 188.0, width: 99.1, height: 39.0)
                let post = HistoryPost(frame: box, inlet: 0.5, outlet: 0.5, still: true, belts: [GPURotor(), GPURotor()])
                let netL = HistoryCaliberMachines.netLayout()
                let cCenter = Point2D(x: (post.run.from + post.run.to) * 0.5, y: (post.axis(0) + post.axis(1)) * 0.5)
                let oCenter = Point2D(x: netL.trunkMidX, y: (netL.topTrunkY + netL.botTrunkY) * 0.5)
                self.closedCenter = cCenter
                self.closedRadius = (post.run.to - post.run.from) * 0.5
                self.openedCenter = oCenter
                self.secondarySparkCenter = Point2D(x: netL.trunkMidX, y: netL.topTrunkY) // top cyan Receive trunk lock
                self.leg1DeltaX = oCenter.x - cCenter.x
                self.leg2DeltaY = oCenter.y - cCenter.y
                // Twin pneumatic tubes stay strictly horizontal (`0°` turn, `scale == .one`) as they split & telescope!
                self.roll1Radians = 0
                self.roll2Radians = 0
                self.cockAngleRadians = 0

            case .battery:
                let pwrRect = board.packages[.battery].map(Rect2D.init)
                    ?? Rect2D(x: 134.9, y: 188.0, width: 99.1, height: 39.0)
                let p = HistoryCaliberMachines.pwrLayout()
                let cCenter: Point2D
                let cRadius: Float
                let oCenter: Point2D
                if hasBattery {
                    let fusee = HistoryFusee(frame: pwrRect, level: 0.5, hot: false, rotor: GPURotor(), blurred: false)
                    cCenter = fusee.wheelCenter
                    cRadius = HistoryFusee.wheelRadius // 9.6 pt
                    oCenter = p.fuseeWheelCenter // (145.0, 101.0) right beneath hyperboloid fusee cone!
                    self.secondarySparkCenter = Point2D(x: p.barrelX, y: p.barrelMidY)
                } else {
                    let engine = HistoryEngine(frame: pwrRect, level: 0.5, hot: false, rotor: GPURotor())
                    cCenter = engine.wheel.center
                    cRadius = engine.wheel.radius // 14.4 pt
                    oCenter = p.flyCenter // (50.0, 75.5)
                    self.secondarySparkCenter = Point2D(x: p.govX, y: p.govTopY) // right Watt governor crown lock
                }
                let dx = oCenter.x - cCenter.x
                let dy = oCenter.y - cCenter.y
                self.closedCenter = cCenter
                self.closedRadius = cRadius
                self.openedCenter = oCenter
                self.leg1DeltaX = dx
                self.leg2DeltaY = dy
                // Pure no-slip rack-and-pinion rolling (`θ = s / r`): left on bottom rack = CCW (-); up on left rack = CW (+).
                self.roll1Radians = dx / cRadius
                self.roll2Radians = -dy / cRadius
                self.cockAngleRadians = -32.0 * .pi / 180
            }
        }
    }

    /// Back-compatible alias for desktop `PWR` flywheel tests.
    typealias HeroFlywheel = HeroKinematics

    // MARK: - Marker Encoding

    static func markerID(zone: MetricID, hasBattery: Bool = false, memoryLevel: Float = 0.5,
                         closing: Bool, swapping: Bool = false) -> String {
        let mode = hasBattery ? "bat" : "ac"
        let pct = Int((min(1, max(0, memoryLevel)) * 100).rounded())
        let phase = swapping ? "swapping" : closing ? "closing" : "open"
        return markerPrefix + zone.rawValue + "." + mode + ".\(pct)." + phase
    }

    static func parseMarker(from scene: RenderScene) -> (zone: MetricID, hasBattery: Bool, memoryLevel: Float, closing: Bool, swapping: Bool)? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(markerPrefix) else { continue }
            let rest = String(id.dropFirst(markerPrefix.count))
            let parts = rest.split(separator: ".")
            guard parts.count == 4, let zone = MetricID(rawValue: String(parts[0])) else { continue }
            let memLevel = Float(Int(parts[2]) ?? 50) / 100.0
            return (zone, parts[1] == "bat", memLevel, parts[3] != "open", parts[3] == "swapping")
        }
        return nil
    }

    // MARK: - Flight Generator (Shared by Live Drive & 120 Hz Verification Tests)

    /// Generates the complete GPU `SpatialTransition` schedule for opening or exact-reverse closing
    /// of any DEM B2 zone (`CPU`, `MEM`, `GPU`, `SSD`, `NET`, desktop `PWR`, laptop `BAT`).
    static func flights(zone: MetricID = .battery,
                        hasBattery: Bool = false,
                        memoryLevel: Float = 0.5,
                        board: HistoryBoard,
                        open: Bool,
                        compressed: Bool = false,
                        at now: Double,
                        livePoses: [String: Transform3D] = [:]) -> [SpatialTransition] {
        let scale: Float = compressed ? (HistoryProcessBayGeometry.swapFoldDuration / closeDuration) : 1.0
        let allLeaves = leaves(for: board, zone: zone)
        let hero = HeroKinematics(zone: zone, board: board, hasBattery: hasBattery, memoryLevel: memoryLevel)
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

        // 2b. Bay depth gate: keeps stowed sub-assemblies behind the opaque rear case plate (`z = -90`)
        //     during the leaf turn so the roaring rear clockwork stays 100% uncluttered, then lifts to `z = 0`
        //     behind the newly bolted 4 pt chassis walls (`0.48..0.52 s` open / `0.10..0.14 s` close).
        let bayGateStowed = Transform3D(translation: SIMD3(0, 0, -90.0), anchor: centerAnchor)
        let bayGateReady = Transform3D(anchor: centerAnchor)
        let gateStart: Float = hasIntegralBackSkeleton(zone: zone) ? 0.47 : 0.48
        if open {
            flight(RigLayer.bayGate.id, from: bayGateStowed, to: bayGateReady,
                   start: gateStart, duration: 0.04, curve: .easeOut)
        } else {
            flight(RigLayer.bayGate.id, from: bayGateReady, to: bayGateStowed,
                   start: 0.10, duration: 0.04, curve: .easeInOut)
        }

        // 2c. Physical L-shaped brass transfer rack rail (strictly `scale == .one, opacity == 1`, hardware-occluded
        //     inside the solid 4 pt slabs at `z = -1.5` at rest, thrusting out to `z = +62.0` behind the Hero Organ
        //     during transit, and retracting back into the newly bolted 4 pt chassis on docking!).
        let railStowed = Transform3D(translation: SIMD3(0, 0, transferRailStowedZ), anchor: centerAnchor)
        let railActive = Transform3D(translation: SIMD3(0, 0, transferRailZ), anchor: centerAnchor)
        let railRetractIdle = Transform3D(anchor: centerAnchor)
        let railRetracted = Transform3D(translation: SIMD3(0, 0, transferRailStowedZ - transferRailZ), anchor: centerAnchor)
        if open {
            flight(RigLayer.transferRailDeploy.id, from: railStowed, to: railActive,
                   start: 0.00, duration: 0.12, curve: .easeOut)
            flight(RigLayer.transferRailRetract.id, from: railRetractIdle, to: railRetracted,
                   start: 0.60, duration: 0.08, curve: .easeInOut)
        } else {
            flight(RigLayer.transferRailRetract.id, from: railRetracted, to: railRetractIdle,
                   start: 0.02, duration: 0.10, curve: .easeOut)
            flight(RigLayer.transferRailDeploy.id, from: railActive, to: railStowed,
                   start: 0.46, duration: 0.10, curve: .easeInOut)
        }

        // 3. Nine disjoint 4 pt double-faced leaves with zone-unique 3-stroke wave & coaxial `+8%` overshoot slam.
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

        // 4. Foreground Hero Organ — stays live in foreground (`z = +64.0`), cocks back (`-10.2%` anticipation),
        //    travels along Leg 1 (X) & Leg 2 (Y) with zone-specific kinematics, and docks coaxially (`z = +3.10`)!
        let txClosed = Transform3D(anchor: centerAnchor)
        let txOpened = Transform3D(translation: SIMD3(hero.leg1DeltaX, 0, 0), anchor: centerAnchor)
        let tyClosed = Transform3D(anchor: centerAnchor)
        let tyOpened = Transform3D(translation: SIMD3(0, hero.leg2DeltaY, 0), anchor: centerAnchor)
        let tzRest = Transform3D(translation: SIMD3(0, 0, 2.6), anchor: centerAnchor)
        let tzElevated = Transform3D(translation: SIMD3(0, 0, heroCarriageZ), anchor: centerAnchor)

        let cockAngle = hero.cockAngleRadians
        let cockOuterDone = Transform3D(rotationEuler: SIMD3(0, 0, cockAngle * 1.5), anchor: heroAnchor)
        let cockInnerDone = Transform3D(rotationEuler: SIMD3(0, 0, -cockAngle * 1.5), anchor: heroAnchor)
        let roll1Done = Transform3D(rotationEuler: SIMD3(0, 0, hero.roll1Radians), anchor: heroAnchor)
        let roll2Done = Transform3D(rotationEuler: SIMD3(0, 0, hero.roll2Radians), anchor: heroAnchor)

        if open {
            flight(RigLayer.heroCockOuter.id, from: Transform3D(anchor: heroAnchor), to: cockOuterDone,
                   start: HeroKinematics.cockWindow.start, duration: HeroKinematics.cockWindow.duration, curve: .easeOut)
            flight(RigLayer.heroCockInner.id, from: Transform3D(anchor: heroAnchor), to: cockInnerDone,
                   start: HeroKinematics.cockWindow.start, duration: HeroKinematics.cockWindow.duration, curve: .easeInOut)
            flight(RigLayer.heroLiftZ.id, from: tzRest, to: tzElevated,
                   start: HeroKinematics.liftWindow.start, duration: HeroKinematics.liftWindow.duration, curve: .easeOut)
            flight(RigLayer.heroTranslateX.id, from: txClosed, to: txOpened,
                   start: HeroKinematics.leg1Window.start, duration: HeroKinematics.leg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll1.id, from: Transform3D(anchor: heroAnchor), to: roll1Done,
                   start: HeroKinematics.leg1Window.start, duration: HeroKinematics.leg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroTranslateY.id, from: tyClosed, to: tyOpened,
                   start: HeroKinematics.leg2Window.start, duration: HeroKinematics.leg2Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll2.id, from: Transform3D(anchor: heroAnchor), to: roll2Done,
                   start: HeroKinematics.leg2Window.start, duration: HeroKinematics.leg2Window.duration, curve: .easeInOut)
            flight(RigLayer.heroDockZ.id, from: Transform3D(anchor: centerAnchor),
                   to: Transform3D(translation: SIMD3(0, 0, heroDockedZ - heroCarriageZ), anchor: centerAnchor),
                   start: HeroKinematics.dockWindow.start, duration: HeroKinematics.dockWindow.duration, curve: .easeOut)
        } else {
            flight(RigLayer.heroDockZ.id,
                   from: Transform3D(translation: SIMD3(0, 0, heroDockedZ - heroCarriageZ), anchor: centerAnchor),
                   to: Transform3D(anchor: centerAnchor),
                   start: HeroKinematics.closeUndockWindow.start, duration: HeroKinematics.closeUndockWindow.duration, curve: .easeOut)
            flight(RigLayer.heroTranslateY.id, from: tyOpened, to: tyClosed,
                   start: HeroKinematics.closeLeg2Window.start, duration: HeroKinematics.closeLeg2Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll2.id, from: roll2Done, to: Transform3D(anchor: heroAnchor),
                   start: HeroKinematics.closeLeg2Window.start, duration: HeroKinematics.closeLeg2Window.duration, curve: .easeInOut)
            flight(RigLayer.heroTranslateX.id, from: txOpened, to: txClosed,
                   start: HeroKinematics.closeLeg1Window.start, duration: HeroKinematics.closeLeg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroRoll1.id, from: roll1Done, to: Transform3D(anchor: heroAnchor),
                   start: HeroKinematics.closeLeg1Window.start, duration: HeroKinematics.closeLeg1Window.duration, curve: .easeInOut)
            flight(RigLayer.heroLiftZ.id, from: tzElevated, to: tzRest,
                   start: HeroKinematics.closeSeatWindow.start, duration: HeroKinematics.closeSeatWindow.duration, curve: .easeInOut)
            flight(RigLayer.heroCockOuter.id, from: cockOuterDone, to: Transform3D(anchor: heroAnchor),
                   start: 0.44, duration: 0.10, curve: .easeInOut)
            flight(RigLayer.heroCockInner.id, from: cockInnerDone, to: Transform3D(anchor: heroAnchor),
                   start: 0.44, duration: 0.10, curve: .easeInOut)
        }

        // 5. Detent lock-in light/spark flashes using a nested On/Off gate (`In`: 0 -> 1 at 0.68 s, `Out`: 1 -> 0 at 0.70..0.84 s)
        //    so sparks are strictly `opacity == 0` at `t = 0.00..0.63 s`, flash crisply on docking, and vanish by `0.84 s`.
        let dockAnchor = SIMD3<Float>(hero.openedCenter.x / HistoryBoard.size.width,
                                      hero.openedCenter.y / HistoryBoard.size.height, 0)
        let secAnchor = SIMD3<Float>(hero.secondarySparkCenter.x / HistoryBoard.size.width,
                                     hero.secondarySparkCenter.y / HistoryBoard.size.height, 0)
        let dockInOff = Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: dockAnchor, opacity: 0)
        let dockInOn = Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: dockAnchor, opacity: 0.95)
        let dockOutStart = Transform3D(scale: .one, anchor: dockAnchor, opacity: 1.0)
        let dockOutEnd = Transform3D(rotationEuler: SIMD3(0, 0, 0.55), scale: SIMD3(repeating: 1.25), anchor: dockAnchor, opacity: 0)

        let secInOff = Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: secAnchor, opacity: 0)
        let secInOn = Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: secAnchor, opacity: 0.95)
        let secOutStart = Transform3D(scale: .one, anchor: secAnchor, opacity: 1.0)
        let secOutEnd = Transform3D(rotationEuler: SIMD3(0, 0, -0.55), scale: SIMD3(repeating: 1.25), anchor: secAnchor, opacity: 0)

        if open {
            flight(RigLayer.dockSparkIn.id, from: dockInOff, to: dockInOn, start: 0.68, duration: 0.04, curve: .easeOut)
            flight(RigLayer.dockSparkOut.id, from: dockOutStart, to: dockOutEnd, start: 0.70, duration: 0.14, curve: .easeOut)
            flight(RigLayer.valveSparkIn.id, from: secInOff, to: secInOn, start: 0.64, duration: 0.04, curve: .easeOut)
            flight(RigLayer.valveSparkOut.id, from: secOutStart, to: secOutEnd, start: 0.66, duration: 0.14, curve: .easeOut)
        } else {
            flight(RigLayer.dockSparkIn.id, from: dockInOff, to: dockInOff, start: 0.00, duration: 0.01, curve: .linear)
            flight(RigLayer.dockSparkOut.id, from: dockOutEnd, to: dockOutEnd, start: 0.00, duration: 0.01, curve: .linear)
            flight(RigLayer.valveSparkIn.id, from: secInOff, to: secInOff, start: 0.00, duration: 0.01, curve: .linear)
            flight(RigLayer.valveSparkOut.id, from: secOutEnd, to: secOutEnd, start: 0.00, duration: 0.01, curve: .linear)
        }

        // 6. Dedicated 2-Axis Telescoping Crossbar Bloom (`SSD` only, strictly `scale == .one`, `opacity == 1`):
        //    The 6 vertical column bars fan out along X while telescoping vertically (+38.5 / -38.5 pt),
        //    and the 6 horizontal row bars fan out along Y while telescoping horizontally (+27.0 / -27.0 pt)!
        if zone == .disk {
            let ssdBox = board.packages[.disk].map(Rect2D.init) ?? Rect2D(x: 189.1, y: 102.2, width: 49.6, height: 78.3)
            let cb = HistoryCrossbar(frame: ssdBox, level: memoryLevel, hot: false)
            let s = HistoryCaliberMachines.ssdLayout(closedBox: ssdBox)
            let colCenterDY = s.colMidY - cb.well.midY
            let colTeleDY: Float = 38.5
            let rowCenterDX = s.rowBarMidX - cb.well.midX
            let rowTeleDX: Float = 27.0
            let zeroPose = Transform3D(anchor: centerAnchor)

            for c in 0..<HistoryCrossbar.columns {
                let dx = s.colPostX[c] - cb.columnX(c)
                let colOpen = Transform3D(translation: SIMD3(dx, colCenterDY, 0), anchor: centerAnchor)
                let upOpen = Transform3D(translation: SIMD3(0, -colTeleDY, 0), anchor: centerAnchor)
                let dnOpen = Transform3D(translation: SIMD3(0, colTeleDY, 0), anchor: centerAnchor)
                let stagger = Float(HistoryCrossbar.columns - 1 - c) * 0.012
                if open {
                    flight(RigLayer.ssdCol(c).id, from: zeroPose, to: colOpen,
                           start: 0.10 + stagger, duration: 0.44, curve: .easeInOut)
                    flight(RigLayer.ssdColUp(c).id, from: zeroPose, to: upOpen,
                           start: 0.20 + stagger, duration: 0.40, curve: .easeOut)
                    flight(RigLayer.ssdColDn(c).id, from: zeroPose, to: dnOpen,
                           start: 0.20 + stagger, duration: 0.40, curve: .easeOut)
                } else {
                    flight(RigLayer.ssdColUp(c).id, from: upOpen, to: zeroPose,
                           start: 0.02 + stagger * 0.5, duration: 0.24, curve: .easeInOut)
                    flight(RigLayer.ssdColDn(c).id, from: dnOpen, to: zeroPose,
                           start: 0.02 + stagger * 0.5, duration: 0.24, curve: .easeInOut)
                    flight(RigLayer.ssdCol(c).id, from: colOpen, to: zeroPose,
                           start: 0.10 + stagger * 0.5, duration: 0.34, curve: .easeInOut)
                }
            }

            for r in 0..<6 {
                let rowIdx = cb.bloomRowIndex(r)
                let dy = s.rowDividerY[r] - cb.rowBarY(rowIdx)
                let rowOpen = Transform3D(translation: SIMD3(rowCenterDX, dy, 0), anchor: centerAnchor)
                let leftOpen = Transform3D(translation: SIMD3(-rowTeleDX, 0, 0), anchor: centerAnchor)
                let rightOpen = Transform3D(translation: SIMD3(rowTeleDX, 0, 0), anchor: centerAnchor)
                let stagger = Float(r) * 0.012
                if open {
                    flight(RigLayer.ssdRow(r).id, from: zeroPose, to: rowOpen,
                           start: 0.12 + stagger, duration: 0.44, curve: .easeInOut)
                    flight(RigLayer.ssdRowL(r).id, from: zeroPose, to: leftOpen,
                           start: 0.22 + stagger, duration: 0.38, curve: .easeOut)
                    flight(RigLayer.ssdRowR(r).id, from: zeroPose, to: rightOpen,
                           start: 0.22 + stagger, duration: 0.38, curve: .easeOut)
                } else {
                    flight(RigLayer.ssdRowL(r).id, from: leftOpen, to: zeroPose,
                           start: 0.02 + stagger * 0.5, duration: 0.24, curve: .easeInOut)
                    flight(RigLayer.ssdRowR(r).id, from: rightOpen, to: zeroPose,
                           start: 0.02 + stagger * 0.5, duration: 0.24, curve: .easeInOut)
                    flight(RigLayer.ssdRow(r).id, from: rowOpen, to: zeroPose,
                           start: 0.10 + stagger * 0.5, duration: 0.34, curve: .easeInOut)
                }
            }
        }

        // 7. Dedicated 2-Tube Telescoping Pneumatic Trunk Split (`NET` only, strictly `scale == .one`, `opacity == 1`):
        //    Upper Receive (`↓`, cyan) glass tube rises to `topTrunkY` (`49.0`) while Lower Send (`↑`, amber) tube
        //    drops to `botTrunkY` (`224.0`), each telescoping left flared mouth & right flange by `±43.7 pt`!
        if zone == .network {
            let netBox = board.packages[.network].map(Rect2D.init) ?? Rect2D(x: 24.0, y: 188.0, width: 99.1, height: 39.0)
            let post = HistoryPost(frame: netBox, inlet: 0.5, outlet: 0.5, still: true, belts: [GPURotor(), GPURotor()])
            let n = HistoryCaliberMachines.netLayout()
            let (a, b) = post.run
            let closedMidX = (a + b) * 0.5
            let dxCenter = n.trunkMidX - closedMidX
            let teleHalf = ((n.trunkX1 - n.trunkX0) - (b - a)) * 0.5 // +43.7 pt per side!
            let zeroPose = Transform3D(anchor: centerAnchor)
            let targetsY: [Float] = [n.topTrunkY, n.botTrunkY]

            for tube in 0..<2 {
                let dy = targetsY[tube] - post.axis(tube)
                let tubeOpen = Transform3D(translation: SIMD3(dxCenter, dy, 0), anchor: centerAnchor)
                let leftOpen = Transform3D(translation: SIMD3(-teleHalf, 0, 0), anchor: centerAnchor)
                let rightOpen = Transform3D(translation: SIMD3(teleHalf, 0, 0), anchor: centerAnchor)
                let stagger = Float(tube) * 0.03
                if open {
                    flight(RigLayer.netTube(tube).id, from: zeroPose, to: tubeOpen,
                           start: 0.10 + stagger, duration: 0.48, curve: .easeInOut)
                    flight(RigLayer.netTubeL(tube).id, from: zeroPose, to: leftOpen,
                           start: 0.22 + stagger, duration: 0.40, curve: .easeOut)
                    flight(RigLayer.netTubeR(tube).id, from: zeroPose, to: rightOpen,
                           start: 0.22 + stagger, duration: 0.40, curve: .easeOut)
                } else {
                    flight(RigLayer.netTubeL(tube).id, from: leftOpen, to: zeroPose,
                           start: 0.02 + stagger * 0.5, duration: 0.24, curve: .easeInOut)
                    flight(RigLayer.netTubeR(tube).id, from: rightOpen, to: zeroPose,
                           start: 0.02 + stagger * 0.5, duration: 0.24, curve: .easeInOut)
                    flight(RigLayer.netTube(tube).id, from: tubeOpen, to: zeroPose,
                           start: 0.10 + stagger * 0.5, duration: 0.36, curve: .easeInOut)
                }
            }
        }

        // 8. Dedicated Dual-Organ Co-Hero Lift (`PWR` right Watt Governor + telescoping drive stem;
        //    laptop `BAT` left Mainspring Barrel + telescoping arbor pin), rising simultaneously with the primary wheel!
        if zone == .battery {
            let pwrRect = board.packages[.battery].map(Rect2D.init)
                ?? Rect2D(x: 134.9, y: 188.0, width: 99.1, height: 39.0)
            let p = HistoryCaliberMachines.pwrLayout()
            let zeroPose = Transform3D(anchor: centerAnchor)
            let coOpen: Transform3D
            let stemOpen: Transform3D
            if hasBattery {
                let fusee = HistoryFusee(frame: pwrRect, level: 0.5, hot: false, rotor: GPURotor(), blurred: false)
                coOpen = Transform3D(translation: SIMD3(p.barrelX - fusee.barrelCenter.x,
                                                        p.barrelMidY - fusee.barrelCenter.y, 0),
                                     anchor: centerAnchor)
                stemOpen = Transform3D(translation: SIMD3(0, 14.0, 0), anchor: centerAnchor)
            } else {
                let engine = HistoryEngine(frame: pwrRect, level: 0.5, hot: false, rotor: GPURotor())
                let top = engine.governorSpindleTop
                coOpen = Transform3D(translation: SIMD3(p.govX - top.x, p.govTopY - top.y, 0), anchor: centerAnchor)
                // Telescoping lower steel drive stem extends `+26.0 pt` straight down into the cast-iron bevel gearbox!
                stemOpen = Transform3D(translation: SIMD3(0, 26.0, 0), anchor: centerAnchor)
            }
            if open {
                flight(RigLayer.pwrCoHero.id, from: zeroPose, to: coOpen,
                       start: 0.14, duration: 0.48, curve: .easeInOut)
                flight(RigLayer.pwrCoStem.id, from: zeroPose, to: stemOpen,
                       start: 0.28, duration: 0.34, curve: .easeOut)
            } else {
                flight(RigLayer.pwrCoStem.id, from: stemOpen, to: zeroPose,
                       start: 0.02, duration: 0.22, curve: .easeInOut)
                flight(RigLayer.pwrCoHero.id, from: coOpen, to: zeroPose,
                       start: 0.08, duration: 0.38, curve: .easeInOut)
            }
        }

        return out
    }
}

/// GPU-only spatial flight driver for `HistorySplitCaliber` (`history.sc.*` layers).
/// Confined to the serial layout queue of one `SwiftalEngine` (`0` layout passes, `0` timers, no locks).
final class HistorySplitCaliberDrive: @unchecked Sendable {
    private struct Key: Equatable {
        let zone: MetricID
        let hasBattery: Bool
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

        let next = Key(zone: marker.zone, hasBattery: marker.hasBattery,
                       closing: marker.closing, swapping: marker.swapping)
        guard next != active else {
            // Live telemetry refresh while open or mid-flight must NOT restart any active GPU flight (Invariant I10).
            return []
        }

        let sameZone = active?.zone == next.zone && active?.hasBattery == next.hasBattery
        active = next
        let board = Self.reconstructedBoard(from: scene)

        var livePoses: [String: Transform3D] = [:]
        if sameZone {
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
            zone: marker.zone,
            hasBattery: marker.hasBattery,
            memoryLevel: marker.memoryLevel,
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
            let b1CenterRef = HistorySplitCaliber.leaves(for: HistoryBoard(nil), zone: marker.zone)
                .first { $0.id == .b1Center }
            let openStart = b1CenterRef?.openStart ?? 0.36
            let closeStart = b1CenterRef?.closeStart ?? 0.16
            let scale: Float = marker.swapping ? (HistoryProcessBayGeometry.swapFoldDuration / HistorySplitCaliber.closeDuration) : 1.0
            let closedO = Transform3D(anchor: a)
            let closedI = Transform3D(anchor: a)
            let openedO = Transform3D(rotationEuler: SIMD3(1.5 * .pi, 0, 0), anchor: a)
            let openedI = Transform3D(rotationEuler: SIMD3(-0.5 * .pi, 0, 0), anchor: a)
            let outerID = HistorySplitCaliber.LeafID.b1Center.outerID
            let innerID = HistorySplitCaliber.LeafID.b1Center.innerID
            if !marker.closing {
                generated.append(SpatialTransition(id: outerID, from: livePoses[outerID] ?? closedO, to: openedO,
                                                   timeline: GPUTimeline(startTime: now + Double(openStart), duration: 0.22, curve: .easeOut)))
                generated.append(SpatialTransition(id: innerID, from: livePoses[innerID] ?? closedI, to: openedI,
                                                   timeline: GPUTimeline(startTime: now + Double(openStart), duration: 0.22, curve: .easeInOut)))
            } else {
                generated.append(SpatialTransition(id: outerID, from: livePoses[outerID] ?? openedO, to: closedO,
                                                   timeline: GPUTimeline(startTime: now + Double(closeStart * scale), duration: 0.20 * scale, curve: .easeInOut)))
                generated.append(SpatialTransition(id: innerID, from: livePoses[innerID] ?? openedI, to: closedI,
                                                   timeline: GPUTimeline(startTime: now + Double(closeStart * scale), duration: 0.20 * scale, curve: .easeOut)))
            }
        }
        flights.removeAll(keepingCapacity: true)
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
