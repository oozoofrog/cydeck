import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The one alert rule as a stop bar: each process pushes a rod along a scale, and a rod that reaches the bar trips the bell.
struct HistoryStopBar: Sendable {
    struct Rod: Sendable {
        let node: ProcessTree.Node
        /// In the unit of the threshold.
        let value: Double
        let isOver: Bool
    }

    static let rodLimit = 5

    let metric: OriginMetric
    let threshold: Double
    let armed: Bool
    /// The heaviest processes, each with its own reading, as the rule judges them.
    let rods: [Rod]
    /// All processes at or above the threshold.
    let over: Int
    var isRinging: Bool { armed && over > 0 }

    init(_ tree: ProcessTree?, _ process: SwiftalProcessPanelState) {
        let metric = process.metric, threshold = process.threshold, unit = metric == .cpu ? 1.0 : 1_048_576
        (self.metric, self.threshold, armed) = (metric, threshold, process.alerts)
        var heavy: [Rod] = [], over = 0
        for node in tree.map({ Array($0.nodes.values) }) ?? [] {
            guard let raw = node.own.value(metric), raw.isFinite, raw > 0 else { continue }
            let value = raw / unit
            if value >= threshold { over += 1 }
            if heavy.count == Self.rodLimit, let last = heavy.last, value < last.value { continue }
            heavy.append(Rod(node: node, value: value, isOver: value >= threshold))
            heavy.sort { ($0.value, $1.node.pid) > ($1.value, $0.node.pid) }
            heavy = Array(heavy.prefix(Self.rodLimit))
        }
        (rods, self.over) = (heavy, over)
    }

    /// Place on the scale, `0...1`. Equal steps are equal ratios.
    static func place(_ value: Double, _ metric: OriginMetric) -> Float {
        let range = ThresholdStepper.range(metric)
        guard value.isFinite, value > range.lowerBound else { return 0 }
        return Float(min(1, log(value / range.lowerBound) / log(range.upperBound / range.lowerBound)))
    }

    static func marks(_ metric: OriginMetric) -> [(value: Double, text: String)] {
        switch metric {
        case .cpu: [(5, "5"), (25, "25"), (100, "100"), (400, "400"), (1600, "1600%")]
        case .memory: [(256, "256M"), (1024, "1G"), (4096, "4G"), (16384, "16G"), (65536, "64G")]
        case .disk: [(1, "1"), (4, "4"), (32, "32"), (128, "128"), (1024, "1024M/s")]
        }
    }
}

struct HistoryStopBarView: SwiftalView, HistoryPlinthBody {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let controller: SwiftalProcessController
    let trace: @Sendable (Int32, String?, OriginMetric?) -> Void

    private static let names: Float = 76, firstRod: Float = 30, pitch: Float = 20.5, scaleTop: Float = 17, screwY: Float = 137
    private var scaleX: Float { Self.names + 10 }
    private var scaleWidth: Float { size.width - scaleX - 74 }

    private struct Line: Sendable {
        let name: String, origin: String, label: String
        let owned: Bool, over: Bool
        let heat: Double
        let y: Float, reach: Float
    }

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private var machine: AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower, stop = HistoryStopBar(panel.data.screen.tree, process), tree = panel.data.screen.tree
        let x = scaleX, width = scaleWidth, armed = stop.armed, metric = stop.metric, place = HistoryStopBar.place(stop.threshold, metric) * width
        let lines = stop.rods.enumerated().map { index, rod in
            let origin = tree.map { ProcessOrigin(tree: $0, node: rod.node) }, owned = origin?.agentTarget != nil
            let source = origin?.agentTarget?.displayName ?? origin?.origin ?? "", value = rod.node.own.display(metric)
            let short = rod.node.reason == "no_agent_ancestor" ? "launchd" : source.components(separatedBy: " (")[0]
            return Line(name: rod.node.name, origin: PrimitiveEmitter.plinthFit([source, short], Self.names - 10), label: [rod.node.name, L10n.text("tree.selfValue", metric.label, value), source].joined(separator: ", "),
                        owned: owned, over: rod.isOver && armed, heat: HistoryPlinthLoad.heat(rod.node.own.value(metric), metric),
                        y: Self.firstRod + Float(index) * Self.pitch, reach: HistoryStopBar.place(rod.value, metric) * width)
        }
        let loading = tree == nil ? L10n.text("origin.loading") : nil, bell = Point2D(x: size.width - 34, y: 54), pivot = Point2D(x: size.width - 40, y: 124)
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            chassis([Self.rearWheel(size.width - 48, 46, 38, F.brass), Self.rearWheel(size.width - 72, 112, 26, F.verdigris, forward: false), Self.rearWheel(42, 88, 34, F.copper)])
            picture { out in
                Self.drawScale(&out, metric, x: x, width: width, contrast: contrast)
                for line in lines { Self.drawName(&out, line, contrast: contrast, lowPower: lowPower) }
                Self.drawScrew(&out, x: x, width: width, contrast: contrast, lowPower: lowPower)
                if let loading { out.plinthText(loading, Rect2D(x: x, y: 70, width: width, height: 14), size: 7.5, F.parchment, alignment: .center) }
            }
            lines.enumerated().map { index, line in
                part("rod\(index)", widen: max(0.02, line.reach / width), about: Point2D(x: x, y: line.y)) { Self.drawRod(&$0, line, x: x, width: width, contrast: contrast) }
            }
            lines.enumerated().map { index, line in
                part("tip\(index)", x: line.reach) { Self.drawTip(&$0, line, at: Point2D(x: x, y: line.y), contrast: contrast, lowPower: lowPower) }
            }
            part("stopbar", x: place) { Self.drawStop(&$0, lines, x: x, armed: armed, contrast: contrast, lowPower: lowPower) }
            picture { Self.drawBell(&$0, bell, wallX: size.width - 7, rings: stop.isRinging, armed: armed, contrast: contrast, lowPower: lowPower) }
            part("hammer", turn: Self.hammerAngle(ringing: stop.isRinging, armed: armed), about: pivot) { Self.drawHammer(&$0, pivot, armed: armed, contrast: contrast, lowPower: lowPower) }
            lines.enumerated().map { index, line in spoken("alerts.rod.\(index)", line.label, Rect2D(x: 9, y: line.y - 9, width: x + width - 9, height: 18)) }
            setter(stop)
            foot(stop, lines)
        })
    }

    // MARK: - Controls

    private func setter(_ stop: HistoryStopBar) -> AnySwiftalView {
        let metric = stop.metric, range = ThresholdStepper.range(metric), number = ThresholdStepper.readout(stop.threshold), y: Float = 147
        let label = L10n.text("alerts.threshold", metric.label), tag = L10n.text("alerts.threshold", metric.tag), shortTag = L10n.text("alerts.thresholdShort", metric.tag), value = number + " " + metric.thresholdUnit
        let help = L10n.text("alerts.step", ThresholdStepper.readout(ThresholdStepper.step(metric)), metric.thresholdUnit)
        let contrast = contrast, focused = panel.focusedID == "process.threshold", controller = controller, toggle = L10n.text("alerts.toggle"), short = L10n.text("menu.alerts"), size = size
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                out.plinthText(PrimitiveEmitter.plinthFit([tag, shortTag, metric.tag], 75), Rect2D(x: 11, y: y, width: 75, height: 14), size: 7.5, F.parchment)
                let room = size.width - 180 - 47
                out.plinthText(PrimitiveEmitter.plinthFit([toggle, short], room), Rect2D(x: 180, y: y, width: room, height: 14), size: 7.5, F.parchment, alignment: .trailing)
            }
            place(HistoryKey(id: "process.decrease", title: "◂", size: Size2D(width: 18, height: 14), enabled: stop.threshold > range.lowerBound, contrast: contrast,
                             focused: panel.focusedID == "process.decrease", label: "− " + label) { controller.adjust(-1) }, 88, y)
            place(Canvas(size: Size2D(width: 50, height: 14)) { f, out in
                if focused { out.roundedRect(f, fill: F.verdigrisBright, cornerRadius: 2) }
                out.plinthCounter(value, Rect2D(x: f.x + 1, y: f.y + 2, width: f.width - 2, height: 10), F.amber, alignment: .center, fills: true, contrast: contrast)
            }
            .frame(width: 50, height: 14)
            .focusable(id: "process.threshold", onAdjust: { controller.adjust($0) })
            .accessibility(identifier: "process.threshold", label: label, value: number + " " + ThresholdStepper.spokenUnit(metric), help: help, role: .slider), 107, y)
            place(HistoryKey(id: "process.increase", title: "▸", size: Size2D(width: 18, height: 14), enabled: stop.threshold < range.upperBound, contrast: contrast,
                             focused: panel.focusedID == "process.increase", label: "+ " + label) { controller.adjust(1) }, 158, y)
            place(HistorySwitch(id: "process.alerts", on: process.alerts, enabled: !process.requesting, contrast: contrast, focused: panel.focusedID == "process.alerts",
                                label: toggle) { controller.toggleAlerts() }, size.width - 43, y)
        })
    }

    /// What the rule says now, and the way to act on it.
    private func foot(_ stop: HistoryStopBar, _ lines: [Line]) -> AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower, plate = Rect2D(x: 9, y: 164, width: size.width - 18, height: 23), first = lines.first
        let message = process.alertMessage.map { L10n.text($0) }
        let text = message ?? (!stop.armed ? L10n.text("alerts.off", stop.metric.label) : stop.over == 0 ? L10n.text("plinth.noneOver") : "")
        let source = first?.origin ?? "", more = stop.over > 1 ? L10n.text("orphan.more", stop.over - 1) : ""
        let ringing = message == nil && stop.isRinging
        let settings = PrimitiveEmitter.plinthFit([L10n.text("alerts.settings"), L10n.text("settings.title")], 106)
        let settingsWidth = min(120, CoreTextMeasurer.shared.measure(settings, font: F.labelFont(8, weight: .bold)).width + 12)
        let key: Float = process.offerSettings ? settingsWidth + 4 : ringing ? 48 : 0
        let words = Rect2D(x: 14.5, y: plate.y + 3, width: plate.width - 16 - key, height: 18)
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                F.machinedDeck(&out, plate, contrast: contrast, lowPower: lowPower, rivets: true)
                if ringing, let first {
                    out.plinthPlate(first.name, Rect2D(x: 14.5, y: plate.y + 6.0, width: 92, height: 11), metal: F.rustBright, contrast: contrast, lowPower: lowPower)
                    out.plinthText([source, stop.over > 1 ? "+\(stop.over - 1)" : ""].filter { !$0.isEmpty }.joined(separator: " · "),
                                   Rect2D(x: 110, y: plate.y + 5.5, width: plate.maxX - key - 8 - 110, height: 12), size: 7.5, F.ivory)
                } else {
                    out.plinthLines(text, words, message == nil ? F.parchment : F.amber)
                }
            }
            spoken(message == nil ? "process.alerts.state" : "process.alerts.message", ringing ? [first?.name ?? "", source, more].filter { !$0.isEmpty }.joined(separator: ", ") : text, words)
            if process.offerSettings {
                place(HistoryKey(id: "process.settings", title: settings, size: Size2D(width: settingsWidth, height: 15), metal: F.amberWarm, contrast: contrast,
                                 focused: panel.focusedID == "process.settings", label: L10n.text("alerts.settings")) { Task { @MainActor in OriginAlertRule.openSettings() } }, plate.maxX - settingsWidth - 5, plate.y + 4.5)
            } else if ringing, let node = stop.rods.first?.node {
                place(HistoryKey(id: "alerts.trace", title: L10n.text("plinth.trace"), size: Size2D(width: 44, height: 15), metal: F.verdigrisBright, contrast: contrast,
                                 focused: panel.focusedID == "alerts.trace", label: node.name + ", " + L10n.text("scan.hint")) { trace(node.pid, node.startToken, nil) },
                      plate.maxX - 49, plate.y + 4.5)
            }
        })
    }

    // MARK: - Machine

    private static func drawScale(_ out: inout PrimitiveEmitter, _ metric: OriginMetric, x: Float, width: Float, contrast: Bool) {
        let well = Rect2D(x: x - 5, y: scaleTop + 3, width: width + 12, height: pitch * Float(HistoryStopBar.rodLimit) + 2)
        out.plinthWell(well, contrast: contrast)
        // Engraved horizontal milled guide channels behind each of the 5 push-rods.
        for i in 0..<HistoryStopBar.rodLimit {
            let ry = firstRod + Float(i) * pitch
            let slot = Rect2D(x: x - 2, y: ry - 1.5, width: width + 6, height: 3.0)
            out.roundedRect(slot, fill: ColorRGBA.black.opacity(contrast ? 0.85 : 0.45), cornerRadius: 0.7)
            if !contrast {
                out.line(from: Point2D(x: slot.x + 1, y: slot.maxY + 0.3), to: Point2D(x: slot.maxX - 1, y: slot.maxY + 0.3),
                         color: F.brassDark.opacity(0.32), width: 0.45, glow: 0)
            }
        }
        // Top engraved brass rule rail along the scale.
        out.line(from: Point2D(x: x - 3, y: scaleTop + 2.4), to: Point2D(x: x + width + 5, y: scaleTop + 2.4),
                 color: contrast ? F.ivory : F.brass, width: 0.8, glow: 0)
        for step in 0...32 {
            let mark = Point2D(x: x + width * Float(step) / 32, y: scaleTop + 2)
            out.line(from: mark, to: Point2D(x: mark.x, y: mark.y - 1.8), color: F.parchment.opacity(0.6), width: 0.5, glow: 0)
        }
        for mark in HistoryStopBar.marks(metric) {
            let p = x + HistoryStopBar.place(mark.value, metric) * width
            out.line(from: Point2D(x: p, y: scaleTop + 2), to: Point2D(x: p, y: scaleTop - 2), color: F.parchment, width: 0.9, glow: 0)
            out.emit(TextRun(text: mark.text, frame: Rect2D(x: p - 20, y: 4, width: 40, height: 10), font: F.instrumentFont(6), color: F.parchment, alignment: .center, lineLimit: 1))
        }
    }

    private static func drawName(_ out: inout PrimitiveEmitter, _ line: Line, contrast: Bool, lowPower: Bool) {
        let box = Rect2D(x: 9, y: line.y - 9.5, width: names - 9, height: 9.8)
        out.plinthPlate(line.name, box, alignment: .trailing, metal: line.over ? F.rustBright : F.brass, contrast: contrast, lowPower: lowPower)
        out.plinthText(line.origin, Rect2D(x: 9, y: line.y + 0.8, width: names - 10, height: 8.4), size: 6.5, line.owned ? F.verdigrisBright : F.parchment, alignment: .trailing)
    }

    private static func drawRod(_ out: inout PrimitiveEmitter, _ line: Line, x: Float, width: Float, contrast: Bool) {
        let bar = Rect2D(x: x, y: line.y - 3, width: width, height: 6), color = HistoryPlinthLoad.metal(line.heat, contrast: contrast)
        out.roundedRect(bar.expanded(0.6), fill: contrast ? F.ivory : F.rivetShadow)
        out.roundedRect(bar, fill: color)
        out.roundedRect(Rect2D(x: bar.x, y: bar.y + 0.8, width: bar.width, height: 1.3), fill: F.mix(color, F.ivory, 0.55))
        out.roundedRect(Rect2D(x: bar.x, y: bar.maxY - 1.6, width: bar.width, height: 1.6), fill: F.mix(color, F.rivetShadow, 0.55))
    }

    /// Hammer rest angle in radians: ringing strikes bell (+0.12), armed quiet cocks clear (-0.34),
    /// unarmed locks back at -0.46 rad (strictly < 0.4859 rad so hammer clears right well wall W-67 by +1.66 pt).
    static func hammerAngle(ringing: Bool, armed: Bool) -> Float {
        ringing ? 0.12 : armed ? -0.34 : -0.46
    }

    /// The machined striker head on the end of a push-rod (sized so min/max travel clears both inner well strokes).
    private static func drawTip(_ out: inout PrimitiveEmitter, _ line: Line, at p: Point2D, contrast: Bool, lowPower: Bool) {
        let color = line.over ? F.rustBright : F.ivory, block = Rect2D(x: p.x - 3.3, y: p.y - 5.6, width: 4.8, height: 11.2)
        if !contrast && !lowPower { F.cast(&out, block, cornerRadius: 1, height: 1.8) }
        for (grow, ink) in [(Float(1.3), F.rivetShadow), (0, color)] {
            out.path([Point2D(x: p.x, y: p.y - 3.6), Point2D(x: p.x + 3.8, y: p.y), Point2D(x: p.x, y: p.y + 3.6)], color: ink, width: 2.2 + grow)
        }
        out.roundedRect(block.expanded(0.6), fill: F.rivetShadow, cornerRadius: 1.2)
        out.roundedRect(block, fill: color, cornerRadius: 1, gradient: contrast ? nil : F.lit(color, 0.3, 0.38))
        out.line(from: Point2D(x: block.midX, y: block.y + 1.2), to: Point2D(x: block.midX, y: block.maxY - 1.2),
                 color: F.rivetShadow.opacity(0.6), width: 0.55, glow: 0)
    }

    private static func drawScrew(_ out: inout PrimitiveEmitter, x: Float, width: Float, contrast: Bool, lowPower: Bool) {
        let shadows = !contrast && !lowPower
        // Lead screw spans between bearings placed outside full nut travel (`S = x...x+width`, nut half-width 5.75).
        let leftBearing = x - 9.4, rightBearing = x + width + 9.2
        F.rod(&out, Point2D(x: leftBearing, y: screwY), Point2D(x: rightBearing, y: screwY), gauge: 4.4, shadows: shadows)
        var p = leftBearing + 3.2
        while p < rightBearing - 3.2 {
            out.line(from: Point2D(x: p, y: screwY + 2), to: Point2D(x: p + 1.6, y: screwY - 2), color: F.rivetShadow.opacity(0.68), width: 0.75, glow: 0)
            p += 3.6
        }
        // Left and right machined brass lead-screw pillow-block bearings clear of endpoint nut outlines.
        for bx in [leftBearing, rightBearing] {
            let bearing = Rect2D(x: bx - 2.2, y: screwY - 4.0, width: 4.4, height: 8.0)
            out.chamferRect(bearing.expanded(0.45), cut: 1.0, fill: F.rivetShadow)
            out.chamferRect(bearing, cut: 0.85, fill: contrast ? F.ivory : F.castIron,
                            border: contrast ? F.rivetShadow : F.brass, borderWidth: 0.65,
                            gradient: contrast ? nil : F.lit(F.castIron, 0.3, 0.45))
            if !contrast { F.rivet(&out, at: Point2D(x: bx, y: screwY), radius: 0.75, cap: F.brassBright) }
        }
    }

    /// The brass stop-bar on its lead screw, with riveted trip-pawls and an unarmed safety clamp bar.
    /// All flags, clamp, and nut stay strictly inside the well and clear of endpoint bearings across `0...scaleWidth`.
    private static func drawStop(_ out: inout PrimitiveEmitter, _ lines: [Line], x: Float, armed: Bool, contrast: Bool, lowPower: Bool) {
        let metal = armed ? F.amber : F.mix(F.parchment, F.castIron, 0.45), bar = Rect2D(x: x - 1.6, y: scaleTop - 1, width: 3.2, height: screwY - scaleTop + 1)
        if !contrast && !lowPower { F.cast(&out, bar, cornerRadius: 1, height: 3) }
        out.roundedRect(bar.expanded(0.6), fill: F.rivetShadow, cornerRadius: 1.2)
        out.roundedRect(bar, fill: metal, cornerRadius: 1, gradient: contrast ? nil : F.lit(metal, 0.3, 0.28))
        for line in lines {
            // Hinge sits at `line.y - 5.6` (`24.4` on Row 0) so tripped pawl & flag clear the right inner trough stroke (`W - 67.85`) cleanly.
            let hinge = Point2D(x: x, y: line.y - 5.6), tip = line.over ? Point2D(x: x + 3.9, y: line.y - 5.6) : Point2D(x: x, y: line.y + 3.2)
            out.line(from: hinge, to: tip, color: F.rivetShadow, width: 3.6, glow: 0)
            out.line(from: hinge, to: tip, color: line.over ? F.rustBright : metal, width: 2.2, glow: 0)
            if line.over {
                // Compact tripped crimson semaphore catch-flag strictly within inner trough stroke (`x <= S + 5.55`).
                let flag = Rect2D(x: x + 2.1, y: line.y - 7.0, width: 3.1, height: 2.8)
                out.chamferRect(flag.expanded(0.35), cut: 0.6, fill: F.rivetShadow)
                out.chamferRect(flag, cut: 0.5, fill: F.rustBright)
            }
            F.jewel(&out, at: hinge, radius: 1.05)
        }
        // Unarmed safety lock-clamp across the stop-bar carriage (outline half-width 3.95 -> clears left inner stroke `81.85` at min travel).
        if !armed {
            let clamp = Rect2D(x: x - 3.5, y: scaleTop + 44, width: 7.0, height: 4.8)
            out.chamferRect(clamp.expanded(0.45), cut: 0.9, fill: F.rivetShadow)
            out.chamferRect(clamp, cut: 0.8, fill: contrast ? F.ivory : F.castIron,
                            border: contrast ? F.rivetShadow : F.brass, borderWidth: 0.7)
            out.line(from: Point2D(x: clamp.x + 1.8, y: clamp.midY), to: Point2D(x: clamp.maxX - 1.8, y: clamp.midY),
                     color: contrast ? F.rivetShadow : F.brassDark, width: 0.8, glow: 0)
        }
        let nut = Rect2D(x: x - 5.2, y: screwY - 4.6, width: 10.4, height: 9.2)
        out.chamferRect(nut.expanded(0.55), cut: 1.4, fill: F.rivetShadow)
        out.chamferRect(nut, cut: 1.2, fill: contrast ? F.ivory : (armed ? F.brassBright : F.castIron),
                        border: contrast ? F.rivetShadow : F.brass, borderWidth: 0.65,
                        gradient: contrast ? nil : F.lit(armed ? F.brassBright : F.castIron, 0.35, 0.42))
        if !contrast { F.rivet(&out, at: Point2D(x: x, y: screwY), radius: 0.95, cap: F.brassBright) }
    }

    private static func drawBell(_ out: inout PrimitiveEmitter, _ c: Point2D, wallX: Float, rings: Bool, armed: Bool, contrast: Bool, lowPower: Bool) {
        let metal = armed ? F.brassBright : F.mix(F.brass, F.castIron, 0.45)
        // Riveted cast-iron wall mounting bracket anchoring the bell crown to the right chamber wall.
        let arm = Rect2D(x: c.x - 1, y: c.y - 20.2, width: wallX - c.x + 1, height: 4.4)
        out.roundedRect(arm.expanded(0.5), fill: F.rivetShadow, cornerRadius: 1.0)
        out.roundedRect(arm, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.8,
                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.65)
        if !contrast {
            F.rivet(&out, at: Point2D(x: wallX - 3.2, y: arm.midY), radius: 0.9, cap: F.brass)
        }
        if !contrast && !lowPower { F.cast(&out, c, 17, height: 4) }
        // Cast bronze bell dome widening to its heavy sound-bow lip.
        for i in 0..<24 {
            let t = Float(i) / 23, half = 7.5 + 11 * t * t * t + 2.4 * t, y = c.y - 15 + 28 * t
            out.line(from: Point2D(x: c.x - half - 0.9, y: y), to: Point2D(x: c.x + half + 0.9, y: y), color: F.rivetShadow, width: 1.9, glow: 0)
            out.line(from: Point2D(x: c.x - half, y: y), to: Point2D(x: c.x + half, y: y), color: F.mix(metal, F.rivetShadow, 0.12 + 0.22 * t), width: 1.5, glow: 0)
            out.line(from: Point2D(x: c.x - half * 0.62, y: y), to: Point2D(x: c.x - half * 0.12, y: y), color: F.mix(metal, F.ivory, 0.48), width: 1.4, glow: 0)
        }
        // Stepped crown lug & heavy clapper bead.
        out.circle(.disk(Point2D(x: c.x, y: c.y - 17), 3.2), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: c.x, y: c.y - 17), 2.4), fill: metal)
        out.circle(.disk(Point2D(x: c.x, y: c.y + 15.4), 3.4), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: c.x, y: c.y + 15.4), 2.6), fill: armed ? F.copper : F.castIron)
        out.line(from: Point2D(x: c.x - 19, y: c.y + 10), to: Point2D(x: c.x + 19, y: c.y + 10), color: F.rivetShadow.opacity(0.55), width: 0.95, glow: 0)
        guard rings else { return }
        for side: Float in [-1, 1] {
            for wave in 1...2 {
                let r = 17 + 5 * Float(wave)
                let arc = (-3...3).map { step in Point2D(x: c.x + side * r * cos(Float(step) * 0.16), y: c.y + r * sin(Float(step) * 0.16)) }
                out.path(arc, color: F.amber.opacity(wave == 1 ? 0.95 : 0.62), width: 1.3)
            }
        }
    }

    private static func drawHammer(_ out: inout PrimitiveEmitter, _ pivot: Point2D, armed: Bool, contrast: Bool, lowPower: Bool) {
        let head = Point2D(x: pivot.x, y: pivot.y - 44), metal = armed ? F.copper : F.castIron
        F.rod(&out, pivot, head, gauge: 3.2, shadows: !contrast && !lowPower)
        if !armed {
            // Cast-iron locking catch collar clamped around the unarmed hammer shaft so unarmed state reads distinctly.
            let catchBlock = Rect2D(x: pivot.x - 3.6, y: pivot.y - 22, width: 7.2, height: 4.4)
            out.chamferRect(catchBlock.expanded(0.4), cut: 0.8, fill: F.rivetShadow)
            out.chamferRect(catchBlock, cut: 0.65, fill: contrast ? F.ivory : F.castIron,
                            border: contrast ? F.rivetShadow : F.brass, borderWidth: 0.65)
        }
        out.circle(.disk(head, 5.8), fill: contrast ? F.ivory : F.rivetShadow)
        out.circle(.disk(head, 4.8), fill: metal, gradient: contrast ? nil : F.lit(metal, 0.4, 0.42))
        // Riveted brass fulcrum boss & coil return collar at the hammer pivot.
        out.circle(.disk(pivot, 3.8), fill: F.rivetShadow)
        out.circle(.disk(pivot, 3.0), fill: contrast ? F.ivory : F.brass, ringWidth: 1.0)
        F.jewel(&out, at: pivot, radius: 1.55)
    }
}
