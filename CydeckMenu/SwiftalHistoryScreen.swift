import CydeckCore
import Foundation
import Swiftal

/// One continuous recording strip. Its y coordinate is time, including gaps in collection.
enum HistorySheet {
    static let paper = HistoryFoundry.parchment
    static let ink = HistoryFoundry.sootCharcoal
    static let detail = HistoryFoundry.castIron
    static let rule = HistoryFoundry.brass
    static let teal = HistoryFoundry.verdigris
    static let cursor = HistoryFoundry.rustRed
    static let head: Float = 88
    static let stamp: Float = 26
    static let stageHeight: Float = 236
    static let row: Float = 36
    static let stageTop = head + stamp
    static let readingTop = stamp + stageHeight + 2 * row
    static func pageHeight(_ height: Float) -> Float { max(588, height - head - 14) }
    static func readingHeight(_ page: Float) -> Float { page - readingTop - row }
    static func stripWidth(_ width: Float) -> Float { min(72, width * 0.195) }
    static func boardWidth(_ width: Float) -> Float { width - stripWidth(width) - gutter }
    static let gutter: Float = 12
    static let margin: Float = 42
    static let dialOffset: Float = 3

    static func cursorY(_ index: Int, height: Float) -> Float {
        margin + (Float(index) + 0.5) * ((height - 2 * margin) / Float(HistoryWindow.columns))
    }

    static func index(at y: Float, height: Float) -> Int {
        let fraction = (y - margin) / max(1, height - 2 * margin)
        return max(0, min(HistoryWindow.columns - 1, Int(floor(fraction * Float(HistoryWindow.columns)))))
    }
}

extension SwiftalPanelState {
    var isHistoryScreen: Bool { data.screen.panelAppearance == .dem }
    var stripWidth: Float { HistorySheet.stripWidth(contentWidth) }
    var historyWidth: Float {
        memoryPanel == .closed ? HistorySheet.boardWidth(contentWidth) : contentWidth
    }
}

extension SwiftalMainPanelView {
    private typealias Sheet = HistorySheet

    var historyScreen: AnySwiftalView {
        let width = Float(state.size.width), height = Float(state.size.height)
        let page = Sheet.pageHeight(height)
        let plot = state.history.map(historyPlot)
        return HistoryRenderMode.$increaseContrast.withValue(state.theme.options.increaseContrast) {
            AnySwiftalView(ZStack(alignment: .topLeading) {
                if !state.hideSharedElements {
                    HistoryDepthAbyss(panel: state, plot: plot)
                    Surface3D(id: "dem.machinery.bg", transform: Transform3D(translation: SIMD3(0, 0, -12), interactive: false)) {
                        HistoryMachinery(panel: state, plot: plot).mounted(size: Size2D(width: width, height: height), includeCrown: true)
                    }.frame(width: width, height: height)
                    HistoryCase(size: Size2D(width: width, height: height), reduced: state.theme.options.still,
                                pace: state.theme.options.historyPace,
                                auxiliary: state.showSettingsSheet || state.memoryPanel != .closed || plot == nil,
                                leadScrew: plot?.usesMill == true && !state.showSettingsSheet && state.memoryPanel == .closed)
                }
                VStack(spacing: 0) {
                    if state.showSettingsSheet {
                        historySettings
                    } else {
                        sheetTitle
                        if let plot {
                            historySections(plot)
                        } else if state.memoryPanel != .closed {
                            memoryHeading
                        } else if state.stratum == .processes {
                            reviewHeading
                        } else {
                            Canvas { _, _ in }.frame(width: state.contentWidth, height: Sheet.head / 2)
                        }
                        historyContent(plot, page: page)
                    }
                }.frame(width: width, height: height, alignment: .top)
                // Declared after the whole deck, in its own viewport `dem.shutter.stage`: a closing slat
                // covers every reading, drum and row below it. The shutter holds no hit target and no text.
                if !state.hideSharedElements && !state.theme.options.lowPower {
                    HistoryIrisShutter(size: Size2D(width: width, height: height),
                                       contrast: state.theme.options.increaseContrast)
                }
                if state.data.screen.debugZoneLabelsEnabled && !state.hideSharedElements {
                    HistoryZoneDebugOverlay(state: state, plot: plot)
                }
            }.frame(width: width, height: height))
        }
    }

    private func historyContent(_ plot: HistoryPlot?, page: Float) -> AnySwiftalView {
        let width = Float(state.size.width), height = Float(state.size.height)
        return AnySwiftalView(Swiftal.ScrollView(.vertical, id: state.stratum.scrollRegion) {
            if state.stratum == .processes && plot == nil {
                SwiftalProcessModuleView(panel: state, controller: processes, terminate: actions.onTerminateOrphan)
                    .memoryReview
            } else {
                HStack(alignment: .top, spacing: 0) {
                    if state.memoryPanel == .closed {
                        if let plot {
                            strip(plot, height: page)
                            if plot.usesMill {
                                let cpuLoad = Float(min(1, max(0, state.data.metrics[.cpu]?.fraction ?? 0)))
                                let thermalHeat = Float(min(1, max(0, state.readings.thermalHeat)))
                                HistoryLeadScrew(height: page, index: plot.display.index,
                                                 load: cpuLoad, heat: thermalHeat,
                                                 reduced: state.theme.options.still)
                            } else {
                                Canvas { _, _ in }.frame(width: Sheet.gutter, height: page)
                            }
                        } else {
                            Canvas { _, _ in }.frame(width: state.stripWidth + Sheet.gutter, height: page)
                        }
                    }
                    if let plot, plot.isActivity {
                        activitySheet(plot, height: page)
                    } else {
                        sheetBody(plot, height: page)
                    }
                }.padding(horizontal: Float(S.panelInset), vertical: 0)
            }
        }.frame(width: width, height: height - Sheet.head))
    }

    private var reviewHeading: some SwiftalView {
        let tab = processes.state.value.tab
        return HStack(spacing: 0) {
            Text(tab.title).font(FontSpec(size: 15, weight: .bold)).foregroundColor(HistoryMechanism.ivory)
                .frame(width: state.contentWidth - 110, alignment: .leading)
                .accessibility(identifier: "process.tab." + tab.rawValue, label: tab.title, role: .header)
            sheetAction("history.review.done", L10n.text("settings.done"), 110, action: actions.onBack)
        }.frame(height: Sheet.head / 2)
    }

    private var sheetTitle: some SwiftalView {
        let hardware = state.data.screen.hardware
        let chip = hardware.chipName.replacingOccurrences(of: "Apple ", with: "")
        let name = [hardware.modelName, chip].filter { !$0.isEmpty }.joined(separator: " · ")
        let overlay = state.data.screen.overlayOptions
        let close = state.standalone ? actions.onClose : nil
        let pin = close != nil && overlay.isEnabled
        let locked = overlay.surfaceLock == .panel
        let w = state.contentWidth - 30 - (close == nil ? 0 : 28) - (pin ? 28 : 0)
        return HStack(spacing: 0) {
            if let notice = state.softwareUpdate {
                UpdateStatus(notice: notice, width: w, history: true, language: state.language,
                             perform: { actions.onUpdate(notice) })
                    .frame(width: w, height: Sheet.head / 2)
            } else {
                HistoryReadout("name", w, Sheet.head / 2, mechanical: false) { f, out in
                    out.sheetText(name, f, HistoryFoundry.displayFont(17, weight: .bold), Sheet.ink)
                }.frame(width: w, height: Sheet.head / 2)
                    .accessibility(identifier: "history.title", label: name, role: .header)
            }
            sheetAction(PanelFocus.menuBarToggle.id, "⚙", 30, label: L10n.text("settings.title"), size: 18, action: actions.onToggleSettings)
            if pin {
                let toggle: @Sendable () -> Void = {
                    var next = overlay
                    next.surfaceLock = locked ? .auto : .panel
                    actions.setOverlayOptions(next)
                }
                Canvas { frame, out in
                    // Tactile brass detent rivet collar framing the stationary pin hit-target.
                    HistoryFoundry.rivet(&out, at: Point2D(x: frame.midX, y: frame.y + 4), radius: 1.4, cap: HistoryFoundry.brass)
                    HistoryFoundry.rivet(&out, at: Point2D(x: frame.midX, y: frame.maxY - 4), radius: 1.4, cap: HistoryFoundry.brass)
                    out.panelPin(frame, color: locked ? Sheet.cursor : Sheet.teal)
                    if locked {
                        HistoryPhysicalLoad.drawNodeLoad(
                            &out,
                            at: Point2D(x: frame.midX, y: frame.midY),
                            radius: 3.0,
                            kind: .cpu,
                            load: 0.45,
                            heat: min(1, max(0, state.readings.thermalHeat)),
                            reduced: state.theme.options.still
                        )
                    }
                }.frame(width: 28, height: 36)
                    .focusable(id: "panel.pin", action: toggle)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "panel.pin", label: L10n.text(locked ? "action.unpin" : "action.pin"),
                                   help: L10n.text("action.pinHelp"), role: .button, isSelected: locked)
                    .proximityFocus(id: "panel.pin", ink: Sheet.teal, cut: 0, options: state.theme.options)
            }
            if let close { sheetAction("panel.close", "×", 28, label: L10n.text("action.close"), size: 20, action: close) }
        }
    }

    func sheetAction(_ id: String, _ title: String, _ width: Float, label: String? = nil, help: String? = nil,
                     enabled: Bool = true, selected: Bool = false, color: ColorRGBA = HistorySheet.teal,
                     size: Float = 12, height: Float = HistorySheet.row,
                     action: @escaping @Sendable () -> Void) -> some SwiftalView {
        let focus = state.focusedID == id
        let heat = state.readings.thermalHeat
        let load = state.data.metrics[state.selectedMetric]?.fraction ?? 0
        let still = state.theme.options.still
        // Static control buttons render as riveted cast-iron/brass plates — never fake split-flaps.
        return HistoryReadout(id, width, height, mechanical: false) { f, out in
            let ink = enabled ? (selected ? Sheet.cursor : color) : Sheet.detail
            if id == PanelFocus.menuBarToggle.id && title == "⚙" {
                HistoryChassis.dial(&out, center: Point2D(x: f.midX, y: f.midY), radius: 9, angle: 0)
                HistoryPhysicalLoad.drawNodeLoad(
                    &out,
                    at: Point2D(x: f.maxX - 4, y: f.y + 5),
                    radius: 3.0,
                    kind: .cpu,
                    load: load,
                    heat: heat,
                    reduced: still
                )
            } else {
                if f.width >= 58 && f.height >= 24 {
                    // Brass detent rivet collars pinned to outer corners (clear of centered text).
                    HistoryFoundry.rivet(&out, at: Point2D(x: f.x + 5, y: f.y + 5), radius: 1.3, cap: HistoryFoundry.brassDark)
                    HistoryFoundry.rivet(&out, at: Point2D(x: f.maxX - 5, y: f.y + 5), radius: 1.3, cap: HistoryFoundry.brassDark)
                    if selected && enabled {
                        HistoryPhysicalLoad.drawNodeLoad(
                            &out,
                            at: Point2D(x: f.x + 7, y: f.midY),
                            radius: 3.0,
                            kind: state.selectedMetric,
                            load: max(0.28, load),
                            heat: heat,
                            reduced: still
                        )
                    }
                }
                out.sheetText(title, f, HistoryFoundry.instrumentFont(size, weight: .semibold), ink, alignment: .center)
            }
            if selected || focus {
                let barColor = selected ? HistoryFoundry.amber : HistoryFoundry.verdigrisBright
                out.line(from: Point2D(x: f.x + 5, y: f.maxY - 4), to: Point2D(x: f.maxX - 5, y: f.maxY - 4),
                         color: barColor, width: focus ? 3 : 2, glow: 0)
            }
        }
        .frame(width: width, height: height)
        .opacity(enabled ? 1 : 0.5)
        .onTap { if enabled { action() } }
        .focusable(id: id, action: enabled ? action : nil)
        .cursor(enabled ? .pointingHand : .arrow)
        .accessibility(identifier: id, label: label ?? title, help: help, role: .button, isSelected: selected, isEnabled: enabled)
        .proximityFocus(id: id, ink: Sheet.teal, cut: 0, options: state.theme.options)
    }

    private func historyPlot(_ display: HistoryDisplay) -> HistoryPlot {
        HistoryPlot(display, metric: state.selectedMetric, battery: state.data.screen.sample?.battery != nil,
                    contrast: state.theme.options.increaseContrast, section: state.stratum)
    }

    private func sheetBody(_ plot: HistoryPlot?, height: Float) -> AnySwiftalView {
        // SYS can be looking at peripherals. Preserve that choice when returning to SYS.
        var current = state
        current.anatomyMode = .internal
        current.implantBlend = 0
        let w = state.historyWidth
        let screen = state.data.screen
        let stamp = L10n.text("history.live") + "  " + (screen.sample.map { clockLabel($0.timestamp) } ?? "—")
        let strain = state.data.strain
        let score = L10n.text("strain.score", strain.score, strain.tier.label)
        return AnySwiftalView(VStack(spacing: 0) {
            HistoryReadout("stamp",w,Sheet.stamp) { f, out in
                let font = FontSpec(size: 11, weight: .semibold, monospacedDigits: true)
                out.fitted(stamp, Rect2D(x: f.x, y: f.y, width: 86, height: f.height), font, Sheet.teal)
                out.sheetText(score, Rect2D(x: f.x + 90, y: f.y, width: f.width - 90, height: f.height),
                              font, Sheet.detail, alignment: .trailing)
            }.frame(width: w, height: Sheet.stamp)
                .accessibility(identifier: "history.current", label: stamp + ", " + strain.accessibilityLabel,
                               help: strain.helpText, role: .staticText)
            if screen.sample != nil {
                SwiftalMacAnatomySection(state: current, actions: actions, streams: streams)
                    .frame(width:w,height:Sheet.stageHeight)
            } else {
                Text(L10n.text("metric.loading")).foregroundColor(HistoryMechanism.ivory).frame(width: w, height: Sheet.stageHeight)
            }
            if state.memoryPanel != .closed {
                memoryDetails
            } else {
                memoryButton
                if let plot {
                    record(plot, height: Sheet.readingHeight(height))
                } else {
                    Text(L10n.text("metric.loading")).foregroundColor(HistoryMechanism.ivory)
                }
            }
        }.frame(width: w, alignment: .top))
    }

    private func strip(_ plot: HistoryPlot, height: Float) -> some SwiftalView {
        let select = actions.onHistory
        let pin: @Sendable () -> Void = { select(.pin(plot.display.index)) }
        let adjust: @Sendable (Int) -> Void = { select(.step($0)) }
        return ZStack(alignment: .topLeading) {
            Canvas { f, out in
                plot.drawStrip(f, &out)
            }.frame(width: state.stripWidth, height: height)
            HistoryReadout("strip",state.stripWidth,height) { f, out in
                L10n.withLocale(state.language.rawValue) { plot.captions(f, &out) }
            }
        }
        .frame(width: state.stripWidth, height: height)
        .onDrag { event in
            guard event.phase == .began || event.phase == .changed else { return }
            select(.pin(Sheet.index(at: event.localLocation.y, height: height)))
        }
        .focusable(id: "history.plot", action: pin, onAdjust: adjust)
        .cursor(.crosshair)
        .accessibility(identifier: "history.plot", label: L10n.text("stratum.history"), value: plot.value,
                       help: L10n.text("history.stripHelp"), role: .slider, pressAction: pin, adjustAction: adjust)
        .proximityFocus(id: "history.plot", ink: Sheet.teal, cut: 0, options: state.theme.options)
    }

    func spanPicker(_ d: HistoryDisplay) -> some SwiftalView {
        let width = state.historyWidth
        let select = actions.onHistory
        return HStack(spacing: 0) {
            HistoryWindow.Span.allCases.map { span in
                sheetAction("history.\(span.rawValue)", L10n.text("time.minutes", span.rawValue), width * 0.29,
                            selected: d.window.span == span) { select(.span(span)) }
            }
            sheetAction("history.live", L10n.text(d.pinned == nil ? "history.live" : "history.resume"),
                        width * 0.42, selected: d.pinned == nil) { select(.live) }
        }
    }

    /// Each column reports the selected interval, even when another signal is enlarged.
    private func historySections(_ plot: HistoryPlot) -> some SwiftalView {
        let d = plot.display
        let width = state.contentWidth / 3
        return HStack(spacing: 0) {
            PanelStratum.allCases.map { section in
                let id = "history.section." + section.rawValue
                let title = section == .system ? L10n.text("anatomy.internal") : section.title
                let value: String = switch section {
                case .system: plot.primary.tag + " " + plot.primary.label(d.bin)
                case .processes: d.activity == nil ? "—" : L10n.text("history.scans", d.scans.count)
                case .agents: d.activity == nil ? "—" : "MCP  " + String(d.calls.count)
                }
                let selected = state.stratum == section
                let select: @Sendable () -> Void = { actions.onSelectStratum(section) }
                let (nodeKind, nodeLoad): (MetricID, Double) = switch section {
                case .system:
                    (state.selectedMetric, state.data.metrics[state.selectedMetric]?.fraction ?? 0)
                case .processes:
                    (.cpu, d.scans.isEmpty ? 0 : min(1, max(0, (d.peakScan?.rows.first?.cpu ?? 0) / 100)))
                case .agents:
                    (.network, state.data.screen.agents.isEmpty && d.calls.isEmpty ? 0 : min(1, Double(max(1, state.data.screen.agents.count)) / 4))
                }
                let nodeHeat = state.readings.thermalHeat
                let still = state.theme.options.still
                return HistoryReadout(id, width, Sheet.head / 2, mechanical: false) { f, out in
                    HistoryChassis.key(&out, f, depressed: selected)
                    // Detent brass collar rivets & real load micro-indicator tucked clear of title/value text.
                    HistoryFoundry.rivet(&out, at: Point2D(x: f.maxX - 6, y: f.y + 6), radius: 1.3,
                                         cap: selected ? HistoryFoundry.amberWarm : HistoryFoundry.brassDark)
                    if selected || nodeLoad > 0.12 {
                        HistoryPhysicalLoad.drawNodeLoad(
                            &out,
                            at: Point2D(x: f.x + 7, y: f.y + 8),
                            radius: 3.0,
                            kind: nodeKind,
                            load: nodeLoad,
                            heat: nodeHeat,
                            reduced: still
                        )
                    }
                    let ink = selected ? HistoryFoundry.ivory : HistoryFoundry.sootCharcoal
                    let label = Rect2D(x: f.x + 3, y: f.y + 3, width: f.width - 6, height: 19)
                    let reading = Rect2D(x: f.x + 3, y: f.y + 21, width: f.width - 6, height: 18)
                    out.sheetText(title, label, HistoryFoundry.displayFont(13, weight: .bold), ink, alignment: .center)
                    out.sheetText(value, reading, HistoryFoundry.instrumentFont(11, weight: .medium),
                                  selected ? HistoryFoundry.parchment : HistoryFoundry.castIron, alignment: .center)

                }
                .frame(width: width, height: Sheet.head / 2)
                .onTap(select)
                .focusable(id: id, action: select)
                .cursor(.pointingHand)
                .accessibility(identifier: id, label: title, value: value, role: .radioButton, isSelected: selected)
                .proximityFocus(id: id, ink: Sheet.teal, cut: 0, options: state.theme.options)
            }
        }
    }

    private func differenceWheels(_ bank: HistoryFigureBank, width: Float, height: Float) -> some SwiftalView {
        let top = state.selectedMetric == .cpu ? HistoryCPUEngine.Layout(width: width, height: height).drum.y
            : height * 0.467 - bank.size.height / 2
        if HistoryRenderMode.flat3D {
            return AnySwiftalView(
                bank.frame(width: bank.size.width, height: bank.size.height)
                    .padding(EdgeInsets(top: top, leading: width - bank.size.width))
            )
        }
        var camera = Camera3D.standard2D(viewport: bank.size)
        camera.orthographic = true
        return AnySwiftalView(Viewport3D(id: "history.difference", camera: camera, depthBuffer: .automatic) {
            bank
        }.frame(width: bank.size.width, height: bank.size.height)
            .padding(EdgeInsets(top: top, leading: width - bank.size.width)))
    }

    private func record(_ plot: HistoryPlot, height: Float) -> some SwiftalView {
        let d = plot.display
        let select = actions.onHistory
        let width = state.historyWidth
        let difference = HistoryFigureBank(plot: plot, language: state.language)
        let peak = plot.peakIndex
        let extreme = peak.map { plot.primary.label(d.window.bins[$0]) } ?? "—"
        let count = d.window.bins.reduce(0) { $0 + $1.critical }
        let critical = d.window.bins.contains { $0.knownPressure > 0 }
            ? L10n.text("history.critical", count) : L10n.text("history.pressure") + " —"
        let peakTitle = (plot.primary == .space ? plot.primary.tag : L10n.text("history.peak")) + " " + extreme
        return VStack(spacing: 0) {
            spanPicker(d)
            ZStack(alignment: .topLeading) {
                if plot.usesMill {
                    cpuReading(plot, height: height)
                } else {
                    recordReading(plot, height: height, hasDifference: difference != nil)
                }
                if let bank = difference {
                    differenceWheels(bank, width: width, height: height)
                }
            }.frame(width: width, height: height)
            HStack(spacing: 0) {
                sheetAction("history.peak", peakTitle, width * 0.45, enabled: peak != nil) {
                    if let peak { select(.pin(peak)) }
                }
                sheetAction("history.critical", critical, width * 0.55, enabled: count > 0, color: Sheet.cursor) {
                    if let i = d.criticalIndex { select(.pin(i)) }
                }
            }
        }
    }

    func mill(_ plot: HistoryPlot, height: Float) -> HistoryCPUEngine {
        HistoryCPUEngine(sample: state.data.screen.sample, plot: plot, width: state.historyWidth, height: height,
                         reduced: state.theme.options.still)
    }

    private func cpuReading(_ plot: HistoryPlot, height: Float) -> some SwiftalView {
        let engine = mill(plot, height: height)
        return ZStack(alignment: .topLeading) {
            ForEach(HistoryCPUEngine.Part.allCases, id: \.self) { engine.part($0) }
        }.frame(width: state.historyWidth, height: height)
            .accessibility(identifier: "history.summary", label: engine.summary, role: .staticText)
    }

    // MARK: - Fine-Grained Multi-Part Transformer Sub-Assemblies

    func makeHistoryPlot(_ display: HistoryDisplay) -> HistoryPlot { historyPlot(display) }
    var historyTitleWing: AnySwiftalView { AnySwiftalView(sheetTitle) }
    var historySettingsWing: AnySwiftalView { AnySwiftalView(historySettings) }
    var historyMemoryWing: AnySwiftalView { AnySwiftalView(memoryDetails) }

    func historySectionsWing(_ plot: HistoryPlot) -> AnySwiftalView { AnySwiftalView(historySections(plot)) }
    func historyStripWing(_ plot: HistoryPlot, height: Float) -> AnySwiftalView { AnySwiftalView(strip(plot, height: height)) }
    func historyActivityWing(_ plot: HistoryPlot, height: Float) -> AnySwiftalView { activitySheet(plot, height: height) }

    /// Top nameplate + inline coupling shaft (detached from the spinning settings dial).
    var historyNameplatePart: (view: AnySwiftalView, width: Float) {
        let hardware = state.data.screen.hardware
        let chip = hardware.chipName.replacingOccurrences(of: "Apple ", with: "")
        let name = [hardware.modelName, chip].filter { !$0.isEmpty }.joined(separator: " · ")
        let overlay = state.data.screen.overlayOptions
        let close = state.standalone ? actions.onClose : nil
        let pin = close != nil && overlay.isEnabled
        let w = state.contentWidth - 30 - (close == nil ? 0 : 28) - (pin ? 28 : 0)
        let view: AnySwiftalView
        if let notice = state.softwareUpdate {
            view = AnySwiftalView(
                UpdateStatus(notice: notice, width: w, history: true, language: state.language,
                             perform: { actions.onUpdate(notice) }).frame(width: w, height: Sheet.head / 2)
            )
        } else {
            view = AnySwiftalView(
                HistoryReadout("name", w, Sheet.head / 2, mechanical: false) { f, out in
                    out.sheetText(name, f, HistoryFoundry.displayFont(17, weight: .bold), Sheet.ink)
                }.frame(width: w, height: Sheet.head / 2)
            )
        }
        return (view, w)
    }

    /// Top-right brass settings gear dial (`⚙`) rendered independently so it spins into mesh.
    func historySettingsDialPart(angle: Float) -> AnySwiftalView {
        AnySwiftalView(
            Canvas(size: Size2D(width: 30, height: Sheet.head / 2)) { f, out in
                HistoryChassis.dial(&out, center: Point2D(x: f.midX, y: f.midY), radius: 9, angle: angle)
            }.frame(width: 30, height: Sheet.head / 2)
        )
    }

    /// One individual brass radio mode key (`0: 내부 구조`, `1: 프로세스`, `2: 에이전트`).
    func historyModeKeyPart(_ plot: HistoryPlot, index: Int) -> AnySwiftalView {
        let cases = PanelStratum.allCases
        let section = cases[index]
        let d = plot.display
        let width = state.contentWidth / 3
        let id = "history.section." + section.rawValue
        let title = section == .system ? L10n.text("anatomy.internal") : section.title
        let value: String = switch section {
        case .system: plot.primary.tag + " " + plot.primary.label(d.bin)
        case .processes: d.activity == nil ? "—" : L10n.text("history.scans", d.scans.count)
        case .agents: d.activity == nil ? "—" : "MCP  " + String(d.calls.count)
        }
        let selected = state.stratum == section
        return AnySwiftalView(
            HistoryReadout(id, width, Sheet.head / 2, mechanical: false) { f, out in
                HistoryChassis.key(&out, f, depressed: selected)
                let ink = selected ? HistoryFoundry.ivory : HistoryFoundry.sootCharcoal
                let label = Rect2D(x: f.x + 3, y: f.y + 3, width: f.width - 6, height: 19)
                let reading = Rect2D(x: f.x + 3, y: f.y + 21, width: f.width - 6, height: 18)
                out.sheetText(title, label, HistoryFoundry.displayFont(13, weight: .bold), ink, alignment: .center)
                out.sheetText(value, reading, HistoryFoundry.instrumentFont(11, weight: .medium),
                              selected ? HistoryFoundry.parchment : HistoryFoundry.castIron, alignment: .center)
            }.frame(width: width, height: Sheet.head / 2)
        )
    }

    /// Left vertical recorder strip with progressive 30-slat mechanical louver deployment
    /// and a sliding/rotating red cursor gear dial.
    func historyStripMechanicalPart(_ plot: HistoryPlot, height: Float,
                                    slatProgress: Float, dialProgress: Float) -> AnySwiftalView {
        AnySwiftalView(ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: state.stripWidth, height: height)) { f, out in
                plot.drawStripMechanical(f, &out, slatProgress: slatProgress, dialProgress: dialProgress)
            }.frame(width: state.stripWidth, height: height)
            if plot.usesMill {
                let cpuLoad = Float(min(1, max(0, state.data.metrics[.cpu]?.fraction ?? 0)))
                let thermalHeat = Float(min(1, max(0, state.readings.thermalHeat)))
                HistoryLeadScrew(height: height, index: plot.display.index, reach: dialProgress,
                                 load: cpuLoad, heat: thermalHeat, reduced: state.theme.options.still)
                    .padding(EdgeInsets(leading: state.stripWidth))
            }
            if slatProgress > 0.65 {
                let capAlpha = min(1, (slatProgress - 0.65) / 0.28)
                HistoryReadout("strip", state.stripWidth, height) { f, out in
                    L10n.withLocale(state.language.rawValue) { plot.captions(f, &out) }
                }.opacity(capAlpha)
            }
        }.frame(width: state.stripWidth + (plot.usesMill ? Sheet.gutter : 0), height: height))
    }

    var historyStampWing: AnySwiftalView {
        let w = state.historyWidth
        let screen = state.data.screen
        let stamp = L10n.text("history.live") + "  " + (screen.sample.map { clockLabel($0.timestamp) } ?? "—")
        let strain = state.data.strain
        let score = L10n.text("strain.score", strain.score, strain.tier.label)
        return AnySwiftalView(HistoryReadout("stamp", w, Sheet.stamp) { f, out in
            let font = FontSpec(size: 11, weight: .semibold, monospacedDigits: true)
            out.fitted(stamp, Rect2D(x: f.x, y: f.y, width: 86, height: f.height), font, Sheet.teal)
            out.sheetText(score, Rect2D(x: f.x + 90, y: f.y, width: f.width - 90, height: f.height),
                          font, Sheet.detail, alignment: .trailing)
        }.frame(width: w, height: Sheet.stamp))
    }

    func historyPressMechanismPart(torqueTeeth: Float) -> AnySwiftalView {
        AnySwiftalView(memoryPressMechanismOnly(torqueTeeth: torqueTeeth))
    }

    var historyMemoryPlatePart: AnySwiftalView {
        AnySwiftalView(memoryNameplateOnly())
    }

    /// One individual span button (`0: 15분`, `1: 60분`, `2: 현재 보기`) with its X offset & width.
    func historySpanKeyPart(_ plot: HistoryPlot, index: Int) -> (view: AnySwiftalView, x: Float, width: Float) {
        let d = plot.display
        let w = state.historyWidth
        let select = actions.onHistory
        let spans = HistoryWindow.Span.allCases
        if index < spans.count {
            let span = spans[index]
            let kw = w * 0.29
            let v = AnySwiftalView(
                sheetAction("history.\(span.rawValue)", L10n.text("time.minutes", span.rawValue), kw,
                            selected: d.window.span == span) { select(.span(span)) }
            )
            return (v, Float(index) * kw, kw)
        } else {
            let kw = w * 0.42
            let v = AnySwiftalView(
                sheetAction("history.live", L10n.text(d.pinned == nil ? "history.live" : "history.resume"),
                            kw, selected: d.pinned == nil) { select(.live) }
            )
            return (v, w * 0.58, kw)
        }
    }

    /// One individual mechanical readout row (`0..6`) of the Lower Difference Engine,
    /// positioned at its exact vertical offset inside `height` so each row assembles independently.
    func historyRecordRowPart(_ plot: HistoryPlot, rowIndex: Int, height: Float) -> AnySwiftalView {
        let d = plot.display, c = d.bin
        let track = plot.primary
        let reading = track.reading(c)
        let mean = track == .incoming ? reading?.mean.map(Format.rate) ?? "—" : percent(reading?.mean)
        let stamp = L10n.text(d.pinned == nil ? "history.live" : "history.pinned")
        let sampleCount = L10n.text("history.samples", c.count)
        let samples = reading == nil || reading?.count == c.count ? "" : "  \(reading?.count ?? 0)/\(c.count)"
        let primary = track.tag + (track == .space || track == .power ? "" : "  " + L10n.text("history.peak"))
        let value = track.label(c)
        let average: String = switch track {
        case .space: L10n.text("history.space", deltaLabel(d.window.freeChange), d.window.diskReads)
        case .power: L10n.text("history.empty")
        default: L10n.text("history.mean") + "  " + mean + samples
        }
        let availability = L10n.text("memory.state.title") + "   " + Track.pressure.label(c)
        let related = c.critical > 0 ? L10n.text("history.together", c.critical, percent(c.cpuDuringCritical.peak))
            : plot.tracks[1...2].map { $0.tag + " ↑ " + $0.label(c) }.joined(separator: "      ")
        let hasDifference = HistoryFigureBank(plot: plot, language: state.language) != nil
        let interval = plot.interval
        let w = state.historyWidth

        return AnySwiftalView(HistoryReadout("record.r\(rowIndex)", w, height,
                                             fixedIntegerSlots: rowIndex == 3 && track != .space && track != .power ? 3 : 0) { f, out in
            let dy = f.height / 10
            func line(_ title: String, _ offset: Float, _ size: Float, _ color: ColorRGBA, trailing: Bool = false) {
                let font = FontSpec(size: size, weight: size > 16 ? .bold : .semibold, monospacedDigits: true)
                let h = size * 1.4
                let width = offset > 3 && offset < 6 && hasDifference ? f.width - 103 : f.width
                out.sheetText(title, Rect2D(x: f.x, y: f.y + offset * dy - h / 2, width: width, height: h),
                              font, color, alignment: trailing ? .trailing : .leading)
            }
            switch rowIndex {
            case 0:
                out.line(from: Point2D(x: f.x, y: f.y + 3), to: Point2D(x: f.maxX, y: f.y + 3), color: Sheet.rule, width: 1, glow: 0)
                line(stamp, 0.92, 11, Sheet.cursor)
                if c.count > 0 { line(sampleCount, 0.92, 11, Sheet.detail, trailing: true) }
            case 1:
                line(interval, 2, 19, Sheet.ink)
            case 2:
                if c.count > 0 { line(primary, 3.38, 12, Sheet.cursor) }
            case 3:
                if c.count > 0 { line(value, 4.92, min(43, dy * 1.56), Sheet.ink) }
                else { line(L10n.text("history.empty"), 5, 15, Sheet.ink) }
            case 4:
                if c.count > 0 { line(average, 6.55, 13, Sheet.detail) }
                else { line(L10n.text("history.stripHelp"), 6.5, 12, Sheet.detail) }
            case 5:
                if c.count > 0 { line(related, 7.86, 13, c.critical > 0 ? Sheet.cursor : Sheet.ink) }
            default:
                if c.count > 0 { line(availability, 9.08, 12, c.critical + c.warnings > 0 ? Sheet.cursor : Sheet.detail) }
                out.line(from: Point2D(x: f.x, y: f.maxY - 1), to: Point2D(x: f.maxX, y: f.maxY - 1), color: Sheet.rule, width: 1, glow: 0)
            }
        }.frame(width: w, height: height))
    }

    /// Detached 3-column Brass Decimal Drum Register cage (`t−1`, `Δ+`, `t`).
    func historyDifferenceCagePart(_ plot: HistoryPlot, height: Float) -> AnySwiftalView? {
        guard let bank = HistoryFigureBank(plot: plot, language: state.language) else { return nil }
        return AnySwiftalView(differenceWheels(bank, width: state.historyWidth, height: height))
    }

    /// One individual bottom footer key (`0: 최고 99.0%`, `1: 메모리 부족 감지 1회`).
    func historyFooterKeyPart(_ plot: HistoryPlot, index: Int) -> (view: AnySwiftalView, x: Float, width: Float) {
        let d = plot.display
        let select = actions.onHistory
        let width = state.historyWidth
        let peak = plot.peakIndex
        let extreme = peak.map { plot.primary.label(d.window.bins[$0]) } ?? "—"
        let count = d.window.bins.reduce(0) { $0 + $1.critical }
        let critical = d.window.bins.contains { $0.knownPressure > 0 }
            ? L10n.text("history.critical", count) : L10n.text("history.pressure") + " —"
        let peakTitle = (plot.primary == .space ? plot.primary.tag : L10n.text("history.peak")) + " " + extreme
        if index == 0 {
            let kw = width * 0.45
            let v = AnySwiftalView(sheetAction("history.peak", peakTitle, kw, enabled: peak != nil) {
                if let peak { select(.pin(peak)) }
            })
            return (v, 0, kw)
        } else {
            let kw = width * 0.55
            let v = AnySwiftalView(sheetAction("history.critical", critical, kw, enabled: count > 0, color: Sheet.cursor) {
                if let i = d.criticalIndex { select(.pin(i)) }
            })
            return (v, width * 0.45, kw)
        }
    }
}

private extension SwiftalMainPanelView {
    func recordReading(_ plot: HistoryPlot, height: Float, hasDifference: Bool) -> some SwiftalView {
        let d = plot.display, c = d.bin
        let track = plot.primary
        let reading = track.reading(c)
        let mean = track == .incoming ? reading?.mean.map(Format.rate) ?? "—" : percent(reading?.mean)
        let stamp = L10n.text(d.pinned == nil ? "history.live" : "history.pinned")
        let sampleCount = L10n.text("history.samples", c.count)
        let samples = reading == nil || reading?.count == c.count ? "" : "  \(reading?.count ?? 0)/\(c.count)"
        let primary = track.tag + (track == .space || track == .power ? "" : "  " + L10n.text("history.peak"))
        let value = track.label(c)
        let average: String
        switch track {
        case .space: average = L10n.text("history.space", deltaLabel(d.window.freeChange), d.window.diskReads)
        case .power: average = L10n.text("history.empty")
        default: average = L10n.text("history.mean") + "  " + mean + samples
        }
        let availability = L10n.text("memory.state.title") + "   " + Track.pressure.label(c)
        let related = c.critical > 0 ? L10n.text("history.together", c.critical, percent(c.cpuDuringCritical.peak))
            : plot.tracks[1...2].map { $0.tag + " ↑ " + $0.label(c) }.joined(separator: "      ")
        let empty = L10n.text("history.empty")
        let hint = L10n.text("history.stripHelp")
        let interval = plot.interval
        let lines = [stamp, interval] + (c.count == 0 ? [empty, hint] : [sampleCount, primary, value, average, availability, related])
        return HistoryReadout("record", state.historyWidth, height) { f, out in
            let dy = f.height / 10
            func line(_ title: String, _ offset: Float, _ size: Float, _ color: ColorRGBA, trailing: Bool = false) {
                let font = size > 16
                    ? HistoryFoundry.instrumentFont(size, weight: .bold)
                    : HistoryFoundry.labelFont(size, weight: .semibold)
                let h = size * 1.4
                let width = offset > 3 && offset < 6 && hasDifference
                    ? f.width - 103 : f.width
                out.sheetText(title, Rect2D(x: f.x, y: f.y + offset * dy - h / 2, width: width, height: h),
                              font, color, alignment: trailing ? .trailing : .leading)
            }
            for y in [f.y + 3, f.maxY - 1] {
                out.line(from: Point2D(x: f.x, y: y), to: Point2D(x: f.maxX, y: y), color: Sheet.rule, width: 1, glow: 0)
            }
            line(stamp, 0.92, 11, Sheet.cursor)
            line(sampleCount, 0.92, 11, Sheet.detail, trailing: true)
            line(interval, 2, 19, Sheet.ink)
            guard c.count > 0 else {
                line(empty, 5, 15, Sheet.ink)
                line(hint, 6.5, 12, Sheet.detail)
                return
            }
            line(primary, 3.38, 12, Sheet.cursor)
            line(value, 4.92, min(43, dy * 1.56), Sheet.ink)
            line(average, 6.55, 13, Sheet.detail)
            line(related, 7.86, 13, c.critical > 0 ? Sheet.cursor : Sheet.ink)
            line(availability, 9.08, 12, c.critical + c.warnings > 0 ? Sheet.cursor : Sheet.detail)
        }.frame(width: state.historyWidth, height: height)
            .accessibility(identifier: "history.summary", label: lines.joined(separator: ", "), role: .staticText)
    }
}

extension HistoryPlot {
    var usesMill: Bool { !isActivity && primary == .cpu }
}

private extension HistoryPlot {
    private func captionSign(_ out: inout PrimitiveEmitter, x: Float, y: Float, positive: Bool, ink: ColorRGBA) {
        out.fitted(positive ? "+" : "−", Rect2D(x: x, y: y - 7, width: 10, height: 14),
                   FontSpec(size: 10, weight: .bold), ink, alignment: .center)
    }

    func captions(_ f: Rect2D, _ out: inout PrimitiveEmitter) {
        typealias Sheet = HistorySheet
        let bins = display.window.bins
        let label = FontSpec(size: 10, weight: .semibold, monospacedDigits: true)
        func caption(_ s: String, _ y: Float, _ ink: ColorRGBA) {
            out.fitted(s, Rect2D(x: f.x, y: y, width: f.width, height: 16), label, ink, alignment: .center)
        }
        caption(signal, f.y, Sheet.teal)
        caption(clockLabel(bins[0].start), f.y + 18, Sheet.detail)
        caption(clockLabel(display.window.through), f.maxY - 35, Sheet.detail)
        caption(L10n.text("time.seconds", Int(display.window.span.step)), f.maxY - 17, Sheet.teal)
    }

    /// Fit an intermittent drive between the right rack and the trace. A follower
    /// never crosses the line, a warning, the cursor or an unrecorded interval.
    func followers(_ f: Rect2D, _ out: inout PrimitiveEmitter, top: Float, bottom: Float) {
        let bins = display.window.bins
        let pitch = (f.height - HistorySheet.margin * 2) / Float(bins.count)
        let tooling = [79, 83, 111, 82, 112, 84, 109, 81, 114, 85]
        for (i, id) in tooling.enumerated() {
            let mid = 3*i + 1
            let y = f.y + HistorySheet.margin + (Float(mid) + 0.5)*pitch
            guard y-12 > top, y+12 < bottom, abs(display.index-mid) > 1 else { continue }
            let slots = (mid-1)...(mid+1)
            guard slots.allSatisfy({ bins.indices.contains($0) && bins[$0].critical+bins[$0].warnings == 0 }) else { continue }
            let values = slots.compactMap { fraction(at: $0) }
            guard values.count == 3, let peak = values.max() else { continue }
            let free = f.width - 13 - Float(peak)*(f.width - 17)
            let s = min(0.84, free/42, pitch/20)
            guard s > 0.48 else { continue }
            let tool = HistoryEngraving(x: f.maxX - 2 - 40*s, y: y - 14*s, scale: s,
                                        lightness: contrast ? 0.25 : 0.47)
            tool.rod(&out, 40, 14, 40 + (usesMill ? 2 : 6)/s, 14)
            tool.draw(id, &out)
        }
    }

    /// A dark edge keeps the hairline readable over light desktop windows.
    private func trace(_ out: inout PrimitiveEmitter, from a: Point2D, to b: Point2D) {
        let stroke: Float = contrast ? 2 : 1.25
        out.line(from: a, to: b, color: HistoryChassis.iron, width: stroke+1.6, glow: 0)
        out.line(from: a, to: b, color: HistoryMechanism.ivory, width: stroke, glow: 0)
    }

    /// The piston end is the sample. Sleeves stop short of the end so neither
    /// highlights nor end caps alter the measured length. Gaps have no piston.
    private func piston(_ out: inout PrimitiveEmitter, origin: Float, end: Point2D,
                        ink: ColorRGBA, selected: Bool, stacked: Bool = false) {
        let y = end.y, span = end.x-origin
        let a = Point2D(x: origin, y: y)
        out.line(from: a, to: end, color: ink.opacity(selected || contrast ? 1 : (stacked ? 0.22 : 0.5)),
                 width: selected ? 6 : 3, glow: 0)
        guard !stacked else { return }
        if span >= 12 && !selected {
            let len = span*0.46
            out.line(from: a, to: .init(x: origin+len, y: y), color: HistoryMechanism.bronze, width: 4.5, glow: 0)
            out.line(from: .init(x: origin, y: y-0.7), to: .init(x: origin+len, y: y-0.7),
                     color: HistoryMechanism.brass, width: 1, glow: 0)
            out.roundedRect(.init(x: origin+len-1, y: y-2.7, width: 2, height: 5.4),
                            fill: HistoryMechanism.ivory.opacity(0.85))
        }
        out.circle(.init(x: end.x-2.3, y: y-2.3, width: 4.6, height: 4.6),
                   fill: selected ? HistoryMechanism.ivory : ink)
        out.circle(.init(x: end.x-1, y: y-1, width: 2, height: 2), fill: HistoryChassis.iron)
    }

    private func warning(_ out: inout PrimitiveEmitter, at p: Point2D, critical: Bool) {
        out.circle(Rect2D(x: p.x - 6, y: p.y - 6, width: 12, height: 12), fill: HistoryChassis.shadow)
        out.fitted(critical ? "!" : "•", Rect2D(x: p.x - 4.5, y: p.y - 7, width: 9, height: 14),
                   FontSpec(size: 12, weight: .bold), RGB(hex: 0xFFAC67).rgba, alignment: .center)
    }

    func drawStrip(_ f: Rect2D, _ out: inout PrimitiveEmitter) {
        typealias Sheet = HistorySheet
        let bins = display.window.bins
        let pitch = (f.height - Sheet.margin * 2) / Float(bins.count)
        let start = f.y + Sheet.margin
        let origin = f.x + 6
        let scale = f.width - 17
        followers(f, &out, top: start, bottom: f.maxY - Sheet.margin)
        HistoryChassis.rod(&out, .init(x:origin,y:f.y+8), .init(x:origin,y:f.maxY-8), gauge:3.5)
        for y in [start, f.maxY-Sheet.margin] {
            HistoryChassis.journal(&out,.init(x:origin,y:y),4.2)
        }
        // The leader joins the selected tick to the printed interval, even at either endpoint.
        let selectedY = f.y + Sheet.cursorY(display.index, height: f.height)
        let bearing = Point2D(x: f.x - Sheet.dialOffset, y: selectedY)
        out.line(from: bearing, to: Point2D(x: f.x,y: selectedY), color: Sheet.cursor, width: 2, glow: 0)
        HistoryChassis.dial(&out, center: bearing, radius: 6.5, angle: Float(display.index) * .pi/6)
        if !usesMill {
            let fold = f.maxX + 0.4
            let timeY = f.y + (isActivity ? 77 : Sheet.readingTop + Sheet.readingHeight(f.height) * 0.2)
            out.line(from: Point2D(x: f.maxX, y: selectedY), to: Point2D(x: fold, y: selectedY),
                     color: Sheet.cursor, width: 1, glow: 0)
            if abs(selectedY - timeY) > 0.5 {
                out.line(from: Point2D(x: fold, y: selectedY), to: Point2D(x: fold, y: timeY),
                         color: Sheet.cursor, width: 1, glow: 0)
            }
            out.circle(Rect2D(x: fold - 2, y: timeY - 2, width: 4, height: 4), fill: Sheet.cursor)
        }
        var last: Point2D?
        for (i, c) in bins.enumerated() {
            let y = start + (Float(i) + 0.5) * pitch
            let current = i == display.index
            let ink = current ? RGB(hex: 0xFF8237).rgba : HistoryMechanism.brass
            let len = fraction(at: i)
            if current {
                out.roundedRect(Rect2D(x: f.x, y: y - pitch / 2, width: f.width, height: pitch), fill: Sheet.cursor.opacity(0.11))
                out.line(from: Point2D(x: f.x, y: y), to: Point2D(x: f.maxX - (usesMill ? 0 : 9), y: y), color: ink, width: 1.5, glow: 0)
            }
            let mark: Float = i.isMultiple(of: 5) ? 6 : 3
            out.line(from: Point2D(x: origin - mark, y: y), to: Point2D(x: origin, y: y), color: HistoryMechanism.brass, width: 1, glow: 0)
            if let len {
                let x = origin + max(1, min(1, Float(len)) * scale)
                let point = Point2D(x: x, y: y)
                piston(&out, origin: origin, end: point, ink: ink, selected: current)
                if let last { trace(&out, from: last, to: point) }
                if !isActivity, primary == .space, let change = c.freeChange, change != 0 {
                    captionSign(&out, x: min(x + 1, f.maxX - 19), y: y, positive: change > 0, ink: HistoryMechanism.ivory)
                }
                last = point
            } else {
                last = nil
            }
            if c.critical + c.warnings > 0 {
                warning(&out, at: Point2D(x: f.maxX - 4.5, y: y), critical: c.critical > 0)
            }
        }
    }

    /// Mechanical Transformer assembly renderer for the left recorder strip:
    /// telescopes the vertical brass rod from the center outward, unfurls all 30
    /// horizontal measurement bars sequentially like louver slats, and slides/rotates
    /// the red cursor gear dial into the active interval.
    func drawStripMechanical(_ f: Rect2D, _ out: inout PrimitiveEmitter,
                             slatProgress: Float, dialProgress: Float) {
        typealias Sheet = HistorySheet
        guard slatProgress > 0.01 else { return }
        let bins = display.window.bins
        let pitch = (f.height - Sheet.margin * 2) / Float(bins.count)
        let start = f.y + Sheet.margin
        let origin = f.x + 6
        let scale = f.width - 17
        let boardTopY = f.y + (Sheet.stageTop - Sheet.head) + 18
        let boardBotY = f.y + (Sheet.stageTop + Sheet.stageHeight - Sheet.head) - 18
        let rodReach = HistoryTransformerPose.detent(min(1, max(0, slatProgress)))
        let rodTop = SwiftalSharedComponents.lerp(boardTopY, f.y + 8, rodReach)
        let rodBot = SwiftalSharedComponents.lerp(boardBotY, f.maxY - 8, rodReach)
        followers(f, &out, top: rodTop, bottom: rodBot)
        HistoryChassis.rod(&out, .init(x: origin, y: rodTop), .init(x: origin, y: rodBot), gauge: 3.5)
        HistoryChassis.journal(&out, .init(x: origin, y: max(start, rodTop)), 4.2)
        HistoryChassis.journal(&out, .init(x: origin, y: min(f.maxY - Sheet.margin, rodBot)), 4.2)

        // Sliding & spinning red cursor gear dial riding strictly along the telescoping rod.
        let selectedY = f.y + Sheet.cursorY(display.index, height: f.height)
        if dialProgress > 0.01 {
            let dialY = min(rodBot - 8, max(rodTop + 8, selectedY))
            let dialX = SwiftalSharedComponents.lerp(origin, f.x - Sheet.dialOffset,
                                                     HistoryTransformerPose.window(dialProgress, 0.72, 1.0))
            let bearing = Point2D(x: dialX, y: dialY)
            out.line(from: bearing, to: Point2D(x: f.x, y: dialY), color: Sheet.cursor, width: 2, glow: 0)
            let spin = Float(display.index) * .pi / 6 + (1 - dialProgress) * 3.5 * .pi
            HistoryChassis.dial(&out, center: bearing, radius: 6.5, angle: spin)
            if dialProgress > 0.72 && !usesMill {
                let leaderU = min(1, (dialProgress - 0.72) / 0.28)
                let fold = f.maxX + 0.4
                let timeY = f.y + (isActivity ? 77 : Sheet.readingTop + Sheet.readingHeight(f.height) * 0.2)
                let curY = SwiftalSharedComponents.lerp(selectedY, timeY, leaderU)
                out.line(from: Point2D(x: f.maxX, y: selectedY), to: Point2D(x: fold, y: selectedY),
                         color: Sheet.cursor, width: 1, glow: 0)
                if abs(selectedY - curY) > 0.5 {
                    out.line(from: Point2D(x: fold, y: selectedY), to: Point2D(x: fold, y: curY),
                             color: Sheet.cursor, width: 1, glow: 0)
                }
                out.circle(Rect2D(x: fold - 2, y: curY - 2, width: 4, height: 4), fill: Sheet.cursor)
            }
        }

        // 30 individual louver slats compressing outside-in like a vertical venetian blind
        // toward the central board height (`[boardTopY, boardBotY]`) without fading or shrinking.
        var last: Point2D?
        let slatSpan = max(1, rodBot - rodTop - 12)
        for (i, c) in bins.enumerated() {
            let restY = start + (Float(i) + 0.5) * pitch
            let y = min(rodBot - 6, max(rodTop + 6, restY))
            let stacked = abs(y - restY) > 0.5
            let current = i == display.index
            let ink = current ? RGB(hex: 0xFF8237).rgba : HistoryMechanism.brass
            let len = fraction(at: i)
            if current && !stacked && slatSpan > 40 {
                out.roundedRect(Rect2D(x: f.x, y: y - pitch / 2, width: f.width, height: pitch), fill: Sheet.cursor.opacity(0.11))
                out.line(from: Point2D(x: f.x, y: y), to: Point2D(x: f.maxX - (usesMill ? 0 : 9), y: y), color: ink, width: 1.5, glow: 0)
            }
            let mark: Float = i.isMultiple(of: 5) ? 6 : 3
            out.line(from: Point2D(x: origin - mark, y: y), to: Point2D(x: origin, y: y), color: HistoryMechanism.brass, width: 1, glow: 0)
            if let len {
                let x = origin + max(1, min(1, Float(len)) * scale)
                let point = Point2D(x: x, y: y)
                piston(&out, origin: origin, end: point, ink: ink, selected: current, stacked: stacked)
                if let last, !stacked { trace(&out, from: last, to: point) }
                last = stacked ? nil : point
            } else {
                last = nil
            }
            if !stacked, slatProgress > 0.85, c.critical + c.warnings > 0 {
                warning(&out, at: Point2D(x: f.maxX - 4.5, y: y), critical: c.critical > 0)
            }
        }
    }
}

extension PrimitiveEmitter {
    /// Shrink in half points so glyph advances rounded by Core Text still fit the printed column.
    mutating func sheetText(_ text: String, _ box: Rect2D, _ font: FontSpec, _ ink: ColorRGBA,
                            alignment: TextAlignment = .leading) {
        var face = font
        let measured = CoreTextMeasurer.shared.measure(text, font: face).width
        if measured > box.width - 2 {
            face.size = max(8, floor(face.size * (box.width - 2) / measured * 2) / 2)
            while face.size > 8 && CoreTextMeasurer.shared.measure(text, font: face).width > box.width - 2 {
                face.size -= 0.5
            }
        }
        emit(TextRun(text: text, frame: box, font: face, color: ink, alignment: alignment, lineLimit: 1))
    }
}
