import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// Weight of one process reading on `0...1`. A reading at its warning level is at 0.6 on every metric.
enum HistoryPlinthLoad {
    static func heat(_ value: Double?, _ metric: OriginMetric) -> Double {
        guard let value, value.isFinite, value > 0 else { return 0 }
        let warning = switch metric {
        case .cpu: SystemStrain.busyPercent
        case .memory: Double(ProcessHeat.memoryWarningBytes)
        case .disk: 40.0 * 1_048_576
        }
        return min(1, pow(value / (2.35 * warning), 0.6))
    }

    /// A light part is bare brass.
    static func metal(_ heat: Double, contrast: Bool) -> ColorRGBA { HistoryPhysicalLoad.temperColor(heat: max(0.43, heat), highContrast: contrast) }

    /// Part of the whole Mac, as in the process inspector of the CYDECK theme.
    static func share(_ reading: TreeMetrics, _ metric: OriginMetric, _ scale: ProcessScale) -> Double? {
        switch metric {
        case .cpu: reading.cpuPercent.flatMap { ProcessHeat.cpuFraction($0, logicalCores: scale.logicalCores) }
        case .memory: reading.memoryBytes.flatMap { ProcessHeat.memFraction($0, total: scale.memoryTotal) }
        case .disk: reading.diskBytesPerSecond.map { min(1, $0 / (100 * 1_048_576)) }
        }
    }
}

/// Which part of the process tree hangs on the beams. Each beam holds the children of one pan of the beam above it, so
/// the way from the chosen process up to its origin is a chain of rods.
struct HistoryScales: Sendable {
    struct Pan: Sendable {
        let item: TreeItem
        /// This many items have no pan of their own. The pan bears them together and leads to the next ones.
        var rest = 0
        let reading: TreeMetrics
        let chosen: Bool
        /// The process hangs at another place. Its weight counts there.
        var isLink: Bool { rest == 0 && item.link }
    }

    static let panLimit = 4, beamLimit = 3
    private static let origins: Set<String> = ["agents", "hosts", "unknown"]

    let rows: ProcessTreeRows
    /// From the origin to the chosen item.
    let path: [TreeItem]
    let beams: [[Pan]]
    /// False while nothing of this tree is chosen.
    let isChosen: Bool
    private let children: [String: [TreeItem]]
    private let byID: [String: TreeItem]
    private let bearers: Set<Int32>

    init(_ tree: ProcessTree, _ state: SwiftalProcessPanelState, scale: ProcessScale = .init()) {
        func rows(_ expanded: Set<String>) -> ProcessTreeRows {
            ProcessTreeRows(tree: tree, metric: state.metric, scale: scale, filter: "all", expanded: expanded)
        }
        func hang(_ selected: String?, _ more: [String] = []) -> [TreeItem] {
            // An origin without processes has no pan.
            rows(state.expanded.union(Self.origins).union(more).union(selected.map { [$0] } ?? [])).items.filter { !$0.section || $0.expandable }
        }
        var selected = state.selected, items = hang(selected)
        if let id = selected, !items.contains(where: { $0.id == id }), let place = Self.place(of: id, tree, state.metric) {
            selected = place.select
            items = hang(selected, place.expand)
        }
        let byID = Dictionary(items.map { ($0.id, $0) }) { first, _ in first }, bearers = tree.hostBearers
        var children = Dictionary(grouping: items) { $0.parent ?? "" }
        func reading(_ item: TreeItem) -> TreeMetrics { tree.weight(Self.pids(item, tree), bearers: bearers) }
        // The rows are in the order of the whole subtree. A process with a host below weighs less than that here.
        for (parent, row) in children where !bearers.isEmpty && row.contains(where: { !bearers.isDisjoint(with: $0.pids) }) {
            let weights = row.map { $0.section ? -1 : reading($0).value(state.metric) ?? 0 }
            children[parent] = row.indices.sorted { (weights[$0], $1) > (weights[$1], $0) }.map { row[$0] }
        }
        var path: [TreeItem] = [], next = selected.flatMap { byID[$0] }
        while let item = next, path.count < 80 {
            path.insert(item, at: 0)
            next = item.parent.flatMap { byID[$0] }
        }
        isChosen = !path.isEmpty
        if path.isEmpty, let origin = children[""]?.first { path = [origin] }
        let chosen = Set(path.map(\.id))
        // Only the chosen way is unfolded on the beams.
        self.rows = rows(chosen)
        let levels = [children[""] ?? []] + path.compactMap { children[$0.id] }
        beams = levels.suffix(Self.beamLimit).map { items in
            func pan(_ item: TreeItem) -> Pan { Pan(item: item, reading: reading(item), chosen: chosen.contains(item.id)) }
            guard items.count > Self.panLimit else { return items.map(pan) }
            let page = Self.panLimit - 1, start = (items.firstIndex { chosen.contains($0.id) } ?? 0) / page * page
            let shown = items[start..<min(items.count, start + page)], others = items.prefix(start) + items.dropFirst(start + page)
            let follower = items[start + page < items.count ? start + page : 0]
            return shown.map(pan) + [Pan(item: follower, rest: others.count, reading: tree.weight(others.filter { !$0.link }.flatMap { Self.pids($0, tree) }, bearers: bearers), chosen: false)]
        }
        (self.path, self.children, self.byID, self.bearers) = (path, children, byID, bearers)
    }

    func reading(_ item: TreeItem, _ tree: ProcessTree) -> TreeMetrics { tree.weight(Self.pids(item, tree), bearers: bearers) }

    /// A new reading can move a process that still runs: a twin joins it in a group, or its group or its link is gone.
    private static func place(of id: String, _ tree: ProcessTree, _ metric: OriginMetric) -> (expand: [String], select: String)? {
        let link = id.range(of: "/link/", options: .backwards), group = link == nil ? id.range(of: "/group/", options: .backwards) : nil
        let identity = link.map { String(id[$0.upperBound...]) } ?? group.map { String(id[..<$0.lowerBound]) } ?? id
        return tree.nodes.values.first { $0.identity == identity }.flatMap { ProcessTreeRows.reveal($0.pid, in: tree, metric: metric) }
    }

    private static func pids(_ item: TreeItem, _ tree: ProcessTree) -> [Int32] {
        guard item.section else { return item.pids }
        switch item.id {
        case "agents": return Array(tree.agents)
        case "hosts": return Array(tree.hosts.keys)
        case "unknown": return tree.unknown
        default: return tree.unknown.filter { !ProcessTreeRows.isDevRoot(tree.nodes[$0]?.name ?? "") }
        }
    }

    func ancestors(of item: TreeItem) -> [String] {
        var result: [String] = [], next = item.parent
        while let id = next, result.count < 80 {
            result.append(id)
            next = byID[id]?.parent
        }
        return result
    }

    /// The pan that an arrow key reaches: siblings to the left and right, the origin above, the heaviest child below.
    func neighbour(of id: String, keyCode: UInt16) -> TreeItem? {
        guard let item = byID[id] else { return nil }
        switch keyCode {
        case 125: return children[id]?.first
        case 126: return item.parent.flatMap { byID[$0] }
        default:
            let row = children[item.parent ?? ""] ?? []
            guard let index = row.firstIndex(where: { $0.id == id }) else { return nil }
            let next = index + (keyCode == 123 ? -1 : 1)
            return row.indices.contains(next) ? row[next] : nil
        }
    }
}

extension SwiftalProcessController {
    /// Hangs the children of `item` on the next beam. A link leads to the place where its process is at home,
    /// but a step along the beam only stops at it.
    func hang(_ item: TreeItem, tree: ProcessTree, follows: Bool = true) {
        guard !item.link || !follows else { return activate(item, tree: tree) }
        let above = HistoryScales(tree, state.peek()).ancestors(of: item)
        update(focus: "process.tree." + item.id) {
            $0.selected = item.id
            $0.expanded.formUnion(above + [item.id])
        }
    }
}

/// Hanging scales: every process pulls on the beam of its parent.
struct HistoryScalesView: SwiftalView, HistoryPlinthBody {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let controller: SwiftalProcessController
    let jumpToAgent: @Sendable (AgentTarget) -> Void

    private static let ceiling: Float = 5, firstBeam: Float = 15, pitch: Float = 44, plateTop: Float = 148

    /// One pan with its place. All words are ready, because the drawing runs outside the locale of the panel.
    private struct Hook: Sendable {
        let pan: HistoryScales.Pan
        let title: String, value: String, label: String
        let slot: Rect2D
        let rod: Float, beam: Float
        let heat: Double
        let plate: ColorRGBA
        /// The next beam hangs from this pan.
        let bears: Bool
        let key: String
    }

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private var machine: AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower
        let frame = chassis([Self.rearWheel(44, 44, 34, F.brass), Self.rearWheel(size.width - 50, 100, 40, F.verdigris, forward: false),
                             Self.rearWheel(size.width - 128, 66, 24, F.copper)])
        guard let tree = panel.data.screen.tree else {
            let text = L10n.text("origin.loading")
            return AnySwiftalView(ZStack(alignment: .topLeading) {
                frame
                picture { $0.plinthText(text, Rect2D(x: 12, y: 70, width: size.width - 24, height: 14), size: 8, F.parchment, alignment: .center) }
                spoken("process.loading", text, Rect2D(x: 12, y: 70, width: size.width - 24, height: 14))
            })
        }
        let scales = HistoryScales(tree, process, scale: ProcessScale(panel.data)), beams = hooks(scales, tree)
        let still = still
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            frame
            picture { out in Self.drawBeams(&out, beams, width: size.width, contrast: contrast, lowPower: lowPower) }
            beams.joined().filter { !$0.pan.isLink }.map { hook in
                part(hook.key, y: hook.bears ? 13 * Float(hook.heat) : 5 * Float(hook.heat)) { out in
                    if hook.bears { Self.drawRider(&out, hook, contrast: contrast) } else { Self.drawWeight(&out, hook, contrast: contrast, lowPower: lowPower) }
                }
            }
            beams.joined().map { hook in target(hook, tree) }
            inspector(scales, tree, still: still)
        })
    }

    // MARK: - Places

    private func hooks(_ scales: HistoryScales, _ tree: ProcessTree) -> [[Hook]] {
        let leaders = ProcessTreeRows.leaders(tree), metric = process.metric
        var support = size.width / 2
        return scales.beams.enumerated().map { level, pans in
            let slot = min(104, (size.width - 16) / Float(max(1, pans.count))), span = slot * Float(pans.count)
            let left = min(max(support - 13 - slot * Float(pans.count - 1) / 2, 8), size.width - 8 - span), beam = Self.firstBeam + Float(level) * Self.pitch
            let hooks = pans.enumerated().map { index, pan in
                let node = pan.item.pids.count == 1 ? pan.item.pids.first.flatMap { tree.nodes[$0] } : nil
                let fault: ComponentFault = pan.rest > 0 || pan.isLink ? .none
                    : node.map { ProcessTreeRows.fault($0, leaders: leaders, strain: panel.data.strain) } ?? .none
                let agent = node.map { tree.agents.contains($0.pid) } ?? false
                let title = pan.rest > 0 ? "+\(pan.rest)" : (pan.isLink ? "↗ " : "") + (node?.name ?? (pan.item.section ? Self.origin(pan.item, slot - 27) : pan.item.title))
                let value = pan.isLink ? "" : pan.reading.display(metric, total: true)
                let label = pan.rest > 0 ? [L10n.text("tree.other", pan.rest), L10n.text("tree.totalValue", value), L10n.text("plinth.next")].joined(separator: ", ")
                    : scales.rows.accessibilityLabel(pan.item, leaders: leaders, total: pan.reading)
                let x = left + slot * Float(index)
                return Hook(pan: pan, title: title, value: value, label: label, slot: Rect2D(x: x, y: beam + 3, width: slot, height: 38), rod: x + 13, beam: beam,
                            heat: HistoryPlinthLoad.heat(pan.reading.value(metric), metric),
                            plate: fault != .none ? F.rustBright : pan.chosen ? F.brassBright : agent ? F.verdigrisBright : F.brass,
                            bears: pan.chosen && level + 1 < scales.beams.count, key: "pan\(level)\(index)")
            }
            support = hooks.first { $0.bears }?.rod ?? support
            return hooks
        }
    }

    /// Title of an origin, in its short form where the whole one has no room.
    private static func origin(_ item: TreeItem, _ room: Float) -> String {
        let parts = item.title.components(separatedBy: " · ")
        let short = item.id == "agents" ? PanelStratum.agents.title : parts[0]
        let fallback = item.id == "agents" ? short : parts[parts.count - 1]
        let texts = [item.title, short, fallback]
        return texts.first { CoreTextMeasurer.shared.measure($0, font: F.displayFont(6)).width <= room - 4.2 } ?? fallback
    }

    private func target(_ hook: Hook, _ tree: ProcessTree) -> AnySwiftalView {
        let id = hook.pan.rest > 0 ? "history.more." + hook.key : "process.tree." + hook.pan.item.id
        let focused = panel.focusedID == id, item = hook.pan.item, controller = controller, follows = hook.pan.rest == 0
        let action: @Sendable () -> Void = { controller.hang(item, tree: tree, follows: follows) }
        return place(Canvas(size: Size2D(width: hook.slot.width, height: hook.slot.height)) { f, out in
            if focused { out.chamferRect(f, cut: 3, fill: .clear, border: F.verdigrisBright, borderWidth: 1.2) }
        }
        .frame(width: hook.slot.width, height: hook.slot.height)
        .onTap(action)
        .focusable(id: id, action: action)
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: hook.label, help: L10n.text("scan.hint"), role: .button, isSelected: hook.pan.chosen), hook.slot.x, hook.slot.y)
    }

    // MARK: - Drawing

    private static func drawBeams(_ out: inout PrimitiveEmitter, _ beams: [[Hook]], width: Float, contrast: Bool, lowPower: Bool) {
        let steel = F.mix(F.parchment, F.castIron, 0.38), shadows = !contrast && !lowPower
        func rod(_ x: Float, _ a: Float, _ b: Float, _ route: Bool) {
            let (from, to) = (Point2D(x: x, y: a), Point2D(x: x, y: b))
            out.line(from: from, to: to, color: F.rivetShadow, width: route ? 3.2 : 2.3, glow: 0)
            out.line(from: from, to: to, color: route ? F.amberWarm : steel, width: route ? 1.8 : 1.15, glow: 0)
            if !contrast && route && abs(b - a) >= 7 {
                // Specular brass ridge & center turnbuckle collar on active suspension rods.
                out.line(from: Point2D(x: x - 0.35, y: a + 1), to: Point2D(x: x - 0.35, y: b - 1),
                         color: F.ivory.opacity(0.45), width: 0.45, glow: 0)
                let midY = (a + b) / 2
                let collar = Rect2D(x: x - 1.6, y: midY - 1.2, width: 3.2, height: 2.4)
                out.roundedRect(collar.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
                out.roundedRect(collar, fill: F.brass, cornerRadius: 0.45)
            }
        }
        var support = width / 2
        // Heavy cast-iron & brass ceiling anchor truss with blued-steel bolts and central clevis bracket.
        let truss = Rect2D(x: support - 46, y: ceiling - 1.4, width: 92, height: 4.8)
        out.roundedRect(truss.expanded(0.6), fill: F.rivetShadow, cornerRadius: 1.2)
        out.roundedRect(truss, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 0.9,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.7,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.32, 0.45))
        if !contrast {
            for bx: Float in [support - 40, support + 40] { F.screw(&out, at: Point2D(x: bx, y: truss.midY), slot: 0.6) }
            let clevis = Rect2D(x: support - 5.5, y: truss.y - 0.5, width: 11, height: truss.height + 1.4)
            out.roundedRect(clevis.expanded(0.45), fill: F.rivetShadow, cornerRadius: 1.0)
            out.roundedRect(clevis, fill: F.brass, cornerRadius: 0.8, gradient: F.lit(F.brass, 0.35, 0.4))
            F.rivet(&out, at: Point2D(x: support, y: truss.midY), radius: 1.1, cap: F.brassBright)
        }

        for (level, hooks) in beams.enumerated() {
            guard let first = hooks.first, let last = hooks.last else { continue }
            let y = first.beam, hangs = level > 0 ? y - pitch + 27 : ceiling + 2.4
            rod(support, hangs, y, true)
            for hook in hooks {
                rod(hook.rod, y, y + (hook.bears ? 8 : 11 + 5 * Float(hook.heat)), hook.pan.chosen)
                if hook.pan.isLink {
                    out.circle(.disk(Point2D(x: hook.rod, y: y + 13), 3.6), fill: F.rivetShadow)
                    out.circle(.disk(Point2D(x: hook.rod, y: y + 13), 2.8), fill: contrast ? F.ivory : F.brass, ringWidth: 1.2)
                }
            }
            let left = min(first.rod, support - 9), right = max(last.rod, support + 9)
            let bow = [Point2D(x: left, y: y), Point2D(x: support, y: y - 2.6), Point2D(x: right, y: y)]
            let lowerChord = [Point2D(x: left + 3, y: y + 1.6), Point2D(x: support, y: y + 0.6), Point2D(x: right - 3, y: y + 1.6)]
            if shadows { F.cast(&out, bow, width: 4.4, height: 2.8) }
            // Secondary cast-iron truss under-chord giving the steelyard beam machined depth.
            out.path(lowerChord, color: F.rivetShadow, width: 2.6)
            out.path(lowerChord, color: contrast ? F.ivory.opacity(0.65) : F.castIron, width: 1.3)
            // Primary ink-contoured oxidized-brass steelyard beam.
            for (color, gauge) in [(F.rivetShadow, Float(5.2)), (contrast ? F.ivory : F.brassDark, 3.8), (contrast ? F.ivory : F.brass, 2.4), (contrast ? F.ivory : F.brassBright, 0.9)] {
                out.path(bow, color: color, width: gauge)
            }
            // Riveted brass clevis knuckles at every suspension point along the beam.
            for x in Set(hooks.map(\.rod) + [left, right]) {
                let clevis = Rect2D(x: x - 2.8, y: y - 2.8, width: 5.6, height: 5.6)
                out.chamferRect(clevis.expanded(0.45), cut: 1.6, fill: F.rivetShadow)
                out.chamferRect(clevis, cut: 1.4, fill: contrast ? F.ivory : F.brass,
                                border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.45,
                                gradient: contrast ? nil : F.lit(F.brass, 0.35, 0.4))
                out.circle(.disk(Point2D(x: x, y: y), 1.05), fill: F.rivetShadow)
            }
            // Central triangular brass fulcrum knife-edge housing & ruby pivot jewel.
            let fulcrum = Rect2D(x: support - 4.4, y: y - 4.6, width: 8.8, height: 6.4)
            out.chamferRect(fulcrum.expanded(0.5), cut: 2.2, fill: F.rivetShadow)
            out.chamferRect(fulcrum, cut: 2.0, fill: contrast ? F.ivory : F.castIron,
                            border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.7)
            F.jewel(&out, at: Point2D(x: support, y: y - 1.6), radius: 1.35)
            for hook in hooks {
                if hook.bears { drawBalance(&out, hook, contrast: contrast, lowPower: lowPower) }
                let x = hook.rod + 13, room = hook.slot.maxX - x - 1
                out.plinthPlate(hook.title, Rect2D(x: x, y: y + 7, width: room, height: 10), metal: hook.plate, contrast: contrast, lowPower: lowPower)
                if !hook.value.isEmpty { out.plinthCounter(hook.value, Rect2D(x: x, y: y + 19.5, width: room, height: 9), contrast: contrast) }
            }
            support = hooks.first { $0.bears }?.rod ?? support
        }
    }

    /// Machined brass & blued-steel spring-balance dynamometer tube. Its rider sinks with the load (`drawRider`).
    private static func drawBalance(_ out: inout PrimitiveEmitter, _ hook: Hook, contrast: Bool, lowPower: Bool) {
        let tube = Rect2D(x: hook.rod - 4.6, y: hook.beam + 7, width: 9.2, height: 21)
        let slot = Rect2D(x: hook.rod - 2.1, y: tube.y + 2.4, width: 4.2, height: 16.2)
        if !contrast && !lowPower { F.cast(&out, tube, cornerRadius: 2, height: 2) }
        out.roundedRect(tube.expanded(0.6), fill: F.rivetShadow, cornerRadius: 2.2)
        out.roundedRect(tube, fill: contrast ? F.rivetShadow : F.castIron, cornerRadius: 1.8,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.8,
                        gradient: contrast ? nil : F.lit(F.castIron, 0.35, 0.45))
        // Turned brass top and bottom end-caps on the dynamometer barrel.
        for capY in [tube.y - 0.3, tube.maxY - 2.1] {
            let cap = Rect2D(x: tube.x - 0.5, y: capY, width: tube.width + 1.0, height: 2.4)
            out.roundedRect(cap.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.8)
            out.roundedRect(cap, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.6,
                            gradient: contrast ? nil : F.lit(F.brass, 0.38, 0.42))
        }
        out.roundedRect(slot, fill: F.rivetShadow, cornerRadius: 0.9)
        for i in 0..<5 {
            let y = slot.y + 1.5 + Float(i) * 3.2
            out.line(from: Point2D(x: slot.maxX + 0.3, y: y), to: Point2D(x: tube.maxX - 0.7, y: y),
                     color: contrast ? F.ivory : F.brassBright, width: 0.6, glow: 0)
        }
    }

    private static func drawRider(_ out: inout PrimitiveEmitter, _ hook: Hook, contrast: Bool) {
        let y = hook.beam + 10.5
        let collar = Rect2D(x: hook.rod - 3.6, y: y - 1.5, width: 7.2, height: 3.0)
        out.roundedRect(collar.expanded(0.45), fill: F.rivetShadow, cornerRadius: 0.9)
        out.roundedRect(collar, fill: HistoryPlinthLoad.metal(hook.heat, contrast: contrast), cornerRadius: 0.65)
        out.line(from: Point2D(x: collar.x + 1.0, y: y), to: Point2D(x: collar.maxX - 1.0, y: y),
                 color: F.rivetShadow, width: 0.65, glow: 0)
    }

    /// A machined horological steelyard counterweight / plumb-bob with bail eye, chamfered body, and calibration grooves.
    static func drawWeight(_ out: inout PrimitiveEmitter, at x: Float, _ top: Float, heat: Double, metal: ColorRGBA? = nil, contrast: Bool, lowPower: Bool = false, maxRadius: Float = 10.4) {
        let r = 3.0 + (maxRadius - 3.0) * Float(heat), color = metal ?? HistoryPlinthLoad.metal(heat, contrast: contrast)
        let block = Rect2D(x: x - r, y: top + 0.8, width: 2 * r, height: r * 1.32)
        if !contrast && !lowPower { F.cast(&out, block, cornerRadius: r * 0.25, height: 2.4) }
        // Suspension bail ring & turned brass neck collar.
        out.circle(.disk(Point2D(x: x, y: top - 1.4), 2.3), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: x, y: top - 1.4), 1.5), fill: contrast ? F.ivory : F.brass, ringWidth: 0.8)
        let neck = Rect2D(x: x - max(2.2, r * 0.45), y: top - 0.2, width: max(4.4, r * 0.9), height: 1.8)
        out.roundedRect(neck.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.6)
        out.roundedRect(neck, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.4)
        // Chamfered cast-metal counterweight body with cylindrical shading and dark ink outline.
        let cut = min(2.4, r * 0.34)
        out.chamferRect(block.expanded(0.6), cut: cut + 0.3, fill: contrast ? F.ivory : F.rivetShadow)
        out.chamferRect(block, cut: cut, fill: color, border: contrast ? F.rivetShadow : F.rivetShadow, borderWidth: 0.5,
                        gradient: contrast ? nil : LinearGradient(startColor: F.mix(color, F.ivory, 0.32),
                                                                  endColor: F.mix(color, F.rivetShadow, 0.58), angleRadians: 0.35))
        if !contrast {
            // Subtle vertical cylindrical highlight ridge on the left-facing shoulder.
            out.line(from: Point2D(x: block.x + block.width * 0.28, y: block.y + 1.2),
                     to: Point2D(x: block.x + block.width * 0.28, y: block.maxY - 1.2),
                     color: F.ivory.opacity(0.34), width: max(0.7, r * 0.14), glow: 0)
        }
        // Turned circumferential calibration grooves across the counterweight drum.
        for share: Float in [0.32, 0.68] {
            let gy = block.y + block.height * share
            out.line(from: Point2D(x: block.x + 0.8, y: gy), to: Point2D(x: block.maxX - 0.8, y: gy),
                     color: F.rivetShadow.opacity(0.72), width: 0.75, glow: 0)
            if !contrast {
                out.line(from: Point2D(x: block.x + 1.0, y: gy + 0.6), to: Point2D(x: block.maxX - 1.0, y: gy + 0.6),
                         color: F.ivory.opacity(0.24), width: 0.45, glow: 0)
            }
        }
        // Bottom brass plumb point.
        let tip = Rect2D(x: x - max(1.4, r * 0.24), y: block.maxY - 0.2, width: max(2.8, r * 0.48), height: 1.5)
        out.roundedRect(tip.expanded(0.3), fill: F.rivetShadow, cornerRadius: 0.5)
        out.roundedRect(tip, fill: contrast ? F.ivory : F.brassDark, cornerRadius: 0.4)
    }

    private static func drawWeight(_ out: inout PrimitiveEmitter, _ hook: Hook, contrast: Bool, lowPower: Bool) {
        drawWeight(&out, at: hook.rod, hook.beam + 12, heat: hook.heat, contrast: contrast, lowPower: lowPower)
    }

    // MARK: - The chosen process

    private func inspector(_ scales: HistoryScales, _ tree: ProcessTree, still: Bool) -> AnySwiftalView {
        guard let item = scales.path.last else { return AnySwiftalView(EmptyView()) }
        let size = size, contrast = contrast, lowPower = lowPower, plate = Rect2D(x: 9, y: Self.plateTop, width: size.width - 18, height: 39)
        let node = item.pids.count == 1 ? item.pids.first.flatMap { tree.nodes[$0] } : nil
        let origin = node.map { ProcessOrigin(tree: tree, node: $0) }
        let reading = scales.reading(item, tree), scale = scales.rows.scale
        let fault = node.map { ProcessTreeRows.fault($0, leaders: ProcessTreeRows.leaders(tree), strain: scale.strain) } ?? .none
        let title = node?.name ?? (item.section ? Self.origin(item, 92) : item.title), tag = ProcessHeat.tagText(fault)
        let facts = [node.map { "PID \($0.pid)" }, origin?.uptime, tag, item.id == "unknown" ? L10n.text("tree.unassigned", tree.unattributedCount) : nil].compactMap { $0 }, about = facts.joined(separator: " · "), shortAbout = facts.prefix(2).joined(separator: " · "), pid = facts.first ?? ""
        let name = min(92, CoreTextMeasurer.shared.measure(title, font: F.displayFont(8)).width + 8), aboutX: Float = plate.x + 6 + name + 5
        let route = node.map { tree.breadcrumb($0.pid) }, steps = route.map(Self.steps) ?? []
        let agent = origin?.agentTarget, source = agent == nil ? origin?.origin ?? "" : ""
        let bars = OriginMetric.allCases.map { metric in
            let own = node?.own.display(metric), total = reading.display(metric, total: true)
            return (metric: metric, texts: own.map { [Self.pair($0, total), total] } ?? [total], share: HistoryPlinthLoad.share(reading, metric, scale),
                    heat: HistoryPlinthLoad.heat(reading.value(metric), metric),
                    label: own.map { L10n.text("tree.values", metric.label, $0, total) } ?? metric.label + " " + L10n.text("tree.totalValue", total),
                    help: metric == .cpu ? L10n.text("tree.cpuScale", scale.logicalCores) : metric == .memory ? L10n.text("tree.memorySource") : L10n.text("tree.diskScale"))
        }
        let column = (plate.width - 12) / Float(bars.count), y = plate.y
        func bar(_ index: Int) -> Rect2D { Rect2D(x: plate.x + 6 + column * Float(index), y: y + 26.5, width: column - 4, height: 10) }
        // The chosen process is not in this reading any more.
        let gone = scales.isChosen || process.selected == nil ? "" : L10n.text("plinth.gone")
        let heading = [gone, title, about, route ?? "", origin?.origin ?? ""].filter { !$0.isEmpty }
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                F.machinedDeck(&out, plate, contrast: contrast, lowPower: lowPower, rivets: true)
                out.plinthPlate(title, Rect2D(x: plate.x + 6, y: y + 4, width: 92, height: 10.5), metal: fault == .none ? F.brassBright : F.rustBright, contrast: contrast, lowPower: lowPower)
                let room = Rect2D(x: aboutX, y: y + 4, width: plate.maxX - 83 - aboutX, height: 10.5)
                out.plinthText(PrimitiveEmitter.plinthFit([about, shortAbout, pid], room.width), room, size: 7, F.ivory)
                out.plinthText(source, Rect2D(x: plate.maxX - 79, y: y + 4, width: 73, height: 10.5), size: 7, F.parchment, alignment: .trailing)
                // Recessed engraved breadcrumb trough.
                let line = Rect2D(x: plate.x + 6, y: y + 16.5, width: plate.width - 12, height: 9.5)
                out.roundedRect(Rect2D(x: line.x - 1, y: line.y - 0.4, width: line.width + 2, height: line.height + 0.4),
                                fill: F.rivetShadow.opacity(contrast ? 0.95 : 0.72), cornerRadius: 1.2)
                if gone.isEmpty { out.plinthRoute(steps, line, F.parchment) } else { out.plinthText(gone, line, size: 7, F.amber) }
                for (index, entry) in bars.enumerated() {
                    let box = bar(index), track = Rect2D(x: box.x + 21, y: box.midY - 2.2, width: 18, height: 4.4)
                    out.plinthText(entry.metric.tag, Rect2D(x: box.x, y: box.y, width: 20, height: box.height), size: 6.5, F.parchment, bold: true)
                    F.slottedGauge(&out, track, fraction: Float(entry.share ?? 0),
                                   fill: HistoryPlinthLoad.metal(entry.heat, contrast: contrast), contrast: contrast, ticks: 5)
                    let window = Rect2D(x: track.maxX + 3.5, y: box.y + 0.5, width: box.maxX - track.maxX - 3.5, height: 9), small = F.instrumentFont(5.5)
                    let text = entry.texts.first { CoreTextMeasurer.shared.measure($0, font: small).width <= window.width - 3 } ?? entry.texts[entry.texts.count - 1]
                    out.plinthCounter(text, window, contrast: contrast)
                }
            }
            spoken("process.inspector", ([L10n.text("tree.selected")] + heading).joined(separator: ", "), Rect2D(x: plate.x, y: y, width: plate.width - 84, height: 27))
            bars.enumerated().map { index, entry in spoken("process.inspector." + entry.metric.rawValue, entry.label, bar(index), help: entry.help) }
            if let agent {
                place(HistoryKey(id: "process.originAgent", title: agent.displayName, size: Size2D(width: 74, height: 13), metal: F.verdigrisBright, contrast: contrast,
                                 focused: panel.focusedID == "process.originAgent", label: L10n.text("plinth.openAgent", agent.displayName)) { jumpToAgent(agent) },
                      plate.maxX - 79, y + 3)
            }
        })
    }

    /// The own reading and the one with all children. A unit that both have stands once.
    static func pair(_ own: String, _ total: String) -> String {
        func unit(_ text: String) -> Substring { text.drop { !$0.isLetter && $0 != "%" } }
        guard unit(own) == unit(total) else { return own.replacingOccurrences(of: "/s", with: "") + "/" + total }
        return own.dropLast(unit(own).count).trimmingCharacters(in: .whitespaces) + "/" + total
    }

    /// Names of the route without their process numbers. The spoken route has both.
    private static func steps(_ route: String) -> [String] {
        route.components(separatedBy: " › ").map { step in step.lastIndex(of: " ").map { String(step[..<$0]) } ?? step }
    }
}

extension PrimitiveEmitter {
    /// A way from an origin to a process. It loses its first steps before its last ones.
    mutating func plinthRoute(_ steps: [String], _ box: Rect2D, _ ink: ColorRGBA) {
        let font = HistoryFoundry.labelFont(6.5)
        var shown = steps[...], text = steps.joined(separator: " ▸ ")
        while shown.count > 1, CoreTextMeasurer.shared.measure(text, font: font).width > box.width {
            shown = shown.dropFirst()
            text = "… ▸ " + shown.joined(separator: " ▸ ")
        }
        plinthText(text, box, size: 6.5, ink)
    }
}

/// Weights whose hook is cut: processes that an ended session left behind.
struct HistoryLeftoverView: SwiftalView, HistoryPlinthBody {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let controller: SwiftalProcessController
    let terminate: @Sendable (OrphanReport.Row) -> Void

    private static let rowsPerPage = 4, rowTop: Float = 21, rowPitch: Float = 30

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private static func ink(_ result: AppModel.TerminationResult) -> ColorRGBA { result.isPending ? F.amber : result.isError ? F.rustBright : F.verdigrisBright }

    private var machine: AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower, report = panel.data.screen.orphans
        let results = OrphanDangerCard.partition(rows: report?.processes ?? [], results: Array(panel.data.screen.terminations.prefix(3)))
        // Outcomes of processes that are gone take the place of one row.
        let lines = results.unmatched, perPage = lines.isEmpty ? Self.rowsPerPage : Self.rowsPerPage - 1
        let all = report?.processes ?? [], pages = max(1, (all.count + perPage - 1) / perPage), page = process.page % pages
        let rows = Array(all.dropFirst(page * perPage).prefix(perPage)), hidden = report.map { max(0, $0.matched - $0.processes.count) } ?? 0
        let danger = OrphanDangerCard.isDanger(report), record = L10n.text("orphan.record")
        let title = report == nil ? L10n.text("orphan.loading") : L10n.text(danger ? "orphan.title" : "orphan.none")
            + (hidden > 0 ? " · " + L10n.text("orphan.more", hidden) : "")
        let coverage = report.map(OrphanCoverage.text), warns = report.flatMap(OrphanCoverage.tone) != nil
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            chassis([Self.rearWheel(size.width - 42, 118, 26, F.brass), Self.rearWheel(size.width - 90, 124, 19, F.copper, forward: false)])
            picture { out in
                out.plinthText(title, Rect2D(x: 12, y: 5, width: size.width - (pages > 1 ? 90 : 24), height: 13), size: 8, danger ? F.rustBright : F.verdigrisBright, bold: true)
                if let coverage {
                    F.machinedDeck(&out, Rect2D(x: 9, y: 147.5, width: size.width - 18, height: 39.5), contrast: contrast, lowPower: lowPower, rivets: true)
                    out.plinthLines(coverage, Rect2D(x: 14, y: 150.5, width: size.width - 28, height: 18), warns ? F.amber : F.parchment)
                }
                out.plinthText(record, Rect2D(x: 14, y: 170.5, width: size.width - 64, height: 14), F.ivory)
            }
            spoken("orphan.title", title, Rect2D(x: 12, y: 5, width: size.width - 90, height: 13))
            if let coverage { spoken("orphan.coverage", coverage, Rect2D(x: 14, y: 150.5, width: size.width - 28, height: 18)) }
            rows.enumerated().map { index, item in
                row(item, y: Self.rowTop + Float(index) * Self.rowPitch, result: results.byRow["\(item.pid)/\(item.name)"], at: report?.observedAt ?? .now)
            }
            lines.enumerated().map { index, result in
                outcome(result, Rect2D(x: 12, y: Self.rowTop + Float(rows.count) * Self.rowPitch + Float(index) * 10, width: size.width - 24, height: 10))
            }
            if pages > 1 {
                place(HistoryKey(id: "history.page", title: "\(page + 1)/\(pages) ▸", size: Size2D(width: 44, height: 14), contrast: contrast,
                                 focused: panel.focusedID == "history.page", label: L10n.text("plinth.next"),
                                 adjust: { step in controller.update(focus: "history.page") { $0.page = (page + step + pages) % pages } }) {
                    controller.update(focus: "history.page") { $0.page = (page + 1) % pages }
                }, size.width - 54, 5)
            }
            place(HistorySwitch(id: "orphan.record", on: process.closedPanel, contrast: contrast, focused: panel.focusedID == "orphan.record", label: record) {
                controller.update(focus: "orphan.record") { $0.closedPanel.toggle() }
            }, size.width - 47, 170.5)
        })
    }

    private func outcome(_ result: AppModel.TerminationResult, _ box: Rect2D) -> AnySwiftalView {
        let text = "\(result.name) (PID \(result.pid)): \(result.message)", ink = Self.ink(result), contrast = contrast
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                // Dark recessed strip ensures >= 5.8:1 contrast for rustBright error lines even over background wheel hubs.
                let strip = Rect2D(x: box.x - 2, y: box.y, width: box.width + 4, height: box.height)
                out.roundedRect(strip, fill: F.rivetShadow.opacity(contrast ? 1.0 : 0.92), cornerRadius: 1.2)
                out.plinthText(text, box, size: 7, ink)
            }
            spoken("orphan.result." + result.key, text, box)
        })
    }

    private func row(_ row: OrphanReport.Row, y: Float, result: AppModel.TerminationResult?, at date: Date) -> AnySwiftalView {
        let size = size, contrast = contrast, lowPower = lowPower, id = row.terminationFocusID, heat = HistoryPlinthLoad.heat(Double(row.memoryBytes), .memory)
        let text = Rect2D(x: 44, y: y + 14, width: size.width - 44 - 66, height: 11), whole = row.summary(at: date)
        let about = PrimitiveEmitter.plinthFit([whole, whole.components(separatedBy: " · ").dropLast().joined(separator: " · ")], text.width)
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            picture { out in
                out.plinthWell(Rect2D(x: 9, y: y, width: size.width - 18, height: Self.rowPitch - 3), contrast: contrast)
                // The severed suspension hook ends in mid-air above the orphaned counterweight (2.2 stem starts at y+2.2 so 1.1 cap clears 1.05 lip).
                let x: Float = 26, steel = F.mix(F.parchment, F.castIron, 0.35)
                out.line(from: Point2D(x: x, y: y + 2.2), to: Point2D(x: x, y: y + 3.8), color: F.rivetShadow, width: 2.2, glow: 0)
                out.line(from: Point2D(x: x, y: y + 2.2), to: Point2D(x: x, y: y + 3.8), color: steel, width: 1.2, glow: 0)
                out.line(from: Point2D(x: x - 2.4, y: y + 5.6), to: Point2D(x: x, y: y + 3.6), color: F.rustBright, width: 1.25, glow: 0)
                out.line(from: Point2D(x: x, y: y + 3.6), to: Point2D(x: x + 2.4, y: y + 5.6), color: F.rustBright, width: 1.25, glow: 0)
                HistoryScalesView.drawWeight(&out, at: x, y + 9.4, heat: heat, metal: contrast ? nil : F.mix(HistoryPlinthLoad.metal(heat, contrast: false), F.rustRed, 0.4), contrast: contrast, lowPower: lowPower, maxRadius: 8.6)
                out.plinthPlate(row.name, Rect2D(x: 44, y: y + 3, width: 96, height: 10), metal: F.rustBright, contrast: contrast, lowPower: lowPower)
                out.plinthText("PID \(row.pid)", Rect2D(x: 144, y: y + 3, width: size.width - 144 - 66, height: 10), size: 7, F.parchment)
                out.plinthText(result.map(\.message) ?? about, text, size: 7, result.map(Self.ink) ?? F.ivory)
            }
            spoken(id + ".details", whole, text, help: row.endedAt == nil ? L10n.text("orphan.estimate") : nil)
            if let result { spoken("orphan.result." + result.key, "\(result.name) (PID \(result.pid)): \(result.message)", Rect2D(x: 144, y: y + 3, width: 60, height: 10)) }
            place(HistoryKey(id: id, title: L10n.text("termination.action"), size: Size2D(width: 48, height: 15), metal: F.rustBright,
                             contrast: contrast, focused: panel.focusedID == id, label: L10n.text("termination.label", row.name, row.pid)) { terminate(row) }, size.width - 62, y + 6)
        })
    }
}

extension PrimitiveEmitter {
    /// Up to two lines.
    mutating func plinthLines(_ text: String, _ box: Rect2D, _ ink: ColorRGBA) {
        func width(_ text: String, _ size: Float) -> Float { CoreTextMeasurer.shared.measure(text, font: HistoryFoundry.labelFont(size)).width }
        guard width(text, 6.5) > box.width else { return plinthText(text, box, size: 7, ink) }
        // The last space that has room ends the first line when it doesn't strand a short prefix before long CJK text;
        // otherwise break at the last character that fits.
        func split(_ size: Float) -> (first: String, rest: String) {
            var end = text.startIndex, space: String.Index?
            for index in text.indices {
                if text[index] == " " { space = index }
                if width(String(text[...index]), size) > box.width { break }
                end = text.index(after: index)
            }
            var breakAt = end
            if let s = space {
                let firstBySpace = String(text[..<s])
                let restBySpace = text.dropFirst(firstBySpace.count).trimmingCharacters(in: .whitespaces)
                if width(restBySpace, size) <= box.width || width(firstBySpace, size) >= box.width * 0.55 {
                    breakAt = s
                }
            }
            let first = String(text[..<breakAt])
            return (first, text.dropFirst(first.count).trimmingCharacters(in: .whitespaces))
        }
        var lines = split(6.5)
        if width(lines.rest, 6.5) > box.width { lines = split(6) }
        let half = box.height / 2, size: Float = width(lines.first, 6.5) <= box.width && width(lines.rest, 6.5) <= box.width ? 6.5 : 6
        plinthText(lines.first, Rect2D(x: box.x, y: box.y, width: box.width, height: half), size: size, ink)
        plinthText(lines.rest, Rect2D(x: box.x, y: box.y + half, width: box.width, height: half), size: size, ink)
    }
}
