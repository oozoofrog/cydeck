import Darwin
import Foundation

/// The resource alerts of SDD 0019 and ADR 0015: names, limits and the file `alerts.json` under the Cydeck data directory.
/// One app instance evaluates and writes. The MCP server, the CLI and other app instances only read.
public enum Alerts {
    public enum Kind: String, Codable, Sendable {
        case simulatorLowCPU = "simulator_low_cpu"
        case leftProcesses = "left_processes"
        case memoryPressure = "memory_pressure"
        case processMemory = "process_memory"
    }

    /// Why an item is in the list without a notification.
    public enum ListedOnly: String, Codable, Sendable {
        /// GestureHub is installed but did not say whether somebody holds the device.
        case leaseUnknown = "lease_unknown"
        case agentService = "agent_service"
        case backgroundTool = "background_tool"
        case usesCPU = "uses_cpu"
    }

    /// The app's user defaults keys. A missing key means off.
    public static let enabledKey = "resourceAlerts"
    /// The trial: the list works, no notification is sent, and `alerts-trial.jsonl` records what would have been sent.
    public static let trialKey = "resourceAlertsTrial"
    /// `alerts-trial.jsonl` also records while notifications go out, and what happened after each of them.
    public static let logKey = "resourceAlertsLog"

    /// What a check does with an item that calls for a notification.
    public enum Delivery: Sendable {
        case send
        /// Notifications are not allowed. Nothing is marked, so a later permission still brings the notification.
        case hold
        case trial
    }

    static let footprintShare = 0.5

    /// A footprint can include compressed or swapped pages. Compare it with RAM capacity, independently of pressure.
    static func largeFootprint(_ bytes: UInt64, total: UInt64, alreadyOpen: Bool = false) -> Bool {
        guard total > 0 else { return false }
        return Double(bytes) / Double(total) >= (alreadyOpen ? 0.4 : footprintShare)
    }

    static let version = 1
    public static let interval: TimeInterval = 60
    /// Awake time after which a reader no longer trusts the last check.
    static let staleNs: UInt64 = 180_000_000_000
    /// Awake time between two checks that still counts as one step. A longer step is a gap.
    static let gapNs: UInt64 = 90_000_000_000
    /// Part of one core below which a check is quiet.
    static let quietShare = 0.05
    /// The same for a simulator device. An idle device uses more (SDD 0019, Measurement).
    static let simulatorQuietShare = 0.20
    static let historyLength = 120
    /// Busy checks among the last five that end an open item: the group is in use again.
    static let reuse = (busy: 3, of: 5)
    static let memoryNotificationNs: UInt64 = 3_600_000_000_000

    /// Sleep or a changed clock: wall time and awake time drifted apart by 5 s or more between two readings.
    static func jumped(from old: (awake: UInt64, wall: Date), to awake: UInt64, _ wall: Date) -> Bool {
        abs(wall.timeIntervalSince(old.wall) - (Double(awake) - Double(old.awake)) / 1e9) >= 5
    }

    public static func fileURL(home: URL) -> URL { home.appendingPathComponent("alerts.json") }

    /// Identity of the current boot. Pids and Start Tokens of another boot mean nothing.
    public static func bootID() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// One check of one process group.
public enum AlertCheck: Character, Sendable {
    /// Below `Alerts.quietShare` of one core since the check before.
    case quiet = "q"
    /// Quiet, and GestureHub said that somebody holds the device.
    case held = "h"
    /// Busy because of its CPU use.
    case busy = "b"
    /// Busy whatever the CPU use is, because a device with one of these is in use.
    case debugger = "d", testRunner = "t", xcodebuild = "x"
    /// No complete reading: a gap, sleep, a new writer, or a process whose CPU time is not known.
    case missing = "-"

    var isQuiet: Bool { self == .quiet || self == .held }
    var isBusy: Bool { !isQuiet && self != .missing }
    /// The name in the trial log.
    var reason: String? {
        switch self {
        case .busy: "cpu"
        case .debugger: "debugger"
        case .testRunner: "test runner"
        case .xcodebuild: "xcodebuild"
        case .held: "held"
        case .quiet, .missing: nil
        }
    }

    static func list(_ history: some Sequence<Character>) -> [AlertCheck] { history.map { AlertCheck(rawValue: $0) ?? .missing } }
}

/// A share of quiet checks plus a quiet end. One burst costs one check, and a missing check is not quiet.
struct QuietRule {
    var window: Int
    var quiet: Int
    var run: Int
    static let leftProcesses = QuietRule(window: 30, quiet: 29, run: 5)
    static let simulator = QuietRule(window: 120, quiet: 114, run: 15)

    func holds(_ history: String) -> Bool {
        let last = AlertCheck.list(history.suffix(window))
        return last.count == window && last.count(where: \.isQuiet) >= quiet && last.suffix(run).allSatisfy(\.isQuiet)
    }

    /// Too much CPU use, not missing checks, keeps the rule from holding.
    func isBusy(_ history: String) -> Bool {
        let last = AlertCheck.list(history.suffix(window))
        return last.count == window && last.count(where: \.isBusy) > window - quiet
    }
}

/// CPU counters of one process at one check.
struct CPUReading: Equatable {
    var ppid: Int32
    var own: UInt64
    var reaped: UInt64
    /// Start in awake nanoseconds, the clock of `Proc.nowNs()`.
    var start: UInt64

    init(ppid: Int32, own: UInt64, reaped: UInt64, start: UInt64) { self.ppid = ppid; self.own = own; self.reaped = reaped; self.start = start }
    init(ppid: Int32, _ usage: Proc.Usage) { self.init(ppid: ppid, own: usage.cpuNs, reaped: usage.reapedNs, start: usage.startNs) }

    /// CPU nanoseconds that a group used between two checks. The time of a member that ended is in the counters of the
    /// parent that reaped it. Nil when a member's part is not known: it ended under a parent outside the group, or it
    /// joined the group after it had started.
    static func used(from old: [Proc.Key: CPUReading], at oldTime: UInt64, to new: [Proc.Key: CPUReading]) -> UInt64? {
        func rise(_ a: UInt64, _ b: UInt64) -> UInt64 { b > a ? b - a : 0 }
        var total: UInt64 = 0
        var reaped: [Int32: UInt64] = [:]
        for (key, reading) in new {
            if let before = old[key] {
                total += rise(before.own, reading.own)
                reaped[key.pid] = rise(before.reaped, reading.reaped)
            } else if reading.start >= oldTime {
                total += reading.own + reading.reaped
            } else {
                return nil
            }
        }
        for (key, before) in old where new[key] == nil {
            guard let part = reaped[before.ppid] else { return nil }
            reaped[before.ppid] = rise(before.own + before.reaped, part)
        }
        return reaped.values.reduce(total, +)
    }
}

/// Share of high memory pressure over the last ten minutes, by time and not by the number of readings. A reading holds
/// until the next one, at most `hold`. A bin with a gap makes the window incomplete. Sleep and a clock jump start a new window.
public struct PressureWindow: Sendable {
    static let binNs: UInt64 = 30_000_000_000
    static let bins = 20
    static let hold: UInt64 = 5_000_000_000
    static let coverage = 0.9
    static let start = 0.8, end = 0.1
    public static let length = TimeInterval(binNs / 1_000_000_000) * TimeInterval(bins)

    private struct Bin { var covered: UInt64 = 0; var high: UInt64 = 0 }
    private var table: [UInt64: Bin] = [:]
    private var last: (at: UInt64, high: Bool?)?
    private var clock: (awake: UInt64, wall: Date)?
    /// Awake time at which this window started. An item that began before it has lost its readings.
    private(set) var startedAt: UInt64?
    public private(set) var level = "unknown"
    public private(set) var swapBytes: UInt64?

    public init() {}

    /// Compares the two clocks, also without a reading.
    mutating func note(at now: UInt64, wall: Date) {
        if clock.map({ Alerts.jumped(from: $0, to: now, wall) }) ?? true { (table, last, startedAt) = ([:], nil, now) }
        clock = (now, wall)
    }

    /// False when no reading of the last ten minutes says anything.
    func hasReadings(at now: UInt64) -> Bool { table.contains { $0.key + UInt64(Self.bins) >= now / Self.binNs && $0.value.covered > 0 } }

    /// `level` is `Snapshot.Memory.pressure`. An unknown level covers no time.
    public mutating func add(level: String, swapBytes: UInt64?, at now: UInt64, wall: Date) {
        note(at: now, wall: wall)
        self.level = level
        self.swapBytes = swapBytes
        let high: Bool? = ["warning", "critical"].contains(level) ? true : level == "normal" ? false : nil
        defer { last = (now, high) }
        guard let last, let was = last.high, now > last.at else { return }
        var from = last.at
        let to = min(now, last.at + Self.hold)
        while from < to {
            let bin = from / Self.binNs, edge = min(to, (bin + 1) * Self.binNs)
            table[bin, default: Bin()].covered += edge - from
            if was { table[bin, default: Bin()].high += edge - from }
            from = edge
        }
        let oldest = now / Self.binNs
        table = table.filter { $0.key + UInt64(Self.bins) >= oldest }
    }

    /// Nil while one of the last 20 complete bins is not covered.
    public func share(at now: UInt64) -> Double? {
        let current = now / Self.binNs
        guard current >= UInt64(Self.bins) else { return nil }
        var covered: UInt64 = 0, high: UInt64 = 0
        for index in (current - UInt64(Self.bins))..<current {
            guard let bin = table[index], Double(bin.covered) >= Double(Self.binNs) * Self.coverage else { return nil }
            covered += bin.covered
            high += bin.high
        }
        return Double(high) / Double(covered)
    }
}

/// What a left process is, as far as its executable says. Only `ordinary` may cause a notification.
enum AlertRole: Hashable {
    case ordinary
    /// An agent program's own executable, for example the background service of Claude Code.
    case service(String)
    case tool

    private static let tools: Set<String> = ["gesturehub", "gesturectl", "mac-cu", "browserctl", "vmpalmachine", "cydeck", "cydeckmenu",
                                             "ssh-agent", "gpg-agent", "tmux"]

    /// `path` is used only here and is never stored or reported.
    static func of(name: String, path: String?) -> AlertRole {
        let name = name.lowercased()
        // The file name of an installed Claude Code binary is its version number.
        if name == "claude" || path?.contains("/claude/versions/") == true { return .service("claude") }
        if name == "codex" || name.hasPrefix("codex-") { return .service("codex") }
        if name == "agy" { return .service("agy") }
        if tools.contains(name) || name == "orca" || name.hasPrefix("orca ") || name.hasPrefix("orca-") { return .tool }
        return .ordinary
    }
}

/// An item with its check history. `openedAt` is set while the item is in the list.
public struct AlertItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: Alerts.Kind
    /// Left processes: the end of the session. Otherwise the time of the first check.
    public var since: Date
    /// Awake time at which the quiet use of a device or the high memory pressure began, while the item is in the list.
    public var sinceAwake: UInt64?
    /// Awake time from then to the last check. The wall clock also counts sleep, so no duration uses it.
    public var awakeSeconds: Int?
    /// One `AlertCheck` per minute, the latest last.
    public var history = ""
    public var openedAt: Date?
    /// Awake time of the opening. The log takes the open time from it, so sleep and a changed clock do not count.
    public var openedAwake: UInt64?
    public var notifiedAt: Date?
    /// Checks since the notification: the last ones of `history`.
    public var notifiedChecks: Int?
    /// Time at which the trial would have sent the notification.
    public var trialAt: Date?
    public var listedOnly: Alerts.ListedOnly?
    public var muted = false

    // Left processes.
    /// The largest process of the group, or the agent program of a service.
    public var name: String?
    public var count: Int?
    public var memoryBytes: UInt64?
    public var session: String?
    /// Last time the session was seen alive, when its end was not observed.
    public var lastSeen: Date?

    // Simulator. `count` and `memoryBytes` cover the device.
    public var udid: String?
    public var bootedAt: Date?
    public var relation: SimulatorRelation?
    /// The Simulator app runs, so a person may look at the device.
    public var appOpen: Bool?
    /// GestureHub said that somebody holds the device. The reason why it is not in the list.
    public var held: Bool?

    // Single-process footprint, distinct from kernel memory pressure.
    public var process: LineageIdentity?
    public var physicalMemoryBytes: UInt64?

    // Memory pressure.
    public var highShare: Double?
    public var level: String?
    public var swapBytes: UInt64?

    public init(id: String, kind: Alerts.Kind, since: Date) { self.id = id; self.kind = kind; self.since = since }

    public var quietChecks: Int { AlertCheck.list(history).count(where: \.isQuiet) }
    public var validChecks: Int { AlertCheck.list(history).count { $0 != .missing } }
    public var longestQuietRun: Int { AlertCheck.list(history).split { !$0.isQuiet }.map(\.count).max() ?? 0 }
    /// Number of checks of the last hour per reason: why they were busy, or that somebody held the device.
    public var busyReasons: [String: Int] { busyReasons(last: 60) }
    public func busyReasons(last checks: Int) -> [String: Int] {
        AlertCheck.list(history.suffix(checks)).reduce(into: [:]) { if let r = $1.reason { $0[r, default: 0] += 1 } }
    }
    /// Open and worth a look: not only listed, and not muted. The tooltip and the session hook count these.
    public var needsReview: Bool { openedAt != nil && listedOnly == nil && !muted }
}

/// The content of `alerts.json`.
public struct AlertState: Codable, Sendable, Equatable {
    public var version = Alerts.version
    public var boot: String
    public var writer: LineageIdentity
    public var enabled = true
    public var checkedAt: Date
    /// Awake nanoseconds of the last check. The age of the file and gaps use this clock, so sleep is not a gap in the file.
    public var checkedAwake: UInt64
    /// The last check could not read the process table or the lineage store. The list can lack items.
    public var incomplete: Bool?
    public var items: [AlertItem] = []
    /// Awake time of the last memory notification. Counts between episodes.
    public var memoryNotifiedAwake: UInt64?

    public init(boot: String, writer: LineageIdentity, checkedAt: Date, checkedAwake: UInt64) {
        self.boot = boot; self.writer = writer; self.checkedAt = checkedAt; self.checkedAwake = checkedAwake
    }

    /// The list: memory warnings first, then the items that need a review, each by memory.
    public var open: [AlertItem] {
        func rank(_ i: AlertItem) -> Int {
            if i.kind == .memoryPressure || i.kind == .processMemory { return 0 }
            return i.needsReview ? 1 : i.listedOnly == nil ? 2 : 3
        }
        return items.filter { $0.openedAt != nil }.sorted {
            (rank($0), $1.memoryBytes ?? 0, $0.id) < (rank($1), $0.memoryBytes ?? 0, $1.id)
        }
    }
}

/// Why an item left the list.
public enum AlertEnd: String, Encodable, Sendable {
    /// The last process of the group ended or the device shut down. The app cannot see who did it.
    case gone
    /// The device is busy again.
    case used
    /// GestureHub said that somebody holds the device.
    case held
    case pressureLow = "pressure_low"
    /// The process exited or its footprint dropped below the recovery threshold.
    case footprintCleared = "footprint_cleared"
    /// Sleep, a new start of the app or a clock jump. This says nothing about the memory pressure.
    case readingsLost = "readings_lost"
    case off
}

public enum AlertEvent: Equatable, Sendable {
    /// The item is already marked as notified in the file.
    case notify(AlertItem)
    case wouldNotify(AlertItem)
    case opened(AlertItem)
    /// Also withdraws the notification.
    case closed(AlertItem, AlertEnd)
}

/// The facts of one check, without any state.
struct AlertObservation {
    struct Group {
        var id: String
        var role: AlertRole
        var session: String
        var endedAt: Date?
        var lastSeen: Date?
        var name: String
        var count: Int
        var memoryBytes: UInt64
        var check: AlertCheck
    }

    var now: Date
    var awake: UInt64
    /// Nil when the process table or the lineage store could not be read.
    var groups: [Group]?
    /// Nil when the process table could not be read.
    var simulators: [SimulatorFacts]? = []
    var memory: PressureWindow
    /// Nil when enumeration failed. Keep the existing episode until a successful check.
    var largeProcesses: [AlertItem]? = []
}

extension AlertState {
    /// Applies one check. A pure function of the state and the observation.
    mutating func advance(_ o: AlertObservation, delivery: Alerts.Delivery = .send) -> [AlertEvent] {
        let elapsed = o.awake > checkedAwake ? o.awake - checkedAwake : 0
        let steps = Int((Double(elapsed) / 1e9 / Alerts.interval).rounded())
        let missed = String(repeating: AlertCheck.missing.rawValue, count: min(max(0, steps - 1), Alerts.historyLength))
        let before = items
        checkedAt = o.now
        checkedAwake = o.awake
        incomplete = o.groups == nil || o.simulators == nil ? true : nil
        advanceSimulators(o, missed: missed)
        advanceGroups(o, missed: missed)
        advanceMemory(o, missed: missed)
        if let large = o.largeProcesses {
            items.removeAll { $0.kind == .processMemory }
            items += large.map { item in
                var item = item
                item.notifiedChecks = item.notifiedChecks.map { $0 + missed.count + 1 }
                return item
            }
        }
        return report(since: before, now: o.now, awake: o.awake, delivery, memoryEnd: o.memory.share(at: o.awake) == nil ? .readingsLost : .pressureLow)
    }

    /// Applies a new answer of GestureHub. Only this opens the review of a device, so nobody took it since the last check.
    mutating func settle(_ holds: SimulatorHolds, now: Date, awake: UInt64, delivery: Alerts.Delivery = .send) -> [AlertEvent] {
        let before = items
        for i in items.indices where items[i].kind == .simulatorLowCPU && items[i].isCandidate { items[i].judge(holds, now: now, awake: awake) }
        return report(since: before, now: now, awake: awake, delivery)
    }

    /// Devices that are about to be reported or are in the list. GestureHub has to be asked about them.
    var candidates: Set<String> { Set(items.filter { $0.kind == .simulatorLowCPU && $0.isCandidate }.map(\.id)) }

    private mutating func report(since before: [AlertItem], now: Date, awake: UInt64, _ delivery: Alerts.Delivery,
                                 memoryEnd: AlertEnd = .readingsLost) -> [AlertEvent] {
        for i in items.indices { items[i].awakeSeconds = items[i].sinceAwake.map { Int((awake - min($0, awake)) / 1_000_000_000) } }
        var events: [AlertEvent] = []
        for old in before where old.openedAt != nil {
            let item = items.first { $0.id == old.id }
            guard item?.openedAt == nil else { continue }
            // With the check that closed it.
            var closing = old
            if let item { (closing.history, closing.notifiedChecks, closing.held) = (item.history, item.notifiedChecks, item.held) }
            let end: AlertEnd = switch old.kind {
            case .memoryPressure: memoryEnd
            case .processMemory: .footprintCleared
            default: item.map { $0.held == true ? .held : .used } ?? .gone
            }
            events.append(.closed(closing, end))
        }
        for i in items.indices { items[i].openedAwake = items[i].openedAt == nil ? nil : items[i].openedAwake ?? awake }
        for item in items where item.openedAt != nil && !before.contains(where: { $0.id == item.id && $0.openedAt != nil }) { events.append(.opened(item)) }
        guard delivery != .hold else { return events }
        for i in items.indices where items[i].needsReview && items[i].notifiedAt == nil && (delivery == .send || items[i].trialAt == nil) {
            if items[i].kind == .memoryPressure {
                if let last = memoryNotifiedAwake, awake < last + Alerts.memoryNotificationNs { continue }
                memoryNotifiedAwake = awake
            }
            if delivery == .trial {
                items[i].trialAt = now
                events.append(.wouldNotify(items[i]))
            } else {
                items[i].notifiedAt = now
                items[i].notifiedChecks = 0
                events.append(.notify(items[i]))
            }
        }
        return events
    }

    private mutating func advanceSimulators(_ o: AlertObservation, missed: String) {
        guard let devices = o.simulators else {
            for i in items.indices where items[i].kind == .simulatorLowCPU { items[i].add(missed + String(AlertCheck.missing.rawValue)) }
            return
        }
        items.removeAll { item in item.kind == .simulatorLowCPU && !devices.contains { $0.id == item.id } }
        for d in devices {
            let known = items.firstIndex { $0.id == d.id }
            var item = known.map { items[$0] } ?? AlertItem(id: d.id, kind: .simulatorLowCPU, since: o.now)
            item.udid = d.udid
            item.name = d.name
            item.bootedAt = d.bootedAt
            item.count = d.count
            item.memoryBytes = d.memoryBytes
            item.relation = d.relation
            item.appOpen = d.appOpen
            item.add((known == nil ? "" : missed) + String((d.check == .quiet && item.held == true ? .held : d.check).rawValue))
            item.endAfterUse()
            if let known { items[known] = item } else { items.append(item) }
        }
    }

    private mutating func advanceGroups(_ o: AlertObservation, missed: String) {
        guard let groups = o.groups else {
            for i in items.indices where items[i].kind == .leftProcesses { items[i].add(missed + String(AlertCheck.missing.rawValue)) }
            return
        }
        items.removeAll { item in item.kind == .leftProcesses && !groups.contains { $0.id == item.id } }
        for g in groups {
            let known = items.firstIndex { $0.id == g.id }
            var item = known.map { items[$0] } ?? AlertItem(id: g.id, kind: .leftProcesses, since: g.endedAt ?? o.now)
            if let end = g.endedAt { item.since = end }
            item.lastSeen = g.endedAt == nil ? g.lastSeen : nil
            item.session = g.session
            item.count = g.count
            item.memoryBytes = g.memoryBytes
            if case .service(let program) = g.role { item.name = program } else { item.name = g.name }
            item.add((known == nil ? "" : missed) + String(g.check.rawValue))
            item.judge(g.role, now: o.now)
            if let known { items[known] = item } else { items.append(item) }
        }
    }

    private mutating func advanceMemory(_ o: AlertObservation, missed: String) {
        for i in items.indices where items[i].kind == .memoryPressure { items[i].notifiedChecks = items[i].notifiedChecks.map { $0 + missed.count + 1 } }
        // Without the readings since its start an item says nothing about the present: a new start of the app, sleep, a clock
        // jump, or no reading for ten minutes.
        items.removeAll { $0.kind == .memoryPressure && ($0.sinceAwake ?? 0 < o.memory.startedAt ?? .max || !o.memory.hasReadings(at: o.awake)) }
        let index = items.firstIndex { $0.kind == .memoryPressure }
        guard let share = o.memory.share(at: o.awake) else { return }
        if let index, share <= PressureWindow.end { items.remove(at: index); return }
        guard index != nil || share >= PressureWindow.start else { return }
        var item = index.map { items[$0] } ?? AlertItem(id: "memory", kind: .memoryPressure, since: o.now)
        item.sinceAwake = item.sinceAwake ?? max(o.awake - UInt64(PressureWindow.bins) * PressureWindow.binNs, o.memory.startedAt ?? 0)
        item.openedAt = item.openedAt ?? o.now
        item.highShare = share
        item.level = o.memory.level
        item.swapBytes = o.memory.swapBytes
        if let index { items[index] = item } else { items.append(item) }
    }
}

extension AlertItem {
    mutating func add(_ checks: String) {
        history = String((history + checks).suffix(Alerts.historyLength))
        notifiedChecks = notifiedChecks.map { $0 + checks.count }
    }

    /// At least three of the last five checks were busy.
    private var isInUseAgain: Bool { AlertCheck.list(history.suffix(Alerts.reuse.of)).count(where: \.isBusy) >= Alerts.reuse.busy }
    fileprivate var isCandidate: Bool { openedAt != nil ? !isInUseAgain : QuietRule.simulator.holds(history) }

    /// A use ends the review of a device, and a later quiet time is a new one.
    fileprivate mutating func endAfterUse() {
        guard !isCandidate else { return }
        // GestureHub is no longer asked about it.
        held = nil
        if openedAt != nil { (openedAt, listedOnly, notifiedAt, trialAt, sinceAwake) = (nil, nil, nil, nil, nil) }
    }

    fileprivate mutating func judge(_ holds: SimulatorHolds, now: Date, awake: UInt64) {
        held = nil
        switch holds {
        case .held(let devices) where udid.map { devices.contains($0.uppercased()) } == true:
            held = true
            (openedAt, listedOnly, sinceAwake) = (nil, nil, nil)
            return
        case .failed: listedOnly = .leaseUnknown
        case .held: listedOnly = udid == nil ? .leaseUnknown : nil
        case .notInstalled: listedOnly = nil
        }
        guard openedAt == nil else { return }
        openedAt = now
        let window = UInt64(QuietRule.simulator.window) * UInt64(Alerts.interval) * 1_000_000_000
        sinceAwake = awake - min(window, awake)
    }

    fileprivate mutating func judge(_ role: AlertRole, now: Date) {
        let rule = QuietRule.leftProcesses
        let reason: Alerts.ListedOnly?
        if history.count < rule.window { return }
        switch role {
        case .service: reason = .agentService
        case .tool: reason = .backgroundTool
        case .ordinary:
            if rule.holds(history) { reason = nil }
            else if openedAt != nil, listedOnly == nil, !isInUseAgain { return }
            else if rule.isBusy(history) || isInUseAgain { reason = .usesCPU }
            // Missing checks say nothing. The item keeps its place.
            else { return }
        }
        openedAt = openedAt ?? now
        listedOnly = reason
    }
}

/// The one evaluating instance: reads the machine once a minute, applies the rules and replaces the file before it reports
/// a notification, so a crash can lose a notification but never repeat one. Confined to one timeline.
public final class AlertMonitor {
    public struct Probe {
        public var table: () -> [Proc.Entry]?
        public var usage: (Int32) -> Proc.Usage?
        public var name: (Proc.Entry) -> String
        public var path: (Int32) -> String?
        public var arguments: (Int32) -> [String]? = { _ in nil }
        /// The name of a device from the directory of the device.
        public var deviceName: (String) -> String? = { _ in nil }
        public var presences: (URL) -> [ActivityStore.Presence]
        public var now: () -> Date
        public var awake: () -> UInt64
        public var boot: String
        public var writer: LineageIdentity
        public var physicalMemory = ProcessInfo.processInfo.physicalMemory

        public static var live: Probe {
            Probe(table: Proc.currentUserTable, usage: Proc.usage, name: Lineage.executableName, path: Proc.path,
                  arguments: Proc.arguments, deviceName: SimulatorReader.deviceName,
                  presences: { ActivityStore(directory: $0).connectedAgents() }, now: Date.init, awake: Proc.nowNs, boot: Alerts.bootID(),
                  writer: LineageIdentity(pid: getpid(), startToken: Proc.usage(getpid()).map { String($0.start) } ?? ""))
        }
    }

    private let home: URL
    private let probe: Probe
    public var awake: UInt64 { probe.awake() }
    public private(set) var state: AlertState?
    /// False after a check whose result could not be written. The state is then older than the check.
    public private(set) var isWritten = true
    private var memory = PressureWindow()
    private var readings: [String: [Proc.Key: CPUReading]] = [:]
    private var readAt: (awake: UInt64, wall: Date)?
    private var simulators = SimulatorReader()
    /// The devices of the last question to GestureHub, and its time.
    private var asked: (ids: Set<String>, at: UInt64)?

    public init(home: URL = CydeckPaths.home, probe: Probe = .live) {
        self.home = home
        self.probe = probe
    }

    /// The caller holds the writer claim. Continues the file of the same boot, else starts an empty one.
    private func resume() -> AlertState {
        if let state { return state }
        let now = probe.now(), awake = probe.awake()
        var next = AlertState(boot: probe.boot, writer: probe.writer, checkedAt: now, checkedAwake: awake)
        if !probe.boot.isEmpty, let old = try? AlertFile.load(home: home), old.boot == probe.boot, old.checkedAwake <= awake {
            next = old
            next.writer = probe.writer
        }
        next.enabled = true
        return next
    }

    public func addMemory(level: String, swapBytes: UInt64?) { memory.add(level: level, swapBytes: swapBytes, at: probe.awake(), wall: probe.now()) }

    /// Everything that the last check should have seen is in the list.
    public var isComplete: Bool { isWritten && state?.incomplete != true }

    private func save(_ next: AlertState) -> Bool {
        isWritten = (try? AlertFile.replace(next, home: home)) != nil
        if isWritten { state = next }
        return isWritten
    }

    /// One check. No event when the file could not be written: the same check then counts as missing.
    public func check(delivery: Alerts.Delivery = .send) -> [AlertEvent] {
        var next = resume()
        let events = next.advance(observe(previous: next), delivery: delivery)
        return save(next) ? events : []
    }

    /// GestureHub is asked before a device is reported, and every five minutes while a quiet device is there.
    public var asksForHolds: Bool {
        guard let candidates = state?.candidates, !candidates.isEmpty else { return false }
        guard let asked, candidates.isSubset(of: asked.ids) else { return true }
        return probe.awake() >= asked.at + 295_000_000_000
    }

    /// The answer of GestureHub.
    public func add(_ holds: SimulatorHolds, delivery: Alerts.Delivery = .send) -> [AlertEvent] {
        guard var next = state else { return [] }
        asked = (next.candidates, probe.awake())
        let events = next.settle(holds, now: probe.now(), awake: probe.awake(), delivery: delivery)
        return next != state && save(next) ? events : []
    }

    /// Mutes an item until its group ends or its device shuts down. Returns the item, or nil when it is over.
    public func mute(_ id: String) -> AlertItem? {
        guard var next = state, let i = next.items.firstIndex(where: { $0.id == id && $0.openedAt != nil }) else { return nil }
        next.items[i].muted = true
        return save(next) ? next.items[i] : nil
    }

    /// Looks an item up again in the live process table. Nil when it is over.
    public func current(_ id: String) -> AlertItem? {
        state?.items.first { $0.id == id && $0.openedAt != nil }.flatMap { isOver($0) ? nil : $0 }
    }

    /// The device or the last process of the item is gone. False when that cannot be read. Also for an item of another copy's file.
    public func isOver(_ item: AlertItem) -> Bool {
        guard item.kind != .memoryPressure, let table = probe.table() else { return false }
        if item.kind == .processMemory {
            guard let process = item.process, table.contains(where: { $0.pid == process.pid }) else { return true }
            guard let usage = probe.usage(process.pid) else { return false }
            return String(usage.start) != process.startToken
                || !Alerts.largeFootprint(usage.footprint, total: probe.physicalMemory, alreadyOpen: true)
        }
        if item.kind == .simulatorLowCPU { return !table.contains { SimulatorReader.id($0, probe.usage) == item.id } }
        return leftProcesses(baseline: false, table: table).map { !$0.contains { $0.id == item.id } } ?? false
    }

    /// Ends the reviews, keeps the marks and mutes of this boot for a later start, and says so in the file.
    public func turnOff() -> [AlertEvent] {
        var next = resume()
        let events = next.items.filter { $0.openedAt != nil }.map { AlertEvent.closed($0, .off) }
        next.enabled = false
        next.incomplete = nil
        next.checkedAt = probe.now()
        next.checkedAwake = probe.awake()
        for i in next.items.indices { next.items[i].openedAt = nil; next.items[i].listedOnly = nil; next.items[i].sinceAwake = nil; next.items[i].history = "" }
        next.items.removeAll { $0.kind == .memoryPressure || $0.kind == .processMemory }
        try? AlertFile.replace(next, home: home)
        state = nil
        isWritten = true
        readings = [:]
        readAt = nil
        memory = PressureWindow()
        simulators = SimulatorReader()
        asked = nil
        return events
    }

    private func observe(previous: AlertState) -> AlertObservation {
        let now = probe.now(), awake = probe.awake()
        memory.note(at: awake, wall: now)
        let table = probe.table(), step = step(awake, now)
        let devices = table.map { simulators.read($0, probe, since: readAt?.awake ?? awake, step: step) }
        let groups = leftProcesses(baseline: true, table: table)
        readAt = table == nil ? nil : (awake, now)
        let open = previous.items.filter { $0.kind == .processMemory }
        let large = table?.compactMap { entry -> AlertItem? in
            let prior = open.first { $0.process?.pid == entry.pid }
            guard let use = probe.usage(entry.pid) else { return prior }
            let existing = prior.flatMap { $0.process?.startToken == String(use.start) ? $0 : nil }
            guard Alerts.largeFootprint(use.footprint, total: probe.physicalMemory, alreadyOpen: existing != nil) else { return nil }
            var item = existing ?? AlertItem(id: "footprint.\(entry.pid).\(use.start)", kind: .processMemory, since: now)
            item.process = LineageIdentity(pid: entry.pid, startToken: String(use.start))
            item.name = TrackReport.clip(probe.name(entry), 48)
            item.memoryBytes = use.footprint
            item.physicalMemoryBytes = probe.physicalMemory
            item.sinceAwake = item.sinceAwake ?? awake
            item.openedAt = item.openedAt ?? now
            return item
        }
        return AlertObservation(now: now, awake: awake, groups: groups, simulators: devices, memory: memory, largeProcesses: large)
    }

    /// Awake time since the check before. Nil after a gap or sleep: awake and wall time drift apart while the Mac sleeps.
    private func step(_ awake: UInt64, _ now: Date) -> UInt64? {
        readAt.flatMap { last in
            guard awake > last.awake, awake - last.awake <= Alerts.gapNs, !Alerts.jumped(from: last, to: awake, now) else { return nil }
            return awake - last.awake
        }
    }

    /// Reads the processes of ended sessions, grouped by the ended agent process and by role. Nil when a source is unreadable.
    private func leftProcesses(baseline: Bool, table: [Proc.Entry]?) -> [AlertObservation.Group]? {
        let now = probe.now(), awake = probe.awake()
        guard let table else { return nil }
        var usage: [Int32: Proc.Usage] = [:]
        let report = OrphanReport.collect(home: home, presences: probe.presences(home), table: table, usage: { pid in
            let value = self.probe.usage(pid)
            usage[pid] = value
            return value
        }, name: probe.name, now: now, limit: nil)
        guard report.reason == nil else {
            if baseline { readings = [:] }
            return nil
        }
        let entries = Lineage.index(table)
        let rows = Dictionary(report.processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        /// A process below a service or a tool belongs to it.
        func role(_ row: OrphanReport.Row) -> AlertRole {
            var next: OrphanReport.Row? = row
            for _ in 0..<64 {
                guard let r = next else { break }
                let role = AlertRole.of(name: r.name, path: probe.path(r.pid))
                if role != .ordinary { return role }
                next = entries[r.pid].flatMap { rows[$0.ppid] }
            }
            return .ordinary
        }
        var members: [String: (role: AlertRole, rows: [OrphanReport.Row])] = [:]
        for row in report.processes {
            let role = role(row)
            let suffix = switch role { case .ordinary: ""; case .service(let program): ".\(program)"; case .tool: ".tool" }
            members["left.\(row.agent.pid).\(row.agent.startToken)\(suffix)", default: (role, [])].rows.append(row)
        }
        let step = step(awake, now)
        var next: [String: [Proc.Key: CPUReading]] = [:]
        let groups = members.map { id, group -> AlertObservation.Group in
            var reading: [Proc.Key: CPUReading] = [:]
            for row in group.rows {
                guard let use = usage[row.pid], let entry = entries[row.pid] else { continue }
                reading[Proc.Key(pid: row.pid, start: use.start)] = CPUReading(ppid: entry.ppid, use)
            }
            next[id] = reading
            var check = AlertCheck.missing
            if let step, let readAt, let old = readings[id], let used = CPUReading.used(from: old, at: readAt.awake, to: reading) {
                check = Double(used) / Double(step) < Alerts.quietShare ? .quiet : .busy
            }
            let first = group.rows[0]
            return .init(id: id, role: group.role, session: first.session, endedAt: first.endedAt, lastSeen: first.endedAfter, name: first.name,
                         count: group.rows.count, memoryBytes: group.rows.reduce(0) { $0 + $1.memoryBytes }, check: check)
        }
        if baseline { readings = next }
        return groups.sorted { $0.id < $1.id }
    }
}

/// Reads and replaces `alerts.json`.
public enum AlertFile {
    private static let maxBytes = 1024 * 1024

    static func load(home: URL) throws -> AlertState? {
        let fd = open(Alerts.fileURL(home: home).path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw StoreError.io("open alerts")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= maxBytes else { throw StoreError.io("alerts is not usable") }
        let state = try JSONLinesFile.decoder.decode(AlertState.self, from: handle.readToEnd() ?? Data())
        guard state.version == Alerts.version else { throw StoreError.io("alerts version") }
        return state
    }

    static func replace(_ state: AlertState, home: URL) throws {
        let data = try JSONLinesFile.encoder.encode(state)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = home.appendingPathComponent(".alerts.json.\(getpid()).tmp")
        unlink(tmp.path)
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw StoreError.io("create alerts") }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
        guard written == data.count, rename(tmp.path, Alerts.fileURL(home: home).path) == 0 else {
            unlink(tmp.path)
            throw StoreError.io("replace alerts")
        }
    }
}

/// What a reader may say. Everything but a fresh file of a live writer in this boot is unavailable, never "no alerts". A check
/// that could not read everything is `incomplete`: its items are true, but there may be more.
public struct AlertReport: Encodable, Sendable {
    public enum Reason: String, Encodable, Sendable {
        case appNotRunning = "app_not_running", off, oldData = "old_data", unreadable, checkFailed = "check_failed"
    }

    public struct Relation: Encodable, Sendable, Equatable {
        public var what: String
        public var process: String?
        public var program: String?
        public var session: String?
        public var source: String
    }

    public struct Alert: Encodable, Sendable, Equatable {
        public var kind: Alerts.Kind
        /// Left processes only: the end of the session.
        public var since: Date?
        /// How long the other conditions last, without sleep.
        public var awakeSeconds: Int?
        public var quietChecks: Int?
        public var validChecks: Int?
        public var name: String?
        public var udid: String?
        public var bootedAt: Date?
        public var count: Int?
        public var memoryBytes: UInt64?
        public var pid: Int32?
        public var startToken: String?
        public var physicalMemoryBytes: UInt64?
        public var highSharePercent: Int?
        public var level: String?
        public var swapUsedBytes: UInt64?
        public var relation: Relation?
        public var notified: Bool
        public var listedOnly: Alerts.ListedOnly?
        public var muted: Bool?

        init(_ i: AlertItem) {
            kind = i.kind; since = i.kind == .leftProcesses ? i.since : nil; awakeSeconds = i.awakeSeconds; name = i.name; count = i.count; memoryBytes = i.memoryBytes
            udid = i.udid; bootedAt = i.bootedAt
            pid = i.process?.pid; startToken = i.process?.startToken; physicalMemoryBytes = i.physicalMemoryBytes
            if i.kind == .simulatorLowCPU || i.kind == .leftProcesses { quietChecks = i.quietChecks; validChecks = i.validChecks }
            highSharePercent = i.highShare.map { Int(($0 * 100).rounded()) }
            level = i.level; swapUsedBytes = i.swapBytes
            relation = i.session.map { Relation(what: "started_by_ended_session", session: $0, source: "lineage") }
                ?? i.relation.map { Relation(what: "related_process", process: $0.process, program: $0.program, source: "process_parent") }
            notified = i.notifiedAt != nil; listedOnly = i.listedOnly; muted = i.muted ? true : nil
        }
    }

    public var observedAt: Date?
    public var state = "ok"
    public var reason: Reason?
    public var matched = 0
    public var omitted = 0
    public var alerts: [Alert] = []
    /// Recent threshold-crossing load alerts configured via Cydeck or `configure_load_alerts`.
    public var loadAlerts: [LoadAlertEvent]?
    public var loadAlertsOmitted: Int?
    public var activeLoadRules: Int?
    /// The items of the file, for the app's own list. Not reported.
    public var items: [AlertItem] = []

    enum CodingKeys: String, CodingKey {
        case observedAt, state, reason, matched, omitted, alerts, loadAlerts, loadAlertsOmitted, activeLoadRules
    }

    public init(_ state: AlertState) {
        observedAt = state.checkedAt
        items = state.open
        alerts = items.map(Alert.init)
        matched = alerts.count
        if state.incomplete == true { (self.state, reason) = ("incomplete", .checkFailed) }
    }

    public init(unavailable reason: Reason, observedAt: Date? = nil) {
        state = "unavailable"
        self.reason = reason
        self.observedAt = observedAt
    }

    public static func read(home: URL = CydeckPaths.home, boot: String = Alerts.bootID(), awake: UInt64 = Proc.nowNs(),
                            token: (Int32) -> String? = { Proc.usage($0).map { String($0.start) } }) -> AlertReport {
        let file: AlertState
        do {
            // Without a file the reviews have never been turned on.
            guard let state = try AlertFile.load(home: home) else { return AlertReport(unavailable: .off) }
            file = state
        } catch { return AlertReport(unavailable: .unreadable) }
        // First, because nothing writes the file while the switch is off: its writer can be gone and the app run again.
        guard file.enabled else { return AlertReport(unavailable: .off, observedAt: file.checkedAt) }
        guard !boot.isEmpty, file.boot == boot, token(file.writer.pid) == file.writer.startToken else {
            return AlertReport(unavailable: .appNotRunning, observedAt: file.checkedAt)
        }
        guard awake >= file.checkedAwake, awake - file.checkedAwake <= Alerts.staleNs else {
            return AlertReport(unavailable: .oldData, observedAt: file.checkedAt)
        }
        return AlertReport(file)
    }

    /// Open items that are not muted and not only listed.
    public var reviewCount: Int { items.count(where: \.needsReview) }

    /// Drops the last item (oldest load alert first, then resource review alerts). False when none is left.
    mutating func trim() -> Bool {
        if var load = loadAlerts, !load.isEmpty {
            load.removeFirst()
            loadAlerts = load.isEmpty ? nil : load
            loadAlertsOmitted = (loadAlertsOmitted ?? 0) + 1
            return true
        }
        guard !alerts.isEmpty else { return false }
        alerts.removeLast()
        omitted += 1
        return true
    }

    var pressureLine: String? {
        var lines: [String] = []
        if let item = items.first(where: { $0.kind == .processMemory && $0.needsReview }),
           let size = item.memoryBytes, let total = item.physicalMemoryBytes {
            lines.append("High process memory footprint (\(Format.bytes(size)) on a \(Format.bytes(total)) Mac). Check get_alerts.")
        }
        if let item = items.first(where: { $0.kind == .memoryPressure }) {
            lines.append("Memory pressure high for \((item.awakeSeconds ?? 0) / 60) min. Heavy work will be slow.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    public var summaryLine: String {
        var parts: [String] = []
        if let reason, matched == 0 {
            let base = "Resource reviews are unavailable (\(reason.rawValue)). This does not mean that nothing is left over."
            switch reason {
            case .off:
                parts.append(base + " Enable Resource Alerts in Cydeck Settings > Alerts (or the menu bar menu).")
            case .appNotRunning:
                parts.append(base + " Launch Cydeck.app and enable Resource Alerts.")
            default:
                parts.append(base)
            }
        } else if matched == 0 {
            parts.append("No open resource reviews at \(observedAt.map { $0.ISO8601Format() } ?? "?").")
        } else {
            parts.append("\(matched) open resource review\(matched == 1 ? "" : "s"). Report them to the user. Do not stop, release or signal anything.")
            if reason != nil { parts.append(Self.more) }
            if let pressureLine { parts.append(pressureLine) }
        }
        if let loadAlerts, !loadAlerts.isEmpty {
            parts.append("\(loadAlerts.count) recent load alert event\(loadAlerts.count == 1 ? "" : "s").")
        } else if let activeLoadRules, activeLoadRules > 0 {
            parts.append("\(activeLoadRules) active load alert rule\(activeLoadRules == 1 ? "" : "s").")
        }
        return parts.joined(separator: " ")
    }

    private static let more = "The last check was not complete, so there may be more."
}

extension AlertReport {
    /// Agents whose `SessionStart` hook may run `cydeck alerts --hook`.
    public enum HookAgent: String, CaseIterable, Sendable { case claudeCode = "claude-code", codex, antigravity }

    /// The line for the start of a session, or nil when nothing needs a review or recent load alert. It holds no name,
    /// path or session. A check that should work and does not is told, because silence would mean "nothing". Without the
    /// app or with the switch off it is silent unless 6-axis load alert events were recorded in the last hour.
    public func hookOutput(for agent: HookAgent, at now: Date = Date()) -> String? {
        let count = reviewCount
        let loadCount = loadAlerts?.count { now.timeIntervalSince($0.date) < 3600 } ?? 0
        let loadNote = loadCount > 0 ? "\(loadCount) load alert event\(loadCount == 1 ? "" : "s") in the last hour." : nil
        let text: String
        if count > 0 {
            text = ["Cydeck: \(count) resource review\(count == 1 ? " is" : "s are") open on this Mac. Use get_alerts for details if they matter "
                + "to the task, and report them to the user. Do not stop, release or signal anything.",
                reason == nil ? nil : Self.more, pressureLine, loadNote]
                .compactMap { $0 }.joined(separator: " ")
        } else if let reason, [.checkFailed, .oldData, .unreadable].contains(reason) {
            text = ["Cydeck: the resource reviews of this Mac are not known now (\(reason.rawValue)). This does not mean that nothing is left over.",
                    loadNote]
                .compactMap { $0 }.joined(separator: " ")
        } else if loadCount > 0 {
            text = "Cydeck: \(loadCount) load alert event\(loadCount == 1 ? "" : "s") recorded in the last hour on this Mac. Use get_alerts for details."
        } else {
            return nil
        }
        let output: [String: Any] = switch agent {
        case .claudeCode, .codex: ["hookSpecificOutput": ["hookEventName": "SessionStart", "additionalContext": text]]
        // Antigravity rejects the whole output when it holds an unknown key.
        case .antigravity: ["injectSteps": [["systemMessage": ["systemMessage": text]]]]
        }
        return (try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) }
    }

    public func text() -> String {
        guard !alerts.isEmpty else { return summaryLine }
        return ([summaryLine] + alerts.map { a in
            let facts: [String?] = [a.kind.rawValue, a.name, a.pid.map { "PID \($0)" }, a.count.map { "\($0) processes" }, a.memoryBytes.map(Format.bytes),
                                    a.relation?.session.map { "session \($0)" }, a.relation?.process.map { "\($0) under \(a.relation?.program ?? "?")" }, a.highSharePercent.map { "high \($0) %" }, a.level,
                                    a.swapUsedBytes.map { "swap " + Format.bytes($0) }, a.quietChecks.map { "\($0)/\(a.validChecks ?? 0) quiet checks" },
                                    a.listedOnly.map { "listed only: \($0.rawValue)" }, a.muted == true ? "muted" : nil]
            return "  " + facts.compactMap { $0 }.joined(separator: " · ")
        }).joined(separator: "\n")
    }
}
