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
    static func metal(_ heat: Double, contrast: Bool) -> ColorRGBA {
        HistoryPhysicalLoad.temperColor(heat: max(0.43, heat), highContrast: contrast)
    }

    /// Part of the whole Mac, as in the process inspector of the CYDECK theme.
    static func share(_ reading: TreeMetrics, _ metric: OriginMetric, _ scale: ProcessScale) -> Double? {
        switch metric {
        case .cpu: reading.cpuPercent.flatMap { ProcessHeat.cpuFraction($0, logicalCores: scale.logicalCores) }
        case .memory: reading.memoryBytes.flatMap { ProcessHeat.memFraction($0, total: scale.memoryTotal) }
        case .disk: reading.diskBytesPerSecond.map { min(1, $0 / (100 * 1_048_576)) }
        }
    }
}

/// Tree weight and ancestor resolution model shared by DEM `PROC` drill-down cartridges and keyboard navigation.
struct HistoryScales: Sendable {
    struct Pan: Sendable {
        let item: TreeItem
        var rest = 0
        let reading: TreeMetrics
        let chosen: Bool
        var isLink: Bool { rest == 0 && item.link }
    }

    static let panLimit = 4, beamLimit = 3
    private static let origins: Set<String> = ["agents", "hosts", "unknown"]

    let rows: ProcessTreeRows
    let path: [TreeItem]
    let beams: [[Pan]]
    let isChosen: Bool
    private let children: [String: [TreeItem]]
    private let byID: [String: TreeItem]
    private let bearers: Set<Int32>

    init(_ tree: ProcessTree, _ state: SwiftalProcessPanelState, scale: ProcessScale = .init()) {
        func rows(_ expanded: Set<String>) -> ProcessTreeRows {
            ProcessTreeRows(tree: tree, metric: state.metric, scale: scale, filter: "all", expanded: expanded)
        }
        func hang(_ selected: String?, _ more: [String] = []) -> [TreeItem] {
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

    static func place(of id: String, _ tree: ProcessTree, _ metric: OriginMetric) -> (expand: [String], select: String)? {
        let link = id.range(of: "/link/", options: .backwards), group = link == nil ? id.range(of: "/group/", options: .backwards) : nil
        let identity = link.map { String(id[$0.upperBound...]) } ?? group.map { String(id[..<$0.lowerBound]) } ?? id
        return tree.nodes.values.first { $0.identity == identity }.flatMap { ProcessTreeRows.reveal($0.pid, in: tree, metric: metric) }
    }

    static func pids(_ item: TreeItem, _ tree: ProcessTree) -> [Int32] {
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

/// Pure 5-row multi-level drill-down model for DEM's unified `240 pt` `PROC` cartridge rack.
/// Drives mouse clicks, keyboard arrows, hang/trace reveal, AX disclosure, and `HistoryPlinth.bayHeight` from ONE visible hierarchy.
struct HistoryProcDrilldown: Sendable {
    struct Entry: Sendable {
        let id: String
        let item: TreeItem?
        let title: String
        let subtitle: String
        let valueText: String
        let share: Float
        let heat: Double
        let accent: ColorRGBA
        /// Pure container/section row (`agents`, `hosts`, `unknown`, `other`, `/group/…`) where clicking drills directly in.
        let isGroup: Bool
        /// True when this row has child rows in the live tree that can be drilled into (sections AND expandable parent processes).
        let canDrill: Bool
        let isOverflow: Bool
        let isFault: Bool
        let isAgent: Bool
        let node: ProcessTree.Node?
        let reading: TreeMetrics
        let label: String
    }

    static let rowLimit = HistoryProcessBayGeometry.rowCount // 5
    private static let origins: Set<String> = ["agents", "hosts", "unknown"]

    let metric: OriginMetric
    let drilledGroupID: String?
    let drilledParentID: String?
    let drilledGroupTitle: String?
    let entries: [Entry]
    /// Ordered IDs of every candidate at the current drill level across all pages.
    let allCandidateIDs: [String]
    let totalPages: Int
    let currentPage: Int
    let selectedEntryIndex: Int?

    /// Shared normalization path run on tree replacement, metric switches, tab toggles, settings/review changes, and stow.
    /// Resolves process liveness across the full tree BEFORE checking parent membership so two-to-one leaf regrouping
    /// or reparenting re-reveals the still-live process instead of falsely marking it ended.
    static func normalize(_ state: inout SwiftalProcessPanelState, in tree: ProcessTree?) {
        guard let tree else {
            state.drilledGroupID = nil
            state.selected = nil
            state.page = 0
            return
        }
        // Clear typed `goneTarget` whenever the exact validated `(pid, startToken)` or live row identity returns.
        if let gone = state.goneTarget,
           tree.nodes.values.contains(where: { gone.matches($0) }) {
            state.goneTarget = nil
        }

        // Resolve live selected process across the full tree BEFORE checking parent membership.
        if let sel = state.selected,
           let liveNode = tree.nodes.values.first(where: { $0.identity == sel }) {
            let probe = HistoryProcDrilldown(tree: tree, state: state)
            if state.drilledGroupID != nil && probe.drilledGroupID == nil || !probe.allCandidateIDs.contains(sel) {
                if let path = ProcessTreeRows.reveal(liveNode.pid, in: tree, metric: state.metric) {
                    state.goneTarget = nil
                    state.drilledGroupID = path.expand.last
                    state.expanded.formUnion(path.expand)
                    state.selected = path.select
                    let refreshed = HistoryProcDrilldown(tree: tree, state: state)
                    if let idx = refreshed.allCandidateIDs.firstIndex(of: path.select) {
                        state.page = idx / Self.rowLimit
                    } else {
                        state.page = 0
                    }
                    return
                }
            }
        }

        var model = HistoryProcDrilldown(tree: tree, state: state)
        if state.drilledGroupID != nil && model.drilledGroupID == nil {
            if let prevSel = state.selected, state.goneTarget == nil {
                state.goneTarget = .row(prevSel)
            }
            state.drilledGroupID = nil
            state.selected = nil
            state.page = 0
            model = HistoryProcDrilldown(tree: tree, state: state)
        }
        state.page = model.currentPage
        if let sel = state.selected {
            if !model.allCandidateIDs.contains(sel) {
                if state.goneTarget == nil {
                    state.goneTarget = .row(sel)
                }
                state.selected = nil
            } else if model.selectedEntryIndex == nil {
                // Keep selection and visible page in lockstep (zero phantom `+30 pt` strip when sorted off-page).
                state.selected = nil
            }
        }
    }

    /// Computes the exact parent level, restored parent page index, and visible focus ID when stepping up from a drilled group.
    static func stepUp(from state: SwiftalProcessPanelState, in tree: ProcessTree)
        -> (parentID: String?, page: Int, focusID: String) {
        let current = HistoryProcDrilldown(tree: tree, state: state)
        guard let returningID = current.drilledGroupID else {
            return (nil, 0, "history.key.trace")
        }
        let parentID = current.drilledParentID
        var probe = state
        probe.drilledGroupID = parentID
        probe.selected = nil
        probe.page = 0
        let parentModel = HistoryProcDrilldown(tree: tree, state: probe)
        let perPage = (parentID == nil && parentModel.allCandidateIDs.count > Self.rowLimit)
            ? (Self.rowLimit - 1)
            : Self.rowLimit
        if let idx = parentModel.allCandidateIDs.firstIndex(of: returningID) {
            let targetPage = idx / max(1, perPage)
            return (parentID, targetPage, "process.tree." + returningID)
        }
        let fallback = parentModel.entries.first.map {
            $0.isOverflow ? "history.proc.more" : "process.tree." + $0.id
        } ?? (parentID != nil ? "history.proc.back" : "history.key.trace")
        return (parentID, 0, fallback)
    }

    /// Computes the exact ancestor chain expanded to reach `groupID` so AX disclosure matches visible rows 1:1.
    private static func resolveExpansion(for groupID: String?, in tree: ProcessTree,
                                         metric: OriginMetric, scale: ProcessScale,
                                         seededExpanded: Set<String>) -> (rows: ProcessTreeRows, group: TreeItem?, ancestors: Set<String>) {
        guard let groupID else {
            let rows = ProcessTreeRows(tree: tree, metric: metric, scale: scale, filter: "all", expanded: origins)
            return (rows, nil, [])
        }
        var expanded = origins.union(seededExpanded)
        expanded.insert(groupID)
        if groupID == "other" { expanded.insert("unknown") }
        if let place = HistoryScales.place(of: groupID, tree, metric) {
            expanded.formUnion(place.expand)
            expanded.insert(place.select)
        }
        let full = ProcessTreeRows(tree: tree, metric: metric, scale: scale, filter: "all", expanded: expanded)
        guard let group = full.items.first(where: { $0.id == groupID && $0.expandable && !$0.link }) else {
            let rows = ProcessTreeRows(tree: tree, metric: metric, scale: scale, filter: "all", expanded: origins)
            return (rows, nil, [])
        }
        let byID = Dictionary(full.items.map { ($0.id, $0) }) { first, _ in first }
        var chain: Set<String> = [group.id]
        var cursor = group.parent
        var guardCount = 0
        while let parent = cursor, guardCount < 80 {
            chain.insert(parent)
            cursor = byID[parent]?.parent
            guardCount += 1
        }
        // Build the rows with ONLY the active ancestor chain expanded so child rows report collapsed in AX.
        let visible = ProcessTreeRows(tree: tree, metric: metric, scale: scale, filter: "all", expanded: chain)
        let resolvedGroup = visible.items.first(where: { $0.id == groupID }) ?? group
        return (visible, resolvedGroup, chain)
    }

    init(tree: ProcessTree, state: SwiftalProcessPanelState, scale: ProcessScale = .init(), strain: SystemStrain = SystemStrain(nil)) {
        let metric = state.metric
        self.metric = metric
        let bearers = tree.hostBearers
        let leaders = ProcessTreeRows.leaders(tree)
        let resolved = Self.resolveExpansion(for: state.drilledGroupID, in: tree, metric: metric,
                                             scale: scale, seededExpanded: state.expanded)
        let allRows = resolved.rows
        let byParent = Dictionary(grouping: allRows.items) { $0.parent ?? "" }

        func weightOf(_ item: TreeItem) -> TreeMetrics {
            tree.weight(HistoryScales.pids(item, tree), bearers: bearers)
        }
        func numericWeight(_ item: TreeItem) -> Double {
            weightOf(item).value(metric) ?? 0
        }
        func shortTitle(_ item: TreeItem) -> String {
            if item.id == "agents" { return PanelStratum.agents.title }
            if let node = item.pids.first.flatMap({ tree.nodes[$0] }), !item.section, item.pids.count == 1 {
                return node.name
            }
            let parts = item.title.components(separatedBy: " · ")
            return parts.first ?? item.title
        }

        // Drilled-down level (supports top-level sections AND nested expandable groups/processes cleanly).
        if let group = resolved.group {
            let groupID = group.id
            self.drilledGroupID = groupID
            self.drilledParentID = group.parent
            self.drilledGroupTitle = shortTitle(group)

            let candidates = (byParent[groupID] ?? [])
                .filter { !$0.link && (!$0.section || $0.expandable) }
                .sorted { (numericWeight($0), $1.id) > (numericWeight($1), $0.id) }
            self.allCandidateIDs = candidates.map(\.id)

            let totalP = max(1, (candidates.count + Self.rowLimit - 1) / Self.rowLimit)
            let page = min(max(0, state.page), totalP - 1)
            self.totalPages = totalP
            self.currentPage = page

            let slice = Array(candidates.dropFirst(page * Self.rowLimit).prefix(Self.rowLimit))
            let maxVal = max(0.001, candidates.map(numericWeight).max() ?? 1)
            let selectedID = state.selected
            var selRowIdx: Int?
            self.entries = slice.enumerated().map { idx, item in
                let reading = weightOf(item)
                let val = reading.value(metric) ?? 0
                let share = Float(min(1, max(0.04, val / maxVal)))
                let heat = HistoryPlinthLoad.heat(val, metric)
                let isPureGroup = item.section || item.pids.count > 1
                let node = isPureGroup ? nil : item.pids.first.flatMap { tree.nodes[$0] }
                let fault: ComponentFault = node.map { ProcessTreeRows.fault($0, leaders: leaders, strain: strain) } ?? .none
                let isAgent = node.map { tree.agents.contains($0.pid) } ?? (groupID == "agents")
                let name = isPureGroup ? shortTitle(item) : (node?.name ?? item.title)
                let tag = ProcessHeat.tagText(fault)
                let subtitle: String
                if isPureGroup {
                    let count = HistoryScales.pids(item, tree).count
                    let parts = item.title.components(separatedBy: " · ")
                    subtitle = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : L10n.text("orphan.badge", count)
                } else {
                    let subParts = [node.map { "PID \($0.pid)" }, tag].compactMap { $0 }
                    subtitle = subParts.isEmpty ? "" : subParts.joined(separator: " · ")
                }
                let accent: ColorRGBA = fault != .none ? F.rustBright : (isAgent ? F.verdigrisBright : (heat >= 0.6 ? F.amberWarm : F.brass))
                if item.id == selectedID && !isPureGroup { selRowIdx = idx }
                return Entry(
                    id: item.id,
                    item: item,
                    title: name,
                    subtitle: subtitle,
                    valueText: reading.display(metric, total: true),
                    share: share,
                    heat: heat,
                    accent: accent,
                    isGroup: isPureGroup,
                    canDrill: item.expandable && !item.link,
                    isOverflow: false,
                    isFault: fault != .none,
                    isAgent: isAgent,
                    node: node,
                    reading: reading,
                    label: allRows.accessibilityLabel(item, leaders: leaders, total: reading)
                )
            }
            self.selectedEntryIndex = selRowIdx
            return
        }

        // Top-level origin groups (`parent == nil`) sorted by active metric weight.
        // AX rows have empty expanded set at top level so every top group accurately reports collapsed.
        let topAXRows = ProcessTreeRows(tree: tree, metric: metric, scale: scale, filter: "all", expanded: [])
        let topSections = allRows.items.filter { $0.parent == nil && (!$0.section || $0.expandable) }
        self.drilledGroupID = nil
        self.drilledParentID = nil
        self.drilledGroupTitle = nil
        self.selectedEntryIndex = nil

        let sortedGroups = topSections.sorted { (numericWeight($0), $1.id) > (numericWeight($1), $0.id) }
        self.allCandidateIDs = sortedGroups.map(\.id)
        let maxVal = max(0.001, sortedGroups.map(numericWeight).max() ?? 1)

        if sortedGroups.count <= Self.rowLimit {
            self.totalPages = 1
            self.currentPage = 0
            self.entries = sortedGroups.map { item in
                let reading = weightOf(item)
                let val = reading.value(metric) ?? 0
                let share = Float(min(1, max(0.05, val / maxVal)))
                let heat = HistoryPlinthLoad.heat(val, metric)
                let kids = (byParent[item.id] ?? []).filter { !$0.link }
                let count = max(kids.count, HistoryScales.pids(item, tree).count)
                let parts = item.title.components(separatedBy: " · ")
                let sub = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : L10n.text("orphan.badge", count)
                let isAgent = item.id == "agents"
                let accent: ColorRGBA = isAgent ? F.verdigrisBright : (heat >= 0.6 ? F.amberWarm : F.brass)
                return Entry(
                    id: item.id,
                    item: item,
                    title: shortTitle(item),
                    subtitle: sub,
                    valueText: reading.display(metric, total: true),
                    share: share,
                    heat: heat,
                    accent: accent,
                    isGroup: true,
                    canDrill: item.expandable,
                    isOverflow: false,
                    isFault: false,
                    isAgent: isAgent,
                    node: nil,
                    reading: reading,
                    label: topAXRows.accessibilityLabel(item, leaders: leaders, total: reading)
                )
            }
        } else {
            let pageSize = Self.rowLimit - 1
            let pages = max(1, (sortedGroups.count + pageSize - 1) / pageSize)
            let page = min(max(0, state.page), pages - 1)
            self.totalPages = pages
            self.currentPage = page
            let shown = Array(sortedGroups.dropFirst(page * pageSize).prefix(pageSize))
            let rest = Array(sortedGroups.prefix(page * pageSize)) + Array(sortedGroups.dropFirst(page * pageSize + shown.count))
            var list: [Entry] = shown.map { item in
                let reading = weightOf(item)
                let val = reading.value(metric) ?? 0
                let share = Float(min(1, max(0.05, val / maxVal)))
                let heat = HistoryPlinthLoad.heat(val, metric)
                let kids = (byParent[item.id] ?? []).filter { !$0.link }
                let count = max(kids.count, HistoryScales.pids(item, tree).count)
                let isAgent = item.id == "agents"
                let accent: ColorRGBA = isAgent ? F.verdigrisBright : (heat >= 0.6 ? F.amberWarm : F.brass)
                return Entry(
                    id: item.id,
                    item: item,
                    title: shortTitle(item),
                    subtitle: L10n.text("orphan.badge", count),
                    valueText: reading.display(metric, total: true),
                    share: share,
                    heat: heat,
                    accent: accent,
                    isGroup: true,
                    canDrill: item.expandable,
                    isOverflow: false,
                    isFault: false,
                    isAgent: isAgent,
                    node: nil,
                    reading: reading,
                    label: topAXRows.accessibilityLabel(item, leaders: leaders, total: reading)
                )
            }
            let restReading = tree.weight(rest.flatMap { HistoryScales.pids($0, tree) }, bearers: bearers)
            let restVal = restReading.value(metric) ?? 0
            list.append(Entry(
                id: "history.proc.more",
                item: nil,
                title: "+\(rest.count)",
                subtitle: L10n.text("plinth.next"),
                valueText: restReading.display(metric, total: true),
                share: Float(min(1, max(0.05, restVal / maxVal))),
                heat: HistoryPlinthLoad.heat(restVal, metric),
                accent: F.brass,
                isGroup: true,
                canDrill: false,
                isOverflow: true,
                isFault: false,
                isAgent: false,
                node: nil,
                reading: restReading,
                label: [L10n.text("tree.other", rest.count), L10n.text("tree.totalValue", restReading.display(metric, total: true)), L10n.text("plinth.next")].joined(separator: ", ")
            ))
            self.entries = list
        }
    }
}

extension SwiftalProcessController {
    @MainActor
    func hang(_ item: TreeItem, tree: ProcessTree, follows: Bool = true) {
        guard !item.link || !follows else { return activate(item, tree: tree) }
        let above = HistoryScales(tree, state.peek()).ancestors(of: item)
        update(focus: "process.tree." + item.id) {
            $0.selected = item.id
            $0.expanded.formUnion(above + [item.id])
        }
    }
}

// MARK: - Unified 240 pt PROC Drill-Down Cartridge Bay

struct HistoryScalesView: SwiftalView {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let controller: SwiftalProcessController
    let bayHeight: Float
    let onClose: @Sendable () -> Void
    let jumpToAgent: @Sendable (AgentTarget) -> Void

    /// Returns the full localized ended status when it fits without ellipsis, otherwise the concise `plinth.goneShort`
    /// label so the outcome never disappears in narrow or paged header subtitle slots (full text remains in AX).
    static func visibleGoneText(forWidth width: Float) -> String {
        PrimitiveEmitter.plinthFit([L10n.text("plinth.gone"), L10n.text("plinth.goneShort")], width, least: 4.8)
    }

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private var machine: AnySwiftalView {
        let bay = HistoryBay(panel, height: bayHeight), size = bay.size
        let contrast = bay.contrast, lowPower = bay.lowPower, metric = process.metric
        let hL = HistoryPlinth.headerLeftRect
        let hC = HistoryPlinth.headerCenterRect
        let hR = HistoryPlinth.headerRightRect
        let orphanCount = panel.data.screen.orphans?.matched ?? 0
        let tree = panel.data.screen.tree
        let scale = ProcessScale(panel.data)
        let model = tree.map { HistoryProcDrilldown(tree: $0, state: process, scale: scale, strain: panel.data.strain) }
        let drilledTitle = model?.drilledGroupTitle
        let selectedIdx = model?.selectedEntryIndex

        // Compute row Y & heights (expanding the selected child row by +30 pt for inline trace inspection).
        var rowYs: [Float] = []
        var rowHs: [Float] = []
        var cursor = HistoryPlinth.firstRowY
        for i in 0..<HistoryProcDrilldown.rowLimit {
            let expanded = selectedIdx == i
            let h = HistoryPlinth.rowHeight + (expanded ? HistoryPlinth.inlineTraceStripHeight : 0)
            rowYs.append(cursor)
            rowHs.append(h)
            cursor += h + HistoryPlinth.rowGap
        }
        let ys = rowYs, hs = rowHs

        let focusedMetric: OriginMetric? = OriginMetric.allCases.first { panel.focusedID == "process.sort." + $0.rawValue }
        let backRect = Rect2D(x: hC.x + 22, y: hC.y + 3.0, width: hC.width - 25.5, height: 14.5)
        let leftoverRect = Rect2D(x: hC.x + 52, y: hC.y + 3.0, width: 44.5, height: 14.0)
        let pageRect = Rect2D(x: hC.maxX - 24, y: hC.y + 17.5, width: 21, height: 10)

        let selectedEntry = selectedIdx.flatMap { model?.entries[$0] }
        let selectedNode = selectedEntry?.node
        let selectedOrigin = selectedNode.flatMap { node in tree.map { ProcessOrigin(tree: $0, node: node) } }
        let selectedAgent = selectedOrigin?.agentTarget

        let isGone = tree != nil && (process.goneTarget != nil || (process.selected != nil && model?.allCandidateIDs.contains(process.selected!) != true))
        let hasDrilledNext = drilledTitle != nil && (model?.totalPages ?? 1) > 1
        // Always reserve `pageRect` width whenever the Next button is drawn so `Next` NEVER overpaints the gone subtitle.
        let drilledSubWidth: Float = hasDrilledNext ? (pageRect.x - (hC.x + 21) - 2.5) : (hC.width - 23)
        let drilledSubRect = Rect2D(x: hC.x + 21, y: hC.y + 18.0, width: drilledSubWidth, height: 9.0)
        let topSubRect = Rect2D(x: hC.x + 21, y: hC.y + 17.5, width: hC.width - 23, height: 9.0)

        let inlineRange: ClosedRange<Float>? = selectedIdx.map { idx in
            let baseH = HistoryPlinth.rowHeight
            return (ys[idx] + baseH)...(ys[idx] + hs[idx])
        }
        let still = panel.theme.options.reduceMotion || lowPower
        let headerGearRotor = still ? GPURotor() : panel.trains.rotor(.rear, teeth: 10, forward: true)

        let scalePoiseOverlay: (() -> AnySwiftalView)? = !still ? {
            AnySwiftalView(ZStack(alignment: .topLeading) {
                (0..<HistoryProcDrilldown.rowLimit).map { i -> AnySwiftalView in
                    guard let model, i < model.entries.count else { return AnySwiftalView(EmptyView()) }
                    let entry = model.entries[i]
                    let rC = HistoryPlinth.rowCenterRect(y: ys[i], height: HistoryPlinth.rowHeight)
                    let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: HistoryPlinth.rowHeight - 6.0)
                    let rest = Self.poiseGeometry(in: chamber, share: 0)
                    let live = Self.poiseGeometry(in: chamber, share: entry.share)
                    let beamCol = contrast ? F.ivory : HistoryPlinthLoad.metal(entry.heat, contrast: false)
                    return AnySwiftalView(Surface3D(id: HistoryGlideDrive.prefix + "scale.\(i)",
                                                    transform: Transform3D(translation: SIMD3(live.wx - rest.wx, live.wy - rest.wy, 0))) {
                        bay.canvas { out in
                            Self.drawPoiseCounterweight(&out, wx: rest.wx, wy: rest.wy, chamberMaxY: chamber.maxY,
                                                        heat: entry.heat, beamCol: beamCol, accent: entry.accent,
                                                        contrast: contrast)
                        }
                    })
                }
            }.frame(width: size.width, height: size.height, alignment: .topLeading))
        } : nil

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            bay.picture(rackRows: HistoryProcDrilldown.rowLimit, inlineRange: inlineRange, bodyOverlay: scalePoiseOverlay) { out in
                // Vertical guide rails linking the 5 cartridges into one rigid 240 pt rack
                let lastBottom = (ys.last ?? HistoryPlinth.firstRowY) + (hs.last ?? HistoryPlinth.rowHeight)
                for rx: Float in [HistoryPlinth.leftWidth + 12, HistoryPlinth.leftWidth + HistoryPlinth.centerWidth - 12] {
                    F.girder(&out, Point2D(x: rx, y: hC.maxY - 1), Point2D(x: rx, y: lastBottom), width: 2.2)
                }

                // Header Left: 3-detent CPU · MEM · DISK brass shift gate
                F.bayMetricShiftGate(&out, rect: hL, active: metric, focusedMetric: focusedMetric, contrast: contrast)

                // Header Center: live GPU gear + PROC / back-up latch + integrated `남은 N` lever
                F.bayChassisPlate(&out, hC, rim: contrast ? F.ivory : (drilledTitle != nil ? F.amberWarm : F.brassBright), contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.x, y: hC.midY, height: hC.height - 8, contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.maxX, y: hC.midY, height: hC.height - 8, contrast: contrast)
                F.bayMiniGear(&out, center: Point2D(x: hC.x + 12.0, y: hC.midY), radius: 7.4, teeth: 10,
                              color: drilledTitle != nil ? F.amberWarm : F.brassBright, contrast: contrast,
                              rotor: headerGearRotor, pawlLocked: still)

                if let drilledTitle {
                    // Drilled-down back-up latch (`▴ <group>`)
                    F.bayMachinedLever(&out, title: "▴ " + drilledTitle, rect: backRect, metal: F.amberWarm,
                                       down: false, focused: panel.focusedID == "history.proc.back",
                                       contrast: contrast, fontSize: 6.4)
                    let subText = isGone
                        ? Self.visibleGoneText(forWidth: drilledSubRect.width)
                        : (hasDrilledNext
                           ? "\(metric.tag) · \((model?.currentPage ?? 0) + 1)/\(model?.totalPages ?? 1)"
                           : L10n.text("bay.topProcesses"))
                    out.plinthText(subText, drilledSubRect,
                                   size: 5.8, least: 4.8, isGone ? (contrast ? F.ivory : F.amber) : (contrast ? F.ivory : F.parchment))
                    if hasDrilledNext {
                        F.bayMachinedLever(&out, title: "▸", rect: pageRect, metal: F.brass,
                                           focused: panel.focusedID == "history.page", contrast: contrast, fontSize: 6.2)
                    }
                } else {
                    out.plinthPlate("PROC", Rect2D(x: hC.x + 22, y: hC.y + 3.5, width: 28, height: 11.5),
                                    alignment: .leading, metal: F.brassBright, contrast: contrast, lowPower: lowPower)
                    let leftTitle = L10n.text("orphan.badge", orphanCount)
                    let fittedLeft = PrimitiveEmitter.plinthFit([L10n.text("plinth.leftovers", orphanCount), leftTitle], leftoverRect.width - 3, least: 5.4)
                    F.bayMachinedLever(&out, title: fittedLeft, rect: leftoverRect,
                                       metal: orphanCount > 0 ? F.rustBright : F.brass,
                                       down: false, focused: panel.focusedID == "history.leftovers",
                                       contrast: contrast, fontSize: 5.8)
                    let sub = isGone ? Self.visibleGoneText(forWidth: topSubRect.width) : "\(metric.tag) · " + L10n.text("bay.topProcesses")
                    out.plinthText(sub, topSubRect,
                                   size: 5.8, least: 4.8, isGone ? (contrast ? F.ivory : F.amber) : (contrast ? F.ivory : F.parchment))
                }

                // Header Right: flush copper `수납` release latch
                F.bayStowLatch(&out, rect: hR, focused: panel.focusedID == "history.plinth.close", contrast: contrast)

                // 5 Cartridge Rows (`88 + 100 + 52 pt`)
                for i in 0..<HistoryProcDrilldown.rowLimit {
                    let y = ys[i], rowH = hs[i], baseH = HistoryPlinth.rowHeight
                    let rL = HistoryPlinth.rowLeftRect(y: y, height: baseH)
                    let rC = HistoryPlinth.rowCenterRect(y: y, height: baseH)
                    let rR = HistoryPlinth.rowRightRect(y: y, height: baseH)
                    let entry = (model != nil && i < (model?.entries.count ?? 0)) ? model?.entries[i] : nil
                    let isSelected = selectedIdx == i
                    let rowRim: ColorRGBA = contrast ? F.ivory
                        : isSelected ? F.amberWarm
                        : (entry?.isFault == true ? F.rustBright : F.brassDark)

                    if isSelected {
                        // Unified expanded chassis wrapping the cartridge + tucked inline trace strip
                        F.bayChassisPlate(&out, Rect2D(x: 0, y: y, width: HistoryPlinth.bayWidth, height: rowH),
                                          rim: contrast ? F.ivory : F.amberWarm, contrast: contrast)
                    }

                    F.bayChassisPlate(&out, rL, rim: rowRim, contrast: contrast)
                    F.bayChassisPlate(&out, rC, rim: contrast ? F.ivory : (isSelected ? F.amberWarm : F.brass), contrast: contrast)
                    F.bayChassisPlate(&out, rR, rim: rowRim, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.x, y: rC.midY, height: baseH - 8, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.maxX, y: rC.midY, height: baseH - 8, contrast: contrast)

                    if let entry {
                        // Left 88 pt: rank medallion + dark nameplate + drill chevron
                        let badgeText = entry.isFault ? "!" : (entry.isOverflow ? "+" : "\(i + 1)")
                        F.bayRankMedallion(&out, center: Point2D(x: rL.x + 10.5, y: rL.midY),
                                           text: badgeText, accent: entry.accent, contrast: contrast)
                        let plate = Rect2D(x: rL.x + 19, y: rL.y + 3.2, width: rL.width - 22.8, height: baseH - 6.4)
                        out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8,
                                        border: contrast ? F.ivory.opacity(0.8) : (isSelected ? F.amberWarm : F.brassDark), borderWidth: 0.7)
                        let showChevron = entry.isGroup || entry.canDrill
                        let titleRoom = plate.width - (showChevron ? 12.5 : 5.5)
                        out.plinthText(entry.title, Rect2D(x: plate.x + 3.0, y: plate.y + 1.5, width: titleRoom, height: 11.0),
                                       size: 7.1, least: 5.6, F.ivory, bold: true)
                        if !entry.subtitle.isEmpty {
                            let subInk: ColorRGBA = contrast ? F.ivory
                                : entry.isFault ? F.rustBright
                                : entry.isAgent ? F.verdigrisBright : F.parchment
                            out.plinthText(entry.subtitle, Rect2D(x: plate.x + 3.0, y: plate.y + 13.0, width: plate.width - (showChevron && !entry.isGroup ? 13.0 : 6.0), height: 8.8),
                                           size: 5.8, least: 5.2, subInk)
                        }
                        if showChevron {
                            let chevronFrame = Rect2D(x: plate.maxX - 10.5, y: plate.y + 2.0, width: 9.0, height: plate.height - 4.0)
                            if !entry.isGroup && panel.focusedID == "process.disclose." + entry.id {
                                out.roundedRect(chevronFrame, fill: contrast ? F.ivory : F.amberWarm, cornerRadius: 1.2)
                            }
                            out.emit(TextRun(text: "▸", frame: chevronFrame,
                                             font: F.instrumentFont(6.5, weight: .bold),
                                             color: (!entry.isGroup && panel.focusedID == "process.disclose." + entry.id)
                                                ? F.rivetShadow
                                                : (contrast ? F.ivory : F.brassBright),
                                             alignment: .center, lineLimit: 1))
                        }

                        // Center 100 pt: Horizontal brass beam-scale & hanging counterweight gauge
                        let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: baseH - 6.0)
                        Self.drawBeamScaleChamber(&out, in: chamber, share: entry.share, heat: entry.heat,
                                                  accent: entry.accent, selected: isSelected,
                                                  drawPoise: still, contrast: contrast)

                        // Right 52 pt: Mechanical odometer drum window
                        let ink: ColorRGBA = entry.isFault ? F.rustBright : (entry.heat >= 0.6 ? F.amber : F.ivory)
                        F.bayOdometerWindow(&out, rect: rR, text: entry.valueText, ink: ink, contrast: contrast,
                                            highlightBorder: isSelected ? F.amberWarm : nil)

                        // Tucked inline trace inspection strip inside the expanded selected child cartridge (+30 pt)
                        if isSelected, let tree {
                            let strip = Rect2D(x: 4.0, y: y + baseH + 1.0, width: HistoryPlinth.bayWidth - 8.0, height: HistoryPlinth.inlineTraceStripHeight - 3.0)
                            Self.drawInlineTraceStrip(&out, in: strip, entry: entry, tree: tree, scale: scale,
                                                      agent: selectedAgent, focusedAgent: panel.focusedID == "process.originAgent",
                                                      contrast: contrast)
                        }
                    } else if i == 0 {
                        // Loading or empty tree message cleanly framed inside Row 0
                        let msg = tree == nil ? L10n.text("origin.loading") : L10n.text("tree.all")
                        let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: baseH - 6.0)
                        out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 1.8,
                                        border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
                        out.plinthText(msg, chamber.expanded(-2), size: 6.4, contrast ? F.ivory : F.parchment, alignment: .center)
                        F.bayOdometerWindow(&out, rect: rR, text: "—", ink: F.parchment, contrast: contrast)
                    } else {
                        // Clean resting empty cartridge slot: physical ribbed cast-iron blanking plate
                        let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: baseH - 6.0)
                        out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 1.8,
                                        border: contrast ? F.ivory.opacity(0.6) : F.brassDark.opacity(0.6), borderWidth: 0.65)
                        F.bayBlankingSlot(&out, chamber: chamber, contrast: contrast)
                        F.bayOdometerWindow(&out, rect: rR, text: "—", ink: F.parchment, contrast: contrast)
                    }
                }
            }

            // Header Left: CPU · MEM · DISK interactive hit zones
            OriginMetric.allCases.enumerated().map { idx, m in
                let keyW = (hL.width - 10) / 3
                let kx = hL.x + 5 + Float(idx) * keyW
                return bay.hitZone(id: "process.sort." + m.rawValue,
                               label: L10n.text("process.sort") + ", " + m.label,
                               rect: Rect2D(x: kx, y: hL.y + 4, width: keyW, height: hL.height - 8),
                               role: .radioButton, isSelected: m == metric,
                               onAdjust: { delta in selectMetric(metric, delta, tree: tree) }) {
                    controller.update(focus: "process.sort." + m.rawValue) {
                        $0.metric = m
                        $0.page = 0
                        $0.goneTarget = nil
                        HistoryProcDrilldown.normalize(&$0, in: tree)
                    }
                }
            }

            // Header Center: Back-up latch OR `남은 N` leftovers toggle
            if let drilledTitle {
                let up = tree.map { HistoryProcDrilldown.stepUp(from: process, in: $0) }
                let parentID = up?.parentID ?? model?.drilledParentID
                let parentPage = up?.page ?? 0
                let nextFocus = up?.focusID ?? (parentID != nil ? "history.proc.back" : "history.key.trace")
                bay.hitZone(id: "history.proc.back", label: drilledTitle, rect: backRect) {
                    controller.update(focus: nextFocus) {
                        $0.drilledGroupID = parentID
                        $0.selected = nil
                        $0.goneTarget = nil
                        $0.page = parentPage
                    }
                }
                if (model?.totalPages ?? 1) > 1 {
                    let pages = model?.totalPages ?? 1
                    bay.hitZone(id: "history.page", label: L10n.text("plinth.next"), rect: pageRect) {
                        controller.update(focus: "history.page") {
                            $0.page = ($0.page + 1) % pages
                            $0.selected = nil
                            $0.goneTarget = nil
                        }
                    }
                }
            } else {
                bay.hitZone(id: "history.leftovers", label: L10n.text("orphan.count", orphanCount),
                        rect: leftoverRect, help: L10n.text("orphan.title"), role: .checkBox, isSelected: false) {
                    controller.update(focus: "history.leftovers") {
                        $0.tab = .orphan
                        $0.drilledGroupID = nil
                        $0.selected = nil
                        $0.goneTarget = nil
                        $0.page = 0
                    }
                }
            }

            // Header Right: `수납`
            bay.stowHitZone(onClose: onClose)

            // Loading / gone accessibility markers (synchronized across both top-level and drilled views)
            if tree == nil {
                bay.spoken("process.loading", L10n.text("origin.loading"), Rect2D(x: HistoryPlinth.leftWidth, y: HistoryPlinth.firstRowY, width: HistoryPlinth.centerWidth, height: HistoryPlinth.rowHeight))
            } else if isGone {
                bay.spoken("process.gone", L10n.text("plinth.gone"), drilledTitle != nil ? drilledSubRect : topSubRect)
            }

            // Interactive row hit zones + nested branch drill chevron + inline trace accessibility / agent jump
            (0..<HistoryProcDrilldown.rowLimit).map { i -> AnySwiftalView in
                guard let model, i < model.entries.count else { return AnySwiftalView(EmptyView()) }
                let entry = model.entries[i]
                let y = ys[i], baseH = HistoryPlinth.rowHeight
                let rL = HistoryPlinth.rowLeftRect(y: y, height: baseH)
                let plate = Rect2D(x: rL.x + 19, y: rL.y + 3.2, width: rL.width - 22.8, height: baseH - 6.4)
                let drillChevronRect = Rect2D(x: plate.maxX - 13.0, y: rL.y + 2.0, width: 15.0, height: baseH - 4.0)
                let rowRect = Rect2D(x: 0, y: y, width: HistoryPlinth.bayWidth, height: baseH)
                let id = entry.isOverflow ? "history.proc.more" : "process.tree." + entry.id
                let isSelected = selectedIdx == i
                return AnySwiftalView(ZStack(alignment: .topLeading) {
                    bay.hitZone(id: id, label: entry.label, rect: rowRect, help: L10n.text("scan.hint"),
                            isSelected: isSelected) {
                        if entry.isOverflow {
                            let pages = model.totalPages
                            controller.update(focus: id) {
                                $0.page = ($0.page + 1) % max(1, pages)
                                $0.selected = nil
                                $0.goneTarget = nil
                            }
                        } else if entry.isGroup {
                            controller.update(focus: "history.proc.back") {
                                $0.drilledGroupID = entry.id
                                $0.selected = nil
                                $0.goneTarget = nil
                                $0.page = 0
                                $0.expanded.insert(entry.id)
                            }
                        } else {
                            controller.update(focus: id) {
                                $0.goneTarget = nil
                                $0.selected = ($0.selected == entry.id) ? nil : entry.id
                            }
                        }
                    }

                    // Dedicated nested drill detent on expandable non-section process rows (e.g., claude, Xcode, swift-build)
                    if entry.canDrill && !entry.isGroup && !entry.isOverflow {
                        bay.hitZone(id: "process.disclose." + entry.id,
                                label: entry.title + ", " + L10n.text("tree.collapsed"),
                                rect: drillChevronRect) {
                            controller.update(focus: "history.proc.back") {
                                $0.drilledGroupID = entry.id
                                $0.selected = nil
                                $0.goneTarget = nil
                                $0.page = 0
                                $0.expanded.insert(entry.id)
                            }
                        }
                    }

                    if isSelected, let tree {
                        let strip = Rect2D(x: 4.0, y: y + baseH + 1.0, width: HistoryPlinth.bayWidth - 8.0, height: HistoryPlinth.inlineTraceStripHeight - 3.0)
                        let routeText = entry.node.map { tree.breadcrumb($0.pid) } ?? entry.title
                        bay.spoken("process.inspector", [L10n.text("tree.selected"), entry.title, routeText].joined(separator: ", "),
                               Rect2D(x: strip.x, y: strip.y, width: strip.width - (selectedAgent != nil ? 62 : 0), height: 13))
                        OriginMetric.allCases.enumerated().map { mIdx, m in
                            let colW = (strip.width - 6) / 3
                            let mBox = Rect2D(x: strip.x + 3 + Float(mIdx) * colW, y: strip.y + 14, width: colW - 2, height: 11)
                            let total = entry.reading.display(m, total: true)
                            return bay.spoken("process.inspector." + m.rawValue, m.label + " " + L10n.text("tree.totalValue", total), mBox)
                        }
                        if let agent = selectedAgent {
                            let btn = Rect2D(x: strip.maxX - 58, y: strip.y + 1.5, width: 55, height: 11.5)
                            bay.hitZone(id: "process.originAgent", label: L10n.text("plinth.openAgent", agent.displayName), rect: btn) {
                                jumpToAgent(agent)
                            }
                        }
                    }
                })
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }

    @MainActor
    private func selectMetric(_ current: OriginMetric, _ delta: Int, tree: ProcessTree?) {
        let all = OriginMetric.allCases, idx = (all.firstIndex(of: current) ?? 0) + delta
        guard all.indices.contains(idx) else { return }
        controller.update(focus: "process.sort." + all[idx].rawValue) {
            $0.metric = all[idx]
            $0.page = 0
            $0.goneTarget = nil
            HistoryProcDrilldown.normalize(&$0, in: tree)
        }
    }

    /// Nonlinear square-root poise displacement mapping so low/mid loads (`1.4 %` vs `13.4 %`) separate by `>= 6 pt`
    /// while `1 %`, `15 %`, `60 %`, `100 %` remain immediately readable without digits (ADR 0017 §5.5.2).
    static func poiseFraction(for share: Float) -> Float {
        sqrt(min(1, max(0, share.isFinite ? share : 0)))
    }

    static func poiseGeometry(in chamber: Rect2D, share: Float) -> (wx: Float, wy: Float, tilt: Float) {
        let pivotX = chamber.x + 17.5
        let beamRight = chamber.maxX - 11.0
        let span = beamRight - pivotX
        let pivotY = chamber.y + 8.5
        let frac = poiseFraction(for: share)
        // Full-arc deflection (`±4.8 pt`, >= 74% of the graduated right deflection arc).
        let tilt = (frac - 0.5) * 9.6
        let minWX = pivotX + 7.5
        let maxWX = beamRight - 5.0
        let wx = minWX + (maxWX - minWX) * frac
        let wy = pivotY + tilt * ((wx - pivotX) / max(1, span))
        return (wx, wy, tilt)
    }

    /// Physical steelyard balance-beam & fulcrum counterweight mechanism encoding group/process load share inside `100 × 31 pt`.
    /// Zero flat progress bars: hardened knife-edge fulcrum pedestal, coiled counter-balance spring cylinder, notched brass steelyard
    /// beam tilting across the full graduated deflection arc with an explicit `0` zero-reference notch, and nonlinear `sqrt` poise.
    private static func drawBeamScaleChamber(_ out: inout PrimitiveEmitter, in chamber: Rect2D,
                                             share: Float, heat: Double, accent: ColorRGBA,
                                             selected: Bool, drawPoise: Bool, contrast: Bool) {
        out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 1.8,
                        border: contrast ? F.ivory : (selected ? F.amberWarm : F.brassDark), borderWidth: 0.75)
        let pivotX = chamber.x + 17.5
        let beamLeft = chamber.x + 4.5
        let beamRight = chamber.maxX - 11.0
        let span = beamRight - pivotX
        let pivotY = chamber.y + 8.5
        let geom = Self.poiseGeometry(in: chamber, share: share)
        let tilt = geom.tilt
        let leftY = pivotY - tilt * 0.28
        let rightY = pivotY + tilt

        // 1. Engraved brass backplate guide rails inside the scale optical housing
        if !contrast {
            out.line(from: Point2D(x: chamber.x + 2.5, y: chamber.maxY - 2.6),
                     to: Point2D(x: chamber.maxX - 2.5, y: chamber.maxY - 2.6),
                     color: F.brassDark.opacity(0.55), width: 0.8, glow: 0)
        }

        // 2. Left helical balance spring cylinder & tension link anchoring the short arm of the steelyard beam
        let springTop = leftY + 1.8
        let springBot = chamber.maxY - 3.2
        let springX = beamLeft + 4.0
        let turns = 4
        let turnSpan = max(3.0, springBot - springTop)
        let pitch = turnSpan / Float(turns)
        for t in 0..<turns {
            let y0 = springTop + Float(t) * pitch
            out.line(from: Point2D(x: springX - 2.6, y: y0), to: Point2D(x: springX + 2.6, y: y0 + pitch * 0.65),
                     color: contrast ? F.ivory : F.brass, width: 0.95, glow: 0)
        }
        out.roundedRect(Rect2D(x: springX - 3.6, y: springBot - 1.4, width: 7.2, height: 2.2),
                        fill: contrast ? F.ivory : F.castIron, cornerRadius: 0.5,
                        border: contrast ? F.rivetShadow : F.brassDark, borderWidth: 0.45)
        out.circle(.disk(Point2D(x: springX, y: leftY), 1.6), fill: contrast ? F.ivory : F.brassBright)

        // 3. Hardened-steel cast-iron fulcrum pedestal + knife-edge pivot triangle
        let ped = Rect2D(x: pivotX - 2.6, y: pivotY + 2.0, width: 5.2, height: chamber.maxY - pivotY - 4.0)
        out.chamferRect(ped.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(ped, cut: 0.8, fill: contrast ? F.sootCharcoal : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.6)
        if !contrast {
            F.rivet(&out, at: Point2D(x: pivotX, y: ped.maxY - 2.4), radius: 0.75, cap: F.brassBright)
        }

        // 4. Graduated notched brass steelyard beam resting across knife-edge fulcrum
        let beamCol = contrast ? F.ivory : HistoryPlinthLoad.metal(heat, contrast: false)
        out.line(from: Point2D(x: beamLeft + 1.5, y: leftY), to: Point2D(x: beamRight, y: rightY),
                 color: F.rivetShadow, width: 3.4, glow: 0)
        out.line(from: Point2D(x: beamLeft + 1.5, y: leftY), to: Point2D(x: beamRight, y: rightY),
                 color: contrast ? F.ivory : F.brass, width: 2.0, glow: 0)
        for step in 1...7 {
            let f = Float(step) / 8.0
            let nx = pivotX + span * f
            let ny = pivotY + tilt * f
            out.line(from: Point2D(x: nx, y: ny - 2.6), to: Point2D(x: nx, y: ny - 0.8),
                     color: contrast ? F.ivory : F.brassBright, width: 0.6, glow: 0)
        }
        out.circle(.disk(Point2D(x: pivotX, y: pivotY), 2.5), fill: F.rivetShadow)
        out.circle(.disk(Point2D(x: pivotX, y: pivotY), 1.7), fill: contrast ? F.ivory : F.brassBright)
        out.circle(.disk(Point2D(x: pivotX, y: pivotY), 0.75), fill: F.rivetShadow)

        // 5. Right-end engraved brass balance deflection arc with explicit zero-reference (`0`) notch & fine tip pointer
        let arcX = chamber.maxX - 5.2
        var arcPts: [Point2D] = []
        for s in -4...4 {
            let a = Float(s) * 0.22
            arcPts.append(Point2D(x: arcX - 3.0 + cos(a) * 4.5, y: pivotY + sin(a) * 6.4))
        }
        out.path(arcPts, color: contrast ? F.ivory : F.brassDark, width: 0.85)
        // Explicit zero-reference (`0`) top calibration index tick + mid-scale & full-load ticks
        for (ty, isZero) in [(pivotY - 4.8, true), (pivotY, false), (pivotY + 4.8, false)] {
            out.line(from: Point2D(x: arcX - 0.4, y: ty), to: Point2D(x: arcX + (isZero ? 3.0 : 2.0), y: ty),
                     color: contrast ? F.ivory : (isZero ? F.verdigrisBright : F.brassBright),
                     width: isZero ? 0.95 : 0.65, glow: 0)
        }
        out.line(from: Point2D(x: beamRight, y: rightY), to: Point2D(x: arcX + 1.6, y: rightY),
                 color: beamCol, width: 1.1, glow: 0)
        out.circle(.disk(Point2D(x: arcX + 1.6, y: rightY), 1.1), fill: beamCol)

        // 6. Sliding riding clevis collar + stirrup hanger + turned cylindrical brass poise counterweight
        if drawPoise {
            Self.drawPoiseCounterweight(&out, wx: geom.wx, wy: geom.wy, chamberMaxY: chamber.maxY,
                                        heat: heat, beamCol: beamCol, accent: accent, contrast: contrast)
        }
    }

    private static func drawPoiseCounterweight(_ out: inout PrimitiveEmitter, wx: Float, wy: Float,
                                               chamberMaxY: Float, heat: Double, beamCol: ColorRGBA,
                                               accent: ColorRGBA, contrast: Bool) {
        let rider = Rect2D(x: wx - 2.6, y: wy - 2.4, width: 5.2, height: 4.8)
        out.chamferRect(rider.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(rider, cut: 0.8, fill: contrast ? F.ivory : F.brassBright,
                        border: F.rivetShadow, borderWidth: 0.45)
        let wtTop = min(chamberMaxY - 10.2, wy + 3.8)
        out.line(from: Point2D(x: wx - 1.4, y: rider.maxY), to: Point2D(x: wx - 3.6, y: wtTop + 0.5),
                 color: contrast ? F.ivory : F.brass, width: 0.75, glow: 0)
        out.line(from: Point2D(x: wx + 1.4, y: rider.maxY), to: Point2D(x: wx + 3.6, y: wtTop + 0.5),
                 color: contrast ? F.ivory : F.brass, width: 0.75, glow: 0)
        let wtW: Float = 11.2
        let wtH: Float = 7.0
        let wt = Rect2D(x: wx - wtW * 0.5, y: wtTop, width: wtW, height: wtH)
        let wtColor = contrast ? F.ivory : (heat >= 0.6 ? beamCol : accent)
        out.chamferRect(wt.expanded(0.45), cut: 1.6, fill: F.rivetShadow)
        out.chamferRect(wt, cut: 1.4, fill: wtColor,
                        border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.6,
                        gradient: contrast ? nil : F.lit(wtColor, 0.35, 0.45))
        if !contrast {
            out.line(from: Point2D(x: wt.x + 1.0, y: wt.midY), to: Point2D(x: wt.maxX - 1.0, y: wt.midY),
                     color: F.brassBright.opacity(0.8), width: 0.85, glow: 0)
            out.line(from: Point2D(x: wx, y: wt.maxY), to: Point2D(x: wx, y: min(chamberMaxY - 1.2, wt.maxY + 1.8)),
                     color: F.brassBright, width: 1.1, glow: 0)
        }
    }

    /// Compact inline inspection strip tucked inside the expanded selected child cartridge (`232 × 27 pt`).
    /// Models a riveted brass conduit strip carrying the ancestor chain + 3 miniature cylindrical glass sight-tube plunger gauges.
    private static func drawInlineTraceStrip(_ out: inout PrimitiveEmitter, in strip: Rect2D,
                                             entry: HistoryProcDrilldown.Entry, tree: ProcessTree,
                                             scale: ProcessScale, agent: AgentTarget?, focusedAgent: Bool,
                                             contrast: Bool) {
        out.chamferRect(strip.expanded(0.4), cut: 1.6, fill: F.rivetShadow)
        out.chamferRect(strip, cut: 1.4, fill: F.rivetShadow,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.7)
        if !contrast {
            // Brass divider rail separating upper ancestor conduit from lower 3-cylinder sight-tube rack
            out.line(from: Point2D(x: strip.x + 2.5, y: strip.y + 13.2), to: Point2D(x: strip.maxX - 2.5, y: strip.y + 13.2),
                     color: F.brassDark.opacity(0.7), width: 0.65, glow: 0)
            F.rivet(&out, at: Point2D(x: strip.x + 2.6, y: strip.y + 2.6), radius: 0.65, cap: F.brassDark)
            F.rivet(&out, at: Point2D(x: strip.x + 2.6, y: strip.maxY - 2.6), radius: 0.65, cap: F.brassDark)
        }
        let routeSteps = entry.node.map { Self.steps(tree.breadcrumb($0.pid)) } ?? [entry.title]
        let routeWidth = strip.width - (agent != nil ? 64 : 10)
        out.plinthRoute(routeSteps, Rect2D(x: strip.x + 5.5, y: strip.y + 1.4, width: routeWidth, height: 11.2),
                        contrast ? F.ivory : F.parchment)
        if let agent {
            let btn = Rect2D(x: strip.maxX - 58, y: strip.y + 1.4, width: 55, height: 11.2)
            F.bayMachinedLever(&out, title: agent.displayName, rect: btn, metal: F.verdigrisBright,
                               focused: focusedAgent, contrast: contrast, fontSize: 5.5)
        }
        // Three miniature cylindrical glass sight-tube plunger gauges (`CPU`, `MEM`, `DISK`) with brass end-caps
        let colGap: Float = 4.5
        let colW = (strip.width - 10.0 - 2 * colGap) / 3
        for (idx, m) in OriginMetric.allCases.enumerated() {
            let bx = strip.x + 5.0 + Float(idx) * (colW + colGap)
            let by = strip.y + 14.2
            if idx > 0 {
                let divX = bx - colGap * 0.5
                out.line(from: Point2D(x: divX, y: by + 1.0), to: Point2D(x: divX, y: by + 9.4),
                         color: contrast ? F.ivory.opacity(0.45) : F.brassDark.opacity(0.75), width: 0.65, glow: 0)
            }
            out.plinthText(m.tag, Rect2D(x: bx, y: by, width: 16.0, height: 10.2), size: 5.4, least: 4.9,
                           contrast ? F.ivory : F.parchment, bold: true)
            let share = Float(HistoryPlinthLoad.share(entry.reading, m, scale) ?? 0)
            let heat = HistoryPlinthLoad.heat(entry.reading.value(m), m)
            // Miniature glass pressure sight-tube with left brass intake manifold port, calibration ticks & internal plunger piston
            let tube = Rect2D(x: bx + 16.8, y: by + 2.8, width: 13.5, height: 4.6)
            out.roundedRect(tube, fill: F.sootCharcoal, cornerRadius: 1.0,
                            border: contrast ? F.ivory : F.brassDark, borderWidth: 0.5)
            // Left pressure intake port collar
            out.circle(.disk(Point2D(x: tube.x - 1.1, y: tube.midY), 1.05), fill: contrast ? F.ivory : F.copper)
            let plungerX = tube.x + 1.8 + min(1, max(0.05, share)) * (tube.width - 3.6)
            let rodCol = contrast ? F.ivory : HistoryPlinthLoad.metal(heat, contrast: false)
            out.line(from: Point2D(x: tube.x + 1.2, y: tube.midY), to: Point2D(x: plungerX, y: tube.midY),
                     color: rodCol, width: 2.0, glow: 0)
            if !contrast {
                for step in 1...3 {
                    let tx = tube.x + tube.width * Float(step) / 4.0
                    out.line(from: Point2D(x: tx, y: tube.y + 0.4), to: Point2D(x: tx, y: tube.y + 1.4),
                             color: F.brassBright.opacity(0.55), width: 0.45, glow: 0)
                }
            }
            out.roundedRect(Rect2D(x: plungerX - 1.1, y: tube.y + 0.6, width: 2.2, height: tube.height - 1.2),
                            fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.4)
            // Left & right brass end-ferrules clamping the sight-tube
            for fx in [tube.x - 0.5, tube.maxX - 1.2] {
                out.roundedRect(Rect2D(x: fx, y: tube.y - 0.4, width: 1.7, height: tube.height + 0.8),
                                fill: contrast ? F.ivory : F.brass, cornerRadius: 0.4)
            }
            let own = entry.node?.own.display(m)
            let total = entry.reading.display(m, total: true)
            let valBox = Rect2D(x: tube.maxX + 2.2, y: by + 0.4, width: max(18, colW - 32.5), height: 9.5)
            let valFont = F.instrumentFont(5.3, weight: .bold)
            let chosen: String = {
                if let own {
                    let combined = Self.pair(own, total)
                    if CoreTextMeasurer.shared.measure(combined, font: valFont).width <= valBox.width {
                        return combined
                    }
                }
                return total
            }()
            out.emit(TextRun(text: HistoryProcessBayMechanisms.fitText(chosen, font: valFont, maxWidth: valBox.width),
                             frame: valBox, font: valFont,
                             color: F.ivory, alignment: .trailing, lineLimit: 1))
        }
    }

    static func pair(_ own: String, _ total: String) -> String {
        func unit(_ text: String) -> Substring { text.drop { !$0.isLetter && $0 != "%" } }
        guard unit(own) == unit(total) else { return own.replacingOccurrences(of: "/s", with: "") + "/" + total }
        return own.dropLast(unit(own).count).trimmingCharacters(in: .whitespaces) + "/" + total
    }

    private static func steps(_ route: String) -> [String] {
        route.components(separatedBy: " › ").map { step in step.lastIndex(of: " ").map { String(step[..<$0]) } ?? step }
    }
}

// MARK: - Unified 240 pt PROC Leftovers Cartridge Bay

struct HistoryLeftoverView: SwiftalView {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let controller: SwiftalProcessController
    let bayHeight: Float
    let onClose: @Sendable () -> Void
    let terminate: @Sendable (OrphanReport.Row) -> Void

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private static func ink(_ result: AppModel.TerminationResult) -> ColorRGBA {
        result.isPending ? F.amber : result.isError ? F.rustBright : F.verdigrisBright
    }

    private enum LeftoverSlot: Sendable {
        case live(OrphanReport.Row, AppModel.TerminationResult?)
        case unmatched(AppModel.TerminationResult)
    }

    private var machine: AnySwiftalView {
        let bay = HistoryBay(panel, height: bayHeight), size = bay.size
        let contrast = bay.contrast, still = bay.still, lowPower = bay.lowPower, metric = process.metric
        let hL = HistoryPlinth.headerLeftRect
        let hC = HistoryPlinth.headerCenterRect
        let hR = HistoryPlinth.headerRightRect
        let report = panel.data.screen.orphans
        let liveAll = report?.processes ?? []
        let results = OrphanDangerCard.partition(rows: liveAll, results: Array(panel.data.screen.terminations.prefix(3)))
        // Compose live orphan rows and unmatched termination results into ONE unified list BEFORE paging
        // so unmatched outcomes never vanish at 0/4/5/6+ live rows and never repeat across pages.
        var unified: [LeftoverSlot] = liveAll.map { item in
            .live(item, results.byRow["\(item.pid)/\(item.name)"])
        }
        unified.append(contentsOf: results.unmatched.map { .unmatched($0) })
        let perPage = HistoryProcDrilldown.rowLimit
        let pages = max(1, (unified.count + perPage - 1) / perPage)
        let page = min(max(0, process.page), pages - 1)
        let pageSlots = Array(unified.dropFirst(page * perPage).prefix(perPage))
        let count = report?.matched ?? liveAll.count
        let danger = OrphanDangerCard.isDanger(report)
        let recordLabel = L10n.text("orphan.record")
        let coverage = report.map(OrphanCoverage.text)
        let warns = report.flatMap(OrphanCoverage.tone) != nil
        let leftoverRect = Rect2D(x: hC.x + 52, y: hC.y + 3.0, width: 44.5, height: 14.0)
        let pageRect = Rect2D(x: hC.maxX - 24, y: hC.y + 17.5, width: 21, height: 10)
        let footerY = HistoryPlinth.firstRowY + Float(perPage) * HistoryPlinth.rowPitch
        let footerRect = Rect2D(x: 0, y: footerY, width: HistoryPlinth.bayWidth, height: HistoryPlinth.orphanFooterHeight)
        let focusedMetric: OriginMetric? = OriginMetric.allCases.first { panel.focusedID == "process.sort." + $0.rawValue }
        let titleText = report == nil ? L10n.text("orphan.loading") : L10n.text(danger ? "orphan.title" : "orphan.none")

        let recordSwitch: (Float, Float) -> AnySwiftalView = { originY, _ in
            bay.place(HistorySwitch(id: "orphan.record", on: process.closedPanel, contrast: contrast,
                                focused: panel.focusedID == "orphan.record", label: recordLabel) {
                controller.update(focus: "orphan.record") { $0.closedPanel.toggle() }
            }, HistoryPlinth.bayWidth - 38, footerY + 5 - originY)
        }

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            bay.picture(rackRows: HistoryProcDrilldown.rowLimit, footerOverlay: recordSwitch) { out in
                // Header Left: metric gate
                F.bayMetricShiftGate(&out, rect: hL, active: metric, focusedMetric: focusedMetric, contrast: contrast)

                // Header Center: leftovers engaged lever
                F.bayChassisPlate(&out, hC, rim: contrast ? F.ivory : (danger ? F.rustBright : F.verdigrisBright), contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.x, y: hC.midY, height: hC.height - 8, contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.maxX, y: hC.midY, height: hC.height - 8, contrast: contrast)
                F.bayMiniGear(&out, center: Point2D(x: hC.x + 12.0, y: hC.midY), radius: 7.4, teeth: 10,
                              color: danger ? F.rustBright : F.verdigrisBright, contrast: contrast,
                              rotor: still ? GPURotor() : panel.trains.rotor(.rear, teeth: 10, forward: true),
                              pawlLocked: still)
                out.plinthPlate("PROC", Rect2D(x: hC.x + 22, y: hC.y + 3.5, width: 28, height: 11.5),
                                alignment: .leading, metal: F.verdigrisBright, contrast: contrast, lowPower: lowPower)
                let fittedLeft = PrimitiveEmitter.plinthFit([L10n.text("plinth.leftovers", count), L10n.text("orphan.badge", count)], leftoverRect.width - 3, least: 5.4)
                F.bayMachinedLever(&out, title: fittedLeft, rect: leftoverRect,
                                   metal: danger ? F.rustBright : F.verdigrisBright,
                                   down: true, focused: panel.focusedID == "history.leftovers",
                                   contrast: contrast, fontSize: 5.8)
                out.plinthText(titleText, Rect2D(x: hC.x + 23, y: hC.y + 17.5, width: hC.width - (pages > 1 ? 49 : 26), height: 9.0),
                               size: 5.8, contrast ? F.ivory : (danger ? F.rustBright : F.verdigrisBright))
                if pages > 1 {
                    F.bayMachinedLever(&out, title: "\(page + 1)/\(pages)", rect: pageRect, metal: F.brass,
                                       focused: panel.focusedID == "history.page", contrast: contrast, fontSize: 5.6)
                }

                // Header Right: `수납`
                F.bayStowLatch(&out, rect: hR, focused: panel.focusedID == "history.plinth.close", contrast: contrast)

                // 5 Cut-Hook Leftovers Cartridge Rows
                for i in 0..<perPage {
                    let y = HistoryPlinth.firstRowY + Float(i) * HistoryPlinth.rowPitch
                    let rL = HistoryPlinth.rowLeftRect(y: y)
                    let rC = HistoryPlinth.rowCenterRect(y: y)
                    let rR = HistoryPlinth.rowRightRect(y: y)
                    let slot: LeftoverSlot? = i < pageSlots.count ? pageSlots[i] : nil
                    let rim: ColorRGBA = {
                        guard !contrast else { return F.ivory }
                        switch slot {
                        case .live?: return F.rustRed
                        case .unmatched(let res)?: return Self.ink(res)
                        case nil: return F.brassDark
                        }
                    }()
                    let centerRim: ColorRGBA = {
                        guard !contrast else { return F.ivory }
                        switch slot {
                        case .live?: return F.rustBright
                        case .unmatched(let res)?: return Self.ink(res)
                        case nil: return F.brass
                        }
                    }()
                    F.bayChassisPlate(&out, rL, rim: rim, contrast: contrast)
                    F.bayChassisPlate(&out, rC, rim: centerRim, contrast: contrast)
                    F.bayChassisPlate(&out, rR, rim: rim, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.x, y: rC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.maxX, y: rC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)

                    let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: rC.height - 6.0)
                    out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 1.8,
                                    border: contrast ? F.ivory : (slot != nil ? rim : F.brassDark), borderWidth: 0.7)

                    switch slot {
                    case .live(let item, let res)?:
                        F.bayRankMedallion(&out, center: Point2D(x: rL.x + 10.5, y: rL.midY),
                                           text: "!", accent: F.rustBright, contrast: contrast)
                        let plate = Rect2D(x: rL.x + 19, y: rL.y + 3.2, width: rL.width - 22.8, height: rL.height - 6.4)
                        out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8,
                                        border: contrast ? F.ivory : F.rustRed, borderWidth: 0.7)
                        out.plinthText(item.name, Rect2D(x: plate.x + 3, y: plate.y + 1.5, width: plate.width - 6, height: 11),
                                       size: 7.0, least: 5.6, F.ivory, bold: true)
                        out.plinthText("PID \(item.pid) · \(Format.bytes(item.memoryBytes))",
                                       Rect2D(x: plate.x + 3, y: plate.y + 13, width: plate.width - 6, height: 8.8),
                                       size: 5.6, least: 5.0, contrast ? F.ivory : F.parchment)

                        // Center 100 pt: Severed chain-link cut-hook mechanism + fallen counterweight (or termination result)
                        Self.drawCutHookChamber(&out, in: chamber, item: item, result: res,
                                                date: report?.observedAt ?? .now, contrast: contrast)

                        // Right 52 pt: Single copper/rust `종료…` release lever
                        let btn = rR.expanded(-4.0)
                        F.bayMachinedLever(&out, title: L10n.text("termination.action"), rect: btn,
                                           metal: F.rustBright, focused: panel.focusedID == item.terminationFocusID,
                                           contrast: contrast, fontSize: 6.8)
                    case .unmatched(let res)?:
                        let ink = Self.ink(res)
                        F.bayRankMedallion(&out, center: Point2D(x: rL.x + 10.5, y: rL.midY),
                                           text: res.isError ? "!" : (res.isPending ? "…" : "✓"),
                                           accent: ink, contrast: contrast)
                        let plate = Rect2D(x: rL.x + 19, y: rL.y + 3.2, width: rL.width - 22.8, height: rL.height - 6.4)
                        out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8,
                                        border: contrast ? F.ivory : ink, borderWidth: 0.7)
                        out.plinthText(res.name, Rect2D(x: plate.x + 3, y: plate.y + 1.5, width: plate.width - 6, height: 11),
                                       size: 7.0, least: 5.6, F.ivory, bold: true)
                        out.plinthText("PID \(res.pid)",
                                       Rect2D(x: plate.x + 3, y: plate.y + 13, width: plate.width - 6, height: 8.8),
                                       size: 5.6, least: 5.0, contrast ? F.ivory : ink)
                        // Center 100 pt: riveted brass result plaque carrying full termination message
                        let plaque = chamber.expanded(-2.0)
                        out.roundedRect(plaque, fill: F.sootCharcoal, cornerRadius: 1.2,
                                        border: contrast ? F.ivory.opacity(0.6) : ink.opacity(0.75), borderWidth: 0.55)
                        out.plinthText(res.message, plaque.expanded(-2.0), size: 5.8, least: 5.0,
                                       contrast ? F.ivory : ink, alignment: .leading)
                        F.bayOdometerWindow(&out, rect: rR, text: "PID \(res.pid)",
                                            ink: contrast ? F.ivory : ink, contrast: contrast)
                    case nil:
                        if i == 0 && unified.isEmpty {
                            out.plinthText(titleText, chamber.expanded(-2), size: 6.2,
                                           contrast ? F.ivory : F.verdigrisBright, alignment: .center)
                            F.bayOdometerWindow(&out, rect: rR, text: "—", ink: F.parchment, contrast: contrast)
                        } else {
                            F.bayBlankingSlot(&out, chamber: chamber, contrast: contrast)
                            F.bayOdometerWindow(&out, rect: rR, text: "—", ink: F.parchment, contrast: contrast)
                        }
                    }
                }

                // Bottom slim 240 × 24 pt cartridge: orphan recording toggle + coverage caption
                F.bayChassisPlate(&out, footerRect, rim: contrast ? F.ivory : F.brassDark, contrast: contrast)
                let labelBox = Rect2D(x: footerRect.x + 6, y: footerRect.y + 2.5, width: footerRect.width - 46, height: 10.5)
                out.plinthText(recordLabel, labelBox, size: 6.4, least: 5.4, F.ivory)
                if let coverage {
                    out.plinthText(coverage, Rect2D(x: footerRect.x + 6, y: footerRect.y + 13.0, width: footerRect.width - 46, height: 8.5),
                                   size: 5.4, least: 5.0, contrast ? F.ivory : (warns ? F.amber : F.parchment))
                }
            }

            // Header Left metric hit zones
            OriginMetric.allCases.enumerated().map { idx, m in
                let keyW = (hL.width - 10) / 3
                let kx = hL.x + 5 + Float(idx) * keyW
                return bay.hitZone(id: "process.sort." + m.rawValue, label: L10n.text("process.sort") + ", " + m.label,
                               rect: Rect2D(x: kx, y: hL.y + 4, width: keyW, height: hL.height - 8),
                               role: .radioButton, isSelected: m == metric) {
                    controller.update(focus: "process.sort." + m.rawValue) { $0.metric = m }
                }
            }

            // Header Center: toggle back to PROC tree
            bay.hitZone(id: "history.leftovers", label: L10n.text("orphan.count", count),
                    rect: leftoverRect, help: L10n.text("orphan.title"), role: .checkBox, isSelected: true) {
                controller.update(focus: "history.leftovers") {
                    $0.tab = .trace
                    $0.drilledGroupID = nil
                    $0.selected = nil
                    $0.goneTarget = nil
                    $0.page = 0
                }
            }
            if pages > 1 {
                bay.hitZone(id: "history.page", label: L10n.text("plinth.next"), rect: pageRect) {
                    controller.update(focus: "history.page") { $0.page = (page + 1) % pages }
                }
            }

            bay.stowHitZone(onClose: onClose)
            bay.spoken("orphan.title", titleText, Rect2D(x: hC.x + 22, y: hC.y + 17, width: hC.width - 26, height: 10))
            if let coverage {
                bay.spoken("orphan.coverage", coverage, Rect2D(x: 6, y: footerY + 13, width: HistoryPlinth.bayWidth - 46, height: 9))
            }

            // Unified page slots: live termination levers + individual `orphan.result.*` AX nodes (disambiguated on same-PID name collision)
            let resultPIDCounts: [Int32: Int] = pageSlots.reduce(into: [:]) { counts, slot in
                switch slot {
                case .live(_, let res?): counts[res.pid, default: 0] += 1
                case .unmatched(let res): counts[res.pid, default: 0] += 1
                case .live(_, nil): break
                }
            }
            pageSlots.enumerated().map { i, slot -> AnySwiftalView in
                let y = HistoryPlinth.firstRowY + Float(i) * HistoryPlinth.rowPitch
                let rL = HistoryPlinth.rowLeftRect(y: y)
                let rC = HistoryPlinth.rowCenterRect(y: y)
                let rR = HistoryPlinth.rowRightRect(y: y)
                func resultID(_ res: AppModel.TerminationResult) -> String {
                    (resultPIDCounts[res.pid] ?? 0) > 1 ? "orphan.result.\(res.pid).\(res.name)" : "orphan.result.\(res.pid)"
                }
                switch slot {
                case .live(let item, let res):
                    let whole = item.summary(at: report?.observedAt ?? .now)
                    return AnySwiftalView(ZStack(alignment: .topLeading) {
                        bay.spoken(item.terminationFocusID + ".details", whole, rL,
                               help: item.endedAt == nil ? L10n.text("orphan.estimate") : nil)
                        if let res {
                            bay.spoken(resultID(res), "\(res.name): \(res.message)", rC)
                        }
                        bay.hitZone(id: item.terminationFocusID,
                                label: L10n.text("termination.label", item.name, item.pid),
                                rect: rR.expanded(-3.5)) {
                            terminate(item)
                        }
                    })
                case .unmatched(let res):
                    return AnySwiftalView(bay.spoken(resultID(res), "\(res.name): \(res.message)", rC))
                }
            }

        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }

    /// Physical sheared-chain / broken-shackle arrestor mechanism for orphaned processes.
    /// Shows bolted cast-iron anchor shackles, recoiled helical spring, severed brass chain-link, suspended copper counterweight,
    /// and stamped brass status plaque cleanly readable on the right.
    private static func drawCutHookChamber(_ out: inout PrimitiveEmitter, in chamber: Rect2D,
                                           item: OrphanReport.Row, result: AppModel.TerminationResult?,
                                           date: Date, contrast: Bool) {
        let steel = F.mix(F.parchment, F.castIron, 0.35)
        let mechRight = chamber.x + 30.0

        // Top bolted cast-iron ceiling shackle bracket + snapped brass chain ring
        let anchor = Rect2D(x: chamber.x + 8.0, y: chamber.y + 1.5, width: 13.0, height: 3.4)
        out.chamferRect(anchor, cut: 0.7, fill: contrast ? F.sootCharcoal : F.castIron,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.55)
        let hx = anchor.midX
        // Recoiled top shackle clevis + severed link fracture jaws
        out.circle(.disk(Point2D(x: hx, y: anchor.maxY + 2.0), 2.1), fill: contrast ? F.ivory : steel, ringWidth: 1.0)
        // Left & right sheared fracture sparks / split brass shackle tips
        out.line(from: Point2D(x: hx - 3.2, y: anchor.maxY + 5.2), to: Point2D(x: hx - 0.8, y: anchor.maxY + 3.2),
                 color: contrast ? F.ivory : F.rustBright, width: 1.15, glow: 0)
        out.line(from: Point2D(x: hx + 3.2, y: anchor.maxY + 5.2), to: Point2D(x: hx + 0.8, y: anchor.maxY + 3.2),
                 color: contrast ? F.ivory : F.rustBright, width: 1.15, glow: 0)

        // Fallen turned copper plumb-weight resting on lower brass arrestor cradle
        let wt = Rect2D(x: hx - 5.8, y: chamber.maxY - 10.6, width: 11.6, height: 7.4)
        out.chamferRect(wt.expanded(0.4), cut: 1.4, fill: F.rivetShadow)
        out.chamferRect(wt, cut: 1.3, fill: contrast ? F.ivory : F.rustRed,
                        border: contrast ? F.rivetShadow : F.rustBright, borderWidth: 0.65,
                        gradient: contrast ? nil : F.lit(F.rustRed, 0.32, 0.45))
        if !contrast {
            out.line(from: Point2D(x: wt.x + 1.2, y: wt.midY), to: Point2D(x: wt.maxX - 1.2, y: wt.midY),
                     color: F.brassBright.opacity(0.75), width: 0.8, glow: 0)
        }
        // Bottom cast-iron arrestor cradle pad + vertical brass divider stud
        out.roundedRect(Rect2D(x: chamber.x + 5.0, y: chamber.maxY - 2.6, width: 19.0, height: 1.8),
                        fill: contrast ? F.ivory : F.castIron, cornerRadius: 0.4,
                        border: contrast ? F.rivetShadow : F.brassDark, borderWidth: 0.45)
        out.line(from: Point2D(x: mechRight, y: chamber.y + 2.5), to: Point2D(x: mechRight, y: chamber.maxY - 2.5),
                 color: contrast ? F.ivory.opacity(0.5) : F.brassDark.opacity(0.75), width: 0.75, glow: 0)

        // Right side: stamped recessed inspection plaque carrying orphan age or termination status
        let plaque = Rect2D(x: mechRight + 2.5, y: chamber.y + 2.5, width: chamber.maxX - mechRight - 5.0, height: chamber.height - 5.0)
        out.roundedRect(plaque, fill: F.sootCharcoal, cornerRadius: 1.2,
                        border: contrast ? F.ivory.opacity(0.6) : F.brassDark.opacity(0.7), borderWidth: 0.55)
        if let result {
            out.plinthText(result.message, plaque.expanded(-2.0), size: 5.8, least: 5.1, Self.ink(result), alignment: .leading)
        } else {
            let summary = item.summary(at: date)
            out.plinthText(summary, plaque.expanded(-2.0), size: 5.7, least: 5.1, contrast ? F.ivory : F.parchment, alignment: .leading)
        }
    }
}

extension PrimitiveEmitter {
    /// Breadcrumb route that trims leading ancestors first so the leaf process stays legible.
    mutating func plinthRoute(_ steps: [String], _ box: Rect2D, _ ink: ColorRGBA) {
        let font = HistoryFoundry.labelFont(6.2)
        var shown = steps[...], text = steps.joined(separator: " ▸ ")
        while shown.count > 1, CoreTextMeasurer.shared.measure(text, font: font).width > box.width {
            shown = shown.dropFirst()
            text = "… ▸ " + shown.joined(separator: " ▸ ")
        }
        plinthText(text, box, size: 6.2, least: 5.2, ink)
    }

    /// Up to two wrapped lines without stranding short prefixes before long CJK words.
    mutating func plinthLines(_ text: String, _ box: Rect2D, _ ink: ColorRGBA) {
        func width(_ text: String, _ size: Float) -> Float {
            CoreTextMeasurer.shared.measure(text, font: HistoryFoundry.labelFont(size)).width
        }
        guard width(text, 6.5) > box.width else { return plinthText(text, box, size: 7, ink) }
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
