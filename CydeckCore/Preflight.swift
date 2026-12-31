import Foundation

public struct Preflight: Encodable {
    public let readiness: String
    public let signals: [Diagnosis.Evidence]
    public let unavailable: [String]?
    public let cpuSource: String
    public let observedAt: Date
    public let elapsedMs: Double
    public let load: LoadLevel
    /// As in `Diagnosis`, but one reading of the CPU is not enough for it. Then it is nil, unless the memory leaves one job.
    public let parallelJobs: Int?
    public let advice: String?

    public static func measure() -> Preflight {
        let start = Proc.nowNs()
        let now = Date()
        let snapshot = snapshot()
        let history = HistoryStore()
        return assess(snapshot, cpu: history.recentCPU(now: now), load: .read(history, now: now), at: now, start: start)
    }

    static func snapshot() -> Snapshot {
        // A fresh sampler still reads disk capacity and battery. Signals use neither disk rates,
        // hardware sensors, external ports nor per-core counters. CPU usage comes from history.
        return SystemSampler(slowMetricsInterval: .greatestFiniteMagnitude).sample()
    }

    static func assess(_ reading: Snapshot, cpu: Double?, load: LoadLevel = .unknown, at now: Date, start: UInt64) -> Preflight {
        var snapshot = reading
        if let cpu { snapshot.cpu.usagePercent = cpu }
        var missing: [String] = []
        if cpu == nil { missing.append("cpu") }
        if !snapshot.isAvailable("loadAverage") { missing.append("loadAverage") }
        if !snapshot.isAvailable("memoryPressure") { missing.append("memoryPressure") }
        if snapshot.disk == nil { missing.append("diskFree") }
        if snapshot.battery == nil { missing.append("battery") }
        if snapshot.thermalState == "unknown" { missing.append("thermal") }
        let signals = Diagnosis.signals(snapshot: snapshot, top: [], cpuOK: cpu != nil,
                                        loadOK: snapshot.isAvailable("loadAverage"), load: load)
        let required: Set<String> = ["loadAverage", "memoryPressure", "diskFree"]
        let readiness = signals.isEmpty ? (required.isDisjoint(with: missing) ? "ready" : "unknown") : "caution"
        let room = LoadRoom(load, second: nil, cores: snapshot.cpu.logicalCores, pressure: snapshot.memory.pressure)
        return Preflight(readiness: readiness, signals: signals, unavailable: missing.isEmpty ? nil : missing,
                         cpuSource: cpu == nil ? "none" : "app_sample", observedAt: now,
                         elapsedMs: Double(Proc.nowNs() - start) / 1e6, load: load, parallelJobs: room?.parallelJobs,
                         advice: room?.advice(caution: readiness == "caution"))
    }

    /// For a hook, and only on `caution`. The advice has no reason here, because the signals say it.
    public var context: String {
        let readings = signals.map { signal in
            let comparison = ["battery", "diskFree"].contains(signal.metric) ? "<" : ">="
            return "\(signal.metric) \(signal.observed) (\(comparison)\(signal.threshold) \(signal.unit))"
        }.joined(separator: ", ")
        return readings + ". " + (parallelJobs.map { LoadRoom.sentence($0) + " " } ?? "")
            + "If the job can wait, start it later (wait_for or cydeck wait). Details\(parallelJobs == nil ? " and how many parallel jobs fit" : ""): "
            + "diagnose_system or cydeck diagnose, purpose heavy_work."
    }
}
