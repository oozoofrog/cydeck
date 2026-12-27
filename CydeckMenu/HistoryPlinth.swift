import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The screens of the DEM theme besides its board. Three keys under the board open them.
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

    /// Diegetic English hardware engraving stamped on the physical DEM plinth keys, matching `CPU`/`MEM`/`GPU`/`SSD`/`NET`/`PWR`.
    var engraving: String {
        switch self {
        case .trace: "PROC"
        case .agents: "AGENT"
        case .alerts: "ALERT"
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

    /// Backlit glass jewel lamp state for this physical plinth key.
    func jewelSignal(_ data: PanelData, _ process: SwiftalProcessPanelState) -> HistoryPlinthKey.Signal {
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

/// The front of the case under the board. A header and a body hang on hinges below the keys and swing down.
/// All sizes are in points. The stage of the plinth has its origin at `top` of the panel.
enum HistoryPlinth {
    static let boardTop: Float = (Float(HistoryBoard.panelHeight) - HistoryBoard.size.height) / 2
    /// The rail of the keys, in the coordinates of the board. Top (`238.5`) reaches onto the underside of the curved
    /// watch bridge (`sole`) so all four mounting brackets clamp cleanly onto the riveted steel chassis skirt above.
    static let railTop: Float = 238.5, railHeight: Float = 22.5
    static let keyWidth: Float = 68, keySpacing: Float = 3, railEndCap: Float = 7
    static let railWidth: Float = 3 * keyWidth + 2 * keySpacing + 2 * railEndCap
    static let keyTopInset: Float = 7.25, keyHeight: Float = 13.5

    static let top = boardTop + railTop + railHeight + 1
    static let hinge: Float = 4, headHeight: Float = 26, seam: Float = 2, bodyHeight: Float = 194
    static let bodyTop = hinge + headHeight + seam
    static let stageHeight = bodyTop + bodyHeight + 2
    static let panelHeight = CGFloat(top + stageHeight + 10)

    /// Top of the board in the panel. The board stays where it is when something opens below it.
    static func boardTop(_ state: SwiftalPanelState) -> Float {
        guard state.historyPlinth == nil else { return boardTop }
        let stage = state.historyBay == nil ? HistoryBoard.size : HistoryProcessBayGeometry.expandedStageSize
        return (Float(state.size.height) - stage.height) / 2
    }

    static func width(in panel: CGFloat) -> Float { min(328, Float(panel) - 12) }

    // MARK: - Motion

    static let head = "history.plinth.head", body = "history.plinth.body"
    static let openDuration: Float = 0.42, foldDuration: Float = 0.3, swapDuration: Float = 0.17
    /// A folded leaf points at the person, so an orthographic camera sees its edge only.
    static let folded: Float = 89.4 * .pi / 180

    static func headPose(open: Bool) -> Transform3D {
        Transform3D(rotationEuler: SIMD3(open ? 0 : folded, 0, 0), anchor: SIMD3(0.5, hinge / stageHeight, 0))
    }

    /// The body hangs below the header. Lifted, it is folded at its own hinge while the header stays down.
    static func bodyPose(open: Bool, lifted: Bool = false) -> Transform3D {
        Transform3D(translation: SIMD3(0, open || lifted ? 0 : -(headHeight + seam), 0),
                    rotationEuler: SIMD3(open ? 0 : folded, 0, 0), anchor: SIMD3(0.5, bodyTop / stageHeight, 0))
    }

    private static let marker = "history.plinth.marker."

    static func markerID(_ state: HistoryPlinthState) -> String { marker + state.screen.rawValue + "." + state.phase.rawValue }

    static func state(in scene: RenderScene) -> HistoryPlinthState? {
        for node in scene.accessibilityNodes {
            guard let id = node.identifier, id.hasPrefix(marker) else { continue }
            let parts = id.dropFirst(marker.count).split(separator: ".").map(String.init)
            guard parts.count == 2, let screen = HistoryPlinthScreen(rawValue: parts[0]),
                  let phase = HistoryPlinthState.Phase(rawValue: parts[1]) else { return nil }
            return HistoryPlinthState(screen: screen, phase: phase)
        }
        return nil
    }
}

/// Swings the two leaves of the plinth on the GPU. The scene always declares the open plinth, so the motion needs no
/// layout pass and no timer. Confined to the serial layout queue of one engine, so it needs no lock.
final class HistoryPlinthDrive: @unchecked Sendable {
    private var active: HistoryPlinthState?
    private var flights: [String: SpatialTransition] = [:]

    func advance(_ scene: RenderScene, at now: Double) -> [SpatialTransition] {
        guard let state = HistoryPlinth.state(in: scene), scene.spatialLayers.contains(where: { $0.id == HistoryPlinth.body }) else {
            (active, flights) = (nil, [:])
            return []
        }
        // A new reading leaves the leaves as they are.
        guard state != active else { return [] }
        let before = active
        active = state
        func fly(_ id: String, from start: Transform3D, to end: Transform3D, _ duration: Float, _ curve: GPUTimingCurve) -> SpatialTransition {
            let flight = SpatialTransition(id: id, from: flights[id]?.transform(at: now) ?? start, to: end,
                                           timeline: GPUTimeline(startTime: now, duration: duration, curve: curve))
            flights[id] = flight
            return flight
        }
        let headOpen = HistoryPlinth.headPose(open: true), headFolded = HistoryPlinth.headPose(open: false)
        let bodyOpen = HistoryPlinth.bodyPose(open: true), bodyFolded = HistoryPlinth.bodyPose(open: false)
        switch (state.phase, before?.phase) {
        case (.open, nil), (.open, .closing):
            return [fly(HistoryPlinth.head, from: headFolded, to: headOpen, HistoryPlinth.openDuration, .easeOut),
                    fly(HistoryPlinth.body, from: bodyFolded, to: bodyOpen, HistoryPlinth.openDuration, .easeOut)]
        case (.open, .swapping):
            return [fly(HistoryPlinth.body, from: HistoryPlinth.bodyPose(open: false, lifted: true), to: bodyOpen, 0.26, .easeOut)]
        case (.open, .open):
            return []
        case (.swapping, _):
            return [fly(HistoryPlinth.body, from: bodyOpen, to: HistoryPlinth.bodyPose(open: false, lifted: true), HistoryPlinth.swapDuration, .easeInOut)]
        case (.closing, nil):
            // The machine still rises. The leaves wait behind it.
            return [fly(HistoryPlinth.head, from: headFolded, to: headFolded, 0, .easeOut), fly(HistoryPlinth.body, from: bodyFolded, to: bodyFolded, 0, .easeOut)]
        case (.closing, _):
            return [fly(HistoryPlinth.head, from: headOpen, to: headFolded, HistoryPlinth.foldDuration, .easeInOut),
                    fly(HistoryPlinth.body, from: bodyOpen, to: bodyFolded, HistoryPlinth.foldDuration, .easeInOut)]
        }
    }
}

// MARK: - Controls

/// A machined DEM detent key cast from dark patinated iron, brass, verdigris, or oxidized copper.
/// A pressed (`down`) key seats deeper into its cast-iron detent well with an engaged brass ledge.
struct HistoryKey: SwiftalView {
    let id: String
    let title: String
    let size: Size2D
    var metal = HistoryFoundry.brass
    var down = false
    var enabled = true
    var contrast = false
    var focused = false
    var label: String?
    var help: String?
    var role = AccessibilityRole.button
    /// A small tripped brass-and-crimson mechanical drop-flag on the upper right edge.
    var flag = false
    var adjust: (@Sendable (Int) -> Void)?
    let action: @Sendable () -> Void

    var body: some SwiftalView {
        let (id, title, size, metal, down, enabled, contrast, flag, focused) = (id, title, size, metal, down, enabled, contrast, flag, focused)
        return Canvas(size: size) { f, out in
            var key = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            Self.draw(&key, title, size, metal: metal, down: down, enabled: enabled, contrast: contrast, focused: focused, flag: flag)
            out.emitTranslated(key, dx: f.x, dy: f.y)
        }
        .frame(width: size.width, height: size.height)
        .onTap { if enabled { action() } }
        .focusable(id: id, action: { if enabled { action() } }, onAdjust: adjust)
        .cursor(enabled ? .pointingHand : .arrow)
        .accessibility(identifier: id, label: label ?? title, help: help, role: role, isSelected: down, isEnabled: enabled)
    }

    static func draw(_ out: inout PrimitiveEmitter, _ title: String, _ size: Size2D, metal: ColorRGBA, down: Bool, enabled: Bool,
                     contrast: Bool, focused: Bool = false, flag: Bool = false) {
        let well = Rect2D(x: 0.3, y: 0.3, width: size.width - 0.6, height: size.height - 0.6)
        let tone = F.machinedTone(for: metal, down: down, enabled: enabled)
        let face = down
            ? Rect2D(x: well.x + 1.1, y: well.y + 1.5, width: well.width - 2.2, height: well.height - 2.1)
            : Rect2D(x: well.x + 0.9, y: well.y + 0.7, width: well.width - 1.8, height: well.height - 2.0)

        // Recessed machined cast-iron key housing.
        out.chamferRect(well, cut: 2.2, fill: F.rivetShadow,
                        border: contrast ? F.ivory.opacity(0.65) : (down ? tone.rim.opacity(0.85) : F.brassDark.opacity(0.65)),
                        borderWidth: down ? 0.7 : 0.55)
        if contrast {
            out.chamferRect(face, cut: 1.5, fill: down ? F.ivory : F.rivetShadow,
                            border: focused ? F.verdigrisBright : F.ivory, borderWidth: focused ? 1.4 : 0.85)
        } else {
            if !down {
                // Dark lower skirt showing raised key travel.
                out.roundedRect(Rect2D(x: face.x + 0.4, y: face.maxY - 0.25, width: face.width - 0.8, height: 1.1),
                                fill: F.rivetShadow, cornerRadius: 0.5)
            } else {
                // Sunken upper inner shadow inside the recessed detent well.
                out.roundedRect(Rect2D(x: well.x + 0.8, y: well.y + 0.45, width: well.width - 1.6, height: 1.3),
                                fill: ColorRGBA.black.opacity(0.8), cornerRadius: 0.4)
            }
            out.chamferRect(face, cut: 1.5, fill: tone.bottom, border: focused ? F.brassBright : tone.rim,
                            borderWidth: down ? 0.95 : 0.75,
                            gradient: LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: F.lightAngle))
            if down {
                out.line(from: Point2D(x: face.x + 1.6, y: face.y + 0.6), to: Point2D(x: face.maxX - 1.6, y: face.y + 0.6),
                         color: ColorRGBA.black.opacity(0.82), width: 0.9, glow: 0)
                // Illuminated engaged detent ledge along the lower rim of a pressed key.
                out.line(from: Point2D(x: face.x + 2.0, y: face.maxY - 0.45), to: Point2D(x: face.maxX - 2.0, y: face.maxY - 0.45),
                         color: tone.accent.opacity(0.9), width: 0.75, glow: 0)
            } else {
                out.line(from: Point2D(x: face.x + 1.6, y: face.y + 0.4), to: Point2D(x: face.maxX - 1.6, y: face.y + 0.4),
                         color: tone.highlight, width: 0.55, glow: 0)
            }
            // Machined end-pins on wider detent keys when there is spare horizontal room.
            if size.width >= 38 {
                let pinColor = down ? tone.accent : F.brassDark
                let measured = CoreTextMeasurer.shared.measure(title, font: F.labelFont(7.8, weight: .bold)).width
                if face.width - measured >= 10 {
                    for px: Float in [face.x + 2.4, face.maxX - 2.4] {
                        out.circle(.disk(Point2D(x: px, y: face.midY), 0.75), fill: F.rivetShadow)
                        out.circle(.disk(Point2D(x: px, y: face.midY), 0.5), fill: pinColor)
                    }
                }
            }
        }
        let ink = contrast ? (down ? F.rivetShadow : F.ivory) : tone.ink
        let textBox = Rect2D(x: face.x + 1.5, y: face.y - 0.1, width: face.width - 3, height: face.height)
        if !contrast {
            out.plinthText(title, Rect2D(x: textBox.x + 0.25, y: textBox.y + 0.45, width: textBox.width, height: textBox.height),
                           size: 7.8, F.rivetShadow.opacity(0.88), alignment: .center, bold: true)
        }
        out.plinthText(title, textBox, size: 7.8, ink, alignment: .center, bold: true)
        if flag {
            let foot = Point2D(x: size.width - 7, y: 3)
            out.line(from: foot, to: Point2D(x: foot.x, y: foot.y - 2.6), color: F.brassBright, width: 0.9, glow: 0)
            out.chamferRect(Rect2D(x: foot.x, y: 0, width: 5.6, height: 4), cut: 0.8, fill: F.rustBright, border: F.rivetShadow, borderWidth: 0.4)
        }
        if focused {
            let ring = Rect2D(x: 0.5, y: 0.5, width: size.width - 1.0, height: size.height - 1.0)
            out.chamferRect(ring, cut: 2.2, fill: .clear, border: F.verdigrisBright, borderWidth: contrast ? 1.6 : 1.35)
            if contrast {
                out.chamferRect(ring.expanded(-1.2), cut: 1.4, fill: .clear, border: F.amber, borderWidth: 0.8)
            }
        }
    }
}

/// A machined brass-and-iron slide switch. The knurled detent block stands at `I` when engaged.
struct HistorySwitch: SwiftalView {
    static let size = Size2D(width: 32, height: 14)
    let id: String
    let on: Bool
    var enabled = true
    var contrast = false
    var focused = false
    let label: String
    let action: @Sendable () -> Void

    var body: some SwiftalView {
        let (on, enabled, contrast, focused, action) = (on, enabled, contrast, focused, action)
        return Canvas(size: Self.size) { f, out in
            let slot = Rect2D(x: f.x + 0.5, y: f.y + 0.5, width: f.width - 1.0, height: f.height - 1.0)
            out.chamferRect(slot.expanded(0.45), cut: 2.6, fill: F.rivetShadow)
            out.chamferRect(slot, cut: 2.2, fill: F.rivetShadow,
                            border: focused ? F.verdigrisBright : contrast ? F.ivory : (on ? F.verdigrisBright.opacity(0.8) : F.brass),
                            borderWidth: focused ? 1.4 : 0.8)
            let well = slot.expanded(-1.1)
            out.roundedRect(well, fill: F.sootCharcoal, cornerRadius: 1.1)
            let half = well.width / 2
            for (mark, shown, x) in [("O", !on, well.x), ("I", on, well.x + half)] {
                if shown {
                    let block = Rect2D(x: x + 0.5, y: well.y + 0.4, width: half - 1.0, height: well.height - 0.8)
                    let tone = F.machinedTone(for: on ? F.verdigrisBright : F.copper, down: false, enabled: enabled)
                    out.chamferRect(block.expanded(0.35), cut: 1.4, fill: F.rivetShadow)
                    out.chamferRect(block, cut: 1.2, fill: contrast ? F.ivory : tone.bottom,
                                    border: contrast ? F.rivetShadow : tone.rim, borderWidth: 0.7,
                                    gradient: contrast ? nil : LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: F.lightAngle))
                    if !contrast {
                        // Top brass catch-light & side knurl tick on the sliding shuttle block.
                        out.line(from: Point2D(x: block.x + 1.2, y: block.y + 0.4), to: Point2D(x: block.maxX - 1.2, y: block.y + 0.4),
                                 color: tone.highlight, width: 0.5, glow: 0)
                    }
                }
                let glyphInk = shown ? (contrast ? F.rivetShadow : F.ivory) : F.parchment
                out.emit(TextRun(text: mark, frame: Rect2D(x: x, y: well.y, width: half, height: well.height), font: F.instrumentFont(7),
                                 color: glyphInk, alignment: .center, lineLimit: 1))
            }
            if focused && contrast {
                out.chamferRect(slot.expanded(-1.1), cut: 1.4, fill: .clear, border: F.amber, borderWidth: 0.8)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .onTap { if enabled { action() } }
        .focusable(id: id, action: { if enabled { action() } })
        .cursor(enabled ? .pointingHand : .arrow)
        .accessibility(identifier: id, label: label, role: .checkBox, isSelected: on, isEnabled: enabled)
    }
}

/// A physical machined bronze-and-iron plinth key seated in the DEM bottom keybed.
/// Displays diegetic English hardware engraving (`PROC` / `AGENT` / `ALERT`) paired with physical mechanical state
/// hardware (recessed sliding shutter aperture + tripped brass-and-copper semaphore drop-flag) while exposing full
/// localized VoiceOver labels and help text.
struct HistoryPlinthKey: SwiftalView {
    enum Signal: Equatable, Sendable {
        case idle
        case active(ColorRGBA)
        case warning(ColorRGBA)
    }

    let id: String
    let engraving: String
    let size: Size2D
    var down = false
    var contrast = false
    var focused = false
    var signal: Signal = .idle
    let label: String
    var value: String? = nil
    let help: String
    let action: @Sendable () -> Void

    var body: some SwiftalView {
        let (id, engraving, size, down, contrast, focused, signal, label, value, help) = (id, engraving, size, down, contrast, focused, signal, label, value, help)
        return Canvas(size: size) { f, out in
            var key = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            Self.draw(&key, engraving: engraving, size: size, down: down, contrast: contrast, focused: focused, signal: signal)
            out.emitTranslated(key, dx: f.x, dy: f.y)
        }
        .frame(width: size.width, height: size.height)
        .onTap(action)
        .focusable(id: id, action: action)
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: label, value: value, help: help, role: .button, isSelected: down, isEnabled: true)
    }

    /// Deep patinated gunmetal-bronze key cap endpoints:
    /// resting top/bottom give 7.82:1–11.91:1 against `F.parchment`; depressed top/bottom give 14.21:1–7.57:1 against `pressedInk`.
    static let restTopColor = F.mix(F.castIron, F.brass, 0.10)
    static let restBottomColor = F.sootCharcoal
    static let pressedTopColor = F.rivetShadow
    static let pressedBottomColor = F.mix(F.castIron, F.brassDark, 0.42)
    static let pressedInk = F.mix(F.ivory, F.amber, 0.24)

    static func draw(_ out: inout PrimitiveEmitter, engraving: String, size: Size2D, down: Bool, contrast: Bool, focused: Bool, signal: Signal) {
        let isWarning: Bool = if case .warning = signal { true } else { false }
        let well = Rect2D(x: 0.2, y: 0.2, width: size.width - 0.4, height: size.height - 0.4)
        // Recessed machined key well.
        out.chamferRect(well, cut: 1.8, fill: F.rivetShadow,
                        border: contrast ? F.ivory.opacity(0.6) : (down ? F.brass.opacity(0.8) : F.brassDark.opacity(0.55)),
                        borderWidth: down ? 0.65 : 0.5)

        // Physical key cap shifts downward into its detent when selected/open.
        let cap = down
            ? Rect2D(x: 1.2, y: 1.6, width: size.width - 2.4, height: size.height - 2.2)
            : Rect2D(x: 1.0, y: 0.65, width: size.width - 2.0, height: size.height - 2.2)

        if contrast {
            let fill = down ? F.ivory : F.rivetShadow
            let border = focused ? F.verdigrisBright : F.ivory
            out.chamferRect(cap, cut: 1.5, fill: fill, border: border, borderWidth: focused ? 1.5 : 0.9)
        } else {
            if !down {
                // Dark lower skirt showing raised key travel.
                out.roundedRect(Rect2D(x: cap.x + 0.4, y: cap.maxY - 0.3, width: cap.width - 0.8, height: 1.35),
                                fill: F.rivetShadow, cornerRadius: 0.6)
            } else {
                // Deep upper shadow ledge inside the recessed well above the depressed key cap.
                out.roundedRect(Rect2D(x: well.x + 0.8, y: well.y + 0.4, width: well.width - 1.6, height: 1.6),
                                fill: ColorRGBA.black.opacity(0.75), cornerRadius: 0.5)
            }
            let faceGradient = down
                ? LinearGradient(startColor: pressedTopColor, endColor: pressedBottomColor, angleRadians: F.lightAngle)
                : LinearGradient(startColor: restTopColor, endColor: restBottomColor, angleRadians: F.lightAngle)
            let rim: ColorRGBA = if focused {
                F.brassBright
            } else if down {
                F.amberWarm
            } else if case .warning(let warn) = signal {
                F.mix(F.brassDark, warn, 0.32)
            } else if case .active(let act) = signal {
                F.mix(F.brass, act, 0.22)
            } else {
                F.brassDark
            }
            out.chamferRect(cap, cut: 1.5, fill: down ? F.rivetShadow : restBottomColor, border: rim,
                            borderWidth: down ? 1.1 : focused ? 0.95 : 0.75, gradient: faceGradient)
            if down {
                // Inverted upper inner shadow inside depressed detent + warm brass bottom catch-light.
                out.line(from: Point2D(x: cap.x + 1.8, y: cap.y + 0.85), to: Point2D(x: cap.maxX - 1.8, y: cap.y + 0.85),
                         color: ColorRGBA.black.opacity(0.85), width: 1.15, glow: 0)
                out.line(from: Point2D(x: cap.x + 2.0, y: cap.maxY - 0.55), to: Point2D(x: cap.maxX - 2.0, y: cap.maxY - 0.55),
                         color: F.amber.opacity(0.78), width: 0.65, glow: 0)
                // Engaged lower mechanical coupling latch cam locking into the unfolded chamber hinge straps below
                // (kept strictly within 0...size.height bounds).
                let tongue = Rect2D(x: cap.midX - 11.5, y: size.height - 1.2, width: 23, height: 0.9)
                out.roundedRect(tongue.expanded(0.25), fill: F.rivetShadow, cornerRadius: 0.45)
                out.roundedRect(tongue, fill: F.amberWarm, cornerRadius: 0.35)
                for px: Float in [cap.midX - 7.5, cap.midX + 7.5] {
                    out.circle(.disk(Point2D(x: px, y: size.height - 0.75), 0.45), fill: F.rivetShadow)
                }
            } else {
                // Crisp brushed-brass upper bevel highlight on resting raised key.
                out.line(from: Point2D(x: cap.x + 1.8, y: cap.y + 0.45), to: Point2D(x: cap.maxX - 1.8, y: cap.y + 0.45),
                         color: F.mix(F.brass, F.ivory, 0.35).opacity(0.72), width: 0.55, glow: 0)
            }
        }

        // Left mechanical state sight-aperture: closed shutter (idle) / slid-open working vane + brass shuttle (active)
        // / tripped diagonal notched trip-pawl (warning). Distinct in geometry across all 8 selection × IC × focus combos.
        let slot = Rect2D(x: cap.x + 2.4, y: cap.midY - 3.0, width: 10.2, height: 6.0)
        drawStateShutter(&out, in: slot, down: down, contrast: contrast, signal: signal)

        // Right mechanical hardware: dedicated recessed cutout with physically tripped brass-and-copper semaphore
        // drop-flag on `.warning`, or machined grip flutes / lock-in detent boss on `.idle` / `.active`.
        if case .warning(let warnColor) = signal {
            let cutout = Rect2D(x: cap.maxX - 10.4, y: cap.midY - 3.3, width: 8.0, height: 6.6)
            drawWarningSemaphore(&out, in: cutout, color: warnColor, down: down, contrast: contrast)
        } else {
            drawRightDetent(&out, in: cap, down: down, contrast: contrast, active: signal != .idle)
        }

        // Engraved English hardware legend in the exact display serif family of NET / PWR / CPU / MEM.
        let textBox = Rect2D(x: cap.x + 13.4, y: cap.y - 0.1, width: cap.width - 24.4, height: cap.height - 0.4)
        var font = F.displayFont(7.6, weight: .bold)
        while font.size > 6.0, CoreTextMeasurer.shared.measure(engraving, font: font).width > textBox.width {
            font.size -= 0.25
        }
        let ink: ColorRGBA = if contrast {
            down ? F.rivetShadow : F.ivory
        } else if down {
            pressedInk
        } else if isWarning {
            F.ivory
        } else {
            F.parchment
        }
        if !contrast {
            let shadowFrame = Rect2D(x: textBox.x + 0.3, y: textBox.y + 0.55, width: textBox.width, height: textBox.height)
            out.emit(TextRun(text: engraving, frame: shadowFrame, font: font, color: F.rivetShadow.opacity(0.92), alignment: .center, lineLimit: 1))
        }
        out.emit(TextRun(text: engraving, frame: textBox, font: font, color: ink, alignment: .center, lineLimit: 1))

        // Distinct focus frame for keyboard navigation (unmistakable in both standard and Increase Contrast modes).
        if focused {
            let ring = Rect2D(x: 0.4, y: 0.4, width: size.width - 0.8, height: size.height - 0.8)
            out.chamferRect(ring, cut: 1.9, fill: .clear, border: F.verdigrisBright, borderWidth: contrast ? 1.8 : 1.35)
            if contrast {
                out.chamferRect(ring.expanded(-1.2), cut: 1.2, fill: .clear, border: F.amber, borderWidth: 0.85)
            }
        }
    }

    /// Recessed horological sight-aperture housing a mechanical sliding shutter (idle), shifted working-vane shuttle
    /// (active), or tripped diagonal notched pawl (warning). Zero LED dots and zero shader glow.
    private static func drawStateShutter(_ out: inout PrimitiveEmitter, in slot: Rect2D, down: Bool, contrast: Bool, signal: Signal) {
        let bezelColor = contrast ? (down ? F.rivetShadow : F.ivory) : F.brass
        let channel = slot.expanded(-0.85)
        out.roundedRect(slot.expanded(0.5), fill: F.rivetShadow, cornerRadius: 1.3)
        out.roundedRect(slot, fill: F.rivetShadow, cornerRadius: 1.0, border: bezelColor, borderWidth: 0.65)
        // Three micro calibration notches along the upper bezel echoing NET's slotted ruler.
        for frac: Float in [0.22, 0.5, 0.78] {
            let tx = slot.x + slot.width * frac
            out.line(from: Point2D(x: tx, y: slot.y - 0.35), to: Point2D(x: tx, y: slot.y + 0.6),
                     color: contrast ? bezelColor : F.brassDark, width: 0.45, glow: 0)
        }

        switch signal {
        case .idle:
            // Closed flush machined shutter plate seated across the sight-aperture.
            let door = Rect2D(x: channel.x + 0.25, y: channel.y + 0.35, width: channel.width - 0.5, height: channel.height - 0.7)
            let doorFill = contrast ? (down ? F.sootCharcoal : F.castIron) : F.mix(F.castIron, F.brassDark, 0.32)
            out.roundedRect(door, fill: doorFill, cornerRadius: 0.5,
                            gradient: contrast ? nil : F.lit(doorFill, 0.16, 0.45))
            // Center closed seam + left recessed brass thumb-lug.
            out.line(from: Point2D(x: door.midX, y: door.y + 0.3), to: Point2D(x: door.midX, y: door.maxY - 0.3),
                     color: F.rivetShadow, width: 0.65, glow: 0)
            let lug = Rect2D(x: door.x + 0.8, y: door.y + 0.7, width: 1.5, height: door.height - 1.4)
            out.roundedRect(lug, fill: contrast ? F.ivory : F.brassDark, cornerRadius: 0.3)

        case .active(let color):
            // Shifted open sight-aperture exposing the engaged working vane on the left + sliding brass shuttle on the right.
            let shuttleW: Float = 3.2
            let vane = Rect2D(x: channel.x + 0.2, y: channel.y + 0.35, width: channel.width - shuttleW - 0.5, height: channel.height - 0.7)
            out.roundedRect(vane, fill: color, cornerRadius: 0.45,
                            gradient: contrast ? nil : LinearGradient(startColor: F.mix(color, F.ivory, 0.25),
                                                                      endColor: F.mix(color, F.sootCharcoal, 0.35), angleRadians: .pi / 2))
            // Engraved working-vane center rib.
            out.line(from: Point2D(x: vane.x + 0.6, y: vane.midY), to: Point2D(x: vane.maxX - 0.6, y: vane.midY),
                     color: F.rivetShadow.opacity(0.65), width: 0.55, glow: 0)
            // Physically shifted right-hand brass shuttle collar (protrudes slightly above/below channel like NET's rider).
            let shuttle = Rect2D(x: channel.maxX - shuttleW, y: slot.y + 0.25, width: shuttleW + 0.3, height: slot.height - 0.5)
            out.roundedRect(shuttle.expanded(0.45), fill: F.rivetShadow, cornerRadius: 0.85)
            out.roundedRect(shuttle, fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.6,
                            gradient: contrast ? nil : F.lit(F.brassBright, 0.35, 0.38))
            out.line(from: Point2D(x: shuttle.midX, y: shuttle.y + 0.8), to: Point2D(x: shuttle.midX, y: shuttle.maxY - 0.8),
                     color: F.rivetShadow, width: 0.65, glow: 0)

        case .warning(let color):
            // Tripped open cutout revealing a scorched warning plate + angled notched trip-pawl dropped out of detent.
            let plate = Rect2D(x: channel.x + 0.2, y: channel.y + 0.3, width: channel.width - 0.4, height: channel.height - 0.6)
            out.roundedRect(plate, fill: color, cornerRadius: 0.45)
            // Diagonal tripped pawl bar physically displaced across the slot.
            let p0 = Point2D(x: plate.x + 0.9, y: plate.maxY - 0.6)
            let p1 = Point2D(x: plate.maxX - 0.9, y: plate.y + 0.6)
            out.line(from: p0, to: p1, color: F.rivetShadow, width: 2.3, glow: 0)
            out.line(from: p0, to: p1, color: contrast ? F.ivory : F.brassBright, width: 1.05, glow: 0)
            // Fulcrum stud at the lower-left pivot.
            out.circle(.disk(p0, 1.05), fill: F.rivetShadow)
            out.circle(.disk(p0, 0.65), fill: contrast ? F.ivory : F.brassBright)
        }
    }

    /// Dedicated recessed machined cutout holding a physically tripped brass-and-copper semaphore drop-flag.
    /// Geometry and angled displacement make `.warning` unmistakable across all 8 selection × IC × focus states.
    private static func drawWarningSemaphore(_ out: inout PrimitiveEmitter, in cutout: Rect2D, color: ColorRGBA, down: Bool, contrast: Bool) {
        let rim = contrast ? (down ? F.rivetShadow : F.ivory) : F.brass
        out.chamferRect(cutout.expanded(0.45), cut: 1.3, fill: F.rivetShadow)
        out.chamferRect(cutout, cut: 1.1, fill: F.rivetShadow, border: rim, borderWidth: 0.6)

        // Brass pivot pin anchored at bottom-left of cutout + tripped upward-right semaphore arm.
        let pivot = Point2D(x: cutout.x + 1.8, y: cutout.maxY - 1.65)
        let tip = Point2D(x: cutout.maxX - 1.45, y: cutout.y + 1.45)
        out.line(from: pivot, to: tip, color: F.rivetShadow, width: 2.4, glow: 0)
        out.line(from: pivot, to: tip, color: contrast ? F.ivory : F.brassBright, width: 1.1, glow: 0)

        // Notched semaphore drop-flag blade seated at the tripped arm tip with brushed brass upper lip.
        let flagRect = Rect2D(x: cutout.maxX - 4.8, y: cutout.y + 0.9, width: 4.1, height: 3.4)
        out.chamferRect(flagRect.expanded(0.4), cut: 1.0, fill: F.rivetShadow)
        out.chamferRect(flagRect, cut: 0.85, fill: color, border: contrast ? F.rivetShadow : F.brassBright.opacity(0.9), borderWidth: 0.45)
        if !contrast {
            out.line(from: Point2D(x: flagRect.x + 0.7, y: flagRect.y + 0.45), to: Point2D(x: flagRect.maxX - 0.7, y: flagRect.y + 0.45),
                     color: F.ivory.opacity(0.65), width: 0.45, glow: 0)
        }
        // Dark machined trip notch across the semaphore flag face + brass heel rivet.
        out.line(from: Point2D(x: flagRect.midX + 0.2, y: flagRect.y + 0.75), to: Point2D(x: flagRect.midX + 0.2, y: flagRect.maxY - 0.75),
                 color: F.rivetShadow, width: 0.75, glow: 0)
        out.circle(.disk(Point2D(x: flagRect.x + 0.9, y: flagRect.maxY - 0.9), 0.55), fill: F.rivetShadow)

        // Turned brass pivot stud at the hinge foot.
        out.circle(.disk(pivot, 1.15), fill: F.rivetShadow)
        out.circle(.disk(pivot, 0.75), fill: contrast ? F.ivory : F.brassBright)
    }

    /// Right-end machined flutes (resting) or seated brass lock-in detent boss (depressed) on non-warning keys.
    private static func drawRightDetent(_ out: inout PrimitiveEmitter, in cap: Rect2D, down: Bool, contrast: Bool, active: Bool) {
        if down {
            let p = Point2D(x: cap.maxX - 5.2, y: cap.midY)
            out.circle(.disk(p, 1.85), fill: F.rivetShadow)
            out.circle(.disk(p, 1.35), fill: contrast ? F.rivetShadow : F.brass)
            out.circle(.disk(p, 0.75), fill: contrast ? F.ivory : (active ? F.verdigrisBright : F.amber))
        } else {
            let lineColor = contrast ? F.ivory.opacity(0.65) : (active ? F.brass : F.brassDark.opacity(0.75))
            for dx: Float in [-5.8, -4.2, -2.6] {
                out.line(from: Point2D(x: cap.maxX + dx, y: cap.y + 2.5), to: Point2D(x: cap.maxX + dx, y: cap.maxY - 2.5),
                         color: lineColor, width: 0.55, glow: 0)
            }
        }
    }
}

/// The sole-bridge escutcheon holding the three recessed mechanical pull-latches under the board.
/// Curves seamlessly into the lower watch bridge (`sole`) and carries a central bronze shaft pass-through collar
/// whenever a B2 tile process bay is unfolded below.
struct HistoryKeyRail: SwiftalView {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let collaboration: CollaborationPresentation
    let onSelect: @Sendable (HistoryPlinthScreen) -> Void

    var body: some SwiftalView {
        let size = Size2D(width: HistoryPlinth.railWidth, height: HistoryPlinth.railHeight), stands = panel.assembly?.stands ?? true
        let contrast = panel.theme.options.increaseContrast, lowPower = panel.theme.options.lowPower
        let open = panel.historyPlinth.flatMap { $0.phase == .closing ? nil : $0.screen }
        let activeBay = panel.historyBay.flatMap { $0.phase == .closing ? nil : $0.zone }
        let collab = collaboration
        let collabCtx = CollaborationDrawContext(
            contrast: contrast,
            lowPower: lowPower,
            reduceMotion: panel.theme.options.reduceMotion,
            selected: open == .agents,
            focused: panel.focusedID == "history.key.agents",
            still: collab.isStatic
        )
        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true
        return L10n.withLocale(panel.language.rawValue) {
            let agentCollabA11y = collab.status.railAccessibilitySummary
            return Viewport3D(id: "history.rail", camera: camera, depthBuffer: .automatic) {
                Surface3D(id: panel.assembly == nil ? "history.height.keys" : HistoryAssembly.keys, transform: HistoryAssembly.keysPose(stands: stands)) {
                    ZStack(alignment: .topLeading) {
                        Canvas(size: size) { f, out in
                            var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
                            Self.drawHousing(&local, size: size, open: open, bayActive: activeBay != nil, contrast: contrast, lowPower: lowPower)
                            // Mechanically distinct horological MCP link hardware mounted on the two open sole-plate flanks
                            // above AGENT, strictly clear of AGENT engraving, 4.1×3.4 registration semaphore, and bay collar.
                            collab.status.drawRail(&local, Rect2D(width: size.width, height: size.height), collabCtx)
                            out.emitTranslated(local, dx: f.x, dy: f.y)
                        }.frame(width: size.width, height: size.height)
                        if let motion = collab.motion {
                            motion.overlayLayers(slot: .rail, size: size, frame: DEMCollaboration.railRightFlank)
                        }
                        HStack(spacing: HistoryPlinth.keySpacing) {
                            HistoryPlinthScreen.allCases.map { screen in
                                let flag = screen.wantsAttention(panel.data, process)
                                let signal = screen.jewelSignal(panel.data, process)
                                let keyID = "history.key." + screen.rawValue
                                return HistoryPlinthKey(
                                    id: keyID,
                                    engraving: screen.engraving,
                                    size: Size2D(width: HistoryPlinth.keyWidth, height: HistoryPlinth.keyHeight),
                                    down: open == screen,
                                    contrast: contrast,
                                    focused: panel.focusedID == keyID,
                                    signal: signal,
                                    label: flag ? screen.title + ", " + L10n.text("fault.warn") : screen.title,
                                    value: screen == .agents ? agentCollabA11y : nil,
                                    help: L10n.text("plinth.keyHelp")
                                ) { onSelect(screen) }
                            }
                        }.padding(EdgeInsets(top: HistoryPlinth.keyTopInset, leading: HistoryPlinth.railEndCap))
                    }.frame(width: size.width, height: size.height)
                }
            }.frame(width: size.width, height: size.height)
        }
    }

    private static func drawHousing(_ out: inout PrimitiveEmitter, size: Size2D, open: HistoryPlinthScreen?, bayActive: Bool, contrast: Bool, lowPower: Bool) {
        let housing = Rect2D(x: 0.6, y: 6.0, width: size.width - 1.2, height: 15.8)
        let outerLugs: [Float] = [22, size.width - 22]
        let mullionCenters: [Float] = [
            HistoryPlinth.railEndCap + HistoryPlinth.keyWidth + HistoryPlinth.keySpacing / 2,
            HistoryPlinth.railEndCap + 2 * HistoryPlinth.keyWidth + 1.5 * HistoryPlinth.keySpacing
        ]

        // Continuous arched cast-iron sole-plate apron fusing the escutcheon seamlessly onto the curved watch bridge (`sole`)
        // above, eliminating the detached 4-pin floating-footer silhouette.
        let segments = 12
        for i in 0..<segments {
            let t0 = Float(i) / Float(segments), t1 = Float(i + 1) / Float(segments)
            let x0 = 6 + (size.width - 12) * t0, x1 = 6 + (size.width - 12) * t1
            let u = (t0 + t1) - 1 // -1 ... +1
            let topY: Float = 5.4 - 3.6 * u * u
            let strip = Rect2D(x: x0 - 0.5, y: topY, width: (x1 - x0) + 1.0, height: housing.y + 1.5 - topY)
            out.roundedRect(strip, fill: contrast ? F.rivetShadow : F.sootCharcoal, cornerRadius: 0.4)
            if !contrast {
                out.line(from: Point2D(x: x0, y: topY + 0.4), to: Point2D(x: x1, y: topY + 0.4),
                         color: F.brassDark.opacity(0.72), width: 0.65, glow: 0)
            }
        }

        // Angled beveled cast-iron side cheek gussets anchoring both outer ends of the escutcheon onto the curved sole bridge.
        for isRight in [false, true] {
            let gx: Float = isRight ? size.width - 10.5 : 2.5
            let gusset = Rect2D(x: gx, y: 1.6, width: 8.0, height: housing.y + 1.2 - 1.6)
            out.chamferRect(gusset.expanded(0.45), cut: 1.4, fill: F.rivetShadow)
            out.chamferRect(gusset, cut: 1.2, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.65,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.28, 0.48))
            if !contrast {
                F.rivet(&out, at: Point2D(x: gusset.midX, y: 3.8), radius: 0.95, cap: F.brass)
            }
        }

        // Four structural clamping lugs anchoring the escutcheon directly into the sole bridge rails above.
        for x in outerLugs {
            drawLug(&out, x: x, topY: 1.4, bottomY: housing.y + 1.4, width: 5.4, rivetY: 3.7, contrast: contrast)
        }
        for x in mullionCenters {
            drawLug(&out, x: x, topY: 3.8, bottomY: housing.y + 1.4, width: 4.4, rivetY: 5.1, contrast: contrast)
        }

        // Heavy cast-iron & double-beveled oxidized-brass sole-plate escutcheon matching NET / PWR modules above.
        if !contrast && !lowPower {
            F.cast(&out, housing, cornerRadius: 2.8, height: 2.0, 0.72)
        }
        out.chamferRect(housing.expanded(0.5), cut: 3.2, fill: F.rivetShadow)
        out.chamferRect(housing, cut: 2.8, fill: contrast ? F.rivetShadow : F.castIron,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: contrast ? 1.0 : 0.75,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.28, 0.48))
        out.chamferRect(housing.expanded(-0.85), cut: 2.1, fill: F.sootCharcoal,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.85)
        // Brushed-brass upper specular hairline & lower oxidized bevel.
        out.line(from: Point2D(x: housing.x + 3.2, y: housing.y + 0.45), to: Point2D(x: housing.maxX - 3.2, y: housing.y + 0.45),
                 color: contrast ? F.ivory : F.brassBright.opacity(0.58), width: 0.65, glow: 0)
        if !contrast {
            out.line(from: Point2D(x: housing.x + 3.2, y: housing.maxY - 0.45), to: Point2D(x: housing.maxX - 3.2, y: housing.maxY - 0.45),
                     color: F.brassDark.opacity(0.75), width: 0.55, glow: 0)
        }

        // Lower brass rack-guide sockets aligned with the unfolded carriage's vertical dovetail guide columns (`±90 pt`).
        for x in outerLugs {
            let knuckle = Rect2D(x: x - 3.2, y: housing.maxY - 0.7, width: 6.4, height: open != nil ? 1.0 : 0.75)
            out.roundedRect(knuckle.expanded(0.25), fill: F.rivetShadow, cornerRadius: 0.6)
            out.roundedRect(knuckle, fill: contrast ? F.ivory : (open != nil ? F.brassBright : F.brassDark), cornerRadius: 0.4)
        }

        // Illuminated lower coupling latch bridge under the currently open screen's depressed key.
        if let open, let idx = HistoryPlinthScreen.allCases.firstIndex(of: open) {
            let keyCenterX = HistoryPlinth.railEndCap + Float(idx) * (HistoryPlinth.keyWidth + HistoryPlinth.keySpacing) + HistoryPlinth.keyWidth / 2
            let tab = Rect2D(x: keyCenterX - 14.5, y: housing.maxY - 0.85, width: 29, height: 1.15)
            out.roundedRect(tab.expanded(0.25), fill: F.rivetShadow, cornerRadius: 0.6)
            out.roundedRect(tab, fill: contrast ? F.ivory : F.amberWarm, cornerRadius: 0.4)
        }

        // Mount the coaxial bronze shaft pass-through collar BEHIND the keys and strictly outside AGENT's `[7.25, 20.75]` band.
        if bayActive {
            drawBayPassThroughCollar(&out, size: size, contrast: contrast)
        }

        // End-cap blued steel screws echoing the sole bridge hardware above.
        for (idx, x) in [Float(4.15), size.width - 4.15].enumerated() {
            let p = Point2D(x: x, y: housing.midY)
            if contrast {
                out.circle(.disk(p, 1.4), fill: F.ivory)
            } else {
                out.circle(.disk(p, 1.75), fill: F.rivetShadow)
                out.circle(.disk(p, 1.35), fill: HistoryMovement.blued, gradient: F.lit(HistoryMovement.blued, 0.55))
                let slot: Float = idx == 0 ? 0.55 : 2.35
                out.line(from: .polar(p, 0.9, slot), to: .polar(p, 0.9, slot + .pi), color: F.rivetShadow, width: 0.55, glow: 0)
            }
        }

        // Vertical brass-trimmed cast-iron mullions separating the three recessed sole-plate latch wells.
        for x in mullionCenters {
            let rib = Rect2D(x: x - 1.35, y: housing.y + 0.9, width: 2.7, height: housing.height - 1.8)
            out.roundedRect(rib, fill: F.rivetShadow, cornerRadius: 0.5)
            out.roundedRect(Rect2D(x: x - 0.85, y: rib.y + 0.3, width: 1.7, height: rib.height - 0.6),
                            fill: contrast ? F.ivory.opacity(0.75) : F.castIron, cornerRadius: 0.3)
            if !contrast {
                out.line(from: Point2D(x: x, y: rib.y + 1.0), to: Point2D(x: x, y: rib.maxY - 1.0),
                         color: F.brass.opacity(0.72), width: 0.6, glow: 0)
                for py in [rib.y + 1.4, rib.maxY - 1.4] {
                    out.circle(.disk(Point2D(x: x, y: py), 0.65), fill: F.brassBright.opacity(0.8))
                }
            }
        }
    }

    /// Central bronze shaft pass-through bearing collar drawn inside the sole-plate housing BEHIND the keys
    /// when a B2 tile bay is active. Every primitive and cap stays strictly inside `y in [0.05, 6.80]` (upper collar)
    /// or `y in [20.95, 22.45]` (lower exit collar) — zero overlap with AGENT `[78, 146] x [7.25, 20.75]` and zero overflow past `22.5`.
    static func drawBayPassThroughCollar(_ out: inout PrimitiveEmitter, size: Size2D, contrast: Bool) {
        let cx = size.width / 2
        // Upper bronze guide bushing above the sole-plate key well (`y in [0.05, 6.45]`).
        let upperBushing = Rect2D(x: cx - 10.5, y: 0.5, width: 21.0, height: 5.5)
        out.chamferRect(upperBushing.expanded(0.45), cut: 1.2, fill: F.rivetShadow)
        out.chamferRect(upperBushing, cut: 1.0, fill: contrast ? F.rivetShadow : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.75,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.3, 0.45))
        // Twin guide-rail sleeves (`width 2.0`, cap `r = 1.0`) & central bronze shaft journal (`width 3.4`, cap `r = 1.7`)
        // shortened by their end-cap radii so full stroke bounds stay strictly within `[0.10, 6.80]`.
        for dx: Float in [-5.5, 5.5] {
            out.line(from: Point2D(x: cx + dx, y: 1.1), to: Point2D(x: cx + dx, y: 5.8),
                     color: contrast ? F.ivory : F.brassDark, width: 2.0, glow: 0)
        }
        out.line(from: Point2D(x: cx, y: 1.8), to: Point2D(x: cx, y: 5.1), color: F.rivetShadow, width: 3.4, glow: 0)
        out.line(from: Point2D(x: cx, y: 1.8), to: Point2D(x: cx, y: 5.1), color: contrast ? F.ivory : F.brassBright, width: 1.8, glow: 0)
        if !contrast {
            for rx: Float in [cx - 8.2, cx + 8.2] {
                F.rivet(&out, at: Point2D(x: rx, y: upperBushing.midY), radius: 0.85, cap: F.copper)
            }
        }
        // Lower exit bushing strictly inside the `1.75 pt` bottom rim (`y in [20.95, 22.45]`, zero overlap with AGENT `20.75` or rail bottom `22.5`).
        let lowerBushing = Rect2D(x: cx - 9.0, y: 21.20, width: 18.0, height: 1.00)
        out.roundedRect(lowerBushing.expanded(0.25), fill: F.rivetShadow, cornerRadius: 0.5)
        out.roundedRect(lowerBushing, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.35,
                        gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))
        // Rectangular brass journal tongue (`[21.00, 22.40]`, no round-cap overflow!).
        out.roundedRect(Rect2D(x: cx - 1.2, y: 21.00, width: 2.4, height: 1.40), fill: F.rivetShadow, cornerRadius: 0.3)
        out.roundedRect(Rect2D(x: cx - 0.65, y: 21.15, width: 1.3, height: 1.15), fill: contrast ? F.rivetShadow : F.amber, cornerRadius: 0.2)
    }

    private static func drawLug(_ out: inout PrimitiveEmitter, x: Float, topY: Float, bottomY: Float, width: Float, rivetY: Float, contrast: Bool) {
        let lug = Rect2D(x: x - width / 2, y: topY, width: width, height: bottomY - topY)
        out.roundedRect(lug.expanded(0.6), fill: F.rivetShadow, cornerRadius: 1.1)
        out.roundedRect(lug, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.8,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.65,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.3, 0.45))
        if !contrast {
            out.line(from: Point2D(x: x, y: topY + 0.6), to: Point2D(x: x, y: bottomY - 0.5),
                     color: F.brass.opacity(0.62), width: 0.7, glow: 0)
            F.rivet(&out, at: Point2D(x: x, y: rivetY), radius: 1.0, cap: F.brass)
        }
    }
}

// MARK: - The open plinth

struct HistoryPlinthView: SwiftalView, HistoryPlinthDrawing {
    let panel: SwiftalPanelState
    let state: HistoryPlinthState
    let actions: SwiftalPanelActions
    let processes: SwiftalProcessController
    let collaboration: CollaborationPresentation

    var size: Size2D { Size2D(width: HistoryPlinth.width(in: panel.size.width), height: HistoryPlinth.stageHeight) }

    var body: some SwiftalView {
        // Read the signal here, so that a choice in the tree draws the plinth again.
        let process = processes.state.value, size = size
        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true
        return L10n.withLocale(panel.language.rawValue) {
            Viewport3D(id: "history.plinth", camera: camera, depthBuffer: .automatic) {
                ZStack(alignment: .topLeading) {
                    leaf(HistoryPlinth.body, HistoryPlinth.bodyPose(open: true)) {
                        content(process).padding(EdgeInsets(top: HistoryPlinth.bodyTop))
                    }
                    leaf(HistoryPlinth.head, HistoryPlinth.headPose(open: true)) { header(process) }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }
    }

    private func leaf(_ id: String, _ pose: Transform3D, @Swiftal.ViewBuilder _ content: () -> some SwiftalView) -> AnySwiftalView {
        AnySwiftalView(Surface3D(id: still ? "history.height." + id.dropFirst("history.".count) : id, transform: pose) {
            ZStack(alignment: .topLeading) { content() }.frame(width: size.width, height: size.height, alignment: .topLeading)
        }.frame(width: size.width, height: size.height))
    }

    private func content(_ process: SwiftalProcessPanelState) -> AnySwiftalView {
        switch state.screen {
        case .trace where process.tab == .orphan:
            AnySwiftalView(HistoryLeftoverView(panel: panel, process: process, controller: processes, terminate: actions.onTerminateOrphan))
        case .trace:
            AnySwiftalView(HistoryScalesView(panel: panel, process: process, controller: processes, jumpToAgent: actions.onJumpToAgent))
        case .agents:
            AnySwiftalView(HistoryClutchView(panel: panel, actions: actions, collaboration: collaboration, page: process.page) { [processes] in
                processes.update(focus: "history.page") { $0.page += 1 }
            })
        case .alerts:
            AnySwiftalView(HistoryStopBarView(panel: panel, process: process, controller: processes, trace: actions.onTraceProcess))
        }
    }

    private func header(_ process: SwiftalProcessPanelState) -> AnySwiftalView {
        let width = size.width, y = HistoryPlinth.hinge, metrics = state.screen != .agents, contrast = contrast, lowPower = lowPower, title = state.screen.title
        let leftovers = state.screen == .trace, count = panel.data.screen.orphans?.matched ?? 0, showsLeftovers = process.tab == .orphan
        let keyY = y + 5.5, keyHeight: Float = 15, stow: Float = 50, stowX = width - 11 - stow, metricX: Float = 12, leftX = metricX + 3 * 31 + 5
        let collab = collaboration
        let collabCtx = CollaborationDrawContext(
            contrast: contrast, lowPower: lowPower, reduceMotion: panel.theme.options.reduceMotion, still: collab.isStatic
        )
        let note = state.screen == .agents ? collab.summary.primaryHeaderLine() : nil
        let activeKeyIndex = Float(HistoryPlinthScreen.allCases.firstIndex(of: state.screen) ?? 0)
        let activeKeyOffset = (activeKeyIndex - 1) * (HistoryPlinth.keyWidth + HistoryPlinth.keySpacing)
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                // Angled cast-iron shoulder gusset struts visually bridging the 224 pt sole bridge out to the carriage shoulders.
                let leftOuter = width / 2 - 106, rightOuter = width / 2 + 106
                for (topX, botX) in [(leftOuter, Float(16)), (rightOuter, width - 16)] {
                    let a = Point2D(x: topX, y: 0.5), b = Point2D(x: botX, y: y + 4.5)
                    out.line(from: a, to: b, color: F.rivetShadow, width: 5.2, glow: 0)
                    out.line(from: a, to: b, color: contrast ? F.ivory : F.castIron, width: 3.4, glow: 0)
                    if !contrast {
                        out.line(from: a, to: b, color: F.brass.opacity(0.75), width: 1.0, glow: 0)
                    }
                }
                // Twin vertical rack-and-pinion dovetail guide columns coupling the sole bridge straight into the carriage.
                for x in [width / 2 - 90, width / 2 + 90] {
                    F.hingeStrap(&out, x: x, topY: 0, bottomY: y + 6.0, pivotY: y + 0.4, width: 6.4, contrast: contrast)
                }
                // Mechanical coupling receiver aligned beneath the depressed sole-plate pull-latch.
                let latchX = width / 2 + activeKeyOffset
                let latch = Rect2D(x: latchX - 13, y: 0, width: 26, height: y + 3.4)
                out.roundedRect(latch.expanded(0.45), fill: F.rivetShadow, cornerRadius: 0.9)
                out.roundedRect(latch, fill: contrast ? F.ivory : F.castIron, cornerRadius: 0.6,
                                border: contrast ? F.ivory : F.amberWarm, borderWidth: 0.75)
                if !contrast {
                    out.line(from: Point2D(x: latch.x + 2, y: latch.y + 1.2), to: Point2D(x: latch.maxX - 2, y: latch.y + 1.2),
                             color: F.amber.opacity(0.85), width: 0.85, glow: 0)
                }
                // Monolithic carriage upper manifold rail: extends flush down across `seam` into the body cheeks (no floating gap!).
                let railRect = Rect2D(x: 1, y: y, width: width - 2, height: HistoryPlinth.headHeight + HistoryPlinth.seam)
                if !contrast && !lowPower {
                    F.cast(&out, railRect, cornerRadius: 4, height: 2.2, 0.65)
                }
                out.chamferRect(railRect.expanded(0.75), cut: 4.2, fill: F.rivetShadow)
                out.chamferRect(railRect, cut: 3.8, fill: contrast ? F.rivetShadow : F.castIron,
                                border: contrast ? F.ivory : F.brassDark, borderWidth: contrast ? 1.1 : 0.85,
                                gradient: contrast ? nil : F.lit(F.castIron, 0.30, 0.50))
                let innerRail = Rect2D(x: 2.4, y: y + 1.4, width: width - 4.8, height: HistoryPlinth.headHeight - 1.6)
                out.chamferRect(innerRail, cut: 2.4, fill: F.sootCharcoal,
                                border: contrast ? F.ivory : F.brass, borderWidth: 0.95)
                if !contrast {
                    out.line(from: Point2D(x: 5, y: y + 0.55), to: Point2D(x: width - 5, y: y + 0.55),
                             color: F.brassBright.opacity(0.62), width: 0.75, glow: 0)
                    // Machined interior brass crossbar molding unifying header manifold & body chamber seamlessly.
                    out.line(from: Point2D(x: 3.5, y: y + HistoryPlinth.headHeight + 0.6), to: Point2D(x: width - 3.5, y: y + HistoryPlinth.headHeight + 0.6),
                             color: F.brass, width: 1.1, glow: 0)
                    // Upper blued-steel corner screws inside the cast-iron manifold rail.
                    F.screw(&out, at: Point2D(x: 5.6, y: y + 4.8), slot: 0.48)
                    F.screw(&out, at: Point2D(x: width - 5.6, y: y + 4.8), slot: 2.18)
                } else {
                    out.circle(.disk(Point2D(x: 5.6, y: y + 4.8), 1.3), fill: F.ivory)
                    out.circle(.disk(Point2D(x: width - 5.6, y: y + 4.8), 1.3), fill: F.ivory)
                }
                // Flush left & right interlocking brass cheek tie-plates spanning across the seam into the body walls.
                for sx: Float in [1.4, width - 5.6] {
                    let tie = Rect2D(x: sx, y: y + HistoryPlinth.headHeight - 3.0, width: 4.2, height: 5.2)
                    out.roundedRect(tie.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.7)
                    out.roundedRect(tie, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.5,
                                    gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.45))
                    if !contrast { F.rivet(&out, at: Point2D(x: tie.midX, y: tie.midY), radius: 0.7, cap: F.rivetShadow) }
                }
                // Unified 3-detent brass gear-shift gate housing surrounding CPU / MEM / DISK.
                if metrics {
                    let gate = Rect2D(x: metricX - 1.8, y: keyY - 1.6, width: 3 * 31 + 2.6, height: keyHeight + 3.2)
                    out.chamferRect(gate.expanded(0.45), cut: 2.4, fill: F.rivetShadow)
                    out.chamferRect(gate, cut: 2.0, fill: F.rivetShadow,
                                    border: contrast ? F.ivory : F.brassDark, borderWidth: 0.75)
                    for idx in 0..<3 {
                        let notchX = metricX + Float(idx) * 31 + 15
                        let active = OriginMetric.allCases[idx] == process.metric
                        out.circle(.disk(Point2D(x: notchX, y: gate.y + 0.6), active ? 1.15 : 0.8),
                                   fill: active ? (contrast ? F.ivory : F.verdigrisBright) : F.brassDark)
                    }
                }
                // Recessed drop-tray release lever housing around the leftovers toggle on PROC.
                if leftovers {
                    let tray = Rect2D(x: leftX - 1.6, y: keyY - 1.4, width: 78 + 3.2, height: keyHeight + 2.8)
                    let trayBorder = contrast ? F.ivory.opacity(0.7) : (showsLeftovers ? F.verdigris : (count > 0 ? F.rustRed : F.brassDark))
                    out.chamferRect(tray, cut: 2.0, fill: F.rivetShadow, border: trayBorder, borderWidth: 0.7)
                }
                // Flush right-cheek brass spring-release housing framing the retract latch (`수납`).
                let catchWell = Rect2D(x: stowX - 1.8, y: keyY - 1.4, width: stow + 3.4, height: keyHeight + 2.8)
                out.chamferRect(catchWell, cut: 2.0, fill: F.rivetShadow,
                                border: contrast ? F.ivory : F.copper, borderWidth: 0.7)

                // On AGENT, mount the upper worm-drive crown bevel-gear box at x=15 driving straight down into the
                // vertical worm shaft below, plus a riveted engraved brass session status plaque (eliminating empty header void!).
                if let note {
                    let crownBox = Rect2D(x: 9.2, y: y + 4.2, width: 11.6, height: HistoryPlinth.headHeight - 4.0)
                    out.chamferRect(crownBox.expanded(0.45), cut: 1.6, fill: F.rivetShadow)
                    out.chamferRect(crownBox, cut: 1.4, fill: contrast ? F.rivetShadow : F.castIron,
                                    border: contrast ? F.ivory : F.brass, borderWidth: 0.75,
                                    gradient: contrast ? nil : F.lit(F.castIron, 0.3, 0.45))
                    // Crown bevel gear wheel driving the worm shaft downward through the divider bar.
                    let gc = Point2D(x: 15.0, y: y + 13.5)
                    out.circle(.disk(gc, 4.4), fill: F.rivetShadow)
                    out.circle(.disk(gc, 3.6), fill: contrast ? F.ivory : F.brass, ringWidth: 1.1)
                    out.line(from: Point2D(x: 15.0, y: gc.y + 2.6), to: Point2D(x: 15.0, y: y + HistoryPlinth.headHeight + HistoryPlinth.seam + 1.8),
                             color: contrast ? F.ivory : F.brassBright, width: 2.4, glow: 0)
                    if !contrast { F.jewel(&out, at: gc, radius: 1.1) }

                    // Engraved dark-bronze session counter plaque mounted right beside the worm crown, with a recessed
                    // horological MCP link detent gauge on its right cheek.
                    let plaque = Rect2D(x: 24.5, y: y + 5.6, width: stowX - 31.5, height: 15.0)
                    out.chamferRect(plaque.expanded(0.45), cut: 2.0, fill: F.rivetShadow)
                    out.chamferRect(plaque, cut: 1.6, fill: F.rivetShadow,
                                    border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
                    let gaugeRect = Rect2D(x: plaque.maxX - 27.5, y: plaque.y + 2.4, width: 24.0, height: plaque.height - 4.8)
                    out.plinthText(note, Rect2D(x: plaque.x + 5, y: plaque.y + 1.0, width: max(40, plaque.width - 36), height: plaque.height - 2),
                                   size: 8, F.parchment)
                    collab.status.drawChamberBadge(&out, gaugeRect, collabCtx)
                }
            }
            if state.screen == .agents, let motion = collab.motion {
                let plaque = Rect2D(x: 24.5, y: y + 5.6, width: stowX - 31.5, height: 15.0)
                let gaugeRect = Rect2D(x: plaque.maxX - 27.5, y: plaque.y + 2.4, width: 24.0, height: plaque.height - 4.8)
                motion.overlayLayers(slot: .chamber, size: size, frame: gaugeRect)
            }
            place(Canvas(size: Size2D(width: 60, height: 12)) { _, _ in }.frame(width: 60, height: 12)
                .accessibility(identifier: HistoryPlinth.markerID(state), label: title, role: .header), 9, y + 7)
            if metrics {
                OriginMetric.allCases.enumerated().map { index, metric in
                    place(HistoryKey(id: "process.sort." + metric.rawValue, title: metric.tag, size: Size2D(width: 30, height: keyHeight),
                                     metal: metric == process.metric ? F.verdigrisBright : F.brass, down: metric == process.metric, contrast: contrast,
                                     focused: panel.focusedID == "process.sort." + metric.rawValue,
                                     label: L10n.text(state.screen == .alerts ? "alerts.metric" : "process.sort") + ", " + metric.label,
                                     help: state.screen == .alerts ? L10n.text("alerts.metricHelp") : nil, role: .radioButton,
                                     adjust: { select(process.metric, $0) }) { processes.update(focus: "process.sort." + metric.rawValue) { $0.metric = metric } },
                          metricX + Float(index) * 31, keyY)
                }
            }
            if leftovers {
                place(HistoryKey(id: "history.leftovers", title: L10n.text("plinth.leftovers", count), size: Size2D(width: 78, height: keyHeight),
                                 metal: showsLeftovers ? F.verdigrisBright : count > 0 ? F.rustBright : F.brass, down: showsLeftovers, contrast: contrast,
                                 focused: panel.focusedID == "history.leftovers",
                                 label: L10n.text("orphan.count", count), help: L10n.text("orphan.title"), role: .checkBox) {
                    processes.update(focus: "history.leftovers") { ($0.tab, $0.page) = ($0.tab == .orphan ? .trace : .orphan, 0) }
                }, leftX, keyY)
            }
            place(HistoryKey(id: "history.plinth.close", title: L10n.text("bay.stow"), size: Size2D(width: stow, height: keyHeight), metal: F.copper,
                             contrast: contrast, focused: panel.focusedID == "history.plinth.close", label: L10n.text("plinth.stowLabel"), help: "Esc", action: actions.onClosePlinth), stowX, keyY)
        })
    }

    private func select(_ metric: OriginMetric, _ delta: Int) {
        let all = OriginMetric.allCases, index = (all.firstIndex(of: metric) ?? 0) + delta
        guard all.indices.contains(index) else { return }
        processes.update(focus: "process.sort." + all[index].rawValue) { $0.metric = all[index] }
    }
}

// MARK: - Drawing shared by the screens

/// A leaf of the plinth, or what lies on it. `size` is the size of its pictures.
protocol HistoryPlinthDrawing {
    var panel: SwiftalPanelState { get }
    var size: Size2D { get }
}

/// What lies on the body of the plinth.
protocol HistoryPlinthBody: HistoryPlinthDrawing {}

extension HistoryPlinthBody {
    var size: Size2D { Size2D(width: HistoryPlinth.width(in: panel.size.width), height: HistoryPlinth.bodyHeight) }

    /// Rear-wheel dark bronze hub annulus color (verified >= 5.3:1 against rustBright so unmatched errors over hubs pass WCAG AA).
    static var rearHubColor: ColorRGBA { F.mix(F.brassDark, F.sootCharcoal, 0.78) }

    /// The heavy cast-iron & oxidized-brass chamber frame and recessed clockwork wheels behind it.
    func chassis(_ wheels: [HistoryCaliber.Wheel]) -> AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower, trains = panel.trains, hubColor = Self.rearHubColor
        return picture { out in
            F.chamberChassis(&out, Rect2D(x: 1, y: 0, width: size.width - 2, height: size.height),
                             cut: 5, contrast: contrast, lowPower: lowPower, screws: true, sideLugs: true)
            // Flush interlocking side cheek ears & dovetail rail pins coupling seamlessly into the header manifold above.
            for x in [size.width / 2 - 90, size.width / 2 + 90] {
                let ear = Rect2D(x: x - 3.6, y: 0.2, width: 7.2, height: 3.4)
                out.roundedRect(ear.expanded(0.4), fill: F.rivetShadow, cornerRadius: 0.7)
                out.roundedRect(ear, fill: contrast ? F.ivory : F.castIron, cornerRadius: 0.5,
                                border: contrast ? F.ivory : F.brass, borderWidth: 0.65)
                if !contrast { F.rivet(&out, at: Point2D(x: x, y: 1.9), radius: 0.8, cap: F.brassBright) }
            }
            guard !contrast else { return }
            let shadows = !lowPower
            // Recessed structural iron bridge struts spanning behind the background clockwork wheels.
            if wheels.count >= 2 {
                for pair in zip(wheels, wheels.dropFirst()) {
                    out.line(from: pair.0.center, to: pair.1.center, color: F.rivetShadow, width: 5.5, glow: 0)
                    out.line(from: pair.0.center, to: pair.1.center, color: F.mix(F.castIron, F.sootCharcoal, 0.62), width: 3.4, glow: 0)
                }
            }
            for wheel in wheels {
                F.wheel(&out, wheel, rotor: trains.rotor(.rear, teeth: wheel.teeth, forward: wheel.forward),
                        blurred: false, gloss: 0, shadows: shadows)
                // Darkened bronze hub stud maintaining >= 5.3:1 WCAG contrast against rustBright foreground text.
                out.circle(.disk(wheel.center, 2.8), fill: F.rivetShadow)
                out.circle(.disk(wheel.center, 1.9), fill: hubColor)
                out.circle(.disk(wheel.center, 0.85), fill: F.rivetShadow)
            }
        }
    }
}

extension HistoryPlinthDrawing {
    var still: Bool { panel.theme.options.still }
    var contrast: Bool { panel.theme.options.increaseContrast }
    var lowPower: Bool { panel.theme.options.lowPower }

    static func rearWheel(_ x: Float, _ y: Float, _ r: Float, _ metal: ColorRGBA, forward: Bool = true) -> HistoryCaliber.Wheel {
        HistoryCaliber.Wheel(x: x, y: y, r: r, color: HistoryFoundry.mix(metal, HistoryFoundry.sootCharcoal, 0.82), forward: forward, spokes: 5)
    }

    func place(_ view: some SwiftalView, _ x: Float, _ y: Float) -> AnySwiftalView {
        AnySwiftalView(view.padding(EdgeInsets(top: y, leading: x)))
    }

    func picture(_ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        let size = size
        return AnySwiftalView(Canvas(size: size) { f, out in
            var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            draw(&local)
            out.emitTranslated(local, dx: f.x, dy: f.y)
        }.frame(width: size.width, height: size.height))
    }

    /// A part that glides to a new place when its reading changes (`HistoryGlideDrive`).
    func part(_ id: String, x: Float = 0, y: Float = 0, turn: Float = 0, widen: Float = 1, about pivot: Point2D = Point2D(x: 0, y: 0),
              _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        AnySwiftalView(Surface3D(id: (still ? "history.part." : HistoryGlideDrive.prefix) + id,
                                 transform: Transform3D(translation: SIMD3(x, y, 0), rotationEuler: SIMD3(0, 0, turn), scale: SIMD3(widen, 1, 1),
                                                        anchor: SIMD3(pivot.x / size.width, pivot.y / size.height, 0))) { picture(draw) }
            .frame(width: size.width, height: size.height))
    }

    /// Words for a part that has no control.
    func spoken(_ id: String, _ label: String, _ box: Rect2D, help: String? = nil) -> AnySwiftalView {
        place(Canvas(size: Size2D(width: box.width, height: box.height)) { _, _ in }.frame(width: box.width, height: box.height)
            .accessibility(identifier: id, label: label, help: help, role: .staticText), box.x, box.y)
    }
}

extension PrimitiveEmitter {
    /// One line. It gets smaller before it is cut.
    mutating func plinthText(_ text: String, _ box: Rect2D, size: Float = 7.5, least: Float = 6, _ ink: ColorRGBA, alignment: TextAlignment = .leading,
                             bold: Bool = false) {
        var font = HistoryFoundry.labelFont(size, weight: bold ? .bold : .semibold)
        while font.size > least, CoreTextMeasurer.shared.measure(text, font: font).width > box.width { font.size -= 0.25 }
        emit(TextRun(text: HistoryProcessBayMechanisms.fitText(text, font: font, maxWidth: box.width), frame: box, font: font, color: ink,
                     alignment: alignment, lineLimit: 1))
    }

    /// The first of the texts that has room, or the last one.
    static func plinthFit(_ texts: [String], _ width: Float, least: Float = 6) -> String {
        texts.first { CoreTextMeasurer.shared.measure($0, font: HistoryFoundry.labelFont(least)).width <= width } ?? texts.last ?? ""
    }

    /// Riveted dark-metal DEM foundry nameplate plaque (zero flat pastel sticker pills, >= 5.9:1 WCAG contrast).
    mutating func plinthPlate(_ text: String, _ box: Rect2D, alignment: TextAlignment = .leading, metal: ColorRGBA, contrast: Bool, lowPower: Bool = false) {
        var font = HistoryFoundry.displayFont(8)
        let fitted = HistoryProcessBayMechanisms.fitText(text, font: HistoryFoundry.displayFont(6), maxWidth: box.width - 4.2)
        while font.size > 6, CoreTextMeasurer.shared.measure(fitted, font: font).width > box.width - 4.2 { font.size -= 0.5 }
        let measured = CoreTextMeasurer.shared.measure(fitted, font: font).width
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
            emit(TextRun(text: fitted, frame: plate, font: font, color: HistoryFoundry.ivory, alignment: .center, lineLimit: 1))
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
        // Micro brass end-rivets when spare flange room exists without encroaching on the engraved text.
        if hasRivetRoom {
            for px: Float in [plate.x + 1.85, plate.maxX - 1.85] {
                circle(.disk(Point2D(x: px, y: plate.midY), 0.7), fill: HistoryFoundry.rivetShadow)
                circle(.disk(Point2D(x: px, y: plate.midY), 0.45), fill: tone.rim)
            }
        }
        let shadowFrame = Rect2D(x: plate.x + 0.25, y: plate.y + 0.45, width: plate.width, height: plate.height)
        emit(TextRun(text: fitted, frame: shadowFrame, font: font, color: HistoryFoundry.rivetShadow.opacity(0.9), alignment: .center, lineLimit: 1))
        emit(TextRun(text: fitted, frame: plate, font: font, color: tone.ink, alignment: .center, lineLimit: 1))
    }

    /// Recessed dark mechanical odometer drum window matching the upper DEM board's `#1a1714` registers.
    mutating func plinthCounter(_ text: String, _ box: Rect2D, _ ink: ColorRGBA = HistoryFoundry.ivory, alignment: TextAlignment = .leading, fills: Bool = false, contrast: Bool) {
        var font = HistoryFoundry.instrumentFont(7)
        while font.size > 5.5, CoreTextMeasurer.shared.measure(text, font: font).width > box.width - 3 { font.size -= 0.25 }
        let shown = HistoryProcessBayMechanisms.fitText(text, font: font, maxWidth: box.width - 3)
        let measured = CoreTextMeasurer.shared.measure(shown, font: font).width, width = fills ? box.width : min(box.width, measured + 4)
        let window = Rect2D(x: alignment == .leading ? box.x : alignment == .center ? box.midX - width / 2 : box.maxX - width, y: box.y, width: width, height: box.height)
        // Heavy dark ink contour + oxidized brass bezel framing the recessed drum cutout.
        roundedRect(window.expanded(1.0), fill: HistoryFoundry.rivetShadow, cornerRadius: 1.8)
        roundedRect(window.expanded(0.55), fill: contrast ? HistoryFoundry.ivory : HistoryFoundry.brass, cornerRadius: 1.4,
                    gradient: contrast ? nil : HistoryFoundry.lit(HistoryFoundry.brass, 0.25, 0.45))
        roundedRect(window, fill: HistoryFoundry.rivetShadow, cornerRadius: 0.9)
        if !contrast {
            // Subtle curved-drum top & bottom inner bevel shadows simulating mechanical number wheels.
            roundedRect(Rect2D(x: window.x + 0.3, y: window.y + 0.2, width: window.width - 0.6, height: 1.4),
                        fill: ColorRGBA.black.opacity(0.65), cornerRadius: 0.5)
            roundedRect(Rect2D(x: window.x + 0.3, y: window.maxY - 1.5, width: window.width - 0.6, height: 1.3),
                        fill: ColorRGBA.black.opacity(0.55), cornerRadius: 0.5)
        }
        let left = window.midX - measured / 2, cell = measured / Float(max(1, shown.count))
        for (index, figure) in shown.enumerated().dropFirst() where figure.isNumber {
            let x = left + cell * Float(index)
            line(from: Point2D(x: x, y: window.y + 0.8), to: Point2D(x: x, y: window.maxY - 0.8),
                 color: HistoryFoundry.brassDark.opacity(0.48), width: 0.45, glow: 0)
        }
        emit(TextRun(text: shown, frame: Rect2D(x: left, y: window.y, width: measured + 0.2, height: window.height), font: font, color: ink, lineLimit: 1))
    }

    /// A recessed cast-iron trough framed in oxidized brass and dark ink.
    mutating func plinthWell(_ box: Rect2D, contrast: Bool) {
        roundedRect(box.expanded(0.65), fill: HistoryFoundry.rivetShadow, cornerRadius: 2.8)
        roundedRect(box, fill: HistoryFoundry.rivetShadow, cornerRadius: 2.2,
                    border: contrast ? HistoryFoundry.ivory : HistoryFoundry.brassDark, borderWidth: 0.85,
                    gradient: contrast ? nil : HistoryFoundry.hollow(HistoryFoundry.sootCharcoal, 0.28))
        if !contrast {
            line(from: Point2D(x: box.x + 2.2, y: box.y + 0.7), to: Point2D(x: box.maxX - 2.2, y: box.y + 0.7),
                 color: ColorRGBA.black.opacity(0.75), width: 0.7, glow: 0)
            line(from: Point2D(x: box.x + 2.2, y: box.maxY - 0.45), to: Point2D(x: box.maxX - 2.2, y: box.maxY - 0.45),
                 color: HistoryFoundry.brass.opacity(0.38), width: 0.5, glow: 0)
        }
    }
}
