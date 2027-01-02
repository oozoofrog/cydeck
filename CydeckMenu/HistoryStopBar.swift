import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The one alert rule as a stop bar: each process pushes a rod along a log scale, and a rod that reaches the threshold trips the bell.
struct HistoryStopBar: Sendable {
    struct Rod: Sendable {
        let node: ProcessTree.Node
        /// In the unit of the threshold.
        let value: Double
        let isOver: Bool
    }

    static let rodLimit = HistoryProcessBayGeometry.rowCount // 5

    let metric: OriginMetric
    let threshold: Double
    let armed: Bool
    let rods: [Rod]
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

    /// Place on the log scale, `0...1`. Equal steps are equal ratios.
    static func place(_ value: Double, _ metric: OriginMetric) -> Float {
        let range = ThresholdStepper.range(metric)
        guard value.isFinite, value > range.lowerBound else { return 0 }
        return Float(min(1, log(value / range.lowerBound) / log(range.upperBound / range.lowerBound)))
    }

    /// Inverse log-scale mapping from `0...1` track position back to a real threshold value.
    static func value(at fraction: Float, _ metric: OriginMetric) -> Double {
        let range = ThresholdStepper.range(metric)
        let clamped = Double(min(1, max(0, fraction)))
        return range.lowerBound * pow(range.upperBound / range.lowerBound, clamped)
    }

    static func marks(_ metric: OriginMetric) -> [(value: Double, text: String)] {
        switch metric {
        case .cpu: [(5, "5"), (25, "25"), (100, "100"), (400, "400"), (1600, "1600")]
        case .memory: [(256, "256M"), (1024, "1G"), (4096, "4G"), (16384, "16G"), (65536, "64G")]
        case .disk: [(1, "1"), (16, "16"), (128, "128"), (1024, "1G")]
        }
    }
}

/// Unified `240 pt` (`88 + 100 + 52 pt`) `ALERT` Threshold Dial + 5-Row Striker Cartridge Rack.
/// - Header: `CPU · MEM · DISK` shift gate | miniature brass alarm bell escapement + `ALERT` | `수납`.
/// - Row 1: Threshold Control Cartridge — interactive brass lead-screw & sliding vernier nut + tabular odometer + `O | I` armed switch.
/// - Rows 2–6: Top-5 process striker-rod cartridges crossed by one continuous vertical golden threshold wire aligned `±0 px` to Row 1's nut.
struct HistoryStopBarView: SwiftalView {
    let panel: SwiftalPanelState
    let process: SwiftalProcessPanelState
    let controller: SwiftalProcessController
    let bayHeight: Float
    let onClose: @Sendable () -> Void
    let trace: @Sendable (Int32, String?, OriginMetric?) -> Void

    var body: some SwiftalView {
        L10n.withLocale(panel.language.rawValue) { machine }
    }

    private var machine: AnySwiftalView {
        let bay = HistoryBay(panel, height: bayHeight), size = bay.size
        let contrast = bay.contrast, lowPower = bay.lowPower
        let still = panel.theme.options.reduceMotion || lowPower
        let stop = HistoryStopBar(panel.data.screen.tree, process)
        let tree = panel.data.screen.tree
        let metric = stop.metric
        let armed = stop.armed
        let ringing = stop.isRinging

        let hL = HistoryPlinth.headerLeftRect
        let hC = HistoryPlinth.headerCenterRect
        let hR = HistoryPlinth.headerRightRect

        let tRowY = HistoryPlinth.firstRowY
        let tL = HistoryPlinth.rowLeftRect(y: tRowY)
        let tC = HistoryPlinth.rowCenterRect(y: tRowY)
        let tR = HistoryPlinth.rowRightRect(y: tRowY)

        // Exact shared X coordinate linking Row 1's lead-screw vernier nut and Rows 2–6's continuous vertical wire (±0 px!).
        // Disjoint layout inside `tC` (`[88, 188]`): left thumbwheel step `[90, 102]`, scrub track `[103, 173]`, right step `[174, 186]`.
        let scaleLeft = tC.x + 15.0
        let scaleRight = tC.maxX - 15.0
        let scaleSpan = scaleRight - scaleLeft
        let thresholdFrac = HistoryStopBar.place(stop.threshold, metric)
        let thresholdX = scaleLeft + thresholdFrac * scaleSpan

        let firstStrikerY = tRowY + HistoryPlinth.rowPitch
        let lastStrikerBottom = firstStrikerY + Float(HistoryStopBar.rodLimit - 1) * HistoryPlinth.rowPitch + HistoryPlinth.rowHeight
        let hasBanner = process.alertMessage != nil || process.offerSettings
        let bannerY = lastStrikerBottom + HistoryPlinth.rowGap
        let bannerRect = Rect2D(x: 0, y: bannerY, width: HistoryPlinth.bayWidth, height: HistoryPlinth.alertBannerHeight)

        let numberText = ThresholdStepper.readout(stop.threshold)
        let thresholdReadout = metric == .cpu ? "\(numberText)%" : "\(numberText) \(metric.thresholdUnit)"
        let thresholdLabel = L10n.text("alerts.threshold", metric.label)
        let shortThresholdTag = PrimitiveEmitter.plinthFit([L10n.text("alerts.threshold", metric.tag), metric.tag], tL.width - 12, least: 5.4)
        let toggleLabel = L10n.text("alerts.toggle")
        let focusedMetric: OriginMetric? = OriginMetric.allCases.first { panel.focusedID == "process.sort." + $0.rawValue }
        let statusSub: String = if !armed {
            // The gate on the left shows the metric too, so a long text can do without it.
            PrimitiveEmitter.plinthFit([L10n.text("alerts.off", metric.tag),
                                        L10n.text("alerts.off", metric.tag).components(separatedBy: " · ")[0]], hC.width - 34, least: 5)
        } else if ringing {
            L10n.text("alerts.count", metric.tag, stop.over)
        } else {
            L10n.text("bay.coupled")
        }
        let spokenState: String = {
            if !armed {
                return L10n.text("alerts.off", metric.label)
            } else if ringing, let leader = stop.rods.first {
                let lead = leader.node.name + " " + leader.node.own.display(metric)
                if stop.over > 1 {
                    return lead + " · " + L10n.text("orphan.more", String(stop.over - 1))
                }
                return lead
            } else {
                return L10n.text("plinth.noneOver")
            }
        }()
        let messageText = process.alertMessage.map { L10n.text($0) }
        let range = ThresholdStepper.range(metric)
        let screwChamberY = tC.y + 3.0
        let screwY = screwChamberY + (tC.height - 6.0) - 6.2
        let wireColor: ColorRGBA = contrast ? F.ivory : (armed ? F.amber : F.mix(F.parchment, F.castIron, 0.45))

        let stopBarOverlay: (() -> AnySwiftalView)? = !still ? {
            AnySwiftalView(ZStack(alignment: .topLeading) {
                // GPU-gliding striker hammer heads for all 5 process rows (`history.glide.stopbar.rod.<0..4>`).
                (0..<HistoryStopBar.rodLimit).map { i -> AnySwiftalView in
                    let y = firstStrikerY + Float(i) * HistoryPlinth.rowPitch
                    let rC = HistoryPlinth.rowCenterRect(y: y)
                    let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: rC.height - 6.0)
                    guard i < stop.rods.count else { return AnySwiftalView(EmptyView()) }
                    let rod = stop.rods[i]
                    let place = HistoryStopBar.place(rod.value, metric)
                    guard place > 0.001 else { return AnySwiftalView(EmptyView()) }
                    let reach = min(scaleSpan, place * scaleSpan)
                    let isOver = rod.isOver && armed
                    return AnySwiftalView(Surface3D(id: HistoryGlideDrive.prefix + "stopbar.rod.\(i)",
                                                    transform: Transform3D(translation: SIMD3(reach, 0, 0))) {
                        bay.canvas { out in
                            Self.drawStrikerHammerHead(&out, tipX: scaleLeft, midY: chamber.midY,
                                                       isOver: isOver, contrast: contrast)
                        }
                    })
                }
                // GPU-gliding lead-screw vernier nut & continuous vertical threshold stop-bar wire.
                Surface3D(id: HistoryGlideDrive.prefix + "stopbar",
                          transform: Transform3D(translation: SIMD3(thresholdX - scaleLeft, 0, 0))) {
                    bay.canvas { out in
                        Self.drawThresholdAssembly(&out, atX: scaleLeft, screwY: screwY, firstStrikerY: firstStrikerY,
                                                   lastStrikerBottom: lastStrikerBottom, armed: armed,
                                                   wireColor: wireColor, contrast: contrast)
                    }
                }
            }.frame(width: size.width, height: size.height, alignment: .topLeading))
        } : nil

        return AnySwiftalView(ZStack(alignment: .topLeading) {
            bay.picture(rackRows: HistoryStopBar.rodLimit + 1, bodyOverlay: stopBarOverlay) { out in
                // Vertical rack guide rails behind center chambers
                for rx: Float in [tC.x + 12, tC.maxX - 12] {
                    F.girder(&out, Point2D(x: rx, y: hC.maxY - 1), Point2D(x: rx, y: lastStrikerBottom), width: 2.2)
                }

                // Header Left: CPU · MEM · DISK shift gate
                F.bayMetricShiftGate(&out, rect: hL, active: metric, focusedMetric: focusedMetric, contrast: contrast)

                // Header Center: 4-state miniature brass alarm bell escapement + trip lever link + ALERT plaque + status
                F.bayChassisPlate(&out, hC, rim: contrast ? F.ivory : (ringing ? F.rustBright : F.brassBright), contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.x, y: hC.midY, height: hC.height - 8, contrast: contrast)
                F.bayHingeKnuckles(&out, x: hC.maxX, y: hC.midY, height: hC.height - 8, contrast: contrast)
                let bellCenter = Point2D(x: hC.x + 15.5, y: hC.midY)
                let bellWarning = process.alertMessage != nil && !ringing
                // Vertical-to-horizontal brass trip lever connecting Row 1's stop-bar yoke directly to the header bell hammer stud.
                let bellStud = Point2D(x: bellCenter.x - 6.8, y: bellCenter.y + 5.8)
                let tripPts = [
                    Point2D(x: thresholdX, y: tC.y + 3.0),
                    Point2D(x: thresholdX, y: hC.maxY - 2.2),
                    Point2D(x: bellStud.x, y: hC.maxY - 2.2),
                    bellStud
                ]
                out.polyline(tripPts, color: F.rivetShadow, width: 2.2, glow: 0)
                out.polyline(tripPts, color: contrast ? F.ivory : (ringing ? F.rustBright : (armed ? F.amber : F.brassDark)), width: 1.0, glow: 0)
                Self.drawMiniAlarmBell(&out, center: bellCenter,
                                       ringing: ringing, warning: bellWarning, armed: armed, contrast: contrast)
                out.plinthPlate("ALERT", Rect2D(x: hC.x + 31, y: hC.y + 3.5, width: 42, height: 11.5),
                                alignment: .leading, metal: ringing ? F.rustBright : (armed ? F.amberWarm : F.brass),
                                contrast: contrast, lowPower: lowPower)
                out.plinthText(statusSub, Rect2D(x: hC.x + 31, y: hC.y + 17.5, width: hC.width - 34, height: 9.0),
                               size: 5.8, least: 5.0,
                               contrast ? F.ivory : (ringing ? F.rustBright : (armed ? F.amber : F.parchment)))

                // Header Right: `수납`
                F.bayStowLatch(&out, rect: hR, focused: panel.focusedID == "history.plinth.close", contrast: contrast)

                // Row 1 — Threshold Control Cartridge (`88 + 100 + 52 pt`)
                let row1Rim: ColorRGBA = contrast ? F.ivory : (armed ? F.amberWarm : F.brassDark)
                F.bayChassisPlate(&out, tL, rim: row1Rim, contrast: contrast)
                F.bayChassisPlate(&out, tC, rim: contrast ? F.ivory : (panel.focusedID == "process.threshold" ? F.verdigrisBright : row1Rim), contrast: contrast)
                F.bayChassisPlate(&out, tR, rim: row1Rim, contrast: contrast)
                F.bayHingeKnuckles(&out, x: tC.x, y: tC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)
                F.bayHingeKnuckles(&out, x: tC.maxX, y: tC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)

                // Row 1 Left: Threshold & Armed subtitle plaque
                let tPlaque = Rect2D(x: tL.x + 3.5, y: tL.y + 3.2, width: tL.width - 7.0, height: tL.height - 6.4)
                out.roundedRect(tPlaque, fill: F.rivetShadow, cornerRadius: 1.8,
                                border: contrast ? F.ivory : F.brassDark, borderWidth: 0.7)
                out.plinthText(shortThresholdTag, Rect2D(x: tPlaque.x + 3.5, y: tPlaque.y + 1.5, width: tPlaque.width - 7, height: 11.0),
                               size: 6.8, least: 5.4, F.ivory, bold: true)
                out.plinthText(toggleLabel, Rect2D(x: tPlaque.x + 3.5, y: tPlaque.y + 13.0, width: tPlaque.width - 7, height: 9.0),
                               size: 5.8, least: 5.0, contrast ? F.ivory : F.parchment)

                // Row 1 Center: Calibrated log scale + threaded brass lead-screw + sliding vernier nut
                let screwChamber = Rect2D(x: tC.x + 3.5, y: tC.y + 3.0, width: tC.width - 7.0, height: tC.height - 6.0)
                out.roundedRect(screwChamber, fill: F.rivetShadow, cornerRadius: 1.8,
                                border: contrast ? F.ivory : (armed ? F.amber : F.brassDark), borderWidth: 0.75)
                // Log scale ticks & endpoint-prioritized measured labels (never drop min/max endpoints like `5` or `1600`!).
                for step in 0...12 {
                    let tx = scaleLeft + scaleSpan * Float(step) / 12.0
                    out.line(from: Point2D(x: tx, y: screwY - 4.2), to: Point2D(x: tx, y: screwY - 6.0),
                             color: F.brassDark.opacity(0.7), width: 0.45, glow: 0)
                }
                let marks = HistoryStopBar.marks(metric)
                let markFont = F.instrumentFont(5.0, weight: .bold)
                var placedMarks: [(index: Int, text: String, box: Rect2D)] = []
                func makeMarkBox(index: Int) -> Rect2D {
                    let mark = marks[index]
                    let mx = scaleLeft + HistoryStopBar.place(mark.value, metric) * scaleSpan
                    let w = max(6.0, markFont.width(of: mark.text) + 1.6)
                    let clampedX = max(screwChamber.x + 1.0, min(screwChamber.maxX - 1.0 - w, mx - w * 0.5))
                    return Rect2D(x: clampedX, y: screwChamber.y + 1.0, width: w, height: 7.5)
                }
                for mark in marks {
                    let mx = scaleLeft + HistoryStopBar.place(mark.value, metric) * scaleSpan
                    out.line(from: Point2D(x: mx, y: screwY - 4.0), to: Point2D(x: mx, y: screwY - 7.2),
                             color: contrast ? F.ivory : F.parchment, width: 0.65, glow: 0)
                }
                // Place endpoints first (min & max), then interior ticks that clear all placed labels by >= 1.4 pt.
                var priorityOrder: [Int] = []
                if !marks.isEmpty { priorityOrder.append(0) }
                if marks.count > 1 { priorityOrder.append(marks.count - 1) }
                if marks.count > 2 { priorityOrder.append(contentsOf: 1..<(marks.count - 1)) }
                for idx in priorityOrder {
                    let box = makeMarkBox(index: idx)
                    let collides = placedMarks.contains { existing in
                        box.x < existing.box.maxX + 1.4 && box.maxX + 1.4 > existing.box.x
                    }
                    if !collides || idx == 0 || idx == marks.count - 1 {
                        placedMarks.append((idx, marks[idx].text, box))
                    }
                }
                for entry in placedMarks.sorted(by: { $0.index < $1.index }) {
                    out.emit(TextRun(text: entry.text, frame: entry.box, font: markFont,
                                     color: contrast ? F.ivory : F.parchment, alignment: .center, lineLimit: 1))
                }
                // Threaded brass micrometer lead-screw bar anchored by twin knurled thumbwheels & cast-iron end bearings
                F.rod(&out, Point2D(x: scaleLeft - 2.5, y: screwY), Point2D(x: scaleRight + 2.5, y: screwY),
                      gauge: 3.8, shadows: !contrast && !lowPower)
                var tx = scaleLeft
                while tx < scaleRight {
                    out.line(from: Point2D(x: tx, y: screwY + 1.7), to: Point2D(x: tx + 1.4, y: screwY - 1.7),
                             color: F.rivetShadow.opacity(0.75), width: 0.7, glow: 0)
                    tx += 3.0
                }
                // Twin knurled brass micrometer end-thumbwheels clamping the lead-screw
                for kx in [screwChamber.x + 2.6, screwChamber.maxX - 5.2] {
                    let wheel = Rect2D(x: kx, y: screwY - 4.2, width: 2.8, height: 8.4)
                    out.roundedRect(wheel.expanded(0.35), fill: F.rivetShadow, cornerRadius: 0.7)
                    out.roundedRect(wheel, fill: contrast ? F.ivory : F.brass, cornerRadius: 0.5,
                                    border: F.rivetShadow, borderWidth: 0.4)
                    for ky in stride(from: wheel.y + 1.5, to: wheel.maxY - 1.0, by: 2.0) {
                        out.line(from: Point2D(x: wheel.x + 0.3, y: ky), to: Point2D(x: wheel.maxX - 0.3, y: ky),
                                 color: F.rivetShadow.opacity(0.65), width: 0.5, glow: 0)
                    }
                }

                // Row 1 Right: Top threshold odometer + Bottom `O | I` armed toggle switch
                let odoBox = Rect2D(x: tR.x + 3.8, y: tR.y + 2.8, width: tR.width - 7.6, height: 11.5)
                out.plinthCounter(thresholdReadout, odoBox, armed ? F.amber : F.parchment, alignment: .center, fills: true, contrast: contrast)
                let swRect = Rect2D(x: tR.x + 5.5, y: tR.y + 15.8, width: tR.width - 11.0, height: 12.2)
                HistorySwitch.draw(&out, in: swRect, on: armed, enabled: !process.requesting,
                                   contrast: contrast, focused: panel.focusedID == "process.alerts")

                // Rows 2–6: Top-5 Process Striker-Rod Cartridges
                for i in 0..<HistoryStopBar.rodLimit {
                    let y = firstStrikerY + Float(i) * HistoryPlinth.rowPitch
                    let rL = HistoryPlinth.rowLeftRect(y: y)
                    let rC = HistoryPlinth.rowCenterRect(y: y)
                    let rR = HistoryPlinth.rowRightRect(y: y)
                    let rod = i < stop.rods.count ? stop.rods[i] : nil
                    let isOver = (rod?.isOver == true) && armed
                    let rim: ColorRGBA = contrast ? F.ivory : (isOver ? F.rustBright : F.brassDark)

                    F.bayChassisPlate(&out, rL, rim: rim, contrast: contrast)
                    F.bayChassisPlate(&out, rC, rim: contrast ? F.ivory : (isOver ? F.rustBright : F.brass), contrast: contrast)
                    F.bayChassisPlate(&out, rR, rim: rim, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.x, y: rC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)
                    F.bayHingeKnuckles(&out, x: rC.maxX, y: rC.midY, height: HistoryPlinth.rowHeight - 8, contrast: contrast)

                    let chamber = Rect2D(x: rC.x + 3.5, y: rC.y + 3.0, width: rC.width - 7.0, height: rC.height - 6.0)
                    out.roundedRect(chamber, fill: F.rivetShadow, cornerRadius: 1.8,
                                    border: contrast ? F.ivory : (isOver ? F.rustBright : F.brassDark), borderWidth: 0.75)
                    if isOver && !contrast {
                        out.roundedRect(chamber.expanded(-1.0), fill: F.rustRed.opacity(0.22), cornerRadius: 1.2)
                    }

                    if let rod {
                        let origin = tree.map { ProcessOrigin(tree: $0, node: rod.node) }
                        let owned = origin?.agentTarget != nil
                        let launchd = L10n.text("origin.launchd")
                        let known = origin?.agentTarget?.displayName ?? origin?.origin ?? launchd
                        let source = known == launchd ? PrimitiveEmitter.plinthFit([launchd, "launchd"], rL.width - 28.8, least: 5) : known
                        let heat = HistoryPlinthLoad.heat(rod.node.own.value(metric), metric)

                        F.bayRankMedallion(&out, center: Point2D(x: rL.x + 10.5, y: rL.midY),
                                           text: isOver ? "!" : "\(i + 1)",
                                           accent: isOver ? F.rustBright : F.brass, contrast: contrast)
                        let plate = Rect2D(x: rL.x + 19, y: rL.y + 3.2, width: rL.width - 22.8, height: rL.height - 6.4)
                        out.roundedRect(plate, fill: F.rivetShadow, cornerRadius: 1.8,
                                        border: contrast ? F.ivory : (isOver ? F.rustRed : F.brassDark), borderWidth: 0.7)
                        out.plinthText(rod.node.name, Rect2D(x: plate.x + 3, y: plate.y + 1.5, width: plate.width - 6, height: 11),
                                       size: 7.0, least: 5.5, F.ivory, bold: true)
                        out.plinthText(source, Rect2D(x: plate.x + 3, y: plate.y + 13.0, width: plate.width - 6, height: 8.8),
                                       size: 5.8, least: 5.0, contrast ? F.ivory : (owned ? F.verdigrisBright : F.parchment))

                        // Center 100 pt: Pneumatic spring-loaded cylindrical brass striker plunger mechanism (ZERO flat bars!)
                        let place = HistoryStopBar.place(rod.value, metric)
                        let reach = place * scaleSpan
                        let rodCol = contrast ? F.ivory : (isOver ? F.rustBright : HistoryPlinthLoad.metal(heat, contrast: false))
                        let steel = F.mix(F.parchment, F.castIron, 0.35)

                        // 1. Top & bottom engraved brass guide rails inside striker trough
                        if !contrast {
                            for gy in [chamber.y + 3.0, chamber.maxY - 3.0] {
                                out.line(from: Point2D(x: scaleLeft, y: gy), to: Point2D(x: scaleRight, y: gy),
                                         color: F.brassDark.opacity(0.55), width: 0.6, glow: 0)
                            }
                        }

                        // 2. Left bolted cast-iron pneumatic cylinder head & brass gland nut (strictly left of `scaleLeft = 103`)
                        let cyl = Rect2D(x: chamber.x + 2.0, y: chamber.midY - 6.2, width: 6.2, height: 12.4)
                        out.chamferRect(cyl.expanded(0.35), cut: 1.0, fill: F.rivetShadow)
                        out.chamferRect(cyl, cut: 0.9, fill: contrast ? F.sootCharcoal : F.castIron,
                                        border: contrast ? F.ivory : F.brass, borderWidth: 0.55)
                        out.roundedRect(Rect2D(x: cyl.maxX - 0.5, y: chamber.midY - 3.6, width: 2.2, height: 7.2),
                                        fill: contrast ? F.ivory : F.brass, cornerRadius: 0.5,
                                        border: F.rivetShadow, borderWidth: 0.4)

                        let shaftStart = cyl.maxX + 1.2
                        if place <= 0.001 {
                            // Resting stub strictly left of minimum threshold (`scaleLeft = 103.0`) so sub-minimum readings never protrude past the wire!
                            let stub = Rect2D(x: shaftStart, y: chamber.midY - 3.2, width: max(1.4, scaleLeft - shaftStart - 1.2), height: 6.4)
                            out.chamferRect(stub.expanded(0.3), cut: 0.7, fill: F.rivetShadow)
                            out.chamferRect(stub, cut: 0.6, fill: contrast ? F.ivory : F.brassDark,
                                            border: F.rivetShadow, borderWidth: 0.35)
                        } else {
                            // Leading face of striker hammer lands at exact calibrated log-scale `tipX = scaleLeft + reach`!
                            let tipX = min(scaleRight, scaleLeft + reach)
                            let tipW: Float = min(5.0, max(2.8, tipX - shaftStart))
                            let tipLeft = tipX - tipW

                            // 3. Turned cylindrical brass striker plunger shaft extending from gland nut to hammer head
                            if tipLeft > shaftStart + 1.0 {
                                out.line(from: Point2D(x: shaftStart, y: chamber.midY), to: Point2D(x: tipLeft, y: chamber.midY),
                                         color: F.rivetShadow, width: 4.8, glow: 0)
                                out.line(from: Point2D(x: shaftStart, y: chamber.midY), to: Point2D(x: tipLeft, y: chamber.midY),
                                         color: rodCol, width: 3.2, glow: 0)
                                if !contrast {
                                    out.line(from: Point2D(x: shaftStart, y: chamber.midY - 0.8), to: Point2D(x: tipLeft, y: chamber.midY - 0.8),
                                             color: F.ivory.opacity(0.55), width: 0.75, glow: 0)
                                }
                            }

                            // 4. Continuous coiled helical steel return spring anchored from cylinder gland nut to hammer collar
                            let springEnd = tipLeft - 1.8
                            if springEnd > shaftStart + 2.5 {
                                F.bayHelicalSpring(&out, from: shaftStart + 0.4, to: springEnd, y: chamber.midY,
                                                   radius: 3.4, coils: max(3, min(11, Int((springEnd - shaftStart) / 3.8))),
                                                   color: steel, contrast: contrast)
                            }

                            // 5. Machined collar ring + beveled brass striker hammer head ending at exact `tipX`
                            // (drawn here when `still`; GPU `history.glide.stopbar.rod.<i>` glides it otherwise).
                            if still {
                                Self.drawStrikerHammerHead(&out, tipX: tipX, midY: chamber.midY,
                                                           isOver: isOver, contrast: contrast)
                            }
                        }

                        // 6. Pivoting brass trip pawl gate on the stop-bar + hinged red-enamel semaphore flag when tripped
                        if isOver {
                            let pawlPivot = Point2D(x: thresholdX, y: chamber.midY - 5.2)
                            let pawlTip = Point2D(x: min(chamber.maxX - 3.0, thresholdX + 5.2), y: chamber.midY - 1.0)
                            out.line(from: pawlPivot, to: pawlTip, color: F.rivetShadow, width: 2.2, glow: 0)
                            out.line(from: pawlPivot, to: pawlTip, color: contrast ? F.ivory : F.amberWarm, width: 1.1, glow: 0)
                            let pinPt = Point2D(x: min(chamber.maxX - 10.0, thresholdX + 2.2), y: chamber.y + 4.6)
                            let flag = Rect2D(x: pinPt.x + 1.0, y: chamber.y + 2.2, width: 7.0, height: 4.8)
                            out.chamferRect(flag.expanded(0.35), cut: 0.7, fill: F.rivetShadow)
                            out.chamferRect(flag, cut: 0.6, fill: contrast ? F.ivory : F.rustBright,
                                            border: F.brassBright, borderWidth: 0.45)
                            out.circle(.disk(pinPt, 1.5), fill: contrast ? F.ivory : F.brassBright)
                            out.circle(.disk(pinPt, 0.75), fill: F.rivetShadow)
                        }

                        // Right 52 pt: Tabular load odometer
                        let readingText = rod.node.own.display(metric)
                        F.bayOdometerWindow(&out, rect: rR, text: readingText,
                                            ink: isOver ? F.amber : F.ivory, contrast: contrast,
                                            highlightBorder: isOver ? F.rustBright : nil)
                    } else if i == 0 {
                        let emptyText = tree == nil ? L10n.text("origin.loading") : L10n.text("plinth.noneOver")
                        out.plinthNotice(emptyText, chamber.expanded(-2), size: 6.0,
                                         contrast ? F.ivory : F.parchment, alignment: .center)
                        F.bayOdometerWindow(&out, rect: rR, text: "—", ink: F.parchment, contrast: contrast)
                    } else {
                        F.bayBlankingSlot(&out, chamber: chamber, contrast: contrast)
                        F.bayOdometerWindow(&out, rect: rR, text: "—", ink: F.parchment, contrast: contrast)
                    }
                }

                // Optional bottom alert permission / settings banner inside `240 pt`
                if hasBanner {
                    F.bayChassisPlate(&out, bannerRect, rim: contrast ? F.ivory : F.amberWarm, contrast: contrast)
                    let textW = bannerRect.width - (process.offerSettings ? 70 : 12)
                    out.plinthNotice(messageText ?? L10n.text("alerts.permission"),
                                     Rect2D(x: bannerRect.x + 6, y: bannerRect.y + 3, width: textW, height: bannerRect.height - 6),
                                     contrast ? F.ivory : F.amber)
                    if process.offerSettings {
                        let sBtn = Rect2D(x: bannerRect.maxX - 62, y: bannerRect.y + 4, width: 56, height: bannerRect.height - 8)
                        F.bayMachinedLever(&out, title: L10n.text("settings.title"), rect: sBtn, metal: F.amberWarm,
                                           focused: panel.focusedID == "process.settings", contrast: contrast, fontSize: 6.2)
                    }
                }

                // Stationary path (Reduce Motion / Low Power): emit threshold nut, vertical wire, anchor pins & unarmed clamp LAST
                // so they composite cleanly ON TOP of all 5 opaque striker row wells, matching the animated `Surface3D` path!
                if still {
                    Self.drawThresholdAssembly(&out, atX: thresholdX, screwY: screwY, firstStrikerY: firstStrikerY,
                                               lastStrikerBottom: lastStrikerBottom, armed: armed,
                                               wireColor: wireColor, contrast: contrast)
                }
            }

            // Header Left: metric gate hit zones
            OriginMetric.allCases.enumerated().map { idx, m in
                let keyW = (hL.width - 10) / 3
                let kx = hL.x + 5 + Float(idx) * keyW
                return bay.hitZone(id: "process.sort." + m.rawValue,
                               label: L10n.text("alerts.metric") + ", " + m.label,
                               rect: Rect2D(x: kx, y: hL.y + 4, width: keyW, height: hL.height - 8),
                               help: L10n.text("alerts.metricHelp"),
                               role: .radioButton, isSelected: m == metric,
                               onAdjust: { delta in selectMetric(metric, delta) }) {
                    controller.abortScrub()
                    controller.update(focus: "process.sort." + m.rawValue) { $0.metric = m }
                }
            }

            bay.stowHitZone(onClose: onClose)

            // Row 1 Center: Strictly disjoint hit zones (`[90, 102]` decrease | `[103, 173]` scrub track | `[174, 186]` increase).
            // Binds a unique per-capture `gestureID` on `.began` via `makeScrubHandler` so stale or overlapping captures never leak.
            let scrubRect = Rect2D(x: scaleLeft, y: tC.y + 4, width: scaleSpan, height: tC.height - 8)
            let takesInput = bay.takesInput, onScrub = controller.makeScrubHandler(metric: metric, fallbackWidth: scrubRect.width)
            Canvas(size: Size2D(width: scrubRect.width, height: scrubRect.height)) { _, _ in }
                .frame(width: scrubRect.width, height: scrubRect.height)
                .onDrag { if takesInput { onScrub($0) } }
                .focusable(id: "process.threshold", onAdjust: { if takesInput { controller.adjust($0) } })
                .cursor(.pointingHand)
                .accessibility(identifier: "process.threshold", label: thresholdLabel,
                               value: numberText + " " + ThresholdStepper.spokenUnit(metric),
                               help: L10n.text("alerts.step", ThresholdStepper.readout(ThresholdStepper.step(metric)), metric.thresholdUnit),
                               role: .slider)
                .padding(EdgeInsets(top: scrubRect.y, leading: scrubRect.x))

            // Disjoint left/right knurled thumbwheel step buttons (0 pt overlap with scrub track)
            bay.hitZone(id: "process.decrease", label: "− " + thresholdLabel,
                    rect: Rect2D(x: tC.x + 2, y: tC.y + 4, width: 12, height: tC.height - 8),
                    isEnabled: stop.threshold > range.lowerBound) {
                controller.adjust(-1)
            }
            bay.hitZone(id: "process.increase", label: "+ " + thresholdLabel,
                    rect: Rect2D(x: tC.maxX - 14, y: tC.y + 4, width: 12, height: tC.height - 8),
                    isEnabled: stop.threshold < range.upperBound) {
                controller.adjust(1)
            }

            // Row 1 Right: Armed toggle switch (`process.alerts`)
            bay.hitZone(id: "process.alerts", label: toggleLabel,
                    rect: Rect2D(x: tR.x + 4, y: tR.y + 14.5, width: tR.width - 8, height: 14.5),
                    role: .checkBox, isSelected: armed, isEnabled: !process.requesting) {
                controller.toggleAlerts()
            }

            // Rows 2–6: Clickable striker rows jumping straight to PROC trace!
            stop.rods.enumerated().map { i, rod in
                let y = firstStrikerY + Float(i) * HistoryPlinth.rowPitch
                let rowRect = Rect2D(x: 0, y: y, width: HistoryPlinth.bayWidth, height: HistoryPlinth.rowHeight)
                let origin = tree.map { ProcessOrigin(tree: $0, node: rod.node) }
                let source = origin?.agentTarget?.displayName ?? origin?.origin ?? ""
                let label = [rod.node.name, L10n.text("tree.selfValue", metric.label, rod.node.own.display(metric)), source]
                    .filter { !$0.isEmpty }.joined(separator: ", ")
                let rowID = (i == 0 && ringing) ? "alerts.trace" : "alerts.rod.\(i)"
                return bay.hitZone(id: rowID, label: label, rect: rowRect, help: L10n.text("scan.hint")) {
                    trace(rod.node.pid, rod.node.startToken, metric)
                }
            }

            // Alert state / permission banner accessibility & Settings button
            if let messageText {
                bay.spoken("process.alerts.message", messageText, bannerRect)
            } else {
                bay.spoken("process.alerts.state", spokenState, Rect2D(x: hC.x + 30, y: hC.y + 16, width: hC.width - 32, height: 11))
            }
            if process.offerSettings {
                let sBtn = Rect2D(x: bannerRect.maxX - 62, y: bannerRect.y + 4, width: 56, height: bannerRect.height - 8)
                bay.hitZone(id: "process.settings", label: L10n.text("alerts.settings"), rect: sBtn) {
                    Task { @MainActor in OriginAlertRule.openSettings() }
                }
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }

    @MainActor
    private func selectMetric(_ current: OriginMetric, _ delta: Int) {
        let all = OriginMetric.allCases, idx = (all.firstIndex(of: current) ?? 0) + delta
        guard all.indices.contains(idx) else { return }
        controller.abortScrub()
        controller.update(focus: "process.sort." + all[idx].rawValue) { $0.metric = all[idx] }
    }

    private static func drawStrikerHammerHead(_ out: inout PrimitiveEmitter, tipX: Float, midY: Float,
                                              isOver: Bool, contrast: Bool) {
        let tipW: Float = 4.6
        let tipLeft = tipX - tipW
        let collar = Rect2D(x: tipLeft - 2.0, y: midY - 4.0, width: 2.0, height: 8.0)
        out.roundedRect(collar, fill: contrast ? F.ivory : F.brassDark, cornerRadius: 0.4,
                        border: F.rivetShadow, borderWidth: 0.35)
        let tip = Rect2D(x: tipLeft, y: midY - 5.2, width: tipW, height: 10.4)
        out.chamferRect(tip.expanded(0.4), cut: 1.2, fill: F.rivetShadow)
        out.chamferRect(tip, cut: 1.0, fill: contrast ? F.ivory : (isOver ? F.rustBright : F.brassBright),
                        border: contrast ? F.rivetShadow : F.ivory, borderWidth: 0.5,
                        gradient: contrast ? nil : F.lit(isOver ? F.rustBright : F.brassBright, 0.35, 0.45))
    }

    private static func drawThresholdAssembly(_ out: inout PrimitiveEmitter, atX x: Float,
                                              screwY: Float, firstStrikerY: Float, lastStrikerBottom: Float,
                                              armed: Bool, wireColor: ColorRGBA, contrast: Bool) {
        let nut = Rect2D(x: x - 3.6, y: screwY - 4.0, width: 7.2, height: 8.0)
        out.chamferRect(nut.expanded(0.45), cut: 1.1, fill: F.rivetShadow)
        out.chamferRect(nut, cut: 0.9, fill: contrast ? F.ivory : (armed ? F.amber : F.castIron),
                        border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.65)
        // Unarmed (`O`) mechanical safety lock-clamp sits cleanly on Row 1's vernier nut above the striker rows
        // (never floating in Row 2's striker trough!).
        if !armed {
            let clamp = Rect2D(x: x - 5.2, y: screwY - 6.6, width: 10.4, height: 3.4)
            out.chamferRect(clamp.expanded(0.35), cut: 0.8, fill: F.rivetShadow)
            out.chamferRect(clamp, cut: 0.7, fill: contrast ? F.ivory : F.castIron,
                            border: contrast ? F.rivetShadow : F.brassBright, borderWidth: 0.65)
        }
        out.line(from: Point2D(x: x, y: screwY + 3.6),
                 to: Point2D(x: x, y: lastStrikerBottom - 3.0),
                 color: F.rivetShadow, width: 3.4, glow: 0)
        out.line(from: Point2D(x: x, y: screwY + 3.6),
                 to: Point2D(x: x, y: lastStrikerBottom - 3.0),
                 color: wireColor, width: 1.6, glow: 0)
        for i in 0..<HistoryStopBar.rodLimit {
            let cy = firstStrikerY + Float(i) * HistoryPlinth.rowPitch + 3.0
            out.circle(.disk(Point2D(x: x, y: cy), 1.4), fill: F.rivetShadow)
            out.circle(.disk(Point2D(x: x, y: cy), 0.9), fill: wireColor)
        }
    }

    private static func drawMiniAlarmBell(_ out: inout PrimitiveEmitter, center: Point2D,
                                          ringing: Bool, warning: Bool, armed: Bool, contrast: Bool) {
        let r: Float = 7.2
        let dome: ColorRGBA = contrast ? F.ivory : (ringing ? F.amberWarm : (armed ? F.brass : F.mix(F.brass, F.castIron, 0.45)))
        out.circle(.disk(center, r + 0.8), fill: F.rivetShadow)
        out.circle(.disk(center, r), fill: dome, gradient: contrast ? nil : F.lit(dome, 0.4, 0.5))
        out.circle(.disk(center, 1.8), fill: F.rivetShadow)
        out.circle(.disk(center, 0.9), fill: F.ivory)

        // 4-state physical hammer, cocking catch pin, and safety lock-bar mirroring the outer ALERT turret 1:1.
        let stud = Point2D(x: center.x - 6.8, y: center.y + 5.8)
        let strike: Point2D = if ringing {
            Point2D(x: center.x - r + 0.8, y: center.y + 1.5)
        } else if warning {
            Point2D(x: center.x - r - 1.2, y: center.y - 0.5)
        } else if armed {
            Point2D(x: center.x - r - 2.0, y: center.y - 3.6)
        } else {
            Point2D(x: center.x - 8.2, y: center.y + 2.8)
        }
        out.line(from: stud, to: strike, color: contrast ? F.ivory : F.brassBright, width: 1.25, glow: 0)
        out.circle(.disk(stud, 1.5), fill: contrast ? F.ivory : F.brass)
        out.circle(.disk(strike, 1.9), fill: contrast ? F.rivetShadow : F.brassBright)
        out.circle(.disk(strike, 1.3), fill: contrast ? F.ivory : (ringing ? F.rustBright : (armed ? F.copper : F.castIron)))

        if !armed && !ringing {
            // Horizontal cast-iron safety lock-bar clamping the striker down when unarmed (`O`).
            let lockBar = Rect2D(x: center.x - 10.0, y: center.y + 2.0, width: 6.4, height: 2.6)
            out.chamferRect(lockBar.expanded(0.3), cut: 0.6, fill: F.rivetShadow)
            out.chamferRect(lockBar, cut: 0.5, fill: contrast ? F.rivetShadow : F.castIron,
                            border: contrast ? F.ivory : F.brass, borderWidth: 0.55)
        } else if ringing {
            for rOff: Float in [2.2, 4.4] {
                var pts: [Point2D] = []
                for s in 0...5 {
                    let deg = -55.0 + 110.0 * Float(s) / 5.0
                    let rad = deg * .pi / 180
                    pts.append(Point2D(x: center.x + cos(rad) * (r + rOff), y: center.y + sin(rad) * (r + rOff)))
                }
                out.polyline(pts, color: contrast ? F.ivory : F.amberWarm.opacity(rOff < 3 ? 0.95 : 0.55), width: 0.9, glow: 0)
            }
        } else if warning {
            let wedge = Rect2D(x: center.x + r - 2.0, y: center.y - r - 1.0, width: 4.4, height: 4.4)
            out.chamferRect(wedge, cut: 1.2, fill: contrast ? F.ivory : F.amber, border: F.rivetShadow, borderWidth: 0.45)
        } else {
            // Raised brass cocking-catch pin holding the poised hammer when armed quiet.
            let catchPin = Rect2D(x: strike.x - 1.3, y: strike.y + 1.8, width: 2.6, height: 3.2)
            out.chamferRect(catchPin, cut: 0.45, fill: contrast ? F.ivory : F.verdigrisBright, border: F.rivetShadow, borderWidth: 0.35)
        }
    }
}
