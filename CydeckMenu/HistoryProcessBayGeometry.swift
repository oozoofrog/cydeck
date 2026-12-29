import CydeckCore
import Foundation
import Swiftal
import simd

/// Pure geometry and 4-stage Transformer kinematic specification for the DEM B2 per-zone process bay.
/// Every rigid component maintains exact 1:1 physical scale (`scale == .one`) and full opacity (`opacity == 1`);
/// concealment is performed strictly by Pass 1 solid `Mesh3D` occlusion behind the touched tile (`z = -14`) and
/// rigid Y/X-axis hinged brass folding (`±176°` wings, `86°` inspection shutters).
struct HistoryProcessBayGeometry: Equatable, Sendable {
    static let viewportID = "history.bay"
    static let rowCount = 5
    /// Width of the unfolded mechanical bay (`x = 9...249`), matching the B2 tile span.
    static let bayX: Float = 9
    static let bayWidth: Float = 240
    /// Top of the lower `240 pt` mechanical bay directly beneath `HistoryCaliber`'s curved `sole` bridge
    /// (`y = 240.94`, zero bottom key-rail gap).
    static let bayTop: Float = 247.0
    static let headerHeight: Float = 30
    static let headerGap: Float = 4
    static let rowHeight: Float = 31
    static let rowGap: Float = 3
    static let rowPitch: Float = rowHeight + rowGap
    static let bayHeight: Float = headerHeight + headerGap + Float(rowCount) * rowHeight + Float(rowCount - 1) * rowGap
    /// Expanded orthographic stage holding the unchanged `258×248` board above and the unfolded bay below.
    static let expandedStageSize = Size2D(width: HistoryBoard.size.width, height: bayTop + bayHeight + 10)
    /// Expanded panel window height (`16 pt` top/bottom margin — identical top offset to closed `280 pt`!).
    static let expandedPanelHeight: CGFloat = CGFloat(expandedStageSize.height) + 32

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

    // MARK: - 4-Stage Transformer Timing (Unfold 1.06 s / Fold 0.86 s / Swap Fold 0.56 s)

    static let unfoldDuration: Float = 1.06
    static let foldDuration: Float = 0.86
    static let swapFoldDuration: Float = 0.56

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

    /// Clamped stowed horizontal center inside the opaque B2 solid cluster (`22...236`) so the `100 pt` folded
    /// cassette stays 100% occluded behind Pass 1 solid tile blocks (`top = -0.35`) with zero overhang.
    var stowedCenterX: Float {
        min(max(tileRect.midX, 72), 186)
    }

    /// Horizontal 1-axis traverse displacement (`slide` layer) from settled center (`147`) back under the touched tile.
    var stowedSlideX: Float {
        stowedCenterX - Self.centerMidX
    }

    /// Vertical 1-axis telescoping displacement (`drop` layer) from settled header center back behind `tileRect`.
    var stowedDropY: Float {
        tileRect.midY - headerRect.midY
    }

    /// Normalized stage anchor `(x, y, 0)` for a hinge at point `(px, py)` inside `expandedStageSize`.
    func anchor(_ x: Float, _ y: Float) -> SIMD3<Float> {
        SIMD3(x / stageSize.width, y / stageSize.height, 0)
    }

    // MARK: - Rigid Stowed & Settled Poses (Guaranteed `scale == .one`, `opacity == 1`)

    func hatchTransform(open: Bool) -> Transform3D {
        let h = tileHatchRect
        return Transform3D(
            translation: SIMD3(0, 0, 2.0),
            rotationEuler: SIMD3(open ? Self.tileHatchOpenPitch : 0, 0, 0),
            anchor: anchor(h.midX, h.y)
        )
    }

    func linkTransform(extended: Bool) -> Transform3D {
        let travel = max(8, Self.bayTop - tileRect.maxY + 6)
        return Transform3D(
            translation: extended ? SIMD3(0, 0, Self.ptoShaftZ) : SIMD3(0, -travel, Self.stowedZ),
            anchor: anchor(tileRect.midX, tileRect.maxY)
        )
    }

    func dropTransform(extended: Bool) -> Transform3D {
        Transform3D(
            translation: extended ? .zero : SIMD3(0, stowedDropY, Self.stowedZ),
            anchor: anchor(Self.centerMidX, headerRect.midY)
        )
    }

    func slideTransform(centered: Bool) -> Transform3D {
        Transform3D(
            translation: centered ? .zero : SIMD3(stowedSlideX, 0, 0),
            anchor: anchor(Self.centerMidX, headerRect.midY)
        )
    }

    func rowTransform(_ index: Int, extended: Bool) -> Transform3D {
        let r = rowRect(index)
        let dy = headerRect.midY - r.midY
        let dz = Self.tierStackDepth * Float(index + 1)
        return Transform3D(
            translation: extended ? .zero : SIMD3(0, dy, dz),
            anchor: anchor(Self.centerMidX, r.midY)
        )
    }

    func wingTransform(y: Float, left: Bool, open: Bool) -> Transform3D {
        let hingeX = left ? Self.leftHingeX : Self.rightHingeX
        let yaw: Float = open ? 0 : (left ? Self.leftWingFoldedYaw : Self.rightWingFoldedYaw)
        return Transform3D(
            translation: SIMD3(0, 0, open ? 0 : (left ? -1.4 : -2.6)),
            rotationEuler: SIMD3(0, yaw, 0),
            anchor: anchor(hingeX, y)
        )
    }

    func shutterTransform(_ index: Int, open: Bool) -> Transform3D {
        let s = rowShutterRect(index)
        return Transform3D(
            translation: SIMD3(0, 0, 1.4),
            rotationEuler: SIMD3(open ? Self.shutterOpenPitch : 0, 0, 0),
            anchor: anchor(s.midX, s.y)
        )
    }

    // MARK: - Keyframe Windows

    static func unfoldWindow(for part: HistoryProcessBayLayer) -> StageWindow {
        switch part {
        case .hatch:           return StageWindow(start: 0.00, duration: 0.20, curve: .easeOut)
        case .link:            return StageWindow(start: 0.08, duration: 0.30, curve: .easeOut)
        case .drop:            return StageWindow(start: 0.14, duration: 0.28, curve: .easeInOut)
        case .slide:           return StageWindow(start: 0.30, duration: 0.24, curve: .easeInOut)
        case .headerLeft:      return StageWindow(start: 0.50, duration: 0.26, curve: .easeOut)
        case .headerRight:     return StageWindow(start: 0.54, duration: 0.26, curve: .easeOut)
        case .row(let i):      return StageWindow(start: 0.40 + Float(i) * 0.055, duration: 0.24, curve: .easeOut)
        case .rowLeft(let i):  return StageWindow(start: 0.56 + Float(i) * 0.035, duration: 0.26, curve: .easeOut)
        case .rowRight(let i): return StageWindow(start: 0.60 + Float(i) * 0.035, duration: 0.26, curve: .easeOut)
        case .shutter(let i):  return StageWindow(start: 0.78 + Float(i) * 0.032, duration: 0.20, curve: .easeOut)
        }
    }

    /// Exact reverse order for folding back into the touched tile (`compressed` used during tile-to-tile swaps).
    static func foldWindow(for part: HistoryProcessBayLayer, compressed: Bool = false) -> StageWindow {
        let scale: Float = compressed ? (swapFoldDuration / foldDuration) : 1
        func w(_ start: Float, _ duration: Float, _ curve: GPUTimingCurve) -> StageWindow {
            StageWindow(start: start * scale, duration: duration * scale, curve: curve)
        }
        let maxIndex = rowCount - 1
        switch part {
        case .shutter(let i):  return w(Float(maxIndex - i) * 0.022, 0.16, .easeInOut)
        case .rowRight(let i): return w(0.12 + Float(maxIndex - i) * 0.025, 0.22, .easeInOut)
        case .rowLeft(let i):  return w(0.14 + Float(maxIndex - i) * 0.025, 0.22, .easeInOut)
        case .headerRight:     return w(0.18, 0.22, .easeInOut)
        case .headerLeft:      return w(0.20, 0.22, .easeInOut)
        case .row(let i):      return w(0.32 + Float(maxIndex - i) * 0.035, 0.20, .easeInOut)
        case .slide:           return w(0.50, 0.18, .easeInOut)
        case .drop:            return w(0.60, 0.20, .easeInOut)
        case .link:            return w(0.64, 0.18, .easeInOut)
        case .hatch:           return w(0.72, 0.14, .easeInOut)
        }
    }
}

/// Fixed bounded set of 26 spatial layer identifiers for the Transformer bay (zero unbounded Swiftal layer growth).
enum HistoryProcessBayLayer: Hashable, Sendable {
    case hatch, link, drop, slide, headerLeft, headerRight
    case row(Int), rowLeft(Int), rowRight(Int), shutter(Int)

    static let prefix = "history.xf."

    static var allCases: [Self] {
        var list: [Self] = [.hatch, .link, .drop, .slide, .headerLeft, .headerRight]
        for i in 0..<HistoryProcessBayGeometry.rowCount {
            list.append(.row(i))
            list.append(.rowLeft(i))
            list.append(.rowRight(i))
            list.append(.shutter(i))
        }
        return list
    }

    var id: String {
        switch self {
        case .hatch: Self.prefix + "hatch"
        case .link: Self.prefix + "link"
        case .drop: Self.prefix + "drop"
        case .slide: Self.prefix + "slide"
        case .headerLeft: Self.prefix + "head.l"
        case .headerRight: Self.prefix + "head.r"
        case .row(let i): Self.prefix + "row.\(i)"
        case .rowLeft(let i): Self.prefix + "row.\(i).l"
        case .rowRight(let i): Self.prefix + "row.\(i).r"
        case .shutter(let i): Self.prefix + "row.\(i).shutter"
        }
    }

    func transform(in geometry: HistoryProcessBayGeometry, open: Bool) -> Transform3D {
        switch self {
        case .hatch: geometry.hatchTransform(open: open)
        case .link: geometry.linkTransform(extended: open)
        case .drop: geometry.dropTransform(extended: open)
        case .slide: geometry.slideTransform(centered: open)
        case .headerLeft: geometry.wingTransform(y: geometry.headerRect.midY, left: true, open: open)
        case .headerRight: geometry.wingTransform(y: geometry.headerRect.midY, left: false, open: open)
        case .row(let i): geometry.rowTransform(i, extended: open)
        case .rowLeft(let i): geometry.wingTransform(y: geometry.rowRect(i).midY, left: true, open: open)
        case .rowRight(let i): geometry.wingTransform(y: geometry.rowRect(i).midY, left: false, open: open)
        case .shutter(let i): geometry.shutterTransform(i, open: open)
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
