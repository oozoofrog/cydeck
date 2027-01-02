import Darwin
import Foundation

/// Resource zone represented by each B2 die tile on the Deus Ex board.
public enum ZoneProcessMetric: String, CaseIterable, Codable, Sendable, Hashable {
    case cpu, gpu, memory, disk, network, battery
}

/// One live per-process reading scaled for a B2 zone mechanism.
/// All values come from pure in-process non-root macOS APIs (`rusage_info_v6`, `IOAccelerator`,
/// `com.apple.network.statistics` kernel control socket, and `proc_pidfdinfo`). Zero external CLI tools.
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
    /// True when NET fell back from `com.apple.network.statistics` byte throughput to active IPv4/IPv6 socket counts.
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
    /// Zones whose rates have completed at least one paired interval (allows memory/CPU/disk/power to show before GPU/NET finish priming).
    public var primedZones: Set<ZoneProcessMetric>
    /// True when the active NET scan fell back from kernel byte deltas to socket counts (even with zero matches).
    public let networkSocketFallback: Bool
    /// When the rows that `keepingRows(of:)` took over were measured.
    private var measuredAt: [ZoneProcessMetric: Date] = [:]

    public static let empty = Self(observedAt: .distantPast, rows: [:], isPrimed: false, primedZones: [], networkSocketFallback: false)

    public init(observedAt: Date, rows: [ZoneProcessMetric: [ZoneProcessRow]], isPrimed: Bool,
                primedZones: Set<ZoneProcessMetric>? = nil, networkSocketFallback: Bool = false) {
        self.observedAt = observedAt
        self.rows = rows
        self.isPrimed = isPrimed
        self.primedZones = primedZones ?? (isPrimed ? Set(ZoneProcessMetric.allCases) : [])
        self.networkSocketFallback = networkSocketFallback
    }

    public func isPrimed(for metric: ZoneProcessMetric) -> Bool {
        primedZones.contains(metric)
    }

    /// A scan right after another one only primes some counters. The last rows of these zones stay until the next scan,
    /// as long as they are recent.
    public func keepingRows(of last: Self) -> Self {
        var next = self
        for metric in last.primedZones.subtracting(primedZones) {
            let date = last.measuredAt[metric] ?? last.observedAt
            guard observedAt.timeIntervalSince(date) <= SystemSampler.maxProcessInterval else { continue }
            (next.rows[metric], next.measuredAt[metric]) = (last.rows[metric], date)
            next.primedZones.insert(metric)
        }
        return next
    }

    public func rows(for metric: ZoneProcessMetric) -> [ZoneProcessRow] {
        rows[metric] ?? []
    }
}

/// Non-root per-zone process telemetry sampler (confined to one actor, never shared across threads).
/// Uses zero external CLI tools: GPU via IOKit `IOAccelerator`, NET via XNU `com.apple.network.statistics`
/// with native `proc_pidfdinfo` socket fallback, and CPU/MEM/SSD/PWR via `rusage_info_v6`.
public final class ZoneProcessSampler: @unchecked Sendable {
    public static let rowLimit = 5
    public static let minInterval: Double = 0.25
    public static let maxInterval: Double = 15

    private let gpuSampler = GPUProcessSampler()
    private let networkStats = KernelNetworkStats()

    public init() {}

    /// Resets delta caches when the panel hides or switches away from DEM inspection.
    public func reset() {
        gpuSampler.reset()
        networkStats.reset()
    }

    /// Samples the active zone's supplementary non-root sources (GPU via IOKit, NET via `com.apple.network.statistics`
    /// with socket fallback) and builds rankings for all 6 B2 zones.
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
            let net = sampleNetwork(now: now, pids: pids)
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
        var primedZones: Set<ZoneProcessMetric> = [.memory]
        if cpuFresh { primedZones.formUnion([.cpu, .disk, .battery]) }
        if gpuPrimed { primedZones.insert(.gpu) }
        if netPrimed { primedZones.insert(.network) }
        return ZoneProcessSnapshot(observedAt: date, rows: rows, isPrimed: primed,
                                   primedZones: primedZones, networkSocketFallback: netSocketFallback)
    }

    /// Samples all 6 zones natively in-process (rusage_info_v6 + IOKit GPU + XNU ntstat) for the DEM main panel manifest.
    public func sampleAll(processes: [ProcessUsage], pids: [Int32],
                          logicalCores: Int, memoryTotal: UInt64, cpuFresh: Bool,
                          at date: Date = Date()) -> ZoneProcessSnapshot {
        let now = Proc.nowNs()
        let gpu = sampleGPU(now: now)
        let net = sampleNetwork(now: now, pids: pids)
        let rows = Self.build(from: processes, logicalCores: logicalCores, memoryTotal: memoryTotal,
                              gpu: gpu.rows, network: net.rows, limit: Self.rowLimit)
        var primedZones: Set<ZoneProcessMetric> = [.memory]
        if cpuFresh { primedZones.formUnion([.cpu, .disk, .battery]) }
        if gpu.primed { primedZones.insert(.gpu) }
        if net.primed { primedZones.insert(.network) }
        return ZoneProcessSnapshot(observedAt: date, rows: rows,
                                   isPrimed: cpuFresh && gpu.primed && net.primed,
                                   primedZones: primedZones,
                                   networkSocketFallback: net.socketFallback)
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

        // NET: measured from XNU com.apple.network.statistics byte deltas (or native socket fallback).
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
        let result = gpuSampler.sample(now: now)
        let sorted = result.readings.values.sorted {
            ($0.percent, $0.totalNs, -$0.pid) > ($1.percent, $1.totalNs, -$1.pid)
        }
        let rows = sorted.prefix(Self.rowLimit).map {
            ZoneProcessRow(pid: $0.pid, name: $0.name, fraction: $0.percent / 100, primaryValue: $0.percent)
        }
        return (Array(rows), result.primed)
    }

    static func parseGPUCreator(_ creator: String) -> (pid: Int32, name: String)? {
        GPUProcessSampler.parseCreator(creator)
    }

    // MARK: - Network (XNU com.apple.network.statistics + native libproc socket fallback)

    private func sampleNetwork(now: UInt64, pids: [Int32]) -> (rows: [ZoneProcessRow], primed: Bool, socketFallback: Bool) {
        let result = networkStats.sample(pids: pids, now: now)
        if result.socketFallback {
            let sorted = result.rates.values.sorted { ($0.socketCount, -$0.pid) > ($1.socketCount, -$1.pid) }
            let ceiling = Double(max(16, sorted.first?.socketCount ?? 16))
            let rows = sorted.prefix(Self.rowLimit).map { r in
                ZoneProcessRow(pid: r.pid, name: r.name, fraction: Double(r.socketCount) / ceiling,
                               primaryValue: Double(r.socketCount), isSocketFallback: true)
            }
            return (Array(rows), true, true)
        }
        let sorted = result.rates.values.sorted {
            let a = $0.rxBytesPerSecond + $0.txBytesPerSecond
            let b = $1.rxBytesPerSecond + $1.txBytesPerSecond
            return (a, $0.lifetimeBytes, -$0.pid) > (b, $1.lifetimeBytes, -$1.pid)
        }
        let rows = sorted.prefix(Self.rowLimit).map { r in
            ZoneProcessRow(
                pid: r.pid,
                name: r.name,
                fraction: Self.logRateLevel(r.rxBytesPerSecond, floor: 512, ceiling: 64 * 1024 * 1024),
                secondaryFraction: Self.logRateLevel(r.txBytesPerSecond, floor: 512, ceiling: 64 * 1024 * 1024),
                primaryValue: r.rxBytesPerSecond + r.txBytesPerSecond,
                secondaryValue: r.rxBytesPerSecond,
                tertiaryValue: r.txBytesPerSecond
            )
        }
        return (Array(rows), result.primed, false)
    }
}
