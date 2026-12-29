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
    /// Width of the transformed mechanical workbench (`x = 9...249`), matching the B2 tile span.
    static let bayX: Float = 9
    static let bayWidth: Float = 240
    /// Top 6-Key Brass Index Bar (`CPU | MEM | GPU | SSD | NET | BAT`) allowing 1-click switching across all 6 B2
    /// subsystems and 1-click active-key close directly inside the `258 × 248 pt` watch stage (`280 pt` window).
    static let indexBarTop: Float = 12.0
    static let indexBarHeight: Float = 20.0
    static let indexBarGap: Float = 3.0
    /// Ordered B2 subsystems on the top 6-Key Brass Index Bar.
    static let indexOrder: [MetricID] = [.cpu, .memory, .gpu, .disk, .network, .battery]
    /// In-place top of the transformed `240 × 201 pt` workbench directly beneath the 6-Key Brass Index Bar
    /// (`12 + 20 + 3 = 35 pt`, bottom `236 pt` inside `248 pt` stage -> `280 pt` window ±0 px!).
    static let bayTop: Float = indexBarTop + indexBarHeight + indexBarGap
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

    // MARK: - 4-Stage In-Place Morph Timing (Unfold 0.72 s / Fold 0.56 s / Swap Fold 0.36 s)

    static let unfoldDuration: Float = 0.68
    static let foldDuration: Float = 0.50
    static let swapFoldDuration: Float = 0.14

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

    var indexBarRect: Rect2D {
        Rect2D(x: Self.bayX, y: Self.indexBarTop, width: Self.bayWidth, height: Self.indexBarHeight)
    }

    func indexKeyRect(at index: Int) -> Rect2D {
        let count = Self.indexOrder.count
        let gap: Float = 2.0
        let totalGap = gap * Float(count - 1)
        let keyW = (Self.bayWidth - totalGap) / Float(count)
        return Rect2D(x: Self.bayX + Float(index) * (keyW + gap), y: Self.indexBarTop, width: keyW, height: Self.indexBarHeight)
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

    /// Exact resting horizontal center of the selected B2 tile so the transformed core glides straight out of it.
    var stowedCenterX: Float {
        tileRect.midX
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
        return Transform3D(
            translation: extended ? SIMD3(0, 0, -2.0) : SIMD3(0, 0, Self.stowedZ),
            rotationEuler: SIMD3(extended ? 0 : 88 * .pi / 180, 0, 0),
            anchor: anchor(Self.centerMidX, Self.bayTop + Self.bayHeight / 2)
        )
    }

    func dropTransform(extended: Bool) -> Transform3D {
        Transform3D(
            translation: extended ? .zero : SIMD3(0, stowedDropY, -4.0),
            rotationEuler: SIMD3(extended ? 0 : -86 * .pi / 180, 0, 0),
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

    // MARK: - Keyframe Windows (Synchronized with `HistoryCaliberParting` 0.00 -> 0.24 s)

    static func unfoldWindow(for part: HistoryProcessBayLayer) -> StageWindow {
        switch part {
        case .hatch:           return StageWindow(start: 0.00, duration: 0.16, curve: .easeOut)
        case .drop:            return StageWindow(start: 0.06, duration: 0.24, curve: .easeInOut)
        case .slide:           return StageWindow(start: 0.06, duration: 0.24, curve: .easeInOut)
        case .link:            return StageWindow(start: 0.18, duration: 0.22, curve: .easeOut)
        case .row(let i):      return StageWindow(start: 0.18 + Float(i) * 0.036, duration: 0.22, curve: .easeOut)
        case .headerLeft:      return StageWindow(start: 0.30, duration: 0.22, curve: .easeOut)
        case .headerRight:     return StageWindow(start: 0.32, duration: 0.22, curve: .easeOut)
        case .rowLeft(let i):  return StageWindow(start: 0.34 + Float(i) * 0.026, duration: 0.22, curve: .easeOut)
        case .rowRight(let i): return StageWindow(start: 0.36 + Float(i) * 0.026, duration: 0.22, curve: .easeOut)
        case .shutter(let i):  return StageWindow(start: 0.48 + Float(i) * 0.024, duration: 0.16, curve: .easeOut)
        }
    }

    /// Exact reverse order for morphing back into the selected B2 tile (`compressed` used during tile-to-tile swaps).
    static func foldWindow(for part: HistoryProcessBayLayer, compressed: Bool = false) -> StageWindow {
        let scale: Float = compressed ? (swapFoldDuration / foldDuration) : 1
        func w(_ start: Float, _ duration: Float, _ curve: GPUTimingCurve) -> StageWindow {
            StageWindow(start: start * scale, duration: duration * scale, curve: curve)
        }
        let maxIndex = rowCount - 1
        switch part {
        case .shutter(let i):  return w(Float(maxIndex - i) * 0.016, 0.12, .easeInOut)
        case .rowRight(let i): return w(0.08 + Float(maxIndex - i) * 0.018, 0.16, .easeInOut)
        case .rowLeft(let i):  return w(0.10 + Float(maxIndex - i) * 0.018, 0.16, .easeInOut)
        case .headerRight:     return w(0.12, 0.16, .easeInOut)
        case .headerLeft:      return w(0.14, 0.16, .easeInOut)
        case .row(let i):      return w(0.20 + Float(maxIndex - i) * 0.022, 0.16, .easeInOut)
        case .link:            return w(0.24, 0.14, .easeInOut)
        case .slide:           return w(0.28, 0.20, .easeInOut)
        case .drop:            return w(0.28, 0.20, .easeInOut)
        case .hatch:           return w(0.38, 0.12, .easeInOut)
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
