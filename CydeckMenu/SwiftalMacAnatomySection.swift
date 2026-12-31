import Foundation
import CydeckCore
import Swiftal

struct SwiftalMacAnatomySection: SwiftalView {
    let state: SwiftalPanelState
    let actions: SwiftalPanelActions
    let streams: SwiftalPanelChartStreams

    private var data: PanelData { state.data }
    private var options: DisplayOptions { state.theme.options }
    private var detail: ColorRGBA { (options.increaseContrast ? Ink.text : Ink.muted).rgba }
    private var width: Float { state.contentWidth }
    private var inner: Float { width - Float(2 * S.cardInset) }

    var body: some SwiftalView {
        L10n.withLocale(state.language.rawValue) { content }
    }

    private var content: AnySwiftalView {
        AnySwiftalView(VStack(spacing: Float(S.rowGap)) {
            modeBar
            VStack(spacing: Float(S.sectionGap)) {
                stageView
                inspectorSection
            }
        })
    }

    @Swiftal.ViewBuilder fileprivate var inspectorSection: some SwiftalView {
        let blend = state.implantBlend
        if blend > 0, blend < 1, let heights = state.transitions.inspectorHeights,
           let metric = data.display(state.selectedMetric) {
            morphingInspector(metric, heights: heights)
        } else if blend >= 0.5 {
            implantInspector(state.selectedImplant)
        } else if let metric = data.display(state.selectedMetric) {
            inspector(state.selectedMetric, metric)
        }
    }

    /// One Canvas draws both chamfer buttons and the active pill gliding left ↔ right with a cyan ↔ magenta
    /// lerp synced to `implantBlend`. Transparent hit targets keep both radio buttons focusable and accessible.
    private var modeBar: some SwiftalView {
        let count = data.screen.externalDevices?.linkedCount ?? 0
        let blend = SwiftalSharedComponents.clamp01(state.implantBlend)
        let half = (width - 6) / 2
        let intActive = blend < 0.5
        let impActive = !intActive
        let intTitle = L10n.text("anatomy.internal")
        let impTitle = L10n.text("anatomy.implants", count)
        let intFocus = state.focusedID == PanelFocus.anatomyMode(.internal).id
        let impFocus = state.focusedID == PanelFocus.anatomyMode(.implants).id
        let boundary = Float(state.theme.boundary)
        let contrast = options.increaseContrast
        let marks = state.requestMarks
        return ZStack(alignment: .topLeading) {
            Canvas { f, out in
                let left = Rect2D(x: f.x, y: f.y, width: half, height: 24)
                let right = Rect2D(x: f.x + half + 6, y: f.y, width: half, height: 24)
                let glassMode = options.gutterEffects && !contrast
                for (rect, ink) in [(left, Ink.cyan), (right, Ink.magenta)] {
                    if glassMode {
                        SwiftalSharedComponents.glassControl(&out, frame: rect, fill: Ink.surface.rgba,
                                                             radius: 5, specular: 0.55, tint: 0.68, group: 2)
                        out.chamferRect(rect, cut: 5, fill: .clear,
                                        border: ink.rgba.opacity(0.45), borderWidth: boundary)
                    } else {
                        out.chamferRect(rect, cut: 5, fill: Ink.surface.rgba,
                                        border: ink.rgba.opacity(contrast ? 1 : 0.45), borderWidth: boundary)
                    }
                }
                let pill = SwiftalSharedComponents.lerpRect(left, right, blend)
                let pillInk = SwiftalSharedComponents.lerpColor(Ink.cyan.rgba, Ink.magenta.rgba, blend)
                out.chamferRect(pill, cut: 5, fill: pillInk, border: pillInk, borderWidth: 1.5)
                let titles = [(left, intTitle, Ink.cyan, intActive, 1 - blend), (right, impTitle, Ink.magenta, impActive, blend)]
                for (rect, title, ink, active, cover) in titles {
                    let color = SwiftalSharedComponents.lerpColor(ink.rgba, Ink.ground.rgba,
                                                                  SwiftalSharedComponents.smoothstep(0.35, 0.65, cover))
                    out.fitted((active ? "▸ " : "") + title,
                               Rect2D(x: rect.x + 6, y: rect.y + 4, width: max(12, rect.width - 12), height: 16),
                               FontSpec(family: "Orbitron-Bold", size: 9.5, tracking: 0.4), color, alignment: .center)
                }
                for (rect, focused) in [(left, intFocus), (right, impFocus)] where focused {
                    out.chamferRect(rect, cut: 5, fill: .clear, border: Ink.focus.rgba, borderWidth: 1.5)
                }
                for (rect, mode) in [(left, AnatomyMode.internal), (right, .implants)] {
                    for aim in marks.aims where aim.place == .mode(mode) { CydeckRequest.aim(&out, rect, aim) }
                    if let time = marks.traces[.mode(mode)] { CydeckRequest.trace(&out, rect, litAt: time) }
                }
                let above = SIMD2(f.x + width / 2, f.y), below = SIMD2(f.x + width / 2, f.maxY)
                for aim in marks.stageAims { CydeckRequest.signal(&out, [above, below], aim.toHands, 0.3...0.4) }
                for aim in marks.aims where aim.carried {
                    switch aim.place {
                    case .tab, .badge: CydeckRequest.signal(&out, [below, above], aim.toPlace, 0.6...0.7)
                    case .slot, .gauge, .stage, .mode: break
                    }
                }
            }.frame(width: width, height: 24)
            HStack(spacing: 6) {
                modeHitTarget(id: PanelFocus.anatomyMode(.internal).id, title: intTitle, width: half, active: intActive) {
                    actions.onSelectAnatomyMode(.internal)
                }
                modeHitTarget(id: PanelFocus.anatomyMode(.implants).id, title: impTitle, width: half, active: impActive) {
                    actions.onSelectAnatomyMode(.implants)
                }
            }
        }
        .frame(width: width, height: 24)
    }

    private func modeHitTarget(id: String, title: String, width w: Float, active: Bool,
                               action: @escaping @Sendable () -> Void) -> some SwiftalView {
        Canvas { _, _ in }
            .frame(width: w, height: 24)
            .onTap(action)
            .focusable(id: id, action: action)
            .cursor(.pointingHand)
            .accessibility(identifier: id, label: title,
                           help: [L10n.text("anatomy.modeHelp"),
                                  id == PanelFocus.anatomyMode(.implants).id ? state.requestHelp(.implants) : nil]
                               .compactMap(\.self).joined(separator: "\n"),
                           role: .radioButton, isSelected: active)
            .proximityFocus(id: id, ink: Ink.yellow.rgba, cut: 4, options: options)
    }

    private func implantSummary(for metric: MetricID) -> ImplantSlotSummary {
        let slotID = ImplantSlotID.forMetric(metric)
        return data.screen.externalDevices?.slot(slotID) ?? .vacant(slotID)
    }

    static func litSegments(_ score: Int) -> Int {
        SwiftalStrainGauge.litSegments(score)
    }

    private var gauge: some SwiftalView {
        let strain = data.strain
        return Canvas { f, out in
            guard !state.hideSharedElements else { return }
            SwiftalStrainGauge.drawExpanded(&out, frame: f, strain: strain, theme: state.theme,
                                            options: options, animated: state.animated, pinnedPhase: state.pinnedPhase,
                                            level: state.transitions.smoothedStrain,
                                            tagScramble: state.transitions.tierScramble)
        }
        .accessibility(identifier: "strain.gauge", label: strain.accessibilityLabel,
                       help: [strain.helpText, state.requestHelp(.overview)].compactMap(\.self).joined(separator: "\n"), role: .staticText)
    }

    private func column(_ ids: [MetricID], width: Float) -> some SwiftalView {
        VStack(spacing: Float(MacAnatomyLayout.gap)) {
            ids.compactMap { id in
                data.display(id).map { slot(id, $0).frame(width: width, height: Float(MacAnatomyLayout.slotHeight)) }
            }
        }
    }

    private func slot(_ id: MetricID, _ metric: MetricDisplay) -> some SwiftalView {
        let implant = implantSummary(for: id)
        let implantsActive = state.implantBlend >= 0.5
        let key = implantsActive ? PanelFocus.implant(implant.slot).id : ("metric." + id.rawValue)
        let label = data.label(id)
        let metricActive = id == state.selectedMetric
        let implantActive = implant.slot == state.selectedImplant
        let active = implantsActive ? implantActive : metricActive
        let focused = state.focusedID == key
        let fault = data.slotFault(id)
        let causes = data.strain.causes(for: id).map(\.text)
        let ax: String
        let help: String
        if implantsActive {
            let name = implant.connected ? (implant.primaryName ?? implant.slot.localizedName) : L10n.text("implant.vacant")
            let status = implant.connected ? L10n.text("implant.statusLinked") : L10n.text("implant.statusVacant")
            ax = [implant.slot.tag, implant.slot.localizedName, name, implant.battery?.line ?? implant.badge ?? "", status,
                  active ? L10n.text("metric.selected") : ""]
                .filter { !$0.isEmpty }.joined(separator: ", ")
            help = implant.detail ?? ""
        } else {
            let status = metric.available ? ([fault.label] + causes).joined(separator: ", ") : L10n.text("metric.unavailable")
            ax = [label.tag, label.name, metric.reading, status, active ? L10n.text("metric.selected") : ""]
                .filter { !$0.isEmpty }.joined(separator: ", ")
            help = (causes + [state.requestHelp(.metric(id))].compactMap(\.self)).joined(separator: "\n")
        }
        let transitions = state.transitions
        let pulse = SwiftalSharedComponents.clamp01(transitions.selectionPulse)
        let wasActive = implantsActive ? transitions.previousImplant == implant.slot : transitions.previousMetric == id
        let fill = transitions.smoothedFractions[id]
        let ink = implantsActive ? (implant.connected ? implant.slot.ink : .cyan).rgba : id.ink(metric, fault).rgba
        return Canvas { f, out in
            // Mid-morph the stage overlay draws the folding INTERNAL cards and expanding IMPLANTS cards.
            guard !state.hideSharedElements, state.implantBlend <= 0 || state.implantBlend >= 1 else { return }
            SwiftalImplantCell.drawBlended(&out, frame: f, id: id, metric: metric, label: label,
                                           fault: fault, metricActive: metricActive,
                                           implant: implant, implantActive: implantActive,
                                           focused: focused, theme: state.theme, options: options,
                                           detail: detail, blend: state.implantBlend, fill: fill)
            guard pulse < 1 else { return }
            // Border / glow crossfade: the new slot blooms in, the previous one keeps a fading 2 pt rim.
            let pulseInk = implantsActive ? (implant.connected ? implant.slot.ink : .muted).rgba : id.ink(metric, fault).rgba
            if active {
                out.chamferRect(f, cut: Float(S.smallChamfer), fill: .clear, border: pulseInk.opacity(1 - pulse),
                                borderWidth: 2, glow: options.gutterEffects ? 6 * (1 - pulse) : 0)
            } else if wasActive {
                out.chamferRect(f, cut: Float(S.smallChamfer), fill: .clear, border: pulseInk.opacity(1 - pulse), borderWidth: 2)
            }
        }
        .onTap {
            if implantsActive {
                actions.onSelectImplant(implant.slot)
            } else {
                actions.onSelectMetric(id)
            }
        }
        .focusable(id: key).cursor(.pointingHand)
        .accessibility(identifier: key, label: ax, help: help, isSelected: active)
        .proximityFocus(id: key, ink: ink, cut: Float(S.smallChamfer), options: options)
    }

    // MARK: 2.5D anatomy stage

    private var layout: MacAnatomyLayout { state.anatomyLayout }

    /// Gauge, slot columns and the Mac cutaway. The cutaway (and the INTERNAL cards while they fold into it)
    /// lives on the `anatomy.core` plane of a nested viewport that rides the scroll view; traces, implant cards,
    /// the aperture frame and external card targets stay on the focal plane.
    private var stageView: AnySwiftalView {
        let geo = AnatomyStageGeometry(layout: layout, width: width)
        let stage = geo.stage
        let phases = AnatomyChoreography(state.implantBlend)
        let distance = PanelSpatial.distance(panelHeight: Float(state.size.height))
        let size = geo.size
        let scene = schematicScene(phases)
        let camera = geo.stageCamera(distance: distance)
        let core = Canvas { frame, out in
            guard !state.hideSharedElements else { return }
            out.translated(by: frame.origin) {
                drawCore(&$0, geo: geo, phases: phases, scene: scene)
                requestTraces(&$0, geo: geo)
            }
        }
        .frame(width: size.width, height: size.height)
        let coreContent = ZStack(alignment: .topLeading) {
            core
            if !state.hideSharedElements && state.implantBlend < 0.5 {
                for id in MetricID.left + MetricID.right {
                    if let metric = data.display(id) {
                        metricPreviewOverlay(id: id, metric: metric, geo: geo)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        // While `Z0` rides the rising `panel.stratum` plane, a nested `Viewport3D` would re-project the cutaway from
        // its flat frame (detached from its cards). The core then rides the parent plane as a nested `Surface3D` at
        // its exact zero-parallax projection; settled, it returns to its own parallax viewport.
        let rising = state.transitions.stratumReveal < 1
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            if rising {
                Surface3D(id: PanelSpatial.coreLayer, transform: PanelSpatial.flatCore(geo, phases)) { coreContent }
                    .frame(width: size.width, height: size.height)
            } else {
                Viewport3D(id: PanelSpatial.stageViewportID, camera: camera, depthBuffer: .off) {
                    let marks = state.requestMarks
                    if let hands = altHands(marks), let alt = UpdateRelief.openHands {
                        if state.altCarrier == .hands {
                            AltRequestView(alt: alt, geo: geo, distance: distance, opacity: AltRequestView.opacity(data.screen.iceShield))
                        }
                        Canvas(size: size) { frame, out in
                            out.translated(by: frame.origin) { CydeckRequest.hands(&$0, hands, marks.stageAims.filter(\.carried)) }
                        }
                    }
                    Surface3D(id: PanelSpatial.coreLayer, transform: geo.coreTransform(phases, distance: distance)) { coreContent }
                }
                .frame(width: size.width, height: size.height)
            }
            HStack(spacing: 0) {
                gauge.frame(width: stage.gaugeWidth, height: stage.stageHeight)
                    .padding(EdgeInsets(trailing: Float(MacAnatomyLayout.gaugeGap)))
                column(MetricID.left, width: stage.slotColumnWidth)
                centerTargets(geo, phases).frame(width: stage.centerWidth, height: stage.stageHeight)
                column(MetricID.right, width: stage.slotColumnWidth)
            }
            Canvas { frame, out in
                guard !state.hideSharedElements else { return }
                out.translated(by: frame.origin) {
                    drawFocal(&$0, geo: geo, phases: phases)
                    requestMarks(&$0, geo: geo)
                }
            }
            .frame(width: size.width, height: size.height)
            if !state.hideSharedElements && state.implantBlend >= 0.5 {
                for slot in ImplantSlotID.left + ImplantSlotID.right {
                    implantPreviewOverlay(slot: slot, geo: geo, phases: phases)
                }
            }
        }
        .frame(width: size.width, height: size.height))
    }

    /// Core plane: without Alt the signal goes through the chassis to the die, then along the printed trace to the card.
    private func requestTraces(_ out: inout PrimitiveEmitter, geo: AnatomyStageGeometry) {
        guard state.implantBlend == 0 else { return }
        let top = SIMD2(geo.pivot.x, geo.board.y)
        for aim in state.requestMarks.aims where !aim.carried {
            guard case .slot(let id) = aim.place else { continue }
            let trace = layout.leader(id, in: geo.schematicSize).reversed().map { geo.toStage($0) }
            CydeckRequest.signal(&out, [top, SIMD2(top.x, trace[0].y)] + trace, aim.toHands, 0.5...1)
        }
    }

    /// Where Alt holds the signal, in stage coordinates. Nil without a signal that she carries. A signal is carried only
    /// while `handsReady`, so the first use of `openHands`, which loads the model, is never here.
    private func altHands(_ marks: AgentRequestMarks) -> AltHands? {
        guard marks.aims.contains(where: \.carried), let alt = UpdateRelief.openHands else { return nil }
        return switch state.altCarrier {
        case .none: nil
        case .hands: AltRequestView.hands(alt, on: AnatomyStageGeometry(layout: layout, width: width))
        case .ghost: AltRequestView.ghostHands(alt, panel: Size2D(width: Float(state.size.width), height: Float(state.size.height)))
        }
    }

    /// Focal plane: the way to the chassis or to Alt's hands, from there to the instruments, and the marks on the cards,
    /// the gauge and the stage.
    private func requestMarks(_ out: inout PrimitiveEmitter, geo: AnatomyStageGeometry) {
        guard state.implantBlend == 0 || state.implantBlend == 1 else { return }
        let marks = state.requestMarks, gauge = geo.stage.gaugeRect, x = width / 2, hands = altHands(marks)
        for aim in marks.stageAims {
            if let hands, aim.carried {
                // The gauge takes room on one side, so the middle between the cards is not the middle of the panel.
                let aside = hands.light.x - x, bend = [SIMD2(x, 8), SIMD2(hands.light.x, 8 + abs(aside))]
                CydeckRequest.signal(&out, [SIMD2(x, 0)] + (aside == 0 ? [] : bend) + [hands.light], aim.toHands, 0.4...1)
            } else {
                CydeckRequest.signal(&out, [SIMD2(x, 0), SIMD2(geo.pivot.x, geo.board.y)], aim.toHands, 0.4...0.5)
            }
        }
        if let hands {
            let given = marks.aims.filter { $0.carried && $0.place != .stage }
            for (index, aim) in given.enumerated() {
                // The light in her hands divides into one for each instrument.
                var from = hands.light
                if given.count > 1 {
                    from.x += 11 * (Float(index) - Float(given.count - 1) / 2)
                    CydeckRequest.light(&out, from, CydeckRequest.ink, from: aim.toPlace.start - 0.1, for: 0.12, size: 0.6)
                    if let returned = aim.returned { CydeckRequest.light(&out, from, CydeckRequest.answerInk, from: returned - 0.03, for: 0.1, size: 0.6) }
                }
                let (route, span) = Self.reach(aim.place, from: from, geo: geo)
                CydeckRequest.signal(&out, route, aim.toPlace, span)
            }
        }
        for aim in marks.aims {
            switch aim.place {
            case .slot(let id): CydeckRequest.aim(&out, geo.slot(id), aim)
            case .stage:
                CydeckRequest.aim(&out, Rect2D(x: 0, y: 0, width: geo.size.width, height: geo.size.height), aim, hands: hands?.light.x)
            case .gauge:
                if !aim.carried { CydeckRequest.signal(&out, [SIMD2(x, -2), SIMD2(gauge.midX, -2)], aim.toHands, 0.4...1) }
                CydeckRequest.aim(&out, gauge, aim)
            case .mode, .tab, .badge: break
            }
        }
        for id in MetricID.allCases {
            if let time = marks.traces[.slot(id)] { CydeckRequest.trace(&out, geo.slot(id), litAt: time) }
        }
        if let time = marks.traces[.gauge] { CydeckRequest.trace(&out, gauge, litAt: time) }
    }

    /// The way from Alt's hands to an instrument, and the part of it that lies on the stage. It follows the lane between
    /// the chassis and the cards, below the cards to the gauge, or the way that the request came to everything above.
    private static func reach(_ place: AgentRequestPlace, from: SIMD2<Float>, geo: AnatomyStageGeometry) -> ([SIMD2<Float>], ClosedRange<Double>) {
        let middle = geo.size.width / 2, gauge = geo.stage.gaugeRect, under = geo.size.height + 3
        let route: [SIMD2<Float>], span: ClosedRange<Double>
        switch place {
        case .slot(let id):
            let card = geo.slot(id), left = card.midX < middle, edge = left ? card.maxX : card.x, lane = edge + (left ? 5 : -5)
            (route, span) = ([from, SIMD2(lane, from.y), SIMD2(lane, card.midY), SIMD2(edge, card.midY)], 0...1)
        case .gauge: (route, span) = ([from, SIMD2(from.x, under), SIMD2(gauge.midX, under), SIMD2(gauge.midX, gauge.maxY)], 0...1)
        case .mode(let mode):
            (route, span) = ([from, SIMD2(middle, from.y), SIMD2(middle, -3), SIMD2(geo.size.width * (mode == .internal ? 0.25 : 0.75), -3)], 0...1)
        case .tab, .badge, .stage: (route, span) = ([from, SIMD2(middle, from.y), SIMD2(middle, 0)], 0...0.6)
        }
        return (AnatomyStageGeometry.chamfered(route, cut: 6), span)
    }

    private func schematicScene(_ phases: AnatomyChoreography) -> SwiftalMacSchematic {
        let readings = state.readings
        let rotors = layout.fans.indices.map { index -> GPURotor in
            guard state.animated else { return GPURotor(phase: Float(state.pinnedPhase ?? 0)) }
            let rate = readings.rotorRate(at: index)
            guard state.fanRotors.indices.contains(index) else {
                return GPURotor(rate: GPUMotionClock.quantize(rate: rate))
            }
            return state.fanRotors[index].rebased(rate: rate)
        }
        return SwiftalMacSchematic(layout: layout, readings: readings, selection: state.selectedMetric,
                                   options: options, phase: state.pinnedPhase ?? SparkGeometry.restingPhase,
                                   fanRotors: rotors, proceduralSparks: state.animated,
                                   implantBlend: state.implantBlend,
                                   selectedImplant: state.implantBlend >= 0.5 ? state.selectedImplant : nil,
                                   externalDevices: data.screen.externalDevices,
                                   empEpoch: state.animated ? state.transitions.empEpoch : nil,
                                   strainTier: data.strain.tier, strainScore: data.strain.score,
                                   ice: data.screen.iceShield, dynamics: state.overloadDynamics,
                                   selectionPulse: state.animated ? state.transitions.selectionPulse : 1,
                                   spatial: phases, smoothedFractions: state.transitions.smoothedFractions)
    }

    /// Core plane (stage-local): the cutaway, then — mid-morph — the contracting internal traces, the cards
    /// folding onto their own dies and the seat-lock outline.
    private func drawCore(_ out: inout PrimitiveEmitter, geo: AnatomyStageGeometry, phases: AnatomyChoreography,
                          scene: SwiftalMacSchematic) {
        out.translated(by: geo.schematic.origin) { scene.draw(&$0, size: geo.schematicSize) }
        guard phases.t > 0, phases.t < 0.52 else { return }
        let readings = state.readings
        let ease = AnatomyChoreography.ease(phases.fold)
        if phases.t < AnatomyChoreography.foldEnd {
            // Each orthogonal PCB trace contracts from the card end into its die pin.
            for id in MetricID.left + MetricID.right {
                guard let metric = readings.components[id] else { continue }
                let ink = id.ink(metric, readings.faults[id] ?? .none).rgba
                let points = layout.leader(id, in: geo.schematicSize).map {
                    SIMD2(geo.schematic.x + Float($0.x), geo.schematic.y + Float($0.y))
                }
                let part = AnatomyStageGeometry.trimmed(points, from: ease, to: 1)
                guard part.count > 1 else { continue }
                Self.trace(&out, part, Ink.ground.rgba, 3)
                Self.trace(&out, part, ink, id == state.selectedMetric ? 2 : 1)
            }
        }
        for id in MetricID.left + MetricID.right {
            guard let metric = data.display(id) else { continue }
            foldCard(&out, id: id, metric: metric, rect: geo.foldRect(id, phases), geo: geo, phases: phases)
        }
        // Seat-lock: a restrained 1 pt accent outline around each die as its card seats.
        guard phases.seatLock > 0, !options.reduceMotion else { return }
        for id in MetricID.left + MetricID.right {
            guard let metric = data.display(id) else { continue }
            let die = geo.die(id)
            let ink = id.ink(metric, data.slotFault(id)).rgba
            if options.increaseContrast {
                out.roundedRect(Self.outset(die, 2), fill: .clear, cornerRadius: 1, border: Ink.text.rgba, borderWidth: 2)
            } else {
                let pad = 1.5 + 2.5 * phases.seatLockProgress
                out.roundedRect(Self.outset(die, pad), fill: .clear, cornerRadius: 1,
                                border: ink.opacity(phases.seatLock), borderWidth: 1)
            }
        }
    }

    /// One INTERNAL card folding onto its die: surface, its content clipped to the shrinking interior
    /// (faded out by `t = 0.22`), then the chamfer frame.
    private func foldCard(_ out: inout PrimitiveEmitter, id: MetricID, metric: MetricDisplay, rect: Rect2D,
                          geo: AnatomyStageGeometry, phases: AnatomyChoreography) {
        let frameAlpha = phases.cardFrame
        guard frameAlpha > 0.01, rect.width > 0.5, rect.height > 0.5 else { return }
        let fault = data.slotFault(id)
        let active = id == state.selectedMetric
        let cut = min(Float(S.smallChamfer), 0.3 * min(rect.width, rect.height))
        let fill = phases.cardFill * frameAlpha
        if fill > 0.01 { out.chamferRect(rect, cut: cut, fill: Ink.surface.rgba.opacity(fill)) }
        let content = phases.internalContent
        if content > 0.01 {
            var cell = PrimitiveEmitter(bounds: rect)
            SwiftalMetricCell.drawExpanded(&cell, frame: geo.unproject(geo.slot(id), k: phases.coreScale), id: id,
                                           metric: metric, label: data.label(id), fault: fault, active: active,
                                           focused: false, theme: state.theme, options: options, detail: detail,
                                           alpha: content, fill: state.transitions.smoothedFractions[id])
            out.cardContent(cell, clip: Self.outset(rect, -1.5))
        }
        let border = (active && options.increaseContrast ? Ink.focus.rgba : id.ink(metric, fault).rgba)
        let strength: Float = active || fault != .none || options.increaseContrast ? 1 : 0.55
        out.chamferRect(rect, cut: cut, fill: .clear, border: border.opacity(strength * frameAlpha),
                        borderWidth: active ? 2 : Float(state.theme.boundary))
    }

    /// Focal plane (stage-local): outer rails, bus traces out of the recessed core's port LEDs, the IMPLANTS
    /// cards expanding from the rails, and the aperture frame with its reticle.
    private func drawFocal(_ out: inout PrimitiveEmitter, geo: AnatomyStageGeometry, phases: AnatomyChoreography) {
        let t = phases.t
        let k = phases.coreScale
        guard t > 0 else { return }
        let report = data.screen.externalDevices
        if phases.rails > 0.01, t < 1 {
            let rail = Ink.muted.rgba.opacity(0.55 * phases.rails)
            for x in [geo.slot(.cpu).x + 0.5, geo.slot(.memory).maxX - 0.5] {
                Self.trace(&out, [SIMD2(x, 0), SIMD2(x, geo.size.height)], rail, 1)
            }
        }
        if phases.bus > 0.001 {
            for slot in ImplantSlotID.left + ImplantSlotID.right {
                let summary = report?.slot(slot) ?? .vacant(slot)
                let ink = (summary.connected ? slot.ink : .track).rgba
                let selected = t >= 0.5 && slot == state.selectedImplant
                let route = Array(geo.busRoute(slot, k: k).reversed())
                let part = AnatomyStageGeometry.trimmed(route, from: 0, to: phases.bus)
                guard part.count > 1 else { continue }
                let width: Float = selected ? 2 : 1.25
                Self.trace(&out, part, Ink.ground.rgba, width + 2)
                Self.trace(&out, part, ink, width, glow: selected && options.gutterEffects && phases.bus >= 1 ? 2 : 0)
                let socket = route[0]
                let r = geo.ledRadius * k + 1.6
                out.circle(Rect2D(x: socket.x - r, y: socket.y - r, width: 2 * r, height: 2 * r),
                           fill: ink.opacity(0.85 * min(1, phases.bus * 3)), ringWidth: 0.75)
                if phases.bus >= 0.999, let end = route.last {
                    out.circle(Rect2D(x: end.x - 2.5, y: end.y - 2.5, width: 5, height: 5), fill: Ink.ground.rgba)
                    out.circle(Rect2D(x: end.x - 1.5, y: end.y - 1.5, width: 3, height: 3), fill: ink)
                }
            }
        }
        if t < 1, phases.implantExpand > 0.001 {
            for id in MetricID.left + MetricID.right {
                implantCard(&out, id: id, geo: geo, phases: phases)
            }
        }
        if phases.aperture > 0.01 { aperture(&out, geo: geo, phases: phases) }
    }

    /// An IMPLANTS card growing inward from its column's outer rail; content fades in clipped to it.
    private func implantCard(_ out: inout PrimitiveEmitter, id: MetricID, geo: AnatomyStageGeometry,
                             phases: AnatomyChoreography) {
        let slotRect = geo.slot(id)
        let e = phases.implantExpand
        let w = max(1.5, slotRect.width * e)
        let rect = Rect2D(x: id.onLeft ? slotRect.x : slotRect.maxX - w, y: slotRect.y, width: w, height: slotRect.height)
        let implant = implantSummary(for: id)
        let active = implant.slot == state.selectedImplant
        let baseInk = (implant.connected ? implant.slot.ink : .muted).rgba
        let border = active && options.increaseContrast ? Ink.focus.rgba : baseInk
        let strength: Float = active || options.increaseContrast ? 1 : implant.connected ? 0.62 : 0.35
        let cut = min(Float(S.smallChamfer), 0.3 * min(rect.width, rect.height))
        out.chamferRect(rect, cut: cut, fill: Ink.surface.rgba)
        if phases.implantContent > 0.01 {
            var cell = PrimitiveEmitter(bounds: slotRect)
            SwiftalImplantCell.drawExpanded(&cell, frame: slotRect, summary: implant, active: active, focused: false,
                                            theme: state.theme, options: options, detail: detail,
                                            alpha: phases.implantContent)
            out.cardContent(cell, clip: Self.outset(rect, -1.5))
        }
        out.chamferRect(rect, cut: cut, fill: .clear, border: border.opacity(strength * min(1, 0.4 + e)),
                        borderWidth: active ? 2 : Float(state.theme.boundary))
    }

    /// Razor 1 pt aperture brackets around the recessed core, side ticks, and the return reticle label.
    private func aperture(_ out: inout PrimitiveEmitter, geo: AnatomyStageGeometry, phases: AnatomyChoreography) {
        let projecting = state.altUpdate?.artworkPhase != nil && !state.holdsUpdate
        let a = phases.aperture
        let r = geo.aperture(k: phases.coreScale)
        let contrast = options.increaseContrast
        let ink = (contrast ? Ink.focus : Ink.cyan).rgba.opacity((contrast ? 1 : projecting ? 0.16 : 0.9) * a)
        let lineWidth: Float = contrast ? 2 : 1
        let arm: Float = 9
        for (c, sx, sy) in [(SIMD2(r.x, r.y), Float(1), Float(1)), (SIMD2(r.maxX, r.y), -1, 1),
                            (SIMD2(r.x, r.maxY), 1, -1), (SIMD2(r.maxX, r.maxY), -1, -1)] {
            Self.trace(&out, [SIMD2(c.x + sx * arm, c.y), c, SIMD2(c.x, c.y + sy * arm)], ink, lineWidth)
        }
        let tick = detail.opacity(0.7 * a)
        let mid = SIMD2(r.x + r.width / 2, r.y + r.height / 2)
        for (p, d) in [(SIMD2(mid.x, r.y), SIMD2<Float>(0, 1)), (SIMD2(mid.x, r.maxY), SIMD2<Float>(0, -1)),
                       (SIMD2(r.x, mid.y), SIMD2<Float>(1, 0)), (SIMD2(r.maxX, mid.y), SIMD2<Float>(-1, 0))] {
            Self.trace(&out, [p, p + d * 3.5], tick, 0.75)
        }
        var box = Self.reticleBox(geo: geo, aperture: r)
        if projecting { box.y = 1 }
        if options.gutterEffects && !contrast && !projecting && a > 0.05 {
            let pill = Rect2D(x: box.x - 4, y: box.y - 1.5, width: box.width + 8, height: box.height + 3)
            SwiftalSharedComponents.glassControl(&out, frame: pill, fill: Ink.ground.rgba,
                                                 radius: 5, specular: 0.72, tint: 0.44,
                                                 border: ink.opacity(0.45), width: 0.75, opacity: a)
        }
        // Canvas closures draw after `body` leaves its locale scope; resolve the label in the panel's language.
        let title = L10n.withLocale(state.language.rawValue) { L10n.text("anatomy.coreReturn") }
        out.emit(TextRun(text: title, frame: box, font: Self.reticleFont(title, width: box.width),
                         color: detail.opacity(a), alignment: .center, lineLimit: 1))
        if !projecting {
            let y = box.maxY + 1.5
            Self.trace(&out, [SIMD2(mid.x, y), SIMD2(mid.x, r.y - 1)], tick, 0.75)
        }
        drawApertureInternalReadout(&out, geo: geo, phases: phases, alpha: a)
    }

    /// Compact live internal telemetry readout (`C 23% · G 46% · M 61%`) below the recessed aperture bus lanes
    /// whenever the center column has clear vertical room, keeping internal state readable in IMPLANTS mode.
    private func drawApertureInternalReadout(_ out: inout PrimitiveEmitter, geo: AnatomyStageGeometry,
                                             phases: AnatomyChoreography, alpha a: Float) {
        let busBottom = geo.busBottom(k: phases.coreScale)
        let top = busBottom + 4
        let availH = geo.size.height - top
        guard availH >= 11 else { return }
        let items: [(String, MetricID)] = [("C", .cpu), ("G", .gpu), ("M", .memory)]
        let boxX = geo.schematic.x + 8
        let boxW = max(24, geo.schematic.width - 16)
        let colW = boxW / Float(items.count)
        let rowH: Float = min(11, availH)
        let rowY = top + (availH - rowH) * 0.5
        let font = FontSpec(family: "JetBrainsMono-Bold", size: boxW < 88 ? 6.0 : 6.8, monospaced: true)
        for (idx, (tag, id)) in items.enumerated() {
            guard let display = data.display(id) else { continue }
            let fault = data.slotFault(id)
            let ink = (options.increaseContrast && fault != .critical ? Ink.text : id.ink(display, fault)).rgba
            let text = "\(tag) \(display.compactReading ?? display.reading)"
            let cell = Rect2D(x: boxX + Float(idx) * colW, y: rowY, width: colW, height: rowH)
            out.emit(TextRun(text: text, frame: cell, font: font,
                             color: ink.opacity((options.increaseContrast ? 1 : 0.88) * a),
                             alignment: .center, lineLimit: 1))
        }
    }

    /// Reticle label box above the aperture, clear of the bus lanes on both sides.
    static func reticleBox(geo: AnatomyStageGeometry, aperture r: Rect2D) -> Rect2D {
        let x = geo.schematic.x + 9
        let w = max(20, geo.schematic.width - 18)
        return Rect2D(x: x, y: max(0, r.y - 16), width: w, height: 11)
    }

    static func reticleFont(_ title: String, width: Float) -> FontSpec {
        var font = FontSpec(family: "JetBrainsMono-Bold", size: 7, monospaced: true)
        let measured = font.width(of: title)
        if measured > width { font.size = max(5.5, font.size * width / measured) }
        return font
    }

    /// Focal hit targets of the center column: dies and the port bar in INTERNAL, the recessed core aperture
    /// (click to return) in IMPLANTS.
    private func centerTargets(_ geo: AnatomyStageGeometry, _ phases: AnatomyChoreography) -> some SwiftalView {
        let size = geo.schematicSize
        let transform = layout.transform(in: size)
        let rawPort = layout.portBarRect.applying(transform)
        let portBox = Rect2D(x: max(0, Float(rawPort.minX - 2)), y: max(0, Float(rawPort.minY)),
                             width: min(Float(size.width), Float(rawPort.width + 4)),
                             height: min(Float(size.height) - max(0, Float(rawPort.minY)), Float(rawPort.height + 4)))
        let core = geo.aperture(k: phases.coreScale)
        let coreBox = Rect2D(x: core.x - geo.schematic.x, y: core.y - geo.schematic.y, width: core.width, height: core.height)
        return ZStack(alignment: .topLeading) {
            Canvas { _, _ in }.frame(width: Float(size.width), height: Float(size.height))
            if state.implantBlend < 0.5 {
                Canvas { _, _ in }
                    .frame(width: max(20, portBox.width), height: max(10, portBox.height))
                    .onTap { actions.onSelectAnatomyMode(.implants) }.cursor(.pointingHand)
                    .padding(EdgeInsets(top: portBox.y, leading: portBox.x))
                for id in MetricID.allCases {
                    for unit in layout.components[id] ?? [] {
                        let box = Rect2D(unit.applying(transform))
                        Canvas { _, _ in }
                            .frame(width: box.width, height: box.height)
                            .onTap { actions.onSelectMetric(id) }.cursor(.pointingHand)
                            .padding(EdgeInsets(top: box.y, leading: box.x))
                    }
                }
            } else {
                Canvas { _, _ in }
                    .frame(width: coreBox.width, height: coreBox.height)
                    .onTap { actions.onSelectAnatomyMode(.internal) }
                    .cursor(.pointingHand)
                    .accessibility(identifier: "anatomy.core", label: L10n.text("anatomy.coreReturn"),
                                   help: L10n.text("anatomy.coreReturnHelp"), role: .button)
                    .padding(EdgeInsets(top: coreBox.y, leading: coreBox.x))
            }
        }
    }

    static func outset(_ r: Rect2D, _ d: Float) -> Rect2D {
        Rect2D(x: r.x - d, y: r.y - d, width: max(0, r.width + 2 * d), height: max(0, r.height + 2 * d))
    }

    static func trace(_ out: inout PrimitiveEmitter, _ points: [SIMD2<Float>], _ color: ColorRGBA, _ width: Float,
                      glow: Float = 0) {
        for (a, b) in zip(points, points.dropFirst()) {
            out.line(from: Point2D(x: a.x, y: a.y), to: Point2D(x: b.x, y: b.y), color: color, width: width, glow: glow)
        }
    }

    private struct InspectorParts {
        let body: AnySwiftalView
        let ink: ColorRGBA
        let label: String
    }

    private func implantInspectorParts(_ slotID: ImplantSlotID) -> InspectorParts {
        let report = data.screen.externalDevices
        let summary = report?.slot(slotID) ?? .vacant(slotID)
        let slotDevices = summary.devices
        let ink = (summary.connected ? slotID.ink : .muted).rgba
        let status = summary.connected ? L10n.text("implant.statusLinked") : L10n.text("implant.statusVacant")
        let title = summary.connected ? (summary.primaryName ?? slotID.localizedName) : L10n.text("implant.vacant")
        var lines = [summary.battery?.line].compactMap(\.self)
        if let detailLine = summary.detail, !detailLine.isEmpty {
            lines.append(detailLine)
        }
        var metaParts: [String] = []
        if let bus = summary.bus, !bus.isEmpty {
            metaParts.append(L10n.text("implant.bus") + ": " + bus)
        }
        if let vendor = summary.vendor, !vendor.isEmpty {
            metaParts.append(L10n.text("implant.vendor") + ": " + vendor)
        }
        if !metaParts.isEmpty {
            lines.append(metaParts.joined(separator: " · "))
        }
        if slotDevices.count > 1 {
            let names = slotDevices.prefix(3).map { $0.name + ($0.battery?.percent.map { " \($0)%" } ?? "") }.joined(separator: " · ")
            let more = slotDevices.count > 3 ? " +\(slotDevices.count - 3)" : ""
            lines.append(L10n.text("implant.devices") + ": " + names + more)
        }
        let ax = ([slotID.tag, slotID.localizedName, status, title] + lines).filter { !$0.isEmpty }.joined(separator: ", ")
        let body = VStack(alignment: .leading, spacing: Float(S.rowGap)) {
            HStack(spacing: 6) {
                Text("◈ " + slotID.tag).font(FontSpec(family: "Orbitron-Bold", size: 11))
                    .foregroundColor(ink)
                Text(slotID.localizedName).font(FontSpec(size: 12)).foregroundColor(Ink.text.rgba)
                Text(status, lineLimit: 1, truncationMode: .middle).font(.caption).foregroundColor(detail)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }.frame(width: inner)
            Text(title, lineLimit: 1, truncationMode: .tail)
                .font(FontSpec(family: "JetBrainsMono-Bold", size: 17, monospaced: true))
                .foregroundColor(summary.connected ? ink : detail)
                .frame(width: inner, alignment: .leading)
            for line in lines {
                Text(line, lineLimit: 1, truncationMode: .tail)
                    .font(FontSpec(size: 12, monospacedDigits: true)).foregroundColor(detail)
                    .frame(width: inner, alignment: .leading)
            }
            if let fraction = summary.fillFraction {
                Swiftal.HeatBar(fraction: Float(MotionMath.clamp(fraction)), segments: S.slotCount, fill: ink, track: Ink.track.rgba)
                    .frame(width: inner, height: Float(S.slotHeight))
            }
        }
        return InspectorParts(body: AnySwiftalView(body), ink: ink, label: ax)
    }

    private func metricInspectorParts(_ id: MetricID, _ metric: MetricDisplay) -> InspectorParts {
        let label = data.label(id)
        let context = data.hardwareContext(id)
        let lines = (metric.detail == context || metric.detail.isEmpty ? [] : [metric.detail]) + data.inspectorLines(id)
        let cause = Self.causeLine(data.alerts(for: id))
        let ax = ([label.tag, label.name, context, metric.reading, cause.spoken] + lines)
            .filter { !$0.isEmpty }.joined(separator: ", ")
        let fill = state.transitions.smoothedFractions[id]
        let body = VStack(alignment: .leading, spacing: Float(S.xxs)) {
            // The cause line hangs 2 pt under the title row (one reserved line, not a spaced row).
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(label.tag == "BAT" ? "BATTERY" : label.tag).font(FontSpec(family: "Orbitron-Bold", size: 11))
                        .foregroundColor(Ink.cyan.rgba)
                    Text(label.name).font(FontSpec(size: 12)).foregroundColor(Ink.text.rgba)
                    Text(context, lineLimit: 1, truncationMode: .middle).font(.caption).foregroundColor(detail)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }.frame(width: inner)
                causeRow(cause)
            }
            Text(metric.reading).font(.readout).foregroundColor(id.ink(metric, data.slotFault(id)).rgba)
                .frame(width: inner, alignment: .leading)
            for line in lines {
                Text(line).font(FontSpec(size: 12, monospacedDigits: true)).foregroundColor(detail)
                    .frame(width: inner, alignment: .leading)
            }
            if let fraction = metric.fraction {
                Swiftal.HeatBar(fraction: SwiftalSharedComponents.clamp01(fill ?? Float(MotionMath.clamp(fraction))),
                                segments: S.slotCount,
                                fill: (metric.warning ? Ink.amber : Ink.cyan).rgba, track: Ink.track.rgba)
                    .frame(width: inner, height: Float(S.slotHeight))
            }
            if id == .cpu || id == .gpu { chart(id) }
            if let trace = traceLeader(id) {
                traceChip(trace)
            } else if id.originMetric != nil {
                // Reserve the trace chip's exact height while the first process tree sample arrives after a cold
                // HUD expand, so the SCAN section below never jumps down 27 pt (54 px) after landing.
                Canvas { _, _ in }.frame(width: inner, height: 22)
            }
        }
        return InspectorParts(body: AnySwiftalView(body), ink: Ink.cyan.rgba, label: ax)
    }

    // MARK: Inline hardware cause (replaces the Z0 warning card and the Z1 / Z2 warning bar)

    /// One reserved line inside the metric inspector: `⚠` + the slot's active causes (amber for `.warning`, crimson
    /// `#FF3052` for `.critical`), or a muted nominal note. It is always present at the same fixed height, so the
    /// anatomy, the inspector and SCAN Top 3 keep identical Y-coordinates whether warnings are active or not.
    struct CauseLine: Equatable {
        static let height: Float = 15
        let text: String
        let spoken: String
        let severity: ComponentFault

        var ink: ColorRGBA? {
            switch severity {
            case .none: nil
            case .warning: Ink.amber.rgba
            case .critical: SwiftalBezelFrame.criticalRim
            }
        }
    }

    static func causeLine(_ alerts: [SystemStrain.Cause]) -> CauseLine {
        guard let worst = alerts.first?.fault else {
            let nominal = L10n.text("inspector.nominal")
            return CauseLine(text: "◇ " + nominal, spoken: nominal, severity: .none)
        }
        let texts = alerts.map(\.text)
        return CauseLine(text: "⚠ " + texts.joined(separator: " · "),
                         spoken: L10n.text("fault.warning") + ": " + texts.joined(separator: ", "), severity: worst)
    }

    /// One fixed-height row: a static-under-Reduce-Motion hazard tick marks an active cause; the text keeps the
    /// same frame either way, so a warning arriving or clearing shifts nothing.
    private func causeRow(_ cause: CauseLine) -> some SwiftalView {
        let ink = cause.ink
        let text = detail
        let contrast = state.theme.options.increaseContrast
        let hazard = state.effect(.stripes, period: Motion.hazard, pitch: 6, stroke: 3)
        return Canvas { f, out in
            if let ink {
                out.effect(hazard, in: Rect2D(x: f.x, y: f.y + 2, width: 3, height: f.height - 4),
                           color: ink.opacity(contrast ? 1 : 0.85))
            }
            out.emit(TextRun(text: cause.text, frame: Rect2D(x: f.x + 7, y: f.y, width: f.width - 7, height: f.height),
                             font: FontSpec(size: 11, weight: ink == nil ? .regular : .semibold), color: ink ?? text,
                             alignment: .leading, lineLimit: 1, truncationMode: .tail))
        }
        .frame(width: inner, height: CauseLine.height)
        .accessibility(identifier: "inspector.cause", label: cause.spoken, role: .staticText)
    }

    // MARK: L1 causal jump (Z0 → Z1)

    struct TraceLeader: Equatable {
        let pid: Int32
        let token: String?
        let name: String
        let metric: OriginMetric
    }

    /// The process leading `id`'s per-process metric in the live tree. Nil for GPU, network and power (no
    /// per-process data) and whenever the tree has no positive reading: the jump is never offered dishonestly.
    func traceLeader(_ id: MetricID) -> TraceLeader? {
        guard let metric = id.originMetric, let tree = data.screen.tree,
              let pid = ProcessTreeRows.leader(tree, metric: metric), let node = tree.nodes[pid] else { return nil }
        return TraceLeader(pid: pid, token: node.startToken, name: node.name, metric: metric)
    }

    private func traceChip(_ leader: TraceLeader) -> some SwiftalView {
        let id = "inspector.trace"
        let focused = state.focusedID == id
        let title = L10n.text("inspector.trace", Int(leader.pid))
        let boundary = Float(state.theme.boundary)
        let inner = self.inner
        return Canvas { f, out in
            out.chamferRect(f, cut: 4, fill: Ink.ground.rgba, border: focused ? Ink.focus.rgba : Ink.yellow.rgba,
                            borderWidth: focused ? 2 : boundary)
            let tagWidth: Float = min(150, FontSpec(size: 11, weight: .bold).width(of: title) + 4)
            out.fitted(title, Rect2D(x: f.x + 8, y: f.y + 4, width: tagWidth, height: 14),
                       FontSpec(size: 11, weight: .bold), Ink.yellow.rgba)
            let hint = PanelStratum.processes.tag + " " + PanelStratum.processes.shortcut
            let hintFont = FontSpec(family: "Orbitron-Bold", size: 7.5, tracking: 0.3)
            let hintWidth = hintFont.width(of: hint) + 2
            out.emit(TextRun(text: "· " + leader.name, frame: Rect2D(x: f.x + 12 + tagWidth, y: f.y + 4,
                                                                     width: max(10, f.width - tagWidth - hintWidth - 26), height: 14),
                             font: FontSpec(size: 11, monospacedDigits: true), color: Ink.text.rgba,
                             alignment: .leading, lineLimit: 1, truncationMode: .middle))
            out.fitted(hint, Rect2D(x: f.maxX - hintWidth - 8, y: f.y + 5, width: hintWidth, height: 12),
                       hintFont, Ink.muted.rgba, alignment: .trailing)
        }
        .frame(width: inner, height: 22)
        .onTap { actions.onTraceProcess(leader.pid, leader.token, leader.metric) }
        .focusable(id: id, action: { actions.onTraceProcess(leader.pid, leader.token, leader.metric) })
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: L10n.text("inspector.traceLabel", leader.metric.label, leader.name, Int(leader.pid)),
                       help: L10n.text("glance.hint"), role: .button)
        .proximityFocus(id: id, ink: Ink.yellow.rgba, cut: 4, options: options)
    }

    /// Culled-at-rest (`opacity = 0`) Kiroshi preview of a hardware die & leader trace on the `Z0` cutaway.
    /// Lights up on GPU when hovering the matching card without mutating `selectedMetric` or the Inspector.
    private func metricPreviewOverlay(id: MetricID, metric: MetricDisplay, geo: AnatomyStageGeometry) -> AnySwiftalView {
        let size = geo.size
        let ink = id.ink(metric, data.slotFault(id)).rgba
        let glow: Float = (!options.increaseContrast && options.gutterEffects) ? 3.5 : 0
        let points = layout.leader(id, in: geo.schematicSize).map {
            SIMD2(geo.schematic.x + Float($0.x), geo.schematic.y + Float($0.y))
        }
        let die = geo.die(id)
        return AnySwiftalView(Surface3D(id: ProximityFocus.previewMetricLayerID(id),
                                        transform: Transform3D(opacity: 0, interactive: false)) {
            Canvas { frame, out in
                out.translated(by: frame.origin) { local in
                    if points.count > 1 {
                        Self.trace(&local, points, Ink.ground.rgba.opacity(0.75), 3.6)
                        Self.trace(&local, points, ink, 2.2, glow: glow)
                    }
                    if die.width > 1 && die.height > 1 {
                        let ring = Self.outset(die, 2)
                        local.roundedRect(ring, fill: ink.opacity(0.12), cornerRadius: 2,
                                          border: ink, borderWidth: options.increaseContrast ? 2 : 1.6, glow: glow)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
        })
    }

    /// Culled-at-rest (`opacity = 0`) Kiroshi preview of an implant port LED & bus trace on `Z0 IMPLANTS`.
    private func implantPreviewOverlay(slot: ImplantSlotID, geo: AnatomyStageGeometry,
                                       phases: AnatomyChoreography) -> AnySwiftalView {
        let size = geo.size
        let summary = data.screen.externalDevices?.slot(slot) ?? .vacant(slot)
        let ink = (summary.connected ? slot.ink : .cyan).rgba
        let glow: Float = (!options.increaseContrast && options.gutterEffects) ? 3.5 : 0
        let route = geo.busRoute(slot, k: phases.coreScale)
        let led = geo.project(geo.led(slot), k: phases.coreScale)
        return AnySwiftalView(Surface3D(id: ProximityFocus.previewImplantLayerID(slot),
                                        transform: Transform3D(opacity: 0, interactive: false)) {
            Canvas { frame, out in
                out.translated(by: frame.origin) { local in
                    if route.count > 1 {
                        Self.trace(&local, route, Ink.ground.rgba.opacity(0.75), 3.8)
                        Self.trace(&local, route, ink, 2.2, glow: glow)
                    }
                    let ring = Rect2D(x: led.x - 4.5, y: led.y - 4.5, width: 9, height: 9)
                    local.circle(ring, fill: ink.opacity(0.28))
                    local.circle(ring, fill: ink, ringWidth: 1.4)
                }
            }
            .frame(width: size.width, height: size.height)
        })
    }

    private func implantInspector(_ slotID: ImplantSlotID) -> some SwiftalView {
        let parts = implantInspectorParts(slotID)
        return ChamferCard(cut: Float(S.cardChamfer), fill: Ink.surface.rgba, border: inspectorBorder(parts.ink),
                           borderWidth: Float(state.theme.boundary), glow: options.gutterEffects ? 2 : 0) {
            parts.body
                .padding(inspectorInsets)
                .opacity(inspectorContentAlpha)
        }.accessibility(identifier: "metric.inspector", label: parts.label, role: .group)
    }

    private func inspector(_ id: MetricID, _ metric: MetricDisplay) -> some SwiftalView {
        let parts = metricInspectorParts(id, metric)
        return ChamferCard(cut: Float(S.cardChamfer), fill: Ink.surface.rgba, border: inspectorBorder(parts.ink),
                           borderWidth: Float(state.theme.boundary), glow: options.gutterEffects ? 2 : 0) {
            parts.body
                .padding(inspectorInsets)
                .opacity(inspectorContentAlpha)
        }.accessibility(identifier: "metric.inspector", label: parts.label, role: .group)
    }

    /// Mid-morph inspector: one card whose height glides between the two measured natural heights (no jump)
    /// while the INTERNAL and IMPLANTS texts crossfade in disjoint windows (never both visible).
    private func morphingInspector(_ metric: MetricDisplay, heights: SIMD2<Float>) -> some SwiftalView {
        let phases = AnatomyChoreography(state.implantBlend)
        let internalParts = metricInspectorParts(state.selectedMetric, metric)
        let implantParts = implantInspectorParts(state.selectedImplant)
        let height = SwiftalSharedComponents.lerp(heights.x, heights.y, phases.inspectorHeight)
        let border = SwiftalSharedComponents.lerpColor(internalParts.ink, implantParts.ink, phases.inspectorBorder)
        let inset = Float(S.cardInset)
        let internalAlpha = phases.inspectorInternal, implantAlpha = phases.inspectorImplant
        return ChamferCard(cut: Float(S.cardChamfer), fill: Ink.surface.rgba, border: border,
                           borderWidth: Float(state.theme.boundary), glow: options.gutterEffects ? 2 : 0) {
            ZStack(alignment: .topLeading) {
                if internalAlpha > 0.01 { internalParts.body.padding(inset).opacity(internalAlpha) }
                if implantAlpha > 0.01 { implantParts.body.padding(inset).opacity(implantAlpha) }
            }
            .frame(width: width, height: max(0, height), alignment: .topLeading)
            .clipped()
        }.accessibility(identifier: "metric.inspector",
                        label: phases.t < 0.5 ? internalParts.label : implantParts.label, role: .group)
    }

    /// Natural heights of the INTERNAL (`x`) and IMPLANTS (`y`) inspector cards for this state, measured with a
    /// throwaway engine once per mode switch.
    @MainActor
    static func inspectorHeights(state: SwiftalPanelState, streams: SwiftalPanelChartStreams) async -> SIMD2<Float>? {
        var probe = state
        probe.transitions = .settled
        func height(_ blend: Float) async -> Float? {
            probe.implantBlend = blend
            let view = InspectorProbe(section: SwiftalMacAnatomySection(state: probe, actions: .init(), streams: streams))
            let scene = await SwiftalEngine(root: view, viewport: Size2D(width: probe.contentWidth, height: 2000)).buildScene()
            return scene.accessibilityNodes.first { $0.identifier == "metric.inspector" }?.frame.height
        }
        guard let a = await height(0), let b = await height(1) else { return nil }
        return SIMD2(a, b)
    }

    // MARK: Shared inspector morph (border color lerp + content fade and +6 pt settle)

    private var inspectorProgress: Float { SwiftalSharedComponents.clamp01(state.transitions.inspectorTransition) }

    private func inspectorBorder(_ target: ColorRGBA) -> ColorRGBA {
        guard inspectorProgress < 1, let from = state.transitions.inspectorColor else { return target }
        return SwiftalSharedComponents.lerpColor(from, target, inspectorProgress)
    }

    private var inspectorContentAlpha: Float { 0.2 + 0.8 * inspectorProgress }

    /// Card height stays constant: the top inset grows by the settle offset and the bottom shrinks by it.
    private var inspectorInsets: EdgeInsets {
        let inset = Float(S.cardInset)
        let settle = 6 * (1 - inspectorProgress)
        return EdgeInsets(top: inset + settle, leading: inset, bottom: inset - settle, trailing: inset)
    }

    private func chart(_ id: MetricID) -> some SwiftalView {
        let start = L10n.text("chart.start"), now = L10n.text("chart.now")
        return VStack(spacing: 2) {
            ZStack {
                Canvas { f, out in
                    out.roundedRect(f, fill: Ink.ground.rgba)
                    for i in 1...3 {
                        let y = f.y + f.height * Float(i) / 4
                        out.line(from: Point2D(x: f.x, y: y), to: Point2D(x: f.maxX, y: y),
                                 color: detail.opacity(options.increaseContrast ? 0.6 : 0.25), width: 0.5, glow: 0)
                    }
                    if options.loops && !options.increaseContrast {
                        out.effect(state.effect(.scanline, period: Motion.chart), in: f,
                                   color: Ink.cyan.rgba.opacity(Float(FX.chartScanAlpha)))
                    }
                }
                Sparkline(stream: id == .cpu ? streams.cpu : streams.gpu, color: Ink.magenta.rgba,
                          strokeWidth: options.increaseContrast ? 2 : Float(S.traceStroke),
                          fillAlpha: Float(FX.chartAreaAlpha), reservesCapacity: true).padding(vertical: 1)
            }.frame(width: inner, height: Float(S.plotHeight))
            HStack {
                Text(start)
                Spacer()
                Text(now)
            }.frame(width: inner).font(.caption).foregroundColor(detail)
        }.accessibility(identifier: "chart." + id.rawValue, label: data.label(id).tag + ", " + start + " – " + now,
                         role: .staticText)
    }
}

/// Lays out only the inspector card (natural-height measurement).
private struct InspectorProbe: SwiftalView {
    let section: SwiftalMacAnatomySection

    var body: some SwiftalView {
        L10n.withLocale(section.state.language.rawValue) {
            VStack(spacing: 0) { section.inspectorSection }
        }
    }
}

extension PrimitiveEmitter {
    /// One line of at least 8 pt.
    mutating func fitted(_ text: String, _ box: Rect2D, _ font: FontSpec, _ ink: ColorRGBA,
                         alignment: TextAlignment = .leading) {
        self.text(text, frame: box, font: font, color: ink, alignment: alignment, lineLimit: 1, minimumScaleFactor: 8 / font.size)
    }

    /// The content of a card that was drawn by itself, without its chamfered frame.
    mutating func cardContent(_ card: PrimitiveEmitter, clip: Rect2D) {
        translated(by: .zero, clip: clip) { out in
            for primitive in card.primitives where primitive.kind != .chamferRect { out.emit(primitive) }
            for run in card.textRuns { out.emit(run) }
        }
    }
}
