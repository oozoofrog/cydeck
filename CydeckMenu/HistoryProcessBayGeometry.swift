import CydeckCore
import Foundation
import Swiftal
import simd

/// Pure geometry and 4-stage in-place caliber transformation specification for DEM's B2 per-zone process views.
/// When a B2 tile is clicked, non-selected board parts part outward/back on GPU (`HistoryCaliberParting`) and the
/// clicked tile itself transforms in-place inside the fixed `258 × 248 pt` watch stage (`280 pt` window — zero
/// separate lower panel, zero window resize jump). Every rigid component keeps exact `scale == .one` and `opacity == 1`.
struct HistoryProcessBayGeometry: Equatable, Sendable {
    static let viewportID = "history.bay"
    static let rowCount = 5
    /// Width of the `PROC`/`AGENT`/`ALERT` plinth bay (`x = 9...249`), matching the B2 tile span.
    static let bayX: Float = 9
    static let bayWidth: Float = 240
    /// In-place top of the `240 × 201 pt` workbench inside the `258 × 248 pt` watch stage (`280 pt` window ±0 px).
    static let bayTop: Float = 24.0
    /// Legacy 6 o'Clock PTO sole docking Y reserved exclusively for `HistoryUpdateBay` (`247.0 pt` in board coords).
    static let updateDockTop: Float = 247.0
    static let headerHeight: Float = 30
    static let headerGap: Float = 4
    static let rowHeight: Float = 31
    static let rowGap: Float = 3
    static let rowPitch: Float = rowHeight + rowGap
    static let bayHeight: Float = headerHeight + headerGap + Float(rowCount) * rowHeight + Float(rowCount - 1) * rowGap
    /// In-place orthographic stage matching `HistoryBoard.size` (`258 × 248 pt`) — no extra lower panel extension.
    static let expandedStageSize = HistoryBoard.size
    /// Panel window height stays locked at the closed watch height (`280 pt`) across all 6 B2 in-place transformations.
    static let expandedPanelHeight: CGFloat = HistoryBoard.panelHeight

    /// 3 rigid leaf horizontal bands inside `bayX...(bayX + bayWidth)`:
    /// Left Wing (`88 pt`) + Center Core (`100 pt`) + Right Wing (`52 pt`) = `240 pt`.
    /// When folded (`-176°` / `+176°`), both wings tuck 100% behind the `100 pt` Center Core.
    static let leftWingWidth: Float = 88
    static let centerCoreWidth: Float = 100
    static let rightWingWidth: Float = 52
    static let leftHingeX: Float = bayX + leftWingWidth         // 97
    static let rightHingeX: Float = leftHingeX + centerCoreWidth // 197
    static let centerMidX: Float = leftHingeX + centerCoreWidth / 2 // 147

    /// Rigid hinge fold angles (radians). Signs verified against Swiftal `Spatial3D.rotation(euler:)`:
    /// `ry * (dx, 0, 0) = (dx*cos(y), 0, -dx*sin(y))` so `left` (`dx < 0`) folds into `-Z` at negative `y`,
    /// and `right` (`dx > 0`) folds into `-Z` at positive `y`.
    static let leftWingFoldedYaw: Float = -176 * .pi / 180
    static let rightWingFoldedYaw: Float = 176 * .pi / 180
    /// Top-hinged front shutter and tile bay hatch swing outward toward `+Z` (`+86°` / `+84°`).
    static let shutterOpenPitch: Float = 86 * .pi / 180
    static let tileHatchOpenPitch: Float = 84 * .pi / 180

    /// Z depth where the stowed folded cassette rests in its rear pocket (`-26...-31`), strictly clear of the
    /// `z = -18` mid-plane rear gear train, the `z = -34` deep wheel plane, and the front B2 tile solids (`-0.35`).
    static let stowedZ: Float = -26
    /// Inter-tier Z offset while the 5 process rows are telescoped behind the master header (`-27...-31`).
    static let tierStackDepth: Float = -1.0
    /// Rear PTO shaft plane coplanar with `HistoryCaliber`'s `sole` bridge (`z = -18`), never piercing front tile solids.
    static let ptoShaftZ: Float = -18

    // MARK: - Multi-Stage Per-Zone Articulated Morph Timing (Unfold 0.62 s / Fold 0.46 s / Swap 0.16 s)

    static let unfoldDuration: Float = 0.62
    static let foldDuration: Float = 0.46
    static let swapFoldDuration: Float = 0.16

    /// Resting target mount coordinate inside `HistoryBoard.size` (`258 × 248 pt`) where each subsystem's
    /// prime-mover `.seed` settles after gliding from its clicked B2 tile.
    static func seedMount(for zone: MetricID) -> Point2D {
        let f = HistoryCaliberMachines.frame
        let bedY = f.y + 33
        switch zone {
        case .cpu:     return Point2D(x: f.midX, y: bedY + 26)
        case .memory:  return Point2D(x: f.x + 51, y: bedY + 95)
        case .gpu:     return Point2D(x: f.midX, y: bedY + 47)
        case .disk:    return Point2D(x: f.midX, y: bedY + 16)
        case .network: return Point2D(x: f.x + 34, y: bedY + 95)
        case .battery: return Point2D(x: f.midX, y: bedY + 38)
        }
    }

    struct StageWindow: Equatable, Sendable {
        let start: Float
        let duration: Float
        let curve: GPUTimingCurve
        var end: Float { start + duration }
    }

    let zone: MetricID
    let tileRect: Rect2D
    let stageSize: Size2D

    init(zone: MetricID, board: HistoryBoard) {
        self.zone = zone
        self.tileRect = board.packages[zone].map(Rect2D.init) ?? Rect2D(x: 80, y: 120, width: 98, height: 48)
        self.stageSize = Self.expandedStageSize
    }

    var bayRect: Rect2D {
        Rect2D(x: Self.bayX, y: Self.bayTop, width: Self.bayWidth, height: Self.bayHeight)
    }

    var headerRect: Rect2D {
        Rect2D(x: Self.bayX, y: Self.bayTop, width: Self.bayWidth, height: Self.headerHeight)
    }

    var headerLeftRect: Rect2D {
        Rect2D(x: Self.bayX, y: Self.bayTop, width: Self.leftWingWidth, height: Self.headerHeight)
    }

    var headerCenterRect: Rect2D {
        Rect2D(x: Self.leftHingeX, y: Self.bayTop, width: Self.centerCoreWidth, height: Self.headerHeight)
    }

    var headerRightRect: Rect2D {
        Rect2D(x: Self.rightHingeX, y: Self.bayTop, width: Self.rightWingWidth, height: Self.headerHeight)
    }

    func rowRect(_ index: Int) -> Rect2D {
        let y = Self.bayTop + Self.headerHeight + Self.headerGap + Float(index) * Self.rowPitch
        return Rect2D(x: Self.bayX, y: y, width: Self.bayWidth, height: Self.rowHeight)
    }

    func rowLeftRect(_ index: Int) -> Rect2D {
        let r = rowRect(index)
        return Rect2D(x: Self.bayX, y: r.y, width: Self.leftWingWidth, height: r.height)
    }

    func rowCenterRect(_ index: Int) -> Rect2D {
        let r = rowRect(index)
        return Rect2D(x: Self.leftHingeX, y: r.y, width: Self.centerCoreWidth, height: r.height)
    }

    func rowRightRect(_ index: Int) -> Rect2D {
        let r = rowRect(index)
        return Rect2D(x: Self.rightHingeX, y: r.y, width: Self.rightWingWidth, height: r.height)
    }

    func rowShutterRect(_ index: Int) -> Rect2D {
        let c = rowCenterRect(index)
        return Rect2D(x: c.x + 3, y: c.y + 2.5, width: c.width - 6, height: c.height - 5)
    }

    /// Riveted brass bay hatch on the bottom rim of the touched B2 tile.
    var tileHatchRect: Rect2D {
        let w = min(max(24, tileRect.width - 8), 48)
        let h: Float = 7.5
        return Rect2D(x: tileRect.midX - w / 2, y: tileRect.maxY - h + 1, width: w, height: h)
    }

    /// Exact resting horizontal center of the selected B2 tile so the full-caliber machine unfolds straight out of it.
    var stowedCenterX: Float {
        tileRect.midX
    }

    /// Horizontal 1-axis traverse displacement (`slide` layer) from settled caliber center back under the touched tile.
    var stowedSlideX: Float {
        stowedCenterX - HistoryCaliberMachines.frame.midX
    }

    /// Vertical 1-axis telescoping displacement (`drop` layer) from settled caliber center back behind `tileRect`.
    var stowedDropY: Float {
        tileRect.midY - HistoryCaliberMachines.frame.midY
    }

    /// Normalized stage anchor `(x, y, 0)` for a hinge at point `(px, py)` inside `expandedStageSize`.
    func anchor(_ x: Float, _ y: Float) -> SIMD3<Float> {
        SIMD3(x / stageSize.width, y / stageSize.height, 0)
    }

    // MARK: - Rigid Stowed & Settled Poses (Double-Face Gimbal Trunnion Flip + Causal Internal Articulation)
    // Inside `HistoryBoard.viewportID` (`depthBuffer: .automatic`):
    // - `chassis` pivots `-180° -> 0°` on the real 9 o'clock & 3 o'clock trunnion pins (`y = 124`) synchronized with
    //   the front watch dial (`0° -> +180°`), crossing cleanly at edge-on `±90°` (`t = 0.14 s`) with zero mirrored text.
    // - Every internal sub-assembly (`seed`, `busB`, `busA`, `stage(0..4)`, `hatch`, `crown`) stows edge-on (`-89.4°`)
    //   strictly inside the watch cavity (`z = -38`), then unfolds forward along its bespoke mechanical tracks after
    //   the backplate faces the viewer (`t = 0.20 -> 0.62 s`).

    private var trunnionAnchor: SIMD3<Float> {
        anchor(stageSize.width / 2, 124.0)
    }

    func hatchTransform(open: Bool) -> Transform3D {
        return Transform3D(
            translation: SIMD3(0, 0, open ? -0.8 : -36.0),
            rotationEuler: open ? .zero : SIMD3(-HistoryPlinth.folded, 0, 0),
            anchor: trunnionAnchor,
            depthBrightness: open ? 1.0 : 0.45
        )
    }

    func chassisTransform(open: Bool) -> Transform3D {
        return Transform3D(
            translation: open ? SIMD3(0, 0, -4.5) : SIMD3(0, 0, -34.0),
            rotationEuler: open ? .zero : SIMD3(-.pi, 0, 0),
            anchor: trunnionAnchor,
            depthBrightness: open ? 1.0 : 0.42
        )
    }

    /// Clicked B2 tile's prime-mover seed unfolds cleanly from edge-on inside the movement well into its working mount.
    func seedTransform(open: Bool) -> Transform3D {
        let mount = Self.seedMount(for: zone)
        let dx = max(-24.0, min(24.0, tileRect.midX - mount.x))
        let dy = max(-26.0, min(26.0, tileRect.midY - mount.y))
        return Transform3D(
            translation: open ? SIMD3(0, 0, -1.8) : SIMD3(dx, dy, -36.0),
            rotationEuler: open ? .zero : SIMD3(-HistoryPlinth.folded, 0, 0),
            anchor: anchor(mount.x, mount.y),
            depthBrightness: open ? 1.0 : 0.50
        )
    }

    /// Primary transmission / left mechanical wing (stowed edge-on inside cavity, deploys into `z = -2.6`).
    func busATransform(open: Bool) -> Transform3D {
        let c = HistoryCaliberMachines.frame
        let offset: SIMD3<Float> = switch zone {
        case .cpu:     SIMD3(0, -10, -37.0)
        case .memory:  SIMD3(-10, 0, -37.0)
        case .gpu:     SIMD3(26, 0, -37.0)
        case .disk:    SIMD3(0, -10, -37.0)
        case .network: SIMD3(-18, 0, -37.0)
        case .battery: SIMD3(0, -10, -37.0)
        }
        return Transform3D(
            translation: open ? SIMD3(0, 0, -2.6) : offset,
            rotationEuler: open ? .zero : SIMD3(-HistoryPlinth.folded, 0, 0),
            anchor: anchor(c.midX, c.midY),
            depthBrightness: open ? 1.0 : 0.42
        )
    }

    /// Secondary structural anchor / right mechanical wing (stowed edge-on inside cavity, deploys into `z = -3.4`).
    func busBTransform(open: Bool) -> Transform3D {
        let c = HistoryCaliberMachines.frame
        let offset: SIMD3<Float> = switch zone {
        case .cpu:     SIMD3(10, 0, -37.0)
        case .memory:  SIMD3(-12, 0, -37.0)
        case .gpu:     SIMD3(-26, 0, -37.0)
        case .disk:    SIMD3(0, 8, -37.0)
        case .network: SIMD3(-8, 0, -37.0)
        case .battery: SIMD3(0, 10, -37.0)
        }
        return Transform3D(
            translation: open ? SIMD3(0, 0, -3.4) : offset,
            rotationEuler: open ? .zero : SIMD3(-HistoryPlinth.folded, 0, 0),
            anchor: anchor(c.midX, c.midY),
            depthBrightness: open ? 1.0 : 0.42
        )
    }

    /// Independent articulated process sub-assembly (`0..<5`), stowed edge-on inside cavity and deploying to `z = -1.2`.
    func stageTransform(_ index: Int, open: Bool) -> Transform3D {
        let c = HistoryCaliberMachines.frame
        let offset: SIMD3<Float> = switch zone {
        case .cpu:     SIMD3(10, 0, -38.0)
        case .memory:  SIMD3(0, -10, -38.0)
        case .gpu:     SIMD3(0, -12, -38.0)
        case .disk:    SIMD3(-8, 0, -38.0)
        case .network: SIMD3(-12, 0, -38.0)
        case .battery: SIMD3(0, -10, -38.0)
        }
        return Transform3D(
            translation: open ? SIMD3(0, 0, -1.2) : offset,
            rotationEuler: open ? .zero : SIMD3(-HistoryPlinth.folded, 0, 0),
            anchor: anchor(c.midX, c.midY),
            depthBrightness: open ? 1.0 : 0.46
        )
    }

    func linkTransform(extended: Bool) -> Transform3D {
        return Transform3D(
            translation: extended ? SIMD3(0, 0, -6.0) : SIMD3(0, 0, Self.stowedZ),
            anchor: trunnionAnchor,
            depthBrightness: extended ? 1.0 : 0.40
        )
    }

    func crownTransform(open: Bool) -> Transform3D {
        let c = HistoryCaliberMachines.crownRect
        return Transform3D(
            translation: SIMD3(0, open ? 0 : -4.0, open ? -0.5 : -36.0),
            rotationEuler: open ? .zero : SIMD3(-HistoryPlinth.folded, 0, 0),
            anchor: anchor(c.midX, c.y),
            depthBrightness: open ? 1.0 : 0.48
        )
    }

    // MARK: - Split Caliber Overlay Poses (`z in [+2.30, +3.60]` strictly IN FRONT of converted `4 pt` slabs at `+2.18`)

    func splitTransform(for part: HistoryProcessBayLayer, open: Bool) -> Transform3D {
        let c = HistoryCaliberMachines.frame
        let centerA = anchor(c.midX, c.midY)
        // Stowed flat (`rotationEuler: .zero`) at `z = -1.2` strictly INSIDE `HistoryCaliberMachines.frame`
        // (every offset shifts inward toward center, never past the `rear.caseplate` perimeter!).
        switch part {
        case .link:
            return Transform3D(translation: SIMD3(0, 0, open ? 2.30 : -1.2),
                               anchor: centerA, depthBrightness: open ? 1.0 : 0.72)
        case .chassis:
            return Transform3D(translation: SIMD3(0, 0, open ? 2.35 : -1.2),
                               anchor: centerA, depthBrightness: open ? 1.0 : 0.72)
        case .busB:
            return Transform3D(translation: SIMD3(0, open ? 0 : -8, open ? 2.50 : -1.2),
                               anchor: centerA, depthBrightness: open ? 1.0 : 0.72)
        case .busA:
            return Transform3D(translation: SIMD3(0, open ? 0 : 6, open ? 2.70 : -1.2),
                               anchor: centerA, depthBrightness: open ? 1.0 : 0.72)
        case .seed:
            let mount = Self.seedMount(for: zone)
            return Transform3D(translation: SIMD3(0, open ? 0 : 8, open ? 2.90 : -1.2),
                               anchor: anchor(mount.x, mount.y), depthBrightness: open ? 1.0 : 0.75)
        case .stage:
            // Stowed strictly behind the continuous Pass 1 `rear.caseplate` (`-92.0 < -88.0`) so zero stray pixels
            // ever peek through `0.6 pt` inter-leaf gaps during `0.47..0.60 s` before the Hero Organ docks!
            let offset: SIMD3<Float> = if open {
                SIMD3(0, 0, 3.25)
            } else if zone == .memory {
                SIMD3(-14, 0, -92.0)
            } else if zone == .cpu {
                SIMD3(10, 0, -92.0)
            } else if zone == .gpu || zone == .disk {
                SIMD3(-12, 0, -92.0)
            } else {
                SIMD3(0, -10, -92.0)
            }
            return Transform3D(translation: offset, anchor: centerA, depthBrightness: open ? 1.0 : 0.75)
        case .hatch:
            return Transform3D(translation: SIMD3(0, 0, open ? 3.45 : -1.2),
                               anchor: centerA, depthBrightness: open ? 1.0 : 0.75)
        case .crown:
            let cr = HistoryCaliberMachines.crownRect
            return Transform3D(translation: SIMD3(0, open ? 0 : 8, open ? 3.60 : -1.2),
                               anchor: anchor(cr.midX, cr.y), depthBrightness: open ? 1.0 : 0.75)
        }
    }

    static func splitUnfoldWindow(for part: HistoryProcessBayLayer, zone: MetricID = .battery) -> StageWindow {
        // Every sub-assembly rises strictly AFTER `bay.gate` lifts behind the bolted chassis walls.
        if zone == .memory || zone == .cpu || zone == .gpu || zone == .disk {
            switch part {
            case .busB:        return StageWindow(start: 0.49, duration: 0.10, curve: .easeOut)
            case .busA:        return StageWindow(start: 0.50, duration: 0.10, curve: .easeOut)
            case .seed:        return StageWindow(start: 0.51, duration: 0.11, curve: .easeOut)
            case .chassis:     return StageWindow(start: 0.51, duration: 0.10, curve: .easeOut)
            case .link:        return StageWindow(start: 0.52, duration: 0.10, curve: .easeOut)
            case .hatch:       return StageWindow(start: 0.52, duration: 0.10, curve: .easeOut)
            case .crown:       return StageWindow(start: 0.54, duration: 0.11, curve: .easeOut)
            case .stage(let i):
                // MEM slams Zuse cartridges bottom-up (`#5 -> #1`); CPU & GPU cascade `#1 -> #5`!
                let order = zone == .memory ? (rowCount - 1 - i) : i
                return StageWindow(start: 0.60 + Float(order) * 0.026, duration: 0.11, curve: .easeOut)
            }
        }
        switch part {
        case .busB:        return StageWindow(start: 0.50, duration: 0.14, curve: .easeOut)
        case .busA:        return StageWindow(start: 0.52, duration: 0.14, curve: .easeOut)
        case .seed:        return StageWindow(start: 0.54, duration: 0.16, curve: .easeOut)
        case .stage(let i):
            return StageWindow(start: 0.56 + Float(i) * 0.025, duration: 0.15, curve: .easeOut)
        case .chassis:     return StageWindow(start: 0.56, duration: 0.14, curve: .easeOut)
        case .link:        return StageWindow(start: 0.58, duration: 0.14, curve: .easeOut)
        case .hatch:       return StageWindow(start: 0.58, duration: 0.14, curve: .easeOut)
        case .crown:       return StageWindow(start: 0.60, duration: 0.16, curve: .easeOut)
        }
    }

    static func splitFoldWindow(for part: HistoryProcessBayLayer, zone: MetricID = .battery, compressed: Bool = false) -> StageWindow {
        let scale: Float = compressed ? (swapFoldDuration / HistorySplitCaliber.closeDuration) : 1.0
        func w(_ start: Float, _ duration: Float) -> StageWindow {
            StageWindow(start: start * scale, duration: duration * scale, curve: .easeInOut)
        }
        // Retracts inside the 4 pt chassis (`0.00..0.11 s`) right before `bay.gate` drops at `0.10..0.14 s`.
        switch part {
        case .crown:        return w(0.00, 0.07)
        case .hatch:        return w(0.00, 0.07)
        case .link:         return w(0.01, 0.07)
        case .chassis:      return w(0.01, 0.07)
        case .stage(let i):
            let order = zone == .memory ? i : (rowCount - 1 - i)
            return w(0.02 + Float(order) * 0.008, 0.07)
        case .seed:         return w(0.06, 0.05)
        case .busA:         return w(0.06, 0.05)
        case .busB:         return w(0.07, 0.04)
        }
    }

    // MARK: - Causal Gimbal-Flip + Multi-Stage Articulation Windows

    static func unfoldWindow(for part: HistoryProcessBayLayer, zone: MetricID = .cpu) -> StageWindow {
        switch part {
        case .hatch:   return StageWindow(start: 0.00, duration: 0.14, curve: .easeOut)
        case .chassis: return StageWindow(start: 0.02, duration: 0.26, curve: .easeInOut)
        case .seed:    return StageWindow(start: 0.18, duration: 0.20, curve: .easeOut)
        case .busA:    return StageWindow(start: 0.24, duration: 0.18, curve: .easeOut)
        case .busB:    return StageWindow(start: 0.26, duration: 0.18, curve: .easeOut)
        case .stage(let i):
            // MEM stacks bronze cam-weights BOTTOM-UP (`4 -> 0`) onto the anvil; all other subsystems cascade `0 -> 4`.
            let order = zone == .memory ? (rowCount - 1 - i) : i
            return StageWindow(start: 0.28 + Float(order) * 0.036, duration: 0.18, curve: .easeOut)
        case .link:    return StageWindow(start: 0.42, duration: 0.14, curve: .easeOut)
        case .crown:   return StageWindow(start: 0.46, duration: 0.16, curve: .easeOut)
        }
    }

    /// Exact reverse mechanical disassembly order: internal sub-assemblies fold edge-on (`0.00 -> 0.24 s`), then
    /// `chassis` flips `-180°` back in sync with the watch dial (`0.18 -> 0.46 s`).
    static func foldWindow(for part: HistoryProcessBayLayer, zone: MetricID = .cpu, compressed: Bool = false) -> StageWindow {
        let scale: Float = compressed ? (swapFoldDuration / foldDuration) : 1
        func w(_ start: Float, _ duration: Float, _ curve: GPUTimingCurve) -> StageWindow {
            StageWindow(start: start * scale, duration: duration * scale, curve: curve)
        }
        switch part {
        case .crown:   return w(0.00, 0.09, .easeInOut)
        case .link:    return w(0.02, 0.09, .easeInOut)
        case .stage(let i):
            let order = zone == .memory ? i : (rowCount - 1 - i)
            return w(0.04 + Float(order) * 0.016, 0.10, .easeInOut)
        case .busB:    return w(0.12, 0.09, .easeInOut)
        case .busA:    return w(0.13, 0.09, .easeInOut)
        case .seed:    return w(0.15, 0.09, .easeInOut)
        case .chassis: return w(0.18, 0.28, .easeInOut)
        case .hatch:   return w(0.24, 0.10, .easeInOut)
        }
    }
}

/// Fixed bounded set of 12 articulated rigid-body spatial layer identifiers for the full-caliber B2 morph
/// (`hatch`, `chassis`, `seed`, `busA`, `busB`, `stage(0..4)`, `link`, `crown`).
/// Zero unbounded Swiftal layer growth, exact `scale == .one`, `opacity == 1`, `rotation == .zero`.
enum HistoryProcessBayLayer: Hashable, Sendable {
    case hatch, chassis, seed, busA, busB, link, crown
    case stage(Int)

    static let prefix = "history.xf."

    static var allCases: [Self] {
        var list: [Self] = [.hatch, .chassis, .seed, .busA, .busB]
        for i in 0..<HistoryProcessBayGeometry.rowCount {
            list.append(.stage(i))
        }
        list.append(.link)
        list.append(.crown)
        return list
    }

    var id: String {
        switch self {
        case .hatch:        Self.prefix + "hatch"
        case .chassis:      Self.prefix + "chassis"
        case .seed:         Self.prefix + "seed"
        case .busA:         Self.prefix + "bus.a"
        case .busB:         Self.prefix + "bus.b"
        case .stage(let i): Self.prefix + "stage.\(i)"
        case .link:         Self.prefix + "link"
        case .crown:        Self.prefix + "crown"
        }
    }

    func transform(in geometry: HistoryProcessBayGeometry, open: Bool, splitCaliber: Bool = false) -> Transform3D {
        if splitCaliber {
            return geometry.splitTransform(for: self, open: open)
        }
        return switch self {
        case .hatch:        geometry.hatchTransform(open: open)
        case .chassis:      geometry.chassisTransform(open: open)
        case .seed:         geometry.seedTransform(open: open)
        case .busA:         geometry.busATransform(open: open)
        case .busB:         geometry.busBTransform(open: open)
        case .stage(let i): geometry.stageTransform(i, open: open)
        case .link:         geometry.linkTransform(extended: open)
        case .crown:        geometry.crownTransform(open: open)
        }
    }
}

/// Immutable bay lifecycle state stored in `SwiftalPanelState`.
struct HistoryBayState: Equatable, Sendable {
    enum Phase: String, Equatable, Sendable {
        case open
        case closing
        case swapping
    }

    var zone: MetricID
    var phase: Phase = .open
    /// Monotonic token distinguishing repeated open/close cycles; never placed in spatial layer IDs.
    var generation: UInt64 = 0
}
