import Darwin
import Foundation

/// A process that still runs, names a device in its arguments and was started under an agent program.
public struct SimulatorRelation: Codable, Equatable, Sendable {
    public var process: String
    public var program: String
}

/// What the alerts know about one booted simulator device. The rules see nothing else, so GestureHub's own record can
/// replace the CPU reading later (ADR 0015).
struct SimulatorFacts {
    /// Root pid and Start Token: one boot of one device.
    var id: String
    var udid: String?
    var name: String?
    var bootedAt: Date
    var count: Int
    var memoryBytes: UInt64
    var check: AlertCheck
    var relation: SimulatorRelation?
    var appOpen: Bool
}

/// Who holds devices according to GestureHub, at one time.
public enum SimulatorHolds: Equatable, Sendable {
    /// Without GestureHub nobody can hold a device in it.
    case notInstalled
    /// UDIDs of the devices with a lease, a protection, a test runner or another device tool.
    case held(Set<String>)
    case failed

    /// The output of `gesturectl budget --json`. The owner kind `process` also covers a helper that was left behind, so it
    /// does not count.
    init(budget data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let booted = object["booted"] as? [[String: Any]],
              object["processScanFailed"] as? Bool == false, object["unreadableClaims"] as? Int == 0 else { self = .failed; return }
        var held: Set<String> = []
        for device in booted {
            guard let udid = device["udid"] as? String, let owners = device["owners"] as? [String] else { self = .failed; return }
            if owners.contains(where: { !$0.hasPrefix("process:") }) { held.insert(udid.uppercased()) }
        }
        self = .held(held)
    }

    public static func read() async -> SimulatorHolds {
        let app = "Applications/GestureHub.app/Contents/MacOS/gesturectl"
        let tools = ["/" + app, NSHomeDirectory() + "/" + app, NSHomeDirectory() + "/.local/bin/gesturectl", "/opt/homebrew/bin/gesturectl"]
        guard let tool = tools.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return .notInstalled }
        guard let result = try? await Subprocess.run(tool, ["budget", "--json", "--no-app"], timeout: 10), result.succeeded else { return .failed }
        return SimulatorHolds(budget: Data(result.stdout.utf8))
    }
}

/// Reads the facts of the booted devices from the process table. Confined to the alert monitor.
struct SimulatorReader {
    private struct Device { var udid: String?; var name: String?; var isPreview: Bool }

    /// Device facts per boot. The arguments of `launchd_sim` do not change.
    private var devices: [String: Device] = [:]
    private var readings: [String: [Proc.Key: CPUReading]] = [:]

    static func id(_ entry: Proc.Entry, _ usage: (Int32) -> Proc.Usage?) -> String? {
        guard entry.comm == ProcessTree.deviceRootName, let use = usage(entry.pid) else { return nil }
        return "sim.\(entry.pid).\(use.start)"
    }

    /// `step` is the awake time since the check at `last`, or nil when this check only sets a new start.
    mutating func read(_ table: [Proc.Entry], _ probe: AlertMonitor.Probe, since last: UInt64, step: UInt64?) -> [SimulatorFacts] {
        let roots = table.compactMap { e in Self.id(e, probe.usage).map { ($0, e) } }
        guard !roots.isEmpty else {
            self = SimulatorReader()
            return []
        }
        let entries = Lineage.index(table), children = Dictionary(grouping: table, by: \.ppid)
        let appOpen = table.contains { $0.comm == "Simulator" }
        // Only these two programs are asked for their arguments, which stay in this function.
        let naming = table.filter { ["simctl", "xcodebuild"].contains($0.comm) }.map { ($0, (probe.arguments($0.pid) ?? []).map { $0.uppercased() }) }
        var known: [String: Device] = [:], next: [String: [Proc.Key: CPUReading]] = [:]
        let facts = roots.compactMap { id, root -> SimulatorFacts? in
            let device = devices[id] ?? Self.device(probe.arguments(root.pid) ?? [], probe.deviceName)
            known[id] = device
            // Xcode shuts its preview devices down by itself.
            guard !device.isPreview else { return nil }
            var reading: [Proc.Key: CPUReading] = [:], memory: UInt64 = 0, traced = false, tested = false
            var pending = [root]
            while let e = pending.popLast() {
                pending += children[e.pid] ?? []
                guard let use = probe.usage(e.pid) else { continue }
                reading[Proc.Key(pid: e.pid, start: use.start)] = CPUReading(ppid: e.ppid, use)
                memory += use.footprint
                traced = traced || e.traced
                tested = tested || probe.path(e.pid)?.contains("-Runner.app/") == true
            }
            next[id] = reading
            let users = naming.filter { _, arguments in device.udid.map { udid in arguments.contains { $0.contains(udid) } } ?? false }
            var check = AlertCheck.missing
            if traced {
                check = .debugger
            } else if tested {
                check = .testRunner
            } else if users.contains(where: { $0.0.comm == "xcodebuild" }) {
                check = .xcodebuild
            } else if let step, let old = readings[id] {
                check = Double(CPUReading.living(from: old, at: last, to: reading)) / Double(step) < Alerts.simulatorQuietShare ? .quiet : .busy
            }
            let relation = users.lazy.compactMap { user, _ in
                Self.program(above: user, entries, probe).map { SimulatorRelation(process: user.comm, program: $0) }
            }.first
            return SimulatorFacts(id: id, udid: device.udid, name: device.name,
                                  bootedAt: Date(timeIntervalSince1970: Double(root.startSec) + Double(root.startUsec) / 1e6),
                                  count: reading.count, memoryBytes: memory, check: check, relation: relation, appOpen: appOpen)
        }
        devices = known
        readings = next
        return facts
    }

    private static func program(above entry: Proc.Entry, _ entries: [Int32: Proc.Entry], _ probe: AlertMonitor.Probe) -> String? {
        var next = entries[entry.ppid]
        for _ in 0..<64 {
            guard let e = next, e.pid > 1 else { return nil }
            if case .service(let program) = AlertRole.of(name: probe.name(e), path: probe.path(e.pid)) { return program }
            next = entries[e.ppid]
        }
        return nil
    }

    /// `launchd_sim` gets the path of its bootstrap file: `<device set>/<UDID>/data/var/run/launchd_bootstrap.plist`.
    private static func device(_ arguments: [String], _ name: (String) -> String?) -> Device {
        for argument in arguments {
            let parts = argument.split(separator: "/", omittingEmptySubsequences: false)
            guard let i = parts.firstIndex(where: { UUID(uuidString: String($0)) != nil }) else { continue }
            return Device(udid: parts[i].uppercased(), name: name(parts[...i].joined(separator: "/")),
                          isPreview: argument.contains("/Previews/Simulator Devices/"))
        }
        return Device(udid: nil, name: nil, isPreview: false)
    }

    static func deviceName(_ directory: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent("device.plist")),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return nil }
        return plist["name"] as? String
    }
}

extension CPUReading {
    /// CPU nanoseconds of the members that live now. An idle device restarts some daemons without end, and their time says
    /// nothing about a use (SDD 0019, Measurement).
    static func living(from old: [Proc.Key: CPUReading], at oldTime: UInt64, to new: [Proc.Key: CPUReading]) -> UInt64 {
        new.reduce(0) { sum, member in
            if let before = old[member.key] { return sum + (member.value.own > before.own ? member.value.own - before.own : 0) }
            return member.value.start >= oldTime ? sum + member.value.own : sum
        }
    }
}
