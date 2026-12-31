import Foundation

/// The load of the last minute, from the history that the menu app records (ADR 0018). One reading never stands for it.
public struct LoadLevel: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        case normal, overloaded
        /// The minute was not recorded. It never counts as normal.
        case unknown
    }

    public var state: State
    /// One-minute averages, nil where the minute was not recorded.
    public var cpuPercent: Double?
    public var memoryUsedPercent: Double?

    public static let unknown = LoadLevel(state: .unknown)
    /// An average at or above this is an overload.
    public static let overloadPercent = 90.0
    private static let window: TimeInterval = 60
    /// Seconds of the window that need a reading. A reading holds for the time since the one before, at most `hold`.
    private static let covered: TimeInterval = 45
    private static let hold: TimeInterval = 5
    /// The app writes a point every 2 s, and every second while its overlay shows. A full line has about 320 bytes.
    private static let tailBytes: UInt64 = 24 * 1024

    static func read(_ history: HistoryStore, now: Date = Date()) -> LoadLevel {
        make(history.recentPoints(bytes: tailBytes), now: now)
    }

    static func make(_ points: [HistoryPoint], now: Date) -> LoadLevel {
        guard let last = points.last, (0..<HistoryStore.staleAfter).contains(now.timeIntervalSince(last.t)) else { return .unknown }
        func average(_ metric: KeyPath<HistoryPoint, Double?>) -> Double? {
            var seconds = 0.0, sum = 0.0
            // Newest first. Points from before a clock that was set back are of no use, so the first step back ends it.
            for (before, point) in zip(points, points.dropFirst()).reversed() {
                let held = point.t.timeIntervalSince(before.t)
                guard held >= 0, last.t.timeIntervalSince(point.t) < window else { break }
                guard let value = point[keyPath: metric] else { continue }
                seconds += min(held, hold)
                sum += min(held, hold) * value
            }
            return seconds >= covered ? Proc.round1(sum / seconds) : nil
        }
        let cpu = average(\.cpuPercent), memory = average(\.memoryUsedPercent)
        let over = [cpu, memory].contains { $0 ?? 0 >= overloadPercent }
        return LoadLevel(state: over ? .overloaded : cpu == nil || memory == nil ? .unknown : .normal, cpuPercent: cpu, memoryUsedPercent: memory)
    }
}

/// Who makes the load: every readable process of this user is in one of four groups.
public struct LoadMakers: Codable, Sendable, Equatable {
    public struct Share: Codable, Sendable, Equatable {
        /// Cores in use over the measured second.
        public var cores = 0.0
        public var memoryBytes: UInt64 = 0
    }

    /// Everything else, the agent programs included.
    public var apps = Share()
    /// Compilers and build tools, with everything below them.
    public var builds = Share()
    public var simulators = Share()
    /// What runs below an agent that is connected to Cydeck.
    public var agentJobs = Share()

    /// `table` gives the parents and the kernel's short names. No path and no argument is read.
    static func make(_ processes: [ProcessUsage], table: [Proc.Entry], agents: [ProcessKey]) -> LoadMakers {
        let entries = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let tokens = Dictionary(processes.map { ($0.pid, $0.startToken) }, uniquingKeysWith: { first, _ in first })
        let agents = Set(agents.filter { tokens[$0.pid] == $0.startToken }.map(\.pid))
        var groups: [Int32: WritableKeyPath<LoadMakers, Share>] = [:]
        func place(_ entry: Proc.Entry) -> WritableKeyPath<LoadMakers, Share> {
            if let known = groups[entry.pid] { return known }
            // Ends a circle of parents, which reused pids can make.
            groups[entry.pid] = \.apps
            var group: WritableKeyPath<LoadMakers, Share> = \.apps
            // A parent that is younger than its child is a reused pid.
            if let parent = entries[entry.ppid], (parent.startSec, parent.startUsec) <= (entry.startSec, entry.startUsec) {
                group = agents.contains(parent.pid) ? \.agentJobs : place(parent)
            }
            if agents.contains(entry.pid) { group = \.apps }
            else if entry.comm == "launchd_sim" { group = \.simulators }
            else if group != \.simulators, isBuilder(entry.comm) { group = \.builds }
            groups[entry.pid] = group
            return group
        }
        var makers = LoadMakers()
        for process in processes {
            let group = entries[process.pid].map(place) ?? \.apps
            makers[keyPath: group].cores += process.cpuPercent / 100
            makers[keyPath: group].memoryBytes += process.memoryBytes
        }
        for (_, group) in named { makers[keyPath: group].cores = Proc.round1(makers[keyPath: group].cores) }
        return makers
    }

    private static let builders: Set = [
        "make", "gmake", "cmake", "ninja", "bazel", "gradle", "gradlew", "mvn", "cargo", "rustc", "swiftc", "swift-driver",
        "swift-frontend", "clang", "clang++", "cc", "c++", "gcc", "g++", "ld", "tsc", "ibtoold", "actool",
    ]

    /// Compilers and build tools by name, and every tool with "build" in its name.
    static func isBuilder(_ name: String) -> Bool { builders.contains(name) || name.lowercased().contains("build") }

    private static var named: [(String, WritableKeyPath<LoadMakers, Share>)] {
        [("apps", \.apps), ("builds", \.builds), ("simulators", \.simulators), ("agents' jobs", \.agentJobs)]
    }

    public var text: String {
        "In use: " + Self.named.map { name, group in
            String(format: "%@ %.1f cores and ", name, self[keyPath: group].cores) + Format.bytes(self[keyPath: group].memoryBytes)
        }.joined(separator: ", ")
    }
}

/// How many busy threads the Mac has room for now, before a heavy job (ADR 0018). The agent decides what it does with it.
struct LoadRoom: Equatable {
    enum Source: String, Codable { case lastMinute = "last_minute", lastSecond = "last_second" }

    var parallelJobs: Int
    var source: Source
    /// Fewer than half of the cores are free.
    private let busy: Bool
    private let text: String

    /// `second` is the CPU use that was just measured. It counts only when the last minute was not recorded.
    /// An overload and critical memory pressure leave one job, also when no CPU use is known.
    init?(_ load: LoadLevel, second: Double?, cores: Int, pressure: String) {
        let overloaded = load.state == .overloaded, cpu = load.cpuPercent ?? (overloaded ? nil : second)
        let full = overloaded || pressure == "critical"
        guard full || cpu != nil else { return nil }
        let used = cpu ?? 100, free = Int(Double(cores) * (100 - used) / 100)
        busy = used > 50
        source = load.cpuPercent != nil || overloaded ? .lastMinute : .lastSecond
        parallelJobs = full ? 1 : max(1, pressure == "warning" ? free / 2 : free)
        let memory = load.memoryUsedPercent.flatMap { $0 >= LoadLevel.overloadPercent ? $0 : nil }
        let readings = [("CPU", cpu), ("memory", memory)].compactMap { name, value in value.map { String(format: "%@ %.0f%%", name, $0) } }
        var reasons: [String] = []
        if !readings.isEmpty {
            reasons.append(readings.joined(separator: " and ")
                + (source == .lastMinute ? " over the last minute" : " in the last second, the minute was not recorded"))
        }
        if overloaded { reasons.append("overloaded") }
        if ["warning", "critical"].contains(pressure) { reasons.append("memory pressure " + pressure) }
        text = reasons.joined(separator: ", ")
    }

    /// Waiting is a proposal, and only when there is a reason for it.
    func advice(caution: Bool) -> String {
        Self.sentence(parallelJobs, " (\(text))") + (caution || busy ? " If the job can wait, start it later." : "")
    }

    static func sentence(_ jobs: Int, _ reason: String = "") -> String { "Use at most \(jobs) parallel \(jobs == 1 ? "job" : "jobs")\(reason)." }
}
