import Darwin
import Foundation

/// `wait_for`: suspend until a condition holds or a timeout passes.
public enum WaitCondition: Sendable {
    public enum Scope: Sendable {
        case system
        case track(String)
        case selector(ProcessSelector)
    }
    case cpuIdle(Scope, belowPercent: Double)
    case processExit(pid: Int32, startToken: String?)
    case processStarted(ProcessSelector, newOnly: Bool)
    case diskFree(path: String, bytes: UInt64)
    case portListening(UInt16)
    case memoryPressureNormal
    case loadAlert(metric: LoadAlertMetric?, threshold: Double?)

    public var name: String {
        switch self {
        case .cpuIdle: return "cpu_idle"
        case .processExit: return "process_exit"
        case .processStarted: return "process_started"
        case .diskFree: return "disk_free_above"
        case .portListening: return "port_listening"
        case .memoryPressureNormal: return "memory_pressure_normal"
        case .loadAlert: return "load_alert"
        }
    }
    public var minimumTimeout: Double {
        switch self {
        case .cpuIdle: return 2.5
        case .loadAlert: return 2.0
        case .memoryPressureNormal: return 1.5
        default: return 1
        }
    }

}

public struct WaitResult: Codable, Sendable {
    public struct Observation: Codable, Sendable {
        public var at: Date
        /// cpu_idle: system-wide percent of all cores, or percent of one core summed over the processes.
        public var cpuPercent: Double?
        public var memoryPressure: String?
        public var diskAvailableBytes: UInt64?
        public var diskAvailableForImportantUsageBytes: UInt64?
        public var portListening: Bool?
        public var processAlive: Bool?
        public var valid: Bool
    }

    public struct Culprit: Codable, Sendable {
        public var startToken: String?
        public var ppid: Int32?
        public var pid: Int32
        public var name: String
        /// Average over the wait, percent of one core.
        public var cpuPercent: Double
    }

    /// "met", "timed_out" or "unavailable".
    public var state: String
    public var condition: String
    public var scope: String?
    public var mountPath: String?
    public var thresholdBytes: UInt64?
    public var thresholdPercent: Double?
    public var elapsedSeconds: Double
    public var timeoutSeconds: Double
    public var lastObservation: Observation?
    public var processes: [FindResult.Row]?
    public var processesOmitted: Int?
    public var matched: Int?
    public var culprits: [Culprit]?
    public var loadAlerts: [LoadAlertEvent]?
    public var reason: String?
    /// cpu_idle with argsContain: processes that matched by name/path but whose arguments couldn't be read
    /// (not counted as matches).
    public var argsUnreadable: Int?

    public var summaryLine: String {
        var s = "\(condition) \(state.replacingOccurrences(of: "_", with: " ")) after \(String(format: "%.1f", elapsedSeconds))s"
        if let o = lastObservation {
            if let c = o.cpuPercent { s += String(format: ", last CPU %.1f%%", c) }
            if let p = o.memoryPressure { s += ", pressure \(p)" }
            if let a = o.processAlive { s += a ? ", process still running" : ", process exited" }
        }
        if let alerts = loadAlerts, !alerts.isEmpty {
            s += "; " + alerts.prefix(2).map(\.summaryLine).joined(separator: "; ")
        }
        if let c = culprits, !c.isEmpty {
            s += "; busiest: " + c.map { String(format: "%@ (pid %d) %.0f%%", $0.name, $0.pid, $0.cpuPercent) }.joined(separator: ", ")
        }
        if let r = reason { s += " — \(r)" }
        return s
    }
}

/// Each run owns its observations, process identities and clocks.
public final class Waiter: @unchecked Sendable {
    public static let timeoutRange = 1.0...55.0
    public static let requiredConsecutive = 2

    public let condition: WaitCondition
    public let timeout: TimeInterval
    private let tracks: TrackManager?
    /// Sampling period override (tests: a period far past the timeout shows that the deadline ends the wait).
    var tickPeriod: TimeInterval?
    var readObservation: ((UInt64) async -> Observed)?
    var diskMounts: @Sendable () -> [MountEntry] = { MountEntry.table() }
    var readDisk: @Sendable (String) -> Snapshot.Disk? = { SystemSampler.readDisk(at: $0) }
    private var startNs: UInt64 = 0
    private var deadlineNs: UInt64 = 0
    private var consecutive = 0
    private var last: WaitResult.Observation?
    /// Why the latest observation was not valid, reported if the wait ends without a valid one.
    private var invalidReason: String?

    // CPU state.
    private var prevTicks: SystemSampler.CPUTicks?
    private var prevGroup: [Proc.Key: (cpuNs: UInt64, at: UInt64)] = [:]
    private var prevGroupNs: UInt64?
    private var baseline: [Proc.Key: UInt64] = [:]
    private let directory = ProcessDirectory()
    private var selectorKeys: [Proc.Key] = []
    /// Pids that matched by name/path but whose arguments couldn't be read (argsContain only).
    private var argsUnreadable = Set<Int32>()
    private var lastSelectorScanNs: UInt64?
    /// cpu_idle on a pid: the one instance (pid + start time) being watched.
    private var pidKey: Proc.Key?
    /// cpu_idle on a group: whether any process ever matched.
    private var everMatched = false
    private var initialMatches: Set<Proc.Key>?
    private var observedMount: String?
    private var processResult: FindResult?
    private var exitKey: Proc.Key?
    /// process_exit: what the target runs, when it was last seen alive and when its exit was seen (a Run on `met`).
    private let durations: DurationStore?
    private let loadAlertStore: LoadAlertStore
    private let activity: ActivityStore?
    private var loadSampler: SystemSampler?
    private var loadRules: [LoadAlertRule] = []
    private var loadCursor: String?
    private var triggeredLoadAlerts: [LoadAlertEvent]?
    var commandReader = CommandReader.live
    private var exitCommand = ObservedCommand()
    private var exitLastAliveNs: UInt64 = 0
    private var exitFirstOffset: Int64 = 0
    private var exitSeenNs: UInt64?
    static let exitPollSeconds = 0.25

    public init(condition: WaitCondition, timeout: TimeInterval, tracks: TrackManager? = nil, durations: DurationStore? = nil,
                loadAlerts: LoadAlertStore = LoadAlertStore(), activity: ActivityStore? = nil) {
        self.condition = condition
        self.timeout = min(Self.timeoutRange.upperBound, max(Self.timeoutRange.lowerBound, timeout))
        self.tracks = tracks
        self.durations = durations
        self.loadAlertStore = loadAlerts
        self.activity = activity
    }

    /// Waits for the condition or the timeout. The result never waits for a sampling tick after the timeout.
    /// Throws only `CancellationError`, when the calling task is cancelled.
    public func run() async throws -> WaitResult {
        let attempt = Waiter(condition: condition, timeout: timeout, tracks: tracks, durations: durations,
                             loadAlerts: loadAlertStore, activity: activity)
        attempt.tickPeriod = tickPeriod
        attempt.readObservation = readObservation
        attempt.diskMounts = diskMounts
        attempt.readDisk = readDisk
        attempt.commandReader = commandReader
        return try await attempt.runOnce()
    }

    private func runOnce() async throws -> WaitResult {
        startNs = Proc.nowNs()
        deadlineNs = startNs + UInt64(timeout * 1e9)
        if let why = await prepare() { return finish("unavailable", reason: why) }
        let period: Double
        switch condition {
        case .processStarted, .portListening: period = 0.45
        case .processExit: period = Self.exitPollSeconds
        default: period = 1
        }
        let step = UInt64((tickPeriod ?? period) * 1e9)
        var next = startNs + step
        switch condition {
        case .memoryPressureNormal, .diskFree, .processStarted, .portListening:
            if let result = await tick() { return result }
            next = Proc.nowNs() + step
        default: break
        }
        while true {
            try await sleep(untilNs: min(next, deadlineNs))
            if Proc.nowNs() >= deadlineNs { return timedOut() }
            if let result = await tick() { return result }
            // Ticks that a slow observation overran are dropped, not caught up.
            let now = Proc.nowNs()
            while next <= now { next += step }
        }
    }

    /// `cydeck wait`: `run()`, then a `met` wait writes its queued Run before the process exits (DUR-045).
    public func runToExit() async throws -> WaitResult {
        let result = try await run()
        if result.state == "met" { await durations?.drain() }
        return result
    }

    // MARK: Steps

    private var scopeName: String? {
        guard case .cpuIdle(let scope, _) = condition else { return nil }
        switch scope {
        case .system: return "system"
        case .track: return "track"
        case .selector(let s): return s.kind
        }
    }

    private func prepare() async -> String? {
        switch condition {
        case .processExit(let pid, let token):
            guard let u = Proc.usage(pid) else {
                return Proc.exists(pid) ? "pid \(pid) is owned by another user and can't be watched without root"
                                        : "no process with pid \(pid) at the start of the wait"
            }
            if let token, token != String(u.start) { return "pid \(pid) was reused: startToken differs, the original process already exited" }
            let key = Proc.Key(pid: pid, start: u.start)
            exitKey = key
            exitLastAliveNs = Proc.nowNs()
            exitFirstOffset = DurationClock.offset()
            exitCommand.observe(key, reader: commandReader)
            return nil
        case .memoryPressureNormal, .processStarted, .diskFree, .portListening:
            return nil
        case .loadAlert(let metric, let threshold):
            if let metric {
                loadRules = [LoadAlertRule(metric: metric, threshold: threshold ?? metric.defaultThreshold)]
            } else {
                loadRules = loadAlertStore.loadRules().filter(\.enabled)
            }
            guard !loadRules.isEmpty else {
                return "no load alert rules enabled; configure one with configure_load_alerts or pass metric"
            }
            loadCursor = loadAlertStore.readEvents(limit: 1).last?.id
            let sampler = SystemSampler(slowMetricsInterval: .greatestFiniteMagnitude, includeImportantDiskUsage: false)
            let needsGPU = loadRules.contains { $0.metric == .gpu }
            let needsNet = loadRules.contains { $0.metric == .network }
            _ = sampler.sample(includeProcesses: true, includeGPU: needsGPU, includeNetwork: needsNet)
            loadSampler = sampler
            return nil
        case .cpuIdle(let scope, _):
            switch scope {
            case .system:
                prevTicks = SystemSampler.readCPUTicks()
                guard prevTicks != nil else { return "CPU counters could not be read" }
                baseline = Self.userProcessCPU()
            case .track(let id):
                guard let keys = await tracks?.memberKeys(id) else { return "no running track \(id) in this session" }
                primeGroup(keys)
            case .selector(let selector):
                if case .pid(let pid, let token) = selector {
                    guard let u = Proc.usage(pid) else {
                        return Proc.exists(pid) ? "pid \(pid) is owned by another user; its CPU can't be read without root"
                                                : "no process with pid \(pid) at the start of the wait"
                    }
                    if let token, token != String(u.start) { return "pid \(pid) was reused: startToken differs, the original process already exited" }
                    pidKey = Proc.Key(pid: pid, start: u.start)
                }
                primeGroup(await groupKeys(now: startNs))
            }
            return nil
        }
    }

    /// The result when this observation ends the wait.
    private func tick() async -> WaitResult? {
        let now = Proc.nowNs()
        let obs: Observed
        if let readObservation { obs = await readObservation(now) } else { obs = await observe(now: now) }
        // An observation finished after the deadline doesn't count: the wait already ran out.
        if Proc.nowNs() > deadlineNs { return timedOut() }
        last = obs.observation
        if obs.satisfied && obs.observation.valid { consecutive += 1 } else { consecutive = 0 }
        let needed: Int
        switch condition {
        case .processExit, .processStarted, .diskFree, .portListening, .loadAlert: needed = 1
        default: needed = Self.requiredConsecutive
        }
        if consecutive >= needed { return finish("met") }
        return obs.ended.map { finish("unavailable", reason: $0) }
    }

    private func timedOut() -> WaitResult {
        if case .cpuIdle(let scope, _) = condition, !everMatched {
            if case .system = scope {} else {
                return finish("unavailable", reason: invalidReason ?? "no matching process was found during the wait")
            }
        }
        if case .diskFree = condition { return finish("timed_out", reason: invalidReason) }
        if case .portListening = condition {
            return finish("timed_out", reason: processResult?.note ?? PortLookup.visibilityNote)
        }
        return finish("timed_out", reason: last?.valid == false ? invalidReason : nil)
    }

    struct Observed {
        var observation: WaitResult.Observation
        var satisfied: Bool
        /// Set when no valid observation can happen any more (the watched instance or track is gone).
        var ended: String?
    }

    private func observe(now: UInt64) async -> Observed {
        switch condition {
        case .diskFree(let path, let threshold):
            let probes = ProbeRegistry.storage
            func remaining() -> TimeInterval {
                let time = Proc.nowNs()
                return deadlineNs > time ? Double(deadlineNs - time) / 1e9 : 0
            }
            let key: String?
            if path == "/" || path == VolumeList.bootData {
                key = path
            } else {
                let mounts = await probes.value("mount_table", within: remaining(), patient: true) { [diskMounts] in diskMounts() }
                key = mounts.map { VolumeList.mountKey(for: path, mounts: $0) }
            }
            guard let key, let answer = await probes.value(key, within: remaining(), patient: true, { [readDisk] in .some(readDisk(path)) }) else {
                // The wait has run out of time, or it was cancelled.
                invalidReason = "Volume did not answer"
                return Observed(observation: .init(at: Date(), valid: false), satisfied: false)
            }
            guard let disk = answer else {
                return Observed(observation: .init(at: Date(), valid: false), satisfied: false, ended: "Volume could not be read")
            }
            observedMount = disk.mountPath
            return Observed(observation: .init(at: Date(), diskAvailableBytes: disk.availableBytes,
                                               diskAvailableForImportantUsageBytes: disk.availableForImportantUsageBytes, valid: true),
                            satisfied: disk.availableBytes >= threshold)
        case .processStarted(let selector, let newOnly):
            guard let entries = directory.scan(refreshPath: selector.pathRefreshFilter) else {
                return Observed(observation: .init(at: Date(), valid: false), satisfied: false, ended: "Process table unavailable")
            }
            let selected = directory.select(entries, selector)
            for row in selected.argsUnreadable { argsUnreadable.insert(row.pid) }
            var matches = FindResult(observedAt: Date(), scope: "current_user", selector: selector.kind,
                                     processes: [], matched: 0, truncated: false)
            var observed = Set<Proc.Key>()
            for entry in selected.rows {
                let row = ProcessFinder.read(pid: entry.pid, ppid: entry.ppid, name: entry.name, path: nil)
                guard let token = row.startToken, let start = UInt64(token), entry.isCurrentInstance else { continue }
                let key = Proc.Key(pid: entry.pid, start: start)
                observed.insert(key)
                if newOnly && (initialMatches?.contains(key) ?? true) { continue }
                matches.matched += 1
                if matches.processes.count < 5 { matches.processes.append(row) }
            }
            if newOnly && initialMatches == nil { initialMatches = observed }
            processResult = matches
            return Observed(observation: .init(at: Date(), valid: true), satisfied: matches.matched > 0)
        case .portListening(let port):
            let result = PortLookup.find(port, limit: ProcessFinder.maxLimit)
            processResult = result
            let listening = result.matched > 0
            return Observed(observation: .init(at: Date(), portListening: listening, valid: result.scanAvailable == true), satisfied: listening)
        case .loadAlert(let metric, _):
            let activeRules: [LoadAlertRule]
            if metric != nil {
                activeRules = loadRules
            } else {
                activeRules = loadAlertStore.loadRules().filter(\.enabled)
                guard !activeRules.isEmpty else {
                    return Observed(observation: .init(at: Date(), valid: false), satisfied: false,
                                    ended: "all load alert rules were disabled")
                }
            }
            // Events of CydeckMenu or a session first. They belong to the shared rules, not to a threshold of this wait.
            let stored = metric == nil ? loadAlertStore.readEvents(since: loadCursor, limit: 5) : []
            if !stored.isEmpty {
                triggeredLoadAlerts = stored
                return Observed(observation: .init(at: Date(), valid: true), satisfied: true)
            }
            guard let sampler = loadSampler else {
                return Observed(observation: .init(at: Date(), valid: false), satisfied: false, ended: "sampler unavailable")
            }
            let needsGPU = activeRules.contains { $0.metric == .gpu }
            let needsNet = activeRules.contains { $0.metric == .network }
            let snapshot = sampler.sample(includeProcesses: true, includeGPU: needsGPU, includeNetwork: needsNet)
            let table = Proc.currentUserTable()
            let sessions = activity?.connectedAgents() ?? []
            // A new monitor each time: the wait ends on any process at the threshold, also one that started after the wait.
            let fired = LoadAlertMonitor().evaluate(processes: snapshot.topProcesses ?? [], rules: activeRules,
                                             table: table, sessions: sessions,
                                             fireImmediatelyOnFirstSample: true, at: snapshot.timestamp)
            if !fired.isEmpty {
                // Not stored: a process that was high before the wait is no crossing.
                triggeredLoadAlerts = Array(fired.prefix(5))
                return Observed(observation: .init(at: Date(), valid: true), satisfied: true)
            }
            return Observed(observation: .init(at: Date(), valid: true), satisfied: false)
        case .processExit:
            let before = Proc.nowNs()
            let alive = exitKey.map(Proc.isAlive) ?? false
            if let key = exitKey {
                if alive {
                    exitCommand.observe(key, reader: commandReader)
                    exitLastAliveNs = before
                } else if exitSeenNs == nil { exitSeenNs = Proc.nowNs() }
            }
            return Observed(observation: .init(at: Date(), processAlive: alive, valid: true), satisfied: !alive)

        case .memoryPressureNormal:
            let p = SystemSampler.memoryPressure()
            return Observed(observation: .init(at: Date(), memoryPressure: p, valid: p != "unknown"), satisfied: p == "normal")

        case .cpuIdle(let scope, let below):
            switch scope {
            case .system:
                guard let ticks = SystemSampler.readCPUTicks(), let prev = prevTicks else {
                    invalidReason = "CPU counters could not be read"
                    return Observed(observation: .init(at: Date(), valid: false), satisfied: false)
                }
                prevTicks = ticks
                let user = Double(ticks.user &- prev.user) + Double(ticks.nice &- prev.nice)
                let busy = user + Double(ticks.system &- prev.system)
                let total = busy + Double(ticks.idle &- prev.idle)
                guard total > 0 else {
                    invalidReason = "CPU counters did not advance"
                    return Observed(observation: .init(at: Date(), valid: false), satisfied: false)
                }
                everMatched = true
                let pct = Proc.round1(busy / total * 100)
                return Observed(observation: .init(at: Date(), cpuPercent: pct, valid: true), satisfied: pct < below)
            case .track(let id):
                guard let keys = await tracks?.memberKeys(id) else {
                    return Observed(observation: .init(at: Date(), valid: false), satisfied: false,
                                    ended: "track \(id) is no longer running")
                }
                return groupObservation(keys: keys, now: now, below: below, ended: nil)
            case .selector:
                let keys = await groupKeys(now: now)
                var ended: String?
                if let k = pidKey, !Proc.isAlive(k) { ended = "pid \(k.pid) exited during the wait (use process_exit to wait for an exit)" }
                return groupObservation(keys: keys, now: now, below: below, ended: ended)
            }
        }
    }

    private func groupObservation(keys: [Proc.Key], now: UInt64, below: Double, ended: String?) -> Observed {
        if let ended { return Observed(observation: .init(at: Date(), valid: false), satisfied: false, ended: ended) }
        let pct = groupCPU(keys: keys, now: now)
        return Observed(observation: .init(at: Date(), cpuPercent: pct.map(Proc.round1), valid: pct != nil),
                        satisfied: (pct ?? .infinity) < below)
    }

    private func groupKeys(now: UInt64) async -> [Proc.Key] {
        guard case .cpuIdle(let scope, _) = condition else { return [] }
        switch scope {
        case .system: return []
        case .track(let id): return await tracks?.memberKeys(id) ?? []
        case .selector(let selector):
            if case .pid = selector { return pidKey.map { [$0] } ?? [] }
            if lastSelectorScanNs.map({ now &- $0 >= ProcessTrack.discoveryInterval }) ?? true {
                lastSelectorScanNs = now
                if let rows = directory.scan(refreshPath: selector.pathRefreshFilter) {
                    let picked = directory.select(rows, selector)
                    for r in picked.argsUnreadable { argsUnreadable.insert(r.pid) }
                    selectorKeys = picked.rows.compactMap { r in
                        Proc.usage(r.pid).map { Proc.Key(pid: r.pid, start: $0.start) }
                    }
                }
            }
            return selectorKeys
        }
    }

    private func primeGroup(_ keys: [Proc.Key]) {
        prevGroupNs = Proc.nowNs()
        prevGroup = [:]
        for k in keys { if let u = Proc.usage(k.pid), u.start == k.start { prevGroup[k] = (u.cpuNs, Proc.nowNs()) } }
        baseline = prevGroup.mapValues(\.cpuNs)
    }

    /// Summed CPU of the processes since the previous observation (percent of one core, each process
    /// over its own read-to-read interval). Nil (not a valid observation) when no process could be read,
    /// or when a live member has no previous reading yet: an unmeasured process can't be called idle.
    private func groupCPU(keys: [Proc.Key], now: UInt64) -> Double? {
        guard let prevNs = prevGroupNs, now > prevNs else { return nil }
        var sum = 0.0, measured = 0, unmeasured = 0
        var next: [Proc.Key: (cpuNs: UInt64, at: UInt64)] = [:]
        for k in keys {
            guard let u = Proc.usage(k.pid), u.start == k.start else { continue }
            let t = Proc.nowNs()
            next[k] = (u.cpuNs, t)
            if baseline[k] == nil { baseline[k] = u.startNs >= startNs ? 0 : u.cpuNs }
            if let p = prevGroup[k], u.cpuNs >= p.cpuNs, t > p.at {
                sum += Double(u.cpuNs - p.cpuNs) / Double(t - p.at) * 100
                measured += 1
            } else if u.startNs >= prevNs, t > prevNs {
                sum += Double(u.cpuNs) / Double(t - prevNs) * 100
                measured += 1
            } else {
                unmeasured += 1
            }
        }
        prevGroup = next
        prevGroupNs = now
        if !next.isEmpty { everMatched = true }
        guard measured > 0 else {
            invalidReason = next.isEmpty ? "no matching process is running" : "matching processes have no CPU reading yet"
            return nil
        }
        guard unmeasured == 0 else {
            invalidReason = "new matching processes have no CPU reading yet"
            return nil
        }
        return sum
    }

    private func finish(_ state: String, reason: String? = nil) -> WaitResult {
        let elapsed = Double(Proc.nowNs() &- startNs) / 1e9
        var below: Double?
        if case .cpuIdle(_, let b) = condition { below = b }
        var result = WaitResult(state: state, condition: condition.name, scope: scopeName, thresholdPercent: below,
                                elapsedSeconds: Proc.round1(state == "timed_out" ? min(elapsed, timeout) : elapsed),
                                timeoutSeconds: timeout, lastObservation: last, culprits: nil, reason: reason)
        if state == "timed_out", case .cpuIdle(let scope, _) = condition {
            result.culprits = culprits(scope: scope, elapsed: elapsed)
        }
        if case .cpuIdle(.selector(let selector), _) = condition, selector.argsContain != nil { result.argsUnreadable = argsUnreadable.count }
        if case .processStarted(let selector, _) = condition, selector.argsContain != nil {
            result.argsUnreadable = argsUnreadable.count
        }
        if case .diskFree(let path, let bytes) = condition {
            result.thresholdBytes = bytes
            result.mountPath = observedMount ?? path
        }
        if state == "met", let processResult {
            result.processes = processResult.processes
            result.matched = processResult.matched
        }
        if state == "met", let triggeredLoadAlerts, !triggeredLoadAlerts.isEmpty {
            result.loadAlerts = triggeredLoadAlerts
        }
        if state == "met", case .processExit = condition, let key = exitKey, let seen = exitSeenNs, let durations,
           let run = PendingRun.make(command: exitCommand, key: key, startNs: Proc.ns(key.start), exitNs: seen, lastAliveNs: exitLastAliveNs,
                                     firstOffset: exitFirstOffset, exitOffset: DurationClock.offset(),
                                     intervalSeconds: Self.exitPollSeconds, exitedAt: Date()) {
            durations.record(run)
        }
        return result
    }

    private func culprits(scope: WaitCondition.Scope, elapsed: Double) -> [WaitResult.Culprit] {
        guard elapsed > 0 else { return [] }
        let now: [Proc.Key: UInt64]
        switch scope {
        case .system: now = Self.userProcessCPU()
        case .track, .selector:
            var m: [Proc.Key: UInt64] = [:]
            for k in baseline.keys { if let u = Proc.usage(k.pid), u.start == k.start { m[k] = u.cpuNs } }
            for (k, v) in prevGroup where m[k] == nil { m[k] = v.cpuNs }
            now = m
        }
        var rows: [(Proc.Key, Double)] = []
        for (k, cpu) in now {
            let base: UInt64
            if let b = baseline[k] { base = b } else if Proc.ns(k.start) >= startNs { base = 0 } else { continue }
            guard cpu >= base else { continue }
            rows.append((k, Double(cpu - base) / (elapsed * 1e9) * 100))
        }
        return rows.sorted { $0.1 > $1.1 }.prefix(3).map { k, pct in
            let name = Proc.name(k.pid)
            let parent = Proc.parent(k.pid)
            let live = Proc.isAlive(k)
            return WaitResult.Culprit(startToken: k.token, ppid: live ? parent.flatMap { $0 > 0 ? $0 : nil } : nil,
                                      pid: k.pid, name: (live ? name : nil) ?? "pid \(k.pid)", cpuPercent: Proc.round1(pct))
        }
    }

    /// CPU time of every readable (current-user) process.
    static func userProcessCPU() -> [Proc.Key: UInt64] {
        var result: [Proc.Key: UInt64] = [:]
        for pid in Proc.allPids() {
            if let u = Proc.usage(pid) { result[Proc.Key(pid: pid, start: u.start)] = u.cpuNs }
        }
        return result
    }
}
