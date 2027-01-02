import Foundation

/// One point-in-time reading of the machine. Field names carry their units so
/// agents can read the JSON without extra documentation.
public struct Snapshot: Codable, Sendable {
    public struct CPU: Codable, Sendable {
        public var usagePercent: Double
        public var userPercent: Double
        public var systemPercent: Double
        public var logicalCores: Int
        public var loadAverage1m: Double
        public var loadAverage5m: Double
        public var loadAverage15m: Double
        public var pCorePercent: Double? = nil
        public var eCorePercent: Double? = nil
        public var pCoreCount: Int? = nil
        public var eCoreCount: Int? = nil
    }

    public struct GPU: Codable, Sendable, Equatable {
        public var usagePercent: Double
        public var rendererPercent: Double?
        public var tilerPercent: Double?
        public var memoryInUseBytes: UInt64?
        public var memoryAllocatedBytes: UInt64?
        public var name: String?

        public init(usagePercent: Double, rendererPercent: Double? = nil, tilerPercent: Double? = nil,
                    memoryInUseBytes: UInt64? = nil, memoryAllocatedBytes: UInt64? = nil, name: String? = nil) {
            self.usagePercent = usagePercent
            self.rendererPercent = rendererPercent
            self.tilerPercent = tilerPercent
            self.memoryInUseBytes = memoryInUseBytes
            self.memoryAllocatedBytes = memoryAllocatedBytes
            self.name = name
        }
    }

    public struct Memory: Codable, Sendable {
        public var totalBytes: UInt64
        public var usedBytes: UInt64
        public var appBytes: UInt64
        public var wiredBytes: UInt64
        public var compressedBytes: UInt64
        public var cachedBytes: UInt64
        public var swapUsedBytes: UInt64
        /// "normal", "warning", "critical" or "unknown" (kernel memory pressure level).
        public var pressure: String
        public var usedPercent: Double {
            totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) * 100
        }

        enum CodingKeys: String, CodingKey {
            case totalBytes, usedBytes, appBytes, wiredBytes, compressedBytes, cachedBytes, swapUsedBytes, pressure, usedPercent
        }

        public init(totalBytes: UInt64, usedBytes: UInt64, appBytes: UInt64, wiredBytes: UInt64,
                    compressedBytes: UInt64, cachedBytes: UInt64, swapUsedBytes: UInt64, pressure: String) {
            self.totalBytes = totalBytes; self.usedBytes = usedBytes; self.appBytes = appBytes
            self.wiredBytes = wiredBytes; self.compressedBytes = compressedBytes; self.cachedBytes = cachedBytes
            self.swapUsedBytes = swapUsedBytes; self.pressure = pressure
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(totalBytes: try c.decode(UInt64.self, forKey: .totalBytes),
                      usedBytes: try c.decode(UInt64.self, forKey: .usedBytes),
                      appBytes: try c.decode(UInt64.self, forKey: .appBytes),
                      wiredBytes: try c.decode(UInt64.self, forKey: .wiredBytes),
                      compressedBytes: try c.decode(UInt64.self, forKey: .compressedBytes),
                      cachedBytes: try c.decode(UInt64.self, forKey: .cachedBytes),
                      swapUsedBytes: try c.decode(UInt64.self, forKey: .swapUsedBytes),
                      pressure: try c.decode(String.self, forKey: .pressure))
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(totalBytes, forKey: .totalBytes)
            try c.encode(usedBytes, forKey: .usedBytes)
            try c.encode(appBytes, forKey: .appBytes)
            try c.encode(wiredBytes, forKey: .wiredBytes)
            try c.encode(compressedBytes, forKey: .compressedBytes)
            try c.encode(cachedBytes, forKey: .cachedBytes)
            try c.encode(swapUsedBytes, forKey: .swapUsedBytes)
            try c.encode(pressure, forKey: .pressure)
            try c.encode((usedPercent * 10).rounded() / 10, forKey: .usedPercent)
        }
    }

    public struct Disk: Codable, Sendable {
        public var mountPath: String
        public var totalBytes: UInt64
        /// Free blocks reported by the file system right now.
        public var availableBytes: UInt64
        /// Space macOS can make available for important work (includes purgeable data).
        public var availableForImportantUsageBytes: UInt64?
        /// Wall-clock time of the read; kept out of the JSON (history stores it as `diskReadAt`).
        public var readAt: Date? = nil

        /// Aggregate block storage throughput across all drivers.
        public var readBytesPerSecond: Double? = nil
        public var writeBytesPerSecond: Double? = nil

        enum CodingKeys: String, CodingKey {
            case mountPath, totalBytes, availableBytes, availableForImportantUsageBytes
            case readBytesPerSecond, writeBytesPerSecond
        }
    }

    public struct Network: Codable, Sendable {
        public var receivedBytesPerSecond: Double
        public var sentBytesPerSecond: Double
        public var receivedTotalBytes: UInt64
        public var sentTotalBytes: UInt64
        public var interfaces: [String]
    }

    public struct Battery: Codable, Sendable {
        public var percent: Int
        public var isCharging: Bool
        /// "AC Power" or "Battery Power".
        public var powerSource: String
        public var minutesRemaining: Int?

        public init(percent: Int, isCharging: Bool, powerSource: String, minutesRemaining: Int? = nil) {
            self.percent = percent
            self.isCharging = isCharging
            self.powerSource = powerSource
            self.minutesRemaining = minutesRemaining
        }
    }

    public struct HardwareSensors: Codable, Sendable, Equatable {
        public struct Fan: Codable, Sendable, Equatable {
            public var rpm: Double
            public var minRPM: Double?
            public var maxRPM: Double?
        }

        public var fans: [Fan] = []
        public var cpuTempCelsius: Double?
        public var gpuTempCelsius: Double?
        public var ssdTempCelsius: Double?
        public var systemWatts: Double?
        public var cpuWatts: Double?
        public var gpuWatts: Double?
        public var aneWatts: Double?
        public var dramWatts: Double?
        /// Logical connections, including network interfaces and mounted volumes.
        public var activeExternalPorts: Int?
    }

    public var timestamp: Date
    public var sampleIntervalSeconds: Double
    public var cpu: CPU
    public var gpu: GPU? = nil
    public var memory: Memory
    public var disk: Disk?
    public var network: Network
    public var battery: Battery?
    public var uptimeSeconds: Int
    /// "nominal", "fair", "serious" or "critical".
    public var thermalState: String
    public var topProcesses: [ProcessUsage]?
    /// Metrics that could not be read in this sample ("cpu", "memory", "memoryPressure", "swap",
    /// "network", "disk", "gpu"). Missing readings must not be read as real zeros.
    public var unavailable: [String]?
    public var sensors: HardwareSensors? = nil

    public func isAvailable(_ metric: String) -> Bool { !(unavailable ?? []).contains(metric) }
}

public struct ProcessUsage: Sendable, Hashable {
    var cpuPaired = false
    var readBytes: UInt64?
    var writtenBytes: UInt64?
    var diskRate: Double?
    public var readBytesPerSecond: Double?
    public var writeBytesPerSecond: Double?
    public var energyWatts: Double?
    public var startToken: String?
    public var ppid: Int32?
    public var pid: Int32
    public var name: String
    /// Share of one core; can exceed 100 for multi-threaded processes (same as Activity Monitor).
    public var cpuPercent: Double
    /// Physical footprint, the "Memory" column in Activity Monitor.
    public var memoryBytes: UInt64
    /// Share of GPU execution time over the measured interval (`0...100`), from IOKit `IOAccelerator`.
    public var gpuPercent: Double? = nil
    /// Network receive rate in bytes/s from XNU `com.apple.network.statistics`.
    public var networkRxBytesPerSecond: Double? = nil
    /// Network transmit rate in bytes/s from XNU `com.apple.network.statistics`.
    public var networkTxBytesPerSecond: Double? = nil
    /// Active IPv4/IPv6 sockets (populated for network attribution and socket fallback).
    public var networkSockets: Int? = nil
    /// Package-idle + interrupt wakeups per second from `rusage_info_v6`.
    public var wakeupsPerSecond: Double? = nil
    /// Page-ins per second from `rusage_info_v6` (memory/swap pressure indicator).
    public var pageInsPerSecond: Double? = nil
    /// Controls which optional axis-specific metrics are serialized on the wire so default CPU/snapshot
    /// payloads stay within the 4096-byte MCP budget.
    var encodedSort: ProcessSort? = nil
}

extension ProcessUsage: Codable {
    enum CodingKeys: String, CodingKey {
        case startToken, ppid, pid, name, cpuPercent, memoryBytes
        case gpuPercent, readBytesPerSecond, writeBytesPerSecond
        case networkRxBytesPerSecond, networkTxBytesPerSecond, networkSockets
        case energyWatts, wakeupsPerSecond, pageInsPerSecond
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            readBytesPerSecond: try c.decodeIfPresent(Double.self, forKey: .readBytesPerSecond),
            writeBytesPerSecond: try c.decodeIfPresent(Double.self, forKey: .writeBytesPerSecond),
            energyWatts: try c.decodeIfPresent(Double.self, forKey: .energyWatts),
            startToken: try c.decodeIfPresent(String.self, forKey: .startToken),
            ppid: try c.decodeIfPresent(Int32.self, forKey: .ppid),
            pid: try c.decode(Int32.self, forKey: .pid),
            name: try c.decode(String.self, forKey: .name),
            cpuPercent: try c.decode(Double.self, forKey: .cpuPercent),
            memoryBytes: try c.decode(UInt64.self, forKey: .memoryBytes),
            gpuPercent: try c.decodeIfPresent(Double.self, forKey: .gpuPercent),
            networkRxBytesPerSecond: try c.decodeIfPresent(Double.self, forKey: .networkRxBytesPerSecond),
            networkTxBytesPerSecond: try c.decodeIfPresent(Double.self, forKey: .networkTxBytesPerSecond),
            networkSockets: try c.decodeIfPresent(Int.self, forKey: .networkSockets),
            wakeupsPerSecond: try c.decodeIfPresent(Double.self, forKey: .wakeupsPerSecond),
            pageInsPerSecond: try c.decodeIfPresent(Double.self, forKey: .pageInsPerSecond)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(startToken, forKey: .startToken)
        try c.encodeIfPresent(ppid, forKey: .ppid)
        try c.encode(pid, forKey: .pid)
        try c.encode(name, forKey: .name)
        try c.encode(cpuPercent, forKey: .cpuPercent)
        try c.encode(memoryBytes, forKey: .memoryBytes)
        switch encodedSort {
        case .gpu:
            try c.encodeIfPresent(gpuPercent, forKey: .gpuPercent)
        case .disk:
            try c.encodeIfPresent(readBytesPerSecond.map { $0.rounded() }, forKey: .readBytesPerSecond)
            try c.encodeIfPresent(writeBytesPerSecond.map { $0.rounded() }, forKey: .writeBytesPerSecond)
        case .network:
            try c.encodeIfPresent(networkRxBytesPerSecond.map { $0.rounded() }, forKey: .networkRxBytesPerSecond)
            try c.encodeIfPresent(networkTxBytesPerSecond.map { $0.rounded() }, forKey: .networkTxBytesPerSecond)
            try c.encodeIfPresent(networkSockets, forKey: .networkSockets)
        case .power:
            try c.encodeIfPresent(energyWatts.map { ($0 * 100).rounded() / 100 }, forKey: .energyWatts)
            try c.encodeIfPresent(wakeupsPerSecond.map { ($0 * 10).rounded() / 10 }, forKey: .wakeupsPerSecond)
        case .memory:
            if let pageIns = pageInsPerSecond, pageIns >= 1 {
                try c.encode((pageIns * 10).rounded() / 10, forKey: .pageInsPerSecond)
            }
        case .cpu, nil:
            break
        }
    }
}

public enum ProcessSort: String, Sendable, CaseIterable {
    case cpu, memory, gpu, disk, network, power
}

public enum Format {
    public static func bytes(_ value: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(value)
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        return i == 0 ? "\(value) B" : String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[i])
    }

    public static func rate(_ bytesPerSecond: Double) -> String {
        bytes(UInt64(max(0, bytesPerSecond))) + "/s"
    }

    public static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    public static func duration(_ seconds: Int) -> String {
        let d = seconds / 86400, h = (seconds % 86400) / 3600, m = (seconds % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }
}

public extension Snapshot {
    /// Compact, human-readable multi-line summary used by the CLI and MCP tools.
    var summary: String {
        var lines: [String] = []
        let load = "load \(String(format: "%.2f %.2f %.2f", cpu.loadAverage1m, cpu.loadAverage5m, cpu.loadAverage15m)) on \(cpu.logicalCores) cores"
        if isAvailable("cpu") {
            lines.append("CPU \(Format.percent(cpu.usagePercent)) (user \(Format.percent(cpu.userPercent)), system \(Format.percent(cpu.systemPercent))), \(load)")
        } else {
            lines.append("CPU usage could not be measured, \(load)")
        }
        if let p = cpu.pCorePercent, let e = cpu.eCorePercent {
            lines.append("P cores \(Format.percent(p)), E cores \(Format.percent(e))")
        }
        if let watts = sensors?.systemWatts {
            lines.append(String(format: "System power %.2f W", watts))
        }
        if let gpu, isAvailable("gpu") {
            let memory = gpu.memoryInUseBytes.map { ", \(Format.bytes($0)) in use" } ?? ""
            lines.append("GPU \(Format.percent(gpu.usagePercent))\(memory)")
        }
        let pressure = isAvailable("memoryPressure") ? memory.pressure : "unknown"
        let swap = isAvailable("swap") ? Format.bytes(memory.swapUsedBytes) : "unknown"
        if isAvailable("memory") {
            lines.append("Memory \(Format.bytes(memory.usedBytes)) / \(Format.bytes(memory.totalBytes)) (\(Format.percent(memory.usedPercent))), pressure \(pressure), swap \(swap)")
        } else {
            lines.append("Memory usage could not be read (total \(Format.bytes(memory.totalBytes))), pressure \(pressure), swap \(swap)")
        }
        if let disk, isAvailable("disk") {
            lines.append("Disk \(disk.mountPath): \(Format.bytes(disk.availableBytes)) free of \(Format.bytes(disk.totalBytes))")
        } else {
            lines.append("Disk free space could not be read")
        }
        if isAvailable("network") {
            lines.append("Network ↓ \(Format.rate(network.receivedBytesPerSecond)) ↑ \(Format.rate(network.sentBytesPerSecond))")
        } else {
            lines.append("Network throughput not measured")
        }
        if let battery {
            var s = "Battery \(battery.percent)% on \(battery.powerSource)"
            if battery.isCharging { s += ", charging" }
            if let m = battery.minutesRemaining { s += ", \(m) min remaining" }
            lines.append(s)
        }
        lines.append("Uptime \(Format.duration(uptimeSeconds)), thermal \(thermalState)")
        return lines.joined(separator: "\n")
    }
}

extension Snapshot {
    func structuredData(using encoder: JSONEncoder) throws -> Data {
        let data = try encoder.encode(self)
        guard let unavailable, !unavailable.isEmpty else { return data }
        var payload = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        func clear(_ metric: String, _ object: String, _ fields: [String]) {
            guard unavailable.contains(metric), var values = payload[object] as? [String: Any] else { return }
            for field in fields { values[field] = NSNull() }
            payload[object] = values
        }
        clear("cpu", "cpu", ["usagePercent", "userPercent", "systemPercent"])
        clear("gpu", "gpu", ["usagePercent", "rendererPercent", "tilerPercent", "memoryInUseBytes", "memoryAllocatedBytes"])
        clear("memory", "memory", ["usedBytes", "appBytes", "wiredBytes", "compressedBytes", "cachedBytes", "usedPercent"])
        clear("swap", "memory", ["swapUsedBytes"])
        clear("network", "network", ["receivedBytesPerSecond", "sentBytesPerSecond"])
        clear("networkCounters", "network", ["receivedTotalBytes", "sentTotalBytes", "interfaces"])
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
