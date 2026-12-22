import AppKit
import CydeckCore
import Foundation
import Swiftal

/// Persistent bank of fixed-width `GPUNumericStream`s for zero-layout telemetry updates in
/// Low-Power views and the Compact HUD.
///
/// Updates mutate pre-allocated UTF-16 slot buffers and swap pre-warmed `GlyphQuad`s directly on
/// the GPU without invalidating `SwiftalEngine` layout or invoking CoreText line shaping.
final class CydeckNumericStreams: Sendable {
    static let hudCharset = GPUNumericStream.telemetryCharset + "↓↑"
    private static let allowedUnits: Set<UInt16> = Set(hudCharset.utf16)

    // MARK: - Low-Power HUD
    let lowPowerLoad = GPUNumericStream(initial: "0", maxSlots: 4)
    let lowPowerCPU = GPUNumericStream(initial: "—", maxSlots: 6)
    let lowPowerMEM = GPUNumericStream(initial: "—", maxSlots: 6)

    // MARK: - Compact HUD (Minimal & X-Ray)
    private let hudCells: [MenuBarMetric: GPUNumericStream]
    let hudTelemetry = GPUNumericStream(initial: "", maxSlots: 28)
    let hudAgentCount = GPUNumericStream(initial: "0", maxSlots: 4)

    // MARK: - Low-Power Main Panel (System Stratum)
    let panelLoad = GPUNumericStream(initial: "0", maxSlots: 4)
    let panelTelemetry = GPUNumericStream(initial: "", maxSlots: 28)
    private let panelMetrics: [MetricID: GPUNumericStream]
    let panelTopCPU: [GPUNumericStream]
    let panelTopMem: [GPUNumericStream]

    init() {
        var cells = [MenuBarMetric: GPUNumericStream]()
        for metric in MenuBarMetric.allCases {
            cells[metric] = GPUNumericStream(initial: "—", maxSlots: metric == .network ? 7 : 6)
        }
        self.hudCells = cells

        var metrics = [MetricID: GPUNumericStream]()
        for id in MetricID.allCases {
            metrics[id] = GPUNumericStream(initial: "—", maxSlots: id == .network ? 26 : 14)
        }
        self.panelMetrics = metrics

        self.panelTopCPU = (0..<3).map { _ in GPUNumericStream(initial: "", maxSlots: 7) }
        self.panelTopMem = (0..<3).map { _ in GPUNumericStream(initial: "", maxSlots: 8) }
    }

    func hudCell(_ metric: MenuBarMetric) -> GPUNumericStream { hudCells[metric]! }
    func panelMetric(_ id: MetricID) -> GPUNumericStream { panelMetrics[id]! }

    static func supportsStream(_ text: String, maxSlots: Int) -> Bool {
        var count = 0
        for cu in text.utf16 {
            count += 1
            if count > maxSlots || !allowedUnits.contains(cu) { return false }
        }
        return true
    }

    static func compactCellValue(_ cell: StatusMetricCell, showUpload: Bool) -> String {
        let upload = cell.metric == .network && showUpload
        return cell.metric == .network && cell.available
            ? (upload ? "↑" + (cell.secondaryText ?? "") : "↓" + cell.valueText)
            : cell.available ? cell.compactPixelValue : "—"
    }

    static func compactCellColor(_ cell: StatusMetricCell) -> ColorRGBA {
        switch cell.fault {
        case .critical: Ink.danger.rgba
        case .warning: Ink.amber.rgba
        case .none: Ink.text.rgba
        }
    }

    /// Pushes live Compact HUD + Low-Power HUD numeric readings into the GPU streams.
    func update(hud presentation: OverlayPresentation, options: DisplayOptions = DisplayOptions()) {
        let palette = LowPowerPalette(presentation.appearance, options: options)
        let cpuText = presentation.cutaway.components[.cpu].map { $0.compactReading ?? $0.reading } ?? "—"
        let memText = presentation.cutaway.components[.memory].map { $0.compactReading ?? $0.reading } ?? "—"
        lowPowerLoad.set(String(presentation.strain.score), color: palette.text)
        lowPowerCPU.set(cpuText, color: palette.faultColor(presentation.strain.faults[.cpu] ?? .none))
        lowPowerMEM.set(memText, color: palette.faultColor(presentation.strain.faults[.memory] ?? .none))

        for cell in presentation.cells {
            let value = Self.compactCellValue(cell, showUpload: presentation.showUpload)
            hudCell(cell.metric).set(value, color: Self.compactCellColor(cell))
        }
        hudTelemetry.set(presentation.style == .xray ? presentation.telemetry : "")
        hudAgentCount.set(String(presentation.agentCount))
    }

    /// Pushes live Low-Power Main Panel numeric readings into the GPU streams.
    func update(panel state: SwiftalPanelState) {
        let palette = LowPowerPalette(state.data.screen.panelAppearance, options: state.theme.options)
        let strain = state.data.strain
        let faultColor = strain.tier >= .cyberpsychosis ? palette.critical
            : strain.tier >= .elevated ? palette.warning : palette.ok
        panelLoad.set(String(strain.score), color: faultColor)
        let telemetry = OverlayPresentation(
            screen: state.data.screen,
            agentActiveRecently: false,
            options: state.theme.options,
            panelWidth: state.size.width
        ).telemetry
        panelTelemetry.set(telemetry, color: palette.muted)

        for id in MetricID.allCases {
            let info = id == .battery
                ? state.data.powerSlotDisplay
                : (state.data.display(id) ?? MetricDisplay(reading: "—", available: false))
            let fault = strain.faults[id] ?? .none
            let color = !info.available ? palette.muted : palette.faultColor(fault)
            let reading = info.reading.replacingOccurrences(of: "\n", with: "  ")
            panelMetric(id).set(reading, color: color)
        }

        let topRows = Array(state.data.processRows.prefix(3))
        for idx in 0..<3 {
            if idx < topRows.count {
                let row = topRows[idx]
                let color = row.isCulprit ? palette.critical : row.fault == .warning ? palette.warning : palette.text
                panelTopCPU[idx].set(row.cpu, color: color)
                panelTopMem[idx].set(row.memory, color: palette.muted)
            } else {
                panelTopCPU[idx].set("")
                panelTopMem[idx].set("")
            }
        }
    }

    /// True when two settled compact HUD layers share identical structure/chrome and differ only
    /// in numeric values already pushed to `CydeckNumericStreams` (allowing 0-layout GPU updates).
    static func canSkipCompactHUDLayout(from old: SwiftalDeckLayer, to next: SwiftalDeckLayer,
                                        voiceOverEnabled: Bool = NSWorkspace.shared.isVoiceOverEnabled) -> Bool {
        guard !voiceOverEnabled,
              old.isCompact, next.isCompact,
              old.corner == next.corner,
              old.startScale == next.startScale,
              old.isCollapsing == next.isCollapsing,
              old.transformVariant == next.transformVariant,
              let a = old.hud, let b = next.hud else { return false }
        guard a.language == b.language,
              a.availableWidth == b.availableWidth,
              a.viewport == b.viewport,
              a.update == nil && b.update == nil,
              a.theme.options.lowPower == b.theme.options.lowPower,
              a.theme.options.reduceMotion == b.theme.options.reduceMotion,
              a.theme.options.increaseContrast == b.theme.options.increaseContrast,
              a.theme.options.reduceTransparency == b.theme.options.reduceTransparency,
              a.theme.options.gutterEffects == b.theme.options.gutterEffects,
              a.sparkPhaseOverride == b.sparkPhaseOverride,
              a.fanRotors == b.fanRotors else { return false }

        let pa = a.presentation, pb = b.presentation
        guard pa.appearance == pb.appearance,
              pa.style == pb.style,
              pa.isLowPower == pb.isLowPower,
              pa.formFactor == pb.formFactor else { return false }

        // Low-Power HUD fast path: only LOAD / CPU / MEM numeric streams change.
        if b.theme.options.lowPower || pb.isLowPower {
            let paCPU = pa.cutaway.components[.cpu].map { $0.compactReading ?? $0.reading } ?? "—"
            let paMEM = pa.cutaway.components[.memory].map { $0.compactReading ?? $0.reading } ?? "—"
            let pbCPU = pb.cutaway.components[.cpu].map { $0.compactReading ?? $0.reading } ?? "—"
            let pbMEM = pb.cutaway.components[.memory].map { $0.compactReading ?? $0.reading } ?? "—"
            return pa.worstFault == pb.worstFault
                && pa.strain.tier == pb.strain.tier
                && pa.strain.faults[.cpu] == pb.strain.faults[.cpu]
                && pa.strain.faults[.memory] == pb.strain.faults[.memory]
                && supportsStream(paCPU, maxSlots: 6)
                && supportsStream(paMEM, maxSlots: 6)
                && supportsStream(pbCPU, maxSlots: 6)
                && supportsStream(pbMEM, maxSlots: 6)
        }

        // Standard Compact HUD (Minimal & X-Ray) fast path.
        guard pa.historyBoard == nil && pb.historyBoard == nil else { return false }
        // X-Ray cutaway draws dynamic component fills/sparks, so keep layout fresh when cutaway readings change.
        if pb.style == .xray {
            guard pa.cutaway == pb.cutaway,
                  pa.telemetry.count == pb.telemetry.count,
                  supportsStream(pb.telemetry, maxSlots: 28) else { return false }
        }
        guard pa.worstFault == pb.worstFault,
              pa.ice == pb.ice,
              pa.sparkPhase == pb.sparkPhase,
              pa.strain.tier == pb.strain.tier,
              SwiftalStrainGauge.litSegments(pa.strain.score) == SwiftalStrainGauge.litSegments(pb.strain.score),
              pa.strain.faults == pb.strain.faults,
              pa.showsAgentBadge == pb.showsAgentBadge,
              pa.agentActive == pb.agentActive,
              String(pa.agentCount).count == String(pb.agentCount).count,
              pa.showUpload == pb.showUpload,
              pa.cells.count == pb.cells.count else { return false }

        for (ca, cb) in zip(pa.cells, pb.cells) {
            let segA = ca.metric == .network && pa.showUpload ? ca.secondarySegments : ca.segments
            let segB = cb.metric == .network && pb.showUpload ? cb.secondarySegments : cb.segments
            guard ca.metric == cb.metric,
                  ca.fault == cb.fault,
                  ca.available == cb.available,
                  segA == segB else { return false }
            let val = compactCellValue(cb, showUpload: pb.showUpload)
            guard supportsStream(val, maxSlots: cb.metric == .network ? 7 : 6) else { return false }
        }
        return true
    }

    /// True when two Low-Power Main Panel states share identical geometry/chrome/bars/identities
    /// and differ only in numeric readouts already pushed to `CydeckNumericStreams`.
    static func canSkipLowPowerPanelLayout(from old: SwiftalPanelState, to next: SwiftalPanelState,
                                           voiceOverEnabled: Bool = NSWorkspace.shared.isVoiceOverEnabled) -> Bool {
        guard !voiceOverEnabled,
              old.theme.options.lowPower, next.theme.options.lowPower,
              old.theme.options.increaseContrast == next.theme.options.increaseContrast,
              old.theme.options.reduceTransparency == next.theme.options.reduceTransparency,
              old.focusedID == next.focusedID,
              old.gitHubStarState == next.gitHubStarState,
              old.stratum == .system, next.stratum == .system,
              !old.showSettingsSheet, !next.showSettingsSheet,
              old.memoryPanel == .closed, next.memoryPanel == .closed,
              old.size == next.size,
              old.language == next.language,
              old.standalone == next.standalone,
              old.bezelless == next.bezelless,
              old.hideSharedElements == next.hideSharedElements,
              old.softwareUpdate == next.softwareUpdate,
              old.selectedMetric == next.selectedMetric,
              old.canGoBack == next.canGoBack,
              old.data.screen.panelAppearance == next.data.screen.panelAppearance,
              old.data.screen.debugZoneLabelsEnabled == next.data.screen.debugZoneLabelsEnabled,
              old.data.screen.hardware == next.data.screen.hardware,
              old.data.screen.overlayOptions == next.data.screen.overlayOptions,
              old.data.screen.liveMemoryPressure == next.data.screen.liveMemoryPressure,
              (old.data.screen.sample != nil) == (next.data.screen.sample != nil) else { return false }

        // Rail badges on tab bar.
        let ba = SwiftalMainPanelView.RailBadges(old.data)
        let bb = SwiftalMainPanelView.RailBadges(next.data)
        guard ba.load == bb.load,
              (bb.load < .elevated || ba.score == bb.score),
              ba.orphans == bb.orphans,
              ba.agents == bb.agents,
              ba.severity == bb.severity else { return false }

        // Strain summary bar width (quantized to 1 pt so bar never goes stale).
        let innerW = max(120, Float(next.size.width) - 20)
        let summaryBarW = max(20, innerW - 16)
        func quantize(_ fraction: Double?, width: Float) -> Int {
            guard let fraction, fraction.isFinite else { return -1 }
            let clamped = Float(min(1, max(0, fraction)))
            guard clamped > 0 else { return 0 }
            return Int(max(clamped > 0.01 ? 2 : 0, width * clamped).rounded())
        }
        guard old.data.strain.tier == next.data.strain.tier,
              old.data.strain.faults == next.data.strain.faults,
              quantize(Double(old.data.strain.score) / 100, width: summaryBarW)
                  == quantize(Double(next.data.strain.score) / 100, width: summaryBarW) else { return false }

        let oldTel = OverlayPresentation(screen: old.data.screen, agentActiveRecently: false,
                                         options: old.theme.options, panelWidth: old.size.width).telemetry
        let nextTel = OverlayPresentation(screen: next.data.screen, agentActiveRecently: false,
                                          options: next.theme.options, panelWidth: next.size.width).telemetry
        guard oldTel.isEmpty == nextTel.isEmpty,
              oldTel == nextTel || (supportsStream(oldTel, maxSlots: 28) && supportsStream(nextTel, maxSlots: 28)) else {
            return false
        }

        // 2x3 metric cards: detail strings, availability, and bar widths must match; numeric readings stream in place.
        let cardBarW = max(12, (innerW - 6) / 2 - 16)
        for id in MetricID.allCases {
            let aInfo = id == .battery ? old.data.powerSlotDisplay : (old.data.display(id) ?? MetricDisplay(reading: "—", available: false))
            let bInfo = id == .battery ? next.data.powerSlotDisplay : (next.data.display(id) ?? MetricDisplay(reading: "—", available: false))
            guard aInfo.available == bInfo.available,
                  aInfo.detail == bInfo.detail,
                  (aInfo.fraction != nil) == (bInfo.fraction != nil),
                  quantize(aInfo.fraction, width: cardBarW) == quantize(bInfo.fraction, width: cardBarW) else {
                return false
            }
            let maxSlots = id == .network ? 26 : 14
            let aReading = aInfo.reading.replacingOccurrences(of: "\n", with: "  ")
            let bReading = bInfo.reading.replacingOccurrences(of: "\n", with: "  ")
            guard aReading == bReading
                || (supportsStream(aReading, maxSlots: maxSlots) && supportsStream(bReading, maxSlots: maxSlots)) else {
                return false
            }
        }

        // Top 3 process rows: same identities/names/faults; CPU & memory readouts stream in place.
        let aRows = Array(old.data.processRows.prefix(3))
        let bRows = Array(next.data.processRows.prefix(3))
        guard aRows.count == bRows.count else { return false }
        for (ra, rb) in zip(aRows, bRows) {
            guard ra.id == rb.id,
                  ra.pid == rb.pid,
                  ra.startToken == rb.startToken,
                  ra.name == rb.name,
                  ra.isCulprit == rb.isCulprit,
                  ra.fault == rb.fault else { return false }
            let aStreamable = supportsStream(ra.cpu, maxSlots: 7) && supportsStream(ra.memory, maxSlots: 8)
            let bStreamable = supportsStream(rb.cpu, maxSlots: 7) && supportsStream(rb.memory, maxSlots: 8)
            guard (ra.cpu == rb.cpu && ra.memory == rb.memory) || (aStreamable && bStreamable) else { return false }
        }
        return true
    }
}
