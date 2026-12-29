import CydeckCore
import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry
private typealias BayGeo = HistoryProcessBayGeometry

/// Geometry, timing, and mechanical kinematics for DEM's 6 o'Clock PTO Caliber Service Bay (`240 × 126 pt`).
/// Reuses the exact `88 + 100 + 52 pt` 3-column foundry chassis shared by `PROC`, `AGENT`, `ALERT`, and B2 bays.
/// Every rigid component keeps exact `scale == .one` and `opacity == 1`; real observed `UpdatePhase` progress
/// drives the 7-blade brass iris shutter, lead-screw cartridge Z-lift, 4 quadrant verification pawls, and
/// `offline` emergency ratchet brake pawl purely on the GPU (`0` layout passes, `0` main-thread timers).
enum HistoryUpdateBay {
    static let viewportID = "history.update.bay"
    static let width: Float = HistoryPlinth.bayWidth // 240 pt
    static let headerHeight: Float = HistoryPlinth.headerHeight // 30 pt
    static let headerGap: Float = HistoryPlinth.headerGap // 4 pt
    static let chamberHeight: Float = 92
    static let height: Float = headerHeight + headerGap + chamberHeight // 126 pt
    /// Top Y of the 6 o'Clock PTO Update Service Bay directly beneath `HistoryCaliber`'s sole bridge (`16 + 247 = 263 pt`).
    static let dockTop: Float = HistoryPlinth.boardTop + HistoryProcessBayGeometry.updateDockTop
    /// Panel height when the DEM 6 o'Clock Service Bay is unfolded (`boardTop = 16 pt` locked ±0 px).
    static let panelHeight: CGFloat = CGFloat(dockTop + height + 16)

    /// Snappy horological assembly duration (`2.0 s`) for DEM mechanical unfold + iris + Z-lift + 4-pawl lock.
    static let assemblyDuration: Double = 2.0
    static let departDuration: Double = 0.56
    static let stowedDropY: Float = -132

    static let headerLeftRect = Rect2D(x: 0, y: 0, width: HistoryPlinth.leftWidth, height: headerHeight)
    static let headerCenterRect = Rect2D(x: HistoryPlinth.leftWidth, y: 0, width: HistoryPlinth.centerWidth, height: headerHeight)
    static let headerRightRect = Rect2D(x: HistoryPlinth.leftWidth + HistoryPlinth.centerWidth, y: 0, width: HistoryPlinth.rightWidth, height: headerHeight)

    static let chamberTop: Float = headerHeight + headerGap
    static let chamberLeftRect = Rect2D(x: 0, y: chamberTop, width: HistoryPlinth.leftWidth, height: chamberHeight)
    static let chamberCenterRect = Rect2D(x: HistoryPlinth.leftWidth, y: chamberTop, width: HistoryPlinth.centerWidth, height: chamberHeight)
    static let chamberRightRect = Rect2D(x: HistoryPlinth.leftWidth + HistoryPlinth.centerWidth, y: chamberTop, width: HistoryPlinth.rightWidth, height: chamberHeight)

    static let wellCenter = Point2D(x: chamberCenterRect.midX, y: chamberCenterRect.midY)
    static let wellRadius: Float = 36
    static let cartridgeRadius: Float = 24

    /// Mechanical state derived strictly from real observed `UpdateNotice` progress (never faked).
    struct Kinematics: Equatable, Sendable {
        /// 7-blade iris shutter opening `0...1` (`0` = sealed, `1` = fully open).
        let irisOpening: Float
        /// Vertical lead-screw Z-lift fraction `0...1` (`0` = recessed at socket bottom, `1` = seated at lit crown).
        let cartridgeLift: Float
        /// Number of verification pawls (`0...4`) physically locked onto cartridge notches (`SHA`, `DMG`, `APP`, `NOTARY`).
        let lockedPawls: Int
        /// Emergency ratchet brake pawl engaged into 36T gear (`offline`).
        let brakeEngaged: Bool
        /// Cartridge clamping inward for replacement install (`.departing` / `.installing` / `.restarting`).
        let sealing: Bool
        /// 36T cartridge gear rotation speed (rev/s) when animated.
        let gearRate: Float
        /// Lead-screw helical thread animation rate (`0` when stopped or `still`).
        let screwRate: Float

        init(_ notice: UpdateNotice, still: Bool) {
            let departing: Bool = if case .departing = notice.transit { true } else { false }
            let arriving: Bool = if case .arriving = notice.transit { true } else { false }
            switch notice.phase {
            case .checking:
                irisOpening = 0.18
                cartridgeLift = 0.0
                lockedPawls = 0
                brakeEngaged = false
                sealing = false
                gearRate = still ? 0 : 0.16
                screwRate = still ? 0 : 0.35
            case .available:
                irisOpening = 0.32
                cartridgeLift = 0.08
                lockedPawls = 0
                brakeEngaged = false
                sealing = false
                gearRate = still ? 0 : 0.24
                screwRate = still ? 0 : 0.55
            case .downloading(let raw):
                let p = Float(min(100, max(0, raw))) / 100
                // First half (`0..50%`) opens the 7-blade iris; second half (`50..100%`) lifts the 1:1 cartridge.
                irisOpening = min(1, 0.32 + p * 1.36)
                cartridgeLift = p <= 0.35 ? p * 0.25 : min(1, 0.0875 + (p - 0.35) / 0.65 * 0.9125)
                lockedPawls = 0
                brakeEngaged = false
                sealing = false
                gearRate = still ? 0 : (0.30 + 0.70 * p)
                screwRate = still ? 0 : (0.75 + 1.15 * p)
            case .offline:
                let p: Float = {
                    guard let total = notice.release?.bytes, total > 0, let rx = notice.receivedBytes else { return 0.4 }
                    return Float(min(1, max(0, Double(rx) / Double(total))))
                }()
                irisOpening = min(1, 0.32 + p * 1.36)
                cartridgeLift = p <= 0.35 ? p * 0.25 : min(1, 0.0875 + (p - 0.35) / 0.65 * 0.9125)
                lockedPawls = 0
                brakeEngaged = true
                sealing = false
                gearRate = 0
                screwRate = 0
            case .verifying:
                irisOpening = 1.0
                cartridgeLift = 1.0
                lockedPawls = 2
                brakeEngaged = false
                sealing = false
                gearRate = still ? 0 : 0.42
                screwRate = 0
            case .ready:
                irisOpening = 1.0
                cartridgeLift = 1.0
                lockedPawls = 4
                brakeEngaged = false
                sealing = false
                gearRate = still ? 0 : 0.22
                screwRate = 0
            case .installing, .restarting:
                irisOpening = departing ? 0.0 : 0.25
                cartridgeLift = 0.0
                lockedPawls = 4
                brakeEngaged = false
                sealing = true
                gearRate = still ? 0 : 0.65
                screwRate = still ? 0 : -1.2
            case .complete:
                irisOpening = arriving ? 0.35 : 0.0
                cartridgeLift = 1.0
                lockedPawls = 4
                brakeEngaged = false
                sealing = false
                gearRate = 0
                screwRate = 0
            case .current, .requiresSystem, .unavailable, .failed:
                irisOpening = 0.12
                cartridgeLift = 0.0
                lockedPawls = 0
                brakeEngaged = notice.phase == .unavailable || { if case .failed = notice.phase { return true }; return false }()
                sealing = false
                gearRate = 0
                screwRate = 0
            }
        }
    }

    static func canDismiss(_ notice: UpdateNotice) -> Bool {
        guard notice.transit == nil else { return false }
        switch notice.phase {
        case .current, .requiresSystem, .complete, .unavailable, .failed: return true
        default: return false
        }
    }

    static let markerPrefix = "history.upd.marker."

    static func markerID(for notice: UpdateNotice) -> String {
        let phaseTag: String = switch notice.phase {
        case .checking: "checking"
        case .available: "available"
        case .downloading(let n): "downloading_\(n)"
        case .offline: "offline"
        case .verifying: "verifying"
        case .ready: notice.assembling ? "ready_asm" : "ready"
        case .installing: "installing"
        case .restarting: "restarting"
        case .complete: "complete"
        case .current: "current"
        case .requiresSystem: "requiresSystem"
        case .unavailable: "unavailable"
        case .failed: "failed"
        }
        let transitTag: String = switch notice.transit {
        case .departing: "dep"
        case .arriving: "arr"
        case nil: "none"
        }
        let attempt = notice.attemptID?.uuidString.prefix(6) ?? "static"
        return "\(markerPrefix)\(phaseTag).\(transitTag).\(attempt)"
    }

    static func parseMarker(from scene: RenderScene) -> (phaseTag: String, transitTag: String, attempt: String)? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(markerPrefix) else { continue }
            let parts = id.dropFirst(markerPrefix.count).split(separator: ".").map(String.init)
            guard parts.count == 3 else { continue }
            return (parts[0], parts[1], parts[2])
        }
        return nil
    }
}

/// Fixed bounded set of 9 rigid-body spatial layer IDs for DEM's 6 o'Clock PTO Update Service Bay
/// (`scale == .one`, `opacity == 1`, zero unbounded layer growth).
enum HistoryUpdateBayLayer: Hashable, Sendable {
    case body, left, right
    case cartridge
    case pawl(Int) // 0..3: SHA, DMG, APP, NOTARY
    case brake

    static let prefix = "history.upd."

    static var allCases: [Self] {
        [.body, .left, .right, .cartridge, .pawl(0), .pawl(1), .pawl(2), .pawl(3), .brake]
    }

    var id: String {
        switch self {
        case .body: Self.prefix + "body"
        case .left: Self.prefix + "left"
        case .right: Self.prefix + "right"
        case .cartridge: Self.prefix + "cartridge"
        case .pawl(let i): Self.prefix + "pawl.\(i)"
        case .brake: Self.prefix + "brake"
        }
    }

    func transform(open: Bool, kinematics: HistoryUpdateBay.Kinematics? = nil) -> Transform3D {
        let w = HistoryUpdateBay.width, h = HistoryUpdateBay.height
        switch self {
        case .body:
            return Transform3D(
                translation: open ? .zero : SIMD3(0, HistoryUpdateBay.stowedDropY, -10),
                rotationEuler: SIMD3(open ? 0 : HistoryPlinth.folded, 0, 0),
                anchor: SIMD3(0.5, 0, 0)
            )
        case .left:
            let anchor = SIMD3<Float>(HistoryPlinth.leftWidth / w, 0.5, 0)
            return Transform3D(
                translation: open ? .zero : SIMD3(0, 0, -1.4),
                rotationEuler: SIMD3(0, open ? 0 : BayGeo.leftWingFoldedYaw, 0),
                anchor: anchor
            )
        case .right:
            let anchor = SIMD3<Float>((HistoryPlinth.leftWidth + HistoryPlinth.centerWidth) / w, 0.5, 0)
            return Transform3D(
                translation: open ? .zero : SIMD3(0, 0, -2.6),
                rotationEuler: SIMD3(0, open ? 0 : BayGeo.rightWingFoldedYaw, 0),
                anchor: anchor
            )
        case .cartridge:
            let lift = open ? (kinematics?.cartridgeLift ?? 1) : 0
            let sealing = kinematics?.sealing == true
            // 1:1 scale Z-lift along the vertical lead-screw (`scale == .one`, zero shrink/fade!).
            let dy: Float = sealing ? 10 : (1 - lift) * 14
            let dz: Float = sealing ? -10 : -14 + lift * 18
            let bright: Float = sealing ? 0.65 : (0.52 + 0.48 * lift)
            return Transform3D(
                translation: SIMD3(0, dy, dz),
                anchor: SIMD3(HistoryUpdateBay.wellCenter.x / w, HistoryUpdateBay.wellCenter.y / h, 0),
                depthBrightness: bright
            )
        case .pawl(let idx):
            let locked = open && idx < (kinematics?.lockedPawls ?? 0)
            let sealing = kinematics?.sealing == true
            // Quadrant pivot angles: 10 o'clock, 2 o'clock, 8 o'clock, 4 o'clock.
            let pivot = Self.pawlPivot(idx)
            let swing: Float = sealing ? -0.22 : (locked ? -0.14 : 0.26)
            let sign: Float = (idx == 0 || idx == 2) ? 1 : -1
            return Transform3D(
                translation: SIMD3(0, 0, 3),
                rotationEuler: SIMD3(0, 0, swing * sign),
                anchor: SIMD3(pivot.x / w, pivot.y / h, 0)
            )
        case .brake:
            let engaged = open && (kinematics?.brakeEngaged == true)
            let pivot = Point2D(x: HistoryUpdateBay.wellCenter.x - 30, y: HistoryUpdateBay.wellCenter.y + 28)
            // 14° ballistic ratchet brake engagement into the 36T gear on `.offline`.
            let angle: Float = engaged ? (-14 * .pi / 180) : (10 * .pi / 180)
            return Transform3D(
                translation: SIMD3(0, 0, 4),
                rotationEuler: SIMD3(0, 0, angle),
                anchor: SIMD3(pivot.x / w, pivot.y / h, 0)
            )
        }
    }

    static func pawlPivot(_ index: Int) -> Point2D {
        let c = HistoryUpdateBay.wellCenter
        switch index {
        case 0: return Point2D(x: c.x - 32, y: c.y - 26) // 10 o'clock (SHA)
        case 1: return Point2D(x: c.x + 32, y: c.y - 26) // 2 o'clock (DMG)
        case 2: return Point2D(x: c.x - 32, y: c.y + 26) // 8 o'clock (APP)
        default: return Point2D(x: c.x + 32, y: c.y + 26) // 4 o'clock (NOTARY)
        }
    }
}

/// GPU-only spatial flight controller for DEM's 6 o'Clock PTO Update Service Bay.
/// Confined to the serial layout queue of one `SwiftalEngine` (`0` layout passes, `0` timers, no locks).
final class HistoryUpdateBayDrive: @unchecked Sendable {
    private struct SnapshotKey: Equatable {
        let phaseTag: String
        let transitTag: String
        let attempt: String
    }

    private var active: SnapshotKey?
    private var flights: [String: SpatialTransition] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        let layers = Dictionary(
            scene.spatialLayers.lazy.filter { $0.id.hasPrefix(HistoryUpdateBayLayer.prefix) }.map { ($0.id, $0.declared) }
        ) { $1 }
        guard !layers.isEmpty, let marker = HistoryUpdateBay.parseMarker(from: scene) else {
            active = nil
            flights.removeAll()
            return []
        }
        let next = SnapshotKey(phaseTag: marker.phaseTag, transitTag: marker.transitTag, attempt: marker.attempt)
        guard next != active else { return [] }
        let previous = active
        active = next

        var changes: [SpatialTransition] = []

        // First appearance of the Service Bay (or freshly rebased unseen assembly): run the staggered horological unfold!
        let freshUnfold = previous == nil || previous?.attempt != next.attempt
            || (next.phaseTag == "ready_asm" && previous?.phaseTag != "ready_asm")

        if next.transitTag == "dep" {
            // Departing install: clamp pawls & seat cartridge -> fold wings -> stow body behind 6 o'clock sole bridge!
            let windows: [(HistoryUpdateBayLayer, Float, Float, GPUTimingCurve)] = [
                (.pawl(0), 0.00, 0.14, .easeInOut),
                (.pawl(1), 0.00, 0.14, .easeInOut),
                (.pawl(2), 0.00, 0.14, .easeInOut),
                (.pawl(3), 0.00, 0.14, .easeInOut),
                (.cartridge, 0.04, 0.18, .easeInOut),
                (.right, 0.18, 0.16, .easeInOut),
                (.left, 0.20, 0.16, .easeInOut),
                (.body, 0.28, 0.22, .easeInOut)
            ]
            for (part, start, dur, curve) in windows {
                let id = part.id
                guard let declared = layers[id] else { continue }
                let from = flights[id]?.transform(at: now) ?? declared
                let to: Transform3D = switch part {
                case .body, .left, .right: part.transform(open: false)
                default: declared
                }
                let flight = SpatialTransition(id: id, from: from, to: to,
                                               timeline: GPUTimeline(startTime: now + Double(start), duration: dur, curve: curve))
                flights[id] = flight
                changes.append(flight)
            }
            return changes
        }

        if freshUnfold {
            let slowAssembly = next.phaseTag == "ready_asm"
            let windows: [(HistoryUpdateBayLayer, Float, Float, GPUTimingCurve)] = [
                (.body, 0.00, slowAssembly ? 0.36 : 0.28, .easeOut),
                (.left, slowAssembly ? 0.24 : 0.18, 0.26, .easeOut),
                (.right, slowAssembly ? 0.28 : 0.22, 0.26, .easeOut),
                (.cartridge, slowAssembly ? 0.45 : 0.24, slowAssembly ? 0.85 : 0.36, .easeOut),
                (.pawl(0), slowAssembly ? 1.25 : 0.42, 0.18, .easeOut),
                (.pawl(1), slowAssembly ? 1.40 : 0.50, 0.18, .easeOut),
                (.pawl(2), slowAssembly ? 1.55 : 0.58, 0.18, .easeOut),
                (.pawl(3), slowAssembly ? 1.70 : 0.66, 0.18, .easeOut),
                (.brake, 0.32, 0.18, .easeOut)
            ]
            for (part, start, dur, curve) in windows {
                let id = part.id
                guard let settled = layers[id] else { continue }
                let from = part.transform(open: false)
                let flight = SpatialTransition(id: id, from: from, to: settled,
                                               timeline: GPUTimeline(startTime: now + Double(start), duration: dur, curve: curve))
                flights[id] = flight
                changes.append(flight)
            }
            return changes
        }

        // Incremental real-progress update (downloading %, offline brake, verifying pawls, ready unlock):
        // glide only cartridge, pawls, and emergency brake smoothly from their current GPU pose.
        let mechanicalParts: [(HistoryUpdateBayLayer, Float, Float)] = [
            (.cartridge, 0.00, 0.28),
            (.pawl(0), 0.00, 0.16),
            (.pawl(1), 0.07, 0.16),
            (.pawl(2), 0.14, 0.16),
            (.pawl(3), 0.21, 0.16),
            (.brake, 0.00, 0.14)
        ]
        for (part, delay, dur) in mechanicalParts {
            let id = part.id
            guard let target = layers[id] else { continue }
            let from = flights[id]?.transform(at: now) ?? target
            guard from != target else { continue }
            let flight = SpatialTransition(id: id, from: from, to: target,
                                           timeline: GPUTimeline(startTime: now + Double(delay), duration: dur, curve: .easeOut))
            flights[id] = flight
            changes.append(flight)
        }
        return changes
    }
}

/// Pure Swiftal Metal 6 o'Clock PTO Mechanical Update Service Bay for Deus Ex Machina (`240 × 126 pt`).
struct HistoryUpdateBayView: SwiftalView {
    let panel: SwiftalPanelState
    let notice: UpdateNotice
    let actions: SwiftalPanelActions

    private var still: Bool { panel.theme.options.still }
    private var contrast: Bool { panel.theme.options.increaseContrast }
    private var lowPower: Bool { panel.theme.options.lowPower }

    var body: some SwiftalView {
        let size = Size2D(width: HistoryUpdateBay.width, height: HistoryUpdateBay.height)
        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true
        let kin = HistoryUpdateBay.Kinematics(notice, still: still)
        let trains = panel.trains
        let contrast = contrast, lowPower = lowPower, still = still
        let focusedID = panel.focusedID
        let notice = notice, actions = actions
        let language = panel.language

        let installAction: @Sendable () -> Void = { actions.onUpdate(notice) }
        let dismissAction: @Sendable () -> Void = { actions.onDismissUpdate() }
        let canDismiss = HistoryUpdateBay.canDismiss(notice)

        let content = ZStack(alignment: .topLeading) {
            // Left Wing (`88 pt`): Version transfer plaque + 4-stage mechanical verification detent rack (`SHA / DMG / APP / NOTARY`).
            bayLayer(.left, kin: kin, still: still, size: size) { out in
                Self.drawLeftWing(&out, notice: notice, kin: kin, contrast: contrast, lowPower: lowPower)
            }
            // Right Wing (`52 pt`): Mechanical progress odometer + machined Install / Retry / Stow push-key lever.
            bayLayer(.right, kin: kin, still: still, size: size) { out in
                Self.drawRightWing(&out, notice: notice, kin: kin, canDismiss: canDismiss,
                                   focusedID: focusedID, contrast: contrast, lowPower: lowPower)
            }
            // Center `100 pt` Core Spine on top so folded wings tuck invisibly behind it (`scale == 1`, zero opacity tricks).
            stageCanvas(size: size, language: language) { out in
                Self.drawCenterChassisAndIris(&out, notice: notice, kin: kin, trains: trains,
                                              still: still, contrast: contrast, lowPower: lowPower)
            }
            // 1:1 Scale Brass Core Cartridge rising on the central lead-screw (`history.upd.cartridge`).
            bayLayer(.cartridge, kin: kin, still: still, size: size) { out in
                Self.drawBrassCartridge(&out, notice: notice, kin: kin, focused: focusedID == "update.install",
                                        contrast: contrast, lowPower: lowPower)
            }
            // 4 Quadrant Brass Verification Pawls engaging cartridge notches (`history.upd.pawl.0..3`).
            ForEach(0..<4, id: \.self) { idx in
                bayLayer(.pawl(idx), kin: kin, still: still, size: size) { out in
                    Self.drawVerificationPawl(&out, index: idx, locked: idx < kin.lockedPawls,
                                              sealing: kin.sealing, contrast: contrast)
                }
            }
            // Emergency Ratchet Brake Pawl (`offline`, `history.upd.brake`).
            bayLayer(.brake, kin: kin, still: still, size: size) { out in
                Self.drawEmergencyBrake(&out, engaged: kin.brakeEngaged, contrast: contrast)
            }

            // Accessible status / marker node for `HistoryUpdateBayDrive`.
            Canvas(size: Size2D(width: 60, height: 12)) { _, _ in }
                .frame(width: 60, height: 12)
                .accessibility(identifier: HistoryUpdateBay.markerID(for: notice),
                               label: notice.spokenStatus, role: .header)
                .padding(EdgeInsets(top: 4, leading: HistoryUpdateBay.headerCenterRect.x + 8))

            // Interactive hit targets (strictly gated on `notice.canInstall` / `retryAction` / `canDismiss`).
            if notice.canInstall {
                // Central brass cartridge press target (`update.install`)
                let cartRect = Rect2D(x: HistoryUpdateBay.wellCenter.x - 28,
                                      y: HistoryUpdateBay.wellCenter.y - 28,
                                      width: 56, height: 56)
                Canvas(size: Size2D(width: cartRect.width, height: cartRect.height)) { _, _ in }
                    .frame(width: cartRect.width, height: cartRect.height)
                    .onTap(installAction)
                    .focusable(id: "update.install", action: installAction)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "update.install",
                                   label: L10n.text("update.installAction"),
                                   value: notice.versionLine,
                                   help: L10n.text("update.cubeHint"),
                                   role: .button)
                    .padding(EdgeInsets(top: cartRect.y, leading: cartRect.x))

                // Right-column machined brass Install lever mirror target
                let leverRect = Self.rightActionLeverRect
                Canvas(size: Size2D(width: leverRect.width, height: leverRect.height)) { _, _ in }
                    .frame(width: leverRect.width, height: leverRect.height)
                    .onTap(installAction)
                    .cursor(.pointingHand)
                    .padding(EdgeInsets(top: leverRect.y, leading: leverRect.x))
            } else if let retry = notice.retryAction {
                let leverRect = Self.rightActionLeverRect
                Canvas(size: Size2D(width: leverRect.width, height: leverRect.height)) { _, _ in }
                    .frame(width: leverRect.width, height: leverRect.height)
                    .onTap(installAction)
                    .focusable(id: "update.retry", action: installAction)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "update.retry", label: retry,
                                   help: notice.spokenStatus, role: .button)
                    .padding(EdgeInsets(top: leverRect.y, leading: leverRect.x))
            }
            if canDismiss {
                let stowRect = HistoryUpdateBay.headerRightRect
                Canvas(size: Size2D(width: stowRect.width, height: stowRect.height)) { _, _ in }
                    .frame(width: stowRect.width, height: stowRect.height)
                    .onTap(dismissAction)
                    .focusable(id: "update.dismiss", action: dismissAction)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "update.dismiss", label: L10n.text("bay.stowLabel"),
                                   help: "Esc", role: .button)
                    .padding(EdgeInsets(top: stowRect.y, leading: stowRect.x))
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading)

        return L10n.withLocale(language.rawValue) {
            Viewport3D(id: HistoryUpdateBay.viewportID, camera: camera, depthBuffer: .automatic) {
                Surface3D(id: still ? "history.height.upd.body" : HistoryUpdateBayLayer.body.id,
                          transform: HistoryUpdateBayLayer.body.transform(open: true, kinematics: kin)) {
                    content
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }
    }

    private func stageCanvas(size: Size2D, language: L10n.Language,
                             _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        Canvas(size: size) { f, out in
            var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            L10n.withLocale(language.rawValue) { draw(&local) }
            out.emitTranslated(local, dx: f.x, dy: f.y)
        }.frame(width: size.width, height: size.height)
    }

    private func bayLayer(_ part: HistoryUpdateBayLayer, kin: HistoryUpdateBay.Kinematics, still: Bool,
                          size: Size2D, _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        let pose = part.transform(open: true, kinematics: kin)
        let id = still ? ("history.height.upd." + part.id.dropFirst(HistoryUpdateBayLayer.prefix.count)) : part.id
        let language = panel.language
        return AnySwiftalView(Surface3D(id: id, transform: pose) {
            stageCanvas(size: size, language: language, draw)
        }.frame(width: size.width, height: size.height))
    }

    // MARK: - Layout Rects

    private static var rightActionLeverRect: Rect2D {
        let r = HistoryUpdateBay.chamberRightRect
        return Rect2D(x: r.x + 4.0, y: r.maxY - 30.0, width: r.width - 8.0, height: 24.0)
    }

    private static func shortLeverTitle(_ text: String, maxWidth: Float) -> String {
        let minFont = F.labelFont(5.2, weight: .bold)
        if CoreTextMeasurer.shared.measure(text, font: minFont).width <= maxWidth { return text }
        for sep in [" & ", " · ", " / ", " "] {
            if let first = text.components(separatedBy: sep).first, !first.isEmpty,
               CoreTextMeasurer.shared.measure(first, font: minFont).width <= maxWidth {
                return first
            }
        }
        return text
    }

    // MARK: - Left Wing (`88 pt`): Version Plaque + 4-Stage Mechanical Verification Rack

    private static func drawLeftWing(_ out: inout PrimitiveEmitter, notice: UpdateNotice,
                                     kin: HistoryUpdateBay.Kinematics, contrast: Bool, lowPower: Bool) {
        let hL = HistoryUpdateBay.headerLeftRect
        let cL = HistoryUpdateBay.chamberLeftRect
        let rim = contrast ? F.ivory : (kin.brakeEngaged ? F.rustBright : (notice.canInstall ? F.verdigrisBright : F.brass))
        F.bayChassisPlate(&out, hL, rim: rim, contrast: contrast)
        F.bayChassisPlate(&out, cL, rim: contrast ? F.ivory : F.brassDark, contrast: contrast)

        // Header Left plaque: Version transition & live phase title.
        let plaque = Rect2D(x: hL.x + 3.5, y: hL.y + 3.2, width: hL.width - 7, height: hL.height - 6.4)
        out.roundedRect(plaque, fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
        out.plinthText(notice.versionLine, Rect2D(x: plaque.x + 3.5, y: plaque.y + 1.5, width: plaque.width - 7, height: 10.5),
                       size: 6.8, least: 5.2, F.ivory, bold: true)
        let subColor: ColorRGBA = contrast ? F.ivory
            : kin.brakeEngaged ? F.rustBright
            : notice.canInstall ? F.verdigrisBright
            : notice.phase == .complete ? F.verdigrisBright : F.amber
        out.plinthText(notice.phase.title, Rect2D(x: plaque.x + 3.5, y: plaque.y + 12.6, width: plaque.width - 7, height: 9.2),
                       size: 5.8, least: 5.0, subColor)

        // Chamber Left: 4-Stage Mechanical Verification Detent Rack (`SHA`, `DMG`, `APP`, `NOTARY`).
        let rack = Rect2D(x: cL.x + 3.5, y: cL.y + 3.5, width: cL.width - 7, height: cL.height - 7)
        out.roundedRect(rack, fill: F.rivetShadow, cornerRadius: 1.8,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)

        let steps = ["SHA-256", "DMG", "APP", "NOTARY"]
        let rowH: Float = (rack.height - 10) / Float(steps.count)
        for (i, name) in steps.enumerated() {
            let y = rack.y + 5 + Float(i) * rowH
            let locked = i < kin.lockedPawls
            let activeVerify = notice.phase == .verifying && i == kin.lockedPawls
            let slot = Rect2D(x: rack.x + 4, y: y + 1.5, width: rack.width - 8, height: rowH - 3.5)
            out.chamferRect(slot, cut: 1.1, fill: F.sootCharcoal,
                            border: contrast ? F.ivory.opacity(locked ? 1 : 0.45)
                                : (locked ? F.verdigrisBright : (activeVerify ? F.amberWarm : F.brassDark)),
                            borderWidth: locked ? 0.85 : 0.6)
            // Mechanical plunger pin on left of each verification detent row
            let pin = Rect2D(x: slot.x + 2.6, y: slot.midY - 3.2, width: locked ? 8.5 : 4.2, height: 6.4)
            let pinCol: ColorRGBA = contrast ? F.ivory
                : (locked ? F.verdigrisBright : (activeVerify ? F.amberWarm : F.castIron))
            out.roundedRect(pin, fill: pinCol, cornerRadius: 0.8,
                            border: F.rivetShadow, borderWidth: 0.4)
            out.plinthText(name, Rect2D(x: slot.x + 14.0, y: slot.y + 1.5, width: slot.width - 26, height: slot.height - 3),
                           size: 6.0, least: 5.0,
                           contrast ? F.ivory : (locked ? F.ivory : F.parchment), bold: locked)
            let mark = locked ? "✓" : (activeVerify ? "…" : "·")
            out.emit(TextRun(text: mark, frame: Rect2D(x: slot.maxX - 11, y: slot.y, width: 9.5, height: slot.height),
                             font: F.instrumentFont(6.5, weight: .bold),
                             color: contrast ? F.ivory : (locked ? F.verdigrisBright : (activeVerify ? F.amber : F.brassDark)),
                             alignment: .center, lineLimit: 1))
        }
    }

    // MARK: - Right Wing (`52 pt`): Odometer & Machined Install / Retry Lever

    private static func drawRightWing(_ out: inout PrimitiveEmitter, notice: UpdateNotice,
                                      kin: HistoryUpdateBay.Kinematics, canDismiss: Bool,
                                      focusedID: String?, contrast: Bool, lowPower: Bool) {
        let hR = HistoryUpdateBay.headerRightRect
        let cR = HistoryUpdateBay.chamberRightRect
        if canDismiss {
            F.bayStowLatch(&out, rect: hR, focused: focusedID == "update.dismiss", contrast: contrast)
        } else {
            F.bayChassisPlate(&out, hR, rim: contrast ? F.ivory : F.brassDark, contrast: contrast)
            let badge: String = switch notice.phase {
            case .downloading(let n): "\(n)%"
            case .verifying: "CHK"
            case .ready: notice.assembling ? "…" : "RDY"
            case .installing, .restarting: "RUN"
            case .offline: "HALT"
            default: "…"
            }
            let ink: ColorRGBA = kin.brakeEngaged ? F.rustBright : (notice.canInstall ? F.verdigrisBright : F.amber)
            F.bayOdometerWindow(&out, rect: hR, text: badge, ink: ink, contrast: contrast,
                                highlightBorder: notice.canInstall ? F.verdigrisBright : F.brass)
        }

        F.bayChassisPlate(&out, cR, rim: contrast ? F.ivory : (notice.canInstall ? F.verdigrisBright : F.brassDark), contrast: contrast)

        // Upper mechanical progress gauge / size odometer
        let odoRect = Rect2D(x: cR.x + 1.0, y: cR.y + 4.0, width: cR.width - 2.0, height: 28.0)
        let reading: String = switch notice.phase {
        case .downloading(let n): "\(n)%"
        case .verifying: notice.downloadSize
        case .ready: notice.release.map { "v\($0.version)" } ?? "OK"
        case .complete: "OK"
        case .current: "MAX"
        case .offline: "OFF"
        case .failed, .unavailable: "ERR"
        default: "…"
        }
        let odoInk: ColorRGBA = kin.brakeEngaged ? F.rustBright : (notice.canInstall || notice.phase == .complete ? F.verdigrisBright : F.ivory)
        F.bayOdometerWindow(&out, rect: odoRect, text: reading, ink: odoInk, contrast: contrast)

        // Vertical brass torque gauge column between odometer and action lever
        let gaugeTrack = Rect2D(x: cR.midX - 3.5, y: odoRect.maxY + 4.0, width: 7.0, height: max(12, rightActionLeverRect.y - odoRect.maxY - 8.0))
        out.roundedRect(gaugeTrack, fill: F.rivetShadow, cornerRadius: 1.5,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.6)
        let fillFrac = max(0.08, min(1, kin.cartridgeLift))
        let fillH = (gaugeTrack.height - 2.4) * fillFrac
        let fillRect = Rect2D(x: gaugeTrack.x + 1.2, y: gaugeTrack.maxY - 1.2 - fillH, width: gaugeTrack.width - 2.4, height: fillH)
        out.roundedRect(fillRect, fill: contrast ? F.ivory : (kin.brakeEngaged ? F.rustBright : (notice.canInstall ? F.verdigrisBright : F.amberWarm)),
                        cornerRadius: 0.8)

        // Lower single machined action lever (`Install` / `Retry` / status plate)
        let leverRect = Self.rightActionLeverRect
        if notice.canInstall {
            let label = Self.shortLeverTitle(L10n.text("update.installAction"), maxWidth: leverRect.width - 4.0)
            F.bayMachinedLever(&out, title: label, rect: leverRect,
                               metal: F.verdigrisBright, focused: focusedID == "update.install",
                               contrast: contrast, fontSize: 6.4)
        } else if let retry = notice.retryAction {
            let label = Self.shortLeverTitle(retry, maxWidth: leverRect.width - 4.0)
            F.bayMachinedLever(&out, title: label, rect: leverRect,
                               metal: F.amberWarm, focused: focusedID == "update.retry",
                               contrast: contrast, fontSize: 6.2)
        } else {
            let statusPlate = Rect2D(x: leverRect.x, y: leverRect.y + 4, width: leverRect.width, height: leverRect.height - 8)
            out.roundedRect(statusPlate, fill: F.rivetShadow, cornerRadius: 1.2,
                            border: contrast ? F.ivory.opacity(0.6) : F.brassDark, borderWidth: 0.6)
            let cap = notice.phase == .installing || notice.phase == .restarting ? "LOCK"
                : notice.phase == .verifying ? "VER"
                : notice.phase == .complete ? "DONE" : "SYNC"
            out.emit(TextRun(text: cap, frame: statusPlate, font: F.instrumentFont(5.8, weight: .bold),
                             color: contrast ? F.ivory : F.parchment, alignment: .center, lineLimit: 1))
        }
    }

    // MARK: - Center Core (`100 pt`): 6 o'Clock PTO Coupling + 7-Blade Brass Iris + Lead-Screw Well

    private static func drawCenterChassisAndIris(_ out: inout PrimitiveEmitter, notice: UpdateNotice,
                                                 kin: HistoryUpdateBay.Kinematics, trains: HistoryTrains,
                                                 still: Bool, contrast: Bool, lowPower: Bool) {
        let hC = HistoryUpdateBay.headerCenterRect
        let cC = HistoryUpdateBay.chamberCenterRect
        let rim = contrast ? F.ivory : (kin.brakeEngaged ? F.rustBright : (notice.canInstall ? F.verdigrisBright : F.brassBright))

        // Vertical structural tie-girders joining header core and cartridge vault
        for rx: Float in [hC.x + 12, hC.maxX - 12] {
            F.girder(&out, Point2D(x: rx, y: hC.maxY - 1), Point2D(x: rx, y: cC.maxY - 2), width: 2.4)
        }

        F.bayChassisPlate(&out, hC, rim: rim, contrast: contrast)
        F.bayHingeKnuckles(&out, x: hC.x, y: hC.midY, height: hC.height - 8, contrast: contrast)
        F.bayHingeKnuckles(&out, x: hC.maxX, y: hC.midY, height: hC.height - 8, contrast: contrast)

        // Top 6 o'Clock PTO intake flange (`bay-local x = 120`, coaxial with `HistoryCasePodsView`'s PTO manifold).
        let intakeX = HistoryUpdateBay.width / 2
        let flange = Rect2D(x: intakeX - 9.0, y: hC.y - 1.2, width: 18.0, height: 2.8)
        out.roundedRect(flange.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.7)
        out.roundedRect(flange, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.5,
                        gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))

        // GPU-driven master bevel coupling gear inside header core
        let gearRotor = (still || kin.brakeEngaged) ? GPURotor() : trains.rotor(.rear, teeth: 10, forward: true)
        F.bayMiniGear(&out, center: Point2D(x: hC.x + 12.5, y: hC.midY), radius: 7.0, teeth: 10,
                      color: notice.canInstall ? F.verdigrisBright : F.brassBright, contrast: contrast,
                      rotor: gearRotor, pawlLocked: still || kin.brakeEngaged)
        out.plinthPlate("UPDATE", Rect2D(x: hC.x + 23, y: hC.y + 3.5, width: 46, height: 11.5),
                        alignment: .leading, metal: notice.canInstall ? F.verdigrisBright : (kin.brakeEngaged ? F.rustBright : F.amberWarm),
                        contrast: contrast, lowPower: lowPower)
        // Never leak CYDECK's "Click the cube…" copy into DEM's mechanical cartridge bay.
        let detailLine: String = if notice.canInstall {
            notice.downloadSize.isEmpty ? notice.versionLine : "\(notice.downloadSize) · GitHub"
        } else {
            notice.detail
        }
        out.plinthText(detailLine, Rect2D(x: hC.x + 23, y: hC.y + 17.5, width: hC.width - 26, height: 9.0),
                       size: 5.6, least: 4.8, contrast ? F.ivory : F.parchment)

        // Chamber Center (`100 × 92 pt`): Service Vault Housing
        F.bayChassisPlate(&out, cC, rim: rim, contrast: contrast)
        F.bayHingeKnuckles(&out, x: cC.x, y: cC.midY, height: cC.height - 16, contrast: contrast)
        F.bayHingeKnuckles(&out, x: cC.maxX, y: cC.midY, height: cC.height - 16, contrast: contrast)

        let vault = Rect2D(x: cC.x + 4, y: cC.y + 4, width: cC.width - 8, height: cC.height - 8)
        out.roundedRect(vault, fill: F.rivetShadow, cornerRadius: 2.4,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75)

        // Flanking vertical lead-screw guide rails & miniature rack shuttles
        let wellC = HistoryUpdateBay.wellCenter
        let wellR = HistoryUpdateBay.wellRadius
        for side: Float in [-1, 1] {
            let rx = wellC.x + side * (wellR + 4.5)
            F.rod(&out, Point2D(x: rx, y: vault.y + 4), Point2D(x: rx, y: vault.maxY - 4),
                  gauge: 2.2, shadows: false)
            let shuttleY = vault.maxY - 12 - kin.cartridgeLift * (vault.height - 24)
            let shuttle = Rect2D(x: rx - 2.4, y: shuttleY - 3.5, width: 4.8, height: 7.0)
            out.chamferRect(shuttle, cut: 0.8, fill: contrast ? F.ivory : F.brass,
                            border: F.rivetShadow, borderWidth: 0.45)
        }

        // Deep shadowed circular service well housing the lead-screw and 7-blade brass iris shutter
        out.circle(.disk(wellC, wellR + 1.2), fill: F.rivetShadow)
        out.circle(.disk(wellC, wellR), fill: F.sootCharcoal,
                   gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.78))

        // Central fluted brass lead-screw shaft visible inside the well
        F.rod(&out, Point2D(x: wellC.x, y: wellC.y - wellR + 3), Point2D(x: wellC.x, y: wellC.y + wellR - 3),
              gauge: 4.0, shadows: false)
        if !still && abs(kin.screwRate) > 0.01 {
            let dir: Float = kin.screwRate >= 0 ? -1 : 1
            for k in 0..<3 {
                out.flowPoint(at: wellC, travel: SIMD2(0, dir * (wellR * 1.35)),
                              rate: abs(kin.screwRate), phase: Float(k) / 3.0,
                              color: (contrast ? F.ivory : F.amberWarm).opacity(0.85),
                              diameter: 1.5, trail: 0.16)
            }
        }

        // 7-Blade Brass Iris Shutter (aperture widens cleanly with real download progress `0 -> 50%`)
        let bladeCount = 7
        let innerR = 4.0 + kin.irisOpening * (wellR - 8.5)
        for i in 0..<bladeCount {
            let a0 = Float(i) * (2 * .pi / Float(bladeCount)) + kin.irisOpening * 0.55
            let a1 = a0 + 0.62
            let pInner = Point2D.polar(wellC, innerR, a0)
            let pOuter = Point2D.polar(wellC, wellR - 1.4, a1)
            let pMid = Point2D.polar(wellC, (innerR + wellR) * 0.52, a0 + 0.28)
            out.path([pInner, pMid, pOuter], color: F.rivetShadow, width: 4.2)
            out.path([pInner, pMid, pOuter], color: contrast ? F.sootCharcoal : F.mix(F.brass, F.castIron, 0.32), width: 2.8)
            out.line(from: pInner, to: pOuter, color: contrast ? F.ivory : F.brassBright.opacity(0.65), width: 0.7, glow: 0)
        }

        // Outer machined brass vault bezel with 12 engraved index notches
        out.circle(.disk(wellC, wellR), fill: contrast ? F.ivory : F.brass, ringWidth: 1.8)
        for i in 0..<12 {
            let a = Float(i) * .pi / 6
            out.line(from: .polar(wellC, wellR - 1.5, a), to: .polar(wellC, wellR + 1.2, a),
                     color: F.rivetShadow, width: 0.75, glow: 0)
        }
    }

    // MARK: - 1:1 Scale Brass Core Cartridge (`vX.Y.Z` + 36T Gear + 18T Escapement)

    private static func drawBrassCartridge(_ out: inout PrimitiveEmitter, notice: UpdateNotice,
                                           kin: HistoryUpdateBay.Kinematics, focused: Bool,
                                           contrast: Bool, lowPower: Bool) {
        let c = HistoryUpdateBay.wellCenter
        let r = HistoryUpdateBay.cartridgeRadius
        let metal: ColorRGBA = contrast ? F.ivory
            : kin.brakeEngaged ? F.rustBright
            : notice.canInstall ? F.verdigrisBright : F.brassBright

        // 36-tooth outer brass drive gear turning smoothly on GPU (`GPURotor`, 0 layout)
        let rotor = kin.gearRate > 0 ? GPURotor(rate: kin.gearRate) : GPURotor()
        F.wheel(&out, HistoryCaliber.Wheel(x: c.x, y: c.y, r: r, color: contrast ? F.ivory : F.brass,
                                           forward: true, spokes: 6),
                rotor: rotor, blurred: false, gloss: 0.4, shadows: !contrast && !lowPower)

        // 18-tooth inner steel escapement ring
        let escR = r * 0.72
        out.circle(.disk(c, escR + 1.0), fill: F.rivetShadow)
        let escRotor = kin.gearRate > 0 ? GPURotor(rate: -kin.gearRate * 1.8) : GPURotor()
        if escRotor.isSpinning {
            out.rotating(about: c, rotor: escRotor) { out in
                for i in 0..<18 {
                    let a = Float(i) * (2 * .pi / 18)
                    out.line(from: .polar(c, escR - 2.4, a), to: .polar(c, escR + 0.4, a),
                             color: contrast ? F.ivory : HistoryMovement.steel, width: 0.85, glow: 0)
                }
            }
        } else {
            for i in 0..<18 {
                let a = Float(i) * (2 * .pi / 18)
                out.line(from: .polar(c, escR - 2.4, a), to: .polar(c, escR + 0.4, a),
                         color: contrast ? F.ivory : HistoryMovement.steel, width: 0.85, glow: 0)
            }
        }

        // Solid dark soot core medallion with turned brass rim & engraved version readout (`>= 11.9:1` contrast)
        let coreR = r * 0.56
        out.circle(.disk(c, coreR + 1.2), fill: F.rivetShadow)
        out.circle(.disk(c, coreR), fill: F.sootCharcoal,
                   gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.55))
        out.circle(.disk(c, coreR), fill: focused ? F.verdigrisBright : metal, ringWidth: focused ? 1.8 : 1.3)

        let versionTag = notice.release.map { "v\($0.version)" } ?? "v\(CydeckVersion.current)"
        let labelBox = Rect2D(x: c.x - coreR + 2.0, y: c.y - 6.0, width: (coreR - 2.0) * 2, height: 12.0)
        out.plinthText(versionTag, labelBox, size: 6.4, least: 5.0, F.ivory, alignment: .center, bold: true)

        // Ruby center jewel below version readout (or crisp verdigris/amber ready halo ring)
        F.jewel(&out, at: Point2D(x: c.x, y: c.y + coreR * 0.52), radius: 1.5)
        if notice.canInstall && !contrast && !lowPower {
            out.circle(.disk(c, r + 2.6), fill: F.verdigrisBright.opacity(0.28), ringWidth: 1.1)
        }
    }

    // MARK: - 4 Quadrant Brass Verification Pawls (`SHA`, `DMG`, `APP`, `NOTARY`)

    private static func drawVerificationPawl(_ out: inout PrimitiveEmitter, index: Int, locked: Bool,
                                             sealing: Bool, contrast: Bool) {
        let pivot = HistoryUpdateBayLayer.pawlPivot(index)
        let c = HistoryUpdateBay.wellCenter
        let dx = c.x - pivot.x, dy = c.y - pivot.y
        let len = max(1, hypot(dx, dy))
        let ux = dx / len, uy = dy / len
        // Reach from quadrant pivot inward to cartridge outer notch (`r = 24`)
        let armLen = max(8, len - HistoryUpdateBay.cartridgeRadius + 2.0)
        let tip = Point2D(x: pivot.x + ux * armLen, y: pivot.y + uy * armLen)
        let col: ColorRGBA = contrast ? F.ivory
            : sealing ? F.amberWarm
            : locked ? F.verdigrisBright : F.brassDark

        out.line(from: pivot, to: tip, color: F.rivetShadow, width: 4.4, glow: 0)
        out.line(from: pivot, to: tip, color: col, width: 2.6, glow: 0)
        out.circle(.disk(tip, 2.2), fill: F.rivetShadow)
        out.circle(.disk(tip, 1.4), fill: contrast ? F.ivory : (locked ? F.verdigrisBright : F.brassBright))
        F.rivet(&out, at: pivot, radius: 2.1, cap: F.brass)
    }

    // MARK: - Emergency Ratchet Brake Pawl (`offline`)

    private static func drawEmergencyBrake(_ out: inout PrimitiveEmitter, engaged: Bool, contrast: Bool) {
        let pivot = Point2D(x: HistoryUpdateBay.wellCenter.x - 30, y: HistoryUpdateBay.wellCenter.y + 28)
        let tip = Point2D(x: pivot.x + 12.5, y: pivot.y - 6.5)
        let col: ColorRGBA = contrast ? F.ivory : (engaged ? F.rustBright : F.castIron)
        out.line(from: pivot, to: tip, color: F.rivetShadow, width: 4.0, glow: 0)
        out.line(from: pivot, to: tip, color: col, width: 2.4, glow: 0)
        out.circle(.disk(pivot, 2.6), fill: F.rivetShadow)
        out.circle(.disk(pivot, 1.7), fill: contrast ? F.ivory : F.copper)
    }
}
