import Darwin
import Foundation
import IOKit

/// Non-root per-process GPU time attribution via IOKit `IOAccelerator` user-client `AppUsage` counters.
/// Confined to one owner (actor or single task); never shared across threads.
public final class GPUProcessSampler: @unchecked Sendable {
    public struct Reading: Equatable, Sendable {
        public var pid: Int32
        public var name: String
        /// Share of GPU execution time over the measured interval (`0...100`), rounded to 0.1%.
        public var percent: Double
        /// Cumulative lifetime GPU time in nanoseconds reported by `IOAccelerator`.
        public var totalNs: UInt64
    }

    public static let minInterval: Double = 0.25
    public static let maxInterval: Double = 15

    private var lastSample: (at: UInt64, clients: [Int32: (name: String, ns: UInt64)])?

    public init() {}

    public func reset() {
        lastSample = nil
    }

    /// Reads current `IOAccelerator` client totals and computes per-PID GPU utilization over the elapsed interval.
    /// The first call primes the cache and returns `primed == false`.
    public func sample(now: UInt64 = Proc.nowNs()) -> (readings: [Int32: Reading], primed: Bool) {
        let current = Self.readClients()
        defer { lastSample = (now, current) }
        guard let prev = lastSample else {
            var idle: [Int32: Reading] = [:]
            idle.reserveCapacity(current.count)
            for (pid, entry) in current {
                idle[pid] = Reading(pid: pid, name: Proc.name(pid) ?? entry.name, percent: 0, totalNs: entry.ns)
            }
            return (idle, false)
        }
        let wallSec = Double(now &- prev.at) / 1e9
        guard wallSec >= Self.minInterval, wallSec <= Self.maxInterval else {
            return ([:], false)
        }
        var out: [Int32: Reading] = [:]
        out.reserveCapacity(current.count)
        for (pid, entry) in current {
            let prevNs = prev.clients[pid]?.ns
            let deltaNs: UInt64 = if let prevNs, entry.ns >= prevNs { entry.ns - prevNs } else { 0 }
            let pct = min(100, (Double(deltaNs) / 1e9 / wallSec) * 100)
            let rounded = (pct * 10).rounded() / 10
            let name = Proc.name(pid) ?? entry.name
            out[pid] = Reading(pid: pid, name: name, percent: rounded, totalNs: entry.ns)
        }
        return (out, true)
    }

    /// Parses an `IOUserClientCreator` string of the form `"pid 173, WindowServer"`.
    public static func parseCreator(_ creator: String) -> (pid: Int32, name: String)? {
        guard creator.hasPrefix("pid ") else { return nil }
        let rest = creator.dropFirst(4)
        guard let comma = rest.firstIndex(of: ","), let pid = Int32(rest[..<comma]), pid > 0 else { return nil }
        let name = String(rest[rest.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
        return (pid, name.isEmpty ? "pid \(pid)" : name)
    }

    /// Reads cumulative `accumulatedGPUTime` (in nanoseconds) per PID across all `IOAccelerator` children.
    public static func readClients() -> [Int32: (name: String, ns: UInt64)] {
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
                      let parsed = parseCreator(creator),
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
}
