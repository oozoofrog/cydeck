import AppKit
import Combine
import CydeckCore
import Swiftal

/// The independently timed channels of the panel screen transitions.
enum PanelTransitionChannel: Int, CaseIterable, Sendable, Codable {
    case implantBlend, selectionPulse, inspector, telemetry, processTab
    case traceReveal, orphanReveal
    // 7 was the settings sheet. The motion file of a running older version uses these numbers.
    case starBlend = 8, tierScramble, overload
    /// Causal Z-strata switch (and the `0.12 s` Z0 return before a HUD collapse).
    case stratum

    var duration: Double {
        switch self {
        case .implantBlend: Motion.implantBlend
        case .selectionPulse: Motion.selectionPulse
        case .inspector: Motion.inspector
        case .telemetry: Motion.telemetry
        case .processTab: Motion.processTab
        case .traceReveal: Motion.traceReveal
        case .orphanReveal: Motion.orphanReveal
        case .starBlend: Motion.starFlash
        case .tierScramble: Motion.tierScramble
        case .overload: CRTMath.impactDuration
        case .stratum: Motion.stratum
        }
    }

    /// Mode, tab and overload channels drive the Sandevistan hue trail while they move.
    var drivesSandevistan: Bool { self == .implantBlend || self == .processTab || self == .overload }
}

/// Pure, clock-injected interpolation state shared by every panel transition.
struct PanelTransitionTimeline: Equatable, Sendable, Codable {
    struct Track: Equatable, Sendable, Codable {
        var from: Float
        var to: Float
        var start: Double
        var duration: Double
        /// Quintic in-out (smootherstep) instead of ease-out cubic: the INTERNAL ↔ IMPLANTS choreography reads
        /// its phases off the eased value, so it needs a symmetric curve. A load gauge starts and stops as gently.
        var quintic = false

        func progress(at now: Double) -> Float {
            guard duration > 0 else { return 1 }
            return Float(min(1, max(0, (now - start) / duration)))
        }

        /// Ease-out cubic (or quintic in-out); exactly `to` once finished.
        func value(at now: Double) -> Float {
            let p = progress(at: now)
            guard p < 1 else { return to }
            let eased = quintic ? p * p * p * (p * (p * 6 - 15) + 10) : 1 - pow(1 - p, 3)
            return from + (to - from) * eased
        }
    }

    private(set) var tracks: [PanelTransitionChannel: Track] = [:]

    init() {}

    /// An older version can have saved a channel that no longer exists. Only that track is lost.
    init(from decoder: Decoder) throws {
        var list = try decoder.container(keyedBy: CodingKeys.self).nestedUnkeyedContainer(forKey: .tracks)
        while !list.isAtEnd {
            let channel = PanelTransitionChannel(rawValue: try list.decode(Int.self)), track = try list.decode(Track.self)
            if let channel { tracks[channel] = track }
        }
    }

    private enum CodingKeys: CodingKey { case tracks }

    var isIdle: Bool { tracks.isEmpty }

    mutating func start(_ channel: PanelTransitionChannel, from: Float, to: Float, at now: Double,
                        duration: Double? = nil) {
        tracks[channel] = Track(from: from, to: to, start: now, duration: duration ?? channel.duration,
                                quintic: channel == .implantBlend || channel == .stratum || channel == .telemetry)
    }

    func value(_ channel: PanelTransitionChannel, at now: Double) -> Float? { tracks[channel]?.value(at: now) }

    /// Removes and returns every channel that reached its target at `now`.
    mutating func removeFinished(at now: Double) -> [PanelTransitionChannel] {
        let done = tracks.filter { $0.value.progress(at: now) >= 1 }.map(\.key).sorted { $0.rawValue < $1.rawValue }
        for channel in done { tracks[channel] = nil }
        return done
    }

    mutating func removeAll() { tracks.removeAll() }

    mutating func cancel(_ channel: PanelTransitionChannel) { tracks[channel] = nil }

    func sandevistan(at now: Double) -> Float {
        tracks.filter { $0.key.drivesSandevistan }.map { track -> Float in
            let p = track.value.progress(at: now)
            return p >= 1 ? 0 : CRTScreenEffect.sandevistanPeak * Float(sin(Double(p) * .pi))
        }.max() ?? 0
    }
}

@MainActor
final class PanelHost {
    let crt: CRTController
    var isClosingCRT: Bool { crt.isClosing }
    let controller = NSViewController()
    let standalone: Bool
    let bezelless: Bool
    private(set) var swiftalHostView: SwiftalHostView?
    private let id: String
    private let processes: SwiftalProcessController
    private var streams: SwiftalPanelChartStreams?
    let numericStreams = CydeckNumericStreams()
    /// The Main Panel inside the one deck view (`nil` while compact: no panel exposure, no process sampling).
    private var root: Signal<SwiftalMainPanelView?>?
    /// Expansion, compact HUD and flight geometry of the one deck view (see `SwiftalDeckView`).
    /// Read by the one live surface. Replaced on retire so a retired engine never observes another write.
    private var deckSignal = Signal(SwiftalDeckLayer())
    private(set) var deck = SwiftalDeckLayer()
    var onMotionChange: (@MainActor () -> Void)?
    private(set) var activeCRT: CRTTransition?
    private var cameraReturns: [CameraTransition] = []

    func motionSnapshot() -> PanelMotion {
        PanelMotion(stratum: viewModel.stratum, metric: viewModel.metric,
                    anatomy: viewModel.anatomyMode, implant: viewModel.selectedImplant, tab: processes.state.peek().tab,
                    scroll: scrollOffsets,
                    rotors: rotors, cameraReturns: cameraReturns,
                    boot: bootEpoch, results: resultEpochs, tier: tierScrambleEpoch, impact: impactLimiter,
                    blend: implantBlend, channels: timeline, values: transitions,
                    telemetryFrom: telemetryFrom, telemetryTo: telemetryTo, strainFrom: strainFrom, strainTo: strainTo)
    }

    /// Seed the first scene before attachment. Finishing an elapsed channel only resolves its
    /// visual endpoint. There are no action closures or sounds to run a second time.
    func restoreMotion(_ saved: PanelMotion, at time: Double, expanded: Bool) {
        viewModel.restoreSelection(saved)
        var process = processes.state.peek()
        process.tab = saved.tab
        processes.state.value = process
        scrollOffsets = saved.scroll
        rotors = saved.rotors
        impactLimiter = allowsCRT ? saved.impact : CRTImpactLimiter()
        implantBlend = viewModel.anatomyMode == .implants ? 1 : 0
        guard expanded, !theme.options.reduceMotion else { return }
        func active(_ start: Double?, _ duration: Double) -> Double? {
            guard let start, start <= time, time < start + duration else { return nil }
            return start
        }
        cameraReturns = saved.cameraReturns.filter {
            !$0.timeline.repeats && PanelSpatial.parallaxViewports.contains($0.viewportID)
                && active($0.timeline.startTime, Motion.parallaxReturn) != nil
        }
        bootEpoch = allowsCRT ? active(saved.boot, Motion.decode) : nil
        resultEpochs = saved.results.compactMapValues { active($0, Motion.resultRise + Motion.resultDecay) }
        tierScrambleEpoch = allowsCRT ? active(saved.tier, Motion.tierScramble) : nil
        implantBlend = saved.blend
        timeline = saved.channels
        transitions = saved.values
        if !allowsCRT {
            timeline.cancel(.tierScramble)
            timeline.cancel(.overload)
            transitions.tierScramble = 1
            transitions.empEpoch = nil
        } else {
            transitions.empEpoch = active(transitions.empEpoch, Motion.empShockwave)
        }
        transitions.starFlashEpoch = active(transitions.starFlashEpoch, Motion.starFlash)
        telemetryFrom = saved.telemetryFrom
        telemetryTo = saved.telemetryTo
        strainFrom = saved.strainFrom
        strainTo = saved.strainTo
        stepTransitions(at: time)
    }

    func resumeCRT(_ effect: CRTTransition, completion: (@MainActor () -> Void)? = nil) {
        guard allowsCRT else {
            if effect.kind == .powerOff { completion?() }
            return
        }
        guard effect.timeline.startTime + Double(effect.timeline.duration) > clock(),
              !theme.options.reduceMotion, isExposed else { completion?(); return }
        play(effect.kind, resuming: effect)
        if effect.kind == .powerOff, let completion {
            crt.playTurnOff(startedAt: effect.timeline.startTime, completion: completion)
        }
    }

    private func checkpointScroll() {
        guard onMotionChange != nil, swiftalHostView != nil, isExposed else { return }
        rememberScroll()
        onMotionChange?()
    }

    var onUpdate: (@MainActor (UpdateNotice) -> Void)?
    var onDismissUpdate: (@MainActor () -> Void)?
    var onSurfaceBecameVisible: (@MainActor () -> Void)?
    var onUpdatePresentationChange: (@MainActor () -> Void)?
    var onCompactUpdate: (@MainActor () -> Void)?
    var onUpdateAppearanceChange: (@MainActor () -> Void)?
    /// The ALT update overlay (CYDECK theme only).
    var altUpdate: UpdateNotice? { appearance.usesAltUpdates ? softwareUpdate : nil }
    /// The mechanical 6 o'Clock PTO Service Bay update (DEM theme only).
    var demUpdate: UpdateNotice? { appearance.usesMechanicalUpdates ? softwareUpdate : nil }
    var updateOwnsInput: Bool {
        if altUpdate?.ownsInput == true { return true }
        guard let dem = demUpdate else { return false }
        return dem.transit != nil || dem.phase == .installing || dem.phase == .restarting
    }
    private var publishedUpdateInput = false
    var softwareUpdate: UpdateNotice? {
        didSet {
            guard oldValue != softwareUpdate else { return }
            refreshUpdate(from: oldValue)
        }
    }

    func updateAppearanceChanged() {
        guard let softwareUpdate else { return }
        refreshUpdate(from: softwareUpdate)
        onUpdateAppearanceChange?()
    }

    private func refreshUpdate(from previousNotice: UpdateNotice?) {
        if updateOwnsInput { settleTheme() }
        if previousNotice?.phase == .ready { focusInstallTarget(false, animated: false) }
        let hadDEMBay = appearance == .dem && previousNotice != nil
        let hasDEMBay = demUpdate != nil
        if hasDEMBay && (historyPlinth != nil || historyBay != nil) {
            forgetPlinth()
            historyBay = nil
        }
        // Ownership also changes with the theme, while the notice stays the same.
        if publishedUpdateInput != updateOwnsInput {
            publishedUpdateInput = updateOwnsInput
            if updateOwnsInput { clearPointerEffects() }
            if bezelless && standalone && embedded == nil {
                swiftalHostView?.allowsWindowDrag = !updateOwnsInput
            }
            onUpdatePresentationChange?()
        }
        if appearance == .dem && hadDEMBay != hasDEMBay {
            applyHistoryBaySize()
        }
        if appearance == .dem {
            if case .departing = demUpdate?.transit {
                if case .departing = previousNotice?.transit {
                    // Already folding into replacement
                } else if !effectiveDisplayOptions.still {
                    beginDEMUpdateDepart()
                }
            } else if case .arriving = demUpdate?.transit {
                // Arrival rise is driven by beginDEMUpdateArrival() / finishDEMUpdateArrival().
            } else if assembly != nil {
                // Leaving .departing/.arriving (e.g. failed commit recovery or dismiss) restores the board.
                assembly = nil
            }
        }
        syncWindowShadow()
        if deck.isCompact { onCompactUpdate?() } else { render() }
        if altUpdate?.canInstall == true { refreshInstallHover() }
    }

    /// Folds the upper DEM watch caliber inward into its central shaft as the replacement install commits.
    private func beginDEMUpdateDepart() {
        guard appearance == .dem, !effectiveDisplayOptions.still else { return }
        assembly = HistoryAssembly(stands: true)
        render()
        guard let host = swiftalHostView else { return }
        let now = GPUMotionClock.now()
        let board = HistoryBoard(appliedData?.screen.sample)
        for flight in HistoryAssembly.flights(rising: false, board: board, bay: false, at: now) {
            host.playSpatialTransition(flight)
        }
        quicken(until: now + HistoryAssembly.foldDuration + 0.05)
    }

    /// Starts the new DEM process's caliber rise outward from the central shaft on update arrival.
    func beginDEMUpdateArrival() {
        guard appearance == .dem, !effectiveDisplayOptions.still else { return }
        assembly = HistoryAssembly(stands: false)
        render()
        guard let host = swiftalHostView else { return }
        let now = GPUMotionClock.now()
        let board = HistoryBoard(appliedData?.screen.sample)
        for flight in HistoryAssembly.flights(rising: true, board: board, bay: false, at: now) {
            host.playSpatialTransition(flight)
        }
        quicken(until: now + HistoryAssembly.riseDuration + 0.05)
    }

    func finishDEMUpdateArrival() {
        guard assembly != nil else { return }
        assembly = nil
        render()
    }

    /// Compact HUD press (VoiceOver / keyboard on the `cydeck.overlay` button): the deck expands.
    var onOpenPanel: (@MainActor () -> Void)?
    /// One phase-continuous rotor bank for the HUD, the flight and the panel: fans never jump phase.
    private var rotors = FanRotorBank()
    private var trains = HistoryTrains()
    private var figures = HistoryFigures()
    /// A core of the DEM board stands at `100 %` and its movement runs away, also in Low Power Mode.
    private var runsAway = false
    /// Start of a beat of the DEM escapements while they show, and how far the beat had gone when they were covered.
    private var beatEpoch = 0.0, heldBeat = 0.0
    /// Angles of runaway core rings captured at detach so occlusion resumes their phase (`ANI-008`).
    private var heldRunaways: [String: [HistoryMovement.Part: Float]] = [:]
    private var allowsCRT: Bool { appearance.allowsCRT && !lowPower }
    private var transitionID: UInt64 = 0
    private var transition: CRTTransitionKind?
    // Low-Load Visual Language: the expanded panel's tier and drive pace (the deck owns the compact HUD's).
    private var pace = LoadPace()
    private(set) var loadTier: LoadTier = .active
    var paceLevel: Int { pace.level ?? LoadPace.nominal }
    /// Effective display options for this panel, stamping `lowPower` and preserving an upstream `.stasis` load.
    var effectiveDisplayOptions: DisplayOptions {
        var options = theme.options
        options.lowPower = lowPower
        options.load = (theme.options.reduceMotion || lowPower || theme.options.load == .stasis) ? .stasis : .active
        return options
    }
    /// macOS Low Power Mode, pushed by the deck that owns this panel.
    var lowPower = false {
        didSet {
            guard lowPower != oldValue else { return }
            if lowPower {
                settleTheme()
                settlePlinth()
                cancelTransition()
                settleTransitions()
                bootEpoch = nil
                collaborationTracker?.dropActiveCues()
                collaborationCues.dropActiveCues()
                requestTracker?.dropActive()
                clearCollaborationMotionLayers()
                if appearance == .dem { clearPointerEffects() }
                if crt.isClosing { crt.snapClosed() }
                else if shown { crt.snapOpen() }
            }
            syncWindowShadow()
            render()
            updateEffect()
            onUpdateAppearanceChange?()
        }
    }
    private var bootEpoch: Double?
    private var resultEpochs: [AgentTarget: Double] = [:]
    /// Exposed-only collaboration cue tracker. Nil at zero exposure (zero streams/allocations while closed).
    private var collaborationTracker: CollaborationCueTracker?
    private var collaborationCues = CollaborationCueBatch.empty
    /// What agents ask for, on the CYDECK instruments. Nil at zero exposure, like the cue tracker.
    private(set) var requestTracker: AgentRequestTracker?
    /// When Alt was put on the panel for a request, and when she comes and goes there. All on the GPU clock.
    private(set) var altPresence: (first: Double, since: Double, until: Double)?
    /// Last applied DEM mechanical repeater transition signature (`history.req.*`) to avoid redundant GPU plays.
    private var lastHistoryRequestSignature: String = ""
    private(set) var lastPlayedHistoryRequestTransitions: [SpatialTransition] = []
    private(set) var handsReady = false
    private var handsLoad: Task<Void, Never>?
    /// Union of every `collab.*` GPU layer ID played since the last clear so priority upgrades (e.g. inbound -> fault)
    /// are all cancelled together on boot change, theme change, or static transition.
    private(set) var activeCollaborationLayerIDs: Set<String> = []
    /// Diagnostic counters/records for deterministic regression verification (zero overhead in production).
    private(set) var lastPlayedCollaborationTransitions: [SpatialTransition] = []
    private(set) var lastClearedCollaborationLayerIDs: Set<String> = []
    private(set) var collaborationLayerClearCount = 0
    private(set) var rootReplacementCount = 0
    private let viewModel: PanelViewModel
    /// Only tests set this: it stands in for the window and the app, and nothing plays or is stored.
    struct EmbeddedActions {
        let collapse: @MainActor () -> Void
        let unavailable: @MainActor () -> Void
    }
    private let embedded: EmbeddedActions?
    private func playSound(_ cue: CyberSoundCue) {
        if embedded == nil { CyberSoundPlayer.shared.play(cue) }
    }
    private var theme: Theme
    private var dimensions: CGSize
    static let gitHubRepositoryURL = GitHubStarService.repositoryURL
    private let openSettingsWindow: () -> Void
    private let confirm: (PanelHost, AgentTarget) -> Void
    private let terminate: (PanelHost, OrphanReport.Row) -> Void
    private let openURL: (URL) -> Void
    private let starRepository: (@escaping @MainActor @Sendable (GitHubStarOutcome) -> Void) -> Void
    private let starDefaults: UserDefaults
    private let traceClose: (String) -> Void
    private var updates: AnyCancellable?
    private var exposure: Exposure?
    /// A confirmation dialog of this host is on its way or on screen.
    private var dialogPending = false
    /// Per-stratum scroll memory, so a `Z1` offset never leaks onto `Z0` or `Z2` (also across host re-creation).
    private var scrollOffsets: [PanelStratum: Float] = [:]
    /// The theme on the screen. During a change it is the old one until the screen has left.
    var appearance: PanelAppearance { viewModel.appearance }
    var chosenAppearance: PanelAppearance { viewModel.chosenAppearance }
    /// The running change of theme (`nil` at rest).
    private(set) var shift: ThemeShift?
    private var shiftTask: Task<Void, Never>?
    private var assembly: HistoryAssembly?
    /// DEM was chosen while the panel was closed. The machine rises when the panel opens.
    private var risesOnOpen = false
    /// The deck answers whether its window can take part in a change of theme. A panel without a deck changes at once.
    var allowsThemeShift: @MainActor () -> Bool = { false }
    /// The panel shows the other theme now, and only the hot point is visible. The deck fits its window.
    var onThemeChange: (@MainActor () -> Void)?
    /// Runs once the running stratum rise settles (the HUD collapse waits on the Z0 return).
    private var stratumCompletion: (@MainActor () -> Void)?
    private var layoutFocusTask: Task<Void, Never>?
    private var focusRequest: FocusRequest?
    private var applicationHidden = false
    private var minimizing = false
    private var away = false
    private var wantsImmediateSample = false
    private var hideSharedElements = false
    private var implantBlend: Float = 0
    // One shared short-lived interpolation task drives all 11 transitions; nil when settled.
    private var transitions = SwiftalPanelTransitions.settled
    private var timeline = PanelTransitionTimeline()
    private var transitionTask: Task<Void, Never>?
    private let panelFPSOverride: Int?
    /// The DEM board only turns its slow wheels.
    private var calmBoard = false
    /// The clock of the DEM board counts its minutes from this day.
    private let openedAt = Date()
    private var quickUntil = 0.0
    private var quickTask: Task<Void, Never>?
    private var historyBay: HistoryBayState?
    /// The panel was covered while a bay closed. The window still has the height of the bay.
    private var lostBay = false
    private var pendingHistoryZone: MetricID?
    private var bayTransitionTask: Task<Void, Never>?
    private var historyBayGeneration: UInt64 = 0
    /// The DEM screen under the board. Only one of the bay and the plinth is open.
    private var historyPlinth: HistoryPlinthState?
    private struct PlinthRequest {
        let screen: HistoryPlinthScreen
        var focus: String?
        var traced = false
    }
    /// Comes after the present screen has folded.
    private var nextPlinth: PlinthRequest?
    private var plinthTask: Task<Void, Never>?
    /// The next process screen of the DEM theme shows the leftovers instead of the scales.
    private var awaitsLeftovers = false
    private var telemetryFrom: [MetricID: Float] = [:]
    private var telemetryTo: [MetricID: Float] = [:]
    private var strainFrom: Float = 0
    private var strainTo: Float = 0
    private var lastProcessState: SwiftalProcessPanelState?
    private var lastStrain: (fault: ComponentFault, tier: StrainTier)?
    private var impactLimiter = CRTImpactLimiter()
    private var overloadDynamics = OverloadDynamics()
    private var overloadDynamicsPrimed = false
    private var lastAltGhostTransitionKey: String?
    var overloadDynamicsSnapshot: OverloadDynamicsSnapshot? { overloadDynamicsPrimed ? overloadDynamics.snapshot : nil }
    private(set) var tierScrambleEpoch: Double?
    private var orphanCardShown = false
    private let clock: () -> Double
    /// nil means the shared context. A test that counts atlas work or bytes needs its own, because every host shares the atlas.
    private let context: SwiftalMetalContext?
    private(set) var gitHubStarState: GitHubStarState

    weak var window: NSWindow? {
        didSet {
            (window as? CydeckDeckPanel)?.shortcutHandler = { [weak self] event in self?.handleShortcut(event) ?? false }
        }
    }
    /// The deck owns the window frame (HUD frame at rest, panel frame expanded); plain hosts size their window.
    /// A deck-owned controller must not publish `preferredContentSize`: AppKit turns it into priority-501 size
    /// constraints that would resize the compact HUD window to the panel size when it orders front.
    var managesWindowSize = true {
        didSet { controller.preferredContentSize = managesWindowSize ? dimensions : .zero }
    }
    private(set) var shown = false
    private(set) var presentation: UInt64 = 0
    var isExposed: Bool { exposure?.isCurrent == true }
    var size: CGSize { dimensions }
    var selectedMetric: MetricID { viewModel.metric }
    var anatomyMode: AnatomyMode { viewModel.anatomyMode }
    var selectedImplant: ImplantSlotID { viewModel.selectedImplant }
    var stratum: PanelStratum { viewModel.stratum }
    var activeHistoryZone: MetricID? { historyBay?.zone }
    var activeHistoryBay: HistoryBayState? { historyBay }
    var activeHistoryPlinth: HistoryPlinthState? { historyPlinth }
    var breadcrumbs: [PanelCrumb] { viewModel.crumbs }
    /// Remembered scroll offset of a stratum (live for the active one).
    func scrollOffset(for stratum: PanelStratum) -> Float {
        if stratum == viewModel.stratum, let host = swiftalHostView {
            return host.engine.scrollOffset(forRegion: stratum.scrollRegion).y
        }
        return scrollOffsets[stratum] ?? 0
    }
    var currentImplantBlend: Float { implantBlend }
    var currentTransitions: SwiftalPanelTransitions { transitions }
    var processController: SwiftalProcessController { processes }
    var isTransitionTaskRunning: Bool { transitionTask != nil }
    var lastImpactTime: Double? { impactLimiter.lastFire }
    var currentEmpEpoch: Double? { transitions.empEpoch }
    private(set) var impactCount = 0
    var currentFanRotors: [GPURotor] { rotors.rotors }
    /// Shared-element hiding: explicit (`setHideSharedElements`) or while the deck flies (the deck view draws them).
    private var hidesShared: Bool { hideSharedElements || deck.isFlying }
    var appliedData: PanelData? { viewModel.appliedData }
    private(set) var appliedFocusRequest: FocusRequest?
    private var parallaxTracker: PanelParallaxTracker?
    /// Current hover head shift of the panel's spatial viewports (pt, Y down).
    private(set) var parallaxOffset: SIMD2<Float> = .zero
    /// GPU proximity-focus & Kiroshi reticle driver (zero layout passes on pointer motion).
    private let proximityFocus = ProximityFocusController()
    private(set) var installFocused = false
    private var pointerRevision: UInt64 = 0
    var hoveredFocusKey: String? { proximityFocus.hoveredFocusKey }

    init(id: String, model: PanelModel, theme: Theme,
         embedded: EmbeddedActions? = nil,
         standalone: Bool = false,
         bezelless: Bool = false,
         crt: CRTController? = nil,
         traceClose: @escaping (String) -> Void = { PanelTrace.event("Close start", $0) },
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         starRepository: @escaping (@escaping @MainActor @Sendable (GitHubStarOutcome) -> Void) -> Void = { GitHubStarService.live.star(completion: $0) },
         starDefaults: UserDefaults = .standard,
         processDefaults: UserDefaults? = nil,
         clock: @escaping () -> Double = { GPUMotionClock.now() },
         environment: [String: String] = ProcessInfo.processInfo.environment,
         context: SwiftalMetalContext? = nil,
         openSettings: @escaping () -> Void = {},
         confirm: @escaping (PanelHost, AgentTarget) -> Void,
         terminate: @escaping (PanelHost, OrphanReport.Row) -> Void = { _, _ in }) {
        self.clock = clock
        panelFPSOverride = Self.configuredPanelFPS(from: environment)
        self.context = context
        self.standalone = standalone
        self.bezelless = standalone || bezelless
        viewModel = PanelViewModel(model: model)
        self.embedded = embedded
        processes = SwiftalProcessController(defaults: embedded == nil ? (processDefaults ?? .standard) : nil)
        let crt = crt ?? CRTController()
        self.crt = crt
        self.theme = theme
        crt.reduceMotion = theme.options.reduceMotion
        openSettingsWindow = openSettings
        self.confirm = confirm
        self.terminate = terminate
        self.openURL = openURL
        self.starRepository = starRepository
        self.starDefaults = starDefaults
        self.gitHubStarState = starDefaults.bool(forKey: GitHubStarService.starredDefaultsKey) ? .starred : .idle
        self.traceClose = traceClose
        self.id = id
        dimensions = S.fit(CGSize(width: S.panelWidth, height: S.panelHeight), on: NSScreen.main)
        controller.view = NSView(frame: CGRect(origin: .zero, size: dimensions))
        controller.view.wantsLayer = true
        controller.preferredContentSize = dimensions
        processes.onChange = { [weak self] next in
            Task { @MainActor [weak self] in self?.processChanged(next) }
        }
    }

    func open(on screen: NSScreen?, suppressCRTTransition: Bool = false) {
        followTheme()
        if gitHubStarState != .starring {
            gitHubStarState = starDefaults.bool(forKey: GitHubStarService.starredDefaultsKey) ? .starred : .idle
        }
        resize(on: screen)
        wantsImmediateSample = true
        guard !shown || crt.isClosing else { return }
        minimizing = false
        if !shown {
            shown = true
            presentation += 1
            if !suppressCRTTransition { bootEpoch = nil }
        }
        if suppressCRTTransition || !allowsCRT {
            crt.snapOpen()
            return
        }
        crt.playTurnOn()
        if isExposed { play(.powerOn) }
        playSound(.crtOn)
    }

    /// Blanks the panel's own bezel and shared anatomy elements so the deck view's single bezel and shared
    /// components draw them (zero double-draw). The deck flight does this by itself (`deck.isFlying`).
    func setHideSharedElements(_ hidden: Bool) {
        guard hideSharedElements != hidden else { return }
        hideSharedElements = hidden
        // The flight hands off at zero head shift so both bezels and every stratum land pixel-exact.
        if hidden { clearPointerEffects() }
        render()
        swiftalHostView?.engine.startLayout()
    }

    /// Exact `Z0 SYS` shared-element destinations, laid out once on a throwaway engine from the live panel state
    /// (never a pass on the live host, so steady motion keeps `0` layout passes).
    func extractMorphTargets() async -> MorphTargets {
        guard let data = appliedData, let streams else { return MorphTargets.extract(from: nil, panelSize: dimensions) }
        var state = makeState(data)
        state.hideSharedElements = false
        state.bootEpoch = nil
        state.fanRotors = rotors.rotors
        let view = SwiftalMainPanelView(state: state, streams: streams)
        let viewport = Size2D(width: Float(dimensions.width), height: Float(dimensions.height))
        let scene = await SwiftalEngine(root: view, viewport: viewport).buildScene()
        return MorphTargets.extract(from: scene, panelSize: dimensions)
    }

    // MARK: - Deck (one window, one host, one view)

    /// WindowServer can keep the old outline after the Metal bezel breaks up.
    /// Change the shadow on state transitions only, never on an animation tick.
    func syncWindowShadow() {
        guard let window = window as? CydeckDeckPanel else { return }
        let dissolving = altUpdate?.holdsScreen(effectiveDisplayOptions) == true
        let enabled = !deck.isFlying && !dissolving && shift == nil
        if window.hasShadow != enabled { window.hasShadow = enabled }
    }

    /// Writes the deck layer. Expansion frames are one cheap signal write; crossing into or out of a flight also
    /// re-renders the panel once (its own bezel and shared elements hand over to the deck view).
    func setDeck(_ next: SwiftalDeckLayer) {
        if let hud = next.hud {
            numericStreams.update(hud: hud.presentation, options: hud.theme.options)
        }
        let flying = deck.isFlying, compact = deck.isCompact
        let rendered = deckSignal.peek()
        let skipCompactLayout = swiftalHostView != nil
            && CydeckNumericStreams.canSkipCompactHUDLayout(from: rendered, to: next)
        deck = next
        if !skipCompactLayout && rendered != next { deckSignal.value = next }
        if next.isFlying != flying || next.isCompact != compact {
            if next.isFlying { clearPointerEffects() }
            render()
            if !next.isFlying && altUpdate?.canInstall == true { refreshInstallHover() }
        } else if next.isFlying {
            updateEffect()
        }
    }

    /// Compact HUD fan rotors from the shared bank (rebased on the HUD's readings: zero phase jump at handoff).
    func hudFanRotors(fanCount: Int, readings: CutawayReadings, allowMotion: Bool, blades: Int) -> [GPURotor] {
        let before = rotors
        rotors.update(fanCount: fanCount, readings: readings, allowMotion: allowMotion, blades: blades)
        if before != rotors { onMotionChange?() }
        return rotors.rotors
    }

    func freezeFanRotors() { rotors.freeze(at: GPUMotionClock.now()) }

    /// Compact deck: the one host view renders the HUD with no panel exposure (no activity lease, no process
    /// sampling). Returns the host, created on first use.
    @discardableResult
    func attachCompactSurface() -> SwiftalHostView? {
        ensureSurface()
    }

    /// Ends the panel exposure (collapse landed on the HUD) but keeps the single host view for the HUD.
    func endExposureKeepingSurface() {
        guard shown else { return }
        detach(closing: true, retireSurface: false)
        if crt.isClosing { crt.snapOpen() }
        if crt.phase != .off { crt.snapClosed() }
    }

    /// Retires the single host view (`0 bytes` GPU retained). The deck calls this once the HUD is off and the
    /// panel closed.
    func retireSurface() {
        cancelAgentContextMenu()
        processes.abortScrub()
        if shown { close() }
        guard let host = swiftalHostView else { return }
        focusInstallTarget(false, animated: false)
        parallaxTracker?.detach()
        parallaxTracker = nil
        proximityFocus.resetState()
        swiftalHostView = nil
        host.retire()
        root = nil
        deckSignal = Signal(deck)
    }

    func requestClose(completion: @escaping @MainActor () -> Void) {
        guard shown else { completion(); return }
        guard allowsCRT else {
            cancelTransition()
            crt.snapClosed()
            completion()
            return
        }
        if !crt.isClosing {
            playSound(.crtOff)
            play(.powerOff)
        }
        crt.playTurnOff(completion: completion)
    }

    func close() {
        guard shown else { return }
        detach(closing: true)
        // A native close supersedes pending delegate callbacks.
        if crt.isClosing { crt.snapOpen() }
        if crt.phase != .off { crt.snapClosed() }
    }

    func setApplicationHidden(_ hidden: Bool) {
        if hidden {
            detach { applicationHidden = true }
            return
        }
        applicationHidden = hidden
        reconcile()
    }

    func setMinimizing(_ minimizing: Bool) {
        if minimizing {
            detach { self.minimizing = true }
            return
        }
        self.minimizing = false
        wantsImmediateSample = true
        reconcile()
    }

    /// The display sleeps, or another user session is in front. AppKit can still call the window visible then.
    func setAway(_ away: Bool) {
        guard self.away != away else { return }
        if away {
            detach { self.away = true }
            return
        }
        self.away = false
        wantsImmediateSample = shown
        reconcile()
    }

    func resize(on screen: NSScreen?) {
        // The slide of a running theme change fits one window size only.
        if shift != nil, fittingSize(on: screen) != dimensions { settleTheme() }
        resize(to: fittingSize(on: screen))
    }

    /// Updates `dimensions` for `screen` without mutating the Swiftal root yet, so `DeckHost.fitPanelWindow()`
    /// can resize the window and `CAMetalLayer.drawableSize` before publishing the new scene.
    func prepareResize(on screen: NSScreen?) -> CGSize {
        let target = fittingSize(on: screen)
        if shift != nil, target != dimensions { settleTheme() }
        guard dimensions != target else { return target }
        dimensions = target
        if managesWindowSize {
            controller.preferredContentSize = target
            controller.view.frame.size = target
        }
        return target
    }

    /// Publishes the current panel state into the Swiftal root view (used after `prepareResize(on:)`).
    func syncSurface() {
        render()
    }

    private func fittingSize(on screen: NSScreen?) -> CGSize {
        // DEM shows the board alone, or expanded with a B2 process bay, a 240 pt plinth bay, or the 6 o'Clock update bay.
        let demHeight: CGFloat
        if let plinth = historyPlinth {
            demHeight = HistoryPlinth.panelHeight(screen: plinth.screen, process: processes.state.peek(), data: appliedData)
        } else if historyBay != nil {
            demHeight = HistoryProcessBayGeometry.expandedPanelHeight
        } else if demUpdate != nil {
            demHeight = HistoryUpdateBay.panelHeight
        } else {
            demHeight = HistoryBoard.panelHeight
        }
        return S.fit(CGSize(width: S.panelWidth, height: appearance == .dem ? demHeight : S.panelHeight), on: screen)
    }

    /// Optional test hook allowing unit tests to inspect and invoke constructed `AGENT` context menus without blocking on popup.
    var onAgentContextMenu: (@MainActor (AgentTarget, NSMenu) -> Bool)?
    /// Currently tracking native `AGENT` context menu (cancelled cleanly on close/detach/retire).
    private(set) var activeAgentMenu: NSMenu?
    /// Retains active context menu target bridges strictly for the active menu tracking session.
    private var contextMenuTargets: [AgentContextMenuTarget] = []

    /// Cancels any active `AGENT` context menu tracking and drops its retained target bridges immediately.
    func cancelAgentContextMenu() {
        activeAgentMenu?.cancelTracking()
        activeAgentMenu = nil
        contextMenuTargets = []
    }

    /// The deck owns the window, so it applies the new content size and calls `resize(on:)` back.
    var onContentSizeChange: (@MainActor () -> Void)?

    /// Panel size for a display (`resize(on:)`) or an explicit short display.
    func resize(to new: CGSize) {
        guard dimensions != new else { return }
        dimensions = new
        if managesWindowSize { controller.preferredContentSize = new }
        // The deck owns its window (and content) frame: HUD-sized when compact, panel-sized when expanded.
        if managesWindowSize { controller.view.frame.size = new }
        render()
        if managesWindowSize { window?.setContentSize(new) }
    }

    func settings(_ theme: Theme) {
        if installFocused { focusInstallTarget(false, animated: false) }
        self.theme = theme
        syncWindowShadow()
        crt.reduceMotion = theme.options.reduceMotion
        if theme.options.reduceMotion {
            settleTheme()
            settlePlinth()
            cancelTransition()
            settleTransitions()
            bootEpoch = nil
            clearPointerEffects()
        }
        if CollaborationPresentation.usesStatic(effectiveDisplayOptions) {
            collaborationTracker?.dropActiveCues()
            collaborationCues.dropActiveCues()
            requestTracker?.dropActive()
            clearCollaborationMotionLayers()
        }
        render()
        if altUpdate?.canInstall == true { refreshInstallHover() }
        PanelTrace.event("Display options applied", id)
    }

    func reconcile() {
        guard shown, !applicationHidden, !minimizing, !away, let window, window.isVisible, !window.isMiniaturized, !NSApp.isHidden,
              window.occlusionState.contains(.visible) else {
            detach()
            return
        }
        guard exposure == nil else {
            requestSampleIfNeeded()
            return
        }
        attachExposedContent()
    }

    private func cancelTransition() {
        transition = nil
        activeCRT = nil
        swiftalHostView?.stopCRTTransition()
    }

    private func play(_ kind: CRTTransitionKind, resuming: CRTTransition? = nil) {
        guard allowsCRT, shift == nil, let host = swiftalHostView, !theme.options.reduceMotion, isExposed else { return }
        transitionID &+= 1
        if kind == .impact { impactCount += 1 }
        transition = kind
        updateEffect()
        let effect = resuming ?? CRTMath.transition(kind)
        activeCRT = effect
        onMotionChange?()
        host.playCRTTransition(effect) { [weak self, weak host, transitionID] in
            guard let self, self.swiftalHostView === host, self.transitionID == transitionID,
                  self.transition == kind else { return }
            self.transition = nil
            self.activeCRT = nil
            self.updateEffect()
        }
    }

    private(set) var screenEffect = CRTScreenEffect.off

    private func updateEffect() {
        // Compact: the deck drives the HUD effect and frame policy.
        guard let host = swiftalHostView, let data = appliedData, !deck.isCompact else { return }
        let options = theme.options
        let enabled = allowsCRT && data.screen.crtEffectEnabled
        let power = transition == .powerOn || transition == .powerOff || shift != nil
        let overdrive = data.strain.tier == .cyberpsychosis
        let tear = implantBlend < 0.5 ? Self.schematicTearRect(scene: host.engine.latestScene, size: dimensions,
                                                               scrollOffset: host.scrollOffsetY) : .zero
        var effect: CRTScreenEffect = enabled ? .panel(options: options, launching: false,
                                                       overdrive: overdrive && !power,
                                                       strain: power ? nil : data.strain,
                                                       tearRect: tear, sandevistan: transitions.sandevistan,
                                                       ice: data.screen.iceShield,
                                                       overload: overloadDynamicsSnapshot?.cascade) : .off
        // Blend CRT barrel curvature smoothly from 0 (flat compact HUD) to panel curvature during flight so the
        // top edge never snaps into a curve away from the Liquid Glass backdrop on frame 0.
        if deck.isFlying && enabled {
            let t = SwiftalSharedComponents.clamp01(deck.expansion)
            effect.curvature *= t
            effect.vignette *= t
        }
        // With the screen effect on, Swiftal closes the tube in a way of its own, off the shaft. A theme change keeps the
        // glass and uses the beam of the plain transition, so it looks the same with and without the effect.
        if shift != nil { effect.reduceMotion = true }
        screenEffect = effect
        host.setScreenEffect(effect)
        updateFrameRate()
    }

    static func configuredPanelFPS(from environment: [String: String] = ProcessInfo.processInfo.environment) -> Int? {
        guard let raw = environment["CYDECK_PANEL_FPS"], let fps = Int(raw), (1...120).contains(fps) else { return nil }
        return fps
    }

    private func updateFrameRate() {
        guard let host = swiftalHostView, !deck.isCompact else { return }
        let suspended = theme.options.reduceMotion || lowPower && !runsAway
        host.animationSuspended = suspended
        if deck.isFlying {
            host.frameRatePolicy = .capped(Int(Motion.oneShotFPS))
        } else if suspended {
            host.frameRatePolicy = .onDemand
        } else if let panelFPSOverride {
            host.frameRatePolicy = .capped(panelFPSOverride)
        } else if appearance == .dem {
            // Fast wheels and moving parts need the full cadence to avoid aliasing.
            let calm = calmBoard && shift == nil && transition == nil && timeline.isIdle && GPUMotionClock.now() >= quickUntil
            host.frameRatePolicy = .capped(Int(calm ? HistoryCadence.calmFPS : Motion.loopFPS))
        } else {
            // ThemeShift.Tube allows three frames of Metal lag behind the slide at 60 fps.
            // Brief spike ignition / Alt flicker bursts also quicken to 60 fps while steady Stage 2–4 stays 30 fps (§8.2).
            let burst = shift != nil || transition != nil || GPUMotionClock.now() < quickUntil
            host.frameRatePolicy = .capped(Int(burst ? Motion.loopFPS : Motion.openPanelFPS))
        }
    }

    /// Holds the full 60 fps cadence briefly while a DEM part/camera moves or a CYDECK spike/Alt flicker fires.
    private func quicken(until end: Double) {
        guard end > max(quickUntil, GPUMotionClock.now()) else { return }
        quickUntil = end
        updateFrameRate()
        quickTask?.cancel()
        quickTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end - GPUMotionClock.now())))
            guard !Task.isCancelled else { return }
            self?.updateFrameRate()
        }
    }

    func attachExposedContent(from snapshots: AnyPublisher<ScreenSnapshot, Never>? = nil) {
        guard shown, exposure == nil else { return }
        let token = Exposure()
        exposure = token
        collaborationTracker = CollaborationCueTracker()
        collaborationCues = .empty
        requestTracker = AgentRequestTracker()
        if allowsCRT, case .turningOn = crt.phase, !theme.options.reduceMotion { bootEpoch = GPUMotionClock.now() }
        followTheme()
        if lostBay {
            lostBay = false
            applyHistoryBaySize()
        }
        prepareRise()
        let passBefore = swiftalHostView?.engine.layoutPassCount ?? 0
        let source = snapshots ?? viewModel.snapshots
        updates = source.sink { [weak self] snapshot in
            guard let self, self.exposure === token, token.isCurrent else { return }
            self.apply(snapshot)
        }
        if allowsCRT, case .turningOn = crt.phase { play(.powerOn) }
        if shift != nil {
            if let host = swiftalHostView { ThemeShift.HotPoint.show(on: host, shaft: shaft, after: 0) }
            startWhenReady(after: passBefore)
        }
        if stepTransitions(at: clock()) { ensureTransitionTask() }
        onSurfaceBecameVisible?()
        if let request = focusRequest {
            focusRequest = nil
            applyFocus(request)
        } else if let host = swiftalHostView {
            window?.makeFirstResponder(host.metalView)
        }
        PanelTrace.event("Exposure start", id)
        let sampled = viewModel.setExposed(id, exposed: true)
        requestSampleIfNeeded(alreadyRequested: sampled)
    }

    private func apply(_ snapshot: ScreenSnapshot) {
        followChosenTheme()
        if let streams { streams.update(snapshot) }
        else { streams = SwiftalPanelChartStreams(snapshot) }
        let previousResults = resultEpochs
        for (target, row) in snapshot.registrations {
            if row.message == nil { resultEpochs[target] = nil }
            else if let previous = appliedData, row.resultID != 0,
                    previous.screen.registrations[target]?.resultID != row.resultID {
                resultEpochs[target] = GPUMotionClock.now()
            }
        }
        let previous = appliedData
        let next = viewModel.apply(snapshot)
        let changed = previous.map { $0.screen.panelAppearance != next.screen.panelAppearance } ?? false
        let afterRender = changed ? stratumCompletion : nil
        if changed { resetForAppearanceChange() }
        let staticCollab = CollaborationPresentation.usesStatic(effectiveDisplayOptions)
        loadHands(for: snapshot)
        var pendingCollaborationTransitions: [SpatialTransition] = []
        let gpuNow = GPUMotionClock.now()
        let previewState = makeState(next)
        let carried = next.screen.panelAppearance == .cydeck
            ? previewState.altCarrier != .none
            : previewState.historyRequestMode == .bareBoard
        let showsRequests = !staticCollab
        viewModel.watchActivity(showsRequests)
        requestTracker?.ingest(snapshot, now: Date(), uptimeNS: Proc.nowNs(), gpuNow: gpuNow, animated: showsRequests, carried: carried)
        let requests = requestTracker?.requests.active ?? []
        if var tracker = collaborationTracker {
            let result = tracker.ingest(snapshot.collaboration, nowUptimeNS: Proc.nowNs(),
                                        gpuNow: GPUMotionClock.now(), animated: !staticCollab)
            collaborationTracker = tracker
            if result.bootChanged {
                collaborationCues = .empty
                clearCollaborationMotionLayers()
            }
            if staticCollab {
                collaborationCues.dropActiveCues()
                collaborationCues.lastExchange = result.batch.lastExchange
                clearCollaborationMotionLayers()
            } else {
                // Live animated impulses drive mounted GPU spatial opacity layers directly without replacing root state.
                collaborationCues.lastExchange = result.batch.lastExchange
                // On CYDECK and DEM bare board the request mechanism drives its own arrival and return.
                // Avoid double-pulsing low-priority inbound/outbound cues on the rail/pod while keeping AGENT bay intact.
                let shown = !requests.isEmpty
                    && (result.batch.railCue?.exchange.priority ?? 0) <= 1
                    && (next.screen.panelAppearance == .cydeck || historyPlinth?.screen != .agents)
                if result.acceptedNewCue && !shown {
                    pendingCollaborationTransitions = CollaborationMotionSlot.transitions(
                        for: result.batch,
                        appearance: next.screen.panelAppearance,
                        demChamberOpen: historyPlinth?.screen == .agents,
                        hasSample: next.screen.sample != nil,
                        demTapeMounted: HistoryPlinth.agentShowsTape(data: next)
                    )
                }
            }
        }
        if appearance == .dem, historyPlinth?.screen == .trace, processes.state.peek().tab != .orphan {
            let current = processes.state.peek()
            var normalized = current
            HistoryProcDrilldown.normalize(&normalized, in: next.screen.tree)
            if normalized != current {
                processes.update { $0 = normalized }
            }
        }
        if let previous, !changed { scheduleDataTransitions(from: previous, to: next) }
        else { primeDataTransitions(next) }
        if changed || previousResults != resultEpochs { onMotionChange?() }
        if appearance == .dem, historyPlinth != nil, fittingSize(on: window?.screen ?? NSScreen.main) != dimensions {
            applyHistoryBaySize()
        }
        render()
        for request in requests {
            let until = request.answer == nil ? request.start + request.arrival + AgentRequest.scan : request.end
            if until > gpuNow { quicken(until: until) }
        }
        if !pendingCollaborationTransitions.isEmpty, let host = swiftalHostView {
            for transition in pendingCollaborationTransitions {
                host.playSpatialTransition(transition)
                activeCollaborationLayerIDs.insert(transition.id)
            }
            lastPlayedCollaborationTransitions = pendingCollaborationTransitions
        }
        // Both callbacks may retire the surface or start a new presentation.
        if changed && isClosingCRT { crt.snapClosed() }
        afterRender?()
        PanelTrace.event("Screen update", id)
    }

    private func resetForAppearanceChange() {
        // A change of theme keeps the old screen dark until the new one stands.
        if shift == nil { cancelTransition() } else { (transition, activeCRT) = (nil, nil) }
        swiftalHostView?.setScreenEffect(.off)
        if shown && !isClosingCRT { crt.snapOpen() }

        transitionTask?.cancel()
        transitionTask = nil
        quickTask?.cancel()
        quickTask = nil
        quickUntil = 0
        bayTransitionTask?.cancel()
        bayTransitionTask = nil
        historyBay = nil
        pendingHistoryZone = nil
        viewModel.send(.inspectedZone(nil))
        forgetPlinth()
        heldRunaways.removeAll()
        timeline.removeAll()
        stratumCompletion = nil
        transitions = .settled
        transitions.empEpoch = nil
        transitions.starFlashEpoch = nil
        transitions.sandevistan = 0
        implantBlend = viewModel.anatomyMode == .implants ? 1 : 0
        bootEpoch = nil
        tierScrambleEpoch = nil
        resultEpochs.removeAll()
        collaborationTracker?.dropActiveCues()
        collaborationCues.dropActiveCues()
        requestTracker?.dropActive()
        clearCollaborationMotionLayers()
        overloadDynamics.reset()
        overloadDynamicsPrimed = false
        lastAltGhostTransitionKey = nil
        altPresence = nil
        lastHistoryRequestSignature = ""
        lastPlayedHistoryRequestTransitions = []
        impactLimiter = CRTImpactLimiter()

        layoutFocusTask?.cancel()
        focusRequest = nil
        appliedFocusRequest = nil
        pointerRevision &+= 1
        clearPointerEffects()
        cameraReturns.removeAll()
        scrollOffsets.removeAll()
        clearUpdatePose()
        if let host = swiftalHostView { Self.setScroll(host, stratum.scrollRegion, 0) }
    }

    private func makeState(_ data: PanelData) -> SwiftalPanelState {
        var state = viewModel.makeState(data, theme: theme, size: dimensions)
        state.implantBlend = implantBlend
        state.resultEpochs = resultEpochs
        state.bootEpoch = bootEpoch
        state.standalone = standalone
        state.bezelless = bezelless
        state.hideSharedElements = hidesShared
        state.softwareUpdate = appearance.usesAltUpdates ? altUpdate : demUpdate
        state.gitHubStarState = gitHubStarState
        state.focusedID = swiftalHostView?.focusedID
        state.historyBay = historyBay
        state.historyPlinth = historyPlinth
        state.assembly = assembly
        state.transitions = transitions
        state.collaborationCues = collaborationCues
        state.requests = requestTracker?.requests ?? .init()
        state.handsReady = handsReady
        state.overloadDynamics = overloadDynamicsSnapshot
        return state
    }

    /// Clears every GPU collaboration layer ID played since the last clear once, avoiding redundant wakeups on static ticks.
    private func clearCollaborationMotionLayers() {
        guard !activeCollaborationLayerIDs.isEmpty else { return }
        let toClear = activeCollaborationLayerIDs
        activeCollaborationLayerIDs.removeAll()
        guard let host = swiftalHostView else { return }
        let hidden = Transform3D(opacity: 0, interactive: false)
        for id in toClear.sorted() {
            host.setSpatialTransform(hidden, forLayer: id)
        }
        lastClearedCollaborationLayerIDs = toClear
        collaborationLayerClearCount += 1
    }

    /// Low-Load Visual Language: stamps the tier and the drive pace into the scene's options. Preserves an upstream
    /// `.stasis` load when Reduce Motion and Low Power are both off.
    private func applyLoad(to state: inout SwiftalPanelState) {
        loadTier = (theme.options.reduceMotion || lowPower || theme.options.load == .stasis) ? .stasis : .active
        pace.update(score: state.data.strain.score, at: clock())
        state.theme.options.lowPower = lowPower
        state.theme.options.load = loadTier
        state.theme.options.pace = paceLevel
    }

    private func render() {
        guard let data = appliedData, let streams, let exposure else { return }
        var state = makeState(data)
        applyLoad(to: &state)
        let before = rotors
        let dem = state.isHistoryScreen
        rotors.update(fanCount: dem ? state.readings.fans.count : state.anatomyLayout.fans.count,
                      readings: state.readings, allowMotion: state.animated,
                      blades: dem ? HistoryBoard.bladeCount : SwiftalMacSchematic.bladeCount)
        state.fanRotors = rotors.rotors
        if swiftalHostView == nil {
            // This render makes a new surface, which takes up the beat that the last one had reached.
            beatEpoch = GPUMotionClock.now() - heldBeat
            trains.startBeat(at: beatEpoch)
        }
        if dem {
            let pace = HistoryPace(state)
            runsAway = pace.rear == .runaway
            // The engine shows the same fraction as its tile. A Mac with a battery has no engine.
            let power = state.theme.options.still || state.readings.hasBattery ? nil : state.readings.components[.battery]?.fraction
            let cpu = state.theme.options.still ? nil : state.readings.components[.cpu]?.fraction
            let gpu = state.theme.options.still ? nil : state.readings.components[.gpu].flatMap { $0.available ? $0.fraction : nil }
            let network = state.data.screen.sample.flatMap { $0.isAvailable("network") && !state.theme.options.still ? $0.network : nil }
            let mail = [network?.receivedBytesPerSecond, network?.sentBytesPerSecond].map { HistoryPost.level($0 ?? 0) }
            let disk = state.theme.options.still ? [0, 0] : [state.readings.diskRead, state.readings.diskWrite]
            // A board that opens or that a bay parts shows its new load at once.
            let now = GPUMotionClock.now(), last = root?.peek()?.state
            let eases = state.animated && !state.hideSharedElements && state.isBareBoard && last?.isBareBoard == true
            trains.update(pace, level: paceLevel, power: power, cpu: cpu, gpu: gpu, mail: mail, disk: disk, fans: state.fanRotors, eases: eases, at: now)
            state.trains = trains
            figures.update(HistoryFigures.current(state.readings, state.data.screen.sample,
                                                  plate: HistoryTopProcessPlate.rows(state.data.screen.zoneProcesses, hasBattery: state.readings.hasBattery)))
            state.figures = figures
            state.minute = HistoryClock.minute(at: Date(), since: openedAt)
            calmBoard = !runsAway && HistoryCadence.isCalm(pace, cpu: cpu, level: paceLevel)
            state.looks = eases ? last?.looks ?? [] : []
            // The changes that are over go with the next new scene. They cost no layout pass of their own.
            if let last, last != state {
                trains.settle(at: now)
                state.trains = trains
                if eases { state.looks = HistoryLook.next(after: last, for: state, at: now) }
            }
        } else {
            (runsAway, calmBoard) = (false, false)
        }
        if rotors != before { onMotionChange?() }
        numericStreams.update(panel: state)
        let renderedState = root?.peek()?.state
        let skipLowPowerLayout = renderedState.map {
            CydeckNumericStreams.canSkipLowPowerPanelLayout(from: $0, to: state)
        } ?? false
        if !skipLowPowerLayout && renderedState != state {
            guard let host = ensureSurface(), let root else { return }
            let entering = root.peek() == nil
            root.value = SwiftalMainPanelView(state: state, actions: actions(for: exposure), streams: streams,
                                              numericStreams: numericStreams, processes: processes)
            rootReplacementCount += 1
            if entering {
                restoreScroll(on: host)
                if !cameraReturns.isEmpty { resumeCameras(on: host) }
            }
        }
        syncAltGhostTransition(for: state)
        syncAltRequest(for: state)
        syncHistoryRequest(for: state)
        updateEffect()
    }

    /// Drives DEM's real mechanical repeater inspection layers (`history.req.*`) purely on the GPU.
    private func syncHistoryRequest(for state: SwiftalPanelState) {
        guard let host = swiftalHostView, state.isHistoryScreen else {
            lastHistoryRequestSignature = ""
            return
        }
        let marks = state.demRequestMarks
        let signature = marks.transitionSignature
        guard !signature.isEmpty else {
            lastHistoryRequestSignature = ""
            return
        }
        guard signature != lastHistoryRequestSignature else { return }
        lastHistoryRequestSignature = signature
        let width = Float(state.size.width)
        let fullHeight = Float(state.size.height)
        let railHeight = state.historyPlinth == nil
            ? min(fullHeight, Float(HistoryBoard.watchHeight))
            : min(fullHeight, HistoryPlinth.linkageStageHeight)
        let podLayout = HistoryCasePodsLayout(panelWidth: width, panelHeight: railHeight,
                                              boardTop: HistoryPlinth.boardTop(state))
        let board = HistoryBoard(state.data.screen.sample)
        let moves = HistoryRequestDrive.transitions(for: marks, board: board, podLayout: podLayout,
                                                    podStageSize: Size2D(width: width, height: railHeight))
        for move in moves { host.playSpatialTransition(move) }
        lastPlayedHistoryRequestTransitions = moves
    }

    /// Brings Alt in for a request and takes her out after the last answer, on the GPU clock.
    private func syncAltRequest(for state: SwiftalPanelState) {
        guard let host = swiftalHostView, state.altCarrier == .hands, let presence = state.requestMarks.presence else {
            altPresence = nil
            return
        }
        // She can carry a wait that began before she was there.
        let first = altPresence?.first ?? clock()
        let next = (first: first, since: max(first, presence.since), until: presence.until)
        guard altPresence?.since != next.since || altPresence?.until != next.until else { return }
        altPresence = next
        for move in state.altTransitions(since: next.since, until: next.until) { host.playSpatialTransition(move) }
    }

    /// Loads Alt for the requests as soon as an agent is there. The panel never waits for her.
    private func loadHands(for screen: ScreenSnapshot) {
        guard handsLoad == nil, !handsReady, screen.panelAppearance == .cydeck, !screen.agents.isEmpty else { return }
        handsLoad = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { UpdateRelief.openHands != nil }.value
            self?.handsReady = loaded
        }
    }

    /// Drives the mounted `overload.altGhost` layer purely on the GPU via `SpatialTransition` (zero layout passes).
    private func syncAltGhostTransition(for state: SwiftalPanelState) {
        guard let host = swiftalHostView else { return }
        let budget = state.altGhostBudget
        guard budget.isMounted, state.animated, !state.hideSharedElements else {
            lastAltGhostTransitionKey = nil
            return
        }
        let snap = state.overloadDynamics
        let key = "\(budget.mode)|\(snap?.altFlickerEpoch ?? -1)|\(snap?.altBreachPulseEpoch ?? -1)|\(snap?.altDissolveEpoch ?? -1)"
        guard key != lastAltGhostTransitionKey else { return }
        lastAltGhostTransitionKey = key
        let panelSize = Size2D(width: Float(state.size.width), height: Float(state.size.height))
        if let move = AltOverloadGhostView.panelTransition(for: budget, size: panelSize, startTime: clock()) {
            host.playSpatialTransition(move)
        }
    }

    /// Creates the single `SwiftalHostView` on first use. Its root is the one `SwiftalDeckView`: the compact HUD,
    /// the flight and the Main Panel are all states of that view.
    @discardableResult
    private func ensureSurface() -> SwiftalHostView? {
        if let host = swiftalHostView { return host }
        let panel = Signal<SwiftalMainPanelView?>(nil)
        let deck = deckSignal
        let open: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.onOpenPanel?() }
        }
        let activateUpdate: @Sendable (UpdateNotice) -> Void = { [weak self] notice in
            Task { @MainActor [weak self] in
                guard let self, self.deck.isCompact, self.softwareUpdate == notice else { return }
                self.onUpdate?(notice)
            }
        }
        let numeric = numericStreams
        let host: SwiftalHostView
        do {
            host = try SwiftalHostView(clearColor: .clear,
                                       context: context ?? SwiftalMetalContext.shared()) {
                SwiftalDeckView(layer: deck.value, panel: panel.value, numericStreams: numeric,
                                onOpenPanel: open, onUpdate: activateUpdate)
            }
        } catch {
            NSLog("Cannot initialize Swiftal deck: %@", error.localizedDescription)
            return nil
        }
        host.frame = controller.view.bounds
        host.autoresizingMask = [.width, .height]
        let glides = HistoryGlideDrive(), movements = HistoryMovementDrive(epoch: beatEpoch, runaways: heldRunaways),
            clock = HistoryClockDrive(), partingDrive = HistoryPartingDrive(),
            splitCaliberDrive = HistorySplitCaliberDrive(),
            bayDrive = HistoryProcessBayDrive(), plinthDrive = HistoryPlinthDrive(), plateDrive = HistoryPlateDrive(),
            updateBayDrive = HistoryUpdateBayDrive()
        host.engine.onScenePublished = { [weak self, weak host, weak engine = host.engine] scene in
            guard let engine else { return }
            let now = GPUMotionClock.now(), changes = glides.advance(scene, at: now) + HistoryChange.flights(scene, at: now) + movements.advance(scene, at: now)
                + clock.advance(scene, at: now, seconds: HistoryClock.seconds(at: Date()))
                + partingDrive.advance(scene, at: now)
                + splitCaliberDrive.advance(scene, at: now)
                + bayDrive.advance(scene, at: now) + plinthDrive.advance(scene, at: now)
                + updateBayDrive.advance(scene, at: now) + plateDrive.advance(scene, at: now)
            for change in changes { engine.playSpatialTransition(change) }
            // Heat and the speed of a wheel change so slowly that the calm board keeps its frame rate.
            let end = changes.lazy.filter { !$0.timeline.repeats && !HistoryGlideDrive.isHeavy($0.id) && !$0.id.hasPrefix(HistoryChange.prefix) }.map { $0.timeline.startTime + Double($0.timeline.duration) }.max() ?? now
            if end > now {
                Task { @MainActor [weak self, weak host] in
                    guard let self, let host, self.swiftalHostView === host else { return }
                    self.quicken(until: end)
                }
            }
        }
        host.allowsKeyboardFocus = true
        // Pin CAMetalLayer to top-left from creation so the very first resize (e.g. opening PROC/ALERT/AGENT
        // right after opening the panel from the menu bar, before `configurePanelSurface` runs on occlusion)
        // never squishes the resized drawable into the pre-commit window frame.
        host.layerContentsPlacement = .topLeft
        host.metalView.layerContentsPlacement = .topLeft
        host.metalView.layer?.contentsGravity = .topLeft
        host.metalView.layer?.masksToBounds = true
        if bezelless {
            host.allowsWindowDrag = standalone && embedded == nil && !updateOwnsInput
            host.acceptsFirstMouseClick = true
            host.wantsLayer = true
            host.layer?.cornerRadius = CydeckDeckPanel.cornerRadius
            host.layer?.masksToBounds = true
            host.onEscape = { [weak self] in self?.handleEscape() }
        }
        processes.attach(to: host, hangs: { [weak self] in self?.appearance == .dem }) { [weak self] in self?.appliedData?.screen.tree }
        let previousFocusMove = host.metalView.onFocusMove
        host.metalView.onFocusMove = { [weak self] backwards in
            let moved = previousFocusMove?(backwards) ?? false
            Task { @MainActor [weak self] in self?.syncFocusedID() }
            return moved
        }
        let previousPointerTap = host.metalView.onPointerTap
        host.metalView.onPointerTap = { [weak self] point in
            let handled = previousPointerTap?(point) ?? false
            Task { @MainActor [weak self] in self?.syncFocusedID() }
            return handled
        }
        host.onScrollChange = { [weak self] _ in
            // The CRT tear and proximity focus follow the scrolled layout (input-driven, never a timer).
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateEffect()
                self.checkpointScroll()
                if let pointer = self.proximityFocus.lastPointer {
                    self.pointerMoved(CGPoint(x: CGFloat(pointer.x), y: CGFloat(pointer.y)))
                }
            }
        }
        controller.view.addSubview(host)
        swiftalHostView = host
        installParallaxTracking(on: host)
        root = panel
        if altUpdate?.canInstall == true { refreshInstallHover() }
        if bezelless { window?.invalidateShadow() }
        return host
    }

    /// Restores the remembered per-stratum scroll offsets when the panel enters the deck view.
    private func restoreScroll(on host: SwiftalHostView) {
        let offsets = scrollOffsets.filter { $0.value > 0 }
        guard !offsets.isEmpty else { return }
        for (stratum, offset) in offsets { Self.setScroll(host, stratum.scrollRegion, offset) }
        // Clamped by the first laid-out pass; re-applied once the content exists.
        let token = exposure
        Task { @MainActor [weak self] in
            await host.engine.waitUntilIdle()
            guard let self, self.exposure === token, self.swiftalHostView === host else { return }
            for (stratum, offset) in offsets where self.scrollOffsets[stratum] == offset {
                Self.setScroll(host, stratum.scrollRegion, offset)
            }
        }
    }

    private func actions(for token: Exposure) -> SwiftalPanelActions {
        let run: @Sendable (@escaping @MainActor @Sendable (PanelHost) -> Void) -> Void = { [weak self] action in
            Task { @MainActor [weak self] in
                guard let self, self.exposure === token, token.isCurrent, !self.updateOwnsInput, self.takesInput else { return }
                action(self)
            }
        }
        // The dialog waits in a nested run loop, and that run loop starts no main-actor job while another one is on the
        // stack: from `run` alone, the buttons of the dialog would never end it.
        let runDialog: @Sendable (@escaping @MainActor @Sendable (PanelHost) -> Void) -> Void = { action in
            run { host in
                guard !host.dialogPending else { return }
                host.dialogPending = true
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated {
                        defer { host.dialogPending = false }
                        guard host.exposure === token, token.isCurrent, !host.updateOwnsInput else { return }
                        action(host)
                    }
                }
            }
        }
        let onClose: (@Sendable () -> Void)?
        if standalone {
            onClose = { run { $0.dismissPanel() } }
        } else {
            onClose = nil
        }
        return SwiftalPanelActions(
            onSelectMetric: { metric in run {
                $0.selectMetric(metric)
            } },
            onSelectAnatomyMode: { mode in run {
                $0.setAnatomyMode(mode)
            } },
            onSelectImplant: { slot in run {
                $0.selectImplant(slot)
            } },
            perform: { action, target in run { $0.viewModel.send(.perform(action, target)) } },
            confirm: { target in runDialog { $0.confirm($0, target) } },
            refreshRegistrations: { run { $0.viewModel.send(.refreshRegistrations) } },
            setOverlayOptions: { options in run { $0.viewModel.send(.overlay(options)) } },
            onUpdate: { [weak self] notice in
                Task { @MainActor [weak self] in
                    guard let self, self.exposure === token, token.isCurrent, self.softwareUpdate == notice else { return }
                    self.onUpdate?(notice)
                }
            },
            onDismissUpdate: { run { $0.onDismissUpdate?() } },
            onStarGitHub: { run { host in
                if let embedded = host.embedded { embedded.unavailable() } else { host.triggerGitHubStar() }
            } },
            onClose: onClose,
            onQuit: { run { host in
                if let embedded = host.embedded { embedded.unavailable() } else { NSApp.terminateFromRunLoop() }
            } },
            onTerminateOrphan: { row in runDialog { $0.terminate($0, row) } },
            onToggleCRT: { run { $0.toggleCRT() } },
            onOpenSettings: { run { $0.openSettings() } },
            onSelectStratum: { stratum in run { $0.railSelect(stratum) } },
            onBack: { run { $0.goBack() } },
            onTraceProcess: { pid, token, metric in run { $0.traceProcess(pid, token: token, metric: metric) } },
            onJumpToAgent: { target in run { $0.jumpToAgent(target) } },
            onTraceAgent: { target in run { $0.traceAgent(target) } },
            onToggleHistoryZone: { zone in run { $0.toggleHistoryZone(zone) } },
            onCloseHistoryBay: { run { $0.closeHistoryBay() } },
            onTogglePlinth: { screen in run { $0.togglePlinth(screen) } },
            onClosePlinth: { run { $0.closePlinth() } },
            onShowAgentContextMenu: { target, point in run { $0.showAgentContextMenu(target, at: point) } })
    }

    @MainActor
    private final class AgentContextMenuTarget: NSObject {
        private let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        @objc func invoke(_ sender: Any?) { action() }
    }

    /// True only while the `AGENT` plinth is fully open and settled (never during `.closing` or screen swaps).
    private var canPresentAgentContextMenu: Bool {
        isExposed && historyPlinth?.screen == .agents && historyPlinth?.phase == .open && nextPlinth == nil
    }

    /// Presents a native AppKit context menu for a DEM `AGENT` 240 pt cartridge row (`Trace` + `Disconnect`).
    /// Revalidates open settled phase, exposure, `!busy`, and current registration state at invocation time; cancels on close/swap/detach.
    func showAgentContextMenu(_ target: AgentTarget, at point: Point2D) {
        guard canPresentAgentContextMenu, let data = appliedData else { return }
        let presentation = data.agentPresentation(target)
        guard !presentation.busy else { return }
        let regState = presentation.state
        let hasSessions = data.screen.tree.map { !ProcessTreeRows.sessions(of: target, in: $0).isEmpty } ?? false
        let canDisconnect: Bool = {
            switch regState {
            case .installed?, .pathUpdateNeeded?: true
            default: false
            }
        }()
        guard hasSessions || canDisconnect else { return }

        cancelAgentContextMenu()
        let menu = NSMenu(title: target.displayName)
        var bridges: [AgentContextMenuTarget] = []

        if hasSessions {
            let bridge = AgentContextMenuTarget { [weak self, weak menu] in
                guard let self, self.activeAgentMenu === menu, self.canPresentAgentContextMenu,
                      let current = self.appliedData, !current.agentPresentation(target).busy,
                      let tree = current.screen.tree, !ProcessTreeRows.sessions(of: target, in: tree).isEmpty else { return }
                self.traceAgent(target)
            }
            bridges.append(bridge)
            let item = NSMenuItem(title: L10n.text("process.trace"), action: #selector(AgentContextMenuTarget.invoke(_:)), keyEquivalent: "")
            item.target = bridge
            item.representedObject = "trace"
            menu.addItem(item)
        }
        if canDisconnect {
            let bridge = AgentContextMenuTarget { [weak self, weak menu] in
                guard let self, self.activeAgentMenu === menu, self.canPresentAgentContextMenu,
                      let current = self.appliedData else { return }
                let live = current.agentPresentation(target)
                let stillCanDisconnect: Bool = {
                    switch live.state {
                    case .installed?, .pathUpdateNeeded?: true
                    default: false
                    }
                }()
                guard !live.busy, stillCanDisconnect else { return }
                if let embedded = self.embedded { embedded.unavailable() }
                else { self.viewModel.send(.perform(.disconnect, target)) }
            }
            bridges.append(bridge)
            let item = NSMenuItem(title: L10n.text("agent.disconnect"), action: #selector(AgentContextMenuTarget.invoke(_:)), keyEquivalent: "")
            item.target = bridge
            item.representedObject = "disconnect"
            menu.addItem(item)
        }
        activeAgentMenu = menu
        contextMenuTargets = bridges
        if let hook = onAgentContextMenu, hook(target, menu) {
            return
        }
        defer {
            if activeAgentMenu === menu {
                activeAgentMenu = nil
                contextMenuTargets = []
            }
        }
        guard let host = swiftalHostView else { return }
        let anchor: NSPoint
        if let event = NSApp.currentEvent,
           let hostWindow = host.window,
           event.window === hostWindow,
           (event.type == .rightMouseDown || event.type == .rightMouseUp
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))) {
            anchor = host.convert(event.locationInWindow, from: nil)
        } else {
            let y = host.isFlipped ? CGFloat(point.y) : max(0, host.bounds.height - CGFloat(point.y))
            anchor = NSPoint(x: CGFloat(point.x), y: y)
        }
        menu.popUp(positioning: nil, at: anchor, in: host)
        if canPresentAgentContextMenu {
            setFocus(PanelFocus.row(target).id)
        }
    }

    private func applyHistoryBaySize() {
        if let onContentSizeChange { onContentSizeChange() }
        else { resize(on: window?.screen ?? NSScreen.main) }
    }

    /// Touches a B2 tile on the DEM board: unfolds its 4-stage Transformer process mechanism bay below the board,
    /// folds it back on a second tap, or swaps cleanly via reverse fold when tapping another B2 tile.
    func toggleHistoryZone(_ zone: MetricID) {
        settleTheme()
        guard appearance == .dem else { return }
        bayTransitionTask?.cancel()
        bayTransitionTask = nil
        forgetPlinth()
        let instant = theme.options.reduceMotion || lowPower
        if let current = historyBay {
            if current.zone == zone {
                if current.phase == .open {
                    closeHistoryBay()
                    return
                }
                // Re-tapped while closing: re-open cleanly.
                pendingHistoryZone = nil
                historyBayGeneration &+= 1
                historyBay = HistoryBayState(zone: zone, phase: .open, generation: historyBayGeneration)
                viewModel.send(.inspectedZone(zone))
                playSound(.select)
                render()
                return
            }
            if instant {
                pendingHistoryZone = nil
                historyBayGeneration &+= 1
                historyBay = HistoryBayState(zone: zone, phase: .open, generation: historyBayGeneration)
                viewModel.send(.inspectedZone(zone))
                playSound(.select)
                render()
                return
            }
            // Fold back into the previous tile, then unfold directly from the newly touched tile.
            pendingHistoryZone = zone
            historyBayGeneration &+= 1
            let gen = historyBayGeneration
            historyBay = HistoryBayState(zone: current.zone, phase: .swapping, generation: gen)
            viewModel.send(.inspectedZone(zone))
            playSound(.select)
            render()
            bayTransitionTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(HistoryProcessBayGeometry.swapFoldDuration * 1000) + 20))
                guard let self, !Task.isCancelled, self.historyBay?.generation == gen,
                      let nextZone = self.pendingHistoryZone else { return }
                self.bayTransitionTask = nil
                self.pendingHistoryZone = nil
                self.historyBayGeneration &+= 1
                self.historyBay = HistoryBayState(zone: nextZone, phase: .open, generation: self.historyBayGeneration)
                self.render()
            }
            return
        }
        pendingHistoryZone = nil
        historyBayGeneration &+= 1
        historyBay = HistoryBayState(zone: zone, phase: .open, generation: historyBayGeneration)
        viewModel.send(.inspectedZone(zone))
        playSound(.select)
        let shouldQuicken = !instant && isExposed
        clearPointerEffects()
        let hasBattery = appliedData?.screen.sample?.battery != nil
        let isSplit = HistorySplitCaliber.isActive(zone: zone, hasBattery: hasBattery)
        if shouldQuicken, let host = swiftalHostView {
            let board = HistoryBoard(appliedData?.screen.sample)
            let g = HistoryProcessBayGeometry(zone: zone, board: board)
            for part in HistoryProcessBayLayer.allCases {
                host.setSpatialTransform(part.transform(in: g, open: false, splitCaliber: isSplit), forLayer: part.id)
            }
            if isSplit {
                // Pre-seat all Split Caliber start poses before `render()` so frame 0 is pixel-identical to closed watch (H7).
                let memLevel: Float = if zone == .disk, let disk = appliedData?.screen.sample?.disk, disk.totalBytes > 0 {
                    Float(min(1.0, max(0.0, 1.0 - Double(disk.availableBytes) / Double(disk.totalBytes))))
                } else if let mem = appliedData?.screen.sample?.memory, mem.totalBytes > 0 {
                    Float(Double(mem.usedBytes) / Double(mem.totalBytes))
                } else {
                    0.5
                }
                for flight in HistorySplitCaliber.flights(zone: zone, hasBattery: hasBattery, memoryLevel: memLevel, board: board, open: true, at: 0) {
                    host.setSpatialTransform(flight.from, forLayer: flight.id)
                }
            }
        }
        applyHistoryBaySize()
        if shouldQuicken {
            let dur = isSplit ? HistorySplitCaliber.openDuration : HistoryProcessBayGeometry.unfoldDuration
            quicken(until: GPUMotionClock.now() + Double(dur) + 0.05)
        }
        render()
    }

    /// Folds the open DEM B2 process bay back into its tile and restores the compact board height.
    func closeHistoryBay() {
        guard let current = historyBay else { return }
        bayTransitionTask?.cancel()
        bayTransitionTask = nil
        pendingHistoryZone = nil
        if theme.options.reduceMotion || lowPower || current.phase == .closing {
            historyBay = nil
            viewModel.send(.inspectedZone(nil))
            applyHistoryBaySize()
            render()
            return
        }
        historyBayGeneration &+= 1
        let gen = historyBayGeneration
        historyBay = HistoryBayState(zone: current.zone, phase: .closing, generation: gen)
        playSound(.toggle)
        render()
        let hasBattery = appliedData?.screen.sample?.battery != nil
        let closeDur = HistorySplitCaliber.isActive(zone: current.zone, hasBattery: hasBattery)
            ? HistorySplitCaliber.closeDuration
            : HistoryProcessBayGeometry.foldDuration
        quicken(until: GPUMotionClock.now() + Double(closeDur) + 0.05)
        bayTransitionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(closeDur * 1000) + 20))
            guard let self, !Task.isCancelled, self.historyBay?.generation == gen else { return }
            self.bayTransitionTask = nil
            self.historyBay = nil
            self.viewModel.send(.inspectedZone(nil))
            self.applyHistoryBaySize()
            self.render()
        }
    }

    // MARK: - Screens of the DEM theme

    /// A review item leads to this list. Returns the screen that has to open for it, or nil if the panel shows the list where it stands.
    func reviewProcesses(_ tab: ProcessTab, metric: OriginMetric? = nil) -> PanelStratum? {
        processes.abortScrub()
        processes.update {
            $0.tab = tab
            if let metric {
                $0.metric = metric
                $0.filter = "all"
            }
            if appearance == .dem {
                $0.drilledGroupID = nil
                $0.selected = nil
                $0.goneTarget = nil
                $0.page = 0
            }
        }
        guard appearance == .dem else { return nil }
        awaitsLeftovers = tab == .orphan
        return .processes
    }

    func togglePlinth(_ screen: HistoryPlinthScreen) {
        if let open = historyPlinth, open.phase != .closing, (nextPlinth?.screen ?? open.screen) == screen { closePlinth() } else { openPlinth(screen) }
    }

    /// Opens a screen under the board. A screen that is open folds first and makes room.
    /// `focus` is the control that gets the keyboard as soon as it is there. `traced` keeps the scales at the chosen
    /// process, also if it is gone.
    func openPlinth(_ screen: HistoryPlinthScreen, focus: String? = nil, traced: Bool = false) {
        settleTheme()
        guard appearance == .dem else { return }
        if historyPlinth?.screen != screen {
            cancelAgentContextMenu()
            processes.abortScrub()
        }
        plinthTask?.cancel()
        (plinthTask, nextPlinth) = (nil, nil)
        // Before the bay lets go of the processes, so that the tree stays.
        viewModel.send(.processScreen(true))
        if historyBay != nil {
            bayTransitionTask?.cancel()
            (bayTransitionTask, historyBay, pendingHistoryZone) = (nil, nil, nil)
            viewModel.send(.inspectedZone(nil))
        }
        let request = PlinthRequest(screen: screen, focus: focus, traced: traced)
        guard let old = historyPlinth, old.phase != .closing, old.screen != screen, !theme.options.reduceMotion, !lowPower, isExposed else {
            return showPlinth(request)
        }
        nextPlinth = request
        historyPlinth?.phase = .swapping
        quicken(until: GPUMotionClock.now() + Double(HistoryPlinth.swapDuration) + 0.05)
        render()
        plinthTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Double(HistoryPlinth.swapDuration)))
            guard let self, !Task.isCancelled else { return }
            self.settlePlinth()
        }
    }

    /// Ends a running fold: the next screen stands there, or the plinth is stowed.
    private func settlePlinth() {
        guard plinthTask != nil else { return }
        plinthTask?.cancel()
        plinthTask = nil
        if let next = nextPlinth { showPlinth(next) } else { stowPlinth() }
    }

    private func showPlinth(_ request: PlinthRequest) {
        let screen = request.screen, next = HistoryPlinthState(screen: screen), changes = historyPlinth != next
        let previous = historyPlinth
        if historyPlinth?.screen == .agents && screen != .agents { cancelAgentContextMenu() }
        if historyPlinth?.screen == .alerts && screen != .alerts { processes.abortScrub() }
        (historyPlinth, nextPlinth) = (next, nil)
        let leftovers = awaitsLeftovers
        if changes || (screen == .trace && !request.traced && leftovers) {
            processes.update {
                if screen == .trace, !request.traced {
                    $0.page = 0
                    $0.drilledGroupID = nil
                    $0.selected = nil
                    $0.goneTarget = nil
                    if $0.tab == .orphan, !leftovers { $0.tab = .trace }
                } else if screen != .trace {
                    $0.page = 0
                }
            }
            if changes { playSound(.select) }
        }
        awaitsLeftovers = false
        let shouldAnimateOpen = changes && (previous == nil || previous?.phase == .swapping)
            && !theme.options.reduceMotion && !lowPower && isExposed
        clearPointerEffects()
        if shouldAnimateOpen, let host = swiftalHostView {
            // Pre-seed stowed rigid poses BEFORE publishing the new scene so the interval between
            // `consumer.submit(scene:)` and `onScenePublished` can never flash the bay flat-open.
            for layer in HistoryPlinthLayer.allCases {
                host.setSpatialTransform(layer.transform(screen: screen, open: false), forLayer: layer.id)
            }
        }
        applyHistoryBaySize()
        if shouldAnimateOpen {
            quicken(until: GPUMotionClock.now() + Double(HistoryPlinth.openDuration) + 0.05)
        }
        render()
        if let focus = request.focus { focusAfterLayout(focus) }
    }

    /// Folds the open screen behind the board.
    func closePlinth() {
        cancelAgentContextMenu()
        processes.abortScrub()
        guard let open = historyPlinth else { return }
        plinthTask?.cancel()
        (plinthTask, nextPlinth) = (nil, nil)
        guard !theme.options.reduceMotion, !lowPower, isExposed, open.phase != .closing else { return stowPlinth() }
        historyPlinth?.phase = .closing
        playSound(.toggle)
        quicken(until: GPUMotionClock.now() + Double(HistoryPlinth.foldDuration) + 0.05)
        render()
        plinthTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Double(HistoryPlinth.foldDuration) + 0.02))
            guard let self, !Task.isCancelled else { return }
            self.settlePlinth()
        }
    }

    private func stowPlinth() {
        forgetPlinth()
        applyHistoryBaySize()
        render()
    }

    private func forgetPlinth() {
        cancelAgentContextMenu()
        processes.abortScrub()
        plinthTask?.cancel()
        (plinthTask, nextPlinth, awaitsLeftovers) = (nil, nil, false)
        guard historyPlinth != nil else { return }
        historyPlinth = nil
        processes.update {
            $0.drilledGroupID = nil
            $0.selected = nil
            $0.goneTarget = nil
            $0.page = 0
        }
        viewModel.send(.processScreen(false))
    }

    func setAnatomyMode(_ mode: AnatomyMode, animated: Bool = true) {
        let target: Float = mode == .implants ? 1 : 0
        guard viewModel.anatomyMode != mode || abs(implantBlend - target) > 0.001 else { return }
        let fromInk = inspectorInk()
        viewModel.send(.anatomy(mode))
        playSound(.select)
        if animated && !theme.options.reduceMotion && isExposed && appearance == .cydeck, let data = appliedData, let streams {
            // Measured once per switch so the shared inspector card glides between natural heights.
            let snapshotState = makeState(data)
            Task { @MainActor [weak self] in
                guard let self, self.viewModel.anatomyMode == mode else { return }
                self.transitions.inspectorHeights = await SwiftalMacAnatomySection.inspectorHeights(state: snapshotState, streams: streams)
            }
        }
        animate(.implantBlend, from: implantBlend, to: target, animated: animated)
        startInspectorMorph(from: fromInk, animated: animated)
        syncCydeckInspectedZone()
        render()
    }

    func selectMetric(_ metric: MetricID) {
        let previous = viewModel.metric
        let fromInk = inspectorInk()
        viewModel.send(.metric(metric))
        playSound(.select)
        if previous != metric {
            transitions.previousMetric = previous
            transitions.previousImplant = nil
            animate(.selectionPulse, from: 0, to: 1)
            startInspectorMorph(from: fromInk)
        }
        syncCydeckInspectedZone()
        render()
    }

    private func syncCydeckInspectedZone() {
        guard appearance != .dem else { return }
        let zone: MetricID? = if isExposed && viewModel.stratum == .system && viewModel.anatomyMode == .internal
            && [.gpu, .network, .battery].contains(viewModel.metric) {
            viewModel.metric
        } else {
            nil
        }
        viewModel.send(.inspectedZone(zone))
    }

    func selectImplant(_ slot: ImplantSlotID) {
        let previous = viewModel.selectedImplant
        let fromInk = inspectorInk()
        viewModel.send(.implant(slot))
        playSound(.select)
        if previous != slot {
            transitions.previousImplant = previous
            transitions.previousMetric = nil
            animate(.selectionPulse, from: 0, to: 1)
            startInspectorMorph(from: fromInk)
        }
        render()
    }

    /// Border ink of the shared `metric.inspector` card for the current selection.
    private func inspectorInk() -> ColorRGBA {
        // Matches the view: the implant inspector shows once the blend crosses 0.5.
        guard implantBlend >= 0.5 else { return Ink.cyan.rgba }
        let slot = viewModel.selectedImplant
        let connected = appliedData?.screen.externalDevices?.slot(slot).connected ?? false
        return (connected ? slot.ink : .muted).rgba
    }

    private func startInspectorMorph(from color: ColorRGBA, animated: Bool = true) {
        transitions.inspectorColor = color
        animate(.inspector, from: 0, to: 1, animated: animated)
    }

    // MARK: - Shared transition driver

    /// Starts (or retargets) one channel. Snaps instantly under Reduce Motion, while hidden, or when not animated.
    private func animate(_ channel: PanelTransitionChannel, from: Float, to: Float, animated: Bool = true,
                         duration: Double? = nil) {
        defer { onMotionChange?() }
        if !animated || theme.options.reduceMotion || lowPower || !isExposed || appearance == .dem {
            timeline.cancel(channel)
            write(channel, to)
            finish(channel)
            return
        }
        let now = clock()
        timeline.start(channel, from: from, to: to, at: now, duration: duration)
        write(channel, from)
        transitions.sandevistan = allowsCRT ? timeline.sandevistan(at: now) : 0
        ensureTransitionTask()
    }

    private func ensureTransitionTask() {
        guard transitionTask == nil, !timeline.isIdle else { return }
        let interval = Duration.milliseconds(Int(1000 / Motion.transitionFPS))
        transitionTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                guard self.isExposed else {
                    self.transitionTask = nil
                    self.settleTransitions()
                    return
                }
                let active = self.stepTransitions(at: self.clock())
                if !active { self.transitionTask = nil }
                self.render()
                if !active { return }
            }
        }
    }

    /// Writes every channel's value at `now`. Returns `true` while any channel still moves.
    @discardableResult
    func stepTransitions(at now: Double) -> Bool {
        for channel in PanelTransitionChannel.allCases {
            if let value = timeline.value(channel, at: now) { write(channel, value) }
        }
        for channel in timeline.removeFinished(at: now) { finish(channel) }
        transitions.sandevistan = allowsCRT ? timeline.sandevistan(at: now) : 0
        return !timeline.isIdle
    }

    private func write(_ channel: PanelTransitionChannel, _ value: Float) {
        switch channel {
        case .implantBlend: implantBlend = value
        case .selectionPulse: transitions.selectionPulse = value
        case .inspector: transitions.inspectorTransition = value
        case .telemetry:
            var fractions: [MetricID: Float] = [:]
            for (id, to) in telemetryTo {
                let from = telemetryFrom[id] ?? to
                fractions[id] = from + (to - from) * value
            }
            transitions.smoothedFractions = fractions
            transitions.smoothedStrain = strainFrom + (strainTo - strainFrom) * value
        case .processTab:
            transitions.processTabPosition = value
            if let track = timeline.tracks[.processTab], abs(track.to - track.from) > 0.001 {
                transitions.processTabReveal = SwiftalSharedComponents.clamp01(1 - abs(track.to - value) / abs(track.to - track.from))
            }
        case .traceReveal: transitions.traceReveal = value
        case .orphanReveal: transitions.orphanReveal = value
        case .starBlend: transitions.starBlend = value
        case .tierScramble: transitions.tierScramble = value
        case .overload: break
        case .stratum: transitions.stratumReveal = value
        }
    }

    /// Exact settled end state per channel.
    private func finish(_ channel: PanelTransitionChannel) {
        switch channel {
        case .implantBlend:
            implantBlend = viewModel.anatomyMode == .implants ? 1 : 0
            transitions.inspectorHeights = nil
        case .selectionPulse:
            transitions.selectionPulse = 1
            transitions.previousMetric = nil
            transitions.previousImplant = nil
        case .inspector:
            transitions.inspectorTransition = 1
            transitions.inspectorColor = nil
        case .telemetry:
            transitions.smoothedFractions = [:]
            transitions.smoothedStrain = nil
        case .processTab:
            transitions.processTabPosition = nil
            transitions.processTabReveal = 1
        case .traceReveal:
            transitions.traceReveal = 1
            transitions.traceRevealParent = nil
        case .orphanReveal: transitions.orphanReveal = 1
        case .starBlend:
            transitions.starBlend = 1
            transitions.starFromColor = nil
        case .tierScramble: transitions.tierScramble = 1
        case .overload: break
        case .stratum:
            transitions.stratumReveal = 1
            transitions.stratumFrom = nil
            clearUpdatePose()
            resyncParallax()
            if let done = stratumCompletion {
                // Publish the settled stratum before the waiter reads the live scene (HUD morph targets).
                stratumCompletion = nil
                render()
                done()
            }
        }
        if timeline.isIdle { transitions.sandevistan = 0 }
    }

    /// Snaps every running transition to its exact end state and stops the shared task.
    private func settleTransitions() {
        transitionTask?.cancel()
        transitionTask = nil
        let running = PanelTransitionChannel.allCases.filter { timeline.tracks[$0] != nil }
        timeline.removeAll()
        for channel in running { finish(channel) }
        implantBlend = viewModel.anatomyMode == .implants ? 1 : 0
        let star = transitions.starFlashEpoch
        let emp = transitions.empEpoch
        transitions = .settled
        if !theme.options.reduceMotion && isExposed {
            transitions.starFlashEpoch = star
            transitions.empEpoch = emp
        }
    }

    /// First snapshot of an exposure: record baselines without animating.
    private func primeDataTransitions(_ next: PanelData) {
        lastStrain = (Self.worstFault(next.strain), next.strain.tier)
        overloadDynamics.prime(sample: next.screen.sample, formFactor: next.screen.hardware.formFactor,
                               strain: next.strain, at: clock())
        overloadDynamicsPrimed = true
        lastAltGhostTransitionKey = nil
        orphanCardShown = Self.orphanCardShown(next.screen)
        lastProcessState = processes.state.peek()
    }

    private func scheduleDataTransitions(from previous: PanelData, to next: PanelData) {
        // Hardware warnings appear on the rail badge and the inspector cause line: no banner, no transition,
        // 0 pt layout shift. 5. Damped HeatBar fills and PSY gauge.
        let fromFractions = displayedFractions(previous)
        let toFractions = Self.fractions(next)
        let fromLevel = transitions.smoothedStrain ?? Float(SwiftalStrainGauge.litSegments(previous.strain.score))
        let toLevel = Float(SwiftalStrainGauge.litSegments(next.strain.score))
        let moved = toFractions.contains { id, value in abs((fromFractions[id] ?? value) - value) >= 0.02 }
        if moved || abs(fromLevel - toLevel) >= 0.01 {
            telemetryFrom = fromFractions
            telemetryTo = toFractions
            strainFrom = fromLevel
            strainTo = toLevel
            animate(.telemetry, from: 0, to: 1)
        }
        // 8. ORPHAN danger card.
        let shown = Self.orphanCardShown(next.screen)
        if shown && !orphanCardShown { animate(.orphanReveal, from: 0, to: 1) }
        orphanCardShown = shown
        // Direction 3: escalation edges → rate-limited impact flash, EMP shockwave and tag decode.
        let worst = Self.worstFault(next.strain)
        let current = (fault: worst, tier: next.strain.tier)
        let before = lastStrain ?? (Self.worstFault(previous.strain), previous.strain.tier)
        lastStrain = current
        guard next.screen.panelAppearance == .cydeck, !lowPower else { return }
        let options = theme.options
        let now = clock()
        let overload = overloadDynamics.ingest(
            sample: next.screen.sample,
            formFactor: next.screen.hardware.formFactor,
            strain: next.strain,
            ice: next.screen.iceShield,
            options: options,
            lowPower: lowPower,
            at: now)
        overloadDynamicsPrimed = true
        if let until = overload.needsHostQuickeningUntil, until > now, isExposed, !options.reduceMotion, next.screen.iceShield != .seal {
            quicken(until: GPUMotionClock.now() + (until - now))
        }
        if isExposed && next.screen.iceShield != .seal {
            switch overload.audio {
            case .none: break
            case .spikeTick: playSound(.spikeTick)
            case .warning: playSound(.warning)
            case .blackwallDrop: playSound(.blackwallDrop)
            }
        }
        if current.tier > before.tier && current.tier >= .elevated && !options.reduceMotion {
            tierScrambleEpoch = now
            animate(.tierScramble, from: 0, to: 1)
        }
        // Total meltdown (4+ faulted devices) and admitted critical spikes are escalation edges; `.seal` lets no impact through.
        let meltdown = overload.snapshot.effectiveStage >= 4 && OverloadCascade(previous.strain).stage < 4
        let spikeImpact = overload.admittedSpike?.triggersImpact == true
        let escalating = (CRTImpactLimiter.isEscalation(from: before, to: current) || meltdown || spikeImpact)
            && next.screen.iceShield != .seal
        if !options.reduceMotion, isExposed, let spike = overload.admittedSpike, !options.increaseContrast {
            animate(.overload, from: 0, to: 1)
            if spike.triggersImpact, impactLimiter.admit(escalating: true, at: now) {
                transitions.empEpoch = now
                if next.screen.crtEffectEnabled && transition == nil { play(.impact) }
            }
            return
        }
        guard !options.reduceMotion, isExposed, impactLimiter.admit(escalating: escalating, at: now) else { return }
        if !options.increaseContrast { transitions.empEpoch = now }
        animate(.overload, from: 0, to: 1)
        if next.screen.crtEffectEnabled && transition == nil { play(.impact) }
    }

    private func displayedFractions(_ data: PanelData) -> [MetricID: Float] {
        var fractions = Self.fractions(data)
        for (id, value) in transitions.smoothedFractions { fractions[id] = value }
        return fractions
    }

    static func fractions(_ data: PanelData) -> [MetricID: Float] {
        var result: [MetricID: Float] = [:]
        for id in MetricID.allCases {
            if let fraction = data.display(id)?.fraction { result[id] = Float(MotionMath.clamp(fraction)) }
        }
        return result
    }

    static func worstFault(_ strain: SystemStrain) -> ComponentFault { strain.faults.values.max() ?? .none }

    static func orphanCardShown(_ screen: ScreenSnapshot) -> Bool {
        guard let report = screen.orphans else { return false }
        return OrphanDangerCard.isShown(report, results: screen.terminations)
    }

    /// 6 & 7. Process tab slide and TRACE disclosure, observed from the retained process controller.
    private func processChanged(_ next: SwiftalProcessPanelState) {
        defer { lastProcessState = next }
        guard let previous = lastProcessState, appliedData != nil else { return }
        var changed = false
        if previous.tab != next.tab {
            let tabs = ProcessTab.allCases
            let from = transitions.processTabPosition ?? Float(tabs.firstIndex(of: previous.tab) ?? 0)
            let to = Float(tabs.firstIndex(of: next.tab) ?? 0)
            animate(.processTab, from: from, to: to)
            changed = true
        }
        if next.tab == .trace && (previous.expanded != next.expanded || previous.selected != next.selected) {
            let opened = next.expanded.subtracting(previous.expanded)
            transitions.traceRevealParent = opened.first
            animate(.traceReveal, from: 0, to: 1)
            changed = true
        }
        if appearance == .dem, historyPlinth != nil {
            if previous.drilledGroupID != next.drilledGroupID
                || previous.metric != next.metric
                || previous.selected != next.selected
                || previous.alerts != next.alerts
                || previous.thresholds != next.thresholds
                || previous.alertMessage != next.alertMessage
                || previous.offerSettings != next.offerSettings {
                changed = true
            }
            if fittingSize(on: window?.screen ?? NSScreen.main) != dimensions {
                applyHistoryBaySize()
                return
            }
        }
        if changed { render() }
    }

    /// Schematic cutaway bounds in normalized panel UV `[minX, minY, maxX, maxY]`. Slot columns, the PSY
    /// gauge and the inspector stay outside, so the CRT tear can never shear a numeric readout.
    static func schematicTearRect(scene: RenderScene?, size: CGSize, scrollOffset: Float) -> SIMD4<Float> {
        guard size.width > 0, size.height > 0,
              let gauge = scene?.accessibilityNodes.first(where: { $0.identifier == "strain.gauge" }) else { return .zero }
        let content = Float(size.width - 2 * S.panelInset)
        let stage = CydeckStageLayout.resolve(stage: .panelInternal, width: CGFloat(content))
        let x0 = Float(S.panelInset) + stage.schematicRect.x + 2
        let x1 = x0 + stage.schematicRect.width - 4
        var y0 = gauge.frame.y - scrollOffset
        var y1 = y0 + gauge.frame.height
        if let viewport = scene?.scrollViewport, viewport.height > 0 {
            y0 = max(y0, viewport.y)
            y1 = min(y1, viewport.maxY)
        }
        guard y1 - y0 >= 8, x1 > x0 else { return .zero }
        let w = Float(size.width), h = Float(size.height)
        return SIMD4(x0 / w, y0 / h, x1 / w, y1 / h)
    }

    // MARK: - Hover 2.5D optical parallax (camera-only: zero layout passes, zero timers)

    private func installParallaxTracking(on host: SwiftalHostView) {
        parallaxTracker?.detach()
        parallaxTracker = PanelParallaxTracker(view: host) { [weak self] point in
            self?.displayPointerMoved(point)
        }
    }

    // Tracking areas bypass Swiftal's native input routing. Convert at this
    // boundary only. Replaying a stored scene pointer after scrolling is 1:1.
    private func displayPointerMoved(_ display: CGPoint?) {
        guard let display, let host = swiftalHostView else {
            pointerMoved(nil)
            return
        }
        let p = host.metalView.renderer.scenePoint(fromDisplay: .init(x: Float(display.x), y: Float(display.y)))
        pointerMoved(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
    }

    private func clearPointerEffects() {
        applyParallax(.zero, animated: false)
        if let host = swiftalHostView {
            proximityFocus.update(pointer: nil, on: host, options: theme.options,
                                  panelHeight: Float(dimensions.height), animatedExit: false)
        } else {
            proximityFocus.resetState()
        }
    }

    /// The hit region is a sibling of both animated layers, so a hover never
    /// changes what can be clicked. Only the two GPU transforms change.
    private func focusInstallTarget(_ focused: Bool, animated: Bool) {
        guard installFocused != focused else { return }
        installFocused = focused
        if focused { NSCursor.pointingHand.set() }
        else if NSCursor.current == .pointingHand { NSCursor.arrow.set() }
        guard let host = swiftalHostView else { return }
        let motion = !theme.options.reduceMotion
        let size: Float = focused && motion ? 1.3 : 1
        let timeline = GPUTimeline(duration: 0.14, curve: .easeOut)
        func set(_ id: String, _ target: Transform3D) {
            guard let current = host.engine.spatialTransform(forLayer: id) else { return }
            if animated && motion {
                host.playSpatialTransition(SpatialTransition(id: id, from: current, to: target, timeline: timeline))
            } else {
                host.setSpatialTransform(target, forLayer: id)
            }
        }
        set("update.cube", Transform3D(scale: SIMD3(size, size, 1)))
        set("update.glow", Transform3D(opacity: focused ? 1 : 0, interactive: false))
    }

    /// Verification may finish while the pointer is already resting over the install target.
    private func refreshInstallHover() {
        guard let host = swiftalHostView else { return }
        // A tracking event delivered after this request already owns hover.
        // Do not overwrite it with the out-of-stream cursor sample.
        let revision = pointerRevision
        Task { @MainActor [weak self, weak host] in
            guard let host else { return }
            await host.engine.waitUntilIdle()
            guard let self, self.pointerRevision == revision, self.swiftalHostView === host,
                  self.altUpdate?.canInstall == true,
                  let window = host.window, window.isVisible,
                  NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
            else { return }
            let local = host.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            self.displayPointerMoved(CGPoint(x: local.x, y: host.isFlipped ? local.y : host.bounds.height - local.y))
        }
    }

    /// Pointer in scene coordinates, or nil when it leaves the panel.
    func pointerMoved(_ point: CGPoint?) {
        pointerRevision &+= 1
        if altUpdate?.canInstall == true {
            let inside = point.map { p in
                let box = swiftalHostView?.engine.latestScene?.accessibilityNodes.first { $0.identifier == "update.install" }?.frame
                return box?.contains(Point2D(x: Float(p.x), y: Float(p.y))) == true
            } ?? false
            focusInstallTarget(inside, animated: true)
            return
        }
        if updateOwnsInput && point != nil { return }
        // The compact HUD routes its own bloom-adjusted pointer through hudFocus.
        guard !deck.isCompact else { return }
        let active = isExposed && !hidesShared && deck.expansion >= 1 && shift == nil
        if let host = swiftalHostView {
            let target = (active ? point : nil).map { Point2D(x: Float($0.x), y: Float($0.y)) }
            proximityFocus.update(pointer: target, on: host, options: effectiveDisplayOptions,
                                  panelHeight: Float(dimensions.height), compactHUD: false,
                                  animatedExit: point == nil && !theme.options.reduceMotion)
        } else if point == nil {
            proximityFocus.resetState()
        }
        guard let point, active, !updateOwnsInput, !theme.options.reduceMotion else {
            applyParallax(.zero, animated: point == nil && !theme.options.reduceMotion)
            return
        }
        // DEM's upper watch board stays locked at `HistoryBoard.watchHeight` (`280 pt`) while bays and the top-process plate sit below it,
        // so normalizing against `HistoryBoard.watchHeight` prevents a parallax snap on click/resize.
        let parallaxSize = appearance == .dem
            ? CGSize(width: dimensions.width, height: HistoryBoard.watchHeight)
            : dimensions
        applyParallax(PanelSpatial.parallaxOffset(pointer: point, in: parallaxSize), animated: false)
    }

    private func resumeCameras(on host: SwiftalHostView) {
        Task { @MainActor [weak self] in
            await host.engine.waitUntilIdle()
            guard let self, self.swiftalHostView === host, self.proximityFocus.lastPointer == nil else { return }
            let time = self.clock()
            for move in self.cameraReturns where time < move.timeline.startTime + Motion.parallaxReturn {
                host.playCameraTransition(move)
            }
        }
    }

    /// Moves only the cameras of the spatial viewports: the renderer re-projects retained geometry on the GPU.
    private func applyParallax(_ offset: SIMD2<Float>, animated: Bool) {
        guard let host = swiftalHostView else {
            parallaxOffset = .zero
            return
        }
        guard offset != parallaxOffset || animated || !cameraReturns.isEmpty else { return }
        parallaxOffset = offset
        let cancelReturn = !cameraReturns.isEmpty
        cameraReturns.removeAll(keepingCapacity: true)
        defer { if cancelReturn || !cameraReturns.isEmpty { onMotionChange?() } }
        if animated { quicken(until: GPUMotionClock.now() + Motion.parallaxReturn) }
        for id in PanelSpatial.parallaxViewports {
            guard let current = host.camera(forViewport: id) else { continue }
            let next = current.withParallax(offset)
            if animated {
                let move = CameraTransition(viewportID: id, from: current, to: next,
                    timeline: GPUTimeline(duration: Float(Motion.parallaxReturn), curve: .easeOut))
                if current != next { cameraReturns.append(move) }
                host.playCameraTransition(move)
            } else {
                host.setCamera3D(next, forViewport: id)
            }
        }
        // Share 0.65× hover parallax with the z = -18 Alt Cunningham overload ghost (`CYDECK_LOAD_VFX_SPEC.md` §7.2).
        if let ghostCamera = host.camera(forViewport: AltOverloadGhostView.viewportID) {
            let ghostOffset = (theme.options.reduceMotion || deck.isFlying) ? .zero : offset * AltOverloadGhostView.parallaxScale
            let nextGhost = ghostCamera.withParallax(ghostOffset)
            if animated {
                let move = CameraTransition(viewportID: AltOverloadGhostView.viewportID, from: ghostCamera, to: nextGhost,
                    timeline: GPUTimeline(duration: Float(Motion.parallaxReturn), curve: .easeOut))
                host.playCameraTransition(move)
            } else {
                host.setCamera3D(nextGhost, forViewport: AltOverloadGhostView.viewportID)
            }
        }
    }

    /// Re-seats the hover parallax on viewports that mount with a stratum (the `Z0` anatomy stage only exists
    /// at rest), so the cutaway never sits at a different head position than the panel after a switch.
    private func resyncParallax() {
        guard let host = swiftalHostView else { return }
        Task { @MainActor [weak self] in
            await host.engine.waitUntilIdle()
            guard let self, self.swiftalHostView === host else { return }
            for id in PanelSpatial.parallaxViewports {
                guard let camera = host.camera(forViewport: id), camera.parallaxOffset != self.parallaxOffset else { continue }
                host.setCamera3D(camera.withParallax(self.parallaxOffset), forViewport: id)
            }
            if let ghostCamera = host.camera(forViewport: AltOverloadGhostView.viewportID) {
                let target = (self.theme.options.reduceMotion || self.deck.isFlying)
                    ? .zero : self.parallaxOffset * AltOverloadGhostView.parallaxScale
                if ghostCamera.parallaxOffset != target {
                    host.setCamera3D(ghostCamera.withParallax(target), forViewport: AltOverloadGhostView.viewportID)
                }
            }
            if let pointer = self.proximityFocus.lastPointer {
                self.proximityFocus.resetState()
                self.pointerMoved(CGPoint(x: CGFloat(pointer.x), y: CGFloat(pointer.y)))
            }
        }
    }

    func syncGitHubStarState() {
        guard gitHubStarState != .starring else { return }
        let next: GitHubStarState = starDefaults.bool(forKey: GitHubStarService.starredDefaultsKey) ? .starred : .idle
        guard gitHubStarState != next else { return }
        gitHubStarState = next
        render()
    }

    func triggerGitHubStar() {
        switch gitHubStarState {
        case .starred:
            playSound(.select)
            openURL(Self.gitHubRepositoryURL)
        case .starring:
            return
        case .idle:
            gitHubStarState = .starring
            playSound(.select)
            render()
            starRepository { [weak self] outcome in
                guard let self else { return }
                switch outcome {
                case .starredViaAPI:
                    self.gitHubStarState = .starred
                    self.starDefaults.set(true, forKey: GitHubStarService.starredDefaultsKey)
                    playSound(.success)
                    self.transitions.starFromColor = Ink.cyan.rgba
                    if !self.theme.options.reduceMotion { self.transitions.starFlashEpoch = self.clock() }
                    self.animate(.starBlend, from: 0, to: 1)
                    self.render()
                case .fallbackToBrowser:
                    self.gitHubStarState = .idle
                    self.render()
                    self.openURL(Self.gitHubRepositoryURL)
                }
            }
        }
    }

    // MARK: - Causal Z-strata navigation

    private func clearUpdatePose() {
        transitions.updateFrom = nil
        transitions.updateScroll = 0
    }

    /// Retarget even a partially completed flight from its visible pose.
    private func captureUpdatePose() {
        guard altUpdate?.signalPhase != nil, let state = root?.peek()?.state else { return }
        let source = PanelStratum.system
        let offset = swiftalHostView?.engine.scrollOffset(forRegion: source.scrollRegion).y ?? 0
        transitions.updateFrom = state.updatePose(scroll: state.transitions.updateFrom == nil ? offset : state.transitions.updateScroll)
        transitions.updateScroll = scrollOffsets[source] ?? 0
    }

    /// Toggles the CYDECK CRT shader directly from the panel rail. Ignored on DEM and under Low Power Mode.
    func toggleCRT() {
        guard allowsCRT else { return }
        viewModel.send(.crtEffect(!viewModel.crtEffectEnabled))
        playSound(.toggle)
    }

    /// `⚙` / `⌘,`: opens the settings window. The panel stays as it is.
    private func openSettings() {
        if let embedded { embedded.unavailable() } else { openSettingsWindow() }
    }

    /// `Esc` folds what is open under the DEM board first, then closes the panel.
    func handleEscape() {
        guard !updateOwnsInput else { return }
        processes.abortScrub()
        if appearance == .dem, let plinth = historyPlinth, plinth.phase != .closing { closePlinth() }
        else if appearance == .dem, historyBay != nil { closeHistoryBay() }
        else if appearance == .dem, let notice = demUpdate, HistoryUpdateBay.canDismiss(notice) { onDismissUpdate?() }
        else { dismissPanel() }
    }

    /// Right-click anywhere inside DEM returns immediately (`0 pt` travel) from an open B2 caliber machine or
    /// `PROC`/`ALERT` bay while keeping `AGENT`'s row context menu untouched.
    func handleSecondaryClick() -> Bool {
        guard !updateOwnsInput, appearance == .dem else { return false }
        if historyBay != nil {
            closeHistoryBay()
            return true
        }
        if let plinth = historyPlinth, plinth.phase != .closing, plinth.screen != .agents {
            closePlinth()
            return true
        }
        return false
    }

    private func dismissPanel() {
        if let embedded { embedded.collapse() }
        else { window?.performClose(nil) }
    }

    // One persistent theme for every surface. Navigation never writes this preference.
    func chooseAppearance(_ next: PanelAppearance) {
        viewModel.chooseAppearance(next)
        followTheme()
    }

    // MARK: - Theme change

    /// Shows the chosen theme. An open panel lets its old screen leave first.
    /// The stream of a closed or paused panel may not have delivered the choice, so this applies the last sample again.
    func followTheme() {
        if followChosenTheme(), let screen = appliedData?.screen { apply(screen) }
    }

    /// `true` when the panel shows the other theme from now on.
    @discardableResult private func followChosenTheme() -> Bool {
        if let shift {
            // A new choice during the change turns it round where it is.
            if (shift.phase == .leaving) == (chosenAppearance == appearance) { turnTheme() }
            return false
        }
        guard chosenAppearance != appearance else { return false }
        guard !canShiftTheme || !isExposed || swiftalHostView == nil else {
            leaveTheme()
            return false
        }
        viewModel.adoptAppearance()
        risesOnOpen = appearance == .dem && !shown
        return true
    }

    /// How far the point of a running theme change lies below its usual place in the window.
    var pointDrop: CGFloat { shift?.drop ?? settledDrop }
    private var settledDrop: CGFloat = 0

    /// The parts of a moving screen are not where the layout has them, and a waiting screen is invisible. Only a click on
    /// the rising machine counts: it ends the rise.
    var takesInput: Bool {
        guard let shift else { return true }
        return appearance == .dem && shift.phase == .entering && !shift.isWaiting
    }

    private var canShiftTheme: Bool {
        viewModel.hasSample && !theme.options.reduceMotion && !lowPower && !crt.isClosing && allowsThemeShift()
    }

    private func leaveTheme() {
        cancelTransition()
        crt.snapOpen()
        clearPointerEffects()
        if appearance == .dem {
            plinthTask?.cancel()
            (plinthTask, nextPlinth) = (nil, nil)
            assembly = HistoryAssembly(stands: true)
            render()
            swiftalHostView?.engine.startLayout()
        } else {
            playSound(.crtOff)
        }
        startPhase(.leaving)
        syncWindowShadow()
    }

    private func turnTheme() {
        guard let shift else { return }
        // Only the point shows while the new screen is not ready, so the other screen can take its place at once.
        if shift.isWaiting { return enterTheme() }
        startPhase(shift.phase == .leaving ? .entering : .leaving, turning: shift)
    }

    /// Before the first scene of an opening panel, so that the finished machine never shows.
    private func prepareRise() {
        guard risesOnOpen else { return }
        risesOnOpen = false
        guard appearance == .dem, canShiftTheme else { return }
        if historyPlinth != nil { historyPlinth?.phase = .closing }
        assembly = HistoryAssembly(stands: false)
        shift = ThemeShift(phase: .entering, start: GPUMotionClock.now(), end: .infinity)
    }

    /// Starts the flights of one half of the change. A turn starts them where the screen is.
    /// `drop` is how far the point lies below its usual place in the window.
    private func startPhase(_ phase: ThemeShift.Phase, turning old: ThemeShift? = nil, drop: CGFloat = 0) {
        guard let host = swiftalHostView else { return settleTheme() }
        let now = GPUMotionClock.now()
        var next = ThemeShift(phase: phase, start: now, end: now, drop: old?.drop ?? drop)
        if appearance == .cydeck {
            let light = old?.light(at: now) ?? (phase == .leaving ? 1 : 0)
            let start = phase == .leaving ? now - (1 - light) * ThemeShift.Tube.off : now - light * ThemeShift.Tube.on
            let end = start + (phase == .leaving ? ThemeShift.Tube.off + ThemeShift.Tube.latency : ThemeShift.Tube.on)
            (next.start, next.end) = (start, max(now, end))
            shift = next
            updateEffect()
            host.playCRTTransition(ThemeShift.Tube.transition(next))
            ThemeShift.Tube.slide(next, rise: dimensions.height / 2 - shaft - next.drop, on: host.metalView, at: now)
        } else {
            if historyPlinth != nil {
                // The screen folds with the machine, and comes back with it when the change turns round.
                historyPlinth?.phase = phase == .leaving ? .closing : .open
                render()
            }
            let length = phase == .entering ? HistoryAssembly.riseDuration : HistoryAssembly.foldDuration
            let done = old.map { min(1, max(0, (now - $0.start) / max(0.01, $0.end - $0.start))) } ?? 1
            let pace = max(0.35, done)
            for flight in HistoryAssembly.flights(rising: phase == .entering, board: HistoryBoard(appliedData?.screen.sample),
                                                  bay: historyBay != nil, at: now, pace: pace, turning: old != nil,
                                                  current: { old == nil ? nil : host.spatialTransform(forLayer: $0) }) {
                host.playSpatialTransition(flight)
            }
            next.end = now + length * pace
        }
        if phase == .leaving {
            let dark = appearance == .cydeck ? ThemeShift.Tube.latency : 0
            ThemeShift.HotPoint.show(on: host, shaft: shaft + next.drop, after: next.end - now - dark - ThemeShift.HotPoint.fading)
        } else {
            ThemeShift.HotPoint.fade(on: host, to: 0, after: old == nil ? ThemeShift.HotPoint.handover : 0)
        }
        shift = next
        updateEffect()
        shiftTask?.cancel()
        shiftTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.end - GPUMotionClock.now())))
            guard !Task.isCancelled else { return }
            self?.endPhase()
        }
    }

    /// The shaft of the DEM machine, as the distance from the top of the window in both themes.
    private var shaft: CGFloat {
        // The board keeps its distance from the top edge (`16 pt`) across closed, top-process plate, and bay states.
        CGFloat(HistoryBoard(appliedData?.screen.sample).shaft.y) + CGFloat(HistoryPlinth.boardTop)
    }

    private func endPhase() {
        guard let shift else { return }
        if shift.phase == .leaving { enterTheme() } else { settleTheme() }
    }

    /// Only the hot point shows. The new screen takes the place of the old one, and the window its new size.
    private func enterTheme() {
        guard let host = swiftalHostView, let old = shift, viewModel.adoptAppearance() else { return settleTheme() }
        let now = GPUMotionClock.now()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if appearance == .cydeck {
            // The tube stays dark until its scene is there.
            host.playCRTTransition(ThemeShift.Tube.transition(.init(phase: .entering, start: now + 60, end: .infinity)))
        }
        // The last picture of the old screen would move with the window.
        host.metalView.layer?.opacity = 0
        let top = window?.frame.maxY ?? 0, passBefore = host.engine.layoutPassCount
        host.engine.withBatchedUpdates {
            assembly = appearance == .dem ? HistoryAssembly(stands: false) : nil
            shift = ThemeShift(phase: .entering, start: now, end: .infinity, drop: old.drop)
            historyBay = nil
            forgetPlinth()
            dimensions = fittingSize(on: window?.screen)
            if let screen = appliedData?.screen { apply(screen) }
            onThemeChange?()
        }
        guard shift != nil else { return }
        // A window near the bottom of the display moves up when it grows. The point stays where it is on the display.
        let drop = old.drop + (window?.frame.maxY ?? 0) - top
        shift?.drop = drop
        ThemeShift.HotPoint.place(on: host, shaft: shaft + drop)
        startWhenReady(after: passBefore)
    }

    /// The first picture of a theme can take many frames, most of all after an update of the app. The point waits for it,
    /// so that the motion does not lose its start, and the main thread stays free. `passBefore` is the layout pass count before the scene.
    private func startWhenReady(after passBefore: Int) {
        guard let host = swiftalHostView else { return settleTheme() }
        let height = Float(dimensions.height), limit = GPUMotionClock.now() + ThemeShift.patience
        /// Confirm the new scene has both published and been drawn by the renderer.
        func isReady() async -> Bool {
            guard host.engine.layoutPassCount != passBefore, let scene = host.engine.latestScene else { return false }
            let drawn = await host.metalView.renderer.metrics
            return abs(scene.viewport.height - height) < 1 && drawn.primitiveCount == scene.primitives.count
        }
        shiftTask?.cancel()
        shiftTask = Task { [weak self] in
            while !Task.isCancelled, !(await isReady()), GPUMotionClock.now() < limit { try? await Task.sleep(for: .milliseconds(8)) }
            guard !Task.isCancelled, let self, let shift else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if appearance == .dem { ThemeShift.Tube.stop(on: host) } else { playSound(.crtOn) }
            host.metalView.layer?.opacity = 1
            // A new sample can have other fans, and so another shaft.
            ThemeShift.HotPoint.place(on: host, shaft: shaft + shift.drop)
            startPhase(.entering, drop: shift.drop)
        }
    }

    /// Ends a running change at once. The panel shows the chosen theme.
    func settleTheme() {
        guard let old = shift else { return }
        shiftTask?.cancel()
        shiftTask = nil
        settledDrop = old.drop
        defer { settledDrop = 0 }
        shift = nil
        assembly = nil
        if historyPlinth?.phase == .closing { historyPlinth?.phase = .open }
        if let host = swiftalHostView {
            ThemeShift.Tube.stop(on: host)
            ThemeShift.HotPoint.remove(from: host)
            host.metalView.layer?.opacity = 1
        }
        if viewModel.adoptAppearance() {
            if let screen = appliedData?.screen { apply(screen) }
            onThemeChange?()
        } else {
            render()
        }
        syncWindowShadow()
        window?.invalidateShadow()
    }

    func chooseOriginMetric(_ metric: OriginMetric) {
        viewModel.keepOriginMetric(metric)
        processes.abortScrub()
        let tree = appliedData?.screen.tree
        processes.update {
            $0.metric = metric
            $0.page = 0
            $0.goneTarget = nil
            if appearance == .dem {
                HistoryProcDrilldown.normalize(&$0, in: tree)
            }
        }
    }

    /// Manual section selection starts a new causal chain.
    func selectStratum(_ next: PanelStratum, animated: Bool = true) {
        // The section belongs to the theme that the person has chosen, not to the one that is leaving.
        settleTheme()
        if appearance == .dem {
            // The board is the system screen of the DEM theme.
            if let screen = HistoryPlinthScreen(next) { openPlinth(screen) } else { closePlinth() }
            return
        }
        viewModel.clearCrumbs()
        switchStratum(to: next, animated: animated)
    }

    func cycleStratum(_ delta: Int) { selectStratum(viewModel.stratum.cycled(delta)) }

    /// `⌘[`: pops the causal breadcrumb (restoring the earlier stratum, selection and focus), or steps up one
    /// stratum (`Z2 → Z1 → Z0`).
    func goBack() {
        guard let crumb = viewModel.popCrumb() else {
            if let parent = viewModel.stratum.parent { switchStratum(to: parent) }
            return
        }
        switch crumb.stratum {
        case .system:
            if viewModel.metric != crumb.selectedMetric { selectMetric(crumb.selectedMetric) }
        case .processes:
            let saved = crumb.process
            processes.update {
                $0.tab = saved.tab
                $0.metric = saved.metric
                $0.filter = saved.filter
                $0.expanded = saved.expanded
                $0.selected = saved.selected
            }
        case .agents:
            break
        }
        switchStratum(to: crumb.stratum)
        if let focus = crumb.focusID { focusAfterLayout(focus) }
    }

    /// `L1` (inspector culprit) and the SCAN glance: `Z0 → Z1/TRACE` revealing `pid`.
    func traceProcess(_ pid: Int32, token: String?, metric: OriginMetric?) {
        let tree = appliedData?.screen.tree
        var next = processes.state.peek()
        if let metric { next.metric = metric }
        next.reveal(pid, token: token, in: tree)
        if appearance == .dem {
            if let selectedID = next.selected, let tree,
               let path = ProcessTreeRows.reveal(pid, in: tree, metric: next.metric) {
                next.goneTarget = nil
                next.drilledGroupID = path.expand.last
                next.expanded.formUnion(path.expand)
                // Auto-page ONCE on explicit reveal so subsequent `Next` paging can move freely.
                let probe = HistoryProcDrilldown(tree: tree, state: next)
                if let idx = probe.allCandidateIDs.firstIndex(of: selectedID) {
                    next.page = idx / HistoryProcDrilldown.rowLimit
                } else {
                    next.page = 0
                }
                HistoryProcDrilldown.normalize(&next, in: tree)
            } else {
                // Failed reveal (absent PID or startToken mismatch on PID reuse): retain a typed token identity
                // so a same-token recovery clears cleanly while a different-token PID reuse remains ended.
                next.drilledGroupID = nil
                next.selected = nil
                next.page = 0
                next.goneTarget = tree != nil ? .token(pid: pid, startToken: token) : nil
            }
            processes.update { $0 = next }
            return openPlinth(.trace, focus: next.selected.map { "process.tree." + $0 },
                              traced: next.selected != nil || next.goneTarget != nil)
        }
        pushCrumb()
        processes.update { $0 = next }
        switchStratum(to: .processes)
        focusAfterLayout(next.selected.map { "process.tree." + $0 } ?? "process.tab.trace")
    }

    /// `L2`: TRACE origin → the owning agent's `Z2` row.
    func jumpToAgent(_ target: AgentTarget) {
        if appearance == .dem { return openPlinth(.agents, focus: PanelFocus.row(target).id) }
        pushCrumb()
        switchStratum(to: .agents)
        focusAfterLayout(PanelFocus.row(target).id)
    }

    /// `L3`: agent row → `Z1/TRACE` filtered to the agent's busiest live session.
    func traceAgent(_ target: AgentTarget) {
        if appearance == .dem {
            guard let tree = appliedData?.screen.tree, let agent = ProcessTreeRows.sessions(of: target, in: tree).first?.agentPid else { return }
            return traceProcess(agent, token: tree.nodes[agent]?.startToken, metric: nil)
        }
        guard let filter = viewModel.sessionFilter(target) else { return }
        pushCrumb()
        processes.update {
            $0.tab = .trace
            $0.filter = filter
            $0.selected = nil
            $0.expanded.formUnion(["agents"])
        }
        scrollOffsets[.processes] = 0
        switchStratum(to: .processes)
        focusAfterLayout("process.filter." + filter)
    }

    /// Rail click. `Z0 SYS` with active hardware warnings or faults is the `L4` causal jump: it lands on `Z0` with
    /// the most severe faulted slot selected (INTERNAL, so the slot and its inspector cause line are visible).
    func railSelect(_ stratum: PanelStratum) {
        guard stratum == .system, let slot = appliedData?.mostSevereAlertSlot else {
            selectStratum(stratum)
            return
        }
        focusSystemFault(slot)
    }

    /// `L4`: `Z0` with `slot` selected. From another stratum it pushes a breadcrumb that `⌘[` pops.
    func focusSystemFault(_ slot: MetricID) {
        if viewModel.stratum != .system {
            pushCrumb()
            switchStratum(to: .system)
        }
        if viewModel.anatomyMode != .internal { setAnatomyMode(.internal) }
        if viewModel.metric != slot { selectMetric(slot) }
        focusAfterLayout(PanelFocus.metric(slot).id)
    }

    /// HUD → Panel: lands on `Z0` at its top before morph targets are extracted, so every shared element starts on its live `Z0` node.
    func prepareForHUDExpand() {
        stratumCompletion = nil
        timeline.cancel(.stratum)
        viewModel.prepareForHUDExpand()
        transitions.stratumReveal = 1
        transitions.stratumFrom = nil
        clearUpdatePose()
        scrollOffsets[.system] = 0
        if let host = swiftalHostView { Self.setScroll(host, PanelStratum.system.scrollRegion, 0) }
        render()
    }

    func afterStratumTransition(_ completion: @escaping @MainActor () -> Void) {
        if timeline.tracks[.stratum] != nil && isExposed { stratumCompletion = completion }
        else { completion() }
    }

    /// Panel → HUD: a crisp `0.12 s` return to `Z0` (snapped under Reduce Motion or while hidden), then
    /// `completion` with the settled `Z0` scene published, ready for `extractMorphTargets()`.
    func returnToSystemStratum(completion: @escaping @MainActor () -> Void) {
        viewModel.clearCrumbs()
        let away = viewModel.stratum != .system
        if away { rememberScroll() }
        scrollOffsets[.system] = 0
        if let host = swiftalHostView { Self.setScroll(host, PanelStratum.system.scrollRegion, 0) }
        guard away else {
            render()
            completion()
            return
        }
        stratumCompletion?()
        stratumCompletion = completion
        switchStratum(to: .system, duration: Motion.zReturn)
    }

    /// Core switch shared by every path. Only the incoming stratum is mounted; it rises from `z = -22` while the
    /// rail pill glides, and its own scroll offset comes back.
    private func switchStratum(to next: PanelStratum, animated: Bool = true, duration: Double? = nil) {
        let from = viewModel.stratum
        guard next != from else {
            if let done = stratumCompletion, timeline.tracks[.stratum] == nil {
                stratumCompletion = nil
                render()
                done()
            }
            return
        }
        rememberScroll()
        captureUpdatePose()
        viewModel.enter(next)
        transitions.stratumFrom = Float(from.index)
        playSound(.select)
        restoreScroll(next)
        animate(.stratum, from: 0, to: 1, animated: animated, duration: duration)
        render()
    }

    private func pushCrumb() {
        viewModel.pushCrumb(process: processes.state.peek(), focusID: swiftalHostView?.focusedID)
    }

    /// Saves the active stratum's offset.
    private func rememberScroll() {
        guard let host = swiftalHostView else { return }
        scrollOffsets[viewModel.stratum] = host.engine.scrollOffset(forRegion: viewModel.stratum.scrollRegion).y
    }

    private func restoreScroll(_ stratum: PanelStratum) {
        guard let host = swiftalHostView else { return }
        Self.setScroll(host, stratum.scrollRegion, scrollOffsets[stratum] ?? 0)
    }

    static func setScroll(_ host: SwiftalHostView, _ region: String, _ offset: Float) {
        host.engine.setScrollOffset(Point2D(x: 0, y: offset), forRegion: region)
    }

    /// Focuses (and, through Swiftal, scrolls into view) a control of the newly mounted stratum.
    private func focusAfterLayout(_ id: String) {
        guard let host = swiftalHostView else { return }
        layoutFocusTask?.cancel()
        layoutFocusTask = Task { @MainActor [weak self] in
            await host.engine.waitUntilIdle()
            guard let self, !Task.isCancelled, self.swiftalHostView === host else { return }
            host.setFocus(id: id)
            self.syncFocusedID()
        }
    }

    /// Re-renders only when the live Swiftal focus ID diverges from the published panel state.
    func syncFocusedID() {
        guard isExposed, let rendered = root?.peek()?.state,
              rendered.focusedID != swiftalHostView?.focusedID else { return }
        render()
    }

    /// Moves keyboard focus and immediately propagates it into `SwiftalPanelState.focusedID`.
    func setFocus(_ id: String?) {
        swiftalHostView?.setFocus(id: id)
        syncFocusedID()
    }

    /// Window-level panel shortcuts. Never bare digits, never vertical scroll.
    func handleShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, isExposed, !hidesShared, deck.expansion >= 1,
              !updateOwnsInput else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // DEM opens its screens with the same numbers. It has no chain to walk.
        let strata = appearance == .cydeck
        if strata, event.keyCode == 48, flags == .control || flags == [.control, .shift] {
            cycleStratum(flags.contains(.shift) ? -1 : 1)
            return true
        }
        if (flags == .command || flags == [.command, .shift]),
           event.commandKey == "d" {
            let next = !viewModel.debugZoneLabelsEnabled
            viewModel.send(.debugZoneLabels(next))
            playSound(.toggle)
            render()
            return true
        }
        guard flags == .command, let key = event.commandKey else { return false }
        switch key {
        case ",": openSettings()
        case "1": selectStratum(.system)
        case "2": selectStratum(.processes)
        case "3": selectStratum(.agents)
        case "4" where appearance == .dem: openPlinth(.alerts)
        case "[" where strata: goBack()
        case "[" where appearance == .dem && historyPlinth?.screen == .trace && processes.state.peek().drilledGroupID != nil:
            let cur = processes.state.peek()
            let up = appliedData?.screen.tree.map { HistoryProcDrilldown.stepUp(from: cur, in: $0) }
            let parentID = up?.parentID
            let parentPage = up?.page ?? 0
            let nextFocus = up?.focusID ?? (parentID != nil ? "history.proc.back" : "history.key.trace")
            processes.update(focus: nextFocus) {
                $0.drilledGroupID = parentID
                $0.selected = nil
                $0.goneTarget = nil
                $0.page = parentPage
            }
        default: return false
        }
        return true
    }

    private func requestSampleIfNeeded(alreadyRequested: Bool = false) {
        guard wantsImmediateSample else { return }
        wantsImmediateSample = false
        if !alreadyRequested { viewModel.send(.refresh) }
    }

    func interact() {
        guard isExposed, let host = swiftalHostView else { return }
        if window?.firstResponder !== host.metalView { window?.makeFirstResponder(host.metalView) }
    }

    func restoreFocus(_ target: FocusTarget, presentation: UInt64) {
        guard shown, self.presentation == presentation else { return }
        let request = FocusRequest(target: target)
        if isExposed { applyFocus(request) }
        else { focusRequest = request }
    }

    private func applyFocus(_ request: FocusRequest) {
        appliedFocusRequest = request
        window?.makeKey()
        Task { @MainActor [weak self] in
            guard let host = self?.swiftalHostView else { return }
            await host.engine.waitUntilIdle()
            guard let self, self.swiftalHostView === host, self.appliedFocusRequest == request, let data = self.appliedData,
                  let focus = PanelFocus.restored(request.target, in: data.screen) else { return }
            host.setFocus(id: focus.id)
            self.syncFocusedID()
        }
    }

    private func detach(closing: Bool = false, retireSurface: Bool = true, updateState: () -> Void = {}) {
        settleTheme()
        let wasExposed = exposure != nil
        if wasExposed { viewModel.setExposed(id, exposed: false) }
        if closing {
            traceClose(id)
            shown = false
            focusRequest = nil
            wantsImmediateSample = false
        }
        updateState()
        cancelAgentContextMenu()
        processes.abortScrub()
        guard closing || wasExposed else { return }
        layoutFocusTask?.cancel()
        quickTask?.cancel()
        quickTask = nil
        quickUntil = 0
        bayTransitionTask?.cancel()
        bayTransitionTask = nil
        if closing || historyPlinth?.phase == .closing {
            lostBay = lostBay || !closing
            forgetPlinth()
        } else if let next = nextPlinth {
            (historyPlinth, nextPlinth) = (HistoryPlinthState(screen: next.screen), nil)
        }
        plinthTask?.cancel()
        plinthTask = nil
        if closing {
            historyBay = nil
            pendingHistoryZone = nil
            viewModel.send(.inspectedZone(nil))
        } else if let bay = historyBay, bay.phase != .open {
            if let next = pendingHistoryZone {
                historyBayGeneration &+= 1
                historyBay = HistoryBayState(zone: next, phase: .open, generation: historyBayGeneration)
                pendingHistoryZone = nil
            } else {
                historyBay = nil
                lostBay = true
                viewModel.send(.inspectedZone(nil))
            }
        }
        cancelTransition()
        settleTransitions()
        transitions = .settled
        lastProcessState = nil
        lastStrain = nil
        orphanCardShown = false
        updates = nil
        viewModel.watchActivity(false)
        exposure?.invalidate()
        exposure = nil
        if retireSurface {
            let now = GPUMotionClock.now()
            rotors.freeze(at: now)
            trains.freeze(at: now)
            if let host = swiftalHostView {
                heldBeat = (now - beatEpoch).truncatingRemainder(dividingBy: Double(HistoryMovementDrive.beat))
                if let scene = host.engine.latestScene, HistoryMovementDrive.hasContent(scene) {
                    var captured: [String: [HistoryMovement.Part: Float]] = [:]
                    for name in ["P", "E"] {
                        let prefix = HistoryMovementDrive.prefix + name + "."
                        let tensID = prefix + HistoryMovement.Part.tens.rawValue + HistoryMovementDrive.run
                        let unitsID = prefix + HistoryMovement.Part.units.rawValue + HistoryMovementDrive.run
                        if scene.spatialLayers.contains(where: { $0.id == tensID }),
                           scene.spatialLayers.contains(where: { $0.id == unitsID }),
                           let tens = host.spatialTransform(forLayer: tensID)?.rotationEuler.z,
                           let units = host.spatialTransform(forLayer: unitsID)?.rotationEuler.z {
                            func start(_ part: HistoryMovement.Part) -> Float {
                                host.spatialTransform(forLayer: HistoryMovementDrive.start(name, part))?.rotationEuler.z ?? 0
                            }
                            captured[name] = [.tens: tens + start(.tens), .units: units + start(.units)]
                        }
                    }
                    heldRunaways = captured
                }
            }
        }
        parallaxOffset = .zero
        if swiftalHostView != nil { rememberScroll() }
        if retireSurface {
            focusInstallTarget(false, animated: false)
            parallaxTracker?.detach()
            parallaxTracker = nil
            if let host = swiftalHostView {
                swiftalHostView = nil
                host.retire()
            }
            root = nil
        } else {
            // The deck keeps its one host for the HUD: only the panel leaves the deck view.
            root?.value = nil
        }
        streams = nil
        overloadDynamics.reset()
        overloadDynamicsPrimed = false
        lastAltGhostTransitionKey = nil
        altPresence = nil
        lastHistoryRequestSignature = ""
        lastPlayedHistoryRequestTransitions = []
        viewModel.releaseData()
        appliedFocusRequest = nil
        resultEpochs.removeAll()
        collaborationTracker = nil
        collaborationCues = .empty
        requestTracker = nil
        activeCollaborationLayerIDs.removeAll()
        lastClearedCollaborationLayerIDs.removeAll()
        lastPlayedCollaborationTransitions = []
        rootReplacementCount = 0
        hideSharedElements = false
        if wasExposed { PanelTrace.event("Exposure end", id) }
    }
}

extension SwiftalHostView {
    /// Detach synchronously. GPU completion owns only this retired surface, never its replacement.
    func retire() {
        animationSuspended = true
        frameRatePolicy = .onDemand
        removeFromSuperview()
        Task {
            // Swiftal drains in-flight frames on its render thread and releases this view's glyph page and text caches.
            await releaseResources(.allRecreatable)
        }
    }
}

/// Tracks the pointer over the panel host for the hover parallax. Owner of an `NSTrackingArea`, so it adds no
/// timers and never touches layout.
@MainActor
final class PanelParallaxTracker: NSResponder {
    private weak var view: NSView?
    private var area: NSTrackingArea?
    private let onMove: (CGPoint?) -> Void

    init(view: NSView, onMove: @escaping (CGPoint?) -> Void) {
        self.view = view
        self.onMove = onMove
        super.init()
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        view.addTrackingArea(area)
        self.area = area
    }

    required init?(coder: NSCoder) { nil }

    func detach() {
        if let area { view?.removeTrackingArea(area) }
        area = nil
    }

    private func report(_ event: NSEvent) {
        guard let view else { return }
        let local = view.convert(event.locationInWindow, from: nil)
        onMove(CGPoint(x: local.x, y: view.isFlipped ? local.y : view.bounds.height - local.y))
    }

    override func mouseMoved(with event: NSEvent) { report(event) }
    override func mouseEntered(with event: NSEvent) { report(event) }
    override func mouseExited(with event: NSEvent) { onMove(nil) }
}
