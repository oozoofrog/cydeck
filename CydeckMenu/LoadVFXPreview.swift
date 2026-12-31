import AppKit
import CydeckCore
import Foundation
import Swiftal

/// Interactive scenarios for the live Metal CYDECK Load VFX preview (`CydeckPreview --target load-vfx`).
enum LoadVFXPreviewScenario: Int, CaseIterable, Sendable {
    case stage4Meltdown
    case stage3CPURunaway
    case stage4ProcAlt
    case stage2Spike
    case stage0Calm
    case deviceCPU
    case deviceGPU
    case deviceMEM
    case deviceDISK
    case deviceNET
    case devicePWR
    case updateExclusion
    case hudXRayStage4
    case hudMinimalStage4

    var isHUD: Bool { self == .hudXRayStage4 || self == .hudMinimalStage4 }

    var title: String {
        let ko = L10n.language == .ko
        switch self {
        case .stage4Meltdown: return ko ? "Stage 4 · 블랙월 붕괴 + 알트" : "Stage 4 · Meltdown + Alt"
        case .stage3CPURunaway: return ko ? "Stage 3 · CPU 단독 폭주" : "Stage 3 · CPU Runaway"
        case .stage4ProcAlt: return ko ? "Stage 4 · Z1 PROC 알트 잔상" : "Stage 4 · Z1 PROC Alt"
        case .stage2Spike: return ko ? "Stage 2 · 스파이크 + 알트 스침" : "Stage 2 · Spike + Flicker"
        case .stage0Calm: return ko ? "Stage 0 · 평시 기준선" : "Stage 0 · Calm"
        case .deviceCPU: return ko ? "장치 · CPU (Amber→Fury)" : "Device · CPU"
        case .deviceGPU: return ko ? "장치 · GPU (Magenta→Cyan)" : "Device · GPU"
        case .deviceMEM: return ko ? "장치 · MEM (Yellow→Magenta)" : "Device · MEM"
        case .deviceDISK: return ko ? "장치 · DISK (Amber→White)" : "Device · DISK"
        case .deviceNET: return ko ? "장치 · NET (Cyan→Blue)" : "Device · NET"
        case .devicePWR: return ko ? "장치 · PWR/BAT (Green→Red)" : "Device · PWR/BAT"
        case .updateExclusion: return ko ? "업데이트 배타 (Alt + Cube)" : "Update Exclusion"
        case .hudXRayStage4: return ko ? "X-Ray HUD · Stage 4" : "X-Ray HUD · Stage 4"
        case .hudMinimalStage4: return ko ? "Minimal HUD · Stage 4" : "Minimal HUD · Stage 4"
        }
    }

    var primaryMetric: MetricID {
        switch self {
        case .deviceGPU: return .gpu
        case .deviceMEM: return .memory
        case .deviceDISK: return .disk
        case .deviceNET: return .network
        case .devicePWR: return .battery
        default: return .cpu
        }
    }
}

struct LoadVFXPreviewState: Equatable, Sendable {
    var scenario: LoadVFXPreviewScenario = .stage4Meltdown
    var ice: ICEShieldLevel = .standard
    var crtEnabled: Bool = true
    var width: CGFloat = S.panelWidth
    var height: CGFloat = S.panelHeight
    var options: DisplayOptions = .current
    var language = L10n.language
    var spikeEpoch: Double? = nil
    var empEpoch: Double? = nil
    var altFlickerEpoch: Double? = nil
    var altBreachPulseEpoch: Double? = nil
    var altDissolveEpoch: Double? = nil
    var dieCooldowns: [MetricID: Double] = [:]
    var coolingToCalm: Bool = false
    /// Optional continuous live load (`0.0 ... 1.0`) fed into the real `OverloadDynamics` state machine.
    var liveLoadLevel: Double? = nil

    init() {}
}

/// Live Swiftal 0.27.0 Metal host rendering real `SwiftalMainPanelView` / `SwiftalOverlayHUDView`
/// with live 6-device overload signatures, Alt Cunningham `z = -18` ghost + `0.65×` hover parallax,
/// real CRT post-processing, GPU spike shockwaves, and cooldown dissolve transitions.
@MainActor
final class LoadVFXPreviewHost {
    private(set) var state: LoadVFXPreviewState
    let container = NSView()
    private var host: SwiftalHostView?
    private var rootSignal: Signal<AnySwiftalView>?
    private var parallaxTracker: PanelParallaxTracker?
    private var streams: SwiftalPanelChartStreams?
    private var lastGhostKey: String?
    private var liveDynamics = OverloadDynamics()
    private var liveDynamicsSnapshot: OverloadDynamicsSnapshot = .calm
    private var currentCPUUsage: Float = 92
    private var currentGPUUsage: Float = 88
    private var isXcodePreview: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }
    private var cachedScene: RenderScene?
    private var cachedEffect: CRTScreenEffect = .off
    private var cachedIsHUD = false
    private var cachedViewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
    private var previewCRTTransition: CRTTransition?
    private var previewSpatialTransitions: [SpatialTransition] = []
    private var previewCameras: [String: Camera3D] = [:]
    private var sceneBuildGeneration: UInt64 = 0
    private var previewPumpTask: Task<Void, Never>?
    private var autoCycleTask: Task<Void, Never>?
    var onSizeChange: (() -> Void)?
    var onLiveStatusChange: ((Int, Double) -> Void)?

    var view: NSView { container }
    var focusView: NSView? { host?.metalView }
    private(set) var preferredSize: CGSize

    init(initial: LoadVFXPreviewState = LoadVFXPreviewState()) throws {
        self.state = initial
        self.preferredSize = CGSize(width: initial.width, height: initial.height)
        container.wantsLayer = true
        let built = buildContent(for: initial)
        self.preferredSize = built.size
        let sig = Signal<AnySwiftalView>(built.view)
        self.rootSignal = sig
        let host = try SwiftalHostView(clearColor: .clear, context: SwiftalMetalContext.shared()) {
            sig.value
        }
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.cornerRadius = CydeckDeckPanel.cornerRadius
        host.layer?.masksToBounds = true
        host.layer?.contentsGravity = .resizeAspect
        if isXcodePreview {
            // Xcode Previews renders inside an offscreen host window whose `occlusionState` does not
            // include `.visible`, pausing `SwiftalMetalView`'s display link. Drive live GPU frames via
            // `renderOffscreen` onto `host.layer` while keeping `host` interactive for hover parallax.
            host.metalView.isHidden = true
        }
        container.frame = CGRect(origin: .zero, size: built.size)
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        self.host = host
        installParallax(on: host)
        applyEffects(for: built, on: host)
        rebuildPreviewSceneIfNeeded(for: built)
        startPreviewPumpIfNeeded()
    }

    func update(_ mutate: (inout LoadVFXPreviewState) -> Void) {
        mutate(&state)
        if state.liveLoadLevel == nil {
            liveDynamics = OverloadDynamics()
            liveDynamicsSnapshot = .calm
        }
        let built = buildContent(for: state)
        let resized = built.size != preferredSize
        preferredSize = built.size
        rootSignal?.value = built.view
        if let host {
            if resized {
                container.frame.size = built.size
                onSizeChange?()
            }
            applyEffects(for: built, on: host)
            rebuildPreviewSceneIfNeeded(for: built)
            startPreviewPumpIfNeeded()
        }
    }

    /// Drives the real `OverloadDynamics` state machine from a continuous load fraction (`0.0 ... 1.0`).
    func applyLiveLoad(_ fraction: Double) {
        let clamped = min(1, max(0, fraction))
        let now = GPUMotionClock.now()
        var screen = makeLiveLoadScreen(level: clamped, ice: state.ice, crt: state.crtEnabled)
        let data = PanelData(screen)
        let out = liveDynamics.ingest(
            sample: screen.sample,
            formFactor: screen.hardware.formFactor,
            strain: data.strain,
            ice: state.ice,
            options: state.options,
            lowPower: state.options.lowPower,
            at: now
        )
        liveDynamicsSnapshot = out.snapshot
        screen.iceShield = state.ice
        screen.crtEffectEnabled = state.crtEnabled
        state.liveLoadLevel = clamped
        state.coolingToCalm = false
        state.spikeEpoch = out.snapshot.spike?.epoch
        state.altFlickerEpoch = out.snapshot.altFlickerEpoch
        state.altBreachPulseEpoch = out.snapshot.altBreachPulseEpoch
        state.altDissolveEpoch = out.snapshot.altDissolveEpoch
        state.dieCooldowns = out.snapshot.dieCooldowns
        if out.snapshot.spike?.triggersImpact == true,
           !state.options.reduceMotion, !state.options.increaseContrast, state.ice != .seal, state.crtEnabled {
            let impact = CRTMath.transition(.impact)
            host?.playCRTTransition(impact)
            previewCRTTransition = impact
        }
        onLiveStatusChange?(out.snapshot.effectiveStage, clamped)
        let built = buildContent(for: state)
        rootSignal?.value = built.view
        if let host {
            applyEffects(for: built, on: host)
            rebuildPreviewSceneIfNeeded(for: built)
            startPreviewPumpIfNeeded()
        }
    }

    /// Runs a continuous 20-second demo ramp (`Calm -> Warning -> Spike -> Stage 3/4 Meltdown + Alt -> Cooldown`)
    /// through the production `OverloadDynamics` state machine.
    func setAutoCycle(_ enabled: Bool) {
        autoCycleTask?.cancel()
        autoCycleTask = nil
        guard enabled else { return }
        liveDynamics = OverloadDynamics()
        liveDynamicsSnapshot = .calm
        let started = GPUMotionClock.now()
        autoCycleTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let elapsed = (GPUMotionClock.now() - started).truncatingRemainder(dividingBy: 20.0)
                let level: Double
                switch elapsed {
                case ..<2.5: level = 0.14 + (elapsed / 2.5) * 0.22
                case ..<5.5: level = 0.36 + ((elapsed - 2.5) / 3.0) * 0.36
                case ..<8.5: level = 0.72 + ((elapsed - 5.5) / 3.0) * 0.16
                case ..<14.5: level = 0.90 + 0.08 * sin((elapsed - 8.5) * 1.4)
                default:
                    let cool = (elapsed - 14.5) / 5.5
                    level = max(0.10, 0.22 * (1.0 - cool))
                }
                self.applyLiveLoad(level)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func rebuildPreviewSceneIfNeeded(for built: Built) {
        guard isXcodePreview, let host else { return }
        let viewport = Size2D(width: Float(built.size.width), height: Float(built.size.height))
        cachedEffect = built.effect
        cachedIsHUD = built.isHUD
        cachedViewport = viewport
        sceneBuildGeneration &+= 1
        let gen = sceneBuildGeneration
        Task { @MainActor [weak self, weak host] in
            guard let self, let host, gen == self.sceneBuildGeneration else { return }
            let scene = await host.engine.buildScene(viewport: viewport, scale: 2)
            guard gen == self.sceneBuildGeneration else { return }
            self.cachedScene = scene
            await self.renderPreviewFrame(on: host, scene: scene, now: GPUMotionClock.now())
        }
    }

    private func startPreviewPumpIfNeeded() {
        guard isXcodePreview else { return }
        if state.options.reduceMotion || state.options.lowPower {
            previewPumpTask?.cancel()
            previewPumpTask = nil
            return
        }
        guard previewPumpTask == nil else { return }
        previewPumpTask = Task { @MainActor [weak self] in
            var lastStreamTick = GPUMotionClock.now()
            var phase = 0.0
            while !Task.isCancelled {
                guard let self, let host = self.host else { return }
                let now = GPUMotionClock.now()
                if !self.cachedIsHUD, let streams = self.streams, now - lastStreamTick >= 0.32 {
                    lastStreamTick = now
                    phase += 0.55
                    let cpuSample = min(100, max(2, self.currentCPUUsage + Float(sin(phase) * 4.5 + cos(phase * 2.3) * 2.2)))
                    let gpuSample = min(100, max(2, self.currentGPUUsage + Float(cos(phase * 1.1) * 5.0)))
                    streams.cpu.push(cpuSample)
                    streams.gpu.push(gpuSample)
                }
                if let scene = self.cachedScene {
                    await self.renderPreviewFrame(on: host, scene: scene, now: now)
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    private func renderPreviewFrame(on host: SwiftalHostView, scene: RenderScene, now: Double) async {
        let activeStreams = (!cachedIsHUD && streams != nil) ? [streams!.cpu, streams!.gpu] : []
        if let crt = previewCRTTransition, now > crt.timeline.startTime + Double(crt.timeline.duration) + 0.05 {
            previewCRTTransition = nil
        }
        previewSpatialTransitions.removeAll { now > $0.timeline.startTime + Double($0.timeline.duration) + 0.05 }
        if let image = try? await host.metalView.renderer.renderOffscreen(
            scene: scene,
            streams: activeStreams,
            screenEffect: cachedEffect,
            transition: previewCRTTransition,
            animationClock: now,
            cameras: previewCameras,
            spatialTransitions: previewSpatialTransitions
        ) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.layer?.contents = image
            CATransaction.commit()
        }
    }

    /// Fires a live GPU spike shockwave + CRT `.impact` + Alt flicker/breach pulse + `CyberSound`.
    func triggerSpike() {
        let now = GPUMotionClock.now()
        update { s in
            s.coolingToCalm = false
            s.dieCooldowns = [:]
            s.altDissolveEpoch = nil
            s.spikeEpoch = now
            if s.scenario == .stage4Meltdown || s.scenario == .stage4ProcAlt || s.scenario == .stage3CPURunaway {
                s.empEpoch = now
                s.altBreachPulseEpoch = now
            } else if s.scenario == .stage2Spike {
                s.altFlickerEpoch = now
            }
        }
        if let host, !state.options.reduceMotion, !state.options.increaseContrast, state.ice != .seal, state.crtEnabled {
            let impact = CRTMath.transition(.impact)
            host.playCRTTransition(impact)
            previewCRTTransition = impact
        }
        if state.ice != .seal {
            switch state.scenario {
            case .stage4Meltdown, .stage4ProcAlt: CyberSoundPlayer.shared.play(.blackwallDrop)
            case .stage3CPURunaway: CyberSoundPlayer.shared.play(.warning)
            default: CyberSoundPlayer.shared.play(.spikeTick)
            }
        }
    }

    /// Transitions into live cooldown afterglow (`1.4 s` die heat fade + `1.5 s` Alt upward dissolve on GPU).
    func triggerCooldown() {
        let now = GPUMotionClock.now()
        let cooledMetrics: [MetricID]
        switch state.scenario {
        case .stage4Meltdown, .stage4ProcAlt: cooledMetrics = [.cpu, .gpu, .memory, .disk]
        case .stage3CPURunaway: cooledMetrics = [.cpu]
        case .deviceCPU, .deviceGPU, .deviceMEM, .deviceDISK, .deviceNET, .devicePWR:
            cooledMetrics = [state.scenario.primaryMetric]
        default: cooledMetrics = [.cpu, .gpu]
        }
        update { s in
            s.coolingToCalm = true
            s.spikeEpoch = nil
            s.empEpoch = nil
            s.altFlickerEpoch = nil
            s.altBreachPulseEpoch = nil
            s.dieCooldowns = Dictionary(uniqueKeysWithValues: cooledMetrics.map { ($0, now) })
            s.altDissolveEpoch = now
        }
    }

    func buildScene() async -> RenderScene? {
        await host?.engine.buildScene()
    }

    func retireSurface() {
        autoCycleTask?.cancel()
        autoCycleTask = nil
        previewPumpTask?.cancel()
        previewPumpTask = nil
        parallaxTracker?.detach()
        parallaxTracker = nil
        if let host {
            self.host = nil
            host.retire()
        }
        rootSignal = nil
        streams = nil
        cachedScene = nil
        previewCRTTransition = nil
        previewSpatialTransitions = []
        previewCameras = [:]
        lastGhostKey = nil
    }

    private func installParallax(on host: SwiftalHostView) {
        parallaxTracker?.detach()
        parallaxTracker = PanelParallaxTracker(view: host) { [weak self] point in
            Task { @MainActor [weak self] in self?.applyParallax(point) }
        }
    }

    private func applyParallax(_ point: CGPoint?) {
        guard let host, !state.scenario.isHUD else { return }
        let offset: SIMD2<Float> = (point != nil && !state.options.reduceMotion)
            ? PanelSpatial.parallaxOffset(pointer: point!, in: preferredSize)
            : .zero
        var cams: [String: Camera3D] = [:]
        for id in PanelSpatial.parallaxViewports {
            guard let cam = host.camera(forViewport: id) else { continue }
            let moved = cam.withParallax(offset)
            host.setCamera3D(moved, forViewport: id)
            cams[id] = moved
        }
        let ghostBase = host.camera(forViewport: AltOverloadGhostView.viewportID)
            ?? PanelSpatial.panelCamera(cachedViewport)
        let movedGhost = ghostBase.withParallax(offset * AltOverloadGhostView.parallaxScale)
        host.setCamera3D(movedGhost, forViewport: AltOverloadGhostView.viewportID)
        cams[AltOverloadGhostView.viewportID] = movedGhost
        previewCameras = cams
    }

    private struct Built {
        let view: AnySwiftalView
        let size: CGSize
        let effect: CRTScreenEffect
        let ghostBudget: AltGhostBudget
        let ghostKey: String?
        let isHUD: Bool
    }

    private func applyEffects(for built: Built, on host: SwiftalHostView) {
        host.setScreenEffect(built.effect)
        host.animationSuspended = state.options.reduceMotion || state.options.lowPower
        host.frameRatePolicy = (state.options.reduceMotion || state.options.lowPower)
            ? .onDemand
            : .capped(built.isHUD ? Int(Motion.loopFPS) : Int(Motion.openPanelFPS))
        if !built.isHUD, built.ghostBudget.isMounted, built.ghostKey != lastGhostKey {
            lastGhostKey = built.ghostKey
            let sz = Size2D(width: Float(built.size.width), height: Float(built.size.height))
            if let move = AltOverloadGhostView.panelTransition(for: built.ghostBudget, size: sz,
                                                               startTime: GPUMotionClock.now()) {
                previewSpatialTransitions.removeAll { $0.id == move.id }
                previewSpatialTransitions.append(move)
                Task { @MainActor [weak host] in
                    await host?.engine.waitUntilIdle()
                    host?.playSpatialTransition(move)
                }
            }
        } else if !built.ghostBudget.isMounted {
            lastGhostKey = nil
        }
    }

    private func buildContent(for s: LoadVFXPreviewState) -> Built {
        let now = GPUMotionClock.now()
        if s.scenario.isHUD {
            let style: OverlayStyle = s.scenario == .hudXRayStage4 ? .xray : .strip
            var screen = (try? PanelFixtures.cyberpsychosisScreen()) ?? ScreenSnapshot()
            screen.iceShield = s.ice
            screen.crtEffectEnabled = s.crtEnabled
            screen.overlayOptions.style = style
            let pres = OverlayPresentation(screen: screen, agentActiveRecently: true, options: s.options)
            let hudState = SwiftalOverlayState(presentation: pres, theme: Theme(options: s.options), language: s.language)
            let hudSize = CGSize(width: CGFloat(hudState.viewport.width), height: CGFloat(hudState.viewport.height))
            let tear = style == .xray ? DeckHost.schematicTearRect(viewport: hudSize) : .zero
            var fx: CRTScreenEffect = s.crtEnabled
                ? .overlay(options: s.options, launching: false, overdrive: true,
                           strain: pres.strain, tearRect: tear, ice: s.ice,
                           overload: hudState.overloadVFX.cascade)
                : .off
            if style == .xray && fx.furyVignette > 0.45 { fx.furyVignette = 0.45 }
            return Built(view: AnySwiftalView(SwiftalOverlayHUDView(state: hudState)),
                         size: hudSize, effect: fx, ghostBudget: .none, ghostKey: nil, isHUD: true)
        }

        let (screen, dynamics, stratum, update) = makePanelScenario(s, now: now)
        currentCPUUsage = Float(screen.sample?.cpu.usagePercent ?? 20)
        currentGPUUsage = Float(screen.sample?.gpu?.usagePercent ?? 15)
        let data = PanelData(screen)
        let size = CGSize(width: s.width, height: s.height)
        if streams == nil { streams = SwiftalPanelChartStreams(screen) } else if s.liveLoadLevel == nil {
            streams?.update(screen)
        } else {
            streams?.cpu.push(currentCPUUsage)
            streams?.gpu.push(currentGPUUsage)
        }
        var panelState = SwiftalPanelState(data: data, theme: Theme(options: s.options), size: size,
                                           selectedMetric: s.scenario.primaryMetric, stratum: stratum,
                                           standalone: true, language: s.language)
        panelState.overloadDynamics = dynamics
        panelState.softwareUpdate = update
        panelState.transitions.empEpoch = s.empEpoch
        let view = AnySwiftalView(SwiftalMainPanelView(state: panelState, streams: streams ?? SwiftalPanelChartStreams(screen)))
        let tear = s.scenario == .stage4ProcAlt ? .zero : SIMD4<Float>(0.33, 0.16, 0.67, 0.41)
        let fx: CRTScreenEffect = s.crtEnabled
            ? .panel(options: s.options, launching: false,
                     overdrive: data.strain.tier == .cyberpsychosis,
                     strain: data.strain, tearRect: tear, ice: s.ice,
                     overload: panelState.overloadVFX.cascade)
            : .off
        let budget = panelState.altGhostBudget
        let key = "\(s.scenario.rawValue)|\(s.ice.rawValue)|\(budget.mode)|\(s.altFlickerEpoch ?? -1)|\(s.altBreachPulseEpoch ?? -1)|\(s.altDissolveEpoch ?? -1)"
        return Built(view: view, size: size, effect: fx, ghostBudget: budget, ghostKey: key, isHUD: false)
    }

    private func makeLiveLoadScreen(level: Double, ice: ICEShieldLevel, crt: Bool) -> ScreenSnapshot {
        var screen = (try? PanelFixtures.screen(formFactor: .macMini)) ?? ScreenSnapshot()
        screen.iceShield = ice
        screen.crtEffectEnabled = crt
        let cpu = 12 + level * 86
        let gpu = 8 + level * 88
        screen.sample?.cpu.usagePercent = cpu
        screen.sample?.cpu.pCorePercent = min(100, cpu * 1.04)
        screen.sample?.cpu.eCorePercent = min(100, cpu * 0.88)
        screen.sample?.gpu?.usagePercent = gpu
        screen.sample?.sensors?.cpuTempCelsius = 44 + level * 58
        screen.sample?.sensors?.gpuTempCelsius = 40 + level * 55
        if screen.sample?.sensors?.fans.isEmpty == false {
            screen.sample?.sensors?.fans[0].rpm = Double(Int(1200 + level * 3900))
        }
        screen.sample?.sensors?.systemWatts = 14 + level * 80
        screen.sample?.sensors?.cpuWatts = 5 + level * 42
        screen.sample?.sensors?.gpuWatts = 4 + level * 30
        if level >= 0.85 {
            screen.sample?.thermalState = "critical"
            screen.sample?.memory.pressure = "critical"
            screen.sample?.disk?.availableBytes = 3 * 1024 * 1024 * 1024
            screen.sample?.disk?.writeBytesPerSecond = 2_400_000_000
        } else if level >= 0.65 {
            screen.sample?.thermalState = "serious"
            screen.sample?.memory.pressure = "warning"
            screen.sample?.disk?.writeBytesPerSecond = 820_000_000
        } else {
            screen.sample?.thermalState = "nominal"
            screen.sample?.memory.pressure = "normal"
        }
        if let total = screen.sample?.memory.totalBytes {
            screen.sample?.memory.usedBytes = UInt64(Double(total) * (0.35 + level * 0.60))
        }
        return screen
    }

    private func makePanelScenario(_ s: LoadVFXPreviewState, now: Double) -> (
        ScreenSnapshot, OverloadDynamicsSnapshot, PanelStratum, UpdateNotice?
    ) {
        if let level = s.liveLoadLevel {
            let screen = makeLiveLoadScreen(level: level, ice: s.ice, crt: s.crtEnabled)
            let stratum: PanelStratum = s.scenario == .stage4ProcAlt ? .processes : .system
            return (screen, liveDynamicsSnapshot, stratum, nil)
        }
        if s.coolingToCalm {
            var calm = (try? PanelFixtures.screen(formFactor: .macBookPro)) ?? ScreenSnapshot()
            calm.iceShield = s.ice
            calm.crtEffectEnabled = s.crtEnabled
            let dyn = OverloadDynamicsSnapshot(
                faults: [:], cascade: OverloadCascade(faults: [:], effectiveStage: 0), effectiveStage: 0,
                spike: nil, dieCooldowns: s.dieCooldowns, gridCooldownEpoch: s.altDissolveEpoch,
                altDissolveEpoch: s.altDissolveEpoch, altFlickerEpoch: nil, altBreachPulseEpoch: nil,
                lowBatteryFault: false, highPowerFault: false, lowDiskSpaceFault: false,
                memoryCompressionRatio: 0, swapActive: false)
            return (calm, dyn, s.scenario == .stage4ProcAlt ? .processes : .system, nil)
        }

        switch s.scenario {
        case .stage0Calm:
            var screen = (try? PanelFixtures.screen(formFactor: .macBookPro)) ?? ScreenSnapshot()
            screen.iceShield = s.ice
            screen.crtEffectEnabled = s.crtEnabled
            return (screen, .calm, .system, nil)

        case .stage2Spike:
            var screen = (try? PanelFixtures.screen(formFactor: .macBookPro)) ?? ScreenSnapshot()
            screen.iceShield = s.ice
            screen.crtEffectEnabled = s.crtEnabled
            screen.sample?.cpu.usagePercent = 91
            screen.sample?.gpu?.usagePercent = 89
            let spike = OverloadSpikeEvent(device: .cpu, epoch: s.spikeEpoch ?? now, duration: 0.45,
                                           triggersImpact: false, triggersAltFlicker: true, triggersAltBreachPulse: false)
            let dyn = OverloadDynamicsSnapshot(
                faults: [.cpu: .warning, .gpu: .warning],
                cascade: OverloadCascade(faults: [.cpu: .warning, .gpu: .warning], effectiveStage: 2),
                effectiveStage: 2, spike: spike, dieCooldowns: [:], gridCooldownEpoch: nil,
                altDissolveEpoch: nil, altFlickerEpoch: s.altFlickerEpoch ?? now, altBreachPulseEpoch: nil,
                lowBatteryFault: false, highPowerFault: false, lowDiskSpaceFault: false,
                memoryCompressionRatio: 0.3, swapActive: false)
            return (screen, dyn, .system, nil)

        case .stage3CPURunaway:
            var screen = (try? PanelFixtures.screen(formFactor: .macStudio)) ?? ScreenSnapshot()
            screen.iceShield = s.ice
            screen.crtEffectEnabled = s.crtEnabled
            screen.sample?.battery = nil
            screen.sample?.sensors?.systemWatts = 48
            screen.sample?.cpu.usagePercent = 100
            screen.sample?.cpu.pCorePercent = 100
            screen.sample?.cpu.eCorePercent = 96
            screen.sample?.sensors?.cpuTempCelsius = 101.4
            screen.sample?.thermalState = "critical"
            screen.sample?.gpu = nil
            if let total = screen.sample?.memory.totalBytes {
                screen.sample?.memory.usedBytes = UInt64(Double(total) * 0.92)
            }
            let spike = s.spikeEpoch.map {
                OverloadSpikeEvent(device: .cpu, epoch: $0, duration: 0.45,
                                   triggersImpact: true, triggersAltFlicker: false, triggersAltBreachPulse: false)
            }
            let dyn = OverloadDynamicsSnapshot(
                faults: [.cpu: .critical],
                cascade: OverloadCascade(faults: [.cpu: .critical], effectiveStage: 3),
                effectiveStage: 3, spike: spike, dieCooldowns: [:], gridCooldownEpoch: nil,
                altDissolveEpoch: nil, altFlickerEpoch: nil, altBreachPulseEpoch: nil,
                lowBatteryFault: false, highPowerFault: false, lowDiskSpaceFault: false,
                memoryCompressionRatio: 0.25, swapActive: false)
            return (screen, dyn, .system, nil)

        case .stage4Meltdown, .stage4ProcAlt, .updateExclusion:
            var screen = (try? PanelFixtures.cyberpsychosisScreen()) ?? ScreenSnapshot()
            screen.iceShield = s.ice
            screen.crtEffectEnabled = s.crtEnabled
            let faults: [MetricID: ComponentFault] = [.cpu: .critical, .gpu: .warning, .memory: .critical, .disk: .critical]
            let spike = s.spikeEpoch.map {
                OverloadSpikeEvent(device: .cpu, epoch: $0, duration: 0.45,
                                   triggersImpact: true, triggersAltFlicker: false, triggersAltBreachPulse: true)
            }
            let dyn = OverloadDynamicsSnapshot(
                faults: faults, cascade: OverloadCascade(faults: faults, effectiveStage: 4),
                effectiveStage: 4, spike: spike, dieCooldowns: [:], gridCooldownEpoch: nil,
                altDissolveEpoch: nil, altFlickerEpoch: nil, altBreachPulseEpoch: s.altBreachPulseEpoch,
                lowBatteryFault: false, highPowerFault: false, lowDiskSpaceFault: true,
                memoryCompressionRatio: 0.72, swapActive: true)
            let stratum: PanelStratum = s.scenario == .stage4ProcAlt ? .processes : .system
            let update: UpdateNotice? = s.scenario == .updateExclusion
                ? UpdateNotice(phase: .ready, release: nil, verifiedAt: now - 15) : nil
            return (screen, dyn, stratum, update)

        case .deviceCPU, .deviceGPU, .deviceMEM, .deviceDISK, .deviceNET, .devicePWR:
            var screen = (try? PanelFixtures.screen(formFactor: .macBookPro)) ?? ScreenSnapshot()
            screen.iceShield = s.ice
            screen.crtEffectEnabled = s.crtEnabled
            let metric = s.scenario.primaryMetric
            switch metric {
            case .cpu:
                screen.sample?.cpu.usagePercent = 98
                screen.sample?.thermalState = "critical"
                screen.sample?.sensors?.cpuTempCelsius = 99
            case .gpu:
                screen.sample?.gpu?.usagePercent = 98
                screen.sample?.sensors?.gpuTempCelsius = 95
            case .memory:
                screen.sample?.memory.pressure = "critical"
                screen.sample?.memory.swapUsedBytes = 3 * 1024 * 1024 * 1024
                if let total = screen.sample?.memory.totalBytes {
                    screen.sample?.memory.usedBytes = UInt64(Double(total) * 0.94)
                }
            case .disk:
                screen.sample?.disk?.availableBytes = 3 * 1024 * 1024 * 1024
                screen.sample?.disk?.writeBytesPerSecond = 3_200_000_000
            case .network:
                screen.sample?.network.receivedBytesPerSecond = 960_000_000
            case .battery:
                screen.sample?.battery = Snapshot.Battery(percent: 6, isCharging: false, powerSource: "Battery Power")
            }
            let faults: [MetricID: ComponentFault] = [metric: .critical]
            let spike = s.spikeEpoch.map {
                OverloadSpikeEvent(device: metric, epoch: $0, duration: 0.45,
                                   triggersImpact: false, triggersAltFlicker: false, triggersAltBreachPulse: false)
            }
            let dyn = OverloadDynamicsSnapshot(
                faults: faults, cascade: OverloadCascade(faults: faults, effectiveStage: 2),
                effectiveStage: 2, spike: spike, dieCooldowns: [:], gridCooldownEpoch: nil,
                altDissolveEpoch: nil, altFlickerEpoch: nil, altBreachPulseEpoch: nil,
                lowBatteryFault: metric == .battery, highPowerFault: false,
                lowDiskSpaceFault: metric == .disk, memoryCompressionRatio: metric == .memory ? 0.8 : 0.2,
                swapActive: metric == .memory)
            return (screen, dyn, .system, nil)

        case .hudXRayStage4, .hudMinimalStage4:
            return (ScreenSnapshot(), .calm, .system, nil)
        }
    }
}
