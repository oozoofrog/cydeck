import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// Shared geometry for DEM's `240 × 143 pt` bottom mechanical detail register docked at `HistoryTopProcessPlate.dockTop`
/// (`y = 265 pt`) whenever a B2 zone bay (`CPU`..`BAT`) or an outer watch-case detail (`PROC`/`AGENT`/`ALERT`) is open.
/// Eliminates the `143 pt` empty bottom void while keeping the total panel height locked at `418 pt` (`±0 px`).
enum HistoryDetailBottomPlate {
    static let width: Float = HistoryTopProcessPlate.width   // 240 pt
    static let height: Float = HistoryTopProcessPlate.height // 143 pt
    static let dockTop: Float = HistoryTopProcessPlate.dockTop // 265 pt

    static let padX: Float = 5.0
    static let headerY: Float = 6.0
    static let headerHeight: Float = 16.5
    static let rowsTop: Float = 25.5
    static let rowCount: Int = 5
    static let rowHeight: Float = 20.2
    static let rowGap: Float = 2.2
    static let cellWidth: Float = width - 2 * padX // 230 pt

    static var headerRect: Rect2D {
        Rect2D(x: padX, y: headerY, width: cellWidth, height: headerHeight)
    }

    static var stowRect: Rect2D {
        let w: Float = 46.0
        return Rect2D(x: padX + cellWidth - w, y: headerY, width: w, height: headerHeight)
    }

    static func rowRect(_ index: Int) -> Rect2D {
        Rect2D(
            x: padX,
            y: rowsTop + Float(index) * (rowHeight + rowGap),
            width: cellWidth,
            height: rowHeight
        )
    }

    struct CartridgeEntry: Sendable {
        var tag: String
        var label: String?
        var reading: String
        var fraction: Float?
        var hot: Bool = false
        var active: Bool = false
        var spoken: String
    }

    /// Draws the shared riveted header bar (`[ZONE/SCREEN TAG] [STAMPED TITLE] [STOW LATCH]`).
    static func drawHeader(_ out: inout PrimitiveEmitter, tag: String, subtitle: String,
                           stowFocused: Bool, contrast: Bool, lowPower: Bool) {
        let h = headerRect
        let tagRect = Rect2D(x: h.x, y: h.y, width: 34.0, height: h.height)
        F.nameplate(&out, tag, tagRect, alignment: .center,
                    metal: F.amber, contrast: contrast, shadows: !lowPower)

        let stow = stowRect
        let midX = tagRect.maxX + 3.0
        let midW = max(24.0, stow.x - 3.0 - midX)
        let titleRect = Rect2D(x: midX, y: h.y, width: midW, height: h.height)
        // Recessed enameled cast-iron header plaque with engraved brass-bevel rim (matches top caliber crown plaque).
        out.chamferRect(titleRect.expanded(0.45), cut: 1.5, fill: F.rivetShadow)
        out.chamferRect(titleRect, cut: 1.3, fill: contrast ? F.rivetShadow : F.sootCharcoal,
                        border: contrast ? F.ivory : F.brass, borderWidth: 0.7,
                        gradient: contrast ? nil : F.hollow(F.sootCharcoal, 0.28))
        if !contrast {
            for rx in [titleRect.x + 2.6, titleRect.maxX - 2.6] {
                F.rivet(&out, at: Point2D(x: rx, y: titleRect.midY), radius: 0.75, cap: F.brass)
            }
        }
        let textRect = Rect2D(x: titleRect.x + 5.0, y: titleRect.y + 1.0,
                              width: max(10.0, titleRect.width - 10.0), height: titleRect.height - 2.0)
        out.fitted(subtitle, textRect, F.labelFont(7.2, weight: .semibold),
                   contrast ? F.ivory : F.parchment, alignment: .center)

        let stowRim = stowFocused ? F.verdigrisBright : (contrast ? F.ivory : F.brass)
        F.nameplate(&out, L10n.text("bay.stow"), stow, alignment: .center,
                    metal: stowRim, contrast: contrast, shadows: !lowPower)
    }

    /// Draws one full-width (`230 × 20.2 pt`) pure-mechanical horological cartridge:
    /// left brass escutcheon tag + 12-cell split-flap character bank + vernier slide-scale gauge + drum counter.
    static func drawEntry(_ out: inout PrimitiveEmitter, _ entry: CartridgeEntry, index: Int,
                          contrast: Bool, lowPower: Bool) {
        let rect = rowRect(index)
        HistoryTopProcessPlate.drawCartridgeShell(&out, rect: rect, isFocused: false,
                                                  isActive: entry.active, contrast: contrast)

        let tagBox = Rect2D(x: rect.x + 3.0, y: rect.y + 3.0, width: 24.0, height: rect.height - 6.0)
        F.nameplate(&out, entry.tag, tagBox, alignment: .center,
                    metal: entry.hot ? F.rustBright : (entry.active ? F.amber : F.brass),
                    contrast: contrast, shadows: !lowPower)

        let flapBox = Rect2D(x: tagBox.maxX + 2.5, y: rect.y + 3.2, width: 112.0, height: rect.height - 6.4)
        F.splitFlapBank(
            &out,
            text: entry.label,
            in: flapBox,
            cells: HistoryTopProcessPlate.flapCells,
            ink: contrast ? F.ivory : F.parchment,
            rim: entry.hot ? F.rustBright : (entry.active ? F.amber : F.brass),
            contrast: contrast,
            axleCaps: true
        )

        let gaugeBox = Rect2D(x: flapBox.maxX + 2.5, y: rect.y + 5.8, width: 33.0, height: rect.height - 11.6)
        HistoryTopProcessPlate.drawVernierGauge(&out, in: gaugeBox, fraction: entry.fraction,
                                                isActive: entry.active || entry.hot, contrast: contrast)

        let drumX = gaugeBox.maxX + 2.5
        let drumW = max(36.0, rect.maxX - 3.0 - drumX)
        let drumBox = Rect2D(x: drumX, y: rect.y + 3.2, width: drumW, height: rect.height - 6.4)
        let valInk: ColorRGBA = if contrast { F.ivory }
            else if entry.label == nil && entry.reading == "—" { F.parchment.opacity(0.65) }
            else if entry.hot { F.rustBright }
            else if entry.active { F.amber }
            else { F.ivory }
        F.drumCounter(&out, text: entry.reading, in: drumBox, ink: valInk,
                      rim: entry.hot ? F.rustBright : (entry.active ? F.amber : F.brass),
                      contrast: contrast, axleCaps: true)
    }
}

// MARK: - B2 Zone Detail Bottom Panel (Top-5 Mechanical Process Register)

/// Docked beneath `HistorySplitCaliberView` when any B2 zone (`CPU`..`BAT`) is unfolded.
/// Displays the active zone's Top-5 processes on full-width 12-cell split-flap banks, vernier gauges, and drum counters.
struct HistoryZoneDetailPlateView: SwiftalView {
    let zone: MetricID
    let readings: CutawayReadings
    let snapshot: ZoneProcessSnapshot
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    let onClose: @Sendable () -> Void

    private func entries(hasBattery: Bool) -> [HistoryDetailBottomPlate.CartridgeEntry] {
        let metric = zone.zoneProcessMetric
        let primed = snapshot.isPrimed(for: metric)
        let rows = primed ? snapshot.rows(for: metric) : []
        return (0..<HistoryDetailBottomPlate.rowCount).map { i in
            let rank = "#\(i + 1)"
            if i < rows.count, rows[i].primaryValue > 0 {
                let row = rows[i]
                let reading = HistoryTopProcessPlate.formattedValue(row, zone: zone)
                return .init(
                    tag: rank,
                    label: row.name,
                    reading: reading,
                    fraction: Float(row.fraction),
                    hot: row.fraction >= 0.75,
                    active: i == 0,
                    spoken: "\(i + 1). \(row.name), \(reading)"
                )
            }
            return .init(
                tag: rank,
                label: nil,
                reading: "—",
                fraction: nil,
                hot: false,
                active: false,
                spoken: "\(i + 1). \(L10n.text("metric.unavailable"))"
            )
        }
    }

    var body: some SwiftalView {
        let size = Size2D(width: HistoryDetailBottomPlate.width, height: HistoryDetailBottomPlate.height)
        let contrast = options.increaseContrast
        let lowPower = options.lowPower
        let hasBattery = readings.hasBattery
        let stowFocused = focusedID == "history.bay.bottom.stow"

        return L10n.withLocale(language.rawValue) {
            let tag = HistoryTopProcessPlate.zoneTag(zone, hasBattery: hasBattery)
            let primed = snapshot.isPrimed(for: zone.zoneProcessMetric)
            let subtitle = primed ? L10n.text("bay.topProcesses") : L10n.text("bay.sampling")
            let rows = entries(hasBattery: hasBattery)
            let stowRect = HistoryDetailBottomPlate.stowRect

            return ZStack(alignment: .topLeading) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        HistoryTopProcessPlate.drawChassis(&local, size: size, contrast: contrast, lowPower: lowPower)
                        HistoryDetailBottomPlate.drawHeader(&local, tag: tag, subtitle: subtitle,
                                                            stowFocused: stowFocused, contrast: contrast, lowPower: lowPower)
                        for (index, entry) in rows.enumerated() {
                            HistoryDetailBottomPlate.drawEntry(&local, entry, index: index,
                                                               contrast: contrast, lowPower: lowPower)
                        }
                    }
                }
                .frame(width: size.width, height: size.height)

                ForEach(0..<HistoryDetailBottomPlate.rowCount, id: \.self) { index in
                    let rect = HistoryDetailBottomPlate.rowRect(index)
                    Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }
                        .frame(width: rect.width, height: rect.height)
                        .accessibility(identifier: "history.bay.bottom.row.\(index)", label: rows[index].spoken, role: .staticText)
                        .padding(EdgeInsets(top: rect.y, leading: rect.x))
                }

                Canvas(size: Size2D(width: stowRect.width, height: stowRect.height)) { _, _ in }
                    .frame(width: stowRect.width, height: stowRect.height)
                    .onTap(onClose)
                    .focusable(id: "history.bay.bottom.stow", action: onClose)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "history.bay.bottom.stow", label: L10n.text("bay.stowLabel"), role: .button)
                    .padding(EdgeInsets(top: stowRect.y, leading: stowRect.x))
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - PROC / AGENT / ALERT Detail Bottom Panel (Mechanical Auxiliary Register)

/// Docked beneath `HistoryPlinthView` when `PROC`, `AGENT`, or `ALERT` is open.
/// - `PROC`: Top-5 ranked processes (or leftover orphans on Orphan tab) with split-flap names & drum counters.
/// - `AGENT`: Mechanical MCP Call Telegraph Register showing the 5 newest tool calls (agent tag + split-flap tool + clock drum).
/// - `ALERT`: Mechanical 6-Axis Load Alert Register showing recent fired load alert events and active `load-alerts.json` rules.
struct HistoryPlinthDetailPlateView: SwiftalView {
    let screen: HistoryPlinthScreen
    let data: PanelData
    let process: SwiftalProcessPanelState
    let collaboration: CollaborationPresentation
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    let onClose: @Sendable () -> Void

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    private func headerMeta() -> (tag: String, subtitle: String) {
        switch screen {
        case .trace:
            let sub = process.tab == .orphan ? L10n.text("process.orphan") : L10n.text("bay.topProcesses")
            return ("PROC", sub)
        case .agents:
            let sub = collaboration.summary.activePeerCount > 0
                ? L10n.text("collab.connected")
                : L10n.text("agent.idle")
            return ("AGT", sub)
        case .alerts:
            return ("ALRT", L10n.text("alerts.loadRulesTitle"))
        }
    }

    private func entries() -> [HistoryDetailBottomPlate.CartridgeEntry] {
        switch screen {
        case .trace: return traceEntries()
        case .agents: return agentEntries()
        case .alerts: return alertEntries()
        }
    }

    private func traceEntries() -> [HistoryDetailBottomPlate.CartridgeEntry] {
        if process.tab == .orphan, let orphans = data.screen.orphans {
            let rows = Array(orphans.processes.prefix(HistoryDetailBottomPlate.rowCount))
            let maxMem = max(1.0, Double(rows.map(\.memoryBytes).max() ?? 1))
            return (0..<HistoryDetailBottomPlate.rowCount).map { i in
                let rank = "#\(i + 1)"
                guard i < rows.count else {
                    return .init(tag: rank, label: nil, reading: "—", fraction: nil, spoken: "\(i + 1). —")
                }
                let p = rows[i]
                let mem = HistoryTopProcessPlate.compactBytes(Double(p.memoryBytes))
                let frac = Float(min(1, Double(p.memoryBytes) / maxMem))
                return .init(tag: rank, label: p.name, reading: mem, fraction: frac, hot: i == 0, active: i == 0,
                             spoken: "\(i + 1). \(p.name), \(mem)")
            }
        }
        // Rank processes from the live tree or topProcesses by the active OriginMetric.
        let metric = process.metric
        let candidates: [(pid: Int32, id: String, name: String, value: Double)] = {
            if let tree = data.screen.tree {
                return tree.nodes.values
                    .compactMap { node -> (Int32, String, String, Double)? in
                        guard let v = node.own.value(metric), v > 0 else { return nil }
                        return (node.pid, node.identity, node.name, v)
                    }
                    .sorted { $0.3 > $1.3 }
            }
            return data.screen.topProcesses.compactMap { p -> (Int32, String, String, Double)? in
                let v: Double = switch metric {
                case .cpu: p.cpuPercent
                case .memory: Double(p.memoryBytes)
                case .disk: (p.readBytesPerSecond ?? 0) + (p.writeBytesPerSecond ?? 0)
                }
                guard v > 0 else { return nil }
                return (p.pid, "\(p.pid)", p.name, v)
            }
        }()
        let top = Array(candidates.prefix(HistoryDetailBottomPlate.rowCount))
        let maxVal = max(1.0, top.first?.value ?? 1.0)
        return (0..<HistoryDetailBottomPlate.rowCount).map { i in
            let rank = "#\(i + 1)"
            guard i < top.count else {
                return .init(tag: rank, label: nil, reading: "—", fraction: nil, spoken: "\(i + 1). —")
            }
            let item = top[i]
            let reading: String = switch metric {
            case .cpu: item.value >= 10 ? String(format: "%.0f%%", item.value) : String(format: "%.1f%%", item.value)
            case .memory: HistoryTopProcessPlate.compactBytes(item.value)
            case .disk: HistoryTopProcessPlate.compactRate(item.value)
            }
            let frac = Float(min(1, item.value / maxVal))
            let selected = process.selected == item.id
            return .init(tag: rank, label: item.name, reading: reading, fraction: frac,
                         hot: frac >= 0.85, active: selected || i == 0,
                         spoken: "\(i + 1). \(item.name), \(reading)")
        }
    }

    private func agentEntries() -> [HistoryDetailBottomPlate.CartridgeEntry] {
        let calls = Array(data.visibleCalls.prefix(HistoryDetailBottomPlate.rowCount))
        let reference = data.screen.sample?.timestamp ?? calls.first?.date ?? Date()
        return (0..<HistoryDetailBottomPlate.rowCount).map { i in
            guard i < calls.count else {
                return .init(tag: "MCP", label: nil, reading: "—", fraction: nil, spoken: "\(i + 1). —")
            }
            let c = calls[i]
            let tag = Self.agentShortTag(c.agent)
            let age = Self.compactAge(max(0, reference.timeIntervalSince(c.date)))
            let frac = Float(max(0.15, 1.0 - Double(i) * 0.18))
            return .init(tag: tag, label: c.tool, reading: age, fraction: frac,
                         hot: false, active: i == 0,
                         spoken: "\(c.agent), \(c.tool), \(age)")
        }
    }

    private static func compactAge(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s)s" }
        let m = s / 60
        if m < 60 { return "\(m)m" }
        let h = min(99, m / 60)
        return "\(h)h"
    }

    private func alertEntries() -> [HistoryDetailBottomPlate.CartridgeEntry] {
        var list: [HistoryDetailBottomPlate.CartridgeEntry] = []
        // 1. Most recent fired 6-axis load alert events (highlighted in rust/amber).
        for ev in data.screen.recentLoadAlertEvents.reversed().prefix(2) {
            let tag = Self.loadMetricTag(ev.metric)
            let reading = Self.formatLoadValue(ev.value, metric: ev.metric)
            let frac = Float(min(1.0, ev.value / max(1.0, ev.threshold * 1.5)))
            list.append(.init(
                tag: tag,
                label: ev.name,
                reading: reading,
                fraction: frac,
                hot: true,
                active: true,
                spoken: "\(tag), \(ev.name), \(reading)"
            ))
        }
        // 2. Active/configured 6-axis rules from load-alerts.json.
        for rule in data.screen.loadAlertRules where list.count < HistoryDetailBottomPlate.rowCount {
            let tag = Self.loadMetricTag(rule.metric)
            let reading = Self.formatLoadValue(rule.threshold, metric: rule.metric)
            let span = max(1.0, rule.metric.range.upperBound - rule.metric.range.lowerBound)
            let frac = Float(min(1.0, max(0.05, (rule.threshold - rule.metric.range.lowerBound) / span)))
            let owner = rule.updatedBy ?? (rule.enabled ? "ARMED" : "OFF")
            list.append(.init(
                tag: tag,
                label: owner,
                reading: rule.enabled ? reading : "OFF",
                fraction: rule.enabled ? frac : nil,
                hot: false,
                active: rule.enabled,
                spoken: "\(tag), \(owner), \(rule.enabled ? reading : "OFF")"
            ))
        }
        // 3. Standby mechanical rows for unconfigured axes (never repeating axes already listed).
        let usedMetrics = Set(data.screen.loadAlertRules.map(\.metric))
        let standbyAxes = LoadAlertMetric.allCases.filter { !usedMetrics.contains($0) }
        var axisIdx = 0
        while list.count < HistoryDetailBottomPlate.rowCount {
            let tag = axisIdx < standbyAxes.count ? Self.loadMetricTag(standbyAxes[axisIdx]) : "—"
            axisIdx += 1
            list.append(.init(tag: tag, label: nil, reading: "OFF", fraction: nil, spoken: "\(tag), OFF"))
        }
        return list
    }

    private static func agentShortTag(_ agent: String) -> String {
        let lower = agent.lowercased()
        if lower.contains("claude") { return "CLD" }
        if lower.contains("codex") { return "CDX" }
        if lower.contains("antigravity") || lower.contains("agy") { return "AGY" }
        if lower.contains("cursor") { return "CUR" }
        return String(agent.prefix(3)).uppercased()
    }

    private static func loadMetricTag(_ metric: LoadAlertMetric) -> String {
        switch metric {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .disk: "SSD"
        case .network: "NET"
        case .power: "PWR"
        }
    }

    private static func formatLoadValue(_ value: Double, metric: LoadAlertMetric) -> String {
        switch metric {
        case .cpu, .gpu:
            return value >= 10 ? String(format: "%.0f%%", value) : String(format: "%.1f%%", value)
        case .memory:
            return HistoryTopProcessPlate.compactBytes(value * 1_048_576)
        case .disk, .network:
            return HistoryTopProcessPlate.compactRate(value * 1_048_576)
        case .power:
            return value >= 10 ? String(format: "%.0fW", value) : String(format: "%.1fW", value)
        }
    }

    var body: some SwiftalView {
        let size = Size2D(width: HistoryDetailBottomPlate.width, height: HistoryDetailBottomPlate.height)
        let contrast = options.increaseContrast
        let lowPower = options.lowPower
        let stowFocused = focusedID == "history.plinth.bottom.stow"

        return L10n.withLocale(language.rawValue) {
            let meta = headerMeta()
            let rows = entries()
            let stowRect = HistoryDetailBottomPlate.stowRect

            return ZStack(alignment: .topLeading) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        HistoryTopProcessPlate.drawChassis(&local, size: size, contrast: contrast, lowPower: lowPower)
                        HistoryDetailBottomPlate.drawHeader(&local, tag: meta.tag, subtitle: meta.subtitle,
                                                            stowFocused: stowFocused, contrast: contrast, lowPower: lowPower)
                        for (index, entry) in rows.enumerated() {
                            HistoryDetailBottomPlate.drawEntry(&local, entry, index: index,
                                                               contrast: contrast, lowPower: lowPower)
                        }
                    }
                }
                .frame(width: size.width, height: size.height)

                ForEach(0..<HistoryDetailBottomPlate.rowCount, id: \.self) { index in
                    let rect = HistoryDetailBottomPlate.rowRect(index)
                    Canvas(size: Size2D(width: rect.width, height: rect.height)) { _, _ in }
                        .frame(width: rect.width, height: rect.height)
                        .accessibility(identifier: "history.plinth.bottom.row.\(index)", label: rows[index].spoken, role: .staticText)
                        .padding(EdgeInsets(top: rect.y, leading: rect.x))
                }

                Canvas(size: Size2D(width: stowRect.width, height: stowRect.height)) { _, _ in }
                    .frame(width: stowRect.width, height: stowRect.height)
                    .onTap(onClose)
                    .focusable(id: "history.plinth.bottom.stow", action: onClose)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "history.plinth.bottom.stow", label: L10n.text("plinth.stowLabel"), role: .button)
                    .padding(EdgeInsets(top: stowRect.y, leading: stowRect.x))
            }
            .frame(width: size.width, height: size.height)
        }
    }
}
