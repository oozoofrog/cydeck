import AppKit
import Combine
import UserNotifications
@preconcurrency import CydeckCore

struct CPUPoint: Equatable, Sendable {
    let id: UInt64
    let value: Double
}

struct ScreenSnapshot {
    struct AgentLayoutEntry: Equatable, Hashable, Sendable {
        let name: String
        let client: String?
        let agentName: String?
        let pid: Int32
        let startToken: String?
    }

    var revision: UInt64 = 0
    var sample: Snapshot?
    var hardware = MacHardware.current()
    var gpuHistory: [CPUPoint] = []
    var cpuHistory: [CPUPoint] = []
    var topProcesses: [ProcessUsage] = []
    var zoneProcesses = ZoneProcessSnapshot.empty
    var tree: ProcessTree?
    var orphans: OrphanReport?
    var externalDevices: ExternalDeviceReport?
    var terminations: [AppModel.TerminationResult] = []
    var agents: [ActivityStore.Presence] = []
    var collaboration = CollaborationSnapshot(bootID: "")
    var recentCalls: [ActivityStore.Call] = []
    var recordingError: String?
    var quietEvent: TimeInterval?
    var warningGeneration: UInt64 = 0
    var registrations: [AgentTarget: AppModel.AgentRow] = [:]
    var menuBarOptions = MenuBarOptions()
    var overlayOptions = OverlayHUDOptions()
    var panelAppearance = PanelAppearance.cydeck
    var soundEnabled = true
    var crtEffectEnabled = true
    var debugZoneLabelsEnabled = false
    var iceShield = ICEShieldLevel.standard
    var loadAlertRules: [LoadAlertRule] = []
    var recentLoadAlertEvents: [LoadAlertEvent] = []
    var launchAtLogin = LaunchAtLoginState()

    var agentLayoutEntries: [AgentLayoutEntry] {
        agents.map { AgentLayoutEntry(name: $0.name, client: $0.client, agentName: $0.agentName, pid: $0.pid, startToken: $0.startToken) }
    }

    func sessionCount(_ target: AgentTarget) -> Int {
        agents.filter { AppModel.target(of: $0) == target }.count
    }

    var otherClients: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for p in agents where AppModel.target(of: p) == nil { counts[p.client ?? p.name, default: 0] += 1 }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) }
    }
}

/// What a panel shows, and what a person can ask for there. The choices live in memory only, which is all that a test
/// needs. `AppModel` also stores them and runs the actions.
@MainActor
class PanelModel {
    fileprivate(set) final var screen = ScreenSnapshot()
    final let screenUpdates = PassthroughSubject<ScreenSnapshot, Never>()

    /// Shows `next` as the following revision.
    final func show(_ next: ScreenSnapshot) {
        let revision = screen.revision
        screen = next
        screen.revision = revision
        publish()
    }

    private func publish() {
        screen.revision &+= 1
        screenUpdates.send(screen)
    }

    func setPanelAppearance(_ appearance: PanelAppearance) { screen.panelAppearance = appearance; publish() }
    func setOverlayOptions(_ next: OverlayHUDOptions) { screen.overlayOptions = next; publish() }
    func setCRTEffectEnabled(_ enabled: Bool) { screen.crtEffectEnabled = enabled; publish() }
    func setDebugZoneLabelsEnabled(_ enabled: Bool) { screen.debugZoneLabelsEnabled = enabled; publish() }

    @discardableResult func setExposed(_ id: String, exposed: Bool) -> Bool { true }
    func watchActivity(_ on: Bool) {}
    func refresh() {}
    func setInspectedZone(_ zone: MetricID?) {}
    func setProcessScreen(_ open: Bool) {}
    func perform(_ action: AppModel.Action, _ target: AgentTarget) {}
    func refreshRegistrations() {}
}

@MainActor
final class AppModel: PanelModel {
    nonisolated static let refreshInterval: TimeInterval = 2
    nonisolated static let overlayRefreshInterval: TimeInterval = 1
    nonisolated static let slowMetricsInterval: TimeInterval = 30
    nonisolated static let agentRecheckInterval: TimeInterval = 30
    nonisolated static let activityWatchInterval: Duration = .milliseconds(250)
    /// A zone without two samples yet is read again after this time.
    nonisolated static let zoneRescan: Duration = .milliseconds(400)
    nonisolated static let sparklineLength = 60
    nonisolated static let visibleCallLimit = 6

    let defaults: UserDefaults
    var menuBarOptions: MenuBarOptions { screen.menuBarOptions }
    var overlayOptions: OverlayHUDOptions { screen.overlayOptions }
    var crtEffectEnabled: Bool { screen.crtEffectEnabled }
    var debugZoneLabelsEnabled: Bool { screen.debugZoneLabelsEnabled }

    override func setPanelAppearance(_ appearance: PanelAppearance) {
        guard screen.panelAppearance != appearance else { return }
        defaults.set(appearance.rawValue, forKey: "panelAppearance")
        let hadTree = needsProcessTree
        screen.panelAppearance = appearance
        if needsProcessTree, !hadTree {
            // The lists stood still while no tree scan ran.
            forgetProcesses()
            scanPolicy.reset()
            if processInFlight { processRescan = true } else { refreshProcesses() }
        } else if appearance == .dem, screen.zoneProcesses == .empty {
            scanPolicy.reset()
            if processInFlight { processRescan = true } else { refreshProcesses() }
        }
        publishScreen()
        statusUpdates.send()
    }

    override func setCRTEffectEnabled(_ enabled: Bool) {
        guard enabled != crtEffectEnabled else { return }
        defaults.set(enabled, forKey: "crtEffectEnabled")
        screen.crtEffectEnabled = enabled
        publishScreen()
        statusUpdates.send()
    }

    override func setDebugZoneLabelsEnabled(_ enabled: Bool) {
        guard enabled != debugZoneLabelsEnabled else { return }
        defaults.set(enabled, forKey: "debugZoneLabelsEnabled")
        screen.debugZoneLabelsEnabled = enabled
        publishScreen()
        statusUpdates.send()
    }

    var iceShield: ICEShieldLevel { screen.iceShield }

    /// `ICE Shield`: persisted in `UserDefaults`; scales overload VFX only, never telemetry.
    func setICEShield(_ level: ICEShieldLevel) {
        guard level != iceShield else { return }
        level.save(to: defaults)
        screen.iceShield = level
        publishScreen()
        statusUpdates.send()
    }

    var soundEnabled: Bool { screen.soundEnabled }

    func setMenuBarOptions(_ next: MenuBarOptions) {
        let options = next.normalized()
        guard options != menuBarOptions else { return }
        options.save(to: defaults)
        screen.menuBarOptions = options
        CyberSoundPlayer.shared.play(.toggle)
        publishScreen()
        statusUpdates.send()
    }

    override func setOverlayOptions(_ next: OverlayHUDOptions) {
        guard next != overlayOptions else { return }
        next.save(to: defaults)
        screen.overlayOptions = next
        publishScreen()
        statusUpdates.send()
    }

    func setSoundEnabled(_ enabled: Bool) {
        guard enabled != soundEnabled else { return }
        CyberSoundPlayer.shared.setEnabled(enabled, playFeedback: true)
        screen.soundEnabled = enabled
        publishScreen()
        statusUpdates.send()
    }

    private var activeWarnings: [PanelWarning] = []
    var hasWarning: Bool { !activeWarnings.isEmpty }
    let statusUpdates = PassthroughSubject<Void, Never>()

    struct AgentRow: Equatable {
        var state: RegistrationState?
        /// The agent CLI used to check or change the entry.
        var cliPath: String?
        /// Fingerprint of the existing entry; a confirmed replace names it.
        var fingerprint: String?
        var operation: String?
        var busy: Bool { operation != nil }
        /// Counts the results of all agents, so the newest one has the highest number.
        var resultID: UInt64 = 0
        var busyGeneration: UInt64 = 0
        var message: String?
        var messageIsError = false
        /// The registrar's own (English) wording, shown on hover; also what `cydeck install` prints.
        var messageDetail: String?
    }

    /// What a heavy process scan needs; built on the main actor.
    struct ProcessScanRequest: Sendable {
        let generation: UInt64
        let sessions: [ActivityStore.Presence]
        let rule: OriginAlertRule?
        let home: URL
        /// True at most once in 10 s while a Host is exposed.
        let readsOrphans: Bool
        /// Active DEM B2 zone or CYDECK metric being inspected; nil when closed.
        let inspectedZone: ZoneProcessMetric?
        /// True on DEM main panel so all 6 zones (CPU/GPU/MEM/SSD/NET/PWR) report their #1 load process natively.
        let sampleAllZones: Bool
        /// True when the full process tree and orphan list are needed (CYDECK, alert rule, or open PROC/AGENT/ALERT plinth).
        let buildsTree: Bool
    }

    struct ProcessScanResult: Sendable {
        /// False when the scan only primed per-process CPU counters, or the Host closed during the scan.
        var fresh = false
        var top: [ProcessUsage] = []
        var zoneProcesses: ZoneProcessSnapshot?
        var tree: ProcessTree?
        var orphans: OrphanReport?
        var alerts: [AgentSessions.Busy] = []
        var loadAlertEvents: [LoadAlertEvent] = []
        var loadAlertRules: [LoadAlertRule] = []
        var recentLoadAlertEvents: [LoadAlertEvent] = []
        /// The scan's own work, without its waits for the main actor, and the system uptime of its process-table read.
        var work: (duration: TimeInterval, readAt: TimeInterval)?
    }

    /// The two sampling lanes. The fast lane reads CPU/GPU/MEM/DISK/NET only and never touches the process
    /// table; the heavy lane enumerates processes, builds the origin tree, orphan report and alert crossings.
    /// Each lane has its own `SystemSampler`, confined to an actor. `AppModel` starts one pass per lane at a time.
    struct SamplingLanes: Sendable {
        let fast: @Sendable () async -> Snapshot
        let processes: @Sendable (ProcessScanRequest) async -> ProcessScanResult
        let externalDevices: @Sendable () async -> ExternalDeviceReport

        init(fast: @escaping @Sendable () async -> Snapshot,
             processes: @escaping @Sendable (ProcessScanRequest) async -> ProcessScanResult,
             externalDevices: (@Sendable () async -> ExternalDeviceReport)? = nil) {
            self.fast = fast
            self.processes = processes
            let batteries = DeviceBatteryReader()
            self.externalDevices = externalDevices ?? { await ExternalDeviceProbe.collect(batteries: batteries) }
        }

        fileprivate static func live(gate: ProcessGeneration) -> SamplingLanes {
            let sampler = PeriodicSampler(slowMetricsInterval: AppModel.slowMetricsInterval)
            let scanner = ProcessScanner(gate: gate)
            return SamplingLanes(fast: {
                let sample = await sampler.sample()
                if sample.readSlowMetrics { PanelTrace.marker("slow-sample") }
                return sample.snapshot
            }, processes: { await scanner.scan($0) })
        }
    }

    private actor ProcessScanner {
        // Its system metrics are discarded: cache disk and battery for good so the scan pays only for the
        // process table plus the cheap host counters.
        private let sampler = SystemSampler(slowMetricsInterval: .greatestFiniteMagnitude, includeImportantDiskUsage: false)
        private let zoneSampler = ZoneProcessSampler()
        private let crossings = OriginCrossings()
        private let loadMonitor = LoadAlertMonitor()
        private let gate: ProcessGeneration

        init(gate: ProcessGeneration) { self.gate = gate }

        func scan(_ request: ProcessScanRequest) async -> ProcessScanResult {
            let generation = request.generation
            let read = await gate.enumerate(generation) { () -> ([Proc.Entry], UInt64) in
                let started = Proc.nowNs()
                return (Proc.currentUserTable() ?? [], Proc.nowNs() - started)
            }
            let readAt = ProcessInfo.processInfo.systemUptime
            var started = Proc.nowNs()
            let table = read?.0, entries = table ?? []
            let pids = table?.map(\.pid) ?? []
            let loadRules = LoadAlertStore(directory: request.home).loadRules().filter(\.enabled)
            let needsGPU = loadRules.contains { $0.metric == .gpu }
            let needsNet = loadRules.contains { $0.metric == .network }
            let snapshot = sampler.sample(includeGPU: needsGPU, includeNetwork: needsNet) { _ in table?.map(\.pid) }
            let processes = snapshot.topProcesses ?? []
            var result = ProcessScanResult()
            result.loadAlertRules = loadRules
            result.recentLoadAlertEvents = LoadAlertStore(directory: request.home).readEvents(limit: 5)
            let work = (read?.1 ?? 0) + Proc.nowNs() - started
            let current = await gate.allows(generation)
            started = Proc.nowNs()
            func timed() -> ProcessScanResult {
                result.work = (Double(work + Proc.nowNs() - started) / 1e9, readAt)
                return result
            }
            result.fresh = sampler.processCPUIsFresh && current
            if current {
                if request.sampleAllZones {
                    result.zoneProcesses = zoneSampler.sampleAll(
                        processes: processes, pids: pids,
                        logicalCores: snapshot.cpu.logicalCores, memoryTotal: snapshot.memory.totalBytes,
                        cpuFresh: result.fresh, at: snapshot.timestamp
                    )
                } else if let zone = request.inspectedZone {
                    result.zoneProcesses = await zoneSampler.sample(
                        active: zone, processes: processes, pids: pids,
                        logicalCores: snapshot.cpu.logicalCores, memoryTotal: snapshot.memory.totalBytes,
                        cpuFresh: result.fresh, at: snapshot.timestamp
                    )
                }
            }
            if result.fresh, !loadRules.isEmpty {
                result.loadAlertEvents = loadMonitor.evaluate(
                    processes: processes, rules: loadRules,
                    table: entries.isEmpty ? nil : entries, sessions: request.sessions,
                    at: snapshot.timestamp
                )
            } else if loadRules.isEmpty {
                loadMonitor.reset()
            }
            let crossed = crossings.crossed(processes: result.fresh ? processes : [], rule: request.rule, generation: generation)
            guard result.fresh, request.buildsTree else { return timed() }
            result.top = sampler.topProcesses(sortedBy: .cpu, limit: 3, from: processes, includeParent: false)
            result.tree = ProcessTree(entries: entries, processes: processes, sessions: request.sessions, at: snapshot.timestamp)
            if !entries.isEmpty, request.readsOrphans {
                result.orphans = OrphanReport.collect(home: request.home, presences: request.sessions, table: entries,
                                                      now: snapshot.timestamp)
            }
            if !crossed.isEmpty, let rule = request.rule {
                let origins = OriginSnapshot(processes: processes, entries: entries, sessions: request.sessions)
                result.alerts = crossed.compactMap { origins.explain($0, metric: rule.metric) }
            }
            return timed()
        }
    }

    nonisolated static let historyBacklogLimit = 30

    private let lanes: SamplingLanes
    private let homeDirectory: URL
    private let history: HistoryStore
    private let activity: ActivityStore
    private let loadAlerts: LoadAlertStore
    /// History and agent activity files.
    private let store = TaskLane(priority: .utility)
    private let loginItem = TaskLane(priority: .userInitiated)
    private let activityPoll = ActivityPoll()
    private let peerProbe: @Sendable () -> ProcessProbe
    private let siblingCLIBuildID: String?
    private var menuInstance: MenuInstance?
    private var menuInstanceRole: String?
    private var menuInstanceShutDown = false
    private let processGate: ProcessGeneration
    private var lastOrphanRead: TimeInterval = -.infinity
    private let activityLease: ActivityLease
    private var activityToken: NSObjectProtocol?
    // Single-flight state for the background lanes.
    private var fastInFlight = false
    private var fastPending = false
    private var processInFlight = false
    private var processRescan = false
    private var inspectedZone: ZoneProcessMetric?
    private var processScreenOpen = false
    private var primeFollowUp: Task<Void, Never>?
    private(set) var scanPolicy = HighLoadPolicy()
    private var activityInFlight = false
    /// Something changed while a pass ran, so one more pass follows it.
    private var activityAgain = false
    private(set) var activityWatch: Task<Void, Never>?
    private var devicesInFlight = false
    private var lastDevicesSample: TimeInterval = -.infinity
    private var historyBacklog: [HistoryPoint] = []
    private var historyWriting = false
    private let termination: OrphanTermination.System
    private let launchAtLogin: LaunchAtLoginOperations
    /// Called when the first Host becomes exposed (true) or the last one stops being exposed (false).
    var exposureChanged: ((Bool) -> Void)?
    /// Called when the presence poll sees a change in the live Sessions.
    var sessionsChanged: (() -> Void)?
    /// Kernel memory pressure level and swap of each sample, for the resource alerts.
    var memoryRead: ((String, UInt64?) -> Void)?
    private let ticks: Bool
    private var timer: Timer?
    private var overlayVisible = false
    private var pointID: UInt64 = 0
    private lazy var registration = RegistrationOperations(AgentRegistrar(binaryPath: cliPath))
    private var checking: Set<AgentTarget> = []
    private var confirmedReplacements: [AgentTarget: String] = [:]

    @discardableResult
    override func setExposed(_ id: String, exposed: Bool) -> Bool {
        switch processGate.setExposed(id, exposed) {
        case .first:
            if activityToken == nil { activityToken = activityLease.acquire() }
            scanPolicy.reset()
            if processInFlight { processRescan = true }
            exposureChanged?(true)
            refreshLaunchAtLogin()
            refreshRegistrations()
            refresh()
            return true
        case .last:
            if let token = activityToken {
                activityToken = nil
                activityLease.release(token)
            }
            processRescan = false
            exposureChanged?(false)
            let listed = !screen.topProcesses.isEmpty || screen.tree != nil || screen.orphans != nil
            forgetProcesses()
            if listed || screen.externalDevices != nil {
                screen.externalDevices = nil
                lastDevicesSample = -.infinity
                publishScreen()
            }
        case .unchanged:
            break
        }
        return false
    }

    /// Full `ProcessTree` and `OrphanReport` are only needed on CYDECK, with an active alert rule, or when a DEM plinth screen is open.
    private var needsProcessTree: Bool {
        screen.panelAppearance != .dem || OriginAlertRule.current(defaults) != nil || processScreenOpen
    }

    /// Both CYDECK and DEM main panels scan processes while exposed (bare DEM runs lightweight 6-zone culprit sampling only).
    private var needsProcesses: Bool { true }

    override func setProcessScreen(_ open: Bool) {
        guard processScreenOpen != open else { return }
        let hadTree = needsProcessTree
        processScreenOpen = open
        if open {
            // The lists stood still while no tree scan ran.
            if !hadTree, screen.tree != nil {
                forgetProcessTree()
                publishScreen()
            }
            guard screen.tree == nil else { return }
            scanPolicy.reset()
            if processInFlight { processRescan = true } else { refreshProcesses() }
        } else if !needsProcessTree {
            forgetProcessTree()
            publishScreen()
        }
    }

    override func setInspectedZone(_ zone: MetricID?) {
        let next = zone.map(\.zoneProcessMetric)
        guard inspectedZone != next else { return }
        inspectedZone = next
        primeFollowUp?.cancel()
        primeFollowUp = nil
        if next != nil {
            scanPolicy.reset()
            if processInFlight { processRescan = true }
            else { refreshProcesses() }
        } else if !needsProcesses {
            let had = screen.zoneProcesses != .empty
            forgetProcesses()
            if had { publishScreen() }
        }
    }

    private func forgetProcessTree() {
        lastOrphanRead = -.infinity
        screen.tree = nil
        screen.orphans = nil
        screen.topProcesses = []
    }

    private func forgetProcesses() {
        primeFollowUp?.cancel()
        primeFollowUp = nil
        forgetProcessTree()
        screen.zoneProcesses = .empty
    }

    private func publishScreen() {
        screen.revision += 1
        if processGate.ticket() != nil { screenUpdates.send(screen) }
    }

    func setOverlayVisible(_ visible: Bool) {
        guard overlayVisible != visible else { return }
        overlayVisible = visible
        scheduleTimer()
    }

    private func scheduleTimer() {
        guard ticks else { return }
        timer?.invalidate()
        let interval = overlayVisible ? Self.overlayRefreshInterval : Self.refreshInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = overlayVisible ? 0.05 : 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    init(directory: URL = CydeckPaths.home, registration: RegistrationOperations? = nil,
         processGate: ProcessGeneration = ProcessGeneration(), termination: OrphanTermination.System? = nil,
         launchAtLogin: LaunchAtLoginOperations = .live, defaults: UserDefaults = .standard,
         lanes: SamplingLanes? = nil, activityLease: ActivityLease = .live, ticks: Bool = true,
         peerProbe: @escaping @Sendable () -> ProcessProbe = { .live },
         siblingCLIBuildID: String? = HealthSources.siblingCLIBuildID(bundle: .main)) {
        self.defaults = defaults
        self.ticks = ticks
        self.activityLease = activityLease
        self.lanes = lanes ?? .live(gate: processGate)
        self.homeDirectory = directory
        self.peerProbe = peerProbe
        self.siblingCLIBuildID = siblingCLIBuildID
        history = HistoryStore(directory: directory)
        self.termination = termination ?? .live(home: directory)
        self.launchAtLogin = launchAtLogin
        activity = ActivityStore(directory: directory)
        loadAlerts = LoadAlertStore(directory: directory)
        self.processGate = processGate
        super.init()
        if defaults === UserDefaults.standard, let uiRule = OriginAlertRule.current(defaults) {
            let metric = LoadAlertMetric(uiRule.metric)
            let unitDiv = uiRule.metric == .cpu ? 1.0 : 1_048_576.0
            let threshold = uiRule.threshold / unitDiv
            let store = loadAlerts
            Task(priority: .utility) {
                // Only the first time. Later the file says what the user wants, also when a rule is gone.
                if !store.hasRulesFile { try? store.mirrorPanelRule(metric: metric, threshold: threshold, enabled: true) }
            }
        }
        screen.menuBarOptions = .load(from: defaults)
        screen.overlayOptions = .load(from: defaults)
        screen.panelAppearance = .stored(in: defaults)
        screen.crtEffectEnabled = defaults.object(forKey: "crtEffectEnabled") as? Bool ?? true
        screen.debugZoneLabelsEnabled = ProcessInfo.processInfo.environment["CYDECK_DEBUG_ZONES"] == "1"
            || (defaults.object(forKey: "debugZoneLabelsEnabled") as? Bool ?? false)
        screen.iceShield = .load(from: defaults)
        screen.soundEnabled = CyberSoundPlayer.loadEnabled(from: defaults)
        if let registration { self.registration = registration }
        let initialRole = "history"
        menuInstanceRole = initialRole
        // Bounded startup cleanup of verified-dead MenuInstance records prevents >64 file accumulation.
        MenuInstance.prune(home: directory, probe: peerProbe())
        if let current = MenuInstance.current(collectorRole: initialRole, bundle: .main) {
            menuInstance = current
            current.write(home: directory)
        }
        refreshLaunchAtLogin()
        Task { @concurrent [weak self, store, history] in
            let recent = await store.run {
                history.points(since: Date().addingTimeInterval(-AppModel.refreshInterval * Double(AppModel.sparklineLength)))
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if screen.cpuHistory.isEmpty {
                    screen.cpuHistory = recent.compactMap(\.cpuPercent).suffix(Self.sparklineLength).map { self.point($0) }
                }
                if screen.gpuHistory.isEmpty {
                    screen.gpuHistory = recent.compactMap(\.gpuPercent).suffix(Self.sparklineLength).map { self.point($0) }
                }
                if !screen.cpuHistory.isEmpty || !screen.gpuHistory.isEmpty {
                    publishScreen()
                    statusUpdates.send()
                }
            }
        }
        refresh()
        scheduleTimer()
    }

    /// Removes this launch's `MenuInstance` file cleanly on quit. Serialized on MainActor with startup and role updates.
    func shutdown() {
        menuInstanceShutDown = true
        timer?.invalidate()
        timer = nil
        activityWatch?.cancel()
        primeFollowUp?.cancel()
        primeFollowUp = nil
        if let instance = menuInstance {
            menuInstance = nil
            instance.remove(home: homeDirectory)
        }
    }

    /// Serialized synchronously on MainActor (same isolation as startup and `shutdown()`) so a role change can never
    /// race removal on quit. Only writes on an actual transition.
    func updateMenuInstanceCollectorRole(_ role: String?) {
        guard !menuInstanceShutDown, role != menuInstanceRole else { return }
        menuInstanceRole = role
        guard var current = menuInstance else { return }
        current.collectorRole = role.map { String($0.prefix(32)) }
        menuInstance = current
        current.write(home: homeDirectory)
    }

    deinit {
        timer?.invalidate()
        activityWatch?.cancel()
        primeFollowUp?.cancel()
        if let activityToken { activityLease.release(activityToken) }
        menuInstance?.remove(home: homeDirectory)
    }

    private func point(_ value: Double) -> CPUPoint {
        pointID += 1
        return CPUPoint(id: pointID, value: value)
    }

    /// One timer tick. Each background lane is single-flight, so when a pass slows down under 100 % CPU the
    /// 2 s ticks coalesce instead of piling up.
    override func refresh() {
        refreshTelemetry()
        refreshProcesses()
        refreshActivity()
        refreshExternalDevices()
    }

    /// Zero-TCC external implant probe, polled every 4s only while a Host is exposed.
    private func refreshExternalDevices() {
        guard processGate.ticket() != nil, !devicesInFlight else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard screen.externalDevices == nil || now - lastDevicesSample >= 4.0 else { return }
        devicesInFlight = true
        lastDevicesSample = now
        let gate = processGate
        let ticket = gate.ticket()
        Task(priority: .utility) { @concurrent [weak self, lanes] in
            let report = await lanes.externalDevices()
            await MainActor.run { [weak self] in
                guard let self else { return }
                devicesInFlight = false
                guard let ticket, gate.allows(ticket) else { return }
                if screen.externalDevices?.slots != report.slots {
                    screen.externalDevices = report
                    publishScreen()
                }
            }
        }
    }

    /// Fast lane: system metrics, sparklines and the menu bar. One pass in flight plus one coalesced follow-up.
    private func refreshTelemetry() {
        guard !fastInFlight else {
            fastPending = true
            return
        }
        fastInFlight = true
        // An exposed Host is the user waiting on the panel: don't let a background compile starve its updates.
        Task(priority: processGate.ticket() != nil || overlayVisible ? .userInitiated : .utility) { @concurrent [weak self, lanes] in
            let snapshot = await lanes.fast()
            await MainActor.run { [weak self] in
                guard let self else { return }
                fastInFlight = false
                apply(snapshot: snapshot)
                if fastPending {
                    fastPending = false
                    refreshTelemetry()
                }
            }
        }
    }

    private var currentCPUPercent: Double? {
        guard let sample = screen.sample, sample.isAvailable("cpu") else { return nil }
        return sample.cpu.usagePercent
    }

    /// Heavy lane: only while a Host is exposed and something needs the processes, never two scans at once, spaced by
    /// `HighLoadPolicy`.
    private func refreshProcesses() {
        guard needsProcesses, let generation = processGate.ticket(), !processInFlight else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard scanPolicy.isDue(at: now, cpuPercent: currentCPUPercent) else { return }
        scanPolicy.began(at: now)
        processInFlight = true
        let buildsTree = needsProcessTree
        let readsOrphans = buildsTree && (now - lastOrphanRead >= 10)
        if readsOrphans { lastOrphanRead = now }
        let request = ProcessScanRequest(generation: generation, sessions: screen.agents,
                                         rule: OriginAlertRule.current(defaults), home: history.directory,
                                         readsOrphans: readsOrphans, inspectedZone: inspectedZone,
                                         sampleAllZones: screen.panelAppearance == .dem,
                                         buildsTree: buildsTree)
        Task(priority: .utility) { @concurrent [weak self, lanes] in
            let started = Proc.nowNs()
            let result = await lanes.processes(request)
            let duration = Double(Proc.nowNs() - started) / 1e9
            await MainActor.run { [weak self] in self?.finishProcessScan(result, request: request, duration: duration) }
        }
    }

    private func finishProcessScan(_ result: ProcessScanResult, request: ProcessScanRequest, duration: TimeInterval) {
        processInFlight = false
        if let work = result.work { scanPolicy.finished(duration: work.duration, readAt: work.readAt) }
        else { scanPolicy.finished(duration: duration) }
        // The first scan only primes the counters: the next one reads the orphans.
        if request.readsOrphans, result.orphans == nil { lastOrphanRead = -.infinity }
        var published = false
        let wantsZones = inspectedZone != nil || screen.panelAppearance == .dem
        if let zone = result.zoneProcesses, processGate.allows(request.generation), wantsZones {
            screen.zoneProcesses = zone.keepingRows(of: screen.zoneProcesses)
            published = true
            // Right after a priming pass while DEM is exposed or a bay is unfolding, schedule one fast follow-up
            // so real deltas land promptly without waiting for the next slow tick.
            if !zone.isPrimed, primeFollowUp == nil {
                primeFollowUp = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: Self.zoneRescan)
                    guard let self, !Task.isCancelled else { return }
                    self.primeFollowUp = nil
                    guard self.inspectedZone != nil || self.screen.panelAppearance == .dem else { return }
                    self.scanPolicy.reset()
                    self.refreshProcesses()
                }
            }
        }
        if screen.loadAlertRules != result.loadAlertRules || screen.recentLoadAlertEvents != result.recentLoadAlertEvents {
            screen.loadAlertRules = result.loadAlertRules
            screen.recentLoadAlertEvents = result.recentLoadAlertEvents
            published = true
        }
        if !result.loadAlertEvents.isEmpty {
            let events = result.loadAlertEvents
            let loadAlerts = self.loadAlerts
            Task(priority: .utility) { @concurrent [store] in
                await store.run { loadAlerts.appendEvents(events) }
            }
            screen.recentLoadAlertEvents = Array((screen.recentLoadAlertEvents + events).suffix(5))
            published = true
            notifyLoadAlerts(events, uiRule: request.rule, alreadyNotifiedPIDs: Set(result.alerts.map(\.pid)), generation: request.generation)
        }
        // A screen that closed during the scan has no use for its list, and the next one must not start with it.
        if result.fresh, request.buildsTree, processGate.allows(request.generation), needsProcessTree {
            screen.tree = result.tree
            if let orphans = result.orphans { screen.orphans = orphans }
            if !result.top.isEmpty { screen.topProcesses = result.top }
            if !result.alerts.isEmpty, let rule = request.rule {
                notify(result.alerts, rule: rule, generation: request.generation)
            }
            published = true
        }
        if published { publishScreen() }
        // A Host was exposed again while a stale scan ran: scan for the new generation now.
        if processRescan {
            processRescan = false
            refreshProcesses()
        }
    }

    private nonisolated static func registrationHintState(_ state: RegistrationState?) -> RegistrationHint.State {
        switch state {
        case .installed?: .registered
        case .pathUpdateNeeded?: .needsUpdate
        case .nameConflict?: .conflict
        case .notInstalled?, .agentNotFound?: .notRegistered
        case .checkFailed?, nil: .unknown
        }
    }

    private struct SessionIdentity: Hashable {
        let key: String
        let pid: Int32
        let startToken: String?
    }

    private nonisolated static func sessionIdentities(_ list: [ActivityStore.Presence]) -> Set<SessionIdentity> {
        Set(list.map { SessionIdentity(key: $0.peerID ?? $0.name, pid: $0.pid, startToken: $0.startToken) })
    }

    /// A panel that plays requests needs one while it runs, so the files are looked at more often than the 2 s refresh
    /// does. One look is two `stat` calls. Nothing is read until one of them changes.
    override func watchActivity(_ on: Bool) {
        guard on != (activityWatch != nil) else { return }
        activityWatch?.cancel()
        activityWatch = nil
        guard on, !menuInstanceShutDown else { return }
        activityWatch = Task { @concurrent [weak self, activity] in
            var token = activity.changeToken()
            while (try? await Task.sleep(for: Self.activityWatchInterval, tolerance: .milliseconds(50))) != nil {
                let next = activity.changeToken()
                guard next != token else { continue }
                token = next
                guard let self else { return }
                await self.refreshActivity()
            }
        }
    }

    /// Agent presence, collaboration reduction, and recent calls. One pass at a time.
    private func refreshActivity() {
        guard !activityInFlight else { activityAgain = true; return }
        activityInFlight = true
        activityAgain = false
        let hints = AgentTarget.allCases.map { target in
            RegistrationHint(target: target.rawValue, state: Self.registrationHintState(screen.registrations[target]?.state))
        }
        Task { @concurrent [weak self, store, activity, activityPoll, peerProbe, siblingCLIBuildID] in
            let update = await store.run { () -> (agents: [ActivityStore.Presence], calls: [ActivityStore.Call]?, collaboration: CollaborationSnapshot)? in
                let probe = peerProbe()
                let uptimeNS = Proc.nowNs()
                let due = activityPoll.due(token: activity.changeToken(), recheck: Self.agentRecheckInterval)
                if due {
                    var scan = activity.scanPeers(prune: true, probe: probe)
                    if var loaded = scan {
                        for index in loaded.records.indices {
                            loaded.records[index].target = AppModel.target(of: loaded.records[index].presence)?.rawValue
                        }
                        scan = loaded
                    }
                    let reduced = activityPoll.reduce(bootID: probe.bootID, uptimeNS: uptimeNS, scan: scan,
                                                      registrations: hints, siblingCLIBuildID: siblingCLIBuildID,
                                                      probe: probe)
                    let calls = activity.recentCalls(limit: Self.visibleCallLimit).reversed()
                    return (reduced.agents, Array(calls), reduced.collaboration)
                }
                guard let rechecked = activityPoll.recheckIfNeeded(probe: probe, uptimeNS: uptimeNS,
                                                                   registrations: hints,
                                                                   siblingCLIBuildID: siblingCLIBuildID) else {
                    return nil
                }
                return (rechecked.agents, nil, rechecked.collaboration)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                activityInFlight = false
                defer { if activityAgain { refreshActivity() } }
                guard let update else { return }
                var changed = false
                if screen.agents != update.agents {
                    let identitiesChanged = Self.sessionIdentities(screen.agents) != Self.sessionIdentities(update.agents)
                    screen.agents = update.agents
                    if identitiesChanged { sessionsChanged?() }
                    changed = true
                }
                if let calls = update.calls, screen.recentCalls != calls {
                    if calls.contains(where: { !self.screen.recentCalls.contains($0) }) { screen.quietEvent = PanelTrace.now }
                    screen.recentCalls = calls
                    changed = true
                }
                if screen.collaboration != update.collaboration {
                    screen.collaboration = update.collaboration
                    changed = true
                }
                guard changed else { return }
                publishScreen()
                statusUpdates.send()
            }
        }
    }

    private func notify(_ rows: [AgentSessions.Busy], rule: OriginAlertRule, generation: UInt64?) {
        guard OriginAlertRule.supportsNotifications else { return }
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized else { return }
            for row in rows {
                guard processGate.allows(generation), OriginAlertRule.current(defaults) == rule else { return }
                let content = UNMutableNotificationContent()
                content.title = "\(row.name) · \(rule.metric.label) \(rule.metric.reading(row))"
                content.body = row.originLabel
                try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            }
        }
    }

    private func notifyLoadAlerts(_ events: [LoadAlertEvent], uiRule: OriginAlertRule?,
                                  alreadyNotifiedPIDs: Set<Int32>, generation: UInt64?) {
        guard OriginAlertRule.supportsNotifications else { return }
        let uiMetric = uiRule.map { LoadAlertMetric($0.metric) }
        let distinct = events.filter { !(uiMetric == $0.metric && alreadyNotifiedPIDs.contains($0.pid)) }
        guard !distinct.isEmpty else { return }
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized else { return }
            for event in distinct {
                guard processGate.allows(generation) else { return }
                let content = UNMutableNotificationContent()
                content.categoryIdentifier = "cydeck.load"
                content.title = "\(event.name) · \(event.metric.rawValue.uppercased()) \(String(format: "%.1f", event.value)) \(event.unit)"
                if let agentPid = event.agentPid {
                    content.body = "\(event.agentName ?? L10n.text("agent.name")) (PID \(agentPid))"
                } else {
                    content.body = originReasonText(event.unattributed)
                }
                try? await center.add(UNNotificationRequest(identifier: event.id, content: content, trigger: nil))
            }
        }
    }

    private func apply(snapshot: Snapshot) {
        guard snapshot.sampleIntervalSeconds > 0 else { return }
        let previousWarnings = activeWarnings
        let currentWarnings = PanelWarning.active(in: snapshot)
        activeWarnings = currentWarnings
        if currentWarnings.contains(where: { !previousWarnings.contains($0) }) {
            screen.quietEvent = PanelTrace.now
            if processGate.ticket() != nil { CyberSoundPlayer.shared.play(.warning) }
        }
        if previousWarnings.isEmpty, !currentWarnings.isEmpty { screen.warningGeneration += 1 }
        screen.sample = snapshot
        memoryRead?(snapshot.isAvailable("memoryPressure") ? snapshot.memory.pressure : "unknown",
                    snapshot.isAvailable("swap") ? snapshot.memory.swapUsedBytes : nil)
        if snapshot.isAvailable("cpu") {
            screen.cpuHistory.append(point(snapshot.cpu.usagePercent))
            if screen.cpuHistory.count > Self.sparklineLength { screen.cpuHistory.removeFirst() }
        }
        if snapshot.isAvailable("gpu"), let gpu = snapshot.gpu {
            screen.gpuHistory.append(point(gpu.usagePercent))
            if screen.gpuHistory.count > Self.sparklineLength { screen.gpuHistory.removeFirst() }
        }
        PanelTrace.event("Sample published")
        publishScreen()
        statusUpdates.send()
        recordHistory(HistoryPoint(snapshot: snapshot))
    }

    /// History writes: one batch at a time; points that arrive meanwhile wait in a backlog
    /// capped at `historyBacklogLimit` (oldest dropped), so a disk stall never queues unbounded work.
    private func recordHistory(_ point: HistoryPoint) {
        historyBacklog.append(point)
        if historyBacklog.count > Self.historyBacklogLimit {
            historyBacklog.removeFirst(historyBacklog.count - Self.historyBacklogLimit)
        }
        if !historyWriting { writeHistory() }
    }

    private func writeHistory() {
        guard !historyBacklog.isEmpty else { return }
        let batch = historyBacklog
        historyBacklog.removeAll()
        historyWriting = true
        Task { @concurrent [weak self, store, history] in
            let message = await store.run { () -> String? in
                var message: String?
                for point in batch {
                    do {
                        try history.record(point)
                        message = nil
                    } catch {
                        message = "\(error)"
                    }
                }
                return message
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                historyWriting = false
                if screen.recordingError != message {
                    screen.recordingError = message
                    updateMenuInstanceCollectorRole(message == nil ? "history" : "degraded")
                    publishScreen()
                }
                writeHistory()
            }
        }
    }

    // MARK: Orphans

    struct TerminationResult: Equatable {
        let pid: Int32
        let name: String
        let message: String
        let isError: Bool
    }

    /// Runs the confirmed termination off the main thread and shows its result (ORP-035).
    func terminate(_ row: OrphanReport.Row) {
        showTermination(.init(pid: row.pid, name: row.name, message: L10n.text("termination.sending"), isError: false))
        let language = L10n.language
        Task(priority: .userInitiated) { @concurrent [weak self, termination] in
            let outcome = await OrphanTermination.run(pid: row.pid, startToken: row.startToken, agent: row.agent, system: termination)
            await MainActor.run { [weak self] in
                guard let self else { return }
                lastOrphanRead = -.infinity
                let message = L10n.withLocale(language.rawValue) { outcome.message }
                showTermination(.init(pid: row.pid, name: row.name, message: message, isError: outcome.isError))
            }
        }
    }

    private func showTermination(_ result: TerminationResult) {
        screen.terminations.removeAll { $0.pid == result.pid && $0.name == result.name }
        screen.terminations.insert(result, at: 0)
        screen.terminations = Array(screen.terminations.prefix(3))
        publishScreen()
    }

    // MARK: Menu bar

    /// A metric that couldn't be read shows "—", never 0%.
    nonisolated static func title(for s: Snapshot) -> String {
        let cpu = s.isAvailable("cpu") ? "\(Int(s.cpu.usagePercent.rounded()))%" : "—"
        let mem = s.isAvailable("memory") ? "\(Int(s.memory.usedPercent.rounded()))%" : "—"
        if s.gpu != nil || !s.isAvailable("gpu") {
            let gpu = (s.isAvailable("gpu") ? s.gpu.map { "\(Int($0.usagePercent.rounded()))%" } : nil) ?? "—"
            return "CPU \(cpu)  GPU \(gpu)  MEM \(mem)"
        }
        return "CPU \(cpu)  MEM \(mem)"
    }

    /// True for a few seconds after an agent called a tool, so the menu bar can show it.
    var agentActiveRecently: Bool {
        guard let last = screen.recentCalls.first else { return false }
        return Date().timeIntervalSince(last.date) < 6
    }

    var cliPath: String {
        let dir = Bundle.main.executableURL?.deletingLastPathComponent()
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        return dir.appendingPathComponent("cydeck").path
    }

    // MARK: Launch at login

    func refreshLaunchAtLogin() {
        guard !screen.launchAtLogin.busy else { return }
        let language = L10n.language
        // The lane also delivers the result, so a status read before a change can't overwrite the change.
        loginItem.add { [weak self, launchAtLogin] in
            let status = await launchAtLogin.status()
            let next = L10n.withLocale(language.rawValue) {
                LaunchAtLoginState.refreshed(from: status)
            }
            await MainActor.run { [weak self] in
                guard let self, !screen.launchAtLogin.busy, screen.launchAtLogin != next else { return }
                screen.launchAtLogin = next
                publishScreen()
                statusUpdates.send()
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !screen.launchAtLogin.busy else { return }
        let language = L10n.language
        screen.launchAtLogin.busy = true
        screen.launchAtLogin.message = nil
        screen.launchAtLogin.messageIsError = false
        screen.launchAtLogin.offerSettings = false
        publishScreen()
        statusUpdates.send()
        loginItem.add { [weak self, launchAtLogin] in
            var after = await launchAtLogin.status(), failure: Error?
            if after != .unsupported {
                do {
                    try await launchAtLogin.setEnabled(enabled)
                } catch {
                    failure = error
                    LaunchAtLoginOperations.logFailure(error, enabled: enabled)
                }
                after = await launchAtLogin.status()
            }
            await MainActor.run { [weak self, after, failure] in
                guard let self else { return }
                screen.launchAtLogin = L10n.withLocale(language.rawValue) {
                    .applied(requested: enabled, after: after, error: failure)
                }
                publishScreen()
                statusUpdates.send()
            }
        }
    }

    func openLoginItemsSettings() {
        launchAtLogin.openSettings()
    }

    // MARK: Agent registration

    override func refreshRegistrations() {
        let targets = AgentTarget.allCases.filter { screen.registrations[$0]?.busy != true }
        for t in targets {
            var row = screen.registrations[t] ?? AgentRow()
            if row.state != nil { row.busyGeneration += 1 }
            row.operation = L10n.text("agent.checking")
            screen.registrations[t] = row
            checking.insert(t)
            Task(priority: .userInitiated) { @concurrent [weak self, registration] in
                let status = await registration.status(t)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    var row = screen.registrations[t] ?? AgentRow()
                    row.state = status.state
                    row.cliPath = status.cliPath
                    row.fingerprint = status.entryFingerprint
                    row.operation = nil
                    screen.registrations[t] = row
                    checking.remove(t)
                    if let fingerprint = confirmedReplacements.removeValue(forKey: t) {
                        perform(.replace(fingerprint: fingerprint), t)
                    } else {
                        publishScreen()
                    }
                }
            }
        }
        if !targets.isEmpty { publishScreen() }
    }

    enum Action: Equatable {
        case connect, disconnect
        /// Overwrite another server named cydeck; `fingerprint` names the entry the user confirmed.
        case replace(fingerprint: String)
    }

    struct RegistrationOperations {
        let status: @Sendable (AgentTarget) async -> RegistrationStatus
        let perform: @Sendable (Action, AgentTarget) async -> RegistrationOutcome

        init(status: @escaping @Sendable (AgentTarget) async -> RegistrationStatus,
             perform: @escaping @Sendable (Action, AgentTarget) async -> RegistrationOutcome) {
            self.status = status
            self.perform = perform
        }

        init(_ registrar: AgentRegistrar) {
            self.init(status: { await registrar.status($0) }, perform: { action, target in
                switch action {
                case .connect: return await registrar.install(target)
                case .disconnect: return await registrar.uninstall(target)
                case .replace(let fingerprint): return await registrar.replaceConfirmedConflict(target, fingerprint: fingerprint)
                }
            })
        }
    }

    override func perform(_ action: Action, _ target: AgentTarget) {
        if case .replace(let fingerprint) = action, checking.contains(target) {
            if confirmedReplacements[target] == nil { confirmedReplacements[target] = fingerprint }
            return
        }
        guard screen.registrations[target]?.busy != true else { return }
        var row = screen.registrations[target] ?? AgentRow()
        if row.state != nil { row.busyGeneration += 1 }
        switch action {
        case .connect: row.operation = L10n.text("agent.connecting")
        case .disconnect: row.operation = L10n.text("agent.disconnecting")
        case .replace: row.operation = L10n.text("agent.replacing")
        }
        row.message = nil
        row.messageDetail = nil
        screen.registrations[target] = row
        publishScreen()
        let language = L10n.language
        Task(priority: .userInitiated) { @concurrent [weak self, registration] in
            let outcome = await registration.perform(action, target)
            await MainActor.run { [weak self] in
                guard let self else { return }
                var row = screen.registrations[target] ?? AgentRow()
                row.operation = nil
                row.resultID = (screen.registrations.values.map(\.resultID).max() ?? 0) + 1
                row.state = outcome.status.state
                row.cliPath = outcome.status.cliPath
                row.fingerprint = outcome.status.entryFingerprint
                row.messageIsError = !outcome.ok
                row.message = L10n.withLocale(language.rawValue) { Self.message(for: outcome) }
                row.messageDetail = outcome.ok ? outcome.backup : outcome.message
                screen.registrations[target] = row
                CyberSoundPlayer.shared.play(outcome.ok ? .success : .warning)
                publishScreen()
            }
        }
    }

    nonisolated static func message(for o: RegistrationOutcome) -> String {
        // The folder of the agent is short enough to read, and its newest file is the backup. The tooltip has the whole path.
        let backup = o.backup.map {
            L10n.text("agent.backup", (($0 as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
        } ?? ""
        guard o.ok else {
            // A change was attempted (a backup exists) or may have been: report the state read back afterwards,
            // not a guess like "left unchanged". The registrar's exact words are in the row's tooltip.
            if o.backup == nil {
                switch o.status.state {
                case .agentNotFound: return L10n.text("agent.missing", o.target.displayName)
                case .nameConflict: return L10n.text("agent.conflict")
                case .checkFailed: return L10n.text("agent.unreadable")
                default: break
                }
            }
            return L10n.text("agent.failure", stateLabel(o.status.state), backup)
        }
        switch o.action {
        case "replaced":
            return L10n.text("agent.replaced") + (o.target == .claudeDesktop ? L10n.text("agent.restart") : L10n.text("agent.newSession")) + backup
        case "registered", "updated", "already_registered":
            return o.target == .claudeDesktop ? L10n.text("agent.registeredRestart") : L10n.text("agent.registeredSession")
        case "removed", "not_registered":
            return o.target == .claudeDesktop ? L10n.text("agent.disconnectedRestart") : L10n.text("agent.disconnected")
        default:
            return o.message
        }
    }

    /// Localized label for a registration state (the row's status text and failure summaries).
    nonisolated static func stateLabel(_ state: RegistrationState) -> String {
        switch state {
        case .notInstalled: return L10n.text("agent.offline")
        case .installed: return L10n.text("agent.registered")
        case .pathUpdateNeeded: return L10n.text("agent.pathChanged")
        case .nameConflict: return L10n.text("agent.otherEntry")
        case .checkFailed: return L10n.text("agent.checkFailed")
        case .agentNotFound: return L10n.text("agent.notInstalled")
        }
    }

    /// Which agent target a connected session belongs to (from its handshake name), if any.
    nonisolated static func target(of p: ActivityStore.Presence) -> AgentTarget? {
        target(client: p.client ?? p.name, agentName: p.agentName)
    }

    /// Agent target of a client or session name (`claude-code`, `codex`, …), if any.
    nonisolated static func target(client: String, agentName: String? = nil) -> AgentTarget? {
        let c = client.lowercased()
        if c.contains("claude-code") || c == "claude code" { return .claudeCode }
        if c.contains("codex") { return .codex }
        if c.contains("antigravity") || c == "agy" { return .antigravity }
        if c.contains("claude-ai") || c.contains("claude desktop") { return .claudeDesktop }
        if c.contains("cursor") { return .cursor }
        if agentName?.lowercased() == "agy" { return .antigravity }
        return nil
    }

}

/// Remembers the last activity change token, cached scan, reconciled verified connected sessions, and
/// `CollaborationReducer`; used only on `AppModel.store`.
final class ActivityPoll: @unchecked Sendable {
    /// Mirrors `CollaborationReducer.recentNS` (10 s) so an unread peer whose process proof becomes `.unverified`
    /// (e.g. `.denied`) expires out of `connectedAgents` instead of remaining cached indefinitely.
    static let proofExpiryNS: UInt64 = 10_000_000_000
    /// Mirrors `CollaborationReducer.maxRetainedPeers` (128) so unread recovery cache stays strictly bounded.
    static let maxRetainedConnected = 128

    private struct CachedAgent {
        var presence: ActivityStore.Presence
        var lastProvenNS: UInt64
    }

    private var token: String?
    private var lastRead = Date.distantPast
    private var lastBootID: String?
    private var lastScan: ActivityStore.Scan?
    private var lastHints: [RegistrationHint] = []
    private var lastSnapshot: CollaborationSnapshot?
    /// Reconciled live verified/legacy presences for `screen.agents` (`StatusItem`, `OverlayPresentation`, `ProcessTree`).
    /// Never includes `.unverified`/denied rows; preserves unread peers while proven (or within 10 s expiry, max 128);
    /// removes proven exits immediately.
    private var connectedByID: [UUID: CachedAgent] = [:]
    private var reducer = CollaborationReducer()

    func due(token new: String, recheck: TimeInterval) -> Bool {
        let now = Date()
        guard new != token || now.timeIntervalSince(lastRead) >= recheck else { return false }
        token = new
        lastRead = now
        return true
    }

    func reduce(bootID: String, uptimeNS: UInt64, scan: ActivityStore.Scan?, registrations: [RegistrationHint],
                siblingCLIBuildID: String?, probe: ProcessProbe) -> (agents: [ActivityStore.Presence], collaboration: CollaborationSnapshot) {
        lastScan = scan
        lastHints = registrations
        if !bootID.isEmpty {
            if let old = lastBootID, old != bootID { connectedByID.removeAll() }
            lastBootID = bootID
        }
        let input = CollaborationReducer.Input(bootID: bootID, uptimeNS: uptimeNS, scan: scan,
                                               registrations: registrations, siblingCLIBuildID: siblingCLIBuildID)
        let snapshot = reducer.reduce(input, revalidate: probe.check)
        lastSnapshot = snapshot
        let agents = reconcileConnected(scan: scan, snapshot: snapshot, uptimeNS: uptimeNS, probe: probe)
        return (agents, snapshot)
    }

    /// Reconciles `connectedByID` with proof, scan coverage, `endedPeerIDs`, 10 s denial expiry, 128 cap, and live
    /// `probe` revalidation so:
    /// - `.unverified` / denied records read from disk never leak into `screen.agents`,
    /// - unread peers stay connected while verified, expire after 10 s when denied/unverified, and stay capped at 128,
    /// - proven-dead peers are evicted immediately even on `nil` scans or unchanged-token ticks.
    private func reconcileConnected(scan: ActivityStore.Scan?, snapshot: CollaborationSnapshot,
                                    uptimeNS: UInt64, probe: ProcessProbe) -> [ActivityStore.Presence] {
        var ended = scan?.endedPeerIDs ?? []
        for peer in snapshot.peers where peer.phase == .disconnected {
            ended.insert(peer.peerID)
        }
        for id in ended { connectedByID.removeValue(forKey: id) }

        if let scan {
            var seenProven = Set<UUID>()
            for record in scan.records {
                let id = CollaborationReducer.peerID(of: record)
                switch record.proof {
                case .verified, .legacy:
                    connectedByID[id] = CachedAgent(presence: record.presence, lastProvenNS: uptimeNS)
                    seenProven.insert(id)
                case .unverified, .dead:
                    // A read record whose proof is denied/unverified or dead must never remain in connectedAgents.
                    connectedByID.removeValue(forKey: id)
                }
            }
            if scan.coverage.complete {
                // Keep every verified/legacy peer read in the complete scan (never discard current proven peers).
                connectedByID = connectedByID.filter { seenProven.contains($0.key) }
            } else {
                // Incomplete scan: keep all current read peers; revalidate unread entries with 10 s denial expiry & 128 cap.
                reconcileUnread(excluding: seenProven, uptimeNS: uptimeNS, probe: probe)
            }
        } else {
            // Failed/nil scan: revalidate unread entries with immediate death eviction, 10 s denial expiry, & 128 cap.
            reconcileUnread(excluding: [], uptimeNS: uptimeNS, probe: probe)
        }

        return connectedByID.values.map(\.presence).sorted {
            ($0.connectedAt, $0.name, $0.peerID ?? "") < ($1.connectedAt, $1.name, $1.peerID ?? "")
        }
    }

    /// Revalidates only unread cached peers: refreshes verified/legacy proofs, evicts proven deaths immediately,
    /// expires denied/unverified entries after `proofExpiryNS` (10 s), and caps unread retention at `maxRetainedConnected` (128)
    /// without ever discarding currently read verified peers.
    private func reconcileUnread(excluding seenProven: Set<UUID>, uptimeNS: UInt64, probe: ProcessProbe) {
        var unreadIDs: [UUID] = []
        for (id, cached) in connectedByID where !seenProven.contains(id) {
            switch cached.presence.proof(probe) {
            case .verified, .legacy:
                connectedByID[id]?.lastProvenNS = uptimeNS
                unreadIDs.append(id)
            case .dead:
                connectedByID.removeValue(forKey: id)
            case .unverified:
                if uptimeNS < cached.lastProvenNS || uptimeNS - cached.lastProvenNS > Self.proofExpiryNS {
                    connectedByID.removeValue(forKey: id)
                } else {
                    unreadIDs.append(id)
                }
            }
        }
        if unreadIDs.count > Self.maxRetainedConnected {
            let keptUnread = Set(unreadIDs.sorted { a, b in
                let lhs = connectedByID[a]!, rhs = connectedByID[b]!
                if lhs.lastProvenNS != rhs.lastProvenNS {
                    return lhs.lastProvenNS > rhs.lastProvenNS
                }
                if lhs.presence.connectedAt != rhs.presence.connectedAt {
                    return lhs.presence.connectedAt > rhs.presence.connectedAt
                }
                return a.uuidString < b.uuidString
            }.prefix(Self.maxRetainedConnected))
            for id in unreadIDs where !keptUnread.contains(id) {
                connectedByID.removeValue(forKey: id)
            }
        }
    }

    /// Rechecks cached live process identities on ticks where the directory token did not change so a crashed peer
    /// detaches on the next 2 s tick without waiting for the 30 s forced recheck.
    func recheckIfNeeded(probe: ProcessProbe, uptimeNS: UInt64, registrations: [RegistrationHint],
                         siblingCLIBuildID: String?) -> (agents: [ActivityStore.Presence], collaboration: CollaborationSnapshot)? {
        let hasCachedRecords = !(lastScan?.records.isEmpty ?? true)
        let hasRetainedOrLeaving = !(lastSnapshot?.peers.isEmpty ?? true) || !connectedByID.isEmpty
        let hintsChanged = registrations != lastHints
        guard hasCachedRecords || hasRetainedOrLeaving || hintsChanged else { return nil }
        var updatedScan = lastScan
        if var scan = updatedScan {
            var alive: [CollaborationReducer.Record] = []
            var ended = scan.endedPeerIDs
            for var record in scan.records {
                let proof = record.presence.proof(probe)
                if proof == .dead {
                    ended.insert(CollaborationReducer.peerID(of: record))
                    continue
                }
                record.proof = proof
                record.parent = record.presence.parent(probe)
                alive.append(record)
            }
            scan.records = alive
            scan.endedPeerIDs = ended
            updatedScan = scan
        }
        return reduce(bootID: probe.bootID, uptimeNS: uptimeNS, scan: updatedScan,
                      registrations: registrations, siblingCLIBuildID: siblingCLIBuildID, probe: probe)
    }
}
