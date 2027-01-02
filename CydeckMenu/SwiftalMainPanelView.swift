import Foundation
import CydeckCore
import Swiftal

/// Causal Z-strata of the Main Panel. Depth is drill-down: the machine (`Z0 SYS`), the processes loading it
/// (`Z1 PROC`), and the agents that spawned them (`Z2 AGT`). DEM has no strata.
/// Only the active stratum receives focus, accessibility or wheel events.
enum PanelStratum: String, CaseIterable, Sendable, Codable {
    case system, processes, agents

    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    /// Fixed compact rail tag (fits 320 pt in every language; the localized title goes to accessibility).
    var tag: String {
        switch self {
        case .system: "SYS"
        case .processes: "PROC"
        case .agents: "AGT"
        }
    }
    var depth: String { "Z\(index)" }
    var title: String { L10n.text("stratum." + rawValue) }
    var shortcut: String { "⌘\(index + 1)" }
    var focusID: String { "stratum." + rawValue }
    /// Scroll region of this stratum's local `ScrollView`; Swiftal keeps one offset per region.
    var scrollRegion: String { "stratum." + rawValue + ".scroll" }

    /// One level up the causal chain (`Z2 → Z1 → Z0`).
    var parent: PanelStratum? {
        switch self {
        case .system: nil
        case .processes: .system
        case .agents: .processes
        }
    }

    /// `⌃Tab` / `⌃⇧Tab` cycling `SYS ↔ PROC ↔ AGT`.
    func cycled(_ delta: Int) -> PanelStratum {
        let all = Self.allCases
        return all[((index + delta) % all.count + all.count) % all.count]
    }

    /// Focus-ID prefixes owned by this stratum's body (the header rail and footer belong to none).
    var focusPrefixes: [String] {
        switch self {
        case .system: ["metric.", "implant.", "panel.mode.", "glance.", "inspector."]
        case .processes: ["process.", "orphan."]
        case .agents: ["agent.", "client.", "call."]
        }
    }
}

/// One step of the causal drill-down, restored by `⌘[`.
struct PanelCrumb: Equatable, Sendable {
    var stratum: PanelStratum
    var selectedMetric: MetricID
    var process: SwiftalProcessPanelState
    var focusID: String?
}

extension PanelWarning {
    /// `L4`: the Z0 metric slot this hardware warning belongs to (the `Z0 SYS` rail auto-selects it).
    var metric: MetricID {
        switch self {
        case .thermal: .cpu
        case .memory: .memory
        case .disk: .disk
        }
    }
}

extension MetricID {
    /// Per-process data behind a slot, if any. GPU, network and power have none, so they never offer a culprit jump.
    var originMetric: OriginMetric? {
        switch self {
        case .cpu: .cpu
        case .memory: .memory
        case .disk: .disk
        case .gpu, .network, .battery: nil
        }
    }
}

struct SwiftalProcessPanelState: Equatable, Sendable {
    var tab = ProcessTab.scan
    var metric = OriginMetric.cpu
    var alerts = false
    var thresholds: [OriginMetric: Double] = [:]
    var closedPanel = false
    var filter = "all"
    var expanded: Set<String> = ["agents", "unknown"]
    var selected: String?
    var requesting = false
    var alertMessage: String?
    var offerSettings = false
    /// Typed gone identity distinguishing a validated `(pid, startToken)` failure from a vanished live row identity.
    enum GoneTarget: Equatable, Sendable {
        case token(pid: Int32, startToken: String?)
        case row(String)

        func matches(_ node: ProcessTree.Node) -> Bool {
            switch self {
            case .token(let pid, let token):
                return node.pid == pid && token != nil && node.startToken == token
            case .row(let id):
                return node.identity == id
            }
        }
    }

    /// Keyed lead-screw scrub transaction bound to a unique per-capture `gestureID` so stale or overlapping captures never leak.
    struct ScrubTransaction: Equatable, Sendable {
        let metric: OriginMetric
        let origin: Double
        let gestureID: UInt64
    }

    /// Page of a list that is longer than its place on a DEM screen.
    var page = 0
    /// Drilled-down expandable group ID in DEM 240 pt `PROC` cartridge mode (`nil` = top-level origin groups).
    var drilledGroupID: String? = nil
    /// Distinct gone identity retained when an explicit DEM trace fails token validation or vanishes (`nil` = active).
    var goneTarget: GoneTarget? = nil
    /// Active `ALERT` lead-screw scrub transaction keyed by `(metric, gestureID)` (`nil` when idle).
    var scrubTransaction: ScrubTransaction? = nil
    /// Monotonic counter issuing unique per-capture `gestureID`s and bumped on teardown/abort.
    var scrubGeneration: UInt64 = 0

    var threshold: Double { ThresholdStepper.clamp(thresholds[metric] ?? metric.defaultThreshold, metric) }

    mutating func reveal(_ pid: Int32, token: String?, in tree: ProcessTree?) {
        tab = .trace
        selected = nil
        guard let tree, let token, token == tree.nodes[pid]?.startToken,
              let path = ProcessTreeRows.reveal(pid, in: tree, metric: metric) else { return }
        filter = "all"
        expanded.formUnion(path.expand)
        selected = path.select
    }
}

/// Interpolated values for the panel screen transitions. `.settled` renders exactly the static
/// layout, so fixtures, snapshots and tests that never animate stay pixel-stable.
/// `PanelHost` drives every channel from one short-lived interpolation task. Hardware warnings have no banner
/// transition: they live on the `Z0 SYS` rail badge and the inspector cause line (0 pt layout shift).
struct SwiftalPanelTransitions: Equatable, Sendable, Codable {
    /// 3. Slot selection crossfade `0...1` with a traveling energy dot along the selected leader.
    var selectionPulse: Float = 1
    var previousMetric: MetricID?
    var previousImplant: ImplantSlotID?
    /// Natural INTERNAL (`x`) and IMPLANTS (`y`) inspector heights while `implantBlend` moves (0 pt jump).
    var inspectorHeights: SIMD2<Float>?
    /// 4. Shared `metric.inspector` border morph from `inspectorColor` and a `+6 pt → 0` content settle.
    var inspectorTransition: Float = 1
    var inspectorColor: ColorRGBA?
    /// 5. Damped bar fills (`nil` entries use the live reading) and the smoothed PSY level `0...7`.
    var smoothedFractions: [MetricID: Float] = [:]
    var smoothedStrain: Float?
    /// 6. Sliding process tab chip position `0...2` (`nil` = resting on the selected tab) and content reveal.
    var processTabPosition: Float?
    var processTabReveal: Float = 1
    /// 7. TRACE disclosure / inspector reveal. Rows whose parent is `traceRevealParent` fade in.
    var traceReveal: Float = 1
    var traceRevealParent: String?
    /// 8. ORPHAN danger card slide-in.
    var orphanReveal: Float = 1
    /// 9. GitHub star ink morph from `starFromColor` plus a one-shot GPU neon sweep.
    var starBlend: Float = 1
    var starFromColor: ColorRGBA?
    var starFlashEpoch: Double?
    /// Direction 3: decorative tag-only decode on tier entry (`0...1`, never numeric readouts).
    var tierScramble: Float = 1
    /// Direction 3: one-shot GPU EMP shockwave start on the shared `GPUMotionClock`.
    var empEpoch: Double?
    /// Sandevistan hue trail `0...0.85` while a mode, tab or morph transition is moving.
    var sandevistan: Float = 0
    /// 12. Causal Z-strata: the incoming stratum rises from `z = -22`
    /// as this goes `0 → 1`. `stratumFrom` is the rail pill's start index while it glides (`nil` = no glide).
    var stratumReveal: Float = 1
    var stratumFrom: Float?
    var updateFrom: UpdatePose?
    var updateScroll: Float = 0

    static let settled = Self()

    var isSettled: Bool { self == Self.settled }

    /// True when only GPU-expiring one-shots remain (no CPU interpolation needed).
    var isInterpolationSettled: Bool {
        var copy = self
        copy.starFlashEpoch = nil
        copy.empEpoch = nil
        return copy == Self.settled
    }
}

struct SwiftalPanelState: Equatable, Sendable {
    var data: PanelData
    var theme = Theme()
    var size: CGSize
    var selectedMetric: MetricID = .cpu
    var anatomyMode: AnatomyMode = .internal
    var selectedImplant: ImplantSlotID = .dock
    var implantBlend: Float = 0
    var resultEpochs: [AgentTarget: Double] = [:]
    var fanRotors: [GPURotor] = []
    /// Wheels of the DEM board.
    var trains = HistoryTrains()
    /// Looks of the DEM board that still fade out, the last one first.
    var looks: [HistoryLook] = []
    var figures = HistoryFigures()
    /// Local time of the DEM clock (`HistoryClock.minute`). A state without a host shows 10:08.
    var minute = 608
    /// Active B2 process bay unfolded below the DEM board (nil when stowed).
    var historyBay: HistoryBayState? = nil
    /// The open DEM screen under the board (nil when stowed).
    var historyPlinth: HistoryPlinthState? = nil
    /// The screen was open before another window covered the panel.
    var plinthStood = false
    /// The machine builds up or folds (nil at rest).
    var assembly: HistoryAssembly? = nil
    var stratum: PanelStratum = .system
    /// A causal drill-down breadcrumb exists (`‹` / `⌘[` steps back).
    var canGoBack = false
    var processState = SwiftalProcessPanelState()
    var focusedID: String?
    var bootEpoch: Double?
    var pinnedBoot: Double?
    var pinnedPhase: Double?
    var standalone = false
    var bezelless = false
    var hideSharedElements = false
    var softwareUpdate: UpdateNotice?
    var gitHubStarState: GitHubStarState = .idle
    var transitions = SwiftalPanelTransitions.settled
    var collaborationCues = CollaborationCueBatch.empty
    /// What agents ask for. The host fills it for CYDECK only.
    var requests = AgentRequests()
    /// `UpdateRelief.openHands` is loaded, so that the first request does not wait for it. Not a part of `==`: it changes
    /// nothing on screen before a request is carried, and that changes `requests`.
    var handsReady = false
    /// Hybrid overload dynamics snapshot (6-device faults, single runaway stage, spike & cooldown afterglows).
    var overloadDynamics: OverloadDynamicsSnapshot? = nil
    /// Explicit clock override for deterministic unit tests inspecting time-bounded ghost states.
    var overloadClock: Double? = nil
    // Swiftal resolves bodies on its own queue, outside the caller's task-local scope.
    var language = L10n.language

    var showsRecentCalls: Bool { isHistoryScreen ? historyPlinth?.screen == .agents : stratum == .agents }

    var anatomyLayout: MacAnatomyLayout { MacAnatomyLayout(data.screen.hardware.formFactor) }
    var hasAnatomy: Bool { !isHistoryScreen && !cutawayHidden && data.screen.sample != nil }
    var altUpdate: UpdateNotice? { data.screen.panelAppearance.usesAltUpdates ? softwareUpdate : nil }
    var demUpdate: UpdateNotice? { data.screen.panelAppearance.usesMechanicalUpdates ? softwareUpdate : nil }
    var holdsUpdate: Bool { animated && altUpdate?.holdsScreen(theme.options) == true }

    var hasRoundedFrame: Bool { standalone || bezelless }

    var contentWidth: Float { Float(size.width - 2 * S.panelInset) }
    /// Unbounded loops and fan rotation: only in the active Low-Load tier.
    var animated: Bool { theme.options.loops && pinnedPhase == nil }
    /// The hardware cutaway is off screen (`Z1 PROC` or `Z2 AGT`): the load moves onto the rail readout pulse and
    /// the `z = -36` grid heat. DEM has no strata, so `B1` always shows.
    var cutawayHidden: Bool { stratum != .system && !isHistoryScreen }
    /// Multi-device + single-runaway hybrid overload × ICE Shield × accessibility.
    var overloadVFX: OverloadVFX {
        let cascade = overloadDynamics?.cascade ?? OverloadCascade(data.strain)
        return OverloadVFX(cascade, ice: data.screen.iceShield, options: theme.options)
    }
    /// True when any software update artwork/intake owns or occupies the panel (hard exclusion for Alt overload ghost).
    var isUpdateVisualActive: Bool {
        guard let notice = altUpdate else { return false }
        return notice.isGathering || notice.artworkPhase != nil || notice.ownsInput
    }
    /// Resolved Alt Cunningham overload ghost budget (`z = -18`, strictly excluded during software updates).
    var altGhostBudget: AltGhostBudget {
        guard !isHistoryScreen else { return .none }
        let now = overloadClock ?? GPUMotionClock.now()
        let stage = overloadVFX.stage
        return AltGhostBudget.resolve(
            stage: stage,
            ice: data.screen.iceShield,
            options: theme.options,
            lowPower: theme.options.lowPower,
            updateActive: isUpdateVisualActive,
            spikeFlickerActive: overloadDynamics?.isAltFlickerActive(at: now) ?? false,
            breachPulseActive: overloadDynamics?.isAltBreachPulseActive(at: now) ?? false,
            dissolving: overloadDynamics?.isAltDissolving(at: now) ?? false)
    }
    /// Static `z = -36` grid heat `0...1`: only while the cutaway is hidden (on `Z0` the dies carry the heat).
    var gridHeat: Float { cutawayHidden ? OverloadVFX.gridHeat(stage: overloadVFX.stage, load: data.deckLoad) : 0 }
    var readings: CutawayReadings {
        // The overlay's static fallback derives a blade step from revision. Panel fans
        // always have RPM rotors, so history writes must not change the cutaway.
        var screen = data.screen
        screen.revision = 0
        return CutawayReadings(screen, strain: data.strain, options: theme.options, metrics: data.metrics)
    }

    // A revision that only changes chart history or volatile collaboration timestamps/impulses skips view rebuilds.
    static func == (lhs: Self, rhs: Self) -> Bool {
        let a = lhs.data, b = rhs.data
        let callsMatch = (!lhs.showsRecentCalls && !rhs.showsRecentCalls) || a.screen.recentCalls == b.screen.recentCalls
        // Live animated cues drive host-owned GPU opacity layers directly (`PanelHost.playSpatialTransition`) and
        // never enter root equality; only explicit snapshot-pinned cues affect equality.
        let pinnedCuesMatch = (!lhs.collaborationCues.hasPinnedCues && !rhs.collaborationCues.hasPinnedCues)
            || (lhs.collaborationCues.railCue == rhs.collaborationCues.railCue
                && lhs.collaborationCues.rowCues == rhs.collaborationCues.rowCues
                && lhs.collaborationCues.peerCues == rhs.collaborationCues.peerCues)
        let showsStaticLast = (CollaborationPresentation.usesStatic(lhs.theme.options)
            && (lhs.isHistoryScreen || lhs.stratum == .agents))
            || (CollaborationPresentation.usesStatic(rhs.theme.options)
                && (rhs.isHistoryScreen || rhs.stratum == .agents))
        let lastExchangeMatch = !showsStaticLast || lhs.collaborationCues.lastExchange == rhs.collaborationCues.lastExchange
        return lhs.resultEpochs == rhs.resultEpochs && lhs.pinnedBoot == rhs.pinnedBoot
            && a.screen.registrations == b.screen.registrations
            && a.screen.agentLayoutEntries == b.screen.agentLayoutEntries
            && a.screen.collaboration.layout == b.screen.collaboration.layout
            && pinnedCuesMatch && lastExchangeMatch && lhs.requests == rhs.requests
            && callsMatch && a.screen.recordingError == b.screen.recordingError
            && a.screen.menuBarOptions == b.screen.menuBarOptions && a.screen.overlayOptions == b.screen.overlayOptions
            && a.screen.panelAppearance == b.screen.panelAppearance
            && a.screen.soundEnabled == b.screen.soundEnabled
            && a.screen.crtEffectEnabled == b.screen.crtEffectEnabled
            && a.screen.debugZoneLabelsEnabled == b.screen.debugZoneLabelsEnabled
            && a.screen.iceShield == b.screen.iceShield && a.metrics == b.metrics
            && lhs.theme == rhs.theme && lhs.size == rhs.size
            && lhs.selectedMetric == rhs.selectedMetric && lhs.anatomyMode == rhs.anatomyMode
            && lhs.selectedImplant == rhs.selectedImplant && lhs.implantBlend == rhs.implantBlend
            && lhs.fanRotors == rhs.fanRotors && lhs.trains == rhs.trains && lhs.looks == rhs.looks && lhs.figures == rhs.figures && lhs.minute == rhs.minute
            && lhs.historyBay == rhs.historyBay && lhs.historyPlinth == rhs.historyPlinth && lhs.assembly == rhs.assembly && a.screen.zoneProcesses == b.screen.zoneProcesses
            && lhs.stratum == rhs.stratum && lhs.canGoBack == rhs.canGoBack && lhs.processState == rhs.processState
            && lhs.focusedID == rhs.focusedID && lhs.bootEpoch == rhs.bootEpoch && lhs.pinnedPhase == rhs.pinnedPhase
            && lhs.standalone == rhs.standalone && lhs.bezelless == rhs.bezelless
            && lhs.softwareUpdate == rhs.softwareUpdate
            && lhs.hideSharedElements == rhs.hideSharedElements && lhs.gitHubStarState == rhs.gitHubStarState
            && lhs.transitions == rhs.transitions && lhs.language == rhs.language && a.screen.hardware == b.screen.hardware
            && a.warnings == b.warnings
            && a.screen.topProcesses == b.screen.topProcesses && a.screen.terminations == b.screen.terminations
            && a.screen.tree?.observedAt == b.screen.tree?.observedAt
            && a.screen.orphans?.observedAt == b.screen.orphans?.observedAt
            && a.screen.orphans?.processes == b.screen.orphans?.processes
            && a.screen.externalDevices == b.screen.externalDevices
            && a.strain == b.strain && lhs.readings == rhs.readings
            && a.hardwareContext(lhs.selectedMetric) == b.hardwareContext(rhs.selectedMetric)
            && a.inspectorLines(lhs.selectedMetric) == b.inspectorLines(rhs.selectedMetric)
    }

    func effect(_ kind: GPUProceduralEffect, period: Double, pitch: Float = 0, stroke: Float = 0) -> GPUEffectDescriptor {
        GPUEffectDescriptor(kind: kind, parameters: SIMD4(pitch, stroke, 0, 0),
                            speed: animated ? Float(1 / period) : 0, phase: Float(pinnedPhase ?? 0))
    }
}

struct SwiftalPanelActions: Sendable {
    var onSelectMetric: @Sendable (MetricID) -> Void = { _ in }
    var onSelectAnatomyMode: @Sendable (AnatomyMode) -> Void = { _ in }
    var onSelectImplant: @Sendable (ImplantSlotID) -> Void = { _ in }
    var perform: @Sendable (AppModel.Action, AgentTarget) -> Void = { _, _ in }
    var confirm: @Sendable (AgentTarget) -> Void = { _ in }
    var refreshRegistrations: @Sendable () -> Void = {}
    var setOverlayOptions: @Sendable (OverlayHUDOptions) -> Void = { _ in }
    var onUpdate: @Sendable (UpdateNotice) -> Void = { _ in }
    var onDismissUpdate: @Sendable () -> Void = {}
    var onStarGitHub: @Sendable () -> Void = {}
    var onClose: (@Sendable () -> Void)? = nil
    var onQuit: @Sendable () -> Void = {}
    var onProcessChange: @Sendable (SwiftalProcessPanelState) -> Void = { _ in }
    var onTerminateOrphan: @Sendable (OrphanReport.Row) -> Void = { _ in }
    /// Toggles the CYDECK CRT shader (`panel.crt`).
    var onToggleCRT: @Sendable () -> Void = {}
    /// `⚙` / `⌘,`: opens the settings window.
    var onOpenSettings: @Sendable () -> Void = {}
    /// Z-depth rail (`⌘1`–`⌘3`). The `Z0 SYS` segment also selects the most severe faulted slot (`L4`).
    var onSelectStratum: @Sendable (PanelStratum) -> Void = { _ in }
    /// `‹` / `⌘[`: one step back along the causal breadcrumb.
    var onBack: @Sendable () -> Void = {}
    /// `L1` and the SCAN glance: drill into `Z1/TRACE` at a pid (`metric` re-sorts the tree first).
    var onTraceProcess: @Sendable (Int32, String?, OriginMetric?) -> Void = { _, _, _ in }
    /// `L2`: TRACE origin → `Z2` agent row.
    var onJumpToAgent: @Sendable (AgentTarget) -> Void = { _ in }
    /// `L3`: agent row → `Z1/TRACE` filtered to its session.
    var onTraceAgent: @Sendable (AgentTarget) -> Void = { _ in }
    /// DEM B2 tile tap: unfolds or folds that tile's per-zone process mechanism bay.
    var onToggleHistoryZone: @Sendable (MetricID) -> Void = { _ in }
    /// DEM process bay retract latch: folds the bay back into its tile.
    var onCloseHistoryBay: @Sendable () -> Void = {}
    /// DEM key under the board: opens its screen, or folds it when it is open.
    var onTogglePlinth: @Sendable (HistoryPlinthScreen) -> Void = { _ in }
    var onClosePlinth: @Sendable () -> Void = {}
    /// DEM `AGENT` 240 pt cartridge row right-click / context menu (`Disconnect` and `Trace`).
    var onShowAgentContextMenu: @Sendable (AgentTarget, Point2D) -> Void = { _, _ in }
}

/// Retain one pair per host. Ring writes notify the renderer independently of the view tree.
final class SwiftalPanelChartStreams: Sendable {
    let cpu = GPURingStream(capacity: AppModel.sparklineLength, maxValue: 100)
    let gpu = GPURingStream(capacity: AppModel.sparklineLength, maxValue: 100)

    init(_ screen: ScreenSnapshot) { update(screen) }

    func update(_ screen: ScreenSnapshot) {
        update(cpu, screen.cpuHistory)
        update(gpu, screen.gpuHistory)
    }

    private func update(_ stream: GPURingStream, _ history: [CPUPoint]) {
        stream.replace(with: history.suffix(AppModel.sparklineLength).lazy.map {
            $0.value.isFinite ? Float(min(100, max(0, $0.value))) : 0
        })
    }
}

struct SwiftalMainPanelView: SwiftalView {
    let state: SwiftalPanelState
    let actions: SwiftalPanelActions
    let streams: SwiftalPanelChartStreams
    let numericStreams: CydeckNumericStreams?
    let processes: SwiftalProcessController
    private let bootTime: Signal<Double>?
    private static let wordmark = "CYDECK"
    static let crtControlID = "panel.crt"
    static let crtFont = FontSpec(family: "Orbitron-Bold", size: 8.5, tracking: 0.4)

    init(state: SwiftalPanelState, actions: SwiftalPanelActions = .init(), streams: SwiftalPanelChartStreams,
         numericStreams: CydeckNumericStreams? = nil,
         processes: SwiftalProcessController? = nil) {
        self.state = state
        self.actions = actions
        self.processes = processes ?? SwiftalProcessController(state.processState, changed: actions.onProcessChange)
        self.streams = streams
        self.numericStreams = numericStreams
        // Only the finite glyph substitutions change text. No recurring animation timer.
        guard !state.isHistoryScreen, state.animated, let epoch = state.bootEpoch else {
            bootTime = nil
            return
        }
        let start = max(0, GPUMotionClock.now() - epoch)
        let deadline = min(Motion.decode, Double(Self.wordmark.count) * Motion.letterDeadline)
        guard start < deadline else {
            bootTime = nil
            return
        }
        let elapsed = Signal(start)
        bootTime = elapsed
        let ticks = Array(stride(from: Motion.glyphInterval, to: deadline, by: Motion.glyphInterval)) + [deadline]
        let now = Proc.nowNs()
        Task { @MainActor [weak elapsed] in
            for tick in ticks where tick > start {
                try? await sleep(untilNs: now + UInt64((tick - start) * 1e9), tolerance: .milliseconds(1))
                guard let elapsed else { return }
                elapsed.update { $0 = max($0, tick) }
            }
        }
    }

    @MainActor func makeHost(context: SwiftalMetalContext) throws -> SwiftalHostView {
        let host = try SwiftalHostView(root: self, clearColor: .clear, context: context)
        host.allowsKeyboardFocus = true
        host.frame.size = state.size
        processes.attach(to: host) { state.data.screen.tree }
        return host
    }

    var body: some SwiftalView {
        L10n.withLocale(state.language.rawValue) { panel }
    }

    private var panel: AnySwiftalView {
        // Resolve the collaboration drawings of the theme once on the shared panel composition path for all branches.
        let collaboration = CollaborationPresentation(
            appearance: state.data.screen.panelAppearance,
            summary: state.data.collaboration,
            cues: state.collaborationCues,
            options: state.theme.options,
            pinnedPhase: state.pinnedPhase
        )
        // Low Power and Reduce Motion stop the board in place, so DEM needs no separate flat panel.
        if state.isHistoryScreen { return historyScreen(collaboration) }
        if state.theme.options.lowPower {
            return AnySwiftalView(SwiftalLowPowerPanelView(state: state, actions: actions,
                                                           collaboration: collaboration,
                                                           numericStreams: numericStreams))
        }
        let size = Size2D(width: Float(state.size.width), height: Float(state.size.height))
        // One perspective window over the whole panel: the grid recedes to `z = -36`, the focal UI stays on
        // `z = 0` (pixel-locked under hover parallax), the Mac cutaway lives in the anatomy stage's own viewport.
        // Type-erased layers keep the generic view type shallow enough for worker-thread stacks to demangle.
        return AnySwiftalView(Viewport3D(id: PanelSpatial.viewportID, camera: PanelSpatial.panelCamera(size), depthBuffer: .off) {
            ZStack(alignment: .topLeading) {
                Canvas { frame, out in
                    // During a HUD ↔ Panel morph the morph layer owns the one bezel (fill, rim, brackets).
                    guard !state.hideSharedElements else { return }
                    SwiftalBezelFrame.drawFill(&out, bezel(frame))
                }
                .frame(width: size.width, height: size.height)
                Surface3D(id: PanelSpatial.gridLayer, transform: PanelSpatial.gridTransform(size)) {
                    Canvas { frame, out in
                        guard !state.hideSharedElements else { return }
                        Self.drawGrid(&out, frame: frame, theme: state.theme, animated: state.animated,
                                      pinnedPhase: state.pinnedPhase, rounded: state.hasRoundedFrame, alpha: 1,
                                      heat: state.gridHeat)
                    }
                    .frame(width: size.width, height: size.height)
                }
                let ghostMounted = !state.hideSharedElements && state.altGhostBudget.isMounted
                if ghostMounted {
                    AltOverloadGhostView(budget: state.altGhostBudget, size: size,
                                         options: state.theme.options, animated: state.animated)
                }
                // When the depth-buffered Alt ghost is mounted at z = -18, place focal UI and rim on `z = 0`
                // (`Surface3D` at z_ndc ≈ 0.9524 < ghost z_ndc >= 0.9531) instead of `flatDepth = 1.0`,
                // so glass backdrop captures never depth-cull telemetry cards against the background ghost.
                if ghostMounted {
                    Surface3D(id: "panel.focal", transform: .identity) {
                        content(collaboration).inert(state.altUpdate?.ownsInput == true)
                    }
                    .frame(width: size.width, height: size.height)
                } else {
                    content(collaboration).inert(state.altUpdate?.ownsInput == true)
                }
                if state.holdsUpdate, case .arriving(let origin, let release) = state.altUpdate?.transit {
                    Canvas(size: size) { frame, out in
                        let point = Point2D(x: frame.x + origin.x, y: frame.y + origin.y)
                        out.attractParticles(UpdateEcho.arrival(at: point, viewport: size, release: release))
                    }
                }
                if !state.hideSharedElements, let notice = state.altUpdate, notice.ownsInput {
                    Canvas(size: size) { _, _ in }
                        .accessibility(identifier: "update.status", label: notice.spokenStatus, role: .staticText)
                }
                if !state.hideSharedElements, let notice = state.altUpdate, notice.isGathering, state.holdsUpdate {
                    UpdateIntake(notice: notice, pose: state.updatePose(), size: size, language: state.language)
                        .zIndex(3)
                }
                // A verified package stays in the viewport even if the system
                // view was scrolled out of sight before the download finished.
                if !state.hideSharedElements,
                   let notice = state.altUpdate, let phase = notice.artworkPhase,
                   let echo = UpdateEcho(phase, reduceMotion: state.theme.options.still, transit: notice.transit) {
                    UpdateSignal(echo: echo, pose: state.updatePose(scroll: state.transitions.updateScroll),
                                 size: size, options: state.theme.options, animated: state.animated,
                                 install: { actions.onUpdate(notice) }, language: state.language,
                                 pulse: notice.assemblyStart, moving: state.transitions.updateFrom != nil,
                                 assembling: notice.assembling, versionLine: notice.versionLine, status: notice)
                        .zIndex(3)
                }
                if state.hasRoundedFrame {
                    // Above the header / footer bands (z-index 1), so the rim and its brackets stay whole.
                    if ghostMounted {
                        Surface3D(id: "panel.rim", transform: Transform3D(interactive: false)) {
                            Canvas { frame, out in
                                guard !state.hideSharedElements else { return }
                                let style = bezel(frame)
                                SwiftalBezelFrame.drawRim(&out, style)
                                SwiftalBezelFrame.drawOverload(&out, style, vfx: state.overloadVFX, pinnedPhase: state.pinnedPhase)
                            }
                            .frame(width: size.width, height: size.height)
                        }
                        .frame(width: size.width, height: size.height)
                        .zIndex(2)
                    } else {
                        Canvas { frame, out in
                            guard !state.hideSharedElements else { return }
                            let style = bezel(frame)
                            SwiftalBezelFrame.drawRim(&out, style)
                            SwiftalBezelFrame.drawOverload(&out, style, vfx: state.overloadVFX, pinnedPhase: state.pinnedPhase)
                        }
                        .frame(width: size.width, height: size.height)
                        .zIndex(2)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .frame(width: size.width, height: size.height))
    }

    /// Resting bezel of this panel; square and rimless for the popover drop-down.
    private func bezel(_ frame: Rect2D) -> SwiftalBezelFrame.Style {
        var style = SwiftalBezelFrame.panel(rect: frame, strain: state.data.strain, theme: state.theme,
                                            alerts: state.data.alertSeverity)
        if !state.hasRoundedFrame { style.cornerRadius = 0 }
        return style
    }

    private func content(_ collaboration: CollaborationPresentation) -> AnySwiftalView {
        let width = Float(state.size.width)
        let gap = Float(S.sectionGap), inset = Float(S.panelInset)
        return AnySwiftalView(VStack(spacing: 0) {
            header(collaboration)
                .padding(EdgeInsets(top: inset, bottom: gap))
                .frame(width: width)
                .zIndex(1)
            body(of: state.stratum, collaboration: collaboration)
                .background(Ink.ground.rgba.opacity(state.cutawayHidden && state.theme.options.gutterEffects ? 0.42 : 0))
            footer
                .background(Ink.ground.rgba.opacity(state.theme.options.gutterEffects ? 0.4 : 0))
                .padding(EdgeInsets(top: gap, bottom: inset))
                .frame(width: width)
                .zIndex(1)
        }
        .frame(width: width, height: Float(state.size.height)))
    }

    /// Height between the header and footer bands: the room every stratum gets.
    static func bodyHeight(panelHeight: Float) -> Float {
        let header = Float(S.panelInset + S.headerHeight + S.sectionGap)
        let footer = Float(S.sectionGap + S.buttonHeight + S.panelInset)
        return max(1, panelHeight - header - footer)
    }

    /// The single mounted body: the active stratum. While it rises (`reveal < 1`) it rides a `panel.stratum` plane from `z = -22`; settled it is flat (a `Surface3D` would not clip to the scroll
    /// viewport and costs a layer).
    private func body(of stratum: PanelStratum, collaboration: CollaborationPresentation) -> AnySwiftalView {
        let reveal = SwiftalSharedComponents.clamp01(state.transitions.stratumReveal)
        let height = Self.bodyHeight(panelHeight: Float(state.size.height))
        let body: AnySwiftalView
        switch stratum {
        case .system: body = systemStratum
        case .processes: body = processStratum
        case .agents: body = agentStratum(collaboration)
        }
        let framed = AnySwiftalView(body.frame(width: Float(state.size.width), height: height, alignment: .top))
        guard reveal < 1 else { return framed }
        return AnySwiftalView(Surface3D(id: PanelSpatial.stratumLayer,
                                        transform: PanelSpatial.stratumTransform(reveal: reveal,
                                                                                 panelHeight: Float(state.size.height))) {
            framed
        })
    }

    func stratumScroll(_ region: String, @Swiftal.ViewBuilder _ content: () -> some SwiftalView) -> some SwiftalView {
        Swiftal.ScrollView(.vertical, id: region) {
            VStack(alignment: .leading, spacing: Float(S.sectionGap)) { content() }
                .padding(horizontal: Float(S.panelInset), vertical: Float(S.xs))
        }
    }

    /// `Z0 SYS`: the Mac anatomy (INTERNAL ↔ IMPLANTS) with its inspector, and the SCAN Top 3 glance. Hardware
    /// warnings never add a banner here: the rail badge and the inspector cause line carry them (0 pt shift).
    private var systemStratum: AnySwiftalView {
        AnySwiftalView(stratumScroll(PanelStratum.system.scrollRegion) {
            if state.data.screen.sample != nil {
                SwiftalMacAnatomySection(state: state, actions: actions, streams: streams)
                scanGlance.background(Ink.ground.rgba.opacity(state.theme.options.gutterEffects ? 0.43 : 0))
            } else {
                Text(L10n.text("metric.loading")).foregroundColor(Ink.text.rgba)
            }
        })
    }

    /// `Z1 PROC`: pinned sort + tabs; only the variable-length tab body scrolls.
    private var processStratum: AnySwiftalView {
        let module = SwiftalProcessModuleView(panel: state, controller: processes, terminate: actions.onTerminateOrphan,
                                              jumpToAgent: actions.onJumpToAgent)
        return AnySwiftalView(VStack(alignment: .leading, spacing: Float(S.rowGap)) {
            if ProcessModule.isShown(state.data.screen) {
                module.pinned.padding(EdgeInsets(top: Float(S.xs), leading: Float(S.panelInset), trailing: Float(S.panelInset)))
                stratumScroll(PanelStratum.processes.scrollRegion) { module.scrolling }
            } else {
                stratumScroll(PanelStratum.processes.scrollRegion) {
                    Text(L10n.text("origin.loading")).font(FontSpec(size: 12)).foregroundColor(Ink.text.rgba)
                        .accessibility(identifier: "process.loading", label: L10n.text("origin.loading"), role: .staticText)
                }
            }
        })
    }

    /// `Z2 AGT`: agent targets (with live CPU `L3` jumps), collaboration status, other clients and recent calls.
    private func agentStratum(_ collaboration: CollaborationPresentation) -> AnySwiftalView {
        AnySwiftalView(VStack(alignment: .leading, spacing: Float(S.rowGap)) {
            stratumScroll(PanelStratum.agents.scrollRegion) {
                registrations(collaboration)
                activity(collaboration)
            }
        })
    }

    /// Oscilloscope grid, gutter shimmer and registration crosshairs (drawn on the `z = -36` stratum, and flat
    /// by the morph backdrop while it fades in). Outset so the edges stay covered under parallax.
    ///
    /// `heat` (`0...1`, see `OverloadVFX.gridHeat`) is the thermal shift while the cutaway is hidden: grid, gutter
    /// shimmer and crosshairs tint cyan → amber → deep crimson at a restrained alpha, and the shimmer runs faster.
    /// It is a static color (kept under Reduce Motion and a sealed ICE); Increase Contrast draws no grid at all.
    static func drawGrid(_ out: inout PrimitiveEmitter, frame: Rect2D, theme: Theme, animated: Bool,
                         pinnedPhase: Double?, rounded: Bool, alpha: Float, heat: Float = 0) {
        let options = theme.options
        guard options.gutterEffects, alpha > 0.001 else { return }
        let heat = SwiftalSharedComponents.clamp01(heat)
        let ink = DeckLoad.heatInk(heat)
        func effect(_ kind: GPUProceduralEffect, period: Double, pitch: Float = 0, stroke: Float = 0) -> GPUEffectDescriptor {
            GPUEffectDescriptor(kind: kind, parameters: SIMD4(pitch, stroke, 0, 0),
                                speed: animated ? Float(1 / period) : 0, phase: Float(pinnedPhase ?? 0))
        }
        let pad: Float = 4
        let outer = Rect2D(x: frame.x - pad, y: frame.y - pad, width: frame.width + 2 * pad, height: frame.height + 2 * pad)
        out.effect(effect(.grid, period: Motion.grid, pitch: Float(S.gridTile), stroke: 1),
                   in: outer, color: ink.opacity(Float(FX.gridAlpha) * (1 + 0.9 * heat) * alpha),
                   cornerRadius: rounded ? 12 + pad : 0)
        // Elevated / overloaded gutters shimmer faster (up to 2.5×).
        let shimmerPeriod = Motion.shimmer / Double(1 + 1.5 * heat)
        for x in [frame.x + 2, frame.maxX - 8] {
            out.effect(effect(.shimmer, period: shimmerPeriod, pitch: Float(FX.shimmerLength)),
                       in: Rect2D(x: x, y: frame.y, width: 6, height: frame.height),
                       color: ink.opacity(Float(FX.shimmerAlpha) * (1 + 0.4 * heat) * alpha))
        }
        // Registration crosshairs on a coarse lattice (visible only in the gutters between cards).
        let cross = ink.opacity((0.16 + 0.14 * heat) * alpha)
        var y = frame.y + 60
        while y < frame.maxY - 20 {
            var x = frame.x + 70
            while x < frame.maxX - 20 {
                out.line(from: Point2D(x: x - 4, y: y), to: Point2D(x: x + 4, y: y), color: cross, width: 0.75, glow: 0)
                out.line(from: Point2D(x: x, y: y - 4), to: Point2D(x: x, y: y + 4), color: cross, width: 0.75, glow: 0)
                x += 120
            }
            y += 120
        }
    }

    private func header(_ collaboration: CollaborationPresentation) -> some SwiftalView {
        let hardware = state.data.screen.hardware
        let model = hardware.modelName.uppercased()
        let chip = hardware.chipName.replacingOccurrences(of: "Apple ", with: "").uppercased()
        let badge = chip.isEmpty ? model : model + " · " + chip
        let title = state.stratum.title
        let elapsed = bootTime?.value ?? state.pinnedBoot ?? Motion.decode
        let wordmark = String(Self.wordmark.enumerated().map { MotionMath.decode($0.element, letter: $0.offset + 1, elapsed: elapsed) })
        let overlay = state.data.screen.overlayOptions
        let showClose = state.standalone && actions.onClose != nil
        let showPin = showClose && overlay.isEnabled
        let closeReserve: Float = showPin ? 58 : showClose ? 30 : 0
        let height = Float(S.headerHeight)
        let badgeWidth = max(40, state.contentWidth - 156 - closeReserve)
        let notice = state.softwareUpdate.flatMap { $0.showsStatus(state.theme.options) ? $0 : nil }
        let marks = state.requestMarks
        return ZStack(alignment: .topLeading) {
            Canvas { frame, out in
                let x = frame.x, y = frame.y, w = frame.width
                out.chamferRect(Rect2D(x: x, y: y, width: w, height: 42), cut: 12, fill: Ink.yellow.rgba)
                out.text(wordmark, frame: Rect2D(x: x + 12, y: y + 8, width: 128, height: 28),
                         font: FontSpec(family: "Orbitron-Black", size: 21, tracking: 1), color: Ink.ground.rgba)
                guard notice == nil else { return }
                let box = Rect2D(x: x + 144, y: y + 9, width: badgeWidth, height: 24)
                out.chamferRect(box, cut: 4, fill: Ink.ground.rgba)
                let font = FontSpec(size: 10, weight: .medium, monospaced: true)
                let fits = font.width(of: badge) <= box.width - 8
                out.emit(TextRun(text: fits ? badge : model, frame: box, font: font, color: Ink.yellow.rgba,
                                 alignment: .center, lineLimit: 1, truncationMode: .middle))
                for aim in marks.aims where aim.place == .badge { CydeckRequest.aim(&out, box, aim, outset: -2) }
                if let time = marks.traces[.badge] { CydeckRequest.trace(&out, box, litAt: time, outset: -2) }
            }
            .frame(width: state.contentWidth, height: height)
            .accessibility(identifier: "panel.header", label: "CYDECK, \(badge), \(state.stratum.depth) \(title)",
                           help: state.requestHelp(.hardware), role: .header)
            if let notice {
                UpdateStatus(notice: notice, width: badgeWidth, language: state.language, perform: { actions.onUpdate(notice) })
                    .padding(EdgeInsets(top: 9, leading: 144))
            }
            depthRail(collaboration)
                .padding(EdgeInsets(top: height - Float(S.railHeight)))
            if showPin {
                let pinned = overlay.surfaceLock == .panel
                let pinLabel = L10n.text(pinned ? "action.unpin" : "action.pin")
                let pinAction: @Sendable () -> Void = {
                    var next = overlay
                    next.surfaceLock = pinned ? .auto : .panel
                    actions.setOverlayOptions(next)
                }
                Canvas { frame, out in
                    let fill = pinned ? Ink.cyan.rgba : Ink.ground.rgba
                    let fg = pinned ? Ink.ground.rgba : Ink.yellow.rgba
                    out.chamferRect(frame, cut: 4, fill: fill,
                                    border: pinned ? Ink.ground.rgba : Ink.ground.rgba, borderWidth: 0)
                    out.panelPin(frame, color: fg)
                }
                .frame(width: 24, height: 24)
                .focusable(id: "panel.pin", action: pinAction)
                .cursor(.pointingHand)
                .accessibility(identifier: "panel.pin", label: pinLabel, help: L10n.text("action.pinHelp"),
                               role: .button, isSelected: pinned)
                .proximityFocus(id: "panel.pin", ink: (pinned ? Ink.cyan : Ink.yellow).rgba, cut: 4, options: state.theme.options)
                .padding(EdgeInsets(top: 9, leading: state.contentWidth - 61))
            }
            if state.standalone, let onClose = actions.onClose {
                Canvas { frame, out in
                    out.chamferRect(frame, cut: 4, fill: Ink.ground.rgba)
                    let cx = frame.x + frame.width * 0.5, cy = frame.y + frame.height * 0.5, arm: Float = 4.2
                    out.line(from: Point2D(x: cx - arm, y: cy - arm), to: Point2D(x: cx + arm, y: cy + arm),
                             color: Ink.yellow.rgba, width: 1.8, glow: 0)
                    out.line(from: Point2D(x: cx + arm, y: cy - arm), to: Point2D(x: cx - arm, y: cy + arm),
                             color: Ink.yellow.rgba, width: 1.8, glow: 0)
                }
                .frame(width: 24, height: 24)
                .focusable(id: "panel.close", action: onClose)
                .cursor(.pointingHand)
                .accessibility(identifier: "panel.close", label: L10n.text("action.close"), role: .button)
                .proximityFocus(id: "panel.close", ink: Ink.yellow.rgba, cut: 4, options: state.theme.options)
                .padding(EdgeInsets(top: 9, leading: state.contentWidth - 33))
            }
        }
        .frame(width: state.contentWidth, height: height, alignment: .topLeading)
    }

    // MARK: Z-depth rail

    /// Rail geometry for a content width: optional back button, three stratum segments, CRT toggle and the `⚙` button.
    struct RailLayout: Equatable {
        static let gap: Float = 4
        static let controlGap: Float = 3
        static let backWidth: Float = 24
        static let crtWidth: Float = 42
        static let settingsWidth: Float = 26
        static let segmentGap: Float = 3
        static let culpritDotReserve: Float = 8
        static let linkGlyphReserve: Float = 14

        struct SegmentParts: Equatable {
            let tag: Rect2D
            let dot: Rect2D?
            let link: Rect2D?
            let badge: Rect2D?
        }

        // With three tabs + CRT + gear, a badge replaces the visual depth prefix. VoiceOver keeps both.
        static func tagRect(_ rect: Rect2D, trailing: Float) -> Rect2D {
            let leading: Float = trailing == 0 && rect.width >= 74 ? 20 : 3
            return Rect2D(x: rect.x + leading, y: rect.y + 4, width: max(12, rect.width - leading - 3 - trailing), height: 14)
        }

        /// Exact minimum width a segment needs to display its full-size tag, culprit dot, optional link symbol and badge without shrinking or overlap.
        static func minimumWidth(for stratum: PanelStratum, badges: RailBadges, includeLink: Bool = true) -> Float {
            let tagW = SwiftalMainPanelView.railTagFont.width(of: SwiftalMainPanelView.railTag(stratum, badges)).rounded(.up)
            let badgeW = SwiftalMainPanelView.railBadge(stratum, badges).map {
                SwiftalMainPanelView.railBadgeWidth($0.text, readout: stratum == .system)
            } ?? 0
            let dotW: Float = stratum == .processes && badges.culprit ? culpritDotReserve : 0
            let linkW: Float = includeLink && stratum == .agents && badges.showsCollaborationGlyph ? linkGlyphReserve : 0
            return tagW + 6 + badgeW + dotW + linkW
        }

        /// Computes the non-overlapping tag, culprit dot, link glyph and badge rectangles inside a laid-out segment.
        static func parts(for stratum: PanelStratum, in rect: Rect2D, badges: RailBadges, includeLink: Bool = true) -> SegmentParts {
            let badge = SwiftalMainPanelView.railBadge(stratum, badges)
            let badgeW: Float = badge.map { SwiftalMainPanelView.railBadgeWidth($0.text, readout: stratum == .system) } ?? 0
            let hasDot = stratum == .processes && badges.culprit
            let hasLink = includeLink && stratum == .agents && badges.showsCollaborationGlyph
            let tag = tagRect(rect, trailing: badgeW + (hasDot ? culpritDotReserve : 0) + (hasLink ? linkGlyphReserve : 0))
            var bx = rect.maxX - 3
            let badgeRect: Rect2D?
            if badge != nil {
                bx -= badgeW
                badgeRect = Rect2D(x: bx, y: rect.y + 4, width: badgeW, height: 14)
            } else {
                badgeRect = nil
            }
            let linkRect: Rect2D?
            if hasLink {
                bx -= linkGlyphReserve
                linkRect = Rect2D(x: bx + 1, y: rect.y + 6, width: 12, height: 10)
            } else {
                linkRect = nil
            }
            let dotRect = hasDot ? Rect2D(x: bx - 7, y: rect.y + 8, width: 5, height: 5) : nil
            return SegmentParts(tag: tag, dot: dotRect, link: linkRect, badge: badgeRect)
        }

        let back: Rect2D?
        let segments: [Rect2D]
        let crt: Rect2D
        let settings: Rect2D
        /// False when dropping the optional rail link glyph is required to keep `SYS`/`PROC`/`AGT` tags above their legible width on narrow 320 pt rails.
        let showsLinkGlyph: Bool

        init(width: Float, back hasBack: Bool, badges: RailBadges = RailBadges()) {
            let h = Float(S.railHeight)
            var x: Float = 0
            if hasBack {
                back = Rect2D(x: 0, y: 0, width: Self.backWidth, height: h)
                x = Self.backWidth + Self.gap
            } else {
                back = nil
            }
            settings = Rect2D(x: width - Self.settingsWidth, y: 0, width: Self.settingsWidth, height: h)
            crt = Rect2D(x: settings.x - Self.controlGap - Self.crtWidth, y: 0, width: Self.crtWidth, height: h)
            let rail = crt.x - Self.gap - x
            let strata = PanelStratum.allCases
            let available = max(0, rail - Float(strata.count - 1) * Self.segmentGap)
            let withLinkMinima = strata.map { Self.minimumWidth(for: $0, badges: badges, includeLink: true) }
            let keepLink = badges.showsCollaborationGlyph && withLinkMinima.reduce(0, +) <= available
            showsLinkGlyph = keepLink
            let minima = keepLink ? withLinkMinima : strata.map { Self.minimumWidth(for: $0, badges: badges, includeLink: false) }
            let widths = Self.allocate(available: available, minima: minima)
            segments = widths.map { w in
                defer { x += w + Self.segmentGap }
                return Rect2D(x: x, y: 0, width: w, height: h)
            }
        }

        /// Water-filling allocation: keeps segments equal whenever all minima fit, and lends room from
        /// lighter tabs (`SYS`, `AGT`) to a crowded tab (`PROC` with Back + culprit + multi-digit badge).
        private static func allocate(available: Float, minima: [Float]) -> [Float] {
            let count = minima.count
            guard count > 0 else { return [] }
            let totalMin = minima.reduce(0, +)
            if totalMin >= available, totalMin > 0 {
                let scale = available / totalMin
                return minima.map { $0 * scale }
            }
            var widths = [Float](repeating: 0, count: count)
            var locked = [Bool](repeating: false, count: count)
            var remaining = available
            var unlocked = count
            while unlocked > 0 {
                let share = remaining / Float(unlocked)
                var newlyLocked = false
                for i in 0..<count where !locked[i] && minima[i] > share {
                    widths[i] = minima[i]
                    locked[i] = true
                    remaining -= minima[i]
                    unlocked -= 1
                    newlyLocked = true
                }
                if !newlyLocked {
                    for i in 0..<count where !locked[i] { widths[i] = share }
                    break
                }
            }
            return widths
        }
    }

    /// Cross-domain badges that stay visible on the rail whichever stratum is active.
    struct RailBadges: Equatable {
        /// Active hardware warning / fault texts, most severe first (the `Z0 SYS` dot and its spoken label).
        var warnings: [String] = []
        /// Worst active hardware severity: an amber dot for `.warning`, a crimson (`#FF3052`) dot for `.critical`.
        var severity = ComponentFault.none
        /// Semantic load and score of the `Z0 SYS` readout (`SYS 84` from overload, `OVR 96` in cyberpsychosis).
        var load = DeckLoad.normal
        var score = 0
        var orphans = 0
        var culprit = false
        var agents = 0
        var collaborationHealth: CollaborationLinkHealth = .idle
        var collaborationDrift = false
        var showsCollaborationGlyph = false
        var collaborationSummary: String?

        init(warnings: [String] = [], severity: ComponentFault = .none, load: DeckLoad = .normal,
             score: Int = 0, orphans: Int = 0, culprit: Bool = false, agents: Int = 0,
             collaborationHealth: CollaborationLinkHealth = .idle, collaborationDrift: Bool = false,
             showsCollaborationGlyph: Bool = false, collaborationSummary: String? = nil) {
            self.warnings = warnings
            self.severity = severity
            self.load = load
            self.score = score
            self.orphans = orphans
            self.culprit = culprit
            self.agents = agents
            self.collaborationHealth = collaborationHealth
            self.collaborationDrift = collaborationDrift
            self.showsCollaborationGlyph = showsCollaborationGlyph
            self.collaborationSummary = collaborationSummary
        }

        init(_ data: PanelData) {
            let alerts = data.hardwareAlerts
            // Strain causes first, then every `PanelWarning` text they do not already say.
            warnings = alerts.map(\.text)
            warnings += data.warnings.map(\.text).filter { !warnings.contains($0) }
            severity = alerts.map(\.fault).max() ?? .none
            load = data.deckLoad
            score = data.strain.score
            orphans = data.screen.orphans?.matched ?? 0
            culprit = data.processRows.contains { $0.isCulprit }
            let collab = data.collaboration
            agents = collab.activePeerCount
            collaborationHealth = collab.overallHealth
            collaborationDrift = collab.hasDrift
            showsCollaborationGlyph = collab.showsRailIndicator
            collaborationSummary = collab.railAccessibilitySummary()
        }

        func label(_ stratum: PanelStratum) -> String {
            var parts = [stratum.depth + " " + stratum.title, stratum.shortcut]
            switch stratum {
            case .system:
                // VoiceOver announces the load readout and every active warning, not just a count.
                if load >= .elevated { parts.append(L10n.text("rail.strain", score)) }
                if load == .cyberpsychosis { parts.append(L10n.text("strain.overload")) }
                if !warnings.isEmpty { parts.append(L10n.text("rail.warnings", warnings.count)) }
                parts += warnings
            case .processes:
                if orphans > 0 { parts.append(L10n.text("orphan.count", orphans)) }
                if culprit { parts.append(L10n.text("scan.culprit")) }
            case .agents:
                if agents > 0 { parts.append(L10n.text("agent.active", agents)) }
                if let summary = collaborationSummary { parts.append(summary) }
            }
            return parts.joined(separator: ", ")
        }
    }

    private func depthRail(_ collaboration: CollaborationPresentation) -> AnySwiftalView {
        let width = state.contentWidth
        let badges = RailBadges(state.data)
        let layout = RailLayout(width: width, back: state.canGoBack, badges: badges)
        let active = state.stratum.index
        let from = state.transitions.stratumFrom
        let reveal = SwiftalSharedComponents.clamp01(state.transitions.stratumReveal)
        let eased = reveal * reveal * reveal * (reveal * (reveal * 6 - 15) + 10)
        let pill = from.map { SwiftalSharedComponents.lerp($0, Float(active), eased) } ?? Float(active)
        let focused = state.focusedID
        let boundary = Float(state.theme.boundary)
        let contrast = state.theme.options.increaseContrast
        let detail = (contrast ? Ink.text : Ink.muted).rgba
        let pulse = badges.load >= .overload && state.stratum != .system
            && state.overloadVFX.gain > 0 && !state.theme.options.reduceMotion
        let pulseFX = state.effect(.pulse, period: 1.1)
        let marks = state.requestMarks
        // The model badge box of the header, which stands above this rail.
        let badgeX = 144 + max(40, width - 156 - (state.standalone && actions.onClose != nil
            ? (state.data.screen.overlayOptions.isEnabled ? 58 : 30) : 0)) / 2
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            Canvas { f, out in
                func local(_ r: Rect2D) -> Rect2D { Rect2D(x: f.x + r.x, y: f.y + r.y, width: r.width, height: r.height) }
                let segments = layout.segments.map(local)
                let glassRail = state.theme.options.gutterEffects && !contrast
                for rect in segments {
                    if glassRail {
                        SwiftalSharedComponents.glassControl(&out, frame: rect, fill: Ink.track.rgba,
                                                             radius: 4, specular: 0.55, tint: 0.68, group: 1)
                        out.chamferRect(rect, cut: 4, fill: .clear,
                                        border: Ink.cyan.rgba.opacity(0.35), borderWidth: boundary)
                    } else {
                        out.chamferRect(rect, cut: 4, fill: Ink.track.rgba,
                                        border: Ink.cyan.rgba.opacity(contrast ? 1 : 0.35), borderWidth: boundary)
                    }
                }
                // The active pill glides between segments while a stratum rises.
                let lower = Int(pill.rounded(.down)), upper = min(segments.count - 1, lower + 1)
                let pillRect = SwiftalSharedComponents.lerpRect(segments[max(0, lower)], segments[upper], pill - Float(lower))
                out.chamferRect(pillRect, cut: 4, fill: Ink.yellow.rgba)
                for stratum in PanelStratum.allCases {
                    let rect = segments[stratum.index]
                    let covered = abs(pill - Float(stratum.index)) < 0.5
                    let overloaded = stratum == .system && badges.load == .cyberpsychosis
                    let ink = covered ? Ink.ground.rgba : overloaded ? (contrast ? Ink.text.rgba : SwiftalBezelFrame.criticalRim) : Ink.text.rgba
                    if stratum == .system && pulse {
                        // Overload while `Z0` is not on screen: a subtle crimson GPU heartbeat on the segment.
                        out.effect(pulseFX, in: rect, color: SwiftalBezelFrame.criticalRim.opacity(0.32), cornerRadius: 4)
                    }
                    let badge = Self.railBadge(stratum, badges)
                    let parts = RailLayout.parts(for: stratum, in: rect, badges: badges, includeLink: layout.showsLinkGlyph)
                    let tag = parts.tag
                    if tag.x - rect.x >= 20 {
                        let depthInk = covered ? Ink.ground.rgba.opacity(0.7) : detail
                        out.emit(TextRun(text: stratum.depth, frame: Rect2D(x: rect.x + 5, y: rect.y + 5, width: 16, height: 12),
                                         font: FontSpec(family: "JetBrainsMono-Bold", size: 7.5, monospaced: true),
                                         color: depthInk, alignment: .leading, lineLimit: 1))
                    }
                    out.fitted(Self.railTag(stratum, badges), tag, Self.railTagFont, ink, alignment: .center)
                    if let badge, let box = parts.badge {
                        if badge.dot {
                            let cx = box.x + box.width / 2, cy = box.y + 7
                            if badges.severity == .critical && !contrast {
                                // Crimson halo: the critical dot reads apart from the amber warning dot at a glance.
                                out.circle(Rect2D(x: cx - 5, y: cy - 5, width: 10, height: 10), fill: badge.ink.opacity(0.3))
                            }
                            out.circle(Rect2D(x: cx - 3, y: cy - 3, width: 6, height: 6), fill: badge.ink)
                        } else {
                            let readout = stratum == .system
                            out.chamferRect(box, cut: 3, fill: badge.ink, border: readout && contrast ? Ink.text.rgba : .clear,
                                            borderWidth: readout && contrast ? 2 : 0)
                            out.fitted(badge.text, box, readout ? Self.railBadgeFont : .caption,
                                       readout && badges.load == .cyberpsychosis ? Ink.text.rgba : Ink.ground.rgba,
                                       alignment: .center)
                        }
                    }
                    if let dotRect = parts.dot {
                        out.circle(dotRect, fill: Ink.magenta.rgba)
                    }
                    if stratum == .agents {
                        let ctx = CollaborationDrawContext(
                            contrast: contrast,
                            lowPower: state.theme.options.lowPower,
                            reduceMotion: state.theme.options.reduceMotion,
                            selected: covered,
                            focused: focused == stratum.focusID,
                            still: collaboration.isStatic
                        )
                        if let linkRect = parts.link {
                            collaboration.status.drawRail(&out, linkRect, ctx)
                        }
                    }
                    if focused == stratum.focusID {
                        out.chamferRect(rect, cut: 4, fill: .clear, border: Ink.focus.rgba, borderWidth: 2)
                    }
                }
                if let back = layout.back.map(local) {
                    out.chamferRect(back, cut: 4, fill: Ink.ground.rgba, border: Ink.yellow.rgba,
                                    borderWidth: focused == "panel.back" ? 2 : boundary)
                    out.fitted("‹", back, FontSpec(size: 14, weight: .bold), Ink.yellow.rgba, alignment: .center)
                }
                let crtOn = state.data.screen.crtEffectEnabled
                let crtRect = local(layout.crt)
                let crtFocused = focused == Self.crtControlID
                let dotRect = Rect2D(x: crtRect.x + 5, y: crtRect.midY - 2.5, width: 5, height: 5)
                let crtLabelRect = Rect2D(x: crtRect.x + 12, y: crtRect.y + 4, width: max(12, crtRect.width - 15), height: 14)
                if crtOn {
                    out.chamferRect(crtRect, cut: 4, fill: Ink.cyan.rgba,
                                    border: contrast ? Ink.text.rgba : Ink.cyan.rgba,
                                    borderWidth: boundary,
                                    glow: state.theme.options.gutterEffects ? 3 : 0)
                    out.circle(dotRect, fill: Ink.ground.rgba)
                    out.fitted("CRT", crtLabelRect, Self.crtFont, Ink.ground.rgba, alignment: .center)
                } else {
                    out.chamferRect(crtRect, cut: 4, fill: Ink.ground.rgba,
                                    border: contrast ? Ink.text.rgba : Ink.muted.rgba.opacity(0.55),
                                    borderWidth: boundary)
                    out.circle(dotRect, fill: detail, ringWidth: 1.2)
                    out.fitted("CRT", crtLabelRect, Self.crtFont, detail, alignment: .center)
                }
                if crtFocused {
                    // Distinct keyboard focus cue in both default and Increase Contrast modes:
                    // contrasting inner separator + outer focus ring + opposite-corner L-brackets.
                    let separator = crtOn ? Ink.ground.rgba : Ink.cyan.rgba
                    out.chamferRect(crtRect.expanded(-1.8), cut: 3, fill: .clear, border: separator, borderWidth: 1.4)
                    out.chamferRect(crtRect, cut: 4, fill: .clear, border: Ink.focus.rgba, borderWidth: contrast ? 2.5 : 2)
                    let bracketInk = crtOn ? Ink.ground.rgba : Ink.yellow.rgba
                    let inset: Float = 2.2, arm: Float = 4.0, stroke: Float = 1.6
                    out.line(from: Point2D(x: crtRect.x + inset, y: crtRect.y + inset),
                             to: Point2D(x: crtRect.x + inset + arm, y: crtRect.y + inset),
                             color: bracketInk, width: stroke, glow: 0)
                    out.line(from: Point2D(x: crtRect.x + inset, y: crtRect.y + inset),
                             to: Point2D(x: crtRect.x + inset, y: crtRect.y + inset + arm),
                             color: bracketInk, width: stroke, glow: 0)
                    out.line(from: Point2D(x: crtRect.maxX - inset, y: crtRect.maxY - inset),
                             to: Point2D(x: crtRect.maxX - inset - arm, y: crtRect.maxY - inset),
                             color: bracketInk, width: stroke, glow: 0)
                    out.line(from: Point2D(x: crtRect.maxX - inset, y: crtRect.maxY - inset),
                             to: Point2D(x: crtRect.maxX - inset, y: crtRect.maxY - inset - arm),
                             color: bracketInk, width: stroke, glow: 0)
                }
                out.translated(by: f.origin) { Self.requests(&$0, marks, layout: layout, badges: badges, badgeX: badgeX) }
                let gear = local(layout.settings)
                out.chamferRect(gear, cut: 4, fill: Ink.ground.rgba,
                                border: focused == PanelFocus.menuBarToggle.id ? Ink.focus.rgba : Ink.yellow.rgba,
                                borderWidth: focused == PanelFocus.menuBarToggle.id ? 2 : boundary)
                out.fitted("⚙", gear, FontSpec(size: 13, weight: .bold), Ink.yellow.rgba, alignment: .center)
            }
            .frame(width: width, height: Float(S.railHeight))
            if let motion = collaboration.motion {
                motion.overlayLayers(slot: .rail, size: Size2D(width: width, height: Float(S.railHeight)),
                                     frame: layout.segments[PanelStratum.agents.index])
            }
            if let back = layout.back {
                railTarget(id: "panel.back", rect: back, label: L10n.text("rail.back"), help: "⌘[",
                           role: .button, selected: false, action: actions.onBack)
            }
            PanelStratum.allCases.map { stratum in
                railTarget(id: stratum.focusID, rect: layout.segments[stratum.index], label: badges.label(stratum),
                           help: [L10n.text("rail.help"), state.tabRequestHelp(stratum)].compactMap(\.self).joined(separator: "\n"),
                           role: .radioButton,
                           selected: stratum == state.stratum) { actions.onSelectStratum(stratum) }
            }
            railTarget(id: Self.crtControlID, rect: layout.crt, label: L10n.text("settings.crt"),
                       help: L10n.text("menu.themeOnly", PanelAppearance.cydeck.title),
                       role: .checkBox, selected: state.data.screen.crtEffectEnabled,
                       ink: (state.data.screen.crtEffectEnabled ? Ink.cyan : Ink.muted).rgba,
                       action: actions.onToggleCRT)
            railTarget(id: PanelFocus.menuBarToggle.id, rect: layout.settings, label: L10n.text("settings.title"),
                       help: "⌘,", role: .button, selected: false, action: actions.onOpenSettings)
        }
        .frame(width: width, height: Float(S.railHeight), alignment: .topLeading))
    }

    /// The rail part of a request: the signal between the link glyph and the instrument, and the marks on the tabs.
    private static func requests(_ out: inout PrimitiveEmitter, _ marks: AgentRequestMarks, layout: RailLayout,
                                 badges: RailBadges, badgeX: Float) {
        let agents = layout.segments[PanelStratum.agents.index], width = layout.settings.maxX
        let link = RailLayout.parts(for: .agents, in: agents, badges: badges, includeLink: layout.showsLinkGlyph).link
            ?? Rect2D(x: agents.midX, y: agents.midY, width: 0, height: 0)
        let below = agents.maxY + 3, start = SIMD2(link.midX, link.maxY), middle = SIMD2(width / 2, below)
        // Everything on the stage leaves through the gap between the two mode buttons.
        for aim in marks.stageAims {
            CydeckRequest.signal(&out, [start, SIMD2(start.x, below), middle], aim.toHands, 0...0.3)
        }
        for aim in marks.aims {
            let end: SIMD2<Float>
            switch aim.place {
            case .tab(let stratum) where stratum != .agents: end = SIMD2(layout.segments[stratum.index].midX, below)
            case .mode(let mode) where !aim.carried: end = SIMD2(width * (mode == .internal ? 0.25 : 0.75), below)
            case .badge: end = SIMD2(badgeX, -2)
            case .slot, .gauge, .stage, .tab, .mode: continue
            }
            if aim.carried {
                // From her hands the signal comes back up through the same gap. The badge is above the rail.
                let gap = agents.x - 1
                let route = aim.place == .badge ? [middle, SIMD2(gap, below), SIMD2(gap, end.y), end] : [middle, end]
                CydeckRequest.signal(&out, route, aim.toPlace, 0.7...1)
            } else {
                let from = aim.place == .badge ? SIMD2(start.x, link.y) : start
                CydeckRequest.signal(&out, [from, SIMD2(from.x, end.y), end], aim.toHands)
            }
        }
        for stratum in PanelStratum.allCases {
            let rect = layout.segments[stratum.index]
            for aim in marks.aims where aim.place == .tab(stratum) { CydeckRequest.aim(&out, rect, aim) }
            if let time = marks.traces[.tab(stratum)] { CydeckRequest.trace(&out, rect, litAt: time) }
        }
    }

    private func railTarget(id: String, rect: Rect2D, label: String, value: String? = nil, help: String,
                            role: AccessibilityRole, selected: Bool, ink: ColorRGBA? = nil,
                            action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        let focusInk = ink ?? (id == PanelFocus.menuBarToggle.id || id == "panel.back" ? Ink.yellow : Ink.cyan).rgba
        return AnySwiftalView(Canvas { _, _ in }
            .frame(width: rect.width, height: rect.height)
            .onTap(action)
            .focusable(id: id, action: action)
            .cursor(.pointingHand)
            .accessibility(identifier: id, label: label, value: value, help: help, role: role, isSelected: selected)
            .proximityFocus(id: id, ink: focusInk, cut: 4, options: state.theme.options)
            .padding(EdgeInsets(leading: rect.x)))
    }

    /// `Z0 SYS` carries a dot: amber for hardware warnings / `.warning` faults, crimson (`#FF3052`, the critical
    /// bezel rim) as soon as any of them is `.critical`.
    ///
    /// From overload up (`score ≥ 80` or a critical fault) the dot becomes the numeric readout: `SYS 84` on a
    /// crimson badge, `OVR 96` (high-contrast crimson) in cyberpsychosis.
    static func railBadge(_ stratum: PanelStratum, _ badges: RailBadges) -> (text: String, ink: ColorRGBA, dot: Bool)? {
        switch stratum {
        case .system:
            if let readout = badges.load.readout(score: badges.score) {
                return (readout, SwiftalBezelFrame.criticalRim, false)
            }
            switch max(badges.severity, badges.load == .elevated ? .warning : .none) {
            case .none: return nil
            case .warning: return ("", Ink.amber.rgba, true)
            case .critical: return ("", SwiftalBezelFrame.criticalRim, true)
            }
        case .processes:
            guard badges.orphans > 0 else { return nil }
            let count = badges.orphans > 99 ? "99+" : "\(badges.orphans)"
            return ("▲" + count, Ink.danger.rgba, false)
        case .agents:
            guard badges.agents > 0 else { return nil }
            let count = badges.agents > 99 ? "99+" : "\(badges.agents)"
            return (count, Ink.green.rgba, false)
        }
    }

    static let railBadgeFont = FontSpec(family: "JetBrainsMono-Bold", size: 9, monospaced: true)
    static let railTagFont = FontSpec(family: "Orbitron-Bold", size: 9.5, tracking: 0.4)

    /// Count badges (`▲15`, `▲99+`, `3`) and `Z0` strain readouts (`84`, `96`, `100`) are measured in their
    /// own font so they never truncate and leave each rail tag room on a 320 pt rail with the back button.
    static func railBadgeWidth(_ text: String, readout: Bool = false) -> Float {
        if text.isEmpty { return 8 }
        let font = readout ? railBadgeFont : .caption
        let measured = (font.width(of: text) + (readout ? 5 : 6)).rounded(.up)
        return readout ? measured : max(8 + 6 * Float(text.count), measured)
    }

    /// `Z0` reads `OVR` in cyberpsychosis; every other tag is the stratum's own.
    static func railTag(_ stratum: PanelStratum, _ badges: RailBadges) -> String {
        stratum == .system ? badges.load.railTag(stratum) : stratum.tag
    }

    /// Label-only decode for decorative tags. Digits in the tag stay as-is and numeric readouts never pass here.
    static func scrambledTag(_ tag: String, progress: Float) -> String {
        guard progress < 1 else { return tag }
        let deadline = Double(tag.count) * Motion.letterDeadline
        let elapsed = Double(max(0, progress)) * deadline
        return String(tag.enumerated().map { index, character in
            character.isLetter ? MotionMath.decode(character, letter: index + 1, elapsed: elapsed) : character
        })
    }

    /// Read-only SCAN Top 3 under the inspector. Each row drills straight into `Z1/TRACE`.
    private var scanGlance: some SwiftalView {
        let rows = Array(state.data.processRows.prefix(3))
        let width = state.contentWidth
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                Text("// SCAN  " + L10n.text("glance.title"), lineLimit: 1, truncationMode: .tail)
                    .font(FontSpec(size: 11, weight: .bold)).foregroundColor(Ink.magenta.rgba)
                    .frame(width: width - 60, alignment: .leading)
                    .accessibility(identifier: "glance.heading", label: L10n.text("glance.title"), role: .header)
                Text("▸ " + PanelStratum.processes.tag, lineLimit: 1)
                    .font(FontSpec(family: "Orbitron-Bold", size: 8.5, tracking: 0.3)).foregroundColor(Ink.muted.rgba)
                    .frame(width: 60, alignment: .trailing)
            }.frame(width: width, height: 16)
            if rows.isEmpty {
                // Reserve exact Top-3 height while the first process sample arrives so Z0 never jumps after expand.
                Text(L10n.text("metric.loading"), lineLimit: 1)
                    .font(FontSpec(size: 11)).foregroundColor(Ink.muted.rgba)
                    .frame(width: width, height: 72, alignment: .leading)
            } else {
                rows.map { row in glanceRow(row) }
            }
        }
    }

    private func glanceRow(_ row: PanelData.ProcessRow) -> some SwiftalView {
        let id = "glance.\(row.pid).\(row.startToken ?? "")"
        let ink = ProcessHeat.ink(row.fault, calm: .text)
        let focused = state.focusedID == id
        let width = state.contentWidth
        let pid = row.pid, token = row.startToken
        let tag = row.faultText.map { "▲ " + $0 + "  " } ?? ""
        return Canvas { f, out in
            out.chamferRect(f, cut: 4, fill: Ink.ground.rgba,
                            border: focused ? Ink.focus.rgba : (row.fault == .none ? Ink.track : ProcessHeat.ink(row.fault)).rgba,
                            borderWidth: focused ? 2 : Float(state.theme.boundary))
            let font = FontSpec(size: 11, weight: .semibold, monospacedDigits: true)
            out.emit(TextRun(text: (row.fault == .none ? "" : "▲ ") + row.name,
                             frame: Rect2D(x: f.x + 8, y: f.y + 4, width: f.width - 160, height: 14),
                             font: font, color: ink.rgba, alignment: .leading, lineLimit: 1, truncationMode: .middle))
            out.emit(TextRun(text: "PID \(row.pid)", frame: Rect2D(x: f.maxX - 150, y: f.y + 4, width: 72, height: 14),
                             font: FontSpec(size: 10, monospacedDigits: true), color: Ink.muted.rgba,
                             alignment: .leading, lineLimit: 1))
            out.emit(TextRun(text: row.cpu, frame: Rect2D(x: f.maxX - 76, y: f.y + 4, width: 52, height: 14),
                             font: font, color: ProcessHeat.ink(row.fault, calm: .yellow).rgba, alignment: .trailing, lineLimit: 1))
            out.fitted("▸", Rect2D(x: f.maxX - 18, y: f.y + 4, width: 12, height: 14), font, Ink.cyan.rgba, alignment: .center)
        }
        .frame(width: width, height: 22)
        .onTap { actions.onTraceProcess(pid, token, nil) }
        .focusable(id: id, action: { actions.onTraceProcess(pid, token, nil) })
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: tag + row.accessibilityLabel, help: L10n.text("glance.hint"), role: .button)
        .proximityFocus(id: id, ink: ProcessHeat.ink(row.fault, calm: .cyan).rgba, cut: 4, options: state.theme.options)
    }
}

extension PrimitiveEmitter {
    mutating func panelPin(_ frame: Rect2D, color fg: ColorRGBA) {
        let cx = frame.x + frame.width * 0.5, cy = frame.y + frame.height * 0.5
        // Minimal geometric pushpin: top cap, stem, vertical needle.
        line(from: Point2D(x: cx - 4, y: cy - 4.5), to: Point2D(x: cx + 4, y: cy - 4.5),
                 color: fg, width: 1.8, glow: 0)
        roundedRect(Rect2D(x: cx - 3, y: cy - 4.5, width: 6, height: 5), fill: .clear,
                        cornerRadius: 0.5, border: fg, borderWidth: 1.4)
        line(from: Point2D(x: cx - 5, y: cy + 0.8), to: Point2D(x: cx + 5, y: cy + 0.8),
                 color: fg, width: 1.6, glow: 0)
        line(from: Point2D(x: cx, y: cy + 0.8), to: Point2D(x: cx, y: cy + 5.5),
                 color: fg, width: 1.6, glow: 0)
    }
}
