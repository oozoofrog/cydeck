import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The screens of the DEM theme besides its board. Three keys under the board open them.
enum HistoryPlinthScreen: String, CaseIterable, Sendable {
    case trace, agents, alerts

    /// The status menu uses the same names.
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
    /// The rail of the keys, in the coordinates of the board.
    static let railTop: Float = 246, railHeight: Float = 15
    static let keyWidth: Float = 72, railWidth: Float = 3 * keyWidth + 8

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

/// A cast key. A key that is down stays in its frame.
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
    /// A small red flag on the upper edge.
    var flag = false
    var adjust: (@Sendable (Int) -> Void)?
    let action: @Sendable () -> Void

    var body: some SwiftalView {
        let (id, title, size, metal, down, enabled, contrast, flag, focused) = (id, title, size, metal, down, enabled, contrast, flag, focused)
        return Canvas(size: size) { f, out in
            var key = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            Self.draw(&key, title, size, metal: metal, down: down, enabled: enabled, contrast: contrast, flag: flag)
            if focused {
                key.chamferRect(Rect2D(x: 0.6, y: 0.6, width: size.width - 1.2, height: size.height - 1.2), cut: 2.4, fill: .clear, border: F.verdigrisBright, borderWidth: 1.4)
            }
            out.emitTranslated(key, dx: f.x, dy: f.y)
        }
        .frame(width: size.width, height: size.height)
        .onTap { if enabled { action() } }
        .focusable(id: id, action: { if enabled { action() } }, onAdjust: adjust)
        .cursor(enabled ? .pointingHand : .arrow)
        .accessibility(identifier: id, label: label ?? title, help: help, role: role, isSelected: down, isEnabled: enabled)
    }

    private static func draw(_ out: inout PrimitiveEmitter, _ title: String, _ size: Size2D, metal: ColorRGBA, down: Bool, enabled: Bool,
                             contrast: Bool, flag: Bool) {
        let frame = Rect2D(x: 0.6, y: 0.6, width: size.width - 1.2, height: size.height - 1.2)
        let face = frame.expanded(down ? -1.7 : -1.2)
        out.chamferRect(frame, cut: 2.4, fill: F.rivetShadow, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
        if contrast {
            out.chamferRect(face, cut: 1.6, fill: down ? F.ivory : F.rivetShadow)
        } else {
            let color = enabled ? metal : F.mix(F.castIron, F.brass, 0.18)
            out.chamferRect(face, cut: 1.6, fill: color, gradient: down ? F.lit(color, 0.02, 0.22) : F.lit(color, 0.34, 0.06))
            if !down {
                out.line(from: Point2D(x: face.x + 2, y: face.y + 0.4), to: Point2D(x: face.maxX - 2, y: face.y + 0.4),
                         color: F.mix(color, F.ivory, 0.6), width: 0.5, glow: 0)
            }
        }
        let ink = contrast ? (down ? F.rivetShadow : F.ivory) : enabled ? F.rivetShadow : F.parchment
        out.plinthText(title, Rect2D(x: face.x + 1.5, y: face.y, width: face.width - 3, height: face.height), size: 8, ink, alignment: .center, bold: true)
        if flag {
            let foot = Point2D(x: size.width - 7, y: 3)
            out.line(from: foot, to: Point2D(x: foot.x, y: foot.y - 2.6), color: F.brassBright, width: 0.9, glow: 0)
            out.chamferRect(Rect2D(x: foot.x, y: 0, width: 5.6, height: 4), cut: 0.8, fill: F.rustBright, border: F.rivetShadow, borderWidth: 0.4)
        }
    }
}

/// A slide switch. The block stands at `I` when it is on.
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
            let slot = Rect2D(x: f.x + 0.6, y: f.y + 0.6, width: f.width - 1.2, height: f.height - 1.2)
            out.chamferRect(slot, cut: 2.4, fill: F.rivetShadow, border: focused ? F.verdigrisBright : contrast ? F.ivory : F.brassDark,
                            borderWidth: focused ? 1.4 : 0.7)
            let half = slot.width / 2
            for (mark, shown, x) in [("O", !on, slot.x), ("I", on, slot.x + half)] {
                if shown {
                    let color = on ? F.verdigrisBright : F.copper
                    out.chamferRect(Rect2D(x: x + 1.2, y: slot.y + 1.2, width: half - 2.4, height: slot.height - 2.4), cut: 1.4, fill: contrast ? F.ivory : color,
                                    gradient: contrast ? nil : F.lit(color, 0.36, 0.08))
                }
                out.emit(TextRun(text: mark, frame: Rect2D(x: x, y: slot.y, width: half, height: slot.height), font: F.instrumentFont(7),
                                 color: shown ? F.rivetShadow : F.parchment, alignment: .center, lineLimit: 1))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .onTap { if enabled { action() } }
        .focusable(id: id, action: { if enabled { action() } })
        .cursor(enabled ? .pointingHand : .arrow)
        .accessibility(identifier: id, label: label, role: .checkBox, isSelected: on, isEnabled: enabled)
    }
}

/// The keys that hang under the board. They stay there while a screen or a process bay is open.
struct HistoryKeyRail: SwiftalView {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let onSelect: @Sendable (HistoryPlinthScreen) -> Void

    var body: some SwiftalView {
        let size = Size2D(width: HistoryPlinth.railWidth, height: HistoryPlinth.railHeight), stands = panel.assembly?.stands ?? true
        let contrast = panel.theme.options.increaseContrast, open = panel.historyPlinth.flatMap { $0.phase == .closing ? nil : $0.screen }
        var camera = PanelSpatial.nestedCamera(size, distance: PanelSpatial.distance(panelHeight: Float(S.panelHeight)))
        camera.orthographic = true
        return L10n.withLocale(panel.language.rawValue) {
            Viewport3D(id: "history.rail", camera: camera, depthBuffer: .automatic) {
                Surface3D(id: panel.assembly == nil ? "history.height.keys" : HistoryAssembly.keys, transform: HistoryAssembly.keysPose(stands: stands)) {
                    ZStack(alignment: .topLeading) {
                        Canvas(size: size) { f, out in
                            for x in [f.x + 26, f.maxX - 26] {
                                F.girder(&out, Point2D(x: x, y: f.y), Point2D(x: x, y: f.y + 3), width: 2.4)
                            }
                            out.chamferRect(Rect2D(x: f.x + 0.5, y: f.y + 1, width: f.width - 1, height: f.height - 1.4), cut: 2.8, fill: F.castIron,
                                            border: contrast ? F.ivory : F.brass, borderWidth: 0.8, gradient: contrast ? nil : F.lit(F.castIron, 0.25))
                        }.frame(width: size.width, height: size.height)
                        HStack(spacing: 1) {
                            HistoryPlinthScreen.allCases.map { screen in
                                let flag = screen.wantsAttention(panel.data, process)
                                return HistoryKey(id: "history.key." + screen.rawValue, title: screen.title,
                                           size: Size2D(width: HistoryPlinth.keyWidth, height: size.height - 1), metal: open == screen ? F.verdigrisBright : F.brass,
                                           down: open == screen, contrast: contrast, focused: panel.focusedID == "history.key." + screen.rawValue,
                                           label: flag ? screen.title + ", " + L10n.text("fault.warn") : nil, help: L10n.text("plinth.keyHelp"),
                                           flag: flag) { onSelect(screen) }
                            }
                        }.padding(EdgeInsets(top: 1, leading: 3))
                    }.frame(width: size.width, height: size.height)
                }
            }.frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - The open plinth

struct HistoryPlinthView: SwiftalView, HistoryPlinthDrawing {
    let panel: SwiftalPanelState
    let state: HistoryPlinthState
    let actions: SwiftalPanelActions
    let processes: SwiftalProcessController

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
            AnySwiftalView(HistoryClutchView(panel: panel, actions: actions, page: process.page) { [processes] in
                processes.update(focus: "history.page") { $0.page += 1 }
            })
        case .alerts:
            AnySwiftalView(HistoryStopBarView(panel: panel, process: process, controller: processes, trace: actions.onTraceProcess))
        }
    }

    private func header(_ process: SwiftalProcessPanelState) -> AnySwiftalView {
        let width = size.width, y = HistoryPlinth.hinge, metrics = state.screen != .agents, contrast = contrast, title = state.screen.title
        let leftovers = state.screen == .trace, count = panel.data.screen.orphans?.matched ?? 0, showsLeftovers = process.tab == .orphan
        let keyY = y + 6, keyHeight: Float = 15, stow: Float = 50, stowX = width - 8 - stow, metricX: Float = 9, leftX = metricX + 3 * 31 + 5
        let note = state.screen == .agents ? (panel.data.screen.agents.isEmpty ? L10n.text("agent.idle") : L10n.text("agent.active", panel.data.screen.agents.count)) : nil
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                // The straps of the hinges come down from the rail of the keys.
                for x in [width / 2 - 90, width / 2 + 90] { F.girder(&out, Point2D(x: x, y: 0), Point2D(x: x, y: y + 4), width: 4) }
                F.rivetedPlate(&out, Rect2D(x: 1, y: y, width: width - 2, height: HistoryPlinth.headHeight), cut: 4, rim: contrast ? F.ivory : F.brass,
                               doubleHairline: false, rivets: false)
                if let note { out.plinthText(note, Rect2D(x: 11, y: y + 7, width: stowX - 18, height: 13), size: 8, F.parchment) }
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

    /// The cast frame of the body and the wheels of the movement behind it.
    func chassis(_ wheels: [HistoryCaliber.Wheel]) -> AnySwiftalView {
        let size = size, contrast = contrast, trains = panel.trains
        return picture { out in
            F.rivetedPlate(&out, Rect2D(x: 1, y: 0, width: size.width - 2, height: size.height), cut: 5, rim: contrast ? F.ivory : F.brass, rivetInset: 5)
            guard !contrast else { return }
            for wheel in wheels { F.wheel(&out, wheel, rotor: trains.rotor(.rear, teeth: wheel.teeth, forward: wheel.forward), blurred: false, gloss: 0) }
        }
    }
}

extension HistoryPlinthDrawing {
    var still: Bool { panel.theme.options.still }
    var contrast: Bool { panel.theme.options.increaseContrast }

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

    mutating func plinthPlate(_ text: String, _ box: Rect2D, alignment: TextAlignment = .leading, metal: ColorRGBA, contrast: Bool) {
        var font = HistoryFoundry.displayFont(6)
        let fitted = HistoryProcessBayMechanisms.fitText(text, font: font, maxWidth: box.width - 4.2)
        guard alignment == .trailing else { return HistoryFoundry.nameplate(&self, fitted, box, alignment: alignment, metal: metal, contrast: contrast) }
        // The plate is as wide as its name, so the middle of the plate stands half its width from the right edge.
        font.size = 8
        while font.size > 6, CoreTextMeasurer.shared.measure(fitted, font: font).width > box.width - 1.2 { font.size -= 0.5 }
        let width = min(box.width, CoreTextMeasurer.shared.measure(fitted, font: font).width + 4)
        HistoryFoundry.nameplate(&self, fitted, Rect2D(x: box.maxX - width, y: box.y, width: width, height: box.height), alignment: .leading, metal: metal, contrast: contrast)
    }

    /// Number wheels in one window. Each figure has its own wheel.
    mutating func plinthCounter(_ text: String, _ box: Rect2D, _ ink: ColorRGBA = HistoryFoundry.ivory, alignment: TextAlignment = .leading, fills: Bool = false, contrast: Bool) {
        var font = HistoryFoundry.instrumentFont(7)
        while font.size > 5.5, CoreTextMeasurer.shared.measure(text, font: font).width > box.width - 3 { font.size -= 0.25 }
        let shown = HistoryProcessBayMechanisms.fitText(text, font: font, maxWidth: box.width - 3)
        let measured = CoreTextMeasurer.shared.measure(shown, font: font).width, width = fills ? box.width : min(box.width, measured + 3)
        let window = Rect2D(x: alignment == .leading ? box.x : alignment == .center ? box.midX - width / 2 : box.maxX - width, y: box.y, width: width, height: box.height)
        roundedRect(window.expanded(0.6), fill: contrast ? HistoryFoundry.ivory : HistoryFoundry.brassDark, cornerRadius: 1.4)
        roundedRect(window, fill: HistoryFoundry.rivetShadow, cornerRadius: 1)
        let left = window.midX - measured / 2, cell = measured / Float(max(1, shown.count))
        for (index, figure) in shown.enumerated().dropFirst() where figure.isNumber {
            let x = left + cell * Float(index)
            line(from: Point2D(x: x, y: window.y + 0.8), to: Point2D(x: x, y: window.maxY - 0.8), color: HistoryFoundry.castIron, width: 0.4, glow: 0)
        }
        emit(TextRun(text: shown, frame: Rect2D(x: left, y: window.y, width: measured + 0.2, height: window.height), font: font, color: ink, lineLimit: 1))
    }

    /// A hollow in the plate with a brass edge.
    mutating func plinthWell(_ box: Rect2D, contrast: Bool) {
        roundedRect(box, fill: HistoryFoundry.rivetShadow, cornerRadius: 2.4, border: contrast ? HistoryFoundry.ivory : HistoryFoundry.brassDark, borderWidth: 0.7,
                    gradient: contrast ? nil : HistoryFoundry.hollow(HistoryFoundry.rivetShadow, 0.35))
    }
}
