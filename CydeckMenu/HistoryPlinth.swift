import CydeckCore
import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry
private typealias BayGeo = HistoryProcessBayGeometry

/// The three `240 pt` mechanical bay screens opened by DEM's outer watch-case appendages.
enum HistoryPlinthScreen: String, CaseIterable, Sendable {
    case trace, agents, alerts

    /// The status menu and VoiceOver use the localized screen titles.
    var title: String {
        switch self {
        case .trace: PanelStratum.processes.title
        case .agents: PanelStratum.agents.title
        case .alerts: L10n.text("menu.alerts")
        }
    }

    init?(_ stratum: PanelStratum) {
        switch stratum {
        case .system: return nil
        case .processes: self = .trace
        case .agents: self = .agents
        }
    }

    /// Something on this screen waits for the person.
    func wantsAttention(_ data: PanelData, _ process: SwiftalProcessPanelState) -> Bool {
        switch self {
        case .trace: OrphanDangerCard.isDanger(data.screen.orphans)
        case .agents: data.screen.registrations.values.contains { row in
            switch row.state {
            case .pathUpdateNeeded, .nameConflict, .checkFailed: true
            default: false
            }
        }
        case .alerts: process.alertMessage != nil || process.alerts && HistoryStopBar(data.screen.tree, process).isRinging
        }
    }

    /// Mechanical attention state for each outer watch-case appendage.
    enum PodSignal: Equatable, Sendable {
        case idle
        case active(ColorRGBA)
        case warning(ColorRGBA)
    }

    func podSignal(_ data: PanelData, _ process: SwiftalProcessPanelState) -> PodSignal {
        if wantsAttention(data, process) {
            return switch self {
            case .trace, .alerts: .warning(F.rustBright)
            case .agents: .warning(F.amber)
            }
        }
        switch self {
        case .trace:
            return .idle
        case .agents:
            return data.collaboration.activePeerCount == 0 ? .idle : .active(F.verdigrisBright)
        case .alerts:
            return process.alerts ? .active(F.amberWarm) : .idle
        }
    }
}

struct HistoryPlinthState: Equatable, Sendable {
    enum Phase: String, Sendable { case open, closing, swapping }

    var screen: HistoryPlinthScreen
    var phase = Phase.open
}

/// Unified `240 pt` bay geometry shared by `PROC`, `AGENT`, and `ALERT` under Option 2.
/// Matches `HistoryProcessBayGeometry` (`240 pt` wide, `88 + 100 + 52 pt` columns, `30 pt` header, `31 pt` row height, `34 pt` pitch).
enum HistoryPlinth {
    static let boardTop: Float = (Float(HistoryBoard.watchHeight) - HistoryBoard.size.height) / 2 // 16 pt
    /// Exact bay width (`240 pt`, `±0 px` parity with `HistoryProcessBayGeometry.bayWidth`).
    static let bayWidth: Float = BayGeo.bayWidth
    static let width: Float = bayWidth
    /// Docked top of the transformed `240 pt` bay strictly below the uncovered watch board (`265 pt`).
    static let top: Float = HistoryTopProcessPlate.dockTop

    /// Vertical top for a bottom-docked `PROC`, `AGENT`, or `ALERT` bay strictly below the uncovered watch board.
    static func inPlaceTop(bayHeight: Float) -> Float {
        HistoryTopProcessPlate.dockTop
    }
    static let headerHeight: Float = BayGeo.headerHeight // 30 pt
    static let headerGap: Float = BayGeo.headerGap       // 4 pt
    static let rowHeight: Float = BayGeo.rowHeight       // 31 pt
    static let rowGap: Float = BayGeo.rowGap             // 3 pt
    static let rowPitch: Float = BayGeo.rowPitch         // 34 pt
    static let leftWidth: Float = BayGeo.leftWingWidth   // 88 pt
    static let centerWidth: Float = BayGeo.centerCoreWidth // 100 pt
    static let rightWidth: Float = BayGeo.rightWingWidth // 52 pt

    /// Extra height added to a selected child row in drilled-down `PROC` to house its tucked inline trace strip.
    static let inlineTraceStripHeight: Float = 30
    /// Height of the compact `orphan.record` toggle / coverage strip when shown in `PROC` leftovers.
    static let orphanFooterHeight: Float = 24
    /// Height of the same strip when it says why there is no record. That takes two lines.
    static let orphanFooterNoticeHeight: Float = 31
    /// Height of the conditional slim aged-paper teleprinter tape cartridge on `AGENT`.
    static let agentTapeHeight: Float = 22
    /// Height of the optional diagnostic/unknown-client footer line tucked under the `AGENT` tape cartridge.
    static let agentNoteHeight: Float = 14
    /// Height of the same footer when it holds sentences: a recording error or the result of an agent action.
    static let agentNoticeHeight: Float = 20
    /// Height of the same footer when it holds both: two lines for each, also in Korean, Japanese and Chinese.
    static let agentNoticesHeight: Float = 30
    /// Height of the optional alert permission / settings banner strip at the bottom of `ALERT`.
    static let alertBannerHeight: Float = 24

    /// Base 5-row height (`201 pt`) matching `HistoryProcessBayGeometry.bayHeight`.
    static let baseBayHeight: Float = BayGeo.bayHeight

    /// Exact bay content height for a given screen, process state, and live snapshot.
    /// Derives `PROC` inline-strip expansion from the exact same normalized `HistoryProcDrilldown` model rendered on screen.
    static func bayHeight(screen: HistoryPlinthScreen, process: SwiftalProcessPanelState, data: PanelData?) -> Float {
        switch screen {
        case .trace:
            if process.tab == .orphan {
                return baseBayHeight + rowGap + footerHeight(data?.screen.orphans)
            }
            let hasInline = data?.screen.tree.flatMap {
                HistoryProcDrilldown(tree: $0, state: process).selectedEntryIndex
            } != nil
            return baseBayHeight + (hasInline ? inlineTraceStripHeight : 0)
        case .agents:
            let hasTape = agentShowsTape(data: data)
            let hasNote = agentShowsNote(data: data)
            return baseBayHeight
                + (hasTape ? rowGap + agentTapeHeight : 0)
                + (hasNote ? (hasTape ? 2 : rowGap) + noteHeight(data) : 0)
        case .alerts:
            let hasBanner = process.alertMessage != nil || process.offerSettings
            return baseBayHeight + rowPitch + (hasBanner ? rowGap + alertBannerHeight : 0)
        }
    }

    static func footerHeight(_ report: OrphanReport?) -> Float {
        report.map { $0.coverageSince == nil } == true ? orphanFooterNoticeHeight : orphanFooterHeight
    }

    static func noteHeight(_ data: PanelData?) -> Float {
        guard let data, agentHasNotice(data) else { return agentNoteHeight }
        return data.screen.recordingError != nil && agentHasResult(data) ? agentNoticesHeight : agentNoticeHeight
    }

    private static func agentHasNotice(_ data: PanelData) -> Bool { data.screen.recordingError != nil || agentHasResult(data) }

    private static func agentHasResult(_ data: PanelData) -> Bool {
        data.agentRows.values.contains { $0.registration.message != nil }
    }

    static func agentShowsTape(data: PanelData?) -> Bool {
        guard let data else { return false }
        return !data.visibleCalls.isEmpty
            || data.screen.recordingError != nil
            || !data.collaboration.unknownClients.isEmpty
            || !data.collaboration.detailBadges().isEmpty
    }

    static func agentShowsNote(data: PanelData?) -> Bool {
        guard let data else { return false }
        return agentHasNotice(data)
            || !data.collaboration.unknownClients.isEmpty
            || !data.collaboration.detailBadges().isEmpty
    }

    /// Exact panel height for a bottom-docked `PROC`, `AGENT`, or `ALERT` bay strictly below the uncovered watch board.
    static func panelHeight(screen: HistoryPlinthScreen, process: SwiftalProcessPanelState, data: PanelData?) -> CGFloat {
        let h = bayHeight(screen: screen, process: process, data: data)
        return max(HistoryBoard.panelHeight, CGFloat(HistoryTopProcessPlate.dockTop + h + HistoryTopProcessPlate.bottomMargin))
    }

    /// Top of the board in the panel. Locked to `16 pt` across closed, top-process plate, B2 tile bay, `PROC`/`AGENT`/`ALERT` bays, and the 6 o'Clock update bay.
    static func boardTop(_ state: SwiftalPanelState) -> Float {
        boardTop
    }

    // MARK: - 3-Column Bay Rects (Bay-Local Coordinates `0...240`)

    static var headerLeftRect: Rect2D { Rect2D(x: 0, y: 0, width: leftWidth, height: headerHeight) }
    static var headerCenterRect: Rect2D { Rect2D(x: leftWidth, y: 0, width: centerWidth, height: headerHeight) }
    static var headerRightRect: Rect2D { Rect2D(x: leftWidth + centerWidth, y: 0, width: rightWidth, height: headerHeight) }
    static var firstRowY: Float { headerHeight + headerGap }

    static func rowLeftRect(y: Float, height: Float = rowHeight) -> Rect2D {
        Rect2D(x: 0, y: y, width: leftWidth, height: height)
    }

    static func rowCenterRect(y: Float, height: Float = rowHeight) -> Rect2D {
        Rect2D(x: leftWidth, y: y, width: centerWidth, height: height)
    }

    static func rowRightRect(y: Float, height: Float = rowHeight) -> Rect2D {
        Rect2D(x: leftWidth + centerWidth, y: y, width: rightWidth, height: height)
    }

    // MARK: - Motion (4-Stage Horological Deployment: Linkage -> Core Spine Drop -> Cascading Hinged Wings -> Footer)

    static let body = HistoryPlinthLayer.body.id
    static let linkageStageHeight: Float = Float(HistoryBoard.watchHeight)
    static let openDuration: Float = 0.68, foldDuration: Float = 0.50, swapDuration: Float = 0.28
    /// A folded leaf points at the person, so an orthographic camera sees its edge only.
    static let folded: Float = 89.4 * .pi / 180

    static func unfoldWindow(for part: HistoryPlinthLayer, compressed: Bool = false) -> HistoryProcessBayGeometry.StageWindow {
        let scale: Float = compressed ? 0.82 : 1
        func w(_ start: Float, _ duration: Float, _ curve: GPUTimingCurve) -> HistoryProcessBayGeometry.StageWindow {
            .init(start: start * scale, duration: duration * scale, curve: curve)
        }
        switch part {
        case .link:            return w(0.08, 0.16, .easeOut)
        // After a swap nothing stands in its place, so it does not wait.
        case .body:            return compressed ? .init(start: 0, duration: 0.16, curve: .easeOut) : w(0.12, 0.20, .easeOut)
        case .headLeft:        return w(0.26, 0.18, .easeOut)
        case .headRight:       return w(0.28, 0.18, .easeOut)
        case .rowLeft(let i):  return w(0.30 + Float(i) * 0.026, 0.18, .easeOut)
        case .rowRight(let i): return w(0.32 + Float(i) * 0.026, 0.18, .easeOut)
        case .footer:          return w(0.44, 0.16, .easeOut)
        }
    }

    /// Exact reverse order for folding back behind `z = -22` BEFORE the watch dial closes (`0.28 -> 0.46 s`).
    static func foldWindow(for part: HistoryPlinthLayer, compressed: Bool = false) -> HistoryProcessBayGeometry.StageWindow {
        let scale: Float = compressed ? (swapDuration / foldDuration) : 1
        func w(_ start: Float, _ duration: Float, _ curve: GPUTimingCurve) -> HistoryProcessBayGeometry.StageWindow {
            .init(start: start * scale, duration: duration * scale, curve: curve)
        }
        let maxIndex = HistoryPlinthLayer.maxRows - 1
        switch part {
        case .footer:          return w(0.00, 0.10, .easeInOut)
        case .rowRight(let i): return w(0.02 + Float(maxIndex - i) * 0.014, 0.12, .easeInOut)
        case .rowLeft(let i):  return w(0.04 + Float(maxIndex - i) * 0.014, 0.12, .easeInOut)
        case .headRight:       return w(0.10, 0.14, .easeInOut)
        case .headLeft:        return w(0.12, 0.14, .easeInOut)
        // The body of a swap stands until the next one can take its place.
        case .body:            return compressed ? .init(start: swapDuration - 0.12, duration: 0.12, curve: .linear) : w(0.18, 0.14, .easeInOut)
        case .link:            return w(0.24, 0.12, .easeInOut)
        }
    }

    /// The leaf that carries the controls at a point of the bay. `layers` are the leaves of the last scene: a strip or a
    /// footer moves the last rows down, and then a point can lie below all of them.
    static func leaf(at point: Point2D, in layers: Set<String>, footerTop: Float? = nil) -> HistoryPlinthLayer {
        if let footerTop, point.y >= footerTop { return .footer }
        guard point.x < leftWidth || point.x >= leftWidth + centerWidth else { return .body }
        let isLeft = point.x < leftWidth, row = Int((point.y - firstRowY) / rowPitch)
        guard point.y >= firstRowY else { return isLeft ? .headLeft : .headRight }
        let rows = (0...min(row, HistoryPlinthLayer.maxRows - 1)).reversed().map { isLeft ? HistoryPlinthLayer.rowLeft($0) : .rowRight($0) }
        return rows.first { layers.contains($0.id) } ?? .body
    }

    /// Nothing of the body is folded any longer.
    static func stands(_ body: Transform3D?) -> Bool { body.map { abs($0.rotationEuler.x) < 0.01 } ?? false }

    private static let marker = "history.plinth.marker."

    /// `stands`: the screen was open before the panel was covered, so it does not come out again.
    static func markerID(_ state: HistoryPlinthState, stands: Bool = false) -> String {
        marker + state.screen.rawValue + "." + state.phase.rawValue + (stands ? ".stands" : "")
    }

    static func stoodBefore(in scene: RenderScene) -> Bool {
        scene.accessibilityNodes.contains { $0.identifier.map { $0.hasPrefix(marker) && $0.hasSuffix(".stands") } ?? false }
    }

    static func state(in scene: RenderScene) -> HistoryPlinthState? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(marker) else { continue }
            let parts = id.dropFirst(marker.count).split(separator: ".").map(String.init)
            guard parts.count >= 2, let screen = HistoryPlinthScreen(rawValue: parts[0]),
                  let phase = HistoryPlinthState.Phase(rawValue: parts[1]) else { return nil }
            return HistoryPlinthState(screen: screen, phase: phase)
        }
        return nil
    }
}

/// Fixed bounded set of 17 rigid-body spatial layer IDs for the `240 pt` `PROC` / `AGENT` / `ALERT` bay's
/// 4-stage mechanical deployment (zero unbounded layer growth, `scale == .one`, `opacity == 1`, constant anchors).
enum HistoryPlinthLayer: Hashable, Sendable {
    case link
    case body
    case headLeft, headRight
    case rowLeft(Int), rowRight(Int)
    case footer

    static let prefix = "history.plinth."
    static let maxRows = 6

    static var allCases: [Self] {
        var list: [Self] = [.link, .body, .headLeft, .headRight]
        for i in 0..<maxRows {
            list.append(.rowLeft(i))
            list.append(.rowRight(i))
        }
        list.append(.footer)
        return list
    }

    var id: String {
        switch self {
        case .link: Self.prefix + "link"
        case .body: Self.prefix + "body"
        case .headLeft: Self.prefix + "head.l"
        case .headRight: Self.prefix + "head.r"
        case .rowLeft(let i): Self.prefix + "row.\(i).l"
        case .rowRight(let i): Self.prefix + "row.\(i).r"
        case .footer: Self.prefix + "footer"
        }
    }

    static func linkSocketY(for screen: HistoryPlinthScreen) -> Float {
        switch screen {
        case .trace: 120
        case .agents: 128
        case .alerts: 36
        }
    }

    /// Rigid-body settled (`open == true`) or stowed (`open == false`) pose.
    /// Stage 1 (`.link`) extends the horizontal brass coupling shaft out of the active anchored pod's side socket;
    /// Stage 2 (`.body`) swings the `100 pt` center mechanism spine down on the edge where the index plate folds up;
    /// Stage 3 unfolds the left/right hinged wings sequentially from their brass hinge knuckles; Stage 4 swings the footer down on its
    /// own top edge, so nothing of it is left while the body is folded.
    func transform(screen: HistoryPlinthScreen, open: Bool) -> Transform3D {
        switch self {
        case .link:
            let dx: Float = screen == .trace ? -14 : 14
            return Transform3D(
                translation: open ? .zero : SIMD3(dx, 0, -6),
                anchor: SIMD3(0.5, 0.5, 0),
                depthBrightness: open ? 1.0 : 0.45
            )
        case .body:
            return HistoryAssembly.platePose(stands: open)
        case .headLeft, .rowLeft:
            let anchor = SIMD3<Float>(HistoryPlinth.leftWidth / HistoryPlinth.bayWidth, 0.5, 0)
            return Transform3D(
                translation: open ? .zero : SIMD3(0, 0, -1.4),
                rotationEuler: SIMD3(0, open ? 0 : BayGeo.leftWingFoldedYaw, 0),
                anchor: anchor
            )
        case .headRight, .rowRight:
            let anchor = SIMD3<Float>((HistoryPlinth.leftWidth + HistoryPlinth.centerWidth) / HistoryPlinth.bayWidth, 0.5, 0)
            return Transform3D(
                translation: open ? .zero : SIMD3(0, 0, -2.6),
                rotationEuler: SIMD3(0, open ? 0 : BayGeo.rightWingFoldedYaw, 0),
                anchor: anchor
            )
        case .footer:
            return HistoryAssembly.platePose(stands: open)
        }
    }
}

/// Drives the 4-stage horological unfolding and reverse folding of `PROC` / `AGENT` / `ALERT` bays purely on the GPU
/// via staggered `SpatialTransition` flights. Zero layout passes, zero timers, exact 1:1 scale, zero opacity fade.
final class HistoryPlinthDrive: @unchecked Sendable {
    private var active: HistoryPlinthState?
    private var flights: [String: SpatialTransition] = [:]
    private var known: Set<String> = []
    private var opening: (start: Double, compressed: Bool)?

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let layers = Dictionary(
            scene.spatialLayers.lazy.filter { $0.id.hasPrefix(HistoryPlinthLayer.prefix) }.map { ($0.id, $0.declared) }
        ) { $1 }
        guard let state = HistoryPlinth.state(in: scene), layers[HistoryPlinth.body] != nil else {
            // Without animation the screen stands there at once. It does not come out again when the animation is back.
            (active, flights, known, opening) = (HistoryPlinth.state(in: scene), [:], [], nil)
            return []
        }
        if active == nil, HistoryPlinth.stoodBefore(in: scene) { active = state }
        let late = Set(layers.keys).subtracting(known)
        known = Set(layers.keys)
        // Live telemetry updates while open or already transitioning keep existing GPU flights untouched. A row or a banner
        // that only comes now still holds the stowed pose of `showPlinth`. It snaps to its place, or it waits for its turn if
        // the screen is still opening.
        guard state != active else {
            return HistoryPlinthLayer.allCases.compactMap { part in
                guard late.contains(part.id), let settled = layers[part.id] else { return nil }
                let stowed = part.transform(screen: state.screen, open: false)
                let window = HistoryPlinth.unfoldWindow(for: part, compressed: opening?.compressed ?? false)
                let turn = opening.map { $0.start + Double(window.start) } ?? now, waits = state.phase == .open && now < turn
                let flight = SpatialTransition(
                    id: part.id, from: state.phase == .open && !waits ? settled : stowed, to: state.phase == .open ? settled : stowed,
                    timeline: GPUTimeline(startTime: waits ? turn : now, duration: waits ? window.duration : 0, curve: window.curve))
                flights[part.id] = flight
                return flight
            }
        }
        let before = active
        active = state
        opening = state.phase == .open ? (now, before != nil) : nil

        var changes: [SpatialTransition] = []
        switch (state.phase, before?.phase) {
        case (.open, nil), (.open, .swapping) where before?.screen != state.screen:
            let compressed = before?.phase == .swapping
            for part in HistoryPlinthLayer.allCases {
                let id = part.id
                guard let settled = layers[id] else { continue }
                let from = part.transform(screen: state.screen, open: false)
                let window = HistoryPlinth.unfoldWindow(for: part, compressed: compressed)
                let flight = SpatialTransition(
                    id: id,
                    from: from,
                    to: settled,
                    timeline: GPUTimeline(startTime: now + Double(window.start), duration: window.duration, curve: window.curve)
                )
                flights[id] = flight
                changes.append(flight)
            }
        case (.open, _):
            // Re-tapped mid-close or mid-swap: smoothly reverse every part immediately from its exact live on-screen pose.
            // Another screen takes the same leaves over where they are. Only its linkage comes from the side of its own key.
            // Wings that swing out of a body that is still tilted look torn, so they wait until it stands.
            let bodyStands = HistoryPlinth.stands(flights[HistoryPlinth.body]?.transform(at: now))
            for part in HistoryPlinthLayer.allCases {
                let id = part.id
                guard let settled = layers[id] else { continue }
                let from = (part != .link || before?.screen == state.screen ? flights[id]?.transform(at: now) : nil)
                    ?? part.transform(screen: state.screen, open: false)
                let window = HistoryPlinth.unfoldWindow(for: part, compressed: true)
                let wait = bodyStands || part == .link ? 0 : Double(window.start)
                let flight = SpatialTransition(
                    id: id,
                    from: from,
                    to: settled,
                    timeline: GPUTimeline(startTime: now + wait, duration: window.duration, curve: .easeOut)
                )
                flights[id] = flight
                changes.append(flight)
            }
        case (.closing, nil):
            for part in HistoryPlinthLayer.allCases {
                let id = part.id
                guard layers[id] != nil else { continue }
                let stowed = part.transform(screen: state.screen, open: false)
                let flight = SpatialTransition(id: id, from: stowed, to: stowed,
                                               timeline: GPUTimeline(startTime: now, duration: 0, curve: .easeOut))
                flights[id] = flight
                changes.append(flight)
            }
        case (.closing, _), (.swapping, _):
            let compressed = state.phase == .swapping
            for part in HistoryPlinthLayer.allCases {
                let id = part.id
                guard let declared = layers[id] else { continue }
                let from = (before?.screen == state.screen ? flights[id]?.transform(at: now) : nil) ?? declared
                let to = part.transform(screen: state.screen, open: false)
                let window = HistoryPlinth.foldWindow(for: part, compressed: compressed)
                let flight = SpatialTransition(
                    id: id,
                    from: from,
                    to: to,
                    timeline: GPUTimeline(startTime: now + Double(window.start), duration: window.duration, curve: window.curve)
                )
                flights[id] = flight
                changes.append(flight)
            }
        }
        return changes
    }
}

// MARK: - Option 2: Outer Watch-Case Physical Appendages (Pure 280 pt Closed Watch Height)

/// Pure responsive geometry for the 3 sculptural outer watch-case appendages bolted to the DEM board perimeter.
/// Guarantees zero clipping inside `[2, panelWidth - 2]` and zero overlap with B1/B2 tiles across `320`, `360`, and `380 pt`.
struct HistoryCasePodsLayout: Equatable, Sendable {
    let panelWidth: Float
    let panelHeight: Float
    let boardLeading: Float
    let boardTop: Float
    let bayLeading: Float
    let bayTopY: Float
    let compact: Bool

    let procPod: Rect2D
    let agentPod: Rect2D
    let alertPod: Rect2D
    let agentCrownWidth: Float
    /// Recessed `DEMCollaboration` horological link detent slot inside `agentPod`'s cutaway chamber.
    let agentCollabBox: Rect2D

    init(panelWidth: Float, panelHeight: Float = Float(HistoryBoard.watchHeight), boardTop: Float = HistoryPlinth.boardTop) {
        self.panelWidth = panelWidth
        self.panelHeight = panelHeight
        self.boardTop = boardTop
        let boardLeading = (panelWidth - HistoryBoard.size.width) / 2
        let boardRight = boardLeading + HistoryBoard.size.width
        self.boardLeading = boardLeading
        self.bayLeading = (panelWidth - HistoryPlinth.bayWidth) / 2
        self.bayTopY = boardTop + BayGeo.bayTop
        // Keep compact inboard routing for every width < 360 pt so the wide outboard ALERT shaft always clears
        // AGENT's protruding fluted winding crown (`agentPod.maxX + 1.95`) AND stays inside `[2, panelWidth - 2]`.
        let compact = panelWidth < 360
        self.compact = compact

        // At 320 pt: boardLeading = 31, MEM left = 50.26, SSD right = 269.74, 2-fan E-core max = 286.9 (L + 255.9).
        // Pods bolt onto the stationary outer Gimbal Cradle cleanly clear of both B1/B2 and panel edges across 320...380 pt.
        let sideW: Float = compact ? 34 : 46
        let sideH: Float = compact ? 66 : 74
        let procX: Float = compact ? 3 : max(4, boardLeading - 40)
        let agentX: Float = compact ? (panelWidth - 3 - sideW) : min(panelWidth - 4 - sideW, boardRight - 6)
        let alertW: Float = compact ? 31 : 46
        let alertH: Float = compact ? 58 : 66
        let alertX: Float = compact ? (panelWidth - 2 - alertW) : min(panelWidth - 4 - alertW, max(boardLeading + 256.5, boardRight - 2))

        self.procPod = Rect2D(x: procX, y: boardTop + 124, width: sideW, height: sideH)
        self.agentPod = Rect2D(x: agentX, y: boardTop + 132, width: sideW, height: sideH)
        self.alertPod = Rect2D(x: alertX, y: boardTop + 34, width: alertW, height: alertH)

        let crownW: Float = compact ? 6.0 : 8.5
        self.agentCrownWidth = crownW
        let agentBodyW = sideW - crownW + 1.5
        let chamber = Rect2D(x: agentX + 3.5, y: boardTop + 132 + 7.0, width: agentBodyW - 7.0, height: sideH - 22.0)
        self.agentCollabBox = Rect2D(
            x: chamber.x + 1.6,
            y: chamber.maxY - 12.0,
            width: max(16, chamber.width - 3.2),
            height: 8.5
        )
    }

    func podRect(for screen: HistoryPlinthScreen) -> Rect2D {
        switch screen {
        case .trace: procPod
        case .agents: agentPod
        case .alerts: alertPod
        }
    }

    /// Stationary outer Gimbal Cradle rails and trunnion socket seams strictly outside MEM (`L+19.26`),
    /// SSD (`L+238.74`), E-core slot (`L+241.10`), and 2-fan E-core outer wheel (`L+255.0`).
    var leftCaseSeamX: Float { boardLeading + 13.5 }
    var rightCaseSeamX: Float { boardLeading + 245.5 }
    var alertHornSeamX: Float { boardLeading + 255.5 }
    var trunnionY: Float { boardTop + 124.0 }
    var soleY: Float { boardTop + 239.0 }
    var ptoCenterX: Float { bayLeading + HistoryPlinth.bayWidth / 2 }

    /// Rightmost outer extent of the `AGENT` pod's protruding fluted winding crown (including `0.45 pt` rim).
    var agentCrownRight: Float { agentPod.maxX + 1.95 }

    /// Articulated brass hinge linkage routing along the stationary outer Gimbal Cradle rails down through the
    /// 6 o'Clock PTO Docking Manifold into the bottom bay (`y = 265 pt`), never crossing B1 or B2.
    func linkagePoints(for screen: HistoryPlinthScreen) -> [Point2D] {
        let dockY = HistoryTopProcessPlate.dockTop - 1.5
        switch screen {
        case .trace:
            return [
                Point2D(x: procPod.maxX - 1.0, y: procPod.midY),
                Point2D(x: leftCaseSeamX, y: procPod.midY),
                Point2D(x: leftCaseSeamX, y: soleY),
                Point2D(x: ptoCenterX, y: soleY),
                Point2D(x: ptoCenterX, y: dockY)
            ]
        case .agents:
            return [
                Point2D(x: agentPod.x + 1.0, y: agentPod.midY),
                Point2D(x: rightCaseSeamX, y: agentPod.midY),
                Point2D(x: rightCaseSeamX, y: soleY),
                Point2D(x: ptoCenterX, y: soleY),
                Point2D(x: ptoCenterX, y: dockY)
            ]
        case .alerts:
            return [
                Point2D(x: alertPod.x + 1.0, y: alertPod.midY),
                Point2D(x: alertHornSeamX, y: alertPod.midY),
                Point2D(x: alertHornSeamX, y: trunnionY),
                Point2D(x: rightCaseSeamX, y: trunnionY),
                Point2D(x: rightCaseSeamX, y: soleY),
                Point2D(x: ptoCenterX, y: soleY),
                Point2D(x: ptoCenterX, y: dockY)
            ]
        }
    }
}

/// Option 2 outer watch-case physical appendages bolted to the DEM board perimeter.
/// Mounts Left Flank `PROC` plumb-scale pod, Right Flank `AGENT` winding crown & clutch pod (with live
/// `DEMCollaboration` hardware + 600 ms GPU impulses), and Upper-Right ~2 o'clock `ALERT` minute-repeater bell turret.
struct HistoryCasePodsView: SwiftalView {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let collaboration: CollaborationPresentation
    let onSelect: @Sendable (HistoryPlinthScreen) -> Void

    var body: some SwiftalView {
        let width = Float(panel.size.width)
        let fullHeight = Float(panel.size.height)
        let railHeight = panel.historyPlinth == nil
            ? min(fullHeight, Float(HistoryBoard.watchHeight))
            : min(fullHeight, HistoryPlinth.linkageStageHeight)
        let size = Size2D(width: width, height: railHeight)
        let stands = panel.assembly?.stands ?? true
        let contrast = panel.theme.options.increaseContrast
        let lowPower = panel.theme.options.lowPower
        let still = panel.theme.options.still
        let open = panel.historyPlinth.flatMap { $0.phase == .closing ? nil : $0.screen }
        let linkedScreen = panel.historyPlinth?.screen
        let layout = HistoryCasePodsLayout(panelWidth: width, panelHeight: railHeight, boardTop: HistoryPlinth.boardTop(panel))
        let collab = collaboration
        let collabCtx = CollaborationDrawContext(
            contrast: contrast,
            lowPower: lowPower,
            reduceMotion: panel.theme.options.reduceMotion,
            selected: open == .agents,
            focused: panel.focusedID == "history.key.agents",
            still: collab.isStatic
        )
        let procSignal = HistoryPlinthScreen.trace.podSignal(panel.data, process)
        let agentSignal = HistoryPlinthScreen.agents.podSignal(panel.data, process)
        let orphanDanger = OrphanDangerCard.isDanger(panel.data.screen.orphans)
        let stopBar = HistoryStopBar(panel.data.screen.tree, process)
        let activeSessions = collab.summary.activePeerCount
        let hasDrift = collab.summary.hasDrift
        let demRequests = panel.demRequestMarks
        let animateAgentCrown = panel.assembly == nil && !still && !contrast && demRequests.hasActiveRequests

        let alertMode: AlertPodMode = {
            if stopBar.isRinging { return .ringing }
            if process.alertMessage != nil { return .warning }
            return stopBar.armed ? .armedQuiet : .off
        }()
        let orphanCount = panel.data.screen.orphans?.matched ?? panel.data.screen.orphans?.processes.count ?? 0

        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true
        let trains = panel.trains

        func linkageSurface(_ screen: HistoryPlinthScreen) -> some SwiftalView {
            let socketY = HistoryPlinthLayer.linkSocketY(for: screen)
            let linkHeight = max(1, railHeight - socketY)
            return Surface3D(id: HistoryPlinthLayer.link.id,
                             transform: HistoryPlinthLayer.link.transform(screen: screen, open: true)) {
                Canvas(size: Size2D(width: width, height: linkHeight)) { f, out in
                    out.translated(by: Point2D(x: f.x, y: f.y - socketY)) { Self.drawBayLinkage(&$0, layout: layout, screen: screen, contrast: contrast, lowPower: lowPower) }
                }.frame(width: width, height: linkHeight)
            }
            .frame(width: width, height: linkHeight)
            .padding(EdgeInsets(top: socketY, leading: 0))
        }

        func podSurface(_ screen: HistoryPlinthScreen, _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
            let id = still ? ("history.height.part.pod." + screen.rawValue) : HistoryPartingLayer.pod(screen).id
            return Surface3D(id: id, transform: .identity) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { draw(&$0) }
                }.frame(width: width, height: railHeight)
            }.frame(width: width, height: railHeight)
        }

        return L10n.withLocale(panel.language.rawValue) {
            let agentCollabA11y = collab.status.railAccessibilitySummary ?? L10n.text("agent.idle")
            let procA11yValue = orphanDanger ? L10n.text("orphan.count", orphanCount) : L10n.text("bay.topProcesses")
            let alertA11yValue: String = switch alertMode {
            case .off: L10n.text("alerts.off", process.metric.label)
            case .armedQuiet: L10n.text("plinth.noneOver")
            case .warning: process.alertMessage.map { L10n.text($0) } ?? L10n.text("fault.warn")
            case .ringing: L10n.text("alerts.count", process.metric.label, stopBar.over)
            }
            return Viewport3D(id: "history.rail", camera: camera, depthBuffer: .automatic) {
                Surface3D(id: panel.assembly == nil ? "history.height.keys" : HistoryAssembly.keys,
                          transform: HistoryAssembly.keysPose(stands: stands)) {
                    ZStack(alignment: .topLeading) {
                        Canvas(size: size) { f, out in
                            out.translated(by: f.origin) { local in
                                Self.drawGimbalCradle(&local, layout: layout, contrast: contrast, lowPower: lowPower)
                                if still, let open {
                                    Self.drawBayLinkage(&local, layout: layout, screen: open, contrast: contrast, lowPower: lowPower)
                                }
                            }
                        }.frame(width: width, height: railHeight)

                        if !still, let linkedScreen {
                            linkageSurface(linkedScreen)
                        }

                        podSurface(.trace) { local in
                            Self.drawProcPod(&local, layout: layout, selected: open == .trace,
                                             focused: panel.focusedID == "history.key.trace",
                                             signal: procSignal, orphanDanger: orphanDanger,
                                             trains: trains, still: still,
                                             contrast: contrast, lowPower: lowPower)
                        }
                        podSurface(.agents) { local in
                            Self.drawAgentPod(&local, layout: layout, selected: open == .agents,
                                              focused: panel.focusedID == "history.key.agents",
                                              signal: agentSignal, activeSessions: activeSessions,
                                              hasDrift: hasDrift, collaboration: collab, collabCtx: collabCtx,
                                              trains: trains, still: still,
                                              contrast: contrast, lowPower: lowPower,
                                              hideCrown: animateAgentCrown)
                        }
                        podSurface(.alerts) { local in
                            Self.drawAlertPod(&local, layout: layout, selected: open == .alerts,
                                              focused: panel.focusedID == "history.key.alerts",
                                              mode: alertMode, contrast: contrast, lowPower: lowPower)
                        }

                        if panel.assembly == nil {
                            HistoryPodsRequestOverlay(marks: demRequests, layout: layout, size: size,
                                                      contrast: contrast, still: still)
                        }

                        if let motion = collab.motion {
                            motion.overlayLayers(slot: .rail, size: size, frame: layout.agentCollabBox)
                        }

                        HistoryPlinthScreen.allCases.map { screen in
                            let rect = layout.podRect(for: screen)
                            let id = "history.key." + screen.rawValue
                            let flag = screen.wantsAttention(panel.data, process)
                            let label = flag ? screen.title + ", " + L10n.text("fault.warn") : screen.title
                            let value: String? = switch screen {
                            case .trace: procA11yValue
                            case .agents: agentCollabA11y
                            case .alerts: alertA11yValue
                            }
                            return Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }
                                .frame(width: rect.width, height: rect.height)
                                .onTap { onSelect(screen) }
                                .focusable(id: id, action: { onSelect(screen) })
                                .cursor(.pointingHand)
                                .accessibility(identifier: id, label: label, value: value,
                                               help: L10n.text("plinth.keyHelp"), role: .button,
                                               isSelected: open == screen, isEnabled: true)
                                .padding(EdgeInsets(top: rect.y, leading: rect.x))
                        }
                    }.frame(width: width, height: railHeight)
                }
            }.frame(width: width, height: railHeight)
        }
    }

    enum AlertPodMode: Equatable, Sendable {
        case off, armedQuiet, warning, ringing
    }

    // MARK: - Stationary Outer Marine Chronometer Gimbal Cradle & 6 o'Clock PTO Docking Manifold

    private static func drawGimbalCradle(_ out: inout PrimitiveEmitter, layout: HistoryCasePodsLayout,
                                         contrast: Bool, lowPower: Bool) {
        let leftX = layout.leftCaseSeamX
        let rightX = layout.rightCaseSeamX
        let trunY = layout.trunnionY
        let soleY = layout.soleY
        let centerX = layout.ptoCenterX
        let rim = contrast ? F.ivory : F.brassDark

        // Stationary left & right Gimbal Cradle side rails linking the 9/3 o'clock trunnion bearing sockets down to the
        // lower cradle cross-member at `soleY`, plus the upper-right Gimbal Cradle stanchion rising to bolt the ALERT turret.
        for x in [leftX, rightX] {
            let rail = [Point2D(x: x, y: trunY), Point2D(x: x, y: soleY)]
            out.polyline(rail, color: F.rivetShadow, width: 3.6, glow: 0)
            out.polyline(rail, color: contrast ? F.sootCharcoal : F.castIron, width: 2.2, glow: 0)
            out.polyline(rail, color: rim.opacity(0.8), width: 0.7, glow: 0)
        }
        // Upper-right Gimbal Cradle stanchion steps outboard to `alertHornSeamX` (`L+255.5`) above the 3 o'clock
        // trunnion so it clears the 2-fan B1 E-core outer barrel (`L+253.7`) across all widths (`320...380 pt`).
        let hornX = layout.alertHornSeamX
        let alertTopY = layout.alertPod.y + 19.5
        let upperRightRail = [
            Point2D(x: hornX, y: alertTopY),
            Point2D(x: hornX, y: trunY),
            Point2D(x: rightX, y: trunY)
        ]
        out.polyline(upperRightRail, color: F.rivetShadow, width: 3.6, glow: 0)
        out.polyline(upperRightRail, color: contrast ? F.sootCharcoal : F.castIron, width: 2.2, glow: 0)
        out.polyline(upperRightRail, color: rim.opacity(0.8), width: 0.7, glow: 0)
        // Lower stationary Gimbal Cradle cross-member feeding the 6 o'Clock PTO Docking Manifold.
        let lowerBar = [Point2D(x: leftX, y: soleY), Point2D(x: rightX, y: soleY)]
        out.polyline(lowerBar, color: F.rivetShadow, width: 3.8, glow: 0)
        out.polyline(lowerBar, color: contrast ? F.sootCharcoal : F.castIron, width: 2.4, glow: 0)
        out.polyline(lowerBar, color: rim.opacity(0.85), width: 0.75, glow: 0)

        // 9 o'clock & 3 o'clock machined brass trunnion bearing sockets suspending the tilting movement caliber.
        for tx in [leftX, rightX] {
            let socket = Rect2D(x: tx - 3.2, y: trunY - 5.2, width: 6.4, height: 10.4)
            out.chamferRect(socket.expanded(0.45), cut: 1.2, fill: F.rivetShadow)
            out.chamferRect(socket, cut: 1.0, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brassBright, borderWidth: 0.75)
            out.circle(.disk(Point2D(x: tx, y: trunY), 2.3), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: tx, y: trunY), 1.5), fill: contrast ? F.ivory : F.brassBright)
            if !contrast {
                out.circle(.disk(Point2D(x: tx, y: trunY), 0.7), fill: F.copper)
            }
        }

        // Permanent 6 o'Clock PTO Docking Manifold housing centered beneath the movement (`x = ptoCenterX, y = soleY`).
        let manifold = Rect2D(x: centerX - 24, y: soleY - 3.0, width: 48, height: 6.8)
        out.chamferRect(manifold.expanded(0.45), cut: 1.3, fill: F.rivetShadow)
        out.chamferRect(manifold, cut: 1.1, fill: contrast ? F.rivetShadow : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.7)
        if !contrast {
            for rx in [centerX - 18, centerX, centerX + 18] {
                F.rivet(&out, at: Point2D(x: rx, y: soleY + 0.4), radius: 0.95, cap: F.brassBright)
            }
        }
    }

    // MARK: - Active Pod Anchor Retract Detent & In-Place Brass Hinge Coupling

    private static func drawActivePodRetractDetent(_ out: inout PrimitiveEmitter, rect: Rect2D,
                                                   accent: ColorRGBA, contrast: Bool) {
        // Subtle crisp top-center brass latch badge showing this anchored pod clicks in-place (0 pt travel) to stow.
        let badge = Rect2D(x: rect.midX - 7.5, y: rect.y + 1.4, width: 15.0, height: 4.8)
        out.roundedRect(badge, fill: F.rivetShadow, cornerRadius: 1.0,
                        border: contrast ? F.ivory : accent, borderWidth: 0.65)
        out.line(from: Point2D(x: badge.midX - 3.5, y: badge.midY),
                 to: Point2D(x: badge.midX + 3.5, y: badge.midY),
                 color: contrast ? F.ivory : accent, width: 1.0, glow: 0)
    }

    private static func drawBayLinkage(_ out: inout PrimitiveEmitter, layout: HistoryCasePodsLayout,
                                       screen: HistoryPlinthScreen, contrast: Bool, lowPower: Bool) {
        let pts = layout.linkagePoints(for: screen)
        guard !pts.isEmpty else { return }
        let rodColor = contrast ? F.ivory
            : (screen == .alerts ? F.rustBright : (screen == .agents ? F.verdigrisBright : F.amberWarm))
        F.bayArticulatedLinkage(&out, points: pts, accent: rodColor, contrast: contrast, lowPower: lowPower)
        if let end = pts.last {
            let boss = Rect2D(x: end.x - 6.0, y: end.y - 4.5, width: 12.0, height: 5.5)
            out.chamferRect(boss.expanded(0.4), cut: 1.0, fill: F.rivetShadow)
            out.chamferRect(boss, cut: 0.8, fill: contrast ? F.rivetShadow : F.castIron,
                            border: rodColor, borderWidth: 0.75)
        }
    }

    // MARK: - Left Flank: PROC Cantilevered Plumb-Scale Pod

    private static func drawProcPod(_ out: inout PrimitiveEmitter, layout: HistoryCasePodsLayout,
                                    selected: Bool, focused: Bool, signal: HistoryPlinthScreen.PodSignal,
                                    orphanDanger: Bool, trains: HistoryTrains, still: Bool,
                                    contrast: Bool, lowPower: Bool) {
        let rect = layout.procPod
        let compact = layout.compact
        let isWarn: Bool = if case .warning = signal { true } else { false }
        let rim: ColorRGBA = focused ? F.verdigrisBright
            : contrast ? F.ivory
            : selected ? F.amberWarm
            : isWarn ? F.rustBright : F.brass

        // Twin cast-iron mounting brackets bolted onto the stationary outer Gimbal Cradle left rail (`leftCaseSeamX`).
        let lugLeft = rect.maxX - 2.0
        let lugRight = max(lugLeft + 5.0, layout.leftCaseSeamX + 1.0)
        for by in [rect.y + 11.0, rect.maxY - 17.0] {
            let lug = Rect2D(x: lugLeft, y: by, width: lugRight - lugLeft, height: 5.8)
            out.chamferRect(lug.expanded(0.4), cut: 1.0, fill: F.rivetShadow)
            out.chamferRect(lug, cut: 0.8, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.65)
            if !contrast {
                F.rivet(&out, at: Point2D(x: lug.maxX - 2.6, y: lug.midY), radius: 0.9, cap: F.brass)
            }
        }
        let procRotor = still ? GPURotor() : trains.rotor(.rear, teeth: 8, forward: true)
        F.bayMiniGear(&out, center: Point2D(x: rect.maxX + 1.2, y: rect.midY),
                      radius: compact ? 4.4 : 5.2, teeth: 8, color: F.brass, contrast: contrast,
                      rotor: procRotor, pawlLocked: still)

        if !contrast && !lowPower {
            F.cast(&out, rect, cornerRadius: 4.0, height: selected ? 2.6 : 1.9, selected ? 0.8 : 0.65)
        }
        F.rivetedPlate(&out, rect, cut: 3.8, fill: F.sootCharcoal, bevel: contrast ? F.rivetShadow : F.castIron,
                       rim: rim, doubleHairline: false, rivets: true, rivetInset: 3.4, rivetRadius: 0.9)

        // Vertical plumb sight-glass chamber with brass scale ticks, pivoting rocker, and tapered copper plumb-bob.
        let insetX: Float = compact ? 4.2 : 5.5
        let glass = Rect2D(x: rect.x + insetX, y: rect.y + 7.0, width: rect.width - insetX * 2, height: rect.height - 22.0)
        out.roundedRect(glass, fill: F.rivetShadow, cornerRadius: 2.2,
                        border: contrast ? F.ivory : (selected ? F.amberWarm : F.brassDark), borderWidth: 0.7)
        if !contrast {
            out.roundedRect(glass.expanded(-1.0), fill: F.brassDark.opacity(selected ? 0.16 : 0.08), cornerRadius: 1.6)
            out.line(from: Point2D(x: glass.midX, y: glass.y + 4.0), to: Point2D(x: glass.midX, y: glass.maxY - 3.0),
                     color: F.brassDark.opacity(0.45), width: 0.6, glow: 0)
        }
        let tickLen: Float = compact ? 3.2 : 4.6
        for step in 1...4 {
            let ty = glass.y + glass.height * Float(step) / 5.0
            out.line(from: Point2D(x: glass.x + 1.2, y: ty), to: Point2D(x: glass.x + 1.2 + tickLen, y: ty),
                     color: contrast ? F.ivory : F.brass.opacity(0.75), width: 0.6, glow: 0)
            out.line(from: Point2D(x: glass.maxX - 1.2 - tickLen, y: ty), to: Point2D(x: glass.maxX - 1.2, y: ty),
                     color: contrast ? F.ivory : F.brass.opacity(0.75), width: 0.6, glow: 0)
        }
        let rockY = glass.y + 7.5
        // Hardened-steel fulcrum pedestal & knife-edge pivot triangle
        let ped = Rect2D(x: glass.midX - 2.2, y: glass.y + 1.4, width: 4.4, height: 5.0)
        out.chamferRect(ped, cut: 0.7, fill: contrast ? F.sootCharcoal : F.castIron,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.5)
        F.rod(&out, Point2D(x: glass.x + 2.4, y: rockY - 1.8), Point2D(x: glass.maxX - 2.4, y: rockY + 2.0),
              gauge: 2.0, shadows: false)
        out.circle(.disk(Point2D(x: glass.midX, y: rockY), 2.1), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: glass.midX, y: rockY), 1.4), fill: contrast ? F.ivory : F.brassBright)
        // Twin brass balance suspension chains & turned cylindrical copper plumb-bob
        let plumbY = glass.y + glass.height * 0.48
        out.line(from: Point2D(x: glass.midX, y: rockY + 2.0), to: Point2D(x: glass.midX, y: plumbY - 2.2),
                 color: contrast ? F.ivory : F.brassBright, width: 1.0, glow: 0)
        // Brass stirrup yoke holding the poise weight
        out.line(from: Point2D(x: glass.midX - 3.6, y: plumbY), to: Point2D(x: glass.midX, y: plumbY - 2.5),
                 color: contrast ? F.ivory : F.brass, width: 0.85, glow: 0)
        out.line(from: Point2D(x: glass.midX + 3.6, y: plumbY), to: Point2D(x: glass.midX, y: plumbY - 2.5),
                 color: contrast ? F.ivory : F.brass, width: 0.85, glow: 0)
        let plumbW: Float = compact ? 8.6 : 12.0
        let plumb = Rect2D(x: glass.midX - plumbW / 2, y: plumbY, width: plumbW, height: compact ? 9.6 : 11.2)
        out.chamferRect(plumb.expanded(0.45), cut: 2.2, fill: F.rivetShadow)
        out.chamferRect(plumb, cut: 2.0, fill: contrast ? F.ivory : F.copper,
                        border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.7,
                        gradient: contrast ? nil : F.lit(F.copper, 0.35, 0.45))
        if !contrast {
            out.line(from: Point2D(x: plumb.x + 1.0, y: plumb.midY), to: Point2D(x: plumb.maxX - 1.0, y: plumb.midY),
                     color: F.brassBright.opacity(0.85), width: 0.9, glow: 0)
        }
        // Tapered brass pointer needle down into lower graduated guide bracket
        out.line(from: Point2D(x: plumb.midX, y: plumb.maxY), to: Point2D(x: plumb.midX, y: plumb.maxY + 4.2),
                 color: contrast ? F.ivory : F.brassBright, width: 1.3, glow: 0)
        out.line(from: Point2D(x: glass.x + 3.0, y: glass.maxY - 3.2), to: Point2D(x: glass.maxX - 3.0, y: glass.maxY - 3.2),
                 color: contrast ? F.ivory.opacity(0.6) : F.brassDark, width: 0.8, glow: 0)

        // Tripped red orphan catch pin when orphaned processes await cleanup.
        if orphanDanger {
            let pin = Point2D(x: glass.maxX - 3.4, y: glass.y + 3.8)
            if !lowPower && !contrast {
                out.circle(.disk(pin, 3.6), fill: F.rustBright.opacity(0.24))
            }
            out.circle(.disk(pin, 2.2), fill: contrast ? F.ivory : F.rustBright)
        }

        let tag = Rect2D(x: rect.x + 2.8, y: rect.maxY - 11.8, width: rect.width - 5.6, height: 9.0)
        F.ironPlate(&out, [tag], contrast: contrast, shadows: !lowPower && !contrast)
        F.nameplate(&out, "PROC", tag, alignment: .center,
                           metal: contrast ? F.ivory : (selected ? F.amberWarm : (orphanDanger ? F.rustBright : F.brassBright)),
                           contrast: contrast, shadows: !lowPower)

        if selected {
            drawActivePodRetractDetent(&out, rect: rect, accent: F.amberWarm, contrast: contrast)
        }
        if focused {
            drawPodFocusRing(&out, rect: rect, cut: 3.8, contrast: contrast)
        }
    }

    // MARK: - Right Flank: AGENT Side Winding Crown & Clutch Coupler Pod (Hosts DEMCollaboration)

    private static func drawAgentPod(_ out: inout PrimitiveEmitter, layout: HistoryCasePodsLayout,
                                     selected: Bool, focused: Bool, signal: HistoryPlinthScreen.PodSignal,
                                     activeSessions: Int, hasDrift: Bool,
                                     collaboration: CollaborationPresentation, collabCtx: CollaborationDrawContext,
                                     trains: HistoryTrains, still: Bool,
                                     contrast: Bool, lowPower: Bool, hideCrown: Bool = false) {
        let rect = layout.agentPod
        let compact = layout.compact
        let crownW = layout.agentCrownWidth
        let isWarn: Bool = if case .warning = signal { true } else { false }
        let rim: ColorRGBA = focused ? F.verdigrisBright
            : contrast ? F.ivory
            : selected ? F.verdigrisBright
            : isWarn ? F.amberWarm : F.brass

        // Permanent riveted brass stem collar bolted cleanly onto the stationary outer Gimbal Cradle right rail
        // (unified topology across all widths; never split by `bridgedForAlert`).
        let collarLeft = layout.rightCaseSeamX - 1.0
        let collarRight = rect.x + 2.0
        let collarW = max(5.0, collarRight - collarLeft)
        let collar = Rect2D(x: collarLeft, y: rect.midY - 10.5, width: collarW, height: 21.0)
        out.chamferRect(collar.expanded(0.45), cut: 1.2, fill: F.rivetShadow)
        out.chamferRect(collar, cut: 1.0, fill: contrast ? F.rivetShadow : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.7)
        if !contrast {
            F.rivet(&out, at: Point2D(x: collar.x + 2.4, y: collar.y + 4.2), radius: 0.85, cap: F.brass)
            F.rivet(&out, at: Point2D(x: collar.x + 2.4, y: collar.maxY - 4.2), radius: 0.85, cap: F.brass)
        }

        let body = Rect2D(x: rect.x, y: rect.y, width: rect.width - crownW + 1.5, height: rect.height)
        if !contrast && !lowPower {
            F.cast(&out, body, cornerRadius: 4.0, height: selected ? 2.6 : 1.9, selected ? 0.8 : 0.65)
        }
        // Exposed knurled watchmaker's winding crown + permanent neck helical return spring on the outer right edge
        // (hidden when `HistoryPodsRequestOverlay` drives the animated sliding crown + compressing coil spring).
        if !hideCrown {
            let crownH: Float = compact ? 24.0 : 28.0
            let crown = Rect2D(x: body.maxX - 1.5, y: body.y + 13.0, width: crownW + 1.5, height: crownH)
            if !contrast {
                HistoryRequestDrawing.coilSpring(&out,
                                                 from: Point2D(x: body.maxX - 0.5, y: body.midY),
                                                 to: Point2D(x: crown.maxX - 2.0, y: body.midY),
                                                 radius: 2.0, coils: 4, color: F.brassDark, width: 0.65)
            }
            out.chamferRect(crown.expanded(0.45), cut: 1.5, fill: F.rivetShadow)
            out.chamferRect(crown, cut: 1.3, fill: contrast ? F.ivory : F.brass,
                            border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.65)
            let ridges = compact ? 5 : 6
            for ridge in 0..<ridges {
                let ry = crown.y + 3.2 + Float(ridge) * (crownH - 6.4) / Float(max(1, ridges - 1))
                out.line(from: Point2D(x: crown.x + 1.1, y: ry), to: Point2D(x: crown.maxX - 1.0, y: ry),
                         color: contrast ? F.rivetShadow : F.brassDark, width: 0.95, glow: 0)
            }
        }

        F.rivetedPlate(&out, body, cut: 3.8, fill: F.sootCharcoal, bevel: contrast ? F.rivetShadow : F.castIron,
                       rim: rim, doubleHairline: false, rivets: true, rivetInset: 3.2, rivetRadius: 0.85)

        // Cutaway chamber: meshed dog-clutch gear on top + live DEMCollaboration horological detent below.
        let chamber = Rect2D(x: body.x + 3.5, y: body.y + 7.0, width: body.width - 7.0, height: body.height - 22.0)
        out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 2.2,
                        border: contrast ? F.ivory : (selected ? F.verdigrisBright : F.brassDark), borderWidth: 0.65)
        let gearCenter = Point2D(x: chamber.midX, y: chamber.y + (compact ? 11.5 : 13.5))
        let gearCol: ColorRGBA = isWarn ? F.amberWarm : (activeSessions > 0 ? F.verdigrisBright : F.brass)
        let agentRotor = (still || activeSessions == 0) ? GPURotor() : trains.rotor(.rear, teeth: 9, forward: true)
        F.bayMiniGear(&out, center: gearCenter, radius: compact ? 6.0 : 8.0, teeth: 9,
                      color: gearCol, contrast: contrast, rotor: agentRotor, pawlLocked: activeSessions == 0 || still)

        // Live DEMCollaboration horological link detent hardware (pawl / shutter / split index / fault flag / static exchange).
        collaboration.status.drawRail(&out, layout.agentCollabBox, collabCtx)

        // Tripped amber semaphore notch when registration needs attention (path drift / conflict / check failed).
        if isWarn || hasDrift {
            let flag = Rect2D(x: chamber.maxX - 6.2, y: chamber.y + 2.0, width: 4.6, height: 3.4)
            out.chamferRect(flag.expanded(0.35), cut: 0.7, fill: F.rivetShadow)
            out.chamferRect(flag, cut: 0.6, fill: contrast ? F.ivory : F.amberWarm)
        }

        let tag = Rect2D(x: body.x + 2.2, y: body.maxY - 11.8, width: body.width - 4.4, height: 9.0)
        F.ironPlate(&out, [tag], contrast: contrast, shadows: !lowPower && !contrast)
        F.nameplate(&out, "AGENT", tag, alignment: .center,
                           metal: contrast ? F.ivory : (selected ? F.verdigrisBright : (isWarn ? F.amberWarm : F.brassBright)),
                           contrast: contrast, shadows: !lowPower)

        if selected {
            drawActivePodRetractDetent(&out, rect: body, accent: F.verdigrisBright, contrast: contrast)
        }
        if focused {
            drawPodFocusRing(&out, rect: rect, cut: 3.8, contrast: contrast)
        }
    }

    // MARK: - Upper-Right ~2 O'Clock: ALERT External Minute-Repeater Bell Turret

    private static func drawAlertPod(_ out: inout PrimitiveEmitter, layout: HistoryCasePodsLayout,
                                     selected: Bool, focused: Bool, mode: AlertPodMode,
                                     contrast: Bool, lowPower: Bool) {
        let rect = layout.alertPod
        let compact = layout.compact
        let ringing = mode == .ringing
        let isWarn = mode == .warning
        let armed = mode == .armedQuiet || mode == .ringing
        let hot = ringing || isWarn
        let rim: ColorRGBA = focused ? F.verdigrisBright
            : contrast ? F.ivory
            : ringing ? F.rustBright
            : isWarn ? F.amberWarm
            : selected ? F.amberWarm : F.brass

        // Machined cast-iron & brass minute-repeater mounting struts bolting ALERT cleanly to the outboard upper-right
        // Gimbal Cradle stanchion (`alertHornSeamX`) strictly clear of the 2-fan B1 E-core barrel.
        let stanchionX = layout.alertHornSeamX
        for (by, inset) in [(rect.y + 19.5, Float(6.0)), (rect.maxY - 12.0, Float(4.0))] {
            let strut = Rect2D(x: stanchionX - 1.0, y: by - 2.3, width: max(4.0, rect.x + inset - (stanchionX - 1.0)), height: 4.6)
            out.chamferRect(strut.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
            out.chamferRect(strut, cut: 0.8, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.65)
            if !contrast {
                F.rivet(&out, at: Point2D(x: stanchionX + 1.4, y: by), radius: 0.85, cap: F.brassBright)
            }
        }

        // Sculptural bell turret: proud circular brass dome crown above a compact lower escutcheon skirt.
        let bellR: Float = compact ? 10.0 : 13.4
        let bellCenter = Point2D(x: rect.midX + 0.5, y: rect.y + (compact ? 19.5 : 22.5))
        let skirtY = bellCenter.y + 4.5
        let skirtInset: Float = compact ? 1.2 : 2.0
        let skirt = Rect2D(x: rect.x + skirtInset, y: skirtY, width: rect.width - skirtInset * 2, height: max(18, rect.maxY - skirtY - 2.0))
        if !contrast && !lowPower {
            F.cast(&out, bellCenter, bellR + 2.4, height: selected ? 2.8 : 2.0, selected ? 0.8 : 0.65)
            F.cast(&out, skirt, cornerRadius: 3.0, height: selected ? 2.4 : 1.7, selected ? 0.75 : 0.6)
        }
        out.circle(.disk(bellCenter, bellR + 3.2), fill: F.rivetShadow)
        out.circle(.disk(bellCenter, bellR + 2.3), fill: contrast ? F.rivetShadow : F.castIron)
        out.circle(.disk(bellCenter, bellR + 1.5), fill: rim)
        F.rivetedPlate(&out, skirt, cut: 3.0, fill: F.sootCharcoal, bevel: contrast ? F.rivetShadow : F.castIron,
                       rim: rim, doubleHairline: false, rivets: false)

        // Miniature mainspring ratchet escapement inside the lower bell turret chamber (zero hollow black space).
        let escCenter = Point2D(x: skirt.midX + 2.5, y: skirt.y + (skirt.height - 10.4) * 0.52)
        if escCenter.y > skirt.y + 4.0 && escCenter.y < skirt.maxY - 12.0 {
            let escR: Float = compact ? 4.0 : 4.8
            out.circle(.disk(escCenter, escR + 1.0), fill: F.rivetShadow)
            out.circle(.disk(escCenter, escR), fill: contrast ? F.ivory.opacity(0.28) : F.castIron)
            out.circle(.disk(escCenter, escR), fill: contrast ? F.ivory : F.brassDark, ringWidth: 0.6)
            var coil: [Point2D] = []
            for k in 0...14 {
                let t = Float(k) / 14.0
                let a = t * .pi * 3.2
                let r = 1.0 + (escR - 1.5) * t
                coil.append(Point2D(x: escCenter.x + cos(a) * r, y: escCenter.y + sin(a) * r))
            }
            out.polyline(coil, color: contrast ? F.ivory : (hot ? F.amberWarm : F.brass), width: 0.65, glow: 0)
            out.circle(.disk(escCenter, 1.1), fill: contrast ? F.ivory : F.brassBright)
            out.line(from: Point2D(x: skirt.x + 6.5, y: skirt.y + 6.5),
                     to: Point2D(x: escCenter.x - escR + 0.5, y: escCenter.y),
                     color: contrast ? F.ivory : F.brass, width: 0.85, glow: 0)
            if !contrast {
                F.rivet(&out, at: Point2D(x: skirt.maxX - 4.2, y: skirt.y + 4.8), radius: 0.85, cap: F.brass)
                F.rivet(&out, at: Point2D(x: skirt.x + 4.2, y: skirt.maxY - 13.0), radius: 0.85, cap: F.brass)
            }
        }

        if ringing && !lowPower && !contrast {
            out.circle(.disk(bellCenter, bellR + 3.2), fill: F.amberWarm.opacity(0.22))
        }
        out.circle(.disk(bellCenter, bellR + 0.85), fill: F.rivetShadow)
        out.circle(.disk(bellCenter, bellR + 0.25), fill: contrast ? F.ivory : F.brassBright)
        let domeCol: ColorRGBA = contrast ? F.ivory : (ringing ? F.amberWarm : (armed ? F.brass : F.mix(F.brass, F.castIron, 0.45)))
        out.circle(.disk(bellCenter, bellR - 0.65), fill: domeCol,
                   gradient: contrast ? nil : F.lit(domeCol, 0.45, 0.55))
        if !contrast {
            out.circle(.disk(bellCenter, bellR - 3.2), fill: F.brassDark.opacity(0.35))
            out.circle(.disk(Point2D(x: bellCenter.x - 3.2, y: bellCenter.y - 3.5), 3.1),
                       fill: F.brassBright.opacity(0.58))
        }
        out.circle(.disk(bellCenter, 2.6), fill: contrast ? F.ivory : F.brassBright)
        out.circle(.disk(bellCenter, 1.85), fill: F.rivetShadow)
        out.circle(.disk(bellCenter, 1.0), fill: F.ivory)

        // Four non-color-distinct mechanical states (distinguishable even in monochrome Increase Contrast):
        // - `.off`: horizontal cast-iron safety lock bar & cross-bolt clamping striker down
        // - `.armedQuiet`: hammer cocked upward at 10 o'clock against a raised brass cocking catch pin
        // - `.warning`: hammer half-cocked + chamfered warning detent wedge on upper-right rim
        // - `.ringing`: hammer struck into bell rim + dual acoustic arcs + raised rectangular semaphore trip flag
        let stud = Point2D(x: skirt.x + 5.8, y: skirt.y + 6.5)
        let strike: Point2D = switch mode {
        case .off: Point2D(x: skirt.x + 4.2, y: skirt.y + 1.5)
        case .armedQuiet: Point2D(x: max(rect.x + 2.8, bellCenter.x - bellR - 2.4), y: bellCenter.y - 3.2)
        case .warning: Point2D(x: max(rect.x + 3.0, bellCenter.x - bellR - 1.2), y: bellCenter.y + 1.2)
        case .ringing: Point2D(x: bellCenter.x - bellR + 0.8, y: bellCenter.y + 4.2)
        }
        out.line(from: stud, to: strike, color: contrast ? F.ivory : F.brassBright, width: 1.5, glow: 0)
        out.circle(.disk(stud, 2.1), fill: contrast ? F.ivory : F.brass)
        out.circle(.disk(stud, 1.4), fill: F.rivetShadow)
        out.circle(.disk(strike, 2.6), fill: contrast ? F.rivetShadow : F.brassBright)
        out.circle(.disk(strike, 2.0), fill: contrast ? F.ivory : (ringing ? F.rustBright : (armed ? F.copper : F.castIron)))

        switch mode {
        case .off:
            // Mechanical cast-iron safety lock-bar clamping across the striker pivot (matches open `O` clamp!)
            let lockBar = Rect2D(x: skirt.x + 2.2, y: skirt.y + 1.8, width: 11.2, height: 3.4)
            out.chamferRect(lockBar.expanded(0.4), cut: 0.7, fill: F.rivetShadow)
            out.chamferRect(lockBar, cut: 0.6, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.7)
            out.line(from: Point2D(x: lockBar.midX, y: lockBar.y + 0.5), to: Point2D(x: lockBar.midX, y: lockBar.maxY - 0.5),
                     color: contrast ? F.ivory : F.brassBright, width: 0.9, glow: 0)
        case .armedQuiet:
            // Raised brass cocking-catch detent pin visibly holding the poised hammer ready to strike
            let catchPin = Rect2D(x: max(rect.x + 1.5, strike.x - 1.8), y: strike.y + 2.4, width: 3.6, height: 4.4)
            out.chamferRect(catchPin, cut: 0.6, fill: contrast ? F.ivory : F.verdigrisBright,
                            border: F.rivetShadow, borderWidth: 0.45)
        case .warning:
            // Distinct warning detent chevron wedge on upper-right rim (no acoustic ringing arcs)
            let wedge = Rect2D(x: rect.maxX - 9.0, y: rect.y + 5.5, width: 6.8, height: 6.8)
            out.chamferRect(wedge, cut: 2.2, fill: contrast ? F.ivory : F.amber,
                            border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.6)
            out.circle(.disk(Point2D(x: wedge.midX, y: wedge.midY), 1.2), fill: F.rivetShadow)
        case .ringing:
            // Concentric acoustic ringing arcs + raised rectangular semaphore trip flag
            for rOff: Float in [3.8, 6.4] {
                var pts: [Point2D] = []
                for s in 0...6 {
                    let deg = -132.0 + 96.0 * Float(s) / 6.0
                    let rad = deg * .pi / 180
                    pts.append(Point2D(x: bellCenter.x + cos(rad) * (bellR + rOff),
                                       y: bellCenter.y + sin(rad) * (bellR + rOff)))
                }
                out.polyline(pts, color: contrast ? F.ivory : F.amberWarm.opacity(rOff < 5.0 ? 0.92 : 0.58), width: 0.95, glow: 0)
            }
            let flag = Rect2D(x: rect.maxX - 8.4, y: rect.y + 4.0, width: 6.2, height: 4.4)
            out.chamferRect(flag, cut: 0.75, fill: contrast ? F.ivory : F.rustBright,
                            border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.45)
        }

        let tagInset: Float = compact ? 1.2 : 2.4
        let tag = Rect2D(x: skirt.x + tagInset, y: skirt.maxY - 10.4, width: skirt.width - tagInset * 2, height: 8.6)
        F.ironPlate(&out, [tag], contrast: contrast, shadows: !lowPower && !contrast)
        F.nameplate(&out, "ALERT", tag, alignment: .center,
                           metal: contrast ? F.ivory : (ringing ? F.rustBright : (isWarn ? F.amber : (selected ? F.amberWarm : F.brassBright))),
                           contrast: contrast, shadows: !lowPower)

        if selected {
            drawActivePodRetractDetent(&out, rect: skirt, accent: F.amberWarm, contrast: contrast)
        }
        if focused {
            drawPodFocusRing(&out, rect: rect, cut: 3.8, contrast: contrast)
        }
    }

    private static func drawPodFocusRing(_ out: inout PrimitiveEmitter, rect: Rect2D, cut: Float, contrast: Bool) {
        let ring = rect.expanded(1.2)
        out.chamferRect(ring, cut: cut, fill: .clear, border: F.verdigrisBright, borderWidth: contrast ? 1.8 : 1.4)
        if contrast {
            out.chamferRect(ring.expanded(-1.4), cut: max(1.2, cut - 1.0), fill: .clear, border: F.amber, borderWidth: 0.85)
        }
    }
}

// MARK: - Unified 240 pt Bay Container

struct HistoryPlinthView: SwiftalView {
    let panel: SwiftalPanelState
    let state: HistoryPlinthState
    let actions: SwiftalPanelActions
    let processes: SwiftalProcessController
    let collaboration: CollaborationPresentation

    private var still: Bool { panel.theme.options.still }

    var body: some SwiftalView {
        let process = processes.state.value
        let bayHeight = HistoryPlinth.bayHeight(screen: state.screen, process: process, data: panel.data)
        let size = Size2D(width: HistoryPlinth.bayWidth, height: bayHeight)
        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true
        let pose = HistoryPlinthLayer.body.transform(screen: state.screen, open: true)
        let inner = ZStack(alignment: .topLeading) {
            content(process, bayHeight: bayHeight)
            Canvas(size: Size2D(width: 60, height: 12)) { _, _ in }
                .frame(width: 60, height: 12)
                .accessibility(identifier: HistoryPlinth.markerID(state, stands: panel.plinthStood), label: state.screen.title, role: .header)
                .padding(EdgeInsets(top: 6, leading: HistoryPlinth.leftWidth + 8))
        }.frame(width: size.width, height: size.height, alignment: .topLeading)

        return L10n.withLocale(panel.language.rawValue) {
            Viewport3D(id: "history.plinth", camera: camera, depthBuffer: .automatic) {
                if still {
                    Surface3D(id: "history.height.plinth.body", transform: pose) {
                        inner
                    }.frame(width: size.width, height: size.height)
                } else {
                    inner
                }
            }.frame(width: size.width, height: size.height)
        }
    }

    private func content(_ process: SwiftalProcessPanelState, bayHeight: Float) -> AnySwiftalView {
        switch state.screen {
        case .trace where process.tab == .orphan:
            AnySwiftalView(HistoryLeftoverView(panel: panel, process: process, controller: processes,
                                               bayHeight: bayHeight, onClose: actions.onClosePlinth,
                                               terminate: actions.onTerminateOrphan))
        case .trace:
            AnySwiftalView(HistoryScalesView(panel: panel, process: process, controller: processes,
                                             bayHeight: bayHeight, onClose: actions.onClosePlinth,
                                             jumpToAgent: actions.onJumpToAgent))
        case .agents:
            AnySwiftalView(HistoryClutchView(panel: panel, actions: actions, collaboration: collaboration,
                                             bayHeight: bayHeight, page: process.page) { [processes] in
                processes.update(focus: "history.page") { $0.page += 1 }
            })
        case .alerts:
            AnySwiftalView(HistoryStopBarView(panel: panel, process: process, controller: processes,
                                              bayHeight: bayHeight, onClose: actions.onClosePlinth,
                                              trace: actions.onTraceProcess))
        }
    }
}

// MARK: - Shared 240 pt Bay Drawing

private enum HistoryPlinthBayBucket {
    case backplate
    case footer
    case center
    case wing(HistoryPlinthLayer)
}

/// What the bays behind the plinth draw and place in the same way.
struct HistoryBay {
    let panel: SwiftalPanelState
    let size: Size2D

    init(_ panel: SwiftalPanelState, height: Float) {
        self.panel = panel
        size = Size2D(width: HistoryPlinth.bayWidth, height: height)
    }

    var still: Bool { panel.theme.options.still }
    var contrast: Bool { panel.theme.options.increaseContrast }
    var lowPower: Bool { panel.theme.options.lowPower }
    /// A screen that folds lets go of its controls at once. They do not swing with it, so they would lie over the plate that
    /// comes back: a click on a figure there would connect an agent or turn the alerts off.
    var takesInput: Bool { panel.historyPlinth.map { $0.phase == .open } ?? true }

    func place(_ view: some SwiftalView, _ x: Float, _ y: Float) -> AnySwiftalView {
        AnySwiftalView(view.padding(EdgeInsets(top: y, leading: x)))
    }

    func canvas(_ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        let size = size, language = panel.language
        return AnySwiftalView(Canvas(size: size) { f, out in
            out.translated(by: f.origin) { local in
                L10n.withLocale(language.rawValue) { draw(&local) }
            }
        }.frame(width: size.width, height: size.height))
    }

    /// Emits a `240 pt` (`88 + 100 + 52 pt`) bay picture partitioned into rigid hinged 3D mechanical wings
    /// (`headLeft`/`headRight` + `rowLeft(i)`/`rowRight(i)`) behind the opaque `100 pt` Center Core, plus an
    /// optional sliding footer carriage (`history.plinth.footer`). Under `still`, emits one flat static `Canvas`.
    func picture(rackRows: Int, inlineRange: ClosedRange<Float>? = nil,
                 bodyOverlay: (() -> AnySwiftalView)? = nil,
                 footerOverlay: ((Float, Float) -> AnySwiftalView)? = nil,
                 _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        let extraInline = inlineRange.map { $0.upperBound - $0.lowerBound } ?? 0
        let footerTopY = HistoryPlinth.firstRowY + Float(rackRows) * HistoryPlinth.rowPitch + extraInline - 1.5
        let footerOriginY = max(0, min(size.height, footerTopY))
        let footerHeight = max(1, size.height - footerOriginY)
        if still {
            let base = canvas(draw)
            guard bodyOverlay != nil || footerOverlay != nil else { return base }
            return AnySwiftalView(ZStack(alignment: .topLeading) {
                base
                if let bodyOverlay { bodyOverlay() }
                if let footerOverlay { footerOverlay(0, size.height) }
            }.frame(width: size.width, height: size.height, alignment: .topLeading))
        }
        let size = size, language = panel.language
        let screen = panel.historyPlinth?.screen ?? .trace
        let bounds = Rect2D(width: size.width, height: size.height)
        var full = PrimitiveEmitter(bounds: bounds)
        L10n.withLocale(language.rawValue) { draw(&full) }

        var backplate = PrimitiveEmitter(bounds: bounds)
        var footer = PrimitiveEmitter(bounds: bounds)
        var center = PrimitiveEmitter(bounds: bounds)
        var wings: [HistoryPlinthLayer: PrimitiveEmitter] = [:]

        let leftHinge = HistoryPlinth.leftWidth
        let rightHinge = HistoryPlinth.leftWidth + HistoryPlinth.centerWidth

        func bucket(for frame: Rect2D) -> HistoryPlinthBayBucket {
            if frame.midY >= footerTopY { return .footer }
            if let inlineRange, frame.midY >= inlineRange.lowerBound - 0.5 && frame.midY <= inlineRange.upperBound + 0.5 {
                return .backplate
            }
            // The rails of the rack run behind the strip, so they do not cross its text.
            if let inlineRange, frame.y < inlineRange.lowerBound && frame.maxY > inlineRange.upperBound - 1 { return .backplate }
            if frame.width > 120 { return .backplate }
            let isLeft = frame.maxX <= leftHinge + 1.0 && frame.midX < leftHinge - 3.0
            let isRight = frame.x >= rightHinge - 1.0 && frame.midX > rightHinge + 3.0
            if isLeft || isRight {
                if frame.midY < HistoryPlinth.firstRowY - 2.0 {
                    return .wing(isLeft ? .headLeft : .headRight)
                }
                let adjustedY: Float
                if let inlineRange, frame.midY > inlineRange.upperBound {
                    adjustedY = frame.midY - (inlineRange.upperBound - inlineRange.lowerBound)
                } else {
                    adjustedY = frame.midY
                }
                let row = min(max(0, rackRows - 1), max(0, Int((adjustedY - HistoryPlinth.firstRowY) / HistoryPlinth.rowPitch)))
                return .wing(isLeft ? .rowLeft(row) : .rowRight(row))
            }
            return .center
        }

        for primitive in full.primitives {
            switch bucket(for: primitive.frame) {
            case .backplate: backplate.emit(primitive)
            case .footer: footer.emit(primitive)
            case .center: center.emit(primitive)
            case .wing(let layer):
                var e = wings[layer] ?? PrimitiveEmitter(bounds: bounds)
                e.emit(primitive)
                wings[layer] = e
            }
        }
        for run in full.textRuns {
            switch bucket(for: run.frame) {
            case .backplate: backplate.emit(run)
            case .footer: footer.emit(run)
            case .center: center.emit(run)
            case .wing(let layer):
                var e = wings[layer] ?? PrimitiveEmitter(bounds: bounds)
                e.emit(run)
                wings[layer] = e
            }
        }

        let hasBackplate = !backplate.primitives.isEmpty || !backplate.textRuns.isEmpty
        let hasFooter = !footer.primitives.isEmpty || !footer.textRuns.isEmpty || footerOverlay != nil
        var wingOrder: [HistoryPlinthLayer] = [.headLeft]
        for i in 0..<rackRows { wingOrder.append(.rowLeft(i)) }
        wingOrder.append(.headRight)
        for i in 0..<rackRows { wingOrder.append(.rowRight(i)) }
        let activeWings: [(HistoryPlinthLayer, PrimitiveEmitter)] = wingOrder.compactMap { layer in
            guard let emitter = wings[layer], !emitter.primitives.isEmpty || !emitter.textRuns.isEmpty else { return nil }
            return (layer, emitter)
        }
        let backplateSnapshot = backplate, footerSnapshot = footer, centerSnapshot = center

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            if hasFooter {
                Surface3D(id: HistoryPlinthLayer.footer.id,
                          transform: HistoryPlinthLayer.footer.transform(screen: screen, open: true)) {
                    ZStack(alignment: .topLeading) {
                        if !footerSnapshot.primitives.isEmpty || !footerSnapshot.textRuns.isEmpty {
                            Canvas(size: Size2D(width: size.width, height: footerHeight)) { f, out in
                                out.emit(footerSnapshot, at: Point2D(x: f.x, y: f.y - footerOriginY))
                            }
                            .frame(width: size.width, height: footerHeight)
                        }
                        if let footerOverlay { footerOverlay(footerOriginY, footerHeight) }
                    }.frame(width: size.width, height: footerHeight, alignment: .topLeading)
                }
                .frame(width: size.width, height: footerHeight)
                .padding(EdgeInsets(top: footerOriginY, leading: 0))
            }
            Surface3D(id: HistoryPlinthLayer.body.id,
                      transform: HistoryPlinthLayer.body.transform(screen: screen, open: true)) {
                ZStack(alignment: .topLeading) {
                    if hasBackplate {
                        Canvas(size: size) { f, out in out.emit(backplateSnapshot, at: f.origin) }
                            .frame(width: size.width, height: size.height)
                    }
                    // Left and Right hinged wings emitted BEFORE the opaque 100 pt Center Core so when folded (±176°)
                    // the Center Core completely occludes them — zero backface bleed, zero opacity fade!
                    activeWings.map { (layer, emitter) in
                        Surface3D(id: layer.id, transform: layer.transform(screen: screen, open: true)) {
                            Canvas(size: size) { f, out in out.emit(emitter, at: f.origin) }
                                .frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)
                    }
                    Canvas(size: size) { f, out in out.emit(centerSnapshot, at: f.origin) }
                        .frame(width: size.width, height: size.height)
                    if let bodyOverlay { bodyOverlay() }
                }.frame(width: size.width, height: size.height, alignment: .topLeading)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }

    func hitZone(id: String, label: String, rect: Rect2D, help: String? = nil,
                 role: AccessibilityRole = .button, isSelected: Bool = false, isEnabled: Bool = true,
                 onAdjust: (@MainActor @Sendable (Int) -> Void)? = nil,
                 onRightClick: (@MainActor @Sendable (Point2D, KeyModifiers) -> Void)? = nil,
                 action: @escaping @MainActor @Sendable () -> Void) -> AnySwiftalView {
        let isEnabled = isEnabled && takesInput
        let base = Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }
            .frame(width: rect.width, height: rect.height)
            .onTap { if isEnabled { action() } }
            .focusable(id: id, action: { if isEnabled { action() } }, onAdjust: takesInput ? onAdjust : nil)
            .cursor(isEnabled ? .pointingHand : .arrow)
            .accessibility(identifier: id, label: label, help: help, role: role, isSelected: isSelected, isEnabled: isEnabled)
        if takesInput, let onRightClick {
            return AnySwiftalView(base.onRightClick(onRightClick).padding(EdgeInsets(top: rect.y, leading: rect.x)))
        }
        return AnySwiftalView(base.padding(EdgeInsets(top: rect.y, leading: rect.x)))
    }

    func spoken(_ id: String, _ label: String, _ box: Rect2D, help: String? = nil) -> AnySwiftalView {
        place(Canvas(size: Size2D(width: box.width, height: box.height)) { _, _ in }
            .frame(width: box.width, height: box.height)
            .accessibility(identifier: id, label: label, help: help, role: .staticText), box.x, box.y)
    }

    func stowHitZone(onClose: @escaping @MainActor @Sendable () -> Void) -> AnySwiftalView {
        hitZone(id: "history.plinth.close", label: L10n.text("plinth.stowLabel"),
                rect: HistoryPlinth.headerRightRect, help: "Esc", action: onClose)
    }
}

/// Compact machined brass-and-iron `O | I` slide switch shared by `ALERT` armed toggle and `PROC` leftover record toggle.
struct HistorySwitch: SwiftalView {
    static let size = Size2D(width: 32, height: 14)
    let id: String
    let on: Bool
    var sizeOverride: Size2D = HistorySwitch.size
    var enabled = true
    var contrast = false
    var focused = false
    let label: String
    let action: @MainActor @Sendable () -> Void

    var body: some SwiftalView {
        let (on, sizeOverride, enabled, contrast, focused, action) = (on, sizeOverride, enabled, contrast, focused, action)
        return Canvas(size: sizeOverride) { f, out in
            Self.draw(&out, in: f, on: on, enabled: enabled, contrast: contrast, focused: focused)
        }
        .frame(width: sizeOverride.width, height: sizeOverride.height)
        .onTap { if enabled { action() } }
        .focusable(id: id, action: { if enabled { action() } })
        .cursor(enabled ? .pointingHand : .arrow)
        .accessibility(identifier: id, label: label, role: .checkBox, isSelected: on, isEnabled: enabled)
    }

    static func draw(_ out: inout PrimitiveEmitter, in rect: Rect2D, on: Bool,
                     enabled: Bool = true, contrast: Bool, focused: Bool = false) {
        let slot = Rect2D(x: rect.x + 0.4, y: rect.y + 0.4, width: rect.width - 0.8, height: rect.height - 0.8)
        out.chamferRect(slot.expanded(0.4), cut: 2.2, fill: F.rivetShadow)
        out.chamferRect(slot, cut: 1.8, fill: F.rivetShadow,
                        border: focused ? F.verdigrisBright : contrast ? F.ivory : (on ? F.verdigrisBright.opacity(0.8) : F.brass),
                        borderWidth: focused ? 1.4 : 0.75)
        let well = slot.expanded(-1.0)
        out.roundedRect(well, fill: F.sootCharcoal, cornerRadius: 1.0)
        let half = well.width / 2
        for (mark, shown, x) in [("O", !on, well.x), ("I", on, well.x + half)] {
            if shown {
                let block = Rect2D(x: x + 0.45, y: well.y + 0.35, width: half - 0.9, height: well.height - 0.7)
                let tone = F.machinedTone(for: on ? F.verdigrisBright : F.copper, down: false, enabled: enabled)
                out.chamferRect(block.expanded(0.3), cut: 1.2, fill: F.rivetShadow)
                out.chamferRect(block, cut: 1.0, fill: contrast ? F.ivory : tone.bottom,
                                border: contrast ? F.rivetShadow : tone.rim, borderWidth: 0.65,
                                gradient: contrast ? nil : LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: F.lightAngle))
                if !contrast {
                    out.line(from: Point2D(x: block.x + 1.0, y: block.y + 0.35), to: Point2D(x: block.maxX - 1.0, y: block.y + 0.35),
                             color: tone.highlight, width: 0.45, glow: 0)
                }
            }
            let glyphInk = shown ? (contrast ? F.rivetShadow : F.ivory) : F.parchment
            out.emit(TextRun(text: mark, frame: Rect2D(x: x, y: well.y, width: half, height: well.height),
                             font: F.instrumentFont(min(6.6, well.height * 0.72), weight: .bold),
                             color: glyphInk, alignment: .center, lineLimit: 1))
        }
        if focused && contrast {
            out.chamferRect(slot.expanded(-1.0), cut: 1.2, fill: .clear, border: F.amber, borderWidth: 0.8)
        }
    }
}

extension PrimitiveEmitter {
    /// One line. Shrinks cleanly before ellipsizing so no glyph overflows its recessed plaque.
    /// One line. A long name ends in `…`. Use `plinthNotice` for a sentence.
    mutating func plinthText(_ text: String, _ box: Rect2D, size: Float = 7.5, least: Float = 5.6,
                             _ ink: ColorRGBA, alignment: TextAlignment = .leading, bold: Bool = false) {
        self.text(text, frame: box, font: HistoryFoundry.labelFont(size, weight: bold ? .bold : .semibold), color: ink,
                  alignment: alignment, lineLimit: 1, minimumScaleFactor: least / size)
    }

    /// A text that must be read to its end. It takes as many lines as the box has room for and gets smaller until it fits.
    mutating func plinthNotice(_ text: String, _ box: Rect2D, size: Float = 5.8, least: Float = 5,
                               _ ink: ColorRGBA, alignment: TextAlignment = .leading, bold: Bool = false) {
        var font = HistoryFoundry.labelFont(size, weight: bold ? .bold : .semibold)
        func height(_ lines: Int?) -> Float {
            CoreTextMeasurer.shared.measure(text, font: font, maxWidth: box.width, lineLimit: lines).height
        }
        // Lines have whole heights with some air, so half a point more than the box cuts nothing.
        let room = box.height + 0.5
        while font.size > least, height(nil) > room { font.size = max(least, font.size - 0.25) }
        // Korean, Japanese and Chinese lines are higher than Latin ones, so the text itself says how many fit.
        var lines = max(1, Int(room / font.size))
        while lines > 1, height(lines) > room { lines -= 1 }
        self.text(text, frame: box, font: font, color: ink, alignment: alignment, lineLimit: lines)
    }

    static func plinthFit(_ texts: [String], _ width: Float, least: Float = 5.6) -> String {
        texts.first { HistoryFoundry.labelFont(least).width(of: $0) <= width } ?? texts.last ?? ""
    }

    /// Riveted dark-metal DEM foundry nameplate plaque (zero shadows in `lowPower || contrast`, >= 5.9:1 WCAG contrast).
    mutating func plinthPlate(_ text: String, _ box: Rect2D, alignment: TextAlignment = .leading,
                              metal: ColorRGBA, contrast: Bool, lowPower: Bool = false) {
        let font = HistoryFoundry.displayFont(8).scaled(toFit: text, width: box.width - 4.2, minimumScaleFactor: 0.75)
        let measured = min(box.width - 4.2, font.width(of: text))
        let hasRivetRoom = box.width >= measured + 9.2
        let width = min(box.width, measured + (hasRivetRoom ? 9.2 : 5.6))
        let x: Float = switch alignment {
        case .leading: box.x
        case .center: box.midX - width / 2
        case .trailing: box.maxX - width
        }
        let plate = Rect2D(x: x, y: box.y, width: width, height: box.height)
        if contrast {
            chamferRect(plate, cut: 1.5, fill: HistoryFoundry.rivetShadow, border: HistoryFoundry.ivory, borderWidth: 0.8)
            emit(TextRun(text: text, frame: plate, font: font, color: HistoryFoundry.ivory, alignment: .center, lineLimit: 1))
            return
        }
        let tone = HistoryFoundry.machinedTone(for: metal, down: false, enabled: true)
        if !lowPower {
            HistoryFoundry.cast(&self, plate, cornerRadius: 1.5, height: 1.4, 0.55)
        }
        chamferRect(plate.expanded(0.55), cut: 1.8, fill: HistoryFoundry.rivetShadow)
        chamferRect(plate, cut: 1.45, fill: tone.bottom, border: tone.rim, borderWidth: 0.8,
                    gradient: LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: HistoryFoundry.lightAngle))
        line(from: Point2D(x: plate.x + 1.8, y: plate.y + 0.35), to: Point2D(x: plate.maxX - 1.8, y: plate.y + 0.35),
             color: tone.highlight, width: 0.5, glow: 0)
        if hasRivetRoom {
            for px: Float in [plate.x + 1.85, plate.maxX - 1.85] {
                circle(.disk(Point2D(x: px, y: plate.midY), 0.7), fill: HistoryFoundry.rivetShadow)
                circle(.disk(Point2D(x: px, y: plate.midY), 0.45), fill: tone.rim)
            }
        }
        let shadowFrame = Rect2D(x: plate.x + 0.25, y: plate.y + 0.45, width: plate.width, height: plate.height)
        emit(TextRun(text: text, frame: shadowFrame, font: font, color: HistoryFoundry.rivetShadow.opacity(0.9), alignment: .center, lineLimit: 1))
        emit(TextRun(text: text, frame: plate, font: font, color: tone.ink, alignment: .center, lineLimit: 1))
    }

    /// Recessed dark mechanical odometer drum window matching upper board registers.
    mutating func plinthCounter(_ text: String, _ box: Rect2D, _ ink: ColorRGBA = HistoryFoundry.ivory,
                                alignment: TextAlignment = .leading, fills: Bool = false, contrast: Bool) {
        let font = HistoryFoundry.instrumentFont(7).scaled(toFit: text, width: box.width - 3, minimumScaleFactor: 5.5 / 7)
        let measured = min(box.width - 3, font.width(of: text)), width = fills ? box.width : min(box.width, measured + 4)
        let window = Rect2D(x: alignment == .leading ? box.x : alignment == .center ? box.midX - width / 2 : box.maxX - width, y: box.y, width: width, height: box.height)
        roundedRect(window.expanded(1.0), fill: HistoryFoundry.rivetShadow, cornerRadius: 1.8)
        roundedRect(window.expanded(0.55), fill: contrast ? HistoryFoundry.ivory : HistoryFoundry.brass, cornerRadius: 1.4,
                    gradient: contrast ? nil : HistoryFoundry.lit(HistoryFoundry.brass, 0.25, 0.45))
        roundedRect(window, fill: HistoryFoundry.rivetShadow, cornerRadius: 0.9)
        if !contrast {
            roundedRect(Rect2D(x: window.x + 0.3, y: window.y + 0.2, width: window.width - 0.6, height: 1.4),
                        fill: ColorRGBA.black.opacity(0.65), cornerRadius: 0.5)
            roundedRect(Rect2D(x: window.x + 0.3, y: window.maxY - 1.5, width: window.width - 0.6, height: 1.3),
                        fill: ColorRGBA.black.opacity(0.55), cornerRadius: 0.5)
        }
        let left = window.midX - measured / 2, cell = measured / Float(max(1, text.count))
        for (index, figure) in text.enumerated().dropFirst() where figure.isNumber {
            let x = left + cell * Float(index)
            line(from: Point2D(x: x, y: window.y + 0.8), to: Point2D(x: x, y: window.maxY - 0.8),
                 color: HistoryFoundry.brassDark.opacity(0.48), width: 0.45, glow: 0)
        }
        emit(TextRun(text: text, frame: Rect2D(x: left, y: window.y, width: measured + 0.2, height: window.height), font: font, color: ink, lineLimit: 1))
    }
}
