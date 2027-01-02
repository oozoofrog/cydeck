import Darwin
import Foundation

/// All six hardware load axes that support threshold-based process alerts across both CydeckMenu and MCP agents.
public enum LoadAlertMetric: String, Codable, CaseIterable, Sendable, Hashable {
    case cpu, memory, disk, gpu, network, power

    /// Display unit of `LoadAlertRule.threshold` and `LoadAlertEvent.value`.
    public var unit: String {
        switch self {
        case .cpu: return "%"
        case .memory: return "MiB"
        case .disk: return "MiB/s"
        case .gpu: return "%"
        case .network: return "MiB/s"
        case .power: return "W"
        }
    }

    public var defaultThreshold: Double {
        switch self {
        case .cpu: return 85
        case .memory: return 1024
        case .disk: return 1
        case .gpu: return 85
        case .network: return 50
        case .power: return 25
        }
    }

    public var range: ClosedRange<Double> {
        switch self {
        case .cpu: return 5...1600
        case .memory: return 256...65536
        case .disk: return 1...1024
        case .gpu: return 5...100
        case .network: return 1...1024
        case .power: return 1...150
        }
    }

    public func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return defaultThreshold }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    /// Reads the process's value on this axis in `unit` (`%`, `MiB`, `MiB/s`, `W`). Nil when not measured/paired.
    public func measuredValue(from row: ProcessUsage) -> Double? {
        switch self {
        case .cpu:
            return row.cpuPaired ? row.cpuPercent : nil
        case .memory:
            return Double(row.memoryBytes) / 1_048_576
        case .disk:
            if let rate = row.diskRate { return rate / 1_048_576 }
            if row.readBytesPerSecond != nil || row.writeBytesPerSecond != nil {
                return ((row.readBytesPerSecond ?? 0) + (row.writeBytesPerSecond ?? 0)) / 1_048_576
            }
            return nil
        case .gpu:
            return row.gpuPercent
        case .network:
            guard let rx = row.networkRxBytesPerSecond, let tx = row.networkTxBytesPerSecond else { return nil }
            return (rx + tx) / 1_048_576
        case .power:
            return row.energyWatts
        }
    }

    public var originMetric: OriginMetric? {
        switch self {
        case .cpu: return .cpu
        case .memory: return .memory
        case .disk: return .disk
        case .gpu, .network, .power: return nil
        }
    }

    public init(_ origin: OriginMetric) {
        switch origin {
        case .cpu: self = .cpu
        case .memory: self = .memory
        case .disk: self = .disk
        }
    }
}

/// One persistent load-alert rule shared between CydeckMenu and MCP sessions.
public struct LoadAlertRule: Codable, Equatable, Sendable, Identifiable {
    public var id: String { metric.rawValue }
    public var metric: LoadAlertMetric
    /// Threshold in `metric.unit` (`%`, `MiB`, `MiB/s`, `W`).
    public var threshold: Double
    public var enabled: Bool
    public var updatedAt: Date
    public var updatedBy: String?

    public init(metric: LoadAlertMetric, threshold: Double, enabled: Bool = true,
                updatedAt: Date = Date(), updatedBy: String? = nil) {
        self.metric = metric
        self.threshold = metric.clamp(threshold)
        self.enabled = enabled
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
    }

    public var unit: String { metric.unit }

    enum CodingKeys: String, CodingKey {
        case metric, threshold, unit, enabled, updatedAt, updatedBy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let metric = try c.decode(LoadAlertMetric.self, forKey: .metric)
        let threshold = try c.decode(Double.self, forKey: .threshold)
        let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        let updatedBy = try c.decodeIfPresent(String.self, forKey: .updatedBy)
        self.init(metric: metric, threshold: threshold, enabled: enabled, updatedAt: updatedAt, updatedBy: updatedBy)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(metric, forKey: .metric)
        try c.encode((threshold * 10).rounded() / 10, forKey: .threshold)
        try c.encode(metric.unit, forKey: .unit)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(updatedBy, forKey: .updatedBy)
    }
}

/// One fired threshold-crossing event delivered to MCP agents (via push, wait, or pull) and persisted in `load-alert-events.jsonl`.
public struct LoadAlertEvent: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var date: Date
    public var metric: LoadAlertMetric
    public var threshold: Double
    public var unit: String
    public var value: Double
    public var pid: Int32
    public var startToken: String?
    public var name: String
    public var agentPid: Int32?
    public var agentName: String?
    public var unattributed: String?

    public init(id: String = UUID().uuidString, date: Date = Date(), metric: LoadAlertMetric,
                threshold: Double, value: Double, pid: Int32, startToken: String? = nil,
                name: String, agentPid: Int32? = nil, agentName: String? = nil, unattributed: String? = nil) {
        self.id = id
        self.date = date
        self.metric = metric
        self.threshold = (threshold * 10).rounded() / 10
        self.unit = metric.unit
        self.value = (value * 10).rounded() / 10
        self.pid = pid
        self.startToken = startToken
        self.name = name
        self.agentPid = agentPid
        self.agentName = agentName
        self.unattributed = unattributed
    }

    public var summaryLine: String {
        let origin = agentPid.map { "agent \($0)" + (agentName.map { " (\($0))" } ?? "") } ?? (unattributed ?? "unattributed")
        return String(format: "%@ (pid %d) crossed %@ threshold: %.1f %@ >= %.1f %@ [%@]",
                      name, pid, metric.rawValue, value, unit, threshold, unit, origin)
    }
}

/// Hysteresis crossing detector across all 6 hardware load axes.
/// Fires once each time a live process crosses from `< threshold` to `>= threshold`, preventing alert storms.
/// Confined to one actor or single task; never shared across threads.
public final class LoadAlertMonitor: @unchecked Sendable {
    /// How long "below" counts. After a longer pause (closed panel, switched off, sleep) nobody knows when the process
    /// rose, so the next check is a first check again. The minute check may miss one turn.
    public static let maxPause: TimeInterval = Alerts.interval * 2.5

    private var belowByMetric: [LoadAlertMetric: Set<Proc.Key>] = [:]
    private var lastThresholdByMetric: [LoadAlertMetric: Double] = [:]
    /// The evaluation that `belowByMetric` comes from.
    private var dateByMetric: [LoadAlertMetric: Date] = [:]

    public init() {}

    public func reset() {
        belowByMetric.removeAll()
        lastThresholdByMetric.removeAll()
        dateByMetric.removeAll()
    }

    /// Evaluates `processes` against every enabled rule and returns newly crossed events.
    /// Pass `fireImmediatelyOnFirstSample: true` (used by `wait_for(condition: "load_alert")`) when an already-above
    /// process should satisfy a wait immediately without requiring a prior below-threshold observation.
    public func evaluate(processes: [ProcessUsage], rules: [LoadAlertRule],
                         table: [Proc.Entry]? = nil, sessions: [ActivityStore.Presence] = [],
                         fireImmediatelyOnFirstSample: Bool = false,
                         at date: Date = Date()) -> [LoadAlertEvent] {
        let enabledRules = rules.filter(\.enabled)
        let activeMetrics = Set(enabledRules.map(\.metric))
        belowByMetric = belowByMetric.filter { activeMetrics.contains($0.key) }
        lastThresholdByMetric = lastThresholdByMetric.filter { activeMetrics.contains($0.key) }

        guard !enabledRules.isEmpty else { return [] }

        var events: [LoadAlertEvent] = []
        var origins: OriginSnapshot?
        func resolveOrigin(_ row: ProcessUsage) -> (agentPid: Int32?, agentName: String?, unattributed: String?) {
            guard let table else { return (nil, nil, nil) }
            if origins == nil {
                origins = OriginSnapshot(processes: processes, entries: table, sessions: sessions)
            }
            guard let busy = origins?.explain(row, metric: .cpu, details: true) else {
                return (nil, nil, nil)
            }
            return (busy.agentPid, busy.agentName, busy.unattributed)
        }

        for rule in enabledRules {
            let metric = rule.metric
            // No value at all is a sample without a pair, not a process below the threshold.
            guard processes.contains(where: { metric.measuredValue(from: $0) != nil }) else { continue }
            let hadPrior = lastThresholdByMetric[metric] == rule.threshold
                && dateByMetric[metric].map { date.timeIntervalSince($0) <= Self.maxPause } == true
            if !hadPrior {
                belowByMetric[metric] = []
                lastThresholdByMetric[metric] = rule.threshold
            }
            let prevBelow = belowByMetric[metric] ?? []
            var nextBelow: Set<Proc.Key> = []

            for row in processes {
                guard let value = metric.measuredValue(from: row) else { continue }
                let start = row.startToken.flatMap(UInt64.init) ?? 0
                let key = Proc.Key(pid: row.pid, start: start)
                if value < rule.threshold {
                    nextBelow.insert(key)
                } else if prevBelow.contains(key) || (fireImmediatelyOnFirstSample && !hadPrior) {
                    let origin = resolveOrigin(row)
                    events.append(LoadAlertEvent(
                        date: date,
                        metric: metric,
                        threshold: rule.threshold,
                        value: value,
                        pid: row.pid,
                        startToken: row.startToken,
                        // A process chooses its own name, and this one goes into text for agents.
                        name: TrackReport.clip(ProcessTree.sanitize(row.name), 48),
                        agentPid: origin.agentPid,
                        agentName: origin.agentName.map { TrackReport.clip($0, 32) },
                        unattributed: origin.unattributed
                    ))
                }
            }
            belowByMetric[metric] = nextBelow
            dateByMetric[metric] = date
        }
        return events
    }
}

/// Non-blocking single-writer POSIX `flock` lease for active 6-axis load alert rule evaluation (ADR 0020).
/// Only the process holding this lease runs `SystemSampler` for MCP load-alert evaluation; all other connected MCP
/// sessions tail `load-alert-events.jsonl` read-only with zero process scans.
public final class LoadAlertEvaluatorLease: @unchecked Sendable {
    private var fd: Int32

    fileprivate init(fd: Int32) { self.fd = fd }

    public func release() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    deinit { release() }
}

/// File-backed store for `load-alerts.json` (rules) and `load-alert-events.jsonl` (fired events) under `$CYDECK_HOME`.
public final class LoadAlertStore: Sendable {
    public static let maxStoredEvents = 100

    public let directory: URL
    public let rulesURL: URL
    public let eventsURL: URL
    private let lockURL: URL
    private let evaluatorLockURL: URL

    private struct RulesFile: Codable {
        var version: Int = 1
        var rules: [LoadAlertRule]
    }

    public init(directory: URL = CydeckPaths.home) {
        self.directory = directory
        self.rulesURL = directory.appendingPathComponent("load-alerts.json")
        self.eventsURL = directory.appendingPathComponent("load-alert-events.jsonl")
        self.lockURL = directory.appendingPathComponent(".load-alerts.lock")
        self.evaluatorLockURL = directory.appendingPathComponent(".load-alerts-evaluator.lock")
    }

    /// Tries to acquire the non-blocking single-writer evaluator lease. Returns `nil` immediately when another
    /// Cydeck process currently owns evaluation, avoiding `N×` duplicate process-table scans across `N` MCP sessions.
    public func tryAcquireEvaluatorLease() -> LoadAlertEvaluatorLease? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let fd = open(evaluatorLockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            return LoadAlertEvaluatorLease(fd: fd)
        }
        close(fd)
        return nil
    }

    /// Lightweight `stat`-only signature of `load-alert-events.jsonl` so read-only tailers do zero file reads when idle.
    public struct FileSignature: Equatable, Sendable {
        public var inode: UInt64
        public var mtimeSec: Int
        public var mtimeNsec: Int
        public var size: Int64
    }

    public func eventsFileSignature() -> FileSignature? {
        var st = stat()
        guard lstat(eventsURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return FileSignature(inode: st.st_ino, mtimeSec: st.st_mtimespec.tv_sec, mtimeNsec: st.st_mtimespec.tv_nsec, size: Int64(st.st_size))
    }

    private func withFileLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return try body() }
        defer { flock(fd, LOCK_UN); close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { break }
        }
        return try body()
    }

    /// The rules, and none when the file cannot be read. A change of the rules must use `readRules`.
    public func loadRules() -> [LoadAlertRule] { (try? readRules()) ?? [] }

    /// Throws when a file is there and one of its rules cannot be read: a change would otherwise drop every rule.
    public func readRules() throws -> [LoadAlertRule] {
        let data: Data
        do { data = try Data(contentsOf: rulesURL) } catch CocoaError.fileReadNoSuchFile { return [] }
        guard let file = try? JSONLinesFile.decoder.decode(RulesFile.self, from: data) else {
            throw StoreError.io("the load alert rules cannot be read, so none was changed. Repair or delete \(rulesURL.path)")
        }
        return file.rules.sorted { $0.metric.rawValue < $1.metric.rawValue }
    }

    @discardableResult
    public func upsertRule(metric: LoadAlertMetric, threshold: Double?, enabled: Bool, updatedBy: String?) throws -> [LoadAlertRule] {
        try withFileLock {
            var rules = try readRules()
            let existing = rules.first { $0.metric == metric }
            let resolvedThreshold = metric.clamp(threshold ?? existing?.threshold ?? metric.defaultThreshold)
            let rule = LoadAlertRule(metric: metric, threshold: resolvedThreshold, enabled: enabled, updatedAt: Date(), updatedBy: updatedBy)
            rules.removeAll { $0.metric == metric }
            rules.append(rule)
            try saveRules(rules)
            return try readRules()
        }
    }

    /// Keeps the shared rule of the panel threshold in step with the panel. A rule that Settings, an agent or the CLI wrote
    /// stays as it is.
    public func mirrorPanelRule(metric: LoadAlertMetric, threshold: Double, enabled: Bool) throws {
        try withFileLock {
            let old = try readRules(), owner = "CydeckMenu"
            var rules = old
            for index in rules.indices where rules[index].updatedBy == owner && rules[index].metric != metric { rules[index].enabled = false }
            let rule = LoadAlertRule(metric: metric, threshold: threshold, enabled: enabled, updatedBy: owner)
            if let index = rules.firstIndex(where: { $0.metric == metric }) {
                if rules[index].updatedBy == owner, (rules[index].threshold, rules[index].enabled) != (rule.threshold, enabled) { rules[index] = rule }
            } else if enabled {
                rules.append(rule)
            }
            if rules != old { try saveRules(rules) }
        }
    }

    /// Also true after every rule was removed.
    public var hasRulesFile: Bool { FileManager.default.fileExists(atPath: rulesURL.path) }

    @discardableResult
    public func removeRule(metric: LoadAlertMetric?) throws -> [LoadAlertRule] {
        try withFileLock {
            var rules = try readRules()
            if let metric {
                rules.removeAll { $0.metric == metric }
            } else {
                rules.removeAll()
            }
            try saveRules(rules)
            return try readRules()
        }
    }

    /// Only inside the file lock.
    private func saveRules(_ rules: [LoadAlertRule]) throws {
        var byMetric: [LoadAlertMetric: LoadAlertRule] = [:]
        for rule in rules { byMetric[rule.metric] = rule }
        let ordered = LoadAlertMetric.allCases.compactMap { byMetric[$0] }
        let data = try JSONLinesFile.encoder.encode(RulesFile(rules: ordered))
        let tmp = directory.appendingPathComponent(".load-alerts.\(UUID().uuidString).tmp")
        try data.write(to: tmp, options: .atomic)
        chmod(tmp.path, 0o600)
        if rename(tmp.path, rulesURL.path) != 0 {
            try? FileManager.default.removeItem(at: tmp)
            throw StoreError.io("replace load-alerts.json")
        }
    }

    /// A rule reports the same process at most once in this time. The panel, the minute check and a session see one
    /// crossing at different times, but never further apart than `LoadAlertMonitor.maxPause` and the interval of a rate
    /// (15 s at most). A value that swings around the threshold would otherwise fill the file and every session.
    public static let repeatInterval: TimeInterval = 300

    public func appendEvents(_ events: [LoadAlertEvent]) {
        guard !events.isEmpty else { return }
        _ = try? withFileLock {
            var existing = readEvents(limit: Self.maxStoredEvents)
            var seenIDs = Set(existing.map(\.id))
            for event in events {
                guard !seenIDs.contains(event.id) else { continue }
                let isDup = existing.contains { prior in
                    prior.metric == event.metric && prior.threshold == event.threshold && prior.pid == event.pid
                        && prior.startToken == event.startToken
                        && abs(event.date.timeIntervalSince(prior.date)) < Self.repeatInterval
                }
                guard !isDup else { continue }
                seenIDs.insert(event.id)
                existing.append(event)
            }
            if existing.count > Self.maxStoredEvents {
                existing = Array(existing.suffix(Self.maxStoredEvents))
            }
            var data = Data()
            for event in existing {
                if let encoded = try? JSONLinesFile.encoder.encode(event) {
                    data.append(encoded)
                    data.append(10)
                }
            }
            let tmp = directory.appendingPathComponent(".load-alert-events.\(UUID().uuidString).tmp")
            if (try? data.write(to: tmp, options: .atomic)) != nil {
                chmod(tmp.path, 0o600)
                if rename(tmp.path, eventsURL.path) != 0 {
                    try? FileManager.default.removeItem(at: tmp)
                }
            }
        }
    }

    /// Stored events, oldest first. Without `since` these are the newest `limit` events. After `since` (an event ID or an
    /// ISO-8601 date) they are the oldest `limit` ones, so a reader that goes on from the last one misses none.
    public func readEvents(since: String? = nil, metric: LoadAlertMetric? = nil, limit: Int = 10) -> [LoadAlertEvent] {
        // The ring holds 100 short lines. Something much larger, or no regular file, is not ours to read.
        guard let size = eventsFileSignature()?.size, size > 0, size <= 1 << 20, let data = try? Data(contentsOf: eventsURL) else { return [] }
        var decoded: [LoadAlertEvent] = []
        for line in data.split(separator: 10) where !line.isEmpty {
            if let event = try? JSONLinesFile.decoder.decode(LoadAlertEvent.self, from: Data(line)) {
                decoded.append(event)
            }
        }
        if let since, !since.isEmpty {
            if let idx = decoded.lastIndex(where: { $0.id == since }) {
                decoded = Array(decoded[(idx + 1)...])
            } else if let date = ISO8601DateFormatter().date(from: since) {
                decoded = decoded.filter { $0.date > date }
            }
        }
        if let metric {
            decoded = decoded.filter { $0.metric == metric }
        }
        let cap = max(1, min(Self.maxStoredEvents, limit))
        return since?.isEmpty == false ? Array(decoded.prefix(cap)) : decoded.suffix(cap)
    }
}

/// Wire payload returned by `configure_load_alerts`.
public struct LoadAlertReport: Encodable, Sendable {
    public var action: String
    public var rules: [LoadAlertRule]
    public var subscribed: Bool
    public var events: [LoadAlertEvent]?
    public var eventsOmitted: Int?
    public var cursor: String?
    public var note: String?
    /// The cursor that the events follow: what does not fit stays for the next read.
    private let since: String?

    private enum CodingKeys: String, CodingKey { case action, rules, subscribed, events, eventsOmitted, cursor, note }

    public init(action: String, rules: [LoadAlertRule], subscribed: Bool,
                events: [LoadAlertEvent]? = nil, cursor: String? = nil, note: String? = nil, since: String? = nil) {
        self.action = action
        self.rules = rules
        self.subscribed = subscribed
        self.events = events
        self.cursor = cursor
        self.note = note
        self.since = since?.isEmpty == false ? since : nil
    }

    public var summaryLine: String {
        let enabled = rules.filter(\.enabled)
        let rulePart = enabled.isEmpty
            ? "No load alert rules enabled."
            : "Active load alerts: " + enabled.map { "\($0.metric.rawValue) >= \(String(format: "%g", $0.threshold))\($0.unit)" }.joined(separator: ", ") + "."
        let subPart = subscribed ? " Push notifications subscribed." : ""
        let evPart = (events?.isEmpty == false) ? " \(events!.count) alert event(s)." : ""
        return rulePart + subPart + evPart
    }

    mutating func trim() -> Bool {
        if var ev = events, !ev.isEmpty {
            if let since {
                ev.removeLast()
                cursor = ev.last?.id ?? since
            } else {
                ev.removeFirst() // keep newest events
            }
            events = ev
            eventsOmitted = (eventsOmitted ?? 0) + 1
            return true
        }
        return false
    }
}
