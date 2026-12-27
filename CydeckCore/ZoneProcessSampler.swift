import Darwin
import Foundation
import IOKit

/// Resource zone represented by each B2 die tile on the Deus Ex board.
public enum ZoneProcessMetric: String, CaseIterable, Codable, Sendable, Hashable {
    case cpu, gpu, memory, disk, network, battery
}

/// One live per-process reading scaled for a B2 zone mechanism.
/// All values come from non-root macOS APIs (`rusage_info_v6`, `IOAccelerator`, `nettop`, `proc_pidfdinfo`).
public struct ZoneProcessRow: Equatable, Sendable, Hashable {
    public var pid: Int32
    public var name: String
    /// Primary normalized fraction (`0...1`) driving gauge position / iris opening / flywheel speed.
    public var fraction: Double
    /// Secondary normalized fraction (`0...1`) for bidirectional mechanisms (SSD write vs read, NET tx vs rx).
    public var secondaryFraction: Double
    /// Primary measured value in domain units (CPU %, RAM bytes, GPU %, Disk total B/s, Net total B/s or sockets, Power W).
    public var primaryValue: Double
    /// Secondary measured value (Disk read B/s, Net rx B/s).
    public var secondaryValue: Double
    /// Tertiary measured value (Disk write B/s, Net tx B/s).
    public var tertiaryValue: Double
    /// True when NET fell back from `nettop` byte throughput to active IPv4/IPv6 socket counts.
    public var isSocketFallback: Bool

    public init(pid: Int32, name: String, fraction: Double, secondaryFraction: Double = 0,
                primaryValue: Double, secondaryValue: Double = 0, tertiaryValue: Double = 0,
                isSocketFallback: Bool = false) {
        self.pid = pid
        self.name = name
        self.fraction = min(1, max(0, fraction.isFinite ? fraction : 0))
        self.secondaryFraction = min(1, max(0, secondaryFraction.isFinite ? secondaryFraction : 0))
        self.primaryValue = primaryValue.isFinite ? max(0, primaryValue) : 0
        self.secondaryValue = secondaryValue.isFinite ? max(0, secondaryValue) : 0
        self.tertiaryValue = tertiaryValue.isFinite ? max(0, tertiaryValue) : 0
        self.isSocketFallback = isSocketFallback
    }
}

/// Per-zone top process rankings captured on demand while a DEM B2 tile's process bay is open.
public struct ZoneProcessSnapshot: Equatable, Sendable {
    public var observedAt: Date
    public var rows: [ZoneProcessMetric: [ZoneProcessRow]]
    /// True once delta-based rates (CPU, GPU, Disk, Net, Energy) have completed at least one paired interval.
    public var isPrimed: Bool
    /// True when the active NET scan fell back from `nettop` byte deltas to socket counts (even with zero matches).
    public let networkSocketFallback: Bool

    public static let empty = Self(observedAt: .distantPast, rows: [:], isPrimed: false, networkSocketFallback: false)

    public init(observedAt: Date, rows: [ZoneProcessMetric: [ZoneProcessRow]], isPrimed: Bool,
                networkSocketFallback: Bool = false) {
        self.observedAt = observedAt
        self.rows = rows
        self.isPrimed = isPrimed
        self.networkSocketFallback = networkSocketFallback
    }

    public func rows(for metric: ZoneProcessMetric) -> [ZoneProcessRow] {
        rows[metric] ?? []
    }
}

/// Non-root per-zone process telemetry sampler (confined to one actor, never shared across threads).
public final class ZoneProcessSampler: @unchecked Sendable {
    public static let rowLimit = 5
    public static let minInterval: Double = 0.25
    public static let maxInterval: Double = 15

    private var lastGPUSample: (at: UInt64, clients: [Int32: (name: String, ns: UInt64)])?
    private var lastNetSample: (at: UInt64, counters: [Int32: (name: String, rx: UInt64, tx: UInt64)])?

    public init() {}

    /// Resets delta caches when the panel hides or switches away from DEM inspection.
    public func reset() {
        lastGPUSample = nil
        lastNetSample = nil
    }

    /// Samples the active zone's supplementary non-root sources (GPU via IOKit, NET via `nettop` with socket fallback)
    /// and builds rankings for all 6 B2 zones. `nettop` runs strictly when `active == .network`.
    public func sample(active: ZoneProcessMetric, processes: [ProcessUsage], pids: [Int32],
                       logicalCores: Int, memoryTotal: UInt64, cpuFresh: Bool,
                       at date: Date = Date()) async -> ZoneProcessSnapshot {
        let now = Proc.nowNs()
        var gpuRows: [ZoneProcessRow] = []
        var gpuPrimed = false
        if active == .gpu {
            let gpu = sampleGPU(now: now)
            gpuRows = gpu.rows
            gpuPrimed = gpu.primed
        }
        var netRows: [ZoneProcessRow] = []
        var netPrimed = false
        var netSocketFallback = false
        if active == .network {
            let net = await sampleNetwork(now: now, pids: pids)
            netRows = net.rows
            netPrimed = net.primed
            netSocketFallback = net.socketFallback
        }
        let rows = Self.build(from: processes, logicalCores: logicalCores, memoryTotal: memoryTotal,
                              gpu: gpuRows, network: netRows, limit: Self.rowLimit)
        let primed: Bool = switch active {
        case .memory: true
        case .gpu: gpuPrimed
        case .network: netPrimed
        case .cpu, .disk, .battery: cpuFresh
        }
        return ZoneProcessSnapshot(observedAt: date, rows: rows, isPrimed: primed,
                                   networkSocketFallback: netSocketFallback)
    }

    // MARK: - Pure ranking builder

    /// Builds normalized Top-N rows for every B2 zone from measured per-process readings.
    public static func build(from processes: [ProcessUsage], logicalCores: Int, memoryTotal: UInt64,
                             gpu: [ZoneProcessRow] = [], network: [ZoneProcessRow] = [],
                             limit: Int = rowLimit) -> [ZoneProcessMetric: [ZoneProcessRow]] {
        let cap = max(1, limit)
        var out: [ZoneProcessMetric: [ZoneProcessRow]] = [:]

        // CPU: linear scale anchored at >= 100% of one core so calm processes never look full-scale.
        let cpuSorted = processes.sorted { ($0.cpuPercent, $0.memoryBytes, -$0.pid) > ($1.cpuPercent, $1.memoryBytes, -$1.pid) }
        let cpuTop = cpuSorted.first?.cpuPercent ?? 0
        let cpuCeiling = max(100.0, cpuTop)
        out[.cpu] = cpuSorted.prefix(cap).map { p in
            ZoneProcessRow(pid: p.pid, name: p.name, fraction: p.cpuPercent / cpuCeiling,
                           primaryValue: p.cpuPercent)
        }

        // MEM: linear against 25% of physical RAM (or the top consumer if larger) so real multi-GB consumers read clearly.
        let memSorted = processes.sorted { ($0.memoryBytes, $0.cpuPercent, -$0.pid) > ($1.memoryBytes, $1.cpuPercent, -$1.pid) }
        let memTop = Double(memSorted.first?.memoryBytes ?? 0)
        let quarterRAM = memoryTotal > 0 ? Double(memoryTotal) * 0.25 : 4.0 * 1024 * 1024 * 1024
        let memCeiling = max(1.0, max(quarterRAM, memTop))
        out[.memory] = memSorted.prefix(cap).map { p in
            ZoneProcessRow(pid: p.pid, name: p.name, fraction: Double(p.memoryBytes) / memCeiling,
                           primaryValue: Double(p.memoryBytes))
        }

        // GPU: measured directly from IOAccelerator accumulatedGPUTime delta.
        out[.gpu] = Array(gpu.prefix(cap))

        // SSD: per-process read/write throughput in bytes/s on a shared log scale (4 KB/s ... 256 MB/s).
        let diskSorted = processes.sorted {
            let a = ($0.readBytesPerSecond ?? 0) + ($0.writeBytesPerSecond ?? 0)
            let b = ($1.readBytesPerSecond ?? 0) + ($1.writeBytesPerSecond ?? 0)
            return (a, $0.cpuPercent, -$0.pid) > (b, $1.cpuPercent, -$1.pid)
        }
        out[.disk] = diskSorted.prefix(cap).map { p in
            let r = max(0, p.readBytesPerSecond ?? 0)
            let w = max(0, p.writeBytesPerSecond ?? 0)
            return ZoneProcessRow(pid: p.pid, name: p.name,
                                  fraction: logRateLevel(r, floor: 4_096, ceiling: 256 * 1024 * 1024),
                                  secondaryFraction: logRateLevel(w, floor: 4_096, ceiling: 256 * 1024 * 1024),
                                  primaryValue: r + w, secondaryValue: r, tertiaryValue: w)
        }

        // NET: measured from nettop byte deltas (or active socket fallback).
        out[.network] = Array(network.prefix(cap))

        // PWR / BAT: real rusage_info_v6 billed + serviced energy delta in Watts.
        let powerSorted = processes.sorted {
            let a = $0.energyWatts ?? 0, b = $1.energyWatts ?? 0
            return (a, $0.cpuPercent, -$0.pid) > (b, $1.cpuPercent, -$1.pid)
        }
        let powerTop = powerSorted.first?.energyWatts ?? 0
        let powerCeiling = max(2.0, powerTop)
        out[.battery] = powerSorted.prefix(cap).map { p in
            let watts = max(0, p.energyWatts ?? 0)
            return ZoneProcessRow(pid: p.pid, name: p.name, fraction: watts / powerCeiling,
                                  primaryValue: watts)
        }

        return out
    }

    public static func logRateLevel(_ bytesPerSecond: Double, floor: Double, ceiling: Double) -> Double {
        guard bytesPerSecond.isFinite, bytesPerSecond > 0, ceiling > floor, floor > 0 else { return 0 }
        if bytesPerSecond < floor {
            return (bytesPerSecond / floor) * 0.12
        }
        let ratio = log10(bytesPerSecond / floor) / log10(ceiling / floor)
        return min(1, max(0, 0.12 + 0.88 * ratio))
    }

    // MARK: - GPU (IOAccelerator IOUserClient AppUsage)

    private func sampleGPU(now: UInt64) -> (rows: [ZoneProcessRow], primed: Bool) {
        let current = Self.readGPUClients()
        defer { lastGPUSample = (now, current) }
        guard let prev = lastGPUSample else {
            let idle = current.sorted { ($0.value.ns, -$0.key) > ($1.value.ns, -$1.key) }
                .prefix(Self.rowLimit)
                .map { ZoneProcessRow(pid: $0.key, name: $0.value.name, fraction: 0, primaryValue: 0) }
            return (Array(idle), false)
        }
        let wallSec = Double(now &- prev.at) / 1e9
        guard wallSec >= Self.minInterval, wallSec <= Self.maxInterval else {
            return ([], false)
        }
        var rows: [(row: ZoneProcessRow, totalNs: UInt64)] = []
        for (pid, entry) in current {
            let prevNs = prev.clients[pid]?.ns
            let deltaNs: UInt64 = if let prevNs, entry.ns >= prevNs { entry.ns - prevNs } else { 0 }
            let pct = min(100, (Double(deltaNs) / 1e9 / wallSec) * 100)
            let rounded = (pct * 10).rounded() / 10
            let name = Proc.name(pid) ?? entry.name
            rows.append((ZoneProcessRow(pid: pid, name: name, fraction: rounded / 100, primaryValue: rounded), entry.ns))
        }
        let sorted = rows.sorted { ($0.row.primaryValue, $0.totalNs, -$0.row.pid) > ($1.row.primaryValue, $1.totalNs, -$1.row.pid) }
        return (sorted.prefix(Self.rowLimit).map(\.row), true)
    }

    static func parseGPUCreator(_ creator: String) -> (pid: Int32, name: String)? {
        guard creator.hasPrefix("pid ") else { return nil }
        let rest = creator.dropFirst(4)
        guard let comma = rest.firstIndex(of: ","), let pid = Int32(rest[..<comma]), pid > 0 else { return nil }
        let name = String(rest[rest.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
        return (pid, name.isEmpty ? "pid \(pid)" : name)
    }

    private static func readGPUClients() -> [Int32: (name: String, ns: UInt64)] {
        var out: [Int32: (name: String, ns: UInt64)] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                           &iterator) == KERN_SUCCESS else { return out }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            var childIter: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &childIter) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(childIter) }
            while case let child = IOIteratorNext(childIter), child != IO_OBJECT_NULL {
                defer { IOObjectRelease(child) }
                guard let creator = IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString, nil, 0)?
                    .takeRetainedValue() as? String,
                      let parsed = parseGPUCreator(creator),
                      let usage = IORegistryEntryCreateCFProperty(child, "AppUsage" as CFString, nil, 0)?
                    .takeRetainedValue() as? [[String: Any]] else { continue }
                var sum: UInt64 = 0
                for entry in usage {
                    if let t = (entry["accumulatedGPUTime"] as? NSNumber)?.uint64Value { sum &+= t }
                }
                guard sum > 0 else { continue }
                let existing = out[parsed.pid]
                out[parsed.pid] = (existing?.name ?? parsed.name, (existing?.ns ?? 0) &+ sum)
            }
        }
        return out
    }

    // MARK: - Network (nettop non-root CSV delta + socket count fallback)

    private func sampleNetwork(now: UInt64, pids: [Int32]) async -> (rows: [ZoneProcessRow], primed: Bool, socketFallback: Bool) {
        if let result = try? await Subprocess.run("/usr/bin/nettop",
                                                  ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"],
                                                  timeout: 1.5),
           result.succeeded {
            let current = Self.parseNettop(result.stdout)
            if !current.isEmpty {
                defer { lastNetSample = (now, current) }
                guard let prev = lastNetSample else {
                    let initial = current.sorted { ($0.value.rx &+ $0.value.tx, -$0.key) > ($1.value.rx &+ $1.value.tx, -$1.key) }
                        .prefix(Self.rowLimit)
                        .map { ZoneProcessRow(pid: $0.key, name: Proc.name($0.key) ?? $0.value.name, fraction: 0, primaryValue: 0) }
                    return (Array(initial), false, false)
                }
                let wallSec = Double(now &- prev.at) / 1e9
                guard wallSec >= Self.minInterval, wallSec <= Self.maxInterval else {
                    return ([], false, false)
                }
                var rows: [(row: ZoneProcessRow, lifetime: UInt64)] = []
                for (pid, entry) in current {
                    let old = prev.counters[pid]
                    let rxDelta: Double = if let old, entry.rx >= old.rx { Double(entry.rx - old.rx) / wallSec } else { 0 }
                    let txDelta: Double = if let old, entry.tx >= old.tx { Double(entry.tx - old.tx) / wallSec } else { 0 }
                    let name = Proc.name(pid) ?? entry.name
                    let row = ZoneProcessRow(
                        pid: pid,
                        name: name,
                        fraction: Self.logRateLevel(rxDelta, floor: 512, ceiling: 64 * 1024 * 1024),
                        secondaryFraction: Self.logRateLevel(txDelta, floor: 512, ceiling: 64 * 1024 * 1024),
                        primaryValue: rxDelta + txDelta,
                        secondaryValue: rxDelta,
                        tertiaryValue: txDelta
                    )
                    rows.append((row, entry.rx &+ entry.tx))
                }
                let sorted = rows.sorted { ($0.row.primaryValue, $0.lifetime, -$0.row.pid) > ($1.row.primaryValue, $1.lifetime, -$1.row.pid) }
                return (sorted.prefix(Self.rowLimit).map(\.row), true, false)
            }
        }
        return (Self.sampleNetworkSockets(pids: pids, limit: Self.rowLimit), true, true)
    }

    /// Parses `nettop -P -L 1 -n -x -J bytes_in,bytes_out` CSV output (`Name.PID,bytes_in,bytes_out,`).
    public static func parseNettop(_ output: String) -> [Int32: (name: String, rx: UInt64, tx: UInt64)] {
        var out: [Int32: (name: String, rx: UInt64, tx: UInt64)] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count >= 3 else { continue }
            let token = parts[0].trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty, let dot = token.lastIndex(of: "."),
                  let pid = Int32(token[token.index(after: dot)...]), pid > 0,
                  let rx = UInt64(parts[1].trimmingCharacters(in: .whitespaces)),
                  let tx = UInt64(parts[2].trimmingCharacters(in: .whitespaces)) else { continue }
            let name = String(token[..<dot])
            guard !name.isEmpty else { continue }
            out[pid] = (name, rx, tx)
        }
        return out
    }

    private static func sampleNetworkSockets(pids: [Int32], limit: Int) -> [ZoneProcessRow] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        var hits: [(pid: Int32, name: String, sockets: Int)] = []
        for pid in pids where pid > 0 {
            let estimate = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard estimate > 0 else { continue }
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(estimate) / stride + 16)
            let bytes = fds.withUnsafeMutableBytes {
                proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
            }
            guard bytes > 0 else { continue }
            var count = 0
            for fd in fds.prefix(Int(bytes) / stride) where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
                var info = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.size)
                if proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                   info.psi.soi_family == AF_INET || info.psi.soi_family == AF_INET6 {
                    count += 1
                }
            }
            if count > 0 { hits.append((pid, Proc.name(pid) ?? "pid \(pid)", count)) }
        }
        let sorted = hits.sorted { ($0.sockets, -$0.pid) > ($1.sockets, -$1.pid) }
        let ceiling = Double(max(16, sorted.first?.sockets ?? 16))
        return sorted.prefix(limit).map { hit in
            ZoneProcessRow(pid: hit.pid, name: hit.name, fraction: Double(hit.sockets) / ceiling,
                           primaryValue: Double(hit.sockets), isSocketFallback: true)
        }
    }
}
