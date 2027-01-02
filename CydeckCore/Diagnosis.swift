import Darwin
import Foundation

/// `diagnose_system`: one ~1 s measurement turned into a verdict with evidence and per-axis root-cause attribution.
public struct Diagnosis: Codable, Sendable {
    public struct Evidence: Codable, Sendable {
        public var metric: String
        public var observed: Double
        public var threshold: Double
        public var unit: String
        public var detail: String
    }

    /// One process contributing load on a hardware axis.
    public struct Culprit: Codable, Sendable, Equatable {
        public var pid: Int32
        public var startToken: String?
        public var name: String
        public var value: Double
        public var unit: String
        public var detail: String?

        public init(pid: Int32, startToken: String? = nil, name: String, value: Double, unit: String, detail: String? = nil) {
            self.pid = pid
            self.startToken = startToken
            self.name = name
            self.value = value
            self.unit = unit
            self.detail = detail
        }
    }

    /// Root-cause breakdown for one hardware load axis (`cpu`, `gpu`, `memory`, `disk`, `network`, `power`).
    public struct AxisCause: Codable, Sendable, Equatable {
        public var axis: String
        /// `"normal"`, `"busy"` or `"critical"`.
        public var state: String
        public var reading: String
        public var culprits: [Culprit]
        /// Set when a fallback source was used (e.g., `"sockets"` for network when kernel stats were unavailable).
        public var source: String?

        public init(axis: String, state: String, reading: String, culprits: [Culprit], source: String? = nil) {
            self.axis = axis
            self.state = state
            self.reading = reading
            self.culprits = culprits
            self.source = source
        }
    }

    public var purpose: String
    /// "issue_detected", "no_clear_issue" or "insufficient_data".
    public var status: String
    /// heavy_work only: "ready", "caution" or "unknown".
    public var readiness: String?
    public var evidence: [Evidence]
    /// 1, 5 and 15 minute load averages (runnable + running threads); nil if CPU couldn't be read.
    public var loadAverage: [Double]?
    public var topProcesses: [ProcessUsage]
    /// Per-axis root-cause attribution across CPU, GPU, memory, disk, network, and power (stressed axes first).
    public var causes: [AxisCause]?
    public var causesOmitted: Int?
    public var unavailable: [String]?
    public var observedAt: Date
    public var measuredSeconds: Double
    public var scope: String
    /// heavy_work only, as everything below: the load of the last minute.
    public var load: LoadLevel?
    /// How many busy threads the Mac has room for. Nil when the CPU could not be read and nothing else limits it.
    public var parallelJobs: Int?
    /// `last_minute`, or `last_second` when the minute was not recorded.
    public var parallelJobsSource: String?
    /// Nil when the process table could not be read.
    public var makers: LoadMakers?
    /// What the agent can do. It decides: nothing waits for it, holds it or slows it down.
    public var advice: String?

    public static let cpuBusyPercent = 85.0
    public static let gpuBusyPercent = 85.0
    public static let lowDiskBytes: UInt64 = 10 * 1024 * 1024 * 1024
    public static let diskIOBusyBytesPerSecond: Double = 200 * 1024 * 1024
    public static let networkBusyBytesPerSecond: Double = 50 * 1024 * 1024
    public static let highPowerWatts = 45.0
    public static let highBatteryPowerWatts = 25.0
    public static let lowBatteryPercent = 20
    /// Load average (1 min) at or above this many times the logical core count: work is queueing for CPU
    /// even when the busy percentage looks moderate (e.g. many short processes, or threads blocked in the kernel).
    public static let loadPerCore = 2.0

    public var summaryLine: String {
        var s = "\(purpose): \(status.replacingOccurrences(of: "_", with: " "))"
        if let readiness { s += ", readiness \(readiness)" }
        func add(_ sentence: String) { s += (s.hasSuffix(".") ? " " : ". ") + sentence }
        // A long summary is cut at its end, so the advice comes before the findings.
        if let advice { add(advice) }
        if !evidence.isEmpty { s += (advice == nil ? " — " : " Findings: ") + evidence.map(\.detail).joined(separator: "; ") }
        if let p = topProcesses.first { add(String(format: "Busiest: %@ %.0f%%", p.name, p.cpuPercent)) }
        if let makers { add(makers.text) }
        return s
    }

    static func signals(snapshot s: Snapshot, top: [ProcessUsage], cpuOK: Bool, loadOK: Bool, load: LoadLevel = .unknown,
                        allProcesses: [ProcessUsage]? = nil, includeExtendedAxes: Bool = false) -> [Evidence] {
        var evidence: [(rank: Int, e: Evidence)] = []
        let pool = allProcesses ?? top
        func clip(_ name: String) -> String { TrackReport.clip(name, 28) }
        for (metric, name, average) in [("cpuAverage", "CPU", load.cpuPercent), ("memoryAverage", "memory", load.memoryUsedPercent)] {
            guard let average, average >= LoadLevel.overloadPercent else { continue }
            evidence.append((1, .init(metric: metric, observed: average, threshold: LoadLevel.overloadPercent, unit: "percent",
                                  detail: String(format: "overloaded: %@ %.0f%% over the last minute", name, average))))
        }
        if cpuOK, s.cpu.usagePercent >= cpuBusyPercent {
            var d = String(format: "CPU %.0f%% busy across %d cores", s.cpu.usagePercent, s.cpu.logicalCores)
            if let p = top.first { d += String(format: " (top: %@ %.0f%%)", p.name, p.cpuPercent) }
            evidence.append((2, .init(metric: "cpu", observed: s.cpu.usagePercent, threshold: cpuBusyPercent, unit: "percent", detail: d)))
        }
        let cores = max(1, s.cpu.logicalCores)
        let load1 = s.cpu.loadAverage1m
        if loadOK, load1 >= loadPerCore * Double(cores) {
            let ratio = load1 / Double(cores)
            evidence.append((ratio >= 2 * loadPerCore ? 1 : 2, .init(
                metric: "loadAverage", observed: (load1 * 100).rounded() / 100, threshold: loadPerCore * Double(cores),
                unit: "runnable threads (1 min average)",
                detail: String(format: "load average %.1f is %.1f× the %d logical cores: work is queueing for CPU", load1, ratio, cores))))
        }
        if includeExtendedAxes, let gpu = s.gpu, s.isAvailable("gpu"), gpu.usagePercent >= gpuBusyPercent {
            var d = String(format: "GPU %.0f%% busy", gpu.usagePercent)
            if let leader = pool.max(by: { ($0.gpuPercent ?? 0) < ($1.gpuPercent ?? 0) }), let pct = leader.gpuPercent, pct > 0 {
                d += String(format: " (top: %@ %.0f%%)", clip(leader.name), pct)
            }
            evidence.append((gpu.usagePercent >= 95 ? 1 : 2, .init(metric: "gpu", observed: gpu.usagePercent, threshold: gpuBusyPercent,
                                                                   unit: "percent", detail: d)))
        }
        if s.isAvailable("memory"), let leader = pool.max(by: { $0.memoryBytes < $1.memoryBytes }),
           Alerts.largeFootprint(leader.memoryBytes, total: s.memory.totalBytes) {
            let detail = "\(clip(leader.name)) (PID \(leader.pid)) footprint \(Format.bytes(leader.memoryBytes)) on a \(Format.bytes(s.memory.totalBytes)) Mac"
            evidence.append((0, .init(metric: "processMemory", observed: Double(leader.memoryBytes),
                                      threshold: Double(s.memory.totalBytes) * Alerts.footprintShare, unit: "bytes", detail: detail)))
        }
        if s.isAvailable("memoryPressure") {
            let level = ["warning": 1.0, "critical": 2.0][s.memory.pressure]
            if let level {
                var d = "memory pressure \(s.memory.pressure), swap \(s.isAvailable("swap") ? Format.bytes(s.memory.swapUsedBytes) : "unknown")"
                if let leader = pool.max(by: { $0.memoryBytes < $1.memoryBytes }), leader.memoryBytes > 0 {
                    d += " (top: \(clip(leader.name)) \(Format.bytes(leader.memoryBytes)))"
                }
                evidence.append((level > 1 ? 0 : 3, .init(metric: "memoryPressure", observed: level, threshold: 1, unit: "level (1 warning, 2 critical)",
                                     detail: d)))
            }
        }
        let thermal = ["serious": 2.0, "critical": 3.0][s.thermalState]
        if let thermal {
            var d = "thermal state \(s.thermalState): the Mac is throttling"
            if let leader = pool.max(by: { ($0.energyWatts ?? 0) < ($1.energyWatts ?? 0) }), let watts = leader.energyWatts, watts >= 1 {
                d += String(format: " (top power: %@ %.1f W)", clip(leader.name), watts)
            }
            evidence.append((thermal > 2 ? 0 : 1, .init(metric: "thermal", observed: thermal, threshold: 2, unit: "level (2 serious, 3 critical)",
                                   detail: d)))
        }
        if let d = s.disk, s.isAvailable("disk") {
            let free = d.availableForImportantUsageBytes ?? d.availableBytes
            if free < lowDiskBytes {
                evidence.append((free < lowDiskBytes / 4 ? 0 : 2, .init(metric: "diskFree", observed: Double(free), threshold: Double(lowDiskBytes), unit: "bytes",
                                      detail: "only \(Format.bytes(free)) free on \(d.mountPath)")))
            }
            let ioRate = max(0, d.readBytesPerSecond ?? 0) + max(0, d.writeBytesPerSecond ?? 0)
            if includeExtendedAxes, ioRate >= diskIOBusyBytesPerSecond {
                var detail = "disk I/O \(Format.rate(ioRate)) (R \(Format.rate(d.readBytesPerSecond ?? 0)), W \(Format.rate(d.writeBytesPerSecond ?? 0)))"
                if let leader = pool.max(by: { (($0.readBytesPerSecond ?? 0) + ($0.writeBytesPerSecond ?? 0)) < (($1.readBytesPerSecond ?? 0) + ($1.writeBytesPerSecond ?? 0)) }),
                   let rate = leader.diskRate, rate > 0 {
                    detail += " (top: \(clip(leader.name)) \(Format.rate(rate)))"
                }
                evidence.append((ioRate >= diskIOBusyBytesPerSecond * 5 ? 1 : 2,
                                 .init(metric: "diskIO", observed: ioRate.rounded(), threshold: diskIOBusyBytesPerSecond,
                                       unit: "bytes/s", detail: detail)))
            }
        }
        if includeExtendedAxes, s.isAvailable("network") {
            let netRate = max(0, s.network.receivedBytesPerSecond) + max(0, s.network.sentBytesPerSecond)
            if netRate >= networkBusyBytesPerSecond {
                var detail = "network \(Format.rate(netRate)) (↓ \(Format.rate(s.network.receivedBytesPerSecond)), ↑ \(Format.rate(s.network.sentBytesPerSecond)))"
                if let leader = pool.max(by: { (($0.networkRxBytesPerSecond ?? 0) + ($0.networkTxBytesPerSecond ?? 0)) < (($1.networkRxBytesPerSecond ?? 0) + ($1.networkTxBytesPerSecond ?? 0)) }) {
                    let lr = (leader.networkRxBytesPerSecond ?? 0) + (leader.networkTxBytesPerSecond ?? 0)
                    if lr > 0 { detail += " (top: \(clip(leader.name)) \(Format.rate(lr)))" }
                }
                evidence.append((netRate >= networkBusyBytesPerSecond * 5 ? 1 : 2,
                                 .init(metric: "network", observed: netRate.rounded(), threshold: networkBusyBytesPerSecond,
                                       unit: "bytes/s", detail: detail)))
            }
        }
        if includeExtendedAxes, let watts = s.sensors?.systemWatts {
            let onBattery = s.battery.map { !$0.isCharging && $0.powerSource == "Battery Power" } ?? false
            let threshold = onBattery ? highBatteryPowerWatts : highPowerWatts
            if (onBattery && watts >= highBatteryPowerWatts) || (!onBattery && s.thermalState != "nominal" && watts >= highPowerWatts) {
                var detail = String(format: "system power %.1f W%@", watts, onBattery ? " on battery" : "")
                if let leader = pool.max(by: { ($0.energyWatts ?? 0) < ($1.energyWatts ?? 0) }), let lw = leader.energyWatts, lw >= 0.5 {
                    detail += String(format: " (top: %@ %.1f W)", clip(leader.name), lw)
                }
                evidence.append((2, .init(metric: "power", observed: watts, threshold: threshold, unit: "watts", detail: detail)))
            }
        }
        if let b = s.battery, !b.isCharging, b.powerSource == "Battery Power", b.percent < lowBatteryPercent {
            evidence.append((1, .init(metric: "battery", observed: Double(b.percent), threshold: Double(lowBatteryPercent), unit: "percent",
                                  detail: "on battery at \(b.percent)%")))
        }
        return evidence.sorted { $0.rank < $1.rank }.map(\.e)
    }

    /// Builds compact per-axis root-cause attribution across all 6 hardware axes, ordered stressed-first.
    public static func buildCauses(snapshot s: Snapshot, processes: [ProcessUsage], networkSource: String? = nil,
                                   limitPerAxis: Int = 2) -> [AxisCause] {
        let cap = max(1, limitPerAxis)
        func clip(_ name: String) -> String { TrackReport.clip(name, 28) }
        func severityRank(_ state: String) -> Int {
            switch state { case "critical": 0; case "busy": 1; default: 2 }
        }
        var axes: [(order: Int, cause: AxisCause)] = []

        // 1. CPU
        let cores = max(1, s.cpu.logicalCores)
        let cpuState: String = if s.isAvailable("cpu"), s.cpu.usagePercent >= 95 || s.cpu.loadAverage1m >= 4 * Double(cores) {
            "critical"
        } else if s.isAvailable("cpu"), s.cpu.usagePercent >= cpuBusyPercent || s.cpu.loadAverage1m >= loadPerCore * Double(cores) {
            "busy"
        } else { "normal" }
        let cpuReading = s.isAvailable("cpu")
            ? String(format: "%.0f%% (load %.1f/%dC)", s.cpu.usagePercent, s.cpu.loadAverage1m, cores)
            : "unavailable"
        let cpuCulprits = processes
            .filter { $0.cpuPercent > 0 }
            .sorted { ($0.cpuPercent, $0.memoryBytes, -$0.pid) > ($1.cpuPercent, $1.memoryBytes, -$1.pid) }
            .prefix(cap)
            .map { Culprit(pid: $0.pid, startToken: $0.startToken, name: clip($0.name),
                           value: $0.cpuPercent, unit: "percent") }
        axes.append((0, AxisCause(axis: "cpu", state: cpuState, reading: cpuReading, culprits: Array(cpuCulprits))))

        // 2. GPU
        if let gpu = s.gpu, s.isAvailable("gpu") {
            let gpuState = gpu.usagePercent >= 95 ? "critical" : (gpu.usagePercent >= gpuBusyPercent ? "busy" : "normal")
            let gpuReading = String(format: "%.0f%%", gpu.usagePercent)
                + (gpu.memoryInUseBytes.map { " (\(Format.bytes($0)))" } ?? "")
            let gpuCulprits = processes
                .filter { ($0.gpuPercent ?? 0) > 0 }
                .sorted { ($0.gpuPercent ?? 0, $0.cpuPercent, -$0.pid) > ($1.gpuPercent ?? 0, $1.cpuPercent, -$1.pid) }
                .prefix(cap)
                .map { Culprit(pid: $0.pid, startToken: $0.startToken, name: clip($0.name),
                               value: $0.gpuPercent ?? 0, unit: "percent") }
            axes.append((1, AxisCause(axis: "gpu", state: gpuState, reading: gpuReading, culprits: Array(gpuCulprits))))
        }

        // 3. Memory
        let memState: String = switch s.isAvailable("memoryPressure") ? s.memory.pressure : "unknown" {
        case "critical": "critical"
        case "warning": "busy"
        default: s.isAvailable("memory") && (s.memory.usedPercent >= 90 || processes.contains {
            Alerts.largeFootprint($0.memoryBytes, total: s.memory.totalBytes)
        }) ? "busy" : "normal"
        }
        let memReading = s.isAvailable("memory")
            ? "\(Format.bytes(s.memory.usedBytes))/\(Format.bytes(s.memory.totalBytes)) (\(s.memory.pressure), swap \(Format.bytes(s.memory.swapUsedBytes)))"
            : "unavailable"
        let memCulprits = processes
            .filter { $0.memoryBytes > 0 }
            .sorted { ($0.memoryBytes, $0.pageInsPerSecond ?? 0, -$0.pid) > ($1.memoryBytes, $1.pageInsPerSecond ?? 0, -$1.pid) }
            .prefix(cap)
            .map { p -> Culprit in
                let detail = (p.pageInsPerSecond ?? 0) >= 5 ? String(format: "%.0f pageins/s", p.pageInsPerSecond ?? 0) : nil
                return Culprit(pid: p.pid, startToken: p.startToken, name: clip(p.name),
                               value: Double(p.memoryBytes), unit: "bytes", detail: detail)
            }
        axes.append((2, AxisCause(axis: "memory", state: memState, reading: memReading, culprits: Array(memCulprits))))

        // 4. Disk
        if let d = s.disk, s.isAvailable("disk") {
            let free = d.availableForImportantUsageBytes ?? d.availableBytes
            let r = max(0, d.readBytesPerSecond ?? 0), w = max(0, d.writeBytesPerSecond ?? 0)
            let io = r + w
            let diskState: String = if free < lowDiskBytes / 4 || io >= diskIOBusyBytesPerSecond * 5 { "critical" }
                else if free < lowDiskBytes || io >= diskIOBusyBytesPerSecond { "busy" }
                else { "normal" }
            let diskReading = "R \(Format.rate(r)) W \(Format.rate(w)), \(Format.bytes(free)) free"
            let diskCulprits = processes
                .filter { ($0.readBytesPerSecond ?? 0) + ($0.writeBytesPerSecond ?? 0) > 0 }
                .sorted {
                    (($0.readBytesPerSecond ?? 0) + ($0.writeBytesPerSecond ?? 0), $0.cpuPercent)
                        > (($1.readBytesPerSecond ?? 0) + ($1.writeBytesPerSecond ?? 0), $1.cpuPercent)
                }
                .prefix(cap)
                .map { p -> Culprit in
                    let pr = max(0, p.readBytesPerSecond ?? 0), pw = max(0, p.writeBytesPerSecond ?? 0)
                    return Culprit(pid: p.pid, startToken: p.startToken, name: clip(p.name),
                                   value: (pr + pw).rounded(), unit: "bytes/s",
                                   detail: "R \(Format.rate(pr)) W \(Format.rate(pw))")
                }
            axes.append((3, AxisCause(axis: "disk", state: diskState, reading: diskReading, culprits: Array(diskCulprits))))
        }

        // 5. Network
        if s.isAvailable("network") {
            let rx = max(0, s.network.receivedBytesPerSecond), tx = max(0, s.network.sentBytesPerSecond)
            let total = rx + tx
            let netState = total >= networkBusyBytesPerSecond * 5 ? "critical" : (total >= networkBusyBytesPerSecond ? "busy" : "normal")
            let netReading = "↓ \(Format.rate(rx)) ↑ \(Format.rate(tx))"
            let isSocketFallback = networkSource == "sockets"
            let netCulprits: [Culprit]
            if isSocketFallback {
                netCulprits = processes
                    .filter { ($0.networkSockets ?? 0) > 0 }
                    .sorted { ($0.networkSockets ?? 0, -$0.pid) > ($1.networkSockets ?? 0, -$1.pid) }
                    .prefix(cap)
                    .map { Culprit(pid: $0.pid, startToken: $0.startToken, name: clip($0.name),
                                   value: Double($0.networkSockets ?? 0), unit: "sockets") }
            } else {
                netCulprits = processes
                    .filter { ($0.networkRxBytesPerSecond ?? 0) + ($0.networkTxBytesPerSecond ?? 0) > 0 }
                    .sorted {
                        (($0.networkRxBytesPerSecond ?? 0) + ($0.networkTxBytesPerSecond ?? 0), Double($0.networkSockets ?? 0))
                            > (($1.networkRxBytesPerSecond ?? 0) + ($1.networkTxBytesPerSecond ?? 0), Double($1.networkSockets ?? 0))
                    }
                    .prefix(cap)
                    .map { p -> Culprit in
                        let prx = max(0, p.networkRxBytesPerSecond ?? 0), ptx = max(0, p.networkTxBytesPerSecond ?? 0)
                        return Culprit(pid: p.pid, startToken: p.startToken, name: clip(p.name),
                                       value: (prx + ptx).rounded(), unit: "bytes/s",
                                       detail: "↓ \(Format.rate(prx)) ↑ \(Format.rate(ptx))")
                    }
            }
            axes.append((4, AxisCause(axis: "network", state: netState, reading: netReading,
                                      culprits: Array(netCulprits), source: isSocketFallback ? "sockets" : nil)))
        }

        // 6. Power / Thermal
        let watts = s.sensors?.systemWatts
        let onBattery = s.battery.map { !$0.isCharging && $0.powerSource == "Battery Power" } ?? false
        let powerState: String = if s.thermalState == "critical" || (onBattery && (s.battery?.percent ?? 100) < lowBatteryPercent) {
            "critical"
        } else if s.thermalState == "serious" || (onBattery && (watts ?? 0) >= highBatteryPowerWatts)
            || (!onBattery && s.thermalState != "nominal" && (watts ?? 0) >= highPowerWatts) {
            "busy"
        } else { "normal" }
        var powerParts: [String] = []
        if let watts { powerParts.append(String(format: "%.1f W", watts)) }
        if let b = s.battery { powerParts.append("\(b.percent)% \(b.isCharging ? "charging" : b.powerSource)") }
        powerParts.append(s.thermalState)
        let powerCulprits = processes
            .filter { ($0.energyWatts ?? 0) >= 0.05 || ($0.wakeupsPerSecond ?? 0) >= 25 }
            .sorted { ($0.energyWatts ?? 0, $0.wakeupsPerSecond ?? 0, $0.cpuPercent) > ($1.energyWatts ?? 0, $1.wakeupsPerSecond ?? 0, $1.cpuPercent) }
            .prefix(cap)
            .map { p -> Culprit in
                let w = ((p.energyWatts ?? 0) * 100).rounded() / 100
                let detail = (p.wakeupsPerSecond ?? 0) >= 10 ? String(format: "%.0f wkups/s", p.wakeupsPerSecond ?? 0) : nil
                return Culprit(pid: p.pid, startToken: p.startToken, name: clip(p.name),
                               value: w, unit: "watts", detail: detail)
            }
        axes.append((5, AxisCause(axis: "power", state: powerState, reading: powerParts.joined(separator: ", "),
                                  culprits: Array(powerCulprits))))

        return axes.sorted {
            let ra = severityRank($0.cause.state), rb = severityRank($1.cause.state)
            return ra != rb ? ra < rb : $0.order < $1.order
        }.map(\.cause)
    }

    /// Shrinks `causes` step-by-step to fit the MCP byte budget, keeping stressed axes and top culprits first.
    mutating func trimCauses() -> Bool {
        guard var list = causes, !list.isEmpty else { return false }
        // Step 1: reduce normal axes from 2 culprits down to 1.
        for i in list.indices.reversed() where list[i].state == "normal" && list[i].culprits.count > 1 {
            list[i].culprits.removeLast()
            causes = list
            return true
        }
        // Step 2: drop detail strings on normal axes.
        for i in list.indices.reversed() where list[i].state == "normal" {
            if let j = list[i].culprits.indices.reversed().first(where: { list[i].culprits[$0].detail != nil }) {
                list[i].culprits[j].detail = nil
                causes = list
                return true
            }
        }
        // Step 3: drop the least-stressed axis from the tail.
        list.removeLast()
        causes = list.isEmpty ? nil : list
        causesOmitted = (causesOmitted ?? 0) + 1
        return true
    }

    public static func make(purpose: String, snapshot s: Snapshot, top: [ProcessUsage], load: LoadLevel = .unknown,
                            makers: LoadMakers? = nil, allProcesses: [ProcessUsage]? = nil,
                            networkSource: String? = nil) -> Diagnosis {
        let cpuOK = s.isAvailable("cpu")
        let memOK = s.isAvailable("memory")
        let sorted = signals(snapshot: s, top: top, cpuOK: cpuOK, loadOK: cpuOK && s.isAvailable("loadAverage"),
                             load: purpose == "heavy_work" ? load : .unknown, allProcesses: allProcesses,
                             includeExtendedAxes: purpose == "slowdown").prefix(4)
        let status: String
        if !sorted.isEmpty { status = "issue_detected" }
        else if !cpuOK || !memOK { status = "insufficient_data" }
        else { status = "no_clear_issue" }
        var readiness: String?
        if purpose == "heavy_work" {
            // "ready" needs every reading it depends on; a missing one never counts as fine.
            let complete = cpuOK && s.isAvailable("memoryPressure") && s.isAvailable("disk") && s.disk != nil
            readiness = status == "issue_detected" ? "caution" : (complete && status == "no_clear_issue" ? "ready" : "unknown")
        }
        let causes = allProcesses.map { buildCauses(snapshot: s, processes: $0, networkSource: networkSource) }
        var result = Diagnosis(purpose: purpose, status: status, readiness: readiness, evidence: Array(sorted),
                               loadAverage: cpuOK ? [s.cpu.loadAverage1m, s.cpu.loadAverage5m, s.cpu.loadAverage15m] : nil,
                               topProcesses: Array(top.prefix(3)), causes: causes, unavailable: s.unavailable,
                               observedAt: s.timestamp, measuredSeconds: s.sampleIntervalSeconds, scope: "current_user")
        guard purpose == "heavy_work" else { return result }
        let room = LoadRoom(load, second: cpuOK ? s.cpu.usagePercent : nil, cores: s.cpu.logicalCores, pressure: s.memory.pressure)
        result.load = load
        result.parallelJobs = room?.parallelJobs
        result.parallelJobsSource = room?.source.rawValue
        result.makers = makers
        result.advice = room?.advice(caution: readiness == "caution") ?? "How many parallel jobs fit is unknown."
        return result
    }

    /// Measures all 6 hardware load axes for about a second and diagnoses root causes natively without external tools.
    public static func run(purpose: String, sampler: SystemSampler = SystemSampler(), history: HistoryStore = HistoryStore(),
                           activity: ActivityStore = ActivityStore()) async -> Diagnosis {
        let snapshot = await sampler.measure(interval: 1.0, includeProcesses: true, includeAllAxes: true)
        let processes = snapshot.topProcesses ?? []
        let top = sampler.processCPUIsFresh
            ? sampler.topProcesses(sortedBy: .cpu, limit: 3, from: processes) : []
        let attributed = sampler.processCPUIsFresh ? processes : nil
        guard purpose == "heavy_work" else {
            return make(purpose: purpose, snapshot: snapshot, top: top,
                        allProcesses: attributed, networkSource: sampler.lastNetworkSource)
        }
        var makers: LoadMakers?
        if sampler.processCPUIsFresh, let table = Proc.currentUserTable() {
            makers = .make(processes, table: table, agents: activity.connectedRecords(pruneStale: false).compactMap(\.parent))
        }
        return make(purpose: purpose, snapshot: snapshot, top: top, load: .read(history), makers: makers,
                    allProcesses: attributed, networkSource: sampler.lastNetworkSource)
    }
}

// MARK: - Environment

public struct EnvironmentReport: Codable, Sendable {
    public struct Toolchain: Codable, Sendable {
        public var developerDir: String?
        public var developerDirSource: String?
        public var xcodeVersion: String?
        public var xcodeBuild: String?
        public var commandLineToolsPath: String?
        public var swiftVersion: String?
        public var toolchains: String?
        public var errors: [String]?
        public var checkedAt: Date
    }

    public var macOSVersion: String
    public var macOSBuild: String?
    public var arch: String
    public var chip: String?
    public var rosettaTranslated: Bool?
    public var memoryBytes: UInt64
    public var logicalCores: Int
    public var performanceCores: Int?
    public var efficiencyCores: Int?
    public var toolchain: Toolchain?

    public var summaryLine: String {
        var s = "macOS \(macOSVersion)\(macOSBuild.map { " (\($0))" } ?? ""), \(chip ?? arch), \(Format.bytes(memoryBytes)) RAM, \(logicalCores) cores"
        if let t = toolchain {
            if let v = t.xcodeVersion { s += ", Xcode \(v)" } else if t.developerDir != nil { s += ", developer dir \(t.developerDir!)" }
            if let v = t.swiftVersion { s += ", Swift \(v)" }
        }
        return s
    }
}

public enum EnvironmentProbe {
    private static let system = readSystem()
    public static let toolchainTTL: TimeInterval = 300

    private actor ToolchainCache {
        private var entry: (key: String, at: Date, value: EnvironmentReport.Toolchain)?

        func value(_ key: String) -> EnvironmentReport.Toolchain? {
            entry.flatMap { $0.key == key && Date().timeIntervalSince($0.at) < toolchainTTL ? $0.value : nil }
        }

        func store(_ value: EnvironmentReport.Toolchain, _ key: String) { entry = (key, Date(), value) }
    }
    private static let toolchains = ToolchainCache()

    /// Cancelling the calling task stops the toolchain probe.
    public static func collect(includeToolchain: Bool,
                               environment: [String: String] = ProcessInfo.processInfo.environment) async -> EnvironmentReport {
        var report = system
        if includeToolchain && !Task.isCancelled { report.toolchain = await toolchain(environment: environment) }
        return report
    }

    static func readSystem() -> EnvironmentReport {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        var version = sysctlString("kern.osproductversion") ?? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        if version.isEmpty { version = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" }
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let rosetta: Bool? = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0 ? translated == 1 : nil
        return EnvironmentReport(
            macOSVersion: version, macOSBuild: sysctlString("kern.osversion"),
            arch: sysctlString("hw.machine") ?? "unknown",
            chip: sysctlString("machdep.cpu.brand_string"),
            rosettaTranslated: rosetta,
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            logicalCores: ProcessInfo.processInfo.activeProcessorCount,
            performanceCores: sysctlInt("hw.perflevel0.logicalcpu"),
            efficiencyCores: sysctlInt("hw.perflevel1.logicalcpu"),
            toolchain: nil)
    }

    /// A cancelled probe stops its subprocesses and is not cached.
    static func toolchain(environment env: [String: String]) async -> EnvironmentReport.Toolchain {
        let key = "\(env["DEVELOPER_DIR"] ?? "")|\(env["TOOLCHAINS"] ?? "")"
        if let cached = await toolchains.value(key) { return cached }

        var errors: [String] = []
        var t = EnvironmentReport.Toolchain(checkedAt: Date())
        guard !Task.isCancelled else {
            t.errors = errors + ["toolchain probe cancelled"]
            return t
        }
        t.toolchains = env["TOOLCHAINS"].flatMap { $0.isEmpty ? nil : $0 }
        if let dir = env["DEVELOPER_DIR"], !dir.isEmpty {
            t.developerDir = dir; t.developerDirSource = "DEVELOPER_DIR"
        } else if let r = try? await Subprocess.run("/usr/bin/xcode-select", ["-p"], environment: env, timeout: 5), r.succeeded {
            t.developerDir = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            t.developerDirSource = "xcode-select"
        } else {
            errors.append("no developer directory selected (xcode-select -p failed)")
        }
        if let dir = t.developerDir, dir.hasSuffix("/Contents/Developer") {
            let plist = URL(fileURLWithPath: dir).deletingLastPathComponent().appendingPathComponent("version.plist")
            if let d = NSDictionary(contentsOf: plist) {
                t.xcodeVersion = d["CFBundleShortVersionString"] as? String
                t.xcodeBuild = d["ProductBuildVersion"] as? String
            }
        }
        let clt = "/Library/Developer/CommandLineTools"
        if FileManager.default.fileExists(atPath: clt) { t.commandLineToolsPath = clt }
        guard !Task.isCancelled else {
            t.errors = errors + ["toolchain probe cancelled"]
            return t
        }
        do {
            let r = try await Subprocess.run("/usr/bin/xcrun", ["swift", "--version"], environment: env, timeout: 15)
            let text = r.stdout + "\n" + r.stderr
            if r.succeeded, let line = text.split(separator: "\n").first(where: { $0.contains("Swift version") }) {
                t.swiftVersion = parseSwiftVersion(String(line))
            } else {
                errors.append(r.timedOut ? "xcrun swift --version timed out" : "xcrun swift --version failed (status \(r.status))")
            }
        } catch {
            errors.append("\(error)")
        }
        t.errors = errors.isEmpty ? nil : errors
        if !Task.isCancelled { await toolchains.store(t, key) }
        return t
    }

    static func parseSwiftVersion(_ line: String) -> String {
        guard let r = line.range(of: "Swift version ") else { return line.trimmingCharacters(in: .whitespaces) }
        let rest = line[r.upperBound...]
        return String(rest.prefix { !$0.isWhitespace })
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let s = String(cString: buffer)
        return s.isEmpty ? nil : s
    }

    static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}
