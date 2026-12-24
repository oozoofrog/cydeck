import Darwin
import DiskArbitration
import Foundation

/// The latest Storage Pass result as the menu app stores it in `storage/report.json` (ADR 0010).
public struct StorageReport: Codable, Sendable, Equatable {
    public struct Directory: Codable, Sendable, Equatable {
        public var path: String
        public var sizeBytes: UInt64
        public var complete: Bool
        public var mountPath: String
        public var source: String?
        public init(path: String, sizeBytes: UInt64, complete: Bool, mountPath: String, source: String? = nil) {
            self.path = path; self.sizeBytes = sizeBytes; self.complete = complete; self.mountPath = mountPath; self.source = source
        }
    }
    public struct NotMeasured: Codable, Sendable, Equatable {
        public var path: String?
        public var reason: String
        public var source: String?
        public init(path: String?, reason: String, source: String? = nil) { self.path = path; self.reason = reason; self.source = source }
    }

    public static let currentSchema = 1
    public var schemaVersion = StorageReport.currentSchema
    public var scope = "current_user"
    public var sizeKind = "allocated_blocks"
    public var passStartedAt: Date
    public var measuredAt: Date
    public var passSeconds: Double
    public var cpuSeconds: Double
    public var slices: Int
    public var slicesSkippedForCpu: Int
    public var endReason: String
    public var derivedDataLocation: String
    public var deviceSupportOmitted: Int
    public var directories: [Directory]
    public var directoriesOmitted: Int?
    public var notMeasured: [NotMeasured]
    public var notMeasuredOmitted: Int?

    public init(passStartedAt: Date, measuredAt: Date, passSeconds: Double, cpuSeconds: Double, slices: Int, slicesSkippedForCpu: Int,
                endReason: String, derivedDataLocation: String, deviceSupportOmitted: Int, directories: [Directory], notMeasured: [NotMeasured]) {
        self.passStartedAt = passStartedAt; self.measuredAt = measuredAt; self.passSeconds = passSeconds; self.cpuSeconds = cpuSeconds
        self.slices = slices; self.slicesSkippedForCpu = slicesSkippedForCpu; self.endReason = endReason
        self.derivedDataLocation = derivedDataLocation; self.deviceSupportOmitted = deviceSupportOmitted
        self.directories = directories; self.notMeasured = notMeasured
    }
}

/// `lastPassStartedAt`, persisted before the first slice of each pass.
public struct StorageSchedule: Codable, Sendable {
    public var schemaVersion = StorageReport.currentSchema
    public var lastPassStartedAt: Date
    public init(lastPassStartedAt: Date) { self.lastPassStartedAt = lastPassStartedAt }
}

/// Files under `<Cydeck home>/storage`: mode 0600 in a 0700 directory, each replaced by a rename.
public enum StorageFiles {
    public static let report = "report.json", schedule = "schedule.json"

    public static func directory(_ home: URL) -> URL { home.appendingPathComponent("storage", isDirectory: true) }

    public static func write<T: Encodable>(_ value: T, _ name: String, home: URL) throws {
        let dir = directory(home)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(dir.path, 0o700)
        let data = try JSONLinesFile.encoder.encode(value)
        let temp = dir.appendingPathComponent(".\(name).\(getpid()).\(UUID().uuidString.prefix(8))")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw StoreError.io("open \(name): \(String(cString: strerror(errno)))") }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
        guard written == data.count, rename(temp.path, dir.appendingPathComponent(name).path) == 0 else {
            unlink(temp.path)
            throw StoreError.io("write \(name) failed")
        }
    }

    private struct Version: Decodable { var schemaVersion: Int }

    enum Read<T> { case missing, unreadable, unsupported, value(T) }

    static func read<T: Decodable>(_ type: T.Type, _ name: String, home: URL) -> Read<T> {
        let url = directory(home).appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else {
            return FileManager.default.fileExists(atPath: url.path) ? .unreadable : .missing
        }
        guard let version = try? JSONLinesFile.decoder.decode(Version.self, from: data) else { return .unreadable }
        guard version.schemaVersion == StorageReport.currentSchema else { return .unsupported }
        guard let value = try? JSONLinesFile.decoder.decode(T.self, from: data) else { return .unreadable }
        return .value(value)
    }

    /// The report, or why it can't be used: `no_report`, `unreadable` or `unsupported_schema`.
    public static func readReport(home: URL) -> (report: StorageReport?, reason: String?) {
        switch read(StorageReport.self, report, home: home) {
        case .value(let r): return (r, nil)
        case .missing: return (nil, "no_report")
        case .unreadable: return (nil, "unreadable")
        case .unsupported: return (nil, "unsupported_schema")
        }
    }

    /// nil when no schedule file exists; `.some(nil)` when it is unreadable or has an unknown schema.
    public static func readSchedule(home: URL) -> Date?? {
        switch read(StorageSchedule.self, schedule, home: home) {
        case .missing: return nil
        case .value(let s): return .some(s.lastPassStartedAt)
        case .unreadable, .unsupported: return .some(nil)
        }
    }
}

// MARK: - Volume List

public struct MountEntry: Sendable {
    public var path: String
    public var fromName: String
    public var fileSystem: String
    public var flags: UInt32
    /// Cached statistics from the mount table (`MNT_NOWAIT`); nil when the table gives none.
    public var totalBytes: UInt64?
    public var availableBytes: UInt64?
    public var isLocal: Bool { flags & UInt32(MNT_LOCAL) != 0 }

    public init(path: String, fromName: String = "", fileSystem: String = "apfs", flags: UInt32, totalBytes: UInt64? = nil, availableBytes: UInt64? = nil) {
        self.path = path; self.fromName = fromName; self.fileSystem = fileSystem; self.flags = flags
        self.totalBytes = totalBytes; self.availableBytes = availableBytes
    }

    /// `getfsstat` with `MNT_NOWAIT`: cached statistics, no request to the file systems.
    public static func table() -> [MountEntry] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var buffer = Array(repeating: statfs(), count: Int(count) + 8)
        let filled = getfsstat(&buffer, Int32(MemoryLayout<statfs>.stride * buffer.count), MNT_NOWAIT)
        guard filled > 0 else { return [] }
        func text<T>(_ field: T) -> String {
            withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        return buffer.prefix(Int(filled)).map { fs in
            let block = UInt64(fs.f_bsize)
            return MountEntry(path: text(fs.f_mntonname), fromName: text(fs.f_mntfromname), fileSystem: text(fs.f_fstypename),
                              flags: fs.f_flags, totalBytes: fs.f_blocks > 0 ? UInt64(fs.f_blocks) * block : nil,
                              availableBytes: fs.f_blocks > 0 ? UInt64(fs.f_bavail) * block : nil)
        }
    }
}

public struct VolumeStats: Sendable {
    public var totalBytes: UInt64
    public var availableBytes: UInt64
    public var availableForImportantUsageBytes: UInt64?
    public var apfsContainer: String?
    public init(totalBytes: UInt64, availableBytes: UInt64, availableForImportantUsageBytes: UInt64? = nil, apfsContainer: String? = nil) {
        self.totalBytes = totalBytes; self.availableBytes = availableBytes
        self.availableForImportantUsageBytes = availableForImportantUsageBytes; self.apfsContainer = apfsContainer
    }

    nonisolated(unsafe) private static let diskSession = DASessionCreate(kCFAllocatorDefault)

    /// Fresh statistics of one local volume, plus the DiskArbitration whole disk of an APFS volume.
    public static func live(_ mount: MountEntry) -> VolumeStats? {
        var fs = statfs()
        guard statfs(mount.path, &fs) == 0 else { return nil }
        let block = UInt64(fs.f_bsize)
        let important = (try? URL(fileURLWithPath: mount.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        var container: String?
        if mount.fileSystem == "apfs", mount.fromName.hasPrefix("/dev/"), let session = diskSession,
           let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, String(mount.fromName.dropFirst(5))),
           let whole = DADiskCopyWholeDisk(disk), let name = DADiskGetBSDName(whole) {
            container = String(cString: name)
        }
        return VolumeStats(totalBytes: UInt64(fs.f_blocks) * block, availableBytes: UInt64(fs.f_bavail) * block,
                           availableForImportantUsageBytes: important.map { UInt64(max(0, $0)) }, apfsContainer: container)
    }
}

public struct StorageVolume: Encodable, Sendable {
    public var mountPath: String
    public var totalBytes: UInt64?
    public var availableBytes: UInt64?
    public var availableForImportantUsageBytes: UInt64?
    public var apfsContainer: String?
    public var network: Bool?
}

/// Runs reads that can block their thread, one at a time per key, and remembers those that missed their deadline. A key
/// thus holds at most one blocked thread, not one per call.
public actor ProbeRegistry {
    /// Swift Concurrency has one thread per core. Blocked reads may hold at most half of them.
    static let maxBlocked = max(1, ProcessInfo.processInfo.activeProcessorCount / 2)
    private var next = 0
    /// Reads that wait for a thread. A read that leaves this set does not start.
    private var entered = Set<Int>()
    /// One probe per key. A timed-out read still occupies its slot until the syscall returns.
    private var running: [String: Int] = [:]
    private var stuck: [String: Int] = [:]
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private let reserved: Set<String>

    public init() { reserved = [] }

    private init(reservingFor keys: Set<String>) { reserved = keys }

    /// Share one budget across disk waits, local volume statistics and mount discovery.
    public static let storage = ProbeRegistry(reservingFor: ["/", VolumeList.bootData])

    /// Leave the last slot for a boot read unless a boot read already has one.
    private func full(_ reads: [String: Int], for key: String) -> Bool {
        if reads.count >= Self.maxBlocked { return true }
        return Self.maxBlocked > 1 && reads.count == Self.maxBlocked - 1 && !reserved.isEmpty
            && !reserved.contains(key) && reserved.isDisjoint(with: reads.keys)
    }

    /// Runs `read` in a task of its own and waits at most `deadline` for its value. Nil when it takes longer, while an
    /// earlier read for `key` is blocked, or while blocked reads hold every thread that reads may use. A `patient` read
    /// waits for these too, until its own deadline.
    public nonisolated func value<T: Sendable>(_ key: String, within deadline: TimeInterval, priority: TaskPriority? = nil,
                                               patient: Bool = false, _ read: @escaping @Sendable () -> T?) async -> T? {
        guard deadline > 0, !Task.isCancelled else { return nil }
        let probe = await enter()
        let (values, sink) = AsyncStream<T?>.makeStream()
        // Not detached: a read below the caller's priority would lose to the deadline on a busy Mac.
        Task(priority: priority) {
            if await self.start(key, probe, patient: patient) {
                let value = read()
                await self.finish(key, probe)
                sink.yield(value)
            }
            sink.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(deadline), tolerance: .milliseconds(5), clock: .suspending)
            sink.finish()
        }
        defer { timer.cancel() }
        for await value in values { return value }
        await leave(key, probe, late: !Task.isCancelled)
        return nil
    }

    private func enter() -> Int {
        next += 1
        entered.insert(next)
        return next
    }

    /// Waits for the running read of `key` and for a free thread. False when the read must not start.
    private func start(_ key: String, _ probe: Int, patient: Bool) async -> Bool {
        func refused() -> Bool { !patient && (stuck[key] != nil || full(stuck, for: key)) }
        // A read that ends and a caller that leaves, also this one, wake the waiting reads.
        while entered.contains(probe), !refused(), full(running, for: key) || running[key] != nil {
            await withCheckedContinuation { waiting.append($0) }
        }
        guard entered.remove(probe) != nil, !refused() else { return false }
        running[key] = probe
        return true
    }

    private func finish(_ key: String, _ probe: Int) {
        running[key] = nil
        if stuck[key] == probe { stuck[key] = nil }
        wakeWaiting()
    }

    /// The caller stopped waiting: a read that has not started never does, and one that is `late` blocks `key`. A cancelled
    /// caller says nothing about its read.
    private func leave(_ key: String, _ probe: Int, late: Bool) {
        if entered.remove(probe) == nil {
            guard late, running[key] == probe else { return }
            stuck[key] = probe
        }
        wakeWaiting()
    }

    private func wakeWaiting() {
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }

    func isBlocked(_ key: String) -> Bool { stuck[key] != nil }
}

public enum VolumeList {
    public static let bootData = "/System/Volumes/Data"
    static let deadline: TimeInterval = 0.15

    /// Use the deepest enclosing mount without stat or realpath on a possibly stalled disk.
    /// Only the admission key is normalized. The read itself still uses the requested path.
    static func mountKey(for path: String, mounts: [MountEntry]) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        // The Data alias can name the same mount as /Volumes/<name>.
        if parts.prefix(4).map({ $0.lowercased() }) == ["system", "volumes", "data", "volumes"] {
            parts.removeFirst(3)
        }
        // Prefer the actual spelling when a case-sensitive parent has two similar names.
        let normalized = "/" + parts.joined(separator: "/")
        let folded = normalized.lowercased()
        var best: String?
        var depth = 0
        for mount in mounts where mount.path != "/" {
            let candidate = mount.path.lowercased()
            guard folded == candidate || folded.hasPrefix(candidate + "/") else { continue }
            let length = candidate.utf8.count
            guard length > depth || (length == depth && (normalized == mount.path || normalized.hasPrefix(mount.path + "/"))) else { continue }
            best = mount.path
            depth = length
        }
        if let best { return best }
        // A newly attached or disappearing volume may be missing from the cached table.
        if parts.count >= 2, parts[0].lowercased() == "volumes" { return "/Volumes/" + parts[1] }
        return "/"
    }

    /// The boot data volume and every mount Finder shows. Local statistics are read in parallel and a
    /// volume that misses the deadline is unavailable; network volumes use the cached mount-table statistics.
    /// At most one statistics read runs per mount path at a time.
    public static func build(mounts: [MountEntry], stats: @escaping @Sendable (MountEntry) -> VolumeStats? = { VolumeStats.live($0) })
        async -> (volumes: [StorageVolume], omitted: Int, unavailable: [String]) {
        let shown = mounts.filter { $0.path == "/" || $0.path == bootData || $0.flags & UInt32(MNT_DONTBROWSE) == 0 }
            .sorted { rank($0.path) == rank($1.path) ? $0.path < $1.path : rank($0.path) < rank($1.path) }
        let done = await withTaskGroup(of: (Int, VolumeStats?).self) { group in
            for (i, mount) in shown.enumerated() where mount.isLocal {
                group.addTask { (i, await ProbeRegistry.storage.value(mount.path, within: deadline) { stats(mount) }) }
            }
            return await group.reduce(into: [Int: VolumeStats]()) { $0[$1.0] = $1.1 }
        }
        var volumes: [StorageVolume] = [], unavailable: [String] = []
        for (i, mount) in shown.enumerated() {
            var volume = StorageVolume(mountPath: mount.path, network: mount.isLocal ? nil : true)
            if mount.isLocal, let s = done[i] {
                volume.totalBytes = s.totalBytes
                volume.availableBytes = s.availableBytes
                volume.availableForImportantUsageBytes = s.availableForImportantUsageBytes
                volume.apfsContainer = s.apfsContainer
            } else if !mount.isLocal, let total = mount.totalBytes, let available = mount.availableBytes {
                volume.totalBytes = total
                volume.availableBytes = available
            } else {
                unavailable.append(mount.path)
            }
            volumes.append(volume)
        }
        return (volumes, mounts.count - volumes.count, unavailable)
    }

    static func isBlocked(_ path: String) async -> Bool { await ProbeRegistry.storage.isBlocked(path) }

    private static func rank(_ path: String) -> Int { path == "/" ? 0 : path == bootData ? 1 : 2 }
}

// MARK: - Drain Rate

public struct DrainRate: Codable, Sendable, Equatable {
    public var drainBytesPerHour: Int64?
    public var windowSeconds: Int?
    public var diskSamples: Int
    public var reason: String?

    public static let window: TimeInterval = 3600

    /// From the first and last distinct Disk Read Times in the hour that ends at `now`. Positive means free space decreased.
    public static func make(points: [HistoryPoint], now: Date) -> DrainRate {
        var readings: [Date: UInt64] = [:]
        for p in points {
            guard let at = p.diskReadAt, let bytes = p.diskAvailableBytes, at <= now, now.timeIntervalSince(at) <= window,
                  readings[at] == nil else { continue }
            readings[at] = bytes
        }
        let times = readings.keys.sorted()
        guard let first = times.first, let last = times.last, times.count >= 2 else {
            return DrainRate(diskSamples: times.count, reason: "fewer_than_two_disk_readings")
        }
        let span = last.timeIntervalSince(first)
        let drop = Double(readings[first]!) - Double(readings[last]!)
        return DrainRate(drainBytesPerHour: Int64((drop / (span / 3600)).rounded()), windowSeconds: Int(span.rounded()), diskSamples: times.count)
    }
}

// MARK: - Tool result

/// `get_developer_storage` and `cydeck storage --json`: built at call time from the mount table, the stored
/// report and the recorded history. No directory is walked here (STO-014).
public struct DeveloperStorage: Encodable, Sendable {
    public var appRunning: Bool
    public var startCommand: String?
    public var volumes: [StorageVolume]
    public var volumesOmitted: Int
    public var unavailable: [String]
    public var storage: StorageReport?
    public var storageReason: String?
    public var ageSeconds: Int?
    public var drain: DrainRate

    enum CodingKeys: String, CodingKey {
        case appRunning, startCommand, volumes, volumesOmitted, unavailable, storage, storageReason, ageSeconds, drain
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(appRunning, forKey: .appRunning)
        try c.encodeIfPresent(startCommand, forKey: .startCommand)
        try c.encode(volumes, forKey: .volumes)
        try c.encode(volumesOmitted, forKey: .volumesOmitted)
        try c.encode(unavailable, forKey: .unavailable)
        try c.encode(storage, forKey: .storage)
        try c.encodeIfPresent(storageReason, forKey: .storageReason)
        try c.encodeIfPresent(ageSeconds, forKey: .ageSeconds)
        try c.encode(drain, forKey: .drain)
    }

    public static func collect(home: URL = CydeckPaths.home, now: Date = Date(), mounts: [MountEntry] = MountEntry.table(),
                               stats: @escaping @Sendable (MountEntry) -> VolumeStats? = { VolumeStats.live($0) }) async -> DeveloperStorage {
        let points = HistoryStore(directory: home).points(since: now.addingTimeInterval(-DrainRate.window))
        let running = points.last.map { now.timeIntervalSince($0.t) < HistoryStore.staleAfter } ?? false
        let list = await VolumeList.build(mounts: mounts, stats: stats)
        let (report, reason) = StorageFiles.readReport(home: home)
        return DeveloperStorage(appRunning: running, startCommand: running ? nil : "open -b " + CydeckPaths.appBundleIdentifier,
                                volumes: list.volumes, volumesOmitted: list.omitted, unavailable: list.unavailable,
                                storage: report, storageReason: reason,
                                ageSeconds: report.map { max(0, Int(now.timeIntervalSince($0.measuredAt))) },
                                drain: DrainRate.make(points: points, now: now))
    }

    /// One Trimming step: the last volume other than `/` and the boot data volume (STO-007), then the smallest
    /// directories, then `notMeasured`.
    mutating func trim() -> Bool {
        if let last = volumes.lastIndex(where: { $0.mountPath != "/" && $0.mountPath != VolumeList.bootData }) {
            let removed = volumes.remove(at: last)
            unavailable.removeAll { $0 == removed.mountPath }
            volumesOmitted += 1
            return true
        }
        guard var report = storage else { return false }
        defer { storage = report }
        if !report.directories.isEmpty {
            report.directories.removeLast()
            report.directoriesOmitted = (report.directoriesOmitted ?? 0) + 1
            return true
        }
        if !report.notMeasured.isEmpty {
            report.notMeasured.removeLast()
            report.notMeasuredOmitted = (report.notMeasuredOmitted ?? 0) + 1
            return true
        }
        return false
    }

    /// Shortens paths over 96 bytes to their last 64 characters, marked with `…` (RSZ-009, RSZ-010).
    mutating func clipPaths() {
        func clip(_ s: String) -> String { s.utf8.count > 96 ? "…" + String(s.unicodeScalars.suffix(64)) : s }
        volumes = volumes.map { var v = $0; v.mountPath = clip(v.mountPath); return v }
        unavailable = unavailable.map(clip)
        guard var report = storage else { return }
        report.directories = report.directories.map { var d = $0; d.path = clip(d.path); d.mountPath = clip(d.mountPath); return d }
        report.notMeasured = report.notMeasured.map { var n = $0; n.path = n.path.map(clip); return n }
        storage = report
    }

    public var summaryLine: String {
        var parts = ["\(volumes.count) volume\(volumes.count == 1 ? "" : "s")"]
        if let storage, let ageSeconds {
            let total = storage.directories.reduce(UInt64(0)) { $0 + $1.sizeBytes }
            parts.append("developer folders \(Format.bytes(total)) in \(storage.directories.count), measured \(ageSeconds / 60) min ago")
        } else {
            parts.append("no storage report (\(storageReason ?? "no_report"))")
        }
        if let rate = drain.drainBytesPerHour {
            parts.append(rate >= 0 ? "free space dropping \(Format.bytes(UInt64(rate)))/h" : "free space growing \(Format.bytes(UInt64(-rate)))/h")
        }
        if !appRunning { parts.append("app not running") }
        return parts.joined(separator: "; ") + "."
    }

    public func text() -> String {
        var lines = [summaryLine]
        for v in volumes {
            let free = v.availableBytes.map { Format.bytes($0) + " free" } ?? "unavailable"
            let total = v.totalBytes.map { " of " + Format.bytes($0) } ?? ""
            lines.append("  \(v.mountPath)  \(free)\(total)" + (v.apfsContainer.map { "  container \($0)" } ?? ""))
        }
        if let storage {
            for d in storage.directories {
                lines.append("  \(Format.bytes(d.sizeBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(d.path)" + (d.complete ? "" : "  (incomplete)"))
            }
            for n in storage.notMeasured { lines.append("  not measured: \(n.path ?? "Xcode DerivedData setting") (\(n.reason))") }
        }
        if let reason = drain.reason { lines.append("Drain rate: \(reason)") }
        if let startCommand { lines.append("Start the Cydeck app to record history and measure folders: \(startCommand)") }
        return lines.joined(separator: "\n")
    }
}
